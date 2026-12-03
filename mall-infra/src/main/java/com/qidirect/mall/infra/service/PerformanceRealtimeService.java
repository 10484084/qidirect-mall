package com.qidirect.mall.infra.service;

import cn.hutool.core.util.RandomUtil;
import cn.hutool.core.util.StrUtil;
import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.qidirect.mall.common.enums.WalletBizType;
import com.qidirect.mall.common.enums.WalletSource;
import com.qidirect.mall.domain.entity.PerformanceBonus;
import com.qidirect.mall.domain.entity.PerformanceRecord;
import com.qidirect.mall.domain.entity.PerformanceRule;
import com.qidirect.mall.domain.entity.Store;
import com.qidirect.mall.domain.entity.StoreEvent;
import com.qidirect.mall.domain.entity.StoreLevel;
import com.qidirect.mall.infra.mapper.PerformanceBonusMapper;
import com.qidirect.mall.infra.mapper.PerformanceRecordMapper;
import com.qidirect.mall.infra.mapper.PerformanceRuleMapper;
import com.qidirect.mall.infra.mapper.StoreLevelMapper;
import com.qidirect.mall.infra.mapper.StoreEventMapper;
import com.qidirect.mall.infra.mapper.StoreMapper;
import com.qidirect.mall.common.exception.BizException;
import com.qidirect.mall.common.exception.ErrorCode;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDateTime;
import java.time.YearMonth;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/**
 * 团队业绩奖「实时核算」。
 *
 * 规则：本店 + 往下两层（与推荐提成只发两级一致）为一个团队，按团队自然月累计业绩匹配阶梯，
 * 全额 × 档位比例得到应发总额；每产生一笔业绩即重算，只补差额入佣金账户，并留下补差明细。
 *
 * 要点：
 * 1. 只对长长期档位（has_bonus=1，即服务商）生效；
 * 2. 一笔业绩会触发「本店 + 所有上级」各自重算，逐层补差；
 * 3. 同店同月一条 uk_store_month_kind 记录，串行更新，差额为 0 时不入账；
 * 4. 科目为佣金（account=2），与推荐提成共用余额，可正常申请提现。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class PerformanceRealtimeService {

    /** 团队业绩统计深度：本店往下两层 */
    private static final int TEAM_MAX_DEPTH = 2;

    private static final int KIND_REALTIME = 1;
    private static final int KIND_DIFF = 2;
    private static final int STATUS_CREDITED = 1;

    private final StoreMapper storeMapper;
    private final StoreLevelMapper storeLevelMapper;
    private final PerformanceRecordMapper performanceRecordMapper;
    private final PerformanceBonusMapper performanceBonusMapper;
    private final PerformanceRuleMapper performanceRuleMapper;
    private final WalletService walletService;
    private final StoreEventMapper storeEventMapper;
    private final NoticeService noticeService;

    /**
     * 业绩入账后触发实时核算。在业务事务内执行，失败抛出以回滚业务。
     * 只重算「业绩归属门店 + 其所有上级」，其他门店的团队不受影响。
     */
    @Transactional(propagation = Propagation.MANDATORY)
    public void recalculate(Long storeId, String month, String triggerBizNo) {
        Store origin = storeMapper.selectById(storeId);
        if (origin == null) {
            return;
        }
        Set<Long> targets = new LinkedHashSet<>();
        targets.add(origin.getId());
        // 逐级向上，直到根门店；每级都可能因下级业绩增长而跨档
        Long cursor = origin.getParentId();
        int guard = 0;
        while (cursor != null && cursor > 0 && guard++ < 20) {
            Store parent = storeMapper.selectById(cursor);
            if (parent == null) {
                break;
            }
            targets.add(parent.getId());
            cursor = parent.getParentId();
        }
        for (Long id : targets) {
            Store store = storeMapper.selectById(id);
            if (store == null) {
                continue;
            }
            try {
                recalcOne(store, month, triggerBizNo);
            } catch (Exception e) {
                log.error("团队业绩实时核算失败：storeId={} month={} err={}", id, month, e.toString());
                throw e;
            }
        }
    }

    /**
     * 单店重算：算团队累计 → 匹配阶梯 → 比对已发总额 → 补差入账。
     */
    private void recalcOne(Store store, String month, String triggerBizNo) {
        Long levelId = store.getLevelId();
        if (levelId == null || levelId == 0) {
            return;
        }
        StoreLevel level = storeLevelMapper.selectById(levelId);
        if (level == null || !Objects.equals(level.getHasBonus(), 1)) {
            return;
        }
        List<Long> team = teamStoreIds(store);
        long performance = sumPerformance(team, month);
        if (performance <= 0) {
            return;
        }
        PerformanceRule rule = matchRule(performance);
        if (rule == null) {
            return;
        }
        long shouldPay = rule.getRate().multiply(BigDecimal.valueOf(performance))
                .setScale(0, RoundingMode.DOWN).longValue();

        // 已发总额 = 本月该店所有已入账奖金（含月结、实时、补差，排除已冲正）
        long paid = sumPaid(store.getId(), month);
        long diff = shouldPay - paid;
        if (diff == 0) {
            updateSnapshot(store, month, performance, rule, shouldPay, team);
            return;
        }

        PerformanceBonus bonus = new PerformanceBonus();
        bonus.setStoreId(store.getId());
        bonus.setMonth(month);
        bonus.setBizNo(StrUtil.nullToEmpty(triggerBizNo) + "-" + RandomUtil.randomNumbers(4));
        bonus.setPerformance(performance);
        bonus.setRuleId(rule.getId());
        bonus.setRate(rule.getRate());
        bonus.setBonusAmount(diff);
        bonus.setPrevAmount(paid);
        bonus.setKind(KIND_DIFF);
        bonus.setStatus(STATUS_CREDITED);
        bonus.setPathSnapshot(StrUtil.nullToEmpty(store.getPath()));
        bonus.setSubtreeSnapshot(JSONUtil.toJsonStr(team));
        bonus.setRevisionOf(0L);
        bonus.setSettledAt(LocalDateTime.now());
        performanceBonusMapper.insert(bonus);

        String bizNo = "B" + bonus.getId();
        String remark = diff > 0
                ? "团队业绩奖励补差（" + month + "）"
                : "团队业绩奖励收回（" + month + "）";
        walletService.applyCommissionDelta(store.getId(), diff, WalletBizType.BONUS, bizNo,
                WalletSource.ONLINE, null, 0L, remark);

        String title = diff > 0 ? "团队业绩奖励入账" : "团队业绩奖励收回";
        insertEvent(store.getId(), bizNo, title, diff, Map.of("month", month,
                "performance", performance, "rate", rule.getRate().toPlainString(),
                "shouldPay", shouldPay, "paid", paid));

        noticeService.notifyStore(store.getId(), title,
                remark + (diff > 0 ? " 补发 " : " 收回 ") + yuan(Math.abs(diff))
                        + "，团队业绩 " + yuan(performance),
                "BONUS", bizNo, diff > 0 ? NoticeService.SMS_BONUS_CREDITED : null);
    }

    /**
     * 金额未变但团队范围或档位可能变化，刷新快照便于对账。
     */
    private void updateSnapshot(Store store, String month, long performance,
                                PerformanceRule rule, long shouldPay, List<Long> team) {
        PerformanceBonus latest = latestBonus(store.getId(), month);
        if (latest == null) {
            return;
        }
        if (Objects.equals(latest.getPerformance(), performance)
                && Objects.equals(latest.getRuleId(), rule.getId())) {
            return;
        }
        PerformanceBonus patch = new PerformanceBonus();
        patch.setId(latest.getId());
        patch.setPerformance(performance);
        patch.setRuleId(rule.getId());
        patch.setRate(rule.getRate());
        patch.setSubtreeSnapshot(JSONUtil.toJsonStr(team));
        performanceBonusMapper.updateById(patch);
    }

    private void insertEvent(Long storeId, String bizNo, String title, long amount, Map<String, Object> detail) {
        StoreEvent event = new StoreEvent();
        event.setStoreId(storeId);
        event.setEventType("BONUS");
        event.setBizNo(bizNo);
        event.setTitle(title);
        event.setAmount(amount);
        event.setDirection(amount > 0 ? 1 : -1);
        event.setAccount(2);
        event.setDetail(JSONUtil.toJsonStr(detail));
        event.setOperatorType(2);
        event.setOperatorId(0L);
        storeEventMapper.insert(event);
    }

    private PerformanceBonus latestBonus(Long storeId, String month) {
        return performanceBonusMapper.selectOne(Wrappers.<PerformanceBonus>lambdaQuery()
                .eq(PerformanceBonus::getStoreId, storeId)
                .eq(PerformanceBonus::getMonth, month)
                .eq(PerformanceBonus::getRevisionOf, 0L)
                .orderByDesc(PerformanceBonus::getId)
                .last("limit 1"));
    }

    private long sumPaid(Long storeId, String month) {
        List<PerformanceBonus> list = performanceBonusMapper.selectList(
                Wrappers.<PerformanceBonus>lambdaQuery()
                        .eq(PerformanceBonus::getStoreId, storeId)
                        .eq(PerformanceBonus::getMonth, month)
                        .eq(PerformanceBonus::getRevisionOf, 0L)
                        .eq(PerformanceBonus::getStatus, STATUS_CREDITED));
        long sum = 0L;
        for (PerformanceBonus b : list) {
            sum += b.getBonusAmount() == null ? 0L : b.getBonusAmount();
        }
        return sum;
    }

    private PerformanceRule matchRule(long performance) {
        return performanceRuleMapper.selectOne(Wrappers.<PerformanceRule>lambdaQuery()
                .eq(PerformanceRule::getStatus, 1)
                .le(PerformanceRule::getMinAmount, performance)
                .orderByDesc(PerformanceRule::getMinAmount)
                .orderByDesc(PerformanceRule::getId)
                .last("limit 1"));
    }

    /**
     * 团队范围：本店 + 往下两层。
     */
    public List<Long> teamStoreIds(Store store) {
        if (StrUtil.isBlank(store.getPath())) {
            return List.of(store.getId());
        }
        return storeMapper.selectList(Wrappers.<Store>lambdaQuery()
                        .likeRight(Store::getPath, store.getPath())
                        .orderByAsc(Store::getId))
                .stream()
                .filter(s -> layersBelow(store.getPath(), s.getPath()) <= TEAM_MAX_DEPTH)
                .map(Store::getId).toList();
    }

    private int layersBelow(String basePath, String targetPath) {
        String base = StrUtil.nullToEmpty(basePath);
        String target = StrUtil.nullToEmpty(targetPath);
        String rest = target.length() > base.length() ? target.substring(base.length()) : "";
        return (int) Arrays.stream(rest.split("/")).filter(StrUtil::isNotBlank).count();
    }

    private long sumPerformance(List<Long> team, String month) {
        List<PerformanceRecord> records = performanceRecordMapper.selectList(
                Wrappers.<PerformanceRecord>lambdaQuery()
                        .eq(PerformanceRecord::getMonth, month)
                        .in(PerformanceRecord::getStoreId, team));
        long sum = 0L;
        for (PerformanceRecord r : records) {
            sum += r.getAmount() == null ? 0L : r.getAmount();
        }
        return sum;
    }

    private String yuan(long fen) {
        return new BigDecimal(fen).divide(BigDecimal.valueOf(100), 2, RoundingMode.DOWN)
                .toPlainString() + " 元";
    }

    /**
     * 补跑：对指定月份重新核算所有服务商，用于数据修复或规则调整后重算。
     */
    @Transactional
    public int replay(String month) {
        List<Store> stores = storeMapper.selectList(Wrappers.<Store>lambdaQuery().orderByAsc(Store::getId));
        int count = 0;
        for (Store store : stores) {
            Long levelId = store.getLevelId();
            if (levelId == null || levelId == 0) {
                continue;
            }
            StoreLevel level = storeLevelMapper.selectById(levelId);
            if (level == null || !Objects.equals(level.getHasBonus(), 1)) {
                continue;
            }
            recalcOne(store, month, "REPLAY");
            count++;
        }
        return count;
    }
}

package com.qidirect.mall.infra.service;

import cn.hutool.core.util.StrUtil;
import com.baomidou.mybatisplus.core.metadata.IPage;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.qidirect.mall.common.api.PageResult;
import com.qidirect.mall.domain.entity.GiftQuota;
import com.qidirect.mall.domain.entity.GiftQuotaLog;
import com.qidirect.mall.domain.entity.RechargeActivity;
import com.qidirect.mall.domain.entity.Store;
import com.qidirect.mall.domain.entity.StoreLevel;
import com.qidirect.mall.domain.vo.GiftQuotaLogVO;
import com.qidirect.mall.domain.vo.GiftQuotaSummaryVO;
import com.qidirect.mall.domain.vo.GiftQuotaVO;
import com.qidirect.mall.infra.mapper.GiftQuotaLogMapper;
import com.qidirect.mall.infra.mapper.GiftQuotaMapper;
import com.qidirect.mall.infra.mapper.RechargeActivityMapper;
import com.qidirect.mall.infra.mapper.StoreLevelMapper;
import com.qidirect.mall.infra.mapper.StoreMapper;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 活动额度查询：后台台账、流水与门店端剩余额度汇总。
 */
@Service
@RequiredArgsConstructor
public class GiftQuotaQueryService {

    private static final long MAX_PAGE_SIZE = 100L;

    private final GiftQuotaMapper giftQuotaMapper;
    private final GiftQuotaLogMapper giftQuotaLogMapper;
    private final StoreMapper storeMapper;
    private final StoreLevelMapper storeLevelMapper;
    private final RechargeActivityMapper rechargeActivityMapper;
    private final GiftQuotaService giftQuotaService;

    public PageResult<GiftQuotaVO> adminPage(Long storeId, Long activityId, Long levelId,
                                            Integer status, long page, long size) {
        long current = Math.max(page, 1);
        long pageSize = Math.min(Math.max(size, 1), MAX_PAGE_SIZE);
        IPage<GiftQuota> result = giftQuotaMapper.selectPage(new Page<>(current, pageSize),
                Wrappers.<GiftQuota>lambdaQuery()
                        .eq(storeId != null, GiftQuota::getStoreId, storeId)
                        .eq(activityId != null, GiftQuota::getActivityId, activityId)
                        .eq(levelId != null, GiftQuota::getLevelId, levelId)
                        .eq(status != null, GiftQuota::getStatus, status)
                        .orderByDesc(GiftQuota::getId));
        List<GiftQuotaVO> records = result.getRecords().stream().map(this::toVO).toList();
        return PageResult.of(records, result.getTotal(), result.getCurrent(), result.getSize());
    }

    public List<GiftQuotaLogVO> logs(Long quotaId) {
        return giftQuotaLogMapper.selectList(Wrappers.<GiftQuotaLog>lambdaQuery()
                        .eq(GiftQuotaLog::getQuotaId, quotaId)
                        .orderByAsc(GiftQuotaLog::getId))
                .stream().map(this::toLogVO).toList();
    }

    @Transactional
    public void voidQuota(Long quotaId, Long operatorId, String remark) {
        giftQuotaService.voidById(quotaId, operatorId, remark);
    }

    /**
     * 门店端按档位汇总剩余可赠额度。
     */
    public List<GiftQuotaSummaryVO> storeSummary(Long storeId) {
        Map<Long, long[]> grouped = new LinkedHashMap<>();
        for (GiftQuota quota : giftQuotaService.validQuotas(storeId)) {
            long[] values = grouped.computeIfAbsent(quota.getLevelId(), key -> new long[3]);
            values[0] += quota.getTotalAmount() == null ? 0L : quota.getTotalAmount();
            values[1] += quota.getUsedAmount() == null ? 0L : quota.getUsedAmount();
            values[2] += quota.getRemainingAmount() == null ? 0L : quota.getRemainingAmount();
        }
        return grouped.entrySet().stream().map(entry -> {
            StoreLevel level = storeLevelMapper.selectById(entry.getKey());
            return new GiftQuotaSummaryVO(entry.getKey(),
                    level == null ? StrUtil.EMPTY : level.getName(),
                    entry.getValue()[0], entry.getValue()[1], entry.getValue()[2]);
        }).toList();
    }

    private GiftQuotaVO toVO(GiftQuota quota) {
        Store store = storeMapper.selectById(quota.getStoreId());
        StoreLevel level = storeLevelMapper.selectById(quota.getLevelId());
        RechargeActivity activity = rechargeActivityMapper.selectById(quota.getActivityId());
        return new GiftQuotaVO(quota.getId(), quota.getStoreId(),
                store == null ? StrUtil.EMPTY : StrUtil.blankToDefault(store.getName(), store.getNickname()),
                quota.getActivityId(), activity == null ? StrUtil.EMPTY : activity.getTitle(),
                quota.getLevelId(), level == null ? StrUtil.EMPTY : level.getName(),
                quota.getSourceNo(), quota.getTotalAmount(), quota.getUsedAmount(),
                quota.getRemainingAmount(), quota.getStatus(), quota.getCreatedAt());
    }

    private GiftQuotaLogVO toLogVO(GiftQuotaLog entry) {
        return new GiftQuotaLogVO(entry.getId(), entry.getQuotaId(), entry.getOrderNo(),
                entry.getType(), entry.getAmount(), entry.getBalanceAfter(),
                entry.getOperatorId(), entry.getRemark(), entry.getCreatedAt());
    }
}

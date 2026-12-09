package com.qidirect.mall.infra.service;

import cn.hutool.core.util.StrUtil;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.qidirect.mall.domain.entity.GiftQuota;
import com.qidirect.mall.domain.entity.GiftQuotaLog;
import com.qidirect.mall.domain.entity.RechargeActivity;
import com.qidirect.mall.domain.entity.RechargeActivityTier;
import com.qidirect.mall.domain.entity.RechargeOrder;
import com.qidirect.mall.domain.entity.StoreLevel;
import com.qidirect.mall.infra.mapper.GiftQuotaLogMapper;
import com.qidirect.mall.infra.mapper.GiftQuotaMapper;
import com.qidirect.mall.infra.mapper.RechargeActivityMapper;
import com.qidirect.mall.infra.mapper.RechargeActivityTierMapper;
import com.qidirect.mall.infra.mapper.RechargeOrderMapper;
import com.qidirect.mall.infra.mapper.StoreLevelMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 订货会活动预存额度：每次活动期内的预存生成一条额度，下单按先进先出核销，
 * 取消订单退回，预存退款作废未使用部分。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class GiftQuotaService {

    private final GiftQuotaMapper giftQuotaMapper;
    private final GiftQuotaLogMapper giftQuotaLogMapper;
    private final RechargeActivityMapper rechargeActivityMapper;
    private final RechargeActivityTierMapper rechargeActivityTierMapper;
    private final RechargeOrderMapper rechargeOrderMapper;
    private final StoreLevelMapper storeLevelMapper;
    private final NoticeService noticeService;

    /**
     * 预存支付成功时发放额度。只有活动期内、活动档位配置内、金额达到门槛的预存才发放。
     */
    @Transactional
    public void grantForRecharge(RechargeOrder order, LocalDateTime paidAt) {
        grantForRecharge(order, paidAt, false);
    }

    /**
     * 异常单补开通：支付发生在活动期内，即使活动当前已停用，也按支付时间补发额度。
     */
    @Transactional
    public void grantForRechargeOnReopen(RechargeOrder order, LocalDateTime paidAt) {
        grantForRecharge(order, paidAt, true);
    }

    private void grantForRecharge(RechargeOrder order, LocalDateTime paidAt, boolean includeInactiveActivity) {
        if (order == null || order.getAmount() == null || order.getAmount() <= 0
                || order.getLevelId() == null || order.getLevelId() <= 0) {
            return;
        }
        LocalDateTime receivedAt = paidAt == null ? LocalDateTime.now() : paidAt;
        RechargeActivity activity = findActivityAt(receivedAt, includeInactiveActivity);
        if (activity == null) {
            return;
        }
        RechargeActivityTier tier = rechargeActivityTierMapper.selectOne(
                Wrappers.<RechargeActivityTier>lambdaQuery()
                        .eq(RechargeActivityTier::getActivityId, activity.getId())
                        .eq(RechargeActivityTier::getLevelId, order.getLevelId())
                        .last("limit 1"));
        if (tier == null) {
            // 预存成功但当前档位未在活动中配置，必须留痕，避免门店钱交了却查不到原因
            notifyMissed(order, "活动「" + activity.getTitle() + "」未配置该门店当前档位，本次预存不产生买赠额度");
            return;
        }
        StoreLevel level = storeLevelMapper.selectById(order.getLevelId());
        if (level == null || level.getHasGift() == null || level.getHasGift() != 1) {
            notifyMissed(order, "门店所属档位未开启买赠权益，本次预存不产生额度");
            return;
        }
        long required = tier.getRequiredAmount() == null || tier.getRequiredAmount() <= 0
                ? (level.getFee() == null ? 0L : level.getFee())
                : tier.getRequiredAmount();
        if (order.getAmount() < required) {
            notifyMissed(order, "预存金额未达到活动门槛（需 " + (required / 100) + " 元），本次不产生额度");
            return;
        }

        GiftQuota quota = new GiftQuota();
        quota.setStoreId(order.getStoreId());
        quota.setActivityId(activity.getId());
        quota.setLevelId(order.getLevelId());
        quota.setSourceNo(order.getOrderNo());
        quota.setTotalAmount(order.getAmount());
        quota.setUsedAmount(0L);
        quota.setRemainingAmount(order.getAmount());
        quota.setStatus(GiftQuota.STATUS_VALID);
        quota.setVersion(0);
        try {
            giftQuotaMapper.insert(quota);
        } catch (DuplicateKeyException e) {
            log.info("活动额度已存在，忽略重复发放：sourceNo={}", order.getOrderNo());
            GiftQuota existing = giftQuotaMapper.selectOne(Wrappers.<GiftQuota>lambdaQuery()
                    .eq(GiftQuota::getSourceNo, order.getOrderNo())
                    .last("limit 1"));
            if (existing != null) {
                markRechargeGiftLevel(order, existing.getActivityId(), existing.getLevelId());
            }
            return;
        }
        insertLog(quota, GiftQuotaLog.TYPE_GRANT, order.getOrderNo(), order.getAmount(),
                order.getAmount(), null, "活动预存发放");

        markRechargeGiftLevel(order, activity.getId(), order.getLevelId());
    }

    /**
     * 预存已入账但未产生额度时，给门店和厂家各留一条站内通知，便于对账时排查。
     */
    private void notifyMissed(RechargeOrder order, String reason) {
        try {
            String content = "预存单 " + order.getOrderNo() + " 已入账 "
                    + (order.getAmount() / 100) + " 元，但未生成买赠额度：" + reason;
            noticeService.notifyStore(order.getStoreId(), "预存未生成买赠额度", content,
                    "GIFT_QUOTA", order.getOrderNo(), null);
            noticeService.notifyAdmins("预存未生成买赠额度", content, "GIFT_QUOTA", order.getOrderNo());
        } catch (Exception e) {
            log.warn("额度未命中通知发送失败：orderNo={} err={}", order.getOrderNo(), e.toString());
        }
    }

    private void markRechargeGiftLevel(RechargeOrder order, Long activityId, Long giftLevelId) {
        RechargeOrder patch = new RechargeOrder();
        patch.setId(order.getId());
        patch.setActivityId(activityId);
        patch.setGiftLevelId(giftLevelId);
        rechargeOrderMapper.updateById(patch);
        order.setActivityId(activityId);
        order.setGiftLevelId(giftLevelId);
    }

    /**
     * 下单核销：按额度获得时间先进先出，返回各档位实际抵扣金额。
     */
    @Transactional
    public QuotaConsumption consume(Long storeId, long depositAmount, String orderNo) {
        if (depositAmount <= 0) {
            return QuotaConsumption.empty();
        }
        Map<Long, Long> existingByLevel = existingUsageByLevel(storeId, orderNo);
        if (!existingByLevel.isEmpty()) {
            return new QuotaConsumption(existingByLevel, existingByLevel.values().stream()
                    .mapToLong(Long::longValue).sum());
        }

        List<GiftQuota> candidates = giftQuotaMapper.selectList(Wrappers.<GiftQuota>lambdaQuery()
                .eq(GiftQuota::getStoreId, storeId)
                .eq(GiftQuota::getStatus, GiftQuota.STATUS_VALID)
                .gt(GiftQuota::getRemainingAmount, 0)
                .orderByAsc(GiftQuota::getCreatedAt)
                .orderByAsc(GiftQuota::getId));

        long left = depositAmount;
        Map<Long, Long> paidByLevel = new LinkedHashMap<>();
        for (GiftQuota candidate : candidates) {
            if (left <= 0) {
                break;
            }
            // 只锁定具体额度行，避免空范围加锁导致与预存发放互相阻塞。
            GiftQuota quota = giftQuotaMapper.selectOne(Wrappers.<GiftQuota>lambdaQuery()
                    .eq(GiftQuota::getId, candidate.getId())
                    .last("FOR UPDATE"));
            if (quota == null || !Integer.valueOf(GiftQuota.STATUS_VALID).equals(quota.getStatus())
                    || quota.getRemainingAmount() == null || quota.getRemainingAmount() <= 0) {
                continue;
            }
            long take = Math.min(left, quota.getRemainingAmount());
            if (take <= 0) {
                continue;
            }
            long usedAfter = quota.getUsedAmount() + take;
            long remainingAfter = quota.getRemainingAmount() - take;
            if (!insertLog(quota, GiftQuotaLog.TYPE_USE, orderNo, take, remainingAfter,
                    null, "下单核销活动额度")) {
                continue;
            }
            quota.setUsedAmount(usedAfter);
            quota.setRemainingAmount(remainingAfter);
            quota.setVersion(quota.getVersion() == null ? 1 : quota.getVersion() + 1);
            giftQuotaMapper.updateById(quota);

            paidByLevel.merge(quota.getLevelId(), take, Long::sum);
            left -= take;
        }
        return new QuotaConsumption(paidByLevel, depositAmount - left);
    }

    /**
     * 订单取消/超时/取消退款通过时退回已核销额度；已作废额度不再恢复。
     */
    @Transactional
    public void restore(String orderNo) {
        if (StrUtil.isBlank(orderNo)) {
            return;
        }
        List<GiftQuotaLog> usages = giftQuotaLogMapper.selectList(Wrappers.<GiftQuotaLog>lambdaQuery()
                .eq(GiftQuotaLog::getType, GiftQuotaLog.TYPE_USE)
                .eq(GiftQuotaLog::getOrderNo, orderNo)
                .orderByAsc(GiftQuotaLog::getQuotaId));
        for (GiftQuotaLog usage : usages) {
            GiftQuota quota = giftQuotaMapper.selectOne(Wrappers.<GiftQuota>lambdaQuery()
                    .eq(GiftQuota::getId, usage.getQuotaId())
                    .last("FOR UPDATE"));
            if (quota == null || !Integer.valueOf(GiftQuota.STATUS_VALID).equals(quota.getStatus())) {
                continue;
            }
            Long restored = giftQuotaLogMapper.selectCount(Wrappers.<GiftQuotaLog>lambdaQuery()
                    .eq(GiftQuotaLog::getQuotaId, quota.getId())
                    .eq(GiftQuotaLog::getType, GiftQuotaLog.TYPE_RESTORE)
                    .eq(GiftQuotaLog::getOrderNo, orderNo));
            if (restored != null && restored > 0) {
                continue;
            }
            long amount = usage.getAmount() == null ? 0L : usage.getAmount();
            if (amount <= 0 || quota.getUsedAmount() < amount) {
                log.warn("活动额度退回金额异常：quotaId={} orderNo={} amount={} used={}",
                        quota.getId(), orderNo, amount, quota.getUsedAmount());
                continue;
            }
            long remainingAfter = quota.getRemainingAmount() + amount;
            if (!insertLog(quota, GiftQuotaLog.TYPE_RESTORE, orderNo, amount, remainingAfter,
                    null, "订单取消退回活动额度")) {
                continue;
            }
            quota.setUsedAmount(quota.getUsedAmount() - amount);
            quota.setRemainingAmount(remainingAfter);
            quota.setVersion(quota.getVersion() == null ? 1 : quota.getVersion() + 1);
            giftQuotaMapper.updateById(quota);
        }
    }

    /**
     * 活动预存单退款：未使用额度作废，已使用部分不追溯。
     */
    @Transactional
    public void voidBySourceNo(String sourceNo, Long operatorId, String remark) {
        if (StrUtil.isBlank(sourceNo)) {
            return;
        }
        GiftQuota quota = giftQuotaMapper.selectOne(Wrappers.<GiftQuota>lambdaQuery()
                .eq(GiftQuota::getSourceNo, sourceNo)
                .last("FOR UPDATE"));
        voidQuota(quota, operatorId, remark);
    }

    @Transactional
    public void voidById(Long id, Long operatorId, String remark) {
        if (id == null) {
            return;
        }
        GiftQuota quota = giftQuotaMapper.selectOne(Wrappers.<GiftQuota>lambdaQuery()
                .eq(GiftQuota::getId, id)
                .last("FOR UPDATE"));
        voidQuota(quota, operatorId, remark);
    }

    private void voidQuota(GiftQuota quota, Long operatorId, String remark) {
        if (quota == null || !Integer.valueOf(GiftQuota.STATUS_VALID).equals(quota.getStatus())) {
            return;
        }
        long remaining = quota.getRemainingAmount() == null ? 0L : quota.getRemainingAmount();
        if (!insertLog(quota, GiftQuotaLog.TYPE_VOID, quota.getSourceNo(), remaining, 0L,
                operatorId, StrUtil.blankToDefault(remark, "预存退款作废未使用额度"))) {
            return;
        }
        quota.setStatus(GiftQuota.STATUS_VOID);
        quota.setRemainingAmount(0L);
        quota.setVersion(quota.getVersion() == null ? 1 : quota.getVersion() + 1);
        giftQuotaMapper.updateById(quota);
    }

    public List<GiftQuota> validQuotas(Long storeId) {
        return giftQuotaMapper.selectList(Wrappers.<GiftQuota>lambdaQuery()
                .eq(GiftQuota::getStoreId, storeId)
                .eq(GiftQuota::getStatus, GiftQuota.STATUS_VALID)
                .gt(GiftQuota::getRemainingAmount, 0)
                .orderByAsc(GiftQuota::getCreatedAt)
                .orderByAsc(GiftQuota::getId));
    }

    /**
     * 门店各档位剩余可赠额度。
     */
    public Map<Long, Long> remainingByLevel(Long storeId) {
        Map<Long, Long> result = new LinkedHashMap<>();
        for (GiftQuota quota : validQuotas(storeId)) {
            result.merge(quota.getLevelId(), quota.getRemainingAmount(), Long::sum);
        }
        return result;
    }

    public long remainingAmount(Long storeId) {
        return validQuotas(storeId).stream()
                .mapToLong(quota -> quota.getRemainingAmount() == null ? 0L : quota.getRemainingAmount())
                .sum();
    }

    /**
     * 门店当前最早获得的可用额度档位，用于商品页买赠规则展示与预估（下单按先进先出核销）。
     */
    public Long firstQuotaLevel(Long storeId) {
        List<GiftQuota> quotas = validQuotas(storeId);
        return quotas.isEmpty() ? null : quotas.get(0).getLevelId();
    }

    private RechargeActivity findActivityAt(LocalDateTime at, boolean includeInactive) {
        return rechargeActivityMapper.selectOne(Wrappers.<RechargeActivity>lambdaQuery()
                .eq(!includeInactive, RechargeActivity::getStatus, 1)
                .and(w -> w.isNull(RechargeActivity::getStartTime)
                        .or().le(RechargeActivity::getStartTime, at))
                .and(w -> w.isNull(RechargeActivity::getEndTime)
                        .or().ge(RechargeActivity::getEndTime, at))
                .orderByDesc(RechargeActivity::getStartTime)
                .last("limit 1"));
    }

    private Map<Long, Long> existingUsageByLevel(Long storeId, String orderNo) {
        List<GiftQuotaLog> existing = giftQuotaLogMapper.selectList(Wrappers.<GiftQuotaLog>lambdaQuery()
                .eq(GiftQuotaLog::getStoreId, storeId)
                .eq(GiftQuotaLog::getType, GiftQuotaLog.TYPE_USE)
                .eq(GiftQuotaLog::getOrderNo, orderNo));
        Map<Long, Long> byLevel = new LinkedHashMap<>();
        for (GiftQuotaLog usage : existing) {
            GiftQuota quota = giftQuotaMapper.selectById(usage.getQuotaId());
            if (quota != null) {
                byLevel.merge(quota.getLevelId(), usage.getAmount(), Long::sum);
            }
        }
        return byLevel;
    }

    private boolean insertLog(GiftQuota quota, String type, String orderNo, long amount,
                              long balanceAfter, Long operatorId, String remark) {
        GiftQuotaLog entry = new GiftQuotaLog();
        entry.setQuotaId(quota.getId());
        entry.setStoreId(quota.getStoreId());
        entry.setOrderNo(StrUtil.nullToEmpty(orderNo));
        entry.setType(type);
        entry.setAmount(amount);
        entry.setBalanceAfter(balanceAfter);
        entry.setOperatorId(operatorId);
        entry.setRemark(remark);
        try {
            giftQuotaLogMapper.insert(entry);
            return true;
        } catch (DuplicateKeyException e) {
            log.warn("活动额度流水重复，忽略：quotaId={} type={} orderNo={}",
                    quota.getId(), type, orderNo);
            return false;
        }
    }

    public record QuotaConsumption(Map<Long, Long> paidByLevel, long totalPaid) {
        public static QuotaConsumption empty() {
            return new QuotaConsumption(Map.of(), 0L);
        }
    }
}

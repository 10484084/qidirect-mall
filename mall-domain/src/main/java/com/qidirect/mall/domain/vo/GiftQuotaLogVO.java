package com.qidirect.mall.domain.vo;

import java.time.LocalDateTime;

/**
 * 活动额度流水视图。
 */
public record GiftQuotaLogVO(
        Long id,
        Long quotaId,
        String orderNo,
        String type,
        Long amount,
        Long balanceAfter,
        Long operatorId,
        String remark,
        LocalDateTime createdAt) {
}

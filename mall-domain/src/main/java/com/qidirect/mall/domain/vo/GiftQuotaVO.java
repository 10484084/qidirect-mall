package com.qidirect.mall.domain.vo;

import java.time.LocalDateTime;

/**
 * 活动预存额度台账视图。
 */
public record GiftQuotaVO(
        Long id,
        Long storeId,
        String storeName,
        Long activityId,
        String activityTitle,
        Long levelId,
        String levelName,
        String sourceNo,
        Long totalAmount,
        Long usedAmount,
        Long remainingAmount,
        Integer status,
        LocalDateTime createdAt) {
}

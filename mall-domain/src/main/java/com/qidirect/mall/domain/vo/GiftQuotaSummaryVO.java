package com.qidirect.mall.domain.vo;

/**
 * 门店端活动可赠额度汇总，按档位展示。
 */
public record GiftQuotaSummaryVO(
        Long levelId,
        String levelName,
        Long totalAmount,
        Long usedAmount,
        Long remainingAmount) {
}

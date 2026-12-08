package com.qidirect.mall.domain.vo;

import java.time.LocalDateTime;
import java.util.List;

/**
 * 订货会活动配置视图。
 */
public record RechargeActivityVO(
        Long id,
        String title,
        LocalDateTime startTime,
        LocalDateTime endTime,
        Integer status,
        LocalDateTime createdAt,
        List<TierVO> tiers) {

    public record TierVO(Long levelId, String levelName, Long levelFee, Long requiredAmount) {
    }
}

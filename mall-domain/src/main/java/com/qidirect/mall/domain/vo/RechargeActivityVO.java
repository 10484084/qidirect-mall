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
        /** 按时间计算的阶段：PENDING 未开始 / RUNNING 进行中 / EXPIRED 已过期 / DISABLED 已停用 */
        String phase,
        LocalDateTime createdAt,
        List<TierVO> tiers) {

    public record TierVO(Long levelId, String levelName, Long levelFee, Long requiredAmount) {
    }
}

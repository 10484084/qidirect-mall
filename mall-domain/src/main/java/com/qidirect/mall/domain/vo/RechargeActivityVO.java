package com.qidirect.mall.domain.vo;

import java.time.LocalDateTime;

/**
 * 订货会活动配置视图。门槛为单一金额（分），达到即计入活动余额。
 */
public record RechargeActivityVO(
        Long id,
        String title,
        Long minAmount,
        LocalDateTime startTime,
        LocalDateTime endTime,
        Integer status,
        /** 按时间计算的阶段：PENDING 未开始 / RUNNING 进行中 / EXPIRED 已过期 / DISABLED 已停用 */
        String phase,
        LocalDateTime createdAt) {
}

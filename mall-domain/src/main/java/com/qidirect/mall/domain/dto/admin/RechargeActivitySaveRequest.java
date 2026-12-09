package com.qidirect.mall.domain.dto.admin;

import jakarta.validation.constraints.NotBlank;

import java.time.LocalDateTime;

/**
 * 订货会活动保存：统一时间段 + 单一活动门槛。
 * 预存金额达到 minAmount 即计入活动余额（享买赠），不再按档位区分门槛。
 */
public record RechargeActivitySaveRequest(
        @NotBlank String title,
        LocalDateTime startTime,
        LocalDateTime endTime,
        Integer status,
        /* 活动门槛（分），0 或 null 表示不设门槛 */
        Long minAmount) {
}

package com.qidirect.mall.domain.dto.admin;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;

import java.time.LocalDateTime;
import java.util.List;

/**
 * 订货会活动保存：统一时间段 + 各档位活动预存门槛。
 */
public record RechargeActivitySaveRequest(
        @NotBlank String title,
        LocalDateTime startTime,
        LocalDateTime endTime,
        Integer status,
        @Valid List<Tier> tiers) {

    public record Tier(@NotNull Long levelId, Long requiredAmount) {
    }
}

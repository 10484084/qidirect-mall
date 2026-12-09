package com.qidirect.mall.domain.dto.store;

import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotNull;

/**
 * 加入购物车。同一规格重复加入会累加数量。
 * 单次与累计数量都有上限，避免金额计算溢出。
 */
public record CartAddRequest(
        @NotNull Long skuId,
        @NotNull @Min(1) @Max(99999) Integer qty) {
}

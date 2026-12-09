package com.qidirect.mall.domain.dto.store;

import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.NotNull;

/**
 * 修改购物车数量，qty <= 0 表示删除该行；上限防止金额计算溢出。
 */
public record CartQtyRequest(
        @NotNull @Max(99999) Integer qty) {
}

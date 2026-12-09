package com.qidirect.mall.domain.dto.store;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.util.List;

/**
 * 购物车结算下单。门店可分别选择是否使用活动余额与常规余额，
 * 按「活动余额 → 常规余额 → 在线支付」顺序抵扣，剩余金额生成在线支付单。
 */
public record OrderCreateRequest(
        @NotEmpty(message = "请选择结算商品") List<Long> cartItemIds,
        @NotBlank @Size(max = 32) String receiverName,
        @NotBlank @Pattern(regexp = "^1[3-9]\\d{9}$", message = "手机号格式不正确") String receiverPhone,
        @NotBlank @Size(max = 255) String receiverAddr,
        Boolean useActivityBalance,
        Boolean useNormalBalance) {

    /** 未显式指定时默认使用活动余额，与历史行为保持一致。 */
    public boolean activityEnabled() {
        return useActivityBalance == null || useActivityBalance;
    }

    /** 未显式指定时默认使用常规余额，与历史行为保持一致。 */
    public boolean normalEnabled() {
        return useNormalBalance == null || useNormalBalance;
    }
}

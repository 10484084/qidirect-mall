package com.qidirect.mall.domain.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

/**
 * 订单明细。赠品行 is_gift=1、price=0，不计订单金额。
 */
@Data
@TableName("order_item")
public class OrderItem {

    @TableId(type = IdType.AUTO)
    private Long id;

    private Long orderId;

    private Long productId;

    private Long skuId;

    private String specName;

    private Long price;

    /** 本行分摊的活动额度金额 */
    private Long activityAmount;

    private Integer qty;

    private Integer isGift;

    /** 赠品来源活动档位 */
    private Long giftLevelId;
}

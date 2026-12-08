package com.qidirect.mall.domain.entity;

import com.baomidou.mybatisplus.annotation.FieldStrategy;
import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

/**
 * 订货会活动预存额度：每次活动期内的预存生成一条，永久有效直到核销或作废。
 */
@Data
@TableName("gift_quota")
public class GiftQuota {

    public static final int STATUS_VALID = 1;
    public static final int STATUS_VOID = 2;

    @TableId(type = IdType.AUTO)
    private Long id;

    private Long storeId;

    private Long activityId;

    /** 本次预存匹配到的赠品档位 */
    private Long levelId;

    /** 来源预存单号 */
    private String sourceNo;

    private Long totalAmount;

    private Long usedAmount;

    private Long remainingAmount;

    /** 1 有效，2 作废 */
    private Integer status;

    private Integer version;

    @TableField(insertStrategy = FieldStrategy.NEVER, updateStrategy = FieldStrategy.NEVER)
    private LocalDateTime createdAt;

    @TableField(insertStrategy = FieldStrategy.NEVER, updateStrategy = FieldStrategy.NEVER)
    private LocalDateTime updatedAt;
}

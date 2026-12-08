package com.qidirect.mall.domain.entity;

import com.baomidou.mybatisplus.annotation.FieldStrategy;
import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

/**
 * 活动预存额度流水：GRANT 发放、USE 核销、RESTORE 退回、VOID 作废。
 */
@Data
@TableName("gift_quota_log")
public class GiftQuotaLog {

    public static final String TYPE_GRANT = "GRANT";
    public static final String TYPE_USE = "USE";
    public static final String TYPE_RESTORE = "RESTORE";
    public static final String TYPE_VOID = "VOID";

    @TableId(type = IdType.AUTO)
    private Long id;

    private Long quotaId;

    private Long storeId;

    /** 关联订单号或预存单号 */
    private String orderNo;

    private String type;

    private Long amount;

    private Long balanceAfter;

    private Long operatorId;

    private String remark;

    @TableField(insertStrategy = FieldStrategy.NEVER, updateStrategy = FieldStrategy.NEVER)
    private LocalDateTime createdAt;
}

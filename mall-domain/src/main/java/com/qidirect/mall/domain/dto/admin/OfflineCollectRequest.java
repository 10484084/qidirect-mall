package com.qidirect.mall.domain.dto.admin;

import jakarta.validation.constraints.NotNull;
import java.util.List;

/**
 * 已开通门店线下收款：先选业务类型。
 * UPGRADE 升级补差：金额由操作员按实收填写（可与档位差额不同），档位与已缴对价按目标档位费置位。
 * RECHARGE 普通预存：金额手动输入，按金额自动匹配档位，活动期内计入活动余额。
 */
public record OfflineCollectRequest(
        @NotNull Long storeId,
        String bizType,
        Long levelId,
        Long amount,
        @NotNull Integer offlineMethod,
        java.time.LocalDateTime receivedAt,
        List<String> proofImages,
        String remark) {
}

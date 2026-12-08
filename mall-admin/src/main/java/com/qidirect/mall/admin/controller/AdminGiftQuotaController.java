package com.qidirect.mall.admin.controller;

import com.qidirect.mall.common.api.ApiResponse;
import com.qidirect.mall.common.api.PageResult;
import com.qidirect.mall.domain.vo.GiftQuotaLogVO;
import com.qidirect.mall.domain.vo.GiftQuotaVO;
import com.qidirect.mall.infra.security.SecurityUtils;
import com.qidirect.mall.infra.service.GiftQuotaQueryService;
import lombok.RequiredArgsConstructor;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

/**
 * 后台订货会活动额度台账与流水。
 */
@RestController
@RequestMapping("/gift-quotas")
@RequiredArgsConstructor
public class AdminGiftQuotaController {

    private final GiftQuotaQueryService giftQuotaQueryService;

    @GetMapping
    public ApiResponse<PageResult<GiftQuotaVO>> page(
            @RequestParam(required = false) Long storeId,
            @RequestParam(required = false) Long activityId,
            @RequestParam(required = false) Long levelId,
            @RequestParam(required = false) Integer status,
            @RequestParam(defaultValue = "1") long page,
            @RequestParam(defaultValue = "20") long size) {
        return ApiResponse.ok(giftQuotaQueryService.adminPage(storeId, activityId, levelId,
                status, page, size));
    }

    @GetMapping("/{id}/logs")
    public ApiResponse<List<GiftQuotaLogVO>> logs(@PathVariable Long id) {
        return ApiResponse.ok(giftQuotaQueryService.logs(id));
    }

    @PostMapping("/{id}/void")
    @PreAuthorize("@perm.has('finance:abnormal')")
    public ApiResponse<Void> voidQuota(@PathVariable Long id,
                                       @RequestParam(required = false) String remark) {
        giftQuotaQueryService.voidQuota(id, SecurityUtils.currentUserId(), remark);
        return ApiResponse.ok();
    }
}

package com.qidirect.mall.api.controller;

import com.qidirect.mall.common.api.ApiResponse;
import com.qidirect.mall.domain.vo.GiftQuotaSummaryVO;
import com.qidirect.mall.infra.security.SecurityUtils;
import com.qidirect.mall.infra.service.GiftQuotaQueryService;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

/**
 * 门店端订货会活动可赠额度。
 */
@RestController
@RequestMapping("/gift-quotas")
@RequiredArgsConstructor
public class GiftQuotaController {

    private final GiftQuotaQueryService giftQuotaQueryService;

    @GetMapping
    public ApiResponse<List<GiftQuotaSummaryVO>> summary() {
        return ApiResponse.ok(giftQuotaQueryService.storeSummary(SecurityUtils.currentStoreId()));
    }
}

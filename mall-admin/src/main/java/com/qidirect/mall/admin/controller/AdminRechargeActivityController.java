package com.qidirect.mall.admin.controller;

import com.qidirect.mall.common.api.ApiResponse;
import com.qidirect.mall.domain.dto.admin.RechargeActivitySaveRequest;
import com.qidirect.mall.domain.vo.RechargeActivityVO;
import com.qidirect.mall.infra.service.RechargeActivityService;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

/**
 * 后台订货会活动：统一时间段、档位预存门槛、启用/停用。
 */
@RestController
@RequestMapping("/recharge-activities")
@RequiredArgsConstructor
public class AdminRechargeActivityController {

    private final RechargeActivityService rechargeActivityService;

    @GetMapping
    public ApiResponse<List<RechargeActivityVO>> list() {
        return ApiResponse.ok(rechargeActivityService.list());
    }

    @GetMapping("/{id}")
    public ApiResponse<RechargeActivityVO> detail(@PathVariable Long id) {
        return ApiResponse.ok(rechargeActivityService.detail(id));
    }

    @PostMapping
    @PreAuthorize("@perm.has('purchase:collect')")
    public ApiResponse<RechargeActivityVO> create(@Valid @RequestBody RechargeActivitySaveRequest request) {
        return ApiResponse.ok(rechargeActivityService.create(request));
    }

    @PutMapping("/{id}")
    @PreAuthorize("@perm.has('purchase:collect')")
    public ApiResponse<RechargeActivityVO> update(@PathVariable Long id,
                                                  @Valid @RequestBody RechargeActivitySaveRequest request) {
        return ApiResponse.ok(rechargeActivityService.update(id, request));
    }

    @PutMapping("/{id}/status")
    @PreAuthorize("@perm.has('purchase:collect')")
    public ApiResponse<RechargeActivityVO> setStatus(@PathVariable Long id,
                                                     @RequestParam boolean enabled) {
        return ApiResponse.ok(rechargeActivityService.setStatus(id, enabled));
    }
}

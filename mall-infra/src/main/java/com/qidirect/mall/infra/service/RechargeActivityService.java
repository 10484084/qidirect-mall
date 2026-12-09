package com.qidirect.mall.infra.service;

import cn.hutool.core.util.StrUtil;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.qidirect.mall.common.exception.BizException;
import com.qidirect.mall.common.exception.ErrorCode;
import com.qidirect.mall.domain.dto.admin.RechargeActivitySaveRequest;
import com.qidirect.mall.domain.entity.RechargeActivity;
import com.qidirect.mall.domain.entity.RechargeActivityTier;
import com.qidirect.mall.domain.entity.StoreLevel;
import com.qidirect.mall.domain.vo.RechargeActivityVO;
import com.qidirect.mall.infra.mapper.RechargeActivityMapper;
import com.qidirect.mall.infra.mapper.RechargeActivityTierMapper;
import com.qidirect.mall.infra.mapper.StoreLevelMapper;
import lombok.RequiredArgsConstructor;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.List;

/**
 * 订货会活动配置：统一时间段，各档位配置活动预存门槛；同一时间只允许一个启用活动。
 */
@Service
@RequiredArgsConstructor
public class RechargeActivityService {

    private final RechargeActivityMapper rechargeActivityMapper;
    private final RechargeActivityTierMapper rechargeActivityTierMapper;
    private final StoreLevelMapper storeLevelMapper;

    public List<RechargeActivityVO> list() {
        return rechargeActivityMapper.selectList(Wrappers.<RechargeActivity>lambdaQuery()
                        .orderByDesc(RechargeActivity::getId))
                .stream().map(this::toVO).toList();
    }

    public RechargeActivityVO detail(Long id) {
        return toVO(requireActivity(id));
    }

    /**
     * 当前启用且处于时间段内的活动，供门店端展示。
     */
    public RechargeActivityVO active() {
        LocalDateTime now = LocalDateTime.now();
        RechargeActivity activity = rechargeActivityMapper.selectOne(Wrappers.<RechargeActivity>lambdaQuery()
                .eq(RechargeActivity::getStatus, 1)
                .and(w -> w.isNull(RechargeActivity::getStartTime)
                        .or().le(RechargeActivity::getStartTime, now))
                .and(w -> w.isNull(RechargeActivity::getEndTime)
                        .or().ge(RechargeActivity::getEndTime, now))
                .last("limit 1"));
        return activity == null ? null : toVO(activity);
    }

    @Transactional
    public RechargeActivityVO create(RechargeActivitySaveRequest request) {
        // 全局只有一个订货会活动：已存在时直接拒绝，引导用户去编辑
        if (rechargeActivityMapper.selectCount(null) > 0) {
            throw new BizException(ErrorCode.PARAM_ERROR.getCode(),
                    "订货会活动已存在，请直接编辑现有活动，无需新建");
        }
        return save(null, request);
    }

    @Transactional
    public RechargeActivityVO update(Long id, RechargeActivitySaveRequest request) {
        return save(id, request);
    }

    @Transactional
    public RechargeActivityVO setStatus(Long id, boolean enabled) {
        RechargeActivity activity = requireActivity(id);
        if (enabled) {
            validateTimes(activity.getStartTime(), activity.getEndTime());
            // 已过结束时间的活动不允许启用，请先延长结束时间
            if (activity.getEndTime() != null && LocalDateTime.now().isAfter(activity.getEndTime())) {
                throw new BizException(ErrorCode.PARAM_ERROR.getCode(),
                        "活动已于 " + activity.getEndTime() + " 结束，无法启用；请先编辑并延长结束时间");
            }
            activity.setStatus(1);
        } else {
            activity.setStatus(0);
        }
        try {
            rechargeActivityMapper.updateById(activity);
        } catch (DuplicateKeyException e) {
            throw new BizException(ErrorCode.PARAM_ERROR.getCode(), "已有启用的订货会活动，请先停用");
        }
        return toVO(requireActivity(id));
    }

    private RechargeActivityVO save(Long id, RechargeActivitySaveRequest request) {
        validateTimes(request.startTime(), request.endTime());
        int status = request.status() == null ? 0 : request.status();
        if (status != 0 && status != 1) {
            throw new BizException(ErrorCode.PARAM_ERROR.getCode(), "活动状态不正确");
        }
        if (status == 1) {
            validateTimes(request.startTime(), request.endTime());
        }
        RechargeActivity activity = id == null ? new RechargeActivity() : requireActivity(id);
        activity.setTitle(request.title().trim());
        activity.setStartTime(request.startTime());
        activity.setEndTime(request.endTime());
        activity.setStatus(status);
        try {
            if (id == null) {
                rechargeActivityMapper.insert(activity);
            } else {
                rechargeActivityMapper.updateById(activity);
            }
        } catch (DuplicateKeyException e) {
            throw new BizException(ErrorCode.PARAM_ERROR.getCode(), "已有启用的订货会活动，请先停用");
        }

        rechargeActivityTierMapper.delete(Wrappers.<RechargeActivityTier>lambdaQuery()
                .eq(RechargeActivityTier::getActivityId, activity.getId()));
        if (request.tiers() != null) {
            java.util.Set<Long> seenLevels = new java.util.HashSet<>();
            for (RechargeActivitySaveRequest.Tier tier : request.tiers()) {
                if (!seenLevels.add(tier.levelId())) {
                    throw new BizException(ErrorCode.PARAM_ERROR.getCode(),
                            "同一档位不能重复配置");
                }
                StoreLevel level = storeLevelMapper.selectById(tier.levelId());
                if (level == null) {
                    throw new BizException(ErrorCode.NOT_FOUND.getCode(), "档位不存在：" + tier.levelId());
                }
                if (level.getHasGift() == null || level.getHasGift() != 1) {
                    throw new BizException(ErrorCode.PARAM_ERROR.getCode(),
                            "档位「" + level.getName() + "」未开启买赠权益，请先在档位设置中开启");
                }
                RechargeActivityTier entity = new RechargeActivityTier();
                entity.setActivityId(activity.getId());
                entity.setLevelId(tier.levelId());
                entity.setRequiredAmount(tier.requiredAmount() == null || tier.requiredAmount() < 0
                        ? 0L : tier.requiredAmount());
                rechargeActivityTierMapper.insert(entity);
            }
        }
        return toVO(requireActivity(activity.getId()));
    }

    private void validateTimes(LocalDateTime startTime, LocalDateTime endTime) {
        if (startTime == null || endTime == null) {
            throw new BizException(ErrorCode.PARAM_ERROR.getCode(), "请选择活动开始和结束时间");
        }
        if (!startTime.isBefore(endTime)) {
            throw new BizException(ErrorCode.PARAM_ERROR.getCode(), "活动开始时间必须早于结束时间");
        }
    }

    /**
     * 活动时间段不允许重叠，避免同一笔预存命中多个活动。
     */


    private RechargeActivity requireActivity(Long id) {
        RechargeActivity activity = rechargeActivityMapper.selectById(id);
        if (activity == null) {
            throw new BizException(ErrorCode.NOT_FOUND.getCode(), "订货会活动不存在");
        }
        return activity;
    }

    private RechargeActivityVO toVO(RechargeActivity activity) {
        List<RechargeActivityVO.TierVO> tiers = rechargeActivityTierMapper.selectList(
                        Wrappers.<RechargeActivityTier>lambdaQuery()
                                .eq(RechargeActivityTier::getActivityId, activity.getId())
                                .orderByAsc(RechargeActivityTier::getLevelId))
                .stream().map(tier -> {
                    StoreLevel level = storeLevelMapper.selectById(tier.getLevelId());
                    return new RechargeActivityVO.TierVO(tier.getLevelId(),
                            level == null ? StrUtil.EMPTY : level.getName(),
                            level == null ? 0L : level.getFee(),
                            tier.getRequiredAmount() == null ? 0L : tier.getRequiredAmount());
                }).toList();
        return new RechargeActivityVO(activity.getId(), activity.getTitle(),
                activity.getStartTime(), activity.getEndTime(), activity.getStatus(),
                phaseOf(activity), activity.getCreatedAt(), tiers);
    }

    /**
     * 活动阶段：以时间判定为主，status=0 视为停用优先。
     */
    public static String phaseOf(RechargeActivity activity) {
        if (activity.getStatus() == null || activity.getStatus() != 1) {
            return "DISABLED";
        }
        LocalDateTime now = LocalDateTime.now();
        if (activity.getStartTime() != null && now.isBefore(activity.getStartTime())) {
            return "PENDING";
        }
        if (activity.getEndTime() != null && now.isAfter(activity.getEndTime())) {
            return "EXPIRED";
        }
        return "RUNNING";
    }
}

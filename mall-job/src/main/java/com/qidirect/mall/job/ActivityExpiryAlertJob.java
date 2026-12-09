package com.qidirect.mall.job;

import com.qidirect.mall.domain.vo.RechargeActivityVO;
import com.qidirect.mall.infra.service.NoticeService;
import com.qidirect.mall.infra.service.RechargeActivityService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.time.Duration;
import java.time.LocalDateTime;

/**
 * 订货会活动到期提醒：每天 09:00 检查，剩余不足 6 小时时给厂家发一次站内通知。
 *
 * 提醒幂等由 bizNo 保证：同一活动只提醒一次，避免每天重复打扰。
 */
@Component
public class ActivityExpiryAlertJob {

    private static final Logger log = LoggerFactory.getLogger(ActivityExpiryAlertJob.class);

    /** 提前提醒小时数：剩余不足 6 小时时提醒 */
    private static final int AHEAD_HOURS = 6;

    private final RechargeActivityService rechargeActivityService;
    private final NoticeService noticeService;

    public ActivityExpiryAlertJob(RechargeActivityService rechargeActivityService,
                                  NoticeService noticeService) {
        this.rechargeActivityService = rechargeActivityService;
        this.noticeService = noticeService;
    }

    @Scheduled(cron = "${activity.expiry-alert-cron:0 0 9 * * *}")
    public void alertExpiringActivity() {
        RechargeActivityVO activity = rechargeActivityService.active();
        if (activity == null || activity.endTime() == null) {
            log.info("订货会活动到期检查：当前无进行中活动");
            return;
        }
        LocalDateTime now = LocalDateTime.now();
        long remainMinutes = Duration.between(now, activity.endTime()).toMinutes();
        if (remainMinutes <= 0) {
            log.info("订货会活动到期检查：活动「{}」已结束", activity.title());
            return;
        }
        if (remainMinutes > AHEAD_HOURS * 60L) {
            log.info("订货会活动到期检查：活动「{}」剩余 {} 小时，未到提醒时间",
                    activity.title(), remainMinutes / 60);
            return;
        }
        long remainHours = Math.max(1, remainMinutes / 60);
        String bizNo = "ACT_EXPIRE_" + activity.id();
        if (noticeService.existsByBizNo("ACTIVITY", bizNo)) {
            log.info("订货会活动到期提醒已发过，跳过：activityId={}", activity.id());
            return;
        }
        try {
            noticeService.notifyAdmins("订货会活动即将到期",
                    "活动「" + activity.title() + "」将于 " + activity.endTime()
                            + " 结束，剩余约 " + remainHours + " 小时。"
                            + "到期后新预存不再生成买赠额度，已发放额度仍然有效。"
                            + "如需继续，请在「交易 → 订货会活动」中修改结束时间。",
                    "ACTIVITY", bizNo);
            log.info("订货会活动到期提醒已发送：activityId={} title={} 剩余{}小时",
                    activity.id(), activity.title(), remainHours);
        } catch (Exception e) {
            log.warn("订货会活动到期提醒发送失败：activityId={} err={}", activity.id(), e.toString());
        }
    }
}

-- ============================================================
-- 移除买赠额度层：活动余额（wallet.activity_balance）成为唯一真相
-- 买赠改为「活动余额全额付清 + 当前生效规则」直接计算，不再核销额度。
-- 业务规则：充值金额不允许退款；活动余额只要 > 0 即享买赠，不分活动期；
--           多期活动共用同一余额池。
-- 幂等：可重复执行
-- ============================================================

DROP TABLE IF EXISTS `gift_quota_log`;
DROP TABLE IF EXISTS `gift_quota`;

-- 买赠已去档位化，以下两列不再有写入方
SET @col := (SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'recharge_order' AND COLUMN_NAME = 'gift_level_id');
SET @sql := IF(@col > 0,
  'ALTER TABLE `recharge_order` DROP COLUMN `gift_level_id`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @col := (SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'order_item' AND COLUMN_NAME = 'gift_level_id');
SET @sql := IF(@col > 0,
  'ALTER TABLE `order_item` DROP COLUMN `gift_level_id`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

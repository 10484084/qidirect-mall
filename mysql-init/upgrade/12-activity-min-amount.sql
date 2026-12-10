-- ============================================================
-- 活动门槛简化：按档位配置改为全店统一金额
-- 背景：买赠已全局化（按商品走），额度层已删除，门槛只需一个数字。
-- 原 recharge_activity_tier 表中的多档位门槛只有最小值生效，属于冗余配置。
-- 幂等：可重复执行
-- ============================================================

-- 1. 活动门槛字段
SET @col := (SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'recharge_activity' AND COLUMN_NAME = 'min_amount');
SET @sql := IF(@col = 0,
  'ALTER TABLE `recharge_activity` ADD COLUMN `min_amount` BIGINT NOT NULL DEFAULT 0 COMMENT ''活动门槛（分），预存达该值才计入活动余额，0=不设门槛'' AFTER `limit_per_store`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- 2. 迁移：取原各档位配置中的最低门槛作为统一门槛（仅在尚未设置时回填）
SET @tier_exists := (SELECT COUNT(*) FROM information_schema.TABLES
                     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'recharge_activity_tier');
SET @sql := IF(@tier_exists > 0,
  'UPDATE `recharge_activity` a
   SET a.min_amount = COALESCE((
       SELECT MIN(t.required_amount) FROM `recharge_activity_tier` t
       WHERE t.activity_id = a.id AND t.required_amount > 0
   ), 0)
   WHERE a.min_amount = 0',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- 3. 删除已废弃的档位门槛表
DROP TABLE IF EXISTS `recharge_activity_tier`;

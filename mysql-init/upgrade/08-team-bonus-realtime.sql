-- ============================================================
-- v1.2.0 升级脚本：团队奖励实时核算 + 买赠按档位配置
-- 适用：已有 v1.1.0 数据的数据库
-- 执行：mysql -u root -p qidirect_mall < 08-team-bonus-realtime.sql
-- 幂等：可重复执行（先查 information_schema 再 ALTER）
-- ============================================================

-- ---------- 1. 买赠规则增加档位维度 ----------
-- 允许同一商品为不同档位（体验店/旗舰店/服务商）配置不同的买赠规则
-- level_id = 0 表示通用，兼容改造前的存量规则
SET @col := (SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'gift_rule' AND COLUMN_NAME = 'level_id');
SET @sql := IF(@col = 0,
  'ALTER TABLE `gift_rule` ADD COLUMN `level_id` BIGINT UNSIGNED NOT NULL DEFAULT 0 COMMENT ''适用档位，0 为通用'' AFTER `product_id`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- 存量规则原属「5万档（现服务商）」，按当时业务口径归到服务商
UPDATE `gift_rule` SET `level_id` = 3 WHERE `level_id` = 0 AND `enabled` = 1;

-- ---------- 2. 团队奖励记录支持实时补差 ----------
-- 改造前：同店同月仅一条、月末结算
-- 改造后：业绩产生即核算，同店同月可有多条补差记录
SET @col := (SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'performance_bonus' AND COLUMN_NAME = 'biz_no');
SET @sql := IF(@col = 0,
  'ALTER TABLE `performance_bonus` ADD COLUMN `biz_no` VARCHAR(64) NOT NULL DEFAULT '''' COMMENT ''触发本次补差的业绩单号'' AFTER `month`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @col := (SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'performance_bonus' AND COLUMN_NAME = 'prev_amount');
SET @sql := IF(@col = 0,
  'ALTER TABLE `performance_bonus` ADD COLUMN `prev_amount` BIGINT NOT NULL DEFAULT 0 COMMENT ''本次补差前的已发金额'' AFTER `bonus_amount`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @col := (SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'performance_bonus' AND COLUMN_NAME = 'kind');
SET @sql := IF(@col = 0,
  'ALTER TABLE `performance_bonus` ADD COLUMN `kind` TINYINT NOT NULL DEFAULT 0 COMMENT ''0月结 1实时累计 2补差'' AFTER `prev_amount`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- 放开「同店同月唯一」限制：实时补差同月会有多条记录
SET @idx := (SELECT COUNT(*) FROM information_schema.STATISTICS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'performance_bonus'
               AND INDEX_NAME = 'uk_store_month_rev');
SET @sql := IF(@idx > 0,
  'ALTER TABLE `performance_bonus` DROP INDEX `uk_store_month_rev`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @idx := (SELECT COUNT(*) FROM information_schema.STATISTICS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'performance_bonus'
               AND INDEX_NAME = 'idx_store_month');
SET @sql := IF(@idx = 0,
  'ALTER TABLE `performance_bonus` ADD INDEX `idx_store_month` (`store_id`, `month`, `revision_of`)',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- 存量月结记录标记为月结类型
UPDATE `performance_bonus` SET `kind` = 0 WHERE `kind` IS NULL;

-- ---------- 3. 档位改名 ----------
UPDATE `store_level` SET `name` = '体验店' WHERE `name` = '1万档';
UPDATE `store_level` SET `name` = '旗舰店' WHERE `name` = '3万档';
UPDATE `store_level` SET `name` = '服务商' WHERE `name` = '5万档';

-- ---------- 4. 团队业绩阶梯（全额 × 档位比例） ----------
DELETE FROM `performance_rule`;
INSERT INTO `performance_rule` (`min_amount`, `rate`, `sort`, `status`) VALUES
  (5000000,   0.0200, 1, 1),   -- 5万  2%
  (10000000,  0.0300, 2, 1),   -- 10万 3%
  (20000000,  0.0400, 3, 1),   -- 20万 4%
  (30000000,  0.0500, 4, 1),   -- 30万 5%
  (50000000,  0.0600, 5, 1),   -- 50万 6%
  (70000000,  0.0700, 6, 1),   -- 70万 7%
  (100000000, 0.0800, 7, 1),   -- 100万 8%
  (150000000, 0.0900, 8, 1),   -- 150万 9%
  (200000000, 0.1000, 9, 1);   -- 200万 10%

-- ---------- 5. 提现开放日与运费政策 ----------
UPDATE `sys_config` SET `cfg_value` = '1' WHERE `cfg_key` = 'withdraw_days';

INSERT INTO `sys_config` (`cfg_key`, `cfg_value`, `remark`)
SELECT 'free_shipping_threshold', '500000', '包邮门槛（分），满此金额免运费'
WHERE NOT EXISTS (SELECT 1 FROM `sys_config` WHERE `cfg_key` = 'free_shipping_threshold');

-- ============================================================
-- 执行后校验
-- ============================================================
-- SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='performance_bonus';
-- SELECT INDEX_NAME FROM information_schema.STATISTICS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='performance_bonus';
-- SELECT id, name, has_bonus, has_gift FROM store_level ORDER BY sort;
-- SELECT COUNT(*) FROM performance_rule;

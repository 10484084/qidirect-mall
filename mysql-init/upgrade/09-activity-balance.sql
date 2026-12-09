-- ============================================================
-- 活动余额拆分 + 买赠规则全局化
-- 适用：已部署订货会活动的数据库
-- 幂等：可重复执行
-- ============================================================

-- ---------- 1. 钱包拆分为「活动余额 + 常规余额」 ----------
-- 活动余额：活动期预存的钱，带买赠额度，下单时优先扣减
-- 常规余额：非活动期预存 / 开通档位的钱，不产生买赠额度
SET @col := (SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'wallet' AND COLUMN_NAME = 'activity_balance');
SET @sql := IF(@col = 0,
  'ALTER TABLE `wallet` ADD COLUMN `activity_balance` BIGINT NOT NULL DEFAULT 0 COMMENT ''活动余额（分）'' AFTER `deposit_balance`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- ---------- 2. 流水标记余额类型 ----------
SET @col := (SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'wallet_log' AND COLUMN_NAME = 'balance_type');
SET @sql := IF(@col = 0,
  'ALTER TABLE `wallet_log` ADD COLUMN `balance_type` TINYINT NOT NULL DEFAULT 0 COMMENT ''0常规 1活动'' AFTER `account`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- ---------- 3. 订单记录两个余额各自的抵扣额 ----------
SET @col := (SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'orders' AND COLUMN_NAME = 'normal_paid_amount');
SET @sql := IF(@col = 0,
  'ALTER TABLE `orders` ADD COLUMN `normal_paid_amount` BIGINT NOT NULL DEFAULT 0 COMMENT ''常规余额抵扣（分）'' AFTER `activity_paid_amount`',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- ---------- 4. 存量数据迁移：活动期预存的钱划到活动余额 ----------
-- 只迁移「活动单产生的预存」，开通/升级单留在常规余额。
-- 注意：若已手工迁移过（activity_balance 非 0），本步骤会重复扣减，请先确认。
SET @migrated := (SELECT IFNULL(SUM(activity_balance), 0) FROM `wallet`);
SET @sql := IF(@migrated = 0,
  'UPDATE `wallet` w JOIN (SELECT store_id, SUM(amount) amt FROM `recharge_order` WHERE activity_id > 0 GROUP BY store_id) t
     ON t.store_id = w.store_id
   SET w.activity_balance = t.amt, w.deposit_balance = w.deposit_balance - t.amt',
  'SELECT 1');
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

-- 对应流水补标活动类型
UPDATE `wallet_log` w
JOIN `recharge_order` r ON r.order_no = w.biz_no
SET w.balance_type = 1
WHERE w.account = 1 AND w.direction = 1 AND r.activity_id > 0 AND w.balance_type = 0;

-- ---------- 5. 买赠规则改为全局 ----------
-- 同一商品只保留一套规则，历史按档位配置的规则统一归到 level_id = 0。
-- 若存在同商品同门槛的多个档位规则，保留 id 最小的，其余停用。
UPDATE `gift_rule` SET `level_id` = 0 WHERE `level_id` > 0;

UPDATE `gift_rule` g
JOIN (
  SELECT MIN(id) keep_id, product_id, threshold_sku_id, threshold_qty
  FROM `gift_rule`
  GROUP BY product_id, threshold_sku_id, threshold_qty
  HAVING COUNT(*) > 1
) d ON d.product_id = g.product_id
   AND d.threshold_sku_id = g.threshold_sku_id
   AND d.threshold_qty = g.threshold_qty
   AND d.keep_id <> g.id
SET g.enabled = 0;

-- ============================================================
-- 执行后校验
-- ============================================================
-- SELECT store_id, deposit_balance/100 AS 常规, activity_balance/100 AS 活动 FROM wallet;
-- SELECT balance_type, COUNT(*) FROM wallet_log WHERE account = 1 GROUP BY balance_type;
-- SELECT id, product_id, level_id, threshold_qty, gift_qty, enabled FROM gift_rule ORDER BY product_id;

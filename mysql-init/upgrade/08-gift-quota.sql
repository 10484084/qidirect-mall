-- 订货会预存买赠：活动唯一启用、档位门槛、活动额度台账与流水
-- 1. 保证同一时间只有一个启用活动
UPDATE recharge_activity
SET status = 0
WHERE status = 1
  AND id <> (SELECT id FROM (SELECT MAX(id) AS id FROM recharge_activity WHERE status = 1) t);

-- 订货会买赠按档位配置，默认各档位开启买赠权益，后台可按需关闭
UPDATE store_level SET has_gift = 1 WHERE has_gift = 0 OR has_gift IS NULL;

ALTER TABLE recharge_activity
    ADD COLUMN active_mark TINYINT
        GENERATED ALWAYS AS (IF(status = 1, 1, NULL)) STORED COMMENT '仅启用活动占位，保证同一时间只有一个启用活动',
    ADD UNIQUE KEY uk_active (active_mark);

-- 2. 活动档位门槛；0 表示按档位费
ALTER TABLE recharge_activity_tier
    ADD COLUMN required_amount BIGINT NOT NULL DEFAULT 0 COMMENT '活动预存门槛，0=按档位费';

-- 3. 预存单记录本次匹配到的赠品档位
ALTER TABLE recharge_order
    ADD COLUMN gift_level_id BIGINT UNSIGNED NULL COMMENT '活动额度匹配档位' AFTER level_id;

-- 4. 订单记录活动额度抵扣总额
ALTER TABLE orders
    ADD COLUMN activity_paid_amount BIGINT NOT NULL DEFAULT 0 COMMENT '本单活动额度抵扣金额' AFTER online_amount;

-- 5. 明细记录行级活动金额与赠品来源档位
ALTER TABLE order_item
    ADD COLUMN activity_amount BIGINT NOT NULL DEFAULT 0 COMMENT '本行分摊的活动额度金额' AFTER price,
    ADD COLUMN gift_level_id BIGINT UNSIGNED NULL COMMENT '赠品来源活动档位' AFTER is_gift;

-- 6. 活动额度台账：每次预存一条
CREATE TABLE IF NOT EXISTS gift_quota (
    id               BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    store_id         BIGINT UNSIGNED NOT NULL,
    activity_id      BIGINT UNSIGNED NOT NULL,
    level_id         BIGINT UNSIGNED NOT NULL,
    source_no        VARCHAR(32) NOT NULL COMMENT '来源预存单号',
    total_amount     BIGINT NOT NULL,
    used_amount      BIGINT NOT NULL DEFAULT 0,
    remaining_amount BIGINT NOT NULL,
    status           TINYINT NOT NULL DEFAULT 1 COMMENT '1有效 2作废',
    version          INT NOT NULL DEFAULT 0,
    created_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    UNIQUE KEY uk_source (source_no),
    KEY idx_store (store_id, status, level_id, created_at)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '订货会活动预存额度';

-- 7. 额度流水
CREATE TABLE IF NOT EXISTS gift_quota_log (
    id            BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    quota_id      BIGINT UNSIGNED NOT NULL,
    store_id      BIGINT UNSIGNED NOT NULL,
    order_no      VARCHAR(32) NOT NULL DEFAULT '' COMMENT '关联订单号/预存单号',
    type          VARCHAR(16) NOT NULL COMMENT 'GRANT/USE/RESTORE/VOID',
    amount        BIGINT NOT NULL,
    balance_after BIGINT NOT NULL,
    operator_id   BIGINT UNSIGNED NULL,
    remark        VARCHAR(255) NULL,
    created_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uk_quota_type_order (quota_id, type, order_no),
    KEY idx_order (order_no),
    KEY idx_store (store_id, created_at)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '活动预存额度流水';

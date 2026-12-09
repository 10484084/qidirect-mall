-- 直销（加盟）商城一期 —— 全量表结构
-- 依据《直销商城-技术设计文档 v2.9》第三章，并落实 spec.md「口径裁定」。
-- 可重复执行；已存在表不会被重建。

CREATE DATABASE IF NOT EXISTS `qidirect_mall` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
USE `qidirect_mall`;
SET NAMES utf8mb4;

-- ============ 门店与等级 ============

CREATE TABLE IF NOT EXISTS `store` (
  `id`                BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `parent_id`         BIGINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '上级，0=厂家',
  `path`              VARCHAR(500) NOT NULL DEFAULT '' COMMENT '物化路径 /1/5/12/',
  `level_id`          BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `level_paid_amount` BIGINT NOT NULL DEFAULT 0 COMMENT '当前等级已付对价（分），等级变更置值不累加',
  `name`              VARCHAR(64)  NOT NULL DEFAULT '',
  `phone`             VARCHAR(20)  NOT NULL,
  `username`          VARCHAR(32)  NULL COMMENT '登录用户名，默认取手机号',
  `password`          VARCHAR(100) NULL COMMENT 'BCrypt 密文，NULL=未设置',
  `pwd_need_change`   TINYINT      NOT NULL DEFAULT 0 COMMENT '1=使用初始密码需强制修改',
  `nickname`          VARCHAR(64)  NOT NULL DEFAULT '',
  `avatar`            VARCHAR(255) NOT NULL DEFAULT '',
  `join_time`         DATETIME     NULL,
  `upgrade_deadline`  DATETIME     NULL,
  `invite_code`       VARCHAR(16)  NOT NULL,
  `wx_openid`         VARCHAR(64)  NOT NULL DEFAULT '',
  `status`            TINYINT      NOT NULL DEFAULT 1 COMMENT '1正常 2冻结',
  `real_name`         VARCHAR(32)  NOT NULL DEFAULT '',
  `id_card`           VARCHAR(128) NOT NULL DEFAULT '' COMMENT 'AES 加密',
  `id_card_hash`      CHAR(64)     NOT NULL DEFAULT '' COMMENT 'SHA256(身份证+盐)',
  `license_no`        VARCHAR(64)  NOT NULL DEFAULT '',
  `license_no_hash`   CHAR(64)     NOT NULL DEFAULT '' COMMENT 'SHA256(执照号+盐)',
  `biz_images`        JSON         NULL,
  `auth_status`       TINYINT      NOT NULL DEFAULT 0 COMMENT '0未填写 1已填写 2已核验',
  `auth_provider`     VARCHAR(16)  NOT NULL DEFAULT '' COMMENT '预留 aliyun',
  `auth_trade_no`     VARCHAR(64)  NOT NULL DEFAULT '',
  `duplicate_flag`    TINYINT      NOT NULL DEFAULT 0,
  `duplicate_of`      BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `bank_holder`       VARCHAR(32)  NOT NULL DEFAULT '',
  `bank_name`         VARCHAR(64)  NOT NULL DEFAULT '',
  `bank_account`      VARCHAR(64)  NOT NULL DEFAULT '' COMMENT 'AES 加密',
  `bank_holder_approved`   TINYINT NOT NULL DEFAULT 0 COMMENT '持卡人特批 1是 0否',
  `bank_holder_approve_by` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `bank_holder_approve_at` DATETIME NULL,
  `bank_holder_proof`      JSON NULL COMMENT '特批凭证',
  `remark`            VARCHAR(255) NOT NULL DEFAULT '',
  `version`           INT          NOT NULL DEFAULT 0,
  `deleted`           TINYINT      NOT NULL DEFAULT 0,
  `created_at`        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY `uk_phone` (`phone`),
  UNIQUE KEY `uk_username` (`username`),
  UNIQUE KEY `uk_invite` (`invite_code`),
  KEY `idx_parent` (`parent_id`),
  KEY `idx_path` (`path`),
  KEY `idx_status` (`status`),
  KEY `idx_idcard` (`id_card_hash`),
  KEY `idx_license` (`license_no_hash`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '门店';

CREATE TABLE IF NOT EXISTS `store_level_log` (
  `id`         BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `store_id`   BIGINT UNSIGNED NOT NULL,
  `from_level` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `to_level`   BIGINT UNSIGNED NOT NULL,
  `biz_type`   VARCHAR(16) NOT NULL COMMENT 'JOIN/UPGRADE/RECHARGE',
  `biz_no`     VARCHAR(32) NOT NULL DEFAULT '',
  `amount`     BIGINT NOT NULL DEFAULT 0 COMMENT '本次实付',
  `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_store` (`store_id`, `created_at`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '档位变更流水';

CREATE TABLE IF NOT EXISTS `store_level` (
  `id`           BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `name`         VARCHAR(32) NOT NULL,
  `fee`          BIGINT      NOT NULL COMMENT '加盟费（分）',
  `sort`         INT         NOT NULL DEFAULT 0,
  `status`       TINYINT     NOT NULL DEFAULT 1 COMMENT '1=启用 0=冻结',
  `upgrade_days` INT         NOT NULL DEFAULT 60,
  `long_term`    TINYINT     NOT NULL DEFAULT 0 COMMENT '享长期提成',
  `has_bonus`    TINYINT     NOT NULL DEFAULT 0 COMMENT '享团队业绩奖',
  `has_gift`     TINYINT     NOT NULL DEFAULT 0 COMMENT '享订货买赠',
  `created_at`   DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY `uk_sort` (`sort`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '档位';

-- ============ 配置 ============

CREATE TABLE IF NOT EXISTS `sys_config` (
  `id`         BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `cfg_key`    VARCHAR(64)  NOT NULL,
  `cfg_value`  VARCHAR(512) NOT NULL,
  `remark`     VARCHAR(128) NOT NULL DEFAULT '',
  `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY `uk_key` (`cfg_key`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '系统配置';

-- ============ 钱包 ============

CREATE TABLE IF NOT EXISTS `wallet` (
  `store_id`           BIGINT UNSIGNED PRIMARY KEY,
  `deposit_balance`    BIGINT NOT NULL DEFAULT 0 COMMENT '预存（只能订货）',
  `commission_balance` BIGINT NOT NULL DEFAULT 0 COMMENT '佣金（只能提现）',
  `frozen_amount`      BIGINT NOT NULL DEFAULT 0 COMMENT '提现冻结',
  `version`            INT    NOT NULL DEFAULT 0,
  `updated_at`         DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '门店钱包';

CREATE TABLE IF NOT EXISTS `wallet_log` (
  `id`            BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `store_id`      BIGINT UNSIGNED NOT NULL,
  `account`       TINYINT NOT NULL COMMENT '1预存 2佣金',
  `biz_type`      VARCHAR(32) NOT NULL COMMENT 'JOIN/UPGRADE/RECHARGE/ORDER_BALANCE/ORDER_ONLINE/ORDER_REFUND/COMMISSION/BONUS/BONUS_REVERSAL/WITHDRAW/OFFLINE/ADJUST',
  `direction`     TINYINT NOT NULL COMMENT '1入账 -1出账',
  `amount`        BIGINT  NOT NULL,
  `balance_after` BIGINT  NOT NULL,
  `biz_no`        VARCHAR(64) NOT NULL DEFAULT '',
  `source`        TINYINT NOT NULL DEFAULT 1 COMMENT '1线上 2线下 3人工',
  `proof_images`  JSON NULL,
  `operator_id`   BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `remark`        VARCHAR(255) NOT NULL DEFAULT '',
  `created_at`    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_store_time` (`store_id`, `created_at`),
  KEY `idx_biz` (`biz_no`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '余额流水';

-- ============ 商品 ============

CREATE TABLE IF NOT EXISTS `product_category` (
  `id`         BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `name`       VARCHAR(32) NOT NULL,
  `sort`       INT NOT NULL DEFAULT 0,
  `status`     TINYINT NOT NULL DEFAULT 1 COMMENT '1启用 0停用',
  `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '商品分类（技术文档遗漏，按接口补齐）';

CREATE TABLE IF NOT EXISTS `product` (
  `id`              BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `category_id`     BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `name`            VARCHAR(128) NOT NULL,
  `unit`            VARCHAR(16) NOT NULL DEFAULT '' COMMENT '主单位，如 瓶',
  `cover`           VARCHAR(255) NOT NULL DEFAULT '',
  `images`          JSON NULL,
  `description`     TEXT NULL,
  `v3_gift_enabled` TINYINT NOT NULL DEFAULT 0,
  `recommend`       TINYINT NOT NULL DEFAULT 0,
  `status`          TINYINT NOT NULL DEFAULT 1,
  `sort`            INT NOT NULL DEFAULT 0,
  `deleted`         TINYINT NOT NULL DEFAULT 0,
  `created_at`      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '商品';

CREATE TABLE IF NOT EXISTS `product_sku` (
  `id`         BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `product_id` BIGINT UNSIGNED NOT NULL,
  `spec_name`  VARCHAR(32) NOT NULL COMMENT '瓶/箱',
  `factor`     INT NOT NULL DEFAULT 1 COMMENT '折算瓶数',
  `sort`       INT NOT NULL DEFAULT 0,
  KEY `idx_product` (`product_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '规格';

CREATE TABLE IF NOT EXISTS `sku_level_price` (
  `id`       BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `sku_id`   BIGINT UNSIGNED NOT NULL,
  `level_id` BIGINT UNSIGNED NOT NULL,
  `price`    BIGINT NOT NULL COMMENT '分',
  UNIQUE KEY `uk_sku_level` (`sku_id`, `level_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '规格档位价（加档位只加数据）';

CREATE TABLE IF NOT EXISTS `gift_rule` (
  `id`            BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `product_id`    BIGINT UNSIGNED NOT NULL,
  `gift_sku_id`   BIGINT UNSIGNED NOT NULL COMMENT '赠品落在最小规格（瓶）的 sku',
  `threshold_qty` INT NOT NULL COMMENT '门槛（按瓶折算）',
  `gift_qty`      INT NOT NULL COMMENT '赠送瓶数',
  `enabled`       TINYINT NOT NULL DEFAULT 1,
  `enabled_product` BIGINT UNSIGNED GENERATED ALWAYS AS (IF(`enabled` = 1, `product_id`, NULL)) STORED COMMENT '用于唯一约束',
  `start_time`    DATETIME NULL,
  `end_time`      DATETIME NULL,
  `created_at`    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_product` (`product_id`),
  UNIQUE KEY `uk_enabled_product` (`enabled_product`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '买赠规则（同商品仅一条 enabled=1）';

-- ============ 业务单据 ============

CREATE TABLE IF NOT EXISTS `join_order` (
  `id`         BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `order_no`   VARCHAR(32) NOT NULL,
  `store_id`   BIGINT UNSIGNED NOT NULL,
  `level_id`   BIGINT UNSIGNED NOT NULL,
  `type`       TINYINT NOT NULL COMMENT '1新加盟 2补差升级（超期购买档位走 recharge_order）',
  `before_level_id` BIGINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '变更前档位',
  `amount`     BIGINT NOT NULL,
  `status`     TINYINT NOT NULL DEFAULT 0 COMMENT '0待支付 1已支付 2已取消 3异常 4已退款',
  `resolve_type` TINYINT NOT NULL DEFAULT 0 COMMENT '1补开通 2原路退款 3仅关闭',
  `resolve_by`   BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `resolve_at`   DATETIME NULL,
  `pay_time`   DATETIME NULL,
  `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `active_mark` BIGINT UNSIGNED GENERATED ALWAYS AS (IF(`status` IN (0,3), `store_id`, NULL)) STORED COMMENT '仅未结单（待支付/异常）占位',
  UNIQUE KEY `uk_active` (`active_mark`),
  UNIQUE KEY `uk_no` (`order_no`),
  KEY `idx_store` (`store_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '加盟/升级单';

CREATE TABLE IF NOT EXISTS `recharge_activity` (
  `id`              BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `title`           VARCHAR(64) NOT NULL,
  `limit_per_store` INT NOT NULL DEFAULT 0,
  `start_time`      DATETIME NULL,
  `end_time`        DATETIME NULL,
  `status`          TINYINT NOT NULL DEFAULT 1,
  `created_at`      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `active_mark`     TINYINT GENERATED ALWAYS AS (IF(`status` = 1, 1, NULL)) STORED COMMENT '仅启用活动占位',
  UNIQUE KEY `uk_active` (`active_mark`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '预存活动';

CREATE TABLE IF NOT EXISTS `recharge_activity_tier` (
  `id`              BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `activity_id`     BIGINT UNSIGNED NOT NULL,
  `level_id`        BIGINT UNSIGNED NOT NULL,
  `required_amount` BIGINT NOT NULL DEFAULT 0 COMMENT '活动预存门槛，0=按档位费'
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '活动档位';

CREATE TABLE IF NOT EXISTS `recharge_order` (
  `id`          BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `order_no`    VARCHAR(32) NOT NULL,
  `store_id`    BIGINT UNSIGNED NOT NULL,
  `activity_id` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `level_id`    BIGINT UNSIGNED NOT NULL,
  `amount`      BIGINT NOT NULL,
  `status`      TINYINT NOT NULL DEFAULT 0 COMMENT '0待支付 1已支付 2已取消 3异常 4已退款',
  `pay_time`    DATETIME NULL,
  `resolve_type` TINYINT NOT NULL DEFAULT 0,
  `resolve_by`   BIGINT UNSIGNED NOT NULL DEFAULT 0,
  `resolve_at`   DATETIME NULL,
  `created_at`  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `active_mark` BIGINT UNSIGNED GENERATED ALWAYS AS (IF(`status` IN (0,3), `store_id`, NULL)) STORED COMMENT '仅未结单（待支付/异常）占位',
  UNIQUE KEY `uk_active` (`active_mark`),
  UNIQUE KEY `uk_no` (`order_no`),
  KEY `idx_store` (`store_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '预存单';

CREATE TABLE IF NOT EXISTS `orders` (
  `id`             BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `order_no`       VARCHAR(32) NOT NULL,
  `store_id`       BIGINT UNSIGNED NOT NULL,
  `total_amount`   BIGINT NOT NULL,
  `deposit_amount` BIGINT NOT NULL DEFAULT 0,
  `online_amount`  BIGINT NOT NULL DEFAULT 0,
  `activity_paid_amount` BIGINT NOT NULL DEFAULT 0 COMMENT '本单活动额度抵扣金额',
  `status`         TINYINT NOT NULL DEFAULT 0 COMMENT '0待支付 1待发货 2已发货 3已完成 4已取消',
  `receiver_name`  VARCHAR(32) NOT NULL DEFAULT '',
  `receiver_phone` VARCHAR(20) NOT NULL DEFAULT '',
  `receiver_addr`  VARCHAR(255) NOT NULL DEFAULT '',
  `ship_type`      TINYINT NOT NULL DEFAULT 0 COMMENT '1物流 2其他',
  `ship_company`   VARCHAR(64) NOT NULL DEFAULT '',
  `ship_no`        VARCHAR(64) NOT NULL DEFAULT '',
  `ship_images`    JSON NULL,
  `ship_remark`    VARCHAR(255) NOT NULL DEFAULT '',
  `pay_time`       DATETIME NULL,
  `ship_time`      DATETIME NULL,
  `finish_time`    DATETIME NULL,
  `created_at`     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY `uk_no` (`order_no`),
  KEY `idx_store` (`store_id`, `created_at`),
  KEY `idx_status` (`status`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '订单';

CREATE TABLE IF NOT EXISTS `order_item` (
  `id`         BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  `order_id`   BIGINT UNSIGNED NOT NULL,
  `product_id` BIGINT UNSIGNED NOT NULL,
  `sku_id`     BIGINT UNSIGNED NOT NULL,
  `spec_name`  VARCHAR(32) NOT NULL,
  `price`      BIGINT NOT NULL,
  `activity_amount` BIGINT NOT NULL DEFAULT 0 COMMENT '本行分摊的活动额度金额',
  `qty`        INT NOT NULL,
  `is_gift`    TINYINT NOT NULL DEFAULT 0,
  KEY `idx_order` (`order_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COMMENT = '订单明细';

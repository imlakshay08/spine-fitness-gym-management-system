-- ============================================================================
--  Entry Logs — table for the events the gym laptop's bridge reports
--  Matches migration db/migrate/20261219190000_create_trn_bridge_events.rb
--
--  Run on PRODUCTION only if you are not running `rails db:migrate` there.
--  Creates ONE new table (trn_bridge_events). No existing table is touched,
--  so this is safe to run at any time, even during gym hours.
--
--  Why: the bridge now reports moments like "Priya's membership ended, so her
--  finger was switched off" or "the machine was busy for 5 seconds". They are
--  shown in plain words on the new Entry Logs page.
-- ============================================================================

-- 0. Pre-check — expect 0. If it returns 1, this is already applied.
SELECT COUNT(*) AS already_applied
FROM   information_schema.TABLES
WHERE  TABLE_SCHEMA = DATABASE()
AND    TABLE_NAME   = 'trn_bridge_events';


-- 1. Create the table
CREATE TABLE IF NOT EXISTS `trn_bridge_events` (
  `id`                bigint       NOT NULL AUTO_INCREMENT,
  `be_compcode`       varchar(12)  NOT NULL DEFAULT '',
  `be_device_sn`      varchar(50)  NOT NULL DEFAULT '',
  `be_kind`           varchar(40)  NOT NULL DEFAULT '',
  `be_member_id`      varchar(10)  DEFAULT NULL,
  `be_member_name`    varchar(100) DEFAULT NULL,
  `be_device_user_id` varchar(10)  DEFAULT NULL,
  `be_details`        text,
  `be_occurred_at`    datetime     NOT NULL,
  `created_at`        datetime(6)  NOT NULL,
  `updated_at`        datetime(6)  NOT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_bridge_events_comp_time` (`be_compcode`, `be_occurred_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;


-- 2. Record the migration so a later `rails db:migrate` does not re-run it
INSERT IGNORE INTO `schema_migrations` (`version`) VALUES ('20261219190000');


-- 3. Verify — expect the table's 11 columns, then 1 row for the migration
SHOW COLUMNS FROM `trn_bridge_events`;
SELECT version FROM `schema_migrations` WHERE version = '20261219190000';

-- ============================================================================
--  Convert the 17 remaining MyISAM tables to InnoDB
--
--  Run on PRODUCTION in TablePlus (through `railway connect MySQL --tunnel-only`),
--  AFTER GYM HOURS: MySQL locks each table for the second or so it takes
--  to copy it. Tested 2026-12-20 on a copy of the real data: all 17 tables
--  converted in about 1 second and every table's checksum was identical
--  before and after. Take a fresh backup right before running this.
--
--  Why: MyISAM saves every row on its own and cannot undo half a save. If a
--  subscription save fails halfway (crash, deploy, error), a subscription
--  can end up without its payment. InnoDB supports transactions (all or
--  nothing) and survives crashes without table repairs.
--
--  ONLY the storage engine changes. No column, index or value is touched.
--  Old rows contain '0000-00-00' dates, which strict MySQL refuses to copy,
--  so step 1 relaxes that check for THIS SESSION ONLY. The app's own
--  connections are not affected.
--
--  Run the steps one at a time, top to bottom.
-- ============================================================================

-- 0a. Pre-check — expect 17 rows, all MyISAM. If none, it is already done.
SELECT TABLE_NAME, ENGINE, TABLE_ROWS
FROM   information_schema.TABLES
WHERE  TABLE_SCHEMA = DATABASE() AND ENGINE = 'MyISAM'
ORDER  BY TABLE_NAME;

-- 0b. Fingerprint of the data BEFORE. Keep this result tab open.
CHECKSUM TABLE `biometric_id_allocations`, `mst_category_lists`, `mst_faculties`, `mst_members_lists`, `mst_membership_plans`, `mst_staff_lists`, `mst_stock_lists`, `mst_trainer_lists`, `trn_issue_amounts`, `trn_login_data`, `trn_member_attendances`, `trn_member_biometric_mappings`, `trn_member_subscriptions`, `trn_payments`, `trn_reminder_logs`, `trn_stock_inventories`, `trn_whatsapp_logs` EXTENDED;


-- 1. Change only the engine
SET SESSION sql_mode = 'NO_ENGINE_SUBSTITUTION';

ALTER TABLE `biometric_id_allocations` ENGINE=InnoDB;
ALTER TABLE `mst_category_lists` ENGINE=InnoDB;
ALTER TABLE `mst_faculties` ENGINE=InnoDB;
ALTER TABLE `mst_members_lists` ENGINE=InnoDB;
ALTER TABLE `mst_membership_plans` ENGINE=InnoDB;
ALTER TABLE `mst_staff_lists` ENGINE=InnoDB;
ALTER TABLE `mst_stock_lists` ENGINE=InnoDB;
ALTER TABLE `mst_trainer_lists` ENGINE=InnoDB;
ALTER TABLE `trn_issue_amounts` ENGINE=InnoDB;
ALTER TABLE `trn_login_data` ENGINE=InnoDB;
ALTER TABLE `trn_member_attendances` ENGINE=InnoDB;
ALTER TABLE `trn_member_biometric_mappings` ENGINE=InnoDB;
ALTER TABLE `trn_member_subscriptions` ENGINE=InnoDB;
ALTER TABLE `trn_payments` ENGINE=InnoDB;
ALTER TABLE `trn_reminder_logs` ENGINE=InnoDB;
ALTER TABLE `trn_stock_inventories` ENGINE=InnoDB;
ALTER TABLE `trn_whatsapp_logs` ENGINE=InnoDB;


-- 2. Check — expect 0 rows (no MyISAM left)
SELECT TABLE_NAME, ENGINE
FROM   information_schema.TABLES
WHERE  TABLE_SCHEMA = DATABASE() AND ENGINE = 'MyISAM';

-- 3. Fingerprint AFTER — every Checksum must equal the one from step 0b.
CHECKSUM TABLE `biometric_id_allocations`, `mst_category_lists`, `mst_faculties`, `mst_members_lists`, `mst_membership_plans`, `mst_staff_lists`, `mst_stock_lists`, `mst_trainer_lists`, `trn_issue_amounts`, `trn_login_data`, `trn_member_attendances`, `trn_member_biometric_mappings`, `trn_member_subscriptions`, `trn_payments`, `trn_reminder_logs`, `trn_stock_inventories`, `trn_whatsapp_logs` EXTENDED;


-- Undo (not expected to be needed): the same ALTER TABLE lines with
-- ENGINE=MyISAM, after SET SESSION sql_mode = 'NO_ENGINE_SUBSTITUTION';
-- or restore the backup taken just before.

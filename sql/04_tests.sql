USE safeplate;
SET SQL_SAFE_UPDATES = 0;

SET @t1 = 999900001;   -- test restaurant
SET @t2 = 999900002;   -- used for the bad-ZIP test (never actually saved)

DROP TABLE IF EXISTS zz_test_results;
CREATE TABLE zz_test_results (
  test_id   INT AUTO_INCREMENT PRIMARY KEY,
  test_name VARCHAR(200) NOT NULL,
  passed    BOOLEAN      NOT NULL,
  detail    VARCHAR(500) NULL
);

DROP PROCEDURE IF EXISTS t_check;
DROP PROCEDURE IF EXISTS t_expect_error;
DROP PROCEDURE IF EXISTS t_cleanup;

DELIMITER $$

CREATE PROCEDURE t_check(IN p_name VARCHAR(200), IN p_ok BOOLEAN, IN p_detail VARCHAR(500))
BEGIN
  INSERT INTO zz_test_results (test_name, passed, detail)
  VALUES (p_name, COALESCE(p_ok, FALSE), p_detail);
END$$

-- Runs a statement that SHOULD fail; passes if MySQL raises an error.
CREATE PROCEDURE t_expect_error(IN p_name VARCHAR(200), IN p_stmt TEXT)
BEGIN
  DECLARE v_failed BOOLEAN DEFAULT FALSE;
  DECLARE v_msg    VARCHAR(500) DEFAULT 'no error was raised';
  DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
    SET v_failed = TRUE;
  END;

  SET @t_stmt = p_stmt;
  PREPARE t_s FROM @t_stmt;
  EXECUTE t_s;
  DEALLOCATE PREPARE t_s;

  INSERT INTO zz_test_results (test_name, passed, detail)
  VALUES (p_name, v_failed, CONCAT('error: ', v_msg));
END$$

-- The group's tables have no ON DELETE CASCADE, so delete children first.
CREATE PROCEDURE t_cleanup()
BEGIN
  DELETE FROM violation        WHERE hsisid IN (999900001, 999900002);
  DELETE FROM inspection       WHERE hsisid IN (999900001, 999900002);
  DELETE FROM restaurant       WHERE hsisid IN (999900001, 999900002);  -- cascades stats + flag log
  DELETE FROM restaurant_audit WHERE hsisid IN (999900001, 999900002);
END$$

DELIMITER ;

CALL t_cleanup();   -- leftovers from an interrupted earlier run

-- ---------------------------------------------------------------------
-- 1. Data is loaded and consistent
-- ---------------------------------------------------------------------
SET @n_rest = (SELECT COUNT(*) FROM restaurant);
SET @n_insp = (SELECT COUNT(*) FROM inspection);
SET @n_viol = (SELECT COUNT(*) FROM violation);
CALL t_check('data: all three tables have rows',
             @n_rest > 0 AND @n_insp > 0 AND @n_viol > 0,
             CONCAT(@n_rest, ' restaurants, ', @n_insp, ' inspections, ', @n_viol, ' violations'));

SET @min_score = (SELECT MIN(score) FROM inspection);
SET @max_score = (SELECT MAX(score) FROM inspection);
CALL t_check('data: scores are between 0 and 100',
             @min_score >= 0 AND @max_score <= 100,
             CONCAT('min ', @min_score, ', max ', @max_score));

SET @date_mismatch = (SELECT COUNT(*) FROM violation v JOIN inspection i ON i.inspection_id = v.inspection_id
                      WHERE v.`date` <> i.`date` OR v.hsisid <> i.hsisid);
CALL t_check('data: every violation has the same restaurant and date as its inspection',
             @date_mismatch = 0, CONCAT(@date_mismatch, ' mismatched violations'));

SET @bad_sev = (SELECT COUNT(*) FROM violation
                WHERE severity NOT IN ('Priority', 'Priority Foundation', 'Core'));
CALL t_check('data: severities are Priority / Priority Foundation / Core',
             @bad_sev = 0, CONCAT(@bad_sev, ' rows with another value'));

-- ---------------------------------------------------------------------
-- 2. Functions
-- ---------------------------------------------------------------------
CALL t_check('fn_letter_grade: boundaries',
             fn_letter_grade(100) = 'A' AND fn_letter_grade(90) = 'A'
             AND fn_letter_grade(89.5) = 'B' AND fn_letter_grade(80) = 'B'
             AND fn_letter_grade(79.5) = 'C' AND fn_letter_grade(70) = 'C'
             AND fn_letter_grade(69.5) = 'F' AND fn_letter_grade(NULL) IS NULL,
             '100,90->A  89.5,80->B  79.5,70->C  69.5->F  NULL->NULL');

SET @sample = (SELECT hsisid FROM inspection GROUP BY hsisid ORDER BY COUNT(*) DESC LIMIT 1);
SET @expected_avg = (SELECT ROUND(AVG(score), 2) FROM inspection WHERE hsisid = @sample);
CALL t_check('fn_avg_score: matches a hand-written AVG',
             fn_avg_score(@sample) = @expected_avg,
             CONCAT('restaurant ', @sample, ': ', fn_avg_score(@sample), ' vs ', @expected_avg));

SET @expected_pri = (SELECT COUNT(*) FROM violation WHERE hsisid = @sample AND severity = 'Priority');
CALL t_check('fn_priority_violations: matches a hand-written COUNT',
             fn_priority_violations(@sample, NULL) = @expected_pri,
             CONCAT(fn_priority_violations(@sample, NULL), ' vs ', @expected_pri));

-- ---------------------------------------------------------------------
-- 3. Queries and summary table agree with the raw tables
-- ---------------------------------------------------------------------
SET @stats_mismatch = (
  SELECT COUNT(*)
  FROM restaurant_stats s
  LEFT JOIN (SELECT hsisid, COUNT(*) AS n, MAX(`date`) AS d
             FROM inspection GROUP BY hsisid) i ON i.hsisid = s.hsisid
  WHERE s.inspection_count <> COALESCE(i.n, 0)
     OR NOT (s.latest_inspection <=> i.d));
CALL t_check('restaurant_stats: counts and latest dates match the inspection table',
             @stats_mismatch = 0, CONCAT(@stats_mismatch, ' mismatched restaurants'));

SET @latest_rows = (
  SELECT COUNT(*) FROM (
    SELECT hsisid, ROW_NUMBER() OVER (PARTITION BY hsisid ORDER BY `date` DESC, inspection_id DESC) AS rn
    FROM inspection) x WHERE rn = 1);
SET @inspected = (SELECT COUNT(DISTINCT hsisid) FROM inspection);
CALL t_check('Q2 latest-inspection logic: exactly one row per inspected restaurant',
             @latest_rows = @inspected, CONCAT(@latest_rows, ' vs ', @inspected));

SET @grade_total = (
  SELECT SUM(n) FROM (
    SELECT COUNT(*) AS n FROM restaurant_stats
    WHERE latest_score IS NOT NULL GROUP BY fn_letter_grade(latest_score)) g);
CALL t_check('Q2 grade distribution: grades add up to all inspected restaurants',
             @grade_total = @inspected, CONCAT(@grade_total, ' vs ', @inspected));

SET @view_viol = (SELECT SUM(violation_count) FROM v_inspection_summary);
CALL t_check('v_inspection_summary: violation counts add up to the violation table',
             @view_viol = @n_viol, CONCAT(@view_viol, ' vs ', @n_viol));

SET @flag_mismatch = (SELECT COUNT(*) FROM restaurant_stats WHERE latest_score < 80 AND is_flagged = FALSE);
CALL t_check('flags: every restaurant whose latest score < 80 is flagged',
             @flag_mismatch = 0, CONCAT(@flag_mismatch, ' unflagged'));

-- ---------------------------------------------------------------------
-- 4. Add / update restaurant (procedures + triggers)
-- ---------------------------------------------------------------------
CALL sp_add_restaurant(@t1, '  Test Kitchen  ', '1 Test St', NULL, 'Raleigh',
                       '27601', '(919) 555-0100', '2020-01-01', 'Restaurant');
CALL t_check('sp_add_restaurant: inserts and trims the name',
             (SELECT name FROM restaurant WHERE hsisid = @t1) = 'Test Kitchen', NULL);
CALL t_check('sp_add_restaurant: creates an empty stats row',
             (SELECT inspection_count FROM restaurant_stats WHERE hsisid = @t1) = 0, NULL);

CALL t_expect_error('sp_add_restaurant: duplicate HSISID is rejected',
  "CALL sp_add_restaurant(999900001,'Dup','1 St',NULL,'Raleigh','27601',NULL,NULL,NULL)");
CALL t_expect_error('trigger: 4-digit ZIP is rejected on insert',
  "CALL sp_add_restaurant(999900002,'Bad Zip','1 St',NULL,'Raleigh','2760',NULL,NULL,NULL)");
CALL t_expect_error('trigger: blank name is rejected on update',
  "CALL sp_update_restaurant(999900001,'   ','1 Test St',NULL,'Raleigh','27601',NULL,'Restaurant')");
CALL t_expect_error('sp_update_restaurant: unknown restaurant is rejected',
  "CALL sp_update_restaurant(999999999,'X','1 St',NULL,'Raleigh','27601',NULL,NULL)");

CALL sp_update_restaurant(@t1, 'Test Kitchen', '1 Test St', NULL, 'Raleigh',
                          '27601', '(919) 555-0199', 'Restaurant');
CALL t_check('trigger: phone change is written to restaurant_audit',
             EXISTS (SELECT 1 FROM restaurant_audit
                     WHERE hsisid = @t1 AND field_name = 'phone'
                       AND old_value = '(919) 555-0100' AND new_value = '(919) 555-0199'),
             NULL);
CALL t_check('trigger: unchanged fields are not audited',
             (SELECT COUNT(*) FROM restaurant_audit WHERE hsisid = @t1) = 1, NULL);

-- ---------------------------------------------------------------------
-- 5. Record inspection: transaction + inspection/violation triggers
-- ---------------------------------------------------------------------
CALL sp_record_inspection(@t1, '2024-01-15', 72.5, 'Inspection', 'Test Inspector', 'Routine visit',
  '[{"question_no": 4,  "violation_code": "2-201.11", "severity": "priority",
     "short_desc": "Employee health", "point_value": 3, "violation_type": "out"},
    {"question_no": 14, "violation_code": "4-601.11", "severity": "Core",
     "short_desc": "Food-contact surfaces clean", "point_value": 1.5}]',
  @insp1);

CALL t_check('sp_record_inspection: returns the new inspection id',
             @insp1 IS NOT NULL AND EXISTS (SELECT 1 FROM inspection WHERE inspection_id = @insp1),
             CONCAT('id ', COALESCE(@insp1, 'NULL')));
CALL t_check('sp_record_inspection: both violations saved and linked',
             (SELECT COUNT(*) FROM violation WHERE inspection_id = @insp1) = 2, NULL);
CALL t_check('trigger: severity normalized (priority -> Priority) and type upper-cased',
             EXISTS (SELECT 1 FROM violation WHERE inspection_id = @insp1
                     AND severity = 'Priority' AND violationtype = 'OUT'), NULL);
CALL t_check('trigger: score 72.5 flags the restaurant',
             (SELECT is_flagged FROM restaurant_stats WHERE hsisid = @t1) = TRUE, NULL);
CALL t_check('trigger: FLAGGED entry written to restaurant_flag_log',
             EXISTS (SELECT 1 FROM restaurant_flag_log
                     WHERE hsisid = @t1 AND inspection_id = @insp1 AND action = 'FLAGGED'), NULL);
CALL t_check('trigger: restaurant_stats refreshed (count, latest score, priority count)',
             EXISTS (SELECT 1 FROM restaurant_stats WHERE hsisid = @t1
                     AND inspection_count = 1 AND latest_score = 72.5 AND priority_violations = 1), NULL);

CALL sp_record_inspection(@t1, '2024-03-01', 96, 'Re-Inspection', 'Test Inspector', NULL, NULL, @insp2);
CALL t_check('trigger: later score of 96 clears the flag and logs CLEARED',
             (SELECT is_flagged FROM restaurant_stats WHERE hsisid = @t1) = FALSE
             AND EXISTS (SELECT 1 FROM restaurant_flag_log
                         WHERE hsisid = @t1 AND inspection_id = @insp2 AND action = 'CLEARED'), NULL);

CALL sp_record_inspection(@t1, '2023-06-01', 60, 'Inspection', 'Test Inspector', NULL, NULL, @insp_old);
CALL t_check('trigger: back-filled OLD inspection (score 60) does not re-flag',
             (SELECT is_flagged FROM restaurant_stats WHERE hsisid = @t1) = FALSE, NULL);
CALL t_check('fn_avg_score: includes the new inspections',
             fn_avg_score(@t1) = ROUND((72.5 + 96 + 60) / 3, 2),
             CONCAT(fn_avg_score(@t1)));

-- Transaction: one bad violation must roll back the whole inspection.
CALL t_expect_error('transaction: invalid violation severity raises an error',
  "CALL sp_record_inspection(999900001,'2024-05-01',85,'Inspection','Test Inspector',NULL,
     '[{\"question_no\":1,\"violation_code\":\"3-101.11\",\"severity\":\"Core\",\"short_desc\":\"ok\",\"point_value\":1},
       {\"question_no\":2,\"violation_code\":\"3-201.11\",\"severity\":\"Severe\",\"short_desc\":\"bad\",\"point_value\":2}]', @x)");
CALL t_check('transaction: ...and NOTHING from that inspection was saved',
             NOT EXISTS (SELECT 1 FROM inspection WHERE hsisid = @t1 AND `date` = '2024-05-01')
             AND NOT EXISTS (SELECT 1 FROM violation WHERE hsisid = @t1 AND `date` = '2024-05-01'),
             NULL);
CALL t_check('transaction: stats unchanged after the rollback',
             (SELECT inspection_count FROM restaurant_stats WHERE hsisid = @t1) = 3, NULL);

CALL t_expect_error('validation: score above 100 is rejected',
  "CALL sp_record_inspection(999900001,'2024-06-01',150,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: future inspection date is rejected',
  "CALL sp_record_inspection(999900001, CURDATE() + INTERVAL 10 DAY, 90,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: second inspection on the same date is rejected',
  "CALL sp_record_inspection(999900001,'2024-01-15',90,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: unknown restaurant is rejected',
  "CALL sp_record_inspection(999999999,'2024-01-15',90,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: violation missing question number is rejected',
  "CALL sp_record_inspection(999900001,'2024-07-01',90,'Inspection','T',NULL,
     '[{\"violation_code\":\"3-101.11\",\"severity\":\"Core\",\"short_desc\":\"x\",\"point_value\":1}]', @x)");
CALL t_expect_error('trigger: violation attached to another restaurant''s inspection is rejected',
  CONCAT("INSERT INTO violation (inspection_id, hsisid, `date`, questionno, violationcode, severity, shortdesc, inspectedby) ",
         "VALUES (", @insp1, ", ", @sample, ", '2024-01-15', 1, '3-101.11', 'Core', 'x', 'T')"));

-- ---------------------------------------------------------------------
-- 6. Events exist and the scheduler is on
-- ---------------------------------------------------------------------
CALL t_check('events: both events exist and are enabled',
             (SELECT COUNT(*) FROM information_schema.EVENTS
              WHERE EVENT_SCHEMA = 'safeplate' AND STATUS = 'ENABLED'
                AND EVENT_NAME IN ('ev_nightly_refresh_stats', 'ev_weekly_purge_audit')) = 2, NULL);
CALL t_check('events: event_scheduler is ON',
             @@GLOBAL.event_scheduler = 'ON', CONCAT('event_scheduler = ', @@GLOBAL.event_scheduler));

-- The nightly event's body, run by hand: a full refresh must repair a bad row.
UPDATE restaurant_stats SET inspection_count = -1 WHERE hsisid = @t1;
CALL sp_refresh_restaurant_stats(NULL);
CALL t_check('event body (full refresh) repairs a corrupted stats row',
             (SELECT inspection_count FROM restaurant_stats WHERE hsisid = @t1) = 3, NULL);

-- ---------------------------------------------------------------------
-- Clean up test data
-- ---------------------------------------------------------------------
CALL t_cleanup();
CALL t_check('cleanup: test rows removed',
             NOT EXISTS (SELECT 1 FROM restaurant WHERE hsisid = @t1)
             AND NOT EXISTS (SELECT 1 FROM inspection WHERE hsisid = @t1)
             AND NOT EXISTS (SELECT 1 FROM restaurant_flag_log WHERE hsisid = @t1), NULL);

-- ---------------------------------------------------------------------
-- Results
-- ---------------------------------------------------------------------
SELECT test_id, IF(passed, 'PASS', 'FAIL') AS result, test_name, detail
FROM zz_test_results
ORDER BY test_id;

SELECT CONCAT(SUM(passed), ' / ', COUNT(*), ' tests passed') AS summary
FROM zz_test_results;

DROP PROCEDURE t_check;
DROP PROCEDURE t_expect_error;
DROP PROCEDURE t_cleanup;
-- zz_test_results is kept so you can screenshot it; DROP TABLE zz_test_results; when done.

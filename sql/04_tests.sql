-- Sections
--   1. Schema: every table, view, function, procedure, trigger, event and key
--   2. Loaded data is clean and consistent
--   3. Lookup tables cover every value used
--   4. Functions
--   5. restaurant_stats, v_inspection_summary and flags agree with raw tables
--   6. Analysis queries Q1-Q20 (03_queries.sql): result checks
--   7. Add / update restaurant: procedures, triggers, audit, lookups
--   8. Record inspection: transaction, validation, triggers, flags
--   9. Events
--  10. Cleanup

USE safeplate;
SET SQL_SAFE_UPDATES = 0;

SET @t1 = 999900001;   -- main test restaurant
SET @t2 = 999900002;   -- used for rejected inserts (never actually saved)
SET @t3 = 999900003;   -- lookup and full-audit tests
SET @t4 = 999900004;   -- flag boundary tests
SET @as_of = (SELECT MAX(`date`) FROM inspection);   -- same cutoff as 03_queries.sql

DROP TABLE IF EXISTS zz_test_results;
CREATE TABLE zz_test_results (
  test_id   INT AUTO_INCREMENT PRIMARY KEY,
  section   VARCHAR(40)  NOT NULL,
  test_name VARCHAR(200) NOT NULL,
  passed    BOOLEAN      NOT NULL,
  detail    VARCHAR(500) NULL
);
SET @section = '';

DROP PROCEDURE IF EXISTS t_check;
DROP PROCEDURE IF EXISTS t_expect_error;
DROP PROCEDURE IF EXISTS t_cleanup;

DELIMITER $$

CREATE PROCEDURE t_check(IN p_name VARCHAR(200), IN p_ok BOOLEAN, IN p_detail VARCHAR(500))
BEGIN
  INSERT INTO zz_test_results (section, test_name, passed, detail)
  VALUES (@section, p_name, COALESCE(p_ok, FALSE), p_detail);
END$$

-- Runs a statement that SHOULD fail. Passes if MySQL raises an error and,
-- when p_expect is given, the error message contains p_expect.
CREATE PROCEDURE t_expect_error(IN p_name VARCHAR(200), IN p_expect VARCHAR(200), IN p_stmt TEXT)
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

  INSERT INTO zz_test_results (section, test_name, passed, detail)
  VALUES (@section, p_name,
          v_failed AND (p_expect IS NULL OR LOCATE(p_expect, v_msg) > 0),
          CONCAT('error: ', v_msg));
END$$

-- Removes every row the tests create. Children first.
CREATE PROCEDURE t_cleanup()
BEGIN
  DELETE FROM violation        WHERE hsisid BETWEEN 999900001 AND 999900005;
  DELETE FROM inspection       WHERE hsisid BETWEEN 999900001 AND 999900005;
  DELETE FROM restaurant       WHERE hsisid BETWEEN 999900001 AND 999900005;  -- cascades stats + flag log
  DELETE FROM restaurant_audit WHERE hsisid BETWEEN 999900001 AND 999900005;

  -- Test inspectors and lookup values, only if nothing real uses them.
  DELETE FROM inspector
  WHERE inspector IN ('Test Inspector', 'T', 'Brand New Tester')
    AND NOT EXISTS (SELECT 1 FROM inspection i WHERE i.inspector_id = inspector.inspector_id)
    AND NOT EXISTS (SELECT 1 FROM violation  v WHERE v.inspector_id = inspector.inspector_id);
  DELETE FROM city_lookup WHERE city_name IN ('Zz Test City', 'Zz Test City Two')
    AND NOT EXISTS (SELECT 1 FROM restaurant r WHERE r.city = city_lookup.city_name);
  DELETE FROM zip_code WHERE postalcode IN ('99991', '99992')
    AND NOT EXISTS (SELECT 1 FROM restaurant r WHERE r.postalcode = zip_code.postalcode);
  DELETE FROM facility_type WHERE facility_type IN ('Zz Test Facility', 'Zz Test Facility Two')
    AND NOT EXISTS (SELECT 1 FROM restaurant r WHERE r.facilitytype = facility_type.facility_type);
  DELETE FROM inspection_type WHERE inspection_type = 'Zz Test Type'
    AND NOT EXISTS (SELECT 1 FROM inspection i WHERE i.`type` = inspection_type.inspection_type);
  DELETE FROM violation_type_lookup WHERE violation_type = 'ZZT'
    AND NOT EXISTS (SELECT 1 FROM violation v WHERE v.violationtype = violation_type_lookup.violation_type);
  DELETE FROM observation_type WHERE observation_type = 'ZZO'
    AND NOT EXISTS (SELECT 1 FROM violation v WHERE v.observationtype = observation_type.observation_type);
END$$

DELIMITER ;

CALL t_cleanup();   -- leftovers from an interrupted earlier run

-- =====================================================================
-- 1. Schema
-- =====================================================================
SET @section = '1 schema';

CALL t_check('schema: all 15 tables exist',
  (SELECT COUNT(*) FROM information_schema.TABLES
   WHERE TABLE_SCHEMA = 'safeplate' AND TABLE_TYPE = 'BASE TABLE'
     AND TABLE_NAME IN ('restaurant', 'inspector', 'inspection', 'violation',
                        'facility_type', 'inspection_type', 'severity_lookup', 'observation_type',
                        'violation_type_lookup', 'city_lookup', 'zip_code', 'state_lookup',
                        'restaurant_stats', 'restaurant_flag_log', 'restaurant_audit')) = 15,
  NULL);

CALL t_check('schema: no staging tables left behind by the setup script',
  NOT EXISTS (SELECT 1 FROM information_schema.TABLES
              WHERE TABLE_SCHEMA = 'safeplate' AND TABLE_NAME LIKE '%\_stage'),
  NULL);

CALL t_check('schema: view v_inspection_summary exists',
  EXISTS (SELECT 1 FROM information_schema.VIEWS
          WHERE TABLE_SCHEMA = 'safeplate' AND TABLE_NAME = 'v_inspection_summary'),
  NULL);

CALL t_check('schema: all 3 functions exist',
  (SELECT COUNT(*) FROM information_schema.ROUTINES
   WHERE ROUTINE_SCHEMA = 'safeplate' AND ROUTINE_TYPE = 'FUNCTION'
     AND ROUTINE_NAME IN ('fn_letter_grade', 'fn_avg_score', 'fn_priority_violations')) = 3,
  NULL);

CALL t_check('schema: all 6 procedures exist',
  (SELECT COUNT(*) FROM information_schema.ROUTINES
   WHERE ROUTINE_SCHEMA = 'safeplate' AND ROUTINE_TYPE = 'PROCEDURE'
     AND ROUTINE_NAME IN ('sp_refresh_restaurant_stats', 'sp_search_restaurants', 'sp_restaurant_report',
                          'sp_add_restaurant', 'sp_update_restaurant', 'sp_record_inspection')) = 6,
  NULL);

CALL t_check('schema: all 8 triggers exist',
  (SELECT COUNT(*) FROM information_schema.TRIGGERS
   WHERE TRIGGER_SCHEMA = 'safeplate'
     AND TRIGGER_NAME IN ('trg_restaurant_before_insert', 'trg_restaurant_after_insert',
                          'trg_restaurant_before_update', 'trg_restaurant_after_update',
                          'trg_inspection_before_insert', 'trg_inspection_after_insert',
                          'trg_violation_before_insert', 'trg_violation_after_insert')) = 8,
  NULL);

CALL t_check('schema: all 15 foreign keys exist',
 (SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS
  WHERE CONSTRAINT_SCHEMA = 'safeplate'
    AND CONSTRAINT_NAME IN (
        'fk_restaurant_inspection',
        'fk_inspector_inspection',
        'fk_inspection_violation',
        'fk_inspector_violation',
        'fk_stats_restaurant',
        'fk_flag_log_restaurant',
        'fk_flag_log_inspection',
        'fk_restaurant_city',
        'fk_restaurant_zip',
        'fk_restaurant_state',
        'fk_restaurant_facility_type',
        'fk_inspection_type',
        'fk_violation_severity',
        'fk_violation_observation_type',
        'fk_violation_type'
    )) = 15,
 NULL);

CALL t_check('schema: restaurant + date indexes exist on inspection and violation',
  (SELECT COUNT(DISTINCT INDEX_NAME) FROM information_schema.STATISTICS
   WHERE TABLE_SCHEMA = 'safeplate'
     AND INDEX_NAME IN ('idx_inspection_hsisid_date', 'idx_violation_hsisid_date')) = 2,
  NULL);

-- =====================================================================
-- 2. Loaded data is clean and consistent
-- =====================================================================
SET @section = '2 data';

SET @n_rest = (SELECT COUNT(*) FROM restaurant);
SET @n_insp = (SELECT COUNT(*) FROM inspection);
SET @n_viol = (SELECT COUNT(*) FROM violation);
CALL t_check('data: all three main tables have rows',
             @n_rest > 0 AND @n_insp > 0 AND @n_viol > 0,
             CONCAT(@n_rest, ' restaurants, ', @n_insp, ' inspections, ', @n_viol, ' violations'));

SET @min_score = (SELECT MIN(score) FROM inspection);
SET @max_score = (SELECT MAX(score) FROM inspection);
CALL t_check('data: scores are between 0 and 100',
             @min_score >= 0 AND @max_score <= 100,
             CONCAT('min ', @min_score, ', max ', @max_score));

SET @n = (SELECT COUNT(*) FROM inspection WHERE `date` > CURDATE());
CALL t_check('data: no inspection is dated in the future', @n = 0, CONCAT(@n, ' future inspections'));

SET @n = (SELECT COUNT(*) FROM violation v JOIN inspection i ON i.inspection_id = v.inspection_id
          WHERE v.`date` <> i.`date` OR v.hsisid <> i.hsisid);
CALL t_check('data: every violation has the same restaurant and date as its inspection',
             @n = 0, CONCAT(@n, ' mismatched violations'));

SET @n = (SELECT COUNT(*) FROM violation
          WHERE severity NOT IN ('Priority', 'Priority Foundation', 'Core'));
CALL t_check('data: severities are Priority / Priority Foundation / Core',
             @n = 0, CONCAT(@n, ' rows with another value'));

SET @n = (SELECT COUNT(*) FROM violation WHERE pointvalue < 0);
CALL t_check('data: no negative violation points', @n = 0, CONCAT(@n, ' negative'));

SET @n = (SELECT COUNT(*) FROM restaurant WHERE postalcode NOT REGEXP '^[0-9]{5}$');
CALL t_check('data: every ZIP code is exactly 5 digits', @n = 0, CONCAT(@n, ' bad ZIPs'));

SET @n = (SELECT COUNT(*) FROM restaurant
          WHERE address2 = '' OR phonenumber = '' OR facilitytype = ''
             OR name = '' OR address1 = '' OR city = '');
CALL t_check('data: restaurant has no blank strings (blanks are NULL)', @n = 0, CONCAT(@n, ' rows'));

SET @n = (SELECT COUNT(*) FROM restaurant
          WHERE restaurantopendate IS NOT NULL AND YEAR(restaurantopendate) = 0);
CALL t_check('data: no 0000-00-00 opening dates (missing dates are NULL)', @n = 0, CONCAT(@n, ' rows'));

SET @n = (SELECT COUNT(*) FROM inspection WHERE description = '' OR `type` = '');
CALL t_check('data: inspection has no blank strings', @n = 0, CONCAT(@n, ' rows'));

SET @n = (SELECT COUNT(*) FROM violation
          WHERE comments = '' OR observationtype = '' OR violationtype = ''
             OR TRIM(violationcode) = '' OR TRIM(shortdesc) = '');
CALL t_check('data: violation has no blank strings', @n = 0, CONCAT(@n, ' rows'));

SET @n = (SELECT COUNT(*) FROM inspector WHERE TRIM(inspector) = '');
CALL t_check('data: no blank inspector names', @n = 0, CONCAT(@n, ' rows'));

-- =====================================================================
-- 3. Lookup tables cover every value used
-- =====================================================================
SET @section = '3 lookups';

SET @n = (SELECT COUNT(*) FROM restaurant r
          WHERE NOT EXISTS (SELECT 1 FROM city_lookup c WHERE c.city_name = r.city));
CALL t_check('lookup: every restaurant city is in city_lookup', @n = 0, CONCAT(@n, ' missing'));

SET @n = (SELECT COUNT(*) FROM restaurant r
          WHERE NOT EXISTS (SELECT 1 FROM zip_code z WHERE z.postalcode = r.postalcode));
CALL t_check('lookup: every restaurant ZIP is in zip_code', @n = 0, CONCAT(@n, ' missing'));

SET @n = (SELECT COUNT(*) FROM restaurant r
          WHERE NOT EXISTS (SELECT 1 FROM state_lookup s WHERE s.state_code = r.state));
CALL t_check('lookup: every restaurant state is in state_lookup', @n = 0, CONCAT(@n, ' missing'));

SET @n = (SELECT COUNT(*) FROM restaurant r WHERE r.facilitytype IS NOT NULL
            AND NOT EXISTS (SELECT 1 FROM facility_type f WHERE f.facility_type = r.facilitytype));
CALL t_check('lookup: every facility type is in facility_type', @n = 0, CONCAT(@n, ' missing'));

SET @n = (SELECT COUNT(*) FROM inspection i WHERE i.`type` IS NOT NULL
            AND NOT EXISTS (SELECT 1 FROM inspection_type t WHERE t.inspection_type = i.`type`));
CALL t_check('lookup: every inspection type is in inspection_type', @n = 0, CONCAT(@n, ' missing'));

SET @n = (SELECT COUNT(*) FROM violation v
          WHERE NOT EXISTS (SELECT 1 FROM severity_lookup s WHERE s.severity_name = v.severity)
             OR (v.observationtype IS NOT NULL AND NOT EXISTS
                   (SELECT 1 FROM observation_type o WHERE o.observation_type = v.observationtype))
             OR (v.violationtype IS NOT NULL AND NOT EXISTS
                   (SELECT 1 FROM violation_type_lookup t WHERE t.violation_type = v.violationtype)));
CALL t_check('lookup: every severity, observation type and violation type is in its lookup',
             @n = 0, CONCAT(@n, ' violations with a missing lookup value'));

SET @n = (SELECT (SELECT COUNT(*) FROM city_lookup WHERE TRIM(city_name) = '')
               + (SELECT COUNT(*) FROM facility_type WHERE TRIM(facility_type) = '')
               + (SELECT COUNT(*) FROM inspection_type WHERE TRIM(inspection_type) = '')
               + (SELECT COUNT(*) FROM observation_type WHERE TRIM(observation_type) = '')
               + (SELECT COUNT(*) FROM violation_type_lookup WHERE TRIM(violation_type) = ''));
CALL t_check('lookup: no blank values in any lookup table', @n = 0, CONCAT(@n, ' blank rows'));

-- =====================================================================
-- 4. Functions
-- =====================================================================
SET @section = '4 functions';

CALL t_check('fn_letter_grade: boundaries',
             fn_letter_grade(100) = 'A' AND fn_letter_grade(90) = 'A'
             AND fn_letter_grade(89.5) = 'B' AND fn_letter_grade(80) = 'B'
             AND fn_letter_grade(79.5) = 'C' AND fn_letter_grade(70) = 'C'
             AND fn_letter_grade(69.5) = 'F' AND fn_letter_grade(0) = 'F'
             AND fn_letter_grade(NULL) IS NULL,
             '100,90->A  89.5,80->B  79.5,70->C  69.5,0->F  NULL->NULL');

SET @sample = (SELECT hsisid FROM inspection GROUP BY hsisid ORDER BY COUNT(*) DESC, hsisid LIMIT 1);
SET @expected = (SELECT ROUND(AVG(score), 2) FROM inspection WHERE hsisid = @sample);
CALL t_check('fn_avg_score: matches a hand-written AVG',
             fn_avg_score(@sample) = @expected,
             CONCAT('restaurant ', @sample, ': ', fn_avg_score(@sample), ' vs ', @expected));

CALL t_check('fn_avg_score: NULL for an unknown restaurant', fn_avg_score(999999999) IS NULL, NULL);

SET @expected = (SELECT COUNT(*) FROM violation WHERE hsisid = @sample AND severity = 'Priority');
CALL t_check('fn_priority_violations: all time (NULL start) matches a hand-written COUNT',
             fn_priority_violations(@sample, NULL) = @expected,
             CONCAT(fn_priority_violations(@sample, NULL), ' vs ', @expected));

SET @since = @as_of - INTERVAL 2 YEAR;
SET @expected = (SELECT COUNT(*) FROM violation
                 WHERE hsisid = @sample AND severity = 'Priority' AND `date` >= @since);
CALL t_check('fn_priority_violations: with a start date matches a hand-written COUNT',
             fn_priority_violations(@sample, @since) = @expected,
             CONCAT(fn_priority_violations(@sample, @since), ' vs ', @expected));

CALL t_check('fn_priority_violations: 0 for an unknown restaurant',
             fn_priority_violations(999999999, NULL) = 0, NULL);

-- =====================================================================
-- 5. Summary table, view and flags agree with the raw tables
-- =====================================================================
SET @section = '5 stats + view';

SET @n = (SELECT COUNT(*) FROM restaurant r
          WHERE NOT EXISTS (SELECT 1 FROM restaurant_stats s WHERE s.hsisid = r.hsisid));
CALL t_check('restaurant_stats: every restaurant has a stats row', @n = 0, CONCAT(@n, ' missing'));

SET @n = (
  SELECT COUNT(*)
  FROM restaurant_stats s
  LEFT JOIN (SELECT hsisid, COUNT(*) AS n, MAX(`date`) AS d, ROUND(AVG(score), 2) AS a
             FROM inspection GROUP BY hsisid) i ON i.hsisid = s.hsisid
  WHERE s.inspection_count <> COALESCE(i.n, 0)
     OR NOT (s.latest_inspection <=> i.d)
     OR NOT (s.avg_score <=> i.a));
CALL t_check('restaurant_stats: count, latest date and average match the inspection table',
             @n = 0, CONCAT(@n, ' mismatched restaurants'));

SET @n = (
  SELECT COUNT(*)
  FROM restaurant_stats s
  LEFT JOIN (SELECT hsisid, score
             FROM (SELECT hsisid, score,
                          ROW_NUMBER() OVER (PARTITION BY hsisid ORDER BY `date` DESC, inspection_id DESC) AS rn
                   FROM inspection) x
             WHERE rn = 1) l ON l.hsisid = s.hsisid
  WHERE NOT (s.latest_score <=> l.score));
CALL t_check('restaurant_stats: latest_score is the score of the newest inspection',
             @n = 0, CONCAT(@n, ' mismatched restaurants'));

SET @n = (
  SELECT COUNT(*)
  FROM restaurant_stats s
  LEFT JOIN (SELECT hsisid, COUNT(*) AS n FROM violation WHERE severity = 'Priority'
             GROUP BY hsisid) v ON v.hsisid = s.hsisid
  WHERE s.priority_violations <> COALESCE(v.n, 0));
CALL t_check('restaurant_stats: priority_violations matches the violation table',
             @n = 0, CONCAT(@n, ' mismatched restaurants'));

SET @latest_rows = (
  SELECT COUNT(*) FROM (
    SELECT hsisid, ROW_NUMBER() OVER (PARTITION BY hsisid ORDER BY `date` DESC, inspection_id DESC) AS rn
    FROM inspection) x WHERE rn = 1);
SET @inspected = (SELECT COUNT(DISTINCT hsisid) FROM inspection);
CALL t_check('latest-inspection logic: exactly one row per inspected restaurant',
             @latest_rows = @inspected, CONCAT(@latest_rows, ' vs ', @inspected));

SET @n = (SELECT COUNT(*) FROM v_inspection_summary);
CALL t_check('v_inspection_summary: one row per inspection (none dropped)',
             @n = @n_insp, CONCAT(@n, ' vs ', @n_insp));

SET @n = (SELECT SUM(violation_count) FROM v_inspection_summary);
CALL t_check('v_inspection_summary: violation counts add up to the violation table',
             @n = @n_viol, CONCAT(@n, ' vs ', @n_viol));

SET @a = (SELECT SUM(priority_count) FROM v_inspection_summary);
SET @b = (SELECT SUM(priority_foundation_count) FROM v_inspection_summary);
SET @c = (SELECT SUM(core_count) FROM v_inspection_summary);
CALL t_check('v_inspection_summary: severity counts add up to the violation table',
             @a = (SELECT COUNT(*) FROM violation WHERE severity = 'Priority')
             AND @b = (SELECT COUNT(*) FROM violation WHERE severity = 'Priority Foundation')
             AND @c = (SELECT COUNT(*) FROM violation WHERE severity = 'Core'),
             CONCAT(@a, ' / ', @b, ' / ', @c));

SET @a = (SELECT SUM(points_deducted) FROM v_inspection_summary);
SET @b = (SELECT COALESCE(SUM(pointvalue), 0) FROM violation);
CALL t_check('v_inspection_summary: points add up to the violation table',
             @a = @b, CONCAT(@a, ' vs ', @b));

SET @n = (SELECT COUNT(*) FROM restaurant_stats
          WHERE (latest_score IS NOT NULL AND is_flagged <> (latest_score < 80))
             OR (latest_score IS NULL AND is_flagged = TRUE));
CALL t_check('flags: flagged exactly when the latest score is below 80',
             @n = 0, CONCAT(@n, ' restaurants with the wrong flag'));

-- =====================================================================
-- 6. Analysis queries Q1-Q20 (copies of 03_queries.sql)
-- =====================================================================
SET @section = '6 queries';
SET @search_name = 'pizza';
SET @search_city = 'Raleigh';

-- Q1 ------------------------------------------------------------------
DROP TABLE IF EXISTS zz_q1;
CREATE TABLE zz_q1 AS
SELECT r.hsisid, r.name, r.address1, r.city, r.postalcode,
       COALESCE(rs.is_flagged, FALSE) AS is_flagged, rs.latest_score,
       fn_letter_grade(rs.latest_score) AS latest_grade, rs.latest_inspection,
       rs.inspection_count, rs.avg_score
FROM restaurant r
LEFT JOIN restaurant_stats rs ON rs.hsisid = r.hsisid
WHERE (@search_name IS NULL OR @search_name = '' OR r.name LIKE CONCAT('%', @search_name, '%'))
  AND (@search_city IS NULL OR @search_city = '' OR r.city = @search_city)
ORDER BY r.name, r.city;

SET @a = (SELECT COUNT(*) FROM zz_q1);
SET @b = (SELECT COUNT(*) FROM restaurant WHERE LOWER(name) LIKE '%pizza%' AND LOWER(city) = 'raleigh');
CALL t_check('Q1: returns every Raleigh restaurant with "pizza" in its name, and nothing else',
             @a = @b AND NOT EXISTS (SELECT 1 FROM zz_q1 WHERE LOWER(name) NOT LIKE '%pizza%'),
             CONCAT(@a, ' vs ', @b));

-- Q2 ------------------------------------------------------------------
DROP TABLE IF EXISTS zz_q2;
CREATE TABLE zz_q2 AS
SELECT grade, restaurants, pct_of_restaurants
FROM (
    SELECT COALESCE(fn_letter_grade(rs.latest_score), 'Not inspected') AS grade,
           COUNT(*) AS restaurants,
           ROUND(100.0 * COUNT(*) / (SELECT COUNT(*) FROM restaurant), 1) AS pct_of_restaurants
    FROM restaurant r
    LEFT JOIN restaurant_stats rs ON rs.hsisid = r.hsisid
    GROUP BY COALESCE(fn_letter_grade(rs.latest_score), 'Not inspected')
) g
ORDER BY FIELD(grade, 'A', 'B', 'C', 'F', 'Not inspected');

SET @a = (SELECT SUM(restaurants) FROM zz_q2);
SET @b = (SELECT SUM(pct_of_restaurants) FROM zz_q2);
CALL t_check('Q2: grade counts add up to all restaurants and percentages to 100',
             @a = @n_rest AND ABS(@b - 100) <= 0.3,
             CONCAT(@a, ' vs ', @n_rest, ', pct total ', @b));

SET @a = (SELECT restaurants FROM zz_q2 WHERE grade = 'A');
SET @b = (SELECT COUNT(*) FROM restaurant_stats WHERE latest_score >= 90);
CALL t_check('Q2: A count equals restaurants whose latest score is 90+',
             COALESCE(@a, 0) = @b, CONCAT(COALESCE(@a, 0), ' vs ', @b));

-- Q3 ------------------------------------------------------------------
DROP TABLE IF EXISTS zz_q3;
CREATE TABLE zz_q3 AS
SELECT c.city_name AS city,
       COUNT(DISTINCT s.hsisid) AS restaurants,
       COUNT(s.inspection_id) AS inspections,
       ROUND(AVG(s.score), 2) AS avg_score,
       ROUND(100 * AVG(s.score < 90), 1) AS pct_below_A,
       ROUND(AVG(s.violation_count), 2) AS avg_violations_per_inspection
FROM city_lookup c
JOIN restaurant r ON r.city = c.city_name
JOIN v_inspection_summary s ON s.hsisid = r.hsisid
WHERE s.inspection_date >= @as_of - INTERVAL 3 YEAR
GROUP BY c.city_id, c.city_name
HAVING COUNT(DISTINCT s.hsisid) >= 10
ORDER BY avg_score DESC;

SET @city = (SELECT city FROM zz_q3 ORDER BY inspections DESC LIMIT 1);
SET @a = (SELECT avg_score FROM zz_q3 WHERE city = @city);
SET @b = (SELECT ROUND(AVG(i.score), 2) FROM inspection i JOIN restaurant r ON r.hsisid = i.hsisid
          WHERE r.city = @city AND i.`date` >= @as_of - INTERVAL 3 YEAR);
CALL t_check('Q3: only cities with 10+ restaurants, and the busiest city''s average matches the raw table',
             NOT EXISTS (SELECT 1 FROM zz_q3 WHERE restaurants < 10)
             AND (@city IS NULL OR @a = @b),
             CONCAT(COALESCE(@city, 'no rows'), ': ', COALESCE(@a, '-'), ' vs ', COALESCE(@b, '-')));

-- Q4 ------------------------------------------------------------------
DROP TABLE IF EXISTS zz_q4;
CREATE TABLE zz_q4 AS
SELECT r.hsisid, r.name, r.address1, r.city, rs.latest_score, rs.is_flagged,
       COUNT(DISTINCT v.inspection_id) AS inspections_with_priority_violations,
       COUNT(v.violation_id) AS total_priority_violations,
       fn_avg_score(r.hsisid) AS avg_score_all_time
FROM restaurant r
JOIN violation v ON v.hsisid = r.hsisid
LEFT JOIN restaurant_stats rs ON rs.hsisid = r.hsisid
WHERE v.severity = 'Priority' AND v.`date` >= @as_of - INTERVAL 2 YEAR
GROUP BY r.hsisid, r.name, r.address1, r.city, rs.latest_score, rs.is_flagged
HAVING COUNT(DISTINCT v.inspection_id) >= 3
ORDER BY inspections_with_priority_violations DESC, total_priority_violations DESC
LIMIT 25;

SET @a = (SELECT COUNT(*) FROM zz_q4);
SET @b = (SELECT COUNT(*) FROM (SELECT hsisid FROM violation
                                WHERE severity = 'Priority' AND `date` >= @as_of - INTERVAL 2 YEAR
                                GROUP BY hsisid HAVING COUNT(DISTINCT inspection_id) >= 3) x);
CALL t_check('Q4: every row has 3+ inspections with Priority violations, up to 25 rows',
             NOT EXISTS (SELECT 1 FROM zz_q4 WHERE inspections_with_priority_violations < 3)
             AND @a = LEAST(@b, 25),
             CONCAT(@a, ' rows, ', @b, ' qualifying restaurants'));

-- Q5 ------------------------------------------------------------------
DROP TABLE IF EXISTS zz_q5;
CREATE TABLE zz_q5 AS
SELECT v.violationcode AS violation_code,
       ANY_VALUE(v.shortdesc) AS example_description,
       COUNT(*) AS times_cited,
       ROUND(100.0 * COUNT(*) / (SELECT COUNT(*) FROM violation), 2) AS pct_of_all_violations,
       ROUND(AVG(v.pointvalue), 2) AS avg_points,
       ROUND(100 * AVG(v.severity = 'Priority'), 1) AS pct_priority
FROM violation v
GROUP BY v.violationcode
ORDER BY times_cited DESC
LIMIT 15;

SET @a = (SELECT MAX(times_cited) FROM zz_q5);
SET @b = (SELECT MAX(n) FROM (SELECT COUNT(*) AS n FROM violation GROUP BY violationcode) x);
CALL t_check('Q5: at most 15 codes, and the top count matches the most-cited code',
             (SELECT COUNT(*) FROM zz_q5) <= 15 AND @a = @b
             AND (SELECT SUM(pct_of_all_violations) FROM zz_q5) <= 100.1,
             CONCAT(@a, ' vs ', @b));

-- Q6 ------------------------------------------------------------------
DROP TABLE IF EXISTS zz_q6;
CREATE TABLE zz_q6 AS
SELECT YEAR(inspection_date) AS yr,
       COUNT(*) AS inspections,
       ROUND(AVG(score), 2) AS avg_score,
       ROUND(100 * AVG(score < 90), 1) AS pct_below_A,
       ROUND(AVG(violation_count), 2) AS avg_violations_per_inspection,
       ROUND(AVG(priority_count), 2) AS avg_priority_per_inspection,
       ROUND(AVG(points_deducted), 2) AS avg_points_deducted
FROM v_inspection_summary
GROUP BY YEAR(inspection_date)
ORDER BY yr;

SET @a = (SELECT SUM(inspections) FROM zz_q6);
CALL t_check('Q6: yearly inspection counts add up to all inspections',
             @a = @n_insp, CONCAT(@a, ' vs ', @n_insp));

-- Q7 ------------------------------------------------------------------
DROP TABLE IF EXISTS zz_q7;
CREATE TABLE zz_q7 AS
WITH scored AS (
    SELECT i.hsisid, i.inspection_id, i.`date` AS inspection_date, i.score,
           LAG(i.score) OVER w AS previous_score,
           LAG(i.`date`) OVER w AS previous_date,
           ROW_NUMBER() OVER (PARTITION BY i.hsisid
                              ORDER BY i.`date` DESC, i.inspection_id DESC) AS newest_first
    FROM inspection i
    WINDOW w AS (PARTITION BY i.hsisid ORDER BY i.`date`, i.inspection_id)
)
SELECT r.hsisid, r.name, r.city, s.previous_date, s.previous_score, s.inspection_date,
       s.score AS current_score, ROUND(s.score - s.previous_score, 1) AS score_change
FROM scored s
JOIN restaurant r ON r.hsisid = s.hsisid
WHERE s.newest_first = 1
  AND s.previous_score IS NOT NULL
  AND s.score - s.previous_score <= -5
  AND s.inspection_date >= @as_of - INTERVAL 1 YEAR
ORDER BY score_change, s.inspection_date DESC
LIMIT 25;

SET @n = (SELECT COUNT(*) FROM zz_q7 q JOIN restaurant_stats s ON s.hsisid = q.hsisid
          WHERE q.score_change > -5 OR q.inspection_date <> s.latest_inspection
             OR q.current_score <> s.latest_score OR q.previous_date >= q.inspection_date
             OR q.inspection_date < @as_of - INTERVAL 1 YEAR);
CALL t_check('Q7: every row is a restaurant''s latest inspection, in the last year, 5+ points down',
             @n = 0 AND (SELECT COUNT(*) FROM zz_q7) <= 25, CONCAT(@n, ' bad rows'));

-- Q8 ------------------------------------------------------------------
DROP TABLE IF EXISTS zz_q8;
CREATE TABLE zz_q8 AS
SELECT ins.inspector,
       COUNT(*) AS inspections,
       ROUND(AVG(s.score), 2) AS avg_score,
       ROUND(AVG(s.score) - (SELECT AVG(score) FROM inspection), 2) AS vs_county_avg,
       ROUND(STDDEV_SAMP(s.score), 2) AS score_std_dev,
       ROUND(AVG(s.violation_count), 2) AS avg_violations,
       ROUND(AVG(s.priority_count), 2) AS avg_priority_violations
FROM inspector ins
JOIN v_inspection_summary s ON s.inspector = ins.inspector
GROUP BY ins.inspector_id, ins.inspector
HAVING COUNT(*) >= 50
ORDER BY vs_county_avg;

SET @a = (SELECT COUNT(*) FROM zz_q8);
SET @b = (SELECT COUNT(*) FROM (SELECT inspector_id FROM inspection WHERE inspector_id IS NOT NULL
                                GROUP BY inspector_id HAVING COUNT(*) >= 50) x);
SET @n = (SELECT COUNT(*) FROM zz_q8
          WHERE ABS(vs_county_avg - (avg_score - (SELECT AVG(score) FROM inspection))) > 0.01);
CALL t_check('Q8: one row per inspector with 50+ inspections, and vs_county_avg = avg - county avg',
             @a = @b AND @n = 0, CONCAT(@a, ' vs ', @b, ' inspectors, ', @n, ' bad differences'));

-- Q9 ------------------------------------------------------------------
DROP TABLE IF EXISTS zz_q9;
CREATE TABLE zz_q9 AS
SELECT ft.facility_type,
       COUNT(DISTINCT r.hsisid) AS restaurants,
       COUNT(s.inspection_id) AS inspections,
       ROUND(AVG(s.score), 2) AS avg_score,
       ROUND(AVG(s.violation_count), 2) AS avg_violations,
       ROUND(AVG(s.priority_count), 2) AS avg_priority_violations
FROM facility_type ft
JOIN restaurant r ON r.facilitytype = ft.facility_type
JOIN v_inspection_summary s ON s.hsisid = r.hsisid
GROUP BY ft.facility_type_id, ft.facility_type
ORDER BY avg_score DESC;

SET @a = (SELECT SUM(inspections) FROM zz_q9);
SET @b = (SELECT COUNT(*) FROM inspection i JOIN restaurant r ON r.hsisid = i.hsisid
          WHERE r.facilitytype IS NOT NULL);
CALL t_check('Q9: inspections by facility type add up to all inspections of typed restaurants',
             @a = @b, CONCAT(@a, ' vs ', @b));

-- Q10 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q10;
CREATE TABLE zz_q10 AS
WITH ranked_scores AS (
    SELECT i.hsisid,
           FIRST_VALUE(i.score) OVER w AS first_score,
           LAST_VALUE(i.score) OVER w AS latest_score_in_period,
           COUNT(*) OVER (PARTITION BY i.hsisid) AS inspections_in_period
    FROM inspection i
    WHERE i.`date` >= @as_of - INTERVAL 3 YEAR
    WINDOW w AS (PARTITION BY i.hsisid ORDER BY i.`date`, i.inspection_id
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
)
SELECT r.hsisid, r.name, r.city,
       MAX(rs.first_score) AS first_score,
       MAX(rs.latest_score_in_period) AS latest_score,
       MAX(rs.latest_score_in_period) - MAX(rs.first_score) AS score_improvement,
       MAX(rs.inspections_in_period) AS inspections_in_period
FROM ranked_scores rs
JOIN restaurant r ON r.hsisid = rs.hsisid
WHERE rs.inspections_in_period >= 3
GROUP BY r.hsisid, r.name, r.city
HAVING score_improvement > 0
ORDER BY score_improvement DESC
LIMIT 20;

SET @h = (SELECT hsisid FROM zz_q10 ORDER BY score_improvement DESC, hsisid LIMIT 1);
SET @a = (SELECT score FROM inspection WHERE hsisid = @h AND `date` >= @as_of - INTERVAL 3 YEAR
          ORDER BY `date`, inspection_id LIMIT 1);
SET @b = (SELECT score FROM inspection WHERE hsisid = @h AND `date` >= @as_of - INTERVAL 3 YEAR
          ORDER BY `date` DESC, inspection_id DESC LIMIT 1);
CALL t_check('Q10: every row improved with 3+ inspections, and the top row''s first/latest scores are right',
             NOT EXISTS (SELECT 1 FROM zz_q10 WHERE score_improvement <= 0 OR inspections_in_period < 3)
             AND (@h IS NULL OR ((SELECT first_score FROM zz_q10 WHERE hsisid = @h) = @a
                                 AND (SELECT latest_score FROM zz_q10 WHERE hsisid = @h) = @b)),
             CONCAT(COALESCE(@h, 'no rows'), ': ', COALESCE(@a, '-'), ' -> ', COALESCE(@b, '-')));

-- Q11 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q11;
CREATE TABLE zz_q11 AS
WITH zip_stats AS (
    SELECT z.postalcode,
           COUNT(s.inspection_id) AS inspections,
           SUM(s.priority_count) AS priority_violations,
           AVG(s.score) AS avg_score
    FROM zip_code z
    JOIN restaurant r ON r.postalcode = z.postalcode
    JOIN v_inspection_summary s ON s.hsisid = r.hsisid
    WHERE s.inspection_date >= @as_of - INTERVAL 3 YEAR AND z.postalcode <> '00000'
    GROUP BY z.postalcode
    HAVING COUNT(s.inspection_id) >= 30
)
SELECT RANK() OVER (ORDER BY priority_violations / inspections DESC) AS risk_rank,
       postalcode AS zip, inspections, priority_violations,
       ROUND(priority_violations / inspections, 2) AS priority_per_inspection,
       ROUND(avg_score, 2) AS avg_score
FROM zip_stats
ORDER BY risk_rank
LIMIT 15;

SET @a = (SELECT MAX(priority_per_inspection) FROM zz_q11);
SET @b = (SELECT MAX(priority_per_inspection) FROM zz_q11 WHERE risk_rank = 1);
CALL t_check('Q11: 30+ inspections per ZIP, no 00000, and rank 1 has the highest rate',
             NOT EXISTS (SELECT 1 FROM zz_q11 WHERE inspections < 30 OR zip = '00000')
             AND (@a IS NULL OR @a = @b) AND (SELECT COUNT(*) FROM zz_q11) <= 15,
             CONCAT(COALESCE(@a, '-'), ' vs ', COALESCE(@b, '-')));

-- Q12 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q12;
CREATE TABLE zz_q12 AS
SELECT c.city_name AS city,
       COUNT(v.violation_id) AS violations,
       ROUND(100 * SUM(sl.severity_name = 'Priority') / COUNT(v.violation_id), 1) AS pct_priority,
       ROUND(100 * SUM(sl.severity_name = 'Priority Foundation') / COUNT(v.violation_id), 1) AS pct_priority_foundation,
       ROUND(100 * SUM(sl.severity_name = 'Core') / COUNT(v.violation_id), 1) AS pct_core
FROM city_lookup c
JOIN restaurant r ON r.city = c.city_name
JOIN violation v ON v.hsisid = r.hsisid
JOIN severity_lookup sl ON sl.severity_name = v.severity
GROUP BY c.city_id, c.city_name
HAVING COUNT(v.violation_id) >= 200
ORDER BY pct_priority DESC;

SET @n = (SELECT COUNT(*) FROM zz_q12
          WHERE ABS(pct_priority + pct_priority_foundation + pct_core - 100) > 0.2 OR violations < 200);
CALL t_check('Q12: each city has 200+ violations and its three percentages add up to 100',
             @n = 0, CONCAT(@n, ' bad cities'));

-- Q13 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q13;
CREATE TABLE zz_q13 AS
SELECT r.hsisid, r.name, r.address1, r.city, r.postalcode, rs.latest_score,
       fn_letter_grade(rs.latest_score) AS latest_grade, rs.latest_inspection,
       rs.priority_violations, rs.inspection_count
FROM restaurant_stats rs
JOIN restaurant r ON r.hsisid = rs.hsisid
WHERE rs.is_flagged = TRUE
ORDER BY rs.latest_score, r.name;

SET @a = (SELECT COUNT(*) FROM zz_q13);
SET @b = (SELECT COUNT(*) FROM restaurant_stats WHERE latest_score < 80);
CALL t_check('Q13: lists exactly the restaurants whose latest score is below 80',
             @a = @b AND NOT EXISTS (SELECT 1 FROM zz_q13 WHERE latest_score >= 80),
             CONCAT(@a, ' vs ', @b));

-- Q14 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q14;
CREATE TABLE zz_q14 AS
SELECT r.hsisid, r.name, r.address1, r.city, r.facilitytype AS facility_type,
       r.restaurantopendate AS open_date, COUNT(*) OVER () AS total_never_inspected
FROM restaurant r
WHERE NOT EXISTS (SELECT 1 FROM inspection i WHERE i.hsisid = r.hsisid)
ORDER BY r.restaurantopendate DESC, r.name;

SET @a = (SELECT COUNT(*) FROM zz_q14);
SET @b = @n_rest - @inspected;
CALL t_check('Q14: lists every never-inspected restaurant and the total column agrees',
             @a = @b AND COALESCE((SELECT MAX(total_never_inspected) FROM zz_q14), 0) = @b,
             CONCAT(@a, ' vs ', @b));

-- Q15 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q15;
CREATE TABLE zz_q15 AS
SELECT it.inspection_type,
       COUNT(s.inspection_id) AS inspections,
       ROUND(AVG(s.score), 2) AS avg_score,
       ROUND(AVG(s.violation_count), 2) AS avg_violations,
       ROUND(AVG(s.priority_count), 2) AS avg_priority_violations
FROM inspection_type it
LEFT JOIN v_inspection_summary s ON s.inspection_type = it.inspection_type
GROUP BY it.inspection_type_id, it.inspection_type
ORDER BY inspections DESC, it.inspection_type;

SET @a = (SELECT SUM(inspections) FROM zz_q15);
SET @b = (SELECT COUNT(*) FROM inspection WHERE `type` IS NOT NULL);
CALL t_check('Q15: counts by type add up to all inspections that have a type',
             @a = @b, CONCAT(@a, ' vs ', @b));

-- Q16 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q16;
CREATE TABLE zz_q16 AS
SELECT r.hsisid, r.name, r.address1, r.city, rs.latest_inspection,
       DATEDIFF(@as_of, rs.latest_inspection) AS days_since_last_inspection,
       rs.latest_score, fn_letter_grade(rs.latest_score) AS latest_grade, rs.is_flagged
FROM restaurant_stats rs
JOIN restaurant r ON r.hsisid = rs.hsisid
WHERE rs.latest_inspection < @as_of - INTERVAL 1 YEAR
ORDER BY rs.latest_inspection, r.name;

SET @a = (SELECT COUNT(*) FROM zz_q16);
SET @b = (SELECT COUNT(*) FROM (SELECT hsisid FROM inspection GROUP BY hsisid
                                HAVING MAX(`date`) < @as_of - INTERVAL 1 YEAR) x);
CALL t_check('Q16: lists exactly the restaurants last inspected over a year before the cutoff',
             @a = @b AND NOT EXISTS (SELECT 1 FROM zz_q16 WHERE days_since_last_inspection <= 365),
             CONCAT(@a, ' vs ', @b));

-- Q17 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q17;
CREATE TABLE zz_q17 AS
SELECT r.hsisid, r.name, r.city, v.violationcode AS violation_code,
       ANY_VALUE(v.shortdesc) AS example_description,
       COUNT(DISTINCT v.inspection_id) AS inspections_cited,
       MIN(v.`date`) AS first_cited, MAX(v.`date`) AS last_cited
FROM violation v
JOIN restaurant r ON r.hsisid = v.hsisid
GROUP BY r.hsisid, r.name, r.city, v.violationcode
HAVING COUNT(DISTINCT v.inspection_id) >= 3
ORDER BY inspections_cited DESC, last_cited DESC, r.name
LIMIT 50;

SET @a = (SELECT COUNT(*) FROM zz_q17);
SET @b = (SELECT COUNT(*) FROM (SELECT hsisid FROM violation GROUP BY hsisid, violationcode
                                HAVING COUNT(DISTINCT inspection_id) >= 3) x);
CALL t_check('Q17: every row is the same code at 3+ inspections, up to 50 rows',
             NOT EXISTS (SELECT 1 FROM zz_q17 WHERE inspections_cited < 3 OR first_cited > last_cited)
             AND @a = LEAST(@b, 50),
             CONCAT(@a, ' rows, ', @b, ' qualifying restaurant/code pairs'));

-- Q18 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q18;
CREATE TABLE zz_q18 AS
SELECT c.city_name AS city,
       COUNT(v.violation_id) AS violations,
       COALESCE(SUM(vt.violation_type = 'R'), 0) AS repeat_violations,
       ROUND(100 * COALESCE(SUM(vt.violation_type = 'R'), 0) / COUNT(v.violation_id), 1) AS pct_repeat,
       COALESCE(SUM(vt.violation_type = 'CDI'), 0) AS corrected_on_site,
       ROUND(100 * COALESCE(SUM(vt.violation_type = 'CDI'), 0) / COUNT(v.violation_id), 1) AS pct_corrected_on_site
FROM city_lookup c
JOIN restaurant r ON r.city = c.city_name
JOIN violation v ON v.hsisid = r.hsisid
LEFT JOIN violation_type_lookup vt ON vt.violation_type = v.violationtype
GROUP BY c.city_id, c.city_name
HAVING COUNT(v.violation_id) >= 200
ORDER BY pct_repeat DESC;

SET @a = (SELECT SUM(repeat_violations) FROM zz_q18);
SET @b = (SELECT COUNT(*) FROM violation v JOIN restaurant r ON r.hsisid = v.hsisid
          WHERE v.violationtype = 'R'
            AND r.city IN (SELECT city FROM zz_q18));
CALL t_check('Q18: repeat counts match the violation table and shares stay within 0-100%',
             COALESCE(@a, 0) = @b
             AND NOT EXISTS (SELECT 1 FROM zz_q18
                             WHERE repeat_violations + corrected_on_site > violations
                                OR pct_repeat NOT BETWEEN 0 AND 100
                                OR pct_corrected_on_site NOT BETWEEN 0 AND 100),
             CONCAT(COALESCE(@a, 0), ' vs ', @b));

CALL t_check('Q18: the R and CDI codes it counts exist in violation_type_lookup',
             (SELECT COUNT(*) FROM violation_type_lookup WHERE violation_type IN ('R', 'CDI')) = 2,
             (SELECT GROUP_CONCAT(violation_type ORDER BY violation_type) FROM violation_type_lookup));

-- Q19 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q19;
CREATE TABLE zz_q19 AS
SELECT MONTH(inspection_date) AS month_no,
       MONTHNAME(inspection_date) AS month,
       COUNT(*) AS inspections,
       ROUND(AVG(score), 2) AS avg_score,
       ROUND(100 * AVG(score < 90), 1) AS pct_below_A,
       ROUND(AVG(violation_count), 2) AS avg_violations_per_inspection,
       ROUND(AVG(priority_count), 2) AS avg_priority_per_inspection
FROM v_inspection_summary
GROUP BY MONTH(inspection_date), MONTHNAME(inspection_date)
ORDER BY month_no;

SET @a = (SELECT SUM(inspections) FROM zz_q19);
CALL t_check('Q19: at most 12 months, numbered 1-12, adding up to all inspections',
             @a = @n_insp AND (SELECT COUNT(*) FROM zz_q19) <= 12
             AND NOT EXISTS (SELECT 1 FROM zz_q19 WHERE month_no NOT BETWEEN 1 AND 12),
             CONCAT(@a, ' vs ', @n_insp));

-- Q20 -----------------------------------------------------------------
DROP TABLE IF EXISTS zz_q20;
CREATE TABLE zz_q20 AS
SELECT ins.inspector,
       COUNT(i.inspection_id) AS inspections,
       COUNT(DISTINCT i.hsisid) AS restaurants,
       COUNT(DISTINCT z.postalcode) AS zip_codes,
       ROUND(AVG(i.score), 2) AS avg_score
FROM inspector ins
JOIN inspection i ON i.inspector_id = ins.inspector_id
JOIN restaurant r ON r.hsisid = i.hsisid
LEFT JOIN zip_code z ON z.postalcode = r.postalcode AND z.postalcode <> '00000'
WHERE i.`date` > @as_of - INTERVAL 1 YEAR
GROUP BY ins.inspector_id, ins.inspector
ORDER BY inspections DESC, ins.inspector;

SET @a = (SELECT SUM(inspections) FROM zz_q20);
SET @b = (SELECT COUNT(*) FROM inspection
          WHERE inspector_id IS NOT NULL AND `date` > @as_of - INTERVAL 1 YEAR);
CALL t_check('Q20: last-year workloads add up to all last-year inspections, with restaurants <= inspections',
             COALESCE(@a, 0) = @b
             AND NOT EXISTS (SELECT 1 FROM zz_q20 WHERE restaurants > inspections OR zip_codes > restaurants),
             CONCAT(COALESCE(@a, 0), ' vs ', @b));

DROP TABLE IF EXISTS zz_q1, zz_q2, zz_q3, zz_q4, zz_q5, zz_q6, zz_q7, zz_q8, zz_q9, zz_q10,
                     zz_q11, zz_q12, zz_q13, zz_q14, zz_q15, zz_q16, zz_q17, zz_q18, zz_q19, zz_q20;

-- =====================================================================
-- 7. Add / update restaurant
-- =====================================================================
SET @section = '7 add + update';

CALL sp_add_restaurant(@t1, '  Test Kitchen  ', '1 Test St', '   ', 'Raleigh',
                       '27601', '(919) 555-0100', '2020-01-01', 'Restaurant');
CALL t_check('sp_add_restaurant: inserts and trims the name',
             (SELECT name FROM restaurant WHERE hsisid = @t1) = 'Test Kitchen', NULL);
CALL t_check('sp_add_restaurant: blank address line 2 is stored as NULL, state is NC',
             EXISTS (SELECT 1 FROM restaurant WHERE hsisid = @t1 AND address2 IS NULL AND state = 'NC'),
             NULL);
CALL t_check('sp_add_restaurant: creates an empty, unflagged stats row',
             EXISTS (SELECT 1 FROM restaurant_stats WHERE hsisid = @t1
                     AND inspection_count = 0 AND latest_score IS NULL AND is_flagged = FALSE),
             NULL);
CALL t_check('fn_avg_score: NULL for a restaurant with no inspections', fn_avg_score(@t1) IS NULL, NULL);

CALL t_expect_error('sp_add_restaurant: duplicate HSISID is rejected', 'already exists',
  "CALL sp_add_restaurant(999900001,'Dup','1 St',NULL,'Raleigh','27601',NULL,NULL,NULL)");
CALL t_expect_error('sp_add_restaurant: HSISID 0 is rejected', 'positive',
  "CALL sp_add_restaurant(0,'Zero','1 St',NULL,'Raleigh','27601',NULL,NULL,NULL)");
CALL t_expect_error('sp_add_restaurant: missing HSISID is rejected', 'positive',
  "CALL sp_add_restaurant(NULL,'None','1 St',NULL,'Raleigh','27601',NULL,NULL,NULL)");
CALL t_expect_error('trigger: 4-digit ZIP is rejected on insert', '5 digits',
  "CALL sp_add_restaurant(999900002,'Bad Zip','1 St',NULL,'Raleigh','2760',NULL,NULL,NULL)");
CALL t_expect_error('trigger: ZIP with a letter is rejected on insert', '5 digits',
  "CALL sp_add_restaurant(999900002,'Bad Zip','1 St',NULL,'Raleigh','27a01',NULL,NULL,NULL)");
CALL t_expect_error('trigger: blank city is rejected on insert', 'required',
  "CALL sp_add_restaurant(999900002,'No City','1 St',NULL,'   ','27601',NULL,NULL,NULL)");
CALL t_expect_error('trigger: blank name is rejected on update', 'required',
  "CALL sp_update_restaurant(999900001,'   ','1 Test St',NULL,'Raleigh','27601',NULL,'Restaurant')");
CALL t_expect_error('trigger: 3-digit ZIP is rejected on update', '5 digits',
  "CALL sp_update_restaurant(999900001,'Test Kitchen','1 Test St',NULL,'Raleigh','276',NULL,'Restaurant')");
CALL t_expect_error('sp_update_restaurant: unknown restaurant is rejected', 'not found',
  "CALL sp_update_restaurant(999999999,'X','1 St',NULL,'Raleigh','27601',NULL,NULL)");
CALL t_check('rejected inserts saved nothing',
             NOT EXISTS (SELECT 1 FROM restaurant WHERE hsisid IN (0, @t2)), NULL);

CALL sp_update_restaurant(@t1, 'Test Kitchen', '1 Test St', NULL, 'Raleigh',
                          '27601', '(919) 555-0199', 'Restaurant');
CALL t_check('trigger: phone change is written to restaurant_audit with old and new values',
             EXISTS (SELECT 1 FROM restaurant_audit
                     WHERE hsisid = @t1 AND field_name = 'phone'
                       AND old_value = '(919) 555-0100' AND new_value = '(919) 555-0199'
                       AND changed_by IS NOT NULL),
             NULL);
CALL t_check('trigger: unchanged fields and rejected updates are not audited',
             (SELECT COUNT(*) FROM restaurant_audit WHERE hsisid = @t1) = 1,
             CONCAT((SELECT COUNT(*) FROM restaurant_audit WHERE hsisid = @t1), ' audit rows'));

-- A restaurant in a brand-new city, ZIP and facility type.
CALL sp_add_restaurant(@t3, 'Zz Test Diner', '3 Test St', NULL, 'Zz Test City',
                       '99991', NULL, NULL, 'Zz Test Facility');
CALL t_check('trigger: a new restaurant''s city, ZIP and facility type are added to the lookups',
             EXISTS (SELECT 1 FROM city_lookup WHERE city_name = 'Zz Test City')
             AND EXISTS (SELECT 1 FROM zip_code WHERE postalcode = '99991')
             AND EXISTS (SELECT 1 FROM facility_type WHERE facility_type = 'Zz Test Facility'),
             NULL);

CALL sp_update_restaurant(@t3, 'Zz Test Diner Renamed', '33 Test St', 'Ste 2', 'Zz Test City Two',
                          '99992', '(919) 555-0303', 'Zz Test Facility Two');
CALL t_expect_error(
    'foreign key: a city in use cannot be deleted from city_lookup',
    'foreign key constraint',
    "DELETE FROM city_lookup WHERE city_name = 'Zz Test City Two'"
);
CALL t_check('trigger: changing all 7 fields writes 7 audit rows, one per field',
             (SELECT COUNT(DISTINCT field_name) FROM restaurant_audit WHERE hsisid = @t3) = 7
             AND (SELECT COUNT(*) FROM restaurant_audit WHERE hsisid = @t3) = 7,
             (SELECT GROUP_CONCAT(field_name ORDER BY audit_id) FROM restaurant_audit WHERE hsisid = @t3));
CALL t_check('trigger: an edited restaurant''s new city, ZIP and facility type are added to the lookups',
             EXISTS (SELECT 1 FROM city_lookup WHERE city_name = 'Zz Test City Two')
             AND EXISTS (SELECT 1 FROM zip_code WHERE postalcode = '99992')
             AND EXISTS (SELECT 1 FROM facility_type WHERE facility_type = 'Zz Test Facility Two'),
             NULL);

-- =====================================================================
-- 8. Record inspection
-- =====================================================================
SET @section = '8 record inspection';

CALL sp_record_inspection(@t1, '2024-01-15', 72.5, 'Inspection', 'Test Inspector', 'Routine visit',
  '[{"question_no": 4,  "violation_code": "2-201.11", "severity": "priority",
     "short_desc": "Employee health", "point_value": 3, "violation_type": "zzt",
     "observation_type": "ZZO"},
    {"question_no": 14, "violation_code": " 4-601.11 ", "severity": "Core",
     "short_desc": "Food-contact surfaces clean", "point_value": 1.5}]',
  @insp1);
SET @test_inspector = (SELECT inspector_id FROM inspector WHERE inspector = 'Test Inspector');

CALL t_check('sp_record_inspection: returns the new inspection id',
             @insp1 IS NOT NULL AND EXISTS (SELECT 1 FROM inspection WHERE inspection_id = @insp1),
             CONCAT('id ', COALESCE(@insp1, 'NULL')));
CALL t_check('sp_record_inspection: creates a new inspector and links the inspection to it',
             (SELECT inspector_id FROM inspection WHERE inspection_id = @insp1) = @test_inspector, NULL);
CALL t_check('sp_record_inspection: both violations saved, linked, with the inspection''s inspector',
             (SELECT COUNT(*) FROM violation
              WHERE inspection_id = @insp1 AND hsisid = @t1 AND `date` = '2024-01-15'
                AND inspector_id = @test_inspector) = 2,
             NULL);
CALL t_check('trigger: severity normalized (priority -> Priority), type upper-cased, code trimmed',
             EXISTS (SELECT 1 FROM violation WHERE inspection_id = @insp1
                     AND severity = 'Priority' AND violationtype = 'ZZT')
             AND EXISTS (SELECT 1 FROM violation WHERE inspection_id = @insp1
                         AND violationcode = '4-601.11'),
             NULL);
CALL t_check('trigger: new violation and observation types are added to their lookups',
             EXISTS (SELECT 1 FROM violation_type_lookup WHERE violation_type = 'ZZT')
             AND EXISTS (SELECT 1 FROM observation_type WHERE observation_type = 'ZZO'),
             NULL);
CALL t_check('view: the new inspection shows 2 violations, 1 Priority, 4.5 points',
             EXISTS (SELECT 1 FROM v_inspection_summary WHERE inspection_id = @insp1
                     AND violation_count = 2 AND priority_count = 1 AND core_count = 1
                     AND points_deducted = 4.5 AND inspector = 'Test Inspector'),
             NULL);
CALL t_check('trigger: score 72.5 flags the restaurant',
             (SELECT is_flagged FROM restaurant_stats WHERE hsisid = @t1) = TRUE, NULL);
CALL t_check('trigger: FLAGGED entry written to restaurant_flag_log with the score',
             EXISTS (SELECT 1 FROM restaurant_flag_log
                     WHERE hsisid = @t1 AND inspection_id = @insp1 AND action = 'FLAGGED' AND score = 72.5),
             NULL);
CALL t_check('trigger: restaurant_stats refreshed (count, average, latest score, priority count)',
             EXISTS (SELECT 1 FROM restaurant_stats WHERE hsisid = @t1
                     AND inspection_count = 1 AND avg_score = 72.5 AND latest_score = 72.5
                     AND latest_inspection = '2024-01-15' AND priority_violations = 1),
             NULL);

CALL sp_record_inspection(@t1, '2024-03-01', 96, 'Zz Test Type', 'test inspector', NULL, NULL, @insp2);
CALL t_expect_error(
    'foreign key: an inspection type in use cannot be deleted',
    'foreign key constraint',
    "DELETE FROM inspection_type WHERE inspection_type = 'Zz Test Type'"
);
CALL t_check('sp_record_inspection: reuses an existing inspector (name match ignores case)',
             (SELECT COUNT(*) FROM inspector WHERE LOWER(inspector) = 'test inspector') = 1
             AND (SELECT inspector_id FROM inspection WHERE inspection_id = @insp2) = @test_inspector,
             NULL);
CALL t_check('trigger: a new inspection type is added to inspection_type',
             EXISTS (SELECT 1 FROM inspection_type WHERE inspection_type = 'Zz Test Type'), NULL);
CALL t_check('trigger: later score of 96 clears the flag and logs CLEARED',
             (SELECT is_flagged FROM restaurant_stats WHERE hsisid = @t1) = FALSE
             AND EXISTS (SELECT 1 FROM restaurant_flag_log
                         WHERE hsisid = @t1 AND inspection_id = @insp2 AND action = 'CLEARED'), NULL);

CALL sp_record_inspection(@t1, '2023-06-01', 60, 'Inspection', 'Test Inspector', NULL, NULL, @insp_old);
CALL t_check('trigger: back-filled OLD inspection (score 60) does not re-flag or change the latest score',
             EXISTS (SELECT 1 FROM restaurant_stats WHERE hsisid = @t1
                     AND is_flagged = FALSE AND latest_score = 96 AND latest_inspection = '2024-03-01'),
             NULL);
CALL t_check('fn_avg_score: includes the new inspections',
             fn_avg_score(@t1) = ROUND((72.5 + 96 + 60) / 3, 2),
             CONCAT(fn_avg_score(@t1)));

-- Flag boundaries on a second restaurant.
CALL sp_add_restaurant(@t4, 'Zz Flag Test', '4 Test St', NULL, 'Raleigh', '27601', NULL, NULL, NULL);
CALL sp_record_inspection(@t4, '2024-01-01', 85, 'Inspection', 'Test Inspector', NULL, NULL, @f1);
CALL t_check('flag: a first score of 85 does not flag, and logs nothing',
             (SELECT is_flagged FROM restaurant_stats WHERE hsisid = @t4) = FALSE
             AND NOT EXISTS (SELECT 1 FROM restaurant_flag_log WHERE hsisid = @t4), NULL);
CALL sp_record_inspection(@t4, '2024-02-01', 79.5, 'Inspection', 'Test Inspector', NULL, NULL, @f2);
CALL t_check('flag: 79.5 (just below 80) flags',
             (SELECT is_flagged FROM restaurant_stats WHERE hsisid = @t4) = TRUE, NULL);
CALL sp_record_inspection(@t4, '2024-02-15', 70, 'Inspection', 'Test Inspector', NULL, NULL, @f3);
CALL t_check('flag: a second low score keeps the flag without a duplicate FLAGGED log',
             (SELECT is_flagged FROM restaurant_stats WHERE hsisid = @t4) = TRUE
             AND (SELECT COUNT(*) FROM restaurant_flag_log WHERE hsisid = @t4 AND action = 'FLAGGED') = 1, NULL);
CALL sp_record_inspection(@t4, '2024-03-01', 80, 'Inspection', 'Test Inspector', NULL, NULL, @f4);
CALL t_check('flag: exactly 80 clears the flag and logs CLEARED',
             (SELECT is_flagged FROM restaurant_stats WHERE hsisid = @t4) = FALSE
             AND EXISTS (SELECT 1 FROM restaurant_flag_log
                         WHERE hsisid = @t4 AND inspection_id = @f4 AND action = 'CLEARED' AND score = 80), NULL);

-- Transaction: one bad violation must roll back the whole inspection.
CALL t_expect_error('transaction: invalid violation severity raises an error', 'Severity must be',
  "CALL sp_record_inspection(999900001,'2024-05-01',85,'Inspection','Brand New Tester',NULL,
     '[{\"question_no\":1,\"violation_code\":\"3-101.11\",\"severity\":\"Core\",\"short_desc\":\"ok\",\"point_value\":1},
       {\"question_no\":2,\"violation_code\":\"3-201.11\",\"severity\":\"Severe\",\"short_desc\":\"bad\",\"point_value\":2}]', @x)");
CALL t_check('transaction: ...and NOTHING from that inspection was saved',
             NOT EXISTS (SELECT 1 FROM inspection WHERE hsisid = @t1 AND `date` = '2024-05-01')
             AND NOT EXISTS (SELECT 1 FROM violation WHERE hsisid = @t1 AND `date` = '2024-05-01'),
             NULL);
CALL t_check('transaction: ...not even the new inspector it would have created',
             NOT EXISTS (SELECT 1 FROM inspector WHERE inspector = 'Brand New Tester'), NULL);
CALL t_check('transaction: stats and flag log unchanged after the rollback',
             (SELECT inspection_count FROM restaurant_stats WHERE hsisid = @t1) = 3
             AND (SELECT latest_score FROM restaurant_stats WHERE hsisid = @t1) = 96
             AND (SELECT COUNT(*) FROM restaurant_flag_log WHERE hsisid = @t1) = 2, NULL);

-- Validation.
CALL t_expect_error('validation: score above 100 is rejected', 'between 0 and 100',
  "CALL sp_record_inspection(999900001,'2024-06-01',150,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: negative score is rejected', 'between 0 and 100',
  "CALL sp_record_inspection(999900001,'2024-06-01',-1,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: missing score is rejected', 'required',
  "CALL sp_record_inspection(999900001,'2024-06-01',NULL,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: missing date is rejected', 'required',
  "CALL sp_record_inspection(999900001,NULL,90,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: future inspection date is rejected', 'future',
  "CALL sp_record_inspection(999900001, CURDATE() + INTERVAL 10 DAY, 90,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: second inspection on the same date is rejected', 'already has',
  "CALL sp_record_inspection(999900001,'2024-01-15',90,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: unknown restaurant is rejected', 'not found',
  "CALL sp_record_inspection(999999999,'2024-01-15',90,'Inspection','T',NULL,NULL,@x)");
CALL t_expect_error('validation: blank inspector name is rejected', 'Inspector name',
  "CALL sp_record_inspection(999900001,'2024-06-01',90,'Inspection','   ',NULL,NULL,@x)");
CALL t_expect_error('validation: missing inspector name is rejected', 'Inspector name',
  "CALL sp_record_inspection(999900001,'2024-06-01',90,'Inspection',NULL,NULL,NULL,@x)");
CALL t_expect_error('validation: violations that are not a JSON array are rejected', 'JSON array',
  "CALL sp_record_inspection(999900001,'2024-06-01',90,'Inspection','T',NULL,'{\"question_no\":1}',@x)");
CALL t_expect_error('validation: violation missing question number is rejected', 'questionno',
  "CALL sp_record_inspection(999900001,'2024-07-01',90,'Inspection','T',NULL,
     '[{\"violation_code\":\"3-101.11\",\"severity\":\"Core\",\"short_desc\":\"x\",\"point_value\":1}]', @x)");
CALL t_expect_error('trigger: negative violation points are rejected', 'negative',
  "CALL sp_record_inspection(999900001,'2024-07-01',90,'Inspection','T',NULL,
     '[{\"question_no\":1,\"violation_code\":\"3-101.11\",\"severity\":\"Core\",\"short_desc\":\"x\",\"point_value\":-1}]', @x)");
CALL t_expect_error('trigger: blank violation code is rejected', 'code is required',
  "CALL sp_record_inspection(999900001,'2024-07-01',90,'Inspection','T',NULL,
     '[{\"question_no\":1,\"violation_code\":\"  \",\"severity\":\"Core\",\"short_desc\":\"x\",\"point_value\":1}]', @x)");
CALL t_expect_error('trigger: blank violation description is rejected', 'description is required',
  "CALL sp_record_inspection(999900001,'2024-07-01',90,'Inspection','T',NULL,
     '[{\"question_no\":1,\"violation_code\":\"3-101.11\",\"severity\":\"Core\",\"short_desc\":\" \",\"point_value\":1}]', @x)");
CALL t_check('validation: none of the rejected calls saved anything',
             (SELECT COUNT(*) FROM inspection WHERE hsisid = @t1) = 3
             AND NOT EXISTS (SELECT 1 FROM inspector WHERE inspector = 'T'), NULL);

-- Direct inserts into violation (the trigger guards the table itself).
CALL t_expect_error('trigger: violation attached to another restaurant''s inspection is rejected',
  'does not match',
  CONCAT("INSERT INTO violation (inspection_id, hsisid, `date`, questionno, violationcode, severity, shortdesc, inspector_id) ",
         "VALUES (", @insp1, ", ", @sample, ", '2024-01-15', 1, '3-101.11', 'Core', 'x', ", @test_inspector, ")"));
CALL t_expect_error('trigger: violation for an inspection that does not exist is rejected',
  'does not exist',
  CONCAT("INSERT INTO violation (inspection_id, hsisid, `date`, questionno, violationcode, severity, shortdesc, inspector_id) ",
         "VALUES (-1, NULL, '2024-01-15', 1, '3-101.11', 'Core', 'x', ", @test_inspector, ")"));

INSERT INTO violation (inspection_id, hsisid, `date`, questionno, violationcode, severity, shortdesc, inspector_id)
VALUES (@insp1, NULL, '1999-01-01', 20, '6-501.12', 'CORE', 'Cleaning', @test_inspector);
CALL t_check('trigger: a violation takes its restaurant and date from its inspection',
             EXISTS (SELECT 1 FROM violation WHERE inspection_id = @insp1 AND questionno = 20
                     AND hsisid = @t1 AND `date` = '2024-01-15' AND severity = 'Core'), NULL);

-- An inspection with no violations.
CALL sp_record_inspection(@t1, '2024-04-01', 91, ' Inspection ', 'Test Inspector', '   ', '[]', @insp3);
CALL t_check('sp_record_inspection: an empty violations list saves the inspection alone',
             EXISTS (SELECT 1 FROM inspection WHERE inspection_id = @insp3)
             AND NOT EXISTS (SELECT 1 FROM violation WHERE inspection_id = @insp3), NULL);
CALL t_check('trigger: inspection type is trimmed and a blank description is stored as NULL',
             EXISTS (SELECT 1 FROM inspection WHERE inspection_id = @insp3
                     AND `type` = 'Inspection' AND description IS NULL), NULL);
CALL t_check('trigger: restaurant_stats current after all inspections (4, latest 2024-04-01 at 91)',
             EXISTS (SELECT 1 FROM restaurant_stats WHERE hsisid = @t1
                     AND inspection_count = 4 AND latest_score = 91 AND latest_inspection = '2024-04-01'
                     AND avg_score = ROUND((72.5 + 96 + 60 + 91) / 4, 2)), NULL);

-- =====================================================================
-- 9. Events
-- =====================================================================
SET @section = '9 events';

CALL t_check('events: both events exist, are enabled and recur',
             (SELECT COUNT(*) FROM information_schema.EVENTS
              WHERE EVENT_SCHEMA = 'safeplate' AND STATUS = 'ENABLED' AND EVENT_TYPE = 'RECURRING'
                AND EVENT_NAME IN ('ev_nightly_refresh_stats', 'ev_weekly_purge_audit')) = 2, NULL);
CALL t_check('events: nightly refresh runs every day, purge every week',
             EXISTS (SELECT 1 FROM information_schema.EVENTS WHERE EVENT_SCHEMA = 'safeplate'
                     AND EVENT_NAME = 'ev_nightly_refresh_stats' AND INTERVAL_VALUE = '1' AND INTERVAL_FIELD = 'DAY')
             AND EXISTS (SELECT 1 FROM information_schema.EVENTS WHERE EVENT_SCHEMA = 'safeplate'
                     AND EVENT_NAME = 'ev_weekly_purge_audit' AND INTERVAL_VALUE = '1' AND INTERVAL_FIELD = 'WEEK'),
             NULL);
CALL t_check('events: event_scheduler is ON',
             @@GLOBAL.event_scheduler = 'ON', CONCAT('event_scheduler = ', @@GLOBAL.event_scheduler));

-- The nightly event's body, run by hand: a full refresh must repair bad rows.
UPDATE restaurant_stats SET inspection_count = -1, latest_score = 0, avg_score = 0 WHERE hsisid = @t1;
CALL sp_refresh_restaurant_stats(NULL);
CALL t_check('event body (full refresh) repairs a corrupted stats row',
             EXISTS (SELECT 1 FROM restaurant_stats WHERE hsisid = @t1
                     AND inspection_count = 4 AND latest_score = 91), NULL);
CALL t_check('event body (full refresh) leaves flags alone',
             (SELECT is_flagged FROM restaurant_stats WHERE hsisid = @t4) = FALSE, NULL);

-- The weekly purge's condition, limited to the test restaurant.
INSERT INTO restaurant_audit (hsisid, field_name, old_value, new_value, changed_by, changed_at)
VALUES (@t1, 'name', 'Old', 'Older', 'test', NOW() - INTERVAL 3 YEAR);
DELETE FROM restaurant_audit WHERE changed_at < NOW() - INTERVAL 2 YEAR AND hsisid = @t1;
CALL t_check('event body (weekly purge) removes edit history older than 2 years and keeps the rest',
             NOT EXISTS (SELECT 1 FROM restaurant_audit WHERE hsisid = @t1 AND changed_at < NOW() - INTERVAL 2 YEAR)
             AND EXISTS (SELECT 1 FROM restaurant_audit WHERE hsisid = @t1 AND field_name = 'phone'), NULL);

-- =====================================================================
-- 10. Clean up test data
-- =====================================================================
SET @section = '10 cleanup';

CALL t_cleanup();
CALL t_check('cleanup: test restaurants, inspections, flags and audit rows removed',
             NOT EXISTS (SELECT 1 FROM restaurant WHERE hsisid BETWEEN 999900001 AND 999900005)
             AND NOT EXISTS (SELECT 1 FROM inspection WHERE hsisid BETWEEN 999900001 AND 999900005)
             AND NOT EXISTS (SELECT 1 FROM restaurant_flag_log WHERE hsisid BETWEEN 999900001 AND 999900005)
             AND NOT EXISTS (SELECT 1 FROM restaurant_audit WHERE hsisid BETWEEN 999900001 AND 999900005), NULL);
CALL t_check('cleanup: test inspectors and lookup values removed',
             NOT EXISTS (SELECT 1 FROM inspector WHERE inspector IN ('Test Inspector', 'T', 'Brand New Tester'))
             AND NOT EXISTS (SELECT 1 FROM city_lookup WHERE city_name LIKE 'Zz Test%')
             AND NOT EXISTS (SELECT 1 FROM facility_type WHERE facility_type LIKE 'Zz Test%')
             AND NOT EXISTS (SELECT 1 FROM zip_code WHERE postalcode IN ('99991', '99992'))
             AND NOT EXISTS (SELECT 1 FROM inspection_type WHERE inspection_type = 'Zz Test Type')
             AND NOT EXISTS (SELECT 1 FROM violation_type_lookup WHERE violation_type = 'ZZT')
             AND NOT EXISTS (SELECT 1 FROM observation_type WHERE observation_type = 'ZZO'), NULL);
CALL t_check('cleanup: row counts are back to where they started',
             (SELECT COUNT(*) FROM restaurant) = @n_rest
             AND (SELECT COUNT(*) FROM inspection) = @n_insp
             AND (SELECT COUNT(*) FROM violation) = @n_viol,
             NULL);

-- =====================================================================
-- Results
-- =====================================================================
SELECT test_id, IF(passed, 'PASS', 'FAIL') AS result, section, test_name, detail
FROM zz_test_results
ORDER BY test_id;

SELECT section,
       CONCAT(SUM(passed), ' / ', COUNT(*)) AS passed
FROM zz_test_results
GROUP BY section
ORDER BY MIN(test_id);

SELECT CONCAT(SUM(passed), ' / ', COUNT(*), ' tests passed') AS summary
FROM zz_test_results;

DROP PROCEDURE t_check;
DROP PROCEDURE t_expect_error;
DROP PROCEDURE t_cleanup;
-- zz_test_results is kept so you can screenshot it; DROP TABLE zz_test_results; when done.

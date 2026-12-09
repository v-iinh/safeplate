USE safeplate;
SET SQL_SAFE_UPDATES = 0;

-- ---------------------------------------------------------------------
-- Clean slate for everything this file creates
-- ---------------------------------------------------------------------
DROP EVENT     IF EXISTS ev_nightly_refresh_stats;
DROP EVENT     IF EXISTS ev_weekly_purge_audit;
DROP TRIGGER   IF EXISTS trg_restaurant_before_insert;
DROP TRIGGER   IF EXISTS trg_restaurant_before_update;
DROP TRIGGER   IF EXISTS trg_restaurant_after_insert;
DROP TRIGGER   IF EXISTS trg_restaurant_after_update;
DROP TRIGGER   IF EXISTS trg_inspection_before_insert;
DROP TRIGGER   IF EXISTS trg_inspection_after_insert;
DROP TRIGGER   IF EXISTS trg_violation_before_insert;
DROP TRIGGER   IF EXISTS trg_violation_after_insert;
DROP PROCEDURE IF EXISTS sp_refresh_restaurant_stats;
DROP PROCEDURE IF EXISTS sp_search_restaurants;
DROP PROCEDURE IF EXISTS sp_restaurant_report;
DROP PROCEDURE IF EXISTS sp_add_restaurant;
DROP PROCEDURE IF EXISTS sp_update_restaurant;
DROP PROCEDURE IF EXISTS sp_record_inspection;
DROP PROCEDURE IF EXISTS sp_add_index_if_missing;
DROP FUNCTION  IF EXISTS fn_letter_grade;
DROP FUNCTION  IF EXISTS fn_avg_score;
DROP FUNCTION  IF EXISTS fn_priority_violations;
DROP VIEW      IF EXISTS v_inspection_summary;
DROP TABLE     IF EXISTS restaurant_flag_log;
DROP TABLE     IF EXISTS restaurant_stats;
DROP TABLE     IF EXISTS restaurant_audit;

-- ---------------------------------------------------------------------
-- Supporting tables
-- ---------------------------------------------------------------------
CREATE TABLE restaurant_stats (
  hsisid               BIGINT       NOT NULL,
  inspection_count     INT          NOT NULL DEFAULT 0,
  avg_score            DECIMAL(5,2) NULL,
  latest_score         DECIMAL(4,1) NULL,
  latest_inspection    DATE         NULL,
  priority_violations  INT          NOT NULL DEFAULT 0,
  is_flagged           BOOLEAN      NOT NULL DEFAULT FALSE,   -- set by trg_inspection_after_insert
  refreshed_at         TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (hsisid),
  INDEX idx_stats_latest_score (latest_score),
  CONSTRAINT fk_stats_restaurant FOREIGN KEY (hsisid)
    REFERENCES restaurant (hsisid) ON DELETE CASCADE
);

CREATE TABLE restaurant_flag_log (
  log_id         INT          NOT NULL AUTO_INCREMENT,
  hsisid         BIGINT       NOT NULL,
  inspection_id  INT          NULL,
  action         ENUM('FLAGGED','CLEARED') NOT NULL,
  score          DECIMAL(4,1) NULL,
  logged_at      TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (log_id),
  INDEX idx_flag_log_restaurant (hsisid, logged_at),
  CONSTRAINT fk_flag_log_restaurant FOREIGN KEY (hsisid)
    REFERENCES restaurant (hsisid) ON DELETE CASCADE,
  CONSTRAINT fk_flag_log_inspection FOREIGN KEY (inspection_id)
    REFERENCES inspection (inspection_id) ON DELETE CASCADE
);

-- No foreign key on purpose: the audit trail should outlive a deleted restaurant.
CREATE TABLE restaurant_audit (
  audit_id    INT          NOT NULL AUTO_INCREMENT,
  hsisid      BIGINT       NOT NULL,
  field_name  VARCHAR(50)  NOT NULL,
  old_value   VARCHAR(255) NULL,
  new_value   VARCHAR(255) NULL,
  changed_by  VARCHAR(100) NULL,
  changed_at  TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (audit_id),
  INDEX idx_audit_restaurant (hsisid, changed_at)
);

-- One row per inspection with its violation totals.
CREATE VIEW v_inspection_summary AS
SELECT
       i.inspection_id,
       i.hsisid,
       i.`date` AS inspection_date,
       i.score,
       i.`type` AS inspection_type,
       ins.inspector,
       COUNT(v.violation_id) AS violation_count,
       COALESCE(SUM(v.severity = 'Priority'), 0) AS priority_count,
       COALESCE(SUM(v.severity = 'Priority Foundation'), 0) AS priority_foundation_count,
       COALESCE(SUM(v.severity = 'Core'), 0) AS core_count,
       COALESCE(SUM(v.pointvalue), 0) AS points_deducted
FROM inspection i
LEFT JOIN inspector ins            -- LEFT: keep inspections with no inspector on file
    ON ins.inspector_id = i.inspector_id
LEFT JOIN violation v
    ON v.inspection_id = i.inspection_id
GROUP BY
       i.inspection_id,
       i.hsisid,
       i.`date`,
       i.score,
       i.`type`,
       ins.inspector;

DELIMITER $$

-- Adds an index only if it isn't there yet (MySQL has no CREATE INDEX IF NOT EXISTS).
CREATE PROCEDURE sp_add_index_if_missing(IN p_table VARCHAR(64), IN p_index VARCHAR(64), IN p_cols VARCHAR(255))
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.STATISTICS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND INDEX_NAME = p_index) THEN
    SET @ddl = CONCAT('CREATE INDEX ', p_index, ' ON ', p_table, ' (', p_cols, ')');
    PREPARE s FROM @ddl;
    EXECUTE s;
    DEALLOCATE PREPARE s;
  END IF;
END$$

-- =====================================================================
-- FUNCTIONS
-- =====================================================================

CREATE FUNCTION fn_letter_grade(p_score DECIMAL(5,2))
RETURNS CHAR(1)
DETERMINISTIC NO SQL
BEGIN
  RETURN CASE
           WHEN p_score IS NULL THEN NULL
           WHEN p_score >= 90 THEN 'A'
           WHEN p_score >= 80 THEN 'B'
           WHEN p_score >= 70 THEN 'C'
           ELSE 'F'
         END;
END$$

CREATE FUNCTION fn_avg_score(p_hsisid BIGINT)
RETURNS DECIMAL(5,2)
READS SQL DATA
BEGIN
  DECLARE v_avg DECIMAL(5,2);
  SELECT ROUND(AVG(score), 2) INTO v_avg
  FROM inspection
  WHERE hsisid = p_hsisid;
  RETURN v_avg;
END$$

CREATE FUNCTION fn_priority_violations(p_hsisid BIGINT, p_since DATE)
RETURNS INT
READS SQL DATA
BEGIN
  DECLARE v_count INT;
  SELECT COUNT(*) INTO v_count
  FROM violation
  WHERE hsisid = p_hsisid
    AND severity = 'Priority'
    AND `date` >= COALESCE(p_since, '1900-01-01');
  RETURN v_count;
END$$

-- =====================================================================
-- PROCEDURES
-- =====================================================================

-- Rebuilds restaurant_stats for one restaurant, or all of them when p_hsisid
-- is NULL. Leaves is_flagged alone (the inspection trigger owns that column).
CREATE PROCEDURE sp_refresh_restaurant_stats(IN p_hsisid BIGINT)
BEGIN
  INSERT INTO restaurant_stats
    (hsisid, inspection_count, avg_score, latest_score, latest_inspection, priority_violations)
  SELECT dt.hsisid, dt.n_count, dt.n_avg, dt.n_latest_score, dt.n_latest_date, dt.n_priority
  FROM (
    SELECT r.hsisid,
           COUNT(i.inspection_id)       AS n_count,
           ROUND(AVG(i.score), 2)       AS n_avg,
           MAX(latest.score)            AS n_latest_score,
           MAX(i.`date`)                AS n_latest_date,
           COALESCE(MAX(pv.cnt), 0)     AS n_priority
    FROM restaurant r
    LEFT JOIN inspection i ON i.hsisid = r.hsisid
    LEFT JOIN (
      SELECT hsisid, score
      FROM (SELECT hsisid, score,
                   ROW_NUMBER() OVER (PARTITION BY hsisid
                                      ORDER BY `date` DESC, inspection_id DESC) AS rn
            FROM inspection
            WHERE p_hsisid IS NULL OR hsisid = p_hsisid) ranked
      WHERE rn = 1
    ) latest ON latest.hsisid = r.hsisid
    LEFT JOIN (
      SELECT hsisid, COUNT(*) AS cnt
      FROM violation
      WHERE severity = 'Priority'
        AND (p_hsisid IS NULL OR hsisid = p_hsisid)
      GROUP BY hsisid
    ) pv ON pv.hsisid = r.hsisid
    WHERE p_hsisid IS NULL OR r.hsisid = p_hsisid
    GROUP BY r.hsisid
  ) dt
  ON DUPLICATE KEY UPDATE
    inspection_count    = dt.n_count,
    avg_score           = dt.n_avg,
    latest_score        = dt.n_latest_score,
    latest_inspection   = dt.n_latest_date,
    priority_violations = dt.n_priority;
END$$

-- Search for the app. Every filter is optional (NULL or '' = ignore).
CREATE PROCEDURE sp_search_restaurants(
  IN p_name          VARCHAR(100),
  IN p_city          VARCHAR(50),
  IN p_min_score     DECIMAL(4,1),
  IN p_flagged_only  BOOLEAN,
  IN p_limit         INT
)
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 500 THEN
    SET p_limit = 100;
  END IF;

  SELECT r.hsisid, r.name, r.address1, r.city,
         r.postalcode                     AS postal_code,
         r.facilitytype                   AS facility_type,
         COALESCE(s.is_flagged, FALSE)    AS is_flagged,
         s.latest_score,
         fn_letter_grade(s.latest_score)  AS grade,
         s.latest_inspection,
         s.inspection_count,
         s.avg_score
  FROM restaurant r
  LEFT JOIN restaurant_stats s ON s.hsisid = r.hsisid
  WHERE (p_name IS NULL OR p_name = '' OR r.name LIKE CONCAT('%', p_name, '%'))
    AND (p_city IS NULL OR p_city = '' OR r.city = p_city)
    AND (p_min_score IS NULL OR s.latest_score >= p_min_score)
    AND (p_flagged_only IS NULL OR p_flagged_only = FALSE OR s.is_flagged = TRUE)
  ORDER BY r.name, r.city
  LIMIT p_limit;
END$$

-- Everything the restaurant page needs, as three result sets.
CREATE PROCEDURE sp_restaurant_report(IN p_hsisid BIGINT)
BEGIN
  -- 1) profile + summary
  SELECT r.hsisid, r.name, r.address1, r.address2, r.city, r.state,
         r.postalcode           AS postal_code,
         r.phonenumber          AS phone_number,
         r.restaurantopendate   AS open_date,
         r.facilitytype         AS facility_type,
         COALESCE(s.is_flagged, FALSE) AS is_flagged,
         s.inspection_count, s.avg_score, s.latest_score, s.latest_inspection,
         s.priority_violations,
         fn_letter_grade(s.latest_score) AS grade
  FROM restaurant r
  LEFT JOIN restaurant_stats s ON s.hsisid = r.hsisid
  WHERE r.hsisid = p_hsisid;

  -- 2) inspection history, newest first, with the change from the previous inspection
  SELECT v.inspection_id, v.inspection_date, v.score,
         fn_letter_grade(v.score) AS grade,
         v.score - LAG(v.score) OVER (ORDER BY v.inspection_date, v.inspection_id) AS change_from_previous,
         v.inspection_type, v.inspector,
         v.violation_count, v.priority_count, v.points_deducted
  FROM v_inspection_summary v
  WHERE v.hsisid = p_hsisid
  ORDER BY v.inspection_date DESC, v.inspection_id DESC;

  -- 3) violations, newest first, most serious first
SELECT
       v.violation_id,
       v.inspection_id,
       v.`date` AS violation_date,
       v.violationcode AS violation_code,
       v.severity,
       v.shortdesc AS short_desc,
       v.pointvalue AS point_value,
       v.comments,
       ins.inspector AS inspected_by
FROM violation v
JOIN inspector ins
     ON ins.inspector_id = v.inspector_id
WHERE v.hsisid = p_hsisid
ORDER BY v.`date` DESC,
         FIELD(v.severity, 'Priority', 'Priority Foundation', 'Core'),
         v.violation_id;
END$$

CREATE PROCEDURE sp_add_restaurant(
  IN p_hsisid         BIGINT,
  IN p_name           VARCHAR(100),
  IN p_address1       VARCHAR(100),
  IN p_address2       VARCHAR(50),
  IN p_city           VARCHAR(50),
  IN p_postalcode     VARCHAR(10),
  IN p_phone          VARCHAR(25),
  IN p_open_date      DATE,
  IN p_facility_type  VARCHAR(50)
)
BEGIN
  DECLARE EXIT HANDLER FOR 1062
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A restaurant with that HSISID already exists.';

  IF p_hsisid IS NULL OR p_hsisid <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'HSISID must be a positive number.';
  END IF;

  INSERT INTO restaurant
    (hsisid, name, address1, address2, city, state, postalcode,
     phonenumber, restaurantopendate, facilitytype)
  VALUES
    (p_hsisid, p_name, p_address1, p_address2, p_city, 'NC', p_postalcode,
     p_phone, p_open_date, p_facility_type);

  CALL sp_refresh_restaurant_stats(p_hsisid);
END$$

CREATE PROCEDURE sp_update_restaurant(
  IN p_hsisid         BIGINT,
  IN p_name           VARCHAR(100),
  IN p_address1       VARCHAR(100),
  IN p_address2       VARCHAR(50),
  IN p_city           VARCHAR(50),
  IN p_postalcode     VARCHAR(10),
  IN p_phone          VARCHAR(25),
  IN p_facility_type  VARCHAR(50)
)
BEGIN
  IF NOT EXISTS (SELECT 1 FROM restaurant WHERE hsisid = p_hsisid) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Restaurant not found.';
  END IF;

  UPDATE restaurant
  SET name         = p_name,
      address1     = p_address1,
      address2     = p_address2,
      city         = p_city,
      postalcode   = p_postalcode,
      phonenumber  = p_phone,
      facilitytype = p_facility_type
  WHERE hsisid = p_hsisid;
END$$

-- TRANSACTION: records one inspection and all of its violations together.
-- p_violations is a JSON array, e.g.
--   '[{"question_no": 4, "violation_code": "2-201.11", "severity": "Priority",
--      "short_desc": "Employee health policy", "point_value": 1.5,
--      "comments": "..."}]'
-- If any violation is invalid, NOTHING is saved (the inspection is rolled back
-- too, along with the flag and stats changes the triggers made).
CREATE PROCEDURE sp_record_inspection(
  IN  p_hsisid           BIGINT,
  IN  p_date             DATE,
  IN  p_score            DECIMAL(4,1),
  IN  p_type             VARCHAR(50),
  IN  p_inspector        VARCHAR(100),
  IN  p_description      TEXT,
  IN  p_violations       JSON,
  OUT p_inspection_id    INT
)
BEGIN
  DECLARE v_inspector_id INT;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET p_inspection_id = NULL;
    RESIGNAL;
  END;

  IF NOT EXISTS (SELECT 1 FROM restaurant WHERE hsisid = p_hsisid) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Restaurant not found (unknown HSISID).';
  END IF;
  IF p_date IS NULL OR p_score IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Inspection date and score are required.';
  END IF;
  IF EXISTS (SELECT 1 FROM inspection WHERE hsisid = p_hsisid AND `date` = p_date) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This restaurant already has an inspection on that date.';
  END IF;
  IF p_inspector IS NULL OR TRIM(p_inspector) = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Inspector name is required.';
  END IF;
  IF p_violations IS NOT NULL AND JSON_TYPE(p_violations) <> 'ARRAY' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Violations must be a JSON array.';
  END IF;

  START TRANSACTION;

  -- Inside the transaction, so a new inspector is rolled back too if
  -- anything below fails.
  SET v_inspector_id = (SELECT inspector_id FROM inspector
                        WHERE inspector = TRIM(p_inspector) LIMIT 1);
  IF v_inspector_id IS NULL THEN
    INSERT INTO inspector (inspector) VALUES (TRIM(p_inspector));
    SET v_inspector_id = LAST_INSERT_ID();
  END IF;

INSERT INTO inspection
(
    hsisid,
    score,
    `date`,
    description,
    `type`,
    inspector_id
)
VALUES
(
    p_hsisid,
    p_score,
    p_date,
    p_description,
    p_type,
    v_inspector_id
);

    SET p_inspection_id = LAST_INSERT_ID();

    IF p_violations IS NOT NULL AND JSON_LENGTH(p_violations) > 0 THEN
     INSERT INTO violation
(
 inspection_id,
 hsisid,
 `date`,
 questionno,
 violationcode,
 severity,
 shortdesc,
 inspector_id,
 comments,
 pointvalue,
 observationtype,
 violationtype
)
      SELECT p_inspection_id, p_hsisid, p_date,
             jt.question_no, jt.violation_code, jt.severity, jt.short_desc, v_inspector_id,
             jt.comments, jt.point_value, jt.observation_type, jt.violation_type
      FROM JSON_TABLE(p_violations, '$[*]' COLUMNS (
             question_no      INT           PATH '$.question_no',
             violation_code   VARCHAR(50)   PATH '$.violation_code',
             severity         VARCHAR(20)   PATH '$.severity',
             short_desc       VARCHAR(500)  PATH '$.short_desc',
             inspected_by     VARCHAR(100)  PATH '$.inspected_by',
             comments         VARCHAR(2000) PATH '$.comments',
             point_value      DECIMAL(2,1)  PATH '$.point_value',
             observation_type VARCHAR(3)    PATH '$.observation_type',
             violation_type   VARCHAR(3)    PATH '$.violation_type'
           )) AS jt;
    END IF;

  COMMIT;
END$$

-- =====================================================================
-- TRIGGERS
-- =====================================================================

CREATE TRIGGER trg_restaurant_before_insert
BEFORE INSERT ON restaurant
FOR EACH ROW
BEGIN
  SET NEW.name         = TRIM(NEW.name);
  SET NEW.address1     = TRIM(NEW.address1);
  SET NEW.address2     = NULLIF(TRIM(NEW.address2), '');
  SET NEW.city         = TRIM(NEW.city);
  SET NEW.state        = UPPER(TRIM(NEW.state));
  SET NEW.postalcode   = TRIM(NEW.postalcode);
  SET NEW.phonenumber  = NULLIF(TRIM(NEW.phonenumber), '');
  SET NEW.facilitytype = NULLIF(TRIM(NEW.facilitytype), '');

  IF NEW.name IS NULL OR NEW.name = '' OR NEW.address1 IS NULL OR NEW.address1 = ''
     OR NEW.city IS NULL OR NEW.city = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Name, address and city are required.';
  END IF;
  IF NEW.postalcode IS NULL OR NEW.postalcode NOT REGEXP '^[0-9]{5}$' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'ZIP code must be exactly 5 digits.';
  END IF;
END$$

CREATE TRIGGER trg_restaurant_before_update
BEFORE UPDATE ON restaurant
FOR EACH ROW
BEGIN
  SET NEW.name         = TRIM(NEW.name);
  SET NEW.address1     = TRIM(NEW.address1);
  SET NEW.address2     = NULLIF(TRIM(NEW.address2), '');
  SET NEW.city         = TRIM(NEW.city);
  SET NEW.postalcode   = TRIM(NEW.postalcode);
  SET NEW.phonenumber  = NULLIF(TRIM(NEW.phonenumber), '');
  SET NEW.facilitytype = NULLIF(TRIM(NEW.facilitytype), '');

  IF NEW.name IS NULL OR NEW.name = '' OR NEW.address1 IS NULL OR NEW.address1 = ''
     OR NEW.city IS NULL OR NEW.city = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Name, address and city are required.';
  END IF;
  IF NEW.postalcode IS NULL OR NEW.postalcode NOT REGEXP '^[0-9]{5}$' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'ZIP code must be exactly 5 digits.';
  END IF;
END$$

-- Keep the lookup tables in step with restaurants added or edited later,
-- so a new city, ZIP or facility type shows up in the queries that join
-- through city_lookup, zip_code and facility_type.
CREATE TRIGGER trg_restaurant_after_insert
AFTER INSERT ON restaurant
FOR EACH ROW
BEGIN
  INSERT IGNORE INTO city_lookup (city_name) VALUES (NEW.city);
  INSERT IGNORE INTO zip_code (postalcode) VALUES (NEW.postalcode);
  INSERT IGNORE INTO state_lookup (state_code) VALUES (NEW.state);
  IF NEW.facilitytype IS NOT NULL THEN
    INSERT IGNORE INTO facility_type (facility_type) VALUES (NEW.facilitytype);
  END IF;
END$$

CREATE TRIGGER trg_restaurant_after_update
AFTER UPDATE ON restaurant
FOR EACH ROW
BEGIN
  INSERT IGNORE INTO city_lookup (city_name) VALUES (NEW.city);
  INSERT IGNORE INTO zip_code (postalcode) VALUES (NEW.postalcode);
  IF NEW.facilitytype IS NOT NULL THEN
    INSERT IGNORE INTO facility_type (facility_type) VALUES (NEW.facilitytype);
  END IF;

  IF NOT (OLD.name <=> NEW.name) THEN
    INSERT INTO restaurant_audit (hsisid, field_name, old_value, new_value, changed_by)
    VALUES (NEW.hsisid, 'name', OLD.name, NEW.name, CURRENT_USER());
  END IF;
  IF NOT (OLD.address1 <=> NEW.address1) THEN
    INSERT INTO restaurant_audit (hsisid, field_name, old_value, new_value, changed_by)
    VALUES (NEW.hsisid, 'address', OLD.address1, NEW.address1, CURRENT_USER());
  END IF;
  IF NOT (OLD.address2 <=> NEW.address2) THEN
    INSERT INTO restaurant_audit (hsisid, field_name, old_value, new_value, changed_by)
    VALUES (NEW.hsisid, 'address line 2', OLD.address2, NEW.address2, CURRENT_USER());
  END IF;
  IF NOT (OLD.city <=> NEW.city) THEN
    INSERT INTO restaurant_audit (hsisid, field_name, old_value, new_value, changed_by)
    VALUES (NEW.hsisid, 'city', OLD.city, NEW.city, CURRENT_USER());
  END IF;
  IF NOT (OLD.postalcode <=> NEW.postalcode) THEN
    INSERT INTO restaurant_audit (hsisid, field_name, old_value, new_value, changed_by)
    VALUES (NEW.hsisid, 'ZIP', OLD.postalcode, NEW.postalcode, CURRENT_USER());
  END IF;
  IF NOT (OLD.phonenumber <=> NEW.phonenumber) THEN
    INSERT INTO restaurant_audit (hsisid, field_name, old_value, new_value, changed_by)
    VALUES (NEW.hsisid, 'phone', OLD.phonenumber, NEW.phonenumber, CURRENT_USER());
  END IF;
  IF NOT (OLD.facilitytype <=> NEW.facilitytype) THEN
    INSERT INTO restaurant_audit (hsisid, field_name, old_value, new_value, changed_by)
    VALUES (NEW.hsisid, 'facility type', OLD.facilitytype, NEW.facilitytype, CURRENT_USER());
  END IF;
END$$

CREATE TRIGGER trg_inspection_before_insert
BEFORE INSERT ON inspection
FOR EACH ROW
BEGIN
  SET NEW.`type`      = NULLIF(TRIM(NEW.`type`), '');
  SET NEW.description = NULLIF(TRIM(NEW.description), '');

  -- Scores are out of 100 (the Wake County data ranges from 0 to 100).
  IF NEW.score < 0 OR NEW.score > 100 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Score must be between 0 and 100.';
  END IF;
  IF NEW.`date` > CURDATE() THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Inspection date cannot be in the future.';
  END IF;
END$$

CREATE TRIGGER trg_inspection_after_insert
AFTER INSERT ON inspection
FOR EACH ROW
BEGIN
  DECLARE v_newest_id INT;

  -- Keep the inspection_type lookup in step (for Q15).
  IF NEW.`type` IS NOT NULL THEN
    INSERT IGNORE INTO inspection_type (inspection_type) VALUES (NEW.`type`);
  END IF;

  -- Make sure the restaurant's stats row exists and is current.
  CALL sp_refresh_restaurant_stats(NEW.hsisid);

  SELECT inspection_id INTO v_newest_id
  FROM inspection
  WHERE hsisid = NEW.hsisid
  ORDER BY `date` DESC, inspection_id DESC
  LIMIT 1;

  -- Only the newest inspection decides the flag
  -- (back-filling an old inspection should not change today's status).
  -- Flagged means exactly "latest score below 80", the same rule used for the
  -- initial load at the bottom of this file and shown by the app's badge.
  IF v_newest_id = NEW.inspection_id THEN
    IF NEW.score < 80 THEN
      UPDATE restaurant_stats SET is_flagged = TRUE
      WHERE hsisid = NEW.hsisid AND is_flagged = FALSE;
      IF ROW_COUNT() > 0 THEN
        INSERT INTO restaurant_flag_log (hsisid, inspection_id, action, score)
        VALUES (NEW.hsisid, NEW.inspection_id, 'FLAGGED', NEW.score);
      END IF;
    ELSE
      UPDATE restaurant_stats SET is_flagged = FALSE
      WHERE hsisid = NEW.hsisid AND is_flagged = TRUE;
      IF ROW_COUNT() > 0 THEN
        INSERT INTO restaurant_flag_log (hsisid, inspection_id, action, score)
        VALUES (NEW.hsisid, NEW.inspection_id, 'CLEARED', NEW.score);
      END IF;
    END IF;
  END IF;
END$$

CREATE TRIGGER trg_violation_before_insert
BEFORE INSERT ON violation
FOR EACH ROW
BEGIN
  DECLARE v_insp_hsisid BIGINT;
  DECLARE v_insp_date   DATE;

  -- Normalize severity to the three values used in the Wake County data.
  SET NEW.severity = CASE LOWER(TRIM(NEW.severity))
                       WHEN 'priority'            THEN 'Priority'
                       WHEN 'priority foundation' THEN 'Priority Foundation'
                       WHEN 'core'                THEN 'Core'
                       ELSE NULL
                     END;
  IF NEW.severity IS NULL THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Severity must be Priority, Priority Foundation or Core.';
  END IF;
  IF NEW.pointvalue IS NOT NULL AND NEW.pointvalue < 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Violation points cannot be negative.';
  END IF;
  IF NEW.violationcode IS NULL OR TRIM(NEW.violationcode) = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Violation code is required.';
  END IF;
  IF NEW.shortdesc IS NULL OR TRIM(NEW.shortdesc) = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Violation description is required.';
  END IF;

  SET NEW.violationcode = TRIM(NEW.violationcode);
  SET NEW.violationtype = NULLIF(UPPER(TRIM(NEW.violationtype)), '');

  -- A violation must belong to its inspection's restaurant, on the inspection's date.
  SELECT hsisid, `date` INTO v_insp_hsisid, v_insp_date
  FROM inspection WHERE inspection_id = NEW.inspection_id;
  IF v_insp_hsisid IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Violation refers to an inspection that does not exist.';
  END IF;
  IF NEW.hsisid IS NULL THEN
    SET NEW.hsisid = v_insp_hsisid;
  ELSEIF NEW.hsisid <> v_insp_hsisid THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Violation restaurant does not match its inspection.';
  END IF;
  SET NEW.`date` = v_insp_date;
END$$

CREATE TRIGGER trg_violation_after_insert
AFTER INSERT ON violation
FOR EACH ROW
BEGIN
  -- Keep the violation lookups in step.
  INSERT IGNORE INTO severity_lookup (severity_name) VALUES (NEW.severity);
  IF NEW.observationtype IS NOT NULL THEN
    INSERT IGNORE INTO observation_type (observation_type) VALUES (NEW.observationtype);
  END IF;
  IF NEW.violationtype IS NOT NULL THEN
    INSERT IGNORE INTO violation_type_lookup (violation_type) VALUES (NEW.violationtype);
  END IF;
  CALL sp_refresh_restaurant_stats(NEW.hsisid);
END$$

-- =====================================================================
-- EVENTS  (need the event scheduler, turned on below)
-- =====================================================================

CREATE EVENT ev_nightly_refresh_stats
ON SCHEDULE EVERY 1 DAY
STARTS TIMESTAMP(CURRENT_DATE) + INTERVAL 1 DAY + INTERVAL 2 HOUR
COMMENT 'Full rebuild of restaurant_stats at 2am to catch any drift'
DO CALL sp_refresh_restaurant_stats(NULL)$$

CREATE EVENT ev_weekly_purge_audit
ON SCHEDULE EVERY 1 WEEK
STARTS TIMESTAMP(CURRENT_DATE) + INTERVAL 1 DAY + INTERVAL 3 HOUR
COMMENT 'Keep two years of restaurant edit history'
DO DELETE FROM restaurant_audit WHERE changed_at < NOW() - INTERVAL 2 YEAR$$

DELIMITER ;

-- Speed: lookups by restaurant + date are used everywhere.
CALL sp_add_index_if_missing('inspection', 'idx_inspection_hsisid_date', 'hsisid, `date`');
CALL sp_add_index_if_missing('violation',  'idx_violation_hsisid_date',  'hsisid, `date`');
DROP PROCEDURE sp_add_index_if_missing;

-- Turn on the scheduler so the events actually run (needs admin rights; harmless if already on).
SET GLOBAL event_scheduler = ON;

-- ---------------------------------------------------------------------
-- Initial state for the data loaded by 01 (before these triggers existed)
-- ---------------------------------------------------------------------
CALL sp_refresh_restaurant_stats(NULL);

UPDATE restaurant_stats
SET is_flagged = (latest_score < 80)
WHERE latest_score IS NOT NULL;

SELECT COUNT(*) AS restaurants_with_stats,
       SUM(is_flagged) AS currently_flagged
FROM restaurant_stats;

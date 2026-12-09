DROP DATABASE IF EXISTS safeplate;
CREATE DATABASE safeplate;
USE safeplate;

-- =====================================================
-- Core Tables
-- =====================================================

CREATE TABLE restaurant (
  hsisid BIGINT PRIMARY KEY,
  name VARCHAR(100) NOT NULL,
  address1 VARCHAR(100) NOT NULL,
  address2 VARCHAR(50) NULL,
  city VARCHAR(50) NOT NULL,
  state VARCHAR(2) NOT NULL,
  postalcode VARCHAR(5) NOT NULL,
  phonenumber VARCHAR(25) NULL,
  restaurantopendate DATE NULL,
  facilitytype VARCHAR(50) NULL
);

CREATE TABLE inspector (
  inspector_id INT PRIMARY KEY AUTO_INCREMENT,
  inspector VARCHAR(100) UNIQUE NOT NULL
);

CREATE TABLE inspection (
  inspection_id INT PRIMARY KEY AUTO_INCREMENT,
  hsisid BIGINT NOT NULL,
  score DECIMAL(4,1) NOT NULL,
  date DATE NOT NULL,
  description TEXT NULL,
  type VARCHAR(50) NULL,
  inspector_id INT NULL,

  CONSTRAINT fk_restaurant_inspection
    FOREIGN KEY (hsisid) REFERENCES restaurant(hsisid),

  CONSTRAINT fk_inspector_inspection
    FOREIGN KEY (inspector_id) REFERENCES inspector(inspector_id)
);

CREATE TABLE violation (
  violation_id INT PRIMARY KEY AUTO_INCREMENT,
  inspection_id INT NOT NULL,
  hsisid BIGINT NOT NULL,
  date DATE NOT NULL,
  questionno INT NOT NULL,
  violationcode TEXT NOT NULL,
  severity VARCHAR(20) NOT NULL,
  shortdesc VARCHAR(500) NOT NULL,
  inspector_id INT NOT NULL,
  comments TEXT NULL,
  pointvalue DECIMAL(2,1) NULL,
  observationtype VARCHAR(3) NULL,
  violationtype VARCHAR(3) NULL,

  CONSTRAINT fk_inspection_violation
    FOREIGN KEY (inspection_id) REFERENCES inspection(inspection_id),

  CONSTRAINT fk_inspector_violation
    FOREIGN KEY (inspector_id) REFERENCES inspector(inspector_id)
);

-- =====================================================
-- Lookup Tables
-- =====================================================

CREATE TABLE facility_type (
  facility_type_id INT PRIMARY KEY AUTO_INCREMENT,
  facility_type VARCHAR(50) UNIQUE NOT NULL
);

CREATE TABLE inspection_type (
  inspection_type_id INT PRIMARY KEY AUTO_INCREMENT,
  inspection_type VARCHAR(50) UNIQUE NOT NULL
);

CREATE TABLE severity_lookup (
  severity_id INT PRIMARY KEY AUTO_INCREMENT,
  severity_name VARCHAR(20) UNIQUE NOT NULL
);

CREATE TABLE observation_type (
  observation_type_id INT PRIMARY KEY AUTO_INCREMENT,
  observation_type VARCHAR(10) UNIQUE NOT NULL
);

CREATE TABLE violation_type_lookup (
  violation_type_id INT PRIMARY KEY AUTO_INCREMENT,
  violation_type VARCHAR(10) UNIQUE NOT NULL
);

CREATE TABLE city_lookup (
  city_id INT PRIMARY KEY AUTO_INCREMENT,
  city_name VARCHAR(50) UNIQUE NOT NULL
);

CREATE TABLE zip_code (
  postalcode VARCHAR(5) PRIMARY KEY
);

CREATE TABLE state_lookup (
  state_code VARCHAR(2) PRIMARY KEY
);

-- =====================================================
-- Restaurant Load
-- =====================================================

SET GLOBAL local_infile = 1;

-- >>> CHANGE THIS PATH (1 of 3) <<<
LOAD DATA LOCAL INFILE '/Users/vinh/Documents/GitHub/safeplate/data/clean/restaurants.csv'
INTO TABLE restaurant
FIELDS TERMINATED BY ','
ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 ROWS
(hsisid, name, address1, @address2, city, state, postalcode,
 @phonenumber, @opendate, @facilitytype)
SET address2           = NULLIF(TRIM(@address2), ''),
    phonenumber        = NULLIF(TRIM(@phonenumber), ''),
    restaurantopendate = NULLIF(TRIM(@opendate), ''),
    facilitytype       = NULLIF(TRIM(TRAILING '\r' FROM @facilitytype), '');

-- =====================================================
-- Populate Restaurant Lookup Tables
-- =====================================================

INSERT INTO city_lookup (city_name)
SELECT DISTINCT city
FROM restaurant
WHERE city IS NOT NULL;

INSERT INTO zip_code (postalcode)
SELECT DISTINCT postalcode
FROM restaurant
WHERE postalcode IS NOT NULL;

INSERT INTO state_lookup (state_code)
SELECT DISTINCT state
FROM restaurant
WHERE state IS NOT NULL;

INSERT INTO facility_type (facility_type)
SELECT DISTINCT facilitytype
FROM restaurant
WHERE facilitytype IS NOT NULL;

-- =====================================================
-- Inspection Load (inspectors come from the same file)
-- =====================================================

CREATE TABLE inspection_stage (
  hsisid BIGINT,
  score DECIMAL(4,1),
  date DATE,
  description TEXT,
  type VARCHAR(50),
  inspector VARCHAR(100)
);

-- >>> CHANGE THIS PATH (2 of 3) <<<
LOAD DATA LOCAL INFILE '/Users/vinh/Documents/GitHub/safeplate/data/clean/inspections.csv'
INTO TABLE inspection_stage
FIELDS TERMINATED BY ','
ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 ROWS
(hsisid, score, date, @description, @type, @inspector)
SET description = NULLIF(TRIM(@description), ''),
    type        = NULLIF(TRIM(@type), ''),
    inspector   = NULLIF(TRIM(TRIM(TRAILING '\r' FROM @inspector)), '');

INSERT INTO inspector (inspector)
SELECT DISTINCT inspector
FROM inspection_stage
WHERE inspector IS NOT NULL;

-- LEFT JOIN: an inspection with no inspector name is kept (inspector_id NULL).
INSERT INTO inspection
(hsisid, score, date, description, type, inspector_id)
SELECT
    s.hsisid,
    s.score,
    s.date,
    s.description,
    s.type,
    i.inspector_id
FROM inspection_stage s
JOIN restaurant r
    ON r.hsisid = s.hsisid
LEFT JOIN inspector i
    ON i.inspector = s.inspector;

INSERT INTO inspection_type (inspection_type)
SELECT DISTINCT type
FROM inspection_stage
WHERE type IS NOT NULL;

DROP TABLE inspection_stage;

-- =====================================================
-- Violation Load
-- =====================================================

CREATE TABLE violation_stage (
  hsisid BIGINT,
  date DATE,
  questionno INT,
  violationcode TEXT,
  severity VARCHAR(20),
  shortdesc VARCHAR(500),
  inspectedby VARCHAR(100),
  comments TEXT,
  pointvalue DECIMAL(2,1),
  observationtype VARCHAR(3),
  violationtype VARCHAR(3)
);

-- >>> CHANGE THIS PATH (3 of 3) <<<
LOAD DATA LOCAL INFILE '/Users/vinh/Documents/GitHub/safeplate/data/clean/violations.csv'
INTO TABLE violation_stage
FIELDS TERMINATED BY ','
ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 ROWS
(hsisid, date, @questionno, violationcode, severity, shortdesc, @inspectedby,
 @comments, @pointvalue, @observationtype, @violationtype)
SET questionno      = NULLIF(TRIM(@questionno), ''),
    inspectedby     = NULLIF(TRIM(@inspectedby), ''),
    comments        = NULLIF(TRIM(@comments), ''),
    pointvalue      = NULLIF(TRIM(@pointvalue), ''),
    observationtype = NULLIF(TRIM(@observationtype), ''),
    violationtype   = NULLIF(TRIM(TRIM(TRAILING '\r' FROM @violationtype)), '');

-- Inspectors who appear only in the violations file would otherwise be
-- dropped by the join below. (The inspector column is case-insensitive,
-- so 'JANE DOE' here matches 'Jane Doe' from the inspections file.)
INSERT IGNORE INTO inspector (inspector)
SELECT DISTINCT inspectedby
FROM violation_stage
WHERE inspectedby IS NOT NULL;

INSERT INTO violation
(
  inspection_id,
  hsisid,
  date,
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
SELECT
    i.inspection_id,
    s.hsisid,
    s.date,
    s.questionno,
    s.violationcode,
    s.severity,
    s.shortdesc,
    ins.inspector_id,
    s.comments,
    s.pointvalue,
    s.observationtype,
    s.violationtype
FROM violation_stage s
JOIN (
      SELECT hsisid,
             date,
             MIN(inspection_id) AS inspection_id
      FROM inspection
      GROUP BY hsisid, date
) i
  ON i.hsisid = s.hsisid
 AND i.date = s.date
JOIN inspector ins
  ON ins.inspector = s.inspectedby;

INSERT INTO severity_lookup (severity_name)
SELECT DISTINCT severity
FROM violation_stage
WHERE severity IS NOT NULL;

INSERT INTO observation_type (observation_type)
SELECT DISTINCT observationtype
FROM violation_stage
WHERE observationtype IS NOT NULL;

INSERT INTO violation_type_lookup (violation_type)
SELECT DISTINCT violationtype
FROM violation_stage
WHERE violationtype IS NOT NULL;

DROP TABLE violation_stage;

-- Populate inspection type lookup table
INSERT INTO inspection_type (inspection_type)
SELECT DISTINCT type
FROM inspection
WHERE type IS NOT NULL;

-- Add Foreign Key Constraints to Lookup Tables
-- Restaurant foreign keys
ALTER TABLE restaurant
ADD CONSTRAINT fk_restaurant_city
    FOREIGN KEY (city)
    REFERENCES city_lookup(city_name),

ADD CONSTRAINT fk_restaurant_zip
    FOREIGN KEY (postalcode)
    REFERENCES zip_code(postalcode),

ADD CONSTRAINT fk_restaurant_state
    FOREIGN KEY (state)
    REFERENCES state_lookup(state_code),

ADD CONSTRAINT fk_restaurant_facility_type
    FOREIGN KEY (facilitytype)
    REFERENCES facility_type(facility_type);

-- Inspection foreign key
ALTER TABLE inspection
ADD CONSTRAINT fk_inspection_type
    FOREIGN KEY (type)
    REFERENCES inspection_type(inspection_type);

-- Violation foreign keys
ALTER TABLE violation
ADD CONSTRAINT fk_violation_severity
    FOREIGN KEY (severity)
    REFERENCES severity_lookup(severity_name),

ADD CONSTRAINT fk_violation_observation_type
    FOREIGN KEY (observationtype)
    REFERENCES observation_type(observation_type),

ADD CONSTRAINT fk_violation_type
    FOREIGN KEY (violationtype)
    REFERENCES violation_type_lookup(violation_type);

-- Quick check: row counts per table.
SELECT 'restaurant' AS table_name, COUNT(*) AS row_count FROM restaurant
UNION ALL SELECT 'inspector',  COUNT(*) FROM inspector
UNION ALL SELECT 'inspection', COUNT(*) FROM inspection
UNION ALL SELECT 'violation',  COUNT(*) FROM violation;

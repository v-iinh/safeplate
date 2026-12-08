-- =============================================
-- SAFEPLATE DATABASE SETUP
-- =============================================

DROP DATABASE IF EXISTS safeplate;
CREATE DATABASE safeplate;
USE safeplate;

-- Enable local file loading on MySQL Server
SET GLOBAL local_infile = 1;

-- =============================================
-- 1. RESTAURANT TABLE
-- =============================================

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

LOAD DATA LOCAL INFILE
'/Users/vinh/Downloads/safeplate_app/data/restaurants.csv'
INTO TABLE restaurant
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ','
OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 ROWS;

-- =============================================
-- 2. INSPECTION TABLE
-- =============================================

CREATE TABLE inspection (
    inspection_id INT PRIMARY KEY AUTO_INCREMENT,
    hsisid BIGINT NOT NULL,
    score DECIMAL(4,1) NOT NULL,
    date DATE NOT NULL,
    description TEXT NULL,
    type VARCHAR(50) NULL,
    inspector VARCHAR(100) NULL,
    CONSTRAINT fk_restaurant_inspection
        FOREIGN KEY (hsisid) REFERENCES restaurant(hsisid)
);

-- Temporary staging table
CREATE TABLE inspection_stage (
    hsisid BIGINT,
    score DECIMAL(4,1),
    date DATE,
    description TEXT,
    type VARCHAR(50),
    inspector VARCHAR(100)
);

LOAD DATA LOCAL INFILE
'/Users/vinh/Downloads/safeplate_app/data/inspections.csv'
INTO TABLE inspection_stage
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ','
OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 ROWS;

-- Only insert inspections associated with existing restaurants
INSERT INTO inspection
    (hsisid, score, date, description, type, inspector)
SELECT
    s.hsisid,
    s.score,
    s.date,
    s.description,
    s.type,
    s.inspector
FROM inspection_stage s
INNER JOIN restaurant r ON r.hsisid = s.hsisid;

DROP TABLE inspection_stage;

-- =============================================
-- 3. VIOLATION TABLE
-- =============================================

CREATE TABLE violation (
    violation_id INT PRIMARY KEY AUTO_INCREMENT,
    inspection_id INT NOT NULL,
    hsisid BIGINT NOT NULL,
    date DATE NOT NULL,
    questionno INT NOT NULL,
    violationcode TEXT NOT NULL,
    severity VARCHAR(20) NOT NULL,
    shortdesc VARCHAR(500) NOT NULL,
    inspectedby VARCHAR(100) NOT NULL,
    comments TEXT NULL,
    pointvalue DECIMAL(2,1) NULL,
    observationtype VARCHAR(3) NULL,
    violationtype VARCHAR(3) NULL,

    CONSTRAINT fk_inspection_violation
        FOREIGN KEY (inspection_id) REFERENCES inspection(inspection_id)
);

-- Temporary staging table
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

LOAD DATA LOCAL INFILE
'/Users/vinh/Downloads/safeplate_app/data/violations.csv'
INTO TABLE violation_stage
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ','
OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 ROWS;

-- Link violations to their corresponding inspections
INSERT INTO violation (
    inspection_id,
    hsisid,
    date,
    questionno,
    violationcode,
    severity,
    shortdesc,
    inspectedby,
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
    s.inspectedby,
    s.comments,
    s.pointvalue,
    s.observationtype,
    s.violationtype
FROM violation_stage s
INNER JOIN (
    SELECT
        hsisid,
        date,
        MIN(inspection_id) AS inspection_id
    FROM inspection
    GROUP BY hsisid, date
) i
    ON i.hsisid = s.hsisid
    AND i.date = s.date;

DROP TABLE violation_stage;

-- =============================================
-- 4. VERIFY DATA
-- =============================================

SELECT 'Restaurants' AS table_name, COUNT(*) AS total_records
FROM restaurant

UNION ALL

SELECT 'Inspections', COUNT(*)
FROM inspection

UNION ALL

SELECT 'Violations', COUNT(*)
FROM violation;

-- Preview loaded data
SELECT * FROM restaurant LIMIT 5;
SELECT * FROM inspection LIMIT 5;
SELECT * FROM violation LIMIT 5;

USE safeplate;
SET @as_of = (SELECT MAX(`date`) FROM inspection);

-- ---------------------------------------------------------------------
-- Q1. Search: which restaurants match a name in a city, and how did they do
--     on their most recent inspection?            (powers the app's search)
-- ---------------------------------------------------------------------
SET @search_name = 'pizza';
SET @search_city = 'Raleigh';

SELECT r.hsisid, r.name, r.address1, r.city,
       s.latest_score, fn_letter_grade(s.latest_score) AS grade,
       s.latest_inspection, s.is_flagged
FROM restaurant r
LEFT JOIN restaurant_stats s ON s.hsisid = r.hsisid
WHERE r.name LIKE CONCAT('%', @search_name, '%')
  AND r.city = @search_city
ORDER BY r.name;

-- ---------------------------------------------------------------------
-- Q2. What does the county look like right now? Letter-grade distribution
--     of every restaurant's MOST RECENT inspection (window function).
-- ---------------------------------------------------------------------
WITH latest AS (
  SELECT hsisid, score,
         ROW_NUMBER() OVER (PARTITION BY hsisid
                            ORDER BY `date` DESC, inspection_id DESC) AS rn
  FROM inspection
)
SELECT fn_letter_grade(score)                                   AS grade,
       COUNT(*)                                                 AS restaurants,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)         AS pct_of_restaurants
FROM latest
WHERE rn = 1
GROUP BY fn_letter_grade(score)
ORDER BY grade;

-- ---------------------------------------------------------------------
-- Q3. Which cities have the cleanest and the worst-scoring restaurants?
--     (cities with at least 10 inspected restaurants, last 3 years of data)
-- ---------------------------------------------------------------------
SELECT r.city,
       COUNT(DISTINCT r.hsisid)                         AS restaurants,
       COUNT(*)                                         AS inspections,
       ROUND(AVG(i.score), 2)                           AS avg_score,
       ROUND(100 * AVG(i.score < 90), 1)                AS pct_below_A
FROM inspection i
JOIN restaurant r ON r.hsisid = i.hsisid
WHERE i.`date` >= @as_of - INTERVAL 3 YEAR
GROUP BY r.city
HAVING COUNT(DISTINCT r.hsisid) >= 10
ORDER BY avg_score DESC;

-- ---------------------------------------------------------------------
-- Q4. Repeat offenders: restaurants cited for Priority violations
--     (the most serious kind) at 3+ separate inspections in the last 2 years.
-- ---------------------------------------------------------------------
SELECT r.hsisid, r.name, r.address1, r.city,
       COUNT(DISTINCT v.inspection_id)   AS inspections_with_priority_violations,
       COUNT(*)                          AS priority_violations,
       fn_avg_score(r.hsisid)            AS avg_score_all_time
FROM violation v
JOIN restaurant r ON r.hsisid = v.hsisid
WHERE v.severity = 'Priority'
  AND v.`date` >= @as_of - INTERVAL 2 YEAR
GROUP BY r.hsisid, r.name, r.address1, r.city
HAVING COUNT(DISTINCT v.inspection_id) >= 3
ORDER BY inspections_with_priority_violations DESC, priority_violations DESC
LIMIT 25;

-- ---------------------------------------------------------------------
-- Q5. What goes wrong most often? Top 15 violation codes, with their share
--     of all violations and average points deducted.
-- ---------------------------------------------------------------------
SELECT v.violationcode                                       AS violation_code,
       ANY_VALUE(v.shortdesc)                                AS example_description,
       COUNT(*)                                              AS times_cited,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 2)      AS pct_of_all_violations,
       ROUND(AVG(v.pointvalue), 2)                           AS avg_points,
       ROUND(100 * AVG(v.severity = 'Priority'), 1)          AS pct_priority
FROM violation v
GROUP BY v.violationcode
ORDER BY times_cited DESC
LIMIT 15;

-- ---------------------------------------------------------------------
-- Q6. Are restaurants getting better or worse over time? Yearly trend.
-- ---------------------------------------------------------------------
SELECT YEAR(inspection_date)                    AS yr,
       COUNT(*)                                 AS inspections,
       ROUND(AVG(score), 2)                     AS avg_score,
       ROUND(100 * AVG(score < 90), 1)          AS pct_below_A,
       ROUND(AVG(violation_count), 2)           AS avg_violations_per_inspection,
       ROUND(AVG(priority_count), 2)            AS avg_priority_per_inspection
FROM v_inspection_summary
GROUP BY YEAR(inspection_date)
ORDER BY yr;

-- ---------------------------------------------------------------------
-- Q7. Warning signs: inspections where a restaurant's score dropped 5+ points
--     from its previous inspection (LAG window function), most recent first.
-- ---------------------------------------------------------------------
WITH scored AS (
  SELECT i.hsisid, i.inspection_id, i.`date` AS inspection_date, i.score,
         LAG(i.score)  OVER w AS prev_score,
         LAG(i.`date`) OVER w AS prev_date
  FROM inspection i
  WINDOW w AS (PARTITION BY i.hsisid ORDER BY i.`date`, i.inspection_id)
)
SELECT r.name, r.city, s.prev_date, s.prev_score, s.inspection_date, s.score,
       s.score - s.prev_score AS change_in_score
FROM scored s
JOIN restaurant r ON r.hsisid = s.hsisid
WHERE s.prev_score IS NOT NULL
  AND s.score - s.prev_score <= -5
ORDER BY s.inspection_date DESC, change_in_score
LIMIT 25;

-- ---------------------------------------------------------------------
-- Q8. Are inspectors consistent? Each inspector's average score and violations
--     per inspection vs. the county average (inspectors with 50+ inspections).
-- ---------------------------------------------------------------------
SELECT inspector,
       COUNT(*)                                                   AS inspections,
       ROUND(AVG(score), 2)                                       AS avg_score,
       ROUND(AVG(score) - (SELECT AVG(score) FROM inspection), 2) AS vs_county_avg,
       ROUND(STDDEV_SAMP(score), 2)                               AS score_std_dev,
       ROUND(AVG(violation_count), 2)                             AS avg_violations
FROM v_inspection_summary
WHERE inspector IS NOT NULL
GROUP BY inspector
HAVING COUNT(*) >= 50
ORDER BY vs_county_avg;

-- ---------------------------------------------------------------------
-- Q9. Do older restaurants score differently from newer ones?
--     (average score by the decade the restaurant opened)
-- ---------------------------------------------------------------------
SELECT CONCAT(FLOOR(YEAR(r.restaurantopendate) / 10) * 10, 's') AS opened_in,
       COUNT(DISTINCT r.hsisid)                   AS restaurants,
       COUNT(*)                                   AS inspections,
       ROUND(AVG(s.score), 2)                     AS avg_score,
       ROUND(AVG(s.violation_count), 2)           AS avg_violations,
       ROUND(AVG(s.priority_count), 2)            AS avg_priority_violations
FROM v_inspection_summary s
JOIN restaurant r ON r.hsisid = s.hsisid
WHERE r.restaurantopendate IS NOT NULL
  AND YEAR(r.restaurantopendate) > 1900
GROUP BY opened_in
ORDER BY opened_in;

-- ---------------------------------------------------------------------
-- Q10. Most improved: restaurants whose latest score is highest above their
--      first score in the last 3 years (3+ inspections in that window).
-- ---------------------------------------------------------------------
WITH windowed AS (
  SELECT i.hsisid, i.score,
         FIRST_VALUE(i.score) OVER w AS first_score,
         LAST_VALUE(i.score)  OVER w AS last_score,
         COUNT(*)             OVER (PARTITION BY i.hsisid) AS n_inspections
  FROM inspection i
  WHERE i.`date` >= @as_of - INTERVAL 3 YEAR
  WINDOW w AS (PARTITION BY i.hsisid ORDER BY i.`date`, i.inspection_id
               ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
)
SELECT r.name, r.city,
       MAX(w.first_score)                       AS first_score,
       MAX(w.last_score)                        AS latest_score,
       MAX(w.last_score) - MAX(w.first_score)   AS improvement,
       MAX(w.n_inspections)                     AS inspections
FROM windowed w
JOIN restaurant r ON r.hsisid = w.hsisid
WHERE w.n_inspections >= 3
GROUP BY r.hsisid, r.name, r.city
HAVING improvement > 0
ORDER BY improvement DESC
LIMIT 20;

-- ---------------------------------------------------------------------
-- Q11. Riskiest ZIP codes: Priority violations per inspection, ranked
--      (CTE + RANK), ZIPs with 30+ inspections in the last 3 years.
-- ---------------------------------------------------------------------
WITH zip_stats AS (
  SELECT r.postalcode,
         COUNT(*)                         AS inspections,
         SUM(s.priority_count)            AS priority_violations,
         AVG(s.score)                     AS avg_score
  FROM v_inspection_summary s
  JOIN restaurant r ON r.hsisid = s.hsisid
  WHERE s.inspection_date >= @as_of - INTERVAL 3 YEAR
    AND r.postalcode <> '00000'
  GROUP BY r.postalcode
  HAVING COUNT(*) >= 30
)
SELECT RANK() OVER (ORDER BY priority_violations / inspections DESC) AS risk_rank,
       postalcode                                   AS zip,
       inspections,
       priority_violations,
       ROUND(priority_violations / inspections, 2)  AS priority_per_inspection,
       ROUND(avg_score, 2)                          AS avg_score
FROM zip_stats
ORDER BY risk_rank
LIMIT 15;

-- ---------------------------------------------------------------------
-- Q12. Severity mix by city: what share of each city's violations are
--      Priority / Priority Foundation / Core (conditional aggregation).
-- ---------------------------------------------------------------------
SELECT r.city,
       COUNT(*)                                                   AS violations,
       ROUND(100 * AVG(v.severity = 'Priority'), 1)               AS pct_priority,
       ROUND(100 * AVG(v.severity = 'Priority Foundation'), 1)    AS pct_priority_foundation,
       ROUND(100 * AVG(v.severity = 'Core'), 1)                   AS pct_core
FROM violation v
JOIN restaurant r ON r.hsisid = v.hsisid
GROUP BY r.city
HAVING COUNT(*) >= 200
ORDER BY pct_priority DESC;

-- ---------------------------------------------------------------------
-- Q13. Who is flagged right now (latest score below 80)?
--      (reads restaurant_stats, kept current by trg_inspection_after_insert)
-- ---------------------------------------------------------------------
SELECT r.hsisid, r.name, r.address1, r.city,
       s.latest_score, s.latest_inspection, s.priority_violations
FROM restaurant r
JOIN restaurant_stats s ON s.hsisid = r.hsisid
WHERE s.is_flagged = TRUE
ORDER BY s.latest_score, r.name;

-- ---------------------------------------------------------------------
-- Q14. Data quality: restaurants never inspected (anti-join).
-- ---------------------------------------------------------------------
SELECT COUNT(*) AS restaurants_with_no_inspections
FROM restaurant r
WHERE NOT EXISTS (SELECT 1 FROM inspection i WHERE i.hsisid = r.hsisid);

-- =====================================================================
-- Demo calls for the stored functions and procedures
-- =====================================================================
SET @demo_id = (SELECT hsisid FROM restaurant_stats ORDER BY inspection_count DESC LIMIT 1);

SELECT @demo_id                                                   AS hsisid,
       fn_avg_score(@demo_id)                                     AS avg_score,
       fn_letter_grade(fn_avg_score(@demo_id))                    AS avg_grade,
       fn_priority_violations(@demo_id, @as_of - INTERVAL 2 YEAR) AS priority_last_2_years;

CALL sp_search_restaurants('grill', NULL, 90, FALSE, 20);
CALL sp_search_restaurants(NULL, NULL, NULL, TRUE, 20);      -- every flagged restaurant
CALL sp_restaurant_report(@demo_id);

USE safeplate;

-- SafePlate analysis queries, Q1 to Q20.
SET @as_of = (SELECT MAX(`date`) FROM inspection);

-- Search parameters for Q1.
SET @search_name = 'pizza';
SET @search_city = 'Raleigh';

-- ---------------------------------------------------------------------
-- Q1. Which restaurants match a name in a city, and how did they do on
--     their latest inspection? Uses restaurant_stats and fn_letter_grade().
-- ---------------------------------------------------------------------
-- In the app, the search page runs sp_search_restaurants (same logic).
SELECT
    r.hsisid,
    r.name,
    r.address1,
    r.city,
    r.postalcode,
    COALESCE(rs.is_flagged, FALSE) AS is_flagged,
    rs.latest_score,
    fn_letter_grade(rs.latest_score) AS latest_grade,
    rs.latest_inspection,
    rs.inspection_count,
    rs.avg_score
FROM restaurant r
LEFT JOIN restaurant_stats rs
    ON rs.hsisid = r.hsisid
WHERE (@search_name IS NULL OR @search_name = ''
       OR r.name LIKE CONCAT('%', @search_name, '%'))
  AND (@search_city IS NULL OR @search_city = ''
       OR r.city = @search_city)
ORDER BY r.name, r.city;

-- ---------------------------------------------------------------------
-- Q2. What grade does each restaurant hold right now? Restaurants by the
--     letter grade of their latest inspection. Never-inspected restaurants
--     are counted separately.
-- ---------------------------------------------------------------------
SELECT grade, restaurants, pct_of_restaurants
FROM (
    SELECT
        COALESCE(fn_letter_grade(rs.latest_score), 'Not inspected') AS grade,
        COUNT(*) AS restaurants,
        ROUND(100.0 * COUNT(*) / (SELECT COUNT(*) FROM restaurant), 1) AS pct_of_restaurants
    FROM restaurant r
    LEFT JOIN restaurant_stats rs
        ON rs.hsisid = r.hsisid
    GROUP BY COALESCE(fn_letter_grade(rs.latest_score), 'Not inspected')
) g
ORDER BY FIELD(grade, 'A', 'B', 'C', 'F', 'Not inspected');

-- ---------------------------------------------------------------------
-- Q3. Which cities score best and worst? Average inspection score over the
--     last 3 years, for cities with at least 10 inspected restaurants.
-- ---------------------------------------------------------------------
-- Uses city_lookup and v_inspection_summary (built on inspection).
SELECT
    c.city_name AS city,
    COUNT(DISTINCT s.hsisid) AS restaurants,
    COUNT(s.inspection_id) AS inspections,
    ROUND(AVG(s.score), 2) AS avg_score,
    ROUND(100 * AVG(s.score < 90), 1) AS pct_below_A,
    ROUND(AVG(s.violation_count), 2) AS avg_violations_per_inspection
FROM city_lookup c
JOIN restaurant r
    ON r.city = c.city_name
JOIN v_inspection_summary s
    ON s.hsisid = r.hsisid
WHERE s.inspection_date >= @as_of - INTERVAL 3 YEAR
GROUP BY c.city_id, c.city_name
HAVING COUNT(DISTINCT s.hsisid) >= 10
ORDER BY avg_score DESC;

-- ---------------------------------------------------------------------
-- Q4. Which restaurants keep getting Priority violations? Cited for
--     Priority violations (the most serious kind) at 3+ separate
--     inspections in the last 2 years.
-- ---------------------------------------------------------------------
SELECT
    r.hsisid,
    r.name,
    r.address1,
    r.city,
    rs.latest_score,
    rs.is_flagged,
    COUNT(DISTINCT v.inspection_id) AS inspections_with_priority_violations,
    COUNT(v.violation_id) AS total_priority_violations,
    fn_avg_score(r.hsisid) AS avg_score_all_time
FROM restaurant r
JOIN violation v
    ON v.hsisid = r.hsisid
LEFT JOIN restaurant_stats rs
    ON rs.hsisid = r.hsisid
WHERE v.severity = 'Priority'
  AND v.`date` >= @as_of - INTERVAL 2 YEAR
GROUP BY
    r.hsisid, r.name, r.address1, r.city,
    rs.latest_score, rs.is_flagged
HAVING COUNT(DISTINCT v.inspection_id) >= 3
ORDER BY inspections_with_priority_violations DESC,
         total_priority_violations DESC
LIMIT 25;

-- ---------------------------------------------------------------------
-- Q5. Which violations are cited most often? The 15 most common violation
--     codes, their share of all violations and average points deducted.
-- ---------------------------------------------------------------------
SELECT
    v.violationcode AS violation_code,
    ANY_VALUE(v.shortdesc) AS example_description,
    COUNT(*) AS times_cited,
    ROUND(100.0 * COUNT(*) / (SELECT COUNT(*) FROM violation), 2) AS pct_of_all_violations,
    ROUND(AVG(v.pointvalue), 2) AS avg_points,
    ROUND(100 * AVG(v.severity = 'Priority'), 1) AS pct_priority
FROM violation v
GROUP BY v.violationcode
ORDER BY times_cited DESC
LIMIT 15;

-- ---------------------------------------------------------------------
-- Q6. Are scores getting better or worse each year? Average score, share
--     of inspections below an A, and violations per inspection, by year.
-- ---------------------------------------------------------------------
SELECT
    YEAR(inspection_date) AS yr,
    COUNT(*) AS inspections,
    ROUND(AVG(score), 2) AS avg_score,
    ROUND(100 * AVG(score < 90), 1) AS pct_below_A,
    ROUND(AVG(violation_count), 2) AS avg_violations_per_inspection,
    ROUND(AVG(priority_count), 2) AS avg_priority_per_inspection,
    ROUND(AVG(points_deducted), 2) AS avg_points_deducted
FROM v_inspection_summary
GROUP BY YEAR(inspection_date)
ORDER BY yr;

-- ---------------------------------------------------------------------
-- Q7. Which restaurants just dropped 5+ points? Restaurants whose latest
--     inspection, in the last year, scored at least 5 points below the one
--     before it.
-- ---------------------------------------------------------------------
-- LAG() compares each inspection with the restaurant's previous one.
WITH scored AS (
    SELECT
        i.hsisid,
        i.inspection_id,
        i.`date` AS inspection_date,
        i.score,
        LAG(i.score) OVER w AS previous_score,
        LAG(i.`date`) OVER w AS previous_date,
        ROW_NUMBER() OVER (PARTITION BY i.hsisid
                           ORDER BY i.`date` DESC, i.inspection_id DESC) AS newest_first
    FROM inspection i
    WINDOW w AS (PARTITION BY i.hsisid ORDER BY i.`date`, i.inspection_id)
)
SELECT
    r.hsisid,
    r.name,
    r.city,
    s.previous_date,
    s.previous_score,
    s.inspection_date,
    s.score AS current_score,
    ROUND(s.score - s.previous_score, 1) AS score_change
FROM scored s
JOIN restaurant r
    ON r.hsisid = s.hsisid
WHERE s.newest_first = 1
  AND s.previous_score IS NOT NULL
  AND s.score - s.previous_score <= -5
  AND s.inspection_date >= @as_of - INTERVAL 1 YEAR
ORDER BY score_change, s.inspection_date DESC
LIMIT 25;

-- ---------------------------------------------------------------------
-- Q8. Do inspectors score consistently? Each inspector's average score
--     against the county average, for inspectors with 50+ inspections.
-- ---------------------------------------------------------------------
SELECT
    ins.inspector,
    COUNT(*) AS inspections,
    ROUND(AVG(s.score), 2) AS avg_score,
    ROUND(AVG(s.score) - (SELECT AVG(score) FROM inspection), 2) AS vs_county_avg,
    ROUND(STDDEV_SAMP(s.score), 2) AS score_std_dev,
    ROUND(AVG(s.violation_count), 2) AS avg_violations,
    ROUND(AVG(s.priority_count), 2) AS avg_priority_violations
FROM inspector ins
JOIN v_inspection_summary s
    ON s.inspector = ins.inspector
GROUP BY ins.inspector_id, ins.inspector
HAVING COUNT(*) >= 50
ORDER BY vs_county_avg;

-- ---------------------------------------------------------------------
-- Q9. How do facility types compare? Average score and violations per
--     inspection for each facility type.
-- ---------------------------------------------------------------------
SELECT
    ft.facility_type,
    COUNT(DISTINCT r.hsisid) AS restaurants,
    COUNT(s.inspection_id) AS inspections,
    ROUND(AVG(s.score), 2) AS avg_score,
    ROUND(AVG(s.violation_count), 2) AS avg_violations,
    ROUND(AVG(s.priority_count), 2) AS avg_priority_violations
FROM facility_type ft
JOIN restaurant r
    ON r.facilitytype = ft.facility_type
JOIN v_inspection_summary s
    ON s.hsisid = r.hsisid
GROUP BY ft.facility_type_id, ft.facility_type
ORDER BY avg_score DESC;

-- ---------------------------------------------------------------------
-- Q10. Which restaurants improved the most? Biggest gain from first to
--      latest score over the last 3 years, with at least 3 inspections in
--      that time.
-- ---------------------------------------------------------------------
WITH ranked_scores AS (
    SELECT
        i.hsisid,
        FIRST_VALUE(i.score) OVER w AS first_score,
        LAST_VALUE(i.score) OVER w AS latest_score_in_period,
        COUNT(*) OVER (PARTITION BY i.hsisid) AS inspections_in_period
    FROM inspection i
    WHERE i.`date` >= @as_of - INTERVAL 3 YEAR
    WINDOW w AS (PARTITION BY i.hsisid
                 ORDER BY i.`date`, i.inspection_id
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
)
SELECT
    r.hsisid,
    r.name,
    r.city,
    MAX(rs.first_score) AS first_score,
    MAX(rs.latest_score_in_period) AS latest_score,
    MAX(rs.latest_score_in_period) - MAX(rs.first_score) AS score_improvement,
    MAX(rs.inspections_in_period) AS inspections_in_period
FROM ranked_scores rs
JOIN restaurant r
    ON r.hsisid = rs.hsisid
WHERE rs.inspections_in_period >= 3
GROUP BY r.hsisid, r.name, r.city
HAVING score_improvement > 0
ORDER BY score_improvement DESC
LIMIT 20;

-- ---------------------------------------------------------------------
-- Q11. Which ZIP codes have the most Priority violations per inspection?
--      Last 3 years, ZIP codes with at least 30 inspections.
-- ---------------------------------------------------------------------
-- Uses zip_code and v_inspection_summary (violation totals per inspection).
-- '00000' is the placeholder clean.py writes for an unreadable ZIP.
WITH zip_stats AS (
    SELECT
        z.postalcode,
        COUNT(s.inspection_id) AS inspections,
        SUM(s.priority_count) AS priority_violations,
        AVG(s.score) AS avg_score
    FROM zip_code z
    JOIN restaurant r
        ON r.postalcode = z.postalcode
    JOIN v_inspection_summary s
        ON s.hsisid = r.hsisid
    WHERE s.inspection_date >= @as_of - INTERVAL 3 YEAR
      AND z.postalcode <> '00000'
    GROUP BY z.postalcode
    HAVING COUNT(s.inspection_id) >= 30
)
SELECT
    RANK() OVER (ORDER BY priority_violations / inspections DESC) AS risk_rank,
    postalcode AS zip,
    inspections,
    priority_violations,
    ROUND(priority_violations / inspections, 2) AS priority_per_inspection,
    ROUND(avg_score, 2) AS avg_score
FROM zip_stats
ORDER BY risk_rank
LIMIT 15;

-- ---------------------------------------------------------------------
-- Q12. What's each city's mix of violation severities? Share of each
--      city's violations that are Priority, Priority Foundation and Core,
--      for cities with at least 200 violations.
-- ---------------------------------------------------------------------
-- One row per city, one column per severity (severity_lookup).
SELECT
    c.city_name AS city,
    COUNT(v.violation_id) AS violations,
    ROUND(100 * SUM(sl.severity_name = 'Priority') / COUNT(v.violation_id), 1) AS pct_priority,
    ROUND(100 * SUM(sl.severity_name = 'Priority Foundation') / COUNT(v.violation_id), 1) AS pct_priority_foundation,
    ROUND(100 * SUM(sl.severity_name = 'Core') / COUNT(v.violation_id), 1) AS pct_core
FROM city_lookup c
JOIN restaurant r
    ON r.city = c.city_name
JOIN violation v
    ON v.hsisid = r.hsisid
JOIN severity_lookup sl
    ON sl.severity_name = v.severity
GROUP BY c.city_id, c.city_name
HAVING COUNT(v.violation_id) >= 200
ORDER BY pct_priority DESC;

-- ---------------------------------------------------------------------
-- Q13. Which restaurants are flagged right now? Latest score below 80,
--      lowest first.
-- ---------------------------------------------------------------------
SELECT
    r.hsisid,
    r.name,
    r.address1,
    r.city,
    r.postalcode,
    rs.latest_score,
    fn_letter_grade(rs.latest_score) AS latest_grade,
    rs.latest_inspection,
    rs.priority_violations,
    rs.inspection_count
FROM restaurant_stats rs
JOIN restaurant r
    ON r.hsisid = rs.hsisid
WHERE rs.is_flagged = TRUE
ORDER BY rs.latest_score, r.name;

-- ---------------------------------------------------------------------
-- Q14. Which restaurants have never been inspected? Newest openings first.
--      The last column is the total.
-- ---------------------------------------------------------------------
-- Anti-join: restaurants with no matching inspection.
SELECT
    r.hsisid,
    r.name,
    r.address1,
    r.city,
    r.facilitytype AS facility_type,
    r.restaurantopendate AS open_date,
    COUNT(*) OVER () AS total_never_inspected
FROM restaurant r
WHERE NOT EXISTS (
    SELECT 1
    FROM inspection i
    WHERE i.hsisid = r.hsisid
)
ORDER BY r.restaurantopendate DESC, r.name;

-- ---------------------------------------------------------------------
-- Q15. How do routine inspections compare with re-inspections and other
--      types? Count, average score and violations per inspection type.
-- ---------------------------------------------------------------------
SELECT
    it.inspection_type,
    COUNT(s.inspection_id) AS inspections,
    ROUND(AVG(s.score), 2) AS avg_score,
    ROUND(AVG(s.violation_count), 2) AS avg_violations,
    ROUND(AVG(s.priority_count), 2) AS avg_priority_violations
FROM inspection_type it
LEFT JOIN v_inspection_summary s
    ON s.inspection_type = it.inspection_type
GROUP BY it.inspection_type_id, it.inspection_type
ORDER BY inspections DESC, it.inspection_type;

-- ---------------------------------------------------------------------
-- Q16. Which restaurants haven't been inspected in over a year? Overdue
--      restaurants, longest wait first.
-- ---------------------------------------------------------------------
-- "Over a year" is counted back from @as_of, the latest inspection in the
-- data. Never-inspected restaurants are in Q14.
SELECT
    r.hsisid,
    r.name,
    r.address1,
    r.city,
    rs.latest_inspection,
    DATEDIFF(@as_of, rs.latest_inspection) AS days_since_last_inspection,
    rs.latest_score,
    fn_letter_grade(rs.latest_score) AS latest_grade,
    rs.is_flagged
FROM restaurant_stats rs
JOIN restaurant r
    ON r.hsisid = rs.hsisid
WHERE rs.latest_inspection < @as_of - INTERVAL 1 YEAR
ORDER BY rs.latest_inspection, r.name;

-- ---------------------------------------------------------------------
-- Q17. Which restaurants keep getting cited for the same problem? The same
--      violation code at 3 or more separate inspections.
-- ---------------------------------------------------------------------
SELECT
    r.hsisid,
    r.name,
    r.city,
    v.violationcode AS violation_code,
    ANY_VALUE(v.shortdesc) AS example_description,
    COUNT(DISTINCT v.inspection_id) AS inspections_cited,
    MIN(v.`date`) AS first_cited,
    MAX(v.`date`) AS last_cited
FROM violation v
JOIN restaurant r
    ON r.hsisid = v.hsisid
GROUP BY r.hsisid, r.name, r.city, v.violationcode
HAVING COUNT(DISTINCT v.inspection_id) >= 3
ORDER BY inspections_cited DESC, last_cited DESC, r.name
LIMIT 50;

-- ---------------------------------------------------------------------
-- Q18. Which cities have the most repeat violations, and how many get
--      fixed on the spot? Share of each city's violations marked as a
--      repeat (R) or corrected during the inspection (CDI), for cities with
--      at least 200 violations.
-- ---------------------------------------------------------------------
-- Codes come from violation_type_lookup. If your data uses other codes,
-- run SELECT * FROM violation_type_lookup and change 'R' and 'CDI' below.
SELECT
    c.city_name AS city,
    COUNT(v.violation_id) AS violations,
    COALESCE(SUM(vt.violation_type = 'R'), 0) AS repeat_violations,
    ROUND(100 * COALESCE(SUM(vt.violation_type = 'R'), 0) / COUNT(v.violation_id), 1) AS pct_repeat,
    COALESCE(SUM(vt.violation_type = 'CDI'), 0) AS corrected_on_site,
    ROUND(100 * COALESCE(SUM(vt.violation_type = 'CDI'), 0) / COUNT(v.violation_id), 1) AS pct_corrected_on_site
FROM city_lookup c
JOIN restaurant r
    ON r.city = c.city_name
JOIN violation v
    ON v.hsisid = r.hsisid
LEFT JOIN violation_type_lookup vt
    ON vt.violation_type = v.violationtype
GROUP BY c.city_id, c.city_name
HAVING COUNT(v.violation_id) >= 200
ORDER BY pct_repeat DESC;

-- ---------------------------------------------------------------------
-- Q19. Do scores and violations change by month of the year? All years
--      combined, January to December.
-- ---------------------------------------------------------------------
-- Uses v_inspection_summary (inspection + violation totals).
SELECT
    MONTH(inspection_date) AS month_no,
    MONTHNAME(inspection_date) AS month,
    COUNT(*) AS inspections,
    ROUND(AVG(score), 2) AS avg_score,
    ROUND(100 * AVG(score < 90), 1) AS pct_below_A,
    ROUND(AVG(violation_count), 2) AS avg_violations_per_inspection,
    ROUND(AVG(priority_count), 2) AS avg_priority_per_inspection
FROM v_inspection_summary
GROUP BY MONTH(inspection_date), MONTHNAME(inspection_date)
ORDER BY month_no;

-- ---------------------------------------------------------------------
-- Q20. How much ground does each inspector cover? Inspections, restaurants
--      and ZIP codes per inspector in the last year.
-- ---------------------------------------------------------------------
SELECT
    ins.inspector,
    COUNT(i.inspection_id) AS inspections,
    COUNT(DISTINCT i.hsisid) AS restaurants,
    COUNT(DISTINCT z.postalcode) AS zip_codes,
    ROUND(AVG(i.score), 2) AS avg_score
FROM inspector ins
JOIN inspection i
    ON i.inspector_id = ins.inspector_id
JOIN restaurant r
    ON r.hsisid = i.hsisid
LEFT JOIN zip_code z
    ON z.postalcode = r.postalcode
   AND z.postalcode <> '00000'
WHERE i.`date` > @as_of - INTERVAL 1 YEAR
GROUP BY ins.inspector_id, ins.inspector
ORDER BY inspections DESC, ins.inspector;

-- =====================================================================
-- Demo calls (not used by the app): functions and procedures.
-- Add new queries ABOVE this section.
-- =====================================================================
SET @demo_id = (
    SELECT hsisid
    FROM restaurant_stats
    ORDER BY inspection_count DESC
    LIMIT 1
);

SELECT
    @demo_id AS hsisid,
    fn_avg_score(@demo_id) AS avg_score,
    fn_letter_grade(fn_avg_score(@demo_id)) AS avg_grade,
    fn_priority_violations(@demo_id, @as_of - INTERVAL 2 YEAR) AS priority_violations_last_2_years;

-- Search: names containing 'grill' with a latest score of 90+.
CALL sp_search_restaurants('grill', NULL, 90, FALSE, 20);

-- Currently flagged restaurants.
CALL sp_search_restaurants(NULL, NULL, NULL, TRUE, 20);

-- The three result sets for one restaurant.
CALL sp_restaurant_report(@demo_id);

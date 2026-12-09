# SafePlate

A MySQL database and Streamlit app for Wake County, NC restaurant inspections.
Diners can look up any restaurant's grade and history; inspectors can see who
needs attention, record inspections and maintain restaurant records.

```
County CSVs  ->  etl/clean.py  ->  data/clean/*.csv  ->  sql/*.sql in MySQL  <-  app.py (Streamlit)
(data/raw)       (pandas)                               (Workbench)
```

## What's in this folder

```
safeplate_app/
├── README.md
├── etl/
│   └── clean.py                 cleans the three raw CSVs with pandas
├── data/
│   ├── raw/                     the three county downloads go here (not committed)
│   └── clean/                   clean.py writes its output here (not committed)
├── sql/                         run in this order
│   ├── 01_setup.sql             1. create the 12 core and lookup tables, load data/clean/*.csv
│   ├── 02_functionality.sql     2. stats tables, view, functions, procedures, triggers, events
│   ├── 03_queries.sql           3. the 20 analysis queries, Q1–Q20 (the app reads this file)
│   └── 04_tests.sql             4. 136 automated tests
├── app.py                       the Streamlit pages
├── db.py                        connects to MySQL; calls the procedures, runs the queries
├── query_file.py                reads the queries out of sql/03_queries.sql
├── charts.py                    charts for the query results
├── requirements.txt             Python packages (pandas, Streamlit, MySQL connector, Altair)
└── .streamlit/
    ├── config.toml              app colors
    └── secrets.toml.example     copy to secrets.toml and add your MySQL password
```

All SQL is in `sql/`. The Python app contains no SQL: `db.py` calls the stored
procedures by name, and `query_file.py` splits `03_queries.sql` at its `-- Qn.`
headers so the app runs each query exactly as written. Edit a query in that
file and the app uses the new version the next time it runs (results are
cached for 10 minutes).

## Part 1: Install MySQL

1. Download **MySQL Community Server 8.0 or newer** and **MySQL Workbench** from
   <https://dev.mysql.com/downloads/>.
   - Windows: use the MySQL Installer and pick **Developer Default** (installs both).
   - Mac: install the server and Workbench as two separate downloads.
2. During setup keep port **3306** and choose a **root password**. Write it down.
3. Make sure the server is running. On Windows it starts as a service; on Mac
   check System Settings → MySQL.

## Part 2: Connect Workbench and allow CSV loading

1. Open Workbench. On the home screen, **right-click** the *Local instance*
   connection and choose **Edit Connection**.
2. Open the **Advanced** tab. In the **Others** box add this line:
   ```
   OPT_LOCAL_INFILE=1
   ```
   Without it, `LOAD DATA LOCAL INFILE` fails with "Loading local data is disabled".
3. Close the window, click the connection and enter your root password. Stay
   logged in as root: `02_functionality.sql` turns on the event scheduler.

## Part 3: Set up Python

1. Install **Python 3.10 or newer** from <https://www.python.org/downloads/>.
   On Windows, tick *Add Python to PATH*.
2. Open a terminal in this `safeplate_app` folder.
3. Create a virtual environment, activate it and install the packages:
   ```
   python -m venv .venv
   ```
   | System | Activate with |
   |---|---|
   | Windows PowerShell | `.venv\Scripts\Activate.ps1` |
   | Windows cmd | `.venv\Scripts\activate.bat` |
   | Mac / Linux | `source .venv/bin/activate` |
   ```
   pip install -r requirements.txt
   ```
   (On a Mac, use `python3` if `python` isn't found.)
4. Give the app your MySQL login. Copy the example settings file:
   - Windows: `copy .streamlit\secrets.toml.example .streamlit\secrets.toml`
   - Mac / Linux: `cp .streamlit/secrets.toml.example .streamlit/secrets.toml`

   Open `.streamlit/secrets.toml` and replace `your-password` with your root
   password. It's in `.gitignore`, so it never reaches GitHub.

## Part 4: Get and clean the data

1. Download the three tables as CSV, **in one sitting** so they match, into
   `data/raw/`. Keep these file names (the county's default download names):

   | Dataset | Save as | Download page |
   |---|---|---|
   | Restaurants in Wake County | `Restaurants_in_Wake_County.csv` | <https://data-wake.opendata.arcgis.com/datasets/Wake::restaurants-in-wake-county> |
   | Food Inspections | `Food_Inspections.csv` | <https://data-wake.opendata.arcgis.com/datasets/Wake::food-inspections> |
   | Food Inspection Violations | `Food_Inspection_Violations.csv` | <https://data-wake.opendata.arcgis.com/datasets/Wake::food-inspection-violations> |

   The data is from Wake County Government under CC BY 4.0. Download date: `____`
2. With the virtual environment active, run:
   ```
   python etl/clean.py
   ```
   It writes `data/clean/restaurants.csv`, `inspections.csv` and `violations.csv`.
   The columns come out in the order the setup script's `LOAD DATA` lines expect.
3. Don't open the cleaned files in Excel and save them: Excel strips the
   leading zeros from HSISIDs and changes date formats.

**Line endings.** pandas writes the line ending of the computer it runs on:
`\r\n` on Windows, `\n` on Mac and Linux. The setup script handles both, so
you don't need to edit anything for this.

### What clean.py does

**Restaurants**
1. Removes unneeded columns: `OBJECTID`, `X`, `Y`, `GEOCODESTATUS`, `PERMITID`, `SHAPE`.
2. Trims text and title-cases names, addresses, city, postal code, phone and facility type.
3. Upper-cases the state.
4. Removes restaurants missing `HSISID`, `NAME`, `ADDRESS1`, `CITY`, `STATE` or `POSTALCODE`.
5. Removes duplicate `HSISID`s, keeping the first row.
6. Cuts postal codes to five digits (`27608-1710` → `27608`); a code that
   doesn't start with five digits becomes `00000`.
7. Removes numeric prefixes from facility types (`1 - Restaurant` → `Restaurant`).
8. Converts opening dates to `YYYY-MM-DD`.

**Inspections**
1. Removes `OBJECTID` and `PERMITID`.
2. Trims and title-cases descriptions and inspector names.
3. Removes rows missing `HSISID`, `SCORE` or `DATE_`.
4. Converts `DATE_` to `YYYY-MM-DD` and renames it `DATE`.
5. Removes numeric prefixes from inspection types and title-cases them.

**Violations**
1. Removes `OBJECTID`, `CATEGORY`, `STATECODE`, `CDCRISKFACTOR`, `CDCDATAITEM`, `PERMITID`.
2. Trims text and collapses repeated spaces in codes, severity, descriptions,
   inspector, comments, observation and violation types.
3. Title-cases `SEVERITY` and upper-cases `VIOLATIONTYPE`.
4. Converts `INSPECTDATE` to `YYYY-MM-DD` and renames it `DATE`.
5. Converts `POINTVALUE` and `QUESTIONNO` to numbers; removes rows whose point value is missing or invalid.
6. Treats `Not Provided` and blank text as missing, then removes rows missing
   `HSISID`, `DATE`, `QUESTIONNO`, `INSPECTEDBY`, `VIOLATIONCODE` or `SEVERITY`.

The setup script then finishes the job in MySQL:
- blank fields are stored as `NULL` (not empty text, and not `0000-00-00` for a
  missing opening date);
- it keeps only inspections whose restaurant exists (an inspection with no
  inspector name is kept, with no inspector);
- it builds the inspector list from both the inspections and the violations
  files;
- it links each violation to its inspection by restaurant and date, dropping
  violations with no matching inspection.

## Part 5: Build the database

Run each file with the **plain lightning bolt** (runs the whole file), not the
bolt with a cursor (runs one statement).

1. **Edit the setup script.** Open `sql/01_setup.sql` (File → Open SQL
   Script). It has **three** `LOAD DATA` lines (restaurants, inspections,
   violations), each marked `>>> CHANGE THIS PATH <<<`, that point at one
   teammate's computer (`/Users/vinh/Documents/GitHub/safeplate/...`). Change
   all three to the full path of your `data/clean/` folder, using forward
   slashes even on Windows, e.g.
   `'C:/Users/you/safeplate_app/data/clean/restaurants.csv'`.
2. **Run `01_setup.sql`.** It creates the `safeplate` database with 12
   tables (restaurant, inspector, inspection, violation and 8 lookup tables) and
   loads the data. The last result tab shows the row count of each main table;
   none should be 0.
3. **Run `02_functionality.sql`.** It adds 3 more tables (`restaurant_stats`,
   `restaurant_flag_log`, `restaurant_audit`), so the database has 15 in all,
   plus the view, functions, procedures, triggers and events. The `DELIMITER`
   lines work as written in Workbench. The last result tab shows how many
   restaurants are flagged.
4. **Run `04_tests.sql`.** The last result tab should read **136 / 136 tests
   passed**; the tab before it shows the count for each of the 10 sections. A
   failing row's `detail` column says why. The tests remove everything they
   add, so you can run them as often as you like.
5. **Optional: run `03_queries.sql`** to see every query's result, each in its own tab.

**ER diagram for the report:** Database → Reverse Engineer… → pick your
connection → select `safeplate` → finish. Lay out the six tables and use
File → Export → Export as PNG.

## Part 6: Run the app

```
streamlit run app.py
```

Your browser opens at <http://localhost:8501>. Quick check: on **Look up a
restaurant**, search "pizza" and click a result row. You should see a grade
card, a score chart and the inspection history.

Stop the app with Ctrl+C. Next time: activate the virtual environment, then
`streamlit run app.py`.

---

## What each page uses

| Page | Who it's for | What it calls in the database |
|---|---|---|
| Look up a restaurant | Diners | `sp_search_restaurants` (same logic as Q1, plus score, flagged and row-limit filters), `sp_restaurant_report` |
| County trends | Everyone | Q2, Q3, Q5, Q6, Q9, Q11, Q12, Q14, then Q15–Q20 under "More questions" |
| Inspector desk | Inspectors | Q13, Q4, Q7, Q10, Q8 |
| Record an inspection | Inspectors | `sp_record_inspection` (one transaction; triggers update stats, flags and lookups) |
| Add or edit a restaurant | Staff | `sp_add_restaurant`, `sp_update_restaurant` (triggers validate, audit and update lookups) |

Error messages from the triggers and procedures (for example "ZIP code must be
exactly 5 digits.") are shown on screen as written.

A restaurant is **flagged** when its latest inspection scored below 80. A later
score of 80 or more clears the flag. Back-filling an older inspection doesn't
change the flag. Every change is logged in `restaurant_flag_log`.

## The 20 queries

| # | Question | Where it appears |
|---|---|---|
| Q1 | Which restaurants match a name in a city, and how did they do on their latest inspection? | Search page (through `sp_search_restaurants`) |
| Q2 | What grade does each restaurant hold right now? | County trends (chart) |
| Q3 | Which cities score best and worst? | County trends (chart) |
| Q4 | Which restaurants keep getting Priority violations? | Inspector desk: Repeat offenders |
| Q5 | Which violations are cited most often? | County trends (chart) |
| Q6 | Are scores getting better or worse each year? | County trends (chart) |
| Q7 | Which restaurants just dropped 5+ points? | Inspector desk: Score drops |
| Q8 | Do inspectors score consistently? | Inspector desk: Inspector consistency (chart) |
| Q9 | How do facility types compare? | County trends |
| Q10 | Which restaurants improved the most? | Inspector desk: Most improved |
| Q11 | Which ZIP codes have the most Priority violations per inspection? | County trends (chart) |
| Q12 | What's each city's mix of violation severities? | County trends (chart) |
| Q13 | Which restaurants are flagged right now? | Inspector desk: Flagged now |
| Q14 | Which restaurants have never been inspected? | County trends |
| Q15 | How do routine inspections compare with re-inspections and other types? | More questions |
| Q16 | Which restaurants haven't been inspected in over a year? | More questions |
| Q17 | Which restaurants keep getting cited for the same problem? | More questions |
| Q18 | Which cities have the most repeat violations, and how many get fixed on the spot? | More questions |
| Q19 | Do scores and violations change by month of the year? | More questions |
| Q20 | How much ground does each inspector cover? | More questions |

"Last year" and "last 3 years" are counted back from the latest inspection in
the data (`@as_of`), not from today, so results don't change as time passes
after the download.

**Adding queries.** `query_file.py` splits `03_queries.sql` on its headers, so
keep the format exactly:

```sql
-- ---------------------------------------------------------------------
-- Q21. Your question in plain English? Optional detail for the caption.
-- ---------------------------------------------------------------------
SELECT ...;
```

- Use **dashed** rules (`-- -----`) around headers. A rule made of `=` signs
  marks the start of the demo section, and the app ignores everything after it.
- The text up to the first `?` becomes the title in the app; the rest becomes
  the caption.
- One statement per query. Don't put a semicolon in a comment on the same line
  as code.
- Put new queries before the "Demo calls" section at the end of the file.

Any query that isn't already on a page appears automatically at the bottom of
**County trends** under "More questions", with its result table and SQL.
Section 6 of `04_tests.sql` checks a copy of each query, so if you change a
query, change its copy there too (or add a check for a new one).

## Tests

`04_tests.sql` has 136 tests in 10 sections:

| Section | What it checks |
|---|---|
| 1. Schema | All 15 tables, the view, 3 functions, 6 procedures, 8 triggers, 7 foreign keys and 2 indexes exist |
| 2. Data | Scores 0–100, no future dates, 5-digit ZIPs, valid severities, no blank strings or `0000-00-00` dates |
| 3. Lookups | Every city, ZIP, state, facility type, inspection type and violation code is in its lookup table |
| 4. Functions | Grade boundaries, averages and Priority counts against hand-written SQL |
| 5. Stats and view | `restaurant_stats` and `v_inspection_summary` match the raw tables; flags match the latest scores |
| 6. Queries | Each of Q1–Q20 checked against numbers worked out separately from the raw tables |
| 7. Add / edit restaurant | Validation, trimming, the audit trail and lookup updates |
| 8. Record inspection | The transaction and rollback, every validation, flag boundaries (79.5 and 80), stats refresh |
| 9. Events | Both events are scheduled, the scheduler is on, and each event's work done by hand |
| 10. Cleanup | Everything the tests added is gone and row counts are back where they started |

Test rows use HSISIDs 999900001–999900005 and names starting with "Test" or
"Zz Test". `sp_search_restaurants` and `sp_restaurant_report` only return
result sets, which SQL can't capture, so check those in the app or with the demo
calls at the end of `03_queries.sql`.

## Demo script (poster session and screenshots)

1. **Look up a restaurant:** search "pizza", open one; show the grade card,
   score history and violations.
2. **County trends:** the grade distribution (Q2) and yearly trend (Q6); open
   *SQL* under a chart to show the query behind it.
3. **Inspector desk:** *Flagged now* (Q13), then *Repeat offenders* (Q4).
4. **Record an inspection:** pick a restaurant with an A, set yesterday's
   date, enter score 72 with one Priority violation, and save. The grade card
   drops to C and the trigger flags the restaurant. Try saving again with the
   same date to show the procedure's error. Then record today's date with a
   score of 85: the flag clears. For the rollback, show the "transaction:
   ...and NOTHING from that inspection was saved" row of the test results.
5. **Add or edit a restaurant:** enter ZIP `2760` to show the trigger's error,
   then fix it.

## Troubleshooting

| Problem | Fix |
|---|---|
| `FileNotFoundError` from `clean.py` | The raw files aren't in `data/raw/` or don't have the names in Part 4. |
| "Loading local data is disabled" | Redo Part 2, step 2, then reconnect. |
| Error 1290 / `secure_file_priv` | `LOCAL` is missing from a load line, or Part 2 isn't done. |
| A table loads 0 rows | Check the three paths in `01_setup.sql` (Part 5, step 1). |
| "Can't connect to MySQL" in the app | The server isn't running, or the port isn't 3306. |
| "Access denied" | The user or password in `secrets.toml` is wrong. Try the same login in Workbench. |
| `streamlit` not found | The virtual environment isn't active (Part 3, step 3). |
| An error shows under a chart | That query fails in MySQL too. Run it in Workbench to see the full error. |
| A page says "Qn isn't in sql/03_queries.sql" | A header is in the wrong format, or an `=` rule sits between queries (see *Adding queries*). |
| A test fails | Read its `detail` column. If you've been trying the app, rebuild first (Part 5, steps 2–4). |
| Want a clean start | Re-run `01_setup.sql`, then `02_functionality.sql`. |
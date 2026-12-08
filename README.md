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
│   ├── safeplate_SET-UP_.sql    1. create the database, load data/clean/*.csv
│   ├── 02_functionality.sql     2. stats tables, view, functions, procedures, triggers, events
│   ├── 03_queries.sql           3. the 14 analysis queries (the app reads this file)
│   └── 04_tests.sql             4. 42 automated tests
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

---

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
`\r\n` on Windows, `\n` on Mac and Linux. The setup script expects `'\r\n'`. If
you ran `clean.py` on a Mac or Linux, change the three `LINES TERMINATED BY`
lines in the setup script to `'\n'` (Part 5, step 1).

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

The setup script then finishes the job in MySQL: it keeps only inspections
whose restaurant exists, and links each violation to its inspection by
restaurant and date (dropping violations with no matching inspection).

## Part 5: Build the database

Run each file with the **plain lightning bolt** (runs the whole file), not the
bolt with a cursor (runs one statement).

1. **Edit the setup script.** Open `sql/safeplate_SET-UP_.sql` (File → Open SQL
   Script) and replace the three `/your-file-location/` paths with the full path
   to `data/clean/`, using forward slashes even on Windows, e.g.
   `'C:/Users/you/safeplate_app/data/clean/restaurants.csv'`. Check the line
   endings (see Part 4).
2. **Run `safeplate_SET-UP_.sql`.** It creates the `safeplate` database and loads
   the data. To check: refresh the **Schemas** panel, expand `safeplate`,
   right-click `restaurant` → *Select Rows*.
3. **Run `02_functionality.sql`.** The `DELIMITER` lines work as written in Workbench.
4. **Run `04_tests.sql`.** The last result tab should read **42 / 42 tests
   passed**. A failing row's `detail` column says why.
5. **Optional: run `03_queries.sql`** to see all 14 results, each in its own tab.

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
| Look up a restaurant | Diners | `sp_search_restaurants`, `sp_restaurant_report` |
| County trends | Everyone | Q2, Q3, Q5, Q6, Q9, Q11, Q12, Q14 |
| Inspector desk | Inspectors | Q4, Q7, Q8, Q10, Q13 |
| Record an inspection | Inspectors | `sp_record_inspection` (one transaction; triggers update stats and flags) |
| Add or edit a restaurant | Staff | `sp_add_restaurant`, `sp_update_restaurant` (triggers validate and audit) |

Error messages from the triggers and procedures (for example "ZIP code must be
exactly 5 digits.") are shown on screen as written.

## Demo script (poster session and screenshots)

1. **Look up a restaurant:** search "pizza", open one; show the grade card,
   score history and violations.
2. **County trends:** the grade distribution (Q2) and yearly trend (Q6); open
   *SQL* under a chart to show the query behind it.
3. **Inspector desk:** *Flagged now* (Q13), then *Repeat offenders* (Q4).
4. **Record an inspection:** pick a restaurant with an A, enter score 72 with
   one Priority violation, save. The grade card drops to C and the restaurant is
   flagged by the trigger. Then try a second inspection on the same date to
   show the procedure's error. For the rollback, show the "transaction:
   ...and NOTHING from that inspection was saved" row of the test results.
5. **Add or edit a restaurant:** enter ZIP `2760` to show the trigger's error,
   then fix it.

Anything you add while trying the app stays in the database. Before final
screenshots or the test run for the report, rebuild (Part 5, steps 2–3).

## Troubleshooting

| Problem | Fix |
|---|---|
| `FileNotFoundError` from `clean.py` | The raw files aren't in `data/raw/` or don't have the names in Part 4. |
| "Loading local data is disabled" | Redo Part 2, step 2, then reconnect. |
| Error 1290 / `secure_file_priv` | `LOCAL` is missing from a load line, or Part 2 isn't done. |
| A table loads 0 rows or one giant row | Check the paths, and the `'\r\n'` / `'\n'` line endings (Part 4). |
| "Can't connect to MySQL" in the app | The server isn't running, or the port isn't 3306. |
| "Access denied" | The user or password in `secrets.toml` is wrong. Try the same login in Workbench. |
| `streamlit` not found | The virtual environment isn't active (Part 3, step 3). |
| An error shows under a chart | That query fails in MySQL too. Run it in Workbench to see the full error. |
| Want a clean start | Re-run `safeplate_SET-UP_.sql`, then `02_functionality.sql`. |

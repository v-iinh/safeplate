# SafePlate

A restaurant inspection database and web application for Wake County, North Carolina, built with MySQL, Python, and Streamlit.

SafePlate provides public access to restaurant inspection grades and history while giving inspectors tools to analyze inspection data, identify restaurants requiring attention, record inspections, and maintain restaurant records.

## Features

- **Restaurant Search:** Search restaurants by name, city, score, or flag status and view inspection grades, scores, violations, and inspection history.
- **County Analytics:** Explore inspection trends, grade distributions, and violation statistics through interactive charts built from 20 analytical queries.
- **Inspector Dashboard:** Identify flagged restaurants, repeat offenders, sudden score drops, the most improved restaurants, and differences between inspectors.
- **Inspection Management:** Record inspections in a single transaction, validate inspection data, and automatically update restaurant statistics, flags, and lookup tables.
- **Restaurant Management:** Add and update restaurant records with database-level validation and audit logging.
- **Automated Testing:** Run 138 SQL tests in 10 sections covering the schema, data, queries, validation, transactions, and events.

## Architecture

SafePlate uses a Python ETL pipeline to clean Wake County's public restaurant inspection data before loading it into MySQL. A Streamlit application provides the user interface and communicates with the database through stored procedures and SQL queries.

```text
Wake County CSVs
      |
      v
etl/clean.py (pandas)
      |
      v
data/clean/*.csv
      |
      v
sql/01_setup.sql + sql/02_functionality.sql
      |
      v
MySQL Database
      |
      +-------------------+
      |                   |
      v                   v
Stored Procedures    SQL Queries (sql/03_queries.sql)
      |                   |
      +---------+---------+
                |
                v
       Python Database Layer
                |
                v
          Streamlit App
```

### Technology Stack

| Technology | Purpose |
|---|---|
| Python | ETL pipeline and application logic |
| pandas | Data cleaning and transformation |
| MySQL 8.0+ | Relational database, queries, and stored procedures |
| Streamlit | Interactive web application |
| MySQL Connector/Python | Database connectivity |
| Altair | Data visualization |

## Project Structure

```text
safeplate_app/
├── README.md
├── app.py                       # Streamlit application
├── db.py                        # Database connection and procedure calls
├── query_file.py                # Loads SQL queries from 03_queries.sql
├── charts.py                    # Data visualization
├── requirements.txt             # Python dependencies
├── etl/
│   └── clean.py                 # CSV cleaning and transformation
├── data/
│   ├── raw/                     # Original county CSVs (not committed)
│   └── clean/                   # Processed CSVs (not committed)
├── sql/
│   ├── 01_setup.sql             # Creates the 12 core and lookup tables
│   │                             # and loads the cleaned data
│   ├── 02_functionality.sql     # Supporting tables, view, functions,
│   │                             # procedures, triggers, and scheduled events
│   ├── 03_queries.sql           # 20 analytical queries (Q1–Q20)
│   └── 04_tests.sql             # 136 automated SQL tests
└── .streamlit/
    ├── config.toml              # Application theme
    └── secrets.toml.example     # Database credentials template
```

### SQL and Application Architecture

All SQL statements are maintained in the `sql/` directory. The Python application does not contain embedded SQL statements.

- `db.py` connects to MySQL and calls stored procedures.
- `query_file.py` reads and separates the 20 analytical queries in `sql/03_queries.sql` using the `-- Qn.` headers.
- `charts.py` generates visualizations from query results.
- `app.py` renders the application pages and user interactions.

Queries are executed as written in `03_queries.sql`. Changes to the SQL file are picked up the next time the application runs the query, subject to the application's 10-minute result cache.

## Database Design

The MySQL database is named `safeplate` and contains 15 tables: 12 created by `01_setup.sql` and 3 supporting tables created by `02_functionality.sql`.

| Group | Tables | Purpose |
|---|---|---|
| Core | `restaurant`, `inspector`, `inspection`, `violation` | Restaurants, the inspectors who visit them, each inspection, and each violation found |
| Lookup | `facility_type`, `inspection_type`, `severity_lookup`, `observation_type`, `violation_type_lookup`, `city_lookup`, `zip_code`, `state_lookup` | One row per allowed value for categories used in the core tables |
| Supporting | `restaurant_stats`, `restaurant_flag_log`, `restaurant_audit` | Per-restaurant statistics and flag status, a history of flag changes, and an audit trail of restaurant edits |

The database also includes:

- **1 view:** `v_inspection_summary`, one row per inspection with its violation counts by severity
- **3 functions:** `fn_letter_grade`, `fn_avg_score`, `fn_priority_violations`
- **6 stored procedures:** `sp_search_restaurants`, `sp_restaurant_report`, `sp_add_restaurant`, `sp_update_restaurant`, `sp_record_inspection`, `sp_refresh_restaurant_stats`
- **8 triggers** that validate and clean data, refresh statistics, set flags, update lookup tables, and log restaurant changes
- **2 scheduled events:** a nightly rebuild of `restaurant_stats` and a weekly purge of audit history older than two years
- **15 foreign keys** and **2 indexes**

The database supports:

- Restaurant and inspection record management
- Inspector and inspection violation tracking
- Restaurant inspection statistics
- Automated restaurant flagging
- Inspection validation and transaction handling
- Audit logging for restaurant record changes

### Restaurant Flagging

A restaurant is flagged when its latest inspection scores below 80. A later score of 80 or more clears the flag. Back-filling an older inspection does not change the flag. Every change is logged in `restaurant_flag_log`.

### Database Scripts

Run the SQL scripts in the following order:

| Script | Description |
|---|---|
| `01_setup.sql` | Creates the database and its 12 core and lookup tables, and loads the cleaned CSV data |
| `02_functionality.sql` | Creates the 3 supporting tables and the view, functions, stored procedures, triggers, and events |
| `03_queries.sql` | Contains 20 analytical queries |
| `04_tests.sql` | Executes 136 automated tests |

The application uses stored procedures for database operations and reads analytical queries directly from `03_queries.sql`.

## Data Sources

SafePlate uses three publicly available datasets from Wake County Government.

| Dataset | Source |
|---|---|
| Restaurants | [Wake County Restaurants](https://data-wake.opendata.arcgis.com/datasets/Wake::restaurants-in-wake-county) |
| Inspections | [Food Inspections](https://data-wake.opendata.arcgis.com/datasets/Wake::food-inspections) |
| Violations | [Food Inspection Violations](https://data-wake.opendata.arcgis.com/datasets/Wake::food-inspection-violations) |

The datasets are distributed under the [Creative Commons Attribution 4.0 International License (CC BY 4.0)](https://creativecommons.org/licenses/by/4.0/).

Download all three CSV files during the same session to maintain consistency between the datasets. The project's copy was downloaded on December 7, 2026.

## Installation and Setup

### Prerequisites

- Python 3.10 or newer
- MySQL Community Server 8.0 or newer
- MySQL Workbench
- The three Wake County CSV datasets

### 1. Install MySQL

Download MySQL Community Server and MySQL Workbench from [MySQL Downloads](https://dev.mysql.com/downloads/).

During installation:

1. Keep the default MySQL port, `3306`.
2. Set a root password and save it securely.
3. Ensure the MySQL server is running.

On Windows, the server typically runs as a service. On macOS, check System Settings → MySQL.

### 2. Configure MySQL Workbench

1. Open MySQL Workbench.
2. Right-click the Local instance connection and select **Edit Connection**.
3. Open the **Advanced** tab.
4. Add the following line to the Others field:

   ```text
   OPT_LOCAL_INFILE=1
   ```

5. Save the connection and reconnect.

This setting enables `LOAD DATA LOCAL INFILE`, which is required to import the cleaned CSV files.

Stay logged in as root during setup. The functionality script enables the MySQL event scheduler, which requires admin rights.

### 3. Set Up Python

Install Python from [python.org](https://www.python.org/downloads/). On Windows, select **Add Python to PATH** during installation.

Open a terminal in the `safeplate_app` directory and create a virtual environment:

```bash
python -m venv .venv
```

Activate the environment:

| System | Command |
|---|---|
| Windows PowerShell | `.venv\Scripts\Activate.ps1` |
| Windows Command Prompt | `.venv\Scripts\activate.bat` |
| macOS / Linux | `source .venv/bin/activate` |

Install the required dependencies:

```bash
pip install -r requirements.txt
```

On macOS, use `python3` if `python` is not available.

### 4. Configure Database Credentials

Copy the example Streamlit secrets file:

**Windows PowerShell or Command Prompt**

```powershell
copy .streamlit\secrets.toml.example .streamlit\secrets.toml
```

**macOS / Linux**

```bash
cp .streamlit/secrets.toml.example .streamlit/secrets.toml
```

Open `.streamlit/secrets.toml` and replace the placeholder password with your MySQL root password.

The file is excluded through `.gitignore`. Never commit database credentials to version control.

### 5. Download and Clean the Data

Download the three CSV datasets listed in the [Data Sources](#data-sources) section and place them in `data/raw/`.

Use the county's default filenames:

```text
data/raw/
├── Restaurants_in_Wake_County.csv
├── Food_Inspections.csv
└── Food_Inspection_Violations.csv
```

Run the ETL script:

```bash
python etl/clean.py
```

The script generates three cleaned files:

```text
data/clean/
├── restaurants.csv
├── inspections.csv
└── violations.csv
```

The output columns are ordered to match the corresponding `LOAD DATA` statements in `01_setup.sql`.

**Important:** Do not open the cleaned CSV files in Excel and save them. Excel may remove leading zeros from HSISIDs or change date formats.

**Line endings:** pandas writes `\r\n` on Windows and `\n` on macOS and Linux. The setup script handles both, so no changes are needed.

#### ETL Processing

The cleaning script performs the following transformations.

**Restaurants**

- Removes unused columns: `OBJECTID`, `X`, `Y`, `GEOCODESTATUS`, `PERMITID`, and `SHAPE`.
- Trims whitespace and title-cases names, addresses, city, postal code, phone, and facility type.
- Converts state abbreviations to uppercase.
- Removes records missing `HSISID`, `NAME`, `ADDRESS1`, `CITY`, `STATE`, or `POSTALCODE`.
- Removes duplicate HSISIDs, keeping the first record.
- Normalizes ZIP codes to five digits (`27608-1710` becomes `27608`); a code that does not start with five digits becomes `00000`.
- Removes numeric prefixes from facility types (`1 - Restaurant` becomes `Restaurant`).
- Converts opening dates to `YYYY-MM-DD`.

**Inspections**

- Removes unused columns: `OBJECTID` and `PERMITID`.
- Trims and title-cases descriptions and inspector names.
- Removes records missing HSISID, score, or inspection date.
- Converts inspection dates to `YYYY-MM-DD` and renames `DATE_` to `DATE`.
- Removes numeric prefixes from inspection types and title-cases them.

**Violations**

- Removes unused columns: `OBJECTID`, `CATEGORY`, `STATECODE`, `CDCRISKFACTOR`, `CDCDATAITEM`, and `PERMITID`.
- Trims text and collapses repeated spaces in codes, severity, descriptions, inspector, comments, and observation and violation types.
- Title-cases severity and uppercases violation type.
- Converts inspection dates to `YYYY-MM-DD` and renames `INSPECTDATE` to `DATE`.
- Converts point values and question numbers to numeric values, and removes records with a missing or invalid point value.
- Treats blank text and `Not Provided` as missing values, then removes records missing `HSISID`, `DATE`, `QUESTIONNO`, `INSPECTEDBY`, `VIOLATIONCODE`, or `SEVERITY`.

After loading, the setup script completes the cleaning in MySQL:

- Blank fields are stored as `NULL`, not as empty text, and a missing opening date is `NULL` rather than `0000-00-00`.
- Only inspections whose restaurant exists are kept. An inspection with no inspector name is kept, with no inspector.
- The inspector list is built from both the inspections and the violations files.
- Each violation is linked to its inspection by restaurant and date, and violations with no matching inspection are removed.

### 6. Build the Database

Open MySQL Workbench and connect using the configured root account.

Execute the SQL scripts in the following order.

**Important:** Use the plain lightning bolt to execute each entire script, not the lightning bolt with a cursor, which executes only the selected statement.

#### Step 1: Configure the Setup Script

Open `sql/01_setup.sql`.

The script has three `LOAD DATA` statements (restaurants, inspections, and violations), each marked `>>> CHANGE THIS PATH <<<`. They currently point at one team member's computer (`/Users/vinh/Documents/GitHub/safeplate/...`). Replace all three with the full path to your `data/clean/` folder.

Use forward slashes, including on Windows:

```sql
'C:/Users/you/safeplate_app/data/clean/restaurants.csv'
```

#### Step 2: Create the Database

Execute `01_setup.sql`.

This creates the `safeplate` database with its 12 core and lookup tables (`restaurant`, `inspector`, `inspection`, `violation`, and 8 lookup tables) and imports the cleaned data.

The last result tab shows the row count of each main table. None should be 0.

#### Step 3: Create Database Functionality

Open and execute:

```text
sql/02_functionality.sql
```

This adds 3 supporting tables (`restaurant_stats`, `restaurant_flag_log`, and `restaurant_audit`), for 15 tables in all, and creates the view, functions, stored procedures, triggers, and scheduled events.

The `DELIMITER` statements work as written in MySQL Workbench. The last result tab shows how many restaurants are flagged.

#### Step 4: Run the Tests

Open and execute:

```text
sql/04_tests.sql
```

The final result should indicate:

```text
136 / 136 tests passed
```

The result tab before it shows the count for each of the 10 test sections. If a test fails, inspect its `detail` column for the error description.

The tests remove everything they add, so they can be run as often as needed.

#### Step 5: Run the Analytical Queries

Optionally, execute:

```text
sql/03_queries.sql
```

This runs all 20 analytical queries, each in its own result tab.

#### ER Diagram

To generate the ER diagram, select **Database → Reverse Engineer**, choose your connection, select the `safeplate` schema, and finish the wizard. Arrange all 15 tables so every relationship line is visible, then export with **File → Export → Export as PNG**.

### 7. Run the Application

With the virtual environment active, start Streamlit:

```bash
streamlit run app.py
```

The application opens in your browser at:

<http://localhost:8501>

To verify the installation:

1. Open **Look up a restaurant**.
2. Search for a restaurant, such as "pizza".
3. Select a result.
4. Confirm that the restaurant's grade, score chart, and inspection history appear.

Stop the application with `Ctrl+C`.

For subsequent sessions, activate the virtual environment and run `streamlit run app.py` again.

## Application Pages

| Page | Audience | Database Operations |
|---|---|---|
| Look up a restaurant | Public | `sp_search_restaurants` (same logic as Q1, plus score, flag, and row-limit filters), `sp_restaurant_report` |
| County trends | Public | Q2, Q3, Q5, Q6, Q9, Q11, Q12, Q14, then Q15–Q20 under "More questions" |
| Inspector desk | Inspectors | Q13, Q4, Q7, Q10, Q8 |
| Record an inspection | Inspectors | `sp_record_inspection` |
| Add or edit a restaurant | Staff | `sp_add_restaurant`, `sp_update_restaurant` |

Database validation errors from stored procedures and triggers, such as "ZIP code must be exactly 5 digits.", are displayed in the application as written.

### Inspection Recording

The inspection workflow uses a database transaction to record an inspection and its associated violations.

Triggers automatically update restaurant statistics, flags, and lookup tables when an inspection is recorded.

If validation fails, the transaction is rolled back so that no partial inspection data is saved.

### Restaurant Management

The restaurant management interface supports adding and updating restaurant records.

Stored procedures and triggers validate submitted data, update lookup tables, and record every changed field in the audit trail.

## Analytical Queries

`03_queries.sql` contains 20 analytical queries.

| # | Question | Where It Appears |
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
| Q12 | What is each city's mix of violation severities? | County trends (chart) |
| Q13 | Which restaurants are flagged right now? | Inspector desk: Flagged now |
| Q14 | Which restaurants have never been inspected? | County trends |
| Q15 | How do routine inspections compare with re-inspections and other types? | More questions |
| Q16 | Which restaurants have not been inspected in over a year? | More questions |
| Q17 | Which restaurants keep getting cited for the same problem? | More questions |
| Q18 | Which cities have the most repeat violations, and how many get fixed on the spot? | More questions |
| Q19 | Do scores and violations change by month of the year? | More questions |
| Q20 | How much ground does each inspector cover? | More questions |

"Last year" and "last 3 years" are counted back from the latest inspection in the data (`@as_of`), not from today, so results do not change as time passes after the download.

### Adding Queries

`query_file.py` splits `03_queries.sql` on its headers, so keep this format exactly:

```sql
-- ---------------------------------------------------------------------
-- Q21. Your question in plain English? Optional detail for the caption.
-- ---------------------------------------------------------------------
SELECT ...;
```

- Use **dashed** rules (`-- -----`) around headers. A rule made of `=` signs marks the start of the demo section, and the application ignores everything after it.
- The text up to the first `?` becomes the title in the application; the rest becomes the caption.
- Write one statement per query, and do not put a semicolon in a comment on the same line as code.
- Place new queries before the "Demo calls" section at the end of the file.

Any query that is not already on a page appears automatically at the bottom of **County trends** under "More questions", with its result table and SQL.

Section 6 of `04_tests.sql` checks a copy of each query. If you change a query, update its copy there too, or add a check for a new one.

## Testing

`04_tests.sql` runs 136 tests in 10 sections.

| Section | What It Checks |
|---|---|
| 1. Schema | All 15 tables, the view, 3 functions, 6 procedures, 8 triggers, 7 foreign keys, and 2 indexes exist |
| 2. Data | Scores from 0 to 100, no future dates, 5-digit ZIP codes, valid severities, and no blank strings or `0000-00-00` dates |
| 3. Lookups | Every city, ZIP code, state, facility type, inspection type, and violation code is in its lookup table |
| 4. Functions | Grade boundaries, averages, and Priority counts against hand-written SQL |
| 5. Stats and view | `restaurant_stats` and `v_inspection_summary` match the raw tables, and flags match the latest scores |
| 6. Queries | Each of Q1–Q20 is checked against numbers worked out separately from the raw tables |
| 7. Add / edit restaurant | Validation, trimming, the audit trail, and lookup updates |
| 8. Record inspection | The transaction and rollback, every validation, flag boundaries (79.5 and 80), and the statistics refresh |
| 9. Events | Both events are scheduled, the scheduler is on, and each event's work is performed by hand |
| 10. Cleanup | Everything the tests added is removed, and row counts are back where they started |

Test rows use HSISIDs 999900001–999900005 and names starting with "Test" or "Zz Test".

`sp_search_restaurants` and `sp_restaurant_report` only return result sets, which SQL cannot capture, so check those in the application or with the demo calls at the end of `03_queries.sql`.

## Demo Script

Use these steps for the poster session and report screenshots.

1. **Look up a restaurant:** Search "pizza" and open a result. Show the grade card, score history, and violations.
2. **County trends:** Show the grade distribution (Q2) and yearly trend (Q6). Open *SQL* under a chart to show the query behind it.
3. **Inspector desk:** Show *Flagged now* (Q13), then *Repeat offenders* (Q4).
4. **Record an inspection:**
   1. Pick a restaurant with an A, set yesterday's date, enter a score of 72 with one Priority violation, and save. The grade card drops to C and the trigger flags the restaurant.
   2. Save again with the same date to show the procedure's error.
   3. Record today's date with a score of 85. The flag clears.
   4. For the rollback, show the "transaction: ...and NOTHING from that inspection was saved" row of the test results.
5. **Add or edit a restaurant:** Enter ZIP `2760` to show the trigger's error, then fix it.

Anything added in the application stays in the database. Rebuild the database before taking final screenshots or running the tests for the report.

## Troubleshooting

| Problem | Resolution |
|---|---|
| `FileNotFoundError` from `clean.py` | Confirm that the raw CSV files exist in `data/raw/` and use the expected filenames. |
| `Loading local data is disabled` | Enable `OPT_LOCAL_INFILE=1` in Workbench and reconnect. |
| MySQL error 1290 / `secure_file_priv` | Confirm that `LOCAL` is included in the `LOAD DATA` statements and that local file loading is enabled. |
| A table loads zero rows | Verify the three file paths in `01_setup.sql`. |
| `Can't connect to MySQL` | Ensure the MySQL server is running and the connection uses port `3306`. |
| `Access denied` | Verify the username and password in `.streamlit/secrets.toml`. Test the same credentials in Workbench. |
| `streamlit` not found | Activate the virtual environment and install the requirements. |
| A chart displays a SQL error | Run the corresponding query in Workbench to inspect the full MySQL error. |
| A page says "Qn isn't in sql/03_queries.sql" | A query header is in the wrong format, or an `=` rule sits between queries. See [Adding Queries](#adding-queries). |
| A test fails | Inspect its `detail` column. If you have been using the application, rebuild the database first. |
| Need to rebuild the database | Re-run `01_setup.sql`, followed by `02_functionality.sql`. |

## Data Integrity and Security

- Database credentials are stored in `.streamlit/secrets.toml` and excluded from version control.
- Raw and cleaned datasets are not committed to the repository.
- Restaurant identifiers are normalized during ETL processing to preserve consistency.
- Stored procedures and triggers enforce validation and maintain database integrity.
- Inspection recording uses a transaction to prevent partial writes.
- The 136-test SQL suite verifies database behavior, query results, and validation rules.

## License and Data Attribution

SafePlate uses publicly available restaurant inspection data from Wake County Government, distributed under CC BY 4.0.

The project uses the data for restaurant inspection lookup, analytics, and inspection management.

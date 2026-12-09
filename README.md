# SafePlate

A restaurant inspection database and web application for Wake County, North Carolina, built with MySQL, Python, and Streamlit.

SafePlate provides public access to restaurant inspection grades and history while giving inspectors tools to analyze inspection data, identify restaurants requiring attention, record inspections, and maintain restaurant records.

## Features

- **Restaurant Search:** Search restaurants by name and view inspection grades, scores, violations, and inspection history.
- **County Analytics:** Explore inspection trends, grade distributions, and violation statistics through interactive charts.
- **Inspector Dashboard:** Identify flagged restaurants and repeat offenders.
- **Inspection Management:** Record inspections, validate inspection data, and automatically update restaurant statistics and flags.
- **Restaurant Management:** Add and update restaurant records with database-level validation and audit logging.
- **Automated Testing:** Run 42 SQL tests covering database functionality, validation, and transaction behavior.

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
sql/01_setup.sql
      |
      v
MySQL Database
      |
      +-------------------+
      |                   |
      v                   v
Stored Procedures    SQL Queries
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
│   ├── 01_setup.sql             # Database creation and data loading
│   ├── 02_functionality.sql     # Tables, views, functions, procedures,
│   │                             # triggers, and scheduled events
│   ├── 03_queries.sql           # 14 analytical queries
│   └── 04_tests.sql             # 42 automated SQL tests
└── .streamlit/
    ├── config.toml              # Application theme
    └── secrets.toml.example     # Database credentials template
```

### SQL and Application Architecture

All SQL statements are maintained in the `sql/` directory. The Python application does not contain embedded SQL statements.

- `db.py` connects to MySQL and calls stored procedures.
- `query_file.py` reads and separates the 14 analytical queries in `sql/03_queries.sql` using the `-- Qn.` headers.
- `charts.py` generates visualizations from query results.
- `app.py` renders the application pages and user interactions.

Queries are executed as written in `03_queries.sql`. Changes to the SQL file are picked up the next time the application runs the query, subject to the application's 10-minute result cache.

## Database Design

The MySQL database is named `safeplate` and contains six tables, along with supporting views, functions, stored procedures, triggers, and scheduled events.

The database supports:

- Restaurant and inspection record management
- Inspection violation tracking
- Restaurant inspection statistics
- Automated restaurant flagging
- Inspection validation and transaction handling
- Audit logging for restaurant record changes

### Database Scripts

Run the SQL scripts in the following order:

| Script | Description |
|---|---|
| `01_setup.sql` | Creates the database, tables, and loads the cleaned CSV data |
| `02_functionality.sql` | Creates supporting database functionality |
| `03_queries.sql` | Contains 14 analytical queries |
| `04_tests.sql` | Executes 42 automated tests |

The application uses stored procedures for database operations and reads analytical queries directly from `03_queries.sql`.

## Data Sources

SafePlate uses three publicly available datasets from Wake County Government.

| Dataset | Source |
|---|---|
| Restaurants | [Wake County Restaurants](https://data-wake.opendata.arcgis.com/datasets/Wake::restaurants-in-wake-county) |
| Inspections | [Food Inspections](https://data-wake.opendata.arcgis.com/datasets/Wake::food-inspections) |
| Violations | [Food Inspection Violations](https://data-wake.opendata.arcgis.com/datasets/Wake::food-inspection-violations) |

The datasets are distributed under the [Creative Commons Attribution 4.0 International License (CC BY 4.0)](https://creativecommons.org/licenses/by/4.0/).

Download all three CSV files during the same session to maintain consistency between the datasets.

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

Keep the root account available during setup. The functionality script enables the MySQL event scheduler.

### 3. Set Up Python

Install Python from [python.org](https://www.python.org/downloads/).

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

#### ETL Processing

The cleaning script performs the following transformations.

**Restaurants**

- Removes unused columns, including `OBJECTID`, `X`, `Y`, `GEOCODESTATUS`, `PERMITID`, and `SHAPE`.
- Trims whitespace and normalizes text fields.
- Converts state abbreviations to uppercase.
- Removes records missing required restaurant identifiers or address fields.
- Removes duplicate HSISIDs, keeping the first record.
- Normalizes ZIP codes to five digits.
- Removes numeric prefixes from facility types.
- Converts opening dates to `YYYY-MM-DD`.

**Inspections**

- Removes unused columns, including `OBJECTID` and `PERMITID`.
- Trims and normalizes descriptions and inspector names.
- Removes records missing HSISID, score, or inspection date.
- Converts inspection dates to `YYYY-MM-DD` and renames `DATE_` to `DATE`.
- Normalizes inspection types and removes numeric prefixes.

**Violations**

- Removes unused columns, including `OBJECTID`, `CATEGORY`, `STATECODE`, `CDCRISKFACTOR`, `CDCDATAITEM`, and `PERMITID`.
- Trims text and normalizes whitespace across text fields.
- Normalizes severity and violation type values.
- Converts inspection dates to `YYYY-MM-DD` and renames `INSPECTDATE` to `DATE`.
- Converts point values and question numbers to numeric values.
- Removes records with invalid point values or missing required fields.
- Treats blank text and `Not Provided` as missing values.

After loading, the setup script performs additional validation by removing inspections without a matching restaurant and violations without a matching inspection.

### 6. Build the Database

Open MySQL Workbench and connect using the configured root account.

Execute the SQL scripts in the following order.

#### Step 1: Configure the Setup Script

Open `sql/01_setup.sql`.

Replace the three `/your-file-location/` placeholders with the full paths to the cleaned CSV files.

Use forward slashes, including on Windows:

```sql
'C:/Users/you/safeplate_app/data/clean/restaurants.csv'
```

Check the line endings used by the cleaned CSV files.

**Line endings:** pandas writes `\r\n` on Windows and `\n` on macOS and Linux. The setup script expects `'\r\n'` by default. If the cleaning script ran on macOS or Linux, change the three `LINES TERMINATED BY` clauses in `01_setup.sql` to `'\n'`.

#### Step 2: Create the Database

Open `01_setup.sql` and execute the entire script using the plain lightning bolt in Workbench.

This creates the `safeplate` database, creates its tables, and imports the cleaned data.

To verify the import, refresh the Schemas panel, expand `safeplate`, and select rows from the `restaurant` table.

#### Step 3: Create Database Functionality

Open and execute:

```text
sql/02_functionality.sql
```

This creates the supporting views, functions, stored procedures, triggers, and scheduled events.

The `DELIMITER` statements work as written in MySQL Workbench.

#### Step 4: Run the Tests

Open and execute:

```text
sql/04_tests.sql
```

The final result should indicate:

```text
42 / 42 tests passed
```

If a test fails, inspect its `detail` column for the error description.

#### Step 5: Run the Analytical Queries

Optionally, execute:

```text
sql/03_queries.sql
```

This runs all 14 analytical queries, each in its own result tab.

**Important:** Use the plain lightning bolt to execute the entire script, not the lightning bolt with a cursor, which executes only the selected statement.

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
| Look up a restaurant | Public | `sp_search_restaurants`, `sp_restaurant_report` |
| County trends | Public | Q2, Q3, Q5, Q6, Q9, Q11, Q12, Q14 |
| Inspector desk | Inspectors | Q4, Q7, Q8, Q10, Q13 |
| Record an inspection | Inspectors | `sp_record_inspection` |
| Add or edit a restaurant | Staff | `sp_add_restaurant`, `sp_update_restaurant` |

Database validation errors from stored procedures and triggers are displayed in the application.

### Inspection Recording

The inspection workflow uses a database transaction to record an inspection and its associated violations.

Triggers automatically update restaurant statistics and flags when an inspection is recorded.

If validation fails, the transaction is rolled back so that no partial inspection data is saved.

### Restaurant Management

The restaurant management interface supports adding and updating restaurant records.

Stored procedures and triggers validate submitted data and maintain audit information.

## Troubleshooting

| Problem | Resolution |
|---|---|
| `FileNotFoundError` from `clean.py` | Confirm that the raw CSV files exist in `data/raw/` and use the expected filenames. |
| `Loading local data is disabled` | Enable `OPT_LOCAL_INFILE=1` in Workbench and reconnect. |
| MySQL error 1290 / `secure_file_priv` | Confirm that `LOCAL` is included in the `LOAD DATA` statements and that local file loading is enabled. |
| A table loads zero rows or one large row | Verify the CSV paths, file encoding, and `LINES TERMINATED BY` settings. |
| `Can't connect to MySQL` | Ensure the MySQL server is running and the connection uses port `3306`. |
| `Access denied` | Verify the username and password in `.streamlit/secrets.toml`. Test the same credentials in Workbench. |
| `streamlit` not found | Activate the virtual environment and install the requirements. |
| A chart displays a SQL error | Run the corresponding query in Workbench to inspect the full MySQL error. |
| Need to rebuild the database | Re-run `01_setup.sql`, followed by `02_functionality.sql`. |

## Data Integrity and Security

- Database credentials are stored in `.streamlit/secrets.toml` and excluded from version control.
- Raw and cleaned datasets are not committed to the repository.
- Restaurant identifiers are normalized during ETL processing to preserve consistency.
- Stored procedures and triggers enforce validation and maintain database integrity.
- Inspection recording uses a transaction to prevent partial writes.
- The SQL test suite verifies database behavior and validation rules.

## License and Data Attribution

SafePlate uses publicly available restaurant inspection data from Wake County Government, distributed under CC BY 4.0.

The project uses the data for restaurant inspection lookup, analytics, and inspection management.

"""Database access for the SafePlate app.

This module contains no SQL of its own. It only
  * calls the group's stored procedures by name (cursor.callproc), and
  * runs the group's analysis queries, read from sql/03_queries.sql.

Connection settings come from .streamlit/secrets.toml ([mysql] section) or from
environment variables SAFEPLATE_DB_HOST / _PORT / _USER / _PASSWORD / _NAME.
"""
import os
from decimal import Decimal
from pathlib import Path

import mysql.connector
import pandas as pd
import streamlit as st

import query_file

QUERY_FILE = Path(__file__).parent / "sql" / "03_queries.sql"

# MySQL raises errno 1644 for SIGNAL SQLSTATE '45000' — the friendly messages
# the group's triggers and procedures send (e.g. "ZIP code must be exactly 5 digits.").
SIGNAL_ERRNO = 1644


class DatabaseError(Exception):
    """A database error whose message is safe to show to the user."""


def _settings():
    try:
        cfg = dict(st.secrets.get("mysql", {}))
    except Exception:          # no secrets.toml at all
        cfg = {}
    return {
        "host": cfg.get("host", os.environ.get("SAFEPLATE_DB_HOST", "127.0.0.1")),
        "port": int(cfg.get("port", os.environ.get("SAFEPLATE_DB_PORT", 3306))),
        "user": cfg.get("user", os.environ.get("SAFEPLATE_DB_USER", "root")),
        "password": cfg.get("password", os.environ.get("SAFEPLATE_DB_PASSWORD", "")),
        "database": cfg.get("database", os.environ.get("SAFEPLATE_DB_NAME", "safeplate")),
    }


def _connect():
    try:
        # autocommit matches MySQL Workbench; sp_record_inspection runs its own
        # START TRANSACTION ... COMMIT / ROLLBACK.
        return mysql.connector.connect(autocommit=True, **_settings())
    except mysql.connector.Error as err:
        raise DatabaseError(
            f"Can't connect to MySQL ({err.msg}). Check the [mysql] settings in "
            ".streamlit/secrets.toml and that the safeplate database exists."
        ) from err


def _friendly(err):
    if err.errno == SIGNAL_ERRNO:
        return DatabaseError(err.msg)
    return DatabaseError(f"Database error {err.errno}: {err.msg}")


def _frame(cursor):
    cols = [d[0] for d in cursor.description]
    df = pd.DataFrame(cursor.fetchall(), columns=cols)
    for col in df.columns:               # DECIMAL columns arrive as Decimal objects
        if df[col].map(lambda v: isinstance(v, Decimal) or v is None).all() and df[col].notna().any():
            df[col] = df[col].astype(float)
    return df


def call_procedure(name, args):
    """CALL one of the group's procedures. Returns (list of result DataFrames, args after the call)."""
    conn = _connect()
    try:
        cur = conn.cursor()
        try:
            out_args = cur.callproc(name, args)
            frames = [_frame(res) for res in cur.stored_results()]
        finally:
            cur.close()
        return frames, out_args
    except mysql.connector.Error as err:
        raise _friendly(err) from err
    finally:
        conn.close()


def load_queries():
    return query_file.load(QUERY_FILE)


@st.cache_data(ttl=600, show_spinner=False)
def run_named_query(qid):
    """Run query Qn from 03_queries.sql (after its preamble) and return its result."""
    preamble, queries = load_queries()
    if qid not in queries:
        raise DatabaseError(f"{qid} isn't in {QUERY_FILE.name}.")
    conn = _connect()
    try:
        cur = conn.cursor(buffered=True)
        result = None
        try:
            for stmt in preamble + queries[qid].statements:
                cur.execute(stmt)
                if cur.with_rows:
                    result = _frame(cur)
        finally:
            cur.close()
        return result if result is not None else pd.DataFrame()
    except mysql.connector.Error as err:
        raise _friendly(err) from err
    finally:
        conn.close()


def after_write():
    """Data changed: drop cached query results so every page shows the new state."""
    run_named_query.clear()


# ---- Thin wrappers around the group's procedures -------------------------

def search_restaurants(name, city, min_score, flagged_only, limit):
    frames, _ = call_procedure("sp_search_restaurants",
                               (name or None, city or None, min_score, flagged_only, limit))
    return frames[0] if frames else pd.DataFrame()


def restaurant_report(hsisid):
    """Returns (profile, inspections, violations) DataFrames."""
    frames, _ = call_procedure("sp_restaurant_report", (hsisid,))
    while len(frames) < 3:
        frames.append(pd.DataFrame())
    return frames[0], frames[1], frames[2]


def add_restaurant(hsisid, name, address1, address2, city, zip_code, phone, open_date, facility_type):
    call_procedure("sp_add_restaurant", (hsisid, name, address1, address2, city,
                                         zip_code, phone, open_date, facility_type))
    after_write()


def update_restaurant(hsisid, name, address1, address2, city, zip_code, phone, facility_type):
    call_procedure("sp_update_restaurant", (hsisid, name, address1, address2, city,
                                            zip_code, phone, facility_type))
    after_write()


def record_inspection(hsisid, date, score, insp_type, inspector, description, violations_json):
    """Returns the new inspection_id (the procedure's OUT parameter)."""
    _, out_args = call_procedure("sp_record_inspection",
                                 (hsisid, date, score, insp_type, inspector,
                                  description, violations_json, 0))
    after_write()
    return out_args[-1]

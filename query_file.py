"""Reads the group's analysis queries out of sql/03_queries.sql.

The app never writes its own SQL. Each query block in 03_queries.sql starts
with a header comment such as

    -- Q4. Repeat offenders: restaurants cited for Priority violations
    --     (the most serious kind) at 3+ separate inspections in the last 2 years.

This module splits the file on those headers, so the app can show each query's
title, its exact SQL text, and run it. Edit 03_queries.sql and the app picks up
the change on its next run.
"""
import re
from dataclasses import dataclass, field
from pathlib import Path

HEADER = re.compile(r"^--\s*(Q\d+)\.\s*(.*)$")
RULE = re.compile(r"^--\s*[-=]{5,}\s*$")
DEMO_SECTION = re.compile(r"^--\s*={5,}")


@dataclass
class NamedQuery:
    qid: str
    title: str
    sql: str                      # the block exactly as written (for display)
    statements: list = field(default_factory=list)  # runnable statements, in order


def _strip_comments(text):
    kept = [ln for ln in text.splitlines() if not ln.strip().startswith("--")]
    return "\n".join(kept)


def _split_statements(text):
    """Split on semicolons. The group's queries have no semicolons inside strings."""
    parts = [p.strip() for p in _strip_comments(text).split(";")]
    return [p for p in parts if p]


def load(path):
    """Return (preamble_statements, {qid: NamedQuery}) from a 03_queries.sql file."""
    lines = Path(path).read_text(encoding="utf-8").splitlines()
    preamble, queries = [], {}
    current, in_title, in_demo = None, False, False

    for line in lines:
        if in_demo:
            continue
        header = HEADER.match(line)
        if header:
            current = NamedQuery(header.group(1), header.group(2).strip(), "")
            queries[current.qid] = current
            in_title = True
            continue
        if DEMO_SECTION.match(line) and current is not None:
            in_demo = True                         # the demo CALLs at the end of the file
            continue
        if current is None:
            preamble.append(line)
            continue
        if RULE.match(line):
            in_title = False
            continue
        if in_title and line.startswith("--"):
            current.title += " " + line.lstrip("-").strip()
            continue
        in_title = False
        current.sql += line + "\n"

    for q in queries.values():
        q.title = re.sub(r"\s+", " ", q.title).strip()
        q.sql = q.sql.strip()
        q.statements = _split_statements(q.sql)

    pre = [s for s in _split_statements("\n".join(preamble))
           if not s.upper().startswith("USE ")]   # the connection already picks the database
    return pre, queries

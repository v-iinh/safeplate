"""SafePlate — Wake County restaurant inspections.

Run with:  streamlit run app.py

Every database operation goes through db.py, which only calls the group's
stored procedures or runs the group's queries from sql/03_queries.sql.
"""
import datetime as dt
import html
import json

import pandas as pd
import streamlit as st

import charts
import db

st.set_page_config(page_title="SafePlate", page_icon="🍽️", layout="wide")

PAGES = ["Look up a restaurant", "County trends", "Inspector desk",
         "Record an inspection", "Add or edit a restaurant"]
SEVERITIES = ["Priority", "Priority Foundation", "Core"]

st.markdown("""
<style>
:root {
  --ink: #19332b;
  --muted: #65756e;
  --line: #e2e9e3;
  --canvas: #f5f7f4;
  --surface: #ffffff;
  --green: #176b4a;
  --green-dark: #104c36;
}

[data-testid="stAppViewContainer"] { background:var(--canvas); color:var(--ink); }
[data-testid="stMain"] .block-container {
  max-width:1440px; padding:2.5rem 3.25rem 4rem;
}
[data-testid="stSidebar"] {
  background:linear-gradient(180deg, #123b2e 0%, #102e25 100%);
}
[data-testid="stSidebar"] > div:first-child { background:transparent; }
[data-testid="stSidebar"] [data-testid="stMarkdownContainer"] p,
[data-testid="stSidebar"] [data-testid="stCaptionContainer"] {
  color:#c0d3ca;
}
[data-testid="stSidebar"] hr { border-color:#ffffff26; }
[data-testid="stSidebar"] [data-testid="stRadio"] label {
  border-radius:9px; padding:.45rem .55rem; transition:background .15s ease;
}
[data-testid="stWidgetLabel"] p,
[data-testid="stTextInput"] label,
[data-testid="stNumberInput"] label,
[data-testid="stDateInput"] label,
[data-testid="stSelectbox"] label,
[data-testid="stMultiSelect"] label,
[data-testid="stCheckbox"] label {
  color:var(--ink);
}
[data-testid="stSidebar"] [data-testid="stRadio"] label:hover {
  background:#ffffff12;
}
.brand { display:flex; align-items:center; gap:.75rem; margin:.15rem 0 .45rem; }
.brand-mark {
  display:grid; place-items:center; width:2.55rem; height:2.55rem;
  border:1px solid #ffffff3d; border-radius:11px; color:#fff;
  background:#ffffff12; font-size:.88rem; font-weight:800; letter-spacing:.04em;
}
.brand-name { color:#fff; font-size:1.2rem; font-weight:750; letter-spacing:-.03em; }
.brand-caption { color:#a9c2b5; font-size:.78rem; margin-top:.08rem; }
.nav-label {
  color:#86aa98; font-size:.68rem; font-weight:700; letter-spacing:.12em;
  text-transform:uppercase; margin:1.45rem 0 .35rem;
}
.page-heading { margin:0 0 1.65rem; }
.page-heading .eyebrow {
  color:var(--green); font-size:.72rem; font-weight:750; letter-spacing:.12em;
  text-transform:uppercase; margin-bottom:.45rem;
}
.page-heading h1 {
  color:var(--ink); font-size:2.2rem; font-weight:750; letter-spacing:-.045em;
  line-height:1.12; margin:0;
}
.page-heading p { color:var(--muted); font-size:1rem; margin:.6rem 0 0; }
h2, h3 { color:var(--ink); letter-spacing:-.025em; }
[data-testid="stCaptionContainer"] { color:var(--muted); }
[data-testid="stMetric"] {
  background:var(--surface); border:1px solid var(--line); border-radius:12px;
  padding:1rem 1.1rem; box-shadow:0 2px 8px #19332b08;
}
[data-testid="stMetricLabel"] { color:var(--muted); }
[data-testid="stMetricValue"] { color:var(--ink); }
[data-testid="stForm"] {
  background:var(--surface); border:1px solid var(--line); border-radius:14px;
  padding:1.15rem 1.25rem 1rem; box-shadow:0 3px 12px #19332b08;
}
[data-testid="stTextInput"] input,
[data-testid="stNumberInput"] input,
[data-testid="stDateInput"] input,
[data-testid="stTextArea"] textarea,
[data-testid="stSelectbox"] [data-baseweb="select"] > div,
[data-testid="stMultiSelect"] [data-baseweb="select"] > div {
  background-color:#fff !important; color:var(--ink) !important;
  border-color:#cbd6ce !important; border-radius:8px;
}
[data-testid="stTextInput"] input,
[data-testid="stNumberInput"] input,
[data-testid="stDateInput"] input,
[data-testid="stTextArea"] textarea {
  padding:.62rem .8rem; caret-color:var(--green);
}
[data-testid="stTextInput"] input::placeholder,
[data-testid="stNumberInput"] input::placeholder,
[data-testid="stTextArea"] textarea::placeholder {
  color:#84928a !important; opacity:1;
}
[data-testid="stButton"] button,
[data-testid="stFormSubmitButton"] button {
  border-radius:8px; font-weight:650; transition:all .15s ease;
}
[data-testid="stFormSubmitButton"] button[kind="primary"],
[data-testid="stButton"] button[kind="primary"] {
  background:var(--green); border-color:var(--green);
}
[data-testid="stFormSubmitButton"] button[kind="primary"]:hover,
[data-testid="stButton"] button[kind="primary"]:hover {
  background:var(--green-dark); border-color:var(--green-dark);
}
[data-testid="stDataFrame"] {
  border:1px solid var(--line); border-radius:10px; overflow:hidden;
}
[data-testid="stTabs"] [data-baseweb="tab-list"] {
  gap:.35rem; border-bottom:1px solid var(--line);
}
[data-testid="stTabs"] [data-baseweb="tab"] {
  color:var(--muted); padding:.65rem .95rem;
}
[data-testid="stTabs"] [aria-selected="true"] {
  color:var(--green); border-bottom-color:var(--green);
}
.grade-card {
  background:var(--surface); color:var(--ink); border:1px solid var(--line);
  border-top:4px solid var(--green); border-radius:13px; width:9.5rem;
  padding:.8rem .7rem .85rem; text-align:center;
  box-shadow:0 4px 14px #19332b0d;
}
.grade-card .label { color:var(--muted); font-size:.76rem; font-weight:600; }
.grade-card .letter {
  color:var(--green); font-size:5rem; font-weight:800; line-height:1;
  margin:.25rem 0;
}
.grade-card .score { font-size:1.15rem; font-weight:700; }
.grade-card.none .letter { color:#97a39c; font-size:2rem; padding:1.45rem 0; }
.flag, .clear {
  display:inline-block; padding:.28rem .7rem; border-radius:999px;
  font-weight:650; font-size:.8rem;
}
.flag { background:#fce8e5; color:#a32e27; }
.clear { background:#e7f2eb; color:#236342; }
@media (max-width: 720px) {
  [data-testid="stMain"] .block-container { padding:1.75rem 1.25rem 3rem; }
  .page-heading h1 { font-size:1.8rem; }
}
</style>
""", unsafe_allow_html=True)


# ---------------------------------------------------------------- helpers

def go_to(page, hsisid=None):
    st.session_state.page = page
    if hsisid is not None:
        st.session_state.hsisid = int(hsisid)


def page_header(section, title, description):
    st.markdown(
        f'<div class="page-heading"><div class="eyebrow">{html.escape(section)}</div>'
        f'<h1>{html.escape(title)}</h1><p>{html.escape(description)}</p></div>',
        unsafe_allow_html=True,
    )


def grade_card(grade, score, when):
    if grade is None or pd.isna(score):
        return '<div class="grade-card none"><div class="label">Sanitation grade</div>' \
               '<div class="letter">None yet</div><div class="score">No inspections</div></div>'
    d = pd.to_datetime(when) if when is not None else None
    when_txt = f"{d:%b} {d.day}, {d.year}" if d is not None else ""
    return (f'<div class="grade-card"><div class="label">Sanitation grade</div>'
            f'<div class="letter">{html.escape(str(grade))}</div>'
            f'<div class="score">{score:g}</div>'
            f'<div class="label">{when_txt}</div></div>')


def flag_badge(is_flagged):
    if bool(is_flagged):
        return '<span class="flag">Flagged: latest score below 80</span>'
    return '<span class="clear">Not flagged</span>'


def split_title(title):
    """'Repeat offenders: restaurants cited…' -> ('Repeat offenders', 'restaurants cited…')."""
    for mark in ("?", ":"):
        head, sep, rest = title.partition(mark)
        if sep and len(head) < 90:
            return (head + ("?" if mark == "?" else "")).strip(), rest.strip()
    return title, ""


def show_query(queries, qid, chart=True):
    q = queries.get(qid)
    if q is None:
        st.info(f"{qid} isn't in sql/03_queries.sql, so this section is empty.")
        return
    head, rest = split_title(q.title)
    st.subheader(head)
    if rest:
        st.caption(rest[0].upper() + rest[1:])
    try:
        df = db.run_named_query(qid)
    except db.DatabaseError as err:
        st.error(str(err))
        return
    if df.empty:
        st.info("This query returned no rows.")
    else:
        fig = charts.CHARTS.get(qid) if chart else None
        made = fig(df) if fig else None
        if made is not None:
            st.altair_chart(made, use_container_width=True)
            with st.expander(f"Result table ({len(df)} rows)"):
                st.dataframe(df, hide_index=True, use_container_width=True)
        else:
            st.dataframe(df, hide_index=True, use_container_width=True)
    with st.expander(f"SQL ({qid} in 03_queries.sql)"):
        st.code(q.sql, language="sql")


def blank(value):
    return value is None or (isinstance(value, float) and pd.isna(value)) or str(value).strip() == ""


# ---------------------------------------------------------------- pages

def page_lookup():
    page_header("Restaurant discovery", "Look up a restaurant",
                "Search Wake County restaurants and see every inspection on record.")

    with st.form("search"):
        c1, c2, c3 = st.columns([3, 2, 2])
        name = c1.text_input("Name contains", value=st.session_state.get("q_name", ""),
                             placeholder="e.g. pizza")
        city = c2.text_input("City", value=st.session_state.get("q_city", ""),
                             placeholder="e.g. Raleigh")
        min_score = c3.number_input("Latest score at least", min_value=0.0, max_value=100.0,
                                    value=None, step=1.0, placeholder="Any")
        c4, c5, _ = st.columns([2, 2, 3])
        flagged = c4.checkbox("Flagged only")
        limit = c5.selectbox("Show up to", [25, 50, 100, 250, 500], index=2)
        submitted = st.form_submit_button("Search", type="primary")

    if submitted:
        st.session_state.q_name, st.session_state.q_city = name.strip(), city.strip()
        if not (name.strip() or city.strip() or min_score is not None or flagged):
            st.warning("Enter a name, a city, a minimum score or tick Flagged only.")
            st.session_state.pop("results", None)
        else:
            try:
                st.session_state.results = db.search_restaurants(
                    name.strip(), city.strip(), min_score, flagged, limit)
            except db.DatabaseError as err:
                st.error(str(err))

    results = st.session_state.get("results")
    if results is not None:
        if results.empty:
            st.info("No restaurants match. Try fewer letters of the name, or clear the city.")
        else:
            st.caption(f"{len(results)} restaurants. Select a row to open its report.")
            view = results[["name", "address1", "city", "grade", "latest_score",
                            "latest_inspection", "is_flagged", "hsisid"]].copy()
            view["is_flagged"] = view["is_flagged"].astype(bool)
            event = st.dataframe(
                view, hide_index=True, use_container_width=True,
                on_select="rerun", selection_mode="single-row", key="results_table",
                column_config={
                    "name": "Name", "address1": "Address", "city": "City", "grade": "Grade",
                    "latest_score": st.column_config.NumberColumn("Latest score", format="%.1f"),
                    "latest_inspection": st.column_config.DateColumn("Last inspected"),
                    "is_flagged": st.column_config.CheckboxColumn("Flagged"),
                    "hsisid": st.column_config.NumberColumn("HSISID", format="%d"),
                })
            if event.selection.rows:
                st.session_state.hsisid = int(view.iloc[event.selection.rows[0]]["hsisid"])

    if st.session_state.get("hsisid"):
        st.divider()
        restaurant_report(st.session_state.hsisid)


def restaurant_report(hsisid):
    try:
        profile, inspections, violations = db.restaurant_report(hsisid)
    except db.DatabaseError as err:
        st.error(str(err))
        return
    if profile.empty:
        st.warning(f"No restaurant has HSISID {hsisid}.")
        return
    p = profile.iloc[0]

    left, right = st.columns([1, 4])
    with left:
        st.markdown(grade_card(p["grade"], p["latest_score"], p["latest_inspection"]),
                    unsafe_allow_html=True)
    with right:
        st.header(p["name"])
        addr = ", ".join(str(x) for x in [p["address1"], p["address2"], p["city"],
                                          f'{p["state"]} {p["postal_code"]}'] if not blank(x))
        st.write(addr)
        meta = [m for m in [p["facility_type"], p["phone_number"],
                            f'Opened {pd.to_datetime(p["open_date"]).year}' if not blank(p["open_date"]) else None,
                            f'HSISID {p["hsisid"]}'] if not blank(m)]
        st.caption("  |  ".join(meta))
        st.markdown(flag_badge(p["is_flagged"]), unsafe_allow_html=True)
        m1, m2, m3 = st.columns(3)
        m1.metric("Inspections", int(p["inspection_count"] or 0))
        m2.metric("Average score", "—" if pd.isna(p["avg_score"]) else f'{p["avg_score"]:.2f}')
        m3.metric("Priority violations", int(p["priority_violations"] or 0))
        b1, b2, _ = st.columns([2, 2, 3])
        b1.button("Record an inspection here", on_click=go_to,
                  args=("Record an inspection", hsisid), key=f"rec_{hsisid}")
        b2.button("Edit details", on_click=go_to,
                  args=("Add or edit a restaurant", hsisid), key=f"edit_{hsisid}")

    if inspections.empty:
        st.info("This restaurant hasn't been inspected yet.")
        return

    st.subheader("Score history")
    st.caption("Dashed lines mark the A (90), B (80) and C (70) cut-offs.")
    fig = charts.score_history(inspections)
    if fig is not None:
        st.altair_chart(fig, use_container_width=True)

    tab_i, tab_v = st.tabs([f"Inspections ({len(inspections)})", f"Violations ({len(violations)})"])
    with tab_i:
        st.dataframe(inspections, hide_index=True, use_container_width=True, column_config={
            "inspection_date": st.column_config.DateColumn("Date"),
            "change_from_previous": st.column_config.NumberColumn("Change", format="%+.1f"),
        })
    with tab_v:
        if violations.empty:
            st.info("No violations on record.")
        else:
            pick = st.multiselect("Severity", SEVERITIES, default=SEVERITIES, key=f"sev_{hsisid}")
            shown = violations[violations["severity"].isin(pick)]
            st.dataframe(shown, hide_index=True, use_container_width=True, column_config={
                "violation_date": st.column_config.DateColumn("Date")})


def page_trends(queries):
    page_header("Data & insights", "County trends",
                "Explore inspection patterns across Wake County. Open the SQL expander "
                "beneath any result to see how it was calculated.")
    show_query(queries, "Q2")
    show_query(queries, "Q6")
    c1, c2 = st.columns(2)
    with c1:
        show_query(queries, "Q3")
    with c2:
        show_query(queries, "Q12")
    show_query(queries, "Q5")
    c3, c4 = st.columns(2)
    with c3:
        show_query(queries, "Q11")
    with c4:
        show_query(queries, "Q9")
    show_query(queries, "Q14")


def page_inspector(queries):
    page_header("Operations", "Inspector desk",
                "Review restaurants that need attention and track inspection outcomes.")
    tabs = st.tabs(["Flagged now", "Repeat offenders", "Score drops", "Most improved",
                    "Inspector consistency"])
    for tab, qid in zip(tabs, ["Q13", "Q4", "Q7", "Q10", "Q8"]):
        with tab:
            show_query(queries, qid)


def page_record():
    page_header("Operations", "Record an inspection",
                "Save an inspection and its violations together. If any violation is rejected, "
                "nothing is saved.")

    hsisid = st.number_input("Restaurant HSISID", min_value=0, step=1, format="%d",
                             value=st.session_state.get("hsisid", 0))
    profile = None
    if hsisid:
        try:
            profile = db.restaurant_report(int(hsisid))[0]
        except db.DatabaseError as err:
            st.error(str(err))
        if profile is not None and profile.empty:
            st.warning(f"No restaurant has HSISID {hsisid}. Look it up first, or add it.")
            profile = None
        elif profile is not None:
            p = profile.iloc[0]
            st.markdown(f"**{html.escape(str(p['name']))}**, {html.escape(str(p['address1']))}, "
                        f"{html.escape(str(p['city']))} &nbsp; {flag_badge(p['is_flagged'])}",
                        unsafe_allow_html=True)

    with st.form("inspection", clear_on_submit=False):
        c1, c2, c3 = st.columns(3)
        date = c1.date_input("Inspection date", value=dt.date.today(), max_value=dt.date.today())
        score = c2.number_input("Score", min_value=0.0, max_value=100.0, value=95.0, step=0.5)
        insp_type = c3.text_input("Type", value="Inspection")
        c4, c5 = st.columns([1, 2])
        inspector = c4.text_input("Inspector")
        description = c5.text_input("Notes (optional)")

        st.markdown("**Violations** (add a row for each; leave empty if none)")
        empty = pd.DataFrame({"question_no": pd.Series(dtype="Int64"),
                              "violation_code": pd.Series(dtype="str"),
                              "severity": pd.Series(dtype="str"),
                              "short_desc": pd.Series(dtype="str"),
                              "point_value": pd.Series(dtype="float"),
                              "comments": pd.Series(dtype="str")})
        edited = st.data_editor(empty, num_rows="dynamic", use_container_width=True,
                                hide_index=True, key="violations_editor", column_config={
            "question_no": st.column_config.NumberColumn("Question #", min_value=1, step=1),
            "violation_code": st.column_config.TextColumn("Code", help="e.g. 2-201.11"),
            "severity": st.column_config.SelectboxColumn("Severity", options=SEVERITIES),
            "short_desc": st.column_config.TextColumn("Short description", width="large"),
            "point_value": st.column_config.NumberColumn("Points", min_value=0.0,
                                                         max_value=9.5, step=0.5),
            "comments": st.column_config.TextColumn("Comments", width="large"),
        })
        save = st.form_submit_button("Save inspection", type="primary")

    if not save:
        return
    problems = []
    if profile is None:
        problems.append("Enter the HSISID of an existing restaurant.")
    if not inspector.strip():
        problems.append("Enter the inspector's name.")
    rows = []
    for i, r in edited.iterrows():
        if all(blank(r[c]) for c in edited.columns):
            continue
        missing = [label for col, label in [("question_no", "question #"), ("violation_code", "code"),
                                            ("severity", "severity"), ("short_desc", "description")]
                   if blank(r[col])]
        if missing:
            problems.append(f"Violation row {i + 1} is missing: {', '.join(missing)}.")
            continue
        row = {"question_no": int(r["question_no"]), "violation_code": str(r["violation_code"]).strip(),
               "severity": r["severity"], "short_desc": str(r["short_desc"]).strip()}
        if not blank(r["point_value"]):
            row["point_value"] = float(r["point_value"])
        if not blank(r["comments"]):
            row["comments"] = str(r["comments"]).strip()
        rows.append(row)
    if problems:
        for msg in problems:
            st.error(msg)
        return

    try:
        new_id = db.record_inspection(int(hsisid), date, score, insp_type.strip() or None,
                                      inspector.strip(), description.strip() or None,
                                      json.dumps(rows) if rows else None)
    except db.DatabaseError as err:
        st.error(f"Not saved. {err}")
        return

    after = db.restaurant_report(int(hsisid))[0].iloc[0]
    st.success(f"Saved inspection {new_id} with {len(rows)} violation(s).")
    c1, c2 = st.columns([1, 4])
    c1.markdown(grade_card(after["grade"], after["latest_score"], after["latest_inspection"]),
                unsafe_allow_html=True)
    with c2:
        st.markdown(flag_badge(after["is_flagged"]), unsafe_allow_html=True)
        st.write(f"Inspections on record: {int(after['inspection_count'])}. "
                 f"Average score: {after['avg_score']:.2f}.")
        if date < pd.to_datetime(after["latest_inspection"]).date():
            st.caption("This visit is older than the restaurant's latest inspection, "
                       "so it doesn't change the flag.")
        st.button("Open restaurant report", on_click=go_to,
                  args=("Look up a restaurant", hsisid))


def restaurant_fields(prefix, defaults):
    c1, c2 = st.columns(2)
    name = c1.text_input("Name", value=defaults.get("name", ""), key=f"{prefix}_name")
    facility = c2.text_input("Facility type", value=defaults.get("facility_type") or "",
                             key=f"{prefix}_type", placeholder="e.g. Restaurant")
    c3, c4 = st.columns(2)
    address1 = c3.text_input("Address", value=defaults.get("address1", ""), key=f"{prefix}_a1")
    address2 = c4.text_input("Address line 2 (optional)", value=defaults.get("address2") or "",
                             key=f"{prefix}_a2")
    c5, c6, c7 = st.columns(3)
    city = c5.text_input("City", value=defaults.get("city", ""), key=f"{prefix}_city")
    zip_code = c6.text_input("ZIP", value=defaults.get("postal_code", ""), max_chars=5,
                             key=f"{prefix}_zip")
    phone = c7.text_input("Phone (optional)", value=defaults.get("phone_number") or "",
                          key=f"{prefix}_phone")
    return dict(name=name, facility_type=facility, address1=address1, address2=address2,
                city=city, zip_code=zip_code, phone=phone)


def check_fields(f):
    problems = [f"{label} is required." for key, label in
                [("name", "Name"), ("address1", "Address"), ("city", "City")] if not f[key].strip()]
    if not (f["zip_code"].strip().isdigit() and len(f["zip_code"].strip()) == 5):
        problems.append("ZIP code must be exactly 5 digits.")
    return problems


def page_manage():
    page_header("Restaurant records", "Add or edit a restaurant",
                "Keep restaurant details current in the Wake County inspection directory.")
    add_tab, edit_tab = st.tabs(["Add a restaurant", "Edit a restaurant"])

    with add_tab:
        with st.form("add"):
            hsisid = st.number_input("HSISID", min_value=1, step=1, format="%d", value=None,
                                     placeholder="Wake County facility ID")
            fields = restaurant_fields("add", {})
            known = st.checkbox("I know the opening date")
            opened = st.date_input("Opening date", value=dt.date.today(), max_value=dt.date.today())
            go = st.form_submit_button("Add restaurant", type="primary")
        if go:
            problems = check_fields(fields) + ([] if hsisid else ["HSISID is required."])
            if problems:
                for msg in problems:
                    st.error(msg)
            else:
                try:
                    db.add_restaurant(int(hsisid), fields["name"], fields["address1"],
                                      fields["address2"] or None, fields["city"],
                                      fields["zip_code"], fields["phone"] or None,
                                      opened if known else None, fields["facility_type"] or None)
                    st.success(f"Added {fields['name'].strip()} (HSISID {int(hsisid)}).")
                    st.button("Open its report", on_click=go_to,
                              args=("Look up a restaurant", hsisid), key="open_added")
                except db.DatabaseError as err:
                    st.error(f"Not added. {err}")

    with edit_tab:
        target = st.number_input("HSISID to edit", min_value=0, step=1, format="%d",
                                 value=st.session_state.get("hsisid", 0), key="edit_id")
        if not target:
            st.info("Enter an HSISID, or open a restaurant's report and choose Edit details.")
            return
        try:
            profile = db.restaurant_report(int(target))[0]
        except db.DatabaseError as err:
            st.error(str(err))
            return
        if profile.empty:
            st.warning(f"No restaurant has HSISID {target}.")
            return
        current = profile.iloc[0].to_dict()
        with st.form(f"edit_{target}"):
            fields = restaurant_fields(f"edit_{target}", current)
            save = st.form_submit_button("Save changes", type="primary")
        if save:
            problems = check_fields(fields)
            if problems:
                for msg in problems:
                    st.error(msg)
                return
            try:
                db.update_restaurant(int(target), fields["name"], fields["address1"],
                                     fields["address2"] or None, fields["city"],
                                     fields["zip_code"], fields["phone"] or None,
                                     fields["facility_type"] or None)
                st.success("Saved. Each changed field is recorded in the restaurant's edit history.")
            except db.DatabaseError as err:
                st.error(f"Not saved. {err}")


# ---------------------------------------------------------------- layout

with st.sidebar:
    st.markdown(
        '<div class="brand"><div class="brand-mark">SP</div><div>'
        '<div class="brand-name">SafePlate</div>'
        '<div class="brand-caption">Wake County, NC</div></div></div>',
        unsafe_allow_html=True,
    )
    if "page" not in st.session_state:
        st.session_state.page = PAGES[0]
    st.markdown('<div class="nav-label">Workspace</div>', unsafe_allow_html=True)
    st.radio("Go to", PAGES, key="page", label_visibility="collapsed")
    st.divider()
    st.caption("Data: Wake County Open Data (CC BY 4.0). Grades follow NC rule "
               "15A NCAC 18A .2662: A 90+, B 80–89.5, C 70–79.5.")

try:
    _, QUERIES = db.load_queries()
except FileNotFoundError:
    QUERIES = {}
    st.sidebar.error("sql/03_queries.sql is missing, so the trend pages are empty.")

page = st.session_state.page
if page == PAGES[0]:
    page_lookup()
elif page == PAGES[1]:
    page_trends(QUERIES)
elif page == PAGES[2]:
    page_inspector(QUERIES)
elif page == PAGES[3]:
    page_record()
else:
    page_manage()

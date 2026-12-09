"""Altair charts for the results of the group's queries. No SQL here."""
import altair as alt
import pandas as pd

GRADE_COLORS = {"A": "#2E7D4F", "B": "#B8962E", "C": "#D2691E", "F": "#B3261E"}
SEVERITY_COLORS = {"Priority": "#B3261E", "Priority Foundation": "#D2691E", "Core": "#7A8A94"}
INK = "#1B2A35"


def _grade_scale():
    return alt.Scale(domain=list(GRADE_COLORS), range=list(GRADE_COLORS.values()))


def _has(df, *cols):
    return df is not None and not df.empty and all(c in df.columns for c in cols)


def grade_distribution(df):                                   # Q2
    if not _has(df, "grade", "restaurants"):
        return None
    return alt.Chart(df).mark_bar().encode(
        x=alt.X("grade:N", title="Grade on latest inspection", sort=list(GRADE_COLORS)),
        y=alt.Y("restaurants:Q", title="Restaurants"),
        color=alt.Color("grade:N", scale=_grade_scale(), legend=None),
        tooltip=["grade", "restaurants", "pct_of_restaurants"],
    ).properties(height=280)


def city_scores(df):                                          # Q3
    if not _has(df, "city", "avg_score"):
        return None
    return alt.Chart(df).mark_bar(color=INK).encode(
        x=alt.X("avg_score:Q", title="Average score", scale=alt.Scale(zero=False)),
        y=alt.Y("city:N", sort="-x", title=None),
        tooltip=["city", "restaurants", "inspections", "avg_score", "pct_below_A"],
    ).properties(height=max(220, 22 * len(df)))


def top_violations(df):                                       # Q5
    if not _has(df, "violation_code", "times_cited"):
        return None
    return alt.Chart(df).mark_bar().encode(
        x=alt.X("times_cited:Q", title="Times cited"),
        y=alt.Y("violation_code:N", sort="-x", title="Violation code"),
        color=alt.Color("pct_priority:Q", title="% Priority",
                        scale=alt.Scale(scheme="orangered")),
        tooltip=["violation_code", "example_description", "times_cited",
                 "pct_of_all_violations", "avg_points", "pct_priority"],
    ).properties(height=max(260, 24 * len(df)))


def yearly_trend(df):                                         # Q6
    if not _has(df, "yr", "avg_score", "pct_below_A"):
        return None
    base = alt.Chart(df).encode(x=alt.X("yr:O", title="Year"))
    score = base.mark_line(point=True, color=INK).encode(
        y=alt.Y("avg_score:Q", title="Average score", scale=alt.Scale(zero=False)),
        tooltip=["yr", "inspections", "avg_score", "pct_below_A",
                 "avg_violations_per_inspection", "avg_priority_per_inspection"])
    below = base.mark_bar(opacity=0.35, color=GRADE_COLORS["C"]).encode(
        y=alt.Y("pct_below_A:Q", title="% of inspections below an A"))
    return alt.layer(below, score).resolve_scale(y="independent").properties(height=300)


def inspector_consistency(df):                                # Q8
    if not _has(df, "inspector", "vs_county_avg"):
        return None
    return alt.Chart(df).mark_bar().encode(
        x=alt.X("vs_county_avg:Q", title="Points above / below the county average"),
        y=alt.Y("inspector:N", sort="x", title=None),
        color=alt.condition(alt.datum.vs_county_avg < 0,
                            alt.value(GRADE_COLORS["F"]), alt.value(GRADE_COLORS["A"])),
        tooltip=["inspector", "inspections", "avg_score", "vs_county_avg",
                 "score_std_dev", "avg_violations"],
    ).properties(height=max(220, 20 * len(df)))


def decade_scores(df):                                        # Q9
    if not _has(df, "opened_in", "avg_score"):
        return None
    return alt.Chart(df).mark_bar(color=INK).encode(
        x=alt.X("opened_in:N", title="Decade opened", sort=None),
        y=alt.Y("avg_score:Q", title="Average score", scale=alt.Scale(zero=False)),
        tooltip=["opened_in", "restaurants", "inspections", "avg_score",
                 "avg_violations", "avg_priority_violations"],
    ).properties(height=260)


def risky_zips(df):                                           # Q11
    if not _has(df, "zip", "priority_per_inspection"):
        return None
    return alt.Chart(df).mark_bar(color=GRADE_COLORS["F"]).encode(
        x=alt.X("priority_per_inspection:Q", title="Priority violations per inspection"),
        y=alt.Y("zip:N", sort="-x", title="ZIP"),
        tooltip=["risk_rank", "zip", "inspections", "priority_violations",
                 "priority_per_inspection", "avg_score"],
    ).properties(height=max(220, 22 * len(df)))


def severity_mix(df):                                         # Q12
    if not _has(df, "city", "pct_priority", "pct_priority_foundation", "pct_core"):
        return None
    long = df.melt(id_vars=["city", "violations"],
                   value_vars=["pct_priority", "pct_priority_foundation", "pct_core"],
                   var_name="severity", value_name="pct")
    long["severity"] = long["severity"].map({"pct_priority": "Priority",
                                             "pct_priority_foundation": "Priority Foundation",
                                             "pct_core": "Core"})
    return alt.Chart(long).mark_bar().encode(
        x=alt.X("pct:Q", stack="normalize", title="Share of the city's violations",
                axis=alt.Axis(format="%")),
        y=alt.Y("city:N", title=None, sort=list(df["city"])),
        color=alt.Color("severity:N", title="Severity",
                        scale=alt.Scale(domain=list(SEVERITY_COLORS),
                                        range=list(SEVERITY_COLORS.values()))),
        tooltip=["city", "severity", "pct", "violations"],
    ).properties(height=max(220, 22 * len(df)))


def score_history(inspections):
    """A restaurant's scores over time with the A / B / C cut-offs."""
    if not _has(inspections, "inspection_date", "score"):
        return None
    df = inspections.copy()
    df["inspection_date"] = pd.to_datetime(df["inspection_date"])
    rules = pd.DataFrame({"cut": [90, 80, 70], "label": ["A", "B", "C"]})
    line = alt.Chart(df).mark_line(point=True, color=INK).encode(
        x=alt.X("inspection_date:T", title=None),
        y=alt.Y("score:Q", title="Score", scale=alt.Scale(domain=[max(0, df["score"].min() - 5), 100])),
        tooltip=["inspection_date:T", "score", "grade", "inspection_type", "violation_count"])
    cuts = alt.Chart(rules).mark_rule(strokeDash=[4, 4], color="#9AA5AD").encode(y="cut:Q")
    return alt.layer(cuts, line).properties(height=260)


CHARTS = {
    "Q2": grade_distribution, "Q3": city_scores, "Q5": top_violations,
    "Q6": yearly_trend, "Q8": inspector_consistency, "Q9": decade_scores,
    "Q11": risky_zips, "Q12": severity_mix,
}

"""Run the business-question queries in MySQL and build the interactive dashboard (docs/index.html).

Run from the project folder:  python src/build_dashboard.py
Needs the online_retail database created by the scripts in sql/ (see README).

Steps: 1) read every "-- @name:" query from sql/04_business_questions.sql
       2) run it in MySQL and save the result to results/<name>.csv
       3) draw one chart per question with Plotly and write a single HTML page
"""
import os
import re
from pathlib import Path

import mysql.connector
import pandas as pd
import plotly.graph_objects as go

ROOT = Path(__file__).resolve().parent.parent
SQL_FILE = ROOT / "sql" / "04_business_questions.sql"
RESULTS = ROOT / "results"
OUT = ROOT / "docs" / "index.html"

# Colours (validated colour-blind-safe categorical order, plus a one-hue blue ramp for heatmaps)
BLUE, ORANGE, GREY = "#2a78d6", "#eb6834", "#a9a8a2"
BLUE_RAMP = ["#f4f8fe", "#cde2fb", "#9ec5f4", "#6da7ec", "#3987e5", "#256abf", "#184f95", "#0d366b"]
TEXT, TEXT_2, GRID = "#0b0b0b", "#52514e", "#e6e5e0"
MONTHS = ["Dec", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov"]


# ---------------------------------------------------------------- 1. read and run the SQL
def read_queries(path: Path) -> dict[str, str]:
    """Split the SQL file into {name: query} using the '-- @name:' markers."""
    parts = re.split(r"^-- @name:\s*(\w+)\s*$", path.read_text(), flags=re.MULTILINE)
    return {name: sql.strip().rstrip(";") for name, sql in zip(parts[1::2], parts[2::2])}


def run_queries() -> dict[str, pd.DataFrame]:
    conn = mysql.connector.connect(host=os.getenv("MYSQL_HOST", "127.0.0.1"), user=os.getenv("MYSQL_USER", "root"),
                                   password=os.getenv("MYSQL_PASSWORD", ""), database="online_retail")
    results = {}
    RESULTS.mkdir(exist_ok=True)
    for name, sql in read_queries(SQL_FILE).items():
        cur = conn.cursor()
        cur.execute(sql)
        df = pd.DataFrame(cur.fetchall(), columns=[c[0] for c in cur.description])
        cur.close()
        for col in df.columns:                      # MySQL returns DECIMAL values as Python Decimal objects
            try:
                df[col] = pd.to_numeric(df[col])
            except (ValueError, TypeError):
                pass                                # text columns such as country stay as text
        df.to_csv(RESULTS / f"{name}.csv", index=False)
        results[name] = df
        print(f"{name:<25} {len(df):>5} rows")
    conn.close()
    return results


# ---------------------------------------------------------------- 2. charts
def style(fig: go.Figure, height: int = 340, legend: bool = False) -> go.Figure:
    fig.update_layout(
        height=height, margin=dict(l=8, r=16, t=8, b=8), paper_bgcolor="rgba(0,0,0,0)", plot_bgcolor="rgba(0,0,0,0)",
        font=dict(family="Inter, system-ui, -apple-system, Segoe UI, sans-serif", size=12, color=TEXT_2),
        showlegend=legend, legend=dict(orientation="h", y=1.08, x=0, font=dict(color=TEXT)),
        hoverlabel=dict(bgcolor="white", bordercolor=GRID, font=dict(color=TEXT)),
        bargap=0.25,
    )
    fig.update_xaxes(showgrid=False, linecolor=GRID, ticks="", automargin=True)
    fig.update_yaxes(gridcolor=GRID, zeroline=False, linecolor=GRID, ticks="", automargin=True)
    return fig


def money(x: float) -> str:
    return f"£{x / 1e6:.2f}m" if abs(x) >= 1e6 else f"£{x / 1e3:.0f}k"


def chart_monthly(r):
    df = r["monthly_kpis"].copy()
    df["month"] = pd.to_datetime(df["month"])
    df["year"] = (df["month"] >= "2010-12-01").map({False: "Year 1 (Dec 2009 - Nov 2010)", True: "Year 2 (Dec 2010 - Nov 2011)"})
    df["label"] = df["month"].dt.strftime("%b")
    fig = go.Figure()
    for year, colour in [("Year 1 (Dec 2009 - Nov 2010)", ORANGE), ("Year 2 (Dec 2010 - Nov 2011)", BLUE)]:
        d = df[df["year"] == year]
        fig.add_trace(go.Scatter(x=d["label"], y=d["revenue"], name=year, mode="lines+markers",
                                 line=dict(color=colour, width=2), marker=dict(size=8, line=dict(color="white", width=2)),
                                 customdata=d["month"].dt.strftime("%B %Y"),
                                 hovertemplate="%{customdata}: £%{y:,.0f}<extra></extra>"))
    fig.update_xaxes(categoryorder="array", categoryarray=MONTHS)
    fig.update_yaxes(tickprefix="£", tickformat="~s", rangemode="tozero")
    fig.update_layout(hovermode="x unified")
    return style(fig, legend=True)


def chart_top_products(r):
    df = r["top_products"].iloc[::-1]
    fig = go.Figure(go.Bar(x=df["revenue"], y=df["description"].str.title(), orientation="h", marker_color=BLUE,
                           marker=dict(cornerradius=4), customdata=df["pct_of_revenue"],
                           hovertemplate="%{y}<br>£%{x:,.0f} (%{customdata:.1f}% of revenue)<extra></extra>"))
    fig.update_xaxes(tickprefix="£", tickformat="~s", showgrid=True, gridcolor=GRID)
    fig.update_yaxes(showgrid=False)
    return style(fig, height=380)


def chart_pareto(r):
    df = r["product_pareto"]
    fig = go.Figure(go.Scatter(x=df["pct_of_products"], y=df["pct_of_revenue"], mode="lines", line=dict(color=BLUE, width=2),
                               hovertemplate="Top %{x:.1f}% of products → %{y:.1f}% of revenue<extra></extra>"))
    cut = df[df["pct_of_revenue"] >= 80].iloc[0]
    fig.add_shape(type="line", x0=0, x1=cut["pct_of_products"], y0=80, y1=80, line=dict(color=GREY, dash="dot", width=1))
    fig.add_shape(type="line", x0=cut["pct_of_products"], x1=cut["pct_of_products"], y0=0, y1=80,
                  line=dict(color=GREY, dash="dot", width=1))
    fig.add_annotation(x=cut["pct_of_products"], y=80, text=f"{cut['pct_of_products']:.0f}% of products = 80% of revenue",
                       showarrow=False, xanchor="left", yanchor="top", xshift=6, yshift=-4, font=dict(color=TEXT))
    fig.update_xaxes(ticksuffix="%", range=[0, 100], title="Share of products (best-selling first)")
    fig.update_yaxes(ticksuffix="%", range=[0, 101], title="Share of revenue")
    return style(fig)


def chart_countries(r):
    df = r["revenue_by_country"]
    df = df[df["country"] != "United Kingdom"].head(10).iloc[::-1]
    fig = go.Figure(go.Bar(x=df["revenue"], y=df["country"], orientation="h", marker=dict(color=BLUE, cornerradius=4),
                           customdata=df[["customers", "pct_of_revenue"]],
                           hovertemplate="%{y}<br>£%{x:,.0f} · %{customdata[0]} customers · "
                                         "%{customdata[1]:.1f}% of revenue<extra></extra>"))
    fig.update_xaxes(tickprefix="£", tickformat="~s", showgrid=True, gridcolor=GRID)
    fig.update_yaxes(showgrid=False)
    return style(fig, height=360)


def chart_rfm(r):
    df = r["rfm_segments"]
    fig = go.Figure()
    fig.add_trace(go.Bar(x=df["segment"], y=df["pct_of_customers"], name="% of customers", marker=dict(color=ORANGE, cornerradius=4),
                         hovertemplate="%{x}: %{y:.1f}% of customers<extra></extra>"))
    fig.add_trace(go.Bar(x=df["segment"], y=df["pct_of_revenue"], name="% of revenue", marker=dict(color=BLUE, cornerradius=4),
                         hovertemplate="%{x}: %{y:.1f}% of revenue<extra></extra>"))
    fig.update_yaxes(ticksuffix="%")
    fig.update_layout(barmode="group", bargroupgap=0.08)
    return style(fig, legend=True)


def chart_concentration(r):
    df = r["customer_concentration"]
    labels = [f"Top 10%" if d == 1 else f"{(d - 1) * 10}-{d * 10}%" for d in df["decile"]]
    fig = go.Figure(go.Bar(x=labels, y=df["pct_of_revenue"], marker=dict(color=[BLUE] + [GREY] * 9, cornerradius=4),
                           customdata=df[["customers", "revenue"]],
                           hovertemplate="%{x} of customers (%{customdata[0]:,})<br>%{y:.1f}% of revenue "
                                         "(£%{customdata[1]:,.0f})<extra></extra>"))
    fig.update_yaxes(ticksuffix="%")
    fig.update_xaxes(title="Customers ranked by spend")
    return style(fig)


def chart_cohorts(r):
    df = r["cohort_retention"]
    df = df[df["month_number"] >= 1]
    pivot = df.pivot(index="cohort_month", columns="month_number", values="retention_pct")
    pivot.index = pd.to_datetime(pivot.index).strftime("%b %Y")
    fig = go.Figure(go.Heatmap(z=pivot.values, x=[f"+{m}" for m in pivot.columns], y=pivot.index, colorscale=BLUE_RAMP,
                               zmin=0, zmax=50, xgap=2, ygap=2, colorbar=dict(ticksuffix="%", thickness=10, outlinewidth=0),
                               hovertemplate="Customers who first bought in %{y}<br>%{z:.1f}% ordered again in month %{x}<extra></extra>"))
    fig.update_yaxes(autorange="reversed", showgrid=False)
    fig.update_xaxes(title="Months after first order", showgrid=False)
    return style(fig, height=400)


def chart_new_vs_returning(r):
    df = r["new_vs_returning"].copy()
    df["month"] = pd.to_datetime(df["month"]).dt.strftime("%b %Y")
    fig = go.Figure()
    for col, name, colour in [("returning_customer_revenue", "Returning customers", BLUE),
                              ("new_customer_revenue", "New customers", ORANGE),
                              ("unknown_customer_revenue", "Unknown (no customer ID)", GREY)]:
        fig.add_trace(go.Bar(x=df["month"], y=df[col], name=name, marker=dict(color=colour, line=dict(color="white", width=1)),
                             hovertemplate=f"{name}: £%{{y:,.0f}}<extra></extra>"))
    fig.update_layout(barmode="stack", hovermode="x unified")
    fig.update_yaxes(tickprefix="£", tickformat="~s")
    return style(fig, legend=True)


def chart_cancellations(r):
    df = r["cancellations"].copy()
    df["month"] = pd.to_datetime(df["month"]).dt.strftime("%b %Y")
    fig = go.Figure(go.Scatter(x=df["month"], y=df["cancellation_rate_pct"], mode="lines+markers",
                               line=dict(color=BLUE, width=2), marker=dict(size=8, line=dict(color="white", width=2)),
                               customdata=df["cancelled_value"],
                               hovertemplate="%{x}: %{y:.1f}% of sales value cancelled (£%{customdata:,.0f})<extra></extra>"))
    fig.update_yaxes(ticksuffix="%", rangemode="tozero")
    return style(fig)


def chart_weekday_hour(r):
    df = r["orders_by_weekday_hour"]
    pivot = df.pivot_table(index=["weekday_number", "weekday"], columns="hour_of_day", values="orders", fill_value=0)
    pivot.index = pivot.index.get_level_values("weekday")
    fig = go.Figure(go.Heatmap(z=pivot.values, x=[f"{h}:00" for h in pivot.columns], y=pivot.index, colorscale=BLUE_RAMP,
                               xgap=2, ygap=2, colorbar=dict(thickness=10, outlinewidth=0),
                               hovertemplate="%{y} %{x}: %{z:,} orders<extra></extra>"))
    fig.update_yaxes(autorange="reversed", showgrid=False)
    fig.update_xaxes(showgrid=False)
    return style(fig, height=300)


def chart_basket(r):
    df = r["products_bought_together"].head(10).iloc[::-1]
    labels = df["product_a"].str.title() + "<br>+ " + df["product_b"].str.title()
    fig = go.Figure(go.Bar(x=df["orders_together"], y=labels, orientation="h", marker=dict(color=BLUE, cornerradius=4),
                           customdata=df[["pct_of_all_orders", "pct_of_a_orders_with_b", "lift"]],
                           hovertemplate="%{y}<br>%{x:,} orders together (%{customdata[0]:.1f}% of all orders)<br>"
                                         "%{customdata[1]:.0f}% of orders with the first product also had the second"
                                         "<br>Lift %{customdata[2]:.1f}<extra></extra>"))
    fig.update_xaxes(title="Orders containing both products", showgrid=True, gridcolor=GRID)
    fig.update_yaxes(showgrid=False, tickfont=dict(size=11))
    return style(fig, height=520)


def chart_benford(r):
    df = r["benford_first_digit"]
    fig = go.Figure()
    fig.add_trace(go.Bar(x=df["first_digit"], y=df["actual_pct"], name="Order totals", marker=dict(color=BLUE, cornerradius=4),
                         customdata=df["orders"],
                         hovertemplate="Digit %{x}: %{y:.1f}% of order totals (%{customdata:,} orders)<extra></extra>"))
    fig.add_trace(go.Scatter(x=df["first_digit"], y=df["benford_pct"], name="Expected by Benford's law", mode="lines+markers",
                             line=dict(color=ORANGE, width=2), marker=dict(size=8, line=dict(color="white", width=2)),
                             hovertemplate="Digit %{x}: %{y:.1f}% expected<extra></extra>"))
    fig.update_xaxes(title="First digit of the order total", tickmode="linear", dtick=1)
    fig.update_yaxes(ticksuffix="%")
    return style(fig, legend=True)


def chart_bands(r):
    df = r["order_total_bands"]
    colours = [ORANGE if 300 <= b < 320 else BLUE for b in df["band_start"]]   # highlight the unusual bands
    fig = go.Figure(go.Bar(x=df["band_start"] + 5, y=df["orders"], marker=dict(color=colours, cornerradius=4),
                           customdata=df["band_start"],
                           hovertemplate="Orders from £%{customdata:.0f} to £%{customdata:.0f}+10: %{y:,}<extra></extra>"))
    fig.update_xaxes(title="Order total (£10 bands)", tickprefix="£", dtick=50)
    return style(fig)


def table_unusual(r):
    df = r["unusual_order_lines"].head(10)
    rows = "".join(
        f"<tr><td>{row.order_date}</td><td>{row.description.title()}</td><td class='num'>{row.quantity:,}</td>"
        f"<td class='num'>{row.usual_quantity:,.0f}</td><td class='num'>{row.z_score:.0f}</td>"
        f"<td class='num'>£{row.line_revenue:,.0f}</td><td>{row.cancelled_later}</td></tr>"
        for row in df.itertuples())
    return ("<div class='tbl-wrap'><table class='tbl'><thead><tr><th>Date</th><th>Product</th><th class='num'>Quantity</th>"
            "<th class='num'>Usual</th><th class='num'>z-score</th><th class='num'>Value</th><th>Cancelled later</th>"
            f"</tr></thead><tbody>{rows}</tbody></table></div>")


# ---------------------------------------------------------------- 3. page
def build_page(r: dict[str, pd.DataFrame]) -> str:
    yoy = r["year_over_year"].set_index("period")
    y1, y2 = yoy.loc["Year 1"], yoy.loc["Year 2"]
    countries = r["revenue_by_country"]
    uk_share = float(countries.loc[countries["country"] == "United Kingdom", "pct_of_revenue"].iloc[0])
    top10 = r["customer_concentration"].iloc[0]
    pareto = r["product_pareto"]
    pareto_cut = pareto[pareto["pct_of_revenue"] >= 80].iloc[0]["pct_of_products"]
    rfm = r["rfm_segments"].set_index("segment")
    champ = rfm.loc["Champions"] if "Champions" in rfm.index else None
    at_risk = rfm.loc["At risk"] if "At risk" in rfm.index else None
    cohorts = r["cohort_retention"]
    month1 = cohorts[cohorts["month_number"] == 1]["retention_pct"].median()
    canc_df = r["cancellations"]
    canc = canc_df["cancellation_rate_pct"].median()
    canc_peak = canc_df.loc[canc_df["cancellation_rate_pct"].idxmax()]
    monthly = r["monthly_kpis"]
    peak = monthly.loc[monthly["revenue"].idxmax()]
    top_pair = r["products_bought_together"].iloc[0]
    benford = r["benford_first_digit"]
    mad = benford["mean_absolute_deviation"].iloc[0]
    odd_digit = benford.loc[(benford["actual_pct"] - benford["benford_pct"]).idxmax()]   # most over-represented digit
    bands = r["order_total_bands"].set_index("band_start")["orders"]
    band_ratio = bands.loc[[300, 310]].mean() / bands.loc[[280, 290]].mean()
    flagged_lines = int(r["unusual_order_lines"]["total_flagged_lines"].iloc[0])

    def growth(v):
        sign = "+" if v >= 0 else ""
        return f'<span class="delta {"up" if v >= 0 else "down"}">{sign}{v:.1f}% vs Year 1</span>'

    kpis = [
        ("Revenue, Year 2", money(y2["revenue"]), growth(y2["revenue_growth_pct"])),
        ("Orders, Year 2", f"{int(y2['orders']):,}", growth(y2["orders_growth_pct"])),
        ("Customers, Year 2", f"{int(y2['customers']):,}", growth(y2["customers_growth_pct"])),
        ("Average order value", f"£{y2['avg_order_value']:,.0f}", growth(y2["aov_growth_pct"])),
    ]
    kpi_html = "".join(f'<div class="kpi"><div class="kpi-label">{a}</div><div class="kpi-value">{b}</div>{c}</div>'
                       for a, b, c in kpis)

    cards = [
        ("Q2", "How does revenue move through the year?",
         f"Strong seasonality: revenue builds from September and peaks in "
         f"{pd.to_datetime(peak['month']):%B %Y} ({money(peak['revenue'])}), ahead of Christmas.",
         chart_monthly(r), "wide"),
        ("Q3", "Which products bring in the most revenue?",
         "The top 10 products, all completed orders over the two years.", chart_top_products(r), ""),
        ("Q4", "How concentrated is product revenue?",
         f"Only {pareto_cut:.0f}% of the product range generates 80% of revenue.", chart_pareto(r), ""),
        ("Q5", "Which markets outside the UK matter most?",
         f"The UK makes up {uk_share:.0f}% of revenue; these are the 10 largest other markets.", chart_countries(r), ""),
        ("Q7", "How dependent is the business on its biggest customers?",
         f"The top 10% of customers generate {top10['pct_of_revenue']:.0f}% of the revenue from known customers.",
         chart_concentration(r), ""),
        ("Q6", "Which customer segments should marketing focus on? (RFM)",
         (f"Champions are {champ['pct_of_customers']:.0f}% of customers but bring {champ['pct_of_revenue']:.0f}% of revenue. "
          if champ is not None else "")
         + (f"'At risk' customers ({at_risk['pct_of_customers']:.0f}% of customers, {money(at_risk['revenue'])}) are the "
            f"first target for a win-back campaign." if at_risk is not None else ""),
         chart_rfm(r), "wide"),
        ("Q8", "Do new customers come back?",
         f"Typically only about {month1:.0f}% of a month's new customers order again the following month. "
         f"(The Dec 2009 row includes customers who had already bought before the data starts.)",
         chart_cohorts(r), "wide"),
        ("Q9", "Is revenue coming from new or returning customers?",
         "Monthly revenue split by whether the customer had ordered before.", chart_new_vs_returning(r), "wide"),
        ("Q10", "How much sales value is cancelled?",
         f"In a typical month {canc:.1f}% of sales value is cancelled. The spike in "
         f"{pd.to_datetime(canc_peak['month']):%B %Y} ({canc_peak['cancellation_rate_pct']:.1f}%) is mostly one order "
         f"for 74,215 storage jars that was cancelled the same day.", chart_cancellations(r), ""),
        ("Q11", "When do customers place orders?",
         "Orders by weekday and hour (UK time). The shop takes almost no orders on Saturdays.", chart_weekday_hour(r), ""),
        ("Q12", "Which products are bought together?",
         f"{top_pair['product_a'].title()} and {top_pair['product_b'].title()} appear together in "
         f"{top_pair['orders_together']:,} orders: {top_pair['pct_of_a_orders_with_b']:.0f}% of orders with the first also "
         f"include the second. Most top pairs are the same item in different designs, so 'mix and match' bundles are a "
         f"natural offer.", chart_basket(r), "wide"),
        ("Q13 · Audit check", "Do order totals follow Benford's law?",
         f"Not closely: the mean absolute deviation is {mad:.3f} (above 0.015 counts as not conforming). Totals starting "
         f"with {int(odd_digit['first_digit'])} make up {odd_digit['actual_pct']:.0f}% of orders against "
         f"{odd_digit['benford_pct']:.0f}% expected.", chart_benford(r), ""),
        ("Q13b · Audit follow-up", "Where do the extra 3s come from?",
         f"Orders of £300 to £320 are about {band_ratio:.1f} times as common as orders just below £300. Something seems "
         f"to happen at £300 (for example a discount or delivery threshold), and an auditor would ask the business "
         f"to explain it.", chart_bands(r), ""),
        ("Q14 · Audit check", "Which order lines are unusually large?",
         f"{flagged_lines:,} order lines are more than 10 standard deviations above their product's usual quantity. "
         f"The check finds the 74,215-jar order on its own. One customer's large orders appear twice: cancelled in "
         f"January, then placed again in April. The 10 largest by value:", table_unusual(r), "wide"),
    ]
    card_html = []
    for i, (q, title, insight, fig, size) in enumerate(cards):
        if isinstance(fig, str):                    # a ready-made HTML table instead of a chart
            div = fig
        else:
            div = fig.to_html(full_html=False, include_plotlyjs="cdn" if i == 0 else False,
                              config={"displayModeBar": False, "responsive": True})
        card_html.append(f'<section class="card {size}"><div class="q">{q}</div><h2>{title}</h2>'
                         f'<p class="insight">{insight}</p>{div}</section>')

    return TEMPLATE.format(kpis=kpi_html, cards="\n".join(card_html),
                           y1_revenue=money(y1["revenue"]), y2_revenue=money(y2["revenue"]))


TEMPLATE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Online Retail Dashboard</title>
<meta name="description" content="SQL business analysis of the UCI Online Retail II dataset. Personal portfolio project.">
<style>
  :root {{ color-scheme: light; --bg:#f6f6f4; --surface:#fcfcfb; --text:#0b0b0b; --text-2:#52514e; --muted:#7a7974;
          --line:#e6e5e0; --up:#006300; --down:#b3261e; --accent:#2a78d6; }}
  * {{ box-sizing: border-box; }}
  body {{ margin:0; background:var(--bg); color:var(--text); font:15px/1.5 Inter, system-ui, -apple-system, "Segoe UI", sans-serif; }}
  header, main, footer {{ max-width:1200px; margin:0 auto; padding:0 16px; }}
  header {{ padding-top:32px; }}
  .tag {{ display:inline-block; font-size:12px; color:var(--text-2); border:1px solid var(--line); border-radius:999px;
          padding:2px 10px; background:var(--surface); }}
  h1 {{ font-size:28px; line-height:1.2; margin:12px 0 6px; }}
  .sub {{ color:var(--text-2); margin:0 0 20px; max-width:820px; }}
  .kpis {{ display:grid; grid-template-columns:repeat(4, 1fr); gap:12px; margin-bottom:12px; }}
  .kpi, .card {{ background:var(--surface); border:1px solid var(--line); border-radius:12px; }}
  .kpi {{ padding:14px 16px; }}
  .kpi-label {{ font-size:13px; color:var(--text-2); }}
  .kpi-value {{ font-size:28px; font-weight:650; letter-spacing:-0.01em; }}
  .delta {{ font-size:13px; font-weight:600; }}
  .delta.up {{ color:var(--up); }} .delta.down {{ color:var(--down); }}
  .grid {{ display:grid; grid-template-columns:repeat(2, minmax(0, 1fr)); gap:12px; }}
  .card {{ padding:16px 16px 8px; min-width:0; }}
  .card.wide {{ grid-column:1 / -1; }}
  .q {{ font-size:12px; font-weight:700; color:var(--accent); }}
  h2 {{ font-size:17px; margin:2px 0 4px; }}
  .insight {{ color:var(--text-2); margin:0 0 8px; font-size:14px; }}
  .tbl-wrap {{ overflow-x:auto; margin-bottom:8px; }}
  .tbl {{ width:100%; border-collapse:collapse; font-size:13px; }}
  .tbl th, .tbl td {{ padding:6px 8px; border-bottom:1px solid var(--line); text-align:left; white-space:nowrap; }}
  .tbl th {{ color:var(--text-2); font-weight:600; }}
  .tbl .num {{ text-align:right; font-variant-numeric:tabular-nums; }}
  footer {{ color:var(--muted); font-size:13px; padding-top:20px; padding-bottom:40px; }}
  footer a {{ color:var(--text-2); }}
  @media (max-width: 860px) {{
    .kpis {{ grid-template-columns:repeat(2, 1fr); }}
    .grid {{ grid-template-columns:1fr; }}
    .kpi-value {{ font-size:22px; }}
    h1 {{ font-size:23px; }}
  }}
</style>
</head>
<body>
<header>
  <span class="tag">Personal portfolio project · not client or paid work</span>
  <h1>Online Retail: SQL Business Analysis</h1>
  <p class="sub">A UK online gift retailer, December 2009 to November 2011 (public UCI Online Retail II dataset,
  about 1 million invoice lines). Data cleaned and modelled in MySQL; every number below comes from a SQL query
  in the <a href="https://github.com/RakibShoumik/sql-business-dashboard">GitHub repository</a>.
  Year 1 = Dec 2009 to Nov 2010 ({y1_revenue}); Year 2 = Dec 2010 to Nov 2011 ({y2_revenue}).</p>
</header>
<main>
  <div class="kpis">{kpis}</div>
  <div class="grid">
{cards}
  </div>
</main>
<footer>
  Data: Chen, D. (2012). Online Retail II [Dataset]. UCI Machine Learning Repository, licence CC BY 4.0.
  Revenue = completed orders in pounds sterling, excluding postage, fees and adjustments.
  Built by Syed Rakibul Hasan as a personal portfolio project.
  <a href="https://github.com/RakibShoumik/sql-business-dashboard">Source code and SQL</a>
</footer>
</body>
</html>
"""


if __name__ == "__main__":
    results = run_queries()
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_text(build_page(results), encoding="utf-8")
    print(f"Dashboard written to {OUT.relative_to(ROOT)}")

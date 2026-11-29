# Online Retail: SQL Business Analysis and Dashboard

[![sql-pipeline](https://github.com/RakibShoumik/sql-business-dashboard/actions/workflows/sql-pipeline.yml/badge.svg)](https://github.com/RakibShoumik/sql-business-dashboard/actions/workflows/sql-pipeline.yml)

> **Personal portfolio project** by Syed Rakibul Hasan, started November 2026.
> It is not client work or paid work. It uses only a free, public dataset.
> Code written with help from an AI coding assistant (Claude); every query is commented and explained below.

**[Open the interactive dashboard →](https://rakibshoumik.github.io/sql-business-dashboard/)**

About a million raw sales records from a UK online gift retailer are loaded into **MySQL**, cleaned with SQL,
reshaped into a **normalised database**, checked with **10 automated data-quality tests**, and used to answer
**14 business and audit questions** with SQL (CTEs, window functions, self-joins, views). The answers feed an
interactive dashboard.

![Dashboard overview](images/dashboard_overview.png)

---

## 1. Problem

The retailer's management wants to know:

- Is the business growing, and how seasonal is it?
- Which products, markets and customers drive revenue?
- Which customers should marketing target, and do new customers come back?
- How much sales value is lost to cancellations?

## 2. Data

| | |
|---|---|
| **Dataset** | [Online Retail II](https://archive.ics.uci.edu/dataset/502/online+retail+ii), UCI Machine Learning Repository |
| **Size** | 1,067,371 invoice lines, 1 December 2009 to 9 December 2011 |
| **Business** | UK-based online retailer of gifts; many customers are wholesalers |
| **Licence** | Creative Commons Attribution 4.0 (CC BY 4.0) |
| **Citation** | Chen, D. (2012). *Online Retail II* [Dataset]. UCI Machine Learning Repository. |

Each row is one product line on an invoice: invoice number, stock code, description, quantity, date and time,
unit price (£), customer ID and country.

## 3. Database design

The raw file repeats the same customer, country and product name on every line. It is split into four tables,
so that each fact is stored only once:

```mermaid
erDiagram
    customers ||--o{ orders : places
    orders ||--|{ order_lines : contains
    products ||--o{ order_lines : "appears in"
    customers {
        INT customer_id PK
        VARCHAR country
        DATE first_order_date
    }
    orders {
        VARCHAR invoice_no PK
        INT customer_id FK "NULL = unknown customer"
        DATETIME order_datetime
        VARCHAR country
        BOOLEAN is_cancellation
    }
    order_lines {
        INT line_id PK
        VARCHAR invoice_no FK
        VARCHAR stock_code FK
        INT quantity
        DECIMAL unit_price
        DECIMAL line_revenue "generated: quantity x unit_price"
        BOOLEAN is_reversed
    }
    products {
        VARCHAR stock_code PK
        VARCHAR description
    }
```

- **Staging first:** the CSV is loaded as-is into `stg_transactions` (no constraints), so every row arrives and
  problems can be inspected with SQL before cleaning.
- **Keys and constraints:** primary keys, foreign keys, a `CHECK (unit_price > 0)` and indexes on the columns used
  for joins and date filters.
- **Revenue is calculated, never typed:** `line_revenue` is a generated column.
- **One view for analysis:** `v_sales` holds the agreed definition of a sale, so every question uses the same rules.

## 4. Data cleaning (all in SQL)

| Issue found in the raw data | Lines | Rule applied |
|---|---|---|
| No customer ID | 243,007 | Kept for revenue (customer = NULL), left out of customer analysis |
| Exact duplicate lines | 34,335 | Removed (`SELECT DISTINCT`) |
| Cancellations (invoice starts with `C`) | 19,494 | Kept and flagged, so cancellation rates can be measured |
| Zero or negative price | 6,207 | Removed |
| Not a product (postage, bank charges, Amazon fees, manual adjustments) | 6,093 | Removed (stock code must start with 5 digits) |
| Orders cancelled in full (e.g. 74,215 storage jars ordered and cancelled on the same day) | 11,980 | Sale and cancellation paired one-to-one and flagged `is_reversed`, so they don't count as sales |

**Result:** 1,021,128 clean lines → 46,921 orders, 5,875 customers, 4,722 products.
A reconciliation query checks that every clean line and every pound of revenue arrived in the final tables
(£18,926,266.18 in both).

### Automated data-quality tests

[`sql/05_data_quality_tests.sql`](sql/05_data_quality_tests.sql) runs 10 checks and prints PASS or FAIL for each:
every clean line loaded, revenue reconciles to the penny, no empty orders, no unknown customers, every product named,
no zero or negative sales, cancellation flags consistent, reversed lines in pairs, first-order dates correct, and the
sales view inside the agreed period. All 10 pass on the full dataset.

**GitHub Actions** ([workflow](.github/workflows/sql-pipeline.yml)) starts a fresh MySQL server on every change, rebuilds
the database from a 25,000-line [sample](data/sample/), runs the tests and every business query, and fails the build if
anything breaks.

## 5. Business questions and answers

All figures cover two full years: **Year 1** = Dec 2009 – Nov 2010, **Year 2** = Dec 2010 – Nov 2011.
Revenue = completed orders, products only. SQL: [`sql/04_business_questions.sql`](sql/04_business_questions.sql).

| # | Question | Answer | SQL used |
|---|---|---|---|
| Q1 | Is the business growing? | Revenue grew **2.2%** to **£9.42m**, but orders fell **3.8%**: growth came from a **6.2% higher average order value** (£499), not more orders | CTE, `LAG()` |
| Q2 | How seasonal is it? | Strongly. Revenue climbs from September to a peak of **£1.44m in November 2011**, ahead of Christmas | `DATE_FORMAT`, grouping |
| Q3 | Which products sell most? | **Regency Cakestand 3 Tier** (£317k) leads; the top 10 products together are only about 8% of revenue | `SUM() OVER ()` for shares |
| Q4 | How concentrated is product revenue? | **22% of products make 80% of revenue** (Pareto) | Running total with `ROWS UNBOUNDED PRECEDING` |
| Q5 | Where are the customers? | The UK is **85%** of revenue. Ireland is next (3.2%) from just **3 customers**, then the Netherlands (2.9%, 22 customers) | Grouping, window share |
| Q6 | Who should marketing target? | **Champions** (26% of customers) bring **71% of revenue**. **At-risk** customers (12%, £1.35m, last order about a year ago) are the obvious win-back target | RFM scoring with `NTILE(5)`, `CASE` |
| Q7 | How dependent is the business on big customers? | The **top 10% of customers** generate **63%** of revenue from known customers | `NTILE(10)` |
| Q8 | Do new customers come back? | Only about **19%** order again the next month. Customers who first buy in September–November often return **12 months later**: seasonal gift buyers | Cohorts with `TIMESTAMPDIFF`, `FIRST_VALUE()` |
| Q9 | Is revenue from new or returning customers? | Mostly returning customers (about 90% of known-customer revenue in Year 2). New-customer revenue in Sep–Nov 2011 was **£267k against £473k** a year earlier, so growth relies on existing customers (the 2010 figure is somewhat high, because customers who bought before December 2009 look new) | CTE + conditional `SUM(CASE ...)` |
| Q10 | How much is cancelled? | In a typical month **2.3%** of sales value. January 2011 (13.7%) is mostly one mistaken order | Conditional aggregation |
| Q11 | When are orders placed? | Weekdays and Sundays, peaking **12:00–13:00**; almost no orders on Saturdays (30 in two years) | `DAYOFWEEK`, `HOUR` |
| Q12 | Which products are bought together? | **Jumbo Bag Pink Polkadot + Jumbo Bag Red Retrospot** are in 1,405 orders; 63% of orders with the pink bag also have the red one (lift 6.2). Most top pairs are the same item in different designs, so mix-and-match bundles are a natural offer | Self-join on orders, `ROW_NUMBER()`, support and lift |
| Q13 | *Audit check:* do order totals follow Benford's law? | **No** (mean absolute deviation 0.019; above 0.015 counts as not conforming). Totals starting with 3 are **20%** of orders against 12.5% expected, because orders of **£300–£320 are about twice as common** as orders just below £300: something happens at £300 that the business should explain | String functions, `LOG10`, `AVG() OVER ()` |
| Q14 | *Audit check:* which order lines are unusually large? | **1,497 lines** are more than 10 standard deviations above their product's usual quantity. The check finds the 74,215-jar order on its own, and shows one customer's large orders placed twice (cancelled in January, re-ordered in April) | `AVG()` and `STDDEV_SAMP()` over `PARTITION BY`, z-scores |

![Products](images/dashboard_products.png)

![Customer segments and cohorts](images/dashboard_customers.png)

![Audit checks: Benford test and unusual order lines](images/dashboard_audit.png)

### Recommendations

1. **Protect the top customers.** 10% of customers bring 63% of revenue; a key-account programme is cheaper than
   replacing them.
2. **Run a win-back campaign for "At risk" customers** (698 customers who used to buy often but have been quiet for about a year).
3. **Start the Christmas push in September**, when both revenue and new-customer sign-ups begin to rise.
4. **Rebuild customer acquisition and second-order conversion.** New-customer revenue fell year on year, and only about 1 in 5 new customers orders again the next month;
   a follow-up offer after the first order is the clearest growth lever.
5. **Collect customer IDs.** About a fifth of sales lines have no customer ID, which limits customer analysis.
6. **Sell matching sets.** Customers often buy the same item in several designs; offer mix-and-match bundles.
7. **Ask what happens at £300.** The cluster of orders just above £300 should be explained (for example a discount or
   delivery threshold), and the 1,497 unusually large order lines should be reviewed before year-end figures are signed off.

## 6. Dashboard

**Live:** https://rakibshoumik.github.io/sql-business-dashboard/

The dashboard is a single web page built from the SQL results with Plotly (Python) and hosted free with GitHub Pages.
It has KPI cards with year-on-year change, 13 interactive charts (hover for exact values) and an audit table.
Every chart's numbers come from a named query in `sql/04_business_questions.sql`; the query results are also saved as CSV
files in [`results/`](results/).

## 7. How to run it

Needs MySQL 8 or later and Python 3.10 or later.

```bash
# 1. Get the code
git clone https://github.com/RakibShoumik/sql-business-dashboard.git
cd sql-business-dashboard
pip install -r requirements.txt

# 2. Download the dataset and convert it to CSV (about 45 MB download, a few minutes)
python src/prepare_data.py

# 3. Build the database (MySQL must be running; allow local file loading once)
mysql -u root -e "SET GLOBAL local_infile = 1;"
mysql -u root < sql/01_create_schema.sql
mysql -u root --local-infile=1 online_retail < sql/02_load_staging.sql
mysql -u root --table online_retail < sql/03_transform.sql

# 4. Run the data-quality tests (every row should say PASS)
mysql -u root --table online_retail < sql/05_data_quality_tests.sql

# 5. See the answers in the terminal ...
mysql -u root --table online_retail < sql/04_business_questions.sql

# ... or build the dashboard (writes docs/index.html and results/*.csv)
python src/build_dashboard.py
```

On a Mac, MySQL can be installed with `brew install mysql` and started with `mysql.server start`.
If your MySQL user has a password, set `MYSQL_PASSWORD` before running `build_dashboard.py`.

## 8. Project structure

```
sql-business-dashboard/
├── sql/
│   ├── 01_create_schema.sql       # database, staging table, normalised tables, keys, constraints
│   ├── 02_load_staging.sql        # LOAD DATA from CSV
│   ├── 03_transform.sql           # profiling, cleaning rules, inserts, reversal flags, v_sales view, reconciliation
│   ├── 04_business_questions.sql  # the 14 business and audit questions
│   └── 05_data_quality_tests.sql  # 10 PASS/FAIL checks
├── src/
│   ├── prepare_data.py            # download + Excel-to-CSV (no cleaning here)
│   └── build_dashboard.py         # runs the queries, saves results, builds the dashboard
├── docs/index.html                # the dashboard (served by GitHub Pages)
├── results/                       # query results as CSV
├── images/                        # screenshots for this README
├── data/raw/                      # dataset goes here (not stored in git)
├── data/sample/                   # 25,000-line sample used by the automated tests
├── .github/workflows/             # GitHub Actions: rebuild the database and run the tests on every change
├── requirements.txt
└── README.md
```

## 9. What I learned

- Load raw data into a staging table first; it makes data-quality problems visible and the cleaning repeatable.
- Write business definitions once (the `v_sales` view) so every question uses the same rules.
- A single bad record can mislead a whole analysis: one cancelled bulk order would have put a storage jar in the top 10.
- Window functions (`LAG`, `NTILE`, `FIRST_VALUE`, running totals) answer most business questions without leaving SQL.
- Always reconcile: totals before and after the transformation must match, and turn those checks into tests that run automatically.
- Audit techniques such as Benford's law and z-score outlier checks fit naturally in SQL, and they point to questions to ask, not to conclusions.

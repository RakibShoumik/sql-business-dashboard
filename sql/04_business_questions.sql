-- =====================================================================
-- 04  Business questions
-- Run all:  mysql -u root --table online_retail < sql/04_business_questions.sql
-- Each query starts with "-- @name:"; src/build_dashboard.py runs them by name and
-- turns the results into the dashboard, so the SQL here is the single source of truth.
--
-- Most queries read from the view v_sales (created in 03_transform.sql):
--   * completed orders only (cancellations and fully reversed orders left out)
--   * 1 December 2009 to 30 November 2011 (two full years)
--   * revenue in pounds sterling, products only (no postage, fees or adjustments)
--   * "Year 1" = Dec 2009 - Nov 2010, "Year 2" = Dec 2010 - Nov 2011
-- =====================================================================
USE online_retail;

-- @name: year_over_year
-- Q1. Is the business growing? Compare the two full years.
WITH yearly AS (
    SELECT IF(order_datetime < '2010-12-01', 'Year 1', 'Year 2')     AS period,
           ROUND(SUM(line_revenue), 0)                                AS revenue,
           COUNT(DISTINCT invoice_no)                                 AS orders,
           COUNT(DISTINCT customer_id)                                AS customers,
           ROUND(SUM(line_revenue) / COUNT(DISTINCT invoice_no), 2)   AS avg_order_value
    FROM v_sales
    GROUP BY period
)
SELECT period, revenue, orders, customers, avg_order_value,
       ROUND(100 * (revenue / LAG(revenue) OVER (ORDER BY period) - 1), 1)                 AS revenue_growth_pct,
       ROUND(100 * (orders / LAG(orders) OVER (ORDER BY period) - 1), 1)                   AS orders_growth_pct,
       ROUND(100 * (customers / LAG(customers) OVER (ORDER BY period) - 1), 1)             AS customers_growth_pct,
       ROUND(100 * (avg_order_value / LAG(avg_order_value) OVER (ORDER BY period) - 1), 1) AS aov_growth_pct
FROM yearly
ORDER BY period;

-- @name: monthly_kpis
-- Q2. How do revenue, orders and average order value move month by month? Is there seasonality?
SELECT DATE_FORMAT(order_datetime, '%Y-%m-01')                    AS month,
       ROUND(SUM(line_revenue), 0)                                 AS revenue,
       COUNT(DISTINCT invoice_no)                                  AS orders,
       COUNT(DISTINCT customer_id)                                 AS active_customers,
       ROUND(SUM(line_revenue) / COUNT(DISTINCT invoice_no), 2)    AS avg_order_value
FROM v_sales
GROUP BY month
ORDER BY month;

-- @name: top_products
-- Q3. Which 10 products bring in the most revenue, and how much of the total do they make up?
SELECT p.stock_code,
       p.description,
       SUM(s.quantity)                                                      AS units_sold,
       ROUND(SUM(s.line_revenue), 0)                                        AS revenue,
       ROUND(100 * SUM(s.line_revenue) / SUM(SUM(s.line_revenue)) OVER (), 2) AS pct_of_revenue
FROM v_sales s
JOIN products p ON p.stock_code = s.stock_code
GROUP BY p.stock_code, p.description
ORDER BY revenue DESC
LIMIT 10;

-- @name: product_pareto
-- Q4. How concentrated is revenue? What share of products makes 80% of revenue?
WITH product_revenue AS (
    SELECT stock_code, SUM(line_revenue) AS revenue
    FROM v_sales
    GROUP BY stock_code
),
ranked AS (
    SELECT stock_code,
           ROW_NUMBER() OVER (ORDER BY revenue DESC)                          AS product_rank,
           COUNT(*)     OVER ()                                               AS product_count,
           SUM(revenue) OVER (ORDER BY revenue DESC ROWS UNBOUNDED PRECEDING)
             / SUM(revenue) OVER ()                                           AS cumulative_share
    FROM product_revenue
)
SELECT product_rank,
       ROUND(100 * product_rank / product_count, 2) AS pct_of_products,
       ROUND(100 * cumulative_share, 2)             AS pct_of_revenue
FROM ranked
ORDER BY product_rank;

-- @name: revenue_by_country
-- Q5. Where do sales come from? Revenue and customers by country (top 12).
SELECT country,
       ROUND(SUM(line_revenue), 0)                                      AS revenue,
       COUNT(DISTINCT customer_id)                                      AS customers,
       ROUND(100 * SUM(line_revenue) / SUM(SUM(line_revenue)) OVER (), 1) AS pct_of_revenue
FROM v_sales
GROUP BY country
ORDER BY revenue DESC
LIMIT 12;

-- @name: rfm_segments
-- Q6. Which customers should marketing focus on? RFM segmentation
--     (Recency = days since last order, Frequency = number of orders, Monetary = total spend),
--     each scored 1-5 with NTILE, then grouped into segments.
WITH customer_stats AS (
    SELECT customer_id,
           DATEDIFF('2011-12-01', MAX(order_datetime)) AS recency_days,
           COUNT(DISTINCT invoice_no)                  AS frequency,
           SUM(line_revenue)                           AS monetary
    FROM v_sales
    WHERE customer_id IS NOT NULL
    GROUP BY customer_id
),
scored AS (
    SELECT *,
           NTILE(5) OVER (ORDER BY recency_days DESC) AS r_score,   -- 5 = bought most recently
           NTILE(5) OVER (ORDER BY frequency)         AS f_score,   -- 5 = buys most often
           NTILE(5) OVER (ORDER BY monetary)          AS m_score    -- 5 = spends the most
    FROM customer_stats
),
segmented AS (
    SELECT *,
           CASE
               WHEN r_score >= 4 AND f_score >= 4 THEN 'Champions'
               WHEN r_score >= 3 AND f_score >= 3 THEN 'Loyal'
               WHEN r_score >= 4 AND f_score <= 2 THEN 'New or promising'
               WHEN r_score <= 2 AND f_score >= 3 THEN 'At risk'
               WHEN r_score <= 2 AND f_score <= 2 THEN 'Lost or inactive'
               ELSE 'Needs attention'
           END AS segment
    FROM scored
)
SELECT segment,
       COUNT(*)                                                   AS customers,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)           AS pct_of_customers,
       ROUND(SUM(monetary), 0)                                    AS revenue,
       ROUND(100 * SUM(monetary) / SUM(SUM(monetary)) OVER (), 1) AS pct_of_revenue,
       ROUND(AVG(recency_days))                                   AS avg_days_since_last_order,
       ROUND(AVG(frequency), 1)                                   AS avg_orders
FROM segmented
GROUP BY segment
ORDER BY revenue DESC;

-- @name: customer_concentration
-- Q7. How dependent is the business on its biggest customers? Revenue by customer decile.
WITH customer_revenue AS (
    SELECT customer_id, SUM(line_revenue) AS revenue
    FROM v_sales
    WHERE customer_id IS NOT NULL
    GROUP BY customer_id
),
deciles AS (
    SELECT revenue, NTILE(10) OVER (ORDER BY revenue DESC) AS decile   -- decile 1 = top 10% of customers
    FROM customer_revenue
)
SELECT decile,
       COUNT(*)                                                 AS customers,
       ROUND(SUM(revenue), 0)                                   AS revenue,
       ROUND(100 * SUM(revenue) / SUM(SUM(revenue)) OVER (), 1) AS pct_of_revenue
FROM deciles
GROUP BY decile
ORDER BY decile;

-- @name: cohort_retention
-- Q8. Do new customers come back? Share of each monthly cohort that orders again 1-12 months later.
--     A customer's cohort is the month of their first completed order.
--     (The December 2009 cohort also contains customers who had bought before the data starts.)
WITH activity AS (
    SELECT DISTINCT customer_id, DATE_FORMAT(order_datetime, '%Y-%m-01') AS activity_month
    FROM v_sales
    WHERE customer_id IS NOT NULL
),
cohorts AS (
    SELECT customer_id, MIN(activity_month) AS cohort_month
    FROM activity
    GROUP BY customer_id
),
cohort_activity AS (
    SELECT c.cohort_month,
           TIMESTAMPDIFF(MONTH, c.cohort_month, a.activity_month) AS month_number,
           a.customer_id
    FROM cohorts c
    JOIN activity a ON a.customer_id = c.customer_id
)
SELECT cohort_month,
       month_number,
       COUNT(DISTINCT customer_id) AS active_customers,
       ROUND(100 * COUNT(DISTINCT customer_id)
             / FIRST_VALUE(COUNT(DISTINCT customer_id)) OVER (PARTITION BY cohort_month ORDER BY month_number), 1)
                                   AS retention_pct
FROM cohort_activity
WHERE cohort_month <= '2010-11-01'
  AND month_number <= 12
GROUP BY cohort_month, month_number
ORDER BY cohort_month, month_number;

-- @name: new_vs_returning
-- Q9. Is revenue coming from new customers or from existing ones?
WITH first_orders AS (
    SELECT customer_id, DATE_FORMAT(MIN(order_datetime), '%Y-%m-01') AS first_month
    FROM v_sales
    WHERE customer_id IS NOT NULL
    GROUP BY customer_id
)
SELECT DATE_FORMAT(s.order_datetime, '%Y-%m-01') AS month,
       ROUND(SUM(CASE WHEN f.first_month =  DATE_FORMAT(s.order_datetime, '%Y-%m-01')
                      THEN s.line_revenue ELSE 0 END), 0) AS new_customer_revenue,
       ROUND(SUM(CASE WHEN f.first_month <  DATE_FORMAT(s.order_datetime, '%Y-%m-01')
                      THEN s.line_revenue ELSE 0 END), 0) AS returning_customer_revenue,
       ROUND(SUM(CASE WHEN s.customer_id IS NULL
                      THEN s.line_revenue ELSE 0 END), 0) AS unknown_customer_revenue
FROM v_sales s
LEFT JOIN first_orders f ON f.customer_id = s.customer_id
WHERE s.order_datetime >= '2010-01-01'      -- in December 2009 every customer looks "new"
GROUP BY month
ORDER BY month;

-- @name: cancellations
-- Q10. How much sales value is cancelled each month? (uses the full tables, not v_sales,
--      because here the cancellations themselves are the subject)
SELECT DATE_FORMAT(o.order_datetime, '%Y-%m-01') AS month,
       ROUND(SUM(IF(o.is_cancellation, -l.line_revenue, 0)), 0) AS cancelled_value,
       ROUND(SUM(IF(o.is_cancellation, 0, l.line_revenue)), 0)  AS sales_value,
       ROUND(100 * SUM(IF(o.is_cancellation, -l.line_revenue, 0))
                 / SUM(IF(o.is_cancellation, 0, l.line_revenue)), 1) AS cancellation_rate_pct
FROM orders o
JOIN order_lines l ON l.invoice_no = o.invoice_no
WHERE o.order_datetime < '2011-12-01'
GROUP BY month
ORDER BY month;

-- @name: orders_by_weekday_hour
-- Q11. When do customers place orders? (for staffing and email timing)
SELECT DAYOFWEEK(order_datetime)    AS weekday_number,     -- 1 = Sunday ... 7 = Saturday
       DAYNAME(order_datetime)      AS weekday,
       HOUR(order_datetime)         AS hour_of_day,
       COUNT(DISTINCT invoice_no)   AS orders,
       ROUND(SUM(line_revenue), 0)  AS revenue
FROM v_sales
GROUP BY weekday_number, weekday, hour_of_day
ORDER BY weekday_number, hour_of_day;

-- @name: products_bought_together
-- Q12. Which products are bought together? (market basket analysis, for bundles and cross-selling)
--      Only the 200 products found in the most orders are paired, to keep the self-join fast.
--      pct_of_a_orders_with_b = of the orders with product A, the share that also had product B.
--      lift = how many times more often the two appear together than if they were bought independently
--             (1 = no link; above 1 = bought together more than chance).
WITH order_products AS (
    SELECT DISTINCT invoice_no, stock_code
    FROM v_sales
),
product_orders AS (
    SELECT stock_code,
           COUNT(*)                                             AS orders_with_product,
           ROW_NUMBER() OVER (ORDER BY COUNT(*) DESC, stock_code) AS popularity_rank
    FROM order_products
    GROUP BY stock_code
),
popular_lines AS (
    SELECT op.invoice_no, op.stock_code
    FROM order_products op
    JOIN product_orders po ON po.stock_code = op.stock_code
    WHERE po.popularity_rank <= 200
),
pairs AS (
    SELECT a.stock_code AS product_a, b.stock_code AS product_b, COUNT(*) AS orders_together
    FROM popular_lines a
    JOIN popular_lines b ON b.invoice_no = a.invoice_no
                        AND b.stock_code > a.stock_code      -- each pair once, never a product with itself
    GROUP BY a.stock_code, b.stock_code
)
SELECT na.description                                                       AS product_a,
       nb.description                                                       AS product_b,
       pr.orders_together,
       ROUND(100 * pr.orders_together / t.orders, 2)                        AS pct_of_all_orders,
       ROUND(100 * pr.orders_together / pa.orders_with_product, 1)          AS pct_of_a_orders_with_b,
       ROUND(100 * pr.orders_together / pb.orders_with_product, 1)          AS pct_of_b_orders_with_a,
       ROUND(pr.orders_together * t.orders
             / (pa.orders_with_product * pb.orders_with_product), 1)        AS lift
FROM pairs pr
JOIN product_orders pa ON pa.stock_code = pr.product_a
JOIN product_orders pb ON pb.stock_code = pr.product_b
JOIN products na       ON na.stock_code = pr.product_a
JOIN products nb       ON nb.stock_code = pr.product_b
CROSS JOIN (SELECT COUNT(DISTINCT invoice_no) AS orders FROM v_sales) t
ORDER BY pr.orders_together DESC
LIMIT 15;

-- @name: benford_first_digit
-- Q13. Audit check: do order totals follow Benford's law?
--      In many natural sets of amounts, about 30% start with the digit 1 and only about 5% with 9
--      (expected share of digit d = LOG10(1 + 1/d)). Auditors compare real amounts with this pattern;
--      a digit that appears far more often than expected is a reason to ask questions, not proof of fraud.
--      mean_absolute_deviation (MAD) summarises the gap: below 0.006 close, 0.006-0.012 acceptable,
--      0.012-0.015 marginal, above 0.015 not conforming (Nigrini's thresholds for first digits).
WITH order_totals AS (
    SELECT invoice_no, SUM(line_revenue) AS total
    FROM v_sales
    GROUP BY invoice_no
    HAVING total > 0
),
digits AS (   -- first significant digit: remove the decimal point and any leading zeros, take the first character
    SELECT CAST(LEFT(TRIM(LEADING '0' FROM REPLACE(CAST(total AS CHAR), '.', '')), 1) AS UNSIGNED) AS first_digit
    FROM order_totals
),
shares AS (
    SELECT first_digit,
           COUNT(*)                            AS orders,
           COUNT(*) / SUM(COUNT(*)) OVER ()    AS actual_share,
           LOG10(1 + 1 / first_digit)          AS benford_share
    FROM digits
    GROUP BY first_digit
)
SELECT first_digit,
       orders,
       ROUND(100 * actual_share, 2)                                AS actual_pct,
       ROUND(100 * benford_share, 2)                               AS benford_pct,
       ROUND(AVG(ABS(actual_share - benford_share)) OVER (), 4)    AS mean_absolute_deviation
FROM shares
ORDER BY first_digit;

-- @name: order_total_bands
-- Q13b. Follow-up to Q13: how many orders fall in each £10 band between £200 and £500?
--       Shows where the extra orders starting with 3 come from.
WITH order_totals AS (
    SELECT invoice_no, SUM(line_revenue) AS total
    FROM v_sales
    GROUP BY invoice_no
)
SELECT FLOOR(total / 10) * 10 AS band_start,
       COUNT(*)               AS orders
FROM order_totals
WHERE total >= 200 AND total < 500
GROUP BY band_start
ORDER BY band_start;

-- @name: unusual_order_lines
-- Q14. Audit check: which order lines are far larger than normal for that product?
--      For each product, the average and standard deviation of the quantity per line are calculated with
--      window functions. A line is flagged when its quantity is more than 10 standard deviations above
--      the product's average (z-score > 10). Products with fewer than 30 lines are skipped.
--      Fully reversed lines (is_reversed) are included on purpose: the check should be able to find
--      the 74,215-jar order that was cancelled the same day.
--      Note: a huge line also raises its own product's average and spread, so this test is cautious.
WITH line_stats AS (
    SELECT o.invoice_no, o.order_datetime, o.customer_id, l.stock_code, l.quantity, l.line_revenue, l.is_reversed,
           AVG(l.quantity)         OVER (PARTITION BY l.stock_code) AS avg_quantity,
           STDDEV_SAMP(l.quantity) OVER (PARTITION BY l.stock_code) AS sd_quantity,
           COUNT(*)                OVER (PARTITION BY l.stock_code) AS product_lines
    FROM orders o
    JOIN order_lines l ON l.invoice_no = o.invoice_no
    WHERE o.is_cancellation = FALSE
      AND o.order_datetime < '2011-12-01'
),
flagged AS (
    SELECT *, (quantity - avg_quantity) / sd_quantity AS z_score
    FROM line_stats
    WHERE product_lines >= 30
      AND sd_quantity > 0
      AND (quantity - avg_quantity) / sd_quantity > 10
)
SELECT f.invoice_no,
       DATE(f.order_datetime)          AS order_date,
       f.customer_id,
       p.description,
       f.quantity,
       ROUND(f.avg_quantity, 1)        AS usual_quantity,
       ROUND(f.z_score, 1)             AS z_score,
       f.line_revenue,
       IF(f.is_reversed, 'Yes', 'No')  AS cancelled_later,
       COUNT(*) OVER ()                AS total_flagged_lines   -- counted before LIMIT, so it covers every flagged line
FROM flagged f
JOIN products p ON p.stock_code = f.stock_code
ORDER BY f.line_revenue DESC
LIMIT 15;

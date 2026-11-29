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

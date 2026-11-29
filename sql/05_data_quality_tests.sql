-- =====================================================================
-- 05  Data-quality tests
-- Run:  mysql -u root --table online_retail < sql/05_data_quality_tests.sql
-- Each row is one test with PASS or FAIL. Run after 03_transform.sql.
-- GitHub Actions runs these tests on a small sample every time the code changes
-- (see .github/workflows/sql-pipeline.yml); any FAIL stops the build.
-- The tests compare tables with each other instead of using fixed numbers,
-- so they work on the full dataset and on the sample.
-- =====================================================================
USE online_retail;

-- 1. Completeness: every clean line from the view arrived in order_lines
SELECT 'Every clean line was loaded' AS test,
       IF(clean_lines = loaded_lines, 'PASS', 'FAIL') AS result,
       CONCAT(FORMAT(clean_lines, 0), ' clean lines, ', FORMAT(loaded_lines, 0), ' loaded') AS details
FROM (SELECT (SELECT COUNT(*) FROM v_clean_lines) AS clean_lines,
             (SELECT COUNT(*) FROM order_lines)   AS loaded_lines) t

UNION ALL
-- 2. Accuracy: revenue in the final tables equals revenue in the clean view, to the penny
SELECT 'Revenue reconciles to the penny',
       IF(view_revenue = table_revenue, 'PASS', 'FAIL'),
       CONCAT('£', FORMAT(view_revenue, 2), ' in the view, £', FORMAT(table_revenue, 2), ' in the tables')
FROM (SELECT (SELECT ROUND(SUM(quantity * price), 2) FROM v_clean_lines) AS view_revenue,
             (SELECT SUM(line_revenue) FROM order_lines)                 AS table_revenue) t

UNION ALL
-- 3. Every order has at least one line
SELECT 'No empty orders',
       IF(COUNT(*) = 0, 'PASS', 'FAIL'),
       CONCAT(COUNT(*), ' orders without lines')
FROM orders o
WHERE NOT EXISTS (SELECT 1 FROM order_lines l WHERE l.invoice_no = o.invoice_no)

UNION ALL
-- 4. Every customer on an order exists in the customers table
SELECT 'No unknown customer IDs on orders',
       IF(COUNT(*) = 0, 'PASS', 'FAIL'),
       CONCAT(COUNT(*), ' orders point to a missing customer')
FROM orders o
LEFT JOIN customers c ON c.customer_id = o.customer_id
WHERE o.customer_id IS NOT NULL AND c.customer_id IS NULL

UNION ALL
-- 5. Every product on a line has a name
SELECT 'Every product has a description',
       IF(COUNT(*) = 0, 'PASS', 'FAIL'),
       CONCAT(COUNT(*), ' products without a description')
FROM products
WHERE description IS NULL OR TRIM(description) = ''

UNION ALL
-- 6. Sales never have zero or negative revenue
SELECT 'All sales lines have positive revenue',
       IF(COUNT(*) = 0, 'PASS', 'FAIL'),
       CONCAT(COUNT(*), ' sales lines with revenue <= 0')
FROM v_sales
WHERE line_revenue <= 0

UNION ALL
-- 7. Cancellation flag matches the invoice number ('C' prefix)
SELECT 'Cancellation flag matches the invoice number',
       IF(COUNT(*) = 0, 'PASS', 'FAIL'),
       CONCAT(COUNT(*), ' orders with a wrong flag')
FROM orders
WHERE is_cancellation <> (invoice_no LIKE 'C%')

UNION ALL
-- 8. Reversed lines come in pairs: one sale line for each cancellation line
SELECT 'Reversed lines come in pairs',
       IF(SUM(NOT o.is_cancellation) = SUM(o.is_cancellation), 'PASS', 'FAIL'),
       CONCAT(SUM(NOT o.is_cancellation), ' reversed sale lines, ', SUM(o.is_cancellation), ' reversed cancellation lines')
FROM order_lines l
JOIN orders o ON o.invoice_no = l.invoice_no
WHERE l.is_reversed

UNION ALL
-- 9. A customer's first order date is never after one of their completed orders
SELECT 'First order dates are correct',
       IF(COUNT(*) = 0, 'PASS', 'FAIL'),
       CONCAT(COUNT(*), ' completed orders dated before the customer''s first order')
FROM orders o
JOIN customers c ON c.customer_id = o.customer_id
WHERE o.is_cancellation = FALSE AND DATE(o.order_datetime) < c.first_order_date

UNION ALL
-- 10. The sales view only covers the agreed period
SELECT 'Sales view covers the agreed period only',
       IF(COALESCE(MIN(order_datetime) >= '2009-12-01' AND MAX(order_datetime) < '2011-12-01', TRUE), 'PASS', 'FAIL'),
       CONCAT('From ', COALESCE(DATE(MIN(order_datetime)), '-'), ' to ', COALESCE(DATE(MAX(order_datetime)), '-'))
FROM v_sales;

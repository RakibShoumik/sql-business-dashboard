-- =====================================================================
-- 03  Clean the staging data and fill the normalised tables
-- Run:  mysql -u root online_retail < sql/03_transform.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 3.1  Data-quality profile of the raw data (run before cleaning)
-- ---------------------------------------------------------------------
SELECT
    COUNT(*)                                                    AS total_lines,
    SUM(customer_id IS NULL)                                    AS lines_without_customer,
    SUM(invoice LIKE 'C%')                                      AS cancellation_lines,
    SUM(price <= 0)                                             AS lines_zero_or_negative_price,
    SUM(stock_code NOT REGEXP '^[0-9]{5}')                      AS non_product_lines,
    COUNT(*) - (SELECT COUNT(*) FROM (SELECT DISTINCT * FROM stg_transactions) d) AS exact_duplicate_lines
FROM stg_transactions;

-- Which non-product codes exist? (postage, bank charges, manual adjustments, fees ...)
SELECT stock_code, MIN(description) AS example_description, COUNT(*) AS line_count
FROM stg_transactions
WHERE stock_code NOT REGEXP '^[0-9]{5}'
GROUP BY stock_code
ORDER BY line_count DESC
LIMIT 15;

-- ---------------------------------------------------------------------
-- 3.2  Cleaning rules, written once as a view
--   - keep only real products: stock codes that start with five digits
--     (drops postage, carriage, bank charges, Amazon fees, manual adjustments and test codes)
--   - keep only lines with a positive price
--   - drop exact duplicate lines (same invoice, product, quantity, time, price, customer, country)
--   - keep cancellations (invoice starts with 'C'); they are flagged, not deleted, so that
--     cancellation rates can be measured
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_clean_lines AS
SELECT DISTINCT invoice, stock_code, description, quantity, invoice_date, price, customer_id, country
FROM stg_transactions
WHERE stock_code REGEXP '^[0-9]{5}'
  AND price > 0
  AND quantity <> 0;

-- Remove old data so this script can be run again safely
SET FOREIGN_KEY_CHECKS = 0;
TRUNCATE TABLE order_lines;
TRUNCATE TABLE orders;
TRUNCATE TABLE products;
TRUNCATE TABLE customers;
SET FOREIGN_KEY_CHECKS = 1;

-- ---------------------------------------------------------------------
-- 3.3  products: one row per stock code, with its most frequently used description
-- ---------------------------------------------------------------------
INSERT INTO products (stock_code, description)
SELECT stock_code, description
FROM (
    SELECT stock_code,
           description,
           ROW_NUMBER() OVER (PARTITION BY stock_code ORDER BY COUNT(*) DESC, description) AS rn
    FROM v_clean_lines
    WHERE description IS NOT NULL
    GROUP BY stock_code, description
) ranked
WHERE rn = 1;

-- Products that never had a description get a placeholder, so no line is lost
INSERT INTO products (stock_code, description)
SELECT DISTINCT l.stock_code, 'Unknown product'
FROM v_clean_lines l
LEFT JOIN products p ON p.stock_code = l.stock_code
WHERE p.stock_code IS NULL;

-- ---------------------------------------------------------------------
-- 3.4  customers: home country = the country of most of their orders;
--      first_order_date = first completed (not cancelled) order
-- ---------------------------------------------------------------------
INSERT INTO customers (customer_id, country, first_order_date)
SELECT c.customer_id,
       c.country,
       f.first_order_date
FROM (
    SELECT customer_id,
           country,
           ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY COUNT(DISTINCT invoice) DESC, country) AS rn
    FROM v_clean_lines
    WHERE customer_id IS NOT NULL
    GROUP BY customer_id, country
) c
LEFT JOIN (
    SELECT customer_id, DATE(MIN(invoice_date)) AS first_order_date
    FROM v_clean_lines
    WHERE customer_id IS NOT NULL AND invoice NOT LIKE 'C%'
    GROUP BY customer_id
) f ON f.customer_id = c.customer_id
WHERE c.rn = 1;

-- ---------------------------------------------------------------------
-- 3.5  orders: one row per invoice
-- ---------------------------------------------------------------------
INSERT INTO orders (invoice_no, customer_id, order_datetime, country, is_cancellation)
SELECT invoice,
       MIN(customer_id),
       MIN(invoice_date),
       MIN(country),
       invoice LIKE 'C%'
FROM v_clean_lines
GROUP BY invoice;

-- ---------------------------------------------------------------------
-- 3.6  order_lines: one row per product line
-- ---------------------------------------------------------------------
INSERT INTO order_lines (invoice_no, stock_code, quantity, unit_price)
SELECT invoice, stock_code, quantity, price
FROM v_clean_lines;

-- ---------------------------------------------------------------------
-- 3.7  Flag full reversals
--   Some orders were cancelled in full soon after they were placed (for example a single order for
--   74,215 storage jars on 18 January 2011, cancelled the same day). Counting the original order as
--   a sale would make that product look like a best-seller. Rule: a cancellation line that has
--   the same customer, product and price as an earlier sale line, with exactly the opposite quantity,
--   is paired one-to-one with that sale line, and both lines are flagged is_reversed = TRUE.
--   They stay in the table (so cancellations can still be analysed) but are left out of sales.
-- ---------------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS reversed_pairs;
CREATE TEMPORARY TABLE reversed_pairs AS
SELECT s.line_id AS sale_line_id, c.line_id AS cancel_line_id
FROM (
    SELECT l.line_id, o.customer_id, l.stock_code, l.quantity, l.unit_price, o.order_datetime,
           ROW_NUMBER() OVER (PARTITION BY o.customer_id, l.stock_code, l.quantity, l.unit_price
                              ORDER BY o.order_datetime, l.line_id) AS pair_no
    FROM order_lines l
    JOIN orders o ON o.invoice_no = l.invoice_no
    WHERE o.is_cancellation = FALSE AND o.customer_id IS NOT NULL
) s
JOIN (
    SELECT l.line_id, o.customer_id, l.stock_code, -l.quantity AS quantity, l.unit_price, o.order_datetime,
           ROW_NUMBER() OVER (PARTITION BY o.customer_id, l.stock_code, l.quantity, l.unit_price
                              ORDER BY o.order_datetime, l.line_id) AS pair_no
    FROM order_lines l
    JOIN orders o ON o.invoice_no = l.invoice_no
    WHERE o.is_cancellation = TRUE AND o.customer_id IS NOT NULL
) c ON  c.customer_id = s.customer_id
    AND c.stock_code  = s.stock_code
    AND c.quantity    = s.quantity
    AND c.unit_price  = s.unit_price
    AND c.pair_no     = s.pair_no
    AND c.order_datetime >= s.order_datetime;

UPDATE order_lines l JOIN reversed_pairs r ON r.sale_line_id   = l.line_id SET l.is_reversed = TRUE;
UPDATE order_lines l JOIN reversed_pairs r ON r.cancel_line_id = l.line_id SET l.is_reversed = TRUE;

-- The biggest reversals that were removed from sales
SELECT o.invoice_no, DATE(o.order_datetime) AS order_date, p.description, l.quantity, l.line_revenue
FROM order_lines l
JOIN orders o   ON o.invoice_no = l.invoice_no
JOIN products p ON p.stock_code = l.stock_code
WHERE l.is_reversed = TRUE AND o.is_cancellation = FALSE
ORDER BY l.line_revenue DESC
LIMIT 5;

-- ---------------------------------------------------------------------
-- 3.8  One view for all sales analysis: completed, non-reversed lines in the two full years
--      (1 Dec 2009 - 30 Nov 2011; December 2011 has only 9 days, so it is left out)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_sales AS
SELECT o.invoice_no,
       o.customer_id,
       o.order_datetime,
       o.country,
       l.stock_code,
       l.quantity,
       l.unit_price,
       l.line_revenue
FROM orders o
JOIN order_lines l ON l.invoice_no = o.invoice_no
WHERE o.is_cancellation = FALSE
  AND l.is_reversed = FALSE
  AND o.order_datetime < '2011-12-01';

-- ---------------------------------------------------------------------
-- 3.9  Reconciliation: did every clean line arrive, and do the totals match?
-- ---------------------------------------------------------------------
SELECT
    (SELECT COUNT(*) FROM v_clean_lines)                       AS clean_lines_in_view,
    (SELECT COUNT(*) FROM order_lines)                         AS lines_loaded,
    (SELECT ROUND(SUM(quantity * price), 2) FROM v_clean_lines) AS revenue_in_view,
    (SELECT SUM(line_revenue) FROM order_lines)                AS revenue_loaded,
    (SELECT COUNT(*) FROM orders)                              AS orders,
    (SELECT COUNT(*) FROM customers)                           AS customers,
    (SELECT COUNT(*) FROM products)                            AS products,
    (SELECT SUM(is_reversed) FROM order_lines)                 AS reversed_lines;

-- =====================================================================
-- 02  Load the raw CSV into the staging table
-- Run from the project folder (the file path is relative to where you start mysql):
--   mysql -u root --local-infile=1 online_retail < sql/02_load_staging.sql
-- =====================================================================

TRUNCATE TABLE stg_transactions;

LOAD DATA LOCAL INFILE 'data/raw/online_retail_ii.csv'
INTO TABLE stg_transactions
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(invoice, stock_code, description, quantity, invoice_date, price, customer_id, country);

-- Quick check: how many rows arrived, and over which period?
SELECT COUNT(*)           AS rows_loaded,
       MIN(invoice_date)  AS first_date,
       MAX(invoice_date)  AS last_date
FROM stg_transactions;

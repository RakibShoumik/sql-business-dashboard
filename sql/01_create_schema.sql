-- =====================================================================
-- 01  Create the database and tables
-- Personal portfolio project: SQL business analysis of the UCI Online Retail II dataset
-- Run:  mysql -u root < sql/01_create_schema.sql
-- =====================================================================

DROP DATABASE IF EXISTS online_retail;
CREATE DATABASE online_retail CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE online_retail;

-- ---------------------------------------------------------------------
-- Staging table: the raw file exactly as delivered (one row per invoice line).
-- No keys or constraints, so that every row loads and problems can be inspected in SQL.
-- ---------------------------------------------------------------------
CREATE TABLE stg_transactions (
    invoice       VARCHAR(10)    NOT NULL,   -- 'C' prefix = cancellation, 'A' prefix = accounting adjustment
    stock_code    VARCHAR(30)    NOT NULL,
    description   VARCHAR(255),
    quantity      INT            NOT NULL,   -- negative for cancellations and returns
    invoice_date  DATETIME       NOT NULL,
    price         DECIMAL(12,3)  NOT NULL,   -- unit price in pounds sterling
    customer_id   INT,                       -- missing for about a fifth of the lines
    country       VARCHAR(50)    NOT NULL
);

-- ---------------------------------------------------------------------
-- Clean, normalised tables (filled by 03_transform.sql)
--
--   customers 1 ──< orders 1 ──< order_lines >── 1 products
--
-- Each fact is stored once: a customer's country lives in customers, an order's date in orders,
-- and a product's name in products. Revenue is calculated per line, never typed in by hand.
-- ---------------------------------------------------------------------
CREATE TABLE customers (
    customer_id       INT          PRIMARY KEY,
    country           VARCHAR(50)  NOT NULL,
    first_order_date  DATE         NULL          -- date of first completed (not cancelled) order
);

CREATE TABLE products (
    stock_code   VARCHAR(30)   PRIMARY KEY,
    description  VARCHAR(255)  NOT NULL
);

CREATE TABLE orders (
    invoice_no       VARCHAR(10)  PRIMARY KEY,
    customer_id      INT          NULL,          -- NULL = guest or unknown customer
    order_datetime   DATETIME     NOT NULL,
    country          VARCHAR(50)  NOT NULL,
    is_cancellation  BOOLEAN      NOT NULL,
    CONSTRAINT fk_orders_customer FOREIGN KEY (customer_id) REFERENCES customers (customer_id),
    INDEX idx_orders_datetime (order_datetime),
    INDEX idx_orders_customer (customer_id)
);

CREATE TABLE order_lines (
    line_id       INT            AUTO_INCREMENT PRIMARY KEY,
    invoice_no    VARCHAR(10)    NOT NULL,
    stock_code    VARCHAR(30)    NOT NULL,
    quantity      INT            NOT NULL,
    unit_price    DECIMAL(12,3)  NOT NULL,
    line_revenue  DECIMAL(14,2)  AS (quantity * unit_price) STORED,
    is_reversed   BOOLEAN        NOT NULL DEFAULT FALSE,  -- TRUE when an order line and its full cancellation cancel each other out
    CONSTRAINT fk_lines_order   FOREIGN KEY (invoice_no) REFERENCES orders (invoice_no),
    CONSTRAINT fk_lines_product FOREIGN KEY (stock_code) REFERENCES products (stock_code),
    CONSTRAINT chk_price_positive CHECK (unit_price > 0),
    INDEX idx_lines_product (stock_code)
);

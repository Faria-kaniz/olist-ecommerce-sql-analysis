-- ============================================================================
-- Olist Brazilian E-Commerce — SQLite schema
-- ============================================================================
-- Load order matters (parents before children) because foreign keys are
-- enforced (PRAGMA foreign_keys = ON) when this database is built:
--   product_category_translation, sellers, customers
--   -> products
--   -> orders
--   -> order_items, order_payments, order_reviews
--
-- Design notes (see data_cleaning_notes.md for the full investigation):
--   - customer_id is a PER-ORDER identifier, not a persistent shopper ID.
--     The recurring, real-world customer is customer_unique_id. Any
--     "repeat customer" analysis must group by customer_unique_id.
--   - order_reviews has no single-column unique key: the same review_id
--     can appear against more than one order_id (789 cases), and the same
--     order can carry more than one review_id (547 cases) — an Olist
--     survey-linking quirk, not corrupted data. The composite
--     (review_id, order_id) pair IS unique, so it is used as the PK.
--   - Zip code prefixes are stored as fixed-width TEXT ('01037', not 1037)
--     because ~24,000 rows have a leading zero that a numeric type would
--     silently drop.
--   - product_category_name allows NULL (610 products ship with no
--     category) and product_category_translation was extended with 2
--     category names that existed in products but were missing from the
--     official translation file (see data_cleaning_notes.md).
-- ============================================================================

PRAGMA foreign_keys = ON;

DROP TABLE IF EXISTS order_reviews;
DROP TABLE IF EXISTS order_payments;
DROP TABLE IF EXISTS order_items;
DROP TABLE IF EXISTS orders;
DROP TABLE IF EXISTS products;
DROP TABLE IF EXISTS customers;
DROP TABLE IF EXISTS sellers;
DROP TABLE IF EXISTS product_category_translation;

-- ----------------------------------------------------------------------------
CREATE TABLE product_category_translation (
    product_category_name          TEXT PRIMARY KEY,
    product_category_name_english  TEXT NOT NULL
);

-- ----------------------------------------------------------------------------
CREATE TABLE sellers (
    seller_id               TEXT PRIMARY KEY,
    seller_zip_code_prefix  TEXT NOT NULL,
    seller_city             TEXT NOT NULL,
    seller_state            TEXT NOT NULL
);

-- ----------------------------------------------------------------------------
-- customer_id: one row per order relationship (what orders.customer_id points to)
-- customer_unique_id: the real, recurring human being behind possibly many
--                      customer_id rows — see design note above.
CREATE TABLE customers (
    customer_id               TEXT PRIMARY KEY,
    customer_unique_id        TEXT NOT NULL,
    customer_zip_code_prefix  TEXT NOT NULL,
    customer_city             TEXT NOT NULL,
    customer_state            TEXT NOT NULL
);

CREATE INDEX idx_customers_unique_id ON customers(customer_unique_id);

-- ----------------------------------------------------------------------------
CREATE TABLE products (
    product_id                   TEXT PRIMARY KEY,
    product_category_name        TEXT
                                  REFERENCES product_category_translation(product_category_name),
    product_name_length          INTEGER,
    product_description_length   INTEGER,
    product_photos_qty           INTEGER,
    product_weight_g             REAL,
    product_length_cm            REAL,
    product_height_cm            REAL,
    product_width_cm             REAL
);

CREATE INDEX idx_products_category ON products(product_category_name);

-- ----------------------------------------------------------------------------
CREATE TABLE orders (
    order_id                       TEXT PRIMARY KEY,
    customer_id                    TEXT NOT NULL REFERENCES customers(customer_id),
    order_status                   TEXT NOT NULL,
    order_purchase_timestamp       TEXT NOT NULL,
    order_approved_at              TEXT,   -- NULL: order never approved/paid
    order_delivered_carrier_date   TEXT,   -- NULL: not yet handed to carrier
    order_delivered_customer_date  TEXT,   -- NULL: not yet delivered
    order_estimated_delivery_date  TEXT NOT NULL
);

CREATE INDEX idx_orders_customer_id ON orders(customer_id);
CREATE INDEX idx_orders_purchase_ts ON orders(order_purchase_timestamp);
CREATE INDEX idx_orders_status ON orders(order_status);

-- ----------------------------------------------------------------------------
CREATE TABLE order_items (
    order_id             TEXT NOT NULL REFERENCES orders(order_id),
    order_item_id        INTEGER NOT NULL,
    product_id           TEXT NOT NULL REFERENCES products(product_id),
    seller_id            TEXT NOT NULL REFERENCES sellers(seller_id),
    shipping_limit_date  TEXT NOT NULL,
    price                REAL NOT NULL CHECK (price >= 0),
    freight_value        REAL NOT NULL CHECK (freight_value >= 0),
    PRIMARY KEY (order_id, order_item_id)
);

CREATE INDEX idx_order_items_product_id ON order_items(product_id);
CREATE INDEX idx_order_items_seller_id ON order_items(seller_id);

-- ----------------------------------------------------------------------------
CREATE TABLE order_payments (
    order_id              TEXT NOT NULL REFERENCES orders(order_id),
    payment_sequential    INTEGER NOT NULL,
    payment_type          TEXT NOT NULL,
    payment_installments  INTEGER NOT NULL,
    payment_value         REAL NOT NULL CHECK (payment_value >= 0),
    PRIMARY KEY (order_id, payment_sequential)
);

CREATE INDEX idx_order_payments_order_id ON order_payments(order_id);

-- ----------------------------------------------------------------------------
-- See design note above re: composite PK (review_id alone is not unique).
CREATE TABLE order_reviews (
    review_id                 TEXT NOT NULL,
    order_id                  TEXT NOT NULL REFERENCES orders(order_id),
    review_score              INTEGER NOT NULL CHECK (review_score BETWEEN 1 AND 5),
    review_comment_title      TEXT,
    review_comment_message    TEXT,
    review_creation_date      TEXT NOT NULL,
    review_answer_timestamp   TEXT NOT NULL,
    PRIMARY KEY (review_id, order_id)
);

CREATE INDEX idx_order_reviews_order_id ON order_reviews(order_id);
CREATE INDEX idx_order_reviews_score ON order_reviews(review_score);

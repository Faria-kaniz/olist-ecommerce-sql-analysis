-- ============================================================================
-- Olist Brazilian E-Commerce — Business analysis queries
-- Run against: olist.db (see schema.sql)
-- ============================================================================
-- Modeling conventions used throughout this file:
--
--   1. "Order value" / "revenue" = SUM(order_items.price + freight_value)
--      per order — i.e. merchandise + shipping the customer paid, built
--      from order_items rather than order_payments, because order_items is
--      what joins cleanly to product/category/seller for the breakdowns
--      below. order_payments is used only for the payment-method query,
--      where it's the only table with that information.
--
--   2. Revenue / AOV / category / seller queries filter to
--      order_status = 'delivered' — the only status that represents a
--      completed, fulfilled sale (97% of all orders). This avoids counting
--      canceled-but-not-yet-refunded orders as revenue. Each query notes
--      this filter explicitly rather than hiding it in a view.
--
--   3. Repeat-customer analysis groups by customer_unique_id, never
--      customer_id — see data_cleaning_notes.md, finding #1, for why.
--
--   4. 2016-09 through 2016-12 (pilot period, 329 orders total) and
--      2018-09/2018-10 (partial final month, 20 orders) are real but
--      non-representative. They are left in the monthly trend query below
--      (deleting real rows isn't cleaning) but are called out in README.md
--      so they aren't misread as a launch spike or a demand collapse.
-- ============================================================================


-- ----------------------------------------------------------------------------
-- Q1. Monthly revenue trend and month-over-month growth rate
-- ----------------------------------------------------------------------------
WITH monthly AS (
    SELECT
        STRFTIME('%Y-%m', o.order_purchase_timestamp) AS year_month,
        SUM(oi.price + oi.freight_value)               AS revenue,
        COUNT(DISTINCT o.order_id)                      AS orders
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    WHERE o.order_status = 'delivered'
    GROUP BY 1
)
SELECT
    year_month,
    orders,
    ROUND(revenue, 2)                                                   AS revenue,
    ROUND(100.0 * (revenue - LAG(revenue) OVER (ORDER BY year_month))
          / LAG(revenue) OVER (ORDER BY year_month), 1)                 AS mom_growth_pct
FROM monthly
ORDER BY year_month;


-- ----------------------------------------------------------------------------
-- Q2. Top-selling product categories by revenue AND by order count
-- ----------------------------------------------------------------------------
SELECT
    COALESCE(t.product_category_name_english, 'uncategorized')  AS category,
    COUNT(DISTINCT oi.order_id)                                  AS orders,
    SUM(oi.price + oi.freight_value)                             AS revenue,
    ROUND(AVG(oi.price), 2)                                      AS avg_item_price
FROM order_items oi
JOIN orders o                        ON o.order_id = oi.order_id
JOIN products p                      ON p.product_id = oi.product_id
LEFT JOIN product_category_translation t
       ON t.product_category_name = p.product_category_name
WHERE o.order_status = 'delivered'
GROUP BY 1
ORDER BY revenue DESC
LIMIT 15;


-- ----------------------------------------------------------------------------
-- Q3. Overall average order value (AOV)
-- ----------------------------------------------------------------------------
WITH order_value AS (
    SELECT o.order_id, SUM(oi.price + oi.freight_value) AS order_total
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    WHERE o.order_status = 'delivered'
    GROUP BY o.order_id
)
SELECT
    COUNT(*)                    AS delivered_orders,
    ROUND(AVG(order_total), 2)  AS avg_order_value,
    ROUND(SUM(order_total), 2)  AS total_revenue
FROM order_value;


-- ----------------------------------------------------------------------------
-- Q4. Average order value by customer state (top 15 by order volume)
-- ----------------------------------------------------------------------------
WITH order_value AS (
    SELECT o.order_id, o.customer_id, SUM(oi.price + oi.freight_value) AS order_total
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    WHERE o.order_status = 'delivered'
    GROUP BY o.order_id
)
SELECT
    c.customer_state                    AS state,
    COUNT(*)                            AS orders,
    ROUND(AVG(ov.order_total), 2)       AS avg_order_value,
    ROUND(SUM(ov.order_total), 2)       AS total_revenue
FROM order_value ov
JOIN customers c ON c.customer_id = ov.customer_id
GROUP BY 1
ORDER BY orders DESC
LIMIT 15;


-- ----------------------------------------------------------------------------
-- Q5. Delivery time analysis — actual vs. estimated delivery, on-time rate
-- ----------------------------------------------------------------------------
SELECT
    COUNT(*)                                                          AS delivered_orders,
    ROUND(AVG(JULIANDAY(order_delivered_customer_date)
             - JULIANDAY(order_purchase_timestamp)), 1)                AS avg_actual_delivery_days,
    ROUND(AVG(JULIANDAY(order_estimated_delivery_date)
             - JULIANDAY(order_purchase_timestamp)), 1)                AS avg_estimated_delivery_days,
    ROUND(AVG(JULIANDAY(order_estimated_delivery_date)
             - JULIANDAY(order_delivered_customer_date)), 1)           AS avg_days_early_or_late,
    ROUND(100.0 * SUM(CASE WHEN order_delivered_customer_date
                                > order_estimated_delivery_date
                            THEN 1 ELSE 0 END) / COUNT(*), 1)          AS pct_delivered_late
FROM orders
WHERE order_status = 'delivered'
  AND order_delivered_customer_date IS NOT NULL;


-- ----------------------------------------------------------------------------
-- Q6. Review score by on-time vs. late delivery — does a late order get a
--     worse review?
-- ----------------------------------------------------------------------------
SELECT
    CASE WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date
         THEN 'late' ELSE 'on_time' END              AS delivery_outcome,
    COUNT(*)                                          AS reviewed_orders,
    ROUND(AVG(r.review_score), 2)                     AS avg_review_score,
    ROUND(100.0 * SUM(CASE WHEN r.review_score <= 2 THEN 1 ELSE 0 END)
          / COUNT(*), 1)                              AS pct_1_or_2_star
FROM orders o
JOIN order_reviews r ON r.order_id = o.order_id
WHERE o.order_status = 'delivered'
  AND o.order_delivered_customer_date IS NOT NULL
GROUP BY 1;


-- ----------------------------------------------------------------------------
-- Q7. Repeat customer rate and how much revenue repeat customers contribute
--     (grouped by customer_unique_id — see modeling convention #3 above)
-- ----------------------------------------------------------------------------
WITH customer_orders AS (
    SELECT
        c.customer_unique_id,
        COUNT(DISTINCT o.order_id)                              AS order_count,
        SUM(oi.price + oi.freight_value)                        AS customer_revenue
    FROM customers c
    JOIN orders o        ON o.customer_id = c.customer_id
    JOIN order_items oi  ON oi.order_id = o.order_id
    WHERE o.order_status = 'delivered'
    GROUP BY c.customer_unique_id
)
SELECT
    COUNT(*)                                                            AS distinct_customers,
    SUM(CASE WHEN order_count > 1 THEN 1 ELSE 0 END)                    AS repeat_customers,
    ROUND(100.0 * SUM(CASE WHEN order_count > 1 THEN 1 ELSE 0 END)
          / COUNT(*), 1)                                                AS repeat_customer_rate_pct,
    ROUND(100.0 * SUM(CASE WHEN order_count > 1 THEN customer_revenue
                            ELSE 0 END) / SUM(customer_revenue), 1)     AS repeat_customer_revenue_share_pct
FROM customer_orders;


-- ----------------------------------------------------------------------------
-- Q8. Top 10 sellers by revenue
-- ----------------------------------------------------------------------------
SELECT
    oi.seller_id,
    s.seller_city,
    s.seller_state,
    COUNT(DISTINCT oi.order_id)                AS orders,
    SUM(oi.price + oi.freight_value)           AS revenue,
    ROUND(AVG(oi.price), 2)                    AS avg_item_price
FROM order_items oi
JOIN orders o     ON o.order_id = oi.order_id
JOIN sellers s    ON s.seller_id = oi.seller_id
WHERE o.order_status = 'delivered'
GROUP BY oi.seller_id, s.seller_city, s.seller_state
ORDER BY revenue DESC
LIMIT 10;


-- ----------------------------------------------------------------------------
-- Q9. Payment method breakdown — share of orders, share of revenue,
--     average installments used
-- ----------------------------------------------------------------------------
WITH payments AS (
    SELECT op.*
    FROM order_payments op
    JOIN orders o ON o.order_id = op.order_id
    WHERE o.order_status = 'delivered'
      AND op.payment_type <> 'not_defined'   -- 3 rows, no usable category (see cleaning notes)
)
SELECT
    payment_type,
    COUNT(*)                                                    AS payment_rows,
    ROUND(100.0 * COUNT(*) / (SELECT COUNT(*) FROM payments), 1) AS pct_of_payments,
    ROUND(SUM(payment_value), 2)                                 AS total_value,
    ROUND(100.0 * SUM(payment_value)
          / (SELECT SUM(payment_value) FROM payments), 1)        AS pct_of_value,
    ROUND(AVG(payment_installments), 1)                          AS avg_installments
FROM payments
GROUP BY payment_type
ORDER BY total_value DESC;


-- ----------------------------------------------------------------------------
-- Q10. Product categories with the worst average review scores
--      (minimum 30 reviewed orders, so a category with 3 reviews can't
--      dominate the bottom of the list on noise alone)
-- ----------------------------------------------------------------------------
SELECT
    COALESCE(t.product_category_name_english, 'uncategorized')  AS category,
    COUNT(DISTINCT r.order_id)                                   AS reviewed_orders,
    ROUND(AVG(r.review_score), 2)                                AS avg_review_score,
    ROUND(100.0 * SUM(CASE WHEN r.review_score <= 2 THEN 1 ELSE 0 END)
          / COUNT(*), 1)                                         AS pct_1_or_2_star
FROM order_reviews r
JOIN orders o                        ON o.order_id = r.order_id
JOIN order_items oi                  ON oi.order_id = o.order_id
JOIN products p                      ON p.product_id = oi.product_id
LEFT JOIN product_category_translation t
       ON t.product_category_name = p.product_category_name
WHERE o.order_status = 'delivered'
GROUP BY 1
HAVING COUNT(DISTINCT r.order_id) >= 30
ORDER BY avg_review_score ASC
LIMIT 15;


-- ----------------------------------------------------------------------------
-- Q11. Late-delivery rate by product category — explains WHY the categories
--      in Q10 score worst (is it a late-shipping problem, or something else?)
-- ----------------------------------------------------------------------------
SELECT
    COALESCE(t.product_category_name_english, 'uncategorized')  AS category,
    COUNT(DISTINCT o.order_id)                                   AS delivered_orders,
    ROUND(100.0 * SUM(CASE WHEN o.order_delivered_customer_date
                                 > o.order_estimated_delivery_date
                            THEN 1 ELSE 0 END)
          / COUNT(DISTINCT o.order_id), 1)                       AS pct_delivered_late,
    ROUND(AVG(r.review_score), 2)                                AS avg_review_score
FROM orders o
JOIN order_items oi                  ON oi.order_id = o.order_id
JOIN products p                      ON p.product_id = oi.product_id
LEFT JOIN product_category_translation t
       ON t.product_category_name = p.product_category_name
LEFT JOIN order_reviews r            ON r.order_id = o.order_id
WHERE o.order_status = 'delivered'
  AND o.order_delivered_customer_date IS NOT NULL
GROUP BY 1
HAVING COUNT(DISTINCT o.order_id) >= 30
ORDER BY pct_delivered_late DESC
LIMIT 15;


-- ----------------------------------------------------------------------------
-- Q12. Annual revenue and order count (high-level year-over-year context;
--      2016 and 2018 are partial years — see header note and README)
-- ----------------------------------------------------------------------------
SELECT
    STRFTIME('%Y', o.order_purchase_timestamp)  AS year,
    COUNT(DISTINCT o.order_id)                   AS orders,
    ROUND(SUM(oi.price + oi.freight_value), 2)   AS revenue
FROM orders o
JOIN order_items oi ON oi.order_id = o.order_id
WHERE o.order_status = 'delivered'
GROUP BY 1
ORDER BY 1;


-- ----------------------------------------------------------------------------
-- Q13. Freight cost as a share of item price, by category — which
--      categories carry the heaviest shipping burden relative to what's
--      being sold (useful for pricing / free-shipping-threshold decisions)
-- ----------------------------------------------------------------------------
SELECT
    COALESCE(t.product_category_name_english, 'uncategorized')  AS category,
    COUNT(*)                                                     AS items_sold,
    ROUND(AVG(oi.price), 2)                                      AS avg_price,
    ROUND(AVG(oi.freight_value), 2)                              AS avg_freight,
    ROUND(100.0 * SUM(oi.freight_value) / SUM(oi.price), 1)      AS freight_pct_of_price
FROM order_items oi
JOIN orders o                        ON o.order_id = oi.order_id
JOIN products p                      ON p.product_id = oi.product_id
LEFT JOIN product_category_translation t
       ON t.product_category_name = p.product_category_name
WHERE o.order_status = 'delivered'
GROUP BY 1
HAVING COUNT(*) >= 30
ORDER BY freight_pct_of_price DESC
LIMIT 15;


-- ----------------------------------------------------------------------------
-- Q14. Top categories by average order value (highest ticket size, not
--      highest total revenue — different question from Q2)
-- ----------------------------------------------------------------------------
WITH order_category_value AS (
    SELECT
        oi.order_id,
        COALESCE(t.product_category_name_english, 'uncategorized') AS category,
        SUM(oi.price + oi.freight_value)                            AS order_total
    FROM order_items oi
    JOIN orders o                        ON o.order_id = oi.order_id
    JOIN products p                      ON p.product_id = oi.product_id
    LEFT JOIN product_category_translation t
           ON t.product_category_name = p.product_category_name
    WHERE o.order_status = 'delivered'
    GROUP BY oi.order_id, category
)
SELECT
    category,
    COUNT(*)                     AS orders,
    ROUND(AVG(order_total), 2)   AS avg_order_value
FROM order_category_value
GROUP BY category
HAVING COUNT(*) >= 30
ORDER BY avg_order_value DESC
LIMIT 15;

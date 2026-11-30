-- Order status check

USE olist;

SELECT order_status,
       COUNT(*) AS orders,
       ROUND(100 * COUNT(*) / (SELECT COUNT(*) FROM orders), 2) AS pct_of_orders,
       SUM(order_delivered_customer_date IS NULL) AS without_delivery_date
FROM orders
GROUP BY order_status
ORDER BY orders DESC;

-- Date check

SELECT MIN(order_purchase_timestamp) AS first_order,
       MAX(order_purchase_timestamp) AS last_order,
       SUM(order_delivered_customer_date < order_purchase_timestamp) AS delivered_before_purchase
FROM orders;


-- Orders without items
SELECT o.order_status,
       COUNT(*) AS orders_without_items
FROM orders o
LEFT JOIN order_items i ON i.order_id = o.order_id
WHERE i.order_id IS NULL
GROUP BY o.order_status
ORDER BY orders_without_items DESC;


-- Product categories
SELECT p.product_id,
       p.product_category_name AS original_name,
       COALESCE(t.product_category_name_english,
                p.product_category_name, 'unknown') AS category
FROM products p
LEFT JOIN category_translation t
       ON t.product_category_name = p.product_category_name
WHERE t.product_category_name_english IS NULL;

-- Count products without an English translation
SELECT COALESCE(p.product_category_name, 'unknown') AS category,
       COUNT(*) AS products
FROM products p
LEFT JOIN category_translation t
       ON t.product_category_name = p.product_category_name
WHERE t.product_category_name_english IS NULL
GROUP BY COALESCE(p.product_category_name, 'unknown')
ORDER BY products DESC;


-- Total items per order
SELECT order_id,
       COUNT(*) AS item_count,
       ROUND(SUM(price), 2) AS product_value,
       ROUND(SUM(freight_value), 2) AS freight_value
FROM order_items
GROUP BY order_id
ORDER BY item_count DESC
LIMIT 10;


-- Orders with more than one review
SELECT order_id,
       COUNT(*) AS review_count,
       AVG(review_score) AS review_score
FROM reviews
GROUP BY order_id
HAVING COUNT(*) > 1
ORDER BY review_count DESC;


-- Check the final table
SELECT COUNT(*) AS total_rows,
       COUNT(DISTINCT order_id) AS unique_orders,
       COUNT(delivery_days) AS valid_deliveries,
       SUM(is_late) AS late_orders
FROM clean_orders;

-- Create the clean orders table
DROP TABLE IF EXISTS clean_orders;

CREATE TABLE clean_orders AS
WITH items AS (
    SELECT order_id, COUNT(*) AS item_count,
           ROUND(SUM(price), 2) AS product_value,
           ROUND(SUM(freight_value), 2) AS freight_value
    FROM order_items
    GROUP BY order_id
), review AS (
    SELECT order_id, AVG(review_score) AS review_score
    FROM reviews
    GROUP BY order_id
)
SELECT o.order_id,
       c.customer_unique_id,
       c.customer_city,
       c.customer_state,
       o.order_status,
       o.order_purchase_timestamp AS purchased_at,
       i.item_count,
       i.product_value,
       i.freight_value,
       r.review_score,
       CASE WHEN o.order_status = 'delivered'
             AND o.order_delivered_customer_date >= o.order_purchase_timestamp
            THEN DATEDIFF(o.order_delivered_customer_date, o.order_purchase_timestamp)
       END AS delivery_days,
       CASE WHEN o.order_status = 'delivered'
             AND o.order_delivered_customer_date >= o.order_purchase_timestamp
            THEN DATE(o.order_delivered_customer_date) > DATE(o.order_estimated_delivery_date)
       END AS is_late
FROM orders o
JOIN customers c ON c.customer_id = o.customer_id
LEFT JOIN items i ON i.order_id = o.order_id
LEFT JOIN review r ON r.order_id = o.order_id;

ALTER TABLE clean_orders ADD PRIMARY KEY (order_id);

-- Create the clean products table
DROP TABLE IF EXISTS clean_products;

CREATE TABLE clean_products AS
SELECT p.product_id,
       COALESCE(t.product_category_name_english,
                p.product_category_name, 'unknown') AS category
FROM products p
LEFT JOIN category_translation t
       ON t.product_category_name = p.product_category_name;

ALTER TABLE clean_products ADD PRIMARY KEY (product_id);


-- EDA 1: Delivery timing vs review score
SELECT CASE WHEN is_late = 1 THEN 'Late' ELSE 'On time' END AS delivery,
       COUNT(*) AS orders,
       COUNT(review_score) AS reviewed_orders,
       ROUND(AVG(review_score), 2) AS avg_score,
       ROUND(100 * AVG(review_score <= 2), 2) AS low_score_pct
FROM clean_orders
WHERE is_late IS NOT NULL
GROUP BY delivery;

-- EDA 2: Monthly orders and sales
SELECT DATE_FORMAT(purchased_at, '%Y-%m') AS order_month,
       COUNT(*) AS orders,
       ROUND(SUM(product_value), 2) AS sales,
       ROUND(AVG(product_value), 2) AS avg_order_value
FROM clean_orders
WHERE order_status = 'delivered'
GROUP BY order_month
ORDER BY order_month;

-- Finding: peak in Nov 2017; 2018 broadly flat. Use Jan 2017-Aug 2018.

-- EDA 3: Top categories by delivered sales
SELECT p.category,
       COUNT(DISTINCT i.order_id) AS orders,
       COUNT(*) AS items_sold,
       ROUND(SUM(i.price), 2) AS sales,
       ROUND(100 * SUM(i.price) / SUM(SUM(i.price)) OVER (), 2) AS sales_share_pct
FROM order_items i
JOIN clean_orders o ON o.order_id = i.order_id
JOIN clean_products p ON p.product_id = i.product_id
WHERE o.order_status = 'delivered'
GROUP BY p.category
ORDER BY sales DESC
LIMIT 10;

-- Finding: health_beauty leads sales; bed_bath_table leads orders.

-- EDA 4: Late delivery rate by customer state
SELECT customer_state,
       COUNT(*) AS delivered_orders,
       ROUND(AVG(delivery_days), 1) AS avg_delivery_days,
       SUM(is_late) AS late_orders,
       ROUND(100 * AVG(is_late), 2) AS late_pct,
       ROUND(AVG(review_score), 2) AS avg_score
FROM clean_orders
WHERE is_late IS NOT NULL
GROUP BY customer_state
HAVING COUNT(*) >= 500
ORDER BY late_pct DESC
LIMIT 10;

-- Finding: MA has highest late rate; RJ has 1,495 late orders.

-- EDA 5: How many customers order more than once?
WITH customer_orders AS (
    SELECT customer_unique_id,
           COUNT(*) AS orders,
           SUM(product_value) AS total_spent
    FROM clean_orders
    WHERE order_status = 'delivered'
    GROUP BY customer_unique_id
)
SELECT CASE WHEN orders = 1 THEN 'One-time' ELSE 'Repeat' END AS customer_type,
       COUNT(*) AS customers,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS customer_pct,
       ROUND(AVG(total_spent), 2) AS avg_spent,
       ROUND(100 * SUM(total_spent) / SUM(SUM(total_spent)) OVER (), 2) AS sales_share_pct
FROM customer_orders
GROUP BY customer_type;

-- Finding: 3% repeat customers contribute 5.51% of sales.

-- Analysis 6: Customer segments
WITH customer_summary AS (
    SELECT customer_unique_id,
           DATEDIFF((SELECT MAX(purchased_at) FROM clean_orders
                     WHERE order_status = 'delivered'),
                    MAX(purchased_at)) AS recency_days,
           COUNT(*) AS frequency,
           SUM(product_value) AS monetary
    FROM clean_orders
    WHERE order_status = 'delivered'
    GROUP BY customer_unique_id
), ranked AS (
    SELECT customer_summary.*,
           NTILE(4) OVER (ORDER BY monetary DESC) AS value_group
    FROM customer_summary
), segmented AS (
    SELECT ranked.*,
           CASE
             WHEN frequency > 1 AND recency_days <= 180 THEN 'Recent repeat'
             WHEN frequency > 1 THEN 'Lapsed repeat'
             WHEN value_group = 1 AND recency_days <= 180 THEN 'Recent high value'
             WHEN value_group = 1 THEN 'Lapsed high value'
             WHEN recency_days <= 180 THEN 'Recent other'
             ELSE 'Older other'
           END AS segment
    FROM ranked
)
SELECT segment,
       COUNT(*) AS customers,
       ROUND(AVG(recency_days)) AS avg_recency_days,
       ROUND(AVG(monetary), 2) AS avg_spent,
       ROUND(100 * SUM(monetary) / SUM(SUM(monetary)) OVER (), 2) AS sales_share_pct
FROM segmented
GROUP BY segment
ORDER BY sales_share_pct DESC;



-- Save customer segments as a view
CREATE OR REPLACE VIEW v_customer_segments AS
WITH customer_summary AS (
    SELECT customer_unique_id,
           DATEDIFF((SELECT MAX(purchased_at) FROM clean_orders
                     WHERE order_status = 'delivered'),
                    MAX(purchased_at)) AS recency_days,
           COUNT(*) AS frequency,
           SUM(product_value) AS monetary
    FROM clean_orders
    WHERE order_status = 'delivered'
    GROUP BY customer_unique_id
), ranked AS (
    SELECT customer_summary.*,
           NTILE(4) OVER (ORDER BY monetary DESC) AS value_group
    FROM customer_summary
), segmented AS (
    SELECT ranked.*,
           CASE
             WHEN frequency > 1 AND recency_days <= 180 THEN 'Recent repeat'
             WHEN frequency > 1 THEN 'Lapsed repeat'
             WHEN value_group = 1 AND recency_days <= 180 THEN 'Recent high value'
             WHEN value_group = 1 THEN 'Lapsed high value'
             WHEN recency_days <= 180 THEN 'Recent other'
             ELSE 'Older other'
           END AS segment
    FROM ranked
)
SELECT * FROM segmented;

SELECT COUNT(*) FROM v_customer_segments;
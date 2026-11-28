-- Lời giải tham khảo cho Module 10. Chạy trên seed sạch.
-- Mỗi câu có nhãn Qxx để đối chiếu. Nhóm F/G dùng quy ước thời gian trong đề.
SET TIME ZONE 'UTC';

-- Q01
SELECT 'Q01' AS q, count(*) FROM inventories WHERE stock_on_hand = stock_reserved;
-- Q02
SELECT 'Q02' AS q, count(*) FROM products WHERE status = 'draft' AND deleted_at IS NULL;
-- Q03
SELECT 'Q03' AS q, count(*), (array_agg(id ORDER BY id))[1:2] AS first_two
FROM shops WHERE rating = 5;
-- Q04
SELECT 'Q04' AS q, count(*) FROM orders WHERE order_number LIKE '%00';
-- Q05
SELECT 'Q05' AS q, count(*) FROM orders WHERE total_amount >= 5000000 AND total_amount < 10000000;
-- Q06
SELECT 'Q06' AS q, count(*) FROM order_items WHERE line_total >= 10000000;
-- Q07
SELECT 'Q07' AS q, round(avg(price)) FROM skus WHERE variant_label = 'Trắng / XL';
-- Q08
SELECT 'Q08' AS q, count(*) FROM orders
WHERE status = 'delivered' AND placed_at > (SELECT max(placed_at) FROM orders) - interval '30 days';

-- Q09
SELECT 'Q09' AS q, count(*) FROM customers WHERE city IS DISTINCT FROM 'TP.HCM';
-- Q10
SELECT 'Q10' AS q, round(100.0 * count(comment) / count(*), 2) FROM reviews;
-- Q11
SELECT 'Q11' AS q, count(*), sum(line_total) FROM order_items WHERE sku_id IS NULL;
-- Q12: NULL phải rời khỏi tập so sánh trước khi dùng NOT IN.
BEGIN;
SET LOCAL work_mem = '64MB';
SELECT 'Q12' AS q, count(*) FROM skus
WHERE id NOT IN (SELECT sku_id FROM order_items WHERE sku_id IS NOT NULL);
COMMIT;
-- Q13
SELECT 'Q13' AS q, count(DISTINCT city) AS cities, count(*) FILTER (WHERE city IS NULL) AS unknown_city FROM customers;
-- Q14
SELECT 'Q14' AS q, count(*) FROM products WHERE deleted_at IS NOT NULL AND status = 'published';

-- Q15
SELECT 'Q15' AS q, status, count(*) AS orders FROM orders GROUP BY status ORDER BY orders DESC, status;
-- Q16
SELECT 'Q16' AS q, sum(total_amount) FROM orders WHERE status = 'delivered';
-- Q17
SELECT 'Q17' AS q, shop_id, sum(total_amount) AS revenue
FROM orders WHERE status = 'delivered' GROUP BY shop_id ORDER BY revenue DESC, shop_id LIMIT 3;
-- Q18
SELECT 'Q18' AS q, count(DISTINCT shop_id) FROM orders WHERE status = 'cancelled';
-- Q19
SELECT 'Q19' AS q, c.name, count(p.id) AS active_products
FROM categories c LEFT JOIN products p
  ON p.category_id = c.id AND p.status = 'published' AND p.deleted_at IS NULL
GROUP BY c.id ORDER BY active_products, c.id LIMIT 1;
-- Q20
SELECT 'Q20' AS q, count(DISTINCT customer_id) FROM orders WHERE status = 'cancelled';
-- Q21
SELECT 'Q21' AS q, count(*) FROM (SELECT product_id FROM reviews GROUP BY product_id HAVING avg(rating) >= 4) t;
-- Q22
SELECT 'Q22' AS q, CASE WHEN grouping(status) = 1 THEN 'TỔNG' ELSE status END AS status,
       sum(total_amount)
FROM orders GROUP BY ROLLUP (status) ORDER BY grouping(status), orders.status;

-- Q23
SELECT 'Q23' AS q, s.city, sum(o.total_amount) AS revenue FROM shops s
LEFT JOIN orders o ON o.shop_id = s.id AND o.status = 'delivered'
GROUP BY s.city ORDER BY revenue DESC NULLS LAST, s.city;
-- Q24
SELECT 'Q24' AS q, c.name, sum(oi.line_total) AS revenue
FROM orders o JOIN order_items oi ON oi.order_id = o.id JOIN skus s ON s.id = oi.sku_id
JOIN products p ON p.id = s.product_id JOIN categories c ON c.id = p.category_id
WHERE o.status = 'delivered' GROUP BY c.id ORDER BY revenue DESC, c.id LIMIT 3;
-- Q25: hai truy vấn con gom hai nhánh về đúng một hàng.
SELECT 'Q25' AS q,
       (SELECT sum(oi.line_total) FROM skus s JOIN order_items oi ON oi.sku_id = s.id
        JOIN orders o ON o.id = oi.order_id WHERE s.product_id = 1 AND o.status = 'delivered') AS revenue,
       (SELECT count(*) FROM reviews WHERE product_id = 1) AS reviews;
-- Q26
SELECT 'Q26' AS q, count(*) FROM products p
LEFT JOIN reviews r ON r.product_id = p.id AND r.rating >= 4
WHERE p.deleted_at IS NULL AND r.id IS NULL;
-- Q27
SELECT 'Q27' AS q, count(DISTINCT order_id) FROM order_items WHERE sku_id IS NULL;
-- Q28
SELECT 'Q28' AS q, count(*) FROM orders o
JOIN customers c ON c.id = o.customer_id JOIN shops s ON s.id = o.shop_id WHERE c.city = s.city;
-- Q29
SELECT 'Q29' AS q, count(*) FROM skus a JOIN skus b ON b.product_id = a.product_id AND b.id > a.id
WHERE abs(a.price - b.price) > 4000000;
-- Q30
SELECT 'Q30' AS q, sum(oi.quantity) FROM skus s JOIN order_items oi ON oi.sku_id = s.id
JOIN orders o ON o.id = oi.order_id WHERE s.product_id = 42 AND o.status = 'delivered';

-- Q31
WITH prices AS (
  SELECT price, avg(price) OVER (PARTITION BY product_id) AS avg_price FROM skus
)
SELECT 'Q31' AS q, count(*) FROM prices WHERE price > avg_price;
-- Q32
SELECT 'Q32' AS q, count(*) FROM products p WHERE NOT EXISTS (
  SELECT 1 FROM skus s JOIN order_items oi ON oi.sku_id = s.id WHERE s.product_id = p.id
);
-- Q33
WITH spent AS (
  SELECT customer_id, sum(total_amount) AS total FROM orders WHERE status = 'delivered' GROUP BY customer_id
)
SELECT 'Q33' AS q, count(*) FROM spent WHERE total > (SELECT avg(total) FROM spent);
-- Q34
SELECT 'Q34' AS q, count(*) FROM shops s WHERE EXISTS (
  SELECT 1 FROM products p WHERE p.shop_id = s.id AND p.status = 'draft' AND p.deleted_at IS NULL
);
-- Q35: mẫu số gồm mọi shop, kể cả shop có doanh thu 0.
WITH revenue AS (
  SELECT s.id, coalesce(sum(o.total_amount), 0) AS total FROM shops s
  LEFT JOIN orders o ON o.shop_id = s.id AND o.status = 'delivered' GROUP BY s.id
)
SELECT 'Q35' AS q, count(*) FROM revenue WHERE total > 1.2 * (SELECT avg(total) FROM revenue);
-- Q36
SELECT 'Q36' AS q, id, total_amount FROM orders WHERE shop_id = 1 ORDER BY total_amount DESC, id LIMIT 3;
-- Q37
WITH daily AS (
  SELECT extract(day FROM (SELECT max(placed_at) FROM orders) - placed_at)::int AS days_ago,
         count(*) AS orders
  FROM orders GROUP BY 1
)
SELECT 'Q37' AS q, d.days_ago, coalesce(orders, 0) AS orders
FROM generate_series(0, 6) d(days_ago) LEFT JOIN daily USING (days_ago) ORDER BY d.days_ago;

-- Q38
WITH revenue AS (
  SELECT s.id, s.city, coalesce(sum(o.total_amount), 0) AS total FROM shops s
  LEFT JOIN orders o ON o.shop_id = s.id AND o.status = 'delivered' GROUP BY s.id
), ranked AS (
  SELECT *, row_number() OVER (PARTITION BY city ORDER BY total DESC, id) AS position FROM revenue
)
SELECT 'Q38' AS q, city, id, total FROM ranked WHERE position = 1 ORDER BY city;
-- Q39
WITH ranked AS (
  SELECT p.category_id, s.id, row_number() OVER (PARTITION BY p.category_id ORDER BY s.price DESC, s.id) AS position
  FROM products p JOIN skus s ON s.product_id = p.id
  WHERE p.status = 'published' AND p.deleted_at IS NULL
)
SELECT 'Q39' AS q, category_id, id FROM ranked WHERE position <= 2 ORDER BY category_id, position;
-- Q40
WITH daily AS (
  SELECT extract(day FROM (SELECT max(placed_at) FROM orders) - placed_at)::int AS days_ago,
         sum(total_amount) AS revenue
  FROM orders WHERE status = 'delivered' GROUP BY 1
)
SELECT 'Q40' AS q, d.days_ago,
       sum(coalesce(revenue, 0)) OVER (ORDER BY d.days_ago DESC ROWS UNBOUNDED PRECEDING) AS running_revenue
FROM generate_series(0, 6) d(days_ago) LEFT JOIN daily USING (days_ago) ORDER BY d.days_ago DESC;
-- Q41
WITH daily AS (
  SELECT extract(day FROM (SELECT max(placed_at) FROM orders) - placed_at)::int AS days_ago,
         count(*) AS orders FROM orders GROUP BY 1
), changes AS (
  SELECT d.days_ago, coalesce(orders, 0) -
    lag(coalesce(orders, 0)) OVER (ORDER BY d.days_ago DESC) AS delta
  FROM generate_series(1, 30) d(days_ago) LEFT JOIN daily USING (days_ago)
)
SELECT 'Q41' AS q, days_ago, delta FROM changes WHERE delta IS NOT NULL ORDER BY delta DESC, days_ago LIMIT 1;
-- Q42
WITH category_revenue AS (
  SELECT c.id, c.name, sum(oi.line_total) AS total
  FROM order_items oi JOIN skus s ON s.id = oi.sku_id
  JOIN products p ON p.id = s.product_id JOIN categories c ON c.id = p.category_id
  GROUP BY c.id
)
SELECT 'Q42' AS q, name, round(100 * total / sum(total) OVER (), 2) AS share
FROM category_revenue ORDER BY total DESC, id;
-- Q43
SELECT 'Q43' AS q, percentile_cont(0.5) WITHIN GROUP (ORDER BY total_amount) AS median,
       round(avg(total_amount)) AS mean FROM orders WHERE status = 'delivered';
-- Q44
WITH spans AS (
  SELECT extract(epoch FROM max(placed_at) - min(placed_at)) / 86400 AS days
  FROM orders GROUP BY customer_id
)
SELECT 'Q44' AS q, round(avg(days), 1), max(days)::int, min(days)::int FROM spans;

-- Q45
SELECT 'Q45' AS q, coalesce(c.city, '(chưa rõ)') AS city, count(*) AS orders,
       round(100.0 * count(*) FILTER (WHERE o.status = 'cancelled') / count(*), 2) AS cancelled_pct
FROM orders o JOIN customers c ON c.id = o.customer_id GROUP BY 2 ORDER BY 2;
-- Q46
SELECT 'Q46' AS q, count(*) FROM (
  SELECT DISTINCT ON (product_id) product_id, rating FROM reviews ORDER BY product_id, created_at DESC, id DESC
) latest WHERE rating = 5;
-- Q47
SELECT 'Q47' AS q, id FROM skus WHERE (price, id) > (1000000, 500) ORDER BY price, id LIMIT 3;
-- Q48
BEGIN;
WITH restocked AS (
  UPDATE inventories SET stock_on_hand = stock_on_hand + 10 WHERE stock_on_hand = 0 RETURNING sku_id
)
SELECT 'Q48' AS q, count(*) AS changed FROM restocked;
SELECT 'Q48 in transaction' AS q, count(*) FROM inventories WHERE stock_on_hand = 0;
ROLLBACK;
SELECT 'Q48 after rollback' AS q, count(*) FROM inventories WHERE stock_on_hand = 0;
-- Q49
SELECT 'Q49' AS q, count(*) FROM inventories i JOIN skus s ON s.id = i.sku_id
JOIN products p ON p.id = s.product_id WHERE i.stock_reserved > 0 AND p.deleted_at IS NOT NULL;
-- Q50: gom từng nhánh theo shop trước, rồi mới gom theo thành phố.
WITH orders_by_shop AS (
  SELECT shop_id, count(*) AS orders, count(*) FILTER (WHERE status = 'cancelled') AS cancelled,
         sum(total_amount) FILTER (WHERE status = 'delivered') AS revenue
  FROM orders GROUP BY shop_id
), products_by_shop AS (
  SELECT shop_id, count(*) AS products FROM products
  WHERE status = 'published' AND deleted_at IS NULL GROUP BY shop_id
)
SELECT 'Q50' AS q, s.city, count(*) AS shops, coalesce(sum(p.products), 0) AS products,
       coalesce(sum(o.revenue), 0) AS revenue,
       round(100 * sum(o.cancelled) / nullif(sum(o.orders), 0), 2) AS cancelled_pct
FROM shops s LEFT JOIN orders_by_shop o ON o.shop_id = s.id
LEFT JOIN products_by_shop p ON p.shop_id = s.id GROUP BY s.city ORDER BY s.city;

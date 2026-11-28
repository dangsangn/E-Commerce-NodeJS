-- Kiểm tra độc lập: psql "$LAB_URL" -f seed/99-verify.sql
-- Có vi phạm thì in tên kiểm tra và trả exit code khác 0.
\set ON_ERROR_STOP on

CREATE TEMP TABLE lab_seed_checks AS
SELECT 'categories' AS muc, count(*) AS thuc_te, 12::bigint AS ky_vong FROM categories
UNION ALL SELECT 'shops', count(*), 200 FROM shops
UNION ALL SELECT 'customers', count(*), 50000 FROM customers
UNION ALL SELECT 'products', count(*), 20000 FROM products
UNION ALL SELECT 'skus', count(*), 50000 FROM skus
UNION ALL SELECT 'inventories', count(*), 50000 FROM inventories
UNION ALL SELECT 'orders', count(*), 300000 FROM orders
UNION ALL SELECT 'order_items', count(*), 750000 FROM order_items
UNION ALL SELECT 'reviews', count(*), 80000 FROM reviews
UNION ALL SELECT 'customers.city IS NULL', count(*), 5000 FROM customers WHERE city IS NULL
UNION ALL SELECT 'reviews.comment IS NULL', count(*), 20000 FROM reviews WHERE comment IS NULL
UNION ALL SELECT 'order_items.sku_id IS NULL', count(*), 5474 FROM order_items WHERE sku_id IS NULL
UNION ALL SELECT 'SKU hết hàng', count(*), 4199 FROM inventories WHERE stock_on_hand = 0
UNION ALL SELECT 'sản phẩm xóa mềm', count(*), 606 FROM products WHERE deleted_at IS NOT NULL
UNION ALL SELECT 'SKU chưa xuất hiện trong dòng đơn', count(*), 10000
  FROM skus s WHERE NOT EXISTS (SELECT 1 FROM order_items oi WHERE oi.sku_id = s.id)
UNION ALL SELECT 'sản phẩm chưa xuất hiện trong dòng đơn', count(*), 4000
  FROM products p WHERE NOT EXISTS (
    SELECT 1 FROM skus s JOIN order_items oi ON oi.sku_id = s.id WHERE s.product_id = p.id)
UNION ALL SELECT 'đơn thiếu dòng hoặc lệch tổng tiền', count(*), 0
  FROM orders o LEFT JOIN (
    SELECT order_id, sum(line_total) AS total FROM order_items GROUP BY order_id
  ) i ON i.order_id = o.id
  WHERE o.total_amount IS DISTINCT FROM i.total
UNION ALL SELECT 'SKU thuộc shop khác với đơn hàng', count(*), 0
  FROM order_items oi
  JOIN orders o ON o.id = oi.order_id
  JOIN skus s ON s.id = oi.sku_id
  JOIN products p ON p.id = s.product_id
  WHERE o.shop_id <> p.shop_id
UNION ALL SELECT 'tồn kho giữ vượt tồn kho có', count(*), 0
  FROM inventories WHERE stock_reserved > stock_on_hand
UNION ALL SELECT 'sản phẩm thiếu hoặc có nhiều SKU mặc định', count(*), 0
  FROM (
    SELECT p.id FROM products p LEFT JOIN skus s ON s.product_id = p.id AND s.is_default
    GROUP BY p.id HAVING count(s.id) <> 1
  ) p
UNION ALL SELECT 'mốc thời gian đơn mới nhất lệch', count(*), 0
  FROM (SELECT max(placed_at) AS latest FROM orders) t
  WHERE latest IS DISTINCT FROM timestamptz '2025-07-01 12:00:00+00';

SELECT muc, thuc_te, ky_vong,
       CASE WHEN thuc_te = ky_vong THEN '✅' ELSE '❌ SAI' END AS ket_qua
FROM pg_temp.lab_seed_checks ORDER BY muc;

DO $verify$
DECLARE
  failed text;
BEGIN
  SELECT string_agg(muc, ', ' ORDER BY muc) INTO failed
  FROM pg_temp.lab_seed_checks WHERE thuc_te IS DISTINCT FROM ky_vong;
  IF failed IS NOT NULL THEN
    RAISE EXCEPTION 'Lab chưa sẵn sàng. Kiểm tra thất bại: %', failed;
  END IF;
END;
$verify$;

DROP TABLE pg_temp.lab_seed_checks;
\echo '✅ DB sẵn sàng. Mở Lab 02 hoặc Module 00 để bắt đầu.'

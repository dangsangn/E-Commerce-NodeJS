-- ============================================================================
-- KIỂM TRA DB THỰC HÀNH
-- ============================================================================
--   psql "$LAB_URL" -f seed/99-verify.sql
--
-- Mọi dòng phải hiện ✅. Nếu có ❌ → seed chưa chạy đủ, chạy lại 01 rồi 02.
-- Các con số dưới đây là TẤT ĐỊNH (seed dùng setseed) và đã được chạy
-- kiểm chứng thật trên PostgreSQL 18.
-- ============================================================================

\pset border 2
\echo ''
\echo '═══ SỐ HÀNG ═══'

SELECT bang, thuc_te, ky_vong,
       CASE WHEN thuc_te = ky_vong THEN '✅' ELSE '❌ SAI' END AS ket_qua
FROM (
  SELECT 'categories'  AS bang, count(*) AS thuc_te,     12 AS ky_vong FROM categories
  UNION ALL SELECT 'shops',       count(*),     200 FROM shops
  UNION ALL SELECT 'customers',   count(*),   50000 FROM customers
  UNION ALL SELECT 'products',    count(*),   20000 FROM products
  UNION ALL SELECT 'skus',        count(*),   50000 FROM skus
  UNION ALL SELECT 'inventories', count(*),   50000 FROM inventories
  UNION ALL SELECT 'orders',      count(*),  300000 FROM orders
  UNION ALL SELECT 'order_items', count(*),  750000 FROM order_items
  UNION ALL SELECT 'reviews',     count(*),   80000 FROM reviews
) t ORDER BY bang;

\echo ''
\echo '═══ NGUYÊN LIỆU CHO BÀI HỌC ═══'

SELECT muc, thuc_te, ky_vong,
       CASE WHEN thuc_te = ky_vong THEN '✅' ELSE '❌ SAI' END AS ket_qua,
       phuc_vu
FROM (
  SELECT 'customers.city IS NULL' AS muc,
         (SELECT count(*) FROM customers WHERE city IS NULL) AS thuc_te,
         5000 AS ky_vong, 'bẫy WHERE loại bỏ NULL' AS phuc_vu
  UNION ALL SELECT 'reviews.comment IS NULL',
         (SELECT count(*) FROM reviews WHERE comment IS NULL), 20000,
         'count(*) vs count(col)'
  UNION ALL SELECT 'order_items.sku_id IS NULL',
         (SELECT count(*) FROM order_items WHERE sku_id IS NULL), 5474,
         'BẪY NOT IN (module 03)'
  UNION ALL SELECT 'SKU hết hàng',
         (SELECT count(*) FROM inventories WHERE stock_on_hand = 0), 4199,
         'lọc tồn kho'
  UNION ALL SELECT 'sản phẩm xóa mềm',
         (SELECT count(*) FROM products WHERE deleted_at IS NOT NULL), 606,
         'deleted_at IS NULL'
) t ORDER BY muc;

\echo ''
\echo '═══ ANTI-JOIN (bảng CỐ TÌNH không index — thường xong trong vài giây) ═══'

SELECT muc, thuc_te, ky_vong,
       CASE WHEN thuc_te = ky_vong THEN '✅' ELSE '❌ SAI' END AS ket_qua
FROM (
  SELECT 'SKU chưa từng bán' AS muc,
         (SELECT count(*) FROM skus s
          WHERE NOT EXISTS (SELECT 1 FROM order_items oi WHERE oi.sku_id = s.id)) AS thuc_te,
         10000 AS ky_vong
  UNION ALL SELECT 'Sản phẩm chưa từng bán',
         (SELECT count(*) FROM products p WHERE NOT EXISTS (
            SELECT 1 FROM skus s JOIN order_items oi ON oi.sku_id = s.id
            WHERE s.product_id = p.id)), 4000
) t ORDER BY muc;

\echo ''
\echo '═══ TOÀN VẸN DỮ LIỆU (mọi số phải = 0) ═══'

SELECT kiem_tra, so_vi_pham,
       CASE WHEN so_vi_pham = 0 THEN '✅' ELSE '❌ DỮ LIỆU HỎNG' END AS ket_qua
FROM (
  SELECT 'đơn lệch tổng tiền so với các dòng' AS kiem_tra, count(*) AS so_vi_pham
  FROM orders o JOIN (SELECT order_id, sum(line_total) t FROM order_items GROUP BY order_id) x
       ON x.order_id = o.id
  WHERE o.total_amount <> x.t
  UNION ALL SELECT 'tồn kho giữ vượt tồn kho có',
         (SELECT count(*) FROM inventories WHERE stock_reserved > stock_on_hand)
  UNION ALL SELECT 'sản phẩm có nhiều hơn 1 SKU mặc định',
         (SELECT count(*) FROM (SELECT product_id FROM skus WHERE is_default
                                GROUP BY product_id HAVING count(*) > 1) y)
) t ORDER BY kiem_tra;

\echo ''
\echo '→ Toàn bộ ✅  = DB sẵn sàng.'
\echo '  Mới học SQL       → bắt đầu ở 1-sql-foundations/00-sql-basics.md'
\echo '  Đã viết SQL thạo  → có thể vào thẳng 1-sql-foundations/01-relational-model.md'
\echo ''

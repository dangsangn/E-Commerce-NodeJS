-- ============================================================================
-- DB THỰC HÀNH — sinh dữ liệu
-- ============================================================================
-- Khoảng 1,3 triệu hàng. Chạy mất ~30–90 giây tùy máy.
--
-- PostgreSQL 18, UTC và mốc thời gian cố định cho các đáp số tham chiếu.
-- setseed() cố định chuỗi random() trong phiên. Các số phụ thuộc thứ tự
-- gọi random() cũng cần cùng phiên bản và cùng cách chạy seed.
-- ============================================================================

SET TIME ZONE 'UTC';
SELECT setseed(0.42);

-- ─── categories: 12 ─────────────────────────────────────────────────────────
INSERT INTO categories (id, code, name)
SELECT g,
       'CAT_' || g,
       (ARRAY['Thời trang nam','Thời trang nữ','Điện thoại','Máy tính',
              'Gia dụng','Sách','Thể thao','Làm đẹp','Mẹ và bé','Thực phẩm',
              'Đồ chơi','Phụ kiện'])[g]
FROM generate_series(1, 12) g;

-- ─── shops: 200 ─────────────────────────────────────────────────────────────
INSERT INTO shops (id, name, slug, city, rating, created_at)
SELECT g,
       'Shop ' || g,
       'shop-' || g,
       (ARRAY['Hà Nội','TP.HCM','Đà Nẵng','Hải Phòng','Cần Thơ'])[1 + (g % 5)],
       round((3.0 + random() * 2.0)::numeric, 1),
       timestamptz '2025-07-01 12:00:00+00' - (random() * 900)::int * interval '1 day'
FROM generate_series(1, 200) g;

-- ─── customers: 50.000 ──────────────────────────────────────────────────────
-- ~10% có city = NULL, cố tình, để luyện bài NULL
INSERT INTO customers (id, email, full_name, city, created_at)
SELECT g,
       'user' || g || '@example.com',
       'Khách hàng ' || g,
       CASE WHEN g % 10 = 0 THEN NULL
            ELSE (ARRAY['Hà Nội','TP.HCM','Đà Nẵng','Hải Phòng','Cần Thơ'])[1 + (g % 5)]
       END,
       timestamptz '2025-07-01 12:00:00+00' - (random() * 730)::int * interval '1 day'
FROM generate_series(1, 50000) g;

-- ─── products: 20.000 ───────────────────────────────────────────────────────
-- ~80% published, 15% draft, 5% archived; ~3% đã xóa mềm
INSERT INTO products (id, shop_id, category_id, name, slug, status, created_at, deleted_at)
SELECT g,
       1 + (g % 200),
       1 + (g % 12),
       'Sản phẩm ' || g,
       'san-pham-' || g,
       CASE WHEN g % 20 = 0 THEN 'archived'
            WHEN g % 7  = 0 THEN 'draft'
            ELSE 'published' END,
       timestamptz '2025-07-01 12:00:00+00' - (random() * 700)::int * interval '1 day',
       CASE WHEN g % 33 = 0 THEN timestamptz '2025-07-01 12:00:00+00' - (random() * 100)::int * interval '1 day' END
FROM generate_series(1, 20000) g;

-- ─── skus: 1–4 mỗi sản phẩm (~50.000) ───────────────────────────────────────
INSERT INTO skus (id, product_id, code, variant_label, price, is_default)
SELECT row_number() OVER (ORDER BY p.id, v.n),
       p.id,
       'SKU-' || p.id || '-' || v.n,
       (ARRAY['Đỏ / S','Xanh / M','Đen / L','Trắng / XL'])[v.n],
       round((50000 + random() * 4950000)::numeric, -3),
       (v.n = 1)                                  -- SKU đầu là mặc định
FROM products p
CROSS JOIN LATERAL generate_series(1, 1 + (p.id % 4)) AS v(n);

-- ─── inventories: 1 dòng mỗi SKU ────────────────────────────────────────────
-- ~8% hết hàng, cố tình
INSERT INTO inventories (sku_id, stock_on_hand, stock_reserved, updated_at)
SELECT s.id,
       CASE WHEN s.id % 12 = 0 THEN 0 ELSE (random() * 500)::int END,
       0,
       timestamptz '2025-07-01 12:00:00+00'
FROM skus s;

UPDATE inventories
SET stock_reserved = LEAST(stock_on_hand, (random() * 5)::int)
WHERE stock_on_hand > 0 AND sku_id % 7 = 0;

-- ─── orders: 300.000 ────────────────────────────────────────────────────────
INSERT INTO orders (id, order_number, customer_id, shop_id, status, total_amount, placed_at)
SELECT g,
       'ORD-' || lpad(g::text, 8, '0'),
       1 + (g % 50000),
       1 + ((g * 7) % 200),
       CASE WHEN g % 25 = 0 THEN 'cancelled'
            WHEN g % 11 = 0 THEN 'pending'
            WHEN g % 9  = 0 THEN 'confirmed'
            WHEN g % 6  = 0 THEN 'shipping'
            ELSE 'delivered' END,
       0,                                          -- cập nhật ở bước dưới
       timestamptz '2025-07-01 12:00:00+00' - (random() * 540)::int * interval '1 day'
FROM generate_series(1, 300000) g;

-- ─── order_items: 1–4 dòng mỗi đơn (~750.000) ───────────────────────────────
WITH shop_skus AS MATERIALIZED (
  SELECT p.shop_id, array_agg(s.id ORDER BY s.id) AS sku_ids
  FROM skus s
  JOIN products p ON p.id = s.product_id
  WHERE s.id <= 40000
  GROUP BY p.shop_id
)
INSERT INTO order_items (id, order_id, sku_id, product_name, unit_price, quantity)
SELECT row_number() OVER (ORDER BY o.id, i.n),
       o.id,
       s.id,
       'Sản phẩm ' || s.product_id,
       s.price,
       1 + (i.n % 3)
FROM orders o
JOIN shop_skus ss ON ss.shop_id = o.shop_id
CROSS JOIN LATERAL generate_series(1, 1 + (o.id % 4)) AS i(n)
JOIN skus s ON s.id = ss.sku_ids[1 + ((((o.id - 1) / 200) * 13 + i.n * 29) % cardinality(ss.sku_ids))::int];
-- Mỗi shop có một danh sách SKU đủ điều kiện. Vị trí đơn trong chu kỳ
-- 200 đơn giúp đi qua toàn bộ danh sách của shop, kể cả danh sách dài 320 SKU.
-- 10.000 SKU còn lại dành cho bài anti-join.

-- ⚠️ CỐ Ý: ~0,7% dòng đơn có sku_id = NULL, mô phỏng SKU đã bị xóa cứng.
--    FK khai ON DELETE SET NULL nên dòng đơn vẫn sống nhờ snapshot product_name/unit_price.
--    Đây là nguyên liệu BẮT BUỘC cho bài học bẫy NOT IN (module 03 mục 5).
UPDATE order_items SET sku_id = NULL WHERE id % 137 = 0;

-- Cập nhật tổng tiền đơn cho khớp các dòng
UPDATE orders o
SET total_amount = t.total
FROM (SELECT order_id, sum(line_total) AS total
      FROM order_items GROUP BY order_id) t
WHERE o.id = t.order_id;

-- ─── reviews: ~80.000 ───────────────────────────────────────────────────────
INSERT INTO reviews (id, product_id, customer_id, rating, comment, created_at)
SELECT g,
       1 + (g % 20000),
       1 + ((g * 3) % 50000),
       1 + (g % 5),
       CASE WHEN g % 4 = 0 THEN NULL      -- cố tình để NULL
            ELSE 'Đánh giá số ' || g END,
       timestamptz '2025-07-01 12:00:00+00' - (random() * 400)::int * interval '1 day'
FROM generate_series(1, 80000) g;

-- ─── Bắt buộc: cập nhật statistics cho planner ──────────────────────────────
-- Bỏ bước này thì planner đoán sai và mọi bài EXPLAIN đều vô nghĩa.
ANALYZE;

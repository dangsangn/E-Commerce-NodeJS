-- ============================================================================
-- DB THỰC HÀNH — schema
-- ============================================================================
-- Bản rút gọn của dự án E-Commerce, đủ để luyện toàn bộ track SQL Foundations.
--
-- CHÚ Ý — schema này CỐ TÌNH khác thiết kế production ở hai điểm:
--   1. Dùng bigint thay uuid  → gõ `WHERE id = 42` nhanh hơn khi luyện tập
--   2. CỐ TÌNH THIẾU INDEX     → để bạn tự thêm ở track 5-performance và ĐO
--                                 được chênh lệch trước/sau
-- Đừng copy schema này vào production.
-- ============================================================================

DROP TABLE IF EXISTS order_items, orders, reviews, inventories, skus,
                     products, categories, customers, shops CASCADE;

-- ─── Danh mục ───────────────────────────────────────────────────────────────
CREATE TABLE categories (
  id    bigint PRIMARY KEY,
  code  text   NOT NULL UNIQUE,
  name  text   NOT NULL
);

CREATE TABLE shops (
  id         bigint      PRIMARY KEY,
  name       text        NOT NULL,
  slug       text        NOT NULL UNIQUE,
  city       text        NOT NULL,
  rating     numeric(2,1) NOT NULL DEFAULT 5.0 CHECK (rating BETWEEN 1 AND 5),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE customers (
  id         bigint      PRIMARY KEY,
  email      text        NOT NULL UNIQUE,
  full_name  text        NOT NULL,
  city       text,                          -- NULL được: để luyện bài NULL
  created_at timestamptz NOT NULL DEFAULT now()
);

-- ─── Sản phẩm ───────────────────────────────────────────────────────────────
CREATE TABLE products (
  id          bigint      PRIMARY KEY,
  shop_id     bigint      NOT NULL REFERENCES shops(id) ON DELETE RESTRICT,
  category_id bigint      NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
  name        text        NOT NULL,
  slug        text        NOT NULL,
  status      text        NOT NULL DEFAULT 'published'
              CHECK (status IN ('draft','published','archived')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  deleted_at  timestamptz
);

CREATE TABLE skus (
  id            bigint       PRIMARY KEY,
  product_id    bigint       NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  code          text         NOT NULL UNIQUE,
  variant_label text         NOT NULL,        -- 'Đỏ / M'
  price         numeric(12,2) NOT NULL CHECK (price >= 0),
  is_default    boolean      NOT NULL DEFAULT false
);

-- "Tối đa 1 SKU mặc định mỗi sản phẩm" — partial unique index
CREATE UNIQUE INDEX skus_one_default_per_product
  ON skus (product_id) WHERE is_default;

CREATE TABLE inventories (
  sku_id         bigint  PRIMARY KEY REFERENCES skus(id) ON DELETE CASCADE,
  stock_on_hand  integer NOT NULL CHECK (stock_on_hand >= 0),
  stock_reserved integer NOT NULL DEFAULT 0 CHECK (stock_reserved >= 0),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT inventories_reserved_le_on_hand
    CHECK (stock_reserved <= stock_on_hand)
);

-- ─── Đơn hàng ───────────────────────────────────────────────────────────────
CREATE TABLE orders (
  id           bigint       PRIMARY KEY,
  order_number text         NOT NULL UNIQUE,
  customer_id  bigint       NOT NULL REFERENCES customers(id) ON DELETE RESTRICT,
  shop_id      bigint       NOT NULL REFERENCES shops(id) ON DELETE RESTRICT,
  status       text         NOT NULL
               CHECK (status IN ('pending','confirmed','shipping','delivered','cancelled')),
  total_amount numeric(12,2) NOT NULL CHECK (total_amount >= 0),
  placed_at    timestamptz  NOT NULL
);

CREATE TABLE order_items (
  id           bigint       PRIMARY KEY,
  order_id     bigint       NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  sku_id       bigint       REFERENCES skus(id) ON DELETE SET NULL,
  product_name text         NOT NULL,          -- SNAPSHOT
  unit_price   numeric(12,2) NOT NULL CHECK (unit_price >= 0),
  quantity     integer      NOT NULL CHECK (quantity > 0),
  line_total   numeric(12,2) GENERATED ALWAYS AS (unit_price * quantity) STORED
);

-- ─── Đánh giá ───────────────────────────────────────────────────────────────
CREATE TABLE reviews (
  id          bigint      PRIMARY KEY,
  product_id  bigint      NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  customer_id bigint      NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
  rating      smallint    NOT NULL CHECK (rating BETWEEN 1 AND 5),
  comment     text,
  created_at  timestamptz NOT NULL DEFAULT now()
);

-- ─── Index: CHỈ những cái bắt buộc cho tính đúng đắn ────────────────────────
-- Index cho hiệu năng là BÀI TẬP của bạn ở track 5-performance.
-- Đọc 5-performance/01-indexing-and-explain.md trước khi thêm bất kỳ index nào.

COMMENT ON TABLE order_items IS
  'unit_price và product_name là SNAPSHOT lúc đặt hàng, KHÔNG tham chiếu giá hiện tại';

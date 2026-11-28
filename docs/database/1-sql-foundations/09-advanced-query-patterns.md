# 09 — Mẫu truy vấn nâng cao: dịch từ aggregation pipeline sang SQL

> Bốn module vừa rồi dạy bạn từng công cụ: gom nhóm, subquery và CTE, window function, ghi dữ liệu. Module này **ghép** chúng lại quanh những câu hỏi thật mà dự án E-Commerce cần trả lời.
>
> Doc này tổ chức theo **các câu hỏi thật mà dự án cần trả lời**, không theo danh sách cú pháp. Mỗi mục: câu hỏi nghiệp vụ → cách Mongo làm → cách SQL làm → vì sao SQL làm thế.
>
> Trọng tâm: **năm kỹ thuật** mà người mới từ Mongo hay không biết là có — `DISTINCT ON`, window function, `LATERAL`, `ON CONFLICT`, và `json_agg`. Biết năm cái này là bạn viết SQL như người đã dùng nó nhiều năm.

**Điều kiện:** [module 05](./05-aggregation-and-grouping.md) · [module 06](./06-subqueries-and-ctes.md) · [module 07](./07-window-functions.md) · [module 08](./08-dml-and-upsert.md) · [DB thực hành](../labs/01-setup.md)

> Mọi ví dụ chạy trên [DB thực hành](../labs/README.md). Vài mẫu cần bảng mà DB thực hành không có (bình luận, giỏ hàng) — khi đó ví dụ **tự tạo một bảng nhỏ** ngay tại chỗ để bạn chạy được.

---

## Mục lục

1. [JOIN — không phải `$lookup`](#1-join--không-phải-lookup)
2. [Thay `populate()`: hai cách, chọn đúng cách](#2-thay-populate-hai-cách-chọn-đúng-cách)
3. [Aggregate: GROUP BY, HAVING, FILTER](#3-aggregate-group-by-having-filter)
4. [Window function — thứ Mongo làm rất khổ](#4-window-function--thứ-mongo-làm-rất-khổ)
5. [DISTINCT ON — lấy hàng mới nhất mỗi nhóm](#5-distinct-on--lấy-hàng-mới-nhất-mỗi-nhóm)
6. [LATERAL — top N mỗi nhóm](#6-lateral--top-n-mỗi-nhóm)
7. [CTE và WITH RECURSIVE cho cây bình luận](#7-cte-và-with-recursive-cho-cây-bình-luận)
8. [UPSERT giỏ hàng với ON CONFLICT](#8-upsert-giỏ-hàng-với-on-conflict)
9. [Phân trang: offset vs keyset](#9-phân-trang-offset-vs-keyset)
10. [Trả về dữ liệu lồng nhau bằng json_agg](#10-trả-về-dữ-liệu-lồng-nhau-bằng-json_agg)
11. [Bài tập](#11-bài-tập)

---

## 1. JOIN — không phải `$lookup`

### Bốn loại JOIN, đủ để làm mọi việc

```sql
-- INNER: chỉ hàng khớp ở CẢ HAI bên
SELECT p.name, s.name FROM products p
INNER JOIN shops s ON s.id = p.shop_id;

-- LEFT: mọi hàng bên trái, NULL nếu không khớp
SELECT s.id, oi.order_id FROM skus s
LEFT JOIN order_items oi ON oi.sku_id = s.id;
--  ↑ SKU chưa từng bán vẫn xuất hiện, order_id = NULL

-- FULL OUTER: mọi hàng cả hai bên (hiếm dùng — thường là dấu hiệu mô hình sai)
-- CROSS: tích Descartes (dùng để sinh matrix biến thể!)
```

### Ba cái bẫy JOIN

**Bẫy 1 — `LEFT JOIN` bị biến thành `INNER JOIN` bởi `WHERE`**

```sql
-- ❌ Đây KHÔNG còn là LEFT JOIN
SELECT count(DISTINCT s.id)
FROM skus s
LEFT JOIN order_items oi ON oi.sku_id = s.id
WHERE oi.quantity >= 2;
-- SKU chưa bán → oi.quantity = NULL
-- → NULL >= 2 là NULL (không TRUE) → hàng bị LOẠI
-- → LEFT JOIN thành vô nghĩa

-- ✅ Điều kiện về bảng bên phải phải đặt trong ON
SELECT count(DISTINCT s.id)
FROM skus s
LEFT JOIN order_items oi ON oi.sku_id = s.id AND oi.quantity >= 2;
```

→ **Phải thấy:** câu ❌ ra **40.000**, câu ✅ ra **50.000**. · **Ý nghĩa:** 10.000 SKU chưa từng bán biến mất khỏi câu ❌ mà không có lỗi nào.

Đây là lỗi phổ biến nhất khi mới viết SQL, và nó **âm thầm** — query chạy, chỉ là trả thiếu hàng. Quy tắc: **điều kiện lọc bảng bên trái → `WHERE`; điều kiện lọc bảng bên phải của LEFT JOIN → `ON`.**

**Bẫy 2 — JOIN một-nhiều làm nhân bản hàng**

```sql
-- Sản phẩm có 4 SKU → xuất hiện 4 lần
SELECT p.name, s.price FROM products p JOIN skus s ON s.product_id = p.id
WHERE p.id = 3;

-- 💥 Và nếu bạn đếm review ở đây, con số SAI:
SELECT p.id, count(r.id) AS so_review     -- mỗi review bị đếm 4 lần!
FROM products p
JOIN skus s    ON s.product_id = p.id
JOIN reviews r ON r.product_id = p.id
WHERE p.id IN (1, 2, 3)
GROUP BY p.id;
```

→ **Phải thấy:** `so_review` ra 8 · 12 · 16, trong khi mỗi sản phẩm chỉ có **4** review. · **Ý nghĩa:** sai đúng bằng số SKU của từng sản phẩm (2 · 3 · 4).

Đây là bug **rất nguy hiểm** vì nó ra số, chỉ là số sai. Nó gọi là *fan-out* ([module 04 mục 5](./04-joins-from-first-principles.md#5-bẫy-2--fan-out-khi-join-nhân-bản-dữ-liệu)). Cách tránh: aggregate ở subquery trước, hoặc dùng `LATERAL` (mục 6), hoặc `count(DISTINCT ...)`.

Đặc biệt nguy hiểm khi JOIN **hai** bảng con: sản phẩm có 4 SKU và 4 review → 16 hàng, và mọi aggregate sai theo cách khó phát hiện.

**Bẫy 3 — quên rằng `NULL` không JOIN được với `NULL`**

```sql
-- order_items.sku_id có thể NULL (ON DELETE SET NULL)
-- → những dòng đó KHÔNG xuất hiện trong INNER JOIN
SELECT count(*) FROM order_items oi JOIN skus s ON s.id = oi.sku_id;
-- 744.526, không phải 750.000: nếu bạn đang tính doanh thu,
-- bạn vừa mất 5.474 dòng của SKU đã xóa
```

### JOIN vs `$lookup`: khác biệt thật

| | MongoDB `$lookup` | PostgreSQL `JOIN` |
| --- | --- | --- |
| Thuật toán | Luôn nested loop | Planner chọn: Nested Loop / Hash / Merge theo dữ liệu |
| Nhiều bảng | Mỗi `$lookup` là một stage nữa, chi phí cộng dồn | Planner **sắp lại thứ tự** JOIN để tối ưu |
| Index | Cần index đúng, tự lo | Planner dùng statistics chọn |
| Kết quả | Mảng lồng | Bảng phẳng (mục 10 để làm lồng lại) |

Điểm quan trọng: **Postgres tự sắp lại thứ tự JOIN.** Bạn viết `A JOIN B JOIN C`, nó có thể chạy `B JOIN C` trước rồi JOIN `A` nếu rẻ hơn. Bạn viết theo cách dễ đọc nhất, optimizer lo phần còn lại. Với `$lookup`, thứ tự bạn viết là thứ tự chạy.

---

## 2. Thay `populate()`: hai cách, chọn đúng cách

Đây là câu hỏi thực tế đầu tiên khi bạn chuyển code từ Mongoose.

`populate()` thực chất là: query chính, rồi query thứ hai lấy các document liên quan, rồi ghép ở tầng application. Ở SQL bạn có hai lựa chọn — và cả hai đều hợp lệ tùy tình huống.

### Cách A — Một query có JOIN

```sql
SELECT
  p.id, p.name,
  s.id AS shop_id, s.name AS shop_name, s.city AS shop_city
FROM products p
JOIN shops s ON s.id = p.shop_id
WHERE p.status = 'published'
LIMIT 20;
```

**Dùng khi:** quan hệ nhiều-một (mỗi product có 1 shop). Không nhân bản hàng, một round-trip.

### Cách B — Hai query rồi ghép ở app (data loader pattern)

```sql
-- Query 1
SELECT * FROM products WHERE status = 'published' LIMIT 20;
-- Query 2 (với các shop_id thu được)
SELECT * FROM shops WHERE id = ANY($1);    -- $1 = mảng id, ví dụ '{2,3,4}'
```

**Dùng khi:** quan hệ một-nhiều mà cách A sẽ nhân bản nhiều dữ liệu. Ví dụ 20 sản phẩm × 4 SKU × 4 review = 320 hàng, mỗi hàng lặp lại toàn bộ dữ liệu product.

Chú ý `= ANY($1)` — đây là cách truyền mảng vào Postgres, tương đương `IN (...)` nhưng nhận một parameter thay vì n parameter. Nó tránh việc phải build câu SQL động với số dấu `$` thay đổi (và tránh cả nguy cơ SQL injection khi làm việc đó sai). Thử trong `psql` bằng mảng hằng: `SELECT * FROM shops WHERE id = ANY('{2,3,4}');`

### Vấn đề N+1 — lỗi bạn sẽ mắc

```typescript
// ❌ 1 + 20 = 21 query
const products = await getProducts()          // 1 query
for (const p of products) {
  p.shop = await getShop(p.shop_id)           // 20 query!
}
```

Đây là bug hiệu năng phổ biến nhất khi dùng ORM, và nó **không lộ ra ở dev** (20 query trên localhost = 20ms) mà lộ ở production (20 query × 15ms network = 300ms cho một request).

Ba cách chữa:
1. JOIN (cách A)
2. Batch load: thu mọi `shop_id`, một query `= ANY($1)`, ghép bằng `Map` (cách B)
3. `json_agg` để DB trả luôn cấu trúc lồng (mục 10)

> **Cách phát hiện N+1:** bật log SQL ở dev (`log_statement = 'all'` hoặc log của ORM). Nếu một request in ra 30 dòng query, bạn có N+1. Đây là kiểm tra 30 giây mà rất ít người làm.

**⏸️ THỰC HÀNH 2.1** — tự đo cái giá của N+1 ngay trong `psql`:

```sql
\timing on
-- Cách 1 query (JOIN)
SELECT p.id, p.name, s.name AS shop
FROM products p JOIN shops s ON s.id = p.shop_id
WHERE p.status = 'published' LIMIT 20;

-- Mô phỏng N+1: 1 query lấy product + 20 query lấy shop
SELECT id, shop_id FROM products WHERE status = 'published' LIMIT 20;
SELECT name FROM shops WHERE id = 1;
SELECT name FROM shops WHERE id = 2;
```

→ **Ý nghĩa:** trên localhost chênh lệch nhỏ, nhưng production mỗi query tốn thêm ~10–15ms network. 20 query = **thêm 300ms cho một request**. Đó là lý do N+1 chỉ lộ ra khi deploy.


### Quy tắc chọn

```
Quan hệ nhiều-một (product → shop)?
    → JOIN. Không nhân bản, một round-trip.

Quan hệ một-nhiều, cần MỌI hàng con (product → skus)?
    → json_agg (mục 10) HOẶC 2 query + ghép ở app.
      Đừng JOIN phẳng rồi tự gom ở app — bạn truyền dữ liệu lặp qua network vô ích.

Quan hệ một-nhiều, chỉ cần TOP N hoặc MỘT hàng con (product → SKU rẻ nhất)?
    → LATERAL (mục 6) hoặc DISTINCT ON (mục 5).
```

---

## 3. Aggregate: GROUP BY, HAVING, FILTER

Cú pháp đầy đủ ở [module 05](./05-aggregation-and-grouping.md). Ở đây là cách nó trả lời câu hỏi thật.

### Cơ bản, và luật vàng của GROUP BY

> *"Shop nào có doanh thu trên 1 tỷ trong 30 ngày gần nhất?"*

```sql
SELECT
  s.name                          AS shop_name,
  count(*)                        AS order_count,
  sum(o.total_amount)             AS revenue,
  avg(o.total_amount)             AS avg_order_value,
  min(o.placed_at)                AS first_order,
  max(o.placed_at)                AS last_order
FROM orders o
JOIN shops s ON s.id = o.shop_id
WHERE o.placed_at > (SELECT max(placed_at) FROM orders) - interval '30 days'
  AND o.status = 'delivered'
GROUP BY s.id, s.name
HAVING sum(o.total_amount) > 1000000000
ORDER BY revenue DESC;
```

→ **Phải thấy:** 50 shop. Đứng đầu là `Shop 74` với 91 đơn và **1.871.124.000** doanh thu. Thử bỏ điều kiện `HAVING` để thấy ngưỡng làm thay đổi số nhóm. Bài dùng đơn mới nhất làm mốc, còn báo cáo thật có thể lấy mốc chốt sổ hoặc thời điểm hiện tại.

**Luật vàng:** mọi cột trong `SELECT` phải hoặc (a) nằm trong `GROUP BY`, hoặc (b) nằm trong hàm aggregate — với **một** ngoại lệ ngay dưới đây.

Đây là chỗ người mới hay bị lỗi `column "s.name" must appear in the GROUP BY clause`. Postgres nghiêm ngặt hơn MySQL ở đây — và sự nghiêm ngặt đó là đúng, vì "tên shop của một nhóm 500 đơn" là câu hỏi vô nghĩa nếu tên không phải thuộc tính của nhóm.

*(Ngoại lệ: `GROUP BY s.id` là đủ nếu `s.id` là PK — Postgres suy ra được `s.name` phụ thuộc hàm vào nó, [module 05 mục 3](./05-aggregation-and-grouping.md#ngoại-lệ-phụ-thuộc-hàm-vào-khóa-chính). Nhưng viết cả hai thì rõ ràng hơn.)*

**`WHERE` vs `HAVING`:** `WHERE` lọc **trước** khi nhóm (từng hàng), `HAVING` lọc **sau** khi nhóm (từng nhóm). Điều kiện trên hàng thì đặt vào `WHERE` — rõ nghĩa hơn, dù planner thường tự đẩy điều kiện không có aggregate từ `HAVING` xuống ([module 05 mục 7](./05-aggregation-and-grouping.md#7-năm-lỗi-thường-gặp), lỗi ④).

### `FILTER` — kỹ thuật rất đáng biết

Đếm nhiều điều kiện trong **một** lần quét:

```sql
SELECT
  shop_id,
  count(*)                                          AS total,
  count(*) FILTER (WHERE status = 'delivered')       AS delivered,
  count(*) FILTER (WHERE status = 'cancelled')       AS cancelled,
  sum(total_amount) FILTER (WHERE status = 'delivered') AS revenue,
  round(100.0 * count(*) FILTER (WHERE status = 'cancelled')
        / nullif(count(*), 0), 2)                    AS cancel_rate_pct
FROM orders
GROUP BY shop_id;
```

Ở Mongo, cùng việc này cần `$group` với `$sum: { $cond: [...] }` cho từng điều kiện — dài và khó đọc. `FILTER` là chuẩn SQL, đọc như tiếng Anh, và chỉ quét bảng **một lần**. (`nullif` ở mẫu số theo đúng quy tắc ở mục 4: mọi phép chia đều có nó.)

Cách cũ hơn (vẫn chạy) là `sum(CASE WHEN ... THEN 1 ELSE 0 END)`. `FILTER` sạch hơn và nhanh hơn một chút. Dùng `FILTER`.

### Bảng dịch từ aggregation pipeline

| Mongo | SQL |
| --- | --- |
| `$match` | `WHERE` |
| `$group` | `GROUP BY` + hàm aggregate |
| `$sum: 1` | `count(*)` |
| `$sum: '$field'` | `sum(field)` |
| `$sum: {$cond: [...]}` | `count(*) FILTER (WHERE ...)` |
| `$avg`, `$min`, `$max` | `avg()`, `min()`, `max()` |
| `$push: '$field'` | `array_agg(field)` |
| `$addToSet` | `array_agg(DISTINCT field)` |
| `$first` (sau sort) | `DISTINCT ON` (mục 5) hoặc `first_value()` window |
| `$project` | danh sách cột trong `SELECT` |
| `$sort` | `ORDER BY` |
| `$limit` / `$skip` | `LIMIT` / `OFFSET` |
| `$lookup` | `JOIN` |
| `$unwind` | `unnest()` hoặc `jsonb_array_elements()` |
| `$facet` | nhiều CTE + `CROSS JOIN` |
| `$setWindowFields` | window function (mục 4) — Postgres mạnh hơn nhiều |
| `$graphLookup` | `WITH RECURSIVE` (mục 7) |

### Hàm ngày tháng bạn sẽ dùng liên tục cho báo cáo

```sql
date_trunc('month', placed_at)          -- gom theo tháng
date_trunc('week',  placed_at)          -- theo tuần (bắt đầu thứ Hai)
date_trunc('day', placed_at AT TIME ZONE 'Asia/Ho_Chi_Minh')  -- ⚠️ theo ngày GIỜ VN
extract(dow FROM placed_at)             -- thứ trong tuần (0=CN)
extract(hour FROM placed_at)            -- giờ trong ngày
now() - interval '30 days'              -- 30 ngày trước
generate_series(...)                    -- sinh dãy ngày để lấp ngày không có đơn
```

Dòng thứ ba quan trọng: nếu bạn lưu `timestamptz` (đúng theo module [Kiểu dữ liệu](../2-data-modeling/03-data-types.md)) và báo cáo "doanh thu theo ngày", bạn **phải** chuyển sang timezone địa phương trước khi `date_trunc`. Không làm vậy thì "ngày" của bạn bắt đầu lúc 7 giờ sáng giờ VN, và mọi số liệu lệch.

> Trên DB thực hành, `extract(hour ...)` không dạy được gì: mọi đơn có **cùng một giờ** trong ngày ([đặc điểm dữ liệu](../labs/README.md#đặc-điểm-dữ-liệu-cần-biết)). Báo cáo "theo giờ" chỉ ra một cột. Dữ liệu thật thì khác.

`generate_series` cho báo cáo là mẹo hay: `LEFT JOIN` dãy ngày với dữ liệu thật để những ngày không có đơn hiện `0` thay vì bị thiếu dòng — thứ mà biểu đồ frontend cần. Bài 8 bắt bạn làm đúng việc này.

---

## 4. Window function — thứ Mongo làm rất khổ

Lý thuyết và frame ở [module 07](./07-window-functions.md). Ở đây là ba câu hỏi thật.

### Nó là gì

Aggregate thường **gộp** nhiều hàng thành một. Window function **tính trên một nhóm hàng nhưng giữ nguyên từng hàng**.

```sql
SELECT
  p.shop_id, s.id AS sku_id, s.price,
  round(avg(s.price) OVER (PARTITION BY p.shop_id), 0)           AS shop_avg_price,
  s.price - round(avg(s.price) OVER (PARTITION BY p.shop_id), 0) AS diff_from_avg
FROM skus s
JOIN products p ON p.id = s.product_id
WHERE p.shop_id = 1;
-- Mỗi SKU vẫn là một hàng, nhưng biết được giá trung bình của shop mình
```

Không có window function, bạn phải self-join với một subquery aggregate — dài hơn và chậm hơn.

### Các hàm bạn sẽ dùng thật

```sql
-- XẾP HẠNG
row_number() OVER (PARTITION BY shop_id ORDER BY revenue DESC)  -- 1,2,3,4 (không trùng)
rank()       OVER (...)                                          -- 1,2,2,4 (nhảy số khi bằng)
dense_rank() OVER (...)                                          -- 1,2,2,3 (không nhảy)
ntile(4)     OVER (...)                                          -- chia thành 4 phần (quartile)

-- SO SÁNH VỚI HÀNG KHÁC
lag(revenue, 1)  OVER (ORDER BY month)   -- giá trị tháng trước
lead(revenue, 1) OVER (ORDER BY month)   -- giá trị tháng sau
first_value(price) OVER (PARTITION BY product_id ORDER BY price)  -- giá thấp nhất

-- CỘNG DỒN
sum(total_amount) OVER (ORDER BY placed_at ROWS UNBOUNDED PRECEDING)   -- running total
avg(doanh_thu) OVER (ORDER BY ngay ROWS BETWEEN 6 PRECEDING AND CURRENT ROW)  -- 7 HÀNG gần nhất
```

### Ví dụ thật: tăng trưởng doanh thu tháng qua tháng

Câu hỏi business kinh điển, và nó **rất khổ** ở Mongo:

```sql
WITH monthly AS (
  SELECT
    date_trunc('month', placed_at) AS month,
    shop_id,
    sum(total_amount) AS revenue
  FROM orders
  WHERE status = 'delivered'
  GROUP BY 1, 2
)
SELECT
  month, shop_id, revenue,
  lag(revenue) OVER (PARTITION BY shop_id ORDER BY month) AS prev_month,
  round(
    100.0 * (revenue - lag(revenue) OVER (PARTITION BY shop_id ORDER BY month))
    / nullif(lag(revenue) OVER (PARTITION BY shop_id ORDER BY month), 0),
    2
  ) AS growth_pct
FROM monthly
ORDER BY shop_id, month;
```

Chú ý `nullif(..., 0)` — chống chia cho 0 khi tháng trước doanh thu bằng 0. Không có nó, query fail với `division by zero`. Đây là thói quen tốt: **mọi phép chia trong SQL nên có `nullif` ở mẫu số**.

> Tháng đầu và tháng cuối của dữ liệu thực hành chỉ có **một phần** tháng, nên `growth_pct` ở hai đầu trông bất thường. Báo cáo thật cũng gặp đúng chuyện này với tháng hiện tại — hãy ghi chú hoặc loại tháng chưa trọn.

### Ví dụ: top 3 sản phẩm bán chạy mỗi shop

```sql
WITH sales AS (
  SELECT
    o.shop_id, oi.sku_id, oi.product_name,
    sum(oi.quantity) AS units_sold,
    row_number() OVER (
      PARTITION BY o.shop_id
      ORDER BY sum(oi.quantity) DESC, oi.sku_id     -- sku_id: luật hòa
    ) AS rn
  FROM order_items oi
  JOIN orders o ON o.id = oi.order_id
  WHERE o.status = 'delivered'
  GROUP BY o.shop_id, oi.sku_id, oi.product_name
)
SELECT shop_id, product_name, units_sold
FROM sales WHERE rn <= 3
ORDER BY shop_id, rn;
```

**Chi tiết đáng học:** window function được đánh giá **sau** `GROUP BY`, nên `row_number() OVER (ORDER BY sum(...))` là hợp lệ — nó xếp hạng trên kết quả đã nhóm. Đây là thứ trông kỳ lạ lúc đầu nhưng rất tiện khi hiểu.

Và `WHERE rn <= 3` phải ở query ngoài, không thể ở cùng cấp với window function — vì `WHERE` chạy trước window. Đó là lý do phải bọc vào CTE.

> Trên DB thực hành, top 3 của mỗi shop thường **hòa nhau** về `units_sold` (shop 2: ba sản phẩm cùng 24). Không có `oi.sku_id` làm tie-breaker, `row_number()` chọn bừa và kết quả đổi giữa các lần chạy.

---

## 5. DISTINCT ON — lấy hàng mới nhất mỗi nhóm

Đây là **cú pháp riêng của Postgres** (không có ở SQL chuẩn) và nó cực tiện.

**Câu hỏi:** "lấy SKU rẻ nhất của mỗi sản phẩm" — để hiện "từ 199.000đ" ở trang danh sách.

Cách chuẩn SQL — dài dòng:
```sql
SELECT * FROM (
  SELECT *, row_number() OVER (PARTITION BY product_id ORDER BY price, id) rn
  FROM skus
) t WHERE rn = 1;
```

Cách Postgres — một dòng:
```sql
SELECT DISTINCT ON (product_id) product_id, id, price
FROM skus
ORDER BY product_id, price, id;
```

**Luật của `DISTINCT ON`:** cột trong `DISTINCT ON (...)` phải là **các cột đầu tiên** của `ORDER BY`. Postgres sắp xếp rồi lấy hàng đầu của mỗi nhóm. Các cột còn lại của `ORDER BY` quyết định hàng **nào** là "đầu" — thêm `id` vào cuối để hai SKU cùng giá không bị chọn bừa.

### Ba ứng dụng trong dự án

```sql
-- SKU rẻ nhất mỗi sản phẩm CÒN BÁN (bỏ sản phẩm đã xóa mềm)
SELECT DISTINCT ON (s.product_id) s.product_id, s.id, s.price
FROM skus s JOIN products p ON p.id = s.product_id
WHERE p.deleted_at IS NULL
ORDER BY s.product_id, s.price, s.id;

-- Đơn gần nhất của mỗi khách
SELECT DISTINCT ON (customer_id) customer_id, id, placed_at
FROM orders ORDER BY customer_id, placed_at DESC, id DESC;

-- Review mới nhất của mỗi sản phẩm
SELECT DISTINCT ON (product_id) product_id, id, rating, created_at
FROM reviews ORDER BY product_id, created_at DESC, id DESC;
```

`DISTINCT ON` dùng được index rất tốt: với index `(product_id, price)`, query SKU rẻ nhất là một lần quét index, không sort. So sánh với `row_number()` phải quét toàn bộ rồi sắp — chênh lệch lớn trên bảng lớn.

**⏸️ THỰC HÀNH 5.1** — đo `DISTINCT ON` với và không có index:

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT DISTINCT ON (product_id) product_id, id, price
FROM skus ORDER BY product_id, price ASC;

CREATE INDEX IF NOT EXISTS skus_prod_price_tmp ON skus (product_id, price);

EXPLAIN (ANALYZE, BUFFERS)
SELECT DISTINCT ON (product_id) product_id, id, price
FROM skus ORDER BY product_id, price ASC;
```

→ **Phải thấy:** lần 2 node `Sort` **biến mất**, thay bằng `Index Scan`. · **Ghi lại chênh lệch thời gian.**

*(Dọn: `DROP INDEX skus_prod_price_tmp;`)*


---

## 6. LATERAL — top N mỗi nhóm

`DISTINCT ON` lấy được **một** hàng mỗi nhóm. Lấy **N** hàng thì cần `LATERAL`.

`LATERAL` cho phép subquery **tham chiếu tới cột của bảng bên trái** — nghĩa là "với mỗi hàng bên trái, chạy query này".

```sql
-- 3 SKU rẻ nhất của mỗi sản phẩm
SELECT p.id, p.name, sk.id AS sku_id, sk.price
FROM products p
LEFT JOIN LATERAL (
  SELECT id, price
  FROM skus
  WHERE product_id = p.id       -- ← tham chiếu p.id: đây là điều LATERAL cho phép
  ORDER BY price, id
  LIMIT 3
) sk ON true
WHERE p.status = 'published'
  AND p.shop_id = 2;            -- chưa có index skus.product_id: giới hạn 1 shop cho nhanh
```

`ON true` vì điều kiện ghép đã nằm trong subquery. `LEFT JOIN LATERAL` giữ được sản phẩm không có SKU nào.

### Ứng dụng thật: trang danh sách sản phẩm

Đây là query nóng của mọi e-commerce — và nó cần **nhiều thứ khác nhau** từ nhiều bảng:

```sql
SELECT
  p.id, p.name,
  gia.min_price, gia.max_price,
  rv.so_review, rv.diem_tb,
  kho.total_available
FROM (
  SELECT id, name, created_at FROM products
  WHERE status = 'published' AND deleted_at IS NULL
  ORDER BY created_at DESC, id DESC
  LIMIT 20                              -- ← chốt 20 sản phẩm TRƯỚC
) p
LEFT JOIN LATERAL (
  SELECT min(price) AS min_price, max(price) AS max_price
  FROM skus WHERE product_id = p.id
) gia ON true
LEFT JOIN LATERAL (
  SELECT count(*) AS so_review, round(avg(rating), 1) AS diem_tb
  FROM reviews WHERE product_id = p.id
) rv ON true
LEFT JOIN LATERAL (
  SELECT sum(i.stock_on_hand - i.stock_reserved) AS total_available
  FROM skus s JOIN inventories i ON i.sku_id = s.id
  WHERE s.product_id = p.id
) kho ON true
ORDER BY p.created_at DESC, p.id DESC;
```

Ba điều đáng chú ý:

1. **Không có fan-out.** Mỗi `LATERAL` trả đúng một hàng, nên 20 sản phẩm ra đúng 20 hàng. Nếu dùng JOIN phẳng, bạn sẽ có 20 × số SKU × số review hàng và phải `GROUP BY` để gom lại — chậm hơn và dễ sai
2. **Chốt `LIMIT 20` trong subquery, đừng tin planner tự làm.** Viết `FROM products p ... ORDER BY p.created_at DESC LIMIT 20` ở query ngoài trông tương đương, nhưng trên DB thực hành planner chọn chạy ba `LATERAL` cho **cả ~15.800 sản phẩm** rồi mới sắp và lấy 20 — máy kiểm chứng mất **gần 2 phút**, so với **dưới 0,2 giây** cho bản trên. `EXPLAIN` là cách duy nhất để biết `Limit` nằm trên hay dưới các `Nested Loop`
3. Đây chính là chỗ mà `price_min`/`price_max` cache (module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md)) đáng giá — nếu có cache, `LATERAL` đầu tiên biến mất. Chạy `EXPLAIN` cả hai cách để **thấy** chênh lệch trước khi quyết định cache

### `LATERAL` vs subquery tương quan trong SELECT

```sql
-- Cách này cũng chạy, nhưng chỉ trả về ĐƯỢC MỘT giá trị mỗi subquery
SELECT p.id,
  (SELECT min(price) FROM skus WHERE product_id = p.id) AS min_price,
  (SELECT max(price) FROM skus WHERE product_id = p.id) AS max_price
FROM products p
WHERE p.shop_id = 1;
-- → quét skus HAI lần cho mỗi sản phẩm
```

`LATERAL` trả về **nhiều cột trong một lần quét**. Với 2–3 giá trị từ cùng một bảng, `LATERAL` rõ ràng hơn và nhanh hơn.

---

## 7. CTE và WITH RECURSIVE cho cây bình luận

### CTE thường — đặt tên cho từng bước

```sql
WITH delivered_orders AS (
  SELECT * FROM orders
  WHERE status = 'delivered'
    AND placed_at > (SELECT max(placed_at) FROM orders) - interval '30 days'
),
shop_revenue AS (
  SELECT shop_id, sum(total_amount) AS revenue, count(*) AS order_count
  FROM delivered_orders GROUP BY shop_id
)
SELECT s.name, r.revenue, r.order_count
FROM shop_revenue r JOIN shops s ON s.id = r.shop_id
ORDER BY r.revenue DESC;
```

CTE làm query dài **đọc được**. Nó tương ứng với các stage của aggregation pipeline — nên nếu bạn quen pipeline, CTE là cách tự nhiên nhất để tổ chức SQL.

Về hiệu năng (CTE được inline từ PG12, `MATERIALIZED` / `NOT MATERIALIZED`): xem [module 06 mục 4](./06-subqueries-and-ctes.md#điểm-hiệu-năng-quan-trọng--đã-thay-đổi-ở-pg12).

### `WITH RECURSIVE` — lấy cả cây bình luận

Dự án chính có bảng `comments` với `parent_id` tự tham chiếu. DB thực hành không có, nên tạo một bảng nhỏ cùng hình dạng:

```sql
CREATE TEMP TABLE binh_luan (
  id          int         PRIMARY KEY,
  product_id  bigint      NOT NULL,
  parent_id   int         REFERENCES binh_luan(id),
  customer_id bigint      NOT NULL,
  noi_dung    text        NOT NULL,
  created_at  timestamptz NOT NULL
);
INSERT INTO binh_luan VALUES
  (1, 1, NULL, 11, 'Áo này có size XL không?',   '2026-01-01 09:00+07'),
  (2, 1, 1,    12, 'Có bạn nhé, còn 3 cái.',      '2026-01-01 10:00+07'),
  (3, 1, 2,    11, 'Vậy mình đặt 1 cái.',         '2026-01-01 11:00+07'),
  (4, 1, NULL, 13, 'Giao hàng mấy ngày?',         '2026-01-02 08:00+07'),
  (5, 1, 4,    12, 'Nội thành 2 ngày.',           '2026-01-02 09:00+07'),
  (6, 1, 1,    14, 'Mình mặc XL vừa, form rộng.', '2026-01-03 20:00+07');
```

Ở Mongo bạn cần `$graphLookup` hoặc nhiều query. Ở Postgres:

```sql
WITH RECURSIVE cay AS (
  -- Điểm neo: bình luận gốc của sản phẩm
  SELECT id, parent_id, customer_id, noi_dung, created_at, 0 AS depth,
         ARRAY[created_at] AS sort_path
  FROM binh_luan
  WHERE product_id = 1 AND parent_id IS NULL

  UNION ALL

  -- Bước đệ quy: con của những gì đã tìm được
  SELECT b.id, b.parent_id, b.customer_id, b.noi_dung, b.created_at, c.depth + 1,
         c.sort_path || b.created_at
  FROM binh_luan b
  JOIN cay c ON b.parent_id = c.id
  WHERE c.depth < 5                       -- ⚠️ dây an toàn
)
SELECT repeat('  ', c.depth) || c.noi_dung AS hien_thi, k.full_name
FROM cay c
JOIN customers k ON k.id = c.customer_id
ORDER BY c.sort_path;
```

→ **Phải thấy:** 6 hàng theo thứ tự cây: câu hỏi size XL, ngay dưới là hai trả lời của nó (trả lời lồng `Vậy mình đặt 1 cái.` nằm ngay dưới cha), rồi mới tới câu hỏi giao hàng. Cột `full_name` là `Khách hàng 11`, `Khách hàng 12`...

Ba điểm cần hiểu:

- **`sort_path`** là mảng tích lũy dùng để sắp thứ tự cây đúng cách: mỗi bình luận con nằm ngay dưới cha nó. Không có nó, `ORDER BY created_at` sẽ trộn lẫn các nhánh. PG14+ có `SEARCH DEPTH FIRST BY ...` làm việc này giúp bạn ([module 06 mục 5](./06-subqueries-and-ctes.md#5-cte-đệ-quy))
- **`c.depth < 5`** là dây an toàn. Nếu dữ liệu có vòng (A là cha của B, B là cha của A — có thể xảy ra nếu `parent_id` bị cập nhật sai), đệ quy có thể **chạy vô hạn**. Nhưng như module 06 đã chỉ ra, đi **xuống** từ gốc thì không chạm được vòng: vòng làm cả nhánh **biến mất âm thầm** khỏi kết quả, còn đi **ngược lên** từ một node trong vòng mới treo. Bài 6 cho bạn tự thấy cả hai. Dây an toàn tốt hơn chặn độ sâu là mệnh đề `CYCLE` (PG14+)
- **`UNION ALL`** không phải `UNION` — `UNION` loại trùng và tốn thêm một bước sort

Nếu bạn chỉ cần 2 tầng (như quyết định ở module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md)), đừng dùng đệ quy — `LEFT JOIN` với chính bảng đơn giản hơn nhiều. `WITH RECURSIVE` là công cụ cho cây **sâu không xác định**: cây danh mục sản phẩm, cây tổ chức, chuỗi giới thiệu.

---

## 8. UPSERT giỏ hàng với ON CONFLICT

Cơ chế `ON CONFLICT`, `EXCLUDED`, `DO NOTHING`, partial unique index và `RETURNING` đã có đủ ở [module 08 mục 6](./08-dml-and-upsert.md#6-upsert-với-on-conflict) và [mục 3](./08-dml-and-upsert.md#3-returning--đừng-bỏ-qua). Ở đây chỉ áp nó vào câu hỏi thật của dự án: **"thêm SKU vào giỏ, nếu đã có thì tăng số lượng"**.

DB thực hành không có giỏ hàng, nên tạo một bảng. Dùng bảng **thường** (không `TEMP`) vì bài 4 cần nhiều phiên `psql` cùng nhìn thấy nó:

```sql
CREATE TABLE gio_hang_dong (
  gio_id     bigint      NOT NULL,
  sku_id     bigint      NOT NULL REFERENCES skus(id),
  so_luong   int         NOT NULL CHECK (so_luong > 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (gio_id, sku_id)              -- ← cái ON CONFLICT cần
);

INSERT INTO gio_hang_dong (gio_id, sku_id, so_luong)
VALUES (1, 42, 1)
ON CONFLICT (gio_id, sku_id)
DO UPDATE SET
  so_luong   = gio_hang_dong.so_luong + EXCLUDED.so_luong,
  updated_at = now()
RETURNING gio_id, sku_id, so_luong;
```

→ **Phải thấy:** lần chạy đầu `so_luong = 1`, chạy lại lần nữa `so_luong = 2` — vẫn **một** hàng. · **Ý nghĩa:** một câu, nguyên tử, không có khoảng trống giữa "tìm" và "ghi" để request khác chen vào.

*(Dọn khi xong bài 4: `DROP TABLE gio_hang_dong;`)*

---

## 9. Phân trang: offset vs keyset

### Vấn đề với `OFFSET` (cách dự án đang dùng)

Code hiện tại dùng `skip`/`limit`, tương đương `OFFSET`/`LIMIT`:

```sql
SELECT * FROM orders ORDER BY placed_at DESC, id DESC LIMIT 50 OFFSET 10000;
```

Postgres phải **đọc và bỏ đi 10.000 hàng** để trả về 50 hàng. Chi phí tăng **tuyến tính** theo số trang. Bảng dưới là **minh họa** cho trường hợp đã có index khớp `ORDER BY` (không có index thì mọi trang đều phải sắp cả bảng):

| Trang | OFFSET | Hàng phải đọc | Thời gian điển hình |
| --- | --- | --- | --- |
| 1 | 0 | 50 | 1ms |
| 20 | 1.000 | 1.050 | 8ms |
| 200 | 10.000 | 10.050 | 80ms |
| 2000 | 100.000 | 100.050 | 800ms |

Và có vấn đề thứ hai, tệ hơn: **hàng bị trùng hoặc bị bỏ sót**. Nếu có đơn mới được thêm khi user đang ở trang 3, sang trang 4 họ sẽ thấy lại một đơn đã thấy — hoặc bỏ sót một đơn hoàn toàn. Không có cách nào chữa với `OFFSET`.

### Keyset pagination (cursor pagination)

Thay vì "bỏ 10.000 hàng", nói "cho tôi những hàng **sau** hàng này":

```sql
-- Trang đầu
SELECT id, placed_at, total_amount FROM orders
WHERE status = 'delivered'
ORDER BY placed_at DESC, id DESC
LIMIT 50;

-- Trang sau: truyền (placed_at, id) của hàng CUỐI trang trước
SELECT id, placed_at, total_amount FROM orders
WHERE status = 'delivered'
  AND (placed_at, id) < ($1, $2)     -- ← so sánh row constructor
ORDER BY placed_at DESC, id DESC
LIMIT 50;
```

*(Thử trong `psql`: thay `$1, $2` bằng `placed_at` và `id` của hàng thứ 50 ở trang đầu, ví dụ `('<placed_at bạn thấy>', <id bạn thấy>)`.)*

`(placed_at, id) < ($1, $2)` là **so sánh row constructor** — Postgres so từ trái sang phải, đúng như thứ tự sort. Nó dùng được index `(placed_at DESC, id DESC)` trực tiếp và **thời gian không đổi** dù ở trang nào.

Vì sao cần `id` làm tie-breaker: nếu hai đơn có cùng `placed_at`, thứ tự giữa chúng không xác định → phân trang có thể bỏ sót hoặc lặp. Trên DB thực hành điều này xảy ra **liên tục**: mọi đơn có cùng giờ trong ngày, nên mỗi ngày có hàng trăm đơn hòa nhau về `placed_at`. **Luôn thêm một cột unique vào cuối `ORDER BY`** khi làm keyset pagination.

### So sánh

| | OFFSET | Keyset |
| --- | --- | --- |
| Hiệu năng trang sâu | Tệ, tăng tuyến tính | **Không đổi** |
| Nhảy tới trang N bất kỳ | ✅ Được | ❌ Chỉ tiến/lùi tuần tự |
| Hiện "trang 5/200" | ✅ | ❌ (cần `count` riêng, mà `count` cũng đắt) |
| Ổn định khi dữ liệu đổi | ❌ Trùng/sót hàng | ✅ Chính xác |
| Phù hợp | Admin dashboard | **API công khai, infinite scroll, mobile** |

> **Khuyến nghị:** keyset cho API sản phẩm (nơi user scroll), OFFSET cho admin (nơi cần nhảy trang và dữ liệu ít).

### Cái bẫy `COUNT(*)` — và code hiện tại đang mắc

Code hiện tại chạy `countDocuments` **song song** với query lấy dữ liệu (dùng `Promise.all`). Cách làm này hợp lý về mặt latency, nhưng ở Postgres `count(*)` trên bảng lớn với `WHERE` là **quét toàn bộ hàng khớp**. Với 2 triệu sản phẩm published, đó là 2 triệu hàng đọc chỉ để hiện "2.000.000 kết quả".

Bốn cách xử lý:

```sql
-- 1. Ước lượng nhanh từ statistics (gần đúng, tức thì)
SELECT reltuples::bigint AS approx FROM pg_class WHERE relname = 'products';

-- 2. Đếm có chặn trên: "1000+ kết quả" — đủ cho UI
SELECT count(*) FROM (SELECT 1 FROM products WHERE status = 'published' LIMIT 1000) t;

-- 3. Không đếm gì cả: chỉ cần biết "có trang sau không"
--    → lấy LIMIT 51 thay vì 50. Nếu về 51 hàng thì có trang sau.

-- 4. Đếm chính xác, cache lại trong Redis với TTL
```

Cách 3 là cách tôi khuyên cho API sản phẩm — nó **miễn phí** và đáp ứng đúng nhu cầu thật của UI (nút "xem thêm"). Dự án đã có Redis nên cách 4 cũng sẵn hạ tầng.

Người dùng có thật sự cần biết "2.847.193 kết quả"? Google chỉ hiện số ước lượng, và không ai phàn nàn.

---

## 10. Trả về dữ liệu lồng nhau bằng json_agg

Đây là kỹ thuật **thay thế `populate()` triệt để nhất**, và nó làm nhiều người bất ngờ khi biết Postgres làm được.

### Vấn đề

API trả JSON lồng:
```json
{
  "id": 3, "name": "Sản phẩm 3",
  "shop": { "id": 4, "name": "Shop 4", "city": "Cần Thơ" },
  "reviews": [{"rating": 3, "comment": "..."}],
  "skus": [{"id": 9, "price": 1836000, "available": 432}]
}
```

Nhưng SQL trả bảng phẳng. Bạn có thể ghép ở tầng Node.js — hoặc để Postgres làm.

### Postgres dựng JSON được

```sql
SELECT
  p.id, p.name, p.slug,

  jsonb_build_object(
    'id', s.id, 'name', s.name, 'city', s.city
  ) AS shop,

  COALESCE(rv.reviews, '[]'::jsonb) AS reviews,
  COALESCE(sku.skus,   '[]'::jsonb) AS skus

FROM products p
JOIN shops s ON s.id = p.shop_id

LEFT JOIN LATERAL (
  SELECT jsonb_agg(
           jsonb_build_object('rating', r.rating, 'comment', r.comment)
           ORDER BY r.created_at DESC, r.id DESC
         ) AS reviews
  FROM reviews r WHERE r.product_id = p.id
) rv ON true

LEFT JOIN LATERAL (
  SELECT jsonb_agg(
           jsonb_build_object(
             'id', sk.id,
             'code', sk.code,
             'price', sk.price,
             'available', inv.stock_on_hand - inv.stock_reserved
           ) ORDER BY sk.price
         ) AS skus
  FROM skus sk
  JOIN inventories inv ON inv.sku_id = sk.id
  WHERE sk.product_id = p.id
) sku ON true

WHERE p.id = 3 AND p.deleted_at IS NULL;     -- trong code: p.slug = $1
```

→ **Phải thấy:** một hàng; `shop` là `{"id": 4, "city": "Cần Thơ", "name": "Shop 4"}`, `reviews` là mảng 4 phần tử, `skus` là mảng 4 SKU sắp theo giá tăng dần (rẻ nhất `SKU-3-4`, 1.836.000). Bật `\x` cho dễ đọc.

Một query, một round-trip, và tầng application chỉ việc `res.json(rows[0])`.

### Chi tiết quan trọng

`COALESCE(..., '[]'::jsonb)` — `jsonb_agg` trả `NULL` khi không có hàng nào, không phải `[]`. Không có `COALESCE`, frontend nhận `"reviews": null` và crash ở `reviews.map()`. Đây là chi tiết nhỏ gây bug thật. (Trên DB thực hành mọi sản phẩm đều có review nên bạn sẽ không thấy `NULL` — thử với một sản phẩm mới tạo trong transaction.)

### Nên dùng không? Cân thật

| Ưu | Nhược |
| --- | --- |
| Một round-trip, không N+1 | SQL dài, khó đọc hơn |
| Không truyền dữ liệu lặp qua network | Dựng JSON tốn CPU của **DB** — tài nguyên đắt hơn app server |
| Không cần code ghép dữ liệu ở app | Khó test từng phần |
| Cực nhanh cho endpoint đọc | Khó tái sử dụng logic giữa các endpoint |
| Type-safe kém (kết quả là jsonb) | Mất kiểm soát kiểu ở tầng TypeScript |

> **Khuyến nghị:** dùng `json_agg` cho **các endpoint đọc nóng** mà bạn đã đo thấy chậm — trang chi tiết sản phẩm, danh sách sản phẩm. Với endpoint bình thường, JOIN + ghép ở app dễ bảo trì hơn.
>
> Và **đừng dùng nó cho mọi thứ** — DB CPU là tài nguyên khó scale nhất trong hệ thống của bạn (app server thì thêm pod là xong). Đẩy việc dựng JSON xuống DB là đánh đổi tài nguyên đắt lấy tài nguyên rẻ.

Đây là một nguyên tắc đáng nhớ rộng hơn: **khi tối ưu, hãy nghĩ về việc mình đang di chuyển tải sang tài nguyên nào, và tài nguyên đó có dễ scale không.**

---

## 11. Bài tập

### Bài 1 — Dịch 10 query từ code hiện tại

Mở [`src/features/product/repository/index.ts`](../../../src/features/product/repository/index.ts) và các repository khác. Chọn 10 hàm, dịch sang SQL **chạy được trên DB thực hành**. Với mỗi câu, chạy `EXPLAIN (ANALYZE, BUFFERS)` và ghi lại node chính.

Bốn câu bắt buộc phải có:
- `searchProducts` (có filter + sort + phân trang) — trên `products` + `skus`
- `getPublishedProductByShop` — trên `products` + `shops`
- Lấy giỏ hàng đầy đủ (giỏ + các dòng + thông tin SKU + tồn kho) — dùng bảng `gio_hang_dong` ở [mục 8](#8-upsert-giỏ-hàng-với-on-conflict), JOIN sang `skus`, `products`, `inventories`
- Lấy chi tiết đơn hàng đầy đủ — `orders` + `order_items` + `customers` + `shops`

Field nào trong code mà DB thực hành không có (ảnh, `view_count`, `updated_at`...), ghi chú lại và bỏ qua. Danh sách field bị bỏ chính là danh sách cột bạn sẽ thêm khi thiết kế schema thật ở [Track 2](../2-data-modeling/).

<details><summary>Đáp án</summary>

Đáp án mẫu có thể chọn 10 phép dịch sau. Đối chiếu field thực tế của từng repository với schema lab.

| Thao tác | SQL hoặc quan hệ chính |
| --- | --- |
| Tìm sản phẩm | `products` lọc `status = 'published'`, `deleted_at IS NULL` và `EXISTS (SELECT 1 FROM skus WHERE product_id = p.id AND price BETWEEN 100000 AND 500000)`, sắp theo `created_at DESC, id DESC`, `LIMIT 20`. |
| Sản phẩm đã đăng của shop | `products JOIN shops ON shops.id = products.shop_id`, lọc `shop_id`, trạng thái và xóa mềm. |
| Giỏ hàng | `gio_hang_dong` nối `skus` theo `sku_id`, `products` theo `product_id` và `inventories` theo `sku_id`, lọc chủ giỏ. |
| Chi tiết đơn | `orders` nối `customers`, `shops`, `order_items` theo FK, dùng đơn giá đã ghi ở dòng đơn. |
| Tìm SKU | `SELECT * FROM skus WHERE id = 1`. |
| Kiểm tra tồn | `SELECT stock_on_hand - stock_reserved FROM inventories WHERE sku_id = 1`. |
| Sản phẩm theo danh mục | `SELECT id, name FROM products WHERE category_id = 1 AND status = 'published' AND deleted_at IS NULL ORDER BY id LIMIT 20`. |
| Đơn của khách | `SELECT * FROM orders WHERE customer_id = 1 ORDER BY placed_at DESC, id DESC LIMIT 20`. |
| Review sản phẩm | `SELECT * FROM reviews WHERE product_id = 1 ORDER BY created_at DESC, id DESC LIMIT 20`. |
| Thông tin shop | `SELECT id, name, city FROM shops WHERE slug = 'shop-1'`. |

Đề yêu cầu số đo riêng cho từng câu. Ghi node truy cập chính và số hàng thực tế của từng lần chạy. Chỉ báo cáo các trường tồn tại trong schema lab.

</details>

### Bài 2 — Mười câu hỏi báo cáo

Viết SQL trả lời. Đây là những câu business **sẽ** hỏi bạn. "Gần nhất" luôn tính tới **đơn mới nhất** (`days_ago` như [dự án 10](./10-project-50-queries.md#2-luật-chơi)), không tới `now()`:

1. Doanh thu theo tháng, 12 tháng gần nhất, **kể cả tháng không có đơn** (gợi ý: `generate_series` + `LEFT JOIN`). Trên DB thực hành tháng nào cũng có đơn, nên hãy kiểm thử với **shop 1** — shop không có đơn `delivered` nào
2. Top 10 sản phẩm bán chạy 30 ngày qua (theo số lượng và theo doanh thu — hai bảng xếp hạng khác nhau; ghi rõ luật hòa)
3. Top 3 sản phẩm bán chạy **của mỗi shop** (window function)
4. Tỷ lệ hủy đơn theo shop, chỉ shop có ≥ 10 đơn (`FILTER` + `HAVING`)
5. Giá trị đơn trung bình theo tháng, kèm % tăng trưởng so với tháng trước (`lag`)
6. Sản phẩm chưa bao giờ được bán (gợi ý: `NOT EXISTS` — và so sánh với `LEFT JOIN ... IS NULL`, cái nào nhanh hơn? Vì sao?)
7. Số SKU hết hàng (`stock_on_hand = 0`) của mỗi shop — **kể cả shop không có SKU nào hết hàng** (ra 0)
8. Khách "ngủ đông": đơn gần nhất của họ cách đơn mới nhất toàn sàn **từ 180 ngày trở lên**
9. Doanh thu theo **thứ trong tuần** (giờ VN!) để biết ngày cao điểm. *(Không làm "theo giờ trong ngày": mọi đơn trong DB thực hành có cùng một giờ.)*
10. Tỷ lệ khách **mua lặp lại**: bao nhiêu % khách có từ 2 đơn `delivered` trở lên (mẫu số: mọi khách)

Với mỗi câu, tự hỏi: **query này cần index gì?** Rồi kiểm bằng `EXPLAIN`.

<details><summary>Đáp án (các câu có số cố định)</summary>

| Câu | Đáp số |
| --- | --- |
| 1 | Shop 1: **12** dòng, doanh thu đều **0**. Nếu ra 0 dòng, bạn đã `JOIN` thay vì `LEFT JOIN` từ dãy tháng, hoặc lọc `status` ở `WHERE` thay vì ở `ON` |
| 4 | **200** shop đủ điều kiện: **8** shop hủy **100%**, 192 shop **0%** ([đặc điểm dữ liệu](../labs/README.md#đặc-điểm-dữ-liệu-cần-biết)) |
| 6 | **4.000** sản phẩm |
| 7 | **200** dòng: 135 shop có ít nhất 1 SKU hết hàng (nhiều nhất **35**), **65** shop ra 0; tổng **4.199** |
| 8 | **4.461** khách |
| 10 | **96,00%** (48.000 / 50.000) |

Ở câu 2, 3 hãy ghi luật hòa và thử đổi sang cách xếp hạng giữ nguyên nhóm hòa. Ở câu 5, 9 hãy ghi múi giờ dùng để gom nhóm.

</details>

### Bài 3 — Diễn tập fan-out (⭐ bài học phải tự mắc lỗi)

Viết một query **cố ý sai** để tự thấy vấn đề:

```sql
-- Ý định: doanh thu và số review của mỗi sản phẩm
SELECT p.id, p.name, sum(oi.line_total) AS revenue, count(r.id) AS review_count
FROM products p
JOIN skus s         ON s.product_id = p.id
JOIN order_items oi ON oi.sku_id = s.id
JOIN reviews r      ON r.product_id = p.id
GROUP BY p.id, p.name;
```

1. Chạy nó. Ghi lại kết quả cho sản phẩm `id = 2`
2. Tính tay giá trị đúng cho sản phẩm đó (query riêng từng bảng)
3. **So sánh.** `revenue` sai gấp bao nhiêu lần? Nó khớp với số review không? Còn `review_count` sai gấp bao nhiêu, và khớp với cái gì?
4. Sửa bằng ba cách khác nhau: (a) subquery aggregate, (b) `LATERAL`, (c) `count(DISTINCT)` — cách nào **không** sửa được cột `revenue`?
5. `EXPLAIN` cả ba, so sánh

Bài này dạy bạn nhận ra fan-out **bằng mắt** — nhìn thấy hai `JOIN` tới hai bảng con là báo động đỏ ngay.

<details><summary>Đáp án</summary>

Sản phẩm 2: câu sai cho `revenue` **921.480.000,00**, `review_count` **224**. Đúng: tổng giá trị dòng đơn **230.370.000,00** (56 dòng đơn hàng qua 3 SKU), **4** review. `revenue` sai **gấp 4** = số review; `review_count` sai **gấp 56** = số dòng đơn hàng. `count(DISTINCT r.id)` sửa được `review_count` nhưng **không** sửa được `sum(oi.line_total)` — không có "sum distinct theo dòng" an toàn.

Gợi ý hai câu sửa được cả hai cột. Mỗi nhánh tính một chỉ số trên các hàng gốc của nó.

```sql
WITH revenue_per_product AS (
    SELECT s.product_id, sum(oi.line_total) AS revenue
    FROM skus s JOIN order_items oi ON oi.sku_id = s.id
    GROUP BY s.product_id
), reviews_per_product AS (
    SELECT product_id, count(*) AS review_count
    FROM reviews GROUP BY product_id
)
SELECT p.id, p.name, coalesce(s.revenue, 0) AS revenue,
       coalesce(r.review_count, 0) AS review_count
FROM products p
LEFT JOIN revenue_per_product s ON s.product_id = p.id
LEFT JOIN reviews_per_product r ON r.product_id = p.id;

SELECT p.id, p.name, coalesce(s.revenue, 0) AS revenue, r.review_count
FROM products p
CROSS JOIN LATERAL (
    SELECT sum(oi.line_total) AS revenue
    FROM skus s JOIN order_items oi ON oi.sku_id = s.id
    WHERE s.product_id = p.id
) s
CROSS JOIN LATERAL (
    SELECT count(*) AS review_count FROM reviews WHERE product_id = p.id
) r
WHERE p.id = 2;
```

Hai mẫu giữ cả sản phẩm chưa có lượt bán hoặc review. Khi so plan cho sản phẩm 2, thêm cùng `WHERE p.id = 2` vào bản CTE và bản gốc.

</details>

### Bài 4 — UPSERT giỏ hàng

Dùng bảng `gio_hang_dong` ở [mục 8](#8-upsert-giỏ-hàng-với-on-conflict). Viết một câu SQL duy nhất làm: "thêm SKU vào giỏ, nếu đã có thì tăng số lượng".

Rồi test concurrency thật:
```bash
# Chạy 20 request đồng thời cùng thêm 1 SKU vào cùng giỏ
# Kết quả PHẢI là: một dòng, so_luong = 20
seq 20 | xargs -P 20 -I{} psql "$LAB_URL" -c "<câu UPSERT của bạn>"
```
Hoặc một script Node ngắn với `Promise.all`.

Rồi `TRUNCATE gio_hang_dong;` và thử lại với cách **sai** (`SELECT` rồi `INSERT`/`UPDATE`, ví dụ trong một khối `DO` như [module 08 bài 6](./08-dml-and-upsert.md#bài-6--chia-lô)) và xem kết quả sai thế nào. Bạn sẽ thấy `so_luong` < 20, hoặc lỗi unique. **Đây là bài chuẩn bị cho module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md).**

<details><summary>Đáp án</summary>

Cách đúng: **1** dòng, `so_luong = 20`. Máy kiểm chứng với cách sai (`SELECT` → chờ 50 ms → `INSERT` hoặc `UPDATE`): **19** trong 20 phiên lỗi `duplicate key`, chỉ còn `so_luong = 1`. Con số của bạn sẽ khác tùy độ trễ, nhưng gần như không bao giờ là 20.

</details>

### Bài 5 — Keyset pagination

Cài keyset pagination cho danh sách đơn hàng (`orders`, sắp theo `placed_at DESC, id DESC`). Yêu cầu:
- Cursor mã hóa base64 (đừng để lộ `placed_at`/`id` thô trong URL)
- Xử lý được cả tiến và lùi
- So sánh `EXPLAIN` với OFFSET ở trang 1, 100, 1000

Keyset chỉ thắng khi có index khớp `ORDER BY`. Đo **hai lượt**: trước, và sau `CREATE INDEX orders_keyset_tmp ON orders (placed_at DESC, id DESC);` (xong thì `DROP INDEX orders_keyset_tmp;`).

Nộp bảng: `trang | offset (ms) | keyset (ms)` cho cả hai lượt. Chênh lệch ở trang 1000 là con số bạn cần nhớ — và việc lượt không index gần như không chênh là bài học thứ hai.

<details><summary>Đáp án</summary>

Trang đầu dùng `ORDER BY placed_at DESC, id DESC LIMIT n`. Trang tiếp dùng mốc cuối trang hiện tại, thêm `WHERE (placed_at, id) < ($1::timestamptz, $2::bigint)` và giữ nguyên thứ tự. Trang trước dùng mốc đầu trang, điều kiện `>`, sắp tăng dần và đảo kết quả sau `LIMIT`. Mã hóa cả hai giá trị thành một cursor base64url và kiểm tra hai trường khi giải mã. Nếu truyền timestamp qua JavaScript, giữ đủ độ chính xác của giá trị gốc.

Đo với cùng kích thước trang và cùng mốc. Với 20 hàng một trang, bản OFFSET bỏ lần lượt 0, 1.980 và 19.980 hàng. Dùng thông tin ở `Index Cond` và hàng index trả về để giải thích chênh lệch. Base64url là định dạng truyền cursor.

</details>

### Bài 6 — Cây bình luận

Dùng bảng `binh_luan` ở [mục 7](#7-cte-và-with-recursive-cho-cây-bình-luận) (bảng `TEMP` mất khi bạn thoát `psql` — tạo lại nếu cần).

1. Viết `WITH RECURSIVE` lấy toàn bộ cây bình luận của sản phẩm 1, kèm tên khách, sắp đúng thứ tự cây. Viết **hai** bản: một bản dùng mảng `sort_path`, một bản dùng `SEARCH DEPTH FIRST BY created_at SET thu_tu`
2. Viết query tìm **mọi tổ tiên** của bình luận 3 (đi ngược lên)
3. Tự tạo **vòng**: `UPDATE binh_luan SET parent_id = 3 WHERE id = 1;`
   - Chạy lại query 1. Cây còn mấy hàng? Có báo lỗi gì không?
   - Chạy lại query 2 **không có** chặn độ sâu, nhưng thêm `LIMIT 20` ở query ngoài làm dây an toàn. Quan sát
   - Viết lại query 2 bằng mệnh đề `CYCLE id SET co_vong USING duong_di`

Sau đó viết constraint hoặc trigger để **ngăn** vòng xuất hiện ngay từ đầu. (Gợi ý: với cây 2 tầng thì cột `depth` + `CHECK` là đủ — module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md) mục 6 có gợi ý.)

<details><summary>Đáp án</summary>

1. Thứ tự: bình luận **1 → 2 → 3 → 6 → 4 → 5** (6 hàng).
2. Tổ tiên của 3: **2 → 1**.
3. Sau `UPDATE`: query 1 còn **2** hàng (chỉ nhánh 4 → 5) — cả nhánh 1, 2, 3, 6 **biến mất không báo lỗi**, vì bình luận 1 không còn là gốc. Query 2 với `LIMIT 20` ra 20 hàng lặp `3, 2, 1, 3, 2, 1...`. Bản `CYCLE` ra **4** hàng, hàng cuối là bình luận 3 với `co_vong = t`.

</details>

### Bài 7 — json_agg cho trang chi tiết sản phẩm

Viết query trả về **đúng** cấu trúc JSON ở [mục 10](#10-trả-về-dữ-liệu-lồng-nhau-bằng-json_agg), một round-trip, cho một sản phẩm bất kỳ.

Rồi so sánh **ba** cách bằng `EXPLAIN (ANALYZE, BUFFERS)`:
- (a) `json_agg` một query
- (b) JOIN phẳng `products → shops → skus → inventories` và `products → reviews` + gom ở app (đếm xem bao nhiêu hàng trả về — fan-out!)
- (c) 4 query riêng (sản phẩm, shop, review, SKU + tồn kho) + ghép ở app

Đo cả: thời gian DB, số byte truyền, và **số dòng code ở tầng app**. Rồi tự kết luận cách nào bạn sẽ dùng, và **giải thích**. Không có đáp án đúng — có đáp án phù hợp với ưu tiên của bạn.

<details><summary>Đáp án</summary>

Dùng query [mục 10](#10-trả-về-dữ-liệu-lồng-nhau-bằng-json_agg) với `p.id = 1` làm bản (a). Bản (b) ghép hai quan hệ con độc lập: nếu có 2 SKU và 4 review sẽ trả 8 hàng, nên gom theo ID của từng tập khi ghép ở app. Bản (c) đọc sản phẩm, shop, review và SKU kèm tồn bằng bốn câu riêng rồi ghép theo ID. Đặt cùng điều kiện lọc, thứ tự và giới hạn cho review ở cả ba bản. So kết quả JSON, kể cả sản phẩm thiếu review hoặc SKU. Báo cáo thời gian DB, byte của dữ liệu qua driver và số dòng xử lý ở app trên cùng một sản phẩm.

</details>

### Bài 8 — Lấp ngày trống bằng `generate_series` ⭐

Biểu đồ doanh thu theo ngày cần **đủ mọi ngày**, kể cả ngày không bán được gì.

Với **shop 2**, đơn `delivered`, trong 30 ngày gần nhất (`days_ago` từ 0 tới 29): trả về **đúng 30 dòng** `days_ago | so_don | doanh_thu`, ngày không có đơn ghi `0`.

Gợi ý: sinh lịch bằng `generate_series(0, 29) AS days_ago`, rồi `LEFT JOIN` với đơn hàng đã tính sẵn `days_ago`. Ngoài đời bạn sẽ sinh **ngày** (`generate_series(date1, date2, interval '1 day')`) thay vì số; ở đây dùng `days_ago` để luyện theo cùng mốc báo cáo.

Viết thêm bản "ngây thơ" (`GROUP BY` thẳng trên `orders`, không có lịch) và so số dòng.

<details><summary>Đáp án</summary>

**30** dòng; **3** ngày ra 0 (`days_ago` **4, 5, 11**); tổng **71** đơn, **1.396.068.000,00**. Bản không có lịch chỉ ra **27** dòng — biểu đồ sẽ nối thẳng từ ngày 3 sang ngày 6 như thể không có gì xảy ra. Nếu bạn ra 30 dòng nhưng ngày trống có `so_don = 1`, bạn đã dùng `count(*)` thay vì `count(<cột của bảng bên phải>)`.

</details>

### Bài 9 — Chuỗi ngày liên tiếp (gaps and islands) ⭐⭐

> *"Shop 2 đã có lúc bán được hàng nhiều ngày liền không đứt quãng — chuỗi dài nhất là bao nhiêu ngày?"*

Tính trên **mọi** đơn của shop 2 (không lọc trạng thái), theo `days_ago`.

Đây là bài toán kinh điển tên *gaps and islands*. Mẹo: lấy các `days_ago` **khác nhau** của shop, đánh `row_number()` theo `days_ago` tăng dần. Trong một chuỗi ngày liên tiếp, `days_ago` và `row_number()` cùng tăng 1 mỗi bước, nên **hiệu** `days_ago - row_number()` **không đổi** — nó là mã của "hòn đảo". `GROUP BY` theo hiệu đó là ra từng chuỗi.

Trả lời: chuỗi dài nhất có bao nhiêu ngày, từ `days_ago` nào tới `days_ago` nào? Shop 2 có tất cả bao nhiêu chuỗi?

<details><summary>Đáp án</summary>

Chuỗi dài nhất **62** ngày, `days_ago` từ **125** về **64**. Shop 2 có **27** chuỗi. (Đối chiếu: shop 1 có chuỗi dài nhất 85 ngày, `days_ago` 329 → 245, tổng 32 chuỗi.) Nếu ra **hàng trăm** chuỗi ngắn (máy kiểm chứng: 960 chuỗi, dài nhất chỉ 6 "ngày"), bạn quên `DISTINCT` — các đơn cùng ngày làm `row_number()` tăng mà `days_ago` không tăng, nên mỗi hòn đảo bị băm vụn.

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được vì sao đặt điều kiện vào `WHERE` biến `LEFT JOIN` thành `INNER JOIN`
- [ ] Nhận ra fan-out khi nhìn một query, và biết ba cách sửa
- [ ] Dùng được `FILTER` thay vì `CASE WHEN` trong aggregate
- [ ] Viết được `row_number() OVER (PARTITION BY ... ORDER BY ...)` để lấy top N mỗi nhóm, **có tie-breaker**
- [ ] Biết khi nào dùng `DISTINCT ON` và khi nào cần `LATERAL`, và biết chốt `LIMIT` trước `LATERAL`
- [ ] Viết được `ON CONFLICT DO UPDATE` với `EXCLUDED`, và giải thích vì sao nó không có race condition
- [ ] Giải thích được vì sao `OFFSET 10000` chậm, **và** vì sao nó còn có thể trả sai dữ liệu
- [ ] Biết `count(*)` đắt và có 4 cách xử lý
- [ ] Lấp được ngày trống bằng `generate_series` và tìm được chuỗi liên tiếp bằng gaps-and-islands
- [ ] Đã tự gặp bug fan-out ở bài 3 và thấy con số sai bằng mắt

---

**Tiếp theo:** [10 — Dự án 1: 50 truy vấn](./10-project-50-queries.md): bài kiểm tra cuối L0. Qua được nó thì sang L1.

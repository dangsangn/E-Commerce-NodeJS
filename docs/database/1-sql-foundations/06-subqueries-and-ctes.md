# 06 — Subquery và CTE

> Nhớ lại [module 01](./01-relational-model.md#2-mental-model--bảng-là-một-tập-hợp): kết quả của một truy vấn **cũng là một bảng**. Đó là tính chất "đóng" của đại số quan hệ.
>
> Subquery và CTE là cách bạn **khai thác** tính chất đó — ghép các truy vấn lại như ghép hàm. Đây là thứ biến SQL từ ngôn ngữ tra cứu thành ngôn ngữ diễn đạt được logic phức tạp.

**Điều kiện:** [module 02](./02-logical-query-processing.md) · [module 05](./05-aggregation-and-grouping.md)

---

## Mục lục

1. [Overview — vì sao cần lồng truy vấn](#1-overview--vì-sao-cần-lồng-truy-vấn)
2. [Ba loại subquery theo hình dạng kết quả](#2-ba-loại-subquery-theo-hình-dạng-kết-quả)
3. [Tương quan và không tương quan](#3-tương-quan-và-không-tương-quan)
4. [CTE — đặt tên cho từng bước](#4-cte--đặt-tên-cho-từng-bước)
5. [CTE đệ quy](#5-cte-đệ-quy)
6. [LATERAL — subquery nhìn được sang trái](#6-lateral--subquery-nhìn-được-sang-trái)
7. [Chọn cái nào: bảng quyết định](#7-chọn-cái-nào-bảng-quyết-định)
8. [Trade-offs](#8-trade-offs)
9. [Bài tập](#9-bài-tập)

---

## 1. Overview — vì sao cần lồng truy vấn

### Vấn đề

Nhớ [thứ tự xử lý logic](./02-logical-query-processing.md): mỗi câu SQL chạy **một lượt** qua mười bước. Nhưng nhiều câu hỏi cần **nhiều lượt**:

> *"Tìm các đơn hàng có giá trị cao hơn trung bình"*

Bạn cần: lượt ① tính trung bình → lượt ② so từng đơn với nó. Một lượt không làm được.

```sql
SELECT * FROM orders
WHERE total_amount > (SELECT avg(total_amount) FROM orders);
--                    └────────── lượt ① ──────────┘
```

### Ba công cụ, một mục đích

| Công cụ | Hình dạng | Khi nào |
| --- | --- | --- |
| **Subquery** | Lồng trong câu lệnh | Một bước phụ, dùng một lần |
| **CTE** (`WITH`) | Đặt tên trước, dùng sau | Nhiều bước, hoặc dùng lại nhiều lần |
| **LATERAL** | Subquery trong `FROM`, thấy được cột bên trái | Top N mỗi nhóm |

Cả ba đều dựa trên cùng một nguyên lý: **kết quả truy vấn là một bảng, nên lồng được**.

---

## 2. Ba loại subquery theo hình dạng kết quả

Phân loại theo **hình dạng** là cách hữu ích nhất, vì hình dạng quyết định nó dùng được ở đâu.

### ① Scalar subquery — trả về **một giá trị**

Dùng được ở bất cứ đâu một giá trị dùng được:

```sql
-- Trong WHERE
SELECT * FROM orders WHERE total_amount > (SELECT avg(total_amount) FROM orders);

-- Trong SELECT
SELECT p.id, p.name,
       (SELECT count(*) FROM reviews r WHERE r.product_id = p.id) AS so_review
FROM products p;

-- Trong biểu thức
SELECT total_amount - (SELECT min(total_amount) FROM orders) AS chenh_lech FROM orders;
```

> ⚠️ **Nếu scalar subquery trả về nhiều hơn một hàng → lỗi runtime:**
> ```
> ERROR: more than one row returned by a subquery used as an expression
> ```
> Lỗi này chỉ xuất hiện khi dữ liệu đủ điều kiện gây ra nó — nghĩa là nó có thể nằm im ở dev và nổ ở production. Luôn đảm bảo subquery scalar có `LIMIT 1` hoặc aggregate.
>
> Nếu trả về **0 hàng** → cho `NULL`, không lỗi. Cũng cần cẩn thận.

### ② Row subquery — trả về **một hàng nhiều cột**

```sql
SELECT * FROM orders
WHERE (shop_id, status) = (SELECT shop_id, status FROM orders WHERE id = 1);
```

Ít dùng. Nhưng **cú pháp so sánh cả hàng** mà nó dựa vào — vế trái `(shop_id, status)` gọi là *row constructor* — lại rất hữu ích, kể cả khi vế phải **không** phải subquery mà chỉ là một bộ giá trị. Ứng dụng chính là **keyset pagination**:

```sql
-- Không có subquery nào ở đây: hai vế đều là row constructor
WHERE (placed_at, id) < ('2026-01-15 10:00+07', 12345)
ORDER BY placed_at DESC, id DESC LIMIT 50;
```

So sánh row constructor so từ trái sang phải, đúng theo thứ tự sort — nên dùng được index trực tiếp. Chi tiết ở [module 09](./09-advanced-query-patterns.md#9-phân-trang-offset-vs-keyset).

### ③ Table subquery — trả về **nhiều hàng nhiều cột**

Dùng ở `FROM` (phải có alias) hoặc với `IN`/`EXISTS`:

```sql
-- Trong FROM — bắt buộc có alias
SELECT t.shop_id, t.doanh_thu
FROM (SELECT shop_id, sum(total_amount) AS doanh_thu
      FROM orders WHERE status = 'delivered' GROUP BY shop_id) t
WHERE t.doanh_thu > 20000000000;          -- > 20 tỷ: 48 / 200 shop

-- Với IN
SELECT * FROM products WHERE shop_id IN (SELECT id FROM shops WHERE city = 'Hà Nội');

-- Với EXISTS
SELECT * FROM products p
WHERE EXISTS (SELECT 1 FROM reviews r WHERE r.product_id = p.id AND r.rating = 5);
```

---

## 3. Tương quan và không tương quan

Đây là phân loại quan trọng nhất về **hiệu năng**.

### Không tương quan — chạy **một lần**

```sql
SELECT * FROM orders
WHERE total_amount > (SELECT avg(total_amount) FROM orders);
--                    └─ độc lập, không nhắc tới bảng ngoài ─┘
```

PostgreSQL tính `avg` **một lần**, dùng lại cho mọi hàng. Rẻ.

### Tương quan — **về mặt ngữ nghĩa** chạy cho mỗi hàng

```sql
SELECT p.id, p.name,
       (SELECT count(*) FROM reviews r WHERE r.product_id = p.id) AS so_review
--                                            └─ tham chiếu p ─┘
FROM products p;
```

Subquery nhắc tới `p.id` của hàng đang xét → phụ thuộc từng hàng.

### Điều quan trọng: đọc plan, đừng tin quy tắc chung

Nhiều tài liệu nói "subquery tương quan luôn chậm, hãy đổi sang JOIN". Sự thật với PostgreSQL **phụ thuộc vào subquery nằm ở đâu**:

| Vị trí | PostgreSQL làm gì | Trong plan thấy |
| --- | --- | --- |
| `EXISTS` / `IN (subquery)` trong **`WHERE`** | **Viết lại** (pull up) thành semi-join; `NOT EXISTS` thành anti-join | `Hash Semi Join`, `Hash Anti Join`... — không còn subquery |
| Scalar subquery tương quan trong **`SELECT`** | **Không** viết lại. Chạy subquery **một lần cho mỗi hàng** bên ngoài | `SubPlan 1` với `loops=` bằng số hàng bên ngoài |

Nghĩa là: lời khuyên "đổi sang JOIN" **thừa** với `EXISTS`/`IN` trong `WHERE` (optimizer đã tự làm), nhưng **đúng** với scalar subquery trong `SELECT` khi bảng bên trong không có index phù hợp.

Hãy **đọc plan thật** thay vì tin quy tắc chung. Đó chính là bài học của [module 01](./01-relational-model.md#4-khai-báo-vs-mệnh-lệnh--khác-biệt-lớn-nhất): bạn mô tả *cái gì*, optimizer chọn *cách nào* — và bạn cần biết nó **chọn được** những cách nào.

**⏸️ THỰC HÀNH 3.1** — tự kiểm chứng. Giới hạn ở **100 sản phẩm của shop 1**: DB thực hành không có index trên `reviews.product_id`, nên bản `SubPlan` chạy trên toàn bộ 20.000 sản phẩm mất cả phút.

```sql
-- a) Scalar subquery tương quan trong SELECT
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id, (SELECT count(*) FROM reviews r WHERE r.product_id = p.id) FROM products p
WHERE p.shop_id = 1;

-- b) Cùng câu hỏi, viết bằng LEFT JOIN + GROUP BY
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id, count(r.id) FROM products p
LEFT JOIN reviews r ON r.product_id = p.id
WHERE p.shop_id = 1 GROUP BY p.id;

-- c) EXISTS trong WHERE
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM products p
WHERE EXISTS (SELECT 1 FROM reviews r WHERE r.product_id = p.id AND r.rating = 5);
```

→ **Phải thấy:** (a) có `SubPlan 1` với `Seq Scan on reviews ... loops=100` — quét `reviews` **100 lần**; (b) là một `Hash Right Join`, quét `reviews` **một lần**; (a) chậm hơn (b) **hàng chục lần** (máy kiểm chứng: ~340 ms so với ~9 ms). (c) **không có** `SubPlan` mà là một `Hash Right Semi Join` (tên node có thể hơi khác tùy phiên bản), dù chạy trên cả 20.000 sản phẩm vẫn chỉ khoảng 10 ms. · **Ý nghĩa:** optimizer viết lại `EXISTS` trong `WHERE` giúp bạn, nhưng **không** viết lại scalar subquery trong `SELECT`.

> **Quy tắc thực dụng:** viết cách nào **rõ nghĩa nhất** trước, rồi `EXPLAIN`. Thấy `SubPlan` với `loops` lớn và bên trong là `Seq Scan` → đó là tín hiệu thật để viết lại (JOIN + `GROUP BY`, hoặc `LATERAL`), hoặc thêm index cho cột tương quan. Không thấy → để nguyên.

### Khi nào tương quan **thật sự** thành vấn đề

Khi subquery chạy theo từng hàng (`SubPlan`) **và** mỗi lần chạy đều đắt — điển hình là bảng bên trong không có index trên cột tương quan. Subquery có `ORDER BY ... LIMIT` càng không thể diễn đạt bằng JOIN thường:

```sql
-- Mỗi sản phẩm: ORDER BY + LIMIT 1 bên trong → luôn là SubPlan
SELECT p.id,
       (SELECT r.rating FROM reviews r WHERE r.product_id = p.id
        ORDER BY r.created_at DESC LIMIT 1) AS review_moi_nhat
FROM products p
WHERE p.shop_id = 1;          -- bỏ dòng này: 20.000 lần quét reviews, cả phút
```

Trường hợp này `DISTINCT ON` (một lần quét + sort) thường tốt hơn khi chưa có index; `LATERAL` (mục 6) thì cũng chạy theo từng hàng như `SubPlan`, chỉ nhanh khi có index `reviews (product_id, created_at)`.

---

## 4. CTE — đặt tên cho từng bước

### Cú pháp và giá trị

```sql
WITH don_da_giao AS (
  SELECT * FROM orders
  WHERE status = 'delivered'
    -- 90 ngày tính tới đơn mới nhất trong dữ liệu lab
    AND placed_at > (SELECT max(placed_at) FROM orders) - interval '90 days'
),
doanh_thu_shop AS (
  SELECT shop_id, count(*) AS so_don, sum(total_amount) AS doanh_thu
  FROM don_da_giao
  GROUP BY shop_id
)
SELECT s.name, d.so_don, d.doanh_thu
FROM doanh_thu_shop d
JOIN shops s ON s.id = d.shop_id
ORDER BY d.doanh_thu DESC
LIMIT 10;
```

**Giá trị lớn nhất của CTE là khả năng đọc.** Nó biến một query lồng ba tầng thành một chuỗi bước có tên, đọc từ trên xuống như đọc một đoạn văn.

So sánh với cùng logic viết bằng subquery lồng:

```sql
SELECT s.name, d.so_don, d.doanh_thu
FROM (SELECT shop_id, count(*) AS so_don, sum(total_amount) AS doanh_thu
      FROM (SELECT * FROM orders
            WHERE status='delivered'
              AND placed_at > (SELECT max(placed_at) FROM orders) - interval '90 days') x
      GROUP BY shop_id) d
JOIN shops s ON s.id = d.shop_id
ORDER BY d.doanh_thu DESC LIMIT 10;
```

Cùng kết quả. Nhưng bản CTE **đọc được**, còn bản kia phải đọc từ trong ra ngoài.

> Nếu bạn từng dùng aggregation pipeline của MongoDB, CTE chính là tương đương: mỗi CTE là một stage có tên.

### Điểm hiệu năng quan trọng — đã thay đổi ở PG12

Đây là kiến thức mà nhiều tài liệu cũ nói sai:

| Version | Hành vi |
| --- | --- |
| **≤ PG11** | CTE luôn là **optimization fence** — thực thi riêng, không đẩy điều kiện vào được |
| **≥ PG12** | CTE được **inline** nếu dùng một lần và không có side effect |

Bạn điều khiển được:

```sql
WITH x AS MATERIALIZED     (...)   -- buộc thực thi riêng, lưu kết quả tạm
WITH x AS NOT MATERIALIZED (...)   -- buộc inline
```

| Dùng `MATERIALIZED` khi | Dùng `NOT MATERIALIZED` khi |
| --- | --- |
| CTE tính toán đắt và được dùng **nhiều lần** | Bạn muốn optimizer đẩy `WHERE` của query ngoài vào trong |
| Bạn muốn chắc chắn nó chỉ chạy một lần | CTE đơn giản, chỉ để đặt tên cho dễ đọc |

> Nếu bạn đọc một tutorial nói "CTE luôn chậm, đừng dùng" — nó viết cho PG11 hoặc cũ hơn. Kiểm tra version trước khi tin.

---

## 5. CTE đệ quy

Công cụ cho dữ liệu **phân cấp**: cây danh mục, cây bình luận, chuỗi giới thiệu, sơ đồ tổ chức.

### Cấu trúc

```sql
WITH RECURSIVE ten_cte AS (
    -- ① ĐIỂM NEO: chạy một lần, cho tập khởi đầu
    SELECT ... FROM bang WHERE <điều kiện gốc>

    UNION ALL

    -- ② BƯỚC ĐỆ QUY: chạy lặp, mỗi lần dùng kết quả lần trước
    SELECT ... FROM bang b JOIN ten_cte c ON b.parent_id = c.id
    WHERE c.depth < 10       -- ⚠️ LUÔN chặn độ sâu
)
SELECT * FROM ten_cte;
```

### Ví dụ: cây bình luận

Bảng `comments` của dự án chính có `parent_id` tự tham chiếu:

```sql
WITH RECURSIVE cay_binh_luan AS (
  SELECT id, parent_id, content, 0 AS depth, ARRAY[created_at] AS duong_dan
  FROM comments
  WHERE product_id = 1 AND parent_id IS NULL AND deleted_at IS NULL

  UNION ALL

  SELECT c.id, c.parent_id, c.content, t.depth + 1, t.duong_dan || c.created_at
  FROM comments c
  JOIN cay_binh_luan t ON c.parent_id = t.id
  WHERE c.deleted_at IS NULL AND t.depth < 5
)
SELECT repeat('  ', depth) || content AS hien_thi
FROM cay_binh_luan
ORDER BY duong_dan;
```

### Ba chi tiết quyết định đúng/sai

**① `UNION ALL`, không phải `UNION`.** `UNION` loại trùng → tốn thêm một bước sort, và có thể loại nhầm hàng hợp lệ.

**② Luôn có dây an toàn chống vòng.** Nếu dữ liệu có **vòng** (A là cha của B, B là cha của A — xảy ra được khi `parent_id` bị cập nhật sai), bước đệ quy không bao giờ hết hàng mới → query chạy **vô hạn**. `WHERE t.depth < 5` là dây an toàn đơn giản nhất.

Nhưng vòng nguy hiểm ở **đâu** thì tinh tế hơn bạn tưởng. Mỗi node chỉ có **một** `parent_id`, nên nếu gốc nằm trong vòng thì nó **không còn là gốc** nữa (`parent_id` đã khác `NULL`). Hệ quả: đi **xuống** từ gốc thì không bao giờ chạm được vòng. Vòng chỉ chạy vô hạn khi điểm neo **nằm trong vòng** — điển hình là đi **ngược lên** tìm tổ tiên của một node.

**⏸️ THỰC HÀNH 5.1** — tạo cây, tạo vòng, và xem vòng nguy hiểm ở đâu:

```sql
CREATE TEMP TABLE cay (id int PRIMARY KEY, parent_id int, ten text);
INSERT INTO cay VALUES (1,NULL,'Gốc'), (2,1,'A'), (3,2,'B'), (4,1,'C');

-- ① Đi XUỐNG từ gốc
WITH RECURSIVE t AS (
  SELECT id, parent_id, ten, 0 AS depth FROM cay WHERE parent_id IS NULL
  UNION ALL
  SELECT c.id, c.parent_id, c.ten, t.depth+1 FROM cay c JOIN t ON c.parent_id = t.id
  WHERE t.depth < 5
) SELECT * FROM t;

-- ② Tạo vòng 1 → 2 → 3 → 1, rồi chạy lại đúng câu ①
UPDATE cay SET parent_id = 3 WHERE id = 1;

-- ③ Đi NGƯỢC LÊN từ node 3, KHÔNG chặn độ sâu.
--    LIMIT 10 là dây an toàn của riêng bài này — ĐỪNG bỏ nó.
WITH RECURSIVE t AS (
  SELECT id, parent_id, ten, 0 AS buoc FROM cay WHERE id = 3
  UNION ALL
  SELECT c.id, c.parent_id, c.ten, t.buoc+1 FROM cay c JOIN t ON c.id = t.parent_id
) SELECT * FROM t LIMIT 10;
```

→ **Phải thấy:** ① ra 4 hàng. Sau ②, chạy lại ① ra **0 hàng** — không treo, vì không còn node nào có `parent_id IS NULL` để làm điểm neo (và node 4 "mất tích" theo, không báo lỗi gì). ③ ra 10 hàng lặp `3, 2, 1, 3, 2, 1...` với `buoc` tăng mãi. · **Ý nghĩa:** `LIMIT` ở query ngoài dừng được đệ quy `UNION ALL` vì PostgreSQL chỉ sinh hàng khi được hỏi tới. Bỏ `LIMIT` đi, câu ③ chạy tới khi bạn nhấn **Ctrl+C** — đó là lý do dây an toàn là bắt buộc.

#### Dây an toàn tốt hơn: `CYCLE` (PostgreSQL 14+)

Chặn độ sâu có một cái giá ẩn: cây **hợp lệ** sâu hơn giới hạn bị **cắt cụt âm thầm** — không lỗi, không cảnh báo, chỉ thiếu hàng. Đặt `depth < 5` cho cây danh mục 7 tầng là mất hai tầng cuối mà không ai biết.

PostgreSQL 14+ có mệnh đề `CYCLE` phát hiện vòng **đúng chỗ nó xảy ra**, không đụng tới cây hợp lệ:

```sql
-- Vẫn với dữ liệu đang có vòng ở trên
WITH RECURSIVE t AS (
  SELECT id, parent_id, ten FROM cay WHERE id = 3
  UNION ALL
  SELECT c.id, c.parent_id, c.ten FROM cay c JOIN t ON c.id = t.parent_id
) CYCLE id SET co_vong USING duong_di
SELECT * FROM t;
```

→ **Phải thấy:** 4 hàng. Hàng cuối là node 3 lần thứ hai, `co_vong = t`, `duong_di = {(3),(2),(1),(3)}` — rồi query **tự dừng**. · **Ý nghĩa:** `CYCLE id` bảo PostgreSQL nhớ các `id` đã đi qua (cột `duong_di`); gặp lại một `id` thì đánh dấu `co_vong` và không đi tiếp. Lọc `WHERE co_vong` là ra ngay chỗ dữ liệu hỏng.

Đi kèm là mệnh đề `SEARCH`, sinh sẵn cột thứ tự duyệt cây — thay cho mảng `duong_dan` tự tích lũy ở ví dụ trên:

```sql
UPDATE cay SET parent_id = NULL WHERE id = 1;     -- gỡ vòng, trả lại cây

WITH RECURSIVE t AS (
  SELECT id, parent_id, ten, 0 AS depth FROM cay WHERE parent_id IS NULL
  UNION ALL
  SELECT c.id, c.parent_id, c.ten, t.depth + 1 FROM cay c JOIN t ON c.parent_id = t.id
) SEARCH DEPTH FIRST BY id SET thu_tu
SELECT repeat('  ', depth) || ten AS hien_thi FROM t ORDER BY thu_tu;
```

→ **Phải thấy:** `Gốc`, `A`, `B`, `C` — `B` nằm ngay dưới cha nó `A`, trước `C`. Đổi thành `SEARCH BREADTH FIRST` thì ra theo từng tầng: `Gốc`, `A`, `C`, `B`.

> Dùng `CYCLE` cho dữ liệu có thể hỏng, chặn độ sâu khi bạn **thật sự** muốn giới hạn (ví dụ "chỉ hiện 3 tầng bình luận"). Hai cái kết hợp được.

**③ `duong_dan` là mảng tích lũy để sắp đúng thứ tự cây.** Không có nó, `ORDER BY created_at` sẽ trộn lẫn các nhánh với nhau — bình luận con hiện cách xa cha nó.

### Khi nào **không** dùng đệ quy

Nếu cây chỉ có **2 tầng** (bình luận + trả lời, như phần lớn sàn TMĐT), đừng dùng đệ quy. Một `LEFT JOIN` tự tham chiếu đơn giản hơn nhiều:

```sql
SELECT c.content AS binh_luan, r.content AS tra_loi
FROM comments c LEFT JOIN comments r ON r.parent_id = c.id
WHERE c.parent_id IS NULL;
```

`WITH RECURSIVE` là cho cây **sâu không xác định**.

---

## 6. LATERAL — subquery nhìn được sang trái

### Vấn đề nó giải quyết

Subquery thường trong `FROM` **không** tham chiếu được các bảng khác trong cùng `FROM`:

```sql
-- ❌ Lỗi: subquery không thấy p.id
SELECT p.id, r.rating
FROM products p, (SELECT rating FROM reviews WHERE product_id = p.id LIMIT 3) r;
```

`LATERAL` cho phép điều đó:

```sql
-- ✅ Chạy được
SELECT p.id, p.name, r.rating, r.created_at
FROM products p
LEFT JOIN LATERAL (
  SELECT rating, created_at FROM reviews
  WHERE product_id = p.id             -- ← tham chiếu p.id: đây là điều LATERAL cho phép
  ORDER BY created_at DESC
  LIMIT 3
) r ON true
WHERE p.status = 'published'
  AND p.shop_id = 2;     -- DB thực hành chưa có index trên reviews.product_id:
                         -- bỏ dòng này là 16.000 lần quét reviews, gần một phút
```

`ON true` vì điều kiện ghép đã nằm bên trong. `LEFT JOIN LATERAL` giữ lại sản phẩm chưa có review nào.

> `LATERAL` chạy subquery **một lần cho mỗi hàng bên trái** — giống `SubPlan` ở mục 3. Nó nhanh khi subquery có index để dùng (ở đây: `reviews (product_id, created_at)`), và chậm tuyến tính theo số hàng bên trái khi không có.

### Ca dùng chính: top N mỗi nhóm

Đây là bài toán mà không có `LATERAL` thì rất khổ:

| Cần | Dùng |
| --- | --- |
| **Một** hàng mỗi nhóm | `DISTINCT ON` — ngắn hơn |
| **N** hàng mỗi nhóm | **`LATERAL`** |
| N hàng + cần cả thứ hạng | Window function + lọc ở tầng ngoài |

### Ca dùng thứ hai: nhiều giá trị từ cùng một bảng, một lần quét

```sql
SELECT p.id, p.name, thongke.so_review, thongke.diem_tb, thongke.diem_cao_nhat
FROM products p
LEFT JOIN LATERAL (
  SELECT count(*) AS so_review, avg(rating) AS diem_tb, max(rating) AS diem_cao_nhat
  FROM reviews WHERE product_id = p.id
) thongke ON true
WHERE p.shop_id = 1;     -- cùng lý do: chưa có index
```

So với ba scalar subquery riêng trong `SELECT` — cách này quét `reviews` **một lần** thay vì ba lần, và **không gây fan-out**.

> Đây là lý do `LATERAL` là công cụ ưa thích để sửa fan-out ([module 04 mục 5](./04-joins-from-first-principles.md#5-bẫy-2--fan-out-khi-join-nhân-bản-dữ-liệu)): mỗi `LATERAL` trả về đúng một hàng cho mỗi hàng bên trái.

---

## 7. Chọn cái nào: bảng quyết định

```
Cần kiểm tra "có tồn tại không"?
   → EXISTS / NOT EXISTS                (nhanh nhất, dừng sớm)

Cần MỘT giá trị để so sánh?
   → scalar subquery

Cần MỘT hàng con cho mỗi hàng cha?
   → DISTINCT ON  (ngắn gọn nhất)
   → hoặc LATERAL ... LIMIT 1

Cần N hàng con cho mỗi hàng cha?
   → LATERAL ... LIMIT N

Cần nhiều giá trị tổng hợp từ cùng một bảng con?
   → LATERAL  (một lần quét, không fan-out)

Query có nhiều bước logic, hoặc dùng lại một kết quả?
   → CTE

Dữ liệu phân cấp sâu không xác định?
   → WITH RECURSIVE

Chỉ cần ghép hai bảng?
   → JOIN thường. Đừng phức tạp hóa.
```

### So sánh trên một bài toán cụ thể

> *"Với mỗi sản phẩm, lấy điểm đánh giá mới nhất"*

```sql
-- a) Scalar subquery tương quan — dễ đọc, có thể chậm
--    (a) và (c) chạy theo từng sản phẩm: trên DB thực hành chưa index,
--    thêm WHERE p.shop_id = 1 nếu bạn chạy thử
SELECT p.id, (SELECT rating FROM reviews r WHERE r.product_id = p.id
              ORDER BY created_at DESC LIMIT 1) AS moi_nhat
FROM products p;

-- b) DISTINCT ON — ngắn nhất, thường nhanh nhất khi có index phù hợp
SELECT DISTINCT ON (r.product_id) r.product_id, r.rating
FROM reviews r ORDER BY r.product_id, r.created_at DESC;

-- c) LATERAL — linh hoạt nhất, lấy được nhiều cột
SELECT p.id, r.rating, r.created_at
FROM products p
LEFT JOIN LATERAL (SELECT rating, created_at FROM reviews
                   WHERE product_id = p.id ORDER BY created_at DESC LIMIT 1) r ON true;

-- d) Window function — khi cần cả thứ hạng
SELECT product_id, rating FROM (
  SELECT product_id, rating, row_number() OVER (PARTITION BY product_id
                                                ORDER BY created_at DESC) rn
  FROM reviews) t WHERE rn = 1;
```

Bốn cách trả lời **cùng một câu hỏi**, nhưng kết quả **không hẳn giống nhau**:

- (a) và (c) bắt đầu từ `products` nên **giữ** sản phẩm chưa có review (ra `NULL`); (b) và (d) bắt đầu từ `reviews` nên **bỏ** chúng.
- Hai review cùng `created_at` thì "mới nhất" không xác định — mỗi cách có thể chọn một review khác nhau, thậm chí đổi giữa hai lần chạy. Thêm tie-breaker `ORDER BY created_at DESC, id DESC` ở cả bốn cách thì mới chắc chắn khớp.

Trên DB thực hành, bốn cách **tình cờ** ra cùng kết quả: mọi sản phẩm đều có 4 review và 4 review đó cùng rating ([đặc điểm dữ liệu](../labs/README.md#đặc-điểm-dữ-liệu-cần-biết)). Dữ liệu thật thì không chiều bạn như vậy.

Hiệu năng cũng khác nhau tùy dữ liệu và index. **Bài tập 5 yêu cầu bạn đo** — và đó là cách duy nhất để biết cái nào tốt trong hoàn cảnh của bạn.

---

## 8. Trade-offs

| Được | Trả giá |
| --- | --- |
| Diễn đạt được logic nhiều bước trong một câu | Query dài, lồng sâu → khó đọc nếu không dùng CTE |
| CTE đặt tên từng bước → đọc như đoạn văn | CTE `MATERIALIZED` chặn optimizer đẩy điều kiện vào |
| `EXISTS` dừng sớm → rất nhanh | Phải nhớ dùng nó thay `IN` (module 03) |
| `LATERAL` giải được top N mỗi nhóm | Cú pháp lạ với người mới; `ON true` trông kỳ |
| `WITH RECURSIVE` xử lý cây sâu | Dễ viết thành vòng lặp vô hạn nếu quên chặn độ sâu |
| Optimizer thường viết lại giúp bạn | Không đoán được — **bắt buộc** đọc `EXPLAIN` |

### Khi nào **không** nên lồng

| Dấu hiệu | Nên làm gì |
| --- | --- |
| Lồng quá 3 tầng | Tách thành CTE có tên |
| Cùng một subquery lặp lại nhiều chỗ | CTE, hoặc view |
| CTE chỉ dùng một lần và rất đơn giản | JOIN thường có thể rõ hơn |
| Query > 100 dòng | Cân nhắc view, materialized view, hoặc tách ở tầng ứng dụng |

---

## 9. Bài tập

### Bài 1 — Ba hình dạng subquery

Viết một query cho mỗi loại:
1. Scalar: đơn hàng có giá trị lớn hơn trung bình của **chính shop đó** (gợi ý: tương quan)
2. Row: keyset pagination cho `orders` sắp theo `(placed_at DESC, id DESC)`
3. Table: shop có doanh thu (đơn `delivered`) > 20 tỷ, kèm tên shop

Rồi **cố tình gây lỗi** "more than one row returned" với scalar subquery, và sửa nó.

<details><summary>Đáp án</summary>

1. **150.501** đơn (so với trung bình của chính shop, tính trên mọi trạng thái). Riêng `WHERE o.id <= 100`: **55** đơn. Gợi ý: bản tương quan chạy lại subquery cho **mỗi đơn**, mỗi lần quét 300.000 đơn — với 100 đơn đã mất khoảng 1–2 giây, toàn bảng là **hàng giờ**. Kiểm bản tương quan trên `o.id <= 100`, rồi viết lại bằng CTE tính trung bình mỗi shop **một lần** rồi JOIN để chạy toàn bảng (dưới 0,1 giây).
2. Không có số cố định — kiểm bằng cách so trang 2 của bạn với `OFFSET 50` của cùng `ORDER BY`.
3. **48** shop.

</details>

### Bài 2 — Tương quan có thật sự chậm không? ⭐

```sql
-- a) Scalar subquery tương quan
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id, (SELECT count(*) FROM reviews r WHERE r.product_id = p.id) FROM products p
WHERE p.shop_id = 1;

-- b) LEFT JOIN + GROUP BY
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id, count(r.id) FROM products p
LEFT JOIN reviews r ON r.product_id = p.id
WHERE p.shop_id = 1 GROUP BY p.id;

-- c) LATERAL
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id, t.c FROM products p
LEFT JOIN LATERAL (SELECT count(*) c FROM reviews WHERE product_id = p.id) t ON true
WHERE p.shop_id = 1;
```

Ghi lại thời gian và `Buffers` của cả ba. Optimizer có **viết lại** cái nào thành cái khác không? Cái nào quét `reviews` một lần, cái nào quét theo từng sản phẩm (`loops=`)?

Rồi dự đoán: bỏ `WHERE p.shop_id = 1` (20.000 sản phẩm thay vì 100), thời gian của (a) và (b) đổi thế nào? Đừng chạy (a) toàn bảng — tính nhẩm từ `loops` và thời gian mỗi vòng.

Cuối cùng, tạo `CREATE INDEX ON reviews (product_id);`, đo lại (a) và (c), rồi `DROP INDEX` cái vừa tạo.

**Kết luận của bạn về lời khuyên "đừng dùng subquery tương quan" là gì?**

<details><summary>Đáp án</summary>

Không có viết lại: (a) là `SubPlan` và (c) là `Nested Loop Left Join`, cả hai đều `Seq Scan on reviews ... loops=100` (~84.000 buffers); (b) là `Hash Right Join` quét `reviews` một lần (~1.100 buffers). Máy kiểm chứng: (a) ≈ (c) ≈ 340 ms, (b) ≈ 9 ms — chênh **khoảng 40 lần**. Toàn bảng: (a) ≈ 20.000 × 3,4 ms ≈ **hơn một phút**, (b) vẫn cỡ vài chục ms. Có index trên `product_id`, (a) và (c) chuyển sang `Index Only Scan` mỗi vòng, còn khoảng **1 ms** — nhanh hơn cả (b). Kết luận: subquery tương quan **trong `SELECT`** không tự được viết lại — nó chỉ ổn khi bảng bên trong có index cho cột tương quan.

</details>

### Bài 3 — CTE và materialization

```sql
-- Chạy và so sánh EXPLAIN của ba phiên bản:
WITH t AS                  (SELECT * FROM orders) SELECT * FROM t WHERE id = 1;
WITH t AS MATERIALIZED     (SELECT * FROM orders) SELECT * FROM t WHERE id = 1;
WITH t AS NOT MATERIALIZED (SELECT * FROM orders) SELECT * FROM t WHERE id = 1;
```

Phiên bản nào đẩy được `WHERE id = 1` vào trong? Chênh lệch thời gian bao nhiêu? **Giải thích vì sao `MATERIALIZED` chậm hơn ở đây, nhưng có trường hợp nó nhanh hơn.**

<details><summary>Đáp án</summary>

Hai bản mặc định và `NOT MATERIALIZED` có thể nhập CTE vào query ngoài và dùng `Index Scan` theo khóa chính. Bản `MATERIALIZED` giữ hai tầng, đọc `orders` để tạo kết quả CTE rồi mới lọc khi `CTE Scan`. Dùng `EXPLAIN (ANALYZE, BUFFERS)` và so `Execution Time`. Materialization có thể có lợi khi nhiều nhánh đọc lại cùng một kết quả đắt để tính.

</details>

### Bài 4 — CTE đệ quy

Dữ liệu thực hành không có cây sẵn, nên tự tạo:

```sql
CREATE TABLE danh_muc_cay (
  id int PRIMARY KEY, parent_id int REFERENCES danh_muc_cay(id), ten text
);
INSERT INTO danh_muc_cay VALUES
  (1, NULL, 'Thời trang'), (2, 1, 'Nam'), (3, 1, 'Nữ'),
  (4, 2, 'Áo'), (5, 2, 'Quần'), (6, 4, 'Áo thun'), (7, 4, 'Áo sơ mi');
```

Viết query:
1. Liệt kê toàn cây có thụt lề theo độ sâu
2. Tìm mọi **tổ tiên** của node 6 (đi ngược lên)
3. Đếm số **con cháu** của mỗi node

Rồi **tự tạo vòng lặp**: `UPDATE danh_muc_cay SET parent_id = 6 WHERE id = 1;`
- Chạy lại query 1. Vì sao nó **không** treo?
- Chạy lại query 2 (tổ tiên của node 6) **không có** chặn độ sâu, nhưng thêm `LIMIT 20` ở query ngoài làm dây an toàn. Quan sát.
- Viết lại query 2 bằng mệnh đề `CYCLE` và lọc ra hàng có `co_vong`.

Cuối cùng: thêm ràng buộc ngăn vòng lặp xuất hiện ngay từ đầu.

<details><summary>Đáp án</summary>

1. 7 hàng, độ sâu `Thời trang` 0 · `Nam`, `Nữ` 1 · `Áo`, `Quần` 2 · `Áo thun`, `Áo sơ mi` 3.
2. Tổ tiên của 6: **4 (`Áo`) → 2 (`Nam`) → 1 (`Thời trang`)**.
3. Số con cháu: 1 → **6** · 2 → **4** · 4 → **2** · 3, 5, 6, 7 → **0**. Gợi ý: neo ở **mọi** node (giữ cột `goc`), đệ quy đi xuống, rồi `count(*) - 1` theo `goc` — hoặc `LEFT JOIN` để node lá ra 0.

Sau `UPDATE`: query 1 ra **0 hàng** (không còn gốc nào). Query 2 với `LIMIT 20` ra 20 hàng lặp `6, 4, 2, 1, 6, 4, 2, 1...`. Bản `CYCLE` ra 5 hàng, hàng cuối là node 6 với `co_vong = t`. Ngăn vòng: `CHECK (parent_id <> id)` chỉ chặn được vòng **một node**; vòng dài hơn cần trigger đi ngược lên tổ tiên trước khi cho `UPDATE`.

</details>

### Bài 5 — Bốn cách, một bài toán ⭐

Với bài *"lấy 3 review mới nhất của mỗi sản phẩm"*, viết bằng:
- `LATERAL`
- Window function + lọc tầng ngoài
- Subquery tương quan với `array_agg`

Giới hạn ở sản phẩm của **shop 1** (`WHERE p.shop_id = 1`, hoặc JOIN `products` với điều kiện đó cho cách window) — chưa có index, các cách chạy theo từng sản phẩm sẽ mất cả phút trên 20.000 sản phẩm.

`EXPLAIN (ANALYZE, BUFFERS)` cả ba. Lập bảng: `cách | thời gian | buffers | số dòng code`.

Rồi thêm index `CREATE INDEX ON reviews (product_id, created_at DESC);` và **đo lại cả ba**. Thứ hạng có đổi không? Đây là bài học quan trọng: **index thay đổi câu trả lời "cách nào nhanh nhất"**.

<details><summary>Đáp án</summary>

Các câu dùng cùng tiêu chí phụ `id DESC` để kết quả ổn định khi trùng giờ. Bản mảng trả một dòng mỗi sản phẩm, hai bản còn lại trả một dòng mỗi review.

```sql
SELECT p.id, r.id AS review_id
FROM products p
CROSS JOIN LATERAL (
    SELECT id FROM reviews WHERE product_id = p.id
    ORDER BY created_at DESC, id DESC LIMIT 3
) r
WHERE p.shop_id = 1;

SELECT product_id, id AS review_id
FROM (
    SELECT r.product_id, r.id,
           row_number() OVER (PARTITION BY r.product_id ORDER BY r.created_at DESC, r.id DESC) AS rn
    FROM reviews r JOIN products p ON p.id = r.product_id
    WHERE p.shop_id = 1
) ranked
WHERE rn <= 3;

SELECT p.id,
       (SELECT array_agg(r.id ORDER BY r.created_at DESC, r.id DESC)
        FROM (SELECT id, created_at FROM reviews WHERE product_id = p.id
              ORDER BY created_at DESC, id DESC LIMIT 3) r) AS review_ids
FROM products p
WHERE p.shop_id = 1;
```

So thời gian và buffer trước/sau khi thêm index. Nếu plan dùng index, tìm `Index Cond` theo `product_id` và kiểm tra `Sort` còn cần để phân định các hàng trùng thời điểm hay không.

</details>

### Bài 6 — Viết lại cho dễ đọc

Query này đúng nhưng khó đọc. Viết lại bằng CTE, đặt tên có nghĩa cho từng bước:

```sql
SELECT x.city, x.so_khach, y.doanh_thu
FROM (SELECT city, count(*) AS so_khach FROM customers
      WHERE city IS NOT NULL GROUP BY city) x
JOIN (SELECT c.city, sum(o.total_amount) AS doanh_thu
      FROM orders o JOIN customers c ON c.id = o.customer_id
      WHERE o.status = 'delivered' AND c.city IS NOT NULL
      GROUP BY c.city) y ON y.city = x.city
WHERE x.so_khach > 1000
ORDER BY y.doanh_thu DESC;
```

So `EXPLAIN` trước và sau — có khác không? (Nếu không khác, đó là bằng chứng CTE **không** làm chậm ở PG12+.)

<details><summary>Đáp án</summary>

```sql
WITH customer_counts AS (
    SELECT city, count(*) AS so_khach
    FROM customers WHERE city IS NOT NULL GROUP BY city
), delivered_revenue AS (
    SELECT c.city, sum(o.total_amount) AS doanh_thu
    FROM orders o JOIN customers c ON c.id = o.customer_id
    WHERE o.status = 'delivered' AND c.city IS NOT NULL
    GROUP BY c.city
)
SELECT c.city, c.so_khach, r.doanh_thu
FROM customer_counts c JOIN delivered_revenue r USING (city)
WHERE c.so_khach > 1000
ORDER BY r.doanh_thu DESC;
```

So các node tổng hợp, lọc và JOIN. Nếu cả hai plan cùng cấu trúc, lần chạy đó cho thấy việc đặt tên bằng CTE không tạo thêm bước materialization.

</details>

### Tiêu chí tự đánh giá

- [ ] Phân biệt được scalar / row / table subquery và biết mỗi loại dùng ở đâu
- [ ] Biết scalar subquery trả nhiều hàng thì **lỗi runtime**, trả 0 hàng thì ra `NULL`
- [ ] Hiểu tương quan vs không tương quan, và biết **không vội kết luận** về hiệu năng
- [ ] Dùng CTE để làm query dài đọc được
- [ ] Biết CTE inline từ PG12 và cách ép bằng `MATERIALIZED`
- [ ] Viết được `WITH RECURSIVE` với **chặn độ sâu**
- [ ] Biết `LATERAL` dùng cho top N mỗi nhóm và để sửa fan-out
- [ ] **Đã đo được** bốn cách ở bài 5 và thấy index làm đổi thứ hạng

---

**Tiếp theo:** [07 — Window function](./07-window-functions.md)

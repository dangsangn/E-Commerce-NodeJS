# 08 — Ghi dữ liệu: INSERT, UPDATE, DELETE, UPSERT

> Bảy module trước dạy bạn **đọc**. Module này dạy **ghi** — nơi sai lầm không chỉ cho kết quả sai mà còn **làm hỏng dữ liệu vĩnh viễn**.
>
> Trọng tâm: `RETURNING` (tiết kiệm một vòng truy vấn), `ON CONFLICT` (loại bỏ cả một lớp race condition), và các mẫu ghi an toàn.

**Điều kiện:** [module 04](./04-joins-from-first-principles.md) · [module 06](./06-subqueries-and-ctes.md)

---

## Mục lục

1. [Overview — ghi khác đọc ở đâu](#1-overview--ghi-khác-đọc-ở-đâu)
2. [INSERT](#2-insert)
3. [RETURNING — đừng bỏ qua](#3-returning--đừng-bỏ-qua)
4. [UPDATE](#4-update)
5. [DELETE](#5-delete)
6. [UPSERT với ON CONFLICT](#6-upsert-với-on-conflict)
7. [MERGE](#7-merge)
8. [Năm thói quen an toàn](#8-năm-thói-quen-an-toàn)
9. [Trade-offs](#9-trade-offs)
10. [Bài tập](#10-bài-tập)

---

## 1. Overview — ghi khác đọc ở đâu

Ba khác biệt định hình mọi thứ trong module này:

| | Đọc (`SELECT`) | Ghi (`INSERT`/`UPDATE`/`DELETE`) |
| --- | --- | --- |
| Sai thì sao? | Chạy lại là xong | **Dữ liệu hỏng, có thể không khôi phục được** |
| Đồng thời | Không chặn ai | Khóa hàng, có thể gây chờ/deadlock |
| Chi phí | Đọc page | Ghi page + WAL + cập nhật index (thường là **mọi** index) |

Khác biệt thứ ba đáng nhấn mạnh: **`UPDATE` ở PostgreSQL không sửa tại chỗ**. Do MVCC, nó ghi một **phiên bản hàng mới** và đánh dấu bản cũ là chết. Hệ quả:

- `UPDATE` một cột đắt gần bằng `INSERT` một hàng
- Mọi index của bảng phải thêm mục trỏ tới vị trí mới — **trừ** khi `UPDATE` không đổi cột nào có index và page còn chỗ trống: khi đó PostgreSQL làm **HOT update** và bỏ qua index ([MVCC mục 7](../3-engine-internals/01-mvcc.md#7-hot-update-và-fillfactor))
- Hàng chết tích tụ → cần `VACUUM`

Chi tiết đầy đủ ở [doc transaction](../4-transactions/01-transactions-and-concurrency.md#2-mvcc--cơ-chế-nền-của-mọi-thứ). Ở đây chỉ cần nhớ: **ghi đắt hơn bạn tưởng, nên ghi ít lần với nhiều hàng tốt hơn ghi nhiều lần với ít hàng.**

---

## 2. INSERT

### Các dạng

```sql
-- ① Một hàng
INSERT INTO shops (id, name, slug, city) VALUES (201, 'Shop Mới', 'shop-moi', 'Hà Nội');

-- ② Nhiều hàng — NHANH HƠN NHIỀU so với n câu riêng
INSERT INTO shops (id, name, slug, city) VALUES
  (202, 'Shop A', 'shop-a', 'Hà Nội'),
  (203, 'Shop B', 'shop-b', 'TP.HCM'),
  (204, 'Shop C', 'shop-c', 'Đà Nẵng');

-- ③ Từ kết quả truy vấn
INSERT INTO shops (id, name, slug, city)
SELECT 300 + g, 'Shop ' || g, 'shop-gen-' || g, 'Hà Nội'
FROM generate_series(1, 100) g;
```

> **Dạng ② nhanh hơn ~10 lần** so với 3 câu `INSERT` riêng, vì chỉ một lần round-trip mạng và một lần ghi WAL. Với dữ liệu lớn (>10.000 hàng), `COPY` còn nhanh hơn nữa.

### Cái bẫy `DEFAULT`

```sql
-- Cột: status text NOT NULL DEFAULT 'published'

INSERT INTO products (id, shop_id, category_id, name, slug)
VALUES (1, 1, 1, 'A', 'a');                       -- ✅ status = 'published'

INSERT INTO products (id, shop_id, category_id, name, slug, status)
VALUES (2, 1, 1, 'B', 'b', NULL);                 -- ❌ LỖI NOT NULL
```

`DEFAULT` **chỉ chạy khi cột vắng mặt** trong danh sách. Truyền `NULL` tường minh thì nó lưu `NULL`.

> Đây là nguồn lỗi phổ biến với ORM — nhiều ORM sinh câu `INSERT` liệt kê **mọi** cột và điền `NULL` cho field bạn không set. Khi gặp lỗi `NOT NULL` khó hiểu, hãy **in ra SQL mà ORM sinh** trước khi đi tìm chỗ khác.

**⏸️ THỰC HÀNH 2.1** — tự dính bẫy `DEFAULT`:

```sql
BEGIN;
CREATE TEMP TABLE t (id int, status text NOT NULL DEFAULT 'active');
INSERT INTO t (id) VALUES (1);                   -- vắng mặt → default chạy
INSERT INTO t (id, status) VALUES (2, DEFAULT);  -- DEFAULT tường minh
SELECT * FROM t;
INSERT INTO t (id, status) VALUES (3, NULL);     -- ← đoán trước!
SELECT * FROM t;                                 -- ← và cả dòng này
ROLLBACK;
```

→ **Phải thấy:** `SELECT` đầu ra 2 hàng, cả hai `active`. `INSERT` thứ ba **lỗi** `null value in column "status" ... violates not-null constraint`. `SELECT` cuối **cũng lỗi**: `current transaction is aborted, commands ignored until end of transaction block`, và dấu nhắc `psql` đổi thành `=!#`. · **Ý nghĩa:** `DEFAULT` chỉ chạy khi cột **vắng mặt**, không phải khi bạn truyền `NULL`. Và trong PostgreSQL, **một lệnh lỗi làm hỏng cả transaction**: mọi lệnh sau bị từ chối tới khi bạn `ROLLBACK`.

> Khi làm bài tập trong `BEGIN ... ROLLBACK`, cách đó rất phiền: gõ sai một chữ là mất cả transaction. Gõ một lần ở đầu phiên `psql`:
>
> ```sql
> \set ON_ERROR_ROLLBACK interactive
> ```
>
> Từ giờ, khi bạn gõ tay, lệnh lỗi chỉ bị hủy **riêng nó**; transaction vẫn sống và lệnh sau chạy tiếp. (Mục 8 ④ nói thêm.)


Muốn dùng default tường minh: `VALUES (2, 1, 1, 'B', 'b', DEFAULT)`.

---

## 3. RETURNING — đừng bỏ qua

Đây là tính năng của PostgreSQL mà người đến từ MySQL thường không biết, và nó tiết kiệm rất nhiều.

```sql
INSERT INTO shops (id, name, slug, city) VALUES (205, 'X', 'x', 'Hà Nội')
RETURNING id, created_at;
```

Không cần `SELECT` lại để lấy giá trị do DB sinh (`DEFAULT`, generated column, sequence).

*(Chạy thử trên DB thực hành thì bọc trong `BEGIN; ... ROLLBACK;` — module này đổi dữ liệu thật.)*

Hoạt động với **cả ba** lệnh ghi:

```sql
-- Cập nhật và lấy giá trị MỚI trong một vòng
UPDATE inventories SET stock_reserved = stock_reserved + 2
WHERE sku_id = 1
RETURNING stock_on_hand - stock_reserved AS con_lai;

-- Xóa và biết đã xóa những gì
DELETE FROM reviews WHERE rating = 1 AND created_at < now() - interval '1 year'
RETURNING id, product_id, customer_id;
```

### Lấy cả giá trị cũ lẫn mới — `RETURNING old.*, new.*` (PostgreSQL 18+)

Trong `UPDATE`, `RETURNING cot` trả về giá trị **mới**. Từ PostgreSQL 18, bạn gọi tên được cả hai phiên bản của hàng bằng `old` và `new`:

```sql
BEGIN;
UPDATE shops SET rating = rating + 0.1 WHERE id <= 3
RETURNING id, old.rating AS rating_cu, new.rating AS rating_moi;
ROLLBACK;
```

→ **Phải thấy:** 3 hàng: shop 1 `4.5 → 4.6`, shop 2 `4.9 → 5.0`, shop 3 `3.2 → 3.3`. · **Ý nghĩa:** ghi log thay đổi ("ai đổi gì từ bao nhiêu thành bao nhiêu") trong **một** câu, không cần `SELECT` trước.

Với `DELETE`, `old` là hàng bị xóa và `new` toàn `NULL`; với `INSERT` thì ngược lại. Trước PostgreSQL 18 không có cú pháp này: muốn giá trị cũ phải dùng `UPDATE ... FROM` tự JOIN lại chính bảng đó, hoặc `SELECT ... FOR UPDATE` trước.

### Ba ứng dụng thật

**① Lấy khóa vừa sinh** — thay cho `lastInsertId()`.

**② Biết chính xác lệnh đã tác động lên hàng nào.** Quan trọng khi dọn dẹp:

```sql
-- Job dọn reservation hết hạn cần biết giải phóng bao nhiêu của SKU nào
-- (bảng của dự án chính, không có trong DB thực hành)
DELETE FROM inventory_reservations
WHERE status = 'held' AND expires_at < now()
RETURNING sku_id, quantity;
```

Không có `RETURNING`, bạn phải `SELECT` trước rồi `DELETE` — hai query và **có race condition ở giữa**.

**③ Ghi vào nhiều bảng trong một câu**, kết hợp CTE:

```sql
WITH don_moi AS (
  INSERT INTO orders (id, order_number, customer_id, shop_id, status, total_amount, placed_at)
  VALUES (900001, 'ORD-TEST-1', 1, 1, 'pending', 0, now())
  RETURNING id
)
INSERT INTO order_items (id, order_id, sku_id, product_name, unit_price, quantity)
SELECT 9000001, d.id, 1, 'Sản phẩm test', 100000, 2 FROM don_moi;
```

> ⚠️ **Lưu ý quan trọng về CTE có lệnh ghi:** mọi CTE trong cùng một câu nhìn thấy **cùng một snapshot** dữ liệu. Một CTE ghi thì CTE khác **không** thấy thay đổi đó. Đừng viết CTE thứ hai phụ thuộc vào dữ liệu mà CTE thứ nhất vừa `UPDATE`.

---

## 4. UPDATE

### Dạng cơ bản và `UPDATE ... FROM`

```sql
-- Cơ bản
UPDATE shops SET rating = 4.5 WHERE id = 1;

-- Nhiều cột
UPDATE shops SET rating = 4.5, city = 'Đà Nẵng' WHERE id = 1;

-- UPDATE ... FROM: cập nhật dựa trên bảng khác (cú pháp riêng của PostgreSQL)
UPDATE orders o
SET total_amount = t.tong
FROM (SELECT order_id, sum(line_total) AS tong FROM order_items GROUP BY order_id) t
WHERE o.id = t.order_id;
```

`UPDATE ... FROM` là cách chuẩn để đồng bộ dữ liệu giữa hai bảng. Nó nhanh hơn nhiều so với subquery tương quan trong `SET`.

### Cập nhật nguyên tử — mẫu quan trọng nhất

```sql
-- ❌ SAI: đọc rồi ghi ở tầng ứng dụng → race condition
-- const inv = await getInventory(skuId)
-- await setStock(skuId, inv.stock - qty)

-- ✅ ĐÚNG: tính TRONG câu UPDATE, điều kiện TRONG câu UPDATE
UPDATE inventories
SET stock_reserved = stock_reserved + 2
WHERE sku_id = 1 AND stock_on_hand - stock_reserved >= 2
RETURNING stock_on_hand - stock_reserved AS con_lai;
```

Nếu `rowCount = 0` → không đủ hàng. Một câu, nguyên tử, **không có khoảng trống giữa kiểm tra và ghi**.

**⏸️ THỰC HÀNH 4.1** — chứng minh cập nhật nguyên tử tự bảo vệ:

```sql
BEGIN;
UPDATE inventories SET stock_on_hand = 1, stock_reserved = 0 WHERE sku_id = 1;

-- Lần 1: phải THÀNH CÔNG
UPDATE inventories SET stock_reserved = stock_reserved + 1
WHERE sku_id = 1 AND stock_on_hand - stock_reserved >= 1
RETURNING stock_on_hand - stock_reserved AS con_lai;

-- Lần 2: chạy Y HỆT — phải trả về 0 hàng
UPDATE inventories SET stock_reserved = stock_reserved + 1
WHERE sku_id = 1 AND stock_on_hand - stock_reserved >= 1
RETURNING stock_on_hand - stock_reserved AS con_lai;
ROLLBACK;
```

→ **Phải thấy:** lần 2 báo `UPDATE 0`. · **Ý nghĩa:** điều kiện nằm **trong** câu `UPDATE` nên không có khoảng trống để request khác chen vào. Đây là cách chống bán quá tồn kho.


> Đây là cách chống **bán quá tồn kho** — bug đắt nhất của e-commerce. Lý do đầy đủ tại sao nó đúng ở mọi mức isolation nằm ở [doc transaction](../4-transactions/01-transactions-and-concurrency.md#5-ba-cách-chống-oversell--chọn-cái-nào).

### Ba cái bẫy

**① Quên `WHERE`**

```sql
UPDATE shops SET rating = 5.0;   -- 💥 cập nhật TẤT CẢ 200 shop
```

Thói quen phòng tránh ở mục 8.

**② `UPDATE` không đổi gì vẫn tốn chi phí**

```sql
UPDATE shops SET rating = rating WHERE id = 1;   -- vẫn ghi hàng mới do MVCC!
```

Tránh bằng cách thêm điều kiện:

```sql
UPDATE shops SET rating = 4.5 WHERE id = 1 AND rating IS DISTINCT FROM 4.5;
```

`IS DISTINCT FROM` (không phải `<>`) để xử lý đúng khi giá trị cũ là `NULL` — nhớ [module 03](./03-null-and-three-valued-logic.md#6-công-cụ-xử-lý-null).

**③ Cập nhật hàng loạt khóa quá lâu**

`UPDATE` 5 triệu hàng một lần: giữ khóa rất lâu, sinh WAL khổng lồ, làm replica trễ. Chia lô:

```sql
WITH lo AS (
  SELECT id FROM orders WHERE total_amount = 0
  ORDER BY id LIMIT 5000
  FOR UPDATE SKIP LOCKED
)
UPDATE orders o SET total_amount = 1 FROM lo WHERE o.id = lo.id;
```

Lặp tới khi không còn hàng nào. Chi tiết ở [doc migration](../6-operations/01-ddl-and-migrations.md).

---

## 5. DELETE

```sql
DELETE FROM reviews WHERE rating = 1;

-- DELETE ... USING: xóa dựa trên bảng khác
DELETE FROM order_items oi
USING orders o
WHERE oi.order_id = o.id AND o.status = 'cancelled';
```

### `DELETE` vs `TRUNCATE`

| | `DELETE` | `TRUNCATE` |
| --- | --- | --- |
| Có `WHERE` | ✅ | ❌ Xóa hết |
| Tốc độ | Chậm (từng hàng, MVCC) | **Rất nhanh** (bỏ file) |
| Sinh hàng chết → cần VACUUM | ✅ | ❌ |
| Rollback được | ✅ | ✅ (PostgreSQL có transactional DDL) |
| Kích hoạt trigger `DELETE` | ✅ | ❌ |
| Khóa | Khóa hàng | `ACCESS EXCLUSIVE` — **chặn mọi thứ** |

> `TRUNCATE` chỉ dùng ở môi trường dev/test. Ở production nó khóa toàn bộ bảng.

### Xóa mềm — thường là lựa chọn đúng

```sql
-- Thay vì DELETE
UPDATE products SET deleted_at = now() WHERE id = 1;

-- Rồi mọi query đều lọc
SELECT * FROM products WHERE deleted_at IS NULL;
```

Ưu điểm: khôi phục được, giữ lịch sử, không phá vỡ khóa ngoại của dữ liệu cũ.

Cái giá: **mọi** query phải nhớ điều kiện `deleted_at IS NULL`, và unique constraint phải thành partial index:

```sql
CREATE UNIQUE INDEX products_slug_active_uniq
  ON products (slug) WHERE deleted_at IS NULL;
```

Không có partial index, khách hàng không đăng ký lại được bằng email đã xóa mềm. Chi tiết ở [doc constraint](../2-data-modeling/04-constraints-and-keys.md#5-unique-và-partial-unique-index).

---

## 6. UPSERT với ON CONFLICT

Đây là tính năng quan trọng nhất module này.

### Vấn đề: mẫu "tìm rồi ghi" luôn có race condition

```javascript
// ❌ SAI — hai request đồng thời cùng không thấy gì, cùng insert
const existing = await findCartItem(cartId, skuId)
if (existing) await updateQuantity(existing.id, existing.quantity + 1)
else await insertCartItem(cartId, skuId, 1)
```

Hai request đồng thời → cả hai `find` không thấy → cả hai `insert` → lỗi unique (may mắn) hoặc **hai dòng trùng** (nếu không có constraint).

Bug này chỉ xuất hiện khi có tải — tức là **đúng lúc traffic cao nhất**.

### Giải pháp: một câu nguyên tử

```sql
INSERT INTO inventories (sku_id, stock_on_hand, stock_reserved)
VALUES (1, 100, 0)
ON CONFLICT (sku_id)
DO UPDATE SET stock_on_hand = inventories.stock_on_hand + EXCLUDED.stock_on_hand
RETURNING *;
```

Ba thành phần cần hiểu:

| Thành phần | Nghĩa |
| --- | --- |
| `ON CONFLICT (sku_id)` | Cột có `UNIQUE`/PK để phát hiện xung đột |
| `EXCLUDED` | Bảng ảo chứa hàng bạn **định** chèn |
| `inventories.stock_on_hand` | Giá trị **đang có** trong bảng |

### `DO NOTHING` — cho thao tác idempotent

```sql
INSERT INTO reviews (id, product_id, customer_id, rating)
VALUES (900001, 1, 1, 5)
ON CONFLICT DO NOTHING
RETURNING id;
```

Nếu `RETURNING` **không** trả hàng nào → đã tồn tại → bạn biết đây là request trùng.

> Đây là nền của **idempotency key** — mẫu chống tạo đơn trùng khi app mobile tự retry. Chi tiết ở [doc transaction](../4-transactions/01-transactions-and-concurrency.md#9-idempotency-chống-tạo-đơn-trùng).

### Với partial unique index

Nếu unique index có `WHERE`, phải ghi lại điều kiện đó:

```sql
-- Index: CREATE UNIQUE INDEX ... ON skus (product_id) WHERE is_default;
INSERT INTO skus (id, product_id, code, variant_label, price, is_default)
VALUES (999999, 1, 'SKU-X', 'Đỏ / S', 100000, true)
ON CONFLICT (product_id) WHERE is_default
DO UPDATE SET price = EXCLUDED.price;
```

Thiếu `WHERE is_default` → lỗi:
```
ERROR: there is no unique or exclusion constraint matching the ON CONFLICT specification
```

Thông báo lỗi này tốt — nó nói đúng vấn đề.

### Điều kiện thêm trên `DO UPDATE`

```sql
ON CONFLICT (sku_id) DO UPDATE
SET stock_on_hand = EXCLUDED.stock_on_hand
WHERE inventories.stock_on_hand < EXCLUDED.stock_on_hand;   -- chỉ cập nhật nếu lớn hơn
```

---

## 7. MERGE

PostgreSQL 15+ có `MERGE` (chuẩn SQL):

```sql
MERGE INTO inventories i
USING (VALUES (1, 50), (2, 30)) AS src(sku_id, so_luong)
ON i.sku_id = src.sku_id
WHEN MATCHED THEN UPDATE SET stock_on_hand = i.stock_on_hand + src.so_luong
WHEN NOT MATCHED THEN INSERT (sku_id, stock_on_hand, stock_reserved)
                      VALUES (src.sku_id, src.so_luong, 0);
```

### `MERGE` hay `ON CONFLICT`?

| | `ON CONFLICT` | `MERGE` |
| --- | --- | --- |
| Chuẩn SQL | ❌ Riêng PostgreSQL | ✅ |
| Cần unique constraint | ✅ Bắt buộc | ❌ Không |
| Có `DELETE` | ❌ | ✅ |
| An toàn với concurrency | ✅ **Đảm bảo** "chèn hoặc cập nhật" | ⚠️ Hai phiên cùng thấy "chưa có" → cùng `INSERT` → một phiên lỗi **unique violation** |
| Hỗ trợ `RETURNING` | ✅ | Chỉ từ PG17 |

> **Khuyến nghị:** dùng `ON CONFLICT` cho upsert thông thường — nó đơn giản hơn và **đảm bảo an toàn khi đồng thời**: nếu hàng xuất hiện giữa chừng, nó chuyển sang nhánh `DO UPDATE` thay vì báo lỗi. `MERGE` không có cơ chế đó: nhánh `WHEN NOT MATCHED` được chọn theo snapshot lúc bắt đầu, nên khi tranh chấp bạn phải tự bắt lỗi rồi thử lại. Dùng `MERGE` khi cần logic phức tạp (có cả `DELETE`) hoặc đồng bộ hàng loạt từ nguồn ngoài.

### Đồng bộ trọn vẹn: `WHEN NOT MATCHED BY SOURCE` và `merge_action()` (PostgreSQL 17+)

Bài toán đồng bộ thật thường có ba vế: có ở cả hai thì cập nhật, chỉ có ở nguồn thì thêm, **chỉ có ở đích thì xóa**. PostgreSQL 17 thêm vế thứ ba, và hàm `merge_action()` cho `RETURNING` biết mỗi hàng đã đi nhánh nào:

```sql
BEGIN;
CREATE TEMP TABLE kho_dich (sku_id int PRIMARY KEY, so_luong int);
INSERT INTO kho_dich VALUES (1, 10), (2, 20), (3, 30);

MERGE INTO kho_dich d
USING (VALUES (1, 15), (4, 40)) AS src(sku_id, so_luong)
ON d.sku_id = src.sku_id
WHEN MATCHED                 THEN UPDATE SET so_luong = src.so_luong
WHEN NOT MATCHED             THEN INSERT VALUES (src.sku_id, src.so_luong)
WHEN NOT MATCHED BY SOURCE   THEN DELETE              -- có ở đích, không có ở nguồn
RETURNING merge_action() AS hanh_dong, d.*;
ROLLBACK;
```

→ **Phải thấy:** 4 hàng: `UPDATE 1 15` · `DELETE 2 20` · `DELETE 3 30` · `INSERT 4 40`, rồi `MERGE 4`. · **Ý nghĩa:** sau lệnh này `kho_dich` khớp **đúng** nguồn — đây là thứ `ON CONFLICT` không làm được.

> ⚠️ `WHEN NOT MATCHED BY SOURCE THEN DELETE` xóa **mọi** hàng của bảng đích không có trong nguồn. Nguồn thiếu dữ liệu (file import bị cắt nửa chừng) là bảng đích mất dữ liệu tương ứng. Luôn chạy trong transaction và kiểm `RETURNING` trước khi `COMMIT`.

---

## 8. Năm thói quen an toàn

### ① Luôn `SELECT` trước khi `UPDATE`/`DELETE`

```sql
-- Bước 1: xem sẽ tác động lên gì
SELECT count(*), min(id), max(id) FROM reviews WHERE rating = 1;

-- Bước 2: nếu con số hợp lý, mới đổi thành DELETE
DELETE FROM reviews WHERE rating = 1;
```

### ② Bọc trong transaction khi làm tay

```sql
BEGIN;
UPDATE shops SET rating = 5.0 WHERE city = 'Hà Nội';
-- Kiểm tra
SELECT count(*) FROM shops WHERE rating = 5.0;
-- Hài lòng thì COMMIT, không thì ROLLBACK
ROLLBACK;
```

> Thói quen này đã cứu vô số kỹ sư. **Luôn gõ `BEGIN;` trước khi gõ `UPDATE` hay `DELETE` trên dữ liệu thật.**

### ③ Dùng `RETURNING` để xác nhận

```sql
DELETE FROM reviews WHERE rating = 1 RETURNING id, product_id;
```

Bạn thấy **chính xác** cái gì đã bị xóa, và ghi log được.

### ④ Bật `ON_ERROR_ROLLBACK` trong `psql`

```sql
\set ON_ERROR_ROLLBACK interactive
```

Trong transaction dài, một lệnh lỗi sẽ không hủy toàn bộ transaction. Cụ thể, trước **mỗi** lệnh bạn gõ, `psql` ngầm tạo một savepoint; lệnh lỗi thì nó quay về savepoint đó. Giá trị `interactive` chỉ bật khi bạn **gõ tay** — chạy file bằng `psql -f` thì không, để script lỗi vẫn dừng như bình thường. Muốn bật mặc định, thêm dòng trên vào `~/.psqlrc`.

### ⑤ Đặt `statement_timeout` trước lệnh nặng

```sql
SET statement_timeout = '30s';
UPDATE ... ;
```

Nếu lệnh chạy quá lâu, nó tự hủy thay vì khóa bảng vô thời hạn.

---

## 9. Trade-offs

| Được | Trả giá |
| --- | --- |
| `RETURNING` → một vòng thay vì hai | Riêng PostgreSQL, không chuyển sang MySQL được |
| `ON CONFLICT` → nguyên tử, hết race condition | Cần có unique constraint phù hợp |
| `UPDATE ... FROM` → đồng bộ bảng hiệu quả | Cú pháp riêng PostgreSQL |
| Xóa mềm → khôi phục được, giữ lịch sử | Mọi query phải nhớ lọc; unique phải thành partial |
| Insert nhiều hàng một câu → nhanh hơn ~10× | Câu SQL dài; giới hạn số tham số |
| Chia lô → không khóa lâu | Phức tạp hơn; cần vòng lặp ở ứng dụng |

### Chi phí ẩn của `UPDATE` — nhắc lại

Vì MVCC, `UPDATE` một cột trên bảng có 8 index = ghi một hàng mới + cập nhật 8 index — trừ khi nó được làm **HOT update** (cột bị sửa không nằm trong index nào **và** page còn chỗ; xem [MVCC mục 7](../3-engine-internals/01-mvcc.md#7-hot-update-và-fillfactor)). Mỗi index bạn thêm lên một cột hay bị sửa là tắt HOT cho các `UPDATE` đó. Trên bảng ghi nhiều (`inventories`), **ít index là một tính năng**.

Đây là lý do [doc index](../5-performance/01-indexing-and-explain.md#9-chi-phí-của-index-và-cách-tìm-index-vô-dụng) khuyên đo thuế ghi trước khi thêm index.

---

## 10. Bài tập

> ⚠️ Bài tập module này **thay đổi dữ liệu**. Luôn `BEGIN;` trước và `ROLLBACK;` sau, hoặc dựng lại DB từ [seed](../labs/).

### Bài 1 — Bẫy DEFAULT

```sql
\set ON_ERROR_ROLLBACK interactive
BEGIN;
CREATE TEMP TABLE t (id int, status text NOT NULL DEFAULT 'active');
INSERT INTO t (id) VALUES (1);                  -- ?
INSERT INTO t (id, status) VALUES (2, NULL);    -- ? đoán trước!
INSERT INTO t (id, status) VALUES (3, DEFAULT); -- ?
SELECT * FROM t;
ROLLBACK;
```

Giải thích kết quả dòng 2 và liên hệ với cách ORM sinh SQL. Rồi chạy lại **không có** dòng `\set` đầu tiên (gõ `\unset ON_ERROR_ROLLBACK`): `SELECT` cuối ra gì, và vì sao?

<details><summary>Đáp án</summary>

Có `ON_ERROR_ROLLBACK`: dòng 2 lỗi `null value ... violates not-null constraint`, `SELECT` ra **2 hàng**: `1 | active`, `3 | active`. Không có nó: từ dòng 2 trở đi mọi lệnh báo `current transaction is aborted`, kể cả `SELECT`.

Để chèn ID 2 và nhận trạng thái mặc định, bỏ cột `status` hoặc truyền `DEFAULT`.

```sql
INSERT INTO t (id) VALUES (2);
-- Hoặc INSERT INTO t (id, status) VALUES (2, DEFAULT);
```

</details>

### Bài 2 — RETURNING

```sql
BEGIN;
-- a) Thêm một shop, lấy về id và created_at mà không SELECT lại
-- b) Cập nhật rating của 5 shop, RETURNING giá trị cũ và mới
--    (PG18+: RETURNING old.rating, new.rating — mục 3.
--     Bản cũ hơn: phải UPDATE ... FROM tự JOIN lại chính bảng shops)
-- c) Xóa review rating = 1 của một sản phẩm, RETURNING để đếm đã xóa bao nhiêu
ROLLBACK;
```

<details><summary>Đáp án</summary>

b) Với `SET rating = 4.5 WHERE id <= 5`: rating cũ của shop 1–5 là **4.5 · 4.9 · 3.2 · 4.0 · 4.2**, mới đều là 4.5 (shop 1 "đổi" mà giá trị không đổi — vẫn sinh hàng mới do MVCC). c) Sản phẩm `id = 1` có **4** review, cả 4 đều 1 sao → `DELETE 4`. Sản phẩm `id = 5` ra `DELETE 0` vì 4 review của nó đều 5 sao.

</details>

### Bài 3 — Cập nhật nguyên tử ⭐⭐

Mô phỏng bài toán chống bán quá tồn kho:

```sql
-- Chuẩn bị: chọn một SKU và set tồn kho = 1
BEGIN;
UPDATE inventories SET stock_on_hand = 1, stock_reserved = 0 WHERE sku_id = 1;

-- Cách SAI: đọc rồi ghi
SELECT stock_on_hand - stock_reserved FROM inventories WHERE sku_id = 1;  -- thấy 1
UPDATE inventories SET stock_reserved = 1 WHERE sku_id = 1;               -- ghi

ROLLBACK;
```

Mở transaction mới, đặt lại tồn kho về 1 và số đã giữ về 0 như lúc chuẩn bị. Viết một câu UPDATE có điều kiện để giữ thêm một đơn vị, chạy **hai lần liên tiếp** rồi rollback. Lần thứ hai trả về gì? `rowCount` bằng bao nhiêu?

Rồi mở **hai cửa sổ `psql`** và thử chạy đồng thời cả hai cách. Cách nào bán quá?

<details><summary>Đáp án</summary>

```sql
UPDATE inventories
SET stock_reserved = stock_reserved + 1
WHERE sku_id = 1 AND stock_on_hand - stock_reserved >= 1
RETURNING stock_on_hand - stock_reserved AS con_lai;
```

Lần 1 trả về `con_lai = 0`, `UPDATE 1`. Lần 2 trả về **0 hàng**, `UPDATE 0` — `rowCount = 0` là tín hiệu "hết hàng" cho ứng dụng.

Với hai transaction READ COMMITTED, cách đọc rồi ghi có thể cho cả hai khách thành công dù chỉ có một lượt giữ. Bản UPDATE có điều kiện kiểm tra lại số lượng sau khi chờ khóa, nên lượt thứ hai cập nhật 0 hàng nếu lượt thứ nhất đã commit.

</details>

> Đây là bài chuẩn bị trực tiếp cho [track 4 · Transactions](../4-transactions/).

### Bài 4 — UPSERT

```sql
BEGIN;
-- a) Viết UPSERT: thêm review, nếu (customer_id, product_id) đã có thì cập nhật rating
--    (cần tạo unique constraint trước)
-- b) Chạy 2 lần, xác nhận chỉ có 1 hàng
-- c) Viết ON CONFLICT DO NOTHING và dùng RETURNING để biết đã chèn hay bỏ qua
ROLLBACK;
```

<details><summary>Đáp án</summary>

Tạo được `UNIQUE (customer_id, product_id)` ngay vì DB thực hành không có cặp trùng. Sau 2 lần UPSERT cho cặp (khách 1, sản phẩm 1) → **1** hàng, rating là giá trị của lần sau. `DO NOTHING ... RETURNING id` cho cùng cặp → **0 hàng** (`INSERT 0 0`).

```sql
BEGIN;
ALTER TABLE reviews ADD UNIQUE (customer_id, product_id);

INSERT INTO reviews (id, customer_id, product_id, rating)
VALUES (80001, 1, 1, 4)
ON CONFLICT (customer_id, product_id) DO UPDATE SET rating = excluded.rating
RETURNING id, rating;

INSERT INTO reviews (id, customer_id, product_id, rating)
VALUES (80002, 1, 1, 5)
ON CONFLICT (customer_id, product_id) DO UPDATE SET rating = excluded.rating
RETURNING id, rating;

INSERT INTO reviews (id, customer_id, product_id, rating)
VALUES (80003, 1, 1, 3)
ON CONFLICT (customer_id, product_id) DO NOTHING
RETURNING id;

SELECT id, rating FROM reviews WHERE customer_id = 1 AND product_id = 1;
ROLLBACK;
```

</details>

### Bài 5 — UPDATE ... FROM

Tổng tiền đơn hàng trong DB thực hành đã được tính sẵn. Hãy **cố tình làm sai** rồi sửa:

```sql
BEGIN;
UPDATE orders SET total_amount = 0 WHERE id <= 1000;
-- Giờ viết UPDATE ... FROM để tính lại từ order_items
-- Xác nhận bằng cách so với line_total
ROLLBACK;
```

So sánh `EXPLAIN (ANALYZE)` giữa `UPDATE ... FROM` và subquery tương quan trong `SET`. Chênh bao nhiêu?

> Subquery tương quan trong `SET` chạy **một lần cho mỗi đơn**, và mỗi lần quét cả 750.000 dòng `order_items` (chưa có index `order_id`). Đo nó trên `WHERE id <= 100` thôi — 1.000 đơn đã mất cỡ nửa phút.

<details><summary>Đáp án</summary>

Máy kiểm chứng: `UPDATE ... FROM` cho 1.000 đơn khoảng **0,5 giây** — gần như toàn bộ là một lần gom nhóm cả `order_items`, nên 100 hay 1.000 đơn cũng tốn cỡ đó. Subquery tương quan khoảng **33 ms mỗi đơn** (`SubPlan` quét `order_items` một lần mỗi đơn): ~3,3 giây cho 100 đơn, ~34 giây cho 1.000 đơn. Kiểm tra sau khi sửa: số đơn có `total_amount <> sum(line_total)` phải là **0**.

```sql
WITH totals AS (
    SELECT o.id AS order_id, coalesce(sum(oi.line_total), 0) AS amount
    FROM orders o LEFT JOIN order_items oi ON oi.order_id = o.id
    WHERE o.id <= 1000
    GROUP BY o.id
)
UPDATE orders o
SET total_amount = totals.amount
FROM totals
WHERE o.id = totals.order_id;
```

`totals` có đúng một dòng mỗi đơn cần sửa. Nếu đơn không có dòng hàng, tổng bằng 0. Để so với subquery tương quan, đặt cùng giới hạn `o.id <= 100` và chạy các lệnh `EXPLAIN (ANALYZE)` trong transaction lab có rollback.

</details>

### Bài 6 — Chia lô

Vòng lặp chạy **trong** DB cần một chút PL/pgSQL, ngôn ngữ thủ tục của PostgreSQL. Khối `DO` chạy một đoạn PL/pgSQL không tên, một lần, ngay tại chỗ. Năm thứ cần biết cho bài này:

```sql
DO $$                                    -- $$ ... $$ bao thân khối, khỏi lo escape dấu '
DECLARE
  so_hang int;                           -- biến khai báo trước khi dùng
BEGIN
  LOOP
    UPDATE shops SET rating = rating WHERE false;     -- thay bằng UPDATE một lô của bạn
    GET DIAGNOSTICS so_hang = ROW_COUNT;               -- số hàng lệnh vừa rồi đụng tới
    RAISE NOTICE 'Lô này cập nhật % hàng', so_hang;   -- in ra màn hình
    EXIT WHEN so_hang = 0;                             -- hết việc thì thoát vòng
    COMMIT;                                            -- nhả khóa sau mỗi lô (PG11+)
  END LOOP;
END $$;
```

→ **Phải thấy:** `NOTICE: Lô này cập nhật 0 hàng` rồi `DO`. `COMMIT` bên trong `DO` chỉ được phép khi khối `DO` **không** nằm trong `BEGIN ... ROLLBACK` của bạn (nếu có, lỗi `invalid transaction termination`). Vì vậy bài này nên làm trên **bảng tạm** hoặc một bản sao, không phải bảng thật.

Viết vòng lặp cập nhật 50.000 hàng theo lô 5.000, dùng `FOR UPDATE SKIP LOCKED`.

Đo: thời gian tổng, và (nếu mở được hai session) kiểm tra rằng session khác **vẫn đọc/ghi được** bảng đó trong lúc lô đang chạy.

<details><summary>Đáp án</summary>

Ví dụ cập nhật đúng một lần mỗi hàng của bảng tạm. Cột `processed` giúp vòng lặp kết thúc. Chạy khối `DO` ở cấp cao nhất, với autocommit.

```sql
CREATE TEMP TABLE batch_lab AS
SELECT id, price, false AS processed FROM skus;
ALTER TABLE batch_lab ADD PRIMARY KEY (id);

DO $$
DECLARE
    changed integer;
BEGIN
    LOOP
        WITH batch AS (
            SELECT id FROM batch_lab WHERE NOT processed
            ORDER BY id LIMIT 5000 FOR UPDATE SKIP LOCKED
        )
        UPDATE batch_lab t
        SET price = t.price * 0.99, processed = true
        FROM batch WHERE t.id = batch.id;

        GET DIAGNOSTICS changed = ROW_COUNT;
        EXIT WHEN changed = 0;
        COMMIT;
    END LOOP;
END $$;

SELECT count(*) FROM batch_lab WHERE processed;
```

Bảng tạm chỉ thấy trong session tạo nó. Để thử nhiều session, dùng bảng lab dùng chung. Khi có worker khác giữ khóa, một lô rỗng chỉ cho biết hiện không lấy được hàng, nên kiểm tra các hàng tồn hoặc để scheduler chạy lại.

</details>

### Bài 7 — Xóa mềm

```sql
-- a) Thêm cột deleted_at vào reviews
-- b) "Xóa" 100 review bằng cách set deleted_at
-- c) Viết query đếm review "còn sống"
-- d) Tạo partial unique index cho (customer_id, product_id) chỉ áp cho hàng chưa xóa
-- e) Chứng minh: xóa mềm rồi thêm lại cùng cặp → THÀNH CÔNG
--    Nhưng thêm hai lần khi chưa xóa → BỊ CHẶN
```

Bước (e) là bước quan trọng nhất — nó chứng minh partial index hoạt động đúng.

<details><summary>Đáp án</summary>

Xóa mềm 100 review có `id <= 100` → còn sống **79.900**. Review `id = 1` là cặp (khách **4**, sản phẩm **2**): sau khi nó bị xóa mềm, `INSERT` lại cặp (4, 2) **thành công**; `INSERT` cặp đó lần nữa → lỗi `duplicate key value violates unique constraint`.

</details>

### Tiêu chí tự đánh giá

- [ ] Biết `DEFAULT` không chạy khi truyền `NULL` tường minh
- [ ] Dùng `RETURNING` thay vì `SELECT` lại
- [ ] Viết được cập nhật nguyên tử `UPDATE ... WHERE <điều kiện>` và hiểu **vì sao** nó chống được race condition
- [ ] Biết `UPDATE` sinh hàng chết do MVCC, và tránh update không đổi gì
- [ ] Viết được `ON CONFLICT DO UPDATE` với `EXCLUDED`
- [ ] Biết dùng `ON CONFLICT ... WHERE` với partial unique index
- [ ] Biết `TRUNCATE` khóa `ACCESS EXCLUSIVE` nên không dùng ở production
- [ ] **Luôn gõ `BEGIN;` trước `UPDATE`/`DELETE` làm tay**

---

## Bạn đã học xong phần ngôn ngữ của track 1

Kiểm tra lại bằng [7 câu hỏi đầu vào L0](../ROADMAP.md#3-kiểm-tra-đầu-vào--bạn-nên-bắt-đầu-từ-đâu). Giờ bạn phải trả lời được hết.

Còn hai bước trước khi sang L1:

**Tiếp theo:**
- [09 — Mẫu truy vấn nâng cao](./09-advanced-query-patterns.md): áp dụng mọi thứ vào chính dự án E-Commerce
- rồi [10 — Dự án 1: 50 truy vấn](./10-project-50-queries.md): bài kiểm tra cuối L0, cần đúng ≥ 45/50 để sang [Track 2 · Data Modeling](../2-data-modeling/)

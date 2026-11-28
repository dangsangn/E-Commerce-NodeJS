# 01 — DDL và Migration: thay đổi schema mà không sập production

> Các module [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md) và [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md) dạy bạn viết schema **đúng**. Doc này dạy bạn **thay đổi** nó khi hệ thống đang chạy và có người dùng thật.
>
> Đây là chỗ ranh giới giữa junior và senior hiện ra rõ nhất. Junior viết `ALTER TABLE` chạy được trên máy mình. Senior biết `ALTER TABLE` nào **khóa bảng 40 phút** trên 50 triệu hàng và làm toàn bộ API timeout.
>
> Doc này có phần dài về **lock**. Đừng bỏ qua nó — đó là phần đắt giá nhất.

---

## Mục lục

1. [Transactional DDL — món quà lớn nhất của Postgres](#1-transactional-ddl--món-quà-lớn-nhất-của-postgres)
2. [Lock: vì sao ALTER TABLE làm sập production](#2-lock-vì-sao-alter-table-làm-sập-production)
3. [Bảng tra: thao tác nào an toàn, thao tác nào không](#3-bảng-tra-thao-tác-nào-an-toàn-thao-tác-nào-không)
4. [Bảy công thức migration an toàn](#4-bảy-công-thức-migration-an-toàn)
5. [Expand–Contract: đổi schema không downtime](#5-expandcontract-đổi-schema-không-downtime)
6. [Trigger: updated_at và những thứ constraint không làm được](#6-trigger-updated_at-và-những-thứ-constraint-không-làm-được)
7. [Tổ chức migration trong dự án này](#7-tổ-chức-migration-trong-dự-án-này)
8. [Migrate dữ liệu thật từ MongoDB](#8-migrate-dữ-liệu-thật-từ-mongodb)
9. [Trade-offs](#9-trade-offs)
10. [Bài tập](#10-bài-tập)

---

## 1. Transactional DDL — món quà lớn nhất của Postgres

### Nó là gì

Ở PostgreSQL, **DDL nằm trong transaction được**:

```sql
BEGIN;
  CREATE TABLE order_items (...);
  ALTER TABLE orders ADD COLUMN order_number text;
  CREATE INDEX orders_number_idx ON orders (order_number);
  UPDATE orders SET order_number = 'ORD-' || id;
  ALTER TABLE orders ALTER COLUMN order_number SET NOT NULL;
COMMIT;
```

Nếu lệnh thứ tư fail, **cả bốn lệnh trước đó bị hủy**. Database quay về đúng trạng thái trước `BEGIN`. Không có "migration chạy được nửa".

### Vì sao đây là chuyện lớn

Hãy so sánh với các hệ khác:

| Hệ | DDL trong transaction? |
| --- | --- |
| **PostgreSQL** | ✅ Gần như toàn bộ |
| MySQL | ❌ Mỗi DDL tự động commit. Migration fail giữa đường → schema ở trạng thái nửa vời |
| Oracle | ❌ Tự động commit |
| MongoDB | ❌ Không có khái niệm DDL transaction |

Với MySQL, migration fail ở lệnh thứ 4/6 nghĩa là bạn phải **tự tay** sửa 3 lệnh đầu đã chạy — trong lúc production đang lỗi và bạn đang căng thẳng. Đây là loại tình huống sinh ra sự cố.

Với Postgres, bạn `ROLLBACK` và về nguyên trạng.

### Hệ quả thực tiễn: mỗi migration phải là một transaction

> **Quy tắc:** một migration = một transaction = một đơn vị nguyên tử. Nếu nó fail, không có gì thay đổi.

Đây là quy tắc bạn nên áp dụng ngay khi viết migration Postgres đầu tiên. Nó biến migration từ "một chuỗi lệnh hy vọng chạy hết" thành "một thay đổi hoặc có hoặc không".

### Các ngoại lệ — lệnh KHÔNG chạy được trong transaction

Nhớ bảng này, vì bạn sẽ gặp chúng:

| Lệnh | Vì sao ngoại lệ |
| --- | --- |
| `CREATE INDEX CONCURRENTLY` | Nó cố tình không lock, nên cần commit từng giai đoạn |
| `DROP INDEX CONCURRENTLY` | Cùng lý do |
| `ALTER TYPE ... ADD VALUE` (PG < 12) | Từ PG12 thì được, trừ khi dùng ngay value mới trong cùng transaction |
| `VACUUM`, `REINDEX CONCURRENTLY` | Là thao tác bảo trì, không phải DDL |

Và `CREATE INDEX CONCURRENTLY` chính là lệnh bạn **bắt buộc** dùng ở production (mục 3). Nghĩa là: migration tạo index ở production thường phải nằm **ngoài** transaction, và bạn phải xử lý trường hợp nó fail giữa đường (nó để lại index ở trạng thái `INVALID` — phải `DROP` rồi làm lại).

---

## 2. Lock: vì sao ALTER TABLE làm sập production

Đây là phần quan trọng nhất doc này.

### Mô hình lock, nói đủ để dùng

Postgres có 8 mức table lock (đủ cả ma trận và cách nhớ ở [Lock và deadlock](../4-transactions/02-locks-and-deadlocks.md)). Để viết migration an toàn, bạn chỉ cần nhớ **ba** mức và một luật:

| Mức lock | Ai lấy nó | Nó chặn ai |
| --- | --- | --- |
| `ACCESS SHARE` | `SELECT` | Chỉ chặn `ACCESS EXCLUSIVE` |
| `ROW EXCLUSIVE` | `INSERT`, `UPDATE`, `DELETE` | Chặn `SHARE`, `SHARE ROW EXCLUSIVE`, `EXCLUSIVE`, `ACCESS EXCLUSIVE` — tức mọi DDL "nặng" như `CREATE INDEX` thường |
| `ACCESS EXCLUSIVE` | Phần lớn `ALTER TABLE`, `DROP TABLE`, `TRUNCATE`, `VACUUM FULL` | **Chặn TẤT CẢ. Kể cả `SELECT`.** |

**Luật:** `ACCESS EXCLUSIVE` chặn mọi thứ. Trong lúc bạn giữ nó, **không một query nào** chạm được vào bảng đó.

### Kịch bản làm sập hệ thống — đọc kỹ, vì nó rất dễ xảy ra

Bạn chạy `ALTER TABLE orders ADD COLUMN note text;`. Lệnh này ở PG11+ là **cực nhanh** (chỉ sửa catalog, không rewrite bảng). Chỉ mất vài millisecond. An toàn, đúng không?

**Không, nếu có một query dài đang chạy.** Xem chuỗi sự kiện:

```
t=0s    Một báo cáo chạy: SELECT ... FROM orders ... (mất 5 phút)
        → giữ ACCESS SHARE trên orders

t=10s   Bạn chạy: ALTER TABLE orders ADD COLUMN note text;
        → cần ACCESS EXCLUSIVE
        → bị CHẶN, phải xếp hàng chờ báo cáo xong
        → ⚠️ NHƯNG NÓ ĐÃ VÀO HÀNG ĐỢI

t=11s   Một request user: SELECT * FROM orders WHERE id = ...
        → chỉ cần ACCESS SHARE (bình thường tương thích với báo cáo)
        → NHƯNG hàng đợi lock là FIFO
        → nó phải xếp hàng SAU ALTER TABLE
        → 💥 BỊ CHẶN

t=11s+  Mọi request tiếp theo cũng xếp hàng phía sau
        → connection pool cạn trong ~30 giây
        → toàn bộ API timeout
        → hệ thống sập

t=5m    Báo cáo xong → ALTER chạy trong 3ms → mọi thứ bình thường lại
```

**Điểm cốt lõi:** `ALTER TABLE` của bạn chỉ mất **3 millisecond**, nhưng hệ thống sập **5 phút**. Không phải vì lệnh chậm — mà vì nó **đứng chờ trong hàng đợi lock và chặn mọi người phía sau**.

Đây là sự cố production kinh điển, và nó làm rất nhiều người bối rối vì "lệnh của tôi nhanh mà".

### Cách phòng — hai dòng bạn phải thêm vào mọi migration

```sql
SET lock_timeout = '3s';
SET statement_timeout = '30s';
```

`lock_timeout = 3s`: nếu không lấy được lock trong 3 giây, **bỏ cuộc** thay vì xếp hàng chặn người khác. Migration fail, bạn chạy lại lúc hệ thống rảnh. Fail một migration rẻ hơn sập một hệ thống rất nhiều.

`statement_timeout = 30s`: nếu bản thân lệnh chạy quá 30 giây, hủy nó.

> **Đây là hai dòng có tỷ lệ giá trị/công sức cao nhất trong toàn bộ doc này.** Thêm chúng vào template migration của bạn ngay hôm nay.

Với migration cần chạy lâu thật (backfill dữ liệu), tăng `statement_timeout` cho riêng migration đó — nhưng **giữ `lock_timeout` thấp**.

### Kiểm tra ai đang giữ lock

Khi migration bị treo, đây là câu query cứu bạn:

```sql
SELECT pid,
       pg_blocking_pids(pid) AS blocked_by,   -- ⭐ ai đang chặn pid này
       state, wait_event_type, wait_event,
       now() - xact_start AS xact_age,
       left(query, 80) AS query
FROM pg_stat_activity
WHERE datname = current_database() AND state <> 'idle'
  AND pid <> pg_backend_pid()
ORDER BY xact_start;
```

**Phải thấy** khi dựng lại kịch bản trên (bài 4) — ba session, mỗi cái chặn cái sau:

```
  pid  | blocked_by | state  | wait_event_type | query
-------+------------+--------+-----------------+--------------------------------------
 30909 | {}         | ...    | ...             | BEGIN; SELECT count(*) FROM products ...
 30913 | {30909}    | active | Lock            | ALTER TABLE products ADD COLUMN ...
 30951 | {30913}    | active | Lock            | SELECT count(*) FROM products
```

Đọc cột `blocked_by` như một chuỗi: `SELECT` bị `ALTER` chặn, `ALTER` bị transaction đầu chặn. Thủ phạm là hàng có `blocked_by = {}` mà **các hàng khác trỏ tới** — thường ở trạng thái `idle in transaction`, không chạy gì cả. Đừng hủy nhầm cái `ALTER` đang chờ.

Tìm ra thủ phạm rồi? `SELECT pg_cancel_backend(pid)` để hủy câu đang chạy, `pg_terminate_backend(pid)` để cắt đứt kết nối (bắt buộc với session `idle in transaction` — nó không có câu nào để hủy). Nhớ query này — bạn sẽ cần nó vào một đêm nào đó.

---

## 3. Bảng tra: thao tác nào an toàn, thao tác nào không

In ra. Kiểm tra bảng này **trước** mỗi migration ở production.

### ✅ An toàn (nhanh, chỉ sửa catalog — nhưng vẫn cần `lock_timeout`)

| Thao tác | Ghi chú |
| --- | --- |
| `ADD COLUMN` (nullable, không default) | Luôn nhanh |
| `ADD COLUMN ... DEFAULT <hằng số>` | Nhanh **từ PG11**. Trước đó rewrite toàn bảng |
| `DROP COLUMN` | Nhanh — chỉ đánh dấu ẩn, không đòi lại dung lượng ngay (cần `VACUUM FULL` để đòi) |
| `ADD CONSTRAINT ... NOT VALID` | Không kiểm tra hàng cũ → nhanh |
| `VALIDATE CONSTRAINT` | Quét bảng nhưng **không** chặn đọc/ghi |
| `RENAME COLUMN` / `RENAME TABLE` | Nhanh, nhưng **phá code đang chạy** — xem mục 5 |
| `ALTER COLUMN DROP NOT NULL` | Nhanh |
| `ALTER COLUMN SET DEFAULT` | Nhanh, **kể cả hàm volatile** — default mới chỉ áp cho hàng chèn sau đó, không đụng hàng cũ |
| `CREATE INDEX CONCURRENTLY` | Chậm nhưng **không chặn ghi** |
| `varchar(50)` → `varchar(100)` (nới rộng) | Không rewrite (PG9.2+) |
| `varchar(n)` → `text` | Không rewrite |

### ⚠️ Nguy hiểm (giữ lock mạnh trong lúc quét hoặc viết lại cả bảng)

Hai thứ khác nhau làm một thao tác nguy hiểm: **mức lock** (chặn ai) và **việc nó làm với bảng** (bao lâu). *Rewrite* là viết lại toàn bộ file bảng (tốn thời gian và gấp đôi dung lượng); *quét* chỉ đọc qua mọi hàng để kiểm tra. Cả hai đều tỷ lệ với kích thước bảng.

| Thao tác | Lock | Làm gì với bảng | Cách làm an toàn |
| --- | --- | --- | --- |
| `ALTER COLUMN TYPE` (đổi kiểu thật) | `ACCESS EXCLUSIVE` — chặn cả `SELECT` | **Rewrite** + build lại index | Cột mới + backfill (công thức 7) |
| `ALTER COLUMN SET NOT NULL` | `ACCESS EXCLUSIVE` | **Quét** toàn bảng (không rewrite) | `CHECK NOT VALID` → `VALIDATE` → `SET NOT NULL` (công thức 2) |
| `ADD CONSTRAINT ... CHECK` (validate ngay) | `ACCESS EXCLUSIVE` | Quét toàn bảng | `NOT VALID` → `VALIDATE` (công thức 3) |
| `ADD FOREIGN KEY` (validate ngay) | `SHARE ROW EXCLUSIVE` trên **cả hai** bảng — đọc được, **chặn mọi ghi** | Quét bảng con | `NOT VALID` → `VALIDATE` (công thức 4) |
| `CREATE INDEX` (không `CONCURRENTLY`) | `SHARE` — đọc được, **chặn mọi `INSERT`/`UPDATE`/`DELETE`** | Quét + build index | Luôn `CONCURRENTLY` ở production |
| `ADD PRIMARY KEY` | `ACCESS EXCLUSIVE` | Build unique index + kiểm tra NOT NULL | Build unique index `CONCURRENTLY` trước, rồi `ADD CONSTRAINT ... USING INDEX` |
| `varchar(100)` → `varchar(50)` (thu hẹp) | `ACCESS EXCLUSIVE` | Rewrite + có thể fail | Thêm `CHECK` trước để biết có hàng vi phạm |
| `ADD COLUMN ... DEFAULT <hàm volatile>` (`gen_random_uuid()`, `clock_timestamp()`) | `ACCESS EXCLUSIVE` | Rewrite (mỗi hàng cần giá trị riêng) | Thêm nullable → backfill → `SET DEFAULT` → `NOT NULL` (công thức 1) |
| `VACUUM FULL` | `ACCESS EXCLUSIVE` | Rewrite, có thể **hàng giờ** | Dùng `pg_repack` (extension) |
| `TRUNCATE` | `ACCESS EXCLUSIVE` | Thay file bảng | Chỉ ở môi trường dev |

Tự kiểm chứng được cả hai cột: trong một transaction, chạy lệnh rồi xem `pg_locks` (lock nào đang giữ) và so `pg_relation_filenode('bảng')` trước/sau (đổi số = bảng đã bị rewrite), rồi `ROLLBACK`.

### Cách tự kiểm tra nếu không chắc

Chạy trong transaction rồi rollback, đo thời gian:

```sql
BEGIN;
SET lock_timeout = '2s';
\timing on
ALTER TABLE orders ALTER COLUMN total_amount TYPE numeric(14,2);
ROLLBACK;
```

Nếu nó chạy 4 phút trên bản copy production, nó sẽ **chặn mọi thứ 4 phút** ở production. Không đoán — **đo**.

(Và nhớ: đo trên bản copy có **cùng lượng dữ liệu**. Đo trên máy dev với 100 hàng thì mọi thứ đều "nhanh".)

---

## 4. Bảy công thức migration an toàn

Học thuộc bảy công thức này và bạn xử lý được 90% migration thực tế.

### Công thức 1 — Thêm cột

```sql
BEGIN;
SET lock_timeout = '3s';

ALTER TABLE products ADD COLUMN rating_count integer NOT NULL DEFAULT 0;

COMMIT;
```

Nhanh từ PG11. Nếu default là hàm volatile (`gen_random_uuid()`), nó **sẽ** rewrite — lúc đó tách thành: add nullable → backfill theo lô → set default → set not null.

### Công thức 2 — Thêm `NOT NULL` vào cột đã có (⭐ dùng nhiều)

Cách sai:
```sql
ALTER TABLE products ALTER COLUMN slug SET NOT NULL;   -- ❌ quét bảng, giữ ACCESS EXCLUSIVE
```

Cách đúng, ba bước:
```sql
-- Bước 1: thêm CHECK không validate — TỨC THÌ, chỉ áp cho hàng mới
ALTER TABLE products
  ADD CONSTRAINT products_slug_not_null_check
  CHECK (slug IS NOT NULL) NOT VALID;

-- Bước 2: backfill hàng cũ (theo lô, xem công thức 6)
UPDATE products SET slug = ... WHERE slug IS NULL;

-- Bước 3: validate — quét bảng nhưng CHỈ giữ SHARE UPDATE EXCLUSIVE
--          → SELECT/INSERT/UPDATE vẫn chạy bình thường
ALTER TABLE products VALIDATE CONSTRAINT products_slug_not_null_check;

-- Bước 4 (PG12+): giờ SET NOT NULL là TỨC THÌ, vì Postgres tin CHECK đã validate
ALTER TABLE products ALTER COLUMN slug SET NOT NULL;
ALTER TABLE products DROP CONSTRAINT products_slug_not_null_check;
```

Điểm hay ở bước 4: **PG12+ nhận ra** đã có `CHECK (slug IS NOT NULL)` đã validate, nên không cần quét lại. Đây là mẹo rất đáng biết, và nó biến một thao tác nguy hiểm thành an toàn hoàn toàn.

### Công thức 3 — Thêm `CHECK` constraint

```sql
-- Tức thì, áp cho hàng mới
ALTER TABLE inventories
  ADD CONSTRAINT inventories_stock_non_negative_check
  CHECK (stock_on_hand >= 0) NOT VALID;

-- Sửa hàng cũ vi phạm (hoặc điều tra vì sao có hàng âm!)
-- ...

-- Validate, không chặn traffic
ALTER TABLE inventories VALIDATE CONSTRAINT inventories_stock_non_negative_check;
```

`NOT VALID` là một trong những tính năng thực dụng nhất của Postgres. Nó cho bạn **chặn dữ liệu sai mới ngay lập tức** trong khi vẫn có thời gian dọn dữ liệu sai cũ.

### Công thức 4 — Thêm FOREIGN KEY

```sql
SET lock_timeout = '3s';   -- NOT VALID vẫn lấy SHARE ROW EXCLUSIVE trên cả hai bảng, dù rất ngắn

ALTER TABLE order_items
  ADD CONSTRAINT order_items_sku_id_fkey
  FOREIGN KEY (sku_id) REFERENCES skus(id) ON DELETE SET NULL
  NOT VALID;

-- Bắt buộc: index cho cột FK, và CONCURRENTLY vì bảng đang có traffic
CREATE INDEX CONCURRENTLY order_items_sku_id_idx ON order_items (sku_id);

ALTER TABLE order_items VALIDATE CONSTRAINT order_items_sku_id_fkey;
```

Nhớ: `ADD FOREIGN KEY` validate ngay giữ `SHARE ROW EXCLUSIVE` trên **cả hai** bảng suốt lúc quét — mọi ghi vào cả `order_items` lẫn `skus` đứng chờ. Với hai bảng nóng, đó là sập kép. `VALIDATE` thì chỉ giữ `SHARE UPDATE EXCLUSIVE` trên bảng con và `ROW SHARE` trên bảng cha — không chặn đọc hay ghi.

### Công thức 5 — Tạo index ở production

```sql
-- KHÔNG dùng BEGIN/COMMIT — CONCURRENTLY không chạy trong transaction
SET lock_timeout = '3s';
SET statement_timeout = 0;   -- ⚠️ build index trên bảng lớn mất hàng phút; 30s của template sẽ hủy nó giữa đường

-- 1. Lần chạy trước fail giữa đường? Index INVALID cùng tên vẫn nằm đó → dọn trước
SELECT format('DROP INDEX CONCURRENTLY %s', indexrelid::regclass)
FROM pg_index
WHERE indexrelid = to_regclass('orders_user_created_idx') AND NOT indisvalid
\gexec

-- 2. Tạo
CREATE INDEX CONCURRENTLY IF NOT EXISTS orders_user_created_idx
  ON orders (user_id, created_at DESC);

-- 3. Xác nhận — Phải thấy: t
SELECT indisvalid FROM pg_index
WHERE indexrelid = 'orders_user_created_idx'::regclass;
```

(`\gexec` là lệnh của `psql`: chạy từng dòng kết quả như một câu SQL. Trong runner Node, làm cùng logic: query `indisvalid`, nếu `false` thì `DROP INDEX CONCURRENTLY` rồi mới tạo.)

Đánh đổi của `CONCURRENTLY`: chậm hơn 2–3 lần, cần quét bảng hai lượt, và **có thể fail** để lại index `INVALID` — vì timeout, vì vi phạm unique, hoặc vì `lock_timeout`. Chuyện cuối hay gây bất ngờ: CIC phải **chờ mọi transaction đang mở cũ hơn nó kết thúc** (kể cả transaction trên bảng khác, hiện ra là `wait_event = virtualxid` với `pg_blocking_pids` trỏ tới transaction đó). Một transaction `REPEATABLE READ` treo ở đâu đó là đủ làm CIC chờ — và với `lock_timeout = '3s'` thì nó fail sau 3 giây, để lại index `INVALID`. Đó là kết quả đúng ("fail nhanh, chạy lại sau"), miễn là bước 1 dọn được nó.

Vì sao bước 1 bắt buộc: **`IF NOT EXISTS` chỉ nhìn tên, không nhìn `indisvalid`.** Chạy lại sau một lần fail, nó in `NOTICE: relation "orders_user_created_idx" already exists, skipping` và báo `CREATE INDEX` thành công — trong khi index vẫn `INVALID`, planner không bao giờ dùng, nhưng mọi `INSERT`/`UPDATE` vẫn phải cập nhật nó. Migration "thành công", query vẫn chậm, và không ai biết vì sao.

Tìm mọi index lỗi trong database:

```sql
SELECT indexrelid::regclass AS index_name, indrelid::regclass AS table_name
FROM pg_index WHERE NOT indisvalid;
```

Migration tạo index nên tách riêng khỏi các migration khác, và idempotent theo **cả ba bước** trên — không chỉ `IF NOT EXISTS`.

### Công thức 6 — Backfill theo lô

`UPDATE` 50 triệu hàng một lần là thảm họa: giữ lock hàng rất lâu, sinh WAL khổng lồ, làm replica trễ, và nếu fail thì rollback cũng lâu tương đương.

Chia lô:

```sql
-- Chạy lặp lại tới khi không còn hàng nào được cập nhật
WITH batch AS (
  SELECT id FROM products
  WHERE slug IS NULL
  ORDER BY id
  LIMIT 5000
  FOR UPDATE SKIP LOCKED      -- ← bỏ qua hàng đang bị lock, không chờ
)
UPDATE products p
SET slug = <biểu thức>
FROM batch b
WHERE p.id = b.id;
```

Ba điểm quan trọng:
- **Mỗi lô là một transaction riêng** — commit giữa các lô, giữ lock ngắn
- `FOR UPDATE SKIP LOCKED` để không chờ hàng đang được user sửa
- Nghỉ ngắn giữa các lô để autovacuum theo kịp (dead tuple sinh ra rất nhiều)

Với 50 triệu hàng / 5.000 mỗi lô = 10.000 lô. Viết script chạy, đừng làm tay.

### Công thức 7 — Đổi kiểu cột

Đây là thao tác đắt nhất. Cách an toàn duy nhất là mục 5 (expand–contract). Ví dụ đổi `price` từ `float8` sang `numeric(12,2)`:

```
1. ADD COLUMN price_new numeric(12,2)                    -- nhanh
2. Trigger đồng bộ price → price_new cho ghi mới          -- hoặc app dual-write
3. Backfill theo lô cho hàng cũ                           -- công thức 6
4. Deploy code đọc price_new (fallback price nếu NULL), vẫn ghi price
5. Deploy code chỉ đọc/ghi price_new
6. Chờ ít nhất một chu kỳ deploy → bỏ trigger, DROP COLUMN price   -- nhanh
```

Sáu bước, mỗi bước deploy được độc lập, không bước nào downtime. Dài — nhưng đây là cái giá của việc không có downtime, và nó rẻ hơn một sự cố.

Để ý cái **không** có ở bước 6: `RENAME price_new TO price`. Rename là nhanh, nhưng code đang chạy đọc `price_new` sẽ lỗi `column "price_new" does not exist` ngay giây đó — chính là vấn đề ở mục 5. Nếu thật sự cần tên `price`, đó là **một vòng expand–contract nữa**; thường thì chấp nhận tên mới (`price_amount` thay vì `price_new` ngay từ đầu) là lựa chọn rẻ hơn.

---

## 5. Expand–Contract: đổi schema không downtime

### Vấn đề gốc

Bạn muốn đổi tên `products.product_name` thành `products.name`. `ALTER TABLE ... RENAME COLUMN` chạy trong 1ms.

Nhưng: **code đang chạy vẫn query `product_name`**. Ngay giây bạn rename, mọi request lỗi `column "product_name" does not exist` — cho tới khi deploy code mới xong. Đó là downtime, và với rolling deploy thì còn tệ hơn: một nửa pod chạy code cũ, một nửa chạy code mới, cả hai đều lỗi một nửa thời gian.

### Nguyên tắc cốt lõi

> **Schema và code phải tương thích được ở cả hai chiều trong suốt quá trình chuyển đổi.**
>
> Nghĩa là: schema mới phải chạy được với code cũ, **và** schema cũ phải chạy được với code mới.

Điều này dẫn tới mẫu ba giai đoạn:

```
┌─── EXPAND ────────────────────────────────────────────┐
│ Thêm cái mới, GIỮ cái cũ. Cả hai cùng tồn tại.        │
│ → Code cũ vẫn chạy. Deploy được ngay, rollback được.  │
└───────────────────────────────────────────────────────┘
                        ↓
┌─── MIGRATE ───────────────────────────────────────────┐
│ Backfill dữ liệu. Deploy code dùng cái mới.           │
│ → Code mới chạy, code cũ vẫn chạy (rolling deploy OK) │
└───────────────────────────────────────────────────────┘
                        ↓
┌─── CONTRACT ──────────────────────────────────────────┐
│ Sau khi CHẮC CHẮN không còn ai dùng cái cũ: xóa nó.   │
│ → Chờ ít nhất một chu kỳ deploy. Thường là vài ngày.  │
└───────────────────────────────────────────────────────┘
```

### Ví dụ hoàn chỉnh: tách `cart_items.price` (chuẩn hóa giỏ hàng)

Nhớ quyết định ở module [Từ document sang quan hệ](../2-data-modeling/01-mongo-to-relational.md): bỏ `price`/`name`/`thumb` khỏi giỏ hàng. Làm ở production thế nào?

**Migration 1 (EXPAND)** — không xóa gì, chỉ chuẩn bị:
```sql
BEGIN;
SET lock_timeout = '3s';
ALTER TABLE cart_items ADD COLUMN sku_id uuid;
COMMIT;

CREATE INDEX CONCURRENTLY cart_items_sku_id_idx ON cart_items (sku_id);
```

**Deploy 1** — code ghi **cả** `sku_id` mới **và** các cột cũ (dual-write). Đọc thì vẫn từ cột cũ.

**Migration 2 (MIGRATE)** — backfill `sku_id` cho hàng cũ theo lô (công thức 6), rồi thêm FK bằng công thức 4.

**Deploy 2** — code đọc từ `sku_id` + JOIN sang `skus`. Vẫn ghi cột cũ (để rollback được).

**Chờ.** Vài ngày. Quan sát log, metric. Nếu có vấn đề, rollback về Deploy 1 — không mất gì.

**Deploy 3** — code ngừng ghi cột cũ.

**Migration 3 (CONTRACT)**:
```sql
BEGIN;
SET lock_timeout = '3s';
ALTER TABLE cart_items ALTER COLUMN sku_id SET NOT NULL;  -- theo công thức 2!
ALTER TABLE cart_items DROP COLUMN price, DROP COLUMN name, DROP COLUMN thumb;
COMMIT;
```

Ba migration, ba deploy, không giây downtime nào, và **rollback được ở mọi điểm**.

Nghe nhiều bước? Đúng. Nhưng đây là cách mọi hệ thống có SLA nghiêm túc làm việc. Và khi bạn làm quen, nó thành phản xạ: *"thay đổi này có tương thích hai chiều không?"*

### Bảng tra nhanh cho các loại thay đổi

| Thay đổi | Tương thích ngược? | Cần expand–contract? |
| --- | --- | --- |
| Thêm cột nullable | ✅ | Không |
| Thêm cột `NOT NULL DEFAULT` | ✅ | Không |
| Thêm bảng mới | ✅ | Không |
| Thêm index | ✅ | Không |
| Nới lỏng constraint | ✅ | Không |
| **Đổi tên** cột/bảng | ❌ | **Có** — thêm cột mới, không rename |
| **Đổi kiểu** cột | ❌ | **Có** |
| **Xóa** cột/bảng | ❌ | **Có** — deploy code ngừng dùng trước |
| **Thêm** constraint chặt hơn | ❌ | **Có** — `NOT VALID` trước |
| Thêm `NOT NULL` | ❌ | **Có** — công thức 2 |

Đọc cột giữa của bảng này là cách nhanh nhất để biết migration của bạn có nguy hiểm hay không.

---

## 6. Trigger: updated_at và những thứ constraint không làm được

### Trigger đầu tiên ai cũng viết

Mongoose `timestamps: true` tự cập nhật `updatedAt`. Postgres cần trigger:

```sql
CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS trigger AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
```

Gắn vào từng bảng:

```sql
CREATE TRIGGER users_set_updated_at
  BEFORE UPDATE ON users
  FOR EACH ROW
  EXECUTE FUNCTION set_updated_at();
```

Phải gắn cho **mỗi** bảng — Postgres không có trigger toàn cục. Với 20 bảng, viết một `DO` block lặp qua danh sách bảng, đừng copy 20 lần.

Một tinh chỉnh đáng làm: thêm `WHEN (OLD.* IS DISTINCT FROM NEW.*)` để không đổi `updated_at` khi `UPDATE` không thực sự thay đổi gì:

```sql
CREATE TRIGGER users_set_updated_at
  BEFORE UPDATE ON users
  FOR EACH ROW
  WHEN (OLD.* IS DISTINCT FROM NEW.*)
  EXECUTE FUNCTION set_updated_at();
```

### Khi nào cần trigger (và khi nào không)

Trigger là công cụ mạnh và **dễ bị lạm dụng**. Nó chạy vô hình — người đọc code application không thấy nó, và debug "sao dữ liệu tự đổi?" rất mất thời gian.

**Dùng trigger khi:**

| Ca | Vì sao constraint không làm được |
| --- | --- |
| `updated_at` | Cần giá trị `now()`, không immutable |
| Bất biến qua nhiều hàng (`SUM(order_items.line_total) = orders.subtotal`) | `CHECK` chỉ thấy một hàng |
| Cập nhật cột cache (`products.sku_count`, `inventories.stock_reserved`) | Cần đọc/ghi bảng khác |
| Audit log tự động | Cần `INSERT` vào bảng khác |
| Chặn `UPDATE` trên bản ghi bất biến (đơn đã chốt) | `CHECK` không thấy được `OLD` |
| Ràng buộc chéo bảng (SKU không được gắn option của product khác) | FK không diễn đạt được |

**Đừng dùng trigger cho:**

- Logic nghiệp vụ thật (gọi API, gửi email, tính giá) → thuộc tầng application
- Thứ mà `CHECK`/`FK`/`generated column` làm được → dùng cái đơn giản hơn
- Thứ chỉ để tiện cho code lười → sẽ thành bất ngờ cho người sau

> **Nguyên tắc:** trigger để bảo vệ **bất biến dữ liệu**, không để thực hiện **quy trình nghiệp vụ**. Bất biến là "tổng phải khớp"; quy trình là "gửi email khi đơn xong".

> ⚠️ **Trigger kiểm tra bất biến qua nhiều hàng có race ở `READ COMMITTED`.** Trigger "mỗi đơn tối đa N dòng" (hay "tổng phải khớp") đếm bằng `SELECT` — và hai transaction chèn đồng thời **không thấy hàng chưa commit của nhau**. Cả hai đếm được N−1, cả hai qua, kết quả N+1 dòng. Trigger không tự tuần tự hóa gì cả.
>
> Cách chữa: khóa hàng "cha" của bất biến **trước** khi đếm, để các transaction cùng đơn xếp hàng:
>
> ```sql
> PERFORM 1 FROM orders WHERE id = NEW.order_id FOR UPDATE;   -- tuần tự hóa theo đơn
> -- rồi mới SELECT count(*) / sum(...) và RAISE nếu vi phạm
> ```
>
> Transaction thứ hai chờ lock, rồi câu `SELECT` tiếp theo của nó thấy hàng đã commit của transaction thứ nhất và fail đúng. (Hoặc chạy các transaction đó ở `SERIALIZABLE` — xem module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md).)

### Ví dụ: chặn sửa đơn đã chốt

```sql
CREATE OR REPLACE FUNCTION prevent_finalized_order_update()
RETURNS trigger AS $$
BEGIN
  IF OLD.status IN ('delivered', 'cancelled') THEN
    RAISE EXCEPTION
      'Order % is finalized (status=%) and cannot be modified',
      OLD.id, OLD.status
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
```

Để ý `USING ERRCODE` — nó cho application phân biệt được lỗi này với lỗi khác qua `error.code`. Chi tiết nhỏ nhưng làm error handling ở tầng Node.js sạch hơn nhiều.

---

## 7. Tổ chức migration trong dự án này

### Runner hiện tại

Dự án đã có runner kiểu Laravel: [`src/migrations/migrate.ts`](../../../src/migrations/migrate.ts). Nó khá tốt — theo dõi trong collection `migrations`, có `batch` để rollback theo lô, chạy theo thứ tự tên file, có `up()`/`down()`.

Nhưng nó gắn với Mongo (`mongoose.connect`, `MigrationModel`). Với Postgres bạn có hai hướng.

### Hướng A — dùng công cụ có sẵn

| Công cụ | Phù hợp khi |
| --- | --- |
| **node-pg-migrate** | Bạn dùng `pg` thuần. SQL-first, hỗ trợ transaction, có `down`. Gần nhất với runner hiện tại |
| **Prisma Migrate** | Bạn chọn Prisma. Sinh migration từ schema — tiện nhưng ít kiểm soát SQL |
| **Drizzle Kit** | Bạn chọn Drizzle. Sinh SQL từ TypeScript schema, bạn sửa được SQL sinh ra |
| **Flyway / Sqitch** | SQL thuần, ngôn ngữ-độc lập. Tốt nếu có team không dùng Node |

### Hướng B — port runner hiện tại sang Postgres

Đây là **bài tập tốt** và tôi khuyên bạn làm, vì nó buộc bạn hiểu cơ chế:

Những gì cần đổi:
- `MigrationModel` → bảng `schema_migrations (name text PK, batch int, applied_at timestamptz)`
- `mongoose.connect` → `pg.Pool`
- Mỗi migration chạy **trong một transaction** (đây là điểm lợi lớn so với bản Mongo)
- Cần cờ cho migration **không** transaction được (`CREATE INDEX CONCURRENTLY`)
- **Advisory lock** để hai instance không chạy migration cùng lúc:
  ```sql
  SELECT pg_advisory_lock(hashtext('schema_migrations'));
  ```
  Đây là điều bản Mongo hiện tại **không có** — nếu bạn deploy 3 pod cùng lúc, cả 3 cùng chạy migration. Postgres cho bạn advisory lock để giải quyết gọn.

### Template migration nên có

```typescript
// src/migrations/pg/007_create_inventories.ts
export const transactional = true   // false cho CREATE INDEX CONCURRENTLY

export async function up(client: PoolClient): Promise<void> {
  await client.query(`SET lock_timeout = '3s'`)
  await client.query(`SET statement_timeout = '30s'`)   // migration CONCURRENTLY: '0' (công thức 5)

  await client.query(`
    CREATE TABLE inventories ( ... );
  `)
}

export async function down(client: PoolClient): Promise<void> {
  await client.query(`DROP TABLE IF EXISTS inventories`)
}
```

### Bảy quy tắc migration

1. **Một migration = một thay đổi logic.** Đừng gộp 5 thứ không liên quan — rollback sẽ khó
2. **Luôn viết `down()`.** Kể cả khi bạn "chắc chắn không cần rollback"
3. **Không bao giờ sửa migration đã chạy ở production.** Viết migration mới. File đã chạy là lịch sử, sửa nó làm lệch giữa các môi trường
4. **Migration phải idempotent nếu có thể** (`IF NOT EXISTS`, `IF EXISTS`) — vì nó có thể fail giữa đường. Với `CREATE INDEX CONCURRENTLY`, `IF NOT EXISTS` là **chưa đủ** — phải dọn index `INVALID` trước (công thức 5)
5. **Tách migration schema và migration dữ liệu** thành file riêng. Schema nhanh, dữ liệu chậm; trộn lẫn làm rollback rối
6. **Test `down()` thật sự.** `up` → `down` → `up` phải cho kết quả giống chạy `up` một lần
7. **Luôn có `lock_timeout`.** Nhắc lại vì nó quan trọng nhất

Quy tắc 3 là quy tắc bị vi phạm nhiều nhất, và hậu quả rất khó chữa: dev có schema khác staging khác production, và không ai biết vì sao.

---

## 8. Migrate dữ liệu thật từ MongoDB

Đây là dự án riêng, không phải một migration. Tôi cho bạn khung.

### Bước 1 — Bảng mapping ObjectId → uuid

Đây là thứ **phải làm đầu tiên**, và nếu bỏ qua bạn sẽ phải làm lại từ đầu:

```sql
CREATE TABLE _migration_id_map (
  collection  text NOT NULL,
  mongo_id    text NOT NULL,
  pg_id       uuid NOT NULL,
  PRIMARY KEY (collection, mongo_id)
);
CREATE UNIQUE INDEX ON _migration_id_map (collection, pg_id);
```

Vì sao cần: `Skus.sku_product_id` là ObjectId trỏ tới `Products._id`. Để dựng lại quan hệ ở Postgres, bạn cần biết product ObjectId `X` đã thành uuid nào.

**Mẹo tiết kiệm rất nhiều công:** sinh uuid **tất định** từ ObjectId bằng UUID v5:

```
uuid = uuidv5(mongoId, NAMESPACE_PER_COLLECTION)
```

Cùng ObjectId luôn cho cùng uuid → migration **chạy lại được nhiều lần** mà không đụng dữ liệu, và bạn có thể migrate từng collection độc lập, theo thứ tự bất kỳ, không cần tra bảng map. Đây là mẹo đáng dùng — nó biến một migration một-lần-phải-đúng thành một migration idempotent.

### Bước 2 — Migrate theo thứ tự phụ thuộc

Đúng thứ tự tầng ở [Workshop thiết kế schema mục 7](../2-data-modeling/05-schema-design-workshop.md#7-thứ-tự-tạo-bảng-và-vì-sao-nó-quan-trọng). FK sẽ chặn nếu bạn làm sai thứ tự — đó là tính năng, không phải trở ngại.

Với bulk load, kỹ thuật tăng tốc là **bỏ FK trong lúc load, rồi gắn lại có kiểm tra**:
```sql
ALTER TABLE order_items DROP CONSTRAINT order_items_sku_id_fkey;
COPY order_items FROM STDIN;                    -- COPY nhanh hơn INSERT ~10x, không check FK từng hàng

-- Tìm orphan TRƯỚC khi gắn lại FK — để quyết định xử lý, không phải để bị bất ngờ
SELECT oi.sku_id, count(*) AS orphan_rows
FROM order_items oi
LEFT JOIN skus s ON s.id = oi.sku_id
WHERE oi.sku_id IS NOT NULL AND s.id IS NULL
GROUP BY oi.sku_id;
-- ... xử lý orphan (xóa, hoặc trỏ sang placeholder) ...

ALTER TABLE order_items ADD CONSTRAINT order_items_sku_id_fkey
  FOREIGN KEY (sku_id) REFERENCES skus(id) NOT VALID;
ALTER TABLE order_items VALIDATE CONSTRAINT order_items_sku_id_fkey;   -- quét thật, fail nếu còn orphan
```

Bạn sẽ thấy trên mạng mẹo `ALTER TABLE ... DISABLE TRIGGER ALL` → `COPY` → `ENABLE TRIGGER ALL`. **Đừng dùng** cho FK, vì hai lý do đã kiểm chứng:

- Tắt trigger nội bộ của FK cần **superuser**. User thường (kể cả chủ bảng) nhận `permission denied: "RI_ConstraintTrigger_..." is a system trigger` — và trên RDS/Cloud SQL bạn không có superuser
- Kể cả khi chạy được: bật lại trigger **không** kiểm tra hàng đã chèn, và `VALIDATE CONSTRAINT` trên một FK vốn đã valid là **no-op** — orphan nằm lại đó, `convalidated` vẫn là `true`. Database nói dối bạn

### Bước 3 — Dữ liệu sẽ không sạch, hãy chuẩn bị tinh thần

Đây là phần không ai nói trước với bạn: **migration sẽ phát hiện dữ liệu hỏng đã tồn tại từ lâu**. Danh sách những gì bạn gần như chắc chắn sẽ gặp trong dự án này:

| Vấn đề | Vì sao chắc chắn có | Cách xử lý |
| --- | --- | --- |
| Shop không có `shop_name` | [Mongoose không `required`](../../../src/features/shop/models/index.ts#L19-L23) | Điền `'Shop chưa đặt tên'` hoặc bỏ qua và báo cáo |
| SKU trỏ tới product không tồn tại | Không có FK ⇒ orphan | Bỏ hoặc tạo product placeholder — **phải quyết định trước** |
| Cart trỏ tới `Shop` thay vì `User` | [Comment trong code thừa nhận](../../../src/features/cart/model/index.ts#L48) | Kiểm tra id thuộc collection nào |
| Email trùng nhau khác hoa/thường | `unique` không chặn được | Gộp account hoặc giữ cái tạo trước |
| Nhiều SKU cùng `is_default` cho một product | Chỉ có comment, không có constraint | Giữ cái đầu, bỏ cờ ở phần còn lại |
| Discount có `end_date` < `start_date` | Không có CHECK | Sửa hoặc đánh dấu `is_active = false` |
| `product_attributes` shape không nhất quán | `Mixed` | Chuẩn hóa theo category schema |
| `order_products` có shape khác nhau giữa các đơn cũ và mới | `Array` không kiểu | Đây sẽ là phần khó nhất — viết parser khoan dung |

**Chiến lược:** viết một script **audit trước khi migrate**. Nó chỉ đọc Mongo và báo cáo: bao nhiêu orphan, bao nhiêu email trùng, bao nhiêu shop không tên. Đọc báo cáo, quyết định cách xử lý từng loại, rồi mới viết migration.

Đừng phát hiện những chuyện này lúc migration đang chạy ở 60% và đã 2 giờ sáng.

### Bước 4 — Chiến lược cutover

| Chiến lược | Downtime | Độ phức tạp | Khi nào chọn |
| --- | --- | --- | --- |
| **Big bang** — tắt app, migrate, bật lại | Vài giờ | Thấp | Dữ liệu nhỏ, chấp nhận được downtime đêm |
| **Dual-write** — ghi cả hai DB một thời gian, đọc từ Mongo, rồi chuyển đọc sang PG | ~0 | Cao | Không được downtime |
| **Theo module** — migrate từng feature một (RBAC trước, rồi catalog, rồi order) | Thấp | Trung bình | ⭐ Khuyến nghị cho dự án này |

**Vì sao khuyến nghị "theo module":** kiến trúc `src/features/<domain>/` của dự án đã tách khá tốt theo domain, và mỗi feature có repository riêng. Bạn migrate `rbac` sang Postgres trước (ít dữ liệu, ít phụ thuộc, rủi ro thấp), học được cách làm, rồi mới đụng tới `order` (nhiều dữ liệu, quan hệ phức tạp, rủi ro cao).

Thứ tự đề nghị: `rbac` + `apiKey` → `user` + `shop` → `product` + `sku` + `inventory` → `discount` → `cart` → `order` → `comments`.

Điểm khó của cách này: giai đoạn giữa, dữ liệu nằm ở hai DB và bạn **không JOIN được** giữa chúng. Nghĩa là một số query phải ghép ở tầng application tạm thời. Đó là cái giá, và nó chấp nhận được nếu giai đoạn giữa không kéo dài quá lâu.

---

## 9. Trade-offs

| Bạn nhận được | Bạn phải trả |
| --- | --- |
| Transactional DDL: không có migration nửa vời | Phải nhớ các ngoại lệ không transaction được (`CONCURRENTLY`, `VACUUM`...) |
| `NOT VALID` + `VALIDATE`: chặn dữ liệu sai mới ngay, dọn dữ liệu cũ dần | Hai bước thay vì một; phải nhớ validate, nếu quên thì constraint không bảo vệ hàng cũ |
| `CONCURRENTLY`: tạo index không chặn ghi | Chậm hơn 2–3×, có thể fail để lại index INVALID, không transaction được |
| Expand–contract: không downtime, rollback được mọi lúc | 3 migration + 3 deploy cho một thay đổi; giai đoạn giữa có hai đường code |
| Trigger: bảo vệ bất biến mà constraint không diễn đạt được | Logic vô hình với người đọc code; khó debug; chi phí ghi |
| `lock_timeout`: bảo vệ hệ thống khỏi migration của chính mình | Migration có thể fail và phải chạy lại |

**Trade-off cốt lõi:** bạn đổi **thời gian và số bước** để lấy **an toàn và khả năng rollback**. Với môi trường dev, đừng cầu kỳ — cứ `ALTER TABLE` thẳng. Với production có người dùng thật, mọi bước ở trên là cần thiết.

Biết mình đang ở môi trường nào, và **đừng dùng quy trình production cho việc học** — nó làm bạn chậm không cần thiết.

---

## 10. Bài tập

### Bài 1 — Port runner sang Postgres

Viết `src/migrations/pg/migrate.ts` dựa trên [runner hiện tại](../../../src/migrations/migrate.ts). Yêu cầu:

- [ ] Bảng `schema_migrations (name, batch, applied_at)`
- [ ] Mỗi migration trong một transaction, trừ khi file export `transactional = false`
- [ ] `pg_advisory_lock` để hai instance không chạy song song
- [ ] `SET lock_timeout` và `statement_timeout` trước mỗi migration (migration `transactional = false` tạo index: `statement_timeout = 0`)
- [ ] `up()` / `down()` nhận `PoolClient` (để dùng chung transaction)
- [ ] Rollback theo batch, và rollback theo tên cụ thể (runner hiện tại đã có tính năng này — giữ nó)
- [ ] In thời gian chạy mỗi migration

Câu hỏi phải trả lời: **advisory lock nên lấy ở đâu — trước khi đọc danh sách pending, hay sau?** Nghĩ về trường hợp hai pod khởi động cùng lúc.

<details><summary>Đáp án</summary>

Giữ một `PoolClient` dành riêng cho cả lượt chạy. Lấy advisory lock **trước khi đọc migrations đã áp dụng hoặc tính pending**. Nếu hai pod cùng khởi động, pod thứ hai khi lấy được khóa sẽ đọc danh sách đã cập nhật. Với migration transactional, chạy DDL và ghi history trong cùng transaction, dùng `SET LOCAL` cho timeout. Với DDL ngoài transaction, dùng timeout cấp phiên và khôi phục khi xong. Bước đó cần kiểm tra trạng thái để chạy lại an toàn nếu DDL đã thành công nhưng ghi history thất bại. Rollback chạy theo thứ tự ngược, và kiểm tra phụ thuộc trước khi rollback theo tên.

</details>

### Bài 2 — Chuyển schema module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md) thành migration

Chuyển các file `.sql` bài tập module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md) thành migration chạy được qua runner mới. Với **mỗi** file, tự trả lời:

- Có `CREATE INDEX` nào cần `CONCURRENTLY`? (gợi ý: ở migration khởi tạo bảng mới thì **không** cần — bảng trống, không ai đang query nó. Hiểu **vì sao** quan trọng hơn là nhớ quy tắc)
- `down()` xóa được sạch không? Thứ tự `DROP` đúng chưa?
- Chạy `up → down → up` có ra kết quả giống `up` một lần?

<details><summary>Đáp án</summary>

`CREATE INDEX` thường trong transaction cho bảng mới hoặc trống. Chỉ cân nhắc `CONCURRENTLY` cho index trên bảng đang phục vụ ghi, và chạy ngoài transaction. Bản down xóa bảng con trước bảng cha. Kiểm tra `up → down → up` trên một DB lab, so schema cuối với schema của một lượt up, gồm FK, loại cột, default và index.

</details>

### Bài 3 — Trigger `updated_at` cho mọi bảng

Viết migration tạo function `set_updated_at()` và gắn trigger cho **mọi** bảng có cột `updated_at`.

Yêu cầu: **đừng viết tay 20 lần.** Dùng `DO` block lặp qua `information_schema.columns`:

```sql
DO $$
DECLARE t text;
BEGIN
  FOR t IN
    SELECT c.table_name
    FROM information_schema.columns c
    JOIN information_schema.tables tb
      ON tb.table_schema = c.table_schema AND tb.table_name = c.table_name
    WHERE c.table_schema = 'public'
      AND c.column_name = 'updated_at'
      AND tb.table_type = 'BASE TABLE'      -- bỏ qua view
  LOOP
    EXECUTE format(
      'CREATE OR REPLACE TRIGGER %I BEFORE UPDATE ON %I FOR EACH ROW
       WHEN (OLD.* IS DISTINCT FROM NEW.*)
       EXECUTE FUNCTION set_updated_at()',
      t || '_set_updated_at', t
    );
  END LOOP;
END $$;
```

Đọc kỹ đoạn này — `format()` với `%I` (identifier) là cách viết SQL động **an toàn**, chống SQL injection. Bạn sẽ dùng lại mẫu này.

Hai chi tiết làm nó chạy lại được: `information_schema.columns` liệt kê cả cột của **view** (gắn trigger row-level `BEFORE UPDATE` vào view sẽ lỗi `"v_users" is a view`), nên phải lọc `table_type = 'BASE TABLE'`; và `CREATE OR REPLACE TRIGGER` (PG14+) làm block **idempotent** — chạy lần hai không lỗi `already exists`.

Sau đó **kiểm chứng**: `UPDATE` một hàng, xem `updated_at` có đổi. Rồi `UPDATE` với giá trị y hệt cũ, xem nó có **không** đổi (nhờ `WHEN`).

<details><summary>Đáp án</summary>

Function và DO block trong đề phải dùng cùng schema. Dùng `clock_timestamp()` để thấy thời gian thực ngay cả khi hai UPDATE cùng transaction.

```sql
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := clock_timestamp();
    RETURN NEW;
END;
$$;
```

Trong mẫu `format()`, dùng `ON public.%I` và `EXECUTE FUNCTION public.set_updated_at()` để gắn đúng bảng và đúng function. Cập nhật một cột khác `updated_at` sang giá trị mới, rồi chạy câu self-assignment. Với `WHEN (OLD.* IS DISTINCT FROM NEW.*)`, timestamp thay đổi ở lần đầu và giữ nguyên ở lần sau. Bản down bỏ trigger trước khi bỏ function.

</details>

### Bài 4 — Diễn tập lock (⭐ bài học đắt nhất doc này)

Mở **hai** cửa sổ `psql`. Dựng lại chính xác kịch bản ở mục 2:

```sql
-- Session 1: mô phỏng query dài
BEGIN;
SELECT * FROM products;      -- giữ transaction MỞ, đừng commit
-- (để đó)

-- Session 2: thử ALTER
ALTER TABLE products ADD COLUMN test_col text;
-- → nó TREO. Đây là điều bạn cần thấy bằng mắt.

-- Session 3 (mở thêm cửa sổ nữa): thử SELECT bình thường
SELECT count(*) FROM products;
-- → nó CŨNG TREO! 💥
--   Đây là bài học: ALTER đang chờ đã chặn cả SELECT vô can.
```

Rồi dọn dẹp: `ROLLBACK` ở session 1, xem session 2 và 3 chạy tiếp.

Làm lại lần hai với `SET lock_timeout = '2s';` ở session 2. Quan sát thời gian chờ của cả session 2 và session 3.

Trong lúc mọi thứ đang treo, chạy câu `pg_stat_activity` ở mục 2 và **đọc output**. Nhìn thấy `wait_event_type = 'Lock'` là lúc bạn thật sự hiểu chuyện gì đang xảy ra.

> Bài tập này mất 10 phút và dạy bạn thứ mà nhiều người chỉ học được sau một sự cố production. Đừng bỏ qua.

<details><summary>Đáp án</summary>

SELECT đang trong transaction giữ Access Share. ALTER xin Access Exclusive và xếp hàng. SELECT đến sau có thể phải chờ ALTER đang đợi. `pg_blocking_pids(pid)` cho thấy chuỗi chặn này. Đặt `SET lock_timeout = '2s';` trước ALTER giới hạn thời gian ALTER chờ khóa. SELECT thứ ba vẫn có thể chờ trong khoảng ngắn đó, rồi được giải phóng khi ALTER timeout. Cleanup trên DB lab sau khi mọi phiên đóng transaction. [Tài liệu PostgreSQL 18 về khóa](https://www.postgresql.org/docs/18/explicit-locking.html)

</details>

### Bài 5 — Expand–contract thực hành

Giả sử bảng `products` của bạn đang có `price numeric(12,2)` (sai — giá phải ở SKU). Viết **đủ bộ** migration + kế hoạch deploy để chuyển giá từ `products` sang `skus`, không downtime.

Yêu cầu nộp:
- Bao nhiêu migration? Bao nhiêu lần deploy? Thứ tự?
- Ở mỗi bước, code cũ còn chạy được không?
- Nếu deploy 2 lỗi, rollback thế nào?
- Sản phẩm không có SKU thì giá đi đâu? (gợi ý: mọi product phải có ít nhất 1 SKU — đó có phải constraint bạn cần thêm không?)

<details><summary>Đáp án</summary>

Một phương án dùng hai migration và hai lần deploy. Migration mở rộng thêm cột giá nullable ở SKU nếu cột chưa có. Deploy 1 giữ cơ chế đọc cũ và bảo đảm mọi writer ghi dữ liệu cần cho cả hai phiên bản, rồi backfill SKU theo quy tắc được chốt và đối soát. Chặn hoặc xử lý dữ liệu sản phẩm thiếu SKU trước khi bật cơ chế đọc mới. Deploy 2 đọc giá SKU nhưng duy trì khả năng quay lui cho tới khi hết cửa sổ rollback. Nếu deploy 2 lỗi, quay về deploy 1 và giữ các cột. Chỉ migration thu hẹp mới bỏ `products.price`, sau khi phiên bản cũ và khả năng quay lui đã hết.

</details>

### Bài 6 — Script audit dữ liệu Mongo

Viết `src/migrations/pg/audit.ts` — chỉ **đọc** Mongo, không ghi gì, in báo cáo:

```
=== AUDIT REPORT ===
Users:      12.043 documents
  ⚠️  3 email trùng nhau (khác hoa/thường)
  ⚠️  17 usr_name rỗng
Shops:      842
  ⚠️  5 shop không có shop_name
  ⚠️  2 shop_owner trỏ tới user không tồn tại
Skus:       31.201
  ⚠️  8 sku_product_id trỏ tới product không tồn tại
  ⚠️  4 product có nhiều hơn 1 sku_default
Discounts:  156
  ⚠️  2 discount có end_date < start_date
  ⚠️  1 discount_value = 150 với type = 'percentage'
...
```

Đây là bài tập **thực tế nhất** trong doc này. Mọi migration Mongo→SQL thật đều bắt đầu bằng một script như thế này, và chất lượng của nó quyết định migration của bạn suôn sẻ hay đau khổ.

<details><summary>Đáp án</summary>

Dùng tài khoản chỉ đọc và xuất số liệu theo toàn bộ collection, kèm một danh sách ID mẫu để sửa dữ liệu. Nhóm user theo email đã trim và chuẩn hóa hoa/thường, giữ riêng email thiếu. Audit tham chiếu bằng phép nối hoặc tập ID cha, audit default SKU bằng số hàng true theo product. So hai ngày giảm giá. Với loại percentage, chuyển giá trị nguồn sang số theo quy tắc rõ ràng rồi kiểm tra miền. Báo riêng lỗi chuyển kiểu và lỗi dữ liệu. Dùng số liệu thực chạy thay cho số minh họa trong đề.

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được vì sao một `ALTER TABLE` mất 3ms có thể làm sập hệ thống 5 phút
- [ ] Đã **tận mắt thấy** hiện tượng đó ở bài 4
- [ ] Viết được công thức thêm `NOT NULL` an toàn, không cần xem lại doc
- [ ] Nói được `NOT VALID` làm gì và vì sao nó hữu ích
- [ ] Nói được các lệnh không chạy được trong transaction, và vì sao `IF NOT EXISTS` chưa đủ cho `CREATE INDEX CONCURRENTLY`
- [ ] Giải thích được nguyên tắc "tương thích hai chiều" của expand–contract
- [ ] Biết khi nào dùng trigger và khi nào không (bất biến vs quy trình)
- [ ] Nêu được 4 loại dữ liệu hỏng bạn sẽ gặp khi migrate từ Mongo hiện tại

---

**Tiếp theo:** [Vận hành và tuning](./02-ops-and-tuning.md): giữ cho **cả database** nhanh, không chỉ một query.

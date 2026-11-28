# 01 — Index và EXPLAIN: làm query nhanh, và biết vì sao nó nhanh

> Có hai loại kỹ sư: người **thêm index cho tới khi query nhanh**, và người **đọc EXPLAIN rồi thêm đúng một index**.
>
> Người thứ nhất kết thúc với 15 index trên một bảng, ghi chậm gấp ba, và không ai dám xóa index nào vì không biết cái nào đang được dùng. Người thứ hai giải quyết vấn đề trong 10 phút.
>
> Module này dạy bạn thành loại thứ hai. Phần `EXPLAIN` là phần bạn phải làm thật, không chỉ đọc.

**Điều kiện:** [Planner và statistics](../3-engine-internals/02-planner-and-statistics.md) · [DB thực hành](../labs/01-setup.md)

> **Hai loại ví dụ trong module này.** Các khối có **⏸️ THỰC HÀNH** và mọi bài tập chạy được trên DB thực hành, trên **bảng bản sao** (`ord_lab`, `cust_lab`, `prod_lab`…) để không làm lệch đáp số các module khác. Các ví dụ thiết kế index cho query thật của dự án (mục 3, mục 8) dùng **schema production** ([Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md)): có những bảng/cột như `users`, `discounts`, `products.updated_at` mà DB thực hành không có. Đọc chúng để học cách suy luận, không phải để chạy.

---

## Mục lục

1. [Mental model: index là mục lục, không phải phép màu](#1-mental-model-index-là-mục-lục-không-phải-phép-màu)
2. [B-tree và luật leftmost prefix](#2-b-tree-và-luật-leftmost-prefix)
3. [Thứ tự cột trong composite index](#3-thứ-tự-cột-trong-composite-index)
4. [Các loại index và khi nào dùng](#4-các-loại-index-và-khi-nào-dùng)
5. [Partial, expression, covering index](#5-partial-expression-covering-index)
6. [Đọc EXPLAIN — hướng dẫn thực chiến](#6-đọc-explain--hướng-dẫn-thực-chiến)
7. [Chín lý do index không được dùng](#7-chín-lý-do-index-không-được-dùng)
8. [Index cho các query thật của dự án](#8-index-cho-các-query-thật-của-dự-án)
9. [Chi phí của index và cách tìm index vô dụng](#9-chi-phí-của-index-và-cách-tìm-index-vô-dụng)
10. [Trade-offs](#10-trade-offs)
11. [Bài tập](#11-bài-tập)

---

## 1. Mental model: index là mục lục, không phải phép màu

Một cuốn sách 800 trang. Bạn cần tìm mọi trang nói về "MVCC".

**Không có index:** đọc từ trang 1 tới trang 800. Đây là **Sequential Scan**.

**Có index (mục lục cuối sách):** tra "MVCC" → thấy "trang 342, 519, 640" → nhảy tới ba trang đó. Đây là **Index Scan**.

Analogy này dẫn ra bốn kết luận quan trọng, và cả bốn đều thường bị hiểu sai:

**1. Index chỉ giúp khi bạn tìm ít.** Nếu "MVCC" xuất hiện ở 700/800 trang, tra mục lục rồi nhảy 700 lần **chậm hơn** đọc thẳng từ đầu. Postgres biết điều này và sẽ **cố tình bỏ qua index** khi query trả về nhiều hàng. Không phải nó "không dùng index của bạn" — nó đang chọn đúng.

**2. Index chiếm chỗ và cần được cập nhật.** Thêm một chương vào sách → phải cập nhật mục lục. Mỗi `INSERT`/`UPDATE`/`DELETE` phải cập nhật **mọi** index của bảng. Index không miễn phí; nó là thuế đánh vào việc ghi.

**3. Thứ tự trong mục lục quyết định bạn tra được gì.** Mục lục sắp theo (chủ đề, tác giả) tra được "mọi trang về MVCC" và "mọi trang về MVCC của tác giả X" — nhưng **không** tra được "mọi trang của tác giả X". Đây là luật leftmost prefix, mục 2.

**4. Index sắp xếp sẵn.** Mục lục theo alphabet nên bạn không phải sắp lại. Tương tự, index cho `ORDER BY` **miễn phí** nếu thứ tự khớp — đây là điểm nhiều người bỏ sót và nó thường là chỗ tối ưu lớn nhất.

---

## 2. B-tree và luật leftmost prefix

99% index bạn tạo sẽ là B-tree (mặc định). Hiểu nó ở mức này là đủ:

```
                    [ M ]
                   /     \
            [ F   J ]     [ R   V ]
           /   |   \      /   |   \
      leaf  leaf  leaf  leaf leaf leaf
       ↓
   giá trị đã SẮP XẾP + con trỏ tới hàng thật (ctid)
```

Ba tính chất quan trọng:

- **Cân bằng**: mọi lá cách gốc cùng số bước → tìm kiếm luôn `O(log n)`. Với 100 triệu hàng, khoảng 4–5 bước
- **Lá được sắp xếp và liên kết đôi** → quét khoảng (`BETWEEN`, `>`, `<`) rất nhanh, và **đọc theo thứ tự** cũng nhanh
- **Cấu trúc phụ thuộc thứ tự cột** → đây là gốc của luật leftmost prefix

### Luật leftmost prefix

Với index `(a, b, c)`, dữ liệu được sắp theo `a`, rồi trong mỗi `a` sắp theo `b`, rồi trong mỗi `b` sắp theo `c` — giống danh bạ sắp theo (họ, tên, số nhà).

| Query | Dùng được index? | Vì sao |
| --- | --- | --- |
| `WHERE a = 1` | ✅ Toàn phần | Đúng cột đầu |
| `WHERE a = 1 AND b = 2` | ✅ Toàn phần | Prefix liên tục |
| `WHERE a = 1 AND b = 2 AND c = 3` | ✅ Toàn phần | Cả ba |
| `WHERE a = 1 AND c = 3` | ⚠️ Một phần | Dùng `a` để thu hẹp, rồi **filter** `c` trên kết quả. Không dùng được `c` để tìm |
| `WHERE b = 2` | ⚠️ Tùy | Không có `a` → không "nhảy thẳng" được. PG18 có **skip scan**: nếu `a` có **ít** giá trị khác nhau, nó tra lần lượt từng giá trị `a`. Nếu `a` có nhiều giá trị, chỉ còn cách đọc **cả** index hoặc bỏ index (thực hành 2.1–2.2) |
| `WHERE b = 2 AND c = 3` | ⚠️ Tùy | Cùng lý do |
| `WHERE a > 1 AND b = 2` | ⚠️ Một phần | `a` là **khoảng**, nên `b` chỉ dùng để filter, không để tìm |

Dòng cuối là dòng tinh tế nhất và dẫn tới quy tắc thứ tự cột ở mục 3: **cột dùng với `=` phải đứng trước cột dùng với khoảng**.

Analogy danh bạ làm rõ tại sao: danh bạ sắp theo (họ, tên). Tìm "mọi người họ Nguyễn tên Anh" → dễ, mở tới Nguyễn rồi tìm Anh. Tìm "mọi người **tên** Anh" bất kể họ → phải đọc hết danh bạ, vì các "Anh" rải khắp mọi họ.

…**trừ khi** danh bạ chỉ có 5 họ. Khi đó bạn mở tới "Nguyễn" tìm Anh, rồi mở tới "Trần" tìm Anh, … năm lần tra là xong. Đó chính là **skip scan**, có từ PostgreSQL 18.

### Chuẩn bị bảng thí nghiệm

Mọi thực hành trong mục 2–7 dùng bản sao của `orders` (giống [Planner mục 6](../3-engine-internals/02-planner-and-statistics.md#6-ba-cách-quét-bảng-và-ngưỡng-chuyển-giữa-chúng), nhưng chưa có index nào ngoài khóa chính):

```sql
DROP TABLE IF EXISTS ord_lab;
CREATE TABLE ord_lab AS SELECT * FROM orders ORDER BY id;
ALTER TABLE ord_lab ADD PRIMARY KEY (id);
VACUUM ANALYZE ord_lab;
```

**⏸️ THỰC HÀNH 2.1** — index `(status, shop_id)`, nhưng query chỉ lọc `shop_id`:

```sql
CREATE INDEX ord_lab_status_shop ON ord_lab (status, shop_id);
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM ord_lab WHERE shop_id = 42;
```

→ **Phải thấy:** `Index Only Scan using ord_lab_status_shop`, `Index Cond: (shop_id = 42)`, dòng **`Index Searches: 11`**, và Buffers khoảng **36** page. · **Ý nghĩa:** `status` chỉ có 5 giá trị, nên PostgreSQL 18 tra index **11 lần** (khoảng hai lần cho mỗi giá trị `status`: một lần tìm `shop_id = 42` trong nhóm đó, một lần nhảy sang nhóm kế), như thể bạn đã viết `status IN (5 giá trị) AND shop_id = 42`. Dòng `Index Searches` (mới ở PG18) là cách bạn biết skip scan có xảy ra hay không.

**⏸️ THỰC HÀNH 2.2** — đổi sang index có cột đầu **nhiều** giá trị:

```sql
DROP INDEX ord_lab_status_shop;
CREATE INDEX ord_lab_cust_shop ON ord_lab (customer_id, shop_id);
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM ord_lab WHERE shop_id = 42;
DROP INDEX ord_lab_cust_shop;
```

→ **Phải thấy:** vẫn `Index Only Scan`, vẫn `Index Cond: (shop_id = 42)`, nhưng **`Index Searches: 1`** và Buffers khoảng **470** page: gấp ~13 lần. · **Ý nghĩa:** `customer_id` có 50.000 giá trị; nhảy 50.000 lần còn đắt hơn đọc tuần tự **toàn bộ** index từ đầu tới cuối, và đó là việc nó vừa làm. Planner vẫn chọn index chỉ vì index (~470 page) nhỏ hơn bảng (~3.600 page). "Có dùng index" không có nghĩa là "tra index". Đừng chỉ đọc tên node: đọc `Index Searches` và `Buffers`.

> **Luật leftmost prefix vẫn là luật để thiết kế.** Skip scan là lưới đỡ khi cột đầu có ít giá trị, không phải lý do để xếp cột tùy ý.

---

## 3. Thứ tự cột trong composite index

Đây là kỹ năng thực chiến quan trọng nhất của module này, vì nó là chỗ **hay bị làm sai nhất**.

### Quy tắc, theo thứ tự ưu tiên

```
1. Cột dùng với "="            (equality)     ← ĐẦU TIÊN
2. Cột dùng cho ORDER BY                       ← THỨ HAI
3. Cột dùng với khoảng (>, <, BETWEEN, LIKE)   ← CUỐI
```

**Vì sao khoảng phải đứng cuối:** sau khi bạn quét một khoảng, dữ liệu **không còn được sắp** theo các cột sau nó. Index chỉ dùng được cho tới cột khoảng đầu tiên, và mọi cột sau đó chỉ còn tác dụng filter (nếu là covering index) chứ không thu hẹp được vùng quét.

### Ví dụ thật từ dự án

Query của [`getPublishedProductByShop`](../../../src/features/product/repository/index.ts) dịch sang SQL:

```sql
SELECT * FROM products
WHERE shop_id = $1 AND status = 'published' AND deleted_at IS NULL
ORDER BY updated_at DESC
LIMIT 50 OFFSET $2;
```

Áp quy tắc:

| Cột | Vai trò | Vị trí |
| --- | --- | --- |
| `shop_id` | `=` | 1 |
| `status` | `=` | 2 |
| `updated_at` | `ORDER BY DESC` | 3 |
| `deleted_at IS NULL` | filter cố định → **đưa vào `WHERE` của index** | — |

```sql
CREATE INDEX products_shop_status_updated_idx
  ON products (shop_id, status, updated_at DESC)
  WHERE deleted_at IS NULL;
```

Index này làm được **ba việc** trong một lần quét:
1. Nhảy thẳng tới nhóm `(shop_id, status)` cần tìm
2. Trong nhóm đó, dữ liệu **đã sắp** theo `updated_at DESC` → `ORDER BY` **không tốn gì**
3. `LIMIT 50` chỉ cần đọc 50 entry đầu rồi dừng

Không có index này, Postgres phải: quét mọi sản phẩm của shop → sắp xếp toàn bộ (có thể tràn ra đĩa nếu shop có nhiều sản phẩm) → lấy 50 cái. Với shop có 10.000 sản phẩm, đó là 10.000 hàng bị sắp để lấy 50.

### Chi tiết về `DESC` trong index

`ORDER BY updated_at DESC` **có** dùng được index `(... updated_at)` tăng dần — Postgres đọc index ngược. Vậy `DESC` trong định nghĩa index có cần không?

Với một cột: **không cần**. Với **nhiều** cột sắp khác chiều thì **cần**:

```sql
-- Query:  ORDER BY status ASC, created_at DESC
-- Index (status, created_at)      → không khớp, phải sắp lại
-- Index (status, created_at DESC) → khớp hoàn hảo
```

Và một chi tiết nữa hay bị bỏ qua: `NULLS FIRST` / `NULLS LAST`. Mặc định `ASC` là `NULLS LAST`, `DESC` là `NULLS FIRST`. Nếu query bạn viết ngược lại, index không khớp.

### Nguyên tắc "một index phục vụ nhiều query"

Index `(shop_id, status, updated_at DESC)` phục vụ **cả** những query này:

```sql
WHERE shop_id = ?                                    -- ✅ prefix
WHERE shop_id = ? AND status = ?                     -- ✅ prefix
WHERE shop_id = ? AND status = ? ORDER BY updated_at -- ✅ toàn phần
WHERE shop_id = ? ORDER BY status                    -- ✅ prefix + sort
```

Nên **đừng tạo bốn index riêng**. Một composite index thiết kế tốt thay được nhiều index đơn — và đó là cách giảm chi phí ghi.

> **Kinh nghiệm:** trước khi thêm index mới, kiểm tra xem có index nào đang tồn tại mà **mở rộng thêm một cột** là đủ. Mở rộng index cũ thường tốt hơn thêm index mới.

---

## 4. Các loại index và khi nào dùng

Postgres có 6 loại. Bạn thật sự cần biết 3, nghe qua 3.

| Loại | Dùng cho | Trong dự án này |
| --- | --- | --- |
| **B-tree** (mặc định) | `=`, `<`, `>`, `BETWEEN`, `IN`, `IS NULL`, `ORDER BY`; `LIKE 'abc%'` chỉ khi collation là `C` hoặc index khai `text_pattern_ops` (mục 7 lý do 3) | 95% index của bạn |
| **GIN** | Nhiều giá trị trong một cột: `jsonb`, array, full-text | `products.attributes`, `search_vector`, `skus.tier_index` |
| **GiST** | Dữ liệu hình học, range, `EXCLUDE` constraint | `EXCLUDE` chống chồng lấn thời gian (module [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md) mục 8) |
| **BRIN** | Bảng **rất lớn** có dữ liệu tương quan với thứ tự vật lý | `key_token_used_tokens.used_at` — bảng log append-only |
| **Hash** | Chỉ `=`; chỉ lưu mã băm 4 byte nên **nhỏ hơn nhiều** khi khóa dài (URL, token), ngang ngửa khi khóa ngắn | Hiếm khi cần. Không làm được `UNIQUE`, khoảng hay `ORDER BY` — B-tree làm được tất cả. Đáng thử khi chỉ tra `=` trên khóa dài |
| **SP-GiST** | Dữ liệu phân vùng không gian | Bỏ qua |

### GIN — index cho "nhiều giá trị trong một ô"

B-tree index một **giá trị** cho mỗi hàng. GIN index **nhiều giá trị** cho mỗi hàng — đúng nhu cầu của array, jsonb, và full-text.

```sql
-- Filter theo thuộc tính jsonb
CREATE INDEX products_attributes_gin ON products USING gin (attributes);
-- → tăng tốc:  WHERE attributes @> '{"brand": "Nike"}'

-- Full-text search
CREATE INDEX products_search_gin ON products USING gin (search_vector);
-- → tăng tốc:  WHERE search_vector @@ websearch_to_tsquery('áo thun')

-- Tìm theo phần tử array
CREATE INDEX skus_tier_gin ON skus USING gin (tier_index);
-- → tăng tốc:  WHERE tier_index @> ARRAY[0]
```

Đánh đổi của GIN: **ghi chậm hơn nhiều** B-tree (vì một hàng sinh nhiều entry index) và index lớn hơn. Postgres có `fastupdate` để đệm việc ghi, nhưng vẫn nặng hơn. Chỉ dùng GIN khi thật cần tìm vào bên trong.

### BRIN — index nhỏ đến mức đáng ngạc nhiên

BRIN không lưu từng hàng; nó lưu **khoảng min/max cho mỗi *block range***, mặc định là 128 page liên tiếp (tham số `pages_per_range`). Kết quả: index cho bảng 100GB có thể chỉ vài MB. Cái giá: BRIN chỉ nói được "giá trị bạn tìm **có thể** nằm trong 128 page này", nên PostgreSQL phải đọc cả 128 page rồi lọc lại (bạn sẽ thấy `Heap Blocks: lossy=128` ở bài 6).

Điều kiện để nó hiệu quả: dữ liệu phải **tương quan với thứ tự vật lý trên đĩa**. Bảng log append-only là ca hoàn hảo — `created_at` tăng dần theo thứ tự insert, nên "các page 500–627 chứa dữ liệu từ 10:00 đến 10:05" là thông tin cực hữu ích.

```sql
CREATE INDEX key_token_used_tokens_used_at_brin
  ON key_token_used_tokens USING brin (used_at);
```

Với bảng `orders` **thật** của dự án, BRIN trên `created_at` có thể hoạt động (đơn hàng append theo thời gian) — nhưng B-tree vẫn thường tốt hơn vì bạn cần tìm chính xác. **Bẫy trên DB thực hành:** seed sinh `placed_at` ngẫu nhiên, nên thứ tự vật lý không liên quan tới thời gian (`pg_stats.correlation` ≈ 0) và BRIN trên `orders.placed_at` **gần như vô dụng** — mọi block range đều "có thể chứa" mọi ngày. Đó là bài học rất đáng giá: BRIN không hỏi dữ liệu *là gì*, nó hỏi dữ liệu *nằm ở đâu*. Thí nghiệm đầy đủ ở [Storage, index và WAL](../3-engine-internals/04-storage-index-wal.md).

---

## 5. Partial, expression, covering index

Ba kỹ thuật này biến index từ "đủ dùng" thành "đúng và rẻ".

### Partial index — chỉ index phần dữ liệu bạn thật sự query

```sql
CREATE INDEX products_published_idx
  ON products (shop_id, updated_at DESC)
  WHERE status = 'published' AND deleted_at IS NULL;
```

Lợi ích **kép**:
- **Nhỏ hơn** → nằm gọn trong RAM → tra nhanh hơn. Nếu 80% sản phẩm là draft, index này nhỏ hơn 5 lần
- **Ghi rẻ hơn** → `INSERT` một sản phẩm draft **không** phải cập nhật index này

Điều kiện: query của bạn phải chứa **đúng** điều kiện `WHERE` đó (hoặc điều kiện hẹp hơn mà planner suy ra được). `WHERE status = 'published'` trong query khớp với index. Còn `WHERE status = $1` với `$1 = 'published'` thì **tùy loại plan**:

- **Custom plan** (lập kế hoạch với giá trị thật của `$1`): planner thấy `'published'`, nên **khớp**. Đây là trường hợp của `node-postgres` khi bạn không đặt `name` cho query (unnamed statement, lập kế hoạch mỗi lần), và của 5 lần thực thi đầu của mọi prepared statement có tên.
- **Generic plan** (một plan cho mọi giá trị): planner không biết `$1`, nên **không khớp**. Prepared statement có tên (`PREPARE`, hoặc ORM/driver đặt tên) có thể chuyển sang generic plan từ lần thực thi thứ 6 ([Planner mục 7 ④](../3-engine-internals/02-planner-and-statistics.md#7-bốn-nguyên-nhân-ước-lượng-sai)).

**⏸️ THỰC HÀNH 5.1** — partial index với prepared statement:

```sql
CREATE INDEX ord_lab_pending_shop ON ord_lab (shop_id) WHERE status = 'pending';

PREPARE q(text) AS SELECT count(*) FROM ord_lab WHERE status = $1 AND shop_id = 42;
EXPLAIN (COSTS OFF) EXECUTE q('pending');
EXECUTE q('pending'); EXECUTE q('pending'); EXECUTE q('pending');
EXECUTE q('pending'); EXECUTE q('pending');
EXPLAIN (COSTS OFF) EXECUTE q('pending');
SELECT name, generic_plans, custom_plans FROM pg_prepared_statements;

SET plan_cache_mode = force_generic_plan;
EXPLAIN (COSTS OFF) EXECUTE q('pending');
RESET plan_cache_mode;

EXPLAIN (GENERIC_PLAN, COSTS OFF)
SELECT count(*) FROM ord_lab WHERE status = $1 AND shop_id = 42;

DEALLOCATE q;
DROP INDEX ord_lab_pending_shop;
```

→ **Phải thấy:** cả hai lần `EXPLAIN EXECUTE` (lần 1 và lần 7) đều là `Index Only Scan using ord_lab_pending_shop`. `pg_prepared_statements` báo `generic_plans = 0`, `custom_plans = 7`. Bị ép `force_generic_plan`, plan thành `Parallel Seq Scan` với `Filter: ((status = $1) AND (shop_id = 42))`, và `EXPLAIN (GENERIC_PLAN)` (PG16+) cho đúng plan đó. · **Ý nghĩa:** ở đây PostgreSQL **tự** ở lại custom plan, vì nó so cost: generic plan không dùng được partial index nên đắt hơn hẳn. Bẫy xảy ra khi generic plan **trông** rẻ ngang custom plan (ví dụ đa số giá trị tham số giống nhau), hoặc khi ai đó đặt `plan_cache_mode = force_generic_plan`. Khi nghi ngờ, dùng `EXPLAIN (GENERIC_PLAN)` để xem generic plan trông thế nào.

Ba ca dùng partial index bạn sẽ gặp liên tục:

```sql
-- 1. Soft delete: chỉ index hàng còn sống
WHERE deleted_at IS NULL

-- 2. Trạng thái nóng: chỉ index đơn đang xử lý (99% query nhắm vào đây)
WHERE status IN ('pending', 'confirmed', 'shipping')

-- 3. Cột thưa: chỉ index hàng có giá trị
WHERE tracking_number IS NOT NULL
```

### Expression index — index kết quả của một biểu thức

Bạn đã gặp ở module [Kiểu dữ liệu](../2-data-modeling/03-data-types.md):

```sql
CREATE UNIQUE INDEX customers_email_lower_uniq ON customers (lower(email));
```

**Điểm cực quan trọng:** query phải dùng **đúng** biểu thức đó.

```sql
SELECT * FROM customers WHERE lower(email) = 'user42@example.com';   -- ✅ dùng index
SELECT * FROM customers WHERE email = 'user42@example.com';          -- ❌ KHÔNG dùng index
```

(Bạn sẽ tự kiểm cả bốn tổ hợp index/query ở bài 3c, trên bản sao `cust_lab`.)

Đây là lý do tôi khuyên ở module [Kiểu dữ liệu](../2-data-modeling/03-data-types.md) rằng nên bọc query email vào **một** hàm repository duy nhất — để không ai viết sai dạng.

Ứng dụng khác trong dự án:

```sql
-- Tìm không dấu tiếng Việt (module "JSONB và full-text")
CREATE INDEX products_name_unaccent_idx ON products (unaccent(lower(name)));
```

Lưu ý: hàm trong expression index phải **immutable**: cùng đầu vào thì **luôn** cùng kết quả, bất kể cấu hình phiên. `unaccent()` mặc định là *stable*, không immutable — bạn phải bọc nó trong một wrapper được khai `IMMUTABLE`. Module [JSONB và full-text](../8-specialized/01-jsonb-and-fulltext.md) chỉ cách.

**⏸️ THỰC HÀNH 5.2** — báo cáo theo tháng, cái bẫy múi giờ:

```sql
CREATE INDEX ord_lab_month_bad ON ord_lab (date_trunc('month', placed_at));

CREATE INDEX ord_lab_month_idx
  ON ord_lab (date_trunc('month', placed_at AT TIME ZONE 'Asia/Ho_Chi_Minh'));
EXPLAIN (COSTS OFF)
SELECT count(*) FROM ord_lab
WHERE date_trunc('month', placed_at AT TIME ZONE 'Asia/Ho_Chi_Minh') = '2026-01-01';
DROP INDEX ord_lab_month_idx;
```

→ **Phải thấy:** câu đầu **lỗi** `functions in index expression must be marked IMMUTABLE`. Câu thứ hai tạo được, và query dùng nó (`Bitmap Index Scan on ord_lab_month_idx`). · **Ý nghĩa:** `placed_at` là `timestamptz`. "Đầu tháng" của một thời điểm phụ thuộc vào **múi giờ của phiên** (`SET timezone`): cùng một đơn có thể thuộc tháng 1 ở Hà Nội nhưng tháng 12 ở London. Kết quả đổi theo cấu hình phiên thì không thể lưu sẵn trong index. `AT TIME ZONE 'Asia/Ho_Chi_Minh'` cố định múi giờ, biến nó thành `timestamp` không múi giờ, và `date_trunc` trên kiểu đó là immutable. Query phải viết **đúng** biểu thức đó. (Với báo cáo theo khoảng thời gian, cách thường gọn hơn là index thường trên `placed_at` và điều kiện khoảng `placed_at >= ... AND placed_at < ...`, xem mục 7 lý do 1.)

### Covering index (`INCLUDE`) — bỏ hẳn bước đọc bảng

Bình thường Index Scan làm hai việc: (1) tra index, (2) **nhảy vào bảng** lấy các cột còn lại. Bước 2 là random I/O — phần đắt.

Nếu index chứa **mọi** cột query cần, Postgres bỏ hẳn bước 2 → **Index Only Scan**:

**⏸️ THỰC HÀNH 5.3**

```sql
CREATE INDEX ord_lab_cust_placed
  ON ord_lab (customer_id, placed_at DESC)
  INCLUDE (status, total_amount);

EXPLAIN (ANALYZE, BUFFERS)
SELECT status, total_amount, placed_at
FROM ord_lab WHERE customer_id = 42
ORDER BY placed_at DESC LIMIT 20;
```

→ **Phải thấy:** `Index Only Scan using ord_lab_cust_placed`, **`Heap Fetches: 0`**, không có node `Sort`, Buffers chỉ khoảng 4–7 page, `rows=6` (mỗi khách trong DB thực hành có đúng 6 đơn). · **Ý nghĩa:** query không chạm bảng chút nào: lọc bằng `customer_id`, thứ tự có sẵn nhờ `placed_at DESC`, còn `status` và `total_amount` lấy thẳng từ phần `INCLUDE`. Giữ index này lại cho mục 6.

Khác biệt giữa cột trong `(...)` và trong `INCLUDE (...)`:

| | Trong `(...)` | Trong `INCLUDE (...)` |
| --- | --- | --- |
| Dùng để tìm/sắp | ✅ | ❌ |
| Có mặt để trả về | ✅ | ✅ |
| Tính vào `UNIQUE` | ✅ | ❌ |
| Làm index to lên | ✅ | ✅ |

Nên `INCLUDE` cho cột bạn chỉ **đọc**, không lọc. Nó giữ phần "tìm kiếm" của index nhỏ gọn.

**Điều kiện thực tế của Index Only Scan:** nó chỉ bỏ qua bảng được ở những page mà visibility map đánh dấu "all visible", tức page chưa bị ghi kể từ lần `VACUUM` gần nhất ([MVCC mục 6](../3-engine-internals/01-mvcc.md#visibility-map-và-hint-bits-hai-việc-phụ-của-vacuum)). Trên bảng ghi nhiều mà autovacuum không theo kịp, bạn sẽ thấy `Heap Fetches` cao trong EXPLAIN, và lợi ích biến mất. Bài 3b cho bạn tự đo. Module [Vận hành và tuning](../6-operations/02-ops-and-tuning.md) nói về tuning autovacuum.

---

## 6. Đọc EXPLAIN — hướng dẫn thực chiến

### Câu lệnh bạn nên luôn dùng

```sql
EXPLAIN (ANALYZE, BUFFERS, VERBOSE, FORMAT TEXT)
SELECT ...;
```

| Tùy chọn | Cho bạn biết |
| --- | --- |
| `ANALYZE` | **Chạy thật** và báo thời gian + số hàng thực tế. Không có nó, bạn chỉ thấy dự đoán |
| `BUFFERS` | Số page lấy từ bộ đệm của PostgreSQL (`hit`) và phải xin hệ điều hành (`read`). Đây là **thước đo tốt nhất** về khối lượng công việc thật |
| `VERBOSE` | Cột nào được đọc ở mỗi bước |

> ⚠️ `ANALYZE` **thực sự chạy query**. Với `UPDATE`/`DELETE`, bọc trong `BEGIN; ... ROLLBACK;` nếu không muốn đổi dữ liệu.

### Cách đọc: từ trong ra ngoài, từ dưới lên

Output của thực hành 5.3, chạy lần thứ hai (cache đã nóng):

```
Limit  (cost=0.42..8.53 rows=6 width=23) (actual time=0.010..0.013 rows=6.00 loops=1)
  Buffers: shared hit=4
  ->  Index Only Scan using ord_lab_cust_placed on ord_lab  (cost=0.42..8.53 rows=6 width=23)
                                                            (actual time=0.009..0.011 rows=6.00 loops=1)
        Index Cond: (customer_id = 42)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=4
```

Đọc: node trong cùng (`Index Only Scan`) chạy trước, đưa hàng lên cho `Limit`. Cách đọc từng con số trên một dòng đã có ở [Planner mục 3](../3-engine-internals/02-planner-and-statistics.md#3-đọc-explain--từng-con-số-nghĩa-là-gì); dưới đây là ba con số bạn phải nhìn đầu tiên khi debug.

### Ba con số quan trọng nhất

**1. `rows` dự đoán vs `rows` thực tế**

Ví dụ từ [Planner thực hành 7.1](../3-engine-internals/02-planner-and-statistics.md#7-bốn-nguyên-nhân-ước-lượng-sai), ngay sau khi import 200.000 đơn mà chưa `ANALYZE`:

```
Index Scan using ord_lab_status on ord_lab  (cost=0.42..7.48 rows=1 ...) (actual ... rows=200000.00 loops=1)
                                                             ↑ planner đoán         ↑ thực tế
```

Lệch **hơn 10 lần** = planner đang đoán sai = nó có thể đã chọn kế hoạch sai. Nguyên nhân thường gặp: statistics cũ (`ANALYZE ord_lab;` để cập nhật), hoặc cột có phân bố lệch, hoặc điều kiện phức tạp mà planner không mô hình hóa được.

Một ngoại lệ đừng nhầm: node **bên dưới `Limit`** thường có `rows` dự đoán lớn hơn thực tế rất nhiều, vì con số dự đoán là "nếu chạy hết", còn `Limit` cắt ngang khi đủ hàng. Đó không phải đoán sai.

Đây là **dấu hiệu quan trọng nhất** trong EXPLAIN. Khi query chậm bất thường, kiểm tra con số này trước.

**2. `actual time` và `loops`**

```
(actual time=0.028..0.081 rows=20 loops=1)
             ↑ hàng đầu   ↑ hàng cuối        ↑ số lần node chạy
```

⚠️ **Cái bẫy:** `actual time` là thời gian **trung bình cho một lần chạy**. Nếu `loops=1000`, tổng thời gian là `0.081 × 1000 = 81ms`. Rất nhiều người đọc EXPLAIN bỏ qua `loops` và kết luận sai. `loops` cao thường là dấu hiệu Nested Loop trên tập ngoài lớn.

**3. `Buffers`**

```
Buffers: shared hit=8 read=1420
                  ↑ có sẵn trong shared_buffers   ↑ phải xin hệ điều hành
```

`read` **không** nhất thiết là đọc đĩa: hệ điều hành có page cache riêng, và phần lớn `read` trên máy có nhiều RAM được trả từ đó, nhanh gần bằng `hit`. Chỉ khi OS cache cũng không có thì mới chạm ổ đĩa thật, và lúc đó mới chậm hơn hàng chục tới hàng trăm lần. `EXPLAIN` không phân biệt hai trường hợp; muốn biết, bật `track_io_timing = on` và đọc dòng `I/O Timings`. Dù vậy, **tổng** `hit + read` vẫn là thước đo khách quan hơn `actual time` về khối lượng công việc, vì nó không phụ thuộc cache đang nóng hay lạnh.

### Các node bạn sẽ thấy

| Node | Nghĩa | Xấu khi |
| --- | --- | --- |
| `Seq Scan` | Đọc toàn bảng | Bảng lớn + query lọc ít hàng → thiếu index |
| `Index Scan` | Tra index, nhảy vào bảng | Thường tốt |
| `Index Only Scan` | Chỉ đọc index | **Tốt nhất.** Nếu `Heap Fetches` cao → cần VACUUM |
| `Bitmap Heap Scan` | Thu thập nhiều vị trí từ index, sắp lại, đọc bảng theo thứ tự | Bình thường khi trả về nhiều hàng. Dòng `Recheck Cond` **luôn** có, không đáng lo. Dấu hiệu `work_mem` không đủ là `Heap Blocks: lossy=...` (bitmap phải nhớ theo cả page thay vì từng hàng) kèm `Rows Removed by Index Recheck` lớn. Riêng BRIN thì luôn `lossy`, đó là bản chất của nó |
| `Nested Loop` | Với mỗi hàng ngoài, tìm hàng trong | Xấu khi tập ngoài lớn (xem `loops`) |
| `Hash Join` | Dựng hash table từ bảng nhỏ, quét bảng lớn | Tốt cho JOIN lớn. Xem `Batches` — nếu > 1 là tràn đĩa |
| `Merge Join` | Cả hai bên đã sắp, ghép song song | Tốt khi có index sắp sẵn |
| `Sort` | Sắp xếp | `Sort Method: external merge Disk: 24MB` → **tràn đĩa**, tăng `work_mem` hoặc thêm index |
| `Materialize` | Đệm kết quả để dùng lại | Thường vô hại |
| `Gather` / `Parallel` | Nhiều worker song song | Tốt cho query lớn |

### `Seq Scan` không phải luôn xấu

Ba trường hợp `Seq Scan` là **đúng**:

1. **Bảng nhỏ** (dưới ~1000 hàng). Đọc 10 page tuần tự nhanh hơn tra index rồi nhảy 200 lần. `resources`, `roles`, `categories` sẽ luôn `Seq Scan` — và đó là tối ưu
2. **Query trả về phần lớn bảng.** `WHERE status <> 'deleted'` khi 95% hàng thỏa
3. **Không có index nào giúp được**, ví dụ `WHERE lower(name) LIKE '%áo%'` (bắt đầu bằng `%` → B-tree vô dụng, cần trigram — module [JSONB và full-text](../8-specialized/01-jsonb-and-fulltext.md))

> **Đừng "sửa" `Seq Scan` chỉ vì thấy nó trong EXPLAIN.** Sửa nó khi nó **chậm** và query **lọc ít hàng**.

### Quy trình debug query chậm

```
1. EXPLAIN (ANALYZE, BUFFERS) query đó
2. Tìm hai thứ:
   a. Node có thời gian RIÊNG lớn nhất ← nơi thời gian thật sự bị tiêu
      (thời gian riêng = actual time cuối × loops, TRỪ phần của các node con;
       đừng lấy thời gian của node cha, vì nó đã gồm cả con —
       explain.dalibo.com tính hộ bạn cột "exclusive")
   b. Node THẤP NHẤT có rows dự đoán lệch rows thực tế ≥ 10× ← thường là gốc rễ
      (Planner mục 8: các node phía trên chỉ là nạn nhân)
3. Ở các node đó, hỏi:
   ├── Seq Scan trên bảng lớn?        → thiếu index → thêm
   ├── rows dự đoán lệch >10× thực?   → chạy ANALYZE <bảng>; xem lại
   ├── Sort với "Disk"?                → thêm index khớp ORDER BY, hoặc tăng work_mem
   ├── Nested Loop với loops lớn?      → thiếu index ở bảng trong
   ├── Heap Fetches cao ở Index Only?  → VACUUM bảng
   └── Buffers read >> hit?            → dữ liệu không cache; xét partial index nhỏ hơn
4. Sửa một thứ. Đo lại. Lặp.
```

Bước 4 quan trọng: **sửa một thứ mỗi lần**. Thêm ba index cùng lúc rồi thấy nhanh hơn thì bạn không biết cái nào có tác dụng — và bạn vừa thêm hai index vô dụng phải trả thuế ghi mãi mãi.

### Công cụ trực quan

Dán output EXPLAIN vào **explain.dalibo.com** (hoặc explain.depesz.com) — nó tô màu node đắt nhất, hiện lệch dự đoán. Với query có 20 node, công cụ này tiết kiệm rất nhiều thời gian.

---

## 7. Chín lý do index không được dùng

Bạn tạo index, query vẫn `Seq Scan`. Chín nguyên nhân, xếp theo tần suất gặp:

### 1. Có hàm bọc quanh cột

```sql
WHERE lower(email) = 'a@x.com'         -- ❌ index trên (email) vô dụng
WHERE placed_at::date = '2026-01-15'   -- ❌ index trên (placed_at) không dùng để TRA được
```
**Sửa:** expression index, hoặc viết lại query để cột "trần":
```sql
WHERE placed_at >= '2026-01-15' AND placed_at < '2026-01-16'   -- ✅
```
Cách viết lại này (gọi là *sargable*) thường tốt hơn thêm index — nó dùng được index có sẵn.

**⏸️ THỰC HÀNH 7.1** — lấy ngày có đơn mới nhất vào biến `psql` để dùng cùng mốc khi đổi bộ dữ liệu:

```sql
CREATE INDEX ord_lab_placed ON ord_lab (placed_at);
SELECT max(placed_at)::date AS d FROM ord_lab \gset

EXPLAIN (ANALYZE, BUFFERS)
SELECT sum(total_amount) FROM ord_lab WHERE placed_at::date = :'d';

EXPLAIN (ANALYZE, BUFFERS)
SELECT sum(total_amount) FROM ord_lab WHERE placed_at >= :'d' AND placed_at < :'d'::date + 1;
```

→ **Phải thấy:** câu đầu `Seq Scan` (thường là `Parallel Seq Scan`) với `Filter: ((placed_at)::date = ...)`, đọc khoảng **3.600** page. Câu sau `Bitmap Heap Scan` (hoặc `Index Scan`) trên `ord_lab_placed` với **`Index Cond`** là một khoảng, chỉ khoảng **260** page (khoảng 266 đơn của ngày đó nằm rải rác, gần như mỗi đơn một page), nhanh hơn vài chục lần. Hai câu trả cùng một tổng. · **Ý nghĩa:** `placed_at::date` là một **hàm** áp lên cột (ép kiểu cũng là hàm), nên index trên `placed_at` không biết giá trị đó nằm ở đâu. Viết lại thành khoảng trên chính cột thì index tra thẳng được.

### 2. Lệch kiểu dữ liệu

Hai trường hợp **không** phải bẫy, dù trông giống:

- `WHERE id = '42'` — `'42'` là literal **chưa có kiểu** (unknown), PostgreSQL ép nó sang kiểu của cột (`bigint`). Index dùng bình thường.
- `WHERE order_number = 12345` (cột `text`, giá trị số) — đây là **lỗi** ngay: `operator does not exist: text = integer`. Ồn ào, không âm thầm.

Bẫy thật là khi PostgreSQL **tìm được** cách so sánh, nhưng bằng cách ép kiểu **cột** thay vì ép giá trị:

**⏸️ THỰC HÀNH 7.2**

```sql
EXPLAIN (COSTS OFF) SELECT * FROM ord_lab WHERE id = 42.0;
EXPLAIN (COSTS OFF) SELECT * FROM ord_lab WHERE id = '42';
EXPLAIN (COSTS OFF) SELECT * FROM ord_lab WHERE order_number = 12345;
```

→ **Phải thấy:** câu 1 `Parallel Seq Scan` với `Filter: ((id)::numeric = 42.0)`. Câu 2 `Index Scan using ord_lab_pkey` với `Index Cond: (id = '42'::bigint)`. Câu 3 lỗi `operator does not exist: text = integer`. · **Ý nghĩa:** `42.0` có kiểu `numeric`. Không thể ép `numeric` về `bigint` mà không mất thông tin, nên PostgreSQL làm chiều ngược lại: ép **mọi** giá trị `id` sang `numeric` rồi so, và index trên `id` (kiểu `bigint`) không dùng được nữa. Ngoài đời, chuyện này xảy ra khi tham số đi vào dưới dạng `numeric` (code tự thêm `$1::numeric`, ORM map số thập phân, hoặc so cột `bigint` với kết quả một phép chia). Không lỗi, không cảnh báo, chỉ chậm. **Sửa:** ép kiểu **tham số** về đúng kiểu cột (`$1::bigint`), hoặc sửa kiểu ở tầng app.

### 3. `LIKE` bắt đầu bằng `%`

```sql
WHERE name LIKE '%áo%'      -- ❌ B-tree vô dụng
WHERE name LIKE 'áo%'       -- ⚠️ dùng được, NHƯNG chỉ với đúng loại B-tree (xem dưới)
```
**Sửa** `'%áo%'`: trigram index (`pg_trgm`) hoặc full-text search — module [JSONB và full-text](../8-specialized/01-jsonb-and-fulltext.md).

Còn `'áo%'` (tiền tố) có một bẫy về **collation**: DB thực hành (và hầu hết DB thật) dùng collation `en_US.UTF-8` hoặc tương tự, trong đó thứ tự sắp xếp không phải thứ tự byte. B-tree thường sắp theo collation đó nên không dùng được cho `LIKE`. Bạn cần index khai `text_pattern_ops` (hoặc cột dùng collation `C`).

**⏸️ THỰC HÀNH 7.3** — bản sao `customers` (dùng lại ở bài 3c):

```sql
DROP TABLE IF EXISTS cust_lab;
CREATE TABLE cust_lab AS SELECT * FROM customers;
ALTER TABLE cust_lab ADD PRIMARY KEY (id);
CREATE INDEX cust_lab_email ON cust_lab (email);
VACUUM ANALYZE cust_lab;

EXPLAIN (COSTS OFF) SELECT * FROM cust_lab WHERE email LIKE 'user123%';

CREATE INDEX cust_lab_email_pattern ON cust_lab (email text_pattern_ops);
EXPLAIN (COSTS OFF) SELECT * FROM cust_lab WHERE email LIKE 'user123%';
DROP INDEX cust_lab_email_pattern;
```

→ **Phải thấy:** lần đầu `Seq Scan on cust_lab` với `Filter: (email ~~ 'user123%'::text)`, dù có index trên `email`. Lần sau dùng `cust_lab_email_pattern` với `Index Cond: ((email ~>=~ 'user123'::text) AND (email ~<~ 'user124'::text))`. · **Ý nghĩa:** PostgreSQL biến `LIKE 'user123%'` thành một **khoảng** byte `['user123', 'user124')`, và chỉ index sắp theo byte (`text_pattern_ops`) mới tra được khoảng đó. Index thường vẫn cần cho `=`, `<`, `ORDER BY` theo collation; nếu cần cả hai thì có hai index.

### 4. Query trả về quá nhiều hàng

Planner tính ra `Seq Scan` rẻ hơn. **Đây thường là quyết định đúng.** Nếu bạn nghĩ nó sai, kiểm tra statistics trước khi kết luận.

### 5. Statistics cũ

```sql
ANALYZE products;                        -- cập nhật ngay
SELECT last_analyze, last_autoanalyze FROM pg_stat_user_tables WHERE relname='products';
```
Sau khi load lượng lớn dữ liệu (migration!), **luôn** chạy `ANALYZE`. Đây là bước bị quên nhiều nhất sau migration, và nó làm mọi query chậm bí ẩn.

### 6. Bảng quá nhỏ

Dưới ~1000 hàng, `Seq Scan` gần như luôn thắng. Không phải vấn đề.

### 7. `OR` giữa các cột khác nhau

```sql
WHERE shop_id = $1 OR customer_id = $2
```

Nhiều tài liệu cũ khuyên "luôn viết lại thành `UNION`". Thực tế PostgreSQL xử lý `OR` khá tốt: nếu **mỗi nhánh** có index, nó tra từng index rồi gộp bằng `BitmapOr`.

**⏸️ THỰC HÀNH 7.4** — `ord_lab_cust_placed` từ thực hành 5.3 phục vụ nhánh `customer_id`:

```sql
CREATE INDEX ord_lab_shop ON ord_lab (shop_id);
EXPLAIN (ANALYZE, COSTS OFF) SELECT * FROM ord_lab WHERE shop_id = 42 OR customer_id = 42;

DROP INDEX ord_lab_shop;
EXPLAIN (ANALYZE, COSTS OFF) SELECT * FROM ord_lab WHERE shop_id = 42 OR customer_id = 42;
```

→ **Phải thấy:** lần đầu `Bitmap Heap Scan` trên một `BitmapOr` của hai `Bitmap Index Scan` (`ord_lab_shop` cho 1.500 hàng, `ord_lab_cust_placed` cho 6 hàng), tổng **1.506** hàng, chỉ vài ms. Bỏ index `shop_id` thì thành `Seq Scan`. · **Ý nghĩa:** `OR` chỉ hỏng khi **một nhánh** không có index: khi đó cả câu phải quét bảng, vì nhánh kia không "bù" được. **Sửa:** thêm index cho nhánh thiếu. Viết lại thành `UNION` chỉ đáng thử ở ca đặc biệt, ví dụ `OR` kèm `ORDER BY ... LIMIT` mà mỗi nhánh có index sắp sẵn, và phải đo trước/sau.

### 8. Vi phạm leftmost prefix

Index `(a, b)` mà query `WHERE b = ?`. Xem mục 2: từ PG18, skip scan cứu được nếu `a` có **ít** giá trị khác nhau (thực hành 2.1); nếu `a` có nhiều giá trị, PostgreSQL bỏ index hoặc đọc toàn bộ index (thực hành 2.2). **Sửa:** thêm index `(b)` hoặc đổi thứ tự.

### 9. Điều kiện partial index không khớp

Index có `WHERE status = 'published'` nhưng query dùng `WHERE status = $1`, và statement đang chạy bằng **generic plan** (prepared statement có tên, từ lần thực thi thứ 6, hoặc `plan_cache_mode = force_generic_plan`). Với custom plan thì vẫn khớp (thực hành 5.1). **Sửa:** viết hằng số tường minh vào query khi điều kiện là cố định, hoặc đảm bảo statement chạy custom plan.

### Mẹo debug: buộc Postgres không dùng Seq Scan

```sql
SET enable_seqscan = off;
EXPLAIN (ANALYZE) SELECT ...;
SET enable_seqscan = on;      -- ⚠️ NHỚ bật lại
```

Nếu bật lên mà nó dùng index và **nhanh hơn** → planner đoán sai chi phí, nghi statistics. Nếu vẫn chậm hơn → planner đã đúng, index không giúp được.

> Đây là công cụ **chẩn đoán**, không phải giải pháp. Đừng bao giờ để `enable_seqscan = off` trong code production.

---

## 8. Index cho các query thật của dự án

Đây là phần thực dụng nhất. Với mỗi query thật trong code, đây là index cần và **lý do**.

> Mục này dùng **schema production** (bảng `users`, `discounts`, `comments`, cột `products.updated_at`, `orders.user_id`…), không chạy được trên DB thực hành. Các ý tương ứng bạn đã chạy thật ở mục 2–7 và sẽ chạy lại ở bài tập.

### `searchProducts` — tìm kiếm + filter + phân trang

Query gốc dùng `$text` + `isPublished` + sort `updatedAt`. Sang SQL:

```sql
SELECT * FROM products
WHERE status = 'published' AND deleted_at IS NULL
  AND search_vector @@ websearch_to_tsquery('simple', $1)
ORDER BY ts_rank(search_vector, websearch_to_tsquery('simple', $1)) DESC
LIMIT 50 OFFSET $2;
```

```sql
CREATE INDEX products_search_gin
  ON products USING gin (search_vector)
  WHERE status = 'published' AND deleted_at IS NULL;
```

**Chú ý:** không index được cho `ORDER BY ts_rank(...)` — rank tính động cho từng query. Postgres phải tính rank cho mọi hàng khớp rồi sắp. Nếu từ khóa khớp 100.000 sản phẩm, đó là 100.000 lần tính rank.

Đây chính là lý do dự án đã hướng tới Elasticsearch ([thiết kế kiến trúc Elasticsearch](../../15.%20elasticsearch-architecture-design.md)). Full-text search + ranking + facet ở quy mô lớn là bài toán mà công cụ chuyên dụng làm tốt hơn. Postgres full-text đủ tốt cho hàng trăm nghìn sản phẩm; trên đó thì nên chuyển.

### Trang chi tiết sản phẩm — query nóng nhất hệ thống

```sql
-- SPU
SELECT * FROM products WHERE slug = $1 AND deleted_at IS NULL;

-- Các SKU + tồn kho
SELECT s.*, i.stock_on_hand - i.stock_reserved AS available
FROM skus s
JOIN inventories i ON i.sku_id = s.id
WHERE s.product_id = $1 AND s.deleted_at IS NULL;
```

```sql
CREATE UNIQUE INDEX products_slug_uniq ON products (slug) WHERE deleted_at IS NULL;
CREATE INDEX skus_product_id_idx ON skus (product_id) WHERE deleted_at IS NULL;
-- inventories.sku_id đã là PK → không cần index thêm
```

### Danh sách sản phẩm của shop (dashboard)

```sql
CREATE INDEX products_shop_status_updated_idx
  ON products (shop_id, status, updated_at DESC)
  WHERE deleted_at IS NULL;
```
Đã phân tích ở mục 3. Index này phục vụ cả `getDraftProductByShop` và `getPublishedProductByShop` — một index, hai query.

### Đơn hàng của user

```sql
SELECT * FROM orders WHERE user_id = $1 ORDER BY created_at DESC LIMIT 20;
```
```sql
CREATE INDEX orders_user_created_idx
  ON orders (user_id, created_at DESC)
  INCLUDE (status, total_amount, order_number);
```
`INCLUDE` để trang "đơn hàng của tôi" thành Index Only Scan — nó chỉ cần hiện mã đơn, ngày, trạng thái, tổng tiền.

### Đơn hàng shop cần xử lý

```sql
SELECT * FROM orders
WHERE shop_id = $1 AND status IN ('pending','confirmed')
ORDER BY created_at ASC;
```
```sql
CREATE INDEX orders_shop_pending_idx
  ON orders (shop_id, created_at)
  WHERE status IN ('pending', 'confirmed');
```
Partial index rất hiệu quả ở đây: sau một năm, 99% đơn ở trạng thái `delivered`/`cancelled`. Index này chỉ chứa 1% dữ liệu — nhỏ, luôn nằm trong RAM, và không phải cập nhật khi đơn cũ thay đổi.

Đây là một trong những index có tỷ lệ lợi/chi phí cao nhất mà bạn sẽ tạo. Nhớ mẫu này: **partial index trên trạng thái nóng**.

### Comment của sản phẩm

```sql
CREATE INDEX comments_product_parent_created_idx
  ON comments (product_id, parent_id, created_at DESC)
  WHERE deleted_at IS NULL;
```
Khớp với index Mongo hiện có (`{productId: 1, parentId: 1}`) nhưng thêm `created_at` cho `ORDER BY` và partial cho soft delete.

### Kiểm mã giảm giá

```sql
SELECT * FROM discounts
WHERE code = $1 AND is_active AND now() BETWEEN starts_at AND ends_at;
```
```sql
CREATE INDEX discounts_code_active_idx ON discounts (code) WHERE is_active;
```
**Không** đưa `starts_at`/`ends_at` vào index. Lý do: `code` đã cực chọn lọc (gần như unique) → sau khi tra `code`, chỉ còn 1 hàng, kiểm tra ngày trên 1 hàng là miễn phí. Thêm cột vào index chỉ làm nó to hơn mà không nhanh hơn.

> Đây là một nguyên tắc quan trọng: **cột rất chọn lọc đứng một mình là đủ.** Đừng nhồi thêm cột vào index vì thấy chúng xuất hiện trong `WHERE`.

### Reservation hết hạn (job dọn dẹp)

```sql
CREATE INDEX inv_reservations_expiring_idx
  ON inventory_reservations (expires_at)
  WHERE status = 'held';
```

### Bảng nối — nhớ index chiều ngược

```sql
CREATE INDEX user_roles_role_id_idx        ON user_roles (role_id);
CREATE INDEX discount_products_product_idx ON discount_products (product_id);
CREATE INDEX sku_options_option_id_idx     ON sku_options (variation_option_id);
```

Nhắc lại điều ở module [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md): composite PK `(user_id, role_id)` **không** giúp query theo `role_id`. Đây là index bị quên nhiều nhất trong mọi schema.

---

## 9. Chi phí của index và cách tìm index vô dụng

### Index không miễn phí

| Chi phí | Chi tiết |
| --- | --- |
| **Dung lượng** | Một B-tree index thường 10–30% kích thước bảng. GIN có thể lớn hơn cả bảng |
| **Ghi chậm** | Mỗi `INSERT` cập nhật **mọi** index. 8 index = 9 lần ghi cho mỗi hàng |
| **`UPDATE` đắt hơn dự kiến** | MVCC ghi hàng mới → **mọi** index phải trỏ tới vị trí mới, kể cả index trên cột không đổi (trừ khi HOT update thành công — cần cột đổi không được index) |
| **Cache bị chiếm** | Index tranh RAM với dữ liệu bảng |
| **`VACUUM` chậm hơn** | Phải dọn cả index |
| **Planner chậm hơn** | Nhiều index = nhiều tổ hợp phải cân |

Chi phí `UPDATE` là chi phí bị đánh giá thấp nhất. Nếu bảng `inventories` được `UPDATE` liên tục (mỗi lần bán hàng) và có 6 index, mỗi lần bán là 7 lần ghi. Với bảng ghi nhiều, **ít index là một tính năng**.

### Tìm index không được dùng

```sql
SELECT
  schemaname || '.' || relname AS table,
  indexrelname AS index,
  pg_size_pretty(pg_relation_size(indexrelid)) AS size,
  idx_scan AS scans
FROM pg_stat_user_indexes
WHERE idx_scan < 50
  AND indexrelid NOT IN (SELECT conindid FROM pg_constraint WHERE contype IN ('p','u'))
ORDER BY pg_relation_size(indexrelid) DESC;
```

`idx_scan = 0` sau vài tuần production = index chưa từng được dùng = xóa được.

Ba cảnh báo trước khi xóa:
1. **Loại trừ index của PK và UNIQUE constraint** (câu trên đã làm) — chúng phục vụ tính đúng đắn, không phải hiệu năng
2. Index có thể chỉ dùng cho báo cáo cuối tháng. Chờ đủ một chu kỳ nghiệp vụ
3. Kiểm tra trên **production**, không phải dev. `pg_stat_user_indexes` là thống kê theo từng instance

Khi đã quyết định xóa: dùng `DROP INDEX CONCURRENTLY` (không khóa ghi trên bảng), và **lưu lại câu `CREATE INDEX`** trước khi xóa (lấy bằng `SELECT pg_get_indexdef('tên_index'::regclass);`) để tạo lại được nếu hóa ra vẫn cần. PostgreSQL không có cách "tạm tắt" một index an toàn được hỗ trợ chính thức.

### Tìm index trùng lặp

```sql
-- Hai index TRÙNG HẲN: cùng bảng, cùng cột, cùng opclass/collation/chiều sắp,
-- cùng biểu thức, cùng điều kiện WHERE
SELECT indrelid::regclass AS bang,
       array_agg(indexrelid::regclass) AS cac_index_trung
FROM pg_index
GROUP BY indrelid, indkey::text, indclass::text, indcollation::text, indoption::text,
         coalesce(pg_get_expr(indexprs, indrelid), ''),
         coalesce(pg_get_expr(indpred, indrelid), '')
HAVING count(*) > 1;
```

Vì sao phải so nhiều cột vậy? Nếu chỉ so `indkey` (danh sách số thứ tự cột), hai **expression index** khác hẳn nhau như `(lower(email))` và `(upper(email))` sẽ bị báo trùng, vì cột biểu thức có số thứ tự `0`. Tương tự, `(email)` và `(email) WHERE ...`, hay `(email)` và `(email text_pattern_ops)` có cùng `indkey` nhưng phục vụ query khác nhau.

**⏸️ THỰC HÀNH 9.1**

```sql
CREATE INDEX cust_lab_email_dup   ON cust_lab (email);                     -- trùng hẳn cust_lab_email
CREATE INDEX cust_lab_email_lower ON cust_lab (lower(email));
CREATE INDEX cust_lab_email_upper ON cust_lab (upper(email));
CREATE INDEX cust_lab_email_hn    ON cust_lab (email) WHERE city = 'Hà Nội';
-- chạy câu tìm index trùng ở trên
DROP INDEX cust_lab_email_dup, cust_lab_email_lower, cust_lab_email_upper, cust_lab_email_hn;
```

→ **Phải thấy:** đúng **một** dòng: `cust_lab | {cust_lab_email,cust_lab_email_dup}`. Cặp `lower`/`upper` và index partial **không** bị báo. · **Ý nghĩa:** thử thay câu `GROUP BY` bằng `GROUP BY indrelid, indkey` (bản rút gọn hay gặp trên mạng): bạn sẽ thấy `lower`/`upper` bị báo trùng nhầm.

Câu trên chỉ tìm index **hoàn toàn giống nhau**. Trường hợp "prefix của nhau" thì cần tự đọc — nhưng nguyên tắc dễ nhớ: **nếu bạn có `(a, b)` thì `(a)` thường là dư** (trừ khi `(a)` là `UNIQUE`, hoặc nhỏ hơn hẳn và được dùng rất nhiều).

### Bảng theo dõi sức khỏe index

```sql
-- Tỷ lệ đọc từ cache (nên > 99%)
SELECT relname,
       round(100.0 * heap_blks_hit / nullif(heap_blks_hit + heap_blks_read, 0), 2) AS cache_hit_pct
FROM pg_statio_user_tables ORDER BY heap_blks_read DESC LIMIT 10;

-- Bảng nào bị Seq Scan nhiều (ứng viên cần index)
SELECT relname, seq_scan, seq_tup_read, idx_scan,
       seq_tup_read / nullif(seq_scan, 0) AS avg_rows_per_seq_scan
FROM pg_stat_user_tables
WHERE seq_scan > 0
ORDER BY seq_tup_read DESC LIMIT 10;
```

Câu thứ hai là câu tôi chạy đầu tiên khi vào một hệ thống lạ. Bảng có `seq_scan` cao **và** `avg_rows_per_seq_scan` cao là bảng đang bị quét toàn bộ liên tục — ứng viên số một cho index.

---

## 10. Trade-offs

| Bạn nhận được | Bạn phải trả |
| --- | --- |
| Đọc nhanh gấp hàng trăm/nghìn lần | Ghi chậm hơn tỷ lệ với số index |
| `ORDER BY` miễn phí khi index khớp | Index phải khớp **chính xác** cả chiều sắp và NULLS |
| `UNIQUE` được bảo đảm | Unique index phải kiểm tra mỗi lần ghi |
| Index Only Scan bỏ hẳn việc đọc bảng | Index to hơn; cần VACUUM đều để giữ lợi ích |
| Partial index nhỏ và rẻ | Query phải khớp đúng điều kiện, dễ "trượt" mà không biết |
| GIN cho jsonb/full-text/array | Ghi nặng, index lớn |
| Expression index cho query có hàm | Query phải viết đúng biểu thức, dễ sai |

**Trade-off cốt lõi:** index là **đổi tốc độ ghi và dung lượng để lấy tốc độ đọc**. Hệ thống e-commerce đọc nhiều hơn ghi rất nhiều (tỷ lệ 100:1 là bình thường), nên đánh đổi này gần như luôn có lời — **trừ** trên vài bảng ghi cực nhiều như `inventories` và bảng log, nơi bạn phải tính toán cẩn thận.

---

## 11. Bài tập

### Bài 1 — Sinh dữ liệu đủ lớn để thấy khác biệt

`products` của DB thực hành có 20.000 hàng và không có cột `updated_at`. Để luyện đúng query "danh sách sản phẩm của shop" ở mục 3, sinh một bảng riêng 500.000 sản phẩm:

```sql
DROP TABLE IF EXISTS prod_lab;
CREATE TABLE prod_lab (
  id         bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  shop_id    bigint      NOT NULL,
  name       text        NOT NULL,
  slug       text        NOT NULL,
  status     text        NOT NULL,
  updated_at timestamptz NOT NULL,
  deleted_at timestamptz
);

INSERT INTO prod_lab (shop_id, name, slug, status, updated_at, deleted_at)
SELECT 1 + floor(random() * 200)::int,                       -- shop ngẫu nhiên, MỖI HÀNG một lần
       'Sản phẩm ' || g,
       'san-pham-' || g,
       (ARRAY['draft', 'published', 'published', 'published'])[1 + floor(random() * 4)::int],
       now() - random() * interval '365 days',
       CASE WHEN random() < 0.03 THEN now() END             -- ~3% đã xóa mềm
FROM generate_series(1, 500000) g;

ANALYZE prod_lab;   -- ⚠️ ĐỪNG QUÊN. Không có nó, planner đoán sai hoàn toàn

SELECT count(*) AS so_shop, min(n) AS it_nhat, max(n) AS nhieu_nhat
FROM (SELECT shop_id, count(*) AS n FROM prod_lab GROUP BY shop_id) t;
```

**Thử đối chiếu:** nhiều người viết `(SELECT id FROM shops ORDER BY random() LIMIT 1)` để "chọn shop ngẫu nhiên". Subquery đó chạy mấy lần và trả bao nhiêu shop khác nhau? Tự kiểm:

```sql
SELECT count(DISTINCT s) FROM (
  SELECT (SELECT id FROM shops ORDER BY random() LIMIT 1) AS s
  FROM generate_series(1, 1000)
) t;
```

`generate_series` là công cụ bạn sẽ dùng suốt. Tự viết thêm cho bảng khác nếu cần (ví dụ nhân `order_items` lên 2 triệu hàng trong một bản sao).

<details><summary>Đáp án</summary>

→ **Phải thấy:** `INSERT 0 500000` trong vài giây; `so_shop = 200`, mỗi shop khoảng **2.300–2.700** sản phẩm (dữ liệu ngẫu nhiên, số của bạn sẽ khác chút). Khoảng 75% là `published`.

→ **Phải thấy:** `1`. Biểu thức `random()` đặt **trực tiếp** trong danh sách `SELECT` (như khối trên) thì được tính lại cho mỗi hàng.

Fixture đúng có 500.000 hàng rải qua 200 shop. Subquery chọn shop không tương quan có thể tính một lần và dùng cùng ID cho cả lô. Giữ biểu thức ngẫu nhiên ở đầu ra trực tiếp để chọn mỗi hàng, hoặc dùng `1 + (g % 200)` với `generate_series` nếu cần phân bố đều có thể lặp lại. `ANALYZE` sau khi nạp rồi kiểm tra mỗi shop có dữ liệu trước khi đo query.

</details>

### Bài 2 — Đo trước và sau (⭐ bài học nền tảng)

Query danh sách sản phẩm của shop (mục 3), trên `prod_lab`:

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM prod_lab
WHERE shop_id = 42 AND status = 'published' AND deleted_at IS NULL
ORDER BY updated_at DESC
LIMIT 50;
```

Chạy nó ở ba trạng thái, mỗi trạng thái **ít nhất 3 lần** (lần đầu thường chậm hơn vì cache lạnh):

1. Chưa có index nào ngoài PK.
2. Index **sai thứ tự**: `CREATE INDEX prod_lab_wrong ON prod_lab (updated_at DESC, shop_id, status);`
3. `DROP INDEX prod_lab_wrong;` rồi index đúng của mục 3: `CREATE INDEX prod_lab_shop_status_updated ON prod_lab (shop_id, status, updated_at DESC) WHERE deleted_at IS NULL;`

Rồi chạy thêm ở trạng thái 2 và 3 một biến thể đọc "trang sâu": thêm `OFFSET 1500` sau `LIMIT 50`.

Nộp một bảng: `index nào | thời gian | buffers | node chính`. **Giải thích chênh lệch bằng luật leftmost prefix.** Nếu bạn giải thích được, bạn đã hiểu mục 2–3.

<details><summary>Đáp án (máy kiểm chứng, đo 3 lần)</summary>

| Trạng thái | Node chính | Buffers | Thời gian |
| --- | --- | ---: | ---: |
| 1. Không index | `Parallel Seq Scan` + `Sort` (`top-N heapsort`) | ~6.200 | ~20 ms |
| 2. Sai thứ tự | `Index Scan using prod_lab_wrong`, `Index Cond: ((shop_id = 42) AND (status = 'published'))`, `Index Searches: 1` | ~140 | 0,3–0,8 ms |
| 3. Đúng thứ tự | `Index Scan using prod_lab_shop_status_updated` | ~53 | 0,04–0,1 ms |
| 2 + `OFFSET 1500` | planner **bỏ** index sai, quay về `Parallel Seq Scan` + `Sort` | ~6.200 | ~20 ms |
| 3 + `OFFSET 1500` | `Bitmap Heap Scan` trên index đúng + `Sort` | ~1.540 | ~2,5 ms |

Điều bất ngờ là trạng thái 2 **trông** ổn. Index `(updated_at DESC, shop_id, status)` cho thứ tự `updated_at` sẵn, nên PostgreSQL đi dọc index từ mới tới cũ, kiểm `shop_id`/`status` **trên từng mục index**, và dừng khi đủ 50 hàng. Chỉ khoảng 1/270 số mục trong index thuộc về (shop 42, `published`) (1/200 số shop × 3/4 published), nên nó phải lướt qua khoảng 13.000 mục index để gom đủ 50: ít, nhờ `LIMIT`. `Index Searches: 1` cho thấy nó **không nhảy** tới đúng shop được, vì `shop_id` không phải cột đầu. Đến khi cần đọc sâu (`OFFSET 1500`), số mục phải lướt tăng ~30 lần và planner bỏ cuộc. Index đúng thứ tự thì nhảy thẳng tới nhóm `(42, 'published')`, đọc đúng 50 mục là xong. Một index "có vẻ chạy được" ở trang đầu có thể sụp ở trang 30.

</details>

### Bài 3 — Bốn thí nghiệm phải tự làm

**a) Partial index tiết kiệm bao nhiêu**
```sql
CREATE INDEX t1 ON prod_lab (shop_id, updated_at DESC);
CREATE INDEX t2 ON prod_lab (shop_id, updated_at DESC) WHERE status = 'published';
SELECT pg_size_pretty(pg_relation_size('t1')) AS t1,
       pg_size_pretty(pg_relation_size('t2')) AS t2,
       round(pg_relation_size('t2')::numeric / pg_relation_size('t1'), 2) AS ty_le_kich_thuoc,
       (SELECT round(avg((status = 'published')::int), 2) FROM prod_lab) AS ty_le_published;
DROP INDEX t1, t2;
```
Chênh bao nhiêu? Có khớp tỷ lệ published/tổng không?

<details><summary>Đáp án</summary>

Máy kiểm chứng: `t1` **15 MB**, `t2` **11 MB**, `ty_le_kich_thuoc = 0.75`, `ty_le_published = 0.75`. Khớp: partial index chỉ chứa hàng thỏa `WHERE`, nên kích thước tỷ lệ thuận với số hàng đó. Nếu 95% sản phẩm là draft (shop mới lên sàn), partial index nhỏ hơn 20 lần.

</details>

**b) Index Only Scan và visibility map**
```sql
ALTER TABLE prod_lab SET (autovacuum_enabled = off);   -- để autovacuum không "giúp" giữa chừng
VACUUM prod_lab;
CREATE INDEX prod_lab_shop_cover ON prod_lab (shop_id, updated_at DESC) INCLUDE (status, name);

EXPLAIN (ANALYZE, BUFFERS)
SELECT name, status, updated_at FROM prod_lab WHERE shop_id = 42 ORDER BY updated_at DESC;

UPDATE prod_lab SET name = name || ' (mới)' WHERE id % 100 = 0;   -- sửa 1% số hàng
-- chạy lại đúng câu EXPLAIN trên

VACUUM prod_lab;
-- chạy lại lần nữa
```
Tìm dòng `Index Only Scan` và `Heap Fetches` ở cả ba lần. **Giải thích.**

<details><summary>Đáp án</summary>

Máy kiểm chứng (shop 42 có ~2.400 sản phẩm):

| Lúc | `Heap Fetches` | Buffers |
| --- | ---: | ---: |
| Sau `VACUUM` | 0 | ~25 |
| Sau `UPDATE` 1% số hàng | **~2.000** | ~2.000 |
| Sau `VACUUM` lần nữa | 0 | ~25 |

Chỉ 1% số hàng bị sửa, nhưng 5.000 hàng đó rải đều trên gần như **mọi** page của bảng (mỗi page chứa khoảng 80 hàng, cứ 100 `id` có một hàng bị sửa), nên gần như mọi page mất bit all-visible ([MVCC mục 6](../3-engine-internals/01-mvcc.md#visibility-map-và-hint-bits-hai-việc-phụ-của-vacuum)) và Index Only Scan phải mở bảng cho phần lớn hàng. Bài học vận hành: lợi ích của covering index **phụ thuộc vào autovacuum**. Bảng ghi nhiều mà autovacuum chạy thưa thì `INCLUDE` chỉ làm index to thêm.

</details>

**c) Expression index** — trên `cust_lab` ở thực hành 7.3 (đã có index `cust_lab_email` trên `(email)`):
```sql
EXPLAIN (COSTS OFF) SELECT * FROM cust_lab WHERE email = 'user42@example.com';
EXPLAIN (COSTS OFF) SELECT * FROM cust_lab WHERE lower(email) = 'user42@example.com';

DROP INDEX cust_lab_email;
CREATE INDEX cust_lab_email_lower ON cust_lab (lower(email));
ANALYZE cust_lab;
-- chạy lại hai câu EXPLAIN trên
```
Index trên `(email)` và index trên `(lower(email))`, hai dạng query: bốn tổ hợp. Lập bảng kết quả.

<details><summary>Đáp án</summary>

| | Query `email = ...` | Query `lower(email) = ...` |
| --- | --- | --- |
| Index `(email)` | ✅ `Index Scan using cust_lab_email` | ❌ `Seq Scan`, `Filter: (lower(email) = ...)` |
| Index `(lower(email))` | ❌ `Seq Scan`, `Filter: (email = ...)` | ✅ dùng `cust_lab_email_lower` (`Index Scan` hoặc `Bitmap Heap Scan`) |

Index chỉ được dùng khi query viết **đúng** biểu thức của index. `ANALYZE` sau khi tạo expression index để planner có thống kê cho chính biểu thức đó ([Planner mục 7 ③](../3-engine-internals/02-planner-and-statistics.md#7-bốn-nguyên-nhân-ước-lượng-sai)).

</details>

**d) Thuế ghi của index**
```sql
DROP TABLE IF EXISTS tax_lab;
CREATE TABLE tax_lab (
  id         bigint      PRIMARY KEY,
  shop_id    bigint      NOT NULL,
  name       text        NOT NULL,
  status     text        NOT NULL,
  updated_at timestamptz NOT NULL
);
\timing on
INSERT INTO tax_lab
SELECT g, 1 + g % 200, 'Sản phẩm ' || g, 'published', now() - g * interval '1 minute'
FROM generate_series(1, 100000) g;
-- TRUNCATE tax_lab; rồi chạy lại câu INSERT thêm 2 lần, ghi cả 3 thời gian

CREATE INDEX ON tax_lab (shop_id);
CREATE INDEX ON tax_lab (name);
CREATE INDEX ON tax_lab (status);
CREATE INDEX ON tax_lab (updated_at);
CREATE INDEX ON tax_lab (shop_id, updated_at);
CREATE INDEX ON tax_lab (status, shop_id, updated_at);
-- TRUNCATE tax_lab; rồi đo lại câu INSERT 3 lần
```
Chậm hơn bao nhiêu lần? Con số này là thứ bạn cần nhớ khi ai đó nói "thêm index thì có mất gì đâu".

<details><summary>Đáp án (máy kiểm chứng)</summary>

Chỉ PK: **~170–200 ms**. PK + 6 index: **~1,8 s**. Chậm **khoảng 9–10 lần** cho cùng 100.000 hàng. Index trên `name` (text, collation `en_US`) là cái đắt nhất trong sáu cái: so sánh chuỗi theo collation tốn hơn nhiều so với so sánh số. Máy bạn sẽ ra số tuyệt đối khác, nhưng tỷ lệ phải cùng cỡ.

</details>

### Bài 4 — Chẩn đoán query chậm bí ẩn

Query này **cố tình** chậm, chạy trên các bảng gốc của DB thực hành. **Chỉ `EXPLAIN`, đừng `EXPLAIN ANALYZE`**: nó sẽ không chạy xong.

```sql
SELECT max(created_at)::date - 90 AS tu_ngay FROM products \gset

EXPLAIN
SELECT p.name, count(oi.id) AS sold
FROM products p
LEFT JOIN order_items oi ON oi.sku_id IN (SELECT id FROM skus WHERE product_id = p.id)
WHERE p.created_at::date >= :'tu_ngay'
GROUP BY p.id, p.name
ORDER BY sold DESC
LIMIT 20;
```

Tìm và sửa **ba** vấn đề. Gợi ý theo thứ tự:
1. `p.created_at::date` — mục 7 lý do 1. Viết lại thành sargable. So `rows` ước tính của node quét `products` trước và sau khi sửa
2. `IN (SELECT ...)` tương quan với `p.id`, nằm trong **điều kiện JOIN** — với **mỗi cặp** (sản phẩm, dòng đơn) nó chạy lại subquery. Viết lại thành JOIN `products → skus → order_items`
3. Sau khi sửa 1 và 2, `EXPLAIN (ANALYZE, BUFFERS)` và tìm node có thời gian riêng lớn nhất còn lại. Thêm index có giúp không? (Nếu thử thêm index lên bảng gốc, **`DROP` nó ngay sau khi đo**, để không làm lệch các module khác.)

Nộp: EXPLAIN trước, EXPLAIN sau, và giải thích từng thay đổi.

<details><summary>Đáp án (máy kiểm chứng)</summary>

- **Trước:** cost ước tính khoảng **2.700 tỷ**. `Nested Loop Left Join` với `Join Filter: (ANY (oi.sku_id = (SubPlan 1).col1))`, bên trong là `Materialize` của 750.000 dòng `order_items`, và `SubPlan 1` là một `Seq Scan on skus` 50.000 hàng, chạy lại cho mỗi cặp. Node quét `products` ước tính `rows≈6667` (đúng 1/3 bảng: selectivity mặc định cho `>=` trên biểu thức) trong khi thực tế khoảng 2.600.
- **Sau** (điều kiện `p.created_at >= :'tu_ngay'`, hai `LEFT JOIN` bằng `=`): ước tính `rows≈2700` sát thực tế, plan là hai `Hash Right Join`, chạy **~120 ms**. Node riêng đắt nhất là `Seq Scan on order_items` (750.000 hàng, ~8.600 page).
- **Index `order_items (sku_id)`:** planner chuyển sang `Nested Loop` + `Index Scan` (6.500 lần tra), nhưng chỉ nhanh hơn khoảng 10% (~105 ms), vì câu query vẫn phải lấy ~100.000 dòng đơn (13% bảng). Không phải index nào "được dùng" cũng đáng trả thuế ghi.

</details>

### Bài 5 — Kế hoạch index cho toàn schema

Lập bảng cho **mọi** query bạn biết mình sẽ chạy:

| Query (mô tả) | Bảng | WHERE | ORDER BY | Index đề xuất | Ước tính chọn lọc |
| --- | --- | --- | --- | --- | --- |

Rồi rà lại và **hợp nhất**: index nào là prefix của index khác → xóa. Đích đến: **ít index nhất phục vụ được mọi query**.

Cuối cùng, tự kiểm: mọi cột FK đã có index chưa? (Nhắc lại module [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md) mục 6 — đây là chỗ hay quên nhất.)

<details><summary>Đáp án</summary>

| Truy vấn | Index ứng viên | Khi kiểm tra lại |
| --- | --- | --- |
| Đơn gần đây của shop | `orders (shop_id, placed_at DESC, id DESC)` | Có lọc shop và phân trang theo thời gian. |
| Dòng của một đơn | `order_items (order_id)` | FK phía con này chưa mặc nhiên được index. |
| Review mới của sản phẩm | `reviews (product_id, created_at DESC, id DESC)` | Hữu ích cho lọc theo sản phẩm và top-N. |
| Tồn của một SKU | PK `inventories (sku_id)` | Tận dụng index PK đã có. |
| Sản phẩm đang bán theo shop | `products (shop_id, id) WHERE status = 'published' AND deleted_at IS NULL` | Query phải có điều kiện tương thích với predicate. |

Chỉ gộp index khi index còn lại phục vụ thứ tự, toán tử, predicate và ràng buộc cần giữ. Index ngắn hơn có thể vẫn đáng giữ nếu nó thực thi UNIQUE riêng hoặc phục vụ nhu cầu đo được. Rà FK theo các cột đầu của index để cân nhắc JOIN và xóa/cập nhật ở bảng cha.

</details>

### Bài 6 — Thí nghiệm với BRIN

Bảng bổ sung mô phỏng log dùng token (bảng `key_token_used_tokens` của production): 5 triệu hàng, `used_at` **tăng dần** theo thứ tự insert, mỗi hàng cách nhau 6 giây (từ 01/01/2026 tới giữa tháng 12). Chiếm khoảng 400 MB; `DROP` khi xong.

```sql
DROP TABLE IF EXISTS token_log_lab;
CREATE TABLE token_log_lab (
  id       bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  token    text        NOT NULL,
  used_at  timestamptz NOT NULL
);
INSERT INTO token_log_lab (token, used_at)
SELECT md5(g::text), timestamptz '2026-01-01 00:00:00+07' + g * interval '6 seconds'
FROM generate_series(1, 5000000) g;
ALTER TABLE token_log_lab SET (autovacuum_enabled = off);
VACUUM ANALYZE token_log_lab;

CREATE INDEX brin_test  ON token_log_lab USING brin (used_at);
CREATE INDEX btree_test ON token_log_lab (used_at);
SELECT pg_size_pretty(pg_relation_size('token_log_lab')) AS bang,
       pg_size_pretty(pg_relation_size('brin_test'))     AS brin,
       pg_size_pretty(pg_relation_size('btree_test'))    AS btree;
```

So kích thước (chênh lệch sẽ gây ấn tượng), rồi so tốc độ cho hai loại query, **mỗi lần chỉ để một index** (bọc trong transaction rồi `ROLLBACK` để index bị xóa quay lại):

```sql
BEGIN;
DROP INDEX btree_test;            -- chỉ còn BRIN. Lần sau: DROP INDEX brin_test
EXPLAIN (ANALYZE, BUFFERS)        -- khoảng rộng: cả tháng 1
SELECT count(*), max(token) FROM token_log_lab
WHERE used_at BETWEEN '2026-01-01' AND '2026-02-01';
EXPLAIN (ANALYZE, BUFFERS)        -- điểm chính xác
SELECT * FROM token_log_lab WHERE used_at = '2026-01-15 10:30:00+07';
ROLLBACK;
```

**Giải thích vì sao BRIN thắng ở một loại và thua ở loại kia.** Rồi phá tương quan vật lý: đổi `used_at` của ngẫu nhiên 10% số hàng sang một thời điểm bất kỳ trong năm (mô phỏng dữ liệu đến trễ / backfill), và đo lại với chỉ BRIN:

```sql
DROP INDEX btree_test;
UPDATE token_log_lab
SET used_at = timestamptz '2026-01-01 00:00:00+07' + random() * interval '345 days'
WHERE random() < 0.1;
VACUUM ANALYZE token_log_lab;
-- chạy lại hai câu EXPLAIN ở trên (câu điểm có thể ra 0 hàng nếu đúng hàng đó bị đổi giờ — không sao, nhìn Heap Blocks)
```

BRIN còn tốt không?

<details><summary>Đáp án (máy kiểm chứng)</summary>

Kích thước: bảng **403 MB**, BRIN **32 kB**, B-tree **107 MB** (BRIN nhỏ hơn khoảng 3.000 lần).

| Query | BRIN | B-tree |
| --- | --- | --- |
| Khoảng rộng (~446.000 hàng) | `Bitmap Heap Scan`, `Heap Blocks: lossy`, index chỉ 3 page, tổng ~4.650 page, **~45 ms** | `Index Scan`, ~6.900 page, **~45 ms** |
| Điểm (1 hàng) | `Heap Blocks: lossy=128`, `Rows Removed by Index Recheck` ~12.400, **~1,6 ms** | `Index Scan`, 4 page, **~0,01 ms** |
| Điểm, sau khi phá tương quan | `Heap Blocks: lossy` ~5.400, Recheck bỏ ~520.000 hàng, **~35–45 ms** | — |

BRIN "thắng" khoảng rộng không phải vì nhanh hơn (thời gian ngang nhau) mà vì đạt cùng tốc độ với một index **nhỏ hơn 3.000 lần** và đọc ít page hơn. Ở truy vấn điểm, BRIN thua xa: nó chỉ biết "có thể nằm trong 128 page này" (đúng `pages_per_range`), nên phải đọc cả 128 page và lọc 12.400 hàng để lấy 1. Khi phá tương quan, các phiên bản hàng mới (mang thời điểm ngẫu nhiên) nằm rải ở cuối bảng và ở chỗ trống, nên **mỗi** block range bây giờ có min/max trải gần cả năm: query điểm phải đọc ~5.400 page thay vì 128 (gấp ~40 lần). BRIN chỉ đáng dùng khi bạn **chắc** dữ liệu được ghi theo thứ tự thời gian và hiếm khi bị sửa.

</details>

### Tiêu chí tự đánh giá

- [ ] Cho index `(a, b, c)`, nói ngay được query nào dùng được, một phần, hay không
- [ ] Sắp thứ tự cột cho composite index theo quy tắc equality → sort → range, không cần xem doc
- [ ] Đọc được EXPLAIN và chỉ ra node đắt nhất, có tính `loops`
- [ ] Nói được vì sao `rows` dự đoán lệch thực tế 10× là dấu hiệu nguy hiểm
- [ ] Kể được 5/9 lý do index không được dùng
- [ ] Giải thích được vì sao `Seq Scan` đôi khi là lựa chọn đúng
- [ ] Biết khi nào dùng GIN, và biết BRIN tồn tại để làm gì
- [ ] Viết được câu tìm index không dùng, và biết vì sao phải loại trừ index của PK/UNIQUE
- [ ] Đã **tự đo** thuế ghi của index ở bài 3d và nhớ con số
- [ ] Đọc được `Index Searches`, `Heap Fetches` và `Heap Blocks: lossy` trong EXPLAIN và biết mỗi dòng nói gì

---

**Tiếp theo:** [Đo workload và tìm nút thắt](./02-measuring-workloads.md) — bạn đã biết sửa một query chậm; giờ học cách tìm ra *query nào* đáng sửa, đo cho đúng bằng `pg_stat_statements` và `pgbench`, và vì sao tăng pool lại làm mọi thứ chậm hơn. Sau đó là hết phần lõi L3, sang [L4 · DDL và Migration](../6-operations/01-ddl-and-migrations.md).

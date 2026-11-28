# 03 — NULL và logic ba giá trị

> `NULL` là nguyên nhân **số một** khiến query chạy thành công nhưng trả về kết quả sai.
>
> Đó là điều làm nó nguy hiểm: không có thông báo lỗi, không có cảnh báo. Query chạy, ra số, và số đó sai. Báo cáo thiếu mất vài nghìn khách hàng và không ai biết cho tới khi kế toán không khớp sổ.
>
> Module này dài hơn bạn tưởng cho một chủ đề nghe có vẻ đơn giản. Lý do: `NULL` len lỏi vào **mọi** ngóc ngách của SQL với hành vi khác nhau ở từng chỗ.

**Điều kiện:** [module 02](./02-logical-query-processing.md) · [DB thực hành](../labs/01-setup.md)

---

## Mục lục

1. [Overview — NULL nghĩa là gì](#1-overview--null-nghĩa-là-gì)
2. [Mental model — cái hộp đóng kín](#2-mental-model--cái-hộp-đóng-kín)
3. [Logic ba giá trị](#3-logic-ba-giá-trị)
4. [NULL trong mười ngữ cảnh](#4-null-trong-mười-ngữ-cảnh)
5. [Cái bẫy NOT IN](#5-cái-bẫy-not-in)
6. [Công cụ xử lý NULL](#6-công-cụ-xử-lý-null)
7. [Thiết kế: khi nào cho phép NULL](#7-thiết-kế-khi-nào-cho-phép-null)
8. [Trade-offs](#8-trade-offs)
9. [Bài tập](#9-bài-tập)

---

## 1. Overview — NULL nghĩa là gì

### Định nghĩa

> **`NULL` không phải là "rỗng". `NULL` là "KHÔNG BIẾT".**

Phân biệt này là toàn bộ nội dung module. Ba giá trị hoàn toàn khác nhau:

| Giá trị | Nghĩa | Ví dụ trong `customers.city` |
| --- | --- | --- |
| `'Hà Nội'` | Biết, và là Hà Nội | Khách đã khai địa chỉ |
| `''` (chuỗi rỗng) | Biết, và là rỗng | Khách cố ý để trống |
| `NULL` | **Không biết** | Khách chưa từng được hỏi |

Trong DB thực hành, 5.000 khách hàng có `city IS NULL`. Điều đó **không** nghĩa là họ không có thành phố — nghĩa là ta **không biết** thành phố của họ.

### Vì sao "không biết" phá vỡ logic thông thường

Trong logic thông thường, mọi mệnh đề là đúng hoặc sai. Nhưng:

> *"Thành phố của khách hàng #10 có phải Hà Nội không?"*

Nếu ta không biết thành phố của họ, câu trả lời **không phải** "đúng", cũng **không phải** "sai". Nó là **"không biết"**.

SQL phải biểu diễn trạng thái thứ ba đó. Kết quả: **logic ba giá trị** (three-valued logic, 3VL), và mọi hành vi kỳ lạ của `NULL` đều suy ra từ đây.

### Chứng minh vấn đề trong 10 giây

```sql
SELECT count(*) FROM customers;                        -- 50000
SELECT count(*) FROM customers WHERE city = 'Hà Nội';  -- A
SELECT count(*) FROM customers WHERE city <> 'Hà Nội'; -- B
```

Cộng A + B. **Không bằng 50000.** Thiếu đúng 5.000 — số khách hàng có `city IS NULL`.

Cả hai điều kiện đều **loại bỏ** họ, vì với người không biết thành phố thì "là Hà Nội" và "không phải Hà Nội" đều là *không biết*, và `WHERE` chỉ giữ lại `TRUE`.

> **Đây là loại bug nguy hiểm nhất trong SQL:** không lỗi, không cảnh báo, chỉ là kết quả thiếu. Nếu đây là báo cáo doanh thu theo thành phố, bạn vừa làm mất 10% doanh thu khỏi báo cáo.

**⏸️ THỰC HÀNH 1.1** — đừng tin, hãy tự đo:

```sql
SELECT
  (SELECT count(*) FROM customers)                          AS tong,
  (SELECT count(*) FROM customers WHERE city =  'Hà Nội')   AS la_hn,
  (SELECT count(*) FROM customers WHERE city <> 'Hà Nội')   AS khong_hn,
  (SELECT count(*) FROM customers WHERE city IS NULL)       AS khong_biet;
```

→ **Kiểm:** `la_hn + khong_hn` có bằng `tong` không? Thiếu đúng bằng `khong_biet` chứ? · **Ghi nhớ con số này** — nó là 10% dữ liệu biến mất khỏi báo cáo.


---

## 2. Mental model — cái hộp đóng kín

Hãy hình dung `NULL` là **một cái hộp đóng kín mà bạn không được mở**.

Bên trong có thể là bất cứ thứ gì. Bạn không biết.

Giờ áp mental model này vào từng câu hỏi:

| Câu hỏi | Suy nghĩ | Kết quả |
| --- | --- | --- |
| Hộp này có chứa số 5 không? | Không mở được thì không biết | `NULL` |
| Hộp này có bằng hộp kia không? | Cả hai đều đóng → không biết | `NULL` |
| Hộp này + 10 bằng bao nhiêu? | Không biết trong hộp có gì → không biết tổng | `NULL` |
| Hộp này **có phải là hộp** không? | Cái này thì **biết chắc**! | `TRUE` |

Dòng cuối giải thích vì sao `IS NULL` hoạt động còn `= NULL` thì không:

```sql
SELECT NULL = NULL;      -- NULL  (hai hộp đóng, không so được)
SELECT NULL IS NULL;     -- true  (hỏi "có phải hộp đóng không" — trả lời được)
```

> **Quy tắc sống còn số 1:** so sánh với `NULL` **luôn** dùng `IS NULL` / `IS NOT NULL`. Không bao giờ dùng `=` hay `<>`.

---

## 3. Logic ba giá trị

### Ba giá trị chân lý

SQL có `TRUE`, `FALSE`, và `UNKNOWN` (thể hiện bằng `NULL`).

### Bảng chân lý — `AND`

| `AND` | TRUE | FALSE | NULL |
| --- | --- | --- | --- |
| **TRUE** | TRUE | FALSE | **NULL** |
| **FALSE** | FALSE | FALSE | **FALSE** ← |
| **NULL** | NULL | **FALSE** ← | NULL |

### Bảng chân lý — `OR`

| `OR` | TRUE | FALSE | NULL |
| --- | --- | --- | --- |
| **TRUE** | TRUE | TRUE | **TRUE** ← |
| **FALSE** | TRUE | FALSE | **NULL** |
| **NULL** | **TRUE** ← | NULL | NULL |

### `NOT`

| `NOT TRUE` | `NOT FALSE` | `NOT NULL` |
| --- | --- | --- |
| FALSE | TRUE | **NULL** |

### Hai ô đáng nhớ nhất

Các ô có dấu ← là chỗ `NULL` **không** lan truyền:

```sql
SELECT FALSE AND NULL;   -- false, KHÔNG phải null
SELECT TRUE  OR  NULL;   -- true,  KHÔNG phải null
```

**Vì sao:** `FALSE AND <bất cứ gì>` luôn là `FALSE` — không cần biết vế kia. Tương tự `TRUE OR <bất cứ gì>` luôn `TRUE`. Logic vẫn kết luận được dù có một ẩn số.

Đây gọi là **short-circuit ngữ nghĩa**, và nó hữu ích thật:

**⏸️ THỰC HÀNH 3.1** — kiểm chứng bảng chân lý bằng chính PostgreSQL:

```sql
SELECT TRUE AND NULL AS t_and, FALSE AND NULL AS f_and,
       TRUE OR  NULL AS t_or,  FALSE OR  NULL AS f_or,
       NOT NULL      AS not_null;
```

→ **Phải thấy:** `f_and = false` và `t_or = true` (hai ô KHÔNG lan truyền), ba ô còn lại là `NULL`. · Nếu bạn đoán sai ô nào → đọc lại đúng bảng đó.


```sql
-- city là NULL → vế trái là NULL (không biết), không phải FALSE.
-- Nếu vế phải FALSE (khách tạo trước 2025) → NULL AND FALSE = FALSE: kết luận được.
-- Nếu vế phải TRUE → NULL AND TRUE = NULL: vẫn "không biết", và WHERE loại hàng đó.
WHERE city = 'Hà Nội' AND created_at > '2025-01-01'
```

### Luật vàng của `WHERE`

> **`WHERE` chỉ giữ lại hàng cho `TRUE`.** Hàng cho `FALSE` **và** hàng cho `NULL` đều bị loại.

Câu này giải thích toàn bộ mục 1. `WHERE` không phân biệt "sai" với "không biết" — cả hai đều bị bỏ.

Tương tự với `ON` của JOIN, và với `HAVING`.

---

## 4. NULL trong mười ngữ cảnh

Đây là phần tra cứu quan trọng nhất. `NULL` hành xử **khác nhau** ở từng chỗ — và vài chỗ **mâu thuẫn** với nhau.

### ① Trong biểu thức số học và chuỗi — lan truyền

```sql
SELECT 5 + NULL;              -- NULL
SELECT 'abc' || NULL;         -- NULL  ← bẫy khi nối chuỗi!
SELECT NULL * 0;              -- NULL  (không phải 0!)
```

Ứng dụng thực tế — bẫy khi ghép tên:

```sql
-- Nếu bất kỳ phần nào NULL, kết quả toàn bộ là NULL
SELECT full_name || ', ' || city FROM customers LIMIT 5;
-- → 5.000 khách hàng cho NULL thay vì chỉ thiếu thành phố

-- Sửa:
SELECT full_name || COALESCE(', ' || city, '') FROM customers LIMIT 5;
```

> Mẹo hay: `COALESCE(', ' || city, '')` tự động bỏ luôn cả dấu phẩy khi `city` là NULL — vì `', ' || NULL` cũng là `NULL`. Đây là cách dùng tính lan truyền **có lợi** cho mình.

### ② Trong `WHERE` — bị loại

Đã nói ở mục 3. Kiểm chứng:

```sql
SELECT count(*) FROM customers WHERE city = 'Hà Nội'
                                  OR city <> 'Hà Nội';   -- vẫn thiếu 5.000
SELECT count(*) FROM customers WHERE city = 'Hà Nội'
                                  OR city <> 'Hà Nội'
                                  OR city IS NULL;        -- giờ mới đủ 50.000
```

### ③ Trong hàm tổng hợp — **bị bỏ qua**, trừ `count(*)`

```sql
SELECT count(*)        FROM customers;   -- 50000  (đếm HÀNG)
SELECT count(city)     FROM customers;   -- 45000  (đếm GIÁ TRỊ không NULL)
SELECT count(DISTINCT city) FROM customers;  -- 5     (5 thành phố)
```

Quy tắc: **mọi hàm tổng hợp bỏ qua `NULL`**, chỉ `count(*)` đếm hàng.

**⏸️ THỰC HÀNH 4.1** — thấy tận mắt sự khác biệt:

```sql
SELECT count(*) AS moi_hang, count(comment) AS co_nhan_xet,
       count(*) - count(comment) AS thieu_nhan_xet
FROM reviews;
```

→ **Phải thấy:** `moi_hang = 80000`, `co_nhan_xet = 60000`, `thieu_nhan_xet = 20000` (đúng 25%). · **Ý nghĩa:** mọi hàm tổng hợp khác trên cột `comment` (`avg`, `sum`, `max`...) cũng bỏ qua 20.000 NULL đó theo cách y hệt — và đó có thể là điều bạn muốn, hoặc không.


Hệ quả tinh tế với `avg` — câu hỏi: *"nhận xét trung bình dài bao nhiêu ký tự?"*

```sql
SELECT round(avg(length(comment)), 2) FROM reviews;              -- 16.86
-- length(NULL) là NULL → chia cho 60.000 review CÓ nhận xét
```

Nếu bạn muốn coi "không viết nhận xét" là 0 ký tự thì phải nói rõ:

```sql
SELECT round(avg(COALESCE(length(comment), 0)), 2) FROM reviews; -- 12.65, ý nghĩa KHÁC hẳn
```

Hai câu trên trả về số khác nhau và **cả hai đều có thể đúng** — tùy nghiệp vụ. Câu hỏi bạn phải tự trả lời: *"review không có nhận xét có được tính vào mẫu số không?"*

> `reviews.rating` trong DB thực hành là `NOT NULL`, nên `avg(rating)` không gặp chuyện này. Đó chính là lý do nên khai `NOT NULL` cho cột nào không có trạng thái "không biết" (mục 7).

Bẫy đặc biệt với `sum`:

```sql
SELECT sum(length(comment)) FROM reviews WHERE comment IS NULL;   -- NULL, không phải 0!
```

`sum` trên tập rỗng trả `NULL`. Nếu code ứng dụng kỳ vọng số, nó sẽ lỗi. Dùng `COALESCE(sum(x), 0)`.

### ④ Trong `GROUP BY` — **các NULL gom chung một nhóm**

```sql
SELECT city, count(*) FROM customers GROUP BY city ORDER BY count(*) DESC;
```

Kết quả có **một** hàng với `city` là `NULL`, gom cả 5.000 khách.

> ⚠️ **Đây là chỗ SQL tự mâu thuẫn.** Ở `WHERE`, `NULL = NULL` cho `NULL` (không bằng nhau). Nhưng ở `GROUP BY`, mọi `NULL` lại được coi là **giống nhau** và gom chung.
>
> Không có cách giải thích logic nào cho sự khác biệt này — nó là quyết định thực dụng của chuẩn SQL, vì gom nhóm mà mỗi `NULL` một nhóm riêng thì vô dụng.
>
> Nhớ nó như một **ngoại lệ phải học thuộc**. `DISTINCT` cũng hành xử như `GROUP BY`.

### ⑤ Trong `ORDER BY` — cần biết mặc định

PostgreSQL coi `NULL` là **lớn nhất**:

```sql
ORDER BY city ASC         -- ⇒ NULLS LAST  (NULL ở cuối)
ORDER BY city DESC        -- ⇒ NULLS FIRST (NULL ở đầu)
```

Điều khiển tường minh:

```sql
SELECT city FROM customers ORDER BY city ASC NULLS FIRST;
```

> Chi tiết này quan trọng cho **index**: index `(city)` mặc định lưu theo `ASC NULLS LAST`. Nó phục vụ được `ORDER BY city ASC` (đọc xuôi) và cả `ORDER BY city DESC` (đọc **ngược**, plan ghi `Index Scan Backward`) — vì đọc ngược thì `NULLS LAST` thành `NULLS FIRST`, đúng mặc định của `DESC`. Chỉ hai kiểu **trộn** — `ASC NULLS FIRST` và `DESC NULLS LAST` — là không khớp chiều nào, plan phải thêm node `Sort`. Cần chúng thường xuyên thì tạo index khai rõ: `CREATE INDEX ... ON customers (city NULLS FIRST)`. Sẽ gặp lại ở [track Performance](../5-performance/01-indexing-and-explain.md).

### ⑥ Trong `UNIQUE` — cho phép nhiều NULL

```sql
CREATE TABLE t (code text UNIQUE);
INSERT INTO t VALUES (NULL), (NULL), (NULL);   -- ✅ cả 3 đều vào được!
```

Vì `NULL <> NULL`, nên chúng "không trùng nhau". Từ PostgreSQL 15 có thể đổi:

```sql
UNIQUE NULLS NOT DISTINCT (code)    -- giờ chỉ 1 NULL được phép
```

Nhưng thường thứ bạn thật sự cần là `NOT NULL UNIQUE`.

### ⑦ Trong `CHECK` — **NULL được coi là PASS**

```sql
CHECK (price > 0)
```

Constraint này **không** chặn `price = NULL`. Vì `NULL > 0` cho `NULL`, mà `CHECK` chỉ từ chối khi biểu thức cho `FALSE`.

> **Đây là lỗi thiết kế cực phổ biến.** Muốn chặn cả hai, cần `NOT NULL` riêng:
> ```sql
> price numeric NOT NULL CHECK (price > 0)
> ```

### ⑧ Trong `JOIN` — không khớp

```sql
-- order_items.sku_id có thể NULL (ON DELETE SET NULL)
SELECT count(*) FROM order_items;                                    -- ~750.000
SELECT count(*) FROM order_items oi JOIN skus s ON s.id = oi.sku_id; -- ít hơn
```

Hàng có `sku_id IS NULL` **không** khớp với bất kỳ SKU nào. (`skus.id` là khóa chính nên không thể NULL; nhưng kể cả khi ghép hai cột cùng nullable, `NULL = NULL` cho `NULL` nên hai NULL cũng không khớp nhau.) Đây là hành vi đúng, nhưng nếu bạn đang tính doanh thu thì vừa mất dữ liệu.

### ⑨ Trong `LEFT JOIN` — NULL do JOIN sinh ra

`LEFT JOIN` giữ **mọi** hàng bảng bên trái, kể cả hàng không khớp bảng bên phải — khi đó các cột bên phải được điền `NULL`. (Đã xem trước ở [module 00](./00-sql-basics.md#12-xem-trước-group-by-countsum-và-join); học kỹ ở [module 04](./04-joins-from-first-principles.md).)

Điểm cần phân biệt: `NULL` trong kết quả `LEFT JOIN` có thể có **hai nguồn gốc khác nhau**:

```sql
SELECT p.id, r.comment
FROM products p LEFT JOIN reviews r ON r.product_id = p.id;
```

`r.comment IS NULL` nghĩa là:
- Sản phẩm **không có review nào** (NULL do LEFT JOIN sinh ra), **hoặc**
- Có review nhưng khách không viết nhận xét (NULL có sẵn trong bảng)

Hai trường hợp khác hẳn nhau về nghiệp vụ. Phân biệt bằng cách kiểm tra một cột `NOT NULL` của bảng phải (ở đây là `r.id`, khóa chính):

```sql
SELECT CASE WHEN r.id IS NULL      THEN 'chưa có review'
            WHEN r.comment IS NULL THEN 'có review, không viết nhận xét'
            ELSE 'có nhận xét' END AS loai,
       count(*)
FROM products p LEFT JOIN reviews r ON r.product_id = p.id
GROUP BY 1;
```

Trên DB thực hành: `có nhận xét` **60.000** · `có review, không viết nhận xét` **20.000** · không có nhóm `chưa có review`, vì sản phẩm nào cũng có đúng 4 review. Số 0 đó là đúng, không phải bạn viết sai — nhánh `r.id IS NULL` vẫn phải có, vì dữ liệu thật sẽ có sản phẩm mới chưa ai đánh giá.

### ⑩ Trong `IN` và `NOT IN` — xem mục 5 riêng

Đây là cái bẫy lớn nhất, xứng đáng một mục riêng.

---

## 5. Cái bẫy NOT IN

### Hiện tượng

```sql
-- Tìm SKU CHƯA từng được bán
SELECT count(*) FROM skus
WHERE id NOT IN (SELECT sku_id FROM order_items);
```

Câu này trả về **0**. Luôn luôn — kể cả khi DB thực hành có đúng **10.000 SKU chưa từng được bán**.

### Vì sao

`order_items.sku_id` có thể là `NULL`. Giả sử danh sách con là `(1, 2, NULL)`. Khi đó:

```sql
id NOT IN (1, 2, NULL)
```

được SQL mở rộng thành:

```sql
id <> 1 AND id <> 2 AND id <> NULL
```

Vế cuối **luôn** cho `NULL`. Và theo bảng chân lý `AND`:

- Nếu `id = 1` → `FALSE AND ... ` → `FALSE` ✓ (loại đúng)
- Nếu `id = 99` → `TRUE AND TRUE AND NULL` → **`NULL`** ✗ (bị loại oan!)

Kết quả: **không hàng nào cho `TRUE`**, nên `NOT IN` trả về rỗng.

> **Quy tắc sống còn số 2:** chỉ cần **một** `NULL` trong danh sách `NOT IN` là toàn bộ kết quả thành rỗng.

**⏸️ THỰC HÀNH 5.1** — tự tạo ra bug này, đây là mốc quan trọng nhất module.

> ⚠️ **Gõ dòng `SET work_mem` trước.** Với `work_mem` mặc định (4 MB), câu `NOT IN` đầu tiên chạy **nhiều phút**. Lý do: `NOT IN (subquery)` chỉ nhanh khi PostgreSQL dựng được một bảng băm chứa toàn bộ 750.000 `sku_id` trong `work_mem` — plan ghi `hashed SubPlan`. Không đủ chỗ, nó dùng `SubPlan` thường: với **mỗi** SKU, duyệt lại cả danh sách 750.000 giá trị từ đầu. Trên máy kiểm chứng, ngưỡng chuyển nằm giữa 10 MB và 12 MB; 16 MB là đủ an toàn. Đây là "vách đá hiệu năng" của `NOT IN`, giải thích kỹ ở [Thuật toán JOIN mục 7](../3-engine-internals/03-join-algorithms.md#7-semi-join-anti-join-và-vách-đá-của-not-in). Muốn tự thấy plan chậm mà không phải chờ: chỉ chạy `EXPLAIN` (không `ANALYZE`) trước khi `SET`.

```sql
SET work_mem = '16MB';    -- chỉ trong phiên psql này

SELECT count(*) AS not_in_result
FROM skus WHERE id NOT IN (SELECT sku_id FROM order_items);

SELECT count(*) AS co_bao_nhieu_null FROM order_items WHERE sku_id IS NULL;

SELECT count(*) AS not_exists_result FROM skus s
WHERE NOT EXISTS (SELECT 1 FROM order_items oi WHERE oi.sku_id = s.id);
```

→ **Phải thấy chính xác:** `not_in_result = 0` · `co_bao_nhieu_null = 5474` · `not_exists_result = 10000`, mỗi câu dưới một giây.
→ **Ý nghĩa:** câu 1 sai — và nó sai **im lặng**. 10.000 SKU chưa bán bị nuốt mất chỉ vì 5.474 dòng có `sku_id` NULL.

Giữ nguyên `work_mem = '16MB'` cho tới hết mục 5 (cách sửa (a) bên dưới cũng là `NOT IN`). Xong thì `RESET work_mem;`.


### `IN` thì sao?

`IN` **không** bị bẫy này nghiêm trọng bằng:

```sql
id IN (1, 2, NULL)   →   id = 1 OR id = 2 OR id = NULL
```

Nếu `id = 1` → `TRUE OR ...` → `TRUE` ✓ (theo bảng chân lý `OR`)
Nếu `id = 99` → `FALSE OR FALSE OR NULL` → `NULL` → bị loại

Nên `IN` vẫn tìm đúng hàng khớp; chỉ là hàng không khớp bị loại "vì không biết" thay vì "vì sai" — kết quả cuối cùng giống nhau.

### Ba cách sửa

```sql
-- a) Loại NULL ra khỏi subquery — sửa tối thiểu
SELECT count(*) FROM skus
WHERE id NOT IN (SELECT sku_id FROM order_items WHERE sku_id IS NOT NULL);

-- b) NOT EXISTS — ⭐ khuyến nghị
SELECT count(*) FROM skus s
WHERE NOT EXISTS (SELECT 1 FROM order_items oi WHERE oi.sku_id = s.id);

-- c) LEFT JOIN ... IS NULL — mẫu anti-join cổ điển
SELECT count(*) FROM skus s
LEFT JOIN order_items oi ON oi.sku_id = s.id
WHERE oi.id IS NULL;

-- Cả ba đều trả về 10000.
```

### Vì sao khuyến nghị `NOT EXISTS`

| | `NOT IN` | `NOT EXISTS` | `LEFT JOIN ... IS NULL` |
| --- | --- | --- | --- |
| An toàn với NULL | ❌ **Sai âm thầm** | ✅ | ✅ |
| Hiệu năng | Thường kém nhất | ✅ Thường tốt nhất | Tốt |
| Ý định rõ ràng | Vừa | ✅ Rõ nhất | Phải đọc kỹ mới hiểu |

`NOT EXISTS` dùng ngữ nghĩa **tồn tại**, không dùng so sánh bằng — nên `NULL` không ảnh hưởng. PostgreSQL cũng thường tối ưu nó thành *anti-join* rất hiệu quả.

> **Thói quen nên hình thành ngay:** mặc định dùng `NOT EXISTS`. Chỉ dùng `NOT IN` khi danh sách là hằng số bạn tự viết và chắc chắn không có `NULL`.

---

## 6. Công cụ xử lý NULL

### `COALESCE` — lấy giá trị đầu tiên khác NULL

```sql
SELECT COALESCE(city, 'Chưa cập nhật') FROM customers;
SELECT COALESCE(a, b, c, 'mặc định');          -- nhận nhiều tham số
SELECT COALESCE(sum(total_amount), 0) FROM orders WHERE shop_id = 99999;
```

Dùng nhiều nhất ở hai chỗ: hiển thị cho người dùng, và đảm bảo hàm tổng hợp trả về số thay vì `NULL`.

### `NULLIF` — biến một giá trị thành NULL

```sql
SELECT NULLIF(city, '');      -- chuỗi rỗng → NULL, chuẩn hóa dữ liệu bẩn
```

Công dụng quan trọng nhất: **chống chia cho 0**.

```sql
-- Tỷ lệ hủy của một shop KHÔNG tồn tại → WHERE lọc ra 0 đơn → count(*) = 0
-- ❌ ERROR: division by zero
SELECT count(*) FILTER (WHERE status = 'cancelled') * 100.0 / count(*)
FROM orders WHERE shop_id = 99999;

-- ✅ An toàn: mẫu số 0 → NULL → kết quả NULL thay vì lỗi
SELECT count(*) FILTER (WHERE status = 'cancelled') * 100.0 / nullif(count(*), 0)
FROM orders WHERE shop_id = 99999;
```

Bỏ `WHERE shop_id = 99999` thì cả hai câu đều chạy và ra **4.0** — lỗi chỉ nổ ra khi bộ lọc trả về rỗng. Đó chính là lý do nó nguy hiểm: chạy tốt hàng tháng trời, rồi sập vào ngày đầu tiên có một shop mới chưa có đơn.

> **Thói quen nên hình thành:** mọi phép chia trong SQL đều bọc mẫu số bằng `nullif(x, 0)`. Nó biến một lỗi runtime thành một giá trị `NULL` xử lý được.

### `IS DISTINCT FROM` — so sánh coi NULL như một giá trị

```sql
SELECT NULL =  NULL;                    -- NULL
SELECT NULL IS NOT DISTINCT FROM NULL;  -- true   ← "giống nhau"
SELECT 1    IS DISTINCT FROM NULL;      -- true   ← "khác nhau"
```

Cực hữu ích khi so sánh hai cột nullable:

```sql
-- Tìm hàng có giá trị THAY ĐỔI, kể cả khi một bên là NULL
WHERE new_city IS DISTINCT FROM old_city
```

Với `<>` thường, hàng có `old_city IS NULL` sẽ bị bỏ sót — dù rõ ràng giá trị đã đổi.

Đây cũng là toán tử dùng trong trigger `updated_at` ở [doc migration](../6-operations/01-ddl-and-migrations.md#6-trigger-updated_at-và-những-thứ-constraint-không-làm-được): `WHEN (OLD.* IS DISTINCT FROM NEW.*)`.

### `FILTER` — đếm có điều kiện, an toàn với NULL

```sql
SELECT
  count(*)                                  AS tong,
  count(*) FILTER (WHERE city IS NULL)      AS thieu_thanh_pho,
  count(*) FILTER (WHERE city = 'Hà Nội')   AS ha_noi
FROM customers;
```

Gọn và rõ ý hơn `sum(CASE WHEN ... THEN 1 ELSE 0 END)`. Cả hai cách đều tính mọi cột trong **một** lần quét bảng; khác biệt là ở chỗ dễ đọc, không phải tốc độ. So với viết ba câu `count(*) ... WHERE ...` riêng thì cả hai đều đỡ hai lần quét.

---

## 7. Thiết kế: khi nào cho phép NULL

Phần này quan trọng hơn cú pháp — nó quyết định bạn có phải đối mặt với `NULL` hay không.

### Nguyên tắc: mặc định `NOT NULL`

Mỗi cột nullable là **một nhánh `if` nữa trong code, vĩnh viễn**. Câu hỏi phải trả lời cho từng cột:

> ***"KHÔNG BIẾT có phải một trạng thái nghiệp vụ hợp lệ của cột này không?"***

| Cột | Nullable? | Lý do |
| --- | --- | --- |
| `customers.email` | `NOT NULL` | Không có email thì không phải khách hàng |
| `customers.city` | `NULL` được | Khách chưa cung cấp — "không biết" là thật |
| `products.deleted_at` | `NULL` được | ⭐ `NULL` = chưa xóa. Đây là cách dùng `NULL` **đúng đắn nhất**: biểu diễn "sự kiện chưa xảy ra" |
| `orders.total_amount` | `NOT NULL` | Đơn không có tổng tiền là dữ liệu hỏng |
| `order_items.sku_id` | `NULL` được | SKU đã bị xóa, nhưng dòng đơn vẫn còn snapshot |

### `NULL` hay chuỗi rỗng — chọn một và nhất quán

Đây là quyết định phải làm **một lần cho cả schema**:

```sql
phone text NULL                      -- "chưa có" = NULL
phone text NOT NULL DEFAULT ''       -- "chưa có" = ''
```

Cả hai đều chấp nhận được. **Điều tệ nhất là trộn cả hai** — lúc đó mọi query phải viết:

```sql
WHERE phone IS NOT NULL AND phone <> ''    -- xấu, và dễ quên một vế
```

> **Khuyến nghị:** dùng `NULL` cho "chưa biết", và thêm `CHECK (phone <> '')` để chặn chuỗi rỗng lọt vào. Vậy là chỉ còn **một** cách biểu diễn "không có".

### Ba dấu hiệu bạn đang lạm dụng NULL

| Dấu hiệu | Vấn đề thật |
| --- | --- |
| Một bảng có > 1/3 số cột nullable | Có thể đang gộp 2–3 thực thể vào một bảng |
| `NULL` mang **nhiều nghĩa** khác nhau ở cùng một cột | Cần tách thành cột trạng thái riêng |
| Phải `COALESCE` cùng một cột ở **mọi** query | Cột đó nên `NOT NULL DEFAULT` |

Dấu hiệu thứ hai đáng giải thích thêm. Ví dụ `discount_amount IS NULL` có thể nghĩa là "chưa tính", "không áp dụng", hoặc "tính rồi và bằng 0" — ba nghĩa khác nhau nén vào một trạng thái. Cách sửa: thêm cột `discount_status`, và để `discount_amount NOT NULL DEFAULT 0`.

---

## 8. Trade-offs

| `NULL` cho bạn | Cái giá |
| --- | --- |
| Biểu diễn được "chưa biết" — trạng thái có thật trong đời | Logic ba giá trị: mọi điều kiện phải nghĩ thêm một nhánh |
| Không phải bịa giá trị giả (`-1`, `'N/A'`, `'1900-01-01'`) | Query sai **âm thầm**, không có lỗi để bắt |
| `deleted_at IS NULL` — mẫu xóa mềm rất gọn | `NOT IN`, `CHECK`, `UNIQUE` đều có hành vi bất ngờ |
| Tiết kiệm chỗ (PostgreSQL lưu NULL bằng bitmap) | Hành vi **không nhất quán** giữa `WHERE` và `GROUP BY` |

### Vì sao không bỏ hẳn NULL đi?

Một số người chủ trương `NOT NULL` toàn bộ, dùng giá trị canh gác (`-1`, `''`, `'9999-12-31'`).

**Cách đó có vấn đề riêng, và thường tệ hơn:**

- Giá trị canh gác lọt vào phép tính: `avg(rating)` với `-1` cho kết quả **sai** chứ không phải bỏ qua
- Mỗi người chọn một giá trị canh gác khác nhau → không nhất quán
- Không phân biệt được "chưa biết" với "biết và bằng giá trị đó"

> **Kết luận thực dụng:** dùng `NULL` khi "không biết" là trạng thái nghiệp vụ thật. Nhưng **giảm số lượng** cột nullable xuống mức tối thiểu, và **luôn** ý thức về nó khi viết query.

---

## 9. Bài tập

### Bài 1 — Bảng chân lý bằng tay ⭐

Đoán kết quả **trước**, rồi chạy:

```sql
SELECT NULL = NULL;                      -- ?
SELECT NULL <> NULL;                     -- ?
SELECT NULL IS NULL;                     -- ?
SELECT TRUE AND NULL;                    -- ?
SELECT FALSE AND NULL;                   -- ?
SELECT TRUE OR NULL;                     -- ?
SELECT FALSE OR NULL;                    -- ?
SELECT NOT NULL;                         -- ?
SELECT NULL IS NOT DISTINCT FROM NULL;   -- ?
SELECT 5 + NULL;                         -- ?
SELECT NULL * 0;                         -- ?
SELECT 'abc' || NULL;                    -- ?
SELECT COALESCE(NULL, NULL, 'x');        -- ?
SELECT NULLIF(5, 5);                     -- ?
```

Sai câu nào → quay lại mục 3 đọc lại đúng bảng đó.

<details><summary>Đáp án</summary>

| Biểu thức | Kết quả |
| --- | --- |
| `NULL = NULL`, `NULL <> NULL` | `NULL`, `NULL` |
| `NULL IS NULL` | `TRUE` |
| `TRUE AND NULL`, `FALSE AND NULL` | `NULL`, `FALSE` |
| `TRUE OR NULL`, `FALSE OR NULL` | `TRUE`, `NULL` |
| `NOT NULL` | `NULL` |
| `NULL IS NOT DISTINCT FROM NULL` | `TRUE` |
| `5 + NULL`, `NULL * 0`, `'abc' \|\| NULL` | `NULL` cả ba |
| `COALESCE(NULL, NULL, 'x')` | `x` |
| `NULLIF(5, 5)` | `NULL` |

</details>

### Bài 2 — Tự tạo bug NOT IN ⭐⭐

```sql
SET work_mem = '16MB';   -- BẮT BUỘC, xem cảnh báo ở thực hành 5.1

-- 1. Đếm SKU chưa từng bán, bằng NOT IN
SELECT count(*) FROM skus WHERE id NOT IN (SELECT sku_id FROM order_items);

-- 2. Đếm lại bằng NOT EXISTS
-- 3. Đếm lại bằng LEFT JOIN ... IS NULL
-- 4. So ba kết quả. Cái nào đúng?
-- 5. Chứng minh nguyên nhân:
SELECT count(*) FROM order_items WHERE sku_id IS NULL;
```

Rồi **sửa** câu 1 bằng cách thêm `WHERE sku_id IS NOT NULL` và xác nhận nó khớp với câu 2 và 3.

Cuối cùng: `EXPLAIN (ANALYZE)` cả ba phiên bản (vẫn với `work_mem = '16MB'`). Cái nào nhanh nhất? **Giải thích vì sao.** Rồi `RESET work_mem;` và chỉ chạy `EXPLAIN` (không `ANALYZE`) câu `NOT IN`: dòng `Filter:` còn chữ `hashed` không? Đó là lý do thứ hai — ngoài NULL — để tránh `NOT IN` với subquery.

> Bài này là bài quan trọng nhất module. Nếu bạn tự tay tạo ra bug này một lần, bạn sẽ không bao giờ mắc lại trong công việc thật.

<details><summary>Đáp án</summary>

`NOT IN` gốc trả **0** vì subquery chứa `NULL`. SKU không có mã khớp vẫn cho `UNKNOWN`, nên `WHERE` loại mất. Ba câu sau đều trả **10.000** trên seed.

```sql
SELECT count(*) FROM skus s
WHERE s.id NOT IN (SELECT sku_id FROM order_items WHERE sku_id IS NOT NULL);

SELECT count(*) FROM skus s
WHERE NOT EXISTS (SELECT 1 FROM order_items oi WHERE oi.sku_id = s.id);

SELECT count(*) FROM skus s
LEFT JOIN order_items oi ON oi.sku_id = s.id
WHERE oi.id IS NULL;
```

Kiểm tra `hashed SubPlan` ở `NOT IN` và các node anti-join ở hai bản còn lại. Mức `work_mem`, thống kê và kích thước đầu vào quyết định plan, nên báo cáo thời gian đo ở môi trường của bạn.

</details>

### Bài 3 — Kiểm chứng NULL trong aggregate

```sql
SELECT
  count(*)                AS a,
  count(city)             AS b,
  count(DISTINCT city)    AS c
FROM customers;
```

Trả lời: `a - b` bằng bao nhiêu, và con số đó là gì về mặt nghiệp vụ?

Rồi với `reviews.comment` (~25% NULL), tính:
- Số review có nhận xét
- Tỷ lệ % review có nhận xét (nhớ `nullif`!)
- Điểm trung bình của **những review có nhận xét** so với **những review không có**

Câu cuối có phát hiện gì thú vị không?

<details><summary>Đáp án</summary>

`a - b` = **5.000** (khách chưa rõ thành phố) · có nhận xét **60.000** · tỷ lệ **75.00%** · điểm trung bình **3.00** ở cả hai nhóm. Phát hiện: việc có viết nhận xét hay không chẳng liên quan gì tới điểm — trên DB thực hành, cả hai đều được sinh độc lập theo một công thức cố định. Dữ liệu thật hiếm khi "sạch" như vậy.

</details>

### Bài 4 — Mâu thuẫn GROUP BY vs WHERE

```sql
-- a) GROUP BY gom mọi NULL vào một nhóm?
SELECT city, count(*) FROM customers GROUP BY city ORDER BY 2 DESC;

-- b) Nhưng NULL = NULL lại là NULL. Chứng minh:
SELECT count(*) FROM customers a JOIN customers b
  ON a.city = b.city AND a.id < b.id AND a.city IS NULL;
```

Câu (b) trả về 0 dù có 5.000 khách hàng cùng `city IS NULL`. **Giải thích sự bất nhất này** và nói rõ ở mỗi chỗ SQL đang dùng ngữ nghĩa nào.

<details><summary>Đáp án</summary>

`GROUP BY` đưa các giá trị thành phố chưa biết vào cùng một nhóm. Điều kiện `ON` chỉ nhận `TRUE` nên `a.city = b.city` không ghép hai giá trị `NULL`. Nếu nghiệp vụ cần coi hai thành phố chưa khai là khớp, dùng `a.city IS NOT DISTINCT FROM b.city`. Với điều kiện `a.id < b.id` giữ nguyên, 5.000 khách chưa khai tạo 12.497.500 cặp.

</details>

### Bài 5 — Bẫy CHECK

```sql
CREATE TABLE null_check_demo (id int, price numeric CHECK (price > 0));
INSERT INTO null_check_demo VALUES (1, 100);    -- ?
INSERT INTO null_check_demo VALUES (2, -5);     -- ?
INSERT INTO null_check_demo VALUES (3, NULL);   -- ? ← đoán trước!
```

Dòng 3 vào được hay bị chặn? Sửa bảng để chặn cả ba trường hợp sai.

<details><summary>Đáp án</summary>

Dòng 1 vào được. Dòng 2 vi phạm `CHECK`. Dòng 3 vào được vì `NULL > 0` là `UNKNOWN` và `CHECK` chỉ từ chối `FALSE`. Nếu đã chèn các dòng thử, xử lý hàng có giá thiếu trước khi siết ràng buộc. Bảng mới dùng cả hai điều kiện:

```sql
CREATE TEMP TABLE null_check_fixed (
    id int,
    price numeric NOT NULL CHECK (price > 0)
);
```

</details>

### Bài 6 — Sửa một báo cáo sai

Câu này **trông đúng nhưng cho kết quả sai**:

```sql
SELECT c.city, count(*) AS so_don, sum(o.total_amount) AS doanh_thu
FROM orders o JOIN customers c ON c.id = o.customer_id
WHERE c.city <> 'Hà Nội'
GROUP BY c.city;
```

1. Nó bỏ sót gì? Bỏ sót bao nhiêu đơn?
2. Sửa lại cho đúng (có **hai** cách hiểu "không phải Hà Nội" — chọn và nói rõ bạn chọn cách nào)
3. Thêm một hàng tổng hợp cho nhóm "chưa rõ thành phố"

<details><summary>Đáp án</summary>

① Câu gốc ra 4 thành phố × **60.000** đơn = 240.000 đơn, bỏ sót **30.000** đơn của 5.000 khách có `city IS NULL` (mỗi khách 6 đơn). ② Nếu hiểu "không phải Hà Nội" là "không **biết chắc** là Hà Nội" thì dùng `IS DISTINCT FROM` hoặc thêm `OR c.city IS NULL`: tổng **270.000** đơn. ③ Hàng của nhóm NULL: **30.000** đơn, tổng giá trị đơn **495.806.040.000**. Gợi ý: `coalesce(c.city, 'Chưa rõ')` ở `SELECT` để hàng đó có nhãn dễ đọc.

```sql
SELECT coalesce(c.city, 'Chưa rõ') AS city,
       count(*) AS so_don,
       sum(o.total_amount) AS doanh_thu
FROM orders o JOIN customers c ON c.id = o.customer_id
WHERE c.city IS DISTINCT FROM 'Hà Nội'
GROUP BY c.city;
```

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được `NULL` nghĩa là "không biết", không phải "rỗng"
- [ ] Đọc thuộc hai ô đặc biệt: `FALSE AND NULL` và `TRUE OR NULL`
- [ ] Nói được luật vàng của `WHERE` (chỉ giữ `TRUE`)
- [ ] Biết `NULL` bị bỏ qua ở aggregate nhưng gom chung ở `GROUP BY` — và biết đó là **bất nhất của SQL**
- [ ] Giải thích được bẫy `NOT IN` bằng bảng chân lý `AND`
- [ ] Mặc định dùng `NOT EXISTS` thay `NOT IN`
- [ ] Biết `CHECK` **không** chặn `NULL`
- [ ] Dùng `nullif(x, 0)` cho mọi phép chia
- [ ] **Đã tự tạo ra bug `NOT IN` ở bài 2** và thấy nó trả về 0

---

**Tiếp theo:** [04 — JOIN từ nguyên lý](./04-joins-from-first-principles.md)

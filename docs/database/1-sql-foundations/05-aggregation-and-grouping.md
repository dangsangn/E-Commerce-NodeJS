# 05 — Gom nhóm và tổng hợp

> Aggregation là nơi SQL chuyển từ *"lấy dữ liệu"* sang *"trả lời câu hỏi"*. Mọi báo cáo, mọi dashboard, mọi chỉ số kinh doanh đều là một câu `GROUP BY`.
>
> Nó cũng là nơi **đơn vị dữ liệu thay đổi** giữa chừng câu query — và đó là nguồn gốc của mọi nhầm lẫn về nó.

**Điều kiện:** [module 02](./02-logical-query-processing.md) · [module 03](./03-null-and-three-valued-logic.md) · [module 04](./04-joins-from-first-principles.md)

---

## Mục lục

1. [Overview — aggregation làm gì](#1-overview--aggregation-làm-gì)
2. [Mental model — đơn vị dữ liệu thay đổi](#2-mental-model--đơn-vị-dữ-liệu-thay-đổi)
3. [Luật vàng của GROUP BY](#3-luật-vàng-của-group-by)
4. [Các hàm tổng hợp](#4-các-hàm-tổng-hợp)
5. [FILTER — đếm nhiều điều kiện trong một lượt](#5-filter--đếm-nhiều-điều-kiện-trong-một-lượt)
6. [GROUPING SETS, ROLLUP, CUBE](#6-grouping-sets-rollup-cube)
7. [Năm lỗi thường gặp](#7-năm-lỗi-thường-gặp)
8. [Trade-offs](#8-trade-offs)
9. [Bài tập](#9-bài-tập)

---

## 1. Overview — aggregation làm gì

### What

Aggregation **nén nhiều hàng thành một hàng**.

```
300.000 đơn hàng  ──GROUP BY shop_id──▶  200 hàng (mỗi shop một hàng)
```

### Why

Vì câu hỏi kinh doanh gần như không bao giờ hỏi về **một** hàng. Chúng hỏi về **tập hợp**:

- "Doanh thu tháng này?" → cộng nhiều đơn
- "Tỷ lệ hủy đơn theo shop?" → đếm và chia trong từng nhóm
- "Sản phẩm bán chạy nhất?" → cộng rồi xếp hạng

Không có aggregation, bạn phải tải toàn bộ dữ liệu về ứng dụng rồi tự cộng — đúng vấn đề mà [doc mental model](../2-data-modeling/01-mongo-to-relational.md) đã chỉ ra với MongoDB.

### Hai chế độ của aggregation

```sql
-- ① KHÔNG có GROUP BY → toàn bộ bảng là MỘT nhóm → trả về ĐÚNG 1 hàng
SELECT count(*), sum(total_amount), avg(total_amount) FROM orders;

-- ② CÓ GROUP BY → mỗi giá trị khác nhau là một nhóm
SELECT shop_id, count(*) FROM orders GROUP BY shop_id;
```

Chế độ ① hay bị quên. Nó luôn trả về **một** hàng, kể cả khi bảng rỗng:

```sql
SELECT count(*) FROM orders WHERE shop_id = 99999;   -- 0 (một hàng, giá trị 0)
SELECT sum(total_amount) FROM orders WHERE shop_id = 99999;   -- NULL! (một hàng)
```

> ⚠️ `count` trên tập rỗng trả **0**, nhưng `sum`/`avg`/`min`/`max` trả **`NULL`**. Nếu code ứng dụng kỳ vọng số, nó sẽ lỗi. Dùng `COALESCE(sum(x), 0)`.

**⏸️ THỰC HÀNH 1.1** — chạy và chú ý sự khác biệt:

```sql
SELECT count(*)               AS dem,
       sum(total_amount)      AS tong,
       avg(total_amount)      AS trung_binh,
       COALESCE(sum(total_amount), 0) AS tong_an_toan
FROM orders WHERE shop_id = 99999;
```

→ **Phải thấy:** `dem = 0` nhưng `tong` và `trung_binh` là **NULL** (hiện ra trống). · **Ý nghĩa:** nếu API của bạn trả thẳng `tong` cho frontend, nó nhận `null` thay vì `0`.


---

## 2. Mental model — đơn vị dữ liệu thay đổi

Đây là mental model quan trọng nhất của module.

```
TRƯỚC GROUP BY          │  SAU GROUP BY
────────────────────────┼──────────────────────────
Đơn vị = MỘT HÀNG       │  Đơn vị = MỘT NHÓM
                        │
Nói được:               │  Nói được:
  "đơn này 500k"        │    "shop này có 1.500 đơn"
  "đơn này của shop 3"  │    "shop này tổng 800 triệu"
                        │
KHÔNG nói được:         │  KHÔNG nói được:
  "tổng của đơn này"    │    "status của nhóm này"
  (cần nhiều hàng)      │    (nhóm có 1.500 status khác nhau)
```

Sau `GROUP BY`, **hàng riêng lẻ không còn tồn tại**. Chỉ còn nhóm.

Mental model này giải thích trực tiếp:

- Vì sao `WHERE` không dùng được aggregate (chưa có nhóm)
- Vì sao `HAVING` tồn tại (lọc ở tầng nhóm)
- Vì sao `SELECT` không lấy được cột tùy ý (cột đó thuộc về hàng, không thuộc về nhóm)

---

## 3. Luật vàng của GROUP BY

> **Mọi cột trong `SELECT` phải hoặc (a) nằm trong `GROUP BY`, hoặc (b) được bọc trong hàm tổng hợp.**

```sql
-- ❌ Lỗi
SELECT shop_id, status, count(*) FROM orders GROUP BY shop_id;
-- ERROR: column "orders.status" must appear in the GROUP BY clause
--        or be used in an aggregate function
```

**Vì sao:** một nhóm gồm 1.500 đơn, mỗi đơn mang một `status` riêng — và chúng không giống nhau (đa số shop có 3–4 trạng thái khác nhau). Hỏi "status của nhóm" là câu hỏi vô nghĩa. PostgreSQL **từ chối đoán** thay vì trả bừa một giá trị.

*(MySQL ở chế độ mặc định cũ cho phép điều này và trả về giá trị ngẫu nhiên — đó là nguồn bug âm thầm. PostgreSQL nghiêm ngặt hơn, và sự nghiêm ngặt đó là tính năng.)*

### Ba cách sửa, tùy ý bạn muốn gì

```sql
-- a) Gom chi tiết hơn: mỗi (shop, status) là một nhóm
SELECT shop_id, status, count(*) FROM orders GROUP BY shop_id, status;

-- b) Tổng hợp cột đó lại
SELECT shop_id, count(DISTINCT status) AS so_trang_thai, count(*) FROM orders GROUP BY shop_id;

-- c) Chuyển thành nhiều cột đếm — thường là thứ bạn thật sự muốn (mục 5)
SELECT shop_id,
       count(*) FILTER (WHERE status = 'delivered') AS da_giao,
       count(*) FILTER (WHERE status = 'cancelled') AS da_huy
FROM orders GROUP BY shop_id;
```

### Ngoại lệ: phụ thuộc hàm vào khóa chính

```sql
-- ✅ Chạy được, dù s.name không có trong GROUP BY
SELECT s.id, s.name, count(*)
FROM orders o JOIN shops s ON s.id = o.shop_id
GROUP BY s.id;
```

PostgreSQL biết `s.id` là khóa chính → mọi cột khác của `shops` **được xác định duy nhất** bởi nó → an toàn.

> Tiện, nhưng tôi vẫn khuyên viết đủ `GROUP BY s.id, s.name`. Nó rõ ràng hơn cho người đọc, và chạy được trên cả các DB khác không có ngoại lệ này.

---

## 4. Các hàm tổng hợp

### Nhóm cơ bản

| Hàm | Làm gì | Bẫy |
| --- | --- | --- |
| `count(*)` | Đếm **hàng** | Đếm cả hàng có NULL |
| `count(col)` | Đếm **giá trị không NULL** | ⚠️ Khác `count(*)` |
| `count(DISTINCT col)` | Đếm giá trị khác nhau | Chậm hơn nhiều trên bảng lớn |
| `sum(col)` | Tổng | **`NULL`** nếu không có hàng nào |
| `avg(col)` | Trung bình | Chia cho số giá trị **không NULL** |
| `min` / `max` | Nhỏ/lớn nhất | Hoạt động với cả text và date |

### Nhóm thống kê

```sql
SELECT
  percentile_cont(0.5) WITHIN GROUP (ORDER BY total_amount)  AS trung_vi,
  percentile_cont(0.95) WITHIN GROUP (ORDER BY total_amount) AS p95,
  stddev(total_amount)                                       AS do_lech_chuan
FROM orders;
```

> **Trung vị (p50) thường hữu ích hơn trung bình** cho dữ liệu tiền. Một đơn hàng 500 triệu kéo `avg` lên rất nhiều, nhưng không đại diện cho khách hàng điển hình. Khi báo cáo giá trị đơn hàng, hãy nhìn cả `avg`, `p50` và `p95`.

### Nhóm gom thành mảng

```sql
SELECT shop_id,
       array_agg(id ORDER BY placed_at DESC) AS cac_don,
       string_agg(order_number, ', ' ORDER BY placed_at DESC) AS ds_ma_don
FROM orders WHERE status = 'pending'
GROUP BY shop_id;
```

`array_agg` và `string_agg` nhận được `ORDER BY` **bên trong** — chi tiết nhỏ nhưng quan trọng khi thứ tự có ý nghĩa.

```sql
-- Dựng JSON lồng ngay trong DB
SELECT s.id, jsonb_agg(jsonb_build_object('id', o.id, 'total', o.total_amount)) AS don
FROM shops s JOIN orders o ON o.shop_id = s.id
GROUP BY s.id;
```

> ⚠️ `jsonb_agg` trả `NULL` (không phải `[]`) khi không có hàng nào. Luôn bọc `COALESCE(jsonb_agg(...), '[]'::jsonb)` — nếu không frontend sẽ crash ở `.map()`.

---

## 5. FILTER — đếm nhiều điều kiện trong một lượt

Đây là tính năng bạn sẽ dùng hằng ngày khi làm báo cáo.

```sql
SELECT
  shop_id,
  count(*)                                            AS tong_don,
  count(*) FILTER (WHERE status = 'delivered')        AS da_giao,
  count(*) FILTER (WHERE status = 'cancelled')        AS da_huy,
  sum(total_amount) FILTER (WHERE status = 'delivered') AS doanh_thu_thuc,
  round(100.0 * count(*) FILTER (WHERE status = 'cancelled')
        / nullif(count(*), 0), 2)                     AS ty_le_huy_pct
FROM orders
GROUP BY shop_id
ORDER BY doanh_thu_thuc DESC NULLS LAST;
```

### Vì sao `FILTER` tốt hơn các cách khác

| Cách | Nhận xét |
| --- | --- |
| `count(*) FILTER (WHERE ...)` | ✅ Chuẩn SQL, đọc như tiếng Anh, quét bảng **một lần** |
| `sum(CASE WHEN ... THEN 1 ELSE 0 END)` | Chạy được, dài dòng hơn, dễ sai `ELSE` |
| Nhiều subquery riêng | ❌ Quét bảng nhiều lần — chậm nhất |

Chú ý `nullif(count(*), 0)` ở mẫu số — thói quen bắt buộc từ [module 03](./03-null-and-three-valued-logic.md#6-công-cụ-xử-lý-null).

Và `NULLS LAST` ở `ORDER BY` — vì `sum(...) FILTER (...)` trả `NULL` cho shop không có đơn nào đã giao, và mặc định `DESC` đẩy `NULL` lên đầu (module 03 mục 4.⑤).

> Hai chi tiết nhỏ đó là dấu hiệu của người viết SQL cẩn thận. Chúng không làm query "đúng hơn" về mặt logic, nhưng làm nó **đúng trong mọi trường hợp biên**.

---

## 6. GROUPING SETS, ROLLUP, CUBE

Tính năng ít người biết nhưng cực hữu ích cho báo cáo có **dòng tổng**.

### Vấn đề

Bạn cần một báo cáo có cả chi tiết **và** tổng:

```
Hà Nội   | delivered  | 1.200
Hà Nội   | cancelled  |    80
Hà Nội   | TỔNG       | 1.280     ← dòng tổng theo thành phố
TP.HCM   | delivered  | 2.100
...
TẤT CẢ   | TỔNG       | 8.500     ← tổng toàn bộ
```

Cách thủ công: ba query rồi `UNION ALL` — quét bảng ba lần.

### `ROLLUP` — tổng theo cấp bậc

```sql
SELECT c.city, o.status, count(*) AS so_don
FROM orders o JOIN customers c ON c.id = o.customer_id
WHERE c.city IS NOT NULL
GROUP BY ROLLUP (c.city, o.status)
ORDER BY c.city NULLS LAST, o.status NULLS LAST;
```

Sinh ra ba mức trong **một lần quét**: `(city, status)`, `(city)`, `()`.

Ở dòng tổng, cột được gom sẽ là `NULL`. Phân biệt "NULL vì là dòng tổng" với "NULL vì dữ liệu thiếu" bằng `GROUPING()`:

```sql
SELECT
  CASE WHEN GROUPING(c.city) = 1 THEN 'TẤT CẢ' ELSE c.city END      AS thanh_pho,
  CASE WHEN GROUPING(o.status) = 1 THEN 'TỔNG'  ELSE o.status END   AS trang_thai,
  count(*) AS so_don
FROM orders o JOIN customers c ON c.id = o.customer_id
GROUP BY ROLLUP (c.city, o.status);
```

### `CUBE` và `GROUPING SETS`

```sql
GROUP BY CUBE (city, status)
-- → mọi tổ hợp: (city,status), (city), (status), ()

GROUP BY GROUPING SETS ((city, status), (status), ())
-- → chỉ đúng các tổ hợp bạn liệt kê
```

| Dùng khi | Cú pháp |
| --- | --- |
| Tổng theo cấp bậc (thành phố → quận → phường) | `ROLLUP` |
| Mọi tổ hợp chiều (phân tích đa chiều) | `CUBE` |
| Chỉ vài tổ hợp cụ thể | `GROUPING SETS` |

> **Vì sao đáng học:** một lần quét thay vì N lần. Với bảng 300.000 hàng, chênh lệch rõ rệt. Đây là thứ phân biệt báo cáo viết bởi người biết SQL với người ghép nhiều query.

---

## 7. Năm lỗi thường gặp

### ① Nhầm `count(*)` với `count(col)`

```sql
SELECT count(*), count(city) FROM customers;   -- 50000, 45000
```
Đã phân tích ở [module 03](./03-null-and-three-valued-logic.md#4-null-trong-mười-ngữ-cảnh).

### ② `sum` trả `NULL` thay vì 0

```sql
SELECT COALESCE(sum(total_amount), 0) FROM orders WHERE shop_id = 99999;
```

### ③ Fan-out làm mọi con số sai

```sql
-- ❌ SAI: mỗi đơn bị đếm nhiều lần theo số dòng của nó
SELECT s.id, count(*) AS so_don, sum(o.total_amount) AS doanh_thu
FROM shops s JOIN orders o ON o.shop_id = s.id
JOIN order_items oi ON oi.order_id = o.id
GROUP BY s.id;
```

Đây là lỗi từ [module 04 mục 5](./04-joins-from-first-principles.md#5-bẫy-2--fan-out-khi-join-nhân-bản-dữ-liệu), và nó tái xuất hiện ở mọi query có aggregation.

> **Quy tắc kiểm tra nhanh:** trước khi thêm `GROUP BY`, chạy query **không có** `GROUP BY` và đếm số hàng. Nếu nhiều hơn bạn kỳ vọng → có fan-out → mọi aggregate sẽ sai.

### ④ Lọc ở `HAVING` thay vì `WHERE`

```sql
-- ❌ Khó đọc: điều kiện theo HÀNG nhưng đặt ở tầng NHÓM,
--    và phải nhét status vào GROUP BY thì mới viết được
SELECT shop_id, count(*) FROM orders GROUP BY shop_id, status HAVING status = 'delivered';

-- ✅ Rõ nghĩa: lọc hàng trước khi gom
SELECT shop_id, count(*) FROM orders WHERE status = 'delivered' GROUP BY shop_id;
```

Về **logic**, `HAVING` chạy sau khi gom nhóm. Nhưng về **thực thi**, PostgreSQL đủ thông minh: điều kiện trong `HAVING` **không chứa aggregate** sẽ được planner **tự đẩy xuống** thành `WHERE`. Hai câu trên cho **cùng một plan**, cùng tốc độ:

```sql
EXPLAIN SELECT shop_id, count(*) FROM orders GROUP BY shop_id, status HAVING status = 'delivered';
EXPLAIN SELECT shop_id, count(*) FROM orders WHERE status = 'delivered' GROUP BY shop_id;
```

→ **Phải thấy:** cả hai plan đều có `Filter: (status = 'delivered'::text)` nằm ngay ở node `Seq Scan` (lọc từ lúc đọc bảng), và `Group Key: shop_id`. · **Ý nghĩa:** planner đã viết lại câu thứ nhất thành câu thứ hai.

Vậy vì sao vẫn nên viết ở `WHERE`? Vì **người đọc** không có planner trong đầu: `HAVING` nói với họ "đây là điều kiện trên nhóm", trong khi nó thực ra là điều kiện trên hàng. Và không phải DB nào cũng viết lại giúp bạn. Quy tắc: **điều kiện trên hàng → `WHERE`; điều kiện trên aggregate (`count(*) > 10`) → `HAVING`.**

### ⑤ Chia số nguyên

```sql
SELECT count(*) FILTER (WHERE status = 'cancelled') / count(*) FROM orders;   -- 0 !
```

Cả hai là `bigint` → PostgreSQL chia **số nguyên** → `80 / 1280 = 0`.

**⏸️ THỰC HÀNH 7.1** — tự dính bẫy chia số nguyên:

```sql
SELECT count(*) FILTER (WHERE status = 'cancelled') / count(*)                     AS sai,
       100.0 * count(*) FILTER (WHERE status = 'cancelled') / nullif(count(*), 0)  AS dung
FROM orders;
```

→ **Phải thấy:** cột `sai` bằng **0**. · **Ý nghĩa:** query chạy thành công, ra số, và số đó vô nghĩa — loại bug tệ nhất.


```sql
-- ✅ Ép về số thực bằng cách nhân 100.0
SELECT 100.0 * count(*) FILTER (WHERE status='cancelled') / nullif(count(*),0) FROM orders;
```

---

## 8. Trade-offs

| Aggregation cho bạn | Cái giá |
| --- | --- |
| Trả lời câu hỏi kinh doanh bằng một câu | Query khó đọc hơn; phải hiểu tầng nhóm |
| Tính ở DB → không truyền dữ liệu thô qua mạng | Tốn CPU của DB — tài nguyên khó scale nhất |
| `FILTER`, `GROUPING SETS` → một lần quét | Cú pháp ít người biết, người sau khó đọc |
| Luật `GROUP BY` nghiêm ngặt → bắt lỗi sớm | Thông báo lỗi khó hiểu với người mới |

### Khi nào **không** nên aggregate trong DB

| Tình huống | Lý do | Thay bằng |
| --- | --- | --- |
| Báo cáo chạy liên tục trên bảng rất lớn | Ăn CPU của DB giao dịch | Materialized view, hoặc data warehouse |
| Cần cùng một chỉ số ở nhiều nơi | Tính lại mỗi lần | Cột cache + job đối soát ([doc diagram](../2-data-modeling/02-database-diagram.md)) |
| Phân tích đa chiều trên hàng tỷ hàng | PostgreSQL lưu theo hàng, không tối ưu quét cột | Columnar DB |

---

## 9. Bài tập

### Bài 1 — Hai chế độ aggregation

```sql
-- Đoán kết quả TRƯỚC khi chạy
SELECT count(*) FROM orders WHERE shop_id = 99999;
SELECT sum(total_amount) FROM orders WHERE shop_id = 99999;
SELECT count(*), sum(total_amount) FROM orders WHERE shop_id = 99999;
SELECT shop_id, count(*) FROM orders WHERE shop_id = 99999 GROUP BY shop_id;
```

Câu 4 trả về **bao nhiêu hàng**? Giải thích sự khác biệt với câu 3.

<details><summary>Đáp án</summary>

Câu 1: `0` · câu 2: `NULL` · câu 3: **một hàng** `0 | NULL` · câu 4: **0 hàng**. Gợi ý: câu 3 không có `GROUP BY` nên cả bảng (rỗng) là một nhóm; câu 4 có `GROUP BY` nên "không có hàng nào → không có nhóm nào".

</details>

### Bài 2 — Luật vàng

Sửa cho chạy được, bằng **ba** cách khác nhau (mục 3), và nói rõ mỗi cách trả lời câu hỏi nghiệp vụ nào:

```sql
SELECT shop_id, status, count(*) FROM orders GROUP BY shop_id;
```

<details><summary>Đáp án</summary>

Câu gốc lỗi vì mỗi shop có thể có nhiều `status`. Ba bản chạy được trả lời ba câu hỏi khác nhau:

```sql
-- Mỗi shop có tổng cộng bao nhiêu đơn?
SELECT shop_id, count(*) FROM orders GROUP BY shop_id;

-- Mỗi shop có bao nhiêu đơn theo từng trạng thái?
SELECT shop_id, status, count(*) FROM orders GROUP BY shop_id, status;

-- Mỗi shop có bao nhiêu đơn và bao nhiêu đơn đã giao?
SELECT shop_id, count(*) AS so_don,
       count(*) FILTER (WHERE status = 'delivered') AS da_giao
FROM orders GROUP BY shop_id;
```

</details>

### Bài 3 — Bảng điều khiển shop ⭐

Viết **một** query cho mỗi shop, gồm:

- Tổng số đơn
- Số đơn đã giao / đang giao / đã hủy
- Doanh thu thực (chỉ đơn đã giao)
- Giá trị đơn trung bình và **trung vị**
- Tỷ lệ hủy (%, 2 chữ số thập phân)
- Số khách hàng **khác nhau**
- Ngày đặt đơn gần nhất

Yêu cầu: **một lần quét bảng**, không subquery lặp lại, xử lý đúng shop chưa có đơn nào.

> Trong DB thực hành, mỗi shop có **đúng 1.500 đơn** ([đặc điểm dữ liệu](../labs/README.md#đặc-điểm-dữ-liệu-cần-biết)), nên trường hợp "shop chưa có đơn" **không tự xảy ra** — query sai vẫn ra số đúng. Tự tạo nó trong transaction để kiểm thử:
>
> ```sql
> BEGIN;
> INSERT INTO shops (id, name, slug, city) VALUES (999, 'Shop Trống', 'shop-trong', 'Hà Nội');
> -- chạy query của bạn với WHERE s.id IN (1, 2, 999)
> ROLLBACK;
> ```
>
> Shop 999 phải **xuất hiện** trong kết quả. Nếu nó biến mất, bạn đã bắt đầu từ `orders` hoặc dùng `JOIN` thay cho `LEFT JOIN`.

<details><summary>Đáp án (shop 1, 2 và shop 999 tạm thời)</summary>

| shop | tổng đơn | đã giao | đang giao | đã hủy | doanh thu thực | TB làm tròn | trung vị | tỷ lệ hủy | số khách | đơn gần nhất |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 1 | 1.500 | 0 | 0 | 1.500 | `NULL` | 4.581.239 | 4.166.000 | 100,00 | 250 | `days_ago` = 0 |
| 2 | 1.500 | 1.211 | 0 | 0 | 23.294.974.000,00 | 19.261.247 | 19.359.000 | 0,00 | 250 | `days_ago` = 0 |
| 999 | **0** | 0 | 0 | 0 | `NULL` | `NULL` | `NULL` | `NULL` | 0 | `NULL` |

Gợi ý: `FROM shops s LEFT JOIN orders o`, và đếm tổng đơn bằng `count(o.id)` chứ **không** phải `count(*)` — với shop 999, `count(*)` ra **1** (một hàng toàn `NULL` do `LEFT JOIN` sinh ra). Shop 1 hủy 100% là một [đặc điểm của seed](../labs/README.md#đặc-điểm-dữ-liệu-cần-biết), không phải lỗi của bạn.

</details>

### Bài 4 — Tự tạo lỗi chia số nguyên

```sql
-- a) Tính tỷ lệ hủy theo cách "tự nhiên" → ra 0
-- b) Sửa bằng 100.0
-- c) Sửa bằng ::numeric
-- d) So sánh kết quả b và c — có khác nhau về độ chính xác không?
```

<details><summary>Đáp án</summary>

Toàn sàn: a) **0** · b) **4.0000000000000000** · c) **4.00000000000000000000** (nếu viết `count(...)::numeric / count(*) * 100`). Cùng giá trị 4%, chỉ khác số chữ số thập phân mà `numeric` giữ lại — phụ thuộc vào thứ tự phép tính, không phải độ chính xác thật. Chốt bằng `round(..., 2)`.

```sql
SELECT round(100.0 * count(*) FILTER (WHERE status = 'cancelled')
             / nullif(count(*), 0), 2) AS ty_le_huy
FROM orders;
```

</details>

### Bài 5 — ROLLUP

Viết báo cáo **tổng giá trị đơn ở mọi trạng thái** trong 90 ngày tính tới đơn mới nhất. Dùng thành phố của khách và lọc `placed_at > (SELECT max(placed_at) FROM orders) - interval '90 days'`. Báo cáo có cả chi tiết và tổng:

```
thành phố | trạng thái | số đơn | tổng giá trị đơn
Hà Nội    | delivered  |    ... |       ...
Hà Nội    | cancelled  |    ... |       ...
Hà Nội    | TỔNG       |    ... |       ...
...
TẤT CẢ    | TỔNG       |    ... |       ...
```

Dùng `GROUPING()` để hiện chữ "TỔNG"/"TẤT CẢ" thay vì `NULL`.

Rồi so `EXPLAIN (ANALYZE)` với cách viết 3 query `UNION ALL`. Chênh bao nhiêu?

<details><summary>Đáp án</summary>

Dòng `TẤT CẢ | TỔNG`: **49.359** đơn · **654.981.587.000,00** (tính mọi trạng thái). Dòng `TP.HCM | TỔNG`: **9.862** đơn; `TP.HCM | cancelled`: **1.959**. Khách chưa khai thành phố tạo thêm một nhóm `city = NULL` riêng (5.035 đơn) — dùng `GROUPING()` để không nhầm nó với dòng tổng. Thời gian: bản `UNION ALL` quét và JOIN 3 lần; trên máy kiểm chứng nó chậm hơn **khoảng 1,5 lần**. Con số cụ thể tùy máy — hãy ghi số của bạn.

</details>

### Bài 6 — Phát hiện fan-out ⭐⭐

```sql
-- Query này SAI. Tìm ra sai ở đâu, sai bao nhiêu, và sửa.
SELECT c.name AS danh_muc,
       count(*) AS so_san_pham,
       sum(i.stock_on_hand) AS tong_ton_kho,
       avg(r.rating) AS diem_tb
FROM categories c
JOIN products p   ON p.category_id = c.id
JOIN skus s       ON s.product_id = p.id
JOIN inventories i ON i.sku_id = s.id
LEFT JOIN reviews r ON r.product_id = p.id
GROUP BY c.id, c.name;
```

Ba câu hỏi:
1. Cột nào sai? Cột nào **đúng**? (không phải tất cả đều sai!)
2. `so_san_pham` sai gấp mấy lần, và con số đó phụ thuộc vào gì?
3. Sửa lại để cả ba cột đều đúng

<details><summary>Đáp án</summary>

| danh mục | `so_san_pham` sai → đúng | `tong_ton_kho` sai → đúng | `diem_tb` |
| --- | --- | --- | --- |
| Thời trang nam (`id = 1`) | 6.664 → **1.666** (×4) | 840.736 → **210.184** (×4) | 2,9994 — **đúng** |
| Thời trang nữ (`id = 2`) | 13.336 → **1.667** (×8) | 3.295.204 → **823.801** (×4) | 2,9988 — **đúng** |

1. `so_san_pham` và `tong_ton_kho` sai; `diem_tb` ra đúng.
2. `so_san_pham` sai gấp **(số SKU) × (số review)** của mỗi sản phẩm: mỗi sản phẩm có 4 review, danh mục 1 có 1 SKU/sản phẩm (×4), danh mục 2 có 2 (×8). `tong_ton_kho` sai gấp đúng **số review** (×4).
3. `diem_tb` đúng **nhờ may mắn của dữ liệu**: mỗi review bị nhân bản theo số SKU, nhưng trong DB thực hành mọi sản phẩm cùng danh mục có cùng số SKU, nên trọng số đều nhau. Với dữ liệu thật, nó cũng sai. Sửa: gom `skus/inventories` và `reviews` thành hai subquery theo `product_id` (hoặc theo danh mục) **trước**, rồi mới JOIN.

```sql
WITH product_counts AS (
    SELECT category_id, count(*) AS so_san_pham
    FROM products GROUP BY category_id
), inventory_totals AS (
    SELECT p.category_id, sum(i.stock_on_hand) AS tong_ton_kho
    FROM products p
    JOIN skus s ON s.product_id = p.id
    JOIN inventories i ON i.sku_id = s.id
    GROUP BY p.category_id
), ratings AS (
    SELECT p.category_id, avg(r.rating) AS diem_tb
    FROM products p JOIN reviews r ON r.product_id = p.id
    GROUP BY p.category_id
)
SELECT c.id, c.name, coalesce(p.so_san_pham, 0) AS so_san_pham,
       coalesce(i.tong_ton_kho, 0) AS tong_ton_kho, r.diem_tb
FROM categories c
LEFT JOIN product_counts p ON p.category_id = c.id
LEFT JOIN inventory_totals i ON i.category_id = c.id
LEFT JOIN ratings r ON r.category_id = c.id
ORDER BY c.id;
```

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được "đơn vị dữ liệu thay đổi sau `GROUP BY`"
- [ ] Nói được luật vàng và **vì sao** PostgreSQL từ chối đoán
- [ ] Biết `count(*)` vs `count(col)` vs `count(DISTINCT col)`
- [ ] Biết `sum` trên tập rỗng trả `NULL`, `count` trả `0`
- [ ] Dùng `FILTER` thay `CASE WHEN` trong aggregate
- [ ] Biết `ROLLUP` tồn tại và khi nào dùng
- [ ] Tránh được lỗi chia số nguyên
- [ ] **Phát hiện được fan-out ở bài 6** trước khi chạy

---

**Tiếp theo:** [06 — Subquery và CTE](./06-subqueries-and-ctes.md)

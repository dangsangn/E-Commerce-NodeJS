# 02 — Thứ tự xử lý logic: mental model quan trọng nhất

> Nếu bạn chỉ đọc **một** tài liệu trong toàn bộ track SQL, hãy đọc tài liệu này.
>
> Nó giải thích **cùng một lúc** năm điều kỳ quặc mà hầu hết người dùng SQL học thuộc lòng mà không hiểu — và sau khi hiểu, bạn sẽ không bao giờ phải học thuộc chúng nữa.

**Điều kiện:** [module 01](./01-relational-model.md) · [DB thực hành](../labs/01-setup.md)

---

## Mục lục

1. [Overview — năm câu đố](#1-overview--năm-câu-đố)
2. [Mental model — dây chuyền lắp ráp](#2-mental-model--dây-chuyền-lắp-ráp)
3. [Mười bước, theo đúng thứ tự](#3-mười-bước-theo-đúng-thứ-tự)
4. [Giải năm câu đố](#4-giải-năm-câu-đố)
5. [Thứ tự logic ≠ thứ tự thực thi](#5-thứ-tự-logic--thứ-tự-thực-thi)
6. [Dùng mental model này hằng ngày](#6-dùng-mental-model-này-hằng-ngày)
7. [Trade-offs](#7-trade-offs)
8. [Bài tập](#8-bài-tập)

---

## 1. Overview — năm câu đố

Chạy năm câu sau trên DB thực hành. Ba câu sẽ **lỗi**. Trước khi chạy, hãy đoán câu nào.

```sql
-- ① Đặt alias rồi dùng nó ở WHERE
SELECT price * 1.1 AS gia_co_vat FROM skus WHERE gia_co_vat > 100000;

-- ② Đặt alias rồi dùng nó ở ORDER BY
SELECT price * 1.1 AS gia_co_vat FROM skus ORDER BY gia_co_vat DESC LIMIT 5;

-- ③ Dùng hàm tổng hợp ở WHERE
SELECT shop_id FROM orders WHERE sum(total_amount) > 1000000 GROUP BY shop_id;

-- ④ Dùng hàm tổng hợp ở HAVING
SELECT shop_id FROM orders GROUP BY shop_id HAVING sum(total_amount) > 1000000;

-- ⑤ Dùng window function ở WHERE
SELECT id, row_number() OVER (ORDER BY price) AS rn FROM skus WHERE rn <= 10;
```

> Câu ⑤ dùng **window function** (`row_number() OVER (...)`): đánh số thứ tự từng hàng theo giá. Chưa cần hiểu cú pháp này — học ở [module 07](./07-window-functions.md). Ở đây chỉ cần biết nó *tồn tại* và đoán xem nó có dùng được ở `WHERE` không. `GROUP BY`/`HAVING`/`sum` ở câu ③ ④ đã gặp ở [phần xem trước của module 00](./00-sql-basics.md#12-xem-trước-group-by-countsum-và-join).

Kết quả: **① ③ ⑤ lỗi. ② ④ chạy được.**

**⏸️ THỰC HÀNH 1.1** — đây là mốc quan trọng nhất của module. **Viết ra dự đoán của bạn cho cả 5 câu trước khi chạy**, rồi chạy từng câu một và so.

→ Đoán đúng bao nhiêu/5? Ghi lại con số. Cuối module bạn sẽ hiểu vì sao, và sẽ không bao giờ đoán sai nữa.


### Cách giải thích sai (nhưng phổ biến)

> *"SQL quy định vậy thôi. Cứ nhớ là `WHERE` không dùng được alias, phải dùng `HAVING` cho aggregate, và window function phải bọc vào subquery."*

Cách nhớ này **hoạt động** — cho tới khi bạn gặp tình huống thứ sáu chưa từng học. Rồi bạn lại đoán mò.

### Cách giải thích đúng

Cả năm câu đố có **một** lời giải duy nhất:

> **SQL được viết theo một thứ tự, nhưng được xử lý theo một thứ tự khác.**
>
> Một thành phần chỉ dùng được thứ đã "tồn tại" ở bước xử lý của nó.

Hiểu câu đó, bạn suy ra được cả năm — và cả câu đố thứ sáu, thứ bảy mà tài liệu này chưa kể.

---

## 2. Mental model — dây chuyền lắp ráp

Hãy hình dung câu SQL như **một dây chuyền trong nhà máy**. Nguyên liệu đi vào ở đầu, qua từng trạm, mỗi trạm biến đổi rồi chuyển cho trạm sau.

```
        BẠN VIẾT                          MÁY XỬ LÝ
    ────────────────                  ───────────────────
    SELECT   ...                      ①  FROM      lấy bảng
    FROM     ...                      ②  JOIN      ghép bảng
    WHERE    ...                      ③  WHERE     lọc HÀNG
    GROUP BY ...                      ④  GROUP BY  gom nhóm
    HAVING   ...                      ⑤  HAVING    lọc NHÓM
    ORDER BY ...                      ⑥  WINDOW    tính window function
    LIMIT    ...                      ⑦  SELECT    chọn cột, đặt alias
                                      ⑧  DISTINCT  loại trùng
                                      ⑨  ORDER BY  sắp xếp
                                      ⑩  LIMIT     cắt bớt
```

**Điểm mấu chốt: `SELECT` — thứ bạn viết đầu tiên — được xử lý gần cuối cùng (bước ⑦).**

Đó là toàn bộ bí mật. Alias tạo ra ở bước ⑦ nên các bước ①–⑥ **chưa biết nó tồn tại**.

### Tại sao thứ tự viết lại ngược với thứ tự chạy

Vì SQL được thiết kế để **đọc như tiếng Anh**:

> *"**Select** the shop name **from** orders **where** status is delivered"*

Câu đó tự nhiên với con người. Nhưng máy không thể chọn cột trước khi biết lấy từ bảng nào. Nên máy phải đảo lại.

Sự đánh đổi này — dễ đọc cho người, khó hiểu cho người mới — là cái giá SQL đã trả từ 1974, và giờ không đổi được nữa.

---

<a id="3-mười-một-bước-theo-đúng-thứ-tự"></a>

## 3. Mười bước, theo đúng thứ tự

Với mỗi bước: nó làm gì, và **ở thời điểm đó cái gì đã tồn tại**.

### ① `FROM` — lấy bảng nguồn

Nạp bảng đầu tiên. Alias bảng (`orders o`) được đặt **ở đây**, nên dùng được ở mọi bước sau.

```sql
FROM orders o
```

### ② `JOIN` / `ON` — ghép bảng

Với mỗi JOIN: tạo tích Descartes, lọc theo `ON`, và với OUTER JOIN thì **thêm lại** các hàng không khớp (điền `NULL`).

```sql
FROM orders o
JOIN shops s ON s.id = o.shop_id
```

> ⚠️ **Bước "thêm lại hàng không khớp" xảy ra ở đây, TRƯỚC `WHERE`.** Đây chính là lý do đặt điều kiện vào `WHERE` sẽ giết chết `LEFT JOIN` — chi tiết ở [module 04](./04-joins-from-first-principles.md).

**Đã có:** các cột của mọi bảng đã ghép.

### ③ `WHERE` — lọc hàng

Đánh giá điều kiện trên **từng hàng riêng lẻ**. Hàng nào không cho `TRUE` thì bị loại.

**Đã có:** cột của bảng nguồn.
**CHƯA có:** alias ở `SELECT` (bước ⑦), nhóm (bước ④), hàm tổng hợp, window function.

### ④ `GROUP BY` — gom nhóm

Gom các hàng thành nhóm. Sau bước này, **hàng riêng lẻ không còn tồn tại nữa** — chỉ còn nhóm.

Đây là bước gây hiểu nhầm nhiều nhất. Nó thay đổi **đơn vị dữ liệu** đang được xử lý:

```
Trước GROUP BY:  300.000 hàng đơn hàng
Sau  GROUP BY:   200 nhóm (mỗi shop một nhóm)
```

**Đã có:** cột trong `GROUP BY`, và các hàm tổng hợp (`sum`, `count`...).
**KHÔNG còn:** các cột **không** nằm trong `GROUP BY` và không được bọc trong hàm tổng hợp.

Đây là lý do lỗi kinh điển này tồn tại:

```sql
SELECT shop_id, status FROM orders GROUP BY shop_id;
-- ERROR: column "orders.status" must appear in the GROUP BY clause
--        or be used in an aggregate function
```

Một nhóm gồm 1.500 đơn có thể mang nhiều giá trị `status` khác nhau (trên DB thực hành, đa số shop có 3–4 trạng thái). Hỏi "status của nhóm này" là câu hỏi **vô nghĩa** — nên PostgreSQL từ chối thay vì đoán bừa.

> Có 8 shop mà cả 1.500 đơn đều cùng một `status`, nhưng câu trên **vẫn lỗi**. PostgreSQL quyết định dựa vào **cấu trúc câu hỏi**, không dựa vào dữ liệu đang có: hôm nay các đơn trùng trạng thái, mai thêm một đơn khác là câu hỏi lại vô nghĩa.

**⏸️ THỰC HÀNH 3.1** — chạy và **đọc kỹ thông báo lỗi**:

```sql
SELECT shop_id, status FROM orders GROUP BY shop_id;
```

→ **Phải thấy:** `must appear in the GROUP BY clause or be used in an aggregate function`. · **Ý nghĩa:** PostgreSQL đang bảo vệ bạn khỏi một câu hỏi vô nghĩa. MySQL bản cũ trả bừa một giá trị — và đó là nguồn bug âm thầm.


### ⑤ `HAVING` — lọc nhóm

Giống `WHERE` nhưng áp lên **nhóm**, không phải hàng.

```sql
HAVING sum(total_amount) > 1000000
```

**Đã có:** hàm tổng hợp (vì nhóm đã tồn tại từ bước ④).

### ⑥ `WINDOW` — tính window function

`row_number()`, `rank()`, `lag()`, `sum() OVER (...)` được tính **ở đây** — sau khi gom nhóm và lọc nhóm.

**Đã có:** kết quả sau `HAVING`.
**Hệ quả:** window function **không** dùng được ở `WHERE`, `GROUP BY`, `HAVING` — cả ba đều chạy trước.

### ⑦ `SELECT` — chọn cột và đặt alias

**Đây là nơi alias ra đời.**

```sql
SELECT s.name AS shop, sum(o.total_amount) AS doanh_thu
```

Trước bước này, `shop` và `doanh_thu` **chưa tồn tại**. Sau bước này, chúng dùng được.

### ⑧ `DISTINCT` — loại hàng trùng

Áp lên kết quả **sau khi đã chọn cột**. Nên `DISTINCT` chỉ nhìn thấy các cột trong `SELECT`.

### ⑨ `ORDER BY` — sắp xếp

**Đã có:** alias từ bước ⑦ ✅ — đây là lý do câu đố ② chạy được.

`ORDER BY` cũng dùng được cột **không** có trong `SELECT` (trừ khi có `DISTINCT` — xem mục 4.5).

### ⑩ `LIMIT` / `OFFSET` — cắt

Chạy cuối cùng. Nên `LIMIT 10` **không** làm các bước trước nhanh hơn về mặt logic — dù optimizer thường tối ưu được điều này ở tầng vật lý (mục 5).

### Tóm tắt: cái gì dùng được ở đâu

| Thành phần | `WHERE` | `GROUP BY` | `HAVING` | `SELECT` | `ORDER BY` |
| --- | :---: | :---: | :---: | :---: | :---: |
| Cột của bảng | ✅ | ✅ | ✅ | ✅ | ✅ |
| Alias bảng (`o`) | ✅ | ✅ | ✅ | ✅ | ✅ |
| **Alias cột** (`AS x`) | ❌ | ⚠️² | ❌ | ❌¹ | ✅³ |
| **Hàm tổng hợp** | ❌ | ❌ | ✅ | ✅ | ✅ |
| **Window function** | ❌ | ❌ | ❌ | ✅ | ✅ |

*¹ Không dùng được alias vừa đặt trong cùng mệnh đề `SELECT` — trừ khi dùng `LATERAL` hoặc CTE.*

*² **Ngoại lệ của PostgreSQL:** `GROUP BY thang` (với `thang` là alias ở `SELECT`) **chạy được**, dù theo thứ tự logic alias chưa ra đời. Đây là tiện ích riêng của PostgreSQL (MySQL cũng có), không phải chuẩn SQL: parser "nhìn trước" danh sách `SELECT` để tìm tên. Nếu bảng có cột thật trùng tên alias, cột thật được ưu tiên. Viết lại biểu thức ở `GROUP BY` thì chạy được ở mọi database. `HAVING` thì **không** có ngoại lệ này.*

*³ Chỉ alias **đứng trần**: `ORDER BY gia_co_vat` chạy, nhưng `ORDER BY gia_co_vat * 2` lỗi `column "gia_co_vat" does not exist`. Khi alias nằm trong một biểu thức, PostgreSQL coi nó như tên cột của bảng nguồn — và bảng nguồn không có cột đó.*

**Các ô ❌ chính là năm câu đố ở mục 1.** Bảng này không cần học thuộc — nó suy ra được từ thứ tự 10 bước. Hai chú thích ² và ³ là chỗ PostgreSQL "nới" luật cho tiện; biết chúng để không bị bất ngờ, nhưng đừng xây mental model dựa trên chúng.

---

## 4. Giải năm câu đố

### 4.1 — Vì sao `WHERE` không dùng được alias

```sql
SELECT price * 1.1 AS gia_co_vat FROM skus WHERE gia_co_vat > 100000;  -- ❌
```

`WHERE` chạy ở bước ③, alias ra đời ở bước ⑦. **Tại thời điểm `WHERE` chạy, `gia_co_vat` chưa tồn tại.**

Ba cách sửa:

```sql
-- a) Lặp lại biểu thức — đơn giản nhất
SELECT price * 1.1 AS gia_co_vat FROM skus WHERE price * 1.1 > 100000;

-- b) Dùng subquery/CTE — rõ ràng hơn khi biểu thức phức tạp
SELECT * FROM (SELECT price * 1.1 AS gia_co_vat FROM skus) t WHERE gia_co_vat > 100000;

-- c) Tốt nhất: viết lại để cột "trần" — dùng được index!
SELECT price * 1.1 AS gia_co_vat FROM skus WHERE price > 100000 / 1.1;
```

> Cách (c) đáng chú ý: nó không chỉ tránh lỗi mà còn **nhanh hơn nhiều**. Index trên `price` dùng được với `WHERE price > ...` nhưng **không** dùng được với `WHERE price * 1.1 > ...` — vì hàm bọc quanh cột vô hiệu hóa index. Đây là mẫu *sargable*, sẽ gặp lại ở [track Performance](../5-performance/01-indexing-and-explain.md#7-chín-lý-do-index-không-được-dùng).

**⏸️ THỰC HÀNH 4.1** — tự đo chênh lệch của mẫu sargable. DB thực hành cố tình **không** có index trên `price`, nên ta tạo tạm một cái. Ngưỡng 5.400.000 được chọn để chỉ khoảng 2% SKU thỏa — index chỉ có lợi khi lọc ra **ít** hàng:

```sql
CREATE INDEX IF NOT EXISTS skus_price_tmp_idx ON skus (price);
EXPLAIN (ANALYZE) SELECT * FROM skus WHERE price * 1.1 > 5400000;
EXPLAIN (ANALYZE) SELECT * FROM skus WHERE price > 5400000 / 1.1;
```

→ **Phải thấy:** câu đầu `Seq Scan` với `Rows Removed by Filter: 49062`; câu sau `Bitmap Index Scan on skus_price_tmp_idx`. Cả hai trả về đúng **938** hàng, nhưng câu sau nhanh hơn khoảng **10–20 lần** (dưới 1 ms so với vài ms). · **Ý nghĩa:** cùng điều kiện, chỉ khác cách viết, mà một câu dùng được index còn câu kia thì không — đó là cái giá của việc bọc phép tính quanh cột.

> Thử đổi ngưỡng về `100000`: khoảng 99% SKU thỏa, và **cả hai** câu đều `Seq Scan`. Không phải index hỏng — đọc gần hết bảng thì quét tuần tự rẻ hơn đi qua index. Planner chọn cách quét theo **số hàng ước tính**, chi tiết ở [Planner và statistics](../3-engine-internals/02-planner-and-statistics.md).

*(Dọn sau khi xong: `DROP INDEX skus_price_tmp_idx;`)*


### 4.2 — Vì sao `ORDER BY` **dùng được** alias

`ORDER BY` chạy ở bước ⑨, **sau** `SELECT` (⑦). Alias đã tồn tại. ✅

Một giới hạn nhỏ: alias phải **đứng một mình**. Thử:

```sql
SELECT price * 1.1 AS gia_co_vat FROM skus ORDER BY gia_co_vat * 2 DESC LIMIT 1;
-- ERROR: column "gia_co_vat" does not exist
```

Khi alias nằm trong một biểu thức, PostgreSQL tìm nó trong **bảng nguồn**, không trong danh sách `SELECT`. Cần sắp theo biểu thức của alias thì viết lại biểu thức gốc (`ORDER BY price * 1.1 * 2`), hoặc tách tầng bằng subquery.

### 4.3 — Vì sao `WHERE` không dùng được hàm tổng hợp

```sql
SELECT shop_id FROM orders WHERE sum(total_amount) > 1000000 GROUP BY shop_id;  -- ❌
```

`WHERE` chạy ở bước ③, `GROUP BY` ở bước ④. **Khi `WHERE` chạy, chưa có nhóm nào để tính tổng.**

`WHERE` nhìn thấy **từng hàng một**. Hỏi "tổng của hàng này" là vô nghĩa — tổng cần nhiều hàng.

### 4.4 — Vì sao `HAVING` tồn tại

Vì cần một chỗ lọc **sau khi** đã gom nhóm. Đó là toàn bộ lý do.

```sql
SELECT shop_id, sum(total_amount) AS doanh_thu
FROM orders
WHERE status = 'delivered'          -- ③ lọc HÀNG: chỉ đơn đã giao
GROUP BY shop_id                    -- ④ gom theo shop
HAVING sum(total_amount) > 1000000  -- ⑤ lọc NHÓM: shop doanh thu cao
```

Hai mệnh đề lọc, hai thời điểm, hai đơn vị khác nhau.

> **Nguyên tắc thực dụng:** điều kiện nào đặt được ở `WHERE` thì **luôn** đặt ở `WHERE`, đừng đẩy xuống `HAVING`.
>
> Theo mô hình logic, `WHERE` lọc **trước** khi gom nhóm → ít hàng hơn phải gom. Đặt `status = 'delivered'` vào `HAVING` thì *về logic* máy phải gom cả 300.000 đơn rồi mới bỏ đi. Nhưng máy có thật sự làm vậy không? Đo trước khi tin.

**⏸️ THỰC HÀNH 4.2** — đoán trước: câu B có chậm hơn câu A không?

```sql
-- A: lọc ở WHERE
EXPLAIN (ANALYZE) SELECT shop_id, count(*) FROM orders
  WHERE status = 'delivered' GROUP BY shop_id;

-- B: lọc ở HAVING
EXPLAIN (ANALYZE) SELECT shop_id, count(*) FROM orders
  GROUP BY shop_id, status HAVING status = 'delivered';
```

→ **Phải thấy:** hai plan **giống hệt nhau**. Cả hai đều có dòng `Filter: (status = 'delivered'::text)` nằm ngay ở node quét bảng (`Parallel Seq Scan on orders`), cùng `Rows Removed by Filter`, thời gian chênh nhau trong sai số đo. · **Ý nghĩa:** optimizer nhận ra điều kiện ở `HAVING` **không chứa hàm tổng hợp**, nên tự chuyển nó xuống `WHERE`. Thứ tự logic là *định nghĩa kết quả*; thứ tự thực thi là việc của optimizer, miễn kết quả không đổi (mục 5).

Vậy vì sao vẫn nên đặt ở `WHERE`?

- **Đọc đúng ý:** `WHERE` nói "lọc hàng", `HAVING` nói "lọc nhóm". Người đọc sau bạn hiểu ngay đây là điều kiện trên từng đơn.
- **Không phụ thuộc may rủi:** việc đẩy xuống là tối ưu của PostgreSQL, không phải luật của SQL. Database khác, hoặc một câu phức tạp hơn mà optimizer không chứng minh được là an toàn, sẽ làm đúng như mô hình logic: gom hết rồi mới lọc.
- **Câu B phải viết méo đi mới chạy được:** muốn nhắc `status` ở `HAVING`, bạn phải thêm nó vào `GROUP BY` — tức là đổi cả đơn vị gom nhóm chỉ để đặt bộ lọc sai chỗ.

> Bài học lớn hơn con số: **mô hình logic cho bạn biết kết quả, không cho bạn biết tốc độ.** Muốn biết tốc độ, phải đọc `EXPLAIN`.


### 4.5 — Vì sao window function không dùng được ở `WHERE`

```sql
SELECT id, row_number() OVER (ORDER BY price) AS rn FROM skus WHERE rn <= 10;  -- ❌
```

Window function tính ở bước ⑥, `WHERE` chạy ở bước ③. Chưa tồn tại.

Cách sửa — bọc vào subquery hoặc CTE để tạo **hai lượt xử lý**:

```sql
WITH ranked AS (
  SELECT id, price, row_number() OVER (ORDER BY price) AS rn
  FROM skus
)
SELECT * FROM ranked WHERE rn <= 10;
```

`WITH ... AS (...)` là **CTE** — đặt tên cho một câu `SELECT` con rồi dùng nó như một bảng. Chưa cần nắm hết cú pháp; [module 06](./06-subqueries-and-ctes.md) dạy kỹ. Điều cần hiểu ở đây: CTE chạy trọn 10 bước của nó, cho ra một bảng kết quả; rồi query ngoài chạy 10 bước **của nó** trên bảng đó. Lúc này `rn` đã là một cột bình thường.

> Đây là kỹ thuật bạn sẽ dùng **rất nhiều**: khi cần lọc theo thứ hạng, luôn cần hai tầng. [Module 07](./07-window-functions.md) đào sâu.

### Bonus — `DISTINCT` và `ORDER BY`

```sql
SELECT DISTINCT shop_id FROM orders ORDER BY placed_at;
-- ERROR: for SELECT DISTINCT, ORDER BY expressions must appear in select list
```

`DISTINCT` chạy ở bước ⑧, **trước** `ORDER BY` (⑨). Sau khi loại trùng, mỗi `shop_id` chỉ còn một hàng — nhưng shop đó có 1.500 đơn với khoảng 500 giá trị `placed_at` khác nhau. Sắp theo cái nào?

Câu hỏi vô nghĩa → PostgreSQL từ chối. Đúng đắn, không phải hạn chế tùy tiện.

---

## 5. Thứ tự logic ≠ thứ tự thực thi

Đây là phần tinh tế nhất, và là chỗ phân biệt người hiểu sâu.

> Mười bước ở trên là **mô hình ngữ nghĩa** — nó định nghĩa **kết quả đúng phải là gì**.
>
> PostgreSQL **không** thực thi đúng thứ tự đó. Optimizer được tự do sắp xếp lại, miễn là kết quả không đổi.

### Ví dụ: `LIMIT` "chạy cuối" nhưng ảnh hưởng từ đầu

```sql
EXPLAIN (ANALYZE)
SELECT * FROM orders ORDER BY placed_at DESC LIMIT 10;
```

Theo mô hình logic: sắp 300.000 hàng rồi lấy 10.
Thực tế: PostgreSQL dùng **top-N heapsort** — chỉ giữ 10 hàng tốt nhất trong bộ nhớ khi quét. Nó *biết* bạn chỉ cần 10.

### Ví dụ: predicate pushdown

```sql
EXPLAIN
SELECT * FROM (SELECT * FROM orders) t WHERE status = 'delivered';
```

Theo mô hình logic: chạy xong subquery (300.000 hàng) rồi lọc.
Thực tế: optimizer **đẩy** điều kiện vào trong, lọc ngay khi quét.

### Vì sao vẫn phải học mô hình logic

Nếu máy không chạy theo thứ tự đó, học nó làm gì?

| Mô hình logic cho bạn | Mô hình vật lý cho bạn |
| --- | --- |
| **Kết quả sẽ là gì** | **Nhanh chậm ra sao** |
| Vì sao query **lỗi** hoặc **trả sai** | Vì sao query **chậm** |
| Suy luận được mà không cần chạy | Phải đọc `EXPLAIN` mới biết |

Bạn cần **cả hai**. Mô hình logic là nội dung module này; mô hình vật lý là [track 3 · Engine Internals](../3-engine-internals/) và [track 5 · Performance](../5-performance/).

> **Nói ngắn gọn:** thứ tự logic quyết định **đúng/sai**. Optimizer quyết định **nhanh/chậm**. Optimizer được phép đổi thứ tự, nhưng **không** được phép đổi kết quả.

---

## 6. Dùng mental model này hằng ngày

### Khi query báo lỗi

Hỏi: *"Thành phần này chạy ở bước mấy? Thứ tôi đang dùng ra đời ở bước mấy?"*

Nếu thứ bạn dùng ra đời **sau** → đó là lỗi, và cách sửa luôn là **tách thành hai tầng** (subquery/CTE).

### Khi query chậm

Hỏi: *"Tôi có thể lọc sớm hơn không?"*

Mỗi bước đẩy điều kiện lên **sớm hơn** trong dây chuyền là mỗi bước giảm khối lượng cho mọi bước sau:

```
HAVING  →  WHERE       (lọc trước khi gom nhóm)
WHERE   →  ON          (lọc trước khi ghép — với INNER JOIN)
WHERE   →  subquery    (lọc trước khi JOIN)
```

### Khi đọc query của người khác

Đọc theo **thứ tự xử lý**, không theo thứ tự viết:

```
1. FROM/JOIN đâu?  →  dữ liệu đến từ đâu
2. WHERE gì?       →  còn lại bao nhiêu
3. GROUP BY gì?    →  đơn vị đổi thành gì
4. SELECT gì?      →  cuối cùng trả về gì
```

Với query 50 dòng, cách đọc này nhanh hơn đọc từ trên xuống rất nhiều.

### Khi viết query mới

Viết theo thứ tự xử lý, rồi sắp lại theo cú pháp:

```
① Tôi cần dữ liệu từ bảng nào?        → FROM, JOIN
② Bỏ bớt hàng nào?                     → WHERE
③ Gom theo chiều nào?                  → GROUP BY
④ Bỏ bớt nhóm nào?                     → HAVING
⑤ Hiển thị gì?                         → SELECT
⑥ Sắp và cắt thế nào?                  → ORDER BY, LIMIT
```

---

## 7. Trade-offs

Đây là đánh đổi trong **thiết kế của SQL**, không phải của bạn — nhưng hiểu nó giúp bạn chấp nhận các "kỳ quặc" thay vì bực bội.

| SQL được gì | Trả giá gì |
| --- | --- |
| Đọc gần như tiếng Anh → dễ tiếp cận | Thứ tự viết ngược thứ tự chạy → người mới bối rối |
| Khai báo → optimizer tự tối ưu | Không kiểm soát được cách chạy |
| `HAVING` tách khỏi `WHERE` → ngữ nghĩa rõ | Thêm một từ khóa phải học, và dễ dùng nhầm chỗ |
| Từ chối câu hỏi vô nghĩa (`GROUP BY` thiếu cột) | Thông báo lỗi khó hiểu với người mới |
| Alias dùng được ở `ORDER BY` | Không nhất quán: dùng được ở đây mà không ở `WHERE` |

> **Điểm đáng suy ngẫm:** gần như mọi "kỳ quặc" của SQL đều là **hệ quả có lý** của việc đặt tính dễ đọc lên trước tính nhất quán. Biết vậy rồi thì thay vì bực, bạn suy ra được hành vi.

---

## 8. Bài tập

### Bài 1 — Đoán trước khi chạy ⭐

Với **mỗi** câu dưới đây, viết ra: **chạy được hay lỗi**, và nếu lỗi thì **vì bước nào chạy trước bước nào**. Chỉ sau khi viết xong mới chạy.

```sql
-- a
SELECT shop_id, count(*) AS so_don FROM orders GROUP BY shop_id ORDER BY so_don DESC;
-- b
SELECT shop_id, count(*) AS so_don FROM orders GROUP BY shop_id HAVING so_don > 100;
-- c
SELECT shop_id, count(*) FROM orders GROUP BY shop_id HAVING count(*) > 100;
-- d
SELECT id, price, price * 0.9 AS sale FROM skus WHERE sale < 50000;
-- e
SELECT id, price FROM skus ORDER BY price * 0.9;
-- f
SELECT DISTINCT shop_id FROM orders ORDER BY shop_id;
-- g
SELECT DISTINCT shop_id FROM orders ORDER BY total_amount;
-- h
SELECT shop_id, rank() OVER (ORDER BY count(*) DESC) FROM orders GROUP BY shop_id;
-- i
SELECT * FROM orders WHERE row_number() OVER (ORDER BY id) <= 5;
```

Câu **h** là câu thú vị nhất — nó **chạy được**. Giải thích bằng thứ tự bước tại sao window function lại dùng được `count(*)` bên trong. (`rank() OVER` và `row_number() OVER` ở câu h, i là window function — chưa cần biết chúng tính gì, chỉ cần biết chúng chạy ở bước ⑥.)

**Chấm điểm:** đúng 7/9 → bạn đã nắm mental model. Dưới 5 → đọc lại mục 3.

<details><summary>Đáp số</summary>

- **Chạy được:** a · c · e · f · h
- **Lỗi:** b (`column "so_don" does not exist` — alias ở `HAVING`) · d (`column "sale" does not exist`) · g (`for SELECT DISTINCT, ORDER BY expressions must appear in select list`) · i (`window functions are not allowed in WHERE`)

Gợi ý cho câu b: nếu bạn đoán "chạy được" vì `GROUP BY` nhận alias, xem lại chú thích ² ở bảng tóm tắt mục 3 — ngoại lệ đó không áp dụng cho `HAVING`.

</details>

### Bài 2 — Sửa lỗi bằng cách tách tầng

Mỗi câu lỗi ở bài 1, viết lại cho chạy được bằng CTE. Rồi `EXPLAIN` cả hai phiên bản (nếu có bản chạy được khác) và so sánh.

### Bài 3 — Khi nào optimizer **không** cứu được `HAVING`

Ở thực hành 4.2 bạn đã thấy PostgreSQL tự chuyển `HAVING status = 'delivered'` xuống `WHERE`. Bài này tìm giới hạn của phép "cứu" đó.

```sql
-- Phiên bản A
EXPLAIN (ANALYZE, BUFFERS)
SELECT shop_id, count(*) FROM orders
WHERE status = 'delivered' GROUP BY shop_id;

-- Phiên bản B — cùng kết quả, lọc sai chỗ
EXPLAIN (ANALYZE, BUFFERS)
SELECT shop_id, count(*) FROM orders
GROUP BY shop_id, status HAVING status = 'delivered';

-- Phiên bản C — điều kiện có hàm tổng hợp
EXPLAIN (ANALYZE, BUFFERS)
SELECT shop_id, count(*) FROM orders
GROUP BY shop_id HAVING count(*) FILTER (WHERE status = 'delivered') > 1000;
```

1. So A và B: dòng `Filter:` nằm ở node nào? `Buffers` có khác không?
2. Ở C, dòng `Filter:` nằm ở node nào? Vì sao optimizer **không thể** chuyển điều kiện này xuống quét bảng?
3. **Giải thích bằng thứ tự 10 bước:** điều kiện ở `HAVING` phải thỏa tính chất gì thì mới được phép chạy sớm ở bước ③ mà không đổi kết quả?

(`count(*) FILTER (WHERE ...)` là đếm có điều kiện — học ở [module 05](./05-aggregation-and-grouping.md). Ở đây chỉ cần biết nó là một hàm tổng hợp.)

<details><summary>Đáp số</summary>

① A và B có plan giống hệt nhau: `Filter: (status = 'delivered'::text)` nằm ở `Parallel Seq Scan on orders`, cùng `Buffers`. ② Ở C, `Filter:` nằm ở node gom nhóm (`... Aggregate`), không ở node quét: cần đếm xong cả nhóm mới biết có vượt 1.000 không. Kết quả C ra **96** shop. ③ Điều kiện chỉ nhắc tới cột trong `GROUP BY` và không chứa hàm tổng hợp, nên lọc từng hàng trước hay lọc cả nhóm sau đều loại đúng những hàng đó.

</details>

### Bài 4 — Đọc ngược một query lạ

```sql
SELECT c.city,
       count(DISTINCT o.customer_id)                         AS so_khach,
       count(*)                                              AS so_don,
       round(avg(o.total_amount), 0)                         AS don_trung_binh,
       round(100.0 * count(*) FILTER (WHERE o.status = 'cancelled')
             / nullif(count(*), 0), 2)                       AS ty_le_huy
FROM orders o
JOIN customers c ON c.id = o.customer_id
WHERE o.placed_at >= now() - interval '180 days'
  AND c.city IS NOT NULL
GROUP BY c.city
HAVING count(*) >= 100
ORDER BY so_don DESC;
```

Query này dùng vài thứ chưa học: `count(DISTINCT ...)` (đã gặp ở module 00), `count(*) FILTER (WHERE ...)` (đếm có điều kiện — [module 05](./05-aggregation-and-grouping.md)) và `nullif` ([module 03 mục 6](./03-null-and-three-valued-logic.md#6-công-cụ-xử-lý-null)). Chưa cần hiểu chúng tính gì — bài này chỉ hỏi **chúng xuất hiện ở bước nào**.

Viết ra **từng bước** trong 10 bước: ở mỗi bước còn bao nhiêu hàng/nhóm, và cái gì vừa xuất hiện.

Dùng `EXPLAIN (ANALYZE)` để kiểm chứng con số ở bước ② và ③.

Hai câu hỏi thêm:
- `nullif(count(*), 0)` để làm gì? Bỏ đi thì lỗi gì xảy ra, và **khi nào**?
- `count(DISTINCT o.customer_id)` và `count(*)` khác nhau thế nào ở đây?

### Bài 5 — Tìm giới hạn của mental model

Mental model 10 bước có chỗ nó **không** giải thích được. Tìm ít nhất một:

Gợi ý — thử nghĩ về:
- `LATERAL` join: subquery bên phải tham chiếu được cột bên trái. Nó chạy ở bước nào?
- CTE đệ quy (`WITH RECURSIVE`): nó lặp, không tuyến tính
- `FILTER` trong hàm tổng hợp: lọc ở bước ③ hay ④?

(`LATERAL` và `WITH RECURSIVE` học ở [module 06](./06-subqueries-and-ctes.md). Bài này nên làm lại sau khi học xong module đó.)

Viết ra vì sao mô hình tuyến tính 10 bước chưa đủ cho những trường hợp này. **Mô hình nào cũng có giới hạn — biết giới hạn của công cụ tư duy là một phần của việc dùng nó tốt.**

### Tiêu chí tự đánh giá

- [ ] Đọc thuộc 10 bước theo đúng thứ tự, không nhìn tài liệu
- [ ] Giải thích được cả 5 câu đố ở mục 1 **bằng một nguyên tắc duy nhất**
- [ ] Trả lời đúng ≥ 7/9 câu ở bài 1
- [ ] Nói được vì sao `HAVING` tồn tại, và vì sao nên ưu tiên `WHERE`
- [ ] Biết cách sửa lỗi "window function ở WHERE" mà không cần tra
- [ ] Phân biệt được thứ tự **logic** và thứ tự **thực thi**, và biết cái nào quyết định đúng/sai
- [ ] **Đã tự thấy** ở thực hành 4.2 và bài 3: optimizer đẩy được `HAVING` không có hàm tổng hợp xuống quét bảng, và giải thích được vì sao vẫn nên viết điều kiện đó ở `WHERE`

---

**Tiếp theo:** [03 — NULL và logic ba giá trị](./03-null-and-three-valued-logic.md) — nguyên nhân số một khiến query trả sai kết quả.

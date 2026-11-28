# 04 — JOIN từ nguyên lý

> JOIN là thao tác bạn dùng nhiều nhất trong SQL, và cũng là chỗ sinh ra loại bug **tệ nhất**: query chạy thành công, trả về số, và số đó sai gấp nhiều lần.
>
> Module này dạy JOIN từ bản chất toán học, không phải từ danh sách bốn loại JOIN. Vì khi hiểu bản chất, bốn loại kia tự suy ra được — và quan trọng hơn, bạn **nhận ra được lúc nào mình đang nhân bản dữ liệu**.

**Điều kiện:** [module 02](./02-logical-query-processing.md) · [module 03](./03-null-and-three-valued-logic.md)

---

## Mục lục

1. [Overview — JOIN thực chất là gì](#1-overview--join-thực-chất-là-gì)
2. [Mental model — ghép mọi cặp rồi lọc](#2-mental-model--ghép-mọi-cặp-rồi-lọc)
3. [Năm loại JOIN](#3-năm-loại-join)
4. [Bẫy 1 — ON và WHERE không tương đương](#4-bẫy-1--on-và-where-không-tương-đương)
5. [Bẫy 2 — Fan-out: khi JOIN nhân bản dữ liệu](#5-bẫy-2--fan-out-khi-join-nhân-bản-dữ-liệu)
6. [Semi-join và anti-join](#6-semi-join-và-anti-join)
7. [Self join](#7-self-join)
8. [Cú pháp nên tránh](#8-cú-pháp-nên-tránh)
9. [Ghép theo chiều dọc: UNION, INTERSECT, EXCEPT](#9-ghép-theo-chiều-dọc-union-intersect-except)
10. [Ba thuật toán JOIN](#10-ba-thuật-toán-join)
11. [Trade-offs](#11-trade-offs)
12. [Bài tập](#12-bài-tập)

---

## 1. Overview — JOIN thực chất là gì

### Vấn đề JOIN giải quyết

Chuẩn hóa tách dữ liệu ra nhiều bảng để **mỗi sự thật chỉ lưu một lần**. Nhưng câu hỏi nghiệp vụ thì cần dữ liệu từ nhiều bảng cùng lúc:

> *"Cho tôi tên shop và tổng tiền của từng đơn"*

Tên shop ở `shops`, tổng tiền ở `orders`. JOIN là cách ghép chúng lại.

> **JOIN là cái giá bạn trả cho chuẩn hóa.** Đó là lý do nó xuất hiện ở hầu hết mọi query thật.

### Định nghĩa từ nguyên lý

Nhớ lại [module 01](./01-relational-model.md#5-tám-phép-toán-quan-hệ): JOIN **không** phải phép toán cơ bản. Nó là:

```
JOIN = CROSS JOIN (ghép mọi cặp) + WHERE (giữ cặp thỏa điều kiện)
```

Chứng minh trên DB thực hành:

```sql
-- Hai câu này cho cùng kết quả
SELECT o.id, s.name FROM orders o JOIN shops s ON s.id = o.shop_id LIMIT 5;
SELECT o.id, s.name FROM orders o CROSS JOIN shops s WHERE s.id = o.shop_id LIMIT 5;
```

Hiểu điều này giải thích ngay hai hiện tượng:

- **Quên điều kiện JOIN → kết quả nổ tung.** 300.000 đơn × 200 shop = 60 triệu hàng. Không phải lỗi — đó đúng là thứ bạn đã yêu cầu
- **Fan-out (mục 5)** không phải hành vi bí ẩn; nó là hệ quả trực tiếp của "ghép mọi cặp"

**⏸️ THỰC HÀNH 1.1** — tự thấy quy mô của tích Descartes:

```sql
SELECT count(*) FROM orders;                     -- 300.000
SELECT count(*) FROM shops;                      -- 200
SELECT count(*) FROM orders CROSS JOIN shops;    -- đoán TRƯỚC khi chạy!
```

→ **Phải thấy:** 60.000.000. · **Ý nghĩa:** đây chính là thứ bạn nhận được khi quên điều kiện JOIN — không phải lỗi, mà đúng thứ bạn đã yêu cầu.


---

## 2. Mental model — ghép mọi cặp rồi lọc

Hình dung hai bộ bài. Bạn đặt **mọi** lá bài A cạnh **mọi** lá bài B, tạo ra tất cả các cặp có thể. Rồi bạn nhặt ra những cặp thỏa điều kiện.

```
orders (3 hàng)        shops (2 hàng)
  o1 (shop=1)            s1
  o2 (shop=2)            s2
  o3 (shop=1)

BƯỚC 1 — ghép mọi cặp (3 × 2 = 6):
  o1-s1  o1-s2
  o2-s1  o2-s2
  o3-s1  o3-s2

BƯỚC 2 — giữ cặp thỏa  s.id = o.shop_id:
  o1-s1  ✓
  o2-s2  ✓
  o3-s1  ✓
```

> ⚠️ **Đây là mô hình NGỮ NGHĨA, không phải cách máy chạy.** PostgreSQL không bao giờ thực sự tạo ra 60 triệu cặp rồi lọc — nó dùng hash hoặc index (mục 10). Nhưng mô hình này cho bạn dự đoán **đúng kết quả**, kể cả trong trường hợp rối rắm.

### Hệ quả quan trọng nhất

Nếu một hàng bên trái khớp với **nhiều** hàng bên phải, nó xuất hiện **nhiều lần** trong kết quả.

Đây là nguồn gốc của fan-out, và là điều bạn phải luôn tự hỏi khi viết JOIN:

> ***"Mỗi hàng bên trái khớp với bao nhiêu hàng bên phải?"***

---

## 3. Năm loại JOIN

```sql
-- ① INNER JOIN — chỉ cặp khớp cả hai bên
SELECT o.id, s.name
FROM orders o INNER JOIN shops s ON s.id = o.shop_id;

-- ② LEFT JOIN — mọi hàng bên TRÁI, NULL nếu không khớp
SELECT p.name, r.rating
FROM products p LEFT JOIN reviews r ON r.product_id = p.id;
--   sản phẩm chưa có review vẫn xuất hiện, rating = NULL

-- ③ RIGHT JOIN — ngược lại. Hiếm dùng: đảo thứ tự bảng thành LEFT dễ đọc hơn

-- ④ FULL OUTER JOIN — mọi hàng cả hai bên
--   Rất hiếm trong OLTP. Thường là dấu hiệu mô hình có vấn đề,
--   hoặc bạn đang đối soát hai nguồn dữ liệu

-- ⑤ CROSS JOIN — tích Descartes, không điều kiện
--   Dùng có chủ đích: sinh ma trận biến thể, lấp ngày trống trong báo cáo
SELECT d::date FROM generate_series('2026-01-01'::date, '2026-01-31', '1 day') d
CROSS JOIN (SELECT 1) x;
```

### Khi nào dùng cái nào

| Câu hỏi nghiệp vụ | JOIN |
| --- | --- |
| "Đơn hàng **và** tên shop của nó" | `INNER` — đơn nào cũng có shop |
| "**Mọi** sản phẩm, kèm điểm đánh giá **nếu có**" | `LEFT` — giữ cả sản phẩm chưa ai đánh giá |
| "Sản phẩm **chưa từng** được bán" | `LEFT` + `IS NULL`, hoặc `NOT EXISTS` (mục 6) |
| "Đối soát: dòng nào có ở hệ A mà không có ở hệ B **và ngược lại**" | `FULL OUTER` |
| "Mọi tổ hợp màu × size" | `CROSS` |

> **Quy tắc thực dụng:** nếu bạn không chắc, bắt đầu bằng `INNER JOIN`. Nó cho kết quả dễ đoán nhất. Chuyển sang `LEFT` khi phát hiện mình đang **mất** hàng cần giữ.

### Kiểm chứng sự khác biệt

```sql
SELECT count(*) FROM products;                                              -- 20.000
SELECT count(*) FROM products p JOIN      reviews r ON r.product_id = p.id; -- ?
SELECT count(*) FROM products p LEFT JOIN reviews r ON r.product_id = p.id; -- ?
```

Câu 2 và 3 **đều lớn hơn** 20.000 — vì fan-out (mục 5). Câu 3 lớn hơn câu 2 đúng bằng số sản phẩm chưa có review nào.

> **Trên DB thực hành, câu 2 và câu 3 bằng nhau: 80.000.** Bạn không viết sai: sản phẩm nào cũng có đúng 4 review, nên không có hàng nào để `LEFT JOIN` "giữ lại thêm". Muốn tận mắt thấy `LEFT` khác `INNER`, ghép một cặp bảng có hàng thiếu thật — SKU và dòng đơn hàng:
>
> ```sql
> SELECT count(*) FROM skus s JOIN      order_items oi ON oi.sku_id = s.id;  -- 744.526
> SELECT count(*) FROM skus s LEFT JOIN order_items oi ON oi.sku_id = s.id;  -- 754.526
> ```
>
> Chênh đúng **10.000**: số SKU chưa từng được bán, mỗi SKU xuất hiện một lần với các cột `oi.*` là `NULL`.

---

## 4. Bẫy 1 — ON và WHERE không tương đương

Đây là lỗi phổ biến nhất khi mới dùng JOIN, và nó **âm thầm**.

### Hiện tượng

```sql
-- ❌ Đây KHÔNG còn là LEFT JOIN
SELECT p.name, r.rating
FROM products p
LEFT JOIN reviews r ON r.product_id = p.id
WHERE r.rating >= 4;

-- ✅ Đây mới là LEFT JOIN thật
SELECT p.name, r.rating
FROM products p
LEFT JOIN reviews r ON r.product_id = p.id AND r.rating >= 4;
```

Chạy cả hai và đếm — chênh lệch rất lớn.

### Vì sao

Nhớ [thứ tự xử lý logic](./02-logical-query-processing.md#3-mười-bước-theo-đúng-thứ-tự): `JOIN`/`ON` là bước ②, `WHERE` là bước ③.

```
Bước ②  LEFT JOIN chạy
        → sản phẩm không có review được GIỮ LẠI, r.rating = NULL

Bước ③  WHERE r.rating >= 4 chạy
        → NULL >= 4  cho  NULL  (module 03!)
        → WHERE chỉ giữ TRUE
        → 💥 các hàng vừa được LEFT JOIN giữ lại bị LOẠI HẾT
```

**`WHERE` đã âm thầm biến `LEFT JOIN` thành `INNER JOIN`.**

**⏸️ THỰC HÀNH 4.1** — đo chênh lệch:

```sql
SELECT count(*) AS dat_o_ON
FROM products p LEFT JOIN reviews r ON r.product_id = p.id AND r.rating >= 4;

SELECT count(*) AS dat_o_WHERE
FROM products p LEFT JOIN reviews r ON r.product_id = p.id
WHERE r.rating >= 4;
```

→ **Phải thấy:** `dat_o_ON` = **44.000**, `dat_o_WHERE` = **32.000**. Chênh 12.000 chính là 12.000 sản phẩm không có review nào từ 4 sao, bị `WHERE` loại mất. · **Giải thích được chưa?** Nếu chưa, đọc lại bước ② và ③ ở [module 02](./02-logical-query-processing.md#3-mười-bước-theo-đúng-thứ-tự).


### Quy tắc

> - Điều kiện lọc bảng **bên trái** → `WHERE`
> - Điều kiện lọc bảng **bên phải của LEFT JOIN** → `ON`
> - Với `INNER JOIN`, đặt ở đâu cũng cho cùng kết quả (nhưng `ON` rõ nghĩa hơn)

### Ngoại lệ có chủ đích

Đôi khi bạn **cố ý** dùng mẫu này — đó là *anti-join*:

```sql
-- Sản phẩm CHƯA có review nào
SELECT p.name
FROM products p
LEFT JOIN reviews r ON r.product_id = p.id
WHERE r.id IS NULL;        -- ← cố ý: chỉ giữ hàng KHÔNG khớp
```

Ở đây `WHERE ... IS NULL` là mục đích, không phải tai nạn. Phân biệt được hai trường hợp là dấu hiệu bạn đã hiểu.

> Trên DB thực hành câu này trả về **0 hàng** — đúng, vì sản phẩm nào cũng có review. Cùng mẫu đó với SKU chưa bán (`skus LEFT JOIN order_items ... WHERE oi.id IS NULL`) ra **10.000** hàng.

---

## 5. Bẫy 2 — Fan-out: khi JOIN nhân bản dữ liệu

Đây là **bug nguy hiểm nhất** trong module này, vì nó ra số — chỉ là số sai.

### Hiện tượng

```sql
-- Trông hoàn toàn hợp lý
SELECT p.id, p.name, count(r.id) AS so_review, sum(oi.line_total) AS doanh_thu
FROM products p
LEFT JOIN reviews r     ON r.product_id = p.id
LEFT JOIN skus s        ON s.product_id = p.id
LEFT JOIN order_items oi ON oi.sku_id = s.id
GROUP BY p.id, p.name;
```

`doanh_thu` **sai gấp nhiều lần**. `so_review` cũng sai.

### Vì sao

Một sản phẩm có 4 review và 3 SKU. JOIN tạo ra **4 × 3 = 12** hàng cho sản phẩm đó:

```
review  sku    → hàng kết quả
  r1     s1         ✓
  r1     s2         ✓
  r1     s3         ✓
  r2     s1         ✓      mỗi review lặp 3 lần
  ...                       mỗi sku lặp 4 lần
  r4     s3         ✓
```

Rồi `count(r.id)` đếm 12 thay vì 4. `sum(oi.line_total)` cộng mỗi dòng đơn **4 lần**.

> **Đây gọi là fan-out.** Nó xảy ra bất cứ khi nào bạn JOIN **hai hoặc nhiều** bảng con từ cùng một bảng cha rồi tổng hợp.

### Cách nhận ra — dấu hiệu cảnh báo

```
🚨 BÁO ĐỘNG: query có ≥ 2 JOIN tới các bảng "nhiều"
             của cùng một bảng cha, VÀ có hàm tổng hợp
```

Khi thấy mẫu này, dừng lại và kiểm tra ngay.

### Cách kiểm tra nhanh

```sql
-- Đếm số hàng TRƯỚC khi GROUP BY
SELECT count(*)
FROM products p
LEFT JOIN reviews r      ON r.product_id = p.id
LEFT JOIN skus s         ON s.product_id = p.id
LEFT JOIN order_items oi ON oi.sku_id = s.id;
```

Nếu con số này lớn hơn nhiều so với số hàng bạn kỳ vọng → có fan-out.

**⏸️ THỰC HÀNH 5.1** — tự tạo ra fan-out và **nhìn thấy con số sai**:

```sql
-- Doanh thu ĐÚNG của sản phẩm 1
SELECT sum(oi.line_total) AS dung
FROM order_items oi JOIN skus s ON s.id = oi.sku_id
WHERE s.product_id = 1;

-- Doanh thu SAI vì fan-out (JOIN thêm reviews)
SELECT sum(oi.line_total) AS sai
FROM products p
JOIN skus s ON s.product_id = p.id
JOIN order_items oi ON oi.sku_id = s.id
LEFT JOIN reviews r ON r.product_id = p.id
WHERE p.id = 1;

-- Số review của sản phẩm 1
SELECT count(*) FROM reviews WHERE product_id = 1;
```

→ **Kiểm:** `sai / dung` có bằng đúng số review không? · **Ý nghĩa:** fan-out nhân con số lên đúng bằng số hàng của bảng con — và nó **không báo lỗi**.


### Bốn cách sửa

**① Tách thành subquery aggregate riêng — dễ hiểu nhất**

```sql
SELECT p.id, p.name, rv.so_review, dt.doanh_thu
FROM products p
LEFT JOIN (SELECT product_id, count(*) AS so_review
           FROM reviews GROUP BY product_id) rv ON rv.product_id = p.id
LEFT JOIN (SELECT s.product_id, sum(oi.line_total) AS doanh_thu
           FROM skus s JOIN order_items oi ON oi.sku_id = s.id
           GROUP BY s.product_id) dt ON dt.product_id = p.id;
```

Mỗi subquery trả về **đúng một hàng** cho mỗi `product_id` → không nhân bản.

**② `LATERAL` — gọn hơn khi cần nhiều giá trị từ cùng một bảng**

```sql
SELECT p.id, p.name, rv.so_review, rv.diem_tb
FROM products p
LEFT JOIN LATERAL (
  SELECT count(*) AS so_review, avg(rating) AS diem_tb
  FROM reviews WHERE product_id = p.id
) rv ON true;
```

**③ `count(DISTINCT ...)` — chỉ chữa được `count`, KHÔNG chữa được `sum`**

```sql
count(DISTINCT r.id)   -- ✅ đúng
sum(DISTINCT oi.line_total)  -- ❌ SAI: hai dòng đơn cùng giá trị sẽ bị gộp mất
```

> Đây là bẫy trong bẫy. `count(DISTINCT)` là cách sửa hợp lệ; `sum(DISTINCT)` **gần như luôn sai** vì nó loại bỏ các giá trị trùng hợp lệ.

**④ Subquery tương quan trong `SELECT` — đơn giản nhưng chậm nếu nhiều**

```sql
SELECT p.id, p.name,
       (SELECT count(*) FROM reviews WHERE product_id = p.id) AS so_review
FROM products p;
```

### Chọn cách nào

| Tình huống | Cách |
| --- | --- |
| Cần nhiều giá trị từ cùng một bảng con | **② LATERAL** |
| Cần từ nhiều bảng con khác nhau | **① subquery aggregate** |
| Chỉ cần đếm, một bảng con | ③ `count(DISTINCT)` hoặc ④ |
| Cần `sum` chính xác | **① hoặc ②** — không bao giờ dùng ③ |

---

## 6. Semi-join và anti-join

Hai mẫu cực kỳ thường gặp mà nhiều người không biết tên.

### Semi-join — "có tồn tại ít nhất một"

> *"Sản phẩm nào **đã từng** được bán?"*

Chú ý: bạn muốn **danh sách sản phẩm**, không muốn nhân bản theo số lần bán.

```sql
-- ✅ EXISTS — đúng và nhanh
SELECT p.id, p.name FROM products p
WHERE EXISTS (SELECT 1 FROM skus s JOIN order_items oi ON oi.sku_id = s.id
              WHERE s.product_id = p.id);

-- ⚠️ JOIN + DISTINCT — cùng kết quả nhưng làm nhiều việc thừa
SELECT DISTINCT p.id, p.name FROM products p
JOIN skus s ON s.product_id = p.id
JOIN order_items oi ON oi.sku_id = s.id;
```

`EXISTS` **dừng ngay khi tìm thấy hàng đầu tiên**. `JOIN + DISTINCT` ghép hết rồi mới loại trùng.

Trên DB thực hành cả hai đều trả về **16.000** sản phẩm — nhưng hãy `EXPLAIN (ANALYZE)` cả hai để thấy chênh lệch công việc.

> `SELECT 1` trong `EXISTS` là quy ước: nội dung không quan trọng, chỉ có sự tồn tại của hàng mới quan trọng. Viết `SELECT *` cũng được, PostgreSQL không đọc cột nào cả.

### Anti-join — "không tồn tại cái nào"

> *"Sản phẩm nào **chưa từng** được bán?"*

```sql
-- ✅ NOT EXISTS — khuyến nghị
SELECT p.id FROM products p
WHERE NOT EXISTS (SELECT 1 FROM skus s JOIN order_items oi ON oi.sku_id = s.id
                  WHERE s.product_id = p.id);

-- ✅ LEFT JOIN ... IS NULL — ghép skus với order_items TRƯỚC (trong ngoặc), rồi mới LEFT JOIN
SELECT p.id FROM products p
LEFT JOIN (skus s JOIN order_items oi ON oi.sku_id = s.id)
       ON s.product_id = p.id
WHERE oi.id IS NULL;

-- ❌ NOT IN — SAI vì order_items.sku_id có NULL (module 03 mục 5). Câu này đếm SKU.
SET work_mem = '16MB';  -- thiếu dòng này, câu dưới chạy NHIỀU PHÚT (module 03 mục 5)
SELECT count(*) FROM skus s WHERE s.id NOT IN (SELECT sku_id FROM order_items);
RESET work_mem;
```

**Trên DB thực hành:** `NOT EXISTS` → **4.000** sản phẩm · `LEFT JOIN (...) IS NULL` → **4.000** · `NOT IN` ở mức SKU → **0** ❌ (đáng lẽ là 10.000 SKU)

`NOT IN` sai vì 5.474 dòng `order_items` có `sku_id = NULL` (mô phỏng SKU đã bị xóa). Bảng so sánh đầy đủ ở [module 03 mục 5](./03-null-and-three-valued-logic.md#5-cái-bẫy-not-in).

> ⚠️ **Bẫy khi viết anti-join qua hai bảng.** Viết thẳng hai `LEFT JOIN` nối tiếp:
>
> ```sql
> SELECT p.id FROM products p
> LEFT JOIN skus s         ON s.product_id = p.id
> LEFT JOIN order_items oi ON oi.sku_id = s.id
> WHERE oi.id IS NULL;
> ```
>
> câu này ra **10.000** hàng, không phải 4.000. Nó trả về một hàng cho **mỗi SKU chưa bán**, tức là đang hỏi *"sản phẩm có **ít nhất một** SKU chưa bán"* — câu hỏi khác hẳn. Một sản phẩm có 3 SKU, bán được 1, vẫn lọt vào danh sách. (Trên DB thực hành, `count(DISTINCT p.id)` của câu này tình cờ cũng ra 4.000, vì SKU chưa bán chỉ nằm ở các sản phẩm chưa bán gì; dữ liệu thật thì không may như vậy.) Ngoặc trong câu đúng ở trên buộc `skus JOIN order_items` thành **một** khối "SKU đã bán" trước, rồi mới hỏi sản phẩm có khớp khối đó không. `NOT EXISTS` diễn đạt cùng ý mà không cần mẹo này — thêm một lý do để mặc định dùng nó.

> **Ghi nhớ:** `EXISTS`/`NOT EXISTS` nên là lựa chọn mặc định của bạn cho hai mẫu này. Chúng an toàn với `NULL`, diễn đạt ý định rõ nhất, và PostgreSQL tối ưu chúng thành semi/anti-join chuyên dụng.

---

## 7. Self join

JOIN một bảng với chính nó. Dùng khi dữ liệu có quan hệ **nội bộ**.

### Ví dụ: cây phân cấp

Bảng `comments` của dự án chính có `parent_id` trỏ về chính nó:

```sql
SELECT c.id, c.content AS tra_loi, p.content AS binh_luan_goc
FROM comments c
LEFT JOIN comments p ON p.id = c.parent_id;
```

**Bắt buộc dùng alias khác nhau** (`c` và `p`) — nếu không PostgreSQL không biết bạn đang nói tới bản sao nào.

### Ví dụ: so sánh các hàng với nhau

```sql
-- Cặp SKU của shop 1 có giá chênh nhau hơn 4,8 triệu
SELECT pa.name AS sp_a, a.price AS gia_a, pb.name AS sp_b, b.price AS gia_b
FROM skus a
JOIN products pa ON pa.id = a.product_id          -- skus không có tên, lấy tên từ products
JOIN products pb ON pb.shop_id = pa.shop_id       -- ← CÙNG shop
JOIN skus b      ON b.product_id = pb.id
                AND a.id < b.id                   -- ← tránh trùng cặp và tự ghép
WHERE pa.shop_id = 1
  AND abs(a.price - b.price) > 4800000
ORDER BY a.id, b.id;
```

Kết quả: **13** cặp, chạy trong vài mili giây. Shop 1 chỉ có 100 SKU, nên số cặp phải xét là khoảng 100 × 100 / 2 = 5.000.

Điều kiện `a.id < b.id` là mẹo kinh điển: nó loại bỏ cả cặp trùng lặp (A-B và B-A) lẫn trường hợp tự ghép với chính mình (A-A). Nhờ nó, `abs(...)` bắt được chênh lệch theo cả hai chiều mà không đếm một cặp hai lần.

> Self join trên bảng lớn rất đắt — nó là JOIN của bảng với chính nó. Bỏ dòng `WHERE pa.shop_id = 1` thì số cặp phải xét nhảy lên khoảng **7,5 triệu** (200 shop, mỗi shop 100–400 SKU); bỏ luôn điều kiện cùng shop thì là 50.000 × 50.000 / 2 ≈ **1,25 tỷ** cặp. Luôn khóa self join bằng một điều kiện bằng (`=`) trước khi so sánh lỏng. Với cây sâu, [`WITH RECURSIVE`](./06-subqueries-and-ctes.md) thường tốt hơn. Với so sánh hàng liền kề, [window function](./07-window-functions.md) gần như luôn nhanh hơn.

---

## 8. Cú pháp nên tránh

### `NATURAL JOIN` — đừng bao giờ dùng

```sql
SELECT * FROM orders NATURAL JOIN shops;   -- ❌
```

Nó tự động ghép theo **mọi cột trùng tên**. Nghe tiện, nhưng:

- Thêm một cột trùng tên vào bảng bất kỳ → query **âm thầm đổi ý nghĩa**
- Cả `orders` và `shops` đều có `id` → nó ghép `orders.id = shops.id`, hoàn toàn vô nghĩa
- Đọc code không biết nó ghép theo cột nào

> Đây là tính năng mà mọi hướng dẫn nghiêm túc đều khuyên tránh. Rủi ro lớn, lợi ích chỉ là gõ ít hơn vài ký tự.

### `USING` — dùng được, có điều kiện

`USING (cot)` là cách viết tắt của `ON a.cot = b.cot`, dùng khi hai bảng có cột **cùng tên và cùng nghĩa**:

```sql
-- order_items.sku_id và inventories.sku_id cùng chỉ một SKU → USING hợp lý
SELECT oi.id, sku_id, i.stock_on_hand        -- sku_id không cần tiền tố: hai cột đã gộp làm một
FROM order_items oi JOIN inventories i USING (sku_id)
ORDER BY oi.id LIMIT 3;
```

Cái bẫy: `USING` chỉ kiểm **tên**, không kiểm **nghĩa**.

```sql
SELECT count(*) FROM order_items JOIN skus USING (id);   -- 50.000, không báo lỗi
```

Câu này ghép `order_items.id = skus.id` — mã dòng đơn bằng mã SKU — hoàn toàn vô nghĩa, nhưng chạy êm và ra một con số trông hợp lý. An toàn hơn `NATURAL` vì bạn chỉ rõ cột, nhưng nó vẫn dựa vào việc đặt tên. **Mặc định dùng `ON`**; chỉ dùng `USING` khi schema đặt tên khóa ngoại nhất quán (`sku_id` ở mọi bảng đều là SKU).

### JOIN kiểu cũ với dấu phẩy — tránh

```sql
-- ❌ Cú pháp cũ (SQL-89)
SELECT * FROM orders o, shops s WHERE s.id = o.shop_id;

-- ✅ Cú pháp chuẩn (SQL-92), dùng cái này
SELECT * FROM orders o JOIN shops s ON s.id = o.shop_id;
```

Lý do: với cú pháp cũ, **quên điều kiện JOIN thì không có dấu hiệu gì** — bạn chỉ nhận được tích Descartes im lặng. Với `JOIN ... ON`, thiếu `ON` là lỗi cú pháp.

---

## 9. Ghép theo chiều dọc: UNION, INTERSECT, EXCEPT

JOIN ghép **theo chiều ngang**: lấy cột của bảng kia gắn thêm vào **cùng một hàng**. Có một kiểu ghép thứ hai: **theo chiều dọc** — chồng các hàng của hai kết quả lên nhau. Đó là ba phép tập hợp ∪ ∩ − đã gặp ở [module 01](./01-relational-model.md#5-tám-phép-toán-quan-hệ).

```
JOIN — thêm CỘT                       UNION — thêm HÀNG
 orders        shops                   câu 1:  Hà Nội
 id | shop_id  id | name                       TP.HCM
  1 |  8   ⋈    8 | Shop 8             câu 2:  Hà Nội
                                               Cần Thơ
 → id | shop_id | name                 → Hà Nội, TP.HCM, Cần Thơ   (UNION bỏ trùng)
    1 |    8    | Shop 8
```

| Phép | Giữ hàng nào | Loại trùng? |
| --- | --- | --- |
| `A UNION B` | có ở A **hoặc** B | ✅ có |
| `A UNION ALL B` | mọi hàng của A, rồi mọi hàng của B | ❌ không |
| `A INTERSECT B` | có ở **cả** A và B | ✅ có |
| `A EXCEPT B` | có ở A, **không** có ở B | ✅ có |

### Ba luật ghép

1. **Cùng số cột.** `SELECT city, id ... UNION SELECT city ...` → `ERROR: each UNION query must have the same number of columns`.
2. **Cột tương ứng phải cùng kiểu**, và được ghép **theo vị trí**, không theo tên. `SELECT city ... UNION SELECT id ...` → `ERROR: UNION types text and bigint cannot be matched`. Còn hai cột cùng kiểu nhưng khác nghĩa thì PostgreSQL ghép êm — cẩn thận thứ tự cột.
3. **Tên cột lấy từ câu đầu tiên**, và `ORDER BY` / `LIMIT` viết **một lần ở cuối**, áp lên toàn bộ kết quả đã ghép.

Một chi tiết về NULL: phép tập hợp coi hai `NULL` là **giống nhau** khi loại trùng — y như `DISTINCT` và `GROUP BY` ([module 03 mục 4](./03-null-and-three-valued-logic.md#4-null-trong-mười-ngữ-cảnh)). `EXCEPT` vì thế an toàn với NULL, khác hẳn `NOT IN`.

### `UNION` hay `UNION ALL`

`UNION` phải **loại trùng**, nên plan có thêm một node `HashAggregate` (hoặc `Sort` + `Unique`) đè lên trên. `UNION ALL` chỉ nối hai luồng hàng (`Append`) rồi trả về. Trên DB thực hành, `UNION` hai bảng `customers` và `shops` chậm hơn `UNION ALL` khoảng **1,5–2 lần**; trên bảng lớn, bước loại trùng còn có thể tràn ra đĩa.

> **Quy tắc:** mặc định viết `UNION ALL`. Chỉ dùng `UNION` khi bạn **thật sự cần** loại trùng — và khi đó, hãy tự hỏi vì sao hai nguồn lại có hàng trùng.

**⏸️ THỰC HÀNH 9.1**

```sql
-- Thành phố có khách hàng, nhưng chưa từng có đơn bị hủy
SELECT city FROM customers WHERE city IS NOT NULL
EXCEPT
SELECT c.city FROM orders o JOIN customers c ON c.id = o.customer_id
WHERE o.status = 'cancelled'
ORDER BY city;

-- Cùng hai nguồn, UNION vs UNION ALL
SELECT count(*) FROM (SELECT city FROM customers UNION     SELECT city FROM shops) t;
SELECT count(*) FROM (SELECT city FROM customers UNION ALL SELECT city FROM shops) t;
```

→ **Phải thấy:** câu `EXCEPT` ra 4 thành phố — `Cần Thơ`, `Đà Nẵng`, `Hải Phòng`, `Hà Nội` — thiếu đúng `TP.HCM` (mọi đơn hủy trên DB thực hành đều của khách TP.HCM). Hai câu đếm ra **6** và **50.200**. · **Ý nghĩa:** 6 = 5 thành phố + 1 hàng `NULL` (`UNION` gom các NULL làm một); 50.200 = 50.000 khách + 200 shop, không bỏ hàng nào. Thêm `EXPLAIN (ANALYZE)` trước hai câu đếm để thấy node `HashAggregate` mà `UNION ALL` không có.

> **Khi nào dùng cái nào:** cần **thêm thông tin** về cùng một thực thể (đơn kèm tên shop) → JOIN. Cần **gộp danh sách** cùng loại từ nhiều nguồn (email khách + email nhân viên để gửi thông báo, đơn năm nay + đơn trong bảng lưu trữ) → `UNION ALL`.

---

## 10. Ba thuật toán JOIN

Bạn không chọn thuật toán — optimizer chọn. Nhưng biết chúng giúp bạn **đọc `EXPLAIN`** và hiểu vì sao query chậm.

| Thuật toán | Cách chạy | Tốt khi | Dấu hiệu xấu |
| --- | --- | --- | --- |
| **Nested Loop** | Với mỗi hàng bên ngoài, tìm hàng bên trong | Một bên **rất nhỏ**, bên kia có index | `loops` lớn trong `EXPLAIN` |
| **Hash Join** | Dựng bảng băm từ bên nhỏ, quét bên lớn | Hai bên lớn, JOIN bằng `=` | `Batches > 1` = tràn đĩa |
| **Merge Join** | Cả hai bên đã sắp, ghép song song | Cả hai đã có index sắp sẵn | Có `Sort` tốn kém phía trước |

```sql
EXPLAIN (ANALYZE)
SELECT o.id, s.name FROM orders o JOIN shops s ON s.id = o.shop_id;
```

Thử ép PostgreSQL đổi thuật toán để thấy khác biệt:

```sql
SET enable_hashjoin = off;
EXPLAIN (ANALYZE) SELECT ...;     -- giờ nó chọn gì?
SET enable_hashjoin = on;         -- ⚠️ NHỚ bật lại
```

> Đây là công cụ **học tập và chẩn đoán**, không phải giải pháp. Đừng bao giờ tắt các tham số này trong code production.

Chi tiết đầy đủ ở [track 3 · Engine Internals](../3-engine-internals/) và [track 5 · Performance](../5-performance/01-indexing-and-explain.md).

---

## 11. Trade-offs

| JOIN cho bạn | Cái giá |
| --- | --- |
| Chuẩn hóa được: mỗi sự thật lưu một lần | Mỗi truy vấn phải ghép lại → phức tạp hơn |
| Optimizer tự chọn thuật toán và thứ tự | Không kiểm soát được; phải đọc `EXPLAIN` khi chậm |
| Diễn đạt được quan hệ phức tạp trong một câu | Dễ vô tình fan-out → **số sai mà không có lỗi** |
| `LEFT JOIN` giữ được hàng không khớp | Rất dễ vô hiệu hóa bằng `WHERE` đặt sai chỗ |
| FK đảm bảo JOIN luôn tìm thấy hàng cha | FK phải tự tạo index, nếu không JOIN rất chậm |

### Khi nào **không** nên JOIN

| Tình huống | Làm gì thay thế |
| --- | --- |
| Cần "có tồn tại không" | `EXISTS` — dừng sớm, không ghép |
| Cần top N của mỗi nhóm | `LATERAL` hoặc window function |
| Cần nhiều bảng con rồi tổng hợp | Subquery aggregate riêng từng bảng |
| JOIN 8+ bảng trong một câu | Tách thành CTE cho dễ đọc; cân nhắc denormalize có chủ đích |
| Dữ liệu là snapshot bất biến (dòng đơn hàng) | **Không JOIN** — đã sao chép sẵn giá và tên |

Dòng cuối đáng nhấn mạnh: `order_items` trong DB thực hành có `product_name` và `unit_price` được **snapshot**. Bạn **không nên** JOIN sang `skus` để lấy tên/giá hiện tại — làm vậy là phá hỏng tính bất biến của hóa đơn. Lý do đầy đủ ở [doc database diagram](../2-data-modeling/02-database-diagram.md#7-khám-bệnh-hiện-trạng--9-phát-hiện).

---

## 12. Bài tập

### Bài 1 — Chứng minh JOIN = CROSS JOIN + WHERE

```sql
SELECT count(*) FROM orders;                       -- 300.000
SELECT count(*) FROM shops;                        -- 200
SELECT count(*) FROM orders CROSS JOIN shops;      -- đoán trước!
SELECT count(*) FROM orders o JOIN shops s ON s.id = o.shop_id;
```

Rồi `EXPLAIN` cả hai phiên bản (`JOIN ... ON` và `CROSS JOIN ... WHERE`). Chúng có **cùng** kế hoạch không? Nếu có, điều đó nói lên gì về optimizer?

<details><summary>Đáp án</summary>

Tích Descartes cho **60.000.000** cặp. INNER JOIN cho **300.000** hàng vì mỗi đơn khớp đúng một shop qua FK bắt buộc. Câu sau tương đương INNER JOIN và PostgreSQL có thể chọn cùng plan:

```sql
EXPLAIN SELECT count(*)
FROM orders o CROSS JOIN shops s
WHERE s.id = o.shop_id;
```

</details>

### Bài 2 — Tự tạo bug ON/WHERE ⭐

```sql
-- a) Đếm kết quả của LEFT JOIN đúng
SELECT count(*) FROM products p
LEFT JOIN reviews r ON r.product_id = p.id AND r.rating >= 4;

-- b) Đếm khi đẩy điều kiện xuống WHERE
SELECT count(*) FROM products p
LEFT JOIN reviews r ON r.product_id = p.id
WHERE r.rating >= 4;
```

Chênh bao nhiêu? **Giải thích bằng thứ tự bước ② và ③** ở [module 02](./02-logical-query-processing.md).

Rồi viết câu trả lời cho: *"Liệt kê mọi sản phẩm, kèm số review từ 4 sao trở lên (0 nếu không có)"*. Chú ý: `count` phải ra **0**, không phải `NULL`.

<details><summary>Đáp án</summary>

Bản a trả **44.000**, bản b trả **32.000**. Bước ② của a giữ 12.000 sản phẩm không có review đủ điểm. Với b, các dòng bổ sung `NULL` và các review dưới 4 sao bị loại ở bước ③. Để đếm đúng, giữ điều kiện điểm trong `ON` và đếm khóa của review:

```sql
SELECT p.id, count(r.id) AS so_review
FROM products p
LEFT JOIN reviews r ON r.product_id = p.id AND r.rating >= 4
GROUP BY p.id
ORDER BY p.id;
```

</details>

### Bài 3 — Tự tạo bug fan-out ⭐⭐

```sql
-- 1. Chạy câu SAI ở mục 5, ghi lại doanh_thu của product_id = 1
-- 2. Tính doanh thu ĐÚNG của product_id = 1 bằng query riêng
-- 3. So sánh. Sai gấp mấy lần?
-- 4. Con số "gấp mấy lần" đó có bằng số review của sản phẩm đó không?
-- 5. Sửa bằng CẢ BỐN cách ở mục 5
-- 6. EXPLAIN (ANALYZE) cả bốn, so thời gian
```

Bước 4 là bước quan trọng nhất — nó cho bạn **quy luật** của fan-out, không chỉ hiện tượng.

> Bài này là bài giá trị nhất module. Fan-out là bug mà kỹ sư nhiều năm kinh nghiệm vẫn mắc, vì nó không báo lỗi.

<details><summary>Đáp án</summary>

Mỗi dòng bán của sản phẩm 1 khớp cả **4** review, nên tổng sai gấp 4. Tính tổng chỉ trên các dòng bán để kiểm tra:

```sql
SELECT sum(oi.line_total) AS doanh_thu
FROM skus s
JOIN order_items oi ON oi.sku_id = s.id
WHERE s.product_id = 1;
```

Bốn mẫu ở [mục 5](#5-bẫy-2--fan-out-khi-join-nhân-bản-dữ-liệu) tách phép tính theo từng quan hệ con. So các bản với cùng phạm vi `p.id = 1`. Đọc số hàng trung gian và thời gian thực đo. `sum(DISTINCT line_total)` có thể bỏ mất hai dòng bán hợp lệ tình cờ cùng số tiền.

</details>

### Bài 4 — Semi-join vs anti-join

Viết **ba** cách cho mỗi câu, rồi `EXPLAIN (ANALYZE)` so sánh:

1. Sản phẩm **đã từng** được bán
2. Sản phẩm **chưa từng** được bán
3. Khách hàng **chưa từng** đặt đơn nào
4. Shop có **ít nhất một** đơn bị hủy

Với câu 2 và 3, thử cả `NOT IN` — nó có cho kết quả đúng không? Vì sao? (Nhớ `SET work_mem = '16MB';` trước khi chạy `NOT IN` với subquery — với mặc định 4 MB, cả câu ② lẫn câu ③ đều chạy từ một tới nhiều phút. Xem [module 03 mục 5](./03-null-and-three-valued-logic.md#5-cái-bẫy-not-in).)

<details><summary>Đáp án</summary>

**Đáp án để tự chấm:** ① 16.000 · ② 4.000 · ③ **0** · ④ **8**. Nếu `NOT IN` cho bạn **0** ở câu ② → bạn vừa tái hiện đúng cái bẫy.

> Câu ③ ra 0 là đúng: trên DB thực hành, khách nào cũng có đúng 6 đơn. `NOT IN (SELECT customer_id FROM orders)` cũng ra 0 — nhưng ở đây là 0 **thật**, vì `orders.customer_id` là `NOT NULL`. Hai con số 0 giống nhau, hai lý do khác nhau. Câu ④ ra 8 vì mọi đơn hủy dồn vào đúng 8 shop.

Giá trị tham chiếu theo thứ tự là **16.000**, **4.000**, **0**, **8**. Với câu 1 dùng `EXISTS`, `IN` trên tập SKU đã bán hoặc `JOIN` rồi `DISTINCT p.id`. Với câu 2 dùng `NOT EXISTS`, `LEFT JOIN` vào tập đã bán rồi `IS NULL`, hoặc `EXCEPT`. Với câu 3 có thể thay `EXCEPT` bằng `NOT IN (SELECT customer_id FROM orders)` vì cột đó `NOT NULL`. Câu 4 dùng `EXISTS`, `IN` hoặc `JOIN` rồi `DISTINCT s.id`, cùng điều kiện `status = 'cancelled'`.

Gợi ý SQL cho câu 2. `NOT IN` trực tiếp trên `order_items.sku_id` có thể bị `NULL` làm sai kết quả. `JOIN` trước tạo tập ID sản phẩm đã bán, và `skus.product_id` là `NOT NULL`.

```sql
SELECT p.id FROM products p
WHERE p.id NOT IN (
    SELECT s.product_id
    FROM skus s JOIN order_items oi ON oi.sku_id = s.id
);
```

</details>

### Bài 5 — Tám câu hỏi nghiệp vụ

Viết SQL, và với mỗi câu tự hỏi *"có fan-out không?"*:

1. Mỗi shop có bao nhiêu sản phẩm đang bán (`status = 'published'`, chưa xóa)?
2. Top 10 sản phẩm doanh thu cao nhất (đơn `delivered`), kèm tên shop và tên danh mục
3. Sản phẩm có review nhưng **chưa bao giờ** được bán
4. Khách hàng đã mua ở **nhiều hơn 3 shop** khác nhau
5. Mỗi danh mục: số sản phẩm, số SKU, tồn kho tổng — **một câu, không fan-out**
6. Đơn hàng có **nhiều hơn 3 dòng**, kèm tên khách
7. Sản phẩm mà **mọi** SKU đều hết hàng (gợi ý: `NOT EXISTS` với điều kiện ngược)
8. Cặp sản phẩm cùng danh mục có chênh lệch giá trung bình > 2 triệu

Câu 5 và 7 là hai câu khó nhất. Câu 7 đặc biệt đáng suy nghĩ: *"mọi SKU đều hết"* diễn đạt thế nào bằng `NOT EXISTS`?

<details><summary>Đáp án</summary>

1. **200** hàng nếu giữ cả shop không có sản phẩm nào đang bán (10 shop, đếm ra 0) — `LEFT JOIN` và điều kiện lọc sản phẩm nằm ở `ON`; **190** hàng nếu dùng `INNER JOIN`. Tổng cộng **15.791** sản phẩm.
2. Đứng đầu là sản phẩm **10761**, doanh thu **607.050.000**. Hạng 10 là sản phẩm **14565**, **590.340.000**. Doanh thu tính từ `order_items.line_total` (giá snapshot).
3. **4.000** — sản phẩm nào cũng có review, nên đây chính là tập sản phẩm chưa bán.
4. **0** — quirk của DB thực hành: mỗi khách chỉ mua ở **một** shop. Kiểm bằng `max(count(DISTINCT shop_id))` theo khách.
5. 12 danh mục; cộng ba cột lại phải ra **20.000** sản phẩm · **50.000** SKU · **11.497.924** tồn kho. Nếu tổng SKU hay tồn kho lớn hơn, bạn vừa bị fan-out.
6. **75.000** đơn.
7. **837** sản phẩm. Gợi ý: "mọi SKU đều hết" = "không tồn tại SKU nào **còn** hàng" (và sản phẩm có ít nhất một SKU).
8. Khoảng **2,7 triệu** cặp (chính xác 2.732.569, tính trên giá trung bình các SKU của mỗi sản phẩm, mỗi cặp đếm một lần). Câu này chạy vài giây — nó là self join cỡ triệu cặp.

</details>

### Bài 6 — Đọc EXPLAIN

Với câu ở bài 5 số 2, chạy `EXPLAIN (ANALYZE, BUFFERS)` và trả lời:

- PostgreSQL dùng thuật toán JOIN nào cho mỗi JOIN?
- Node nào tốn thời gian nhất (nhớ nhân với `loops`)?
- Thử `SET enable_hashjoin = off` → nó đổi sang gì, nhanh hay chậm hơn?
- `rows` dự đoán có lệch nhiều so với `rows` thực tế không?

<details><summary>Đáp án</summary>

Ví dụ cho bài 5 câu 2, dùng số tiền đã ghi trên dòng đơn. Chạy plan này lần lượt với cấu hình mặc định và với `enable_hashjoin = off`, rồi `RESET enable_hashjoin`.

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id, p.name, sh.name AS shop, c.name AS category,
       sum(oi.line_total) AS doanh_thu
FROM order_items oi
JOIN orders o ON o.id = oi.order_id AND o.status = 'delivered'
JOIN skus s ON s.id = oi.sku_id
JOIN products p ON p.id = s.product_id
JOIN shops sh ON sh.id = p.shop_id
JOIN categories c ON c.id = p.category_id
GROUP BY p.id, sh.name, c.name
ORDER BY doanh_thu DESC, p.id
LIMIT 10;
```

Mỗi node nêu loại JOIN thực tế. Với một node lặp nhiều lần, `actual time` và `actual rows` được lấy trung bình mỗi vòng. So thời gian đầu ra nhân `loops` để tìm đoạn đắt, nhớ rằng thời gian của node cha gồm thời gian của node con. Dùng `Execution Time` của cả plan để so nhanh chậm và so `rows` ước lượng với `actual rows` trên cùng node.

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được JOIN = tích Descartes + lọc, và vì sao `LEFT JOIN` là ngoại lệ
- [ ] Biết khi nào đặt điều kiện ở `ON` và khi nào ở `WHERE`, **giải thích bằng thứ tự bước**
- [ ] **Nhận ra fan-out khi đọc một query**, trước khi chạy
- [ ] Biết `count(DISTINCT)` chữa được fan-out cho `count` nhưng `sum(DISTINCT)` thì sai
- [ ] Dùng `EXISTS`/`NOT EXISTS` làm mặc định cho semi/anti-join
- [ ] Biết vì sao không bao giờ dùng `NATURAL JOIN`
- [ ] Đọc được `EXPLAIN` và nhận ra ba thuật toán JOIN
- [ ] **Đã tự tạo ra bug fan-out ở bài 3** và thấy con số sai gấp mấy lần

---

**Tiếp theo:** [05 — Gom nhóm và tổng hợp](./05-aggregation-and-grouping.md)

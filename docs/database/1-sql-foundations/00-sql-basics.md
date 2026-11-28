# 00 — SQL cơ bản: câu lệnh đầu tiên đến câu lệnh an toàn

> Module này dành cho người **chưa từng viết SQL**, hoặc đã viết nhưng toàn là copy từ Stack Overflow.
>
> Đọc xong, bạn phải tự gõ được những câu hỏi dữ liệu đơn giản mà không cần tra: *"có bao nhiêu shop ở Hà Nội?"*, *"10 SKU đắt nhất là gì?"*, *"khách nào có email như thế này?"*. Các module sau sẽ dạy bạn **vì sao** SQL chạy như vậy. Module này dạy bạn **gõ được** trước đã.

**Thời lượng:** 1 tuần, khoảng 8 giờ, trong đó ít nhất 5 giờ là gõ lệnh.

> ### ⚠️ Bước 0 — dựng DB thực hành TRƯỚC khi đọc tiếp (khoảng 15–30 phút, làm một lần)
>
> Mọi mốc **⏸️ THỰC HÀNH** trong giáo trình chạy trên một database có sẵn dữ liệu (9 bảng, 1,3 triệu hàng). Database đó **chưa tồn tại** cho tới khi bạn tự dựng. Làm theo [Lab 01 — Dựng môi trường thực hành](../labs/01-setup.md): chạy PostgreSQL bằng Docker, nạp dữ liệu bằng **một lệnh** `bash docs/database/labs/reset.sh`, rồi mở `psql`.
>
> **Xong khi:** màn hình in `✅ DB sẵn sàng.` và bạn thấy dấu nhắc `lab=#` (hoặc `lab=>`). Đó là nơi bạn gõ mọi câu SQL trong module này.
>
> Bị lỗi `permission denied`, `psql: command not found`? Xem [Gặp sự cố](../labs/01-setup.md#gặp-sự-cố). **Đừng đọc module này mà không có DB**: bạn sẽ hiểu được khoảng 30%, và 30% đó sẽ quên trong một tuần.

**Khởi động.** Đoán xem câu này trả về **mấy hàng** và **con số nào** — viết ra giấy trước, rồi mới chạy:

```sql
SELECT count(*) AS so_shop FROM shops;
```

<details>
<summary>Đối chiếu</summary>

**Một hàng**, giá trị **200**. `count(*)` gom cả bảng lại thành một con số. Giờ đổi `count(*)` thành `*` và đoán lại: bao nhiêu hàng, bao nhiêu cột?

</details>

Muốn khởi động nhẹ hơn với vài hàng dữ liệu bạn nhìn thấy hết trên một màn hình? Chơi [Gian hàng ba phút](../labs/02-mini-sql.md) trước.

---

## Mục lục

1. [Overview — SQL là gì, và vì sao nó khác mọi thứ bạn đã học](#1-overview--sql-là-gì-và-vì-sao-nó-khác-mọi-thứ-bạn-đã-học)
2. [Mental model — bạn đặt câu hỏi, database lo cách trả lời](#2-mental-model--bạn-đặt-câu-hỏi-database-lo-cách-trả-lời)
3. [psql — công cụ bạn sẽ dùng mỗi ngày](#3-psql--công-cụ-bạn-sẽ-dùng-mỗi-ngày)
4. [SELECT và FROM — lấy cột nào, từ bảng nào](#4-select-và-from--lấy-cột-nào-từ-bảng-nào)
5. [WHERE — lọc hàng](#5-where--lọc-hàng)
6. [LIKE và ILIKE — tìm theo mẫu](#6-like-và-ilike--tìm-theo-mẫu)
7. [ORDER BY và LIMIT — sắp xếp và cắt](#7-order-by-và-limit--sắp-xếp-và-cắt)
8. [Tính toán, ép kiểu, và bẫy chia số nguyên](#8-tính-toán-ép-kiểu-và-bẫy-chia-số-nguyên)
9. [Hàm chuỗi và hàm thời gian](#9-hàm-chuỗi-và-hàm-thời-gian)
10. [CASE, COALESCE, DISTINCT](#10-case-coalesce-distinct)
11. [Hai thói quen an toàn: sandbox và tham số hóa](#11-hai-thói-quen-an-toàn-sandbox-và-tham-số-hóa)
12. [Xem trước: GROUP BY, count/sum và JOIN](#12-xem-trước-group-by-countsum-và-join)
13. [Khi nào KHÔNG nên viết như trong module này](#13-khi-nào-không-nên-viết-như-trong-module-này)
14. [Trade-offs](#14-trade-offs)
15. [Bài tập](#15-bài-tập)

---

## 1. Overview — SQL là gì, và vì sao nó khác mọi thứ bạn đã học

**SQL** (Structured Query Language) là ngôn ngữ để **hỏi** và **thay đổi** dữ liệu nằm trong database quan hệ. Mọi database quan hệ lớn (PostgreSQL, MySQL, SQL Server, Oracle, SQLite) đều nói SQL. Mỗi hệ có vài phương ngữ riêng, nhưng phần lõi giống nhau đến 90%.

### Vấn đề SQL giải quyết

Hãy tưởng tượng bạn không có SQL. Muốn biết *"có bao nhiêu đơn đã giao ở Hà Nội tháng này"*, bạn phải tự viết code:

```js
let count = 0
for (const order of readAllOrdersFromDisk()) {         // đọc 300.000 đơn
  if (order.status !== 'delivered') continue
  const customer = findCustomer(order.customer_id)      // tìm khách thế nào cho nhanh?
  if (customer.city === 'Hà Nội' && isThisMonth(order.placed_at)) count++
}
```

Code này có ba vấn đề: nó **chậm** (đọc hết mọi thứ), nó **phải viết lại** cho mỗi câu hỏi mới, và **bạn** phải tự nghĩ cách tìm khách hàng nhanh.

SQL đảo ngược chuyện đó. Bạn chỉ **mô tả kết quả bạn muốn**:

```sql
SELECT count(*)
FROM orders o
JOIN customers c ON c.id = o.customer_id
WHERE o.status = 'delivered' AND c.city = 'Hà Nội';
```

Còn *đọc bảng nào trước, dùng index nào, ghép hai bảng bằng thuật toán gì* thì database tự quyết. Đây là khác biệt lớn nhất giữa SQL và JavaScript/Python mà bạn đã quen:

| Ngôn ngữ **mệnh lệnh** (JS, Python) | Ngôn ngữ **khai báo** (SQL) |
| --- | --- |
| Bạn viết **cách làm**: lặp, kiểm tra, cộng dồn | Bạn viết **muốn gì**: điều kiện, cột, thứ tự |
| Bạn chịu trách nhiệm về tốc độ | Database chịu trách nhiệm (phần lớn) về tốc độ |
| Đọc code thấy ngay nó chạy thế nào | Phải hỏi database (`EXPLAIN`) mới biết nó chạy thế nào |

> Chưa cần hiểu `JOIN` trong câu trên. Bạn sẽ học nó ở [module 04](./04-joins-from-first-principles.md). Điều cần nhớ bây giờ là **bạn nói "cái gì", database lo "thế nào"**.

---

## 2. Mental model — bạn đặt câu hỏi, database lo cách trả lời

Hãy nghĩ về database như **một thủ thư rất giỏi** trong một thư viện khổng lồ.

- Bạn không vào kho tự lục từng kệ. Bạn đưa thủ thư một **phiếu yêu cầu** viết theo mẫu cố định: *"Tôi cần [những thông tin này], từ [kệ này], với [điều kiện này], xếp theo [thứ tự này], tối đa [N] cuốn."*
- Thủ thư biết kho được sắp xếp thế nào, có mục lục (index) nào, và tự chọn cách lấy nhanh nhất.
- Phiếu yêu cầu **có mẫu cố định**. Viết sai mẫu, thủ thư trả lại phiếu ngay (lỗi cú pháp). Viết đúng mẫu nhưng hỏi sai câu, thủ thư vẫn mang về đúng thứ bạn hỏi, dù đó không phải thứ bạn *định* hỏi (bug logic).

Phiếu yêu cầu đó chính là câu `SELECT`:

```sql
-- Khung mẫu: phần trong <...> là chỗ bạn điền, không chạy được nguyên trạng
SELECT   <những cột cần lấy>
FROM     <bảng nào>
WHERE    <điều kiện giữ hàng>
ORDER BY <xếp theo gì>
LIMIT    <tối đa bao nhiêu hàng>;
```

Năm dòng này là nội dung chính của module. Mọi thứ còn lại trong track 1 là thêm phần vào phiếu (`GROUP BY`, `JOIN`, window...) và hiểu thủ thư đọc phiếu theo thứ tự nào.

> **Điều quan trọng nhất ở mental model này:** kết quả của một câu `SELECT` **luôn là một bảng**: có cột, có hàng, có thể 0 hàng. Kể cả `SELECT count(*)` cũng trả về một bảng 1 hàng × 1 cột. Nhớ điều này và rất nhiều thứ sau này sẽ tự nhiên: bạn có thể lấy một bảng kết quả rồi hỏi tiếp trên nó.

---

## 3. psql — công cụ bạn sẽ dùng mỗi ngày

`psql` là client dòng lệnh chính thức của PostgreSQL. Có nhiều GUI đẹp hơn (DBeaver, TablePlus, pgAdmin), nhưng **hãy học psql trước**. Lý do: nó có mặt ở mọi server, mọi container, mọi sự cố lúc 2 giờ sáng, và nó cho bạn xem **đúng** thứ PostgreSQL trả về, không qua lớp trình bày nào.

```bash
psql "$LAB_URL"
```

`$LAB_URL` là địa chỉ database bạn đặt ở [Bước 2 của Lab 01](../labs/01-setup.md#bước-2--nạp-dữ-liệu). Mở terminal mới mà báo lỗi kết nối? Biến đó chưa được đặt trong terminal này: gõ lại lệnh `export LAB_URL=...`, hoặc thêm nó vào `~/.zshrc` như Lab 01 hướng dẫn.

Hai loại thứ bạn gõ vào psql:

| Loại | Ví dụ | Kết thúc bằng | Ai xử lý |
| --- | --- | --- | --- |
| **Câu SQL** | `SELECT * FROM shops LIMIT 3;` | dấu `;` | Server PostgreSQL |
| **Lệnh psql** (meta-command) | `\dt`, `\d shops`, `\q` | Enter (không cần `;`) | Chính chương trình psql |

Tám lệnh psql đủ cho cả track này:

| Lệnh | Làm gì |
| --- | --- |
| `\dt` | Liệt kê bảng |
| `\d shops` | Mô tả bảng: cột, kiểu, ràng buộc, index. **Lệnh dùng nhiều nhất** |
| `\x auto` | Tự chuyển sang hiển thị dọc khi hàng quá rộng |
| `\timing on` | In thời gian chạy của mỗi câu |
| `\e` | Mở editor để viết câu dài, lưu và thoát là chạy |
| `\i file.sql` | Chạy một file SQL |
| `\?` | Trợ giúp về lệnh psql. `\h SELECT` là trợ giúp cú pháp SQL |
| `\q` | Thoát |

**⏸️ THỰC HÀNH 3.1** — làm quen với nơi bạn sẽ sống:

```sql
\dt
\d shops
\timing on
SELECT count(*) FROM order_items;
```

→ **Phải thấy:** 9 bảng; `shops` có 6 cột, trong đó `rating` kiểu `numeric(2,1)` kèm `CHECK`; `count` trả về **750000** kèm dòng `Time: ... ms`. · **Ý nghĩa:** `\d` cho bạn biết PostgreSQL *thật sự* lưu gì. Đừng đoán cấu trúc bảng, hãy hỏi nó.

> **Gõ quên dấu `;`?** Dấu nhắc đổi từ `lab=>` thành `lab->`: psql đang chờ bạn viết tiếp. Gõ `;` rồi Enter. Muốn bỏ câu đang gõ dở thì nhấn `Ctrl+C`.

> **Một lệnh nên bật ngay:** mặc định psql in `NULL` (không có giá trị) thành ô **trống** — trông y hệt chuỗi rỗng `''`. Gõ `\pset null '∅'` để psql in `NULL` thành `∅`:
>
> ```sql
> \pset null '∅'
> SELECT NULL AS khong_biet, '' AS chuoi_rong;
> ```
>
> Cột đầu hiện `∅`, cột sau vẫn trống. Lệnh này chỉ có hiệu lực trong phiên psql hiện tại; muốn giữ lâu dài, thêm dòng đó vào file `~/.psqlrc`. Mục 5 và 10 sẽ cho bạn thấy vì sao phân biệt được hai thứ này lại quan trọng.

---

## 4. SELECT và FROM — lấy cột nào, từ bảng nào

```sql
SELECT id, name, city, rating
FROM shops
LIMIT 5;
```

```
 id |  name  |   city    | rating
----+--------+-----------+--------
  1 | Shop 1 | TP.HCM    |    4.5
  2 | Shop 2 | Đà Nẵng   |    4.9
  3 | Shop 3 | Hải Phòng |    3.2
  4 | Shop 4 | Cần Thơ   |    4.0
  5 | Shop 5 | Hà Nội    |    4.2
```

Ba thứ cần biết ngay:

**① `SELECT *` lấy mọi cột.** Tiện khi khám phá dữ liệu trong psql. **Không** dùng trong code ứng dụng; lý do ở [mục 13](#13-khi-nào-không-nên-viết-như-trong-module-này).

**② Đặt tên cột kết quả bằng `AS`.**

```sql
SELECT name AS ten_shop, rating AS diem FROM shops LIMIT 3;
```

Tên có dấu cách hoặc chữ hoa phải bọc trong **nháy kép**: `AS "Tên shop"`. Còn **nháy đơn** dành cho **giá trị chuỗi**: `'Hà Nội'`. Nhầm hai loại nháy là lỗi phổ biến nhất của người mới:

| Viết | PostgreSQL hiểu là |
| --- | --- |
| `'Hà Nội'` | Một **chuỗi** có nội dung Hà Nội |
| `"Hà Nội"` | Một **cột** tên là Hà Nội → lỗi `column "Hà Nội" does not exist` |

**③ Tên bảng/cột không phân biệt hoa thường** (trừ khi bọc nháy kép). `SELECT NAME FROM SHOPS` chạy được. Quy ước của bộ tài liệu này: từ khóa SQL viết HOA, tên bảng/cột viết thường, để mắt tách được hai thứ.

**⏸️ THỰC HÀNH 4.1** — gây lỗi có chủ đích và **đọc thông báo lỗi đến hết**:

```sql
SELECT name FROM shops WHERE city = "Hà Nội";
```

→ **Phải thấy:** `ERROR: column "Hà Nội" does not exist`. · **Ý nghĩa:** thông báo lỗi của PostgreSQL rất chính xác. Nó nói thẳng nó hiểu `"Hà Nội"` là một cột. Tập thói quen đọc thông báo lỗi thay vì đoán; thói quen này sẽ tiết kiệm cho bạn hàng trăm giờ.

---

## 5. WHERE — lọc hàng

`WHERE` giữ lại những hàng mà điều kiện cho kết quả **đúng**, và bỏ mọi hàng còn lại.

```sql
SELECT count(*) FROM shops WHERE city = 'Hà Nội';     -- 40
SELECT count(*) FROM shops WHERE rating >= 4.5;       -- 58
```

### Toán tử so sánh

| Toán tử | Nghĩa | Ví dụ |
| --- | --- | --- |
| `=` `<>` | bằng, khác (`!=` cũng được) | `status <> 'cancelled'` |
| `<` `<=` `>` `>=` | so sánh | `price >= 100000` |
| `BETWEEN a AND b` | trong khoảng, **tính cả hai đầu** | `price BETWEEN 100000 AND 200000` |
| `IN (...)` | thuộc danh sách | `city IN ('Hà Nội', 'Đà Nẵng')` |
| `IS NULL` / `IS NOT NULL` | không có giá trị / có giá trị | `deleted_at IS NULL` |

> `BETWEEN 100000 AND 200000` **đúng bằng** `>= 100000 AND <= 200000`. Cả hai cho 1.054 SKU. Với cột **thời gian**, đừng dùng `BETWEEN`: `BETWEEN '2026-01-01' AND '2026-01-31'` bỏ sót gần trọn ngày 31, vì `'2026-01-31'` nghĩa là 00:00 của ngày 31. Viết `>= '2026-01-01' AND < '2026-02-01'`.

### AND, OR, NOT — và cái bẫy thứ tự ưu tiên

`AND` được tính **trước** `OR`, giống phép nhân được tính trước phép cộng. Đây là nguồn bug âm thầm đầu tiên bạn sẽ gặp.

**⏸️ THỰC HÀNH 5.1** — câu hỏi: *"shop ở Hà Nội hoặc Đà Nẵng, có rating từ 4.5"*.

```sql
-- A: viết theo đúng lời nói
SELECT count(*) FROM shops
WHERE city = 'Hà Nội' OR city = 'Đà Nẵng' AND rating >= 4.5;

-- B: có ngoặc
SELECT count(*) FROM shops
WHERE (city = 'Hà Nội' OR city = 'Đà Nẵng') AND rating >= 4.5;
```

→ **Phải thấy:** A ra **55**, B ra **27**. · **Ý nghĩa:** A được hiểu là `city = 'Hà Nội' OR (city = 'Đà Nẵng' AND rating >= 4.5)`, tức *mọi* shop Hà Nội bất kể rating. Không có lỗi nào được báo. Query chạy, trả về một con số trông hợp lý, và con số đó sai gấp đôi.

> **Quy tắc:** hễ trộn `AND` với `OR` trong cùng một `WHERE` thì **luôn đặt ngoặc**, kể cả khi bạn chắc chắn về thứ tự ưu tiên. Người đọc code sau bạn không chắc chắn như bạn. Hoặc dùng `IN`: `city IN ('Hà Nội', 'Đà Nẵng') AND rating >= 4.5` vừa ngắn vừa không có bẫy.

### Một cảnh báo trước về NULL

```sql
SELECT count(*) FROM customers WHERE city = NULL;     -- 0 ← sai
SELECT count(*) FROM customers WHERE city IS NULL;    -- 5000 ← đúng
```

`NULL` nghĩa là *"không biết"*, và *"không biết có bằng không biết không"* thì câu trả lời là *"không biết"*, chứ không phải *"đúng"*. `WHERE` chỉ giữ hàng có kết quả **đúng**, nên `= NULL` không bao giờ giữ hàng nào. Luôn dùng `IS NULL`.

Hệ quả khó thấy hơn nhiều:

```sql
SELECT count(*) FROM customers WHERE city <> 'Hà Nội';   -- 40000, không phải 45000
```

50.000 khách, 5.000 ở Hà Nội, vậy mà "không ở Hà Nội" chỉ có 40.000. Năm nghìn khách `city IS NULL` biến mất khỏi **cả hai** phía. Toàn bộ [module 03](./03-null-and-three-valued-logic.md) dành cho hiện tượng này. Bây giờ bạn chỉ cần nhớ: **thấy cột có thể NULL thì dừng lại một nhịp.**

---

## 6. LIKE và ILIKE — tìm theo mẫu

`LIKE` so khớp chuỗi với một **mẫu** có hai ký tự đại diện:

| Ký tự | Khớp với | Ví dụ | Khớp |
| --- | --- | --- | --- |
| `%` | **0 hoặc nhiều** ký tự bất kỳ | `'Sản phẩm 12%'` | `Sản phẩm 12`, `Sản phẩm 120`, `Sản phẩm 12999` |
| `_` | **đúng 1** ký tự bất kỳ | `'Sản phẩm 1_'` | `Sản phẩm 10` … `Sản phẩm 19` |

**⏸️ THỰC HÀNH 6.1** — đoán con số **trước** khi chạy:

```sql
SELECT count(*) FROM products WHERE name LIKE 'Sản phẩm 12%';
SELECT count(*) FROM products WHERE name LIKE 'Sản phẩm 1_';
SELECT count(*) FROM products WHERE name LIKE 'sản phẩm 12%';
SELECT count(*) FROM products WHERE name ILIKE 'sản phẩm 12%';
```

→ **Phải thấy:** 1111 · 10 · **0** · 1111. · **Ý nghĩa:** 1111 = 1 + 10 + 100 + 1000 (các số 12, 120–129, 1200–1299, 12000–12999). `LIKE` **phân biệt hoa thường**, chữ `s` thường không khớp `S` hoa. `ILIKE` (Insensitive LIKE, riêng của PostgreSQL) thì không phân biệt.

> **Hai giới hạn cần biết sớm:**
> 1. `LIKE '%áo%'` (bắt đầu bằng `%`) **không dùng được index B-tree thông thường**, nên phải quét toàn bảng. Trên 20.000 hàng thì không sao. Trên 20 triệu hàng, đó là sự cố. Cách xử lý ở [JSONB và full-text](../8-specialized/01-jsonb-and-fulltext.md).
> 2. `LIKE` không hiểu tiếng Việt không dấu: `'%ao%'` không khớp `'Áo'`. Cũng xem module full-text ở trên.

---

## 7. ORDER BY và LIMIT — sắp xếp và cắt

```sql
SELECT id, code, price
FROM skus
ORDER BY price DESC, id      -- giá giảm dần; cùng giá thì id tăng dần
LIMIT 5;
```

```
  id   |    code     |   price
-------+-------------+------------
  3935 | SKU-1574-3  | 5000000.00
 17569 | SKU-7027-4  | 5000000.00
 20757 | SKU-8303-2  | 5000000.00
 25796 | SKU-10319-1 | 5000000.00
 29115 | SKU-11646-3 | 5000000.00
```

Ba quy tắc nhìn thì nhỏ nhưng ở production chúng là bug thật:

**① Không có `ORDER BY` thì không có thứ tự.** Một bảng trong SQL là một **tập hợp**, và tập hợp không có thứ tự. Hàng có thể về theo thứ tự chèn vào hôm nay, rồi đổi thứ tự vào ngày mai sau một lần `VACUUM` hay một plan khác. Cần thứ tự, **phải** viết `ORDER BY`.

**② Khi có hàng "hòa nhau", thứ tự giữa chúng cũng không xác định.** Nhìn kết quả trên: có hơn 5 SKU cùng giá 5.000.000. Nếu chỉ viết `ORDER BY price DESC LIMIT 5`, bạn nhận **5 SKU bất kỳ** trong số đó, và phân trang sẽ trả trùng hoặc sót hàng giữa trang 1 và trang 2. Luôn thêm một cột duy nhất (thường là `id`) làm tiêu chí cuối.

**③ Chuỗi được sắp theo chuỗi, không theo số.**

**⏸️ THỰC HÀNH 7.1**

```sql
SELECT id, name FROM products ORDER BY name LIMIT 5;
```

→ **Phải thấy:** `Sản phẩm 1`, `Sản phẩm 10`, `Sản phẩm 100`, `Sản phẩm 1000`, `Sản phẩm 10000`. · **Ý nghĩa:** so sánh chuỗi là so từng ký tự, và `'10' < '2'` vì `'1' < '2'`. Nếu bạn cần thứ tự số, hãy sắp theo cột số (`id`), đừng sắp theo chuỗi có chứa số.

> **Thứ tự chữ tiếng Việt** phụ thuộc **collation** của database. DB thực hành dùng `en_US.UTF-8`, nên `DISTINCT city ORDER BY city` xếp `Hải Phòng` **trước** `Hà Nội`, vì collation bỏ qua dấu và dấu cách ở vòng so sánh đầu tiên. Máy khác cấu hình khác có thể cho thứ tự khác. Đừng viết code phụ thuộc vào thứ tự chữ có dấu nếu chưa chốt collation.

### `LIMIT` và `OFFSET`

```sql
SELECT id FROM products ORDER BY id LIMIT 5 OFFSET 10;    -- 11, 12, 13, 14, 15
```

`OFFSET 10` = bỏ qua 10 hàng đầu. Dùng để phân trang được, nhưng có giá: `OFFSET 100000` vẫn phải **đọc** 100.000 hàng rồi vứt đi. Ở trang sâu, nó chậm dần tuyến tính. Cách thay thế (keyset pagination) ở [Mẫu truy vấn nâng cao mục 9](./09-advanced-query-patterns.md#9-phân-trang-offset-vs-keyset).

---

## 8. Tính toán, ép kiểu, và bẫy chia số nguyên

`SELECT` không chỉ lấy cột, nó tính được biểu thức:

```sql
SELECT code,
       price,
       price * 1.08            AS gia_co_vat,
       'Mã: ' || code          AS nhan          -- || nối chuỗi
FROM skus
LIMIT 3;
```

### Bẫy chia số nguyên

**⏸️ THỰC HÀNH 8.1**

```sql
SELECT 5 / 2          AS a,
       5 / 2.0        AS b,
       5::numeric / 2 AS c,
       round(10.0 / 3, 2) AS d;
```

→ **Phải thấy:** `a = 2`, `b = 2.5000000000000000`, `c = 2.5000000000000000`, `d = 3.33`. · **Ý nghĩa:** số nguyên chia số nguyên cho ra **số nguyên**, phần lẻ bị **cắt bỏ** không báo trước. Đây là cách phổ biến nhất để tính sai tỷ lệ phần trăm.

Ví dụ thật: tỷ lệ SKU hết hàng là 4.199 / 50.000.

```sql
SELECT 4199 / 50000 * 100;      -- 0   ← chia trước, 0.08 bị cắt thành 0
SELECT 4199 * 100 / 50000;      -- 8   ← nhân trước, vẫn mất phần lẻ
SELECT round(4199 * 100.0 / 50000, 2);   -- 8.40 ← đúng
```

**Quy tắc:** khi tính tỷ lệ, nhân với `100.0` (có `.0`) **trước** khi chia, hoặc ép một vế sang `numeric`.

### Kiểu dữ liệu cơ bản

Mỗi cột có một **kiểu**, và kiểu quyết định phép tính nào hợp lệ, phép chia ra số gì. Bảy kiểu bạn sẽ gặp suốt track này:

| Kiểu | Lưu gì | Ví dụ trong DB thực hành |
| --- | --- | --- |
| `integer` | Số nguyên, tới khoảng ±2,1 tỷ | `inventories.stock_on_hand`, `order_items.quantity` |
| `bigint` | Số nguyên lớn, tới khoảng ±9,2 × 10¹⁸ | mọi cột `id` |
| `numeric(p,s)` | Số thập phân **chính xác** | `skus.price` là `numeric(12,2)` |
| `text` | Chuỗi, không giới hạn độ dài | `shops.name`, `customers.email` |
| `boolean` | `true` / `false` (và `NULL`) | `skus.is_default` |
| `date` | Ngày, không giờ | `'2026-09-27'::date` |
| `timestamptz` | Thời điểm tuyệt đối, có múi giờ | `orders.placed_at` |

Gõ `\d skus` để thấy kiểu của từng cột. Bẫy chia số nguyên ở trên chính là chuyện của kiểu: `5` là `integer`, `2.0` là `numeric`.

### Ép kiểu: `::`

`giá_trị::kiểu` là cú pháp ép kiểu riêng của PostgreSQL. Cú pháp chuẩn SQL là `CAST(giá_trị AS kiểu)`. Hai cách tương đương nhau.

```sql
SELECT '42'::int + 1;                      -- 43
SELECT '2026-09-27'::date + 7;             -- 2026-10-04
SELECT price::int FROM skus LIMIT 1;       -- làm tròn numeric → int
SELECT 'abc'::int;                         -- ERROR: invalid input syntax for type integer
```

> Tiền trong DB này là `numeric(12,2)`, **không phải** `float`. Lý do đáng một module riêng: [Kiểu dữ liệu — mục tiền](../2-data-modeling/03-data-types.md#2-tiền--kiểu-quan-trọng-nhất-và-cũng-bị-làm-sai-nhiều-nhất).

---

## 9. Hàm chuỗi và hàm thời gian

Không cần thuộc. Cần biết **có** những hàm này để tra khi cần.

### Chuỗi

```sql
SELECT upper('áo thun'),                  -- ÁO THUN
       lower('ÁO THUN'),                  -- áo thun
       length('Áo thun'),                 -- 7  (số ký tự)
       octet_length('Áo thun'),           -- 8  (số byte: 'Á' tốn 2 byte UTF-8)
       substr('SKU-12-3', 5, 2),          -- 12 (từ vị trí 5, lấy 2 ký tự; đếm từ 1)
       split_part('SKU-12-3', '-', 2),    -- 12 (phần thứ 2 khi cắt theo '-')
       replace('Đỏ / S', ' / ', '-'),     -- Đỏ-S
       trim('  có dấu cách  ');           -- 'có dấu cách'
```

> `length` đếm **ký tự**, `octet_length` đếm **byte**. Với tiếng Việt, hai số này khác nhau. Nếu một hệ thống khác giới hạn "255 byte" còn bạn kiểm tra "255 ký tự", chuỗi có dấu sẽ vượt giới hạn.

### Thời gian

Cột thời gian trong DB thực hành là `timestamptz`: một **thời điểm tuyệt đối**, hiển thị theo múi giờ của phiên làm việc (`SHOW timezone;`).

```sql
SELECT now();                                        -- thời điểm hiện tại
SELECT now() - interval '30 days';                   -- 30 ngày trước
SELECT date_trunc('month', now());                   -- 00:00 ngày 1 của tháng này
SELECT extract(year FROM now());                     -- năm hiện tại, dạng số
SELECT to_char(now(), 'DD/MM/YYYY HH24:MI');         -- định dạng để hiển thị
SELECT (SELECT max(placed_at) FROM orders)
     - (SELECT min(placed_at) FROM orders);          -- 540 days
```

> ⚠️ **Đồng hồ của lab đứng yên ở 01/07/2025 UTC.** Seed neo mọi ngày tháng vào mốc đó, nên nếu bạn viết `placed_at > now() - interval '30 days'` thì sẽ ra… **0 đơn** — với lab, "hôm nay" đã trôi qua lâu rồi. Vì vậy mọi câu về thời gian trong module này và [Dự án 1](./10-project-50-queries.md) đều tính **tương đối so với đơn mới nhất**. Ở production thì bạn dùng `now()` như bình thường:
> ```sql
> -- trích đoạn: ghép vào sau FROM orders
> WHERE placed_at >= (SELECT max(placed_at) FROM orders) - interval '30 days'
> ```
> Câu này cho **16.635** trên mọi máy.

**⏸️ THỰC HÀNH 9.1**

```sql
SELECT count(*) FROM orders
WHERE placed_at >= (SELECT max(placed_at) FROM orders) - interval '7 days';
```

→ **Phải thấy:** **4049**. · **Ý nghĩa:** `(SELECT max(...) FROM orders)` là một câu hỏi con trả về đúng một giá trị, và bạn dùng nó như một hằng số. Đây là subquery đầu tiên của bạn; [module 06](./06-subqueries-and-ctes.md) đào sâu nó.

---

## 10. CASE, COALESCE, DISTINCT

### CASE — `if/else` trong SQL

```sql
SELECT code,
       price,
       CASE
         WHEN price < 1000000 THEN 'rẻ'
         WHEN price < 3000000 THEN 'vừa'
         ELSE 'đắt'
       END AS muc_gia
FROM skus
LIMIT 5;
```

`CASE` kiểm tra từng `WHEN` **từ trên xuống** và dừng ở điều kiện đúng đầu tiên. Vì vậy `WHEN price < 3000000` không cần viết `AND price >= 1000000`: hàng rẻ đã bị bắt ở dòng trên. Không có `ELSE` thì hàng không khớp nhánh nào nhận `NULL`.

### COALESCE — lấy giá trị đầu tiên không NULL

```sql
SELECT id, city, coalesce(city, '(chưa có)') AS city_hien_thi
FROM customers
WHERE id BETWEEN 8 AND 12
ORDER BY id;
```

→ Khách `id = 10` có `city` là `NULL` (ô trống — hoặc `∅` nếu bạn đã bật `\pset null` ở mục 3), và `city_hien_thi` là `(chưa có)`. `coalesce(a, b, c)` trả về giá trị đầu tiên trong danh sách mà không phải `NULL`.

### DISTINCT — bỏ hàng trùng

```sql
SELECT DISTINCT city FROM customers ORDER BY city;           -- 6 hàng: 5 thành phố + 1 NULL
SELECT count(DISTINCT city), count(*) FROM customers;        -- 5 | 50000
```

Để ý: `DISTINCT city` trả về **6** hàng (NULL được tính là một nhóm), nhưng `count(DISTINCT city)` ra **5** (các hàm tổng hợp bỏ qua NULL). Lại là NULL. Bạn sẽ gặp nó ở mọi module.

> **`DISTINCT` là mùi code đáng ngờ.** Nếu bạn thấy mình thêm `DISTINCT` để "sửa" kết quả bị trùng, 9/10 lần nguyên nhân là JOIN sai đang nhân bản dữ liệu, và `DISTINCT` chỉ che vết thương. Xem [JOIN — fan-out](./04-joins-from-first-principles.md#5-bẫy-2--fan-out-khi-join-nhân-bản-dữ-liệu).

---

## 11. Hai thói quen an toàn: sandbox và tham số hóa

Hai thói quen này nên có **từ ngày đầu**, trước khi bạn viết câu SQL đầu tiên vào code thật.

### ① Thử lệnh ghi trong một transaction rồi hủy

`SELECT` không làm hỏng gì. `UPDATE` và `DELETE` thì có. Cách thử an toàn là bọc chúng trong `BEGIN` … `ROLLBACK`:

**⏸️ THỰC HÀNH 11.1**

```sql
BEGIN;                                           -- mở một "vùng nháp"
DELETE FROM reviews WHERE rating = 1;            -- DELETE 16000
SELECT count(*) FROM reviews;                    -- 64000: đã mất thật, trong vùng nháp
ROLLBACK;                                        -- hủy toàn bộ vùng nháp
SELECT count(*) FROM reviews;                    -- 80000: như chưa có gì xảy ra
```

→ **Phải thấy:** 64000 trong transaction, 80000 sau `ROLLBACK`. · **Ý nghĩa:** trong PostgreSQL, gần như mọi thứ (kể cả `CREATE TABLE`, `ALTER TABLE`) đều hoàn tác được nếu nằm trong transaction chưa `COMMIT`. Trước mọi `UPDATE`/`DELETE` bằng tay, **hãy gõ `BEGIN;` trước**. Cơ chế đằng sau là nội dung của [MVCC](../3-engine-internals/01-mvcc.md) và [Transaction](../4-transactions/01-transactions-and-concurrency.md).

> Một thói quen đi kèm: viết `WHERE` **trước**, rồi mới quay lại viết `DELETE FROM` ở đầu câu. Nhấn Enter nhầm lúc mới gõ `DELETE FROM reviews` là mất cả bảng.

### ② Không bao giờ nối chuỗi để tạo câu SQL từ dữ liệu người dùng

Giả sử code ứng dụng tìm khách theo email người dùng nhập:

```js
// ❌ ĐỪNG BAO GIỜ
const sql = `SELECT * FROM customers WHERE email = '${input}'`
```

Nếu người dùng nhập `x' OR '1'='1`, câu SQL thực sự chạy là:

```sql
SELECT count(*) FROM customers WHERE email = 'x' OR '1'='1';
```

**⏸️ THỰC HÀNH 11.2** — chạy câu trên.

→ **Phải thấy:** **50000**, tức toàn bộ khách hàng. · **Ý nghĩa:** dữ liệu của người dùng đã trở thành **một phần của câu lệnh**. Đó là **SQL injection**, một trong những lỗ hổng bảo mật phổ biến và đắt giá nhất. Với `; DROP TABLE customers; --`, kẻ tấn công còn làm được nhiều hơn là đọc.

Cách đúng là **tham số hóa**: câu lệnh và dữ liệu được gửi **tách riêng**, nên dữ liệu không bao giờ bị đọc như lệnh. Trong psql, bạn thấy được cơ chế này bằng `PREPARE`:

```sql
PREPARE find_customer(text) AS
  SELECT count(*) FROM customers WHERE email = $1;

EXECUTE find_customer('x'' OR ''1''=''1');     -- 0: cả chuỗi được coi là MỘT email
EXECUTE find_customer('user42@example.com');   -- 1
```

Trong Node.js với thư viện `pg`, đó là:

```js
// ✅ ĐÚNG
await pool.query('SELECT * FROM customers WHERE email = $1', [input])
```

> Chi tiết ở [Tích hợp Node.js](../7-application/01-nodejs-integration.md). Quy tắc thì chỉ một dòng: **giá trị đi vào `$1, $2...`, không bao giờ đi vào chuỗi SQL.** Tên bảng/cột thì không tham số hóa được; nếu phải nhận chúng từ người dùng, hãy so với một danh sách cho phép (whitelist).

---

## 12. Xem trước: GROUP BY, count/sum và JOIN

Ba công cụ này có module riêng ([gom nhóm](./05-aggregation-and-grouping.md), [JOIN](./04-joins-from-first-principles.md)). Nhưng các module 01–04 dùng chúng **trong ví dụ** từ rất sớm, nên bạn cần biết mặt chúng trước. Mục này chỉ dạy **đủ để đọc hiểu**, mất khoảng 15–20 phút. Phần "vì sao" để dành cho các module sau.

### Hàm tổng hợp: nhiều hàng → một giá trị

```sql
SELECT count(*)          AS so_don,       -- đếm hàng
       sum(total_amount) AS tong_tien,    -- cộng
       avg(total_amount) AS trung_binh,   -- trung bình
       min(total_amount) AS nho_nhat,
       max(total_amount) AS lon_nhat
FROM orders;
```

300.000 hàng đi vào, **một** hàng đi ra. `count(DISTINCT cot)` đếm số giá trị **khác nhau** của cột (đã gặp ở mục 10).

### `GROUP BY`: một hàng cho mỗi nhóm

Muốn đếm **theo từng** trạng thái, thay vì đếm chung:

```sql
SELECT status, count(*) AS so_don
FROM orders
GROUP BY status
ORDER BY so_don DESC, status;
```

`GROUP BY status` chia 300.000 đơn thành các **nhóm** cùng `status`, rồi hàm tổng hợp chạy riêng trên từng nhóm. Luật duy nhất cần nhớ lúc này: cột nào đứng trần trong `SELECT` (không bọc trong hàm tổng hợp) thì **phải** có trong `GROUP BY`.

### `HAVING`: lọc nhóm

`WHERE` lọc **hàng** trước khi gom. `HAVING` lọc **nhóm** sau khi gom — nên chỉ ở `HAVING` mới viết được điều kiện trên `count(*)`:

```sql
SELECT city, count(*) AS so_khach
FROM customers
GROUP BY city
HAVING count(*) > 5000
ORDER BY city;
```

**⏸️ THỰC HÀNH 12.1** — chạy hai câu `GROUP BY` và `HAVING` ở trên.

→ **Phải thấy:** câu đầu ra **5** hàng, đứng đầu là `delivered` với **203636** đơn; `confirmed` và `shipping` hòa nhau ở **29091** (vì vậy mới cần `status` làm tiêu chí phụ ở `ORDER BY`). Câu sau ra **4** hàng: `Cần Thơ`, `Đà Nẵng`, `Hải Phòng`, `TP.HCM`, mỗi nơi **10000** khách. · **Ý nghĩa:** `Hà Nội` (5.000 khách) và nhóm `NULL` (5.000 khách) bị `HAVING` loại vì không vượt 5.000. Để ý: `GROUP BY` gom mọi `NULL` vào **một** nhóm — [module 03](./03-null-and-three-valued-logic.md) sẽ giải thích vì sao điều này kỳ lạ.

### `JOIN`: ghép hai bảng theo một cột chung

`orders` chỉ lưu `shop_id`, tên shop nằm ở `shops`. `JOIN ... ON` ghép mỗi đơn với **hàng shop có `id` khớp**:

```sql
SELECT o.order_number, s.name AS shop, o.total_amount
FROM orders o
JOIN shops s ON s.id = o.shop_id      -- o, s là tên tắt (alias) của bảng
ORDER BY o.id
LIMIT 3;
```

`JOIN` (đầy đủ là `INNER JOIN`) chỉ giữ hàng **khớp được** ở cả hai bên. `LEFT JOIN` giữ **mọi** hàng bảng bên trái; hàng nào không khớp thì các cột bên phải được điền `NULL`.

**⏸️ THỰC HÀNH 12.2** — SKU nào chưa từng được bán sẽ không khớp dòng đơn hàng nào:

```sql
SELECT count(*) FROM skus s JOIN      order_items oi ON oi.sku_id = s.id;
SELECT count(*) FROM skus s LEFT JOIN order_items oi ON oi.sku_id = s.id;
SELECT count(*) FROM skus s LEFT JOIN order_items oi ON oi.sku_id = s.id
WHERE oi.id IS NULL;
```

→ **Phải thấy:** **744526** · **754526** · **10000**. · **Ý nghĩa:** `LEFT JOIN` thêm đúng 10.000 hàng — mỗi SKU chưa bán một hàng, với các cột `oi.*` là `NULL`. Câu thứ ba lọc ra chính những hàng đó: đó là cách hỏi *"cái gì **không** có"*. Vì sao `JOIN` ra nhiều hàng hơn số SKU (744.526 so với 50.000), và những cái bẫy của nó, là nội dung [module 04](./04-joins-from-first-principles.md).

---

## 13. Khi nào KHÔNG nên viết như trong module này

Module này dạy cú pháp để **khám phá dữ liệu trong psql**. Một số thói quen tiện ở đó lại có hại trong code ứng dụng:

| Tiện trong psql | Có hại trong code | Vì sao |
| --- | --- | --- |
| `SELECT *` | Liệt kê cột cần dùng | Thêm cột mới (ví dụ một cột `jsonb` 50KB) làm mọi API chậm theo mà không ai biết. Và bạn không thể dùng index-only scan |
| `LIMIT 10` không `ORDER BY` | Luôn có `ORDER BY` + cột duy nhất | Kết quả không xác định, phân trang trùng/sót |
| `OFFSET` cho trang sâu | Keyset pagination | `OFFSET 100000` đọc rồi bỏ 100.000 hàng |
| `LIKE '%từ khóa%'` | Full-text search / trigram | Không dùng được B-tree, quét toàn bảng |
| Nối chuỗi thử nhanh | **Luôn** tham số hóa | SQL injection |
| Gọi `upper(col) = ...` trong `WHERE` | So sánh cột trần, hoặc expression index | Bọc cột trong hàm làm index trên cột đó vô dụng (xem [Index và EXPLAIN mục 7](../5-performance/01-indexing-and-explain.md#7-chín-lý-do-index-không-được-dùng)) |

Và một giới hạn về **tư duy**: module này để bạn *gõ được*, chưa để bạn *hiểu*. Nếu bạn dừng ở đây, bạn sẽ viết được query chạy, nhưng không giải thích được vì sao `WHERE` không dùng được alias, vì sao `NOT IN` trả về rỗng, vì sao `SUM` ra số gấp ba. Module 01–04 tồn tại để trả lời những câu đó.

---

## 14. Trade-offs

Học SQL theo kiểu "gõ được trước, hiểu sau" cũng là một lựa chọn có giá:

| Lợi | Giá |
| --- | --- |
| Có phản xạ gõ lệnh ngay, không sợ `psql` | Dễ hình thành thói quen "thử cho đến khi ra số" thay vì suy luận |
| Có vốn cú pháp để module 01–09 tập trung vào **ý nghĩa** | Những thứ học ở đây (NULL, `DISTINCT`, thứ tự) mới chỉ là quy tắc, chưa là hiểu biết |
| Thấy ngay được bẫy (`AND`/`OR`, chia nguyên, NULL) trên dữ liệu thật | Một vài bẫy mới được "cảnh báo", chưa được giải thích tận gốc |

Cách trả cái giá đó: khi sang module 02 và 03, **quay lại** mục 5 và 10 của module này và giải thích lại các hiện tượng đó bằng mental model mới. Nếu làm được, bạn đã chuyển từ "biết quy tắc" sang "hiểu".

---

## 15. Bài tập

Mỗi bài có **đáp số để tự chấm** (chạy thật trên DB thực hành, PostgreSQL 18). Đáp số chỉ là con số, không có lời giải: việc viết query là việc của bạn.

> Ra số khác? Trước khi nghi ngờ đáp số, hãy kiểm tra: (1) có trộn `AND`/`OR` mà thiếu ngoặc không, (2) cột có NULL không, (3) biên `<` hay `<=`.

### Bài 1 — Mười câu hỏi khởi động ⭐

1. Có bao nhiêu shop ở TP.HCM?

2. Có bao nhiêu SKU giá từ 1.000.000 đến 2.000.000, tính cả hai đầu?
3. `id` của 5 SKU đắt nhất, cùng giá thì `id` nhỏ trước?
4. Có bao nhiêu khách có email kết thúc bằng `0@example.com`?
5. Có bao nhiêu sản phẩm đang `published` **và** chưa bị xóa mềm (`deleted_at` rỗng)?
6. Có bao nhiêu đơn đang `pending` hoặc `confirmed`?
7. Có bao nhiêu SKU biến thể `Xanh / M` có giá dưới 500.000?
8. Có bao nhiêu dòng đơn hàng có `quantity = 3`?
9. Có bao nhiêu review 1 sao **có** viết bình luận?
10. Giá trị đơn hàng lớn nhất là bao nhiêu? (Gợi ý: hàm `max(...)`)

<details><summary>Đáp án</summary>

**Đáp số để tự chấm:** ① 40 · ② 10.103 · ③ 3935, 17569, 20757, 25796, 29115 · ④ 5.000 · ⑤ 15.791 · ⑥ 55.273 · ⑦ 1.380 · ⑧ 225.000 · ⑨ 12.000 · ⑩ 39.157.000,00

```sql
SELECT count(*) FROM shops WHERE city = 'TP.HCM';                                      -- 1
SELECT count(*) FROM skus WHERE price BETWEEN 1000000 AND 2000000;                     -- 2
SELECT id FROM skus ORDER BY price DESC, id LIMIT 5;                                   -- 3
SELECT count(*) FROM customers WHERE email LIKE '%0@example.com';                     -- 4
SELECT count(*) FROM products WHERE status = 'published' AND deleted_at IS NULL;      -- 5
SELECT count(*) FROM orders WHERE status IN ('pending', 'confirmed');                 -- 6
SELECT count(*) FROM skus WHERE variant_label = 'Xanh / M' AND price < 500000;          -- 7
SELECT count(*) FROM order_items WHERE quantity = 3;                                    -- 8
SELECT count(*) FROM reviews WHERE rating = 1 AND comment IS NOT NULL;                -- 9
SELECT max(total_amount) FROM orders;                                                  -- 10
```

</details>

### Bài 2 — Tự tạo bug AND/OR ⭐

Câu hỏi: *"SKU màu `Đỏ / S` hoặc `Xanh / M`, giá dưới 500.000"*.

1. Viết **không** có ngoặc, ghi lại con số.
2. Viết **có** ngoặc, ghi lại con số.
3. Viết lại bằng `IN`.
4. Giải thích bằng lời: câu không ngoặc thực sự đang hỏi gì?

<details><summary>Đáp án</summary>

**Đáp số để tự chấm:** không ngoặc **21.380** · có ngoặc và `IN` **3.221**. Câu sai trả về số gấp gần 7 lần mà không có lỗi nào.

`AND` có độ ưu tiên cao hơn `OR`. Câu thiếu ngoặc nhận mọi SKU đỏ, còn SKU xanh chỉ được nhận nếu đủ điều kiện giá. Hai cách viết đúng:

```sql
SELECT count(*)
FROM skus
WHERE (variant_label = 'Đỏ / S' OR variant_label = 'Xanh / M')
  AND price < 500000;

SELECT count(*)
FROM skus
WHERE variant_label IN ('Đỏ / S', 'Xanh / M')
  AND price < 500000;
```

</details>

### Bài 3 — Tự tạo bug chia số nguyên

Tính **tỷ lệ phần trăm SKU hết hàng** (`stock_on_hand = 0` trong bảng `inventories`) theo ba cách:

1. `count(...) * 100 / count(*)` với số nguyên
2. Nhân với `100.0`
3. Làm tròn 2 chữ số

Gợi ý đếm có điều kiện: `count(*) FILTER (WHERE stock_on_hand = 0)`, sẽ học kỹ ở [module 05](./05-aggregation-and-grouping.md).

<details><summary>Đáp án</summary>

**Đáp số để tự chấm:** số nguyên **8** · đúng **8.40**. Sau đó thử đổi thứ tự thành `count(...) / count(*) * 100` và giải thích vì sao ra **0**.

```sql
SELECT count(*) FILTER (WHERE stock_on_hand = 0) * 100 / count(*) AS so_nguyen,
       count(*) FILTER (WHERE stock_on_hand = 0) * 100.0 / count(*) AS so_thap_phan,
       round(count(*) FILTER (WHERE stock_on_hand = 0) * 100.0 / count(*), 2) AS lam_tron
FROM inventories;
```

Khi chia hai số nguyên trước, tỷ lệ nhỏ hơn 1 bị cắt còn 0 rồi mới nhân 100.

</details>

### Bài 4 — Sắp xếp và phân trang

1. Liệt kê trang 3 (mỗi trang 5 hàng) của sản phẩm, xếp theo `id` tăng dần. `id` đầu tiên của trang 3 là bao nhiêu?
2. Làm lại, nhưng xếp theo `name`. Vì sao trang 3 bây giờ khác hẳn?
3. Chạy `SELECT id FROM skus ORDER BY price DESC LIMIT 5` **không** có `id` làm tiêu chí phụ. Kết quả có trùng với câu ③ bài 1 không? Nó có **được đảm bảo** trùng không?

<details><summary>Đáp án</summary>

**Đáp số để tự chấm:** ① trang 3 bắt đầu ở **id = 11** · ③ có thể trùng hôm nay, nhưng **không được đảm bảo**. Câu trả lời đúng là "không", kèm lý do.

```sql
SELECT id, name FROM products ORDER BY id LIMIT 5 OFFSET 10;
SELECT id, name FROM products ORDER BY name, id LIMIT 5 OFFSET 10;
SELECT id FROM skus ORDER BY price DESC, id LIMIT 5;
```

`OFFSET` bỏ 10 hàng đầu của **thứ tự đã chọn**. Khi xếp theo tên, các tên như `Sản phẩm 10` có thể đứng trước `Sản phẩm 2` vì đây là thứ tự văn bản. Khi nhiều SKU cùng giá, khóa phụ `id` phân định thứ tự.

</details>

### Bài 5 — Phân loại bằng CASE

Chia SKU thành ba mức: `rẻ` (< 1.000.000), `vừa` (< 3.000.000), `đắt` (còn lại), rồi đếm mỗi mức. Bạn sẽ cần `GROUP BY` ở dạng đơn giản nhất: `GROUP BY 1` nghĩa là "nhóm theo cột thứ nhất trong SELECT".

Câu hỏi thêm: đổi thứ tự hai nhánh `WHEN` (đặt `< 3000000` lên trước). Con số thay đổi thế nào, và vì sao?

<details><summary>Đáp án</summary>

**Đáp số để tự chấm:** rẻ **9.519** · vừa **20.278** · đắt **20.203**. Ba số cộng lại phải bằng **50.000**. Nếu không bằng, hãy kiểm tra biên.

```sql
SELECT CASE WHEN price < 1000000 THEN 'rẻ'
            WHEN price < 3000000 THEN 'vừa'
            ELSE 'đắt' END AS muc,
       count(*) AS so_sku
FROM skus
GROUP BY 1;
```

`CASE` lấy nhánh đúng đầu tiên. Nếu xét dưới 3 triệu trước, cả hai nhóm rẻ và vừa thành nhóm vừa (**29.797**), nhóm đắt giữ nguyên.

</details>

### Bài 6 — Tự tạo SQL injection, rồi chặn nó ⭐⭐

1. Trong psql, chạy câu mà code nối chuỗi sẽ sinh ra khi người dùng nhập `x' OR '1'='1`. Đếm số hàng.
2. Viết lại bằng `PREPARE` / `EXECUTE` với cùng input. Đếm số hàng.
3. Nghĩ ra một input khác nguy hiểm hơn: không chỉ đọc thêm, mà làm **hỏng** dữ liệu. Chạy nó **trong `BEGIN` … `ROLLBACK`** để chứng minh, rồi hủy.
4. Viết một đoạn giải thích 3 câu cho đồng nghiệp: vì sao tham số hóa chặn được, còn "escape dấu nháy bằng tay" thì không nên tin.

<details><summary>Đáp án</summary>

**Đáp số để tự chấm:** ① **50.000** · ② **0**. Ở ③, sau `ROLLBACK` thì `SELECT count(*) FROM customers` phải vẫn là **50.000**.

Câu SQL tham số hóa giữ nguyên cấu trúc câu lệnh. Driver gửi giá trị tìm kiếm tách khỏi câu SQL, nên dấu nháy và từ khóa trong input chỉ được so khớp như dữ liệu. Dùng API tham số hóa của driver để xử lý nhất quán.

```sql
PREPARE find_customer(text) AS SELECT id FROM customers WHERE email = $1;
EXECUTE find_customer('user1@example.com');
EXECUTE find_customer('dia-chi-khong-ton-tai@example.com');
DEALLOCATE find_customer;
```

</details>

### Bài 7 — Đọc hiểu, không chạy

Đoán kết quả của từng câu **trước**, rồi mới chạy để kiểm chứng:

```sql
SELECT count(*) FROM customers WHERE city = 'Hà Nội';
SELECT count(*) FROM customers WHERE city <> 'Hà Nội';
SELECT count(*) FROM customers WHERE city = 'Hà Nội' OR city <> 'Hà Nội';
SELECT count(*) FROM customers;
```

<details><summary>Đáp án</summary>

**Đáp số để tự chấm:** 5.000 · 40.000 · 45.000 · 50.000. Nếu bạn đoán câu 3 ra 50.000, bạn vừa gặp logic ba giá trị lần đầu. Giữ lại cảm giác bất ngờ đó cho [module 03](./03-null-and-three-valued-logic.md).

Hai phép so sánh với `NULL` đều cho `UNKNOWN`. Kết hợp bằng `OR` vẫn cho `UNKNOWN`, còn `WHERE` chỉ giữ `TRUE`. Để biểu diễn tập bù gồm cả khách chưa khai thành phố, dùng `WHERE city IS DISTINCT FROM 'Hà Nội'`.

</details>

### Tiêu chí tự đánh giá

- [ ] Mở `psql`, xem cấu trúc một bảng bằng `\d`, bật `\timing`, thoát, mà không cần tra
- [ ] Phân biệt được nháy đơn (giá trị) và nháy kép (tên), và đọc hiểu được lỗi khi dùng nhầm
- [ ] Viết `WHERE` trộn `AND`/`OR` luôn có ngoặc, và giải thích được vì sao bài 2 sai
- [ ] Biết `LIKE` phân biệt hoa thường, `%` khác `_`, và vì sao `'%x%'` chậm trên bảng lớn
- [ ] Luôn thêm cột duy nhất vào `ORDER BY` khi dùng `LIMIT`
- [ ] Tính tỷ lệ phần trăm đúng ngay lần đầu, không bị chia nguyên
- [ ] Gõ `BEGIN;` trước mọi `UPDATE`/`DELETE` bằng tay, và đã thử `ROLLBACK` ít nhất một lần
- [ ] Giải thích được SQL injection cho người khác, và biết tham số hóa trong Node.js trông thế nào
- [ ] Làm đúng ≥ 9/10 câu bài 1 **không** nhìn lại tài liệu

---

**Tiếp theo:** [01 — Mô hình quan hệ](./01-relational-model.md): vì sao SQL được thiết kế như vậy. Từ đây trở đi, bạn học **vì sao**, không chỉ học **gõ gì**.

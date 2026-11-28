# 01 — Mô hình quan hệ: vì sao SQL tồn tại

> Trước khi học cú pháp, hãy hiểu **ý tưởng**. SQL không phải một ngôn ngữ lập trình bình thường được thiết kế tùy hứng — nó là hiện thực của một **lý thuyết toán học** có từ 1970.
>
> Hiểu lý thuyết đó cho bạn thứ mà học thuộc cú pháp không bao giờ cho: khả năng **suy ra** hành vi của SQL trong tình huống bạn chưa từng gặp.

**Điều kiện:** đã dựng [DB thực hành](../labs/01-setup.md) · gõ được `SELECT ... WHERE ... ORDER BY` không cần tra (nếu chưa, học [module 00](./00-sql-basics.md) trước).

---

## Mục lục

1. [Overview — bài toán năm 1970](#1-overview--bài-toán-năm-1970)
2. [Mental model — bảng là một tập hợp](#2-mental-model--bảng-là-một-tập-hợp)
3. [Ba thành phần của mô hình quan hệ](#3-ba-thành-phần-của-mô-hình-quan-hệ)
4. [Khai báo vs mệnh lệnh — khác biệt lớn nhất](#4-khai-báo-vs-mệnh-lệnh--khác-biệt-lớn-nhất)
5. [Tám phép toán quan hệ](#5-tám-phép-toán-quan-hệ)
6. [Chỗ SQL phản bội lý thuyết](#6-chỗ-sql-phản-bội-lý-thuyết)
7. [Trade-offs](#7-trade-offs)
8. [Bài tập](#8-bài-tập)

---

## 1. Overview — bài toán năm 1970

### Thế giới trước mô hình quan hệ

Trước 1970, database lưu dữ liệu theo **con trỏ**. Muốn tìm đơn hàng của một khách, bạn phải:

```
1. Tìm bản ghi khách hàng
2. Đi theo con trỏ "đơn hàng đầu tiên"
3. Đi theo con trỏ "đơn tiếp theo", lặp lại tới khi hết
```

Chương trình phải **biết cấu trúc lưu trữ vật lý**. Hệ quả: đổi cách lưu = **viết lại mọi chương trình**. Thêm một chỉ mục = viết lại. Đổi thứ tự các bản ghi = viết lại.

### Ý tưởng của Edgar Codd

Năm 1970, Edgar F. Codd (IBM) đề xuất: **tách hoàn toàn *dữ liệu logic* khỏi *cách lưu trữ vật lý***.

> Chương trình chỉ mô tả **dữ liệu nào nó cần**. Hệ thống tự quyết định **cách lấy**.

Đây gọi là **data independence** (độc lập dữ liệu), và nó là ý tưởng lớn nhất trong lịch sử database.

### Vì sao ý tưởng đó thắng

Thử nghiệm trên chính DB thực hành của bạn:

```sql
SELECT name FROM shops WHERE city = 'Hà Nội';
```

Câu này **không đổi một ký tự** dù bên dưới:

- Bảng có 200 hàng hay 200 triệu hàng
- Có index trên `city` hay không
- Dữ liệu nằm trên SSD, HDD, hay trong RAM
- Bảng được chia thành 50 partition
- PostgreSQL nâng cấp từ version 12 lên 18

Với database dựa trên con trỏ, **mỗi** thay đổi trên đều buộc sửa code ứng dụng.

> **Đây là lời hứa cốt lõi của mô hình quan hệ:** *bạn mô tả cái bạn muốn, hệ thống lo phần còn lại — và phần còn lại được phép thay đổi mà không phá code của bạn.*

Và nó cũng là nguồn gốc của điều bạn sẽ gặp suốt đời làm nghề: **khi query chậm, bạn không sửa "cách lấy" mà sửa *thông tin* để hệ thống tự chọn cách lấy tốt hơn** — thêm index, cập nhật statistics, viết lại query cho optimizer hiểu được. Đó là toàn bộ nội dung [track 5 · Performance](../5-performance/).

---

## 2. Mental model — bảng là một tập hợp

### Analogy

Đừng nghĩ về bảng như **file Excel** (một lưới có thứ tự, có số dòng). Hãy nghĩ về nó như **một cái túi đựng các sự thật**.

```
Bảng shops = { sự thật về shop 1, sự thật về shop 2, ... }
```

Bốn hệ quả **thực tế**, không phải triết lý, rơi ra từ mental model này:

| Tính chất của tập hợp | Hệ quả khi viết SQL |
| --- | --- |
| **Không có thứ tự** | `SELECT` **không** đảm bảo thứ tự nếu thiếu `ORDER BY`. Kết quả hôm nay đúng thứ tự không có nghĩa ngày mai vẫn vậy |
| **Không có "hàng thứ 5"** | Không có cách nào trỏ tới "hàng thứ 5" — bạn chỉ mô tả *điều kiện*, hệ thống trả về mọi hàng thỏa |
| **Phần tử phân biệt bởi giá trị** | Vì thế **khóa chính** tồn tại: để một hàng có danh tính ổn định |
| **Phép toán trên tập trả về tập** | Kết quả của `SELECT` cũng là một bảng → **lồng được vào nhau** (subquery, CTE, view) |

Hệ quả cuối cùng là thứ làm SQL mạnh hơn vẻ ngoài. Vì kết quả một truy vấn lại là một bảng, bạn **ghép các phép toán lại như ghép hàm** — đó là toàn bộ nội dung [module 06 · Subquery và CTE](./06-subqueries-and-ctes.md).

### Kiểm chứng ngay

```sql
-- Chạy 3 lần. Thứ tự có giống nhau không?
SELECT id, name FROM shops LIMIT 5;

-- Giờ chạy 3 lần câu này
SELECT id, name FROM shops ORDER BY id LIMIT 5;
```

Câu đầu **có thể** cho thứ tự khác nhau, nhất là sau `UPDATE` hoặc `VACUUM`. Câu sau thì không bao giờ.

**⏸️ THỰC HÀNH 2.1** — dừng đọc, chạy ngay:

```sql
SELECT id FROM shops LIMIT 5;
UPDATE shops SET rating = rating WHERE id <= 3;
SELECT id FROM shops LIMIT 5;
```

→ **Phải thấy:** thứ tự lần 2 có thể khác lần 1. · **Ý nghĩa:** không có `ORDER BY` thì không có thứ tự — và `UPDATE` vừa chứng minh điều đó bằng MVCC.


> **Quy tắc nghề, ghi nhớ ngay:** không có `ORDER BY` thì **không có thứ tự**. Mọi bug "thỉnh thoảng dữ liệu hiện sai thứ tự" đều bắt nguồn từ việc quên quy tắc này.

---

## 3. Ba thành phần của mô hình quan hệ

Codd định nghĩa mô hình gồm đúng ba phần. Biết cả ba giúp bạn thấy SQL là một tổng thể nhất quán, không phải một mớ cú pháp rời rạc.

### ① Cấu trúc — dữ liệu trông thế nào

```
Quan hệ (relation)  →  bảng
Bộ    (tuple)       →  hàng
Thuộc tính (attribute) → cột
Miền  (domain)      →  kiểu dữ liệu
```

Mỗi ô chứa **một giá trị nguyên tử** — đây là 1NF, dạng chuẩn đầu tiên.

*(PostgreSQL cho phép `array` và `jsonb` trong một ô, tức là phá 1NF một cách có kiểm soát. Khi nào việc đó hợp lệ là nội dung [doc kiểu dữ liệu](../2-data-modeling/03-data-types.md).)*

### ② Toàn vẹn — dữ liệu nào hợp lệ

Hai luật bắt buộc:

| Luật | Nghĩa | Trong DB thực hành |
| --- | --- | --- |
| **Toàn vẹn thực thể** | Khóa chính không được `NULL` và phải duy nhất | `products.id` |
| **Toàn vẹn tham chiếu** | Khóa ngoại phải trỏ tới hàng **có thật** | `products.shop_id → shops.id` |

Thử phá luật thứ hai:

```sql
INSERT INTO products (id, shop_id, category_id, name, slug)
VALUES (999999, 99999, 1, 'Sản phẩm ma', 'san-pham-ma');
```

```
ERROR:  insert or update on table "products" violates foreign key constraint
DETAIL: Key (shop_id)=(99999) is not present in table "shops".
```

> **Chú ý điều vừa xảy ra:** bạn không viết dòng code kiểm tra nào. **Mô hình** tự từ chối dữ liệu vô nghĩa.

**⏸️ THỰC HÀNH 3.1** — tự tay phá toàn vẹn tham chiếu:

```sql
INSERT INTO skus (id, product_id, code, variant_label, price)
VALUES (999999, 888888, 'SKU-MA', 'Không tồn tại', 1000);
```

→ **Phải thấy:** `ERROR ... violates foreign key constraint`. · **Ý nghĩa:** đây chính là thứ `ref` của Mongoose **không** làm được.

> Đây chính là khác biệt bản chất so với `ref` của Mongoose đã phân tích ở [doc database diagram](../2-data-modeling/02-database-diagram.md#7-khám-bệnh-hiện-trạng--9-phát-hiện): `ref` là *ý định*, khóa ngoại là *luật*.

### ③ Thao tác — làm gì được với dữ liệu

Tám phép toán ở mục 5. Điểm mấu chốt: chúng **đóng** (closed) — đầu vào là quan hệ, đầu ra cũng là quan hệ.

---

## 4. Khai báo vs mệnh lệnh — khác biệt lớn nhất

Đây là chỗ lập trình viên chuyển sang SQL hay vấp nhất.

### Cùng một bài toán, hai cách nghĩ

**Mệnh lệnh (JavaScript) — bạn mô tả CÁCH LÀM:**

```javascript
const result = []
for (const order of orders) {             // ← bạn quyết định duyệt thế nào
  if (order.status === 'delivered') {     // ← bạn quyết định lọc khi nào
    for (const shop of shops) {           // ← bạn quyết định thuật toán ghép
      if (shop.id === order.shop_id) {
        result.push({ shop: shop.name, total: order.total_amount })
      }
    }
  }
}
result.sort((a, b) => b.total - a.total)  // ← bạn quyết định sắp lúc nào
```

**Khai báo (SQL) — bạn mô tả KẾT QUẢ MONG MUỐN:**

```sql
SELECT s.name AS shop, o.total_amount AS total
FROM orders o
JOIN shops s ON s.id = o.shop_id
WHERE o.status = 'delivered'
ORDER BY o.total_amount DESC;
```

Trong SQL bạn **không** nói: duyệt bảng nào trước, dùng thuật toán ghép nào, lọc trước hay ghép trước. **Optimizer quyết định tất cả.**

### Vì sao điều này quan trọng với bạn

Ba hệ quả trực tiếp tới cách bạn làm việc:

**① Cùng một câu SQL có thể chạy theo nhiều cách khác nhau.** Câu trên có thể chạy Nested Loop hôm nay và Hash Join tuần sau, tùy lượng dữ liệu. Bạn không kiểm soát, và **đó là tính năng**.

**② Query chậm thường không phải lỗi cú pháp.** Nó là optimizer chọn sai kế hoạch, thường do thiếu index hoặc statistics cũ. Bạn sửa bằng cách **cho optimizer thông tin tốt hơn**, không phải bằng cách viết lại vòng lặp.

**③ `EXPLAIN` là cách duy nhất để biết chuyện gì thật sự xảy ra.** Thử ngay:

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT s.name, o.total_amount
FROM orders o JOIN shops s ON s.id = o.shop_id
WHERE o.status = 'delivered'
ORDER BY o.total_amount DESC LIMIT 10;
```

Bạn sẽ thấy PostgreSQL chọn thuật toán mà bạn không hề yêu cầu. Chưa cần hiểu — nhưng hãy nhận ra: **có một lớp quyết định nằm giữa câu SQL của bạn và dữ liệu**, và hiểu lớp đó là nội dung [track 3 · Engine Internals](../3-engine-internals/).

---

## 5. Tám phép toán quan hệ

Codd định nghĩa tám phép toán trên quan hệ. **Phần lõi** của gần như mọi câu SQL — lấy hàng nào, cột nào, ghép bảng nào — được dựng từ các phép này. Nhận ra chúng giúp bạn **phân rã** query lớn thành các bước hiểu được.

| # | Phép toán | Làm gì | SQL |
| --- | --- | --- | --- |
| 1 | **Selection** (σ) | Chọn **hàng** thỏa điều kiện | `WHERE` |
| 2 | **Projection** (π) | Chọn **cột** | danh sách sau `SELECT` |
| 3 | **Union** (∪) | Gộp hai tập | `UNION` |
| 4 | **Difference** (−) | Có ở A, không có ở B | `EXCEPT` |
| 5 | **Intersection** (∩) | Có ở cả hai | `INTERSECT` |
| 6 | **Cartesian product** (×) | Ghép **mọi** cặp | `CROSS JOIN` |
| 7 | **Join** (⋈) | Tích Descartes + lọc | `JOIN ... ON` |
| 8 | **Division** (÷) | Hàng bên A liên kết với **mọi** hàng bên B ("khách đã mua **mọi** sản phẩm của shop X") | Không có từ khóa riêng — viết bằng hai lớp `NOT EXISTS` |

Các sách giáo khoa sau này thường thêm phép **Rename** (ρ, đổi tên — `AS` trong SQL) để đại số được trọn vẹn về mặt hình thức.

Nhưng SQL làm được **nhiều hơn** tám phép này. Những thứ bạn dùng hằng ngày sau đây **không** có trong đại số quan hệ gốc: gom nhóm và hàm tổng hợp (`GROUP BY`, `count`, `sum`), sắp xếp và cắt (`ORDER BY`, `LIMIT`), `NULL` và logic ba giá trị, và hàng trùng lặp (mục 6). Chúng là phần SQL thêm vào vì nhu cầu thực tế — và cũng là nơi tập trung hầu hết các "kỳ quặc" bạn sẽ gặp ở module 02–05.

### Hai điểm đáng chú ý

**"Selection" chọn HÀNG, không phải cột.** Đây là bẫy thuật ngữ kinh điển: từ khóa `SELECT` của SQL thực ra làm *projection*, còn *selection* lại là `WHERE`. Tên gọi lệch nhau vì lý do lịch sử.

**JOIN không phải phép toán cơ bản.** Nó là `CROSS JOIN` rồi `WHERE`. Chứng minh trên DB thực hành:

```sql
-- Hai câu này TƯƠNG ĐƯƠNG về kết quả
SELECT o.id, s.name FROM orders o JOIN shops s ON s.id = o.shop_id LIMIT 5;
SELECT o.id, s.name FROM orders o CROSS JOIN shops s WHERE s.id = o.shop_id LIMIT 5;
```

Hiểu điều này giải thích được hai chuyện quan trọng:

- **Vì sao quên điều kiện JOIN thì kết quả nổ tung.** 300.000 đơn × 200 shop = 60 triệu hàng. Không phải lỗi — đó đúng là tích Descartes bạn đã yêu cầu
- **Vì sao `LEFT JOIN` cần cú pháp riêng.** Nó *không* diễn đạt được bằng `CROSS JOIN` + `WHERE`, vì nó phải giữ lại hàng **không** khớp

> Đừng dùng `CROSS JOIN` + `WHERE` trong code thật — `JOIN ... ON` rõ ràng hơn và khó quên điều kiện hơn. Nhưng biết chúng tương đương giúp bạn hiểu JOIN ở tầng bản chất, không phải học thuộc.

---

## 6. Chỗ SQL phản bội lý thuyết

SQL **không** phải hiện thực trung thành của mô hình quan hệ. Biết chỗ lệch giúp bạn tránh nhiều bug — và phần lớn các "điều kỳ quặc" của SQL đều nằm ở đây.

| Lý thuyết nói | SQL thực tế | Hậu quả cho bạn |
| --- | --- | --- |
| Quan hệ là **tập hợp** → không trùng lặp | Bảng SQL là **bag** → cho phép hàng trùng | Cần `DISTINCT`; `UNION` khác `UNION ALL` |
| Không có thứ tự | `ORDER BY` áp thứ tự lên kết quả | Kết quả có `ORDER BY` **không còn** là quan hệ thuần |
| Mọi giá trị thuộc một miền | Có `NULL` — "không biết" | **Logic ba giá trị** → [module 03](./03-null-and-three-valued-logic.md) |
| Cột phân biệt bởi tên | Cho phép hai cột trùng tên trong kết quả JOIN | `SELECT *` trên JOIN cho kết quả nhập nhằng |

### `NULL` là chỗ lệch nghiêm trọng nhất

Codd không đưa `NULL` vào mô hình gốc. SQL thêm vào vì nhu cầu thực tế — và nó phá vỡ logic hai giá trị (đúng/sai) mà toàn bộ lý thuyết dựa lên.

```sql
SELECT count(*) FROM customers;                    -- 50000
SELECT count(*) FROM customers WHERE city = 'Hà Nội';
SELECT count(*) FROM customers WHERE city <> 'Hà Nội';
```

Cộng hai số cuối lại. **Nó không bằng 50000.** 5.000 khách hàng biến mất — những người có `city IS NULL`.

Đây không phải bug của PostgreSQL. Đây là hệ quả trực tiếp của logic ba giá trị, và nó là nguyên nhân **số một** gây ra query trả sai kết quả trong thực tế.

Vì tầm quan trọng, nó có hẳn một module: **[03 — NULL và logic ba giá trị](./03-null-and-three-valued-logic.md)**.

---

## 7. Trade-offs

| Mô hình quan hệ cho bạn | Cái giá |
| --- | --- |
| Độc lập dữ liệu: đổi lưu trữ không phá code | Bạn **không** kiểm soát được cách thực thi → phải học `EXPLAIN` khi chậm |
| Optimizer tự chọn thuật toán, thường tốt hơn bạn tự viết | Optimizer đôi khi chọn sai, và cách sửa không hiển nhiên |
| Toàn vẹn được đảm bảo ở tầng dữ liệu | Schema cứng hơn; mỗi thay đổi cấu trúc là một migration |
| Ngôn ngữ khai báo → ngắn hơn code mệnh lệnh nhiều lần | Tư duy khai báo khó với người quen vòng lặp |
| Phép toán đóng → ghép được vô hạn | Query lồng sâu trở nên khó đọc nếu không dùng CTE |

### Khi nào mô hình quan hệ **không** phù hợp

Thành thật — nó không phải câu trả lời cho mọi bài toán:

| Tình huống | Vì sao quan hệ không hợp | Dùng gì |
| --- | --- | --- |
| Quan hệ sâu, đường đi thay đổi (mạng xã hội, gợi ý) | JOIN đệ quy nhiều tầng rất đắt | Graph DB (Neo4j) |
| Ghi cực lớn, truy vấn chỉ theo khóa | Chi phí ACID không cần thiết | Key-value (Redis, DynamoDB) |
| Dữ liệu thật sự không có schema chung | Schema cứng thành gánh nặng | Document DB |
| Phân tích trên hàng tỷ hàng, ít cập nhật | Lưu theo hàng không tối ưu cho quét cột | Columnar (ClickHouse, BigQuery) |

Câu hỏi quyết định vẫn là câu đã nêu ở [doc mental model](../2-data-modeling/01-mongo-to-relational.md): ***"dữ liệu này, nếu sai một chút, có ai mất tiền không?"*** Nếu có → quan hệ.

---

## 8. Bài tập

### Bài 1 — Chứng minh "không có ORDER BY thì không có thứ tự"

```sql
CREATE TABLE order_demo AS SELECT g AS id, 'x' || g AS val FROM generate_series(1,1000) g;
SELECT id FROM order_demo LIMIT 10;      -- ghi lại kết quả
UPDATE order_demo SET val = 'y' WHERE id BETWEEN 1 AND 5;
SELECT id FROM order_demo LIMIT 10;      -- so sánh
```

Thứ tự có đổi không? **Giải thích bằng MVCC** — gợi ý: `UPDATE` ở PostgreSQL không sửa tại chỗ mà ghi hàng mới ở cuối bảng.

<details><summary>Đáp án</summary>

Lần 1: `1, 2, ..., 10`. Lần 2: `6, 7, ..., 15` — năm hàng vừa sửa đã "chạy" xuống cuối bảng. Dọn: `DROP TABLE order_demo;`

</details>

Đây là bài tập nhỏ nhưng nó dạy một điều lớn: mental model "bảng là tập hợp" **có hệ quả vật lý thật**.

### Bài 2 — Tự tạo tích Descartes

```sql
SELECT count(*) FROM orders;                          -- 300.000
SELECT count(*) FROM shops;                           -- 200
SELECT count(*) FROM orders CROSS JOIN shops;         -- đoán trước khi chạy!
```

Rồi chứng minh `JOIN ... ON` và `CROSS JOIN ... WHERE` cho cùng kết quả, nhưng `EXPLAIN` khác nhau. **Chúng có thực sự khác nhau về kế hoạch không?** (Gợi ý: optimizer có thể nhận ra chúng tương đương.)

<details><summary>Đáp án</summary>

**60.000.000**. Hai plan **giống hệt nhau**: `Hash Join` với `Hash Cond: (o.shop_id = s.id)` — optimizer chuyển điều kiện ở `WHERE` thành điều kiện ghép, không hề tạo 60 triệu cặp.

</details>

### Bài 3 — Tìm chỗ SQL phản bội lý thuyết

Trên DB thực hành, tự tạo ví dụ cho **cả bốn** chỗ lệch ở mục 6:

1. Bảng cho phép hàng trùng → tìm hoặc tạo một trường hợp
2. `UNION` vs `UNION ALL` cho kết quả khác nhau
3. `count(*)` ≠ `count(city)` trên `customers` — chênh đúng bao nhiêu?
4. `SELECT *` trên JOIN có hai cột cùng tên — cột nào thắng?

<details><summary>Đáp án</summary>

① Ví dụ: `SELECT city FROM shops` trả 200 hàng mà chỉ có 5 giá trị. ② `SELECT city FROM shops UNION SELECT city FROM shops` ra **5** hàng, `UNION ALL` ra **400**. ③ Chênh đúng **5.000**. ④ Không cột nào "thắng": kết quả có **cả hai** cột `id`, cùng tên — ứng dụng đọc theo tên sẽ chỉ thấy một trong hai, tùy thư viện.

</details>

### Bài 4 — Phân rã một query phức tạp

```sql
SELECT s.name, count(DISTINCT o.id) AS don, sum(oi.line_total) AS doanh_thu
FROM shops s
JOIN orders o     ON o.shop_id = s.id
JOIN order_items oi ON oi.order_id = o.id
WHERE o.status = 'delivered'
  AND o.placed_at >= (SELECT max(placed_at) FROM orders) - interval '90 days'
GROUP BY s.id, s.name
HAVING sum(oi.line_total) > 50000000
ORDER BY doanh_thu DESC
LIMIT 10;
```

Query này dùng `GROUP BY`, `HAVING`, `sum` và `count(DISTINCT ...)`. Nếu chưa quen, đọc phần [xem trước ở module 00](./00-sql-basics.md#12-xem-trước-group-by-countsum-và-join) — bài này chỉ cần biết chúng **làm gì**, chưa cần biết chúng chạy thế nào (đó là module 02 và 05).

Chỉ ra **từng phép toán trong tám phép** ở mục 5 xuất hiện chỗ nào. Thành phần nào **không** thuộc tám phép? (Gợi ý: có ít nhất ba — chúng là phần SQL thêm vào ngoài đại số quan hệ gốc.)

<details><summary>Đáp án</summary>

Có trong tám phép: selection (`WHERE`), projection (danh sách `SELECT`), join (hai `JOIN ... ON`). Không có: gom nhóm và hàm tổng hợp (`GROUP BY`, `sum`, `count`), lọc nhóm (`HAVING`), sắp xếp (`ORDER BY`), cắt (`LIMIT`); `AS` là rename — phép mà sách sau này mới thêm vào. Không cần chạy query để làm bài này.

</details>

### Bài 5 — Câu hỏi tư duy, không cần chạy

Nếu mô hình quan hệ nói "bảng không có thứ tự", vì sao PostgreSQL vẫn có khái niệm **thứ tự vật lý** trên đĩa, và `CLUSTER` để sắp lại bảng theo index?

Mâu thuẫn không? Trả lời bằng khái niệm **độc lập dữ liệu** ở mục 1.

<details><summary>Đáp án</summary>

Hai khái niệm ở hai tầng. Mô hình quan hệ mô tả ý nghĩa dữ liệu và cho phép truy vấn độc lập với cách bố trí trên đĩa. `CLUSTER` viết lại bảng theo index tại thời điểm chạy để cải thiện tính cục bộ khi đọc. Các lần ghi sau có thể làm thay đổi bố trí đó, và planner có thể chọn cách đọc khác. Dùng `ORDER BY` khi thứ tự đầu ra là một phần yêu cầu.

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được "data independence" và cho một ví dụ cụ thể về lợi ích của nó
- [ ] Nói được bốn hệ quả thực tế của việc "bảng là tập hợp"
- [ ] Phân biệt được khai báo và mệnh lệnh, và vì sao khác biệt đó dẫn tới `EXPLAIN`
- [ ] Biết JOIN thực chất là `CROSS JOIN` + lọc, và **vì sao `LEFT JOIN` là ngoại lệ**
- [ ] Kể được bốn chỗ SQL lệch khỏi lý thuyết quan hệ
- [ ] **Đã tự chứng minh** `count(*) ≠ count(city) + count khác` ở bài 3

---

**Tiếp theo:** [02 — Thứ tự xử lý logic](./02-logical-query-processing.md) — mental model quan trọng nhất của toàn bộ track này.

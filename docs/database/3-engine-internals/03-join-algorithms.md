# 03 — Thuật toán JOIN: Nested Loop, Hash, Merge

> Ở [module 04 track 1](../1-sql-foundations/04-joins-from-first-principles.md) bạn học JOIN là *"ghép mọi cặp rồi lọc"*. Đó là **ý nghĩa** của JOIN. Không database nào thật sự **thực hiện** nó như vậy: ghép mọi cặp của 300.000 đơn với 50.000 khách là 15 tỷ cặp.
>
> PostgreSQL có ba thuật toán để ra cùng một kết quả mà không phải xét hết mọi cặp. Mỗi thuật toán thắng trong một hoàn cảnh và **thua thảm hại** trong hoàn cảnh khác. Hiểu ba hoàn cảnh đó, bạn đọc được mọi plan JOIN, và thấy trước được những cú "rơi vách đá" mà người khác chỉ phát hiện khi đã ở production.

**Điều kiện:** [02 — Planner và statistics](./02-planner-and-statistics.md), nhất là [mục 8 · hiệu ứng domino](./02-planner-and-statistics.md#8-hiệu-ứng-domino--một-con-số-sai-kéo-đổ-cả-plan)

**Thời lượng:** ~1,5 tuần

---

## Mục lục

1. [Overview — cùng một kết quả, ba cách làm](#1-overview--cùng-một-kết-quả-ba-cách-làm)
2. [Mental model — ba cách tìm người quen trong hai danh sách](#2-mental-model--ba-cách-tìm-người-quen-trong-hai-danh-sách)
3. [Nested Loop](#3-nested-loop)
4. [Hash Join](#4-hash-join)
5. [Merge Join](#5-merge-join)
6. [Bảng quyết định — planner chọn thế nào](#6-bảng-quyết-định--planner-chọn-thế-nào)
7. [Semi-join, anti-join, và vách đá của NOT IN](#7-semi-join-anti-join-và-vách-đá-của-not-in)
8. [Thứ tự JOIN khi có nhiều bảng](#8-thứ-tự-join-khi-có-nhiều-bảng)
9. [Đo cho đúng — cái bẫy của cache lạnh](#9-đo-cho-đúng--cái-bẫy-của-cache-lạnh)
10. [Bài tập](#10-bài-tập)

---

## 1. Overview — cùng một kết quả, ba cách làm

Mọi thuật toán JOIN đều trả lời cùng một câu hỏi: *với mỗi hàng bên trái, những hàng nào bên phải khớp điều kiện?* Chúng khác nhau ở **cách tìm** những hàng khớp:

| Thuật toán | Cách tìm | Chi phí (n = bên ngoài, m = bên trong) |
| --- | --- | --- |
| **Nested Loop** | Với mỗi hàng bên ngoài, **tra** bên trong | n × (chi phí một lần tra). Có index: `n × log m`. Không index: `n × m` |
| **Hash Join** | Dựng **bảng băm** cho một bên, rồi quét bên kia và tra bảng băm | `n + m`, cộng bộ nhớ cho bảng băm |
| **Merge Join** | **Sắp xếp** cả hai bên theo khóa JOIN, rồi đi song song | `n log n + m log m` nếu phải sắp xếp; `n + m` nếu đã sắp sẵn |

Không thuật toán nào luôn thắng. Nhìn cột chi phí:

- Khi `n` **rất nhỏ** và bên trong có index, `n × log m` nhỏ hơn hẳn `n + m`. **Nested Loop thắng.**
- Khi cả hai **đều lớn**, `n + m` thắng xa `n × log m`. **Hash Join thắng**, miễn là có đủ bộ nhớ.
- Khi cả hai **đã được sắp xếp** sẵn (thường nhờ index), Merge Join được `n + m` mà không tốn bộ nhớ cho bảng băm.

Planner chọn thuật toán dựa trên **số hàng ước tính** của hai bên. Đó là lý do [module 02](./02-planner-and-statistics.md) quan trọng đến vậy: đoán sai `n` là chọn sai thuật toán.

---

## 2. Mental model — ba cách tìm người quen trong hai danh sách

Bạn có hai danh sách: 20 khách mời của đám cưới và danh bạ 50.000 người của cả thành phố. Nhiệm vụ: tìm số điện thoại của từng khách mời.

**Cách 1 — Nested Loop.** Cầm từng tên khách mời, mở danh bạ **tra theo vần**. 20 lần tra, mỗi lần vài giây. Nhanh, vì danh bạ **đã được sắp theo tên** (có index). Nhưng nếu danh bạ là một chồng giấy lộn xộn (không index), mỗi lần tra phải lật hết 50.000 tờ: 20 × 50.000 = một triệu lần lật.

**Cách 2 — Hash Join.** Chép 20 tên khách mời vào một cuốn sổ nhỏ, chia trang theo chữ cái đầu (bảng băm). Rồi lật danh bạ **một lượt** từ đầu đến cuối; với mỗi người, liếc vào đúng trang trong sổ xem có tên đó không. Một lượt qua 50.000 người, mỗi người một cái liếc. Cách này thắng lớn khi **cả hai** danh sách đều dài. Nhưng cuốn sổ phải **đủ chỗ** chép; sổ nhỏ quá thì phải chia làm nhiều đợt.

**Cách 3 — Merge Join.** Sắp cả hai danh sách theo thứ tự tên, rồi đặt cạnh nhau và **dò song song** bằng hai ngón tay. Tên bên trái nhỏ hơn thì dịch ngón trái, ngược lại thì dịch ngón phải, bằng nhau là khớp. Nếu hai danh sách **đã sắp sẵn**, đây là cách rẻ nhất: mỗi tên chỉ đi qua một lần, không cần sổ phụ. Nếu phải tự sắp, việc sắp xếp mới là phần đắt.

Nhớ ba hình ảnh này: **tra từng cái**, **chép ra sổ rồi lật một lượt**, **sắp xếp rồi dò song song**. Mọi đặc tính của ba thuật toán đều suy ra được từ đó.

---

## 3. Nested Loop

```
Nested Loop
  ->  <bên ngoài>              chạy 1 lần, sinh ra n hàng
  ->  <bên trong>              chạy n lần (loops=n), mỗi lần với giá trị của một hàng bên ngoài
```

**⏸️ THỰC HÀNH 3.1** — 20 đơn và khách của chúng:

```sql
SET max_parallel_workers_per_gather = 0;     -- tắt song song cho plan dễ đọc; áp dụng cả module

EXPLAIN (ANALYZE, BUFFERS)
SELECT o.id, c.email
FROM orders o JOIN customers c ON c.id = o.customer_id
WHERE o.id BETWEEN 1 AND 20;
```

→ **Phải thấy:**

```
Nested Loop  (rows=20) (actual time=0.059..0.133 rows=20 loops=1)
  ->  Index Scan using orders_pkey on orders o        (actual ... rows=20 loops=1)
  ->  Index Scan using customers_pkey on customers c  (actual ... rows=1  loops=20)
Execution Time: 0.204 ms
```

· **Ý nghĩa:** bên trong chạy **`loops=20`**, mỗi lần tra index một hàng. Tổng cộng khoảng 250 page được chạm tới, và cả query mất **0,2 ms**. Đây là hoàn cảnh Nested Loop sinh ra để thắng.

Giờ ép planner dùng Hash Join cho cùng câu đó:

```sql
SET enable_nestloop = off;
EXPLAIN (ANALYZE) SELECT o.id, c.email FROM orders o JOIN customers c ON c.id = o.customer_id WHERE o.id BETWEEN 1 AND 20;
RESET enable_nestloop;
```

→ Hash Join phải **quét toàn bộ 50.000 khách** chỉ để tìm 20 người. Trên máy kiểm chứng, các lần đo ra **4–8 ms**, tức chậm hơn **vài chục lần** so với Nested Loop.

### Khi Nested Loop thành thảm họa

Nested Loop có một điểm yếu chết người: nếu bên trong **không có index** để tra, mỗi vòng lặp phải quét lại cả bảng.

**⏸️ THỰC HÀNH 3.2** — `order_items.order_id` trong DB thực hành **cố tình không có index**:

```sql
-- Planner tự chọn
EXPLAIN (ANALYZE)
SELECT o.id, sum(oi.line_total)
FROM orders o JOIN order_items oi ON oi.order_id = o.id
WHERE o.id BETWEEN 1 AND 20
GROUP BY o.id;

-- Ép Nested Loop
SET enable_hashjoin = off;  SET enable_mergejoin = off;
-- chạy lại đúng câu trên
RESET enable_hashjoin;      RESET enable_mergejoin;
```

→ **Phải thấy:** planner tự chọn `Hash Join`, quét `order_items` **một lần**: **~67 ms**. Bị ép Nested Loop: **~1.280 ms**, kèm dòng **`Rows Removed by Join Filter: 14999470`**. · **Ý nghĩa:** không có index để tra, Nested Loop so **mọi** cặp: 750.000 × 20 = 15 triệu phép so sánh, và chỉ 50 cặp khớp. Chậm 19 lần với **20** đơn. Với 2.000 đơn, con số này thành 1,5 tỷ phép so sánh. Đây chính là "ghép mọi cặp rồi lọc" theo đúng nghĩa đen, và là lý do planner rất ngại chọn Nested Loop khi bên trong không có index.

> **Khi nào Nested Loop dạng này vẫn xuất hiện ở production?** Khi planner **đoán** bên ngoài chỉ có 1 hàng ([module 02 mục 8](./02-planner-and-statistics.md#8-hiệu-ứng-domino--một-con-số-sai-kéo-đổ-cả-plan)). Với 1 hàng thì một lần quét bên trong là hợp lý. Với 1 hàng *ước tính* mà thực tế là 10.000 hàng, đó là sự cố. Hễ thấy `Nested Loop` có bên trong là `Seq Scan` và `loops` lớn, hãy kiểm tra ngay ước lượng của bên ngoài.

### Memoize — Nested Loop có trí nhớ (PostgreSQL 14+)

Khi bên ngoài có **nhiều giá trị trùng nhau**, tra đi tra lại cùng một khóa là lãng phí. PostgreSQL 14 thêm node `Memoize` để nhớ kết quả của những lần tra trước.

**⏸️ THỰC HÀNH 3.3**

```sql
SET enable_hashjoin = off;  SET enable_mergejoin = off;
EXPLAIN (ANALYZE)
SELECT o.id, c.email FROM orders o JOIN customers c ON c.id = o.customer_id
WHERE o.status = 'cancelled';
RESET enable_hashjoin;      RESET enable_mergejoin;
```

→ **Phải thấy:**

```
Nested Loop  (actual ... rows=12000 loops=1)
  ->  Seq Scan on orders o          (actual ... rows=12000 loops=1)
  ->  Memoize                        (actual ... rows=1 loops=12000)
        Cache Key: o.customer_id
        Hits: 10000  Misses: 2000
        ->  Index Scan using customers_pkey on customers c  (actual ... loops=2000)
```

· **Ý nghĩa:** 12.000 đơn bị hủy chỉ thuộc về **2.000** khách, mỗi khách 6 đơn (lại là quirk của dữ liệu mà bạn đã gặp ở [Dự án 1 câu 20](../1-sql-foundations/10-project-50-queries.md#6-nhóm-c--gom-nhóm-câu-1522)). Index chỉ bị tra **2.000** lần thay vì 12.000; 10.000 lần còn lại lấy từ bộ nhớ đệm.

---

## 4. Hash Join

```
Hash Join
  Hash Cond: (a.x = b.y)
  ->  <bên probe>               quét 1 lần, mỗi hàng tra vào bảng băm
  ->  Hash
        ->  <bên build>         quét 1 lần, dựng bảng băm trong bộ nhớ
```

Planner thường chọn bên **nhỏ hơn** (theo ước tính) làm bên build, vì bảng băm phải nằm trong bộ nhớ.

**⏸️ THỰC HÀNH 4.1** — mọi đơn với thành phố của khách:

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT c.city, count(*) FROM orders o JOIN customers c ON c.id = o.customer_id
GROUP BY c.city;
```

→ **Phải thấy:** `Hash Join` với bên build là `customers` (50.000 hàng), bên probe là `orders` (300.000 hàng). Dưới node `Hash` có dòng `Buckets: 65536  Batches: 1  Memory Usage: 3091kB`. Thời gian khoảng **100–180 ms** tùy cache. · **Ý nghĩa:** mỗi bảng được đọc **đúng một lần**. `Batches: 1` nghĩa là cả bảng băm (~3 MB) nằm gọn trong bộ nhớ.

### Hai giới hạn của Hash Join

**① Chỉ dùng được với điều kiện bằng (`=`).** Bảng băm tra theo giá trị **chính xác**. Nó không trả lời được *"giá trong khoảng từ A đến B"*.

**⏸️ THỰC HÀNH 4.2**

```sql
EXPLAIN
SELECT count(*) FROM skus k
JOIN (VALUES (0, 1000000), (1000000, 3000000), (3000000, 99999999)) AS b(lo, hi)
  ON k.price >= b.lo AND k.price < b.hi;

SET enable_nestloop = off;
-- chạy lại đúng câu EXPLAIN trên
RESET enable_nestloop;
```

→ **Phải thấy:** cả hai lần đều là `Nested Loop`. Lần thứ hai, PostgreSQL 18 in thêm dòng **`Disabled: true`**: nó buộc phải dùng thứ bạn đã tắt, vì **không có thuật toán nào khác** làm được phép JOIN này. · **Ý nghĩa:** JOIN theo khoảng, theo `LIKE`, theo `<>`... chỉ có Nested Loop. Nếu hai bên đều lớn, đó là `n × m`. Muốn nhanh, hãy biến điều kiện thành điều kiện bằng (ví dụ tính trước một cột `muc_gia` rồi JOIN bằng `=`), hoặc để bên trong có index hỗ trợ khoảng.

**② Cần bộ nhớ.** Bảng băm được cấp tối đa `work_mem × hash_mem_multiplier` (mặc định 4 MB × 2). Không đủ thì Hash Join chia dữ liệu thành nhiều **batch** và ghi ra file tạm trên đĩa.

**⏸️ THỰC HÀNH 4.3**

```sql
SET work_mem = '64kB';
EXPLAIN (ANALYZE, BUFFERS)
SELECT c.city, count(*) FROM orders o JOIN customers c ON c.id = o.customer_id
GROUP BY c.city;
RESET work_mem;
```

→ **Phải thấy:** `Buckets: 4096  Batches: 16  Memory Usage: 200kB`, và một dòng mới **`temp read=1206 written=1206`**. Thời gian tăng khoảng **20–25%** so với thực hành 4.1, đo cùng điều kiện cache. · **Ý nghĩa:** `Batches` lớn hơn 1 là dấu hiệu bảng băm không vừa bộ nhớ. Ở đây chỉ chậm 25%, vì file tạm nằm trong OS cache. Trên máy có tải đĩa thật, và với bảng băm cỡ GB, mức chậm là nhiều lần.

> **Đừng vội tăng `work_mem` toàn server.** `work_mem` được cấp **cho mỗi node** sắp xếp/băm, **trong mỗi query**, **trên mỗi kết nối**. 200 kết nối × 3 node × 256 MB là 150 GB. Tăng nó cho **từng phiên** hoặc **từng role** chạy báo cáo nặng thì an toàn hơn: `SET work_mem = '256MB';` ngay trước câu báo cáo. Xem [Vận hành và tuning](../6-operations/02-ops-and-tuning.md).

---

## 5. Merge Join

```
Merge Join
  Merge Cond: (a.x = b.y)
  ->  <bên trái, đã sắp theo x>     từ Index Scan, hoặc từ node Sort
  ->  <bên phải, đã sắp theo y>
```

Merge Join cần **cả hai bên đã được sắp xếp** theo khóa JOIN. Nếu có index trên khóa JOIN ở cả hai bên, việc sắp xếp là miễn phí và Merge Join rất khó bị đánh bại.

**⏸️ THỰC HÀNH 5.1** — cần bảng `ord_lab` từ [module 02 mục 6](./02-planner-and-statistics.md#6-ba-cách-quét-bảng-và-ngưỡng-chuyển-giữa-chúng):

```sql
EXPLAIN (ANALYZE)
SELECT count(*) FROM orders o JOIN ord_lab l ON l.id = o.id;

EXPLAIN (ANALYZE)
SELECT o.id, l.status FROM orders o JOIN ord_lab l ON l.id = o.id
ORDER BY o.id LIMIT 5;
```

→ **Phải thấy:** cả hai câu đều là `Merge Join` trên hai `Index Only Scan` / `Index Scan` theo khóa chính, **không có node `Sort` nào**. Câu đầu ghép 300.000 cặp mà không cần bảng băm. Câu thứ hai chạy **~0,04 ms**: nó dừng ngay sau 5 cặp đầu tiên. · **Ý nghĩa:** đây là điểm mạnh riêng của Merge Join: kết quả ra **theo thứ tự**, và ra **từ từ**, nên `ORDER BY ... LIMIT` được hưởng lợi trọn vẹn. Hash Join thì phải dựng xong bảng băm trước khi trả hàng đầu tiên.

Khi không có index, Merge Join phải tự `Sort` cả hai bên, và thường thua Hash Join. Ngoại lệ là khi query **đằng nào cũng cần** kết quả sắp theo khóa JOIN.

---

## 6. Bảng quyết định — planner chọn thế nào

| Hoàn cảnh | Thường thắng | Vì sao |
| --- | --- | --- |
| Bên ngoài **ít hàng**, bên trong **có index** trên khóa JOIN | Nested Loop | `n` lần tra index rẻ hơn đọc hết bên trong |
| Cả hai bên **nhiều hàng**, điều kiện `=`, bảng băm vừa bộ nhớ | Hash Join | Mỗi bên đọc một lần |
| Cả hai bên **đã sắp** theo khóa JOIN (có index), hoặc cần kết quả **đã sắp** | Merge Join | Không tốn bộ nhớ băm, trả hàng theo thứ tự |
| Điều kiện **không phải `=`** (khoảng, `LIKE`, `<>`) | Nested Loop (bắt buộc) | Hai thuật toán kia không làm được |
| `LIMIT` nhỏ, có index phù hợp | Nested Loop hoặc Merge Join | Dừng sớm được; Hash Join phải build xong trước |
| Bên ngoài **ước tính** 1 hàng | Nested Loop | **Đúng nếu ước tính đúng.** Nếu sai, đây là nguồn sự cố số một |

**⏸️ THỰC HÀNH 6.1** — vùng giữa, nơi không thuật toán nào thắng hẳn:

```sql
-- 12.000 đơn bị hủy × khách. Chạy mỗi biến thể 5 lần, lấy thời gian tốt nhất.
EXPLAIN (ANALYZE, TIMING OFF)
SELECT o.id, c.email FROM orders o JOIN customers c ON c.id = o.customer_id
WHERE o.status = 'cancelled';
-- rồi lần lượt: SET enable_hashjoin = off;  ...  SET enable_mergejoin = off;
```

→ **Phải thấy:** khi cache đã nóng, cả ba biến thể (Hash Join, Merge Join, Nested Loop + Memoize) đều chạy trong khoảng **35–45 ms** trên máy kiểm chứng. · **Ý nghĩa:** thời gian ở đây bị chi phối bởi việc quét 300.000 đơn để tìm 12.000 đơn hủy, chứ không phải bởi phép JOIN. Khi các phương án có chi phí gần nhau, planner chọn cái nào cũng được, và **đừng tốn công "tối ưu" thuật toán JOIN**. Muốn nhanh hơn, hãy xử lý node quét (một index trên `status`), không phải node JOIN.

---

## 7. Semi-join, anti-join, và vách đá của NOT IN

`EXISTS` và `NOT EXISTS` không trả về hàng của bảng bên kia; chúng chỉ hỏi *"có tồn tại không?"*. PostgreSQL thực hiện chúng bằng biến thể **semi-join** và **anti-join** của cả ba thuật toán: `Hash Semi Join`, `Hash Anti Join`, `Nested Loop Anti Join`... Điểm khác duy nhất: chúng **dừng ngay** khi tìm thấy hàng khớp đầu tiên.

`NOT IN (subquery)` thì khác, và cái khác đó là một trong những vách đá hiệu năng nổi tiếng nhất của PostgreSQL.

**⏸️ THỰC HÀNH 7.1** — SKU chưa từng bán, ba cách viết:

```sql
-- ① NOT EXISTS
EXPLAIN (ANALYZE)
SELECT count(*) FROM skus k
WHERE NOT EXISTS (SELECT 1 FROM order_items oi WHERE oi.sku_id = k.id);

-- ② NOT IN, work_mem mặc định: chỉ EXPLAIN, ĐỪNG ANALYZE toàn bảng (sẽ chạy nhiều phút)
EXPLAIN
SELECT count(*) FROM skus
WHERE id NOT IN (SELECT sku_id FROM order_items WHERE sku_id IS NOT NULL);

-- ②' cùng câu đó, nhưng chỉ trên 1.000 SKU, để đo được
EXPLAIN (ANALYZE)
SELECT count(*) FROM skus
WHERE id <= 1000
  AND id NOT IN (SELECT sku_id FROM order_items WHERE sku_id IS NOT NULL);

-- ③ NOT IN, đủ bộ nhớ
SET work_mem = '64MB';
EXPLAIN (ANALYZE)
SELECT count(*) FROM skus
WHERE id NOT IN (SELECT sku_id FROM order_items WHERE sku_id IS NOT NULL);
RESET work_mem;
```

→ **Phải thấy:**

| Cách | Node | Máy kiểm chứng |
| --- | --- | --- |
| ① `NOT EXISTS` | `Hash Right Anti Join` | **~120 ms** cho 50.000 SKU |
| ② `NOT IN`, 4 MB | `Filter: (NOT (ANY (id = (SubPlan 1).col1)))`, cost **~614 triệu** | không đo; ước tính hàng phút |
| ②' như trên, 1.000 SKU | `SubPlan 1` với `loops=1000` | **~1.600 ms** cho chỉ **1.000** SKU |
| ③ `NOT IN`, 64 MB | `Filter: (NOT (ANY (id = (hashed SubPlan 1).col1)))` | **~160 ms** cho 50.000 SKU |

· **Ý nghĩa:** chữ **`hashed`** là toàn bộ câu chuyện.

- Có `hashed`: PostgreSQL đưa 744.000 `sku_id` vào một bảng băm **một lần**, rồi mỗi SKU tra một lần. Đó là `n + m`.
- Không có `hashed`: với **mỗi** SKU, PostgreSQL duyệt lại danh sách 744.000 giá trị từ đầu cho đến khi thấy khớp. Với SKU chưa từng bán, nó duyệt **hết** danh sách mà không thấy. Đó là `n × m`: 10.000 SKU chưa bán × 744.000 = 7,4 tỷ phép so sánh.

Planner chỉ chọn `hashed SubPlan` khi nó **ước tính** bảng băm vừa ngân sách bộ nhớ băm, tức `work_mem × hash_mem_multiplier` (mặc định × 2, giống Hash Join ở [mục 4](#4-hash-join)). Trên máy kiểm chứng, với 744.000 hàng, ngưỡng `work_mem` nằm giữa **10 MB và 12 MB**, tức ngân sách băm khoảng 20–24 MB: `work_mem = 12MB` với `hash_mem_multiplier = 1` thì **không** băm, nhưng với mặc định 2 thì băm.

> **Vì sao đây là vách đá chứ không phải con dốc:** một câu `NOT IN` đang chạy 160 ms hôm nay, trên một server có `work_mem = 16MB`. Sáu tháng sau, `order_items` tăng gấp đôi, bảng băm ước tính không còn vừa 16 MB. Planner lặng lẽ chuyển sang plan không băm, và câu query chạy **hàng chục phút**. Không ai sửa code. Không có lỗi nào được báo.
>
> `NOT EXISTS` không có vách đá này: `Hash Anti Join` khi thiếu bộ nhớ thì chia batch và chậm **dần** ([mục 4](#4-hash-join)), chứ không đổi sang một thuật toán khác hẳn về độ phức tạp.
>
> Cộng thêm bẫy NULL ở [module 03 track 1](../1-sql-foundations/03-null-and-three-valued-logic.md), bạn có **hai** lý do độc lập để có một quy tắc đơn giản: **với subquery, dùng `NOT EXISTS`, đừng dùng `NOT IN`.** `NOT IN` với một danh sách hằng số ngắn (`status NOT IN ('cancelled', 'pending')`) thì không sao.

---

## 8. Thứ tự JOIN khi có nhiều bảng

Với JOIN nhiều bảng, planner còn phải chọn **thứ tự** ghép. `A ⋈ B ⋈ C` có thể là `(A ⋈ B) ⋈ C`, `(A ⋈ C) ⋈ B`, `(B ⋈ C) ⋈ A`... Với mỗi thứ tự lại có ba thuật toán cho mỗi phép ghép.

Nguyên tắc chung mà planner theo đuổi: **ghép các bảng làm kết quả trung gian nhỏ nhất trước**. Kết quả trung gian nhỏ thì mọi phép ghép sau đều rẻ.

Hai giới hạn cần biết:

| Tham số | Mặc định | Nghĩa |
| --- | --- | --- |
| `join_collapse_limit` | 8 | Planner chỉ xét lại thứ tự cho tối đa 8 bảng trong một nhóm `JOIN` tường minh. Quá số đó thì nó **giữ thứ tự bạn viết** |
| `geqo_threshold` | 12 | Từ 12 bảng trở lên, planner đổi sang thuật toán di truyền (GEQO): tìm một plan **đủ tốt** thay vì plan **tốt nhất**, vì số tổ hợp quá lớn |

Hệ quả thực tế: với query JOIN 10 bảng trở lên, thứ tự bạn viết trong câu SQL **bắt đầu có ý nghĩa**. Một ORM sinh ra câu JOIN 15 bảng sẽ được lập plan bằng GEQO. GEQO dùng hạt giống cố định (`geqo_seed`), nên cùng dữ liệu thì ra cùng plan, nhưng plan đó **không được đảm bảo là tốt nhất**, và có thể nhảy sang một plan khác hẳn khi statistics thay đổi nhẹ.

Và nhớ: thứ tự tối ưu phụ thuộc vào **ước lượng kích thước kết quả trung gian**. Mọi thứ ở [module 02 mục 7](./02-planner-and-statistics.md#7-bốn-nguyên-nhân-ước-lượng-sai) ở đây nhân lên theo số bảng: sai 10 lần ở bảng thứ nhất, 10 lần ở phép ghép thứ hai, là sai 100 lần ở phép ghép thứ ba.

---

## 9. Đo cho đúng — cái bẫy của cache lạnh

Khi bạn so hai plan, **lần chạy đầu tiên** thường chậm hơn các lần sau, vì dữ liệu chưa nằm trong `shared_buffers`. Trong `EXPLAIN (ANALYZE, BUFFERS)`, dấu hiệu là `read=` lớn (đọc từ ngoài bộ đệm) thay vì `hit=`.

Ví dụ thật khi viết module này: lần đầu đo [thực hành 6.1](#6-bảng-quyết-định--planner-chọn-thế-nào), Hash Join mất 71 ms còn Nested Loop + Memoize chỉ 52 ms. Kết luận vội sẽ là "planner chọn sai". Đo lại 5 lần mỗi biến thể khi cache đã nóng, cả ba đều khoảng 35–45 ms. Chênh lệch ban đầu **hoàn toàn là do cache**.

Quy trình so sánh plan cho tử tế:

1. Chạy mỗi biến thể **ít nhất 3–5 lần**, bỏ lần đầu, lấy trung vị hoặc giá trị tốt nhất
2. Dùng `EXPLAIN (ANALYZE, TIMING OFF)` khi chỉ cần tổng thời gian. Đo thời gian từng node tốn chi phí đáng kể với plan có hàng triệu vòng lặp
3. So **`Buffers`**, không chỉ so thời gian. Số page đọc ổn định hơn nhiều so với mili-giây
4. Nhớ rằng production có cache khác máy bạn. Một plan thắng khi mọi thứ nằm trong RAM có thể thua khi dữ liệu phải đọc từ đĩa
5. Chênh lệch dưới ~20% thì coi như **hòa**, trừ khi bạn đã đo nhiều lần và nó ổn định

---

## 10. Bài tập

Bật `SET max_parallel_workers_per_gather = 0;` cho mọi bài để plan dễ đọc. Thời gian trên máy bạn sẽ khác máy kiểm chứng; **tỷ lệ** giữa các biến thể mới là thứ cần khớp.

### Bài 1 — Dự đoán thuật toán ⭐

**Viết ra trước** thuật toán JOIN mà bạn nghĩ planner sẽ chọn cho từng câu, kèm một câu lý do. Rồi mới chạy `EXPLAIN`.

```sql
-- a) Một khách và các đơn của họ
SELECT * FROM customers c JOIN orders o ON o.customer_id = c.id WHERE c.id = 42;

-- b) Mọi sản phẩm với shop của chúng
SELECT p.name, s.name FROM products p JOIN shops s ON s.id = p.shop_id;

-- c) 10 SKU đầu tiên theo id, kèm tồn kho
SELECT k.id, i.stock_on_hand FROM skus k JOIN inventories i ON i.sku_id = k.id ORDER BY k.id LIMIT 10;

-- d) Mọi SKU với tồn kho
SELECT k.id, i.stock_on_hand FROM skus k JOIN inventories i ON i.sku_id = k.id;

-- e) Review cùng ngày với một đơn của cùng khách
SELECT count(*) FROM reviews r JOIN orders o ON o.customer_id = r.customer_id
 AND o.placed_at::date = r.created_at::date;
```

<details><summary>Đáp án</summary>

**Tự chấm:** câu (a) phải cho bạn một câu hỏi thú vị: `orders.customer_id` **không có index**, vậy planner làm gì? Ở câu (e), hãy xác định điều kiện nào là `Hash Cond` và điều kiện nào bị đẩy xuống `Join Filter`. Ghi lại **số câu đoán đúng / 5**, cộng dồn với [bài 1 module 02](./02-planner-and-statistics.md#11-bài-tập).

- **a.** Nested Loop phù hợp khi một bên có tối đa một khách qua PK. Phía `orders` có thể dùng node quét với `customer_id = 42`.
- **b.** Hash Join thuận lợi vì có thể dựng hash từ bảng shop nhỏ.
- **c.** Merge Join hoặc Nested Loop có thể tận dụng thứ tự của hai PK cùng LIMIT.
- **d.** Hash Join là ứng viên khi đọc hết hai bảng.
- **e.** Cả hai phép bằng có thể là `Hash Cond`, kể cả phép so sánh ngày đã ép kiểu.

Đối chiếu các dự đoán với plan thực tế.

</details>

### Bài 2 — Tự dựng vách đá NOT IN, rồi đo độ cao ⭐⭐

1. Tìm ngưỡng `work_mem` mà tại đó câu ② ở [thực hành 7.1](#7-semi-join-anti-join-và-vách-đá-của-not-in) chuyển giữa `SubPlan` và `hashed SubPlan` **trên máy bạn** (chỉ cần `EXPLAIN`).
2. Tạo bảng `oi_big` bằng cách nhân đôi `order_items` (`INSERT ... SELECT` thêm một lần nữa với `id` khác). Tìm lại ngưỡng. Nó dịch bao nhiêu?
3. Với `work_mem` nằm **giữa** hai ngưỡng: câu `NOT IN` trên `order_items` dùng plan gì, và trên `oi_big` dùng plan gì?
4. Viết một đoạn 5 câu giải thích cho một đồng nghiệp chưa đọc module này: vì sao câu `NOT IN` "đang chạy tốt" có thể hỏng khi dữ liệu tăng, và cách viết nào miễn nhiễm.

<details><summary>Đáp án</summary>

**Tự chấm:** ở ② ngưỡng phải tăng **khoảng gấp đôi**. Trên máy kiểm chứng: bảng gốc chuyển sang `hashed` trong khoảng **10–12 MB**, bảng gấp đôi trong khoảng **22–24 MB**. Ở ③, bảng gốc là `hashed`, bảng lớn thì không.

Khi subquery đủ nhỏ, planner có thể băm nó và tra từng khóa nhanh. Vượt ngưỡng bộ nhớ, plan có thể chuyển sang subplan không băm, và việc kiểm tra nhiều lần tốn hơn rõ rệt. Nhân đôi dữ liệu làm tăng kích thước ước lượng của subplan. Với mức bộ nhớ giữa hai ngưỡng, bản gốc có thể băm còn bản lớn thì không. Viết `NOT EXISTS` có tương quan theo khóa để planner có thể chọn anti-join và để khóa NULL ở phía trong không đầu độc kết quả.

</details>

### Bài 3 — Nested Loop tốt và Nested Loop xấu

1. Viết một câu JOIN mà planner tự chọn Nested Loop, và **chứng minh** nó đúng: ép Hash Join và Merge Join, đo cả ba.
2. Viết một câu mà khi bị ép Nested Loop thì chậm ít nhất **50 lần** so với plan tự chọn. Giải thích bằng `loops` và `Rows Removed by Join Filter`.
3. Tạo index `CREATE INDEX oi_order_id ON order_items (order_id);`, chạy lại câu ở ②. Nested Loop bị ép bây giờ chậm hay nhanh hơn plan tự chọn? Planner có tự đổi lựa chọn không? Nhớ `DROP INDEX oi_order_id;` sau khi xong: DB thực hành cố tình thiếu index này.

<details><summary>Đáp án</summary>

**Tự chấm:** ở ③, planner phải **tự** chọn Nested Loop với `Index Scan using oi_order_id` bên trong. Trên máy kiểm chứng, câu 20 đơn chạy **~0,09 ms**, so với ~67 ms của Hash Join không index và ~1.280 ms của Nested Loop không index. Một index đổi thứ tự thắng thua của cả ba thuật toán.

Giữ nguyên phép JOIN và thay độ chọn lọc để đo đúng tác động:

```sql
SELECT o.id, oi.id AS item_id
FROM orders o
JOIN order_items oi ON oi.order_id = o.id
WHERE o.id BETWEEN 1 AND 20;
```

Với một khóa ngoài nhỏ và index phía trong, Nested Loop có thể chỉ thực hiện vài lượt dò. Với cùng câu và phía trong chưa có index, Nested Loop bị ép có thể xét lại gần hết đầu vào cho mỗi đơn. Đọc `loops`, số hàng bị loại và xem có node `Materialize` hay không. So thời gian và tỷ lệ thực đo thay vì giả định tỷ lệ đã cho trong đề.

</details>

### Bài 4 — Phòng thí nghiệm planner (khởi đầu Dự án 3) ⭐⭐⭐

Đây là điểm khởi đầu của [Dự án 3 trong ROADMAP](../ROADMAP.md#7-bảy-dự-án-thực-hành).

Với **một** câu JOIN hai bảng do bạn chọn trên DB thực hành, tạo ra **ba** biến thể dữ liệu hoặc schema (thêm/bớt index, đổi kích thước một bên bằng `WHERE`, đổi `work_mem`...) sao cho planner **tự chọn** lần lượt Nested Loop, Hash Join và Merge Join, **không dùng `enable_*`**.

Với mỗi biến thể, nộp:
- output `EXPLAIN (ANALYZE, BUFFERS)`
- một đoạn giải thích **vì sao** planner chọn thuật toán đó, dẫn ra con số `rows` và `cost` cụ thể trong plan
- thời gian khi ép hai thuật toán còn lại, đo theo [quy trình ở mục 9](#9-đo-cho-đúng--cái-bẫy-của-cache-lạnh)

<details><summary>Đáp án</summary>

**Tự chấm:** trong cả ba biến thể, thuật toán planner tự chọn phải nhanh nhất hoặc hòa (chênh dưới 20%). Nếu có biến thể planner chọn **sai** rõ rệt, đó không phải thất bại. Đó là phát hiện đáng giá nhất của bài: hãy truy về nguyên nhân bằng [module 02 mục 7](./02-planner-and-statistics.md#7-bốn-nguyên-nhân-ước-lượng-sai).

Giữ một phép ghép theo `o.id = oi.order_id`. Thử (1) dải ID rất nhỏ và index phía trong, (2) bỏ giới hạn và bỏ index FK trên bản sao, (3) phục hồi index FK và yêu cầu đầu ra theo `o.id` trên tập đủ lớn. Ba cấu hình lần lượt tạo điều kiện thuận lợi cho Nested Loop, Hash Join và Merge Join. Dùng `EXPLAIN` để kiểm tra từng lựa chọn tự nhiên, rồi điều chỉnh dải hoặc thứ tự nếu cần. So cùng kết quả chuẩn trong từng biến thể khi đo hai thuật toán đối chứng.

</details>

### Tiêu chí tự đánh giá

- [ ] Mô tả được ba thuật toán JOIN bằng hình ảnh, không cần nhìn tài liệu, và suy ra chi phí của từng cái
- [ ] Đọc được `loops`, `Rows Removed by Join Filter`, `Batches`, `Hits/Misses` của Memoize, và biết mỗi con số cảnh báo điều gì
- [ ] Nói được vì sao Hash Join không dùng được cho JOIN theo khoảng, và thấy tận mắt `Disabled: true`
- [ ] Giải thích vì sao Merge Join hợp với `ORDER BY ... LIMIT`
- [ ] Nhìn một plan có `Nested Loop` + `Seq Scan` bên trong + `loops` lớn và biết ngay phải kiểm tra gì
- [ ] Giải thích vách đá `NOT IN`, bao gồm vai trò của chữ `hashed` và của `work_mem`
- [ ] Biết vì sao không tăng `work_mem` toàn server một cách tùy tiện
- [ ] So sánh hai plan theo đúng quy trình: đo nhiều lần, bỏ cache lạnh, so `Buffers`
- [ ] Hoàn thành bài 4 với ba thuật toán được planner **tự** chọn

---

**Tiếp theo:** hết phần lõi L2. Sang [L3 · Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md): bạn đã hiểu MVCC từ bên trong, giờ là lúc dùng nó để giữ cho hệ thống **đúng** khi 1.000 người cùng mua một món hàng.

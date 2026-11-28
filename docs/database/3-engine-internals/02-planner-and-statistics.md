# 02 — Planner và statistics: PostgreSQL đoán thế nào, và vì sao đoán sai

> Bạn viết *"cho tôi các đơn bị hủy"*. PostgreSQL phải tự quyết: quét cả bảng, hay dùng index? Nếu dùng index, dùng loại quét nào? Nếu có JOIN, ghép bảng nào trước, bằng thuật toán nào?
>
> Người ra những quyết định đó là **planner**. Nó không chạy thử. Nó **đoán** mỗi bước sẽ trả về bao nhiêu hàng, rồi chọn phương án rẻ nhất theo phép đoán đó. Hầu hết query chậm "bí ẩn" không phải do planner ngốc, mà do nó **đoán sai số hàng**. Module này dạy bạn đọc được phép đoán đó, kiểm tra nó, và sửa nó.

**Điều kiện:** [01 — MVCC](./01-mvcc.md) · đã đọc lướt [Index và EXPLAIN mục 1–5](../5-performance/01-indexing-and-explain.md) để biết index B-tree là gì (chưa cần nắm sâu)

**Thời lượng:** ~2 tuần. Đây là module dài nhất của track, và là module bạn sẽ quay lại nhiều nhất.

---

## Mục lục

1. [Overview — vì sao cần planner](#1-overview--vì-sao-cần-planner)
2. [Mental model — GPS dẫn đường với một tấm bản đồ cũ](#2-mental-model--gps-dẫn-đường-với-một-tấm-bản-đồ-cũ)
3. [Đọc EXPLAIN — từng con số nghĩa là gì](#3-đọc-explain--từng-con-số-nghĩa-là-gì)
4. [Cost model — tính tay chi phí một Seq Scan](#4-cost-model--tính-tay-chi-phí-một-seq-scan)
5. [Statistics — planner biết gì về dữ liệu của bạn](#5-statistics--planner-biết-gì-về-dữ-liệu-của-bạn)
6. [Ba cách quét bảng, và ngưỡng chuyển giữa chúng](#6-ba-cách-quét-bảng-và-ngưỡng-chuyển-giữa-chúng)
7. [Bốn nguyên nhân ước lượng sai](#7-bốn-nguyên-nhân-ước-lượng-sai)
8. [Hiệu ứng domino — một con số sai kéo đổ cả plan](#8-hiệu-ứng-domino--một-con-số-sai-kéo-đổ-cả-plan)
9. [Hộp dụng cụ — và thứ KHÔNG nên dùng](#9-hộp-dụng-cụ--và-thứ-không-nên-dùng)
10. [Trade-offs](#10-trade-offs)
11. [Bài tập](#11-bài-tập)

---

## 1. Overview — vì sao cần planner

Nhớ lại [module 00](../1-sql-foundations/00-sql-basics.md#1-overview--sql-là-gì-và-vì-sao-nó-khác-mọi-thứ-bạn-đã-học): SQL là ngôn ngữ **khai báo**. Bạn nói *muốn gì*, database lo *làm thế nào*. Planner chính là bộ phận "lo làm thế nào".

Với một câu JOIN 5 bảng, số cách thực hiện là **hàng nghìn**: thứ tự ghép bảng (5! = 120 cách), thuật toán cho mỗi phép ghép (3 loại), cách đọc mỗi bảng (quét cả bảng hay dùng một trong các index)... Các phương án này có thể chênh nhau **hàng nghìn lần** về tốc độ.

Planner PostgreSQL là **cost-based**: nó gán cho mỗi phương án một con số **chi phí ước tính**, rồi chọn phương án có chi phí nhỏ nhất. Để tính chi phí, nó cần biết mỗi bước trả về **bao nhiêu hàng**. Mà nó không thể đếm thật (đếm thật tức là chạy luôn query rồi), nên nó **ước lượng** dựa trên **statistics**: một bản tóm tắt về dữ liệu, do `ANALYZE` thu thập.

```
    SQL ──► parser ──► planner ──────────────────► executor ──► kết quả
                          │  ▲
                          │  └── statistics (pg_stats) ← ANALYZE
                          └───── cost model (seq_page_cost, random_page_cost, ...)
```

> **Câu quan trọng nhất của module:** chất lượng của plan **không bao giờ tốt hơn** chất lượng của phép ước lượng số hàng. Cost model có thể hơi lệch mà plan vẫn ổn. Số hàng lệch 100 lần thì gần như chắc chắn plan tệ.

---

## 2. Mental model — GPS dẫn đường với một tấm bản đồ cũ

Planner giống **ứng dụng dẫn đường** trên điện thoại:

| Ứng dụng dẫn đường | Planner |
| --- | --- |
| Có nhiều tuyến đường từ A tới B | Có nhiều plan cho cùng một query |
| Ước tính thời gian mỗi tuyến dựa trên **dữ liệu bản đồ**: độ dài, tốc độ tối đa, mật độ xe | Ước tính chi phí mỗi plan dựa trên **statistics**: số hàng, phân phối giá trị |
| Chọn tuyến có thời gian ước tính ngắn nhất | Chọn plan có cost ước tính nhỏ nhất |
| **Không lái thử** mọi tuyến trước khi chọn | **Không chạy thử** mọi plan trước khi chọn |

Và ứng dụng dẫn đường sai theo đúng những cách planner sai:

- **Bản đồ cũ**: con đường mới mở chưa có trên bản đồ, hoặc cây cầu đã đóng. → *Statistics lỗi thời*.
- **Giả định các yếu tố độc lập**: nó cho rằng giờ cao điểm và trời mưa ảnh hưởng độc lập, trong khi thực tế trời mưa lúc cao điểm thì kẹt gấp bội. → *Planner giả định các cột độc lập*.
- **Không có dữ liệu cho một đoạn đường**: nó đành dùng một con số mặc định. → *Điều kiện trên biểu thức, planner dùng selectivity mặc định*.
- **Một đoạn sai kéo cả tuyến sai**: ước tính sai một đoạn làm nó chọn một tuyến vòng vèo cho cả hành trình. → *Ước lượng sai ở một node lan lên mọi node phía trên*.

Mục 7 và 8 lần lượt đi qua từng cách sai này, trên dữ liệu thật.

---

## 3. Đọc EXPLAIN — từng con số nghĩa là gì

`EXPLAIN` in plan mà planner đã chọn, **không chạy** query. `EXPLAIN ANALYZE` **chạy thật** và in thêm số liệu đo được.

> ⚠️ `EXPLAIN ANALYZE` chạy thật, kể cả với `UPDATE`/`DELETE`. Muốn xem plan của câu ghi mà không thay đổi dữ liệu, bọc nó trong `BEGIN; EXPLAIN ANALYZE ...; ROLLBACK;`.

**⏸️ THỰC HÀNH 3.1**

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM orders WHERE status = 'cancelled';
```

Trên máy kiểm chứng:

```
 Seq Scan on orders  (cost=0.00..10770.00 rows=12240 width=60)
                     (actual time=19.668..106.769 rows=12000.00 loops=1)
   Filter: (status = 'cancelled'::text)
   Rows Removed by Filter: 288000
   Buffers: shared hit=5675 read=1345
 Planning Time: 0.088 ms
 Execution Time: 107.833 ms
```

Đọc từng phần:

| Phần | Nghĩa |
| --- | --- |
| `Seq Scan on orders` | Loại node: quét tuần tự toàn bộ bảng |
| `cost=0.00..10770.00` | Chi phí **ước tính**: trước khi trả hàng đầu tiên `..` khi trả xong hàng cuối. Đơn vị là "đơn vị chi phí", **không phải** mili-giây |
| `rows=12240` | Số hàng **ước tính** node này trả về. ← **con số quan trọng nhất** |
| `width=60` | Độ rộng trung bình ước tính của một hàng, tính bằng byte |
| `actual time=19.668..106.769` | Thời gian **đo được** (ms): tới hàng đầu tiên `..` tới hàng cuối |
| `rows=12000.00` | Số hàng **thực tế**. PostgreSQL 18 in kèm phần thập phân vì đây là số trung bình mỗi vòng lặp |
| `loops=1` | Node này chạy bao nhiêu lần. `actual time` và `rows` là **trung bình mỗi lần**, nên tổng = giá trị × `loops` |
| `Rows Removed by Filter` | Số hàng đã đọc rồi bị loại. Số này lớn là dấu hiệu có thể cần index |
| `Buffers: shared hit=5675 read=1345` | Số page (8KB) đọc từ bộ nhớ đệm (`hit`) và từ đĩa/OS cache (`read`) |

### Thói quen số một: so `rows` ước tính với `rows` thực tế

Ở ví dụ trên: ước tính **12.240**, thực tế **12.000**. Lệch 2%, rất tốt.

> **Quy tắc ngón tay cái:** lệch dưới **10 lần** thì thường chưa phải vấn đề. Lệch **100 lần** trở lên, ở một node nằm dưới một phép JOIN, là nghi phạm số một của mọi plan tệ. Khi đọc một plan dài, hãy đi **từ dưới lên** và tìm node **đầu tiên** mà hai con số `rows` lệch nhau lớn. Mọi node phía trên nó đều được xây trên một con số sai.

> Số ước tính trên máy bạn sẽ hơi khác (ví dụ 11.900 thay vì 12.240), vì `ANALYZE` **lấy mẫu ngẫu nhiên**. Số thực tế thì không đổi. Đây là lý do mọi con số `rows=` ước tính trong module này đều nên đọc là "khoảng".

### Đọc plan nhiều tầng

Plan là một **cây**. Node con thụt vào trong, và node con chạy trước, đưa hàng lên node cha:

```
Hash Join                                   ← (3) ghép hai luồng hàng
  Hash Cond: (o.customer_id = c.id)
  ->  Seq Scan on orders o                  ← (1) luồng bên ngoài
  ->  Hash                                  ← (2b) dựng bảng băm từ...
        ->  Seq Scan on customers c         ← (2a) ...luồng bên trong
```

Chi phí của node cha **bao gồm** chi phí các node con. Thời gian `actual time` cũng vậy. Muốn biết một node **tự nó** tốn bao nhiêu, lấy thời gian của nó trừ thời gian của các con.

Các loại node JOIN (`Nested Loop`, `Hash Join`, `Merge Join`) là nội dung của [module 03](./03-join-algorithms.md). Module này tập trung vào các node **quét bảng** và con số `rows`.

---

## 4. Cost model — tính tay chi phí một Seq Scan

Chi phí là một con số tổng hợp từ vài tham số, đo bằng đơn vị "chi phí đọc tuần tự một page":

| Tham số | Mặc định | Nghĩa |
| --- | --- | --- |
| `seq_page_cost` | 1.0 | Đọc một page **tuần tự** (page kế tiếp page vừa đọc) |
| `random_page_cost` | 4.0 | Đọc một page **ngẫu nhiên** (nhảy tới chỗ bất kỳ) |
| `cpu_tuple_cost` | 0.01 | Xử lý một hàng |
| `cpu_operator_cost` | 0.0025 | Tính một toán tử/hàm (ví dụ một phép so sánh trong `WHERE`) |

Công thức của Seq Scan:

```
cost = (số page × seq_page_cost) + (số hàng × cpu_tuple_cost) + (số hàng × số phép so sánh × cpu_operator_cost)
```

**⏸️ THỰC HÀNH 4.1** — kiểm chứng bằng tay:

```sql
SELECT relpages, reltuples FROM pg_class WHERE relname = 'orders';
EXPLAIN SELECT * FROM orders;
EXPLAIN SELECT * FROM orders WHERE status = 'cancelled';
```

→ **Phải thấy:** `relpages = 7020`, `reltuples = 300000`. Plan thứ nhất `cost=0.00..10020.00`, plan thứ hai `cost=0.00..10770.00`. · **Ý nghĩa:**

```
Không WHERE:  7020 × 1.0 + 300000 × 0.01                      = 7020 + 3000        = 10020 ✓
Có WHERE:     7020 × 1.0 + 300000 × 0.01 + 300000 × 1 × 0.0025 = 10020 + 750       = 10770 ✓
```

Không có phép màu nào. Cost là một công thức bạn tính tay được. (Nếu `relpages` trên máy bạn khác 7020, hãy dùng số của bạn; bảng có thể đã từng bị `UPDATE`.)

### Vì sao `random_page_cost = 4`

Con số 4 ra đời thời ổ đĩa quay, khi đọc ngẫu nhiên chậm hơn đọc tuần tự rất nhiều. Trên SSD, khoảng cách này nhỏ hơn hẳn, và nhiều hệ thống production đặt `random_page_cost` khoảng **1.1**. Hạ con số này làm planner **ưa index hơn**, vì index scan là đọc ngẫu nhiên.

Đây là một ví dụ tốt về mức độ ảnh hưởng của cost model: nó không làm planner đoán sai số hàng, nhưng nó dời **ngưỡng** mà planner chuyển từ quét bảng sang dùng index. Xem [mục 6](#6-ba-cách-quét-bảng-và-ngưỡng-chuyển-giữa-chúng).

---

## 5. Statistics — planner biết gì về dữ liệu của bạn

`ANALYZE` đọc một **mẫu ngẫu nhiên** (mặc định tối đa 30.000 hàng, tức `300 × default_statistics_target`) và lưu một bản tóm tắt cho **từng cột**. Bạn đọc bản tóm tắt đó ở view `pg_stats`:

| Cột trong `pg_stats` | Nghĩa | Planner dùng để |
| --- | --- | --- |
| `null_frac` | Tỷ lệ NULL | Ước lượng `IS NULL` / `IS NOT NULL` |
| `n_distinct` | Số giá trị khác nhau. **Số âm** nghĩa là tỷ lệ so với số hàng: `-1` = mọi giá trị đều khác nhau | Ước lượng `=` với giá trị hiếm; ước lượng `GROUP BY` ra bao nhiêu nhóm |
| `most_common_vals` / `most_common_freqs` | **MCV**: danh sách giá trị phổ biến nhất kèm tần suất | Ước lượng `=` với giá trị phổ biến |
| `histogram_bounds` | Các mốc chia phần dữ liệu **còn lại** (ngoài MCV) thành ~100 xô có **số hàng bằng nhau** | Ước lượng `<`, `>`, `BETWEEN` |
| `correlation` | Thứ tự vật lý trên đĩa khớp với thứ tự giá trị tới mức nào, từ -1 đến 1 | Ước lượng chi phí index scan: đọc liền mạch hay nhảy lung tung |

### Ước lượng `=` bằng MCV

**⏸️ THỰC HÀNH 5.1**

```sql
SELECT most_common_vals, most_common_freqs
FROM pg_stats WHERE tablename = 'orders' AND attname = 'status';
```

→ **Phải thấy:** năm trạng thái, kèm tần suất xấp xỉ `delivered 0.68 · confirmed 0.098 · shipping 0.092 · pending 0.086 · cancelled 0.041`. · **Ý nghĩa:** ước lượng cho `status = 'cancelled'` chính là `0.0408 × 300000 = 12240`, đúng con số `rows=12240` ở [thực hành 3.1](#3-đọc-explain--từng-con-số-nghĩa-là-gì). Planner không làm gì phức tạp hơn một phép nhân.

### Ước lượng `=` cho giá trị không nằm trong MCV

Với cột có nhiều giá trị như `shop_id` (200 shop), MCV chỉ chứa vài giá trị. Với giá trị ngoài danh sách, planner giả định **phần còn lại chia đều**:

```
selectivity = (1 − tổng tần suất MCV) / (n_distinct − số giá trị trong MCV)
```

**⏸️ THỰC HÀNH 5.2**

```sql
SELECT n_distinct,
       array_length(most_common_vals::text::text[], 1) AS so_mcv,
       (SELECT sum(f) FROM unnest(most_common_freqs) f) AS tong_mcf
FROM pg_stats WHERE tablename = 'orders' AND attname = 'shop_id';

EXPLAIN SELECT * FROM orders WHERE shop_id = 7;
```

→ **Phải thấy:** trên máy kiểm chứng `n_distinct = 200`, `so_mcv = 5`, `tong_mcf ≈ 0.0298`, và plan ước tính `rows=1493`. Thay vào công thức: `(1 − 0.0298) / (200 − 5) × 300000 ≈ 1493` ✓. Thực tế mỗi shop có đúng **1500** đơn. · **Ý nghĩa:** khi dữ liệu phân phối đều, giả định "chia đều" rất chính xác. Khi dữ liệu **lệch** (vài shop lớn chiếm phần lớn đơn), đây là chỗ ước lượng bắt đầu sai. Tăng `default_statistics_target` làm MCV dài hơn và bắt được nhiều giá trị lệch hơn.

### Ước lượng khoảng bằng histogram

Với `price < 500000`, planner tìm xem 500.000 rơi vào xô nào của histogram rồi **nội suy tuyến tính** trong xô đó.

**⏸️ THỰC HÀNH 5.3**

```sql
SELECT (histogram_bounds::text::numeric[])[9:11] AS ba_moc
FROM pg_stats WHERE tablename = 'skus' AND attname = 'price';

EXPLAIN ANALYZE SELECT * FROM skus WHERE price < 500000;
```

→ **Phải thấy:** trên máy kiểm chứng, ba mốc là `{468000, 518000, 571000}`: 500.000 nằm trong xô thứ 9, cách mốc dưới `(500000 − 468000) / (518000 − 468000) = 64%`. Vậy khoảng `(8 + 0.64) / 100 ≈ 8.6%` phần histogram nhỏ hơn 500.000. Cộng thêm phần MCV có giá trị < 500.000, planner ra `rows=4671`; thực tế **4582**. · **Ý nghĩa:** lệch chưa tới 2%. Histogram "đều số hàng" (equi-depth) làm việc rất tốt với dữ liệu liên tục, kể cả khi phân phối lệch, vì xô nào cũng chứa cùng số hàng.

### `correlation` — cùng số hàng, chi phí khác nhau

Hai câu cùng trả về khoảng 1% bảng có thể có chi phí chênh nhau hàng chục lần, tùy **các hàng đó nằm rải rác hay nằm liền nhau** trên đĩa. Đó là thông tin mà `correlation` mang. Bạn sẽ đo nó ở [mục 6](#6-ba-cách-quét-bảng-và-ngưỡng-chuyển-giữa-chúng).

---

## 6. Ba cách quét bảng, và ngưỡng chuyển giữa chúng

Để thí nghiệm với index mà không làm lệch DB thực hành, tạo một bản sao **được xếp theo `id`** (để `correlation` của `id` bằng 1) và thêm vài index:

```sql
DROP TABLE IF EXISTS ord_lab;
CREATE TABLE ord_lab AS SELECT * FROM orders ORDER BY id;
ALTER TABLE ord_lab ADD PRIMARY KEY (id);
CREATE INDEX ord_lab_status ON ord_lab (status);
CREATE INDEX ord_lab_shop   ON ord_lab (shop_id);
CREATE INDEX ord_lab_total  ON ord_lab (total_amount);
VACUUM ANALYZE ord_lab;

SELECT attname, correlation FROM pg_stats
WHERE tablename = 'ord_lab' AND attname IN ('id', 'shop_id', 'total_amount');
```

→ `id` có `correlation = 1` (hàng nằm trên đĩa đúng theo thứ tự `id`). `shop_id` và `total_amount` có correlation ≈ 0 (rải rác hoàn toàn).

Ba cách quét:

| Node | Cách làm | Thắng khi |
| --- | --- | --- |
| **Seq Scan** | Đọc **mọi** page, tuần tự, lọc từng hàng | Lấy một phần **lớn** của bảng; bảng nhỏ |
| **Index Scan** | Đi theo index, với **mỗi** mục thì nhảy tới page chứa hàng đó | Lấy **rất ít** hàng; hoặc các hàng nằm **liền nhau** (correlation cao); hoặc cần kết quả **đã sắp xếp** theo cột của index |
| **Bitmap Heap Scan** | Quét index trước, gom mọi vị trí thành một **bitmap** xếp theo số page, rồi đọc các page **theo thứ tự**, mỗi page một lần | Khoảng giữa: quá nhiều hàng cho Index Scan, quá ít cho Seq Scan; các hàng nằm rải rác. Còn **kết hợp** được nhiều index (`BitmapAnd`, `BitmapOr`) |

**⏸️ THỰC HÀNH 6.1** — cùng một cột, ba độ chọn lọc:

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM ord_lab WHERE shop_id = 7;           -- 0,5% bảng
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM ord_lab WHERE status = 'cancelled';  -- 4%
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM ord_lab WHERE status = 'delivered';  -- 68%
```

→ **Phải thấy:** hai câu đầu là `Bitmap Heap Scan`, câu thứ ba là `Seq Scan`, dù cột `status` **có** index. · **Ý nghĩa:** lấy 68% bảng qua index nghĩa là nhảy tới gần như mọi page, **theo thứ tự ngẫu nhiên**, cộng thêm việc đọc chính index. Quét tuần tự cả bảng rẻ hơn. Planner **không dùng index không phải vì nó quên**, mà vì nó tính ra quét bảng rẻ hơn. Trong 95% trường hợp "sao không dùng index của tôi?", planner đúng.

**⏸️ THỰC HÀNH 6.2** — cùng khoảng 1% bảng, khác correlation:

```sql
-- id: correlation = 1, các hàng nằm liền nhau
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM ord_lab WHERE id BETWEEN 100000 AND 102999;

-- total_amount: correlation ≈ 0, các hàng rải rác
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM ord_lab WHERE total_amount BETWEEN 10000000 AND 10300000;
```

→ **Phải thấy:**

| Điều kiện | Số hàng | Node | Buffers |
| --- | ---: | --- | ---: |
| `id BETWEEN ...` | 3.000 | Index Scan | **~48** page |
| `total_amount BETWEEN ...` | 2.877 | Bitmap Heap Scan | **~2.010** page |

· **Ý nghĩa:** số hàng gần như bằng nhau, nhưng số page phải đọc chênh **40 lần**. 3.000 hàng liền nhau nằm gọn trong ~40 page; 2.877 hàng rải rác thì mỗi hàng một page. Đây là thông tin mà một người chỉ biết "index giúp lọc nhanh" không thể thấy. Và đây là lý do **cùng một index** có thể nhanh ở bảng này, chậm ở bảng khác.

**⏸️ THỰC HÀNH 6.3** — ép planner đi đường khác để kiểm tra nó có đúng không:

```sql
-- 46.226 hàng rải rác (~15% bảng)
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM ord_lab WHERE total_amount BETWEEN 10000000 AND 14000000;

SET enable_bitmapscan = off;
SET enable_seqscan = off;
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM ord_lab WHERE total_amount BETWEEN 10000000 AND 14000000;
RESET enable_bitmapscan;
RESET enable_seqscan;
```

→ **Phải thấy:** planner tự chọn `Bitmap Heap Scan` (máy kiểm chứng: **~17 ms**). Bị ép sang `Index Scan`, nó chạy **~29 ms**, và cost ước tính tăng từ ~5.300 lên ~16.000. · **Ý nghĩa:** planner đúng, và cost ước tính **tăng cùng chiều** với thời gian thật. `enable_*` là công cụ **thí nghiệm** tuyệt vời để hỏi *"nếu đi đường kia thì sao?"*. Đừng bao giờ dùng nó để "sửa" query ở production ([mục 9](#9-hộp-dụng-cụ--và-thứ-không-nên-dùng)).

---

## 7. Bốn nguyên nhân ước lượng sai

### ① Statistics lỗi thời

`ANALYZE` chụp một bức ảnh. Dữ liệu thay đổi mà ảnh chưa chụp lại thì planner làm việc với **quá khứ**. Autovacuum tự `ANALYZE` khi khoảng **10%** bảng đã thay đổi, nhưng có một khoảng trống: **ngay sau một đợt import lớn**, trước khi autovacuum kịp chạy.

**⏸️ THỰC HÀNH 7.1** — mô phỏng import 200.000 đơn hoàn tiền:

```sql
ALTER TABLE ord_lab SET (autovacuum_enabled = off);    -- chặn autovacuum để thấy rõ khoảng trống

INSERT INTO ord_lab (id, order_number, customer_id, shop_id, status, total_amount, placed_at)
SELECT 1000000 + g, 'IMP-' || g, 1 + g % 50000, 1 + g % 200, 'refunded', 100000, now()
FROM generate_series(1, 200000) g;

EXPLAIN (ANALYZE) SELECT count(*), sum(total_amount) FROM ord_lab WHERE status = 'refunded';
ANALYZE ord_lab;
EXPLAIN (ANALYZE) SELECT count(*), sum(total_amount) FROM ord_lab WHERE status = 'refunded';
```

→ **Phải thấy:** trước `ANALYZE`, node quét ước tính **`rows=1`**, thực tế **200.000**: sai **200.000 lần**, và planner chọn `Index Scan` (máy kiểm chứng: ~77 ms). Sau `ANALYZE`, ước tính khoảng 200.000 và plan đổi sang `Parallel Seq Scan` (~40 ms).

· **Ý nghĩa:** trong statistics cũ, `'refunded'` **chưa từng tồn tại**, nên planner đoán nó gần như không có. Ở mục 8 bạn sẽ thấy con số `rows=1` này gây hại thế nào khi có JOIN phía trên.

**⏸️ THỰC HÀNH 7.1b** — vẫn trên bảng đó (đã `ANALYZE`, autovacuum vẫn tắt), bỏ `sum(total_amount)`, chỉ đếm:

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM ord_lab WHERE status = 'refunded';
VACUUM ord_lab;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM ord_lab WHERE status = 'refunded';
```

→ **Phải thấy:** cả hai lần đều là `Index Only Scan using ord_lab_status`, nhưng lần đầu có **`Heap Fetches: 200000`** (Buffers khoảng 2.400 page), sau `VACUUM` là **`Heap Fetches: 0`** (Buffers khoảng 160 page, ít hơn ~15 lần). · **Ý nghĩa:** tên node là "Index **Only**", nhưng 200.000 hàng vừa import nằm trên các page chưa được `VACUUM` bật bit *all-visible* trong visibility map ([MVCC mục 6](./01-mvcc.md#visibility-map-và-hint-bits-hai-việc-phụ-của-vacuum)), nên với **từng** hàng PostgreSQL vẫn phải mở page trong bảng ra kiểm tra hàng đó có nhìn thấy được không. Planner biết điều này: nó đọc tỷ lệ page all-visible (`pg_class.relallvisible`) khi tính cost. Sau một đợt import, `ANALYZE` sửa **ước lượng**; muốn Index Only Scan thật sự "only" thì còn cần `VACUUM`.

> **Bài học vận hành:** sau mọi đợt import, backfill hay `UPDATE` hàng loạt, **chạy `ANALYZE` trên bảng đó** ngay trong script migration. Đừng chờ autovacuum.

### ② Các cột tương quan với nhau

Với điều kiện `A AND B`, planner **nhân** hai selectivity với nhau, tức là giả định A và B **độc lập**. Với dữ liệu thật, giả định này thường sai: `city = 'Hà Nội' AND district = 'Cầu Giấy'`, `category = 'Điện thoại' AND brand = 'Apple'`...

DB thực hành có sẵn một cặp cột tương quan rất mạnh (bạn đã phát hiện nó ở [Dự án 1, câu 18 và 45](../1-sql-foundations/10-project-50-queries.md#10-nhóm-g--tổng-hợp-câu-4550)): **mọi** đơn bị hủy đều thuộc đúng 8 shop.

**⏸️ THỰC HÀNH 7.2**

```sql
EXPLAIN ANALYZE SELECT * FROM ord_lab WHERE status = 'cancelled' AND shop_id = 176;
```

Nếu bạn vừa làm thực hành 7.1, chạy lại khối tạo `ord_lab` ở [mục 6](#6-ba-cách-quét-bảng-và-ngưỡng-chuyển-giữa-chúng) trước để bảng sạch.

→ **Phải thấy:** ước tính **`rows≈60`**, thực tế **1500**: sai **25 lần**. · **Ý nghĩa:** planner tính `P(cancelled) × P(shop 176) × 300000 = 0.04 × 0.005 × 300000 = 60`. Nhưng shop 176 là một trong 8 shop "chứa" toàn bộ đơn hủy, nên thực tế là `12000 / 8 = 1500`. Hai điều kiện không độc lập.

Cách sửa: **extended statistics**, tức bảo PostgreSQL thu thập thống kê **chung** cho một nhóm cột:

```sql
CREATE STATISTICS ord_lab_status_shop (dependencies, mcv) ON status, shop_id FROM ord_lab;
ANALYZE ord_lab;
EXPLAIN ANALYZE SELECT * FROM ord_lab WHERE status = 'cancelled' AND shop_id = 176;
```

→ **Phải thấy:** ước tính nhảy lên **khoảng 1.300–1.700** (hai lần chạy trên máy kiểm chứng ra 1.356 và 1.620, vì mẫu `ANALYZE` khác nhau), sát với 1500 thực tế. · **Ý nghĩa:** `mcv` trên nhóm cột lưu lại những **tổ hợp** phổ biến, nên planner biết `(cancelled, 176)` là một tổ hợp thường gặp. Thử thêm với `shop_id = 177` (thực tế 0 đơn hủy): ước tính vẫn khoảng 60, vì tổ hợp hiếm không nằm trong MCV. Extended statistics không phải phép màu; nó giúp nhiều nhất cho các tổ hợp **phổ biến**.

### ③ Điều kiện trên biểu thức

Statistics được thu thập **theo cột**. Khi `WHERE` đặt điều kiện lên một **biểu thức** (`a - b`, `lower(email)`, `date(placed_at)`), planner không có thống kê nào về biểu thức đó và đành dùng **selectivity mặc định**: 0,5% với phép `=`.

**⏸️ THỰC HÀNH 7.3**

```sql
EXPLAIN ANALYZE SELECT * FROM inventories WHERE stock_on_hand - stock_reserved = 0;
```

→ **Phải thấy:** ước tính **`rows=250`**, thực tế **4223**: sai 17 lần. Con số 250 chính là `50000 × 0.005`, tức planner **không nhìn dữ liệu chút nào**. · **Ý nghĩa:** dấu hiệu nhận biết là một con số ước tính "tròn" một cách đáng ngờ: 0,5% hoặc 0,33% (với `<`, `>`) của số hàng.

Hai cách sửa, cả hai đều cho planner **thống kê trên biểu thức**:

```sql
-- Cách 1 (PostgreSQL 14+): extended statistics trên biểu thức, không tốn chi phí ghi
CREATE STATISTICS inv_available ON (stock_on_hand - stock_reserved) FROM inventories;
ANALYZE inventories;

-- Cách 2: expression index. ANALYZE cũng thu thập thống kê cho biểu thức của index,
-- và bạn được thêm một index dùng được. Nhưng phải trả thuế ghi cho mọi INSERT/UPDATE.
-- CREATE INDEX ON inventories ((stock_on_hand - stock_reserved));
```

Sau cách 1, ước tính trên máy kiểm chứng là **4277**, sát với 4223 thực tế. (Nhớ `DROP STATISTICS inv_available;` sau khi thí nghiệm xong, để DB thực hành trở về trạng thái gốc.)

### ④ Tham số không biết trước

Với một **prepared statement có tên** (`PREPARE`, hoặc driver/ORM đặt tên cho statement), PostgreSQL lập kế hoạch theo hai kiểu:

- **5 lần thực thi đầu**: luôn là **custom plan**, lập riêng cho **giá trị thật** của `$1`. Planner thấy `'cancelled'` nên ước lượng như với hằng số.
- **Từ lần thứ 6**: nó lập thêm một **generic plan** dùng chung cho mọi giá trị, với ước lượng "trung bình" (không biết `$1` là gì). Nếu cost của generic plan **không tệ hơn** trung bình cost các custom plan đã thấy, nó chuyển hẳn sang generic plan để khỏi lập kế hoạch nữa.

Cái bẫy: generic plan tốt cho giá trị "trung bình" có thể tệ cho giá trị lệch: plan hợp với `'cancelled'` (4%) là plan tệ cho `'delivered'` (68%). Dấu hiệu: một query nhanh khi chạy trong `psql` nhưng chậm khi chạy từ ứng dụng, và thường chậm **từ lần thứ 6** trở đi.

Lưu ý với Node.js: `node-postgres` mặc định gửi **unnamed statement** (khi bạn không truyền `name`), và unnamed statement được lập custom plan **mỗi lần**. Bẫy này chỉ xảy ra khi bạn (hoặc ORM) dùng statement có tên. Công cụ kiểm tra: `pg_prepared_statements` (cột `generic_plans`, `custom_plans`), `EXPLAIN (GENERIC_PLAN)` (PG16+) để xem generic plan mà không cần giá trị tham số, và `plan_cache_mode` để ép một trong hai kiểu. Thí nghiệm cụ thể ở [Index và EXPLAIN mục 5](../5-performance/01-indexing-and-explain.md#5-partial-expression-covering-index).

---

## 8. Hiệu ứng domino — một con số sai kéo đổ cả plan

Một Seq Scan dùng ước lượng sai thì vẫn chỉ là một Seq Scan. Tác hại thật sự đến khi con số sai đó **đi lên** một node JOIN, vì planner chọn thuật toán JOIN dựa trên số hàng của hai phía.

**⏸️ THỰC HÀNH 8.1** — tạo lại `ord_lab` theo mục 6, tắt autovacuum, import 200.000 đơn trả hàng rồi JOIN ngay, **trước** khi `ANALYZE`:

```sql
ALTER TABLE ord_lab SET (autovacuum_enabled = off);
INSERT INTO ord_lab (id, order_number, customer_id, shop_id, status, total_amount, placed_at)
SELECT 2000000 + g, 'RET-' || g, 1 + (g * 7) % 50000, 1 + g % 200, 'returned', 100000, now()
FROM generate_series(1, 200000) g;

EXPLAIN (ANALYZE)
SELECT c.city, count(*) FROM ord_lab o JOIN customers c ON c.id = o.customer_id
WHERE o.status = 'returned' GROUP BY c.city;

ANALYZE ord_lab;
-- chạy lại đúng câu EXPLAIN (ANALYZE) trên
```

→ **Phải thấy:** trước `ANALYZE`, trên máy kiểm chứng:

```
GroupAggregate  (rows=1) (actual ... rows=6.00)
  ->  Sort  (rows=1) (actual ... rows=200000.00)
        Sort Method: external merge  Disk: 2664kB                 ← tràn ra đĩa
        ->  Nested Loop  (rows=1) (actual ... rows=200000.00)
              ->  Index Scan using ord_lab_status on ord_lab o  (rows=1) (actual ... rows=200000.00 loops=1)
              ->  Index Scan using customers_pkey on customers c (rows=1) (actual ... loops=200000)
Execution Time: ~460 ms
```

Sau `ANALYZE`: `Hash Join`, chạy song song, mỗi worker gom nhóm trước bằng `Partial HashAggregate` (200.000 hàng còn 6 nhóm), rồi mới `Sort` đúng 6 hàng (`Sort Method: quicksort Memory: 25kB`), **~60–80 ms**.

· **Ý nghĩa:** chỉ **một** con số sai ở node dưới cùng (`rows=1`) mà ba quyết định phía trên đều sai theo:

1. **Nested Loop** thay vì Hash Join, vì "chỉ có 1 hàng bên ngoài thì tra index 1 lần là rẻ nhất". Thực tế là tra **200.000** lần.
2. **Không song song**, vì "có 1 hàng thì chia việc làm gì".
3. **Gom nhóm bằng `Sort` + `GroupAggregate`** thay vì `HashAggregate`, vì "sắp xếp 1 hàng thì gần như miễn phí". Thực tế phải sắp **200.000** hàng. `Sort` luôn được dùng tới `work_mem` (4 MB) bất kể ước tính bao nhiêu, nên ước tính sai không làm nó "được cấp ít RAM"; vấn đề là 200.000 hàng không vừa 4 MB nên tràn xuống đĩa. Sau `ANALYZE`, planner gom nhóm **trước** bằng bảng băm, và chỉ còn 6 hàng phải sắp.

Chậm 6 lần trên 200.000 hàng. Nếu dữ liệu gấp 100 lần và thời gian tăng tuyến tính, đó là chênh lệch giữa khoảng 8 giây và gần 1 phút cho **mỗi lần** chạy báo cáo. Thực tế thường tệ hơn, vì dữ liệu lớn không còn nằm gọn trong cache. Đó là khoảng cách giữa "hệ thống chạy tốt" và "sự cố lúc nửa đêm ngay sau đợt import".

> **Phương pháp đọc plan chậm, rút gọn thành một câu:** tìm node **thấp nhất** có `rows` ước tính lệch xa `rows` thực tế, sửa **phép ước lượng** ở đó, rồi để planner tự chọn lại mọi thứ phía trên. Đừng cố "sửa" node JOIN phía trên; nó chỉ là nạn nhân.

---

## 9. Hộp dụng cụ — và thứ KHÔNG nên dùng

| Tình huống | Công cụ | Ghi chú |
| --- | --- | --- |
| Statistics cũ | `ANALYZE <bảng>;` | Rẻ. Chạy sau mọi thay đổi dữ liệu lớn |
| Cột có phân phối lệch, MCV không đủ | `ALTER TABLE t ALTER COLUMN c SET STATISTICS 1000;` rồi `ANALYZE` | Mặc định 100. Tăng lên thì `ANALYZE` chậm hơn, planning chậm hơn một chút |
| Các cột tương quan | `CREATE STATISTICS ... (dependencies, mcv) ON a, b` | Chỉ giúp khi query lọc **cùng lúc** trên các cột đó |
| Điều kiện trên biểu thức | `CREATE STATISTICS ... ON (biểu thức)` (PG14+), hoặc expression index | Statistics không tốn chi phí ghi; index thì có |
| Ổ SSD | `random_page_cost = 1.1` | Đặt ở cấp server, **sau khi đo** trên tải thật |
| Muốn thí nghiệm plan khác | `SET enable_hashjoin = off;` … trong **phiên** thử nghiệm | **Chỉ để thí nghiệm** |
| Prepared statement có tên chọn generic plan tệ | `plan_cache_mode = force_custom_plan` cho phiên/role đó | Đổi thời gian planning lấy plan tốt hơn. Kiểm tra trước bằng `EXPLAIN (GENERIC_PLAN)` |

### Thứ KHÔNG nên dùng để "sửa" query ở production

**`SET enable_seqscan = off` (và các `enable_*` khác) ở cấp server hay trong code ứng dụng.** Nó không cấm Seq Scan. Từ PostgreSQL 18, planner **đếm số node bị tắt** trong mỗi plan và ưu tiên plan có ít node bị tắt nhất; khi không còn đường nào khác, nó vẫn dùng node bị tắt và in `Disabled: true` ([Thuật toán JOIN thực hành 4.2](./03-join-algorithms.md#4-hash-join)). (Bản cũ hơn làm việc tương tự bằng cách cộng một chi phí khổng lồ vào node bị tắt.) Kết quả là planner mù quáng tránh Seq Scan cả ở những chỗ Seq Scan là lựa chọn đúng (bảng nhỏ, lấy 68% bảng...), và bạn vừa giấu đi một vấn đề ước lượng thay vì sửa nó.

**Hint kiểu Oracle / MySQL.** PostgreSQL cố ý **không có** hint trong lõi (`/*+ INDEX(...) */`). Lập luận của cộng đồng: hint "đóng băng" một plan đúng vào hôm nay, trong khi dữ liệu thay đổi, và planner lẽ ra đã tự chọn lại. Extension `pg_hint_plan` tồn tại cho những ca cực đoan. Hãy coi nó là **phương án cuối cùng**, dùng sau khi đã thử mọi cách sửa ước lượng, và phải ghi lại lý do.

> **Nguyên tắc:** sửa **thông tin** cho planner (statistics, schema, index), đừng sửa **quyết định** của planner. Planner có thông tin đúng thì hầu như luôn quyết định đúng.

---

## 10. Trade-offs

**Cost-based optimizer** là lựa chọn của gần như mọi database quan hệ lớn. Nhưng nó có giá, và hiểu giá đó giúp bạn đặt đúng kỳ vọng:

| Lợi | Giá |
| --- | --- |
| Bạn viết *muốn gì*, plan tự thích nghi khi dữ liệu lớn lên hay đổi phân phối | Plan có thể **đổi đột ngột** khi statistics đổi. Một query chạy tốt 2 năm có thể chậm đi vào ngày mai mà không ai sửa code |
| Cùng một câu SQL chạy tốt trên 1.000 hàng lẫn 100 triệu hàng | Phụ thuộc vào statistics, mà statistics chỉ là **mẫu** và **tóm tắt**, nên luôn có sai số |
| Không cần hint, không cần biết engine bên trong mới viết được SQL chạy được | Muốn biết query **thật sự** chạy thế nào thì phải đọc `EXPLAIN`, không đọc code mà biết được |
| Planning nhanh (thường < 1 ms) nhờ các giả định đơn giản như độc lập, chia đều | Chính các giả định đơn giản đó là nguồn sai số lớn nhất (mục 7) |

Và đánh đổi của các **công cụ sửa**:

| Công cụ | Được | Mất |
| --- | --- | --- |
| Tăng `STATISTICS` target | MCV/histogram chi tiết hơn | `ANALYZE` chậm hơn, planning chậm hơn một chút, `pg_statistic` lớn hơn |
| `CREATE STATISTICS` | Ước lượng đúng cho cột tương quan | Thêm một đối tượng phải nhớ bảo trì; chỉ giúp đúng các tổ hợp cột đã khai |
| Expression index | Thống kê **và** một index dùng được | Thuế ghi cho mọi `INSERT`/`UPDATE`; có thể tắt HOT update ([MVCC mục 7](./01-mvcc.md#7-hot-update-và-fillfactor)) |
| Hạ `random_page_cost` | Planner ưa index hơn, hợp với SSD | Nếu dữ liệu không nằm trong cache, index scan ngẫu nhiên có thể thật sự chậm hơn |

---

## 11. Bài tập

Mọi bài dùng bảng bản sao (`ord_lab`, `inv_*`), không động vào bảng gốc. Số `rows` **ước tính** trên máy bạn sẽ lệch vài phần trăm so với con số ở đây, vì `ANALYZE` lấy mẫu ngẫu nhiên. Số **thực tế** và **tỷ lệ lệch** thì phải khớp.

### Bài 1 — Dự đoán trước, đo sau ⭐

Với mỗi câu dưới đây, **viết ra trước** (1) node quét mà bạn nghĩ planner sẽ chọn, (2) số `rows` ước tính, tính tay từ `pg_stats`. Rồi mới chạy `EXPLAIN ANALYZE` trên `ord_lab` sạch.

```sql
SELECT * FROM ord_lab WHERE status = 'pending';
SELECT * FROM ord_lab WHERE status IN ('pending', 'cancelled');
SELECT * FROM ord_lab WHERE shop_id = 42;
SELECT * FROM ord_lab WHERE shop_id < 20;
SELECT * FROM ord_lab WHERE id > 290000;
SELECT * FROM ord_lab WHERE total_amount > 30000000;
```

<details><summary>Đáp án</summary>

**Tự chấm:** số thực tế là **26.182 · 38.182 · 1.500 · 28.500 · 10.000 · 4.046**. Phần ước tính: lệch dưới 10% so với con số của `EXPLAIN` trên **máy bạn** là đạt. Ghi lại **tỷ lệ đoán đúng loại node**. Đây là điểm đầu tiên trên thước đo năng lực "dự đoán" ở [ROADMAP](../ROADMAP.md#1-expert-nghĩa-là-gì--định-nghĩa-thành-thật).

Với phép bằng, lấy tần suất của giá trị nếu có trong MCV. Nếu không, chia xác suất còn lại sau NULL và MCV cho số giá trị phân biệt còn lại. Với `IN` trên các giá trị khác nhau, cộng tần suất. Với điều kiện phạm vi, tìm bucket trong histogram rồi nội suy và cộng phần MCV phù hợp. Nhân selectivity với số hàng ước lượng của bảng. Lọc PK gần cuối thường có lợi cho index. Với các cột khác, kiểm tra index hiện có, số heap page dự kiến phải đọc và correlation trước khi dự đoán Seq, Bitmap hay Index Scan.

</details>

### Bài 2 — Tìm ngưỡng chuyển ⭐⭐

Với `WHERE total_amount < X` trên `ord_lab`, tìm giá trị X mà tại đó planner **đổi** từ `Bitmap Heap Scan` sang `Seq Scan`. (Gợi ý: tìm nhị phân trên X, chỉ cần `EXPLAIN`, không cần `ANALYZE`.)

1. Ngưỡng đó ứng với khoảng bao nhiêu **phần trăm** số hàng?
2. Đặt `SET random_page_cost = 1.1;` rồi tìm lại. Ngưỡng dịch về phía nào? Vì sao?
3. Ở ngay hai bên ngưỡng (với `random_page_cost` mặc định), dùng `enable_*` để ép cả hai loại quét và **đo thời gian thật**. Planner có chọn đúng không?

<details><summary>Đáp án</summary>

**Tự chấm:** ở ② ngưỡng phải dịch về phía **nhiều hàng hơn** (index được ưa hơn). Ở ③ không có đáp số cố định; điều cần viết ra là **chênh lệch thời gian gần ngưỡng nhỏ hay lớn**, và điều đó nói gì về rủi ro khi planner đoán lệch một chút.

Với mỗi ngưỡng X đo `100.0 * count(*) FILTER (WHERE total_amount < X) / count(*)`. Chi phí truy cập page ngẫu nhiên thấp hơn làm index có lợi ở vùng chọn lọc rộng hơn. Khi ép một cách quét để đối chứng, giữ cùng X và lặp các lần đo ở điều kiện cache tương đương. So chênh thời gian ở cả hai phía, rồi reset các thiết lập đã đổi.

</details>

### Bài 3 — Tự tạo ước lượng sai rồi tự sửa, đủ bốn loại ⭐⭐

Với mỗi nguyên nhân ở [mục 7](#7-bốn-nguyên-nhân-ước-lượng-sai), tạo **một** query mới (không dùng lại ví dụ trong bài) có ước tính lệch **≥ 10 lần**, rồi sửa nó bằng công cụ phù hợp ở [mục 9](#9-hộp-dụng-cụ--và-thứ-không-nên-dùng).

Gợi ý chỗ tìm: `skus` và `products` có tương quan (`variant_label` phụ thuộc vào vị trí SKU trong sản phẩm); `reviews` có `rating` phụ thuộc hoàn toàn vào `product_id` ([Dự án 1 câu 21](../1-sql-foundations/10-project-50-queries.md#6-nhóm-c--gom-nhóm-câu-1522)); `lower(email)` là một biểu thức.

Nộp: bảng 4 dòng gồm query, `rows` ước tính trước/sau khi sửa, `rows` thực tế, công cụ đã dùng.

<details><summary>Đáp án</summary>

**Tự chấm:** mỗi dòng phải có tỷ lệ lệch **sau khi sửa** nhỏ hơn 2 lần. Với loại ④ (tham số), nếu không tái hiện được bằng `PREPARE`, hãy giải thích bằng lời vì sao dữ liệu của `ord_lab` khó tạo ra ca này (gợi ý: generic plan chỉ thắng custom plan khi nào?).

| Hiện tượng | Ví dụ thí nghiệm và hướng sửa |
| --- | --- |
| Thống kê cũ | Nạp thêm nhiều hàng một trạng thái vào bảng lab, đo trước/sau `ANALYZE`. |
| Hai cột phụ thuộc | Chọn cặp `product_id` và `rating` khớp trong `reviews`. So ước lượng tích hai tỷ lệ độc lập với thống kê `dependencies` sau `ANALYZE`. |
| Biểu thức chưa có thống kê | Lọc `lower(email)` trên bản sao `customers`. Tạo thống kê biểu thức hoặc index biểu thức, rồi `ANALYZE` và đo lại. |
| Tham số | Dựng bản lab lệch mạnh theo shop. So `EXPLAIN EXECUTE` cho shop hiếm và shop phổ biến dưới custom và generic plan. |

Một câu lọc ra 0 hàng cần báo sai lệch bằng số hàng tuyệt đối. Với số khác 0, bảng kết quả ghi `max(estimated, actual) / min(estimated, actual)`. Từng mức lệch phụ thuộc fixture và mẫu thống kê.

</details>

### Bài 4 — Điều tra một plan chậm lạ ⭐⭐⭐

Tạo lại tình huống ở [thực hành 8.1](#8-hiệu-ứng-domino--một-con-số-sai-kéo-đổ-cả-plan), nhưng nhờ ai đó (hoặc tự bạn, sau một ngày) **đổi tên bảng/cột** để bạn không nhận ra ngay. Rồi đóng vai người trực sự cố:

1. Chỉ từ output `EXPLAIN (ANALYZE, BUFFERS)`, **khoanh đúng một node** là nguyên nhân gốc.
2. Viết 3 câu giải thích vì sao các node phía trên bị ảnh hưởng.
3. Đề xuất cách sửa **ngay lập tức** và cách **phòng ngừa lâu dài** (ở tầng quy trình, không chỉ ở tầng SQL).

<details><summary>Đáp án</summary>

**Tự chấm:** node gốc phải là node **quét** `ord_lab` (không phải `Nested Loop`, không phải `Sort`). Cách phòng ngừa lâu dài phải nhắc tới việc `ANALYZE` trong script import/migration.

Bắt đầu từ lá quét bảng và tìm nơi ước lượng lệch đầu tiên. Nếu planner đánh giá thấp mạnh số hàng `ord_lab`, nó đánh giá thấp số lần chạy nhánh trong của Nested Loop. Lỗi đó làm sai cả chi phí JOIN và lượng dữ liệu đưa lên Sort. Khắc phục ngay bằng `ANALYZE ord_lab` trên bản lab và đo lại. Đưa bước cập nhật thống kê và kiểm chứng plan vào checklist sau bulk load hoặc migration.

</details>

### Bài 5 — Viết lại "luật" thành "lý do"

Dưới đây là năm "mẹo" hay được truyền tai. Với mỗi mẹo, dùng kiến thức module này viết **một đoạn**: mẹo đó đúng trong điều kiện nào, sai trong điều kiện nào, và **cơ chế** nào quyết định.

1. "Cột trong `WHERE` thì nên có index."
2. "Index trên cột boolean là vô dụng."
3. "`SELECT *` làm query chậm."
4. "Sau khi import dữ liệu thì nên `VACUUM`."
5. "Query chậm thì thêm index là xong."

Không có đáp số cố định. Tiêu chí: mỗi đoạn phải dẫn ra ít nhất một con số hoặc một cơ chế cụ thể từ module này (selectivity, correlation, `rows` ước tính, HOT...), không chỉ "tùy trường hợp".

<details><summary>Đáp án</summary>

1. Index có lợi khi truy vấn lấy phần nhỏ số hàng hoặc tận dụng thứ tự index. Truy vấn phải đọc gần hết bảng có thể rẻ hơn với Seq Scan.
2. Boolean lệch mạnh, ví dụ chỉ 0,1% hàng lỗi, có thể hưởng lợi từ partial index trên phần hiếm.
3. `SELECT *` có thể cản Index Only Scan, tăng byte truyền và width khi sort. Nếu cần đúng mọi cột, so chi phí cho cùng kết quả.
4. Import thuần thêm hàng cần thống kê mới để planner ước lượng. Chạy `ANALYZE`. VACUUM còn phục vụ dọn phiên bản cũ và visibility map tùy workload.
5. Nếu nguyên nhân gốc là thống kê cũ, tương quan giữa cột hoặc fan-out ngoài ý muốn, sửa nguyên nhân trước. So `rows` dự đoán và thực tế ở node lệch đầu tiên.

</details>

### Tiêu chí tự đánh giá

- [ ] Đọc được mọi con số trên một dòng `EXPLAIN (ANALYZE, BUFFERS)`, kể cả `loops` và cách nhân với nó
- [ ] Tính tay được cost của một Seq Scan từ `pg_class` và các tham số cost
- [ ] Từ `pg_stats`, tính tay được `rows` ước tính cho `=` (có và không có MCV) và cho `<` (histogram)
- [ ] Giải thích được vì sao planner **không** dùng index cho `status = 'delivered'`, và tin rằng nó đúng
- [ ] Giải thích được vì sao hai câu cùng trả khoảng 3.000 hàng lại đọc 48 page và 2.010 page
- [ ] Nhận ra ngay dấu hiệu của cả bốn nguyên nhân ước lượng sai, và biết công cụ sửa cho từng loại
- [ ] Trong một plan dài, tìm được node **thấp nhất** có ước lượng lệch, và giải thích hiệu ứng domino lên các node phía trên
- [ ] Nói được vì sao `enable_seqscan = off` và hint không phải cách sửa ở production

---

**Tiếp theo:** [03 — Thuật toán JOIN](./03-join-algorithms.md): bạn vừa thấy Nested Loop bị chọn nhầm. Giờ là lúc hiểu cả ba thuật toán JOIN hoạt động ra sao, và khi nào mỗi cái thật sự thắng.

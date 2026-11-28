# 01 — MVCC: mỗi UPDATE là một hàng mới

> Hầu hết người dùng PostgreSQL nghĩ `UPDATE` sửa một hàng **tại chỗ**. Không phải vậy. `UPDATE` **viết một hàng mới** và đánh dấu hàng cũ là đã hết hạn.
>
> Một sự thật nhỏ đó giải thích một chuỗi hiện tượng tưởng như không liên quan: vì sao người đọc không bao giờ chờ người ghi, vì sao bảng phình to dù số hàng không đổi, vì sao `VACUUM` tồn tại, vì sao `count(*)` chậm, và vì sao một transaction quên đóng có thể làm chậm cả hệ thống.

**Điều kiện:** xong [L1 · Data Modeling](../2-data-modeling/) · [DB thực hành](../labs/01-setup.md) · mở được **hai** cửa sổ `psql` cùng lúc

**Thời lượng:** ~1,5 tuần

---

## Mục lục

1. [Overview — bài toán người đọc và người ghi](#1-overview--bài-toán-người-đọc-và-người-ghi)
2. [Mental model — lịch sử phiên bản, không phải bảng tính](#2-mental-model--lịch-sử-phiên-bản-không-phải-bảng-tính)
3. [Nhìn thấy phiên bản: xmin, xmax, ctid](#3-nhìn-thấy-phiên-bản-xmin-xmax-ctid)
4. [Snapshot — mỗi transaction thấy một thế giới](#4-snapshot--mỗi-transaction-thấy-một-thế-giới)
5. [Hàng chết và cái giá của MVCC](#5-hàng-chết-và-cái-giá-của-mvcc)
6. [VACUUM — người dọn dẹp](#6-vacuum--người-dọn-dẹp)
7. [HOT update và fillfactor](#7-hot-update-và-fillfactor)
8. [Transaction dài — kẻ thù thầm lặng](#8-transaction-dài--kẻ-thù-thầm-lặng)
9. [Freeze và transaction ID wraparound](#9-freeze-và-transaction-id-wraparound)
10. [Khi MVCC làm bạn khổ](#10-khi-mvcc-làm-bạn-khổ)
11. [Trade-offs](#11-trade-offs)
12. [Bài tập](#12-bài-tập)

---

## 1. Overview — bài toán người đọc và người ghi

Một database có hàng trăm người dùng cùng lúc. Một người đang chạy báo cáo doanh thu mất 30 giây, đọc 300.000 đơn. Trong 30 giây đó, 50 đơn mới được tạo và 200 đơn đổi trạng thái.

Báo cáo phải trả về con số của **thời điểm nào**?

- Nếu nó đọc lẫn lộn, nửa đầu theo dữ liệu cũ và nửa sau theo dữ liệu mới, con số sẽ **không ứng với bất kỳ thời điểm nào có thật**. Tổng tiền có thể lệch với tổng số đơn.
- Muốn nhất quán, cách đơn giản nhất là **khóa**: báo cáo khóa bảng, người ghi phải chờ 30 giây. Nhưng như vậy thì cả sàn không ai đặt được hàng suốt 30 giây.

Các database đời đầu chọn khóa: **người đọc chặn người ghi, người ghi chặn người đọc**. Hệ quả là hệ thống càng đông người càng tắc.

**MVCC (Multi-Version Concurrency Control)** là lời giải tốt hơn: đừng ghi đè. Mỗi lần sửa, hãy tạo **phiên bản mới** và giữ phiên bản cũ lại một thời gian. Người đọc cứ đọc phiên bản ứng với thời điểm họ bắt đầu; người ghi cứ tạo phiên bản mới. **Không ai phải chờ ai.**

> **Luật vàng của MVCC trong PostgreSQL:** người đọc không bao giờ chặn người ghi, và người ghi không bao giờ chặn người đọc. Chỉ **hai người ghi cùng sửa một hàng** mới phải chờ nhau.

Cái giá là phiên bản cũ phải được **dọn** về sau. Phần lớn module này nói về cái giá đó.

---

## 2. Mental model — lịch sử phiên bản, không phải bảng tính

Đừng hình dung một bảng PostgreSQL như một bảng tính Excel, nơi mỗi ô có đúng một giá trị và sửa là ghi đè.

Hãy hình dung nó như **lịch sử phiên bản của Google Docs**:

- Mỗi lần sửa tạo ra một bản mới. Bản cũ vẫn còn.
- Mỗi bản có **dấu thời gian sinh** (bản này xuất hiện từ lúc nào) và **dấu thời gian mất** (bản này bị thay thế từ lúc nào).
- Khi bạn mở tài liệu "tại thời điểm T", hệ thống chọn đúng bản **đã sinh trước T và chưa mất trước T**.
- Thỉnh thoảng có người dọn lịch sử, xóa những bản mà **không ai còn có thể cần** nữa.

Trong PostgreSQL:

| Google Docs | PostgreSQL |
| --- | --- |
| Một bản của tài liệu | Một **tuple**: một phiên bản vật lý của một hàng |
| Dấu thời gian sinh | `xmin`: ID của transaction đã tạo ra phiên bản này |
| Dấu thời gian mất | `xmax`: ID của transaction đã xóa/thay thế phiên bản này (0 = chưa ai) |
| "Mở tại thời điểm T" | **Snapshot**: bức ảnh chụp "transaction nào đã xong" tại một thời điểm |
| Người dọn lịch sử | `VACUUM` |

"Thời gian" ở đây không phải giờ đồng hồ mà là **transaction ID (XID)**: một số nguyên tăng dần, mỗi transaction có ghi dữ liệu nhận một số.

> Giữ hình ảnh này trong đầu, rồi đọc lại đoạn mở đầu. Bảng phình to? Vì lịch sử tích tụ. `VACUUM`? Là người dọn lịch sử. Transaction dài làm chậm hệ thống? Vì nó "đang xem" một thời điểm cũ, nên không bản nào sau thời điểm đó được phép dọn.

---

## 3. Nhìn thấy phiên bản: xmin, xmax, ctid

Mọi bảng PostgreSQL đều có vài **cột hệ thống ẩn**. `SELECT *` không trả về chúng, nhưng bạn gọi tên thì được.

| Cột | Nghĩa |
| --- | --- |
| `xmin` | XID của transaction đã **tạo** phiên bản này |
| `xmax` | XID của transaction đã **xóa hoặc thay thế** phiên bản này. `0` = chưa ai đụng tới |
| `ctid` | Vị trí vật lý: `(số page, số thứ tự trong page)` |

### Chuẩn bị bảng thí nghiệm

Đừng thí nghiệm trên bảng gốc: bạn sẽ làm lệch các đáp số của track 1. Tạo một bản sao:

```sql
DROP TABLE IF EXISTS inv_lab;
CREATE TABLE inv_lab (LIKE inventories);
INSERT INTO inv_lab SELECT * FROM inventories;
ALTER TABLE inv_lab ADD PRIMARY KEY (sku_id);
VACUUM ANALYZE inv_lab;
```

Muốn làm lại từ đầu thì chạy lại khối này. Rẻ và nhanh.

**⏸️ THỰC HÀNH 3.1** — nhìn phiên bản đầu tiên:

```sql
SELECT xmin, xmax, ctid, sku_id, stock_on_hand
FROM inv_lab WHERE sku_id IN (1, 2, 3) ORDER BY sku_id;
```

→ **Phải thấy:** cả ba hàng có **cùng một `xmin`** (XID của lệnh `INSERT` vừa rồi; số cụ thể trên máy bạn sẽ khác), `xmax = 0`, và `ctid` là `(0,1)`, `(0,2)`, `(0,3)`. · **Ý nghĩa:** ba hàng sinh ra trong cùng một transaction, chưa ai đụng vào, và nằm ở ba vị trí đầu tiên của page số 0.

### UPDATE tạo phiên bản mới ở chỗ khác

**⏸️ THỰC HÀNH 3.2**

```sql
BEGIN;
SELECT pg_current_xact_id();                 -- XID của transaction này
UPDATE inv_lab SET stock_on_hand = stock_on_hand - 1 WHERE sku_id = 1;
SELECT xmin, xmax, ctid, stock_on_hand FROM inv_lab WHERE sku_id = 1;
COMMIT;
```

→ **Phải thấy:** `xmin` giờ **bằng đúng** số `pg_current_xact_id()` vừa in ra, và `ctid` **không còn là `(0,1)`** mà là một vị trí ở cuối bảng. Trên máy kiểm chứng, đó là `(270,51)`, tức page cuối cùng của bảng. · **Ý nghĩa:** `UPDATE` không sửa hàng ở `(0,1)`. Nó **viết một hàng mới** ở chỗ còn trống (bảng vừa được nạp đầy, nên chỗ trống duy nhất là cuối bảng), rồi ghi `xmax` vào hàng cũ ở `(0,1)`. Hàng cũ vẫn nằm đó.

Cách hiểu đúng về `UPDATE` trong PostgreSQL:

```
UPDATE  =  INSERT phiên bản mới (xmin = tôi)
        +  đánh dấu phiên bản cũ đã hết hạn (xmax = tôi)
```

### xmax khác 0 chưa chắc đã chết

**⏸️ THỰC HÀNH 3.3**

```sql
BEGIN;
DELETE FROM inv_lab WHERE sku_id = 2;
ROLLBACK;

SELECT xmin, xmax, ctid, sku_id FROM inv_lab WHERE sku_id = 2;
```

→ **Phải thấy:** hàng vẫn còn, ở đúng `ctid (0,2)`, nhưng **`xmax` khác 0**: nó mang XID của transaction `DELETE` vừa bị hủy. · **Ý nghĩa:** `DELETE` không xóa gì cả, nó chỉ ghi `xmax`. `ROLLBACK` cũng không "xóa dấu" đó đi. Nó chỉ ghi vào **commit log** (`pg_xact`) rằng transaction đó đã hủy. Khi đọc hàng, PostgreSQL tra commit log: *"transaction ghi `xmax` này đã commit chưa?"* Chưa, nên hàng vẫn sống.

Đây là lý do `ROLLBACK` trong PostgreSQL **gần như tức thời**, dù transaction đã sửa một triệu hàng: không có gì phải hoàn tác. Dữ liệu cũ vẫn ở nguyên chỗ.

---

## 4. Snapshot — mỗi transaction thấy một thế giới

Một phiên bản có `xmin` và `xmax`. Nhưng *ai được thấy phiên bản nào?* Câu trả lời là **snapshot**.

Snapshot là một bức ảnh chụp trạng thái các transaction tại một thời điểm, gồm ba phần:

```
pg_current_snapshot()  →  950:953:950,951
                          │   │   └─ danh sách XID đang chạy (chưa xong) lúc chụp
                          │   └───── XID nhỏ nhất CHƯA được cấp lúc chụp
                          └───────── XID nhỏ nhất còn đang chạy lúc chụp
```

Luật nhìn thấy, rút gọn:

> Một phiên bản **nhìn thấy được** với snapshot S khi:
> 1. transaction tạo ra nó (`xmin`) **đã commit** trước khi S được chụp, **và**
> 2. hoặc `xmax = 0`, hoặc transaction ghi `xmax` **chưa commit** tại thời điểm S được chụp.

Nói cách khác: *đã sinh trước khi tôi nhìn, và chưa mất trước khi tôi nhìn*.

> Đây là bản **rút gọn**, đủ cho mọi thí nghiệm trong module. Luật đầy đủ còn hai ngoại lệ: (1) hàng do **chính transaction của bạn** tạo hoặc xóa thì bạn thấy/không thấy ngay, không cần chờ commit; (2) `xmax` không chỉ ghi khi xóa/thay thế, mà còn ghi khi **khóa hàng** (`SELECT ... FOR UPDATE`, [bài 3](#bài-3--chứng-minh-luật-vàng-đọc-không-chặn-ghi)). Hàng chỉ bị khóa thì vẫn sống, dù `xmax` khác 0 và transaction khóa đã commit.

### Khi nào snapshot được chụp: khác biệt giữa hai isolation level

| Isolation level | Snapshot được chụp khi | Hệ quả |
| --- | --- | --- |
| `READ COMMITTED` (mặc định) | Đầu **mỗi câu lệnh** | Hai lần `SELECT` trong cùng transaction có thể thấy dữ liệu khác nhau |
| `REPEATABLE READ` | Đầu **câu lệnh đầu tiên** của transaction, dùng đến hết transaction | Toàn bộ transaction thấy **một** thế giới đóng băng |

**⏸️ THỰC HÀNH 4.1** — mở **hai** cửa sổ `psql`, gọi là A và B. Chạy **đúng thứ tự** từ trên xuống:

```sql
-- A
UPDATE inv_lab SET stock_on_hand = 100 WHERE sku_id = 5;
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT stock_on_hand FROM inv_lab WHERE sku_id = 5;        -- 100
SELECT pg_current_snapshot();

-- B
UPDATE inv_lab SET stock_on_hand = 90 WHERE sku_id = 5;    -- tự commit
SELECT xmin, xmax, ctid, stock_on_hand FROM inv_lab WHERE sku_id = 5;

-- A (vẫn trong transaction cũ)
SELECT xmin, xmax, ctid, stock_on_hand FROM inv_lab WHERE sku_id = 5;
COMMIT;
```

→ **Phải thấy:** cùng một câu `SELECT`, cùng một `sku_id`, nhưng **hai phiên thấy hai hàng vật lý khác nhau**. Trên máy kiểm chứng:

```
B:  xmin=950  xmax=0    ctid=(270,189)  stock_on_hand=90     ← phiên bản mới
A:  xmin=949  xmax=950  ctid=(270,188)  stock_on_hand=100    ← phiên bản cũ
```

· **Ý nghĩa:** đây là MVCC hiện nguyên hình. A **vẫn thấy** phiên bản cũ, dù `xmax = 950` đã được ghi và 950 đã commit, vì snapshot của A được chụp **trước khi** 950 commit. Hai phiên bản cùng tồn tại trên đĩa, mỗi phiên bản phục vụ một người đọc. Và **không ai phải chờ ai**: B `UPDATE` ngay lập tức, dù A đang đọc chính hàng đó.

Làm lại thí nghiệm với `BEGIN;` (tức `READ COMMITTED`) thay cho `REPEATABLE READ`. Lần này, `SELECT` thứ hai của A sẽ thấy **90**, vì mỗi câu lệnh chụp snapshot mới.

> **Hiểu MVCC là hiểu isolation level.** Toàn bộ bảng "dị thường nào xảy ra ở isolation level nào" trong [Track 4](../4-transactions/01-transactions-and-concurrency.md#3-isolation-level-và-các-dị-thường) là hệ quả trực tiếp của câu hỏi *"snapshot được chụp khi nào?"*. Bạn sẽ không còn phải học thuộc bảng đó.

---

## 5. Hàng chết và cái giá của MVCC

Một phiên bản mà **không snapshot nào còn có thể nhìn thấy** được gọi là **hàng chết** (dead tuple). Nó vẫn chiếm chỗ trên đĩa và trong RAM, nhưng không phục vụ ai nữa.

**⏸️ THỰC HÀNH 5.1** — đo cái giá bằng byte:

```sql
SELECT pg_size_pretty(pg_relation_size('inv_lab')) AS truoc,
       pg_relation_size('inv_lab') / 8192          AS so_page;

UPDATE inv_lab SET stock_reserved = stock_reserved;   -- "sửa" mọi hàng mà không đổi gì

SELECT pg_size_pretty(pg_relation_size('inv_lab')) AS sau;
SELECT n_dead_tup, n_tup_upd, n_tup_hot_upd
FROM pg_stat_user_tables WHERE relname = 'inv_lab';
```

→ **Phải thấy:** trên bảng vừa tạo lại theo [mục 3](#chuẩn-bị-bảng-thí-nghiệm), bảng **tăng gấp đôi**, từ **2168 kB (271 page) lên 4328 kB**. Số hàng không đổi, vẫn 50.000. `n_dead_tup` khoảng 50.000. (Thống kê ở `pg_stat_user_tables` được cập nhật trễ vài trăm mili-giây; nếu thấy 0, chạy lại câu đó.) · **Ý nghĩa:** `stock_reserved = stock_reserved` không thay đổi dữ liệu nào, nhưng PostgreSQL vẫn viết **50.000 phiên bản mới**. MVCC không so giá trị cũ với giá trị mới. Mỗi hàng được `UPDATE` là một hàng mới, không ngoại lệ.

Ba hệ quả mà người dùng nào cũng cảm nhận được, dù không biết nguyên nhân:

**① Bloat (phình bảng).** Bảng `UPDATE` nhiều mà không được dọn kịp sẽ lớn dần, dù số hàng không đổi. Query quét bảng phải đọc qua cả hàng chết, nên **chậm dần theo thời gian**.

**② `UPDATE` đắt hơn bạn nghĩ.** Ngoài hàng mới, **mỗi index** trên bảng thường phải thêm một mục trỏ tới vị trí mới. Bảng có 8 index thì một `UPDATE` có thể là 9 lần ghi. (Ngoại lệ quan trọng ở [mục 7](#7-hot-update-và-fillfactor).)

**③ `count(*)` phải đếm thật.** PostgreSQL không thể lưu một con số "bảng có N hàng", vì N **phụ thuộc vào người hỏi**: mỗi snapshot thấy một tập hàng khác nhau. Nên `count(*)` phải duyệt qua các phiên bản và hỏi từng cái *"tôi có thấy anh không?"*. Đó là lý do nó chậm trên bảng lớn.

---

## 6. VACUUM — người dọn dẹp

`VACUUM` tìm các hàng chết và **đánh dấu chỗ của chúng là tái sử dụng được**. Nó làm việc này mà không khóa bảng: đọc/ghi vẫn chạy bình thường trong lúc `VACUUM` chạy.

Điểm quan trọng nhất và hay bị hiểu nhầm nhất: **`VACUUM` thường không trả dung lượng lại cho hệ điều hành.**

**⏸️ THỰC HÀNH 6.1**

```sql
VACUUM (VERBOSE) inv_lab;
SELECT pg_size_pretty(pg_relation_size('inv_lab')) AS sau_vacuum;

UPDATE inv_lab SET stock_reserved = stock_reserved;    -- lại "sửa" toàn bảng
SELECT pg_size_pretty(pg_relation_size('inv_lab')) AS sau_update_lan_2;

VACUUM FULL inv_lab;
SELECT pg_size_pretty(pg_relation_size('inv_lab')) AS sau_vacuum_full;
```

→ **Phải thấy:** dòng `tuples: 50000 removed, 50000 remain, 0 are dead but not yet removable` trong output của `VACUUM VERBOSE`. Sau `VACUUM` bảng **vẫn 4328 kB**. Sau lần `UPDATE` thứ hai bảng **vẫn 4328 kB, không phình thêm**. Sau `VACUUM FULL` bảng về lại **2168 kB**. · **Ý nghĩa:**

- `VACUUM` biến chỗ của hàng chết thành **chỗ trống bên trong file**. Lần `UPDATE` sau dùng lại chỗ đó, nên bảng ngừng phình. Đây là trạng thái cân bằng lành mạnh.
- `VACUUM FULL` **viết lại toàn bộ bảng** sang file mới, gọn. Nhưng nó giữ **khóa `ACCESS EXCLUSIVE`** suốt thời gian chạy: không ai đọc hay ghi được. Trên bảng 50 GB ở production, đó là sự cố. Công cụ thay thế không khóa là extension `pg_repack`.

### Autovacuum

Bạn gần như không bao giờ phải chạy `VACUUM` bằng tay. **Autovacuum** là tiến trình nền tự chạy `VACUUM` (và `ANALYZE`) khi số hàng chết vượt ngưỡng. Theo mặc định, ngưỡng là **50 hàng + 20% số hàng của bảng**.

Con số 20% là lý do bảng lớn hay gặp vấn đề: bảng 100 triệu hàng phải tích 20 triệu hàng chết mới được dọn. Cách chỉnh ngưỡng theo từng bảng nằm ở [Vận hành và tuning](../6-operations/02-ops-and-tuning.md).

### Visibility map và hint bits: hai việc phụ của VACUUM

Ngoài dọn hàng chết, `VACUUM` còn bật một bit cho mỗi page trong **visibility map** (VM), một file nhỏ đi kèm bảng: bit **all-visible** nghĩa là *"mọi hàng trên page này đều sống và mọi transaction đều thấy chúng"*. Chỉ `VACUUM` (thủ công hay autovacuum) bật bit này. Bất kỳ `INSERT`/`UPDATE`/`DELETE` nào chạm vào page đều **tắt** nó.

Ai cần bit đó? **Index Only Scan.** Index không lưu `xmin`/`xmax`, nên tự nó không biết mục nào còn nhìn thấy được với snapshot của bạn. Gặp page có bit all-visible thì khỏi hỏi; gặp page không có thì phải **mở page trong bảng** ra kiểm tra. Mỗi lần mở như vậy là một `Heap Fetches` trong `EXPLAIN`.

**⏸️ THỰC HÀNH 6.2** — tạo lại `inv_lab` theo [mục 3](#chuẩn-bị-bảng-thí-nghiệm) (khối đó có `VACUUM ANALYZE`), rồi:

```sql
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT count(*) FROM inv_lab WHERE sku_id <= 5000;

UPDATE inv_lab SET stock_reserved = stock_reserved WHERE sku_id % 100 = 0;   -- 1% số hàng
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT count(*) FROM inv_lab WHERE sku_id <= 5000;

VACUUM inv_lab;
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT count(*) FROM inv_lab WHERE sku_id <= 5000;
```

→ **Phải thấy:** cả ba lần đều là `Index Only Scan using inv_lab_pkey`, nhưng:

| Lúc | `Heap Fetches` | Buffers |
| --- | ---: | ---: |
| Vừa `VACUUM ANALYZE` | **0** | ~16 |
| Sau khi `UPDATE` 1% số hàng | **~5.050** | ~1.430 |
| Sau `VACUUM` | **0** | ~16 |

· **Ý nghĩa:** chỉ 50 hàng trong khoảng `sku_id <= 5000` bị sửa, nhưng chúng rải đều trên **mọi** page của khoảng đó, nên mọi page mất bit all-visible và gần như mọi mục index phải mở bảng ra kiểm tra (5.050 = 5.000 hàng sống + 50 phiên bản chết mà index vẫn còn trỏ tới). "Index Only" lúc này chỉ còn là cái tên. Đó là lý do bảng ghi nhiều cần autovacuum chạy đủ thường thì Index Only Scan mới đáng giá ([Index và EXPLAIN mục 5](../5-performance/01-indexing-and-explain.md#5-partial-expression-covering-index)).

**Hint bits.** Mỗi lần đọc một hàng, PostgreSQL phải hỏi commit log (`pg_xact`) xem `xmin`/`xmax` đã commit chưa ([mục 3](#xmax-khác-0-chưa-chắc-đã-chết)). Để không phải hỏi lại, người đọc **đầu tiên** sau khi transaction kết thúc ghi kết quả vào vài bit ngay trên hàng: đó là hint bits. Hệ quả hay gây bối rối: một câu `SELECT` thuần túy chạy ngay sau đợt ghi lớn có thể **làm page bẩn**, khiến chúng phải được ghi lại ra đĩa sau đó (trong `Buffers` của `EXPLAIN` có thể xuất hiện `dirtied=`). Đọc mà vẫn sinh ra ghi: đó là hint bits, không phải bug.

---

## 7. HOT update và fillfactor

Nhớ hệ quả ② ở mục 5: mỗi `UPDATE` phải thêm mục mới vào **mọi index**. PostgreSQL có một tối ưu tránh được việc đó: **HOT (Heap-Only Tuple) update**.

Một `UPDATE` là HOT khi thỏa **cả hai** điều kiện:

1. **Không cột nào có index bị thay đổi giá trị.** (Từ PostgreSQL 16, index loại *summarizing* như BRIN không tính: sửa cột có BRIN vẫn được HOT.)
2. **Page chứa phiên bản cũ còn đủ chỗ** cho phiên bản mới.

Khi đó, phiên bản mới nằm **cùng page** với phiên bản cũ, và phiên bản cũ giữ một "mũi tên" trỏ sang phiên bản mới. Index vẫn trỏ vào vị trí cũ và đi theo mũi tên, nên **không cần thêm mục index nào**.

**Page pruning.** Khi một page gần đầy được đọc, PostgreSQL tranh thủ dọn **mọi** hàng chết trên page đó, không cần chờ `VACUUM`, HOT hay không HOT đều vậy. Khác nhau ở chỗ dọn được tới đâu:

- Hàng chết **không HOT**: phần dữ liệu được dọn, chỗ trống dùng lại được ngay. Nhưng **con trỏ dòng** (line pointer, cái mà `ctid` chỉ tới) phải giữ lại ở trạng thái `LP_DEAD`, vì index vẫn còn mục trỏ vào nó. Chỉ `VACUUM` (dọn cả index) mới thu hồi được con trỏ đó.
- Phiên bản chết **giữa chuỗi HOT**: không index nào trỏ thẳng vào nó, nên pruning thu hồi **trọn vẹn**, kể cả con trỏ dòng. Vị trí đó dùng lại được ngay cho phiên bản sau.

Điều kiện 2 là chỗ thú vị. Một bảng vừa nạp dữ liệu có mọi page **đầy 100%**, nên không `UPDATE` nào đầu tiên được HOT cả. `fillfactor` là tham số bảo PostgreSQL **để trống** một phần mỗi page khi `INSERT`, dành chỗ cho `UPDATE` sau này.

**⏸️ THỰC HÀNH 7.1** — so hai bảng giống hệt nhau, chỉ khác `fillfactor`:

```sql
DROP TABLE IF EXISTS inv_ff;
CREATE TABLE inv_ff (LIKE inventories) WITH (fillfactor = 70);
INSERT INTO inv_ff SELECT * FROM inventories;
ALTER TABLE inv_ff ADD PRIMARY KEY (sku_id);
VACUUM ANALYZE inv_ff;

-- tạo lại inv_lab theo mục 3 để hai bảng cùng xuất phát điểm, rồi:
UPDATE inv_lab SET stock_reserved = stock_reserved;
UPDATE inv_ff  SET stock_reserved = stock_reserved;

SELECT relname, n_tup_upd, n_tup_hot_upd
FROM pg_stat_user_tables WHERE relname IN ('inv_lab', 'inv_ff');
```

→ **Phải thấy:**

| Bảng | fillfactor | Số page ban đầu | `n_tup_hot_upd` / 50.000 |
| --- | --- | --- | --- |
| `inv_lab` | 100 (mặc định) | 271 | **0** |
| `inv_ff` | 70 | 388 | **21.728** (≈ 43%) |

· **Ý nghĩa:** không đổi một dòng code nào của ứng dụng, chỉ đổi cách xếp dữ liệu trên đĩa, mà 43% số `UPDATE` không phải chạm vào index. Con số 43% không ngẫu nhiên: 30% chỗ trống chứa được khoảng 30/70 ≈ 43% số hàng của page. Và cái giá cũng hiện rõ: bảng lớn hơn 43% (388 so với 271 page) ngay từ đầu.

Thử thêm: `UPDATE inv_ff SET sku_id = sku_id + 1000000;` rồi xem lại `n_tup_hot_upd`. Nó **không tăng**, vì `sku_id` có index (khóa chính). Điều kiện 1 bị vi phạm.

> **Bài học thiết kế:** index không miễn phí ngay cả với những câu `UPDATE` không dùng index đó. Thêm index lên một cột **hay bị sửa** (ví dụ `updated_at`, `view_count`) là tắt HOT cho mọi `UPDATE` sửa cột đó. Xem [chi phí của index](../5-performance/01-indexing-and-explain.md#9-chi-phí-của-index-và-cách-tìm-index-vô-dụng).

---

## 8. Transaction dài — kẻ thù thầm lặng

`VACUUM` chỉ dọn được hàng mà **không snapshot nào còn có thể cần**. Vậy điều gì xảy ra khi có một snapshot rất cũ vẫn đang mở?

**⏸️ THỰC HÀNH 8.1** — hai cửa sổ A và B:

```sql
-- A: mở một transaction rồi... bỏ đó (như một request bị treo, hay một dev quên COMMIT)
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT count(*) FROM inv_lab;

-- B: làm việc bình thường
UPDATE inv_lab SET stock_reserved = stock_reserved WHERE sku_id <= 1000;
VACUUM (VERBOSE) inv_lab;

SELECT pid, state, backend_xmin, now() - xact_start AS tuoi
FROM pg_stat_activity
WHERE backend_xmin IS NOT NULL AND pid <> pg_backend_pid();

-- A
COMMIT;

-- B
VACUUM (VERBOSE) inv_lab;
```

→ **Phải thấy:** lần `VACUUM` đầu có dòng `tuples: ... **1000 are dead but not yet removable**` (máy kiểm chứng ra 1001 vì còn một hàng từ thí nghiệm trước). `pg_stat_activity` cho thấy phiên A ở trạng thái **`idle in transaction`**, kèm `backend_xmin` là mốc mà nó đang giữ. Sau khi A `COMMIT`, lần `VACUUM` thứ hai dọn sạch: `0 are dead but not yet removable`. · **Ý nghĩa:** một phiên **không làm gì cả** (idle) mà vẫn chặn được việc dọn dẹp của **toàn bộ database**. Không chỉ bảng nó đã đọc, mà mọi bảng.

Ở production, đây là kịch bản thật:

1. Một request mở transaction, gọi một API bên ngoài bị treo 20 phút
2. Trong 20 phút đó, mọi bảng `UPDATE` nhiều tích hàng chết mà không được dọn
3. Query chậm dần, CPU tăng, không ai hiểu vì sao, vì "không có query nào nặng cả"

**Phòng thủ:**

```sql
-- Tự ngắt phiên ngồi idle trong transaction quá lâu
ALTER DATABASE lab SET idle_in_transaction_session_timeout = '60s';

-- Theo dõi: transaction nào đang mở lâu nhất?
SELECT pid, state, now() - xact_start AS tuoi, left(query, 60)
FROM pg_stat_activity
WHERE xact_start IS NOT NULL
ORDER BY xact_start
LIMIT 5;
```

Và ở tầng code: **không bao giờ gọi mạng, gửi email hay chờ người dùng bên trong transaction** ([Transaction — bẫy trong Node.js](../4-transactions/01-transactions-and-concurrency.md#11-transaction-trong-nodejs--những-cái-bẫy)).

---

## 9. Freeze và transaction ID wraparound

Đây là rủi ro hiếm gặp nhưng có tiếng xấu nhất trong vận hành PostgreSQL. Bạn cần hiểu nó đủ để không hoảng loạn khi gặp, và để biết theo dõi chỉ số nào.

**Vấn đề:** XID là số **32-bit**, tức khoảng 4,2 tỷ giá trị. Một hệ thống bận rộn tiêu hàng nghìn XID mỗi giây sẽ **dùng hết** trong vài tháng đến vài năm. Khi hết, bộ đếm quay vòng về đầu.

PostgreSQL so sánh XID theo **vòng tròn**: với mỗi XID, khoảng 2 tỷ XID "phía trước" được coi là tương lai và 2 tỷ "phía sau" là quá khứ. Nếu một hàng có `xmin` cũ tới mức trôi sang nửa "tương lai", hàng đó sẽ **đột nhiên vô hình**: dữ liệu vẫn trên đĩa, nhưng mọi query đều coi nó chưa được tạo ra.

**Lời giải: freeze.** `VACUUM` đánh dấu những hàng đủ cũ (mà mọi transaction đều thấy) là **frozen**, tức "đã tồn tại từ vĩnh viễn, không cần so XID nữa". Hàng frozen miễn nhiễm với wraparound.

**Autovacuum tự làm việc này.** Khi tuổi XID cũ nhất của một bảng vượt `autovacuum_freeze_max_age` (mặc định **200 triệu**), autovacuum chạy một lần quét chống wraparound. Khác autovacuum thường, lần quét này **không tự nhường** khi có lệnh khác (ví dụ `ALTER TABLE`) xin khóa xung đột trên bảng: autovacuum thường sẽ tự hủy để nhường, còn lần này thì lệnh kia phải chờ. (Bạn vẫn hủy tay được bằng `pg_cancel_backend`, nhưng nó sẽ quay lại ngay.)

Nếu mọi thứ vẫn không theo kịp, PostgreSQL có thêm ba nấc phòng thủ, từ nhẹ tới nặng:

| Nấc | Khi nào | Chuyện gì xảy ra |
| --- | --- | --- |
| Failsafe (PG14+) | Tuổi bảng vượt `vacuum_failsafe_age` (mặc định **1,6 tỷ**) | `VACUUM` bỏ qua việc dọn index và bỏ hết độ trễ tiết kiệm I/O, chỉ tập trung freeze cho xong nhanh nhất |
| Cảnh báo | Còn dưới **40 triệu** XID trước điểm wraparound | Mọi transaction cấp XID đều nhận `WARNING: database "..." must be vacuumed within N transactions` |
| Từ chối | Còn dưới **3 triệu** XID | PostgreSQL **từ chối cấp XID mới**: mọi câu ghi đều lỗi cho tới khi `VACUUM` xong. Đọc thì vẫn được. Đây là "sự cố wraparound" mà người ta kể |

```sql
-- Chỉ số cần theo dõi ở production: càng gần 2 tỷ càng nguy hiểm
SELECT datname, age(datfrozenxid) FROM pg_database ORDER BY 2 DESC;

-- Bảng nào già nhất?
SELECT relname, age(relfrozenxid) FROM pg_class
WHERE relkind IN ('r', 'm', 't') ORDER BY 2 DESC LIMIT 5;   -- bảng, materialized view, bảng TOAST
```

Trên DB thực hành, con số này chỉ vài trăm. Ở production, hãy cảnh báo khi nó vượt khoảng **1 tỷ**.

**Điều thật sự gây ra sự cố wraparound** gần như luôn là một trong những thứ đã học ở trên: **transaction dài** (mục 8) hoặc **replication slot bị bỏ quên** giữ `xmin` lại, khiến `VACUUM` không freeze được. Wraparound không phải một bệnh riêng. Nó là giai đoạn cuối của bệnh "không dọn được".

---

## 10. Khi MVCC làm bạn khổ

MVCC là lựa chọn đúng cho phần lớn tải OLTP. Nhưng có vài **hình dạng tải** mà nó xử lý kém, và bạn nên nhận ra chúng từ lúc thiết kế:

| Hình dạng tải | Vì sao MVCC khổ | Hướng xử lý |
| --- | --- | --- |
| **Một hàng bị `UPDATE` liên tục**: bộ đếm lượt xem, số dư ví "nóng" | Mỗi lần sửa là một phiên bản mới, và mọi người ghi cùng xếp hàng chờ khóa của **một** hàng | Gom nhiều lần cộng thành một (đếm trong Redis, flush định kỳ); hoặc chia bộ đếm ra N hàng rồi cộng khi đọc |
| **Bảng hàng đợi**: `INSERT` rồi `DELETE` ngay | Hàng chết tích nhanh hơn autovacuum dọn, và query "lấy việc tiếp theo" phải bước qua hàng chết | Hạ ngưỡng autovacuum riêng cho bảng đó; `FOR UPDATE SKIP LOCKED`; hoặc dùng message queue thật |
| **`UPDATE` toàn bảng lớn** trong một câu | Bảng phình gấp đôi, WAL tăng vọt, và replica bị trễ | Chia lô (1.000–10.000 hàng mỗi lô), mỗi lô một transaction |
| **Báo cáo chạy hàng giờ** trên DB chính | Đó chính là một transaction dài (mục 8) | Chạy trên replica, hoặc đưa dữ liệu sang kho phân tích |
| **`count(*)` trên bảng lớn** cho mỗi request | Phải đếm thật (mục 5) | Dùng số ước lượng `reltuples`, hoặc bộ đếm riêng được cập nhật cùng transaction |

---

## 11. Trade-offs

PostgreSQL không phải database duy nhất dùng MVCC. MySQL (InnoDB) và Oracle cũng có MVCC, nhưng làm **khác hẳn**: họ sửa hàng tại chỗ và đẩy phiên bản cũ vào một **undo log** riêng. So sánh hai cách giúp bạn thấy PostgreSQL đã đánh đổi gì:

| | PostgreSQL: phiên bản nằm **trong bảng** | InnoDB/Oracle: phiên bản cũ trong **undo log** |
| --- | --- | --- |
| `UPDATE` | Viết hàng mới; thường phải cập nhật mọi index | Sửa tại chỗ, ghi bản cũ vào undo |
| `ROLLBACK` | **Tức thời**: chỉ đánh dấu hủy trong commit log | Phải chép bản cũ từ undo về lại, tốn thời gian tỷ lệ với lượng đã sửa |
| Đọc dữ liệu mới nhất | Có thể phải bước qua hàng chết | Hàng trong bảng luôn là bản mới nhất |
| Đọc dữ liệu cũ (snapshot cũ) | Rẻ: phiên bản cũ nằm ngay đó | Phải dựng lại bản cũ từ undo, đắt dần khi transaction càng dài |
| Việc dọn dẹp | **Cần `VACUUM`**, và đây là gánh nặng vận hành thật | Undo được dọn tự nhiên hơn, không có bloat bảng kiểu này |
| Wraparound | Có, phải freeze | Không có vấn đề tương tự |

Tóm lại, lợi và giá của cách làm PostgreSQL:

| Lợi | Giá |
| --- | --- |
| Người đọc và người ghi không chặn nhau | Hàng chết tích tụ, cần `VACUUM` |
| `ROLLBACK` tức thời, crash recovery đơn giản | Bảng phình nếu `VACUUM` không theo kịp |
| Snapshot cũ đọc rẻ | Một transaction dài chặn việc dọn của cả database |
| Isolation level mạnh (tới `SERIALIZABLE`) mà không cần khóa đọc | `UPDATE` đắt hơn vì phải ghi hàng mới và cập nhật index (trừ khi HOT) |
| Thiết kế đơn giản, ít thành phần | Phải theo dõi tuổi XID để tránh wraparound |

Không cách nào "tốt hơn" tuyệt đối. PostgreSQL đổi **sự đơn giản và tốc độ rollback** lấy **gánh nặng dọn dẹp**. Hiểu điều đó, bạn sẽ không ngạc nhiên khi thấy một nửa số công việc vận hành PostgreSQL xoay quanh `VACUUM`.

---

## 12. Bài tập

Mọi bài dùng bảng thí nghiệm `inv_lab` / `inv_ff`, **không** động vào bảng gốc. Kích thước tính bằng page có thể lệch vài page giữa các máy; tỷ lệ thì không.

### Bài 1 — Vẽ lại lịch sử của một hàng ⭐

Tạo lại `inv_lab`, rồi chạy `UPDATE inv_lab SET stock_on_hand = stock_on_hand - 1 WHERE sku_id = 1;` như [thực hành 3.2](#update-tạo-phiên-bản-mới-ở-chỗ-khác). Sau đó, với `sku_id = 10`, lần lượt chạy: `UPDATE` 3 lần (mỗi lần một transaction), một `DELETE` bị `ROLLBACK`, rồi một `UPDATE` nữa.

Sau **mỗi** bước, ghi lại `xmin`, `xmax`, `ctid`. Rồi vẽ ra giấy **mọi phiên bản** mà hàng này từng có, mỗi phiên bản ghi rõ `xmin`/`xmax` và trạng thái sống/chết.

<details><summary>Đáp án</summary>

**Tự chấm:** trên máy kiểm chứng, `ctid` đi theo chuỗi **`(0,9)` → `(0,186)` → `(0,187)` → `(0,186)` → `(0,186)` (sau `DELETE` bị hủy, chỉ `xmax` thay đổi) → `(0,187)`**.

1. Vì sao `sku_id = 1` bị đẩy ra tận page 270, còn `sku_id = 10` lại ở lại page 0? (Gợi ý: phiên bản chết của `sku_id = 1` đã để lại gì trên page 0?)
2. Vì sao vị trí `(0,186)` được **dùng lại** dù chưa hề chạy `VACUUM`? Đọc lại đoạn về *page pruning* ở [mục 7](#7-hot-update-và-fillfactor), và để ý hai trường hợp khác nhau: phiên bản chết của `sku_id = 1` (không HOT, để lại con trỏ `LP_DEAD`) và các phiên bản chết của `sku_id = 10` (nằm trong chuỗi HOT).

Nếu chuỗi `ctid` của bạn khác, điều đó bình thường: nó phụ thuộc vào chỗ trống còn lại trên page. Điều không được khác là **`xmin` đổi sau mỗi `UPDATE`** và **`DELETE` bị hủy không đổi `ctid`**.

Vẽ chuỗi gồm bản gốc và bốn phiên bản do bốn UPDATE commit tạo ra. Mỗi UPDATE đặt XID của nó vào `xmax` của bản trước và `xmin` của bản mới. DELETE bị rollback không chuyển hàng sang `ctid` mới. XID ghi ở `xmax` của lần DELETE đó không có hiệu lực vì transaction đã hủy. Slot của một phiên bản HOT hết người đọc có thể được dọn và dùng lại nhờ page pruning. Bản non-HOT có thể chuyển sang page khác khi page cũ thiếu chỗ. Con trỏ cần tra qua index có thể còn tồn tại cho tới khi được dọn.

</details>

### Bài 2 — Tự tạo bloat, rồi tự chữa ⭐

1. Tạo lại `inv_lab`. Ghi kích thước.
2. Chạy `UPDATE inv_lab SET stock_reserved = stock_reserved;` **5 lần liên tiếp, không `VACUUM` ở giữa**, và tắt autovacuum cho bảng này trước: `ALTER TABLE inv_lab SET (autovacuum_enabled = off);`. Ghi kích thước sau mỗi lần.
3. Chạy `VACUUM`. Kích thước có giảm không?
4. Lặp lại 5 lần `UPDATE` nữa. Kích thước có tăng không?
5. Chạy `VACUUM FULL`. Ghi kích thước.

Câu hỏi: ở production, bạn chọn trạng thái nào, "bảng to nhưng ổn định" (sau bước 4) hay chạy `VACUUM FULL` định kỳ? Vì sao?

<details><summary>Đáp án</summary>

**Tự chấm:** ở bước 2 bảng tăng **tuyến tính**, mỗi lần thêm khoảng 271 page (khoảng 6 lần kích thước ban đầu sau 5 lần). Ở bước 3 kích thước **không giảm**. Ở bước 4 kích thước **không tăng** (hoặc gần như không), vì đã có chỗ trống để tái sử dụng. Ở bước 5 bảng về lại khoảng 271 page. Nếu bước 4 vẫn tăng mạnh, bạn quên bước 3.

`VACUUM` thường giải phóng chỗ cho lần ghi sau và đôi khi cắt được các page trống ở cuối bảng. `VACUUM FULL` viết lại bảng gọn hơn nhưng đòi khóa độc quyền. Với workload cập nhật lặp lại, chọn trạng thái ổn định sau vacuum thường nếu chỗ trống tiếp tục được dùng. Ghi kích thước sau từng bước bằng `pg_relation_size('inv_lab')` và so cùng đơn vị byte hoặc page.

</details>

### Bài 3 — Chứng minh luật vàng: đọc không chặn ghi

Hai cửa sổ. A mở `REPEATABLE READ` và chạy một câu `SELECT` trên `inv_lab`, **không** `COMMIT`. B chạy `UPDATE` trên đúng những hàng A vừa đọc.

1. B có phải chờ không?
2. Bây giờ A chạy `SELECT ... FOR UPDATE` trên một hàng, **không** `COMMIT`. B `UPDATE` hàng đó. B có phải chờ không? Vì sao lần này khác?
3. Kiểm tra từ cửa sổ thứ ba: `SELECT pid, wait_event_type, wait_event, state FROM pg_stat_activity WHERE datname = 'lab';`

<details><summary>Đáp án</summary>

**Tự chấm:** ① **không** chờ · ② **có** chờ, vì `FOR UPDATE` là **ghi** (nó ghi `xmax` vào hàng để khóa), nên đây là ghi-ghi · ③ phiên B có `wait_event_type = Lock`, `wait_event = transactionid`.

SELECT thường không giữ khóa hàng, nên B cập nhật được. `SELECT ... FOR UPDATE` giữ khóa hàng, nên B chờ A kết thúc nếu cùng đụng hàng đó. Dùng fixture riêng hoặc mở transaction mới cho lượt hai. Nếu A tiếp tục dùng snapshot REPEATABLE READ cũ sau khi B đã commit UPDATE lên chính hàng đó, lần khóa của A có thể báo `40001`. Từ phiên quan sát, đối chiếu `pg_blocking_pids(pid)` với PID của A.

</details>

### Bài 4 — Tìm transaction đang giữ VACUUM ⭐⭐

Mô phỏng sự cố ở mục 8, nhưng lần này bạn đóng vai người trực sự cố **không biết trước** phiên nào gây ra:

1. Mở 3 cửa sổ: một cửa sổ `idle in transaction` với `REPEATABLE READ`, một cửa sổ `idle` bình thường, một cửa sổ đang chạy `SELECT pg_sleep(600);`.
2. Từ cửa sổ thứ tư: tạo hàng chết, chạy `VACUUM VERBOSE`, xác nhận có `dead but not yet removable`.
3. Viết **một** câu query trên `pg_stat_activity` chỉ ra đúng phiên thủ phạm, không cần biết trước `pid`.
4. Ngắt nó bằng `SELECT pg_terminate_backend(<pid>);`, rồi chứng minh `VACUUM` đã dọn được.

<details><summary>Đáp án</summary>

**Tự chấm:** query của bạn phải tìm theo `backend_xmin` (sắp theo `age(backend_xmin)` giảm dần), không chỉ theo `state`. Bạn sẽ thấy phiên `pg_sleep(600)` **cũng** giữ `backend_xmin`: câu lệnh đang chạy nào cũng cầm snapshot của chính nó. Nhưng mốc của nó **mới hơn**, nên nó không phải thủ phạm chặn những hàng chết cũ. Giải thích bằng [mục 4](#4-snapshot--mỗi-transaction-thấy-một-thế-giới): mỗi phiên có snapshot được chụp khi nào, và `VACUUM` bị giới hạn bởi snapshot **cũ nhất**.

```sql
SELECT pid, state, xact_start, backend_xmin, age(backend_xmin) AS xmin_age
FROM pg_stat_activity
WHERE datname = current_database()
  AND pid <> pg_backend_pid()
  AND backend_xmin IS NOT NULL
ORDER BY age(backend_xmin) DESC, pid;
```

Trong kịch bản, phiên REPEATABLE READ giữ snapshot cũ nhất. Phiên idling ngoài transaction không giữ snapshot và câu đang chạy có thể giữ snapshot mới hơn. Sau khi kết thúc phiên cũ, chạy lại VACUUM để kiểm tra số tuple không thể dọn đã giảm. Khi điều tra ngoài lab, kiểm tra cả XID được cấp, replication slot và prepared transaction nếu danh sách session không giải thích được mốc giữ.

</details>

### Bài 5 — Thiết kế lại cho một bộ đếm nóng

Nghiệp vụ: mỗi lần khách xem trang sản phẩm, tăng `products.view_count` lên 1. Sản phẩm hot có 500 lượt xem mỗi giây.

1. Dùng [mục 5](#5-hàng-chết-và-cái-giá-của-mvcc), [mục 7](#7-hot-update-và-fillfactor) và [mục 10](#10-khi-mvcc-làm-bạn-khổ): liệt kê **mọi** chi phí mà `UPDATE products SET view_count = view_count + 1 WHERE id = $1` gây ra ở 500 lần/giây.
2. Nếu bảng `products` có index trên `view_count` (để sắp "xem nhiều nhất"), chi phí thay đổi thế nào?
3. Đề xuất 2 thiết kế thay thế. Với mỗi thiết kế: đánh đổi gì, và **điều kiện nào** làm nó thành lựa chọn sai?

Không có đáp số duy nhất. Tiêu chí: mỗi chi phí ở câu 1 phải gắn với một cơ chế cụ thể trong module này, không chỉ "vì nó chậm".

<details><summary>Đáp án</summary>

Mỗi lượt ghi khóa hàng, tạo phiên bản và WAL, rồi làm tăng việc pruning/vacuum. Nhiều writer trên cùng khóa tuần tự hóa và có thể chờ nhau. Index trực tiếp trên cột thay đổi làm UPDATE này mất cơ hội HOT, kéo theo cập nhật index và công dọn. Hai phương án mẫu:

- Ghi sự kiện rồi gom theo sản phẩm và ghi tổng tăng theo lô. Có thể replay nếu có ID sự kiện và dấu mốc xử lý. Đổi lại số đếm trễ, không phù hợp với yêu cầu tăng hiển thị theo từng request.
- Chia bộ đếm thành nhiều hàng `(product_id, shard)`. Mỗi lượt chọn một shard và cộng nguyên tử. Đọc bằng SUM hoặc cache tổng. Phù hợp khi cạnh tranh ghi là nút thắt, nhưng chi phí đọc và đối soát tăng.

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được vì sao `UPDATE` trong PostgreSQL là "INSERT + đánh dấu", và chứng minh bằng `ctid`
- [ ] Nói được `xmin`, `xmax` là gì, và vì sao `xmax ≠ 0` chưa có nghĩa là hàng đã chết
- [ ] Giải thích được vì sao `ROLLBACK` trong PostgreSQL gần như tức thời
- [ ] Đọc được `pg_current_snapshot()` và dùng luật nhìn thấy để dự đoán một `SELECT` sẽ thấy phiên bản nào
- [ ] Giải thích sự khác nhau giữa `READ COMMITTED` và `REPEATABLE READ` chỉ bằng câu "snapshot được chụp khi nào"
- [ ] Biết `VACUUM` và `VACUUM FULL` khác nhau ở đâu, và vì sao không chạy `VACUUM FULL` tùy tiện ở production
- [ ] Nêu được hai điều kiện của HOT update, và vì sao `fillfactor` giúp được
- [ ] Tìm được phiên đang chặn `VACUUM` bằng `pg_stat_activity`, không cần biết trước nó là ai
- [ ] Giải thích wraparound cho người khác trong 2 phút, và nói được chỉ số nào cần theo dõi
- [ ] Nhìn một bảng thiết kế mới và chỉ ra được nó có thuộc một hình dạng tải "MVCC khổ" ở mục 10 không

---

**Tiếp theo:** [02 — Planner và statistics](./02-planner-and-statistics.md): bạn đã biết dữ liệu nằm trên đĩa thế nào. Giờ là lúc xem PostgreSQL quyết định **đọc nó ra sao**.

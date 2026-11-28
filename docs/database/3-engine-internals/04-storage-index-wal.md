# 04 — Storage, index và WAL: theo dấu một lần UPDATE xuống tận đĩa

> **3 giờ sáng, điện thoại rung: "Ổ đĩa database đã dùng 92%".**
>
> Thủ phạm là một job vô hại: mỗi giờ, nó kéo mô tả sản phẩm từ hệ thống nhà cung cấp về và `UPDATE products SET description = $1` cho 20.000 sản phẩm. Phần lớn mô tả **không hề đổi**. Số hàng không đổi. Ứng dụng không chậm. Vậy mà bảng to gấp sáu lần dữ liệu thật, thư mục WAL ngốn vài chục GB mỗi ngày, replica trễ cả phút, và index khóa chính béo gấp đôi kích thước "đáng lẽ phải có".
>
> Người trực ca nói câu kinh điển: *"Nhưng có bao nhiêu dữ liệu đâu?"*
>
> Đúng, dữ liệu thì ít. Nhưng PostgreSQL không lưu "dữ liệu". Nó lưu **trang 8KB**, **phiên bản hàng**, **mục index** và **nhật ký WAL**. Module này cho bạn cặp kính để nhìn thấy cả bốn thứ đó.

**Sau bài này bạn làm được:**

- Mở một trang 8KB bằng `pageinspect` và đọc được từng hàng trong đó: nằm ở byte nào, ai tạo, ai xóa, trỏ đi đâu.
- Dự đoán một cột `text` dài sẽ được nén, đẩy ra kho TOAST hay làm câu lệnh báo lỗi, và vì sao `SELECT *` có thể đắt gấp 40 lần `SELECT id, price`.
- Đi bộ từ root xuống leaf của một B-tree, giải thích vì sao khóa `uuid` ngẫu nhiên làm index phình, và vì sao một transaction ngồi im làm index béo gấp đôi.
- Chọn giữa B-tree, GIN, GiST, BRIN, Hash bằng **cơ chế**, không bằng trí nhớ.
- Đo được một câu lệnh sinh bao nhiêu WAL, giải thích vì sao lần ghi đầu tiên sau checkpoint đắt gấp sáu lần, và biết `synchronous_commit = off` đánh đổi cái gì.

**Điều kiện:** [MVCC](./01-mvcc.md) (bắt buộc: `xmin`/`xmax`/`ctid`, HOT, page pruning, `VACUUM`) · [Planner và statistics](./02-planner-and-statistics.md) (đọc `EXPLAIN`) · [DB thực hành](../labs/01-setup.md)

**Thời lượng:** ~1,5 tuần. Bài dài vì gộp bốn chủ đề. Làm mỗi buổi một mục là vừa.

---

## Mục lục

0. [Chuẩn bị phòng thí nghiệm](#0-chuẩn-bị-phòng-thí-nghiệm)
1. [Mental model — kho hàng, mục lục và sổ nhật ký](#1-mental-model--kho-hàng-mục-lục-và-sổ-nhật-ký)
2. [Heap page — mổ một trang 8KB](#2-heap-page--mổ-một-trang-8kb)
3. [TOAST — kho gửi đồ cho giá trị lớn](#3-toast--kho-gửi-đồ-cho-giá-trị-lớn)
4. [B-tree từ bên trong](#4-b-tree-từ-bên-trong)
5. [GIN, GiST, BRIN, Hash — bốn kiểu mục lục khác](#5-gin-gist-brin-hash--bốn-kiểu-mục-lục-khác)
6. [WAL — ghi sổ trước, làm sau](#6-wal--ghi-sổ-trước-làm-sau)
7. [Quay lại sự cố 3 giờ sáng](#7-quay-lại-sự-cố-3-giờ-sáng)
8. [Trade-offs](#8-trade-offs)
9. [Bài tập](#9-bài-tập)
10. [Tự đánh giá](#tự-đánh-giá)

---

## 0. Chuẩn bị phòng thí nghiệm

Mọi thí nghiệm chạy trong DB `lab` (tài khoản `lab` là superuser, đủ quyền dùng `pageinspect`). Hai extension sau có sẵn trong image `postgres:18`, chỉ cần bật:

```sql
CREATE EXTENSION IF NOT EXISTS pageinspect;   -- đọc thô từng trang
CREATE EXTENSION IF NOT EXISTS pgstattuple;   -- thống kê độ đầy của bảng/index
```

**Ba quy ước của bài này:**

1. Mọi bảng thí nghiệm có tiền tố **`s4_`**. Không thêm index lên bảng gốc của seed: track [Performance](../5-performance/) cần các bảng đó "trần trụi" để bạn tự đo. Chỗ nào bắt buộc tạo index trên bảng gốc, bài sẽ `DROP` ngay trong cùng mốc thực hành.
2. `pageinspect` đọc trang **thô**, không quan tâm snapshot hay quyền. Nó là kính hiển vi cho lab, **không** phải công cụ để ứng dụng gọi. Đừng cài nó lên production chỉ để "xem cho vui".
3. `xmin`, LSN, thời gian chạy trên máy bạn sẽ khác. Kích thước và số trang thì gần như trùng; bài ghi rõ chỗ nào là "khoảng".

Dọn dẹp khi học xong cả module:

```sql
SELECT format('DROP TABLE IF EXISTS %I CASCADE', tablename)
FROM pg_tables WHERE schemaname = 'public' AND tablename LIKE 's4\_%' \gexec
DROP PROCEDURE IF EXISTS s4_many_commits(int);
```

---

## 1. Mental model — kho hàng, mục lục và sổ nhật ký

Hình dung database là một **kho hàng** của sàn thương mại điện tử:

| Trong kho | Trong PostgreSQL | Câu hỏi nó trả lời |
| --- | --- | --- |
| Kệ hàng chia thành **thùng cùng cỡ** | **Heap**: file dữ liệu chia thành **page 8KB** | Phiên bản hàng nằm ở đâu? |
| Kho gửi đồ cồng kềnh phía sau | **TOAST**: bảng phụ chứa giá trị lớn | Mô tả 10KB để đâu khi thùng chỉ 8KB? |
| **Sổ mục lục** ở cửa kho | **Index** (B-tree, GIN, GiST, BRIN, Hash) | Muốn tìm món X thì tới thùng nào? |
| **Sổ nhật ký giao nhận** ghi trước mọi lần dời hàng | **WAL** (Write-Ahead Log) | Mất điện giữa chừng thì làm lại từ đâu? |

Bây giờ đi theo một câu `UPDATE products SET price = 160000 WHERE id = 1`:

```
                     ┌──────────────── RAM (shared_buffers) ────────────────┐
 1. Tìm hàng  ──────▶│ index page ──▶ heap page: tuple cũ                   │
 2. Viết bản mới ───▶│ heap page: tuple mới (cùng trang nếu còn chỗ → HOT)  │
 3. Sửa mục lục ────▶│ index page: thêm entry mới (trừ khi HOT)             │
                     └──────────────────────────────────────────────────────┘
 4. Ghi sổ ─────────▶ WAL buffer ──▶ COMMIT: fsync file WAL ──▶ trả "OK" cho app
 5. Rất lâu sau ────▶ checkpoint / background writer mới ghi page bẩn xuống file dữ liệu
```

> **Câu cần nhớ:** khi PostgreSQL nói "COMMIT thành công", dữ liệu của bạn **chưa chắc** đã nằm trong file bảng. Nó nằm chắc chắn trong **WAL**. File bảng được cập nhật sau, thong thả. Toàn bộ mục 6 giải thích vì sao thiết kế "lười" này lại vừa nhanh vừa an toàn.

Bước 2 và 3 bạn đã gặp ở [MVCC](./01-mvcc.md#7-hot-update-và-fillfactor). Bài này mở nắp từng tầng ra xem.

---

## 2. Heap page — mổ một trang 8KB

### Bản đồ một trang

Mọi bảng là một chuỗi trang 8KB (đúng hơn là `block_size`, gần như luôn là 8192). Bên trong một trang là một kiến trúc rất khéo: **hai thứ mọc từ hai đầu, gặp nhau ở giữa**.

```
 byte 0                                                                 byte 8192
 ┌────────────┬─────┬─────┬─────┬──────────────────────┬────────┬────────┬────────┐
 │ page header│ lp1 │ lp2 │ lp3 │ →   khoảng trống   ← │ tuple3 │ tuple2 │ tuple1 │
 │  (24 byte) │ 4B  │ 4B  │ 4B  │                      │        │        │        │
 └────────────┴─────┴─────┴─────┴──────────────────────┴────────┴────────┴────────┘
                                ▲ pd_lower             ▲ pd_upper
     line pointer mọc từ trái sang ──▶           ◀── tuple mọc từ phải sang
```

- **Line pointer** (`lp`, 4 byte) là ô trong **sổ hộ khẩu ở cửa phòng**: "hàng số 2 ở byte 8096, dài 44 byte". `ctid = (0,2)` nghĩa là "trang 0, ô số 2 trong sổ", **không** phải "byte thứ 2".
- **Tuple** là đồ đạc thật, xếp từ cuối phòng dồn ra.
- Trang đầy khi hai đầu chạm nhau.

Vì sao cần lớp gián tiếp này? Vì nhờ nó, PostgreSQL có thể **dời tuple trong trang** (dồn chỗ trống sau khi dọn) mà không phải sửa index: index trỏ vào ô số 2, ô số 2 trỏ đi đâu là chuyện nội bộ của trang. Đây chính là cơ chế giúp page pruning ở [MVCC](./01-mvcc.md#7-hot-update-và-fillfactor) hoạt động.

**⏸️ THỰC HÀNH 2.1** — tạo một kệ nhỏ và nhìn header của nó. **Đoán trước:** 3 hàng thì `lower` bằng bao nhiêu?

```sql
DROP TABLE IF EXISTS s4_shelf;
CREATE TABLE s4_shelf (id int PRIMARY KEY, name text, price int);
INSERT INTO s4_shelf VALUES (1, 'Áo thun', 150000), (2, 'Quần jean', 420000), (3, 'Mũ', 90000);

SELECT lower, upper, upper - lower AS free_bytes, pagesize
FROM page_header(get_raw_page('s4_shelf', 0));
```

→ **Phải thấy:** `lower = 36`, `upper = 8056`, `free_bytes = 8020`, `pagesize = 8192`. · **Ý nghĩa:** 36 = 24 byte header + 3 × 4 byte line pointer. Ba tuple chiếm từ byte 8056 tới cuối trang. Bạn vừa đo được "chỗ trống" theo đúng nghĩa đen.

### Tuple header — "giấy khai sinh" 23 byte của mỗi hàng

Mỗi tuple mở đầu bằng một header 23 byte (căn lên 24). Những trường đáng nhớ:

| Trường | Nghĩa | Bạn đã gặp ở |
| --- | --- | --- |
| `t_xmin` / `t_xmax` | Transaction tạo / xóa phiên bản này | [MVCC mục 3](./01-mvcc.md#3-nhìn-thấy-phiên-bản-xmin-xmax-ctid) |
| `t_ctid` | Trỏ tới **phiên bản kế tiếp** (hoặc chính nó nếu là bản mới nhất) | Chuỗi HOT |
| `t_infomask`, `t_infomask2` | Một nắm cờ bit: có cột NULL không, có cột độ dài thay đổi không, `xmin` đã chắc chắn commit chưa, là HOT không... | Mục kế tiếp |
| `t_hoff` | Header dài bao nhiêu byte, dữ liệu cột bắt đầu từ đâu | |

**⏸️ THỰC HÀNH 2.2** — đọc sổ hộ khẩu, rồi `UPDATE` một hàng và đọc lại:

```sql
SELECT lp, lp_off, lp_len, t_xmin, t_xmax, t_ctid, t_hoff
FROM heap_page_items(get_raw_page('s4_shelf', 0));

UPDATE s4_shelf SET price = 160000 WHERE id = 1;

SELECT lp, lp_off, lp_len, t_xmin, t_xmax, t_ctid
FROM heap_page_items(get_raw_page('s4_shelf', 0));
```

→ **Phải thấy:** lần đầu ba dòng với `lp_off` 8144, 8096, 8056 và `lp_len` 44, 44, 36. Sau `UPDATE` có **dòng thứ tư** ở `lp_off = 8008`; dòng 1 có `t_xmax` khác 0 và `t_ctid = (0,4)`; dòng 4 có `t_ctid = (0,4)`. · **Ý nghĩa:** đây là tận mắt câu "UPDATE = INSERT + đánh dấu" của MVCC, ở cấp byte. Dòng 1 vẫn nằm nguyên, chỉ được dán thêm mũi tên "bản mới ở ô 4". Hàng `Mũ` ngắn hơn (36 byte) vì `'Mũ'` chỉ 3 byte UTF-8 so với 8 byte của `'Áo thun'`, cộng padding.

### Hint bits — khi `SELECT` cũng ghi lên trang

Muốn biết một tuple có nhìn thấy được không, PostgreSQL phải hỏi "transaction `xmin` đã commit chưa?". Câu trả lời nằm trong CLOG (sổ trạng thái transaction), tra mỗi lần thì tốn. Nên lần đầu tra xong, nó **ghi chú ngay lên tuple** một bit: `HEAP_XMIN_COMMITTED`. Lần sau khỏi tra. Bit đó gọi là **hint bit**.

**⏸️ THỰC HÀNH 2.3** — **Đoán trước:** một câu `SELECT` thuần túy có làm thay đổi trang không?

```sql
SELECT lp, raw_flags
FROM heap_page_items(get_raw_page('s4_shelf', 0)),
     heap_tuple_infomask_flags(t_infomask, t_infomask2);

SELECT * FROM s4_shelf;          -- một câu đọc "vô hại"

SELECT lp, raw_flags
FROM heap_page_items(get_raw_page('s4_shelf', 0)),
     heap_tuple_infomask_flags(t_infomask, t_infomask2);
```

→ **Phải thấy:** lần đầu, dòng 2 và 3 **chưa có** `HEAP_XMIN_COMMITTED` (chưa ai đọc chúng kể từ khi chèn; dòng 1 thì có, vì `UPDATE` vừa đọc nó). Dòng 1 có `HEAP_HOT_UPDATED`, dòng 4 có `HEAP_ONLY_TUPLE` và `HEAP_UPDATED`. Sau `SELECT`, **cả bốn dòng** có `HEAP_XMIN_COMMITTED`, và dòng 1 có thêm `HEAP_XMAX_COMMITTED`. · **Ý nghĩa:** câu `SELECT` đã **sửa trang**. Trang thành "bẩn" và sẽ phải ghi lại xuống đĩa. Ở mục 6 bạn sẽ thấy hệ quả bất ngờ: một câu `SELECT` có thể sinh hàng trăm KB WAL.

> **Câu cần nhớ:** trong PostgreSQL, "đọc" không có nghĩa là "không ghi". Lần đọc đầu tiên sau một đợt nạp dữ liệu lớn thường chậm hơn các lần sau, và đây là một lý do.

### Thứ tự cột và padding — tiền thuê kho trả cho khoảng trống

CPU thích đọc `bigint` ở địa chỉ chia hết cho 8. Nên PostgreSQL **căn lề** (alignment): trước một cột `bigint`, nếu vị trí hiện tại chưa chia hết cho 8, nó chèn byte đệm. Một cột `boolean` (1 byte) đứng trước một `bigint` có thể kéo theo 7 byte rác.

**⏸️ THỰC HÀNH 2.4** — hai bảng cùng cột, chỉ khác thứ tự. **Đoán trước:** chênh nhau bao nhiêu phần trăm?

```sql
DROP TABLE IF EXISTS s4_pad_bad, s4_pad_good;
CREATE TABLE s4_pad_bad  (a boolean, b bigint, c boolean, d bigint, e boolean, f bigint);
CREATE TABLE s4_pad_good (b bigint, d bigint, f bigint, a boolean, c boolean, e boolean);
INSERT INTO s4_pad_bad  SELECT true, g, true, g, true, g FROM generate_series(1, 100000) g;
INSERT INTO s4_pad_good SELECT g, g, g, true, true, true FROM generate_series(1, 100000) g;

SELECT 'bad' AS layout, pg_relation_size('s4_pad_bad') / 8192 AS pages,
       (SELECT lp_len FROM heap_page_items(get_raw_page('s4_pad_bad', 0)) LIMIT 1) AS tuple_bytes,
       (SELECT count(*) FROM heap_page_items(get_raw_page('s4_pad_bad', 0))) AS rows_per_page
UNION ALL
SELECT 'good', pg_relation_size('s4_pad_good') / 8192,
       (SELECT lp_len FROM heap_page_items(get_raw_page('s4_pad_good', 0)) LIMIT 1),
       (SELECT count(*) FROM heap_page_items(get_raw_page('s4_pad_good', 0)));
```

→ **Phải thấy:** `bad`: 935 trang, tuple 72 byte, 107 hàng/trang. `good`: 736 trang, tuple 51 byte, 136 hàng/trang. · **Ý nghĩa:** cùng dữ liệu, bảng `bad` to hơn **27%** chỉ vì xếp cột lộn xộn: 24 byte header + 6 cột × 8 (mỗi `boolean` chiếm trọn một ô 8 byte do đệm). Bảng `good` là 24 + 3 × 8 + 3 × 1 = 51.

Khi nào đáng quan tâm? Với bảng **hàng trăm triệu hàng** như `order_items`, log, event: xếp cột cố định độ dài theo thứ tự `bigint/timestamptz` → `int` → `smallint` → `boolean`, cột `text`/`numeric` để cuối. Với bảng `shops` 200 hàng thì đừng mất công: tiết kiệm được vài KB mà đổi lấy schema khó đọc. Và đừng `ALTER TABLE` đổi thứ tự cột trên bảng đang chạy, vì PostgreSQL không hỗ trợ, cách duy nhất là dựng lại bảng.

### fillfactor — chừa chỗ cho phiên bản sau

Bạn đã gặp `fillfactor` ở [MVCC mục 7](./01-mvcc.md#7-hot-update-và-fillfactor): nó bảo `INSERT` dừng lại khi trang đầy tới X%, chừa phần còn lại cho `UPDATE` sau này được HOT. Giờ nhìn tận mắt khoảng trống đó:

**⏸️ THỰC HÀNH 2.5**

```sql
DROP TABLE IF EXISTS s4_ff100, s4_ff70;
CREATE TABLE s4_ff100 AS SELECT * FROM inventories;
CREATE TABLE s4_ff70 WITH (fillfactor = 70) AS SELECT * FROM inventories;

SELECT 'ff100' AS t, upper - lower AS free_bytes FROM page_header(get_raw_page('s4_ff100', 0))
UNION ALL
SELECT 'ff70', upper - lower FROM page_header(get_raw_page('s4_ff70', 0));
```

→ **Phải thấy:** `ff100` còn **4 byte** trống, `ff70` còn **2500 byte**. · **Ý nghĩa:** 30% của 8192 là ~2457 byte; con số 2500 là phần chừa ra cộng chút lẻ vì tuple không chia khít. Bốn byte trống của `ff100` nghĩa là `UPDATE` đầu tiên lên bất kỳ hàng nào trong trang này chắc chắn phải dọn ra trang khác, không HOT, phải thêm entry vào mọi index.

Index B-tree cũng có `fillfactor`, mặc định **90**: khi dựng index, mỗi leaf chừa 10% cho các khóa chèn sau. Bạn sẽ thấy con số 90% đó ở mục 4.

---

## 3. TOAST — kho gửi đồ cho giá trị lớn

Một tuple phải nằm gọn trong một trang 8KB. Vậy mô tả sản phẩm 10KB, ảnh base64, JSON cấu hình 50KB nằm ở đâu?

Câu trả lời là **TOAST** (The Oversized-Attribute Storage Technique, và vâng, người đặt tên chắc đang đói). Hình dung như **quầy gửi đồ ở siêu thị**: túi nhỏ thì bạn cầm theo vào trong; túi to thì gửi quầy, cầm một **thẻ số** đi tiếp. Tuple trong heap chỉ giữ cái thẻ.

### Ngưỡng 2KB và bốn bước của TOAST

Khi một tuple vượt khoảng **2KB** (`TOAST_TUPLE_THRESHOLD`, ~2032 byte), PostgreSQL lần lượt thử, cho tới khi tuple đủ nhỏ:

1. **Nén** các cột lớn ngay tại chỗ (thuật toán `pglz` mặc định, hoặc `lz4`).
2. Vẫn to? **Đẩy ra kho**: cắt giá trị thành các **chunk ~2KB**, lưu vào bảng TOAST riêng `pg_toast.pg_toast_<oid>`, trong tuple chỉ để lại một **con trỏ 18 byte**.
3. Bước 1 và 2 có thể kết hợp: nén xong vẫn to thì đẩy bản nén ra kho.
4. Chỉ áp dụng cho kiểu **độ dài thay đổi** (`text`, `bytea`, `jsonb`, mảng...). `int`, `timestamptz` không bao giờ được TOAST.

**⏸️ THỰC HÀNH 3.1** — ba kiểu mô tả sản phẩm: ngắn, dài nhưng lặp lại, dài và "hỗn loạn". **Đoán trước** cột `stored` của từng loại trước khi chạy:

```sql
DROP TABLE IF EXISTS s4_product_desc;
CREATE TABLE s4_product_desc (id int PRIMARY KEY, price int, description text);
INSERT INTO s4_product_desc
SELECT g, 100000,
  CASE WHEN g % 3 = 1 THEN repeat('mô tả ', 30)                  -- ngắn
       WHEN g % 3 = 2 THEN repeat('mô tả ', 1200)                -- dài, lặp lại
       ELSE (SELECT string_agg(md5(g::text || i::text), '')      -- dài, khó nén
             FROM generate_series(1, 200) i) END
FROM generate_series(1, 3000) g;

SELECT id, octet_length(description) AS raw_bytes,
       pg_column_size(description)    AS stored,
       pg_column_compression(description) AS comp
FROM s4_product_desc WHERE id IN (1, 2, 3) ORDER BY id;
```

→ **Phải thấy:**

| id | Loại | `raw_bytes` | `stored` | `comp` |
| --- | --- | --- | --- | --- |
| 1 | ngắn | 270 | 274 | (trống) |
| 2 | dài, lặp lại | 10800 | **144** | `pglz` |
| 3 | dài, khó nén | 6400 | 6400 | (trống) |

· **Ý nghĩa:** hàng 1 dưới ngưỡng nên không ai đụng tới (4 byte thừa là header độ dài). Hàng 2 nén từ 10.800 xuống **144 byte**, tỉ lệ 75:1, vì `repeat()` là món khoái khẩu của mọi thuật toán nén. Hàng 3 là chuỗi hex của MD5, gần như không lặp nên `pglz` bỏ cuộc (nó chỉ giữ bản nén nếu tiết kiệm được đủ nhiều); giá trị bị đẩy ra kho **nguyên trạng**.

> **Bẫy khi tự thí nghiệm:** muốn thấy TOAST out-of-line, đừng dùng `repeat()`. Dữ liệu lặp nén quá tốt, sẽ nằm gọn trong heap. Dùng `md5` nối nhau, `gen_random_uuid()::text` hoặc dữ liệu thật.

**⏸️ THỰC HÀNH 3.2** — mở kho gửi đồ ra xem:

```sql
SELECT reltoastrelid::regclass AS toast FROM pg_class WHERE relname = 's4_product_desc' \gset
\echo :toast

SELECT count(*) AS chunks, count(DISTINCT chunk_id) AS values_in_toast FROM :toast;

SELECT chunk_seq, length(chunk_data) AS bytes
FROM :toast WHERE chunk_id = (SELECT min(chunk_id) FROM :toast) ORDER BY chunk_seq;

SELECT lp, lp_len FROM heap_page_items(get_raw_page('s4_product_desc', 0)) WHERE lp <= 3;
```

→ **Phải thấy:** tên bảng dạng `pg_toast.pg_toast_<số>`; **4000 chunk** cho **1000 giá trị** (chỉ các hàng `id % 3 = 0`); mỗi giá trị có 4 chunk `1996, 1996, 1996, 412` byte; trong heap, ba hàng đầu dài `306`, `176`, **`50`** byte. · **Ý nghĩa:** 6400 = 3 × 1996 + 412. Hàng 3 trong heap chỉ còn 50 byte = 24 header + 8 byte hai cột `int` + 18 byte con trỏ TOAST. Thẻ gửi đồ đúng nghĩa.

### "SELECT *" kéo cả kho theo

Con trỏ thì nhỏ, nhưng **đọc giá trị** thì phải ra kho lấy đủ 4 chunk, mỗi chunk lại phải tra qua index của bảng TOAST.

**⏸️ THỰC HÀNH 3.3** — **Đoán trước:** hai câu dưới đọc cùng 3000 hàng. Câu nào đọc nhiều buffer hơn, và gấp bao nhiêu lần?

```sql
VACUUM ANALYZE s4_product_desc;
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT sum(price) FROM s4_product_desc;
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT sum(length(description)) FROM s4_product_desc;
```

→ **Phải thấy:** câu đầu `Buffers: shared hit=69`, chạy dưới 1 ms. Câu sau `Buffers: shared hit=3077` ở node `Aggregate` (node `Seq Scan` bên dưới vẫn chỉ 69), chạy khoảng vài chục ms. · **Ý nghĩa:** cùng số hàng, nhưng đụng vào cột TOAST thì đọc **gấp ~45 lần** số trang. Phần chênh không nằm ở `Seq Scan` mà ở chỗ hàm `length()` "giải TOAST" giá trị. Plan không có node riêng cho việc này, nên nếu chỉ nhìn `Seq Scan` bạn sẽ không bao giờ hiểu vì sao câu chậm.

> **Câu cần nhớ:** `SELECT *` không chỉ là thói quen xấu về mặt code. Với bảng có cột TOAST, nó là **lệnh ra kho lấy đồ** cho từng hàng. API danh sách sản phẩm chỉ cần `id, name, price` thì hãy chỉ chọn đúng ba cột đó.

### UPDATE cột khác không chép lại mô tả

**⏸️ THỰC HÀNH 3.4** — **Đoán trước:** tăng giá 3000 sản phẩm có làm bảng TOAST lớn lên không? Còn sửa mô tả?

```sql
SELECT pg_relation_size(:'toast') AS toast_before;
UPDATE s4_product_desc SET price = price + 1000;
SELECT pg_relation_size(:'toast') AS toast_after_price;
UPDATE s4_product_desc SET description = description || ' (mới)' WHERE id % 3 = 0;
SELECT pg_relation_size(:'toast') AS toast_after_desc;
```

→ **Phải thấy:** `8192000` → `8192000` → `16384000`. · **Ý nghĩa:** khi `UPDATE` không đụng cột TOAST, phiên bản hàng mới **dùng chung thẻ gửi đồ** với bản cũ, kho không đổi một byte. Còn sửa mô tả, dù chỉ nối thêm 6 ký tự, là **gửi một túi mới nguyên vẹn**: cả 1000 giá trị được chép lại, kho gấp đôi. Túi cũ nằm đó chờ `VACUUM`.

Đây là mảnh ghép đầu tiên của sự cố 3 giờ sáng: job đồng bộ ghi đè mô tả **giống hệt** mô tả cũ, nhưng PostgreSQL không so sánh, nó cứ gửi túi mới.

### Bốn chiến lược lưu trữ

Mỗi cột có một `STORAGE`:

| Chiến lược | Nén? | Ra kho? | Mặc định cho | Dùng khi |
| --- | --- | --- | --- | --- |
| `PLAIN` | Không | Không | `int`, `timestamptz`... | Kiểu cố định độ dài. Gán cho `text` là tự chuốc lỗi |
| `MAIN` | Có | Chỉ khi hết cách | `numeric` | Muốn giữ giá trị trong heap càng lâu càng tốt |
| `EXTERNAL` | **Không** | Có | — | Giá trị lớn hay bị cắt bằng `substr()`: không nén thì PostgreSQL đọc đúng chunk cần, khỏi giải nén cả khối |
| `EXTENDED` | Có | Có | `text`, `jsonb`, `bytea` | Mặc định hợp lý cho gần như mọi thứ |

**⏸️ THỰC HÀNH 3.5** — cùng một giá trị 10.800 byte, bốn cách cất:

```sql
DROP TABLE IF EXISTS s4_toast_modes;
CREATE TABLE s4_toast_modes (mode text, v text);
INSERT INTO s4_toast_modes VALUES ('extended + pglz', repeat('mô tả ', 1200));
ALTER TABLE s4_toast_modes ALTER COLUMN v SET COMPRESSION lz4;
INSERT INTO s4_toast_modes VALUES ('extended + lz4', repeat('mô tả ', 1200));
ALTER TABLE s4_toast_modes ALTER COLUMN v SET STORAGE EXTERNAL;
INSERT INTO s4_toast_modes VALUES ('external', repeat('mô tả ', 1200));
ALTER TABLE s4_toast_modes ALTER COLUMN v SET STORAGE MAIN;
INSERT INTO s4_toast_modes VALUES ('main + lz4', repeat('mô tả ', 1200));

SELECT mode, pg_column_size(v) AS stored, pg_column_compression(v) AS comp FROM s4_toast_modes;

ALTER TABLE s4_toast_modes ALTER COLUMN v SET STORAGE PLAIN;
INSERT INTO s4_toast_modes VALUES ('plain', repeat('mô tả ', 1200));
```

→ **Phải thấy:** `extended + pglz` 144 byte; `extended + lz4` **69** byte; `external` **10800** byte, không nén; `main + lz4` 69 byte. Câu `INSERT` cuối báo `ERROR: row is too big: size 10840, maximum size 8160`. · **Ý nghĩa:** `ALTER ... SET COMPRESSION/STORAGE` chỉ áp cho giá trị **ghi sau đó**, hàng cũ giữ nguyên cách cất (bốn hàng đầu chứng minh điều đó). `lz4` ở đây nén tốt hơn và nhìn chung nén/giải nén nhanh hơn `pglz` rõ rệt. Còn `PLAIN` trên `text` là cấm gửi đồ: túi to quá thì không cho vào cửa.

**Khi nào động tới TOAST, khi nào không:**

- **Nên:** đặt `default_toast_compression = lz4` cho cluster mới (cần build có lz4, image chính thức có sẵn) hoặc `SET COMPRESSION lz4` cho cột JSON/mô tả lớn. Tách cột lớn hay đọc riêng (mô tả, nội dung bài viết) để API danh sách khỏi đụng tới.
- **Không nên:** tách bảng chỉ vì "nghe nói cột lớn làm chậm". TOAST đã tách hộ bạn rồi. Tách bảng chỉ đáng khi bạn đo được cột lớn bị **ghi lại** thường xuyên mà không cần, hoặc muốn khóa/cache riêng.
- **Đánh đổi:** nén tốn CPU lúc ghi và lúc đọc; `EXTERNAL` tốn đĩa để đổi lấy `substr()` rẻ; giá trị out-of-line làm mỗi lần đọc thêm vài lần tra index TOAST.

---

## 4. B-tree từ bên trong

Ở [Performance](../5-performance/01-indexing-and-explain.md#2-b-tree-và-luật-leftmost-prefix) bạn học B-tree từ phía **người dùng**: luật leftmost prefix, thứ tự cột. Giờ là phía **người xây**: cây trông thế nào, vì sao nó béo, ai dọn nó.

### Ba tầng: root, internal, leaf

Hình dung **mục lục của một bộ bách khoa toàn thư nhiều tập**:

- **Root** (trang gốc): "A–F xem tập 1, G–M xem tập 2..."
- **Internal** (trang trung gian): trong tập 1, "Aa–Ac trang 10, Ad–Af trang 25..."
- **Leaf** (trang lá): danh sách đầy đủ khóa đã sắp xếp, mỗi khóa kèm `ctid` trỏ về heap. Các leaf nối với nhau **hai chiều** như toa tàu, nên quét khoảng `BETWEEN` chỉ cần tìm điểm đầu rồi đi dọc đoàn tàu.

Mỗi trang internal chứa hàng trăm con trỏ, nên cây **rất thấp**: 3 tầng đủ cho hàng triệu khóa, 4 tầng cho hàng tỉ.

```
                       [root: <47581 | <104311 | <157235 | ... ]          tầng 2
                       /            |              \
          [internal ...]     [internal ...]    [internal ...]             tầng 1
           /    |    \
     [leaf]⇄[leaf]⇄[leaf]⇄ ... ⇄[leaf]                                    tầng 0
       │      │
      heap   heap   (mỗi entry: khóa + ctid)
```

**⏸️ THỰC HÀNH 4.1** — khám sức khỏe index khóa chính của `orders` (300.000 đơn). **Đoán trước:** cây cao mấy tầng?

```sql
SELECT root, level FROM bt_metap('orders_pkey');

SELECT type, btpo_level, count(*) AS pages
FROM bt_multi_page_stats('orders_pkey', 1, -1)
GROUP BY 1, 2 ORDER BY 2 DESC;
```

→ **Phải thấy:** `level = 2` (tức 3 tầng, đếm từ 0), `root` là một số block (máy kiểm chứng: 412). Bảng đếm: 1 trang `r` (root) ở tầng 2, 6 trang `i` (internal) ở tầng 1, **1640 trang `l`** (leaf) ở tầng 0. · **Ý nghĩa:** 300.000 khóa, chỉ 3 tầng. Tìm một đơn bất kỳ = đọc 3 trang index. Cây "béo" chứ không "cao".

**⏸️ THỰC HÀNH 4.2** — đọc trang root, giải mã khóa phân cách:

```sql
SELECT itemoffset, ctid, data
FROM bt_page_items('orders_pkey', (SELECT root FROM bt_metap('orders_pkey')))
LIMIT 3;

SELECT x'b9dd'::int AS key_2, x'019777'::int AS key_3;
```

→ **Phải thấy:** dòng 1 có `data` **trống**; dòng 2 có `data = dd b9 00 00 00 00 00 00`; dòng 3 có `77 97 01 00 ...`. Câu giải mã cho `47581` và `104311`. · **Ý nghĩa:** khóa `bigint` lưu theo thứ tự byte little-endian, nên `dd b9` đọc ngược thành `0xb9dd = 47581`. Dòng 1 trống nghĩa là "âm vô cực": mọi `id < 47581` đi xuống trang con ghi trong `ctid` của dòng 1 (ở trang internal, số block trong `ctid` là **trang con**, không phải trang heap). Muốn tìm đơn `123456`? Nó nằm giữa 104311 và khóa kế tiếp, nên đi xuống trang con của dòng 3. Đó chính là thuật toán B-tree, bạn vừa chạy nó bằng tay.

**⏸️ THỰC HÀNH 4.3** — đếm bước chân. **Đoán trước:** tìm một đơn theo `id` tốn mấy buffer?

```sql
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT * FROM orders WHERE id = 123456;
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT * FROM orders WHERE id = 123456;   -- chạy lại
```

→ **Phải thấy:** lần chạy lại: `Index Scan using orders_pkey`, `Buffers: shared hit=4`. Lần đầu trong phiên có thể cao hơn vài buffer (máy kiểm chứng: 7 đến 9). · **Ý nghĩa:** 4 = root + internal + leaf + 1 trang heap. Đây là chi phí "cơ bản" của mọi lần tra index, và là lý do index tuyệt vời cho truy vấn lấy **ít** hàng. Lần đầu cao hơn vì phiên phải đọc metapage để biết root ở đâu, sau đó ghi nhớ.

### Page split — khi một trang leaf đầy

Chèn khóa vào một leaf đã đầy thì sao? PostgreSQL **tách đôi** trang: tạo trang mới, dời một phần khóa sang, thêm một con trỏ ở tầng trên. Tầng trên đầy thì tách tiếp lên trên. Root tách thì cây cao thêm một tầng.

Có hai kiểu tách, và đây là chỗ đáng nhớ nhất của mục này:

- Khóa chèn vào **giữa** (ngẫu nhiên): tách **50/50**. Hai nửa đều còn trống một nửa, sẽ được lấp dần bởi khóa ngẫu nhiên sau này. Trung bình leaf chỉ đầy khoảng 2/3.
- Khóa luôn chèn vào **cuối bên phải** (tăng dần): PostgreSQL nhận ra và tách kiểu **"rightmost"**: giữ trang cũ đầy (theo `fillfactor` 90%), trang mới gần như trống để đón khóa tiếp theo. Leaf đầy ~90%.

**⏸️ THỰC HÀNH 4.4** — trận đấu ba khóa chính. **Đoán trước:** xếp hạng kích thước index của `uuid` ngẫu nhiên (v4), `uuid` theo thời gian (v7, có sẵn từ PostgreSQL 18) và `bigint` tăng dần.

```sql
DROP TABLE IF EXISTS s4_ev_v4, s4_ev_v7, s4_ev_seq;
CREATE TABLE s4_ev_v4  (id uuid PRIMARY KEY);
CREATE TABLE s4_ev_v7  (id uuid PRIMARY KEY);
CREATE TABLE s4_ev_seq (id bigint PRIMARY KEY);
\timing on
INSERT INTO s4_ev_v4  SELECT gen_random_uuid() FROM generate_series(1, 200000);
INSERT INTO s4_ev_v7  SELECT uuidv7()          FROM generate_series(1, 200000);
INSERT INTO s4_ev_seq SELECT g                 FROM generate_series(1, 200000) g;
\timing off

SELECT k, s.leaf_pages, s.avg_leaf_density, pg_size_pretty(s.index_size) AS size
FROM (VALUES ('uuid v4', 's4_ev_v4_pkey'), ('uuid v7', 's4_ev_v7_pkey'), ('bigint', 's4_ev_seq_pkey')) v(k, idx),
     LATERAL pgstatindex(idx) s;
```

→ **Phải thấy:**

| Khóa | `leaf_pages` | `avg_leaf_density` | Kích thước |
| --- | --- | --- | --- |
| uuid v4 | ~1020–1070 | **~65–67%** | ~8,1–8,6 MB |
| uuid v7 | 767 | ~90% | ~6,0 MB |
| bigint | 547 | ~90% | ~4,3 MB |

Số của v4 dao động nhẹ giữa các lần chạy vì khóa ngẫu nhiên; v7 và `bigint` thì gần như cố định. Thời gian chèn v4 cũng chậm nhất (máy kiểm chứng, hai lần chạy: v4 khoảng 0,5–1,2 giây, chậm hơn `bigint` 2–3 lần; v7 ở giữa). · **Ý nghĩa:** `uuid` v4 rải khóa khắp cây, gây tách 50/50 liên tục, leaf chỉ đầy 2/3. Tệ hơn kích thước là **vùng nóng**: mỗi lần chèn chạm một leaf ngẫu nhiên, nên cả index phải nằm trong RAM mới nhanh; còn v7 và `bigint` chỉ chạm vài trang bên phải. `uuid` v7 có cùng 16 byte như v4 nhưng hành xử gần như `bigint`.

> **Câu cần nhớ:** khóa ngẫu nhiên làm B-tree **béo** và **nóng khắp nơi**. Cần `uuid` (ẩn ID, sinh ở client, gộp dữ liệu nhiều nguồn) thì ưu tiên v7. Phân tích đầy đủ hai phía ở [kiểu dữ liệu](../2-data-modeling/03-data-types.md#3-khóa-chính-uuid-vs-bigint-identity).

### Index phình vì backfill: chuyện có thật trong seed

Ở 4.1, `orders_pkey` có 1640 leaf cho 300.000 khóa `bigint`. Nhưng 4.4 cho thấy 200.000 khóa `bigint` chỉ cần 547 leaf. Tính nhẩm: 300.000 khóa lẽ ra chỉ ~820 leaf. Có gì đó sai sai.

**⏸️ THỰC HÀNH 4.5** — điều tra:

```sql
VACUUM orders;   -- autovacuum thường đã làm rồi; chạy tay để ai cũng thấy cùng một trạng thái
SELECT pg_size_pretty(index_size) AS size, leaf_pages, avg_leaf_density
FROM pgstatindex('orders_pkey');

SELECT n_tup_upd, n_tup_hot_upd FROM pg_stat_user_tables WHERE relname = 'orders';

-- Dựng một index "tươi" trên cùng cột để so, rồi xóa ngay
CREATE INDEX s4_orders_id_fresh ON orders (id);
SELECT pg_size_pretty(index_size) AS size, leaf_pages, avg_leaf_density
FROM pgstatindex('s4_orders_id_fresh');
DROP INDEX s4_orders_id_fresh;
```

→ **Phải thấy:** `orders_pkey` 13 MB, 1640 leaf, **mật độ ~45%**. Bảng có `n_tup_upd = 300000`, `n_tup_hot_upd = 0`. Index tươi: ~6600 kB, 820 leaf, mật độ 90%. (Hai số thống kê `n_tup_*` có thể lệch nếu bạn đã chạy thí nghiệm sửa `orders` ở module khác. Nếu bỏ `VACUUM` và đo ngay sau khi reset seed, bạn có thể thấy mật độ ~89% với cùng 1640 leaf: entry chết chưa dọn vẫn được tính là chiếm chỗ.) · **Ý nghĩa:** script seed chèn 300.000 đơn rồi chạy **một** câu `UPDATE orders SET total_amount = ...` cho mọi đơn. Bảng vừa nạp đầy 100%, không `UPDATE` nào HOT được, nên mỗi đơn có thêm một entry trong `orders_pkey`: 600.000 entry. `VACUUM` sau đó dọn 300.000 entry chết, nhưng **không trả lại trang**. Kết quả: một index đầy một nửa, đúng hình ảnh của mọi bảng production từng bị "backfill một cột mới".

Cách chữa là `REINDEX INDEX CONCURRENTLY orders_pkey` (dựng lại không khóa ghi). Nhưng trước khi chữa, tự hỏi: index 13 MB có thật sự là vấn đề không? Với bảng 100 GB thì chênh 2 lần là chuyện lớn; với lab thì không. Bài tập 3 cho bạn tự làm.

### Deduplication — gộp khóa trùng

Index trên cột có nhiều giá trị trùng (`customer_id`, `status`, `shop_id`) phải lưu cùng một khóa lặp đi lặp lại, mỗi lần kèm một `ctid`. Từ PostgreSQL 13, B-tree **gộp** chúng thành một **posting list**: khóa ghi một lần, theo sau là danh sách `ctid`. Như danh bạ ghi "Nguyễn Văn A: 0901..., 0902..., 0903..." thay vì ba dòng "Nguyễn Văn A".

**⏸️ THỰC HÀNH 4.6** — mỗi khách có đúng 6 đơn trong seed. **Đoán trước:** index có dedup nhỏ hơn bao nhiêu?

```sql
DROP TABLE IF EXISTS s4_orders;
CREATE TABLE s4_orders AS SELECT * FROM orders;
CREATE INDEX s4_orders_cust_dedup   ON s4_orders (customer_id);
CREATE INDEX s4_orders_cust_nodedup ON s4_orders (customer_id) WITH (deduplicate_items = off);

SELECT indexrelid::regclass AS idx, pg_relation_size(indexrelid) / 8192 AS pages
FROM pg_index WHERE indrelid = 's4_orders'::regclass ORDER BY 1;

SELECT itemoffset, itemlen, htid, cardinality(tids) AS n_tids
FROM bt_page_items('s4_orders_cust_dedup', 1) LIMIT 3;
```

→ **Phải thấy:** bản dedup **414** trang, bản không dedup **825** trang. Trong leaf của bản dedup, các entry từ dòng 2 trở đi dài 56 byte và có `n_tids = 6`. (Dòng 1 của mỗi leaf không phải là entry dữ liệu mà là "high key", khóa chặn trên của trang.) · **Ý nghĩa:** một posting list 56 byte thay cho 6 entry × 16 byte = 96 byte, cộng 6 line pointer. Index gọn một nửa mà bạn không phải làm gì, nó bật sẵn.

Dedup không áp dụng được khi: cột kiểu `numeric`, `jsonb`, `float` (bằng nhau về giá trị chưa chắc bằng nhau về byte, như `1.0` và `1.00`), hoặc collation không xác định. `allequalimage = t` trong `bt_metap()` cho biết index đủ điều kiện.

### Bottom-up deletion — dọn phiên bản trước khi tách trang

Nhớ lại: `UPDATE` không HOT tạo entry mới trong **mọi** index, kể cả index trên cột **không đổi**. Một SKU cập nhật giá 10 lần thì index `code` có 11 entry cùng khóa `SKU-00000042`, 10 cái trỏ vào phiên bản chết. Nếu cứ thế tích lũy, leaf đầy, tách, index phình theo **số lần update** chứ không theo số hàng.

Từ PostgreSQL 14, trước khi tách một leaf, B-tree thử một mẹo: "trang này đầy vì nhiều **phiên bản** của cùng khóa à? Để tôi ra heap kiểm xem phiên bản nào đã chết với **mọi** transaction, xóa entry của chúng, có chỗ thì khỏi tách." Đó là **bottom-up deletion**: dọn từ dưới lên, đúng lúc cần, không chờ `VACUUM`.

Mấu chốt nằm ở cụm "chết với **mọi** transaction". Thí nghiệm này cần **hai cửa sổ psql**.

**⏸️ THỰC HÀNH 4.7** — 100.000 lần cập nhật giá, chạy hai lượt: không ai cản, rồi có một phiên ngồi im giữ snapshot.

```sql
-- Cửa sổ B: dựng bảng (chạy lại khối này trước mỗi lượt)
DROP TABLE IF EXISTS s4_sku_churn;
CREATE TABLE s4_sku_churn (id bigint PRIMARY KEY, code text NOT NULL, price int NOT NULL)
  WITH (autovacuum_enabled = off);
INSERT INTO s4_sku_churn SELECT g, 'SKU-' || lpad(g::text, 8, '0'), 100 FROM generate_series(1, 100000) g;
CREATE INDEX s4_sku_churn_code  ON s4_sku_churn (code);
CREATE INDEX s4_sku_churn_price ON s4_sku_churn (price);   -- index trên cột bị sửa → tắt HOT
VACUUM ANALYZE s4_sku_churn;

SELECT pg_relation_size('s4_sku_churn_pkey') / 8192 AS pk,
       pg_relation_size('s4_sku_churn_code') / 8192 AS code,
       pg_relation_size('s4_sku_churn') / 8192 AS heap;

-- Cập nhật giá mọi SKU, chia 10 đợt, mỗi đợt một câu lệnh tự commit
SELECT format('UPDATE s4_sku_churn SET price = price + 1 WHERE id %% 10 = %s', s)
FROM generate_series(0, 9) s \gexec

SELECT pg_relation_size('s4_sku_churn_pkey') / 8192 AS pk,
       pg_relation_size('s4_sku_churn_code') / 8192 AS code,
       pg_relation_size('s4_sku_churn') / 8192 AS heap;
```

**Lượt 1:** chỉ dùng cửa sổ B, chạy toàn bộ khối trên.

**Lượt 2:** trước khi chạy lại khối, mở cửa sổ A và **để nguyên đó**:

```sql
-- Cửa sổ A
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT count(*) FROM s4_shelf;    -- chụp snapshot rồi ngồi im
```

Chạy lại toàn bộ khối ở B. Xong thì `COMMIT;` ở A.

→ **Phải thấy:** trước khi cập nhật: `pk = 276`, `code = 388`, `heap = 736`. Sau lượt 1: `pk ≈ 299`, `code = 388`, `heap ≈ 855`. Sau lượt 2: `pk ≈ 551`, `code ≈ 773`, `heap ≈ 1471`. · **Ý nghĩa:** cùng 100.000 `UPDATE` không HOT. Không ai cản thì index `code` **không lớn thêm một trang nào** và heap chỉ thêm 16%: bottom-up deletion dọn entry cũ trong index, page pruning dọn tuple cũ trong heap, tất cả trước khi `VACUUM` kịp chạy. Có một phiên ngồi im giữ snapshot cũ thì không phiên bản nào "chết với mọi người", không ai dọn được gì: cả heap lẫn index **gấp đôi**.

> **Câu cần nhớ:** transaction dài không chỉ chặn `VACUUM` như bạn thấy ở [MVCC mục 8](./01-mvcc.md#8-transaction-dài--kẻ-thù-thầm-lặng). Nó chặn **mọi** cơ chế tự dọn: page pruning, bottom-up deletion, HOT chain cleanup. Một phiên `idle in transaction` là một cái nút bịt cống của cả database.

---

## 5. GIN, GiST, BRIN, Hash — bốn kiểu mục lục khác

B-tree trả lời được một loại câu hỏi: "giá trị **bằng / nhỏ hơn / lớn hơn** X ở đâu?". Ba câu hỏi sau thì nó bó tay:

- "Sản phẩm nào có **cả hai** tag `flash-sale` và `freeship`?" (một ô chứa **nhiều** giá trị)
- "Điểm nhận hàng nào **gần** tôi nhất?" / "Đợt flash sale nào **chồng lấn** 10:00–10:30?" (không có thứ tự tuyến tính)
- "Đơn ngày 01/06 nằm ở đâu trong bảng 2 tỉ hàng, mà tôi không muốn index nặng 40 GB?" (cần index **siêu nhỏ**)

Mỗi câu cần một kiểu mục lục khác. Ẩn dụ để nhớ cả bốn:

| Họ | Ẩn dụ | Bên trong | Câu hỏi sở trường |
| --- | --- | --- | --- |
| **GIN** | **Mục lục cuối sách**: mỗi từ khóa → danh sách số trang | Inverted index: mỗi phần tử (tag, key JSON, từ) → posting list các `ctid` | `@>`, `?`, `@@` trên mảng, `jsonb`, full-text |
| **GiST** | **Hộp lồng hộp**: hộp lớn chứa hộp nhỏ, mỗi hộp ghi "vùng bao" của đồ bên trong | Cây các vùng bao (bounding box, khoảng bao), các hộp được phép chồng lên nhau | Chồng lấn `&&`, chứa, gần nhất `<->`, `EXCLUDE` |
| **BRIN** | **Nhãn dán ngoài thùng hàng**: "thùng 1–128 chứa đơn từ 08/01 đến 27/01" | Mỗi dải trang (mặc định 128) chỉ lưu min/max | Khoảng trên cột tăng theo thứ tự vật lý: thời gian của bảng log |
| **Hash** | **Tủ đồ đánh số**: băm tên ra số tủ | Bảng băm 4 byte mỗi khóa | Chỉ `=` |

### GIN — mục lục cuối sách

**⏸️ THỰC HÀNH 5.1** — gắn tag cho 20.000 sản phẩm của seed. **Đoán trước:** GIN nặng bao nhiêu so với bảng?

```sql
DROP TABLE IF EXISTS s4_product_tags;
CREATE TABLE s4_product_tags AS
SELECT id AS product_id,
       ARRAY['cat-' || category_id]
       || CASE WHEN id % 50 = 0 THEN ARRAY['flash-sale'] ELSE '{}'::text[] END
       || CASE WHEN id % 7  = 0 THEN ARRAY['freeship']   ELSE '{}'::text[] END
       || CASE WHEN id % 3  = 0 THEN ARRAY['chinh-hang'] ELSE '{}'::text[] END AS tags
FROM products;
ALTER TABLE s4_product_tags ADD PRIMARY KEY (product_id);
VACUUM ANALYZE s4_product_tags;

EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT product_id FROM s4_product_tags WHERE tags @> ARRAY['flash-sale', 'freeship'];

CREATE INDEX s4_product_tags_gin ON s4_product_tags USING gin (tags);

EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT product_id FROM s4_product_tags WHERE tags @> ARRAY['flash-sale', 'freeship'];

SELECT pg_size_pretty(pg_relation_size('s4_product_tags'))     AS heap,
       pg_size_pretty(pg_relation_size('s4_product_tags_gin')) AS gin;
```

→ **Phải thấy:** trước index: `Seq Scan`, 57 hàng, `Rows Removed by Filter: 19943`, `Buffers: shared hit=205`. Sau index: `Bitmap Index Scan on s4_product_tags_gin` → `Bitmap Heap Scan`, `Heap Blocks: exact=57`, tổng `shared hit=63`. Heap 1640 kB, GIN chỉ **64 kB**. · **Ý nghĩa:** chỉ có 15 tag khác nhau (12 danh mục + 3 tag), nên mục lục cuối sách chỉ có 15 dòng, mỗi dòng một danh sách sản phẩm (nén gọn). GIN tra danh sách của `flash-sale` (400 sản phẩm), danh sách của `freeship`, rồi **giao** hai danh sách: 57.

GIN mạnh khi đọc nhưng **đắt khi ghi**: một hàng có 4 tag là 4 lần chèn vào 4 posting list khác nhau. Để đỡ, GIN có **pending list** (`fastupdate = on`, mặc định): hàng mới được ghi tạm vào một danh sách chưa sắp xếp, gom lại rồi mới chèn hàng loạt vào cây chính.

**⏸️ THỰC HÀNH 5.2** — nhìn pending list đầy lên và được xả:

```sql
SELECT n_pending_pages, n_pending_tuples FROM gin_metapage_info(get_raw_page('s4_product_tags_gin', 0));
INSERT INTO s4_product_tags SELECT 100000 + g, ARRAY['flash-sale', 'new-' || g] FROM generate_series(1, 500) g;
SELECT n_pending_pages, n_pending_tuples FROM gin_metapage_info(get_raw_page('s4_product_tags_gin', 0));
SELECT gin_clean_pending_list('s4_product_tags_gin');
SELECT n_pending_pages, n_pending_tuples FROM gin_metapage_info(get_raw_page('s4_product_tags_gin', 0));
```

→ **Phải thấy:** `0, 0` → `3, 500` → hàm trả `3` → `0, 0`. · **Ý nghĩa:** 500 hàng mới chưa vào cây, chúng nằm trong 3 trang tạm. Mọi truy vấn lúc này phải **quét thêm** pending list. Danh sách được xả khi `VACUUM`/autovacuum chạy, khi nó vượt `gin_pending_list_limit` (mặc định 4MB), hoặc khi gọi tay như trên. Đó là lý do bảng GIN ghi dày đôi khi có một câu `INSERT` chậm bất thường: nó vừa "trúng lượt" xả cả danh sách.

**Không dùng GIN khi:** cột chỉ chứa một giá trị vô hướng (dùng B-tree), hoặc bảng ghi rất dày mà truy vấn tìm-bên-trong hiếm khi chạy. Chi tiết toán tử cho `jsonb` (`jsonb_ops` và `jsonb_path_ops`) ở [Performance mục 4](../5-performance/01-indexing-and-explain.md#4-các-loại-index-và-khi-nào-dùng).

### GiST — hộp lồng hộp

B-tree cần một thứ tự tuyến tính: số, chữ, ngày. Tọa độ (kinh độ, vĩ độ) thì không có "nhỏ hơn" tự nhiên. GiST giải quyết bằng **hộp**: mỗi trang ghi "mọi thứ bên dưới tôi nằm trong hộp này". Tìm điểm gần nhất thì mở hộp gần nhất trước, bỏ qua các hộp xa. Hộp được phép chồng lên nhau, nên đôi khi phải mở vài hộp, đổi lại là xử lý được dữ liệu không có thứ tự.

**⏸️ THỰC HÀNH 5.3** — "Điểm nhận hàng gần tôi nhất" trên 100.000 điểm (không cần PostGIS, kiểu `point` có sẵn):

```sql
DROP TABLE IF EXISTS s4_pickup_points;
CREATE TABLE s4_pickup_points AS
SELECT g AS id, point(106.6 + (g % 400) * 0.001, 10.7 + (g / 400) * 0.001) AS loc
FROM generate_series(1, 100000) g;
VACUUM ANALYZE s4_pickup_points;

EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT id, loc FROM s4_pickup_points ORDER BY loc <-> point(106.70, 10.80) LIMIT 3;

CREATE INDEX s4_pickup_points_gist ON s4_pickup_points USING gist (loc);

EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT id, loc FROM s4_pickup_points ORDER BY loc <-> point(106.70, 10.80) LIMIT 3;
SELECT id, loc FROM s4_pickup_points ORDER BY loc <-> point(106.70, 10.80) LIMIT 3;
```

→ **Phải thấy:** không index: `Seq Scan` cả 100.000 điểm + `Sort ... top-N heapsort`, `Buffers: shared hit=643`. Có GiST: `Index Scan using s4_pickup_points_gist` với dòng `Order By: (loc <-> ...)`, tổng chỉ **5 buffer**. Kết quả: id `40100`, `40101`, `40500`. · **Ý nghĩa:** GiST trả hàng **theo thứ tự khoảng cách** ngay từ index (tìm kiếm KNN), lấy đủ 3 là dừng. B-tree không làm được việc này với bất kỳ cách đánh index nào.

**⏸️ THỰC HÀNH 5.4** — "Đợt flash sale nào đang chạy lúc 10:00–10:30 ngày 01/06?" với 200.000 đợt:

```sql
DROP TABLE IF EXISTS s4_flash_sales;
CREATE TABLE s4_flash_sales AS
SELECT g AS id, (g % 20000) + 1 AS product_id,
       tstzrange(timestamptz '2025-01-01 00:00+00' + (g % 8760) * interval '1 hour',
                 timestamptz '2025-01-01 00:00+00' + (g % 8760) * interval '1 hour' + interval '2 hours') AS during
FROM generate_series(1, 200000) g;
VACUUM ANALYZE s4_flash_sales;

EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT count(*) FROM s4_flash_sales WHERE during && tstzrange('2025-06-01 10:00+00', '2025-06-01 10:30+00');

CREATE INDEX s4_flash_sales_gist ON s4_flash_sales USING gist (during);

EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT count(*) FROM s4_flash_sales WHERE during && tstzrange('2025-06-01 10:00+00', '2025-06-01 10:30+00');
```

→ **Phải thấy:** 46 đợt khớp. Không index: `Seq Scan`, `shared hit=1472`. Có GiST: `Index Only Scan using s4_flash_sales_gist`, `Heap Fetches: 0`, tổng khoảng **4 buffer**. · **Ý nghĩa:** "chồng lấn" là phép so sánh hai đầu cùng lúc (`đầu_A < cuối_B AND đầu_B < cuối_A`). B-tree trên cột bắt đầu chỉ chặn được một đầu. GiST lưu khoảng bao cho từng hộp nên loại cả nhánh cây không giao. Cùng cơ chế này đứng sau `EXCLUDE USING gist` chống đặt trùng lịch ở [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md#8-exclude--ràng-buộc-ít-người-biết-mà-rất-mạnh).

**Đánh đổi của GiST:** index khá to (11 MB cho 200.000 khoảng ở thí nghiệm trên, lớn hơn B-tree trên một cột `timestamptz`), dựng chậm hơn B-tree, và vì hộp chồng nhau nên truy vấn có thể phải đi nhiều nhánh khi dữ liệu chồng lấn dày. Không dùng GiST cho phép so sánh `=`, `<` trên số hay chữ: B-tree luôn thắng.

### BRIN — nhãn dán ngoài thùng hàng

BRIN (Block Range INdex) lười một cách thông minh: nó không ghi từng hàng, chỉ dán **một nhãn cho mỗi dải 128 trang**: "giá trị nhỏ nhất và lớn nhất trong dải này". Tìm đơn ngày 01/06 thì đọc nhãn, bỏ qua mọi thùng không chứa ngày đó, mở các thùng còn lại và lọc lại từng hàng. Index cho bảng 100 GB có thể chỉ vài trăm KB.

Nhưng nhãn chỉ hữu ích khi **đồ trong thùng được xếp theo thứ tự**. Seed của bạn có một bất ngờ thú vị ở đây.

**⏸️ THỰC HÀNH 5.5** — BRIN trên `orders.placed_at` thật của seed, rồi trên một bản sao xếp theo thời gian. **Đoán trước:** BRIN trên bảng gốc giúp được bao nhiêu?

```sql
SELECT attname, correlation FROM pg_stats WHERE tablename = 'orders' AND attname = 'placed_at';

DROP TABLE IF EXISTS s4_orders_by_time;
CREATE TABLE s4_orders_by_time AS SELECT * FROM orders ORDER BY placed_at, id;
CREATE INDEX s4_orders_by_time_brin ON s4_orders_by_time USING brin (placed_at);
CREATE INDEX s4_orders_placed_brin  ON orders            USING brin (placed_at);  -- tạm, xóa cuối mốc
VACUUM ANALYZE s4_orders_by_time;

-- Đọc nhãn trên các thùng (trang 2 của index BRIN chứa nhãn)
SELECT blknum, empty, value
FROM brin_page_items(get_raw_page('s4_orders_placed_brin', 2), 's4_orders_placed_brin')
ORDER BY blknum OFFSET 25 LIMIT 3;
SELECT blknum, value
FROM brin_page_items(get_raw_page('s4_orders_by_time_brin', 2), 's4_orders_by_time_brin')
ORDER BY blknum LIMIT 3;

SET max_parallel_workers_per_gather = 0;     -- cho plan gọn dễ đọc
SET enable_seqscan = off;                    -- ép dùng BRIN để xem nó vất vả thế nào
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT count(*) FROM orders WHERE placed_at >= '2025-06-01' AND placed_at < '2025-06-02';
RESET enable_seqscan;
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT count(*) FROM s4_orders_by_time WHERE placed_at >= '2025-06-01' AND placed_at < '2025-06-02';
RESET max_parallel_workers_per_gather;

DROP INDEX s4_orders_placed_brin;
```

→ **Phải thấy:**

- `correlation` của `placed_at` gần **0** (máy kiểm chứng: −0,008): thứ tự vật lý của `orders` không liên quan gì tới thời gian, vì seed sinh `placed_at` ngẫu nhiên.
- Nhãn của bảng gốc: dải nào cũng `{2024-01-08 12:00:00+00 .. 2025-07-01 12:00:00+00}`, tức "thùng này chứa đơn của **mọi** ngày". 26 dải đầu còn có `empty = t`: trống trơn.
- Nhãn của bản sao: `{2024-01-08 .. 2024-01-27}`, `{2024-01-27 .. 2024-02-15}`... mỗi dải chừng 19 ngày.
- Plan ép trên bảng gốc: `Heap Blocks: lossy=3692`, `Rows Removed by Index Recheck` khoảng 299.000. Plan trên bản sao: `Heap Blocks: lossy=128`, 615 đơn, tổng `shared hit` khoảng 130.

· **Ý nghĩa:** trên bảng gốc, BRIN phải mở **mọi thùng có hàng**: nhãn nào cũng ghi "có thể có". Nó tệ hơn cả `Seq Scan`, nên planner tự bỏ nó nếu bạn không ép. Trên bản sao xếp theo thời gian, chỉ một dải 128 trang chứa ngày 01/06. Cùng một index 24 kB, cùng một truy vấn, khác nhau ở **thứ tự vật lý của dữ liệu**. Còn 26 dải trống? Đó là dấu vết của câu `UPDATE orders` trong seed (mục 4.5): mọi phiên bản đầu tiên đã chết, `VACUUM` dọn sạch, để lại 3328 trang rỗng ở đầu bảng.

> **Câu cần nhớ:** BRIN không index **dữ liệu**, nó index **cách dữ liệu nằm trên đĩa**. Bảng append-only có cột thời gian tăng dần (log, event, lịch sử giá) là đất của BRIN. Bảng bị `UPDATE` nhiều, phiên bản mới văng lung tung, thì nhãn mờ dần.

**Không dùng BRIN khi:** bảng nhỏ (vài trăm MB thì B-tree vẫn rẻ), truy vấn cần tìm **chính xác** một vài hàng (BRIN luôn phải mở cả dải), hoặc dữ liệu bị cập nhật xáo trộn. Muốn nhãn sắc hơn thì giảm `pages_per_range`, đổi lại index lớn hơn: bài tập 4.

### Hash — tủ đồ đánh số

Hash index băm mỗi khóa thành một số 4 byte rồi xếp vào "tủ". Chỉ trả lời được `=`. Không `<`, không `ORDER BY`, không `UNIQUE`. Đổi lại, kích thước **không phụ thuộc độ dài khóa**.

**⏸️ THỰC HÀNH 5.6** — **Đoán trước:** Hash nhỏ hơn B-tree bao nhiêu trên mã đơn 12 ký tự? Trên URL 134 ký tự?

```sql
CREATE INDEX s4_orders_num_btree ON s4_orders (order_number);
CREATE INDEX s4_orders_num_hash  ON s4_orders USING hash (order_number);

DROP TABLE IF EXISTS s4_short_links;
CREATE TABLE s4_short_links AS
SELECT g AS id,
       'https://shop.example.vn/p/' || md5(g::text) || md5(g::text || 'x') || '?utm_source=' || md5(g::text || 'y') AS url
FROM generate_series(1, 200000) g;
CREATE INDEX s4_links_btree ON s4_short_links (url);
CREATE INDEX s4_links_hash  ON s4_short_links USING hash (url);

SELECT c.relname, pg_size_pretty(pg_relation_size(c.oid)) AS size
FROM pg_class c
WHERE c.relname IN ('s4_orders_num_btree', 's4_orders_num_hash', 's4_links_btree', 's4_links_hash')
ORDER BY c.relname;

CREATE UNIQUE INDEX s4_links_hash_u ON s4_short_links USING hash (url);
```

→ **Phải thấy:** mã đơn: B-tree ~9264 kB, Hash ~8208 kB (gần như ngang nhau). URL: B-tree **~35 MB**, Hash **~6,4 MB**. Câu cuối báo `ERROR: access method "hash" does not support unique indexes`. · **Ý nghĩa:** khóa ngắn thì Hash chẳng lợi gì, mà mất hết khả năng so sánh khoảng, sắp xếp, ràng buộc duy nhất. Khóa **dài** chỉ dùng `=` (URL, token, chuỗi băm) thì Hash nhỏ hơn gấp 5 lần.

Từ PostgreSQL 10, Hash index đã ghi WAL đầy đủ, an toàn khi crash và replicate được. Nếu đọc tài liệu cũ bảo "đừng dùng hash vì không crash-safe", đó là chuyện của thời trước.

### Bảng chọn họ index

| Câu hỏi của truy vấn | Chọn | Kiểm tra trước khi tin |
| --- | --- | --- |
| `=`, `<`, `BETWEEN`, `ORDER BY`, `UNIQUE` | **B-tree** | Index có bị phình do update không (`pgstatindex`) |
| Ô chứa nhiều giá trị: mảng, `jsonb @>`, full-text `@@` | **GIN** | Tần suất ghi, kích thước pending list |
| Chồng lấn khoảng, gần nhất, hình học, `EXCLUDE` | **GiST** | Mức chồng lấn của dữ liệu, kích thước index |
| Khoảng thời gian trên bảng append-only khổng lồ | **BRIN** | `correlation` trong `pg_stats` gần ±1 |
| Chỉ `=` trên khóa dài, không cần unique | **Hash** | Đã đo B-tree và thấy nó quá to chưa |

> **Câu cần nhớ:** chọn index theo **toán tử trong `WHERE`**, không theo kiểu dữ liệu của cột. Cùng cột `jsonb`, hỏi `@>` thì cần GIN, hỏi `->>'brand' = 'Nike'` thì một B-tree trên biểu thức là đủ.

---

## 6. WAL — ghi sổ trước, làm sau

Hãy nghĩ tới **hộp đen máy bay**, hoặc **sổ nhật ký của thủ kho**. Trước khi dời bất kỳ thùng hàng nào, thủ kho ghi vào sổ: "10:01, chuyển 3 áo từ kệ A sang kệ B". Nếu cúp điện giữa lúc đang chuyển, sáng hôm sau mở sổ ra là biết phải làm lại việc gì.

Đó là **WAL (Write-Ahead Log)**, với một luật duy nhất:

> **Luật WAL:** bản ghi WAL mô tả một thay đổi phải nằm trên đĩa **trước** trang dữ liệu chứa thay đổi đó.

Vì sao làm vậy mà lại **nhanh** hơn? Vì ghi WAL là ghi **tuần tự** vào cuối một file, rất rẻ. Còn ghi trang dữ liệu là ghi **ngẫu nhiên** khắp nơi trên đĩa. Một `COMMIT` chỉ cần chờ đoạn WAL của mình xuống đĩa (một lần `fsync`), các trang dữ liệu bẩn cứ nằm trong RAM, được ghi gom sau. Mười transaction sửa cùng một trang thì trang đó chỉ cần ghi xuống đĩa **một lần**.

### Vòng đời một COMMIT

```
 Transaction                  RAM                                  Đĩa
 ───────────                  ───                                  ───
 UPDATE ...      ──▶  sửa page trong shared_buffers (page "bẩn")
                 ──▶  thêm bản ghi WAL vào WAL buffer
 COMMIT          ──▶  ghi bản ghi COMMIT vào WAL buffer
                      ─────── flush + fsync WAL ──────────────────▶  pg_wal/0000...
                 ◀──  "COMMIT" trả về ứng dụng
 (vài phút sau)       checkpointer / bgwriter ghi page bẩn ───────▶  base/<db>/<file>
```

Sau sự cố, PostgreSQL tìm **checkpoint** gần nhất (mốc mà mọi trang bẩn trước đó đã chắc chắn nằm trên đĩa), rồi **phát lại** (redo) mọi bản ghi WAL từ mốc đó. Đó là crash recovery. Cũng chính dòng WAL này được gửi sang replica và lưu trữ để làm PITR ở [Phục hồi và replication](../6-operations/03-recovery-and-replication.md).

### Full page write — vì sao lần ghi đầu sau checkpoint đắt

Một trang PostgreSQL 8KB, nhưng đĩa và hệ điều hành thường ghi theo đơn vị 4KB hoặc nhỏ hơn. Mất điện giữa chừng có thể để lại một trang **nửa mới nửa cũ** ("torn page"). Bản ghi WAL kiểu "đổi byte 120 thành 42" không cứu được một trang đã rách.

Nên khi `full_page_writes = on` (mặc định, **đừng tắt**), lần **đầu tiên** một trang bị sửa sau mỗi checkpoint, PostgreSQL ghi **ảnh nguyên trang** (FPI: full page image) vào WAL. Lúc phục hồi, nó dán đè ảnh đó lên trang rách rồi mới phát lại các thay đổi sau. Những lần sửa tiếp theo trên cùng trang (tới checkpoint sau) chỉ cần ghi phần thay đổi.

**⏸️ THỰC HÀNH 6.1** — **Đoán trước:** chạy cùng một câu `UPDATE` ba lần liền sau `CHECKPOINT`. Lần nào sinh nhiều WAL nhất, gấp mấy lần?

```sql
DROP TABLE IF EXISTS s4_wal_drill;
CREATE TABLE s4_wal_drill (id int PRIMARY KEY, n int NOT NULL, note text);
INSERT INTO s4_wal_drill SELECT g, 0, 'đơn ' || g FROM generate_series(1, 10000) g;
VACUUM ANALYZE s4_wal_drill;

CHECKPOINT;
EXPLAIN (ANALYZE, WAL, COSTS OFF) UPDATE s4_wal_drill SET n = n + 1 WHERE id <= 100;
EXPLAIN (ANALYZE, WAL, COSTS OFF) UPDATE s4_wal_drill SET n = n + 1 WHERE id <= 100;
EXPLAIN (ANALYZE, WAL, COSTS OFF) UPDATE s4_wal_drill SET n = n + 1 WHERE id <= 100;
```

→ **Phải thấy:** lần 1 có dòng `WAL: records=... fpi=9 bytes=...` khoảng **85 KB**. Lần 2 và 3 **không có `fpi`**, chỉ khoảng **14 KB**. · **Ý nghĩa:** cùng 100 hàng, cùng một phép cộng, lần đầu đắt gấp ~6 lần vì phải chụp ảnh 9 trang (mỗi ảnh gần 8KB). Số chính xác phụ thuộc lúc checkpoint chạy (máy bạn hoặc các phiên khác có thể kích hoạt checkpoint giữa chừng), nhưng xu hướng "lần đầu đắt" thì không đổi.

> `EXPLAIN ANALYZE` **thực thi thật** câu lệnh. Muốn đo mà không giữ thay đổi, bọc trong `BEGIN; ... ROLLBACK;`. WAL vẫn sinh ra (rollback không xóa được sổ đã ghi), nhưng dữ liệu trở về như cũ.

Hệ quả thực tế: checkpoint **càng dày** thì càng nhiều trang bị chụp lại, WAL càng phình. Đây là lý do tăng `max_wal_size` thường làm **giảm** tổng WAL sinh ra.

**⏸️ THỰC HÀNH 6.2** — nhớ hint bits ở mục 2? Giờ ráp hai mảnh lại. **Đoán trước:** một câu `SELECT count(*)` sinh bao nhiêu WAL?

```sql
DROP TABLE IF EXISTS s4_hint_drill;
CREATE TABLE s4_hint_drill AS SELECT g AS id, md5(g::text) AS note FROM generate_series(1, 10000) g;
CHECKPOINT;
EXPLAIN (ANALYZE, WAL, BUFFERS, COSTS OFF) SELECT count(*) FROM s4_hint_drill;
EXPLAIN (ANALYZE, WAL, BUFFERS, COSTS OFF) SELECT count(*) FROM s4_hint_drill;
```

→ **Phải thấy:** lần 1: `Buffers: shared hit=... dirtied=84`, `WAL: records=84 fpi=84 bytes=...` khoảng **670 KB**. Lần 2: không có dòng `WAL`, không `dirtied`. · **Ý nghĩa:** câu `SELECT` đầu tiên đặt hint bit trên 84 trang. Cluster PostgreSQL 18 mặc định bật **data checksums** (`SHOW data_checksums` → `on`), mà đổi một bit cũng làm đổi checksum, nên lần đầu sửa trang sau checkpoint phải chụp FPI. Kết quả: một câu đọc sinh ra hơn nửa MB WAL. Gặp cảnh "replica trễ sau khi ai đó chạy báo cáo trên bảng vừa nạp" thì giờ bạn biết vì sao.

### Bảng nào không ghi WAL

**⏸️ THỰC HÀNH 6.3** — cùng 100.000 hàng, ba loại bảng:

```sql
DROP TABLE IF EXISTS s4_log_logged, s4_log_unlogged;
CREATE TABLE s4_log_logged (id int, payload text);
CREATE UNLOGGED TABLE s4_log_unlogged (id int, payload text);
CREATE TEMP TABLE s4_log_temp (id int, payload text);

EXPLAIN (ANALYZE, WAL, COSTS OFF) INSERT INTO s4_log_logged   SELECT g, md5(g::text) FROM generate_series(1, 100000) g;
EXPLAIN (ANALYZE, WAL, COSTS OFF) INSERT INTO s4_log_unlogged SELECT g, md5(g::text) FROM generate_series(1, 100000) g;
EXPLAIN (ANALYZE, WAL, COSTS OFF) INSERT INTO s4_log_temp     SELECT g, md5(g::text) FROM generate_series(1, 100000) g;
SELECT pg_size_pretty(pg_relation_size('s4_log_logged')) AS table_size;
```

→ **Phải thấy:** bảng thường: `WAL: records=100000 bytes=9200000` (khoảng 8,8 MB), trong khi bảng chỉ **6672 kB**. Bảng `UNLOGGED` và bảng tạm: **không có dòng `WAL`**. · **Ý nghĩa:** WAL **lớn hơn** chính dữ liệu: mỗi hàng là một bản ghi WAL với header riêng. Bảng `UNLOGGED` nhanh vì bỏ qua sổ, và trả giá đúng như bạn đoán: sau crash nó bị **xóa sạch**, và không có mặt trên replica. Hợp với bảng staging nạp lại được, cache tính toán lại được. Không bao giờ dùng cho đơn hàng.

### Đọc tận mắt WAL bằng pg_waldump

`pg_waldump` dịch file WAL nhị phân thành chữ. Nó có sẵn trong container lab. Đây là lúc nhìn thấy cả ba tầng của bài này trong một chỗ.

**⏸️ THỰC HÀNH 6.4** — một bảng mới tinh, `CHECKPOINT`, rồi ghi lại LSN (vị trí trong WAL) quanh hai lần `UPDATE` cùng một hàng:

```sql
DROP TABLE IF EXISTS s4_wal_dump;
CREATE TABLE s4_wal_dump (id int PRIMARY KEY, n int NOT NULL, note text);
INSERT INTO s4_wal_dump SELECT g, 0, 'đơn ' || g FROM generate_series(1, 10000) g;
CHECKPOINT;
SELECT pg_current_wal_lsn() AS lsn1 \gset
UPDATE s4_wal_dump SET n = n + 1 WHERE id = 42;
SELECT pg_current_wal_lsn() AS lsn2 \gset
UPDATE s4_wal_dump SET n = n + 1 WHERE id = 42;
SELECT pg_current_wal_lsn() AS lsn3 \gset
\echo :lsn1 :lsn2 :lsn3
```

Rồi ở terminal (thư mục gốc repo), thay các LSN vừa in ra vào lệnh dưới. Khối này **không chạy nguyên trạng** vì `<lsn1>`, `<lsn2>`, `<lsn3>` là chỗ trống:

```bash
# lần UPDATE thứ nhất
docker compose exec -u postgres postgres \
  pg_waldump -p /var/lib/postgresql/18/docker/pg_wal -s <lsn1> -e <lsn2>
# lần UPDATE thứ hai
docker compose exec -u postgres postgres \
  pg_waldump -p /var/lib/postgresql/18/docker/pg_wal -s <lsn2> -e <lsn3>
# tổng hợp cả hai
docker compose exec -u postgres postgres \
  pg_waldump -p /var/lib/postgresql/18/docker/pg_wal -s <lsn1> -e <lsn3> --stats
```

→ **Phải thấy** (rút gọn; LSN, số tx, OID trên máy bạn sẽ khác, và cluster lab có thể chen thêm bản ghi của phiên khác). Lần thứ nhất:

```
rmgr: XLOG   len (rec/tot): 49/ 8217, ... desc: FPI_FOR_HINT , blkref #0: rel 1663/5/16384 blk 0 FPW
rmgr: Heap   len (rec/tot): 54/   54, ... desc: LOCK xmax: 754, off: 42, ...
rmgr: Heap   len (rec/tot): 73/ 5765, ... desc: UPDATE ... old_off: 42, ... new_off: 109, blkref #0: rel 1663/5/16384 blk 63 FPW, blkref #1: ... blk 0
rmgr: Btree  len (rec/tot): 53/ 7453, ... desc: INSERT_LEAF off: 44, blkref #0: rel 1663/5/16391 blk 1 FPW
rmgr: Transaction len (rec/tot): 34/ 34, ... desc: COMMIT 2026-...
```

Lần thứ hai:

```
rmgr: Heap2  len (rec/tot): 56/   56, ... desc: PRUNE_ON_ACCESS ... dead: [42], blkref #0: ... blk 0
rmgr: Heap   len (rec/tot): 71/   71, ... desc: HOT_UPDATE ... old_off: 109, ... new_off: 110, blkref #0: ... blk 63
rmgr: Transaction len (rec/tot): 34/ 34, ... desc: COMMIT 2026-...
```

`--stats` ở dòng `Total`: khoảng 20–30 KB, trong đó **khoảng 98% là FPI**. Trên cluster lab bạn có thể thấy thêm vài dòng `FPI_FOR_HINT` hoặc `PRUNE_ON_ACCESS` của bảng hệ thống (`rel .../1255` là `pg_proc`), do chính psql tra catalog. · **Ý nghĩa:** đổi một số `int` 4 byte mà ghi sổ hơn 20 KB. Và bạn đọc được cả bài học trong vài dòng:

- `FPI_FOR_HINT`: đặt hint bit lên trang 0 (mục 2), lần đầu sau checkpoint, có checksum → chụp ảnh trang.
- `UPDATE` (không phải `HOT_UPDATE`): trang 0 đầy, phiên bản mới văng sang block 63, nên phải `INSERT_LEAF` vào index khóa chính. Ba chữ `FPW` là ba ảnh full page.
- Lần thứ hai: page pruning dọn ô 42 trên trang 0 (MVCC), trang 63 còn chỗ nên `HOT_UPDATE`, không đụng index, không còn `FPW` nào. Toàn bộ chỉ ~160 byte.

### Checkpoint — hai đầu của chiếc bập bênh

Checkpoint chạy khi hết `checkpoint_timeout` (mặc định 5 phút) **hoặc** khi WAL tích lũy chạm `max_wal_size` (mặc định 1GB), cái nào tới trước. Nó ghi mọi trang bẩn xuống đĩa, trải đều theo `checkpoint_completion_target` (0,9) để khỏi dồn I/O.

| | Checkpoint **dày** (`max_wal_size` nhỏ) | Checkpoint **thưa** (`max_wal_size` lớn) |
| --- | --- | --- |
| Thời gian crash recovery | Ngắn: ít WAL phải phát lại | Dài hơn |
| Tổng WAL sinh ra | **Nhiều**: mỗi checkpoint lại reset FPI | Ít hơn |
| I/O ghi trang | Ghi lại cùng trang nhiều lần | Gom được nhiều thay đổi |
| Dung lượng `pg_wal` | Nhỏ | Lớn hơn |

Dấu hiệu checkpoint quá dày: `num_requested` (checkpoint bị ép do WAL đầy) tăng nhanh hơn `num_timed` (checkpoint đúng hẹn):

```sql
SELECT num_timed, num_requested, buffers_written FROM pg_stat_checkpointer;
SELECT wal_records, wal_fpi, pg_size_pretty(wal_bytes) AS wal_total FROM pg_stat_wal;
```

Không có số "đúng" chung cho mọi máy. Cách làm: theo dõi hai view trên trong giờ cao điểm. Nếu `num_requested` chiếm phần lớn, tăng `max_wal_size`. Tỉ lệ `wal_fpi / wal_records` cao cho biết FPI đang chiếm phần lớn WAL; bật `wal_compression` (`lz4` hoặc `zstd`) thường cắt được đáng kể, đổi lại chút CPU. Tham số cụ thể ở [Vận hành và tinh chỉnh](../6-operations/02-ops-and-tuning.md#4-cấu-hình-mười-tham-số-cốt-lõi-và-sáu-tham-số-bổ-sung).

### synchronous_commit — trả lời sớm hay trả lời chắc

Mặc định `synchronous_commit = on`: `COMMIT` chờ WAL của mình xuống đĩa rồi mới trả lời. `off` thì trả lời **ngay**, WAL được ghi sau tối đa khoảng 3 × `wal_writer_delay` (mặc định 200 ms, tức tối đa ~0,6 giây).

**⏸️ THỰC HÀNH 6.5** — 2000 transaction nhỏ, mỗi cái một hàng. **Đoán trước:** tắt `synchronous_commit` nhanh hơn bao nhiêu lần?

```sql
DROP TABLE IF EXISTS s4_commit_drill;
CREATE TABLE s4_commit_drill (id bigint GENERATED ALWAYS AS IDENTITY, at timestamptz DEFAULT now());
CREATE OR REPLACE PROCEDURE s4_many_commits(n int) LANGUAGE plpgsql AS $$
BEGIN
  FOR i IN 1..n LOOP
    INSERT INTO s4_commit_drill DEFAULT VALUES;
    COMMIT;
  END LOOP;
END $$;

\timing on
SET synchronous_commit = on;
CALL s4_many_commits(2000);
SET synchronous_commit = off;
CALL s4_many_commits(2000);
RESET synchronous_commit;
\timing off
```

→ **Phải thấy:** máy kiểm chứng (SSD laptop, Docker): `on` khoảng **1,3–2 giây**, `off` khoảng **20 ms**. Máy bạn sẽ khác, nhưng chênh **hàng chục tới hàng trăm lần** là bình thường. · **Ý nghĩa:** gần như toàn bộ thời gian của transaction nhỏ là **chờ fsync**. Tắt nó đi là bỏ phần chờ.

Vậy có nên tắt? Đây là bảng đánh đổi phải thuộc:

| | `synchronous_commit = on` | `off` |
| --- | --- | --- |
| Crash ngay sau khi app nhận "OK" | Transaction **còn** | Có thể **mất** vài trăm ms giao dịch cuối |
| Database có bị hỏng không? | Không | **Không**: chỉ mất giao dịch, không mất tính nhất quán |
| Hợp với | Đơn hàng, thanh toán, tồn kho | Lượt xem, log hành vi, dữ liệu tính lại được |

Điểm hay nhất: tham số này đặt được **theo từng transaction**. Giữ mặc định `on` cho toàn hệ thống, và chỉ trong code ghi log lượt xem:

```sql
BEGIN;
SET LOCAL synchronous_commit = off;
INSERT INTO s4_commit_drill DEFAULT VALUES;   -- trong dự án thật: bảng log lượt xem
COMMIT;
```

> **Câu cần nhớ:** `synchronous_commit = off` đổi **độ bền của vài trăm ms cuối** lấy tốc độ. Nó **không** đổi tính toàn vẹn. Còn `fsync = off` thì khác hẳn: crash là có thể hỏng cả cluster. Đừng bao giờ nhầm hai thứ này.

---

## 7. Quay lại sự cố 3 giờ sáng

Giờ bạn đọc lại được từng triệu chứng của job đồng bộ mô tả:

| Triệu chứng | Cơ chế | Mục |
| --- | --- | --- |
| Bảng TOAST to gấp nhiều lần dữ liệu | Mỗi lần ghi mô tả là gửi túi mới, túi cũ chờ `VACUUM` | 3 |
| WAL vài chục GB/ngày | Chép lại toàn bộ giá trị TOAST + FPI sau mỗi checkpoint | 3, 6 |
| `products_pkey` béo gấp đôi | `UPDATE` không HOT trên bảng đầy, thêm entry vào mọi index | 4 |
| Replica trễ | Replica phải phát lại cùng lượng WAL đó | 6 |
| Dọn mãi không xong | Một worker quên `COMMIT` giữ snapshot, chặn pruning và bottom-up deletion | 4 |

Và phương án sửa, theo thứ tự **rẻ nhất trước**:

1. **Đừng ghi cái không đổi.** Thêm `WHERE description IS DISTINCT FROM $1` vào câu `UPDATE`. Bài tập 5 cho bạn đo: lượng WAL giảm từ khoảng 14 MB xuống khoảng 2 KB cho 1000 sản phẩm không đổi.
2. **Giết transaction treo:** `idle_in_transaction_session_timeout` ([MVCC mục 8](./01-mvcc.md#8-transaction-dài--kẻ-thù-thầm-lặng)).
3. **Chừa chỗ cho HOT:** `fillfactor` 80–90 cho bảng hay bị sửa, và đừng index cột hay đổi như `updated_at`.
4. **Giảm FPI:** tăng `max_wal_size`, bật `wal_compression`.
5. **Chữa hậu quả:** `REINDEX INDEX CONCURRENTLY` cho index đã phình.

Để ý thứ tự: bước 1 là **một dòng SQL** trong ứng dụng, giải quyết gần hết. Bước 5 là việc vận hành, chỉ chữa triệu chứng. Hiểu cơ chế là để tìm ra bước 1.

---

## 8. Trade-offs

| Quyết định | Được gì | Trả gì | Khi nào là lựa chọn sai |
| --- | --- | --- | --- |
| Xếp cột theo kích thước | Bảng nhỏ hơn 10–25% | Schema khó đọc hơn | Bảng nhỏ, hoặc phải dựng lại bảng đang chạy |
| `fillfactor` < 100 | HOT update, ít bloat index | Bảng lớn hơn ngay từ đầu, seq scan chậm hơn | Bảng chỉ chèn, không bao giờ sửa |
| Nén `lz4` | Ghi/đọc TOAST nhanh hơn `pglz` | Cần build hỗ trợ lz4 | Gần như không bao giờ sai trên PostgreSQL hiện đại |
| `STORAGE EXTERNAL` | `substr()` trên giá trị lớn rẻ | Tốn đĩa vì không nén | Giá trị luôn được đọc trọn vẹn |
| Khóa `uuid` v4 | Sinh ở mọi nơi, không đoán được | Index to, chèn rải rác, cache kém | Bảng lớn ghi dày; dùng v7 thay thế |
| GIN | Tìm bên trong mảng/JSON/văn bản | Ghi đắt, pending list | Cột vô hướng, hoặc ghi dày đọc thưa |
| GiST | Chồng lấn, gần nhất, `EXCLUDE` | Index to, dựng chậm | So sánh `=`/`<` thông thường |
| BRIN | Index siêu nhỏ cho bảng khổng lồ | Luôn đọc cả dải, cần dữ liệu có thứ tự | Bảng bị `UPDATE` xáo trộn, truy vấn điểm |
| Hash | Nhỏ với khóa dài | Chỉ `=`, không `UNIQUE` | Khóa ngắn, cần khoảng hoặc sắp xếp |
| Bảng `UNLOGGED` | Không ghi WAL, nạp nhanh | Mất sạch sau crash, không có trên replica | Dữ liệu không tái tạo được |
| `max_wal_size` lớn | Ít checkpoint, ít FPI | Crash recovery lâu hơn, `pg_wal` to hơn | Ổ đĩa `pg_wal` nhỏ, RTO rất chặt |
| `synchronous_commit = off` | Commit nhanh gấp nhiều lần | Mất vài trăm ms giao dịch cuối khi crash | Tiền, tồn kho, đơn hàng |

---

## 9. Bài tập

Mọi bài dùng bảng `s4_*`. Số trang và kích thước có thể lệch nhẹ giữa các máy; số liệu không tất định ghi dạng "khoảng".

### Bài 1 — Tính tay một tuple ⭐

Bảng `s4_ex_rows (id bigint, created_at timestamptz, is_paid boolean, qty int)`.

1. Không chạy gì, tính `lp_len` của một hàng (không có NULL) và số hàng tối đa trên một trang. Gợi ý: header 24 byte, `int` căn lề 4, mỗi line pointer 4 byte, độ dài tuple trên trang được làm tròn lên bội số 8.
2. Bạn đề xuất đổi thành `(id, created_at, qty, is_paid)` để "tiết kiệm padding". Dự đoán lại.
3. Kiểm bằng `heap_page_items` sau khi chèn 1000 hàng vào mỗi bảng.

<details><summary>Đáp án</summary>

1. 24 (header) + 8 (`id`) + 8 (`created_at`) = 40; `is_paid` 1 byte → 41; `qty` phải căn lề 4 nên nhảy lên 44, + 4 = **48 byte**. Trên trang: 48 + 4 byte line pointer = 52; (8192 − 24) / 52 = **157 hàng/trang**.
2. 24 + 8 + 8 + 4 + 1 = **45 byte**. Nhưng tuple trên trang được làm tròn lên 48, nên vẫn **157 hàng/trang**. Đổi thứ tự **không tiết kiệm được gì** ở trường hợp này.
3. Máy kiểm chứng: `lp_len` 48 và 45, cả hai bảng 157 hàng ở trang 0.

Bài học: padding chỉ đáng tối ưu khi khoảng trống bị chèn **giữa** các cột 8 byte, như ở thực hành 2.4. Tính trước khi đổi schema.
</details>

### Bài 2 — Đếm chunk TOAST ⭐

Chèn một hàng có `body = (SELECT string_agg(md5(i::text), '') FROM generate_series(1, 313) i)` vào bảng `s4_ex_toast (id int, body text)`. Dự đoán: `octet_length(body)`, `pg_column_size(body)`, số chunk trong bảng TOAST. Rồi kiểm.

<details><summary>Đáp án</summary>

- `octet_length` = 313 × 32 = **10016**.
- `pg_column_size` = **10016**: chuỗi hex MD5 không nén được, giá trị ra kho nguyên trạng.
- Số chunk: 10016 / 1996 = 5,02 → **6 chunk** (5 × 1996 = 9980, chunk cuối 36 byte). Câu kiểm: `SELECT count(*), sum(length(chunk_data)) FROM <bảng toast>` → `6 | 10016`.
</details>

### Bài 3 — Chữa `orders_pkey` phình ⭐⭐

1. Ghi lại kích thước, `leaf_pages`, `avg_leaf_density` của `orders_pkey`.
2. Dự đoán ba con số đó sau `REINDEX`.
3. Chạy `REINDEX INDEX CONCURRENTLY orders_pkey;` rồi kiểm. (An toàn với lab: dữ liệu không đổi, chỉ index được dựng lại.)
4. Viết hai câu giải thích cho một đồng nghiệp: vì sao index phình dù số hàng không đổi, và vì sao `VACUUM` không chữa được.

<details><summary>Đáp án</summary>

1. Khoảng 13 MB, 1640 leaf, ~45% (sau `VACUUM` như ở thực hành 4.5).
2. và 3. Khoảng **6600 kB, 820 leaf, ~90%** (máy kiểm chứng: 6600 kB, 820, 90). 90% chứ không phải 100% vì B-tree dựng với `fillfactor = 90`.
4. Câu `UPDATE` backfill trong seed không HOT được (trang heap đầy 100%) nên mỗi đơn có thêm một entry: 600.000 entry, tách trang liên tục. `VACUUM` xóa entry chết và cho phép **tái sử dụng** chỗ trống trong trang, nhưng không gộp trang, không trả trang cho hệ điều hành. Chỉ dựng lại index mới "nén" được nó.

Câu hỏi mở rộng: trên production, bạn đặt ngưỡng nào để quyết định `REINDEX`? (Gợi ý: so với kích thước của index tươi, và theo dõi xu hướng, đừng chỉ nhìn một lần đo.)
</details>

### Bài 4 — Chỉnh độ sắc của nhãn BRIN ⭐⭐

Trên `s4_orders_by_time`, tạo thêm một BRIN với `WITH (pages_per_range = 16)`. Xóa BRIN mặc định để planner dùng cái mới, rồi chạy lại truy vấn ngày 01/06 của thực hành 5.5.

1. `Heap Blocks: lossy=` đổi từ 128 thành bao nhiêu?
2. `Rows Removed by Index Recheck` đổi thế nào?
3. Index lớn lên bao nhiêu?
4. Khi nào **không** nên giảm `pages_per_range`?

<details><summary>Đáp án</summary>

Máy kiểm chứng:

1. **`lossy=16`**: ngày 01/06 nằm trọn trong một dải 16 trang. (Thử thêm ngày 01/03: `lossy=32`, vì ngày đó vắt qua ranh giới hai dải. Con số luôn là bội của 16.)
2. Từ **10023** xuống **716** hàng phải lọc lại; tổng `shared hit` từ ~130 xuống ~21.
3. **Không lớn thêm**: cả hai đều 24 kB. Số dải tăng 8 lần (từ 29 lên 228), nhưng mỗi nhãn chỉ vài chục byte, vẫn nằm gọn trong mấy trang đầu của index. Phải tới bảng hàng trăm GB thì kích thước BRIN mới đáng bận tâm.
4. Khi truy vấn chủ yếu quét khoảng **rộng** (một tháng, một quý): nhãn mịn không loại thêm được bao nhiêu trang, chỉ làm index to và tốn công tóm tắt. Và khi dữ liệu không có thứ tự vật lý: nhãn mịn cỡ nào cũng vô dụng, như bảng `orders` gốc.
</details>

### Bài 5 — Đo phương án "đừng ghi cái không đổi" ⭐⭐

Dựng `s4_pd5` với 1000 sản phẩm có mô tả khó nén:

```sql
DROP TABLE IF EXISTS s4_pd5;
CREATE TABLE s4_pd5 (id int PRIMARY KEY, price int, description text);
INSERT INTO s4_pd5
SELECT g, 100000, (SELECT string_agg(md5(g::text || i::text), '') FROM generate_series(1, 200) i)
FROM generate_series(1, 1000) g;
VACUUM ANALYZE s4_pd5;
CHECKPOINT;
```

Đo bằng `EXPLAIN (ANALYZE, WAL, COSTS OFF)` theo thứ tự:

1. `UPDATE s4_pd5 SET price = price + 1;` (chạy **hai lần**, lấy lần thứ hai)
2. `UPDATE s4_pd5 SET description = description || '';` (mô phỏng job ghi đè mô tả giống hệt)
3. `UPDATE s4_pd5 SET description = description || '' WHERE description IS DISTINCT FROM description || '';`

Dự đoán thứ tự lượng WAL trước khi chạy. Rồi giải thích vì sao (2) đắt hơn (1) dù cả hai đều sửa 1000 hàng.

<details><summary>Đáp án</summary>

Máy kiểm chứng (số byte dao động theo lúc checkpoint):

| Câu | WAL |
| --- | --- |
| (1) đổi giá, lần 2 | khoảng **220–230 KB**, không FPI |
| (2) ghi đè mô tả | khoảng **14 MB**, ~1000 FPI |
| (3) có điều kiện | khoảng **2 KB**, 0 hàng bị sửa |

(1) rẻ vì phiên bản mới **dùng chung con trỏ TOAST** với bản cũ (thực hành 3.4). (2) dù giá trị giống hệt, `description || ''` tạo ra một giá trị **mới**, nên PostgreSQL ghi lại toàn bộ 6400 byte × 1000 vào bảng TOAST, mỗi byte đều đi qua WAL, cộng ảnh full page của các trang TOAST mới. (3) không hàng nào thỏa điều kiện, nên không có gì để ghi: đó là phương án sửa số 1 ở mục 7.

Trong ứng dụng thật, `$1` từ Node.js cũng là "giá trị mới" y như `description || ''`. Điều kiện `IS DISTINCT FROM` (an toàn cả với `NULL`) là cách rẻ nhất để không trả tiền cho thay đổi không có thật.
</details>

### Bài 6 — Chọn index cho năm truy vấn ⭐

Với mỗi truy vấn, chọn họ index, viết câu `CREATE INDEX`, và nêu **một** điều phải kiểm trước khi tin:

1. `SELECT * FROM orders WHERE customer_id = $1 ORDER BY placed_at DESC LIMIT 20`
2. `SELECT * FROM products WHERE attributes @> '{"brand": "Nike", "size": "42"}'`
3. `SELECT * FROM access_log WHERE logged_at >= now() - interval '1 hour'` (bảng 3 tỉ hàng, chỉ chèn)
4. `SELECT * FROM vouchers WHERE valid_during @> now()` (khoảng thời gian hiệu lực)
5. `SELECT * FROM password_resets WHERE token = $1` (token 64 ký tự hex, chỉ tra bằng)

<details><summary>Đáp án</summary>

1. **B-tree** composite `(customer_id, placed_at DESC)`. Kiểm: plan có `Index Scan` không cần `Sort` không.
2. **GIN** `USING gin (attributes jsonb_path_ops)` (nhỏ hơn `jsonb_ops`, đủ cho `@>`). Kiểm: tần suất ghi bảng `products` và pending list.
3. **BRIN** `USING brin (logged_at)`. Kiểm: `correlation` của `logged_at` trong `pg_stats` gần 1.
4. **GiST** `USING gist (valid_during)`. Kiểm: số voucher chồng lấn tại một thời điểm, nếu rất nhiều thì index lọc kém.
5. **Hash** `USING hash (token)` hợp lý (khóa dài, chỉ `=`); B-tree cũng được. Kiểm: nếu token phải **duy nhất** thì cần B-tree `UNIQUE`, vì Hash không hỗ trợ unique.
</details>

---

## Tự đánh giá

- [ ] Vẽ được bố cục một trang 8KB (header, line pointer, khoảng trống, tuple) và giải thích vì sao `ctid` trỏ vào line pointer chứ không vào byte
- [ ] Đọc được `heap_page_items` và chỉ ra phiên bản cũ, phiên bản mới, chuỗi HOT trên một trang thật
- [ ] Giải thích được vì sao một câu `SELECT` có thể làm trang "bẩn" và sinh WAL
- [ ] Tính tay được kích thước một tuple có padding, và biết khi nào đổi thứ tự cột là phí công
- [ ] Dự đoán được một giá trị `text` sẽ nằm nguyên, bị nén, hay ra kho TOAST, và vì sao `repeat()` là dữ liệu thí nghiệm tồi
- [ ] Giải thích vì sao `SELECT *` trên bảng có cột TOAST đắt, bằng số buffer đo được
- [ ] Đi bộ được từ root xuống leaf của một B-tree bằng `bt_page_items`
- [ ] Giải thích được vì sao `uuid` v4 làm index to và nóng hơn v7 / `bigint`
- [ ] Phát hiện index phình bằng `pgstatindex` và so với một index tươi
- [ ] Giải thích được deduplication và bottom-up deletion, và vì sao một transaction treo vô hiệu hóa bottom-up deletion
- [ ] Chọn đúng GIN / GiST / BRIN / Hash bằng toán tử của truy vấn, và nêu được một trường hợp **không** nên dùng mỗi loại
- [ ] Phát biểu luật WAL và giải thích vì sao nó vừa an toàn vừa nhanh
- [ ] Giải thích được full page write và vì sao checkpoint dày làm WAL **tăng**
- [ ] Đo được WAL của một câu lệnh bằng `EXPLAIN (ANALYZE, WAL)` và đọc được output `pg_waldump`
- [ ] Nói rõ `synchronous_commit = off` mất gì, không mất gì, và áp nó cho từng transaction bằng `SET LOCAL`
- [ ] Kể lại sự cố 3 giờ sáng và đề xuất cách sửa rẻ nhất trước

---

**Tiếp theo:** hết Track 3. Sang [Track 4 · Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md): bạn đã thấy từng byte của một `UPDATE` nằm ở đâu, giờ là lúc xem điều gì xảy ra khi **hai** `UPDATE` cùng nhắm vào một hàng.

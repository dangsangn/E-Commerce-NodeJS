# 02 — Kiến trúc dữ liệu: khi một bảng, một máy, một kiểu database không còn đủ

> Thứ Hai, buổi design review. Ba ticket nằm trên bàn:
>
> 1. **Ops:** "Job xóa đơn cũ hơn 12 tháng chạy 4 tiếng, replica lag 20 phút, autovacuum cày suốt đêm."
> 2. **Product:** "Khách muốn *shop gần tôi trong 2 km* và *sản phẩm tương tự cái này*."
> 3. **Kế toán:** "Báo cáo doanh thu theo danh mục 18 tháng chạy trên DB chính, mỗi lần chạy là checkout chậm."
>
> Rồi một bạn dev giơ tay: *"Hay mình chuyển sang microservices, mỗi service một DB, có Kafka, có Citus, có ClickHouse cho chắc?"*
>
> Module này dạy bạn trả lời câu đó bằng **số đo**, không bằng độ hào hứng. Phần lớn ticket kiểu trên giải được bằng một công cụ nhỏ hơn bạn nghĩ. Một số ít thì thật sự cần công cụ lớn, và bạn cần biết chính xác ngưỡng nào là "thật sự".

**Sau bài này bạn làm được:**

- Partition bảng đơn hàng theo tháng, đọc plan để biết partition nào bị loại **lúc plan** và **lúc chạy**, và chứng minh bằng số rằng `DROP` partition rẻ hơn `DELETE` hàng loạt.
- Chọn distribution key cho sharding bằng một ma trận truy vấn, nhận ra hotspot trước khi nó xảy ra, và nhìn tận mắt Citus định tuyến truy vấn về một shard hay rải ra 32 shard.
- Dựng một star schema nhỏ từ DB thực hành, viết job nạp tăng dần **chạy lại bao nhiêu lần cũng không nhân đôi doanh thu**, và tự chấm bằng đối soát.
- Thử PostGIS, pgvector, TimescaleDB trong container dùng một lần, biết mỗi cái giải bài gì và bẫy ở đâu.
- Nói được khi nào **không** nên dùng database quan hệ, và giải thích CAP/PACELC, saga, event sourcing, CDC bằng ví dụ của chính sàn này.

**Điều kiện:** xong [Vận hành và tuning](../6-operations/02-ops-and-tuning.md) (nhất là mục [Partitioning](../6-operations/02-ops-and-tuning.md#6-partitioning) và [Read replica](../6-operations/02-ops-and-tuning.md#7-read-replica)) · đã đọc [Outbox pattern](../4-transactions/01-transactions-and-concurrency.md#12-outbox-pattern-cho-kafkarabbitmq) · có Docker để chạy container tạm.

**Thời lượng:** ~2 tuần. Mục 2 và 4 là phần gõ nhiều nhất; mục 3, 6, 7 là phần tranh luận nhiều nhất.

---

## Mục lục

0. [Chuẩn bị phòng thí nghiệm](#0-chuẩn-bị-phòng-thí-nghiệm)
1. [Bản đồ: sáu bậc thang](#1-bản-đồ-sáu-bậc-thang)
2. [Partitioning — chia tủ hồ sơ thành ngăn](#2-partitioning--chia-tủ-hồ-sơ-thành-ngăn)
3. [Sharding — khi một máy ghi không kịp](#3-sharding--khi-một-máy-ghi-không-kịp)
4. [OLTP và OLAP — quầy thu ngân và phòng kế toán](#4-oltp-và-olap--quầy-thu-ngân-và-phòng-kế-toán)
5. [Ba extension: bản đồ, ngữ nghĩa, chuỗi thời gian](#5-ba-extension-bản-đồ-ngữ-nghĩa-chuỗi-thời-gian)
6. [Khi nào KHÔNG dùng database quan hệ](#6-khi-nào-không-dùng-database-quan-hệ)
7. [Kiến trúc phân tán: CAP, saga, event sourcing, CDC](#7-kiến-trúc-phân-tán-cap-saga-event-sourcing-cdc)
8. [Trade-offs tổng hợp](#8-trade-offs-tổng-hợp)
9. [Bài tập](#bài-tập)
10. [Tự đánh giá](#tự-đánh-giá)

---

## 0. Chuẩn bị phòng thí nghiệm

Module này **xóa hàng loạt, drop bảng, sửa dữ liệu nguồn**. Đừng làm trên database `lab` mà các track trước đang dùng để tự chấm. Dựng một database riêng, chỉ tốn khoảng 40 giây:

```bash
docker compose exec -T postgres psql -X -U lab -d lab -c "CREATE DATABASE lab_dataarch"
LAB_URL=postgresql://lab:lab@127.0.0.1:5433/lab_dataarch bash docs/database/labs/reset.sh
psql postgresql://lab:lab@127.0.0.1:5433/lab_dataarch
```

→ **Phải thấy:** bảng tự chấm 21 dòng toàn ✅ và dòng `✅ DB sẵn sàng`. · **Ý nghĩa:** bạn có một bản sao 300.000 đơn, 750.000 dòng đơn, phá thoải mái.

Nhắc lại ba đặc điểm dữ liệu sẽ xuất hiện trong đáp số (chi tiết ở [Đặc điểm dữ liệu cần biết](../labs/README.md#đặc-điểm-dữ-liệu-cần-biết)):

- `placed_at` trải từ **2024-01-08** tới **2025-07-01 12:00 UTC**, mọi đơn cùng giờ trong ngày. Server đặt `TimeZone = Etc/UTC`, nên literal `'2025-06-01'` nghĩa là nửa đêm UTC.
- Mỗi shop **đúng 1.500 đơn**; 8 shop hủy 100% đơn.
- 5.474 dòng đơn có `sku_id IS NULL` (sẽ quay lại cắn bạn ở mục 4).

Mục 3, 5 và 7 cần container tạm. Kéo trước image (vài trăm MB mỗi cái) trong lúc đọc:

```bash
docker pull citusdata/citus:latest
docker pull postgis/postgis:18-3.6
docker pull pgvector/pgvector:pg18
docker pull timescale/timescaledb:latest-pg18
```

Trên máy kiểm chứng: Citus 14.2.0 (PostgreSQL 18.4), PostGIS 3.6.4, pgvector 0.8.7, TimescaleDB 2.32.1. Tag `latest` sẽ trôi theo thời gian; con số của bạn có thể lệch nhẹ.

---

## 1. Bản đồ: sáu bậc thang

Trước khi học sáu công cụ, nhớ một hình ảnh: **cái thang**. Mỗi bậc giải được bài lớn hơn bậc dưới, và **cũng đắt hơn bậc dưới** về độ phức tạp vận hành.

```
  6  Hệ phân tán nhiều database (saga, CDC, event sourcing)   ← đắt nhất
  5  Database khác loại cho bài khác loại (Redis, kho cột...)
  4  Extension trong Postgres (PostGIS, pgvector, Timescale)
  3  Tách workload: OLTP một nơi, OLAP một nơi
  2  Sharding: chia dữ liệu ra nhiều máy
  1  Partitioning: chia một bảng thành nhiều bảng con, cùng máy
  0  Index, query tốt, cấu hình đúng, read replica              ← rẻ nhất
```

Thứ tự bậc 2 đến 5 không cố định: bài báo cáo chậm nhảy thẳng lên bậc 3 mà không cần qua bậc 2. Nhưng luật thì cố định:

> **Leo từng bậc. Mỗi lần leo phải có một con số đẩy bạn lên**, và con số đó phải chứng minh bậc dưới đã hết sức.

"Hệ thống sẽ lớn" không phải con số. "Ghi đạt 70% IOPS của máy lớn nhất mà nhà cung cấp cloud bán, tăng 8%/tháng" là con số.

| Câu hỏi đầu tiên | Nếu "có" thì nhìn về |
| --- | --- |
| Có một **khóa thời gian** và bạn **xóa theo khối thời gian**? | Partitioning (mục 2) |
| Một máy **ghi** không kịp, dù đã tối ưu và mua máy to nhất? | Sharding (mục 3) |
| Truy vấn phân tích **đọc triệu hàng** đang làm chậm checkout? | OLAP tách riêng (mục 4) |
| Bài toán có **hình học, vector, chuỗi thời gian**? | Extension (mục 5) |
| Truy cập chủ yếu là **key → value** hoặc **duyệt đồ thị sâu**? | Database khác loại (mục 6) |
| Một nghiệp vụ trải qua **nhiều hệ thống** không chung transaction? | Saga, outbox, CDC (mục 7) |

---

## 2. Partitioning — chia tủ hồ sơ thành ngăn

### Mental model: tủ hồ sơ mười chín ngăn

Hình dung kế toán giữ hóa đơn trong **một thùng carton khổng lồ**. Muốn tìm hóa đơn tháng 6? Lục cả thùng. Muốn hủy hóa đơn năm 2024? Nhặt từng tờ ra, mỗi tờ ghi vào sổ "đã hủy", rồi thùng vẫn to y như cũ vì giấy vụn còn nằm đó.

Partitioning là thay thùng carton bằng **tủ hồ sơ có ngăn theo tháng**:

- Tìm hóa đơn tháng 6 → kéo đúng ngăn tháng 6. Đó là **partition pruning**.
- Hủy hóa đơn năm 2024 → rút nguyên 12 ngăn ra, vứt. Đó là **`DROP`/`DETACH` partition**.
- Hóa đơn mới vào ngăn nào là do **khóa partition** (ở đây là `placed_at`) quyết định, không phải do bạn.

Với ứng dụng, tủ vẫn là **một bảng**: `INSERT INTO orders_p`, `SELECT FROM orders_p`. Postgres tự đưa hàng vào ngăn và tự chọn ngăn để đọc.

> **Câu chốt:** partitioning **không** làm truy vấn nhanh hơn một index tốt. Nó làm **việc vứt dữ liệu** và **việc bảo trì từng phần** rẻ đi. Ai bán partitioning như thuốc tăng tốc là đang bán sai thuốc.

### Ba kiểu chia

| Kiểu | Chia theo | Ví dụ ở sàn | Dùng khi |
| --- | --- | --- | --- |
| `RANGE` | Khoảng giá trị liên tục | `placed_at` theo tháng | Dữ liệu có tuổi, xóa theo tuổi. **Chiếm 90% ca thật** |
| `LIST` | Tập giá trị rời rạc | `status`: đơn đang mở / đã đóng | Vài nhóm rõ ràng, truy vấn luôn lọc theo nhóm |
| `HASH` | `hash(key) % N` | `shop_id` chia 4 phần | Muốn chia đều mà không có trục tự nhiên. Hay dùng để **mô phỏng shard** (mục 3) |

### Dựng bản sao orders có partition

**⏸️ THỰC HÀNH 2.1** — Đoán trước: câu `CREATE TABLE` đầu tiên (PK chỉ có `id`) có chạy không?

```sql
-- Dọn mọi thứ của mục 2 và 3 (chạy lại khối này bất cứ lúc nào muốn làm lại từ đầu)
DO $$
DECLARE t text;
BEGIN
  FOR t IN SELECT tablename FROM pg_tables
           WHERE schemaname = 'public' AND tablename ~ '^orders_(p|flat|h|l)' LOOP
    EXECUTE format('DROP TABLE IF EXISTS %I CASCADE', t);
  END LOOP;
END $$;

-- Thử 1: PK chỉ theo id, như bảng orders gốc
CREATE TABLE orders_p (LIKE orders INCLUDING DEFAULTS, PRIMARY KEY (id))
  PARTITION BY RANGE (placed_at);

-- Thử 2: PK chứa cả khóa partition
CREATE TABLE orders_p (LIKE orders INCLUDING DEFAULTS, PRIMARY KEY (id, placed_at))
  PARTITION BY RANGE (placed_at);

-- 21 ngăn: 2024-01 → 2025-09 (hai tháng cuối là "tạo trước" cho tương lai)
DO $$
DECLARE m date;
BEGIN
  FOR m IN SELECT generate_series(date '2024-01-01', date '2025-09-01', interval '1 month')::date LOOP
    EXECUTE format(
      'CREATE TABLE %I PARTITION OF orders_p FOR VALUES FROM (%L) TO (%L)',
      'orders_p_' || to_char(m, 'YYYY_MM'), m, (m + interval '1 month')::date);
  END LOOP;
END $$;

INSERT INTO orders_p SELECT * FROM orders;

-- Bảng đối chứng: cùng dữ liệu, không partition
CREATE TABLE orders_flat AS SELECT * FROM orders;
ALTER TABLE orders_flat ADD PRIMARY KEY (id);
CREATE INDEX ON orders_flat (placed_at);
CREATE INDEX ON orders_p (placed_at);       -- tạo trên bảng cha = tự tạo trên mọi ngăn
VACUUM ANALYZE orders_p, orders_flat;

SELECT tableoid::regclass AS ngan, count(*) FROM orders_p GROUP BY 1 ORDER BY 1;
```

→ **Phải thấy:** Thử 1 báo lỗi `unique constraint on partitioned table must include all partitioning columns` · `PRIMARY KEY constraint on table "orders_p" lacks column "placed_at"`. Thử 2 chạy được. Truy vấn cuối in 19 ngăn có dữ liệu: `orders_p_2024_01` có 13.248 đơn (tháng bắt đầu từ ngày 8), các tháng giữa khoảng 15.500–17.500, `orders_p_2025_07` chỉ 266 đơn (đúng một ngày). Hai ngăn `2025_08`, `2025_09` rỗng nên không xuất hiện. · **Ý nghĩa:** Postgres chỉ kiểm được tính duy nhất **bên trong từng ngăn**. Muốn nó đảm bảo `id` không trùng toàn bảng, `id` phải đi kèm khóa partition, để hai hàng trùng `(id, placed_at)` chắc chắn rơi vào cùng ngăn.

`tableoid::regclass` là mẹo đáng thuộc: cột hệ thống cho biết hàng đang nằm ở bảng vật lý nào.

### Pruning lúc plan: planner loại ngăn trước khi chạy

**⏸️ THỰC HÀNH 2.2** — Đoán trước: mỗi câu dưới quét bao nhiêu ngăn trong 21 ngăn?

```sql
EXPLAIN (COSTS OFF) SELECT count(*) FROM orders_p
WHERE placed_at >= '2025-06-01' AND placed_at < '2025-07-01';

EXPLAIN (COSTS OFF) SELECT count(*) FROM orders_p
WHERE date_trunc('month', placed_at) = '2025-06-01';

EXPLAIN (COSTS OFF) SELECT count(*) FROM orders_p WHERE shop_id = 2;
```

→ **Phải thấy:** câu 1 chỉ có **một** dòng `Index Only Scan ... on orders_p_2025_06`. Câu 2 và câu 3 có `Parallel Append` với **đủ 21 ngăn**, kể cả hai ngăn tương lai rỗng. · **Ý nghĩa:** planner chỉ loại được ngăn khi điều kiện so sánh **trực tiếp cột khóa** với một giá trị nó biết. Bọc cột trong hàm (`date_trunc`, `::date`) là bịt mắt planner. Không lọc theo khóa thì partition còn chậm hơn bảng thường, vì phải mở 21 bảng thay vì một.

> **Luật nửa mở:** luôn viết `>= đầu AND < cuối`. `BETWEEN '2025-03-01' AND '2025-04-01'` bao gồm cả nửa đêm 1/4, nên kéo thêm ngăn tháng 4 vào. Bài tập 2 sẽ bắt bạn tự thấy.

### Pruning lúc chạy: khi giá trị chưa biết lúc lập plan

Có hai trường hợp planner **không biết giá trị** lúc lập kế hoạch: tham số của prepared statement (ORM của bạn dùng cái này suốt) và giá trị lấy từ subquery. Postgres vẫn loại được ngăn, nhưng **lúc executor chạy**.

**⏸️ THỰC HÀNH 2.3**

```sql
-- Ép plan chung (generic) để giả lập driver Node.js dùng prepared statement lâu dài
SET plan_cache_mode = force_generic_plan;
PREPARE thang(timestamptz) AS
  SELECT count(*) FROM orders_p WHERE placed_at >= $1 AND placed_at < $1 + interval '1 month';
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF) EXECUTE thang('2025-06-01');
DEALLOCATE thang;
RESET plan_cache_mode;

-- Giá trị từ subquery
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF)
SELECT count(*) FROM orders_p
WHERE placed_at >= (SELECT max(placed_at) FROM orders_flat) - interval '7 days';

-- Hôm nay là ngày nào?
EXPLAIN (COSTS OFF) SELECT count(*) FROM orders_p WHERE placed_at >= now() - interval '30 days';
```

→ **Phải thấy:**
- Câu 1: `Subplans Removed: 20` và chỉ một ngăn `orders_p_2025_06` với `actual rows=16369`. Ngăn bị loại **lúc khởi động executor**, nên plan không còn nhắc tới chúng.
- Câu 2: đủ 21 dòng ngăn, nhưng 2024-01 tới 2025-05 ghi **`(never executed)`**; chỉ `2025_06` (3.783 hàng), `2025_07` (266 hàng) và hai ngăn tương lai thật sự chạy. Ngăn bị loại **giữa lúc chạy**, sau khi subquery trả về giá trị.
- Câu 3: `Subplans Removed: 21`. Không ngăn nào được quét.

· **Ý nghĩa:** pruning có ba thời điểm: lúc plan (literal), lúc khởi động executor (tham số, `now()`), và giữa lúc chạy (giá trị từ subquery hoặc vòng nested loop). Câu 3 là trò đùa của dữ liệu lab: `now()` là năm 2026 còn đơn cuối là 2025-07-01, nên "30 ngày gần đây" không có ngăn nào. Ở production, đó lại là tín hiệu tốt: truy vấn "gần đây" chỉ đụng một hai ngăn mới nhất.

### Thí nghiệm chính: DELETE hàng loạt vs DROP ngăn

Đây là lý do thật để partition. Ticket số 1 của Ops nằm ở đây.

**⏸️ THỰC HÀNH 2.4** — Chính sách mới: "chỉ giữ đơn từ 2025-01-01". Đoán trước: `DELETE` 2/3 bảng tốn bao nhiêu WAL, và bảng nhỏ đi bao nhiêu sau `VACUUM`?

```sql
-- Phía A: bảng thường, xóa từng hàng
SELECT count(*) AS se_xoa FROM orders_flat WHERE placed_at < '2025-01-01';
SELECT pg_size_pretty(pg_total_relation_size('orders_flat')) AS flat_truoc;
SELECT pg_current_wal_lsn() AS lsn0 \gset
\timing on
DELETE FROM orders_flat WHERE placed_at < '2025-01-01';
\timing off
SELECT pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), :'lsn0')) AS wal_delete;
SELECT pg_stat_force_next_flush();
SELECT n_dead_tup FROM pg_stat_user_tables WHERE relname = 'orders_flat';
VACUUM orders_flat;
SELECT pg_size_pretty(pg_total_relation_size('orders_flat')) AS flat_sau_vacuum;

-- Phía B: bảng partition, vứt 12 ngăn năm 2024
SELECT pg_size_pretty(sum(pg_total_relation_size(inhrelid))) AS part_truoc
FROM pg_inherits WHERE inhparent = 'orders_p'::regclass;
SELECT pg_current_wal_lsn() AS lsn1 \gset
\timing on
DO $$
DECLARE p text;
BEGIN
  FOR p IN SELECT c.relname FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
           WHERE i.inhparent = 'orders_p'::regclass AND c.relname < 'orders_p_2025_01' LOOP
    EXECUTE format('DROP TABLE %I', p);
  END LOOP;
END $$;
\timing off
SELECT pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), :'lsn1')) AS wal_drop;
SELECT pg_size_pretty(sum(pg_total_relation_size(inhrelid))) AS part_sau
FROM pg_inherits WHERE inhparent = 'orders_p'::regclass;
SELECT (SELECT count(*) FROM orders_flat) AS flat_con, (SELECT count(*) FROM orders_p) AS part_con;
```

→ **Phải thấy** (bốn lần chạy trên máy kiểm chứng):

| Chỉ số | `DELETE` 199.678 hàng | `DROP` 12 ngăn |
| --- | --- | --- |
| Thời gian | 90–250 ms | 13–35 ms |
| WAL sinh ra | 11–16 MB | 0,2–1,5 MB (phần lớn là nhiễu nền) |
| Dead tuple để lại | **199.678** | 0 |
| Kích thước sau khi dọn | **37 MB → 37 MB** (sau cả `VACUUM`) | 43 MB → 15 MB, ngay lập tức |
| Số hàng còn lại | 100.322 | 100.322 |

· **Ý nghĩa:** hai bên cho **cùng kết quả logic**, nhưng cái giá khác nhau về bản chất. `DELETE` là việc **tỷ lệ với số hàng**: mỗi hàng một bản ghi WAL (replica phải phát lại từng cái, nên mới có lag 20 phút), một dead tuple chờ vacuum, và `VACUUM` thường chỉ đánh dấu chỗ trống để **tái dùng** chứ không trả đĩa cho hệ điều hành. `DROP` là việc **tỷ lệ với số file**: xóa vài file, ghi vài bản ghi catalog.

Ở 300 nghìn hàng, cả hai đều nhanh nên tỷ lệ thời gian chỉ khoảng 5–10 lần. Nhân dữ liệu lên 50 triệu hàng: `DELETE` lên hàng giờ và hàng GB WAL, còn `DROP` vẫn là vài chục mili giây. Đó là đường cong bạn trình bày trong design review, không phải con số tuyệt đối.

> **Câu chốt:** `DELETE` là **xé từng tờ** hóa đơn. `DROP` partition là **vứt cả ngăn kéo**. Khi chính sách lưu trữ là "giữ N tháng", hãy thiết kế để được vứt ngăn kéo.

### Bảo trì: ba việc định kỳ và hai cái bẫy

Bảng partition là bảng **cần chăm**. Ba việc phải chạy theo lịch:

1. **Tạo trước** ngăn cho các tháng tới. Quên tạo → `INSERT` của đơn mới **lỗi**, checkout sập lúc 0 giờ ngày mùng 1. Thường tạo trước 2–3 tháng.
2. **Tách ngăn cũ** bằng `DETACH PARTITION ... CONCURRENTLY`: ngăn rời khỏi bảng cha nhưng **vẫn còn là bảng thường**, để bạn dump ra kho lưu trữ trước khi drop.
3. **Drop** sau khi đã lưu trữ và kiểm đếm.

Dùng `pg_partman` hoặc một job cron gọi procedure (Bài tập 1) là đủ. Hai cái bẫy:

**⏸️ THỰC HÀNH 2.5** — Chạy lại khối THỰC HÀNH 2.1 để có đủ 21 ngăn, rồi:

```sql
-- Tách ngăn không khóa người đọc/ghi lâu
ALTER TABLE orders_p DETACH PARTITION orders_p_2024_01 CONCURRENTLY;
SELECT count(*) AS van_con_nguyen FROM orders_p_2024_01;
SELECT count(*) AS orders_p_con FROM orders_p;

-- Bẫy 1: CONCURRENTLY không chạy trong transaction
BEGIN;
ALTER TABLE orders_p DETACH PARTITION orders_p_2024_02 CONCURRENTLY;
ROLLBACK;

-- Bẫy 2: ngăn DEFAULT "hứng hộ" dữ liệu lạc
CREATE TABLE orders_p_default PARTITION OF orders_p DEFAULT;
INSERT INTO orders_p
SELECT id + 1000000, 'X' || id, customer_id, shop_id, status, total_amount, '2025-10-15'
FROM orders WHERE id <= 3;
SELECT tableoid::regclass, count(*) FROM orders_p WHERE placed_at >= '2025-10-01' GROUP BY 1;
CREATE TABLE orders_p_2025_10 PARTITION OF orders_p
  FOR VALUES FROM ('2025-10-01') TO ('2025-11-01');
ALTER TABLE orders_p DETACH PARTITION orders_p_2024_02 CONCURRENTLY;

-- Dọn
DROP TABLE orders_p_default, orders_p_2024_01;
```

→ **Phải thấy:** `DETACH ... CONCURRENTLY` xong, `orders_p_2024_01` vẫn đếm được **13.248** hàng, còn `orders_p` còn **286.752**. Trong `BEGIN` báo `cannot run inside a transaction block`. Ba đơn tháng 10 rơi vào `orders_p_default`. Tạo ngăn tháng 10 lúc này báo `updated partition constraint for default partition "orders_p_default" would be violated by some row`, và `DETACH CONCURRENTLY` báo `cannot detach partitions concurrently when a default partition exists`. · **Ý nghĩa:** ngăn `DEFAULT` nghe như lưới an toàn nhưng là **cái bẫy kép**: nó che lỗi "quên tạo ngăn", rồi khi bạn tạo ngăn đúng thì bị chặn vì dữ liệu lạc đang nằm trong default, và nó vô hiệu hóa đường tách ngăn không khóa. Ưu tiên tạo trước ngăn và **cảnh báo khi còn ít hơn 2 ngăn tương lai**, thay vì dựa vào default.

`DETACH` thường (không `CONCURRENTLY`) cần khóa `ACCESS EXCLUSIVE` trên bảng cha, tức là chặn cả `SELECT`. Tệ hơn, nó xếp hàng chờ mọi truy vấn đang chạy, và mọi truy vấn tới sau phải xếp hàng sau nó. Xem lại cảnh đó ở [Hàng đợi khóa](../4-transactions/02-locks-and-deadlocks.md#4-hàng-đợi-khóa-một-alter-làm-kẹt-cả-cửa-hàng).

### Giới hạn khóa: PK, UNIQUE, FK

Bạn đã thấy lỗi PK. Còn hai hệ quả lan rộng hơn:

- **`UNIQUE (order_number)` không còn tạo được** trên `orders_p` (cùng lỗi, thiếu `placed_at`). Mã đơn phải duy nhất toàn sàn thì làm sao? Ba lựa chọn: sinh mã chứa thời gian (`20250615-000123`) để duy nhất theo cấu trúc; giữ một bảng nhỏ không partition `order_numbers(order_number PRIMARY KEY)` để `INSERT` cùng transaction; hoặc chấp nhận unique theo `(order_number, placed_at)` nếu nghiệp vụ cho phép.
- **FK trỏ tới bảng partition** phải trỏ tới đủ cột của PK. `order_items` muốn tham chiếu `orders_p` thì phải mang thêm `placed_at`. Đó là lý do [Vận hành và tuning](../6-operations/02-ops-and-tuning.md#khi-nào-partition--và-khi-nào-không) khuyên bắt đầu từ bảng **không ai trỏ tới**: token, log, outbox, sự kiện vận chuyển.

### Khi nào partition, khi nào không

| Nên partition khi | Đừng partition khi |
| --- | --- |
| Có chính sách lưu trữ theo thời gian (giữ 12 tháng, 90 ngày...) | Bảng vài GB, truy vấn đã nhanh nhờ index |
| Hầu hết truy vấn lọc theo khóa partition | Truy vấn chính lọc theo cột khác (shop, khách) |
| Bảng append-only: log, sự kiện, token đã dùng | Nhiều bảng khác có FK trỏ vào |
| Muốn `VACUUM`/`REINDEX` từng phần nhỏ | Bạn chưa có job tạo ngăn và cảnh báo |
| Bảng tăng đều, tương lai thấy rõ | Muốn "cho nhanh" mà chưa đo |

---

## 3. Sharding — khi một máy ghi không kịp

### Mental model: chuỗi cửa hàng, mỗi chi nhánh một sổ

Partitioning chia ngăn **trong một tủ**. Sharding là **mở thêm chi nhánh**: mỗi chi nhánh là một máy Postgres riêng, giữ sổ của một phần khách. Để biết đơn nằm ở chi nhánh nào, mọi người phải đồng ý một **địa chỉ giao hàng**: **distribution key** (khóa phân phối).

- Hỏi "đơn của shop 42" khi chia theo `shop_id` → gọi đúng một chi nhánh. **Router query**, rẻ.
- Hỏi "đơn có id 12345" khi không biết shop → gọi **tất cả** chi nhánh, chờ đứa chậm nhất. **Scatter/gather**, đắt.
- Một shop siêu to bán gấp 100 lần shop khác → chi nhánh giữ nó **cháy**, các chi nhánh khác ngồi chơi. **Hotspot**.

Sharding giải đúng một bài: **một máy không ghi kịp** (hoặc không chứa nổi). Đọc chậm? Dùng read replica. Báo cáo chậm? Tách OLAP. Sharding là dao mổ, dùng sai bệnh là để lại sẹo.

> **Câu chốt:** chọn distribution key là chọn **câu hỏi nào được trả lời rẻ** trong mười năm tới. Đổi key về sau giống chuyển nhà cho cả thành phố.

### Thử với HASH partition trên DB lab

Chưa cần Citus, `PARTITION BY HASH` đủ để thấy định tuyến và phân bố. Coi mỗi ngăn là một "shard".

**⏸️ THỰC HÀNH 3.1** — Đoán trước: 200 shop, mỗi shop đúng 1.500 đơn, chia vào 4 shard theo `hash(shop_id)`. Các shard có đều nhau không?

```sql
CREATE TABLE orders_h (LIKE orders) PARTITION BY HASH (shop_id);
CREATE TABLE orders_h0 PARTITION OF orders_h FOR VALUES WITH (MODULUS 4, REMAINDER 0);
CREATE TABLE orders_h1 PARTITION OF orders_h FOR VALUES WITH (MODULUS 4, REMAINDER 1);
CREATE TABLE orders_h2 PARTITION OF orders_h FOR VALUES WITH (MODULUS 4, REMAINDER 2);
CREATE TABLE orders_h3 PARTITION OF orders_h FOR VALUES WITH (MODULUS 4, REMAINDER 3);
INSERT INTO orders_h SELECT * FROM orders;
ANALYZE orders_h;

SELECT tableoid::regclass AS shard, count(*) AS don, count(DISTINCT shop_id) AS so_shop,
       count(*) FILTER (WHERE status = 'cancelled') AS don_huy
FROM orders_h GROUP BY 1 ORDER BY 1;

EXPLAIN (COSTS OFF) SELECT count(*) FROM orders_h WHERE shop_id = 42;
EXPLAIN (COSTS OFF) SELECT * FROM orders_h WHERE id = 12345;
```

→ **Phải thấy:**

| shard | đơn | số shop | đơn hủy |
| --- | --- | --- | --- |
| `orders_h0` | 85.500 | 57 | 7.500 |
| `orders_h1` | 76.500 | 51 | 1.500 |
| `orders_h2` | 84.000 | 56 | 3.000 |
| `orders_h3` | 54.000 | 36 | 0 |

`shop_id = 42` chỉ quét `orders_h2`; `id = 12345` quét cả 4. · **Ý nghĩa:** dù mọi shop bằng nhau, shard lớn nhất gấp **1,58 lần** shard nhỏ nhất, vì 200 khóa băm vào 4 thùng thì không bao giờ chia đều hoàn hảo. Đó là lý do hệ sharding thật dùng **nhiều shard hơn số máy** (Citus mặc định 32 shard) rồi xếp shard lên máy: nhiều thùng nhỏ thì dễ cân hơn ít thùng to. Cột `don_huy` còn cho thấy dữ liệu "nóng" theo nghiệp vụ (8 shop hủy 100%) cũng dồn lệch theo shard.

### Citus thật: định tuyến, co-location, hotspot

Citus là extension biến Postgres thành cụm: một **coordinator** nhận SQL, nhiều **worker** giữ shard. Chạy một node (coordinator kiêm worker) là đủ để nhìn plan.

```bash
docker run -d --name pg_citus -e POSTGRES_PASSWORD=x citusdata/citus:latest
docker exec -it pg_citus psql -U postgres
```

**⏸️ THỰC HÀNH 3.2** — Ý đồ thiết kế: chia `orders` và `order_items` theo `shop_id`, và **đặt chúng cạnh nhau** (co-locate).

```sql
CREATE TABLE orders (
  shop_id bigint NOT NULL, id bigint NOT NULL, customer_id bigint NOT NULL,
  total_amount numeric(12,2) NOT NULL, placed_at timestamptz NOT NULL,
  PRIMARY KEY (shop_id, id));
CREATE TABLE order_items (
  shop_id bigint NOT NULL, order_id bigint NOT NULL, id bigint NOT NULL,
  sku_id bigint, quantity int NOT NULL, line_total numeric(12,2) NOT NULL,
  PRIMARY KEY (shop_id, id));
SELECT create_distributed_table('orders', 'shop_id');
SELECT create_distributed_table('order_items', 'shop_id', colocate_with => 'orders');

INSERT INTO orders
SELECT 1 + g % 200, g, 1 + g % 50000, 100000,
       timestamptz '2025-07-01 12:00+00' - (g % 541) * interval '1 day'
FROM generate_series(1, 300000) g;
INSERT INTO order_items SELECT o.shop_id, o.id, o.id * 10 + k, k, 1, 40000
FROM orders o, generate_series(1, 2) k;

EXPLAIN (COSTS OFF) SELECT count(*) FROM orders WHERE shop_id = 42;
EXPLAIN (COSTS OFF) SELECT * FROM orders WHERE id = 12345;
EXPLAIN (COSTS OFF)
SELECT o.id, sum(i.line_total) FROM orders o
JOIN order_items i ON i.shop_id = o.shop_id AND i.order_id = o.id
WHERE o.shop_id = 42 GROUP BY o.id;

ALTER TABLE orders ADD COLUMN order_number text;
CREATE UNIQUE INDEX ON orders (order_number);
```

→ **Phải thấy:** câu theo shop: `Custom Scan (Citus Adaptive)` · **`Task Count: 1`**. Câu theo `id`: **`Task Count: 32`** (`Tasks Shown: One of 32`). Câu JOIN: `Task Count: 1`, bên trong là một `Hash Join` bình thường giữa `orders_1020xx` và `order_items_1020xx` trên **cùng node**. Câu tạo unique index báo `creating unique indexes on non-partition columns is currently unsupported`. · **Ý nghĩa:** ba bài học trong một màn hình. (1) Có key trong `WHERE` thì một shard trả lời; thiếu key thì cả cụm phải dậy. (2) Hai bảng cùng key và co-locate thì JOIN xảy ra **cục bộ** như Postgres thường. (3) Ràng buộc toàn cục không chứa key thì cụm không đảm bảo được, giống hệt giới hạn UNIQUE của partition ở mục 2.

Để ý: `order_items` của lab **không có cột `shop_id`**. Muốn co-locate, bạn phải **phi chuẩn hóa** key vào bảng con. Đó là cái giá đầu tiên của sharding, trả trước khi viết dòng code nào.

**⏸️ THỰC HÀNH 3.3** — Nếu chia `order_items` theo `order_id` thì sao? Và nếu có một shop siêu to?

```sql
CREATE TABLE items_by_order (order_id bigint NOT NULL, id bigint NOT NULL, line_total numeric(12,2));
SELECT create_distributed_table('items_by_order', 'order_id', colocate_with => 'none');
INSERT INTO items_by_order SELECT order_id, id, line_total FROM order_items;

SELECT o.id, sum(i.line_total) FROM orders o
JOIN items_by_order i ON i.order_id = o.id
WHERE o.shop_id = 42 GROUP BY o.id LIMIT 1;

SET citus.enable_repartition_joins = on;
EXPLAIN (COSTS OFF) SELECT o.id, sum(i.line_total) FROM orders o
JOIN items_by_order i ON i.order_id = o.id
WHERE o.shop_id = 42 GROUP BY o.id;
RESET citus.enable_repartition_joins;

-- Shop 7 lên livestream, bán thêm 200.000 đơn
INSERT INTO orders (shop_id, id, customer_id, total_amount, placed_at)
SELECT 7, 1000000 + g, 1 + g % 50000, 100000, '2025-07-01' FROM generate_series(1, 200000) g;
SELECT shard_name, pg_size_pretty(shard_size) FROM citus_shards
WHERE table_name = 'orders'::regclass ORDER BY shard_size DESC LIMIT 3;
SELECT pg_size_pretty(percentile_disc(0.5) WITHIN GROUP (ORDER BY shard_size)) AS trung_vi
FROM citus_shards WHERE table_name = 'orders'::regclass;
```

→ **Phải thấy:** JOIN báo `the query contains a join that requires repartitioning` kèm gợi ý bật `citus.enable_repartition_joins`. Bật lên thì plan có hai `MapMergeJob`, một cái `Map Task Count: 32`: dữ liệu bị **xáo qua mạng** giữa các node. Sau livestream, shard lớn nhất khoảng **21 MB**, shard thứ hai khoảng **2 MB**, trung vị khoảng **950 kB**: một shard to gấp khoảng 22 lần trung vị. · **Ý nghĩa:** chọn key sai thì JOIN phổ biến nhất biến thành cuộc di cư dữ liệu. Và hash đều đến đâu cũng không cứu được khi **một giá trị key** to bất thường: mọi hàng của shop 7 có cùng hash, nên cùng một shard. Shard đó nằm trên một máy, máy đó thành nút cổ chai cho cả sàn.

Xong thì dọn: `docker rm -f pg_citus`.

### Chọn distribution key bằng ma trận truy vấn

Đừng chọn key bằng trực giác. Liệt kê truy vấn **quan trọng nhất theo tần suất và độ nhạy độ trễ**, rồi đánh dấu key nào **có sẵn trong request**:

| Truy vấn | Tần suất | Có `shop_id`? | Có `customer_id`? | Shard theo shop | Shard theo khách |
| --- | --- | --- | --- | --- | --- |
| Shop xem danh sách đơn của mình | Rất cao | ✅ | ❌ | 1 shard | **Mọi shard** |
| Khách xem lịch sử đơn | Rất cao | ❌ | ✅ | **Mọi shard** | 1 shard |
| Checkout giỏ có hàng của 3 shop | Cao | ✅ (3 giá trị) | ✅ | 3 shard, **transaction phân tán** | 1 shard |
| Tra đơn theo mã từ link email | Trung bình | ❌ | ❌ | Mọi shard | Mọi shard |
| Doanh thu toàn sàn theo ngày | Thấp | ❌ | ❌ | Mọi shard (chấp nhận, hoặc đẩy sang OLAP) | Mọi shard |

Không key nào thắng mọi dòng. Cách thoát phổ biến:

- **Nhúng key vào ID**: mã đơn `S042-20250615-000123` mang sẵn shop, nên tra theo mã cũng định tuyến được.
- **Bảng tra cứu nhỏ** `order_id → shop_id` (hoặc bảng *reference* nhân bản ra mọi node trong Citus).
- **Bản sao đọc theo trục khác**: lịch sử đơn của khách là một read model riêng, nạp qua CDC (mục 7), xem thêm [CQRS — cái thang bốn bậc](../7-application/02-data-access-architecture.md#12-cqrs--cái-thang-bốn-bậc).
- **Tách đơn theo shop ngay khi checkout**: một giỏ 3 shop sinh 3 đơn con. Sàn thương mại điện tử thật cũng làm vậy, vì mỗi shop giao hàng riêng. Transaction phân tán biến mất vì nghiệp vụ vốn đã chia theo shop.

### Hotspot: phòng trước hơn chữa

| Triệu chứng | Nguyên nhân | Cách xử lý |
| --- | --- | --- |
| Một shard to gấp chục lần | Một giá trị key quá lớn (shop livestream, tenant doanh nghiệp) | Tách tenant lớn ra shard/node riêng (Citus: `isolate_tenant_to_new_shard`); hoặc key ghép `(shop_id, bucket)` |
| Mọi ghi dồn vào shard mới nhất | Key tăng đơn điệu (timestamp, ID tuần tự) trong range sharding | Dùng hash, không dùng range cho key tăng dần |
| Lệch nhẹ 1,5 lần | Ít khóa, ít shard | Nhiều shard hơn số node, rebalance |

### Trước khi shard, kiểm đủ năm việc

1. Index và truy vấn đã tối ưu? (track [Performance](../5-performance/01-indexing-and-explain.md))
2. Đọc đã chuyển sang replica chưa?
3. Dữ liệu cũ đã partition và vứt bỏ chưa?
4. Đã nâng lên máy to nhất hợp lý chưa? Một máy 64 vCPU, NVMe, vài trăm GB RAM chạy được những hệ thống rất lớn.
5. Báo cáo đã tách khỏi DB chính chưa?

Năm câu đều "rồi" mà ghi vẫn nghẽn: lúc đó mới mở cuộc họp sharding.

---

## 4. OLTP và OLAP — quầy thu ngân và phòng kế toán

### Mental model

**Quầy thu ngân (OLTP)** phục vụ từng khách: đọc vài hàng, ghi vài hàng, phải nhanh từng mili giây và không bao giờ sai tiền. Schema chuẩn hóa để mỗi sự thật nằm đúng một chỗ.

**Phòng kế toán (OLAP)** cuối tháng ôm cả chồng hóa đơn: đọc hàng triệu hàng, chỉ vài cột, gom theo ngày, shop, danh mục. Không cần từng mili giây, nhưng cần **trả lời được câu hỏi bất chợt** mà không làm phiền thu ngân.

Ticket số 3 của kế toán là chuyện phòng kế toán đang **đứng chen ở quầy thu ngân**. Cách sửa không phải mua quầy to hơn, mà là cho kế toán một phòng riêng với bản sao hóa đơn được sắp lại cho dễ cộng.

| | OLTP | OLAP |
| --- | --- | --- |
| Mỗi truy vấn đụng | Vài hàng | Hàng triệu hàng |
| Mẫu truy cập | Theo khóa, ghi nhiều | Quét, gom, lọc theo chiều |
| Schema | Chuẩn hóa (3NF) | Star schema, phi chuẩn hóa có chủ đích |
| Độ tươi | Tức thời | Vài phút tới một ngày là bình thường |
| Lưu trữ tối ưu | Theo hàng (heap Postgres) | Theo cột (ClickHouse, BigQuery, DuckDB...) |

### Star schema: một ngôi sao, một câu hỏi

```
               dim_date
            (ngày, tháng, năm,
             thứ trong tuần)
                   │
  dim_shop ──── fact_sales ──── dim_product
 (tên, TP)    (1 dòng = 1 dòng   (tên, danh mục)
               đơn đã giao:
               số lượng, tiền)
```

- **Fact** là các **sự kiện đo đếm được**: số lượng, doanh thu. Bảng dài, hẹp.
- **Dimension** là **ngữ cảnh** để lọc và gom: ngày, shop, sản phẩm. Bảng ngắn, rộng, đầy chữ.
- **Grain** là câu trả lời cho "một dòng fact là gì?". Viết thành một câu trước khi viết SQL: *"Một dòng `fact_sales` là một dòng đơn của một đơn đã giao."* Grain sai thì mọi con số sau đó sai mà nhìn vẫn hợp lý. Đó là lỗi đắt nhất trong kho dữ liệu.

> **Câu chốt:** **chốt grain trước, cộng tiền sau.** Hai dòng fact khác grain đặt cạnh nhau là công thức nhân đôi doanh thu.

### Dựng kho nhỏ từ DB lab

Chúng ta mô phỏng: `dw.src_orders`, `dw.src_items` là **bản sao nguồn** (ở đời thật là replica hoặc luồng CDC), để mình sửa nguồn thoải mái mà không đụng bảng gốc.

**⏸️ THỰC HÀNH 4.1** — nguồn và dimension:

```sql
DROP SCHEMA IF EXISTS dw CASCADE;
CREATE SCHEMA dw;

CREATE TABLE dw.src_orders AS SELECT * FROM orders;
CREATE TABLE dw.src_items (LIKE order_items INCLUDING GENERATED);
INSERT INTO dw.src_items (id, order_id, sku_id, product_name, unit_price, quantity)
SELECT id, order_id, sku_id, product_name, unit_price, quantity FROM order_items;

CREATE TABLE dw.dim_date AS
SELECT to_char(d, 'YYYYMMDD')::int AS date_key,
       d::date                     AS full_date,
       extract(year FROM d)::int   AS year,
       extract(month FROM d)::int  AS month,
       extract(isodow FROM d)::int AS iso_dow
FROM generate_series(date '2024-01-01', date '2025-12-31', interval '1 day') AS d;
ALTER TABLE dw.dim_date ADD PRIMARY KEY (date_key);

CREATE TABLE dw.dim_shop AS SELECT id AS shop_key, name, city FROM shops;
ALTER TABLE dw.dim_shop ADD PRIMARY KEY (shop_key);

CREATE TABLE dw.dim_product AS
SELECT p.id AS product_key, p.name, c.name AS category
FROM products p JOIN categories c ON c.id = p.category_id;
INSERT INTO dw.dim_product VALUES (-1, '(không rõ sản phẩm)', '(không rõ)');
ALTER TABLE dw.dim_product ADD PRIMARY KEY (product_key);
```

→ **Phải thấy:** `SELECT 731` cho `dim_date` (2024 là năm nhuận: 366 + 365), `SELECT 200` cho shop, `SELECT 20000` cho sản phẩm, rồi `INSERT 0 1` cho dòng `-1`. · **Ý nghĩa:** dòng `-1` gọi là **unknown member**. Nhớ 5.474 dòng đơn có `sku_id IS NULL`? Không có dòng này thì hoặc FK chặn `INSERT`, hoặc bạn dùng `INNER JOIN` và **đánh rơi tiền** của những dòng đó khỏi báo cáo mà không ai hay.

Có một bẫy nhỏ ở `src_items`: `CREATE TABLE ... AS SELECT` **không giữ cột generated**. `line_total` sẽ thành cột thường, và hàng bạn tự `INSERT` sau này có `line_total` là `NULL`. Vì vậy ta dùng `LIKE ... INCLUDING GENERATED`. (Tác giả đã dính bẫy này lúc soạn bài, nên nó được lên sân khấu.)

### Fact và job nạp idempotent

Job nạp sẽ chạy mỗi đêm, và **sẽ có đêm nó chết giữa chừng rồi được chạy lại**. Yêu cầu sống còn: chạy lại một lô **không được** nhân đôi doanh thu.

Công thức: **khóa tự nhiên của grain làm PRIMARY KEY + `ON CONFLICT DO NOTHING`**. Grain là "một dòng đơn", nên khóa là `order_item_id`.

**⏸️ THỰC HÀNH 4.2** — Đoán trước: lần gọi thứ ba (chạy lại lô 2) trả về số nào?

```sql
CREATE TABLE dw.fact_sales (
  order_item_id bigint PRIMARY KEY,                 -- khóa của grain
  order_id      bigint NOT NULL,
  date_key      int    NOT NULL REFERENCES dw.dim_date,
  shop_key      bigint NOT NULL REFERENCES dw.dim_shop,
  product_key   bigint NOT NULL REFERENCES dw.dim_product,
  quantity      int    NOT NULL,
  revenue       numeric(14,2) NOT NULL
);

-- Nạp các đơn đã giao có id trong (lo, hi]. Trả về số dòng thật sự được thêm.
CREATE FUNCTION dw.load_fact(lo bigint, hi bigint) RETURNS bigint
LANGUAGE sql AS $$
  WITH ins AS (
    INSERT INTO dw.fact_sales
    SELECT i.id, o.id,
           to_char(o.placed_at AT TIME ZONE 'UTC', 'YYYYMMDD')::int,
           o.shop_id,
           coalesce(s.product_id, -1),
           i.quantity, i.line_total
    FROM dw.src_orders o
    JOIN dw.src_items i ON i.order_id = o.id
    LEFT JOIN skus s    ON s.id = i.sku_id
    WHERE o.status = 'delivered' AND o.id > lo AND o.id <= hi
    ON CONFLICT (order_item_id) DO NOTHING
    RETURNING 1)
  SELECT count(*) FROM ins
$$;

SELECT dw.load_fact(0, 200000)      AS lo_1;
SELECT dw.load_fact(200000, 300000) AS lo_2;
SELECT dw.load_fact(200000, 300000) AS lo_2_chay_lai;

SELECT count(*) AS so_dong, sum(revenue) AS tong FROM dw.fact_sales;
SELECT sum(revenue) FILTER (WHERE product_key = -1) AS khong_ro_san_pham FROM dw.fact_sales;
SELECT sum(total_amount) AS doi_chung FROM orders WHERE status = 'delivered';
```

→ **Phải thấy:** `lo_1 = 349092`, `lo_2 = 174545`, **`lo_2_chay_lai = 0`**. Fact có **523.637** dòng, tổng **2.785.496.074.000,00**, khớp từng đồng với `doi_chung`. Phần "không rõ sản phẩm" là **20.065.125.000,00** (3.824 dòng). · **Ý nghĩa:** chạy lại là vô hại vì mỗi dòng đơn chỉ có một chỗ trong fact. Đối soát với nguồn là **bài kiểm tra bắt buộc** của mọi job ETL: nếu không có con số đối chứng, bạn không biết kho của mình đúng hay chỉ trông có vẻ đúng. Hai mươi tỷ đồng nằm ở dòng `-1`: nếu dùng `JOIN` thay vì `LEFT JOIN` + `coalesce`, chúng biến mất khỏi mọi báo cáo theo danh mục.

`time zone` cũng là quyết định của grain: `date_key` lấy theo ngày **UTC**. Kế toán Việt Nam chốt sổ theo giờ `Asia/Ho_Chi_Minh` thì một đơn lúc 23:30 UTC thuộc **ngày hôm sau**. Chọn một múi, ghi vào tài liệu của kho, đừng để mỗi báo cáo tự chọn.

**⏸️ THỰC HÀNH 4.3** — cùng một câu hỏi, hai cách hỏi:

```sql
\timing on
-- Hỏi quầy thu ngân: 5 bảng
SELECT c.name AS category, sum(i.line_total) AS doanh_thu
FROM orders o
JOIN order_items i ON i.order_id = o.id
JOIN skus s        ON s.id = i.sku_id
JOIN products p    ON p.id = s.product_id
JOIN categories c  ON c.id = p.category_id
WHERE o.status = 'delivered'
  AND o.placed_at >= '2025-06-01' AND o.placed_at < '2025-07-01'
GROUP BY 1 ORDER BY 2 DESC LIMIT 3;

-- Hỏi phòng kế toán: fact + 2 dimension
SELECT p.category, sum(f.revenue) AS doanh_thu
FROM dw.fact_sales f
JOIN dw.dim_date d    USING (date_key)
JOIN dw.dim_product p USING (product_key)
WHERE d.year = 2025 AND d.month = 6
GROUP BY 1 ORDER BY 2 DESC LIMIT 3;
\timing off
```

→ **Phải thấy:** cả hai cho cùng top 3: **Thực phẩm 22.286.348.000**, **Sách 21.841.055.000**, **Thời trang nữ 21.628.262.000**. Câu trên OLTP khoảng 60–130 ms (lần đầu có thể gần 300 ms vì cache lạnh), câu trên star khoảng 20–70 ms. · **Ý nghĩa:** star schema không thần kỳ: ở 750 nghìn dòng, chênh lệch chỉ cỡ 1,5–3 lần. Cái nó mua được là **câu hỏi viết dễ, đúng dễ** (người phân tích không phải nhớ đi qua `skus` để tới danh mục), và **tải đặt ở chỗ khác**. Khi fact lên vài trăm triệu dòng, bạn chuyển đúng schema này sang kho cột, nơi chênh lệch là hàng chục, hàng trăm lần.

### Watermark và đơn đến muộn

Job hằng đêm không nạp lại tất cả; nó nhớ **watermark**: "đã nạp tới đâu". Câu hỏi then chốt: **watermark theo cột nào?**

- Theo **ngày nghiệp vụ** (`placed_at`)? Đơn đặt lúc 23:59 nhưng vì mạng chậm mà ghi xuống DB lúc 00:03 hôm sau sẽ **lọt** mãi mãi, vì watermark đã qua ngày của nó.
- Theo **thứ tự ghi nhận** (ID tăng dần, `ingested_at`, hoặc LSN của CDC)? Đơn đến muộn vẫn có ID mới, nên được nạp, và **vẫn về đúng ngày nghiệp vụ** vì `date_key` lấy từ `placed_at`.

**⏸️ THỰC HÀNH 4.4** — Một đơn của shop 2, đặt ngày 15/6, tới kho muộn:

```sql
SELECT sum(revenue) AS truoc FROM dw.fact_sales WHERE shop_key = 2 AND date_key = 20250615;

INSERT INTO dw.src_orders VALUES (300001, 'LATE-300001', 1, 2, 'delivered', 811000, '2025-06-15 12:00+00');
INSERT INTO dw.src_items (id, order_id, sku_id, product_name, unit_price, quantity)
VALUES (750001, 300001, 1, 'late 1', 246000, 2), (750002, 300001, 2, 'late 2', 319000, 1);

SELECT dw.load_fact(300000, 400000) AS lo_3;
SELECT sum(revenue) AS sau FROM dw.fact_sales WHERE shop_key = 2 AND date_key = 20250615;
SELECT count(*), sum(revenue) FROM dw.fact_sales;
```

→ **Phải thấy:** `truoc = 43.207.000,00`, `lo_3 = 2`, `sau = 44.018.000,00` (cộng đúng 811.000). Toàn fact: **523.639** dòng, tổng **2.785.496.885.000,00**. · **Ý nghĩa:** watermark theo **thứ tự ghi nhận**, thời gian gán theo **ngày nghiệp vụ**. Hai trục thời gian này chính là valid time và transaction time ở [Chuẩn hóa và lịch sử](../2-data-modeling/06-normalization-and-history.md#63-transaction-time-và-bitemporal-khi-chính-dữ-liệu-cũng-từng-sai). Còn khi shop **đổi thành phố**, doanh thu cũ nên tính cho thành phố cũ hay mới? Đó là câu hỏi SCD Type 1 hay Type 2 cho `dim_shop`, xem [SCD: lịch sử trong kho dữ liệu](../2-data-modeling/06-normalization-and-history.md#64-scd-lịch-sử-trong-kho-dữ-liệu).

Watermark theo ID có lỗ hổng riêng: đơn **đổi trạng thái** sau khi lô của nó đã qua (đang giao → đã giao) sẽ không bao giờ được nạp lại. Bài tập 3 bắt bạn tự đo lỗ hổng đó. Lời giải ở đời thật: nguồn có `updated_at` đáng tin, hoặc đọc thay đổi bằng CDC (mục 7).

### ETL hay ELT

| | ETL | ELT |
| --- | --- | --- |
| Biến đổi ở đâu | Trong job (Node, Python, Spark) trước khi nạp | Nạp thô vào kho, biến đổi bằng SQL trong kho (dbt...) |
| Hợp khi | Kho yếu, dữ liệu nhạy cảm cần lọc trước | Kho mạnh (BigQuery, Snowflake, ClickHouse), muốn giữ bản thô để tính lại |
| Rủi ro | Logic nằm rải rác trong code | Kho phình to, cần quản trị quyền trên dữ liệu thô |

Lab ở trên là ELT thu nhỏ: chép thô (`src_*`), biến đổi bằng SQL (`load_fact`).

> **Ba luật của job nạp:** (1) **Idempotent**: chạy lại không đổi kết quả. (2) **Có đối soát**: một con số nguồn so với một con số kho. (3) **Watermark theo thứ tự ghi nhận**, ngày nghiệp vụ là thuộc tính.

---

## 5. Ba extension: bản đồ, ngữ nghĩa, chuỗi thời gian

Extension là lý do nhiều team **không cần** thêm database thứ hai. Nhưng mỗi extension là một phụ thuộc vận hành: phải có trên dịch vụ cloud bạn dùng, phải nâng cấp cùng Postgres, phải có trong quy trình backup. Mỗi phần dưới đây chạy trong container dùng một lần.

### PostGIS: "shop gần tôi trong 2 km"

```bash
docker run -d --name pg_gis -e POSTGRES_PASSWORD=x postgis/postgis:18-3.6
docker exec -it pg_gis psql -U postgres
```

**⏸️ THỰC HÀNH 5.1** — Đoán trước: khoảng cách từ shop ở chợ Bến Thành tới Nhà thờ Đức Bà, Landmark 81, sân bay Tân Sơn Nhất?

```sql
CREATE EXTENSION IF NOT EXISTS postgis;
SELECT postgis_lib_version();

CREATE TABLE places (name text PRIMARY KEY, geog geography(Point, 4326) NOT NULL);
INSERT INTO places VALUES
  ('Shop Bến Thành',       'SRID=4326;POINT(106.6980 10.7725)'),
  ('Nhà thờ Đức Bà',       'SRID=4326;POINT(106.6990 10.7798)'),
  ('Landmark 81',          'SRID=4326;POINT(106.7218 10.7949)'),
  ('Sân bay Tân Sơn Nhất', 'SRID=4326;POINT(106.6519 10.8188)');

SELECT b.name, round(ST_Distance(a.geog, b.geog)) AS met,
       ST_DWithin(a.geog, b.geog, 2000) AS trong_2km
FROM places a, places b
WHERE a.name = 'Shop Bến Thành' AND b.name <> a.name ORDER BY met;

-- Bẫy: cùng con số 2000, nhưng kiểu geometry
SELECT b.name, ST_DWithin(a.geog::geometry, b.geog::geometry, 2000) AS geometry_2000
FROM places a, places b WHERE a.name = 'Shop Bến Thành' AND b.name <> a.name;
```

→ **Phải thấy:** Nhà thờ Đức Bà **815 m** (`t`), Landmark 81 **3.594 m** (`f`), Tân Sơn Nhất **7.187 m** (`f`). Câu `geometry` trả `t` cho **cả ba**. · **Ý nghĩa:** `POINT(kinh_độ vĩ_độ)`: kinh độ đứng trước, ngược thói quen đọc Google Maps. `geography` tính bằng **mét** trên mặt cầu; `geometry` với SRID 4326 tính bằng **độ**. 2000 độ thì bao trọn Trái Đất vài lần, nên mọi điểm đều "gần". Một dòng ép kiểu sai là tính năng "shop gần bạn" gợi ý shop ở Hà Nội.

**⏸️ THỰC HÀNH 5.2** — 100.000 điểm giao nhận, có và không có index:

```sql
SELECT setseed(0.42);
CREATE TABLE shops_geo AS
SELECT g AS id,
       ST_SetSRID(ST_MakePoint(106.55 + random() * 0.3, 10.70 + random() * 0.2), 4326)::geography AS geog
FROM generate_series(1, 100000) g;
CREATE INDEX ON shops_geo USING gist (geog);
ANALYZE shops_geo;

EXPLAIN (COSTS OFF) SELECT count(*) FROM shops_geo
WHERE ST_DWithin(geog, 'SRID=4326;POINT(106.6980 10.7725)'::geography, 2000);

\timing on
SELECT count(*) FROM shops_geo
WHERE ST_DWithin(geog, 'SRID=4326;POINT(106.6980 10.7725)'::geography, 2000);
SET enable_indexscan = off; SET enable_bitmapscan = off;
SELECT count(*) FROM shops_geo
WHERE ST_DWithin(geog, 'SRID=4326;POINT(106.6980 10.7725)'::geography, 2000);
RESET enable_indexscan; RESET enable_bitmapscan;
\timing off

-- 3 điểm gần nhất (KNN dùng index)
SELECT id, round(ST_Distance(geog, 'SRID=4326;POINT(106.6980 10.7725)'::geography)) AS met
FROM shops_geo ORDER BY geog <-> 'SRID=4326;POINT(106.6980 10.7725)'::geography LIMIT 3;
```

→ **Phải thấy:** plan là `Bitmap Index Scan on shops_geo_geog_idx` với `Index Cond: (geog && _st_expand(...))`. Cả hai cách đều đếm **1.853** điểm; có index khoảng **5–8 ms**, tắt index khoảng **250–450 ms**. Ba điểm gần nhất: id 86165 (48 m), 2939 (49 m), 86076 (82 m). · **Ý nghĩa:** index GiST lọc thô bằng **hộp bao** (`&&`), rồi mới tính khoảng cách thật cho số ít ứng viên. Cùng mô hình "lọc rẻ trước, kiểm đắt sau" như GIN của full-text ở [JSONB và Full-text search](./01-jsonb-and-fulltext.md).

### pgvector: "sản phẩm tương tự"

```bash
docker run -d --name pg_vec -e POSTGRES_PASSWORD=x pgvector/pgvector:pg18
docker exec -it pg_vec psql -U postgres
```

Embedding là một mảng số mô tả "ý nghĩa" của sản phẩm, do mô hình AI sinh ra. Hai sản phẩm giống nhau thì hai vector **cùng hướng**. Khoảng cách cosine `<=>`: 0 là cùng hướng, 1 là vuông góc.

**⏸️ THỰC HÀNH 5.3** — Đoán trước: với truy vấn "áo" `[1, 0, 0]`, áo khoác gió xếp trên hay dưới nồi cơm điện?

```sql
CREATE EXTENSION IF NOT EXISTS vector;
CREATE TABLE toy (name text, emb vector(3));
INSERT INTO toy VALUES ('Áo thun cotton', '[0.9, 0.1, 0.0]'), ('Áo polo', '[0.8, 0.2, 0.1]'),
                       ('Nồi cơm điện',   '[0.0, 0.1, 0.9]'), ('Áo khoác gió', '[0.7, 0.3, 0.2]');
SELECT name, round((emb <=> '[1, 0, 0]')::numeric, 3) AS cosine_distance
FROM toy ORDER BY emb <=> '[1, 0, 0]';
```

→ **Phải thấy:** Áo thun cotton 0,006 · Áo polo 0,037 · Áo khoác gió 0,111 · Nồi cơm điện 1,000. · **Ý nghĩa:** tìm kiếm vector là `ORDER BY khoảng_cách LIMIT k`, không có `WHERE` khớp chính xác. Câu hỏi không còn là "có chứa từ khóa không" mà là "gần nhau đến đâu".

**⏸️ THỰC HÀNH 5.4** — 50.000 vector 64 chiều: tìm chính xác (exact) vs index xấp xỉ HNSW. Đo **recall@10**: trong 10 kết quả của HNSW, bao nhiêu nằm trong 10 kết quả đúng?

```sql
SELECT setseed(0.42);
CREATE TABLE product_emb AS
SELECT g AS product_id,
       (SELECT array_agg(random() - 0.5) FROM generate_series(1, 64) WHERE g > 0)::vector(64) AS emb
FROM generate_series(1, 50000) g;
CREATE TABLE q AS SELECT product_id AS qid, emb FROM product_emb WHERE product_id % 2500 = 0;  -- 20 truy vấn

-- Đáp án đúng: quét toàn bộ
SET max_parallel_workers_per_gather = 0;
CREATE TABLE truth AS
SELECT q.qid, t.product_id FROM q CROSS JOIN LATERAL (
  SELECT product_id FROM product_emb p WHERE p.product_id <> q.qid
  ORDER BY p.emb <=> q.emb LIMIT 10) t;

\timing on
SELECT product_id FROM product_emb ORDER BY emb <=> (SELECT emb FROM q WHERE qid = 2500) LIMIT 10 \g /dev/null
CREATE INDEX ON product_emb USING hnsw (emb vector_cosine_ops);
SELECT product_id FROM product_emb ORDER BY emb <=> (SELECT emb FROM q WHERE qid = 2500) LIMIT 10 \g /dev/null
\timing off

-- recall@10 với ef_search mặc định (40), rồi 200
SELECT round(avg(hit)::numeric, 3) AS recall_at_10 FROM (
  SELECT q.qid, count(*) FILTER (WHERE t.product_id IN
           (SELECT product_id FROM truth WHERE truth.qid = q.qid)) / 10.0 AS hit
  FROM q CROSS JOIN LATERAL (
    SELECT product_id FROM product_emb p WHERE p.product_id <> q.qid
    ORDER BY p.emb <=> q.emb LIMIT 10) t
  GROUP BY q.qid) s;
SET hnsw.ef_search = 200;
-- chạy lại đúng câu recall ở trên
```

→ **Phải thấy:** exact khoảng **6 ms**; tạo index HNSW mất **6–7 giây**; sau đó truy vấn còn **1–2 ms**. Recall@10 với `ef_search = 40` khoảng **0,72–0,76**; với `ef_search = 200` khoảng **0,93–0,97** (ba lần chạy cho 0,755/0,945, 0,760/0,965 và 0,720/0,935: HNSW xây đồ thị có yếu tố ngẫu nhiên). · **Ý nghĩa:** HNSW đổi **độ chính xác** lấy **tốc độ**, và `ef_search` là núm vặn giữa hai thứ đó. Vector ngẫu nhiên là ca khó nhất cho index xấp xỉ; embedding thật có cấu trúc nên recall thường cao hơn, nhưng **bạn phải đo trên dữ liệu của mình**.

> **Câu chốt cho sàn này:** catalog lab có **20.000 sản phẩm**. Tìm chính xác trên 50.000 vector chỉ mất 6 ms. Nghĩa là ở quy mô này bạn **chưa cần index vector**: exact search cho recall 1,0 và không tốn 7 giây xây index mỗi lần nạp lại. Ngưỡng chuyển sang HNSW là khi p95 của exact vượt SLO, không phải khi đọc blog về AI.

### TimescaleDB: chuỗi sự kiện vận chuyển

```bash
docker run -d --name pg_ts -e POSTGRES_PASSWORD=x timescale/timescaledb:latest-pg18
docker exec -it pg_ts psql -U postgres
```

TimescaleDB là partitioning theo thời gian **tự động**: bạn khai báo khoảng (`chunk`), nó tự tạo ngăn khi dữ liệu tới, có sẵn hàm gom theo khung thời gian và chính sách xóa.

**⏸️ THỰC HÀNH 5.5** — 300.000 sự kiện bưu kiện trong 30 ngày, mỗi chunk một ngày:

```sql
CREATE EXTENSION IF NOT EXISTS timescaledb;
CREATE TABLE parcel_events (
  parcel_id   bigint      NOT NULL,
  status      text        NOT NULL,
  happened_at timestamptz NOT NULL
);
SELECT create_hypertable('parcel_events', by_range('happened_at', interval '1 day'));
INSERT INTO parcel_events
SELECT g % 5000, (ARRAY['picked', 'in_transit', 'delivered'])[1 + g % 3],
       timestamptz '2025-06-01 00:00+00' + (g % 30) * interval '1 day' + (g % 86400) * interval '1 second'
FROM generate_series(1, 300000) g;

SELECT count(*) AS so_chunk FROM show_chunks('parcel_events');
EXPLAIN (COSTS OFF) SELECT count(*) FROM parcel_events
WHERE happened_at >= '2025-06-10' AND happened_at < '2025-06-11';
SELECT time_bucket('1 week', happened_at) AS tuan, count(*) FROM parcel_events GROUP BY 1 ORDER BY 1;
SELECT count(*) AS chunk_bi_xoa FROM drop_chunks('parcel_events', older_than => timestamptz '2025-06-15');
SELECT count(*) AS chunk_con, (SELECT count(*) FROM parcel_events) AS su_kien_con FROM show_chunks('parcel_events');
```

→ **Phải thấy:** **30** chunk tự sinh, không viết `CREATE TABLE ... PARTITION OF` nào. Plan cho một ngày chỉ có **một** `Seq Scan on _hyper_1_N_chunk`. `time_bucket('1 week')` gom theo tuần bắt đầu thứ Hai: tuần đầu `2025-05-26` chỉ có 10.000 sự kiện (1/6 là Chủ nhật), bốn tuần giữa mỗi tuần 70.000. `drop_chunks` xóa **14** chunk, còn **16** chunk và **160.000** sự kiện. · **Ý nghĩa:** đây chính là THỰC HÀNH 2.1 + 2.4 + Bài tập 1 của mục 2, được đóng gói thành ba lệnh. Nếu bạn đã thấy mình viết job tạo ngăn và job xóa ngăn cho năm bảng sự kiện, đó là lúc cân nhắc TimescaleDB. Một hai bảng thì partition gốc và `pg_partman` là đủ.

Xong thì dọn: `docker rm -f pg_gis pg_vec pg_ts`.

### Checklist trước khi đưa extension lên production

| Câu hỏi | Vì sao quan trọng |
| --- | --- |
| Dịch vụ Postgres cloud của bạn có hỗ trợ extension này, đúng phiên bản? | Cloud chỉ cho cài danh sách được duyệt. TimescaleDB bản đầy đủ không có trên nhiều cloud |
| Nâng major Postgres thì extension có bản tương ứng chưa? | Extension chậm chân là lý do bị kẹt ở phiên bản cũ |
| `pg_dump`/khôi phục có cần bước riêng? | Một số extension cần cài trước khi restore |
| Index của nó tốn bao nhiêu RAM, xây mất bao lâu? | HNSW mất 7 giây cho 50k vector; nhân lên 10 triệu thì sao? |
| Đã có phép đo "trước/sau" trên dữ liệu đại diện? | Không có thì quyết định là cảm tính |

---

## 6. Khi nào KHÔNG dùng database quan hệ

Postgres là **con dao đa năng tốt nhất** bạn có. Nhưng có những việc dao đa năng làm được mà làm mệt. Dự án này đã có sẵn ví dụ thật: trong `package.json` có `mongoose`, `redis`, `kafkajs`, `amqplib` sống cạnh Postgres.

| Bài toán | Thường hợp với | Vì sao không phải Postgres | Postgres vẫn làm được nếu |
| --- | --- | --- | --- |
| Session, rate limit, cache có TTL | Key-value trong RAM (Redis) | Hàng trăm nghìn thao tác/giây theo key, mất một ít cũng chấp nhận được, TTL có sẵn | Lưu lượng thấp; dùng bảng `UNLOGGED` + job xóa hết hạn |
| Hàng đợi sự kiện, fan-out cho nhiều consumer | Log/broker (Kafka, RabbitMQ) | Nhiều consumer đọc lại từ vị trí riêng, giữ thứ tự theo partition | Một vài worker: `SKIP LOCKED` như [job queue](../4-transactions/01-transactions-and-concurrency.md#skip-locked--mẫu-job-queue-trong-postgres) |
| Tài liệu cấu trúc thay đổi liên tục, đọc cả khối | Document store (MongoDB) | Không có quan hệ chéo, schema do từng client quyết | Hầu hết ca: cột `jsonb`, xem [JSONB và Full-text search](./01-jsonb-and-fulltext.md) |
| Đồ thị duyệt sâu: "bạn của bạn của bạn mua gì" | Graph DB (Neo4j) | Duyệt 4–6 bước với fan-out lớn, truy vấn theo mẫu đường đi | Duyệt 1–3 bước: `WITH RECURSIVE` |
| Phân tích hàng tỷ dòng, đọc vài cột | Kho cột (ClickHouse, BigQuery, DuckDB) | Lưu theo cột, nén 10x, quét song song | Vài chục triệu dòng: star schema ở mục 4 |
| Tìm kiếm văn bản có xếp hạng phức tạp, gõ sai, đa ngôn ngữ | Search engine (Elasticsearch, OpenSearch) | Analyzer, synonym, faceting, phân tán sẵn | Xem ngưỡng ở [mục 8 của module JSONB](./01-jsonb-and-fulltext.md#8-khi-nào-postgres-đủ-khi-nào-cần-elasticsearch) |
| File, ảnh sản phẩm | Object storage (S3) | Blob lớn làm phình DB, backup chậm | Không. Lưu URL trong Postgres, file ngoài |

**Phép thử ba câu** trước khi thêm một database mới:

1. **Truy vấn chủ đạo là gì**, và Postgres đã thử với nó trên dữ liệu thật, đo p95 chưa?
2. **Ai trực đêm** cho hệ thống mới? Backup, nâng cấp, giám sát, quyền truy cập của nó do ai lo?
3. **Dữ liệu hai nơi lệch nhau thì sao?** Nguồn sự thật là ai, đồng bộ bằng gì (mục 7), lệch bao lâu thì chấp nhận được?

> **Câu chốt:** mỗi database thêm vào là **thêm một cái máy nhắn tin lúc 3 giờ sáng**. Chỉ thêm khi nó giải được bài mà Postgres đã thử và thất bại, có số đo.

---

## 7. Kiến trúc phân tán: CAP, saga, event sourcing, CDC

Lúc có nhiều hơn một nơi lưu dữ liệu, bạn mất thứ quý nhất của Postgres: **một transaction bao trùm mọi thứ**. Mục này là bộ đồ nghề để sống thiếu nó.

### CAP và PACELC, nói bằng ngôn ngữ của sàn

**CAP:** khi mạng giữa hai node **bị đứt** (Partition), hệ thống phải chọn:

- **C (Consistency):** từ chối hoặc chờ, để không ai đọc được dữ liệu sai.
- **A (Availability):** vẫn trả lời, chấp nhận có thể trả dữ liệu cũ hoặc hai bên ghi lệch nhau.

Chữ C này **khác** chữ C của ACID: ở đây là "mọi người cùng thấy một phiên bản mới nhất", không phải "dữ liệu thỏa ràng buộc".

**PACELC** bổ sung phần hay bị quên: **E**lse, khi mạng **bình thường**, bạn vẫn chọn giữa **L**atency và **C**onsistency. Ví dụ ngay trong Postgres:

- Đọc từ replica bất đồng bộ: nhanh, gần người dùng, nhưng có thể cũ vài trăm ms → chọn **L** (xem [Cái bẫy: replication lag](../6-operations/02-ops-and-tuning.md#cái-bẫy-replication-lag)).
- `synchronous_commit = remote_apply`: mỗi commit chờ replica áp dụng xong → chọn **C**, trả bằng độ trễ mỗi lần ghi.

Không chọn một lần cho cả hệ thống. Chọn **theo từng thao tác**:

| Thao tác | Chọn | Vì sao |
| --- | --- | --- |
| Trừ tồn kho, thu tiền | C | Bán quá tồn hoặc trừ tiền hai lần là mất tiền thật |
| Khách xem chi tiết đơn vừa đặt | C (đọc từ primary) | "Đơn của tôi đâu?" là ticket CSKH ngay lập tức |
| Danh sách gợi ý, số lượt thích, feed | A / L | Cũ 30 giây không ai nhận ra |
| Báo cáo doanh thu hôm qua | L | Kho dữ liệu cập nhật mỗi đêm là đủ |

### Saga: transaction dài làm bằng nhiều transaction ngắn

Checkout chạm ba dịch vụ: kho, thanh toán, vận chuyển. Không có `BEGIN ... COMMIT` nào bao được cả ba. **Saga** là chuỗi transaction cục bộ, mỗi bước có một **hành động bù** (compensation) để "hoàn tác về mặt nghiệp vụ" nếu bước sau thất bại.

| Bước | Hành động | Hành động bù nếu bước sau hỏng |
| --- | --- | --- |
| 1 | Giữ tồn kho (reserve) | Nhả tồn kho |
| 2 | Thu tiền | Hoàn tiền (refund) |
| 3 | Tạo vận đơn | Hủy vận đơn |
| 4 | Gửi email xác nhận | **Không bù được**, nên đặt cuối cùng |

Ba quy tắc rút từ bảng trên:

- **Bù không phải rollback.** Hoàn tiền là một giao dịch **mới**, khách thấy cả hai dòng trên sao kê. Saga đảm bảo kết thúc ở trạng thái nhất quán về nghiệp vụ, không xóa dấu vết.
- **Việc không đảo ngược được để cuối**, sau "điểm không quay đầu" (pivot).
- **Mọi bước và mọi bước bù phải idempotent**, vì chúng sẽ bị gửi lại. "Nhả tồn kho cho reservation R" chạy hai lần chỉ được nhả một lần. Cách làm ở [Idempotency](../4-transactions/01-transactions-and-concurrency.md#9-idempotency-chống-tạo-đơn-trùng).

Hai kiểu điều phối:

| | Choreography (vũ đạo) | Orchestration (nhạc trưởng) |
| --- | --- | --- |
| Cách chạy | Mỗi service nghe sự kiện rồi tự làm bước của mình | Một orchestrator gọi từng bước và giữ trạng thái saga |
| Hợp khi | 2–3 bước, ít nhánh | Nhiều bước, nhiều nhánh lỗi, cần trả lời "đơn này đang kẹt ở đâu" |
| Rủi ro | Luồng nằm rải rác, khó thấy toàn cảnh | Orchestrator thành điểm tập trung cần thiết kế cẩn thận |

### Event sourcing: sổ sao kê làm nguồn sự thật

Bình thường bạn lưu **trạng thái** (`balance = 500.000`) và có thể kèm log. Event sourcing làm ngược lại: lưu **chuỗi sự kiện** (`nạp 1.000.000`, `trả 300.000`, `trả 200.000`) làm nguồn sự thật, trạng thái là thứ **tính ra** bằng cách cộng dồn sự kiện. Giống sao kê ngân hàng: số dư chỉ là tổng của mọi dòng.

| Được | Mất |
| --- | --- |
| Lịch sử đầy đủ, kiểm toán miễn phí | Mọi truy vấn trạng thái cần **projection** (read model) riêng |
| Trả lời được "trạng thái lúc 14:03 hôm qua" | **Phiên bản sự kiện**: sự kiện cũ phải đọc được mãi mãi |
| Thêm read model mới bằng cách phát lại | Phát lại 5 năm sự kiện mất bao lâu? Cần snapshot |
| | Xóa dữ liệu cá nhân theo yêu cầu pháp lý khó hơn hẳn |

Hợp cho **sổ cái**, ví, điểm thưởng, những miền mà lịch sử **là** sản phẩm (xem capstone [Ledger](../2-data-modeling/capstones/02-ledger.md)). Không hợp cho cả sàn. Một bảng `order_status_history` cạnh bảng `orders` **không phải** event sourcing, và thường là đủ.

### CDC: đọc nhật ký thay đổi của chính database

**Change Data Capture** đọc WAL, cái nhật ký Postgres vốn đã ghi cho mọi thay đổi, rồi biến nó thành luồng sự kiện cho hệ thống khác: kho dữ liệu, search index, cache. Ứng dụng không cần viết thêm dòng nào để "báo" thay đổi.

Postgres làm việc này bằng **logical decoding** qua một **replication slot**. Container lab chạy `wal_level = replica`, nên thử ở đó sẽ gặp:

```
ERROR:  logical decoding requires "wal_level" >= "logical"
```

Đừng đổi cấu hình container lab. Dựng một cluster dùng một lần:

```bash
docker run -d --name pg_cdc -e POSTGRES_PASSWORD=x postgres:18 -c wal_level=logical
docker exec -it pg_cdc psql -U postgres
```

**⏸️ THỰC HÀNH 7.1** — Đoán trước: giao dịch bị `ROLLBACK` có xuất hiện trong luồng thay đổi không?

```sql
CREATE TABLE orders (id bigint PRIMARY KEY, status text NOT NULL, total numeric(12,2) NOT NULL);
SELECT slot_name, lsn FROM pg_create_logical_replication_slot('cdc_demo', 'test_decoding');

BEGIN;
INSERT INTO orders VALUES (1, 'pending', 811000);
INSERT INTO orders VALUES (2, 'pending', 99000);
COMMIT;
UPDATE orders SET status = 'delivered' WHERE id = 1;
BEGIN;
DELETE FROM orders WHERE id = 2;
ROLLBACK;

SELECT lsn, xid, data FROM pg_logical_slot_peek_changes('cdc_demo', NULL, NULL);
SELECT count(*) AS peek_lan_2 FROM pg_logical_slot_peek_changes('cdc_demo', NULL, NULL);
SELECT count(*) AS get_lan_1  FROM pg_logical_slot_get_changes('cdc_demo', NULL, NULL);
SELECT count(*) AS get_lan_2  FROM pg_logical_slot_get_changes('cdc_demo', NULL, NULL);
```

→ **Phải thấy:** 7 dòng: `BEGIN`, hai `INSERT`, `COMMIT` của giao dịch đầu; `BEGIN`, `UPDATE: id[bigint]:1 status[text]:'delivered' ...`, `COMMIT` của giao dịch thứ hai. **Không có `DELETE`.** `peek_lan_2 = 7`, `get_lan_1 = 7`, `get_lan_2 = 0`. · **Ý nghĩa:** CDC chỉ phát thay đổi **đã commit**, theo **thứ tự commit**, gói theo từng transaction. `peek` đọc mà không tiêu thụ; `get` đọc rồi **xác nhận**, slot tiến lên. Consumer chết sau khi nhận mà trước khi xác nhận thì lần sau nhận lại: CDC cũng là **at-least-once**, sink phải chống trùng.

**⏸️ THỰC HÀNH 7.2** — Cái giá của slot: slot nhớ vị trí của consumer, và **giữ WAL** cho tới khi consumer đọc.

```sql
SELECT pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS wal_bi_giu
FROM pg_replication_slots WHERE slot_name = 'cdc_demo';
INSERT INTO orders SELECT g, 'pending', 1000 FROM generate_series(10, 200009) g;
SELECT pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS wal_bi_giu, active, wal_status
FROM pg_replication_slots WHERE slot_name = 'cdc_demo';
SELECT pg_drop_replication_slot('cdc_demo');
```

→ **Phải thấy:** trước: vài trăm **bytes**. Sau 200.000 `INSERT` mà không ai đọc: khoảng **28 MB**, `active = f`, `wal_status = reserved`. · **Ý nghĩa:** consumer CDC chết cuối tuần là WAL tích lại trên đĩa của **primary** cho tới khi đầy đĩa và database ngừng ghi. Giám sát `pg_replication_slots` (dung lượng giữ lại, `active`) và đặt `max_slot_wal_keep_size` là bắt buộc. Slot không dùng nữa thì **drop ngay**.

**⏸️ THỰC HÀNH 7.3** — Outbox gặp CDC. Ở [Outbox pattern](../4-transactions/01-transactions-and-concurrency.md#12-outbox-pattern-cho-kafkarabbitmq) bạn có một worker poll bảng `outbox_events`. Thay worker đó bằng CDC:

```sql
CREATE TABLE outbox_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  event_type text NOT NULL, payload jsonb NOT NULL);
SELECT slot_name FROM pg_create_logical_replication_slot('outbox_cdc', 'test_decoding');

BEGIN;
INSERT INTO orders VALUES (300001, 'pending', 811000);
INSERT INTO outbox_events (event_type, payload) VALUES ('order.created', '{"order_id": 300001, "v": 1}');
COMMIT;
BEGIN;
INSERT INTO orders VALUES (300002, 'pending', 5000);
INSERT INTO outbox_events (event_type, payload) VALUES ('order.created', '{"order_id": 300002, "v": 1}');
ROLLBACK;

SELECT data FROM pg_logical_slot_get_changes('outbox_cdc', NULL, NULL, 'include-xids', '0');
SELECT pg_drop_replication_slot('outbox_cdc');
```

→ **Phải thấy:** đúng 4 dòng: `BEGIN`, `INSERT` vào `orders` id 300001, `INSERT` vào `outbox_events` với `'{"v": 1, "order_id": 300001}'`, `COMMIT`. Không có dấu vết nào của đơn 300002. · **Ý nghĩa:** đơn và sự kiện nằm trong **cùng một transaction** của luồng CDC, nên không có cảnh "có sự kiện mà không có đơn". Đây là combo phổ biến ở production: outbox cho **ngữ nghĩa** (sự kiện nghiệp vụ có tên, có phiên bản), CDC cho **vận chuyển** (không poll, độ trễ thấp, thứ tự commit). Trên production, bạn dùng plugin `pgoutput` + Debezium hoặc publication thay cho `test_decoding`; `test_decoding` chỉ để nhìn.

Xong thì dọn: `docker rm -f pg_cdc`.

| | Outbox + worker poll | CDC trên bảng nghiệp vụ | Outbox + CDC |
| --- | --- | --- | --- |
| Sự kiện mang nghĩa nghiệp vụ | ✅ | ❌ (chỉ là "hàng X đổi cột Y") | ✅ |
| Lộ schema nội bộ ra ngoài | Không | **Có**: đổi tên cột là vỡ consumer | Không |
| Độ trễ | Theo chu kỳ poll | Thấp | Thấp |
| Vận hành thêm | Một worker | Slot, connector, giám sát WAL | Slot, connector, giám sát WAL |

### Trò mô phỏng: thẻ sự kiện

Cần 3–4 người và một xấp giấy nhớ. Mỗi tờ là một sự kiện, ghi `event_id`, `order_id`, `loại`, `phiên bản đơn`:

```
E1  order.created        order 77  v1
E2  inventory.reserved   order 77  v2
E3  payment.failed       order 77  v3
E3  payment.failed       order 77  v3    ← bản sao (broker gửi lại)
E4  inventory.released   order 77  v4
```

**Vai:** một người là **broker** (xáo thẻ, thỉnh thoảng đưa trùng, thỉnh thoảng giấu một thẻ rồi đưa sau); một người là **consumer kho**; một người là **consumer CSKH** (hiển thị trạng thái đơn cho khách); một người là **trọng tài** ghi lại trạng thái cuối.

**Vòng 1.** Broker đưa thẻ theo thứ tự xáo. Consumer chỉ được nhìn thẻ trong tay và một tờ "sổ" của mình. Đếm xem có bao nhiêu lần kho bị nhả tồn hai lần, hoặc CSKH hiển thị "đã giữ hàng" sau khi đã "thanh toán thất bại".

**Vòng 2.** Các consumer tự đặt luật, rồi chơi lại. Luật tốt thường gồm:

- Ghi `event_id` đã xử lý vào sổ; gặp lại thì **bỏ qua** (chống trùng).
- Chỉ áp dụng sự kiện có `phiên bản = phiên bản đã biết + 1`; tới sớm thì **để chờ**, tới muộn (phiên bản nhỏ hơn) thì **bỏ qua**.
- Hành động bù (`inventory.released`) phải tìm được reservation tương ứng; không có thì ghi nhận, không nhả "khống".

**Vòng 3.** Broker "chết" giữa lúc đưa thẻ E3 và lúc consumer báo đã nhận, rồi sống lại và gửi lại từ E3. Kiểm trạng thái cuối.

**Tiêu chí thắng:** sau cả ba vòng, sổ kho có đúng **một** lần giữ và **một** lần nhả cho đơn 77; CSKH hiển thị "đã hủy, đã hoàn tồn"; trọng tài đối soát hai sổ khớp nhau. Nhóm nào đạt bằng luật ngắn nhất thì thắng.

> **Câu chốt:** trong hệ phân tán, **mọi tin nhắn đều có thể đến trễ, đến hai lần, hoặc đến sai thứ tự**. Thiết kế consumer như thể broker là một người chia bài say rượu.

---

## 8. Trade-offs tổng hợp

| Công cụ | Mua được | Trả bằng | Ngưỡng đo để bắt đầu nghĩ tới |
| --- | --- | --- | --- |
| Partitioning | Vứt dữ liệu cũ tức thì, bảo trì từng phần, pruning | PK/UNIQUE/FK phải mang khóa partition; job tạo ngăn; truy vấn không có khóa chậm hơn | Job xóa theo thời gian gây lag/bloat; bảng hàng chục GB có trục thời gian |
| Sharding | Mở rộng **ghi** và dung lượng gần tuyến tính | Mọi truy vấn phải biết key; ràng buộc toàn cục khó; rebalance; hotspot | Ghi chạm trần máy lớn nhất, sau khi đã làm đủ năm việc ở mục 3 |
| Tách OLAP | Báo cáo không làm phiền checkout; câu hỏi dễ viết | Dữ liệu trễ; job nạp; đối soát | Báo cáo đọc triệu hàng làm tăng p95 của OLTP |
| Extension | Bài chuyên biệt ngay trong Postgres, chung transaction | Phụ thuộc phiên bản, hỗ trợ cloud, chi phí index | Bài có hình học/vector/chuỗi thời gian và đo được Postgres thuần không đạt |
| Database khác | Công cụ đúng cho kiểu truy cập đúng | Một hệ để trực đêm; đồng bộ; nguồn sự thật | Phép thử ba câu ở mục 6 |
| Saga / CDC / event sourcing | Nghiệp vụ trải nhiều hệ vẫn nhất quán cuối cùng | Idempotency khắp nơi; quan sát khó; tư duy lại lỗi | Đã có từ hai nơi lưu dữ liệu trở lên |

---

## Bài tập

Làm trên `lab_dataarch`. Bài nào cần dữ liệu sạch, chạy lại khối THỰC HÀNH 2.1 (mục 2) hoặc 4.1–4.2 (mục 4).

### Bài 1 — Procedure bảo trì partition (⭐⭐)

Viết `maintain_orders_p(p_today date, p_keep_months int, p_ahead_months int)`:

- Tạo trước ngăn từ tháng của `p_today` tới `p_ahead_months` tháng sau đó. Chạy lại không lỗi.
- Tách rồi drop mọi ngăn có tháng **trước** `date_trunc('month', p_today - p_keep_months tháng)`.

Dựng lại `orders_p` (THỰC HÀNH 2.1), gọi `CALL maintain_orders_p(date '2025-07-01', 12, 5);` **hai lần**, rồi đếm số ngăn, ngăn đầu, ngăn cuối và số đơn còn lại.

<details><summary>Đáp án</summary>

**18** ngăn, từ `orders_p_2024_07` tới `orders_p_2025_12`; `orders_p` còn **202.839** đơn (bằng `SELECT count(*) FROM orders WHERE placed_at >= '2024-07-01'`). Lần gọi thứ hai chỉ in vài `NOTICE ... already exists, skipping` và không đổi gì.

Một lời giải đã chạy kiểm:

```sql
CREATE OR REPLACE PROCEDURE maintain_orders_p(p_today date, p_keep_months int, p_ahead_months int)
LANGUAGE plpgsql AS $$
DECLARE
  m      date;
  cutoff date := date_trunc('month', p_today - make_interval(months => p_keep_months))::date;
  r      record;
BEGIN
  FOR m IN SELECT generate_series(date_trunc('month', p_today)::date,
                                  (date_trunc('month', p_today) + make_interval(months => p_ahead_months))::date,
                                  interval '1 month')::date LOOP
    EXECUTE format('CREATE TABLE IF NOT EXISTS %I PARTITION OF orders_p FOR VALUES FROM (%L) TO (%L)',
                   'orders_p_' || to_char(m, 'YYYY_MM'), m, (m + interval '1 month')::date);
  END LOOP;
  FOR r IN SELECT c.relname, to_date(right(c.relname, 7), 'YYYY_MM') AS m
           FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
           WHERE i.inhparent = 'orders_p'::regclass LOOP
    IF r.m < cutoff THEN
      EXECUTE format('ALTER TABLE orders_p DETACH PARTITION %I', r.relname);
      EXECUTE format('DROP TABLE %I', r.relname);
    END IF;
  END LOOP;
END $$;
```

Procedure dùng `DETACH` thường vì `CONCURRENTLY` không chạy được trong transaction của procedure. Ở production, tách bước "detach concurrently" ra thành lệnh riêng do job gọi từng cái, và **dump ngăn ra kho lưu trữ trước khi drop**.

</details>

### Bài 2 — Thám tử pruning (⭐)

Với `orders_p` đủ 21 ngăn, **đoán trước** rồi kiểm bằng `EXPLAIN (COSTS OFF)`: mỗi câu quét bao nhiêu ngăn?

```sql
SELECT * FROM orders_p WHERE placed_at = '2025-03-15 12:00+00';
SELECT * FROM orders_p WHERE placed_at::date = '2025-03-15';
SELECT * FROM orders_p WHERE placed_at BETWEEN '2025-03-01' AND '2025-04-01';
SELECT * FROM orders_p WHERE placed_at >= '2025-06-01';
SELECT * FROM orders_p WHERE placed_at >= '2025-03-01' AND placed_at < '2025-04-01' OR shop_id = 2;
```

<details><summary>Đáp án</summary>

| Câu | Số ngăn | Vì sao |
| --- | --- | --- |
| 1 | **1** (`2025_03`) | So sánh trực tiếp cột khóa với literal |
| 2 | **21** | Ép kiểu `::date` phụ thuộc múi giờ, planner không suy ngược được |
| 3 | **2** (`2025_03`, `2025_04`) | `BETWEEN` bao gồm đầu mút `2025-04-01 00:00`, thuộc ngăn tháng 4 |
| 4 | **4** (`2025_06` → `2025_09`) | Mọi ngăn từ tháng 6 trở đi, kể cả hai ngăn tương lai rỗng |
| 5 | **21** | `OR shop_id = 2` có thể đúng ở bất kỳ ngăn nào |

Sửa câu 2 thành `placed_at >= '2025-03-15' AND placed_at < '2025-03-16'`: còn 1 ngăn, trả 543 đơn.

</details>

### Bài 3 — Lỗ hổng của watermark (⭐⭐)

Sau THỰC HÀNH 4.4 (fact đang khớp nguồn), đơn **200004** (shop 29, đặt 2024-10-28, đang `shipping`) được giao thành công:

```sql
UPDATE dw.src_orders SET status = 'delivered' WHERE id = 200004;
SELECT dw.load_fact(400000, 500000);   -- lô tiếp theo theo watermark
```

1. Lô tiếp theo nạp được bao nhiêu dòng?
2. Viết một truy vấn **đối soát** in ra độ lệch giữa doanh thu đơn đã giao ở nguồn và tổng `revenue` trong fact. Lệch bao nhiêu?
3. Sửa sao cho lệch về 0 mà không nhân đôi gì. Đề xuất cách để job hằng đêm tự bắt được loại thay đổi này.

<details><summary>Đáp án</summary>

1. **0** dòng: đơn 200004 nằm trong lô đã qua.
2. 
   ```sql
   SELECT (SELECT sum(total_amount) FROM dw.src_orders WHERE status = 'delivered')
        - (SELECT sum(revenue) FROM dw.fact_sales) AS lech;
   ```
   Lệch **3.248.000,00** (đúng `total_amount` của đơn 200004, một dòng đơn).
3. Chạy lại lô cũ: `SELECT dw.load_fact(200000, 300000);` trả **1**, lệch về **0,00**. An toàn vì `ON CONFLICT DO NOTHING` bỏ qua 174.545 dòng đã có.

   **Tiêu chí chấm cho đề xuất:** có ít nhất một trong ba: (a) nguồn có `updated_at` được cập nhật mỗi lần đổi trạng thái và watermark theo `updated_at`; (b) đọc thay đổi qua CDC; (c) mỗi đêm nạp lại "cửa sổ trượt" N ngày gần nhất (an toàn nhờ idempotent). **Và** có job đối soát chạy sau mỗi lần nạp, cảnh báo khi lệch khác 0. Điểm cộng: nhận ra đơn bị **hủy sau khi đã giao** (hoàn hàng) cần dòng fact âm hoặc cột trạng thái, `DO NOTHING` không xử lý được.

</details>

### Bài 4 — Chọn distribution key cho module review (⭐⭐, thiết kế)

Bảng `reviews` sắp lên 2 tỷ dòng. Năm truy vấn chính: (1) trang sản phẩm hiện 20 review mới nhất, (2) khách xem review mình đã viết, (3) shop xem review của mọi sản phẩm của shop, (4) tính điểm trung bình mỗi sản phẩm mỗi đêm, (5) admin tìm review chứa từ khóa vi phạm.

Lập ma trận như ở mục 3, chọn key, nêu hotspot có thể có và cách thoát cho truy vấn không định tuyến được.

<details><summary>Đáp án</summary>

**Tiêu chí chấm** (đạt khi có đủ 5):

- [ ] Ma trận có cột tần suất và đánh dấu key có trong request cho cả 5 truy vấn.
- [ ] Chọn key phục vụ truy vấn **đọc nhiều nhất** (1): `product_id`, hoặc `shop_id` nếu muốn co-locate với `products`/`orders` đã shard theo shop. Lập luận cho lựa chọn và chấp nhận cái giá.
- [ ] Nêu hotspot: sản phẩm/shop viral có hàng triệu review dồn một shard.
- [ ] Cách thoát cho (2): read model "review của tôi" theo `customer_id`, nạp bằng CDC; cho (5): đẩy sang search engine, không quét 2 tỷ dòng trên cụm OLTP; cho (4): chạy trên kho OLAP hoặc tính tăng dần.
- [ ] Nêu ít nhất một bước rẻ hơn cần thử trước khi shard (partition theo thời gian, lưu trữ review cũ, kho cột cho (4)).

</details>

### Bài 5 — Saga cho hoàn hàng (⭐⭐, thiết kế)

Khách trả hàng sau khi đã giao: kiểm hàng, nhập lại kho, hoàn tiền, trừ hoa hồng của shop, gửi thông báo. Viết bảng bước / hành động bù / có bù được không, chọn choreography hay orchestration, và mô tả xử lý khi hoàn tiền thất bại sau khi đã nhập kho.

<details><summary>Đáp án</summary>

**Tiêu chí chấm:**

- [ ] Mỗi bước có hành động bù **hoặc** được đánh dấu không bù được và đặt sau pivot (thông báo khách đặt cuối).
- [ ] Hoàn tiền thất bại **không** dẫn tới "xuất lại kho" ngay: thường là **thử lại có giới hạn** rồi chuyển người xử lý, vì hàng đã thật sự về kho.
- [ ] Mọi bước có idempotency key (ví dụ `return_id` + tên bước).
- [ ] Chọn orchestration với lý do (nhiều bước, nhiều nhánh lỗi, CSKH cần thấy "đang kẹt ở đâu"); chọn choreography cũng đạt nếu giải thích được cách quan sát luồng.
- [ ] Có trạng thái saga lưu bền (bảng `return_sagas` hoặc tương đương) và sự kiện ra ngoài đi qua outbox.

</details>

### Bài 6 — Đếm dòng CDC (⭐)

Trong container `pg_cdc` (THỰC HÀNH 7.1), **đoán trước** `peek` trả về bao nhiêu dòng và dòng `DELETE` trông thế nào:

```sql
CREATE TABLE carts (id int PRIMARY KEY, qty int NOT NULL);
SELECT 1 FROM pg_create_logical_replication_slot('bai6', 'test_decoding');
INSERT INTO carts VALUES (1, 1), (2, 2), (3, 3);
BEGIN; UPDATE carts SET qty = qty + 10 WHERE id IN (1, 2); ROLLBACK;
DELETE FROM carts WHERE id = 1;
UPDATE carts SET qty = 99 WHERE id = 2;
SELECT data FROM pg_logical_slot_peek_changes('bai6', NULL, NULL, 'include-xids', '0');
SELECT pg_drop_replication_slot('bai6');
```

<details><summary>Đáp án</summary>

**11** dòng: giao dịch `INSERT` 3 hàng cho 5 dòng (`BEGIN`, 3 `INSERT`, `COMMIT`); giao dịch rollback cho 0; `DELETE` cho 3; `UPDATE` cho 3. Mỗi câu lệnh ngoài `BEGIN` là một transaction riêng (autocommit), nên có `BEGIN`/`COMMIT` riêng.

Dòng xóa chỉ có khóa: `table public.carts: DELETE: id[integer]:1`. Vì mặc định `REPLICA IDENTITY` là khóa chính, WAL không giữ giá trị cũ của các cột khác. Muốn consumer biết `qty` trước khi đổi, chạy `ALTER TABLE carts REPLICA IDENTITY FULL;`; sau đó `UPDATE carts SET qty = 100 WHERE id = 2` sẽ in `old-key: id[integer]:2 qty[integer]:99 new-tuple: id[integer]:2 qty[integer]:100`. Cái giá: WAL lớn hơn cho mọi `UPDATE`/`DELETE`.

</details>

### Dọn dẹp

```bash
docker rm -f pg_citus pg_gis pg_vec pg_ts pg_cdc
docker compose exec -T postgres psql -X -U lab -d lab -c "DROP DATABASE lab_dataarch"
```

---

## Tự đánh giá

- [ ] Giải thích được vì sao PK của bảng partition phải chứa khóa partition, và nêu hai cách giữ mã đơn duy nhất toàn sàn.
- [ ] Nhìn một plan và chỉ ra pruning xảy ra lúc plan, lúc khởi động executor, hay giữa lúc chạy (`Subplans Removed` vs `never executed`).
- [ ] Trình bày được thí nghiệm DELETE vs DROP bằng ba chỉ số: thời gian, WAL, dead tuple/kích thước, và vì sao đường cong quan trọng hơn con số tuyệt đối.
- [ ] Nêu được vì sao ngăn `DEFAULT` là bẫy, và job bảo trì partition gồm những bước nào.
- [ ] Lập được ma trận truy vấn để chọn distribution key, nhận ra hotspot do một giá trị key quá lớn.
- [ ] Giải thích co-location và vì sao `order_items` phải mang `shop_id` khi shard theo shop.
- [ ] Phát biểu grain của một fact bằng một câu, và giải thích unknown member cứu bao nhiêu tiền trong lab.
- [ ] Viết được job nạp idempotent, có đối soát, watermark theo thứ tự ghi nhận; biết lỗ hổng khi dữ liệu nguồn đổi trạng thái.
- [ ] Phân biệt `geography` và `geometry`; biết khi nào exact vector search là đủ; biết TimescaleDB tự động hóa những gì.
- [ ] Dùng phép thử ba câu để phản biện đề xuất "thêm một database".
- [ ] Giải thích CAP/PACELC bằng thao tác cụ thể của sàn; thiết kế saga có pivot và hành động bù idempotent.
- [ ] Biết CDC phát gì (chỉ thay đổi đã commit), vì sao slot nguy hiểm khi consumer chết, và vì sao outbox + CDC thường tốt hơn CDC thẳng trên bảng nghiệp vụ.

**Tiếp theo:** đem bộ đồ nghề này vào capstone [Social feed](../2-data-modeling/capstones/04-social-feed.md): fan-out khi ghi hay khi đọc là đúng câu hỏi "chọn C hay L" của mục 7, và bảng feed khổng lồ là ứng viên cho partition và sharding. Hoặc quay về [ROADMAP](../ROADMAP.md) để chọn hướng đào sâu tiếp theo.

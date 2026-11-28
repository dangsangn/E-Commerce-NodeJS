# 02 — Vận hành và hiệu năng

> Module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) dạy bạn làm **một query** nhanh. Doc này dạy bạn giữ cho **cả database** nhanh khi nó chạy 24/7 với dữ liệu thật.
>
> Đây là kiến thức mà thường không ai dạy — người ta học nó sau sự cố đầu tiên. Bạn có thể học trước.
>
> Sáu chủ đề, xếp theo thứ tự **khả năng làm sập hệ thống của bạn**: connection pool, VACUUM, transaction dài, cấu hình, partitioning, backup.

---

## Mục lục

1. [Connection pool — nguyên nhân sập số một](#1-connection-pool--nguyên-nhân-sập-số-một)
2. [VACUUM và bloat](#2-vacuum-và-bloat)
3. [Transaction dài — kẻ giết database âm thầm](#3-transaction-dài--kẻ-giết-database-âm-thầm)
4. [Cấu hình: mười tham số cốt lõi và sáu tham số bổ sung](#4-cấu-hình-mười-tham-số-cốt-lõi-và-sáu-tham-số-bổ-sung)
5. [Monitoring: những câu query bạn nên biết thuộc](#5-monitoring-những-câu-query-bạn-nên-biết-thuộc)
6. [Partitioning](#6-partitioning)
7. [Read replica](#7-read-replica)
8. [Backup và khôi phục](#8-backup-và-khôi-phục)
9. [Checklist trước khi lên production](#9-checklist-trước-khi-lên-production)
10. [Bài tập](#10-bài-tập)

---

## 1. Connection pool — nguyên nhân sập số một

### Vì sao connection ở Postgres đắt

Postgres dùng **một process riêng cho mỗi connection** (không phải thread). Mỗi process tốn ~5–10MB RAM và có chi phí context switch. Đây là khác biệt kiến trúc so với MySQL (thread-based) và là lý do connection management ở Postgres quan trọng hơn.

Kết quả: `max_connections = 100` là mặc định, và tăng nó lên 1000 **không** phải giải pháp — bạn sẽ hết RAM và context switching sẽ ăn hết CPU.

### Tính pool size đúng

Công thức được dùng rộng rãi (từ tài liệu HikariCP, và nó đúng với Postgres):

```
pool_size = số_core_CPU × 2 + số_đĩa_hiệu_dụng
```

Với server 4 core, SSD: `4 × 2 + 1 = 9`. **Khoảng 10 connection.**

Điều này **luôn** làm người ta bất ngờ. "Chỉ 10? Tôi có 500 user đồng thời!" Đúng vậy — và đó là điểm cốt lõi:

> Một query mất 5ms. Với 10 connection, bạn xử lý được **2.000 query/giây**. Với 500 user, mỗi user gửi 4 query/giây, bạn cần 2.000/giây. **Vừa đủ.**
>
> Tăng pool lên 100 không làm database nhanh hơn — nó chỉ làm 100 query **tranh nhau** 4 core, mỗi query chậm hơn, và tổng throughput **giảm**.

Đây là hiện tượng phản trực giác nhưng đo được: throughput đạt đỉnh ở pool size nhỏ rồi **giảm** khi tăng thêm. Bài tập 1 cho bạn tự thấy.

### Tính tổng cho nhiều instance

```
Tổng connection = số_pod × pool_size_mỗi_pod + connection cho migration + admin
```

Với 5 pod × 10 = 50, cộng buffer → `max_connections = 100` là hợp lý. Nếu bạn scale lên 30 pod, bạn cần **PgBouncer**, không phải tăng `max_connections`.

### Cấu hình pool trong Node.js

```typescript
import { Pool } from 'pg'

export const pool = new Pool({
  connectionString: process.env.DATABASE_URL,

  max: 10,                        // pool size — theo công thức trên
  min: 2,                         // giữ vài connection nóng
  idleTimeoutMillis: 30_000,      // thả connection rảnh sau 30s
  connectionTimeoutMillis: 5_000, // ⚠️ QUAN TRỌNG: fail nhanh nếu pool cạn

  // Timeout ở tầng server, áp cho mọi query
  statement_timeout: 10_000,      // hủy query chạy quá 10s
  query_timeout: 10_000,          // timeout phía client
  application_name: 'ecommerce-api',  // ⭐ hiện trong pg_stat_activity
})

// LUÔN xử lý lỗi ở tầng pool — nếu không, một lỗi connection làm crash process
pool.on('error', (err) => {
  logger.error('Unexpected pool error', err)
})
```

Ba tham số đáng nhấn mạnh:

- **`connectionTimeoutMillis`**: không có nó, khi pool cạn request sẽ chờ **vô hạn**. Toàn bộ API treo thay vì trả lỗi 503 để load balancer biết mà chuyển hướng
- **`statement_timeout`**: lưới an toàn chống một query lỗi ăn hết tài nguyên. Đặt nó, luôn luôn
- **`application_name`**: khi debug bằng `pg_stat_activity` (mục 5), bạn sẽ biết connection nào từ API, cái nào từ migration, cái nào từ ai đó đang mở `psql`. Chi tiết nhỏ, giá trị lớn lúc 3 giờ sáng

### Chuỗi sự cố kinh điển — nhận ra nó

```
1. Một query chậm xuất hiện (thiếu index, hoặc bảng phình)
2. Query giữ connection lâu hơn bình thường
3. Pool cạn
4. Request mới xếp hàng chờ connection
5. Không có connectionTimeout → chờ vô hạn
6. Health check cũng cần connection → cũng chờ → k8s tưởng pod chết
7. k8s restart pod → connection mới ập vào → DB càng tải
8. 💥 Sập lan (cascading failure)
```

Ba điểm chặn: `connectionTimeoutMillis` chặn ở bước 5, `statement_timeout` chặn ở bước 2, health check **không dùng DB** chặn ở bước 6.

Điểm cuối đáng nhấn: health check của bạn nên có hai mức — *liveness* (process còn sống, **không** query DB) và *readiness* (sẵn sàng nhận traffic, có thể query DB). Trộn hai cái làm k8s restart pod khi DB chậm, làm mọi thứ tệ hơn.

### PgBouncer — khi nào cần

PgBouncer là proxy gom connection: 500 client → 20 connection thật tới Postgres.

**Cần khi:** nhiều instance app (serverless, nhiều pod), hoặc `max_connections` không đủ.

Ba chế độ:
| Chế độ | Nghĩa | Lưu ý |
| --- | --- | --- |
| `session` | Một connection cho cả session client | Ít lợi ích |
| `transaction` | ⭐ Trả connection sau mỗi transaction | Dùng cái này. **Nhưng:** mọi trạng thái gắn với *session* không sống qua ranh giới transaction |
| `statement` | Trả sau mỗi câu | Không dùng được transaction |

Cảnh báo về `transaction` mode: sau mỗi transaction, connection thật được trao cho client khác. Mọi thứ gắn với **session** vì thế mất đi — hoặc tệ hơn, ở lại trên connection và áp lên client kế tiếp:

- `SET lock_timeout = ...` / `SET statement_timeout = ...` (không có `LOCAL`)
- `pg_advisory_lock` bản session
- `LISTEN`/`NOTIFY`, temp table, cursor `WITH HOLD`

Trong code chạy qua PgBouncer, dùng bản **theo transaction**: `SET LOCAL ...`, `pg_advisory_xact_lock(...)` — chúng hoạt động đúng.

(Tài liệu cũ hay ghi thêm "mất prepared statement". Điều đó đúng tới PgBouncer 1.20; từ **1.21** (2023), bật `max_prepared_statements` là PgBouncer hỗ trợ prepared statement ở mức protocol — thứ driver `pg` dùng khi bạn đặt `name` cho query. Kiểm tra version PgBouncer của bạn trước khi tin lời khuyên nào.)

Hệ quả quan trọng nhất: **migration runner phải kết nối thẳng Postgres, không qua PgBouncer transaction mode.** Nó cần đúng ba thứ mà mode này phá: advisory lock giữ suốt cả lượt chạy, `SET lock_timeout` cho cả phiên, và `CREATE INDEX CONCURRENTLY` chạy ngoài transaction (module [DDL và migration](01-ddl-and-migrations.md)). Cấp cho migration một connection string riêng trỏ thẳng tới Postgres.

---

## 2. VACUUM và bloat

### Vì sao cần VACUUM

Nhớ MVCC (module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 2): `UPDATE` không sửa tại chỗ, nó tạo phiên bản mới. Phiên bản cũ trở thành **dead tuple**.

```
UPDATE inventories SET stock_reserved = 5 WHERE sku_id = 'X';
→ hàng cũ: dead tuple (còn chiếm chỗ trên đĩa)
→ hàng mới: live tuple
```

`VACUUM` đánh dấu chỗ của dead tuple là **tái sử dụng được**.

**Nếu không VACUUM:**
- Bảng phình mãi (bloat) — kích thước tăng dù số hàng không đổi
- Query chậm dần — phải đọc nhiều page hơn cho cùng lượng dữ liệu
- Index cũng phình theo
- Cuối cùng: **transaction ID wraparound** — Postgres sẽ **từ chối mọi ghi** để bảo vệ dữ liệu. Đây là sự cố nghiêm trọng và cần downtime để sửa

### VACUUM vs VACUUM FULL

| | `VACUUM` | `VACUUM FULL` |
| --- | --- | --- |
| Đòi lại dung lượng cho OS | ❌ Chỉ tái dùng nội bộ | ✅ Có |
| Lock | Nhẹ, **không chặn đọc/ghi** | `ACCESS EXCLUSIVE` — **chặn tất cả** |
| Thời gian | Nhanh | Có thể **hàng giờ** trên bảng lớn |
| Cần dung lượng thêm | Không | Gấp đôi kích thước bảng |
| Dùng khi | Thường xuyên (autovacuum lo) | Gần như không bao giờ ở production |

**Đừng chạy `VACUUM FULL` ở production.** Dùng `pg_repack` (extension) — nó làm cùng việc mà gần như không lock.

### Autovacuum và cách tune cho bảng nóng

Autovacuum bật mặc định. Nó kích hoạt khi:

```
dead_tuples > autovacuum_vacuum_threshold
              + autovacuum_vacuum_scale_factor × số_hàng_bảng
            = 50 + 0.2 × số_hàng           (mặc định)
```

**Vấn đề với bảng lớn:** bảng 10 triệu hàng cần **2 triệu** dead tuple mới vacuum. Trong lúc đó, bảng đã phình 20%.

**Vấn đề với bảng nóng:** `inventories` bị `UPDATE` liên tục — mỗi lần bán hàng. Bảng nhỏ (vài nghìn hàng) nhưng sinh dead tuple cực nhanh.

Tune riêng cho từng bảng:

```sql
-- Bảng UPDATE nhiều: vacuum sớm và thường xuyên hơn
ALTER TABLE inventories SET (
  autovacuum_vacuum_scale_factor = 0.02,   -- 2% thay vì 20%
  autovacuum_vacuum_cost_delay = 0,        -- vacuum nhanh hết mức
  autovacuum_analyze_scale_factor = 0.02,  -- cập nhật statistics cũng thường xuyên
  fillfactor = 80                          -- chừa 20% mỗi page cho UPDATE kiểu HOT (xem dưới)
);

-- Bảng append-only (log): gần như không có dead tuple để dọn, nhưng vẫn cần vacuum
-- để freeze và cập nhật visibility map. Từ PG13, INSERT cũng kích hoạt autovacuum —
-- ngưỡng do autovacuum_vacuum_INSERT_scale_factor quyết định, không phải vacuum_scale_factor:
ALTER TABLE key_token_used_tokens SET (
  autovacuum_vacuum_insert_scale_factor = 0.05,  -- mặc định 0.2
  autovacuum_freeze_max_age = 100000000
);
```

**`fillfactor` và HOT update.** Khi `UPDATE` không đổi cột nào có index **và** phiên bản mới vừa chỗ trong cùng page, Postgres làm *HOT update* (Heap-Only Tuple): không phải ghi thêm vào index nào, ít WAL hơn, và phiên bản cũ được dọn ngay trong page mà không cần chờ VACUUM. Bảng nạp đầy 100% (mặc định) thì page không còn chỗ, nên gần như mọi UPDATE phải sang page khác — không HOT. `inventories` là ứng viên lý tưởng: `stock_reserved` đổi liên tục và **không** có index.

**Phải thấy** (thí nghiệm: hai bảng 50.000 hàng giống nhau, `UPDATE ... SET stock_reserved = stock_reserved + 1` trên 5.000 hàng, rồi đọc `pg_stat_user_tables`):

```
 relname | n_tup_upd | n_tup_hot_upd
---------+-----------+---------------
 inv100  |      5000 |             0      ← fillfactor mặc định (100)
 inv80   |      5000 |          5000      ← fillfactor = 80
```

Hai lưu ý: `fillfactor` chỉ áp cho page **mới ghi** — bảng đang có dữ liệu cần rewrite (`pg_repack`) mới hưởng. Và nếu sau này bạn thêm index lên `stock_reserved`, mọi UPDATE cột đó hết HOT.

> **Đây là một trong những tune có tác động lớn nhất và ít người làm.** Bảng `inventories` với setting mặc định sẽ phình và query tồn kho chậm dần — đúng cái bảng bạn cần nhanh nhất.

### Kiểm tra bloat

```sql
SELECT
  relname,
  n_live_tup, n_dead_tup,
  round(100.0 * n_dead_tup / nullif(n_live_tup + n_dead_tup, 0), 1) AS dead_pct,
  last_autovacuum, last_autoanalyze
FROM pg_stat_user_tables
WHERE n_dead_tup > 1000
ORDER BY n_dead_tup DESC;
```

`dead_pct > 20%` liên tục = autovacuum không theo kịp → tune bảng đó.

---

## 3. Transaction dài — kẻ giết database âm thầm

Đây là sự cố khó chẩn đoán nhất, và nó xứng đáng có mục riêng.

### Vì sao một transaction mở gây hại toàn hệ thống

`VACUUM` **không thể** dọn dead tuple có thể còn được transaction nào đó nhìn thấy. Một transaction mở từ 2 giờ trước nghĩa là: **mọi** dead tuple sinh ra trong 2 giờ đó, **trên toàn bộ database**, không dọn được.

Chính xác hơn, một transaction "giữ chân" VACUUM khi nó rơi vào một trong hai trường hợp (xem cột `backend_xmin` / `backend_xid` trong `pg_stat_activity`):

| Trường hợp | Khi nào |
| --- | --- |
| Đang giữ **snapshot** (`backend_xmin`) | `REPEATABLE READ`/`SERIALIZABLE`: suốt transaction, từ câu đầu tiên. `READ COMMITTED`: chỉ **trong lúc một câu đang chạy** (hoặc có cursor đang mở) |
| Đã được cấp **XID** (`backend_xid`) | Từ lúc transaction ghi bất cứ thứ gì (`INSERT`/`UPDATE`/`DELETE`, hay gọi `pg_current_xact_id()`) cho tới khi kết thúc — bất kể isolation level |

Nên một `BEGIN; SELECT 1;` bị bỏ quên ở `READ COMMITTED` thì **không** chặn VACUUM (dù vẫn giữ connection và lock). Nhưng bug thật hiếm khi vô hại thế: endpoint quên `COMMIT` thường đã `UPDATE` gì đó → có XID → chặn VACUUM toàn database. Bài 3 cho bạn thấy cả ba trường hợp.

Kết quả: bảng phình, query chậm dần, và không ai hiểu tại sao — vì thủ phạm là một `BEGIN` bị quên `COMMIT` ở một endpoint ít dùng.

### Tìm nó

```sql
SELECT pid, application_name, state,
       now() - xact_start AS transaction_age,
       now() - state_change AS idle_time,
       left(query, 60) AS last_query
FROM pg_stat_activity
WHERE xact_start IS NOT NULL
  AND now() - xact_start > interval '1 minute'
ORDER BY xact_start;
```

Chú ý `state = 'idle in transaction'` — đó là dấu hiệu chắc chắn của bug: transaction mở nhưng không làm gì. Nguyên nhân điển hình: code gọi API bên ngoài trong transaction (module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 11 bẫy 3), hoặc quên `release()`.

### Phòng ở tầng server

```sql
-- Tự hủy transaction idle quá 60 giây (PG9.6+)
ALTER DATABASE ecommerce SET idle_in_transaction_session_timeout = '60s';

-- Tự hủy query chạy quá 30 giây
ALTER DATABASE ecommerce SET statement_timeout = '30s';
```

`idle_in_transaction_session_timeout` là tham số bảo vệ tốt nhất mà ít người bật. Nó biến một bug âm thầm thành một lỗi rõ ràng trong log — và lỗi rõ ràng thì sửa được.

Với các job chạy lâu (migration, báo cáo), override riêng: `SET LOCAL statement_timeout = '10min'`.

---

## 4. Cấu hình: mười tham số cốt lõi và sáu tham số bổ sung

Mặc định của Postgres cực kỳ bảo thủ (được thiết kế để chạy trên máy nhỏ). Với server 8GB RAM, 4 core (mặc định theo PG18):

| Tham số | Mặc định | Đề xuất | Vì sao |
| --- | --- | --- | --- |
| `shared_buffers` | 128MB | **2GB** (25% RAM) | Cache của Postgres. Tham số quan trọng nhất |
| `effective_cache_size` | 4GB | **6GB** (75% RAM) | *Gợi ý* cho planner về tổng cache (kể cả OS). Không cấp phát thật |
| `work_mem` | 4MB | **32MB** | RAM cho mỗi sort/hash. ⚠️ **Nhân với số operation đồng thời** |
| `maintenance_work_mem` | 64MB | **512MB** | Cho `CREATE INDEX`, `VACUUM` — tăng nhiều là an toàn |
| `max_connections` | 100 | **100** | Giữ nguyên; dùng pool (mục 1) |
| `random_page_cost` | 4.0 | **1.1** | ⭐ Mặc định giả định đĩa HDD. Với SSD, 1.1 đúng hơn — và nó làm planner **chịu dùng index** hơn |
| `effective_io_concurrency` | 16 (PG18; trước đó 1) | **200** | SSD xử lý nhiều I/O song song |
| `wal_compression` | off | **on** | Giảm WAL, giảm tải replication |
| `checkpoint_completion_target` | 0.9 | 0.9 | Giữ nguyên |
| `default_statistics_target` | 100 | 100 (giữ) | Đây là tham số **toàn cục** — tăng nó làm `ANALYZE` mọi bảng chậm hơn. Cột nào phân bố lệch làm planner đoán sai thì tăng **riêng cột đó**: `ALTER TABLE orders ALTER COLUMN status SET STATISTICS 500;` |

### Sáu tham số bổ sung — an toàn vận hành

Bảng trên lo **tốc độ**. Bảng này lo **sống sót và chẩn đoán được**:

| Tham số | Mặc định | Đề xuất | Vì sao |
| --- | --- | --- | --- |
| `max_wal_size` | 1GB | **4–8GB** | Quá nhỏ → checkpoint dồn dập khi ghi nhiều (log báo `checkpoints are occurring too frequently`), mỗi checkpoint là một đợt I/O lớn |
| `log_lock_waits` | off | **on** | Log mọi lần chờ lock quá `deadlock_timeout` (1s) — chính là dấu vết của kịch bản `ALTER TABLE` xếp hàng ở module [DDL và migration](01-ddl-and-migrations.md) |
| `track_io_timing` | off | **on** | Cho `EXPLAIN (ANALYZE, BUFFERS)` và `pg_stat_statements` biết thời gian **chờ đĩa**, không chỉ số block. Chi phí rất nhỏ trên phần cứng hiện đại (kiểm bằng `pg_test_timing`) |
| `transaction_timeout` | 0 (tắt) | ví dụ **10min** | PG17+. Giới hạn tổng thời gian một transaction — chặn cả loại transaction "bận rộn" kéo dài mà `idle_in_transaction_session_timeout` không bắt được |
| `autovacuum_vacuum_cost_limit` | -1 (= `vacuum_cost_limit` = 200) | **1000–2000** | Ngân sách I/O của autovacuum, **chia chung cho mọi worker**. 200 là cho đĩa quay; trên SSD nó làm autovacuum không theo kịp bảng nóng |
| `autovacuum_vacuum_insert_scale_factor` | 0.2 | giữ toàn cục, **giảm theo bảng** cho bảng append-only | Xem mục 2 — bảng log chỉ `INSERT` cần vacuum để freeze |

### `random_page_cost` — tham số đáng đổi nhất

Mặc định 4.0 nghĩa là "đọc random đắt gấp 4 lần đọc tuần tự" — đúng với ổ cứng cơ. Với SSD, tỷ lệ thật gần 1.1.

Hệ quả thực tế: với mặc định 4.0, planner **đánh giá quá cao** chi phí Index Scan (vì index scan là random I/O) và chọn Seq Scan trong những trường hợp index tốt hơn. Đổi xuống 1.1 thường làm nhiều query nhanh hơn ngay mà **không cần thêm index nào**.

Nếu bạn thấy planner "cố tình không dùng index" (module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) mục 7 lý do 4) và bạn đang chạy SSD, đây là chỗ kiểm tra đầu tiên.

### Cảnh báo về `work_mem`

`work_mem` được cấp **cho mỗi sort/hash operation**, không phải mỗi connection. Một query có 3 sort × 10 connection = **30 × work_mem**. Đặt 256MB rồi có 20 query phức tạp đồng thời = 15GB → OOM.

Cách an toàn: giữ `work_mem` toàn cục vừa phải (32MB), và tăng cục bộ khi cần:
```sql
SET LOCAL work_mem = '256MB';    -- chỉ cho transaction này
-- rồi chạy query báo cáo nặng
```

### Công cụ

**pgtune** (pgtune.leopard.in.ua) sinh cấu hình theo cấu hình máy. Điểm khởi đầu tốt. Nhưng luôn **đo lại** sau khi đổi — cấu hình tốt phụ thuộc workload của bạn, không chỉ hardware.

---

## 5. Monitoring: những câu query bạn nên biết thuộc

### 1. Query chậm nhất (cần `pg_stat_statements`)

```sql
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
-- Cần thêm vào postgresql.conf: shared_preload_libraries = 'pg_stat_statements'
```

```sql
SELECT
  round(total_exec_time::numeric, 0) AS total_ms,
  calls,
  round(mean_exec_time::numeric, 2)  AS mean_ms,
  round((100 * total_exec_time / sum(total_exec_time) OVER ())::numeric, 1) AS pct,
  left(query, 80) AS query
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 20;
```

> **Đây là câu query giá trị nhất trong toàn bộ doc này.**
>
> Nó cho bạn biết **thời gian DB đi đâu**. Và câu trả lời hầu như luôn gây bất ngờ: không phải query báo cáo 2 giây chạy mỗi giờ, mà là query 5ms chạy 200.000 lần/giờ. Tối ưu query đó từ 5ms xuống 2ms tiết kiệm nhiều hơn tối ưu query báo cáo xuống 0.
>
> Sắp theo `total_exec_time` (không phải `mean_exec_time`) là điểm cốt lõi — nó đo **tổng tác động**, không phải độ chậm của một lần chạy.

### 2. Ai đang chạy gì (dùng khi có sự cố)

```sql
SELECT pid, application_name, state,
       now() - query_start AS duration,
       wait_event_type, wait_event,
       left(query, 60) AS query
FROM pg_stat_activity
WHERE state <> 'idle' AND pid <> pg_backend_pid()
ORDER BY query_start;
```

`wait_event_type = 'Lock'` → đang chờ lock (module [DDL và migration](01-ddl-and-migrations.md) mục 2). `'IO'` → chờ đĩa. `NULL` → đang thực sự chạy.

### 3. Tỷ lệ cache hit

```sql
SELECT
  round(100.0 * sum(heap_blks_hit) / nullif(sum(heap_blks_hit + heap_blks_read), 0), 2) AS cache_hit_pct
FROM pg_statio_user_tables;
```

Nên **> 99%**. Thấp hơn = `shared_buffers` không đủ, hoặc working set lớn hơn RAM.

### 4. Kích thước bảng và index

```sql
SELECT
  relname,
  pg_size_pretty(pg_total_relation_size(oid))  AS total,
  pg_size_pretty(pg_relation_size(oid))        AS table_only,
  pg_size_pretty(pg_indexes_size(oid))         AS indexes
FROM pg_class
WHERE relkind = 'r' AND relnamespace = 'public'::regnamespace
ORDER BY pg_total_relation_size(oid) DESC
LIMIT 20;
```

Nếu `indexes` > `table_only` × 2, bạn có quá nhiều index (module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) mục 9).

### 5. Ai đang giữ chân VACUUM — và còn bao xa tới wraparound

Transaction dài (mục 3) không phải thủ phạm duy nhất. Hai thứ nữa giữ dead tuple và **không hiện trong `pg_stat_activity`**:

```sql
-- a. Tuổi XID: khoảng cách tới transaction ID wraparound (~2,1 tỷ)
SELECT datname, age(datfrozenxid) AS xid_age,
       round(100.0 * age(datfrozenxid) / 2147483648, 2) AS pct_wraparound
FROM pg_database ORDER BY xid_age DESC;

-- b. Replication slot: slot không ai dùng giữ WAL mãi mãi (và giữ xmin nếu có)
SELECT slot_name, slot_type, active,
       pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained_wal,
       xmin, catalog_xmin
FROM pg_replication_slots;

-- c. Prepared transaction (2PC) bị bỏ quên: chặn VACUUM và giữ lock, mà KHÔNG có session nào
SELECT gid, prepared, owner, database, age(transaction) AS xid_age
FROM pg_prepared_xacts;
```

Hai cái bẫy đã kiểm chứng:

- Một physical slot tạo ra rồi bỏ đó (`active = f`) giữ lại `retained_wal = 48 MB` chỉ sau một câu `UPDATE` 50.000 hàng — và con số này tăng mãi cho tới khi **đầy đĩa**. Slot không dùng nữa: `SELECT pg_drop_replication_slot('tên')`. Từ PG13 có thể đặt trần bằng `max_slot_wal_keep_size`
- Một `PREPARE TRANSACTION` bị bỏ quên làm `VACUUM` báo `100 are dead but not yet removable`, trong khi `pg_stat_activity` **không có** session nào giữ `backend_xmin`/`backend_xid`. Bạn sẽ đi tìm transaction dài và không thấy gì. Dọn bằng `ROLLBACK PREPARED 'gid'` (hoặc `COMMIT PREPARED` nếu chắc chắn). Nếu app không dùng 2PC, giữ `max_prepared_transactions = 0` (mặc định) là cách phòng tốt nhất

### Các chỉ số nên đưa vào dashboard

Các ngưỡng dưới đây là **điểm xuất phát hợp lý** cho một hệ thống chưa có số đo. Khi đã có vài tuần dữ liệu, thay chúng bằng ngưỡng rút ra từ baseline và SLO của chính bạn — cách làm ở [Bốn bài trực ca](04-production-drills.md).

| Chỉ số | Ngưỡng báo động |
| --- | --- |
| Số connection đang dùng / `max_connections` | > 80% |
| Transaction dài nhất | > 5 phút |
| Tỷ lệ dead tuple bảng nóng nhất | > 20% |
| Replication lag (nếu có replica) | > 10 giây |
| Tuổi XID (`age(datfrozenxid)`) | > 500 triệu — autovacuum đáng lẽ đã freeze từ 200 triệu (`autovacuum_freeze_max_age`); vượt xa nghĩa là có thứ đang chặn nó |
| WAL bị slot giữ lại; có slot `active = f` | > vài GB, hoặc bất kỳ slot nào inactive quá 1 giờ |
| Prepared transaction | Bất kỳ cái nào tồn tại quá vài phút |
| Dung lượng đĩa trống (từ metric OS / cloud — Postgres không tự biết) | < 20%. Đầy đĩa làm Postgres **dừng ghi** |

---

## 6. Partitioning

### Nó là gì và giải quyết vấn đề gì

Chia một bảng logic thành nhiều bảng vật lý theo một khóa:

```sql
CREATE TABLE orders (
  id           uuid NOT NULL,
  created_at   timestamptz NOT NULL,
  user_id      uuid NOT NULL,
  ...
  PRIMARY KEY (id, created_at)     -- ⚠️ khóa partition PHẢI nằm trong PK
) PARTITION BY RANGE (created_at);

CREATE TABLE orders_2026_01 PARTITION OF orders
  FOR VALUES FROM ('2026-01-01') TO ('2026-02-01');
CREATE TABLE orders_2026_02 PARTITION OF orders
  FOR VALUES FROM ('2026-02-01') TO ('2026-03-01');
```

Ba lợi ích:

| Lợi ích | Chi tiết |
| --- | --- |
| **Partition pruning** | `WHERE created_at >= '2026-02-01'` chỉ quét partition tháng 2 |
| **Xóa dữ liệu cũ tức thì** | `DROP TABLE orders_2023_01` — vài millisecond, thay vì `DELETE` hàng giờ + bloat (số đo thật trên lab ở [Chọn kiến trúc dữ liệu](../8-specialized/02-data-architecture.md)) |
| **Bảo trì theo phần** | `VACUUM`/`REINDEX` từng partition, mỗi cái nhỏ và nhanh |

Lợi ích thứ hai thường là lý do thật để partition. `DELETE FROM orders WHERE created_at < '2023-01-01'` trên 50 triệu hàng: hàng giờ, sinh dead tuple khổng lồ, cần vacuum lâu. `DROP TABLE` partition: tức thì, không dead tuple.

### Cái giá — đọc kỹ trước khi làm

| Chi phí | Chi tiết |
| --- | --- |
| **Khóa partition phải nằm trong PK và mọi UNIQUE constraint** | `PRIMARY KEY (id, created_at)` thay vì `(id)` — ảnh hưởng mọi FK trỏ tới bảng này |
| **FK trỏ TỚI bảng partition bị giới hạn** | Trước PG12 là không được; nay được nhưng phải khớp khóa partition |
| Cần tự tạo partition mới | Job hoặc `pg_partman` |
| Query không có khóa partition → quét **mọi** partition | Chậm hơn bảng thường |
| Quá nhiều partition (>1000) làm planner chậm | Giữ số partition hợp lý |

Chi phí đầu tiên là chi phí lớn nhất và hay bị bỏ qua: nếu `orders` được partition theo `created_at`, thì `order_items.order_id` không thể FK đơn giản tới `orders(id)` nữa — bạn cần cả `created_at` trong FK. Điều này lan ra toàn schema.

### Khi nào partition — và khi nào không

**Nên khi:** bảng > 50–100GB, có khóa thời gian tự nhiên, và bạn **xóa dữ liệu cũ định kỳ**.

**Trong dự án này, ứng viên theo thứ tự:**
1. `key_token_used_tokens` — append-only, lớn nhanh nhất, và xóa được sau 30 ngày. **Đây là chỗ bắt đầu tốt nhất** vì nó không có FK trỏ tới nó
2. `outbox_events` — cũng append-only, xóa được sau khi publish
3. `orders` / `order_items` — chỉ khi > 50GB, và cân nhắc kỹ vấn đề FK

> **Đừng partition sớm.** Nó thêm phức tạp thật vào schema và ảnh hưởng FK. Bảng 5GB không cần partition. Đợi tới khi bạn **có vấn đề đo được**, và bắt đầu từ bảng không có FK trỏ tới.

---

## 7. Read replica

### Cách hoạt động

Postgres streaming replication: primary gửi WAL sang replica, replica áp lại. Replica **chỉ đọc**, trễ vài millisecond tới vài giây.

```
     ┌─────────┐   WAL    ┌─────────┐
     │ PRIMARY │ ───────> │ REPLICA │
     │ đọc/ghi │          │chỉ đọc  │
     └─────────┘          └─────────┘
```

### Cái bẫy: replication lag

```
t=0ms   User cập nhật profile     → PRIMARY
t=5ms   Redirect, load profile    → REPLICA (chưa nhận WAL)
        → user thấy dữ liệu CŨ
        → "Tôi đã lưu mà không thấy đổi!"
```

Bốn cách xử lý:

| Cách | Chi tiết |
| --- | --- |
| **Read-your-own-writes** | Sau khi user ghi, đọc từ primary trong N giây (đánh dấu trong session) |
| Chỉ dùng replica cho **báo cáo và analytics** | ⭐ An toàn nhất. Không có user nào chờ dữ liệu tức thì |
| Replica đồng bộ với `synchronous_commit = remote_apply` | Primary chờ replica **áp xong** rồi mới báo commit → đọc ngay ở replica là thấy. Ghi chậm hơn nhiều, và replica sập là ghi treo. (`on` thì **không đủ**: nó chỉ chờ replica *ghi WAL xuống đĩa*, chưa chờ áp) |
| Kiểm tra lag rồi mới route | Phức tạp, nhưng linh hoạt |

> **Khuyến nghị:** dùng replica cho **báo cáo, dashboard admin, export** — nơi trễ 2 giây không ai để ý. Giữ mọi thứ user-facing trên primary cho tới khi bạn thật sự cần scale đọc.

Đây là lời khuyên bảo thủ có chủ đích: bug "tôi lưu rồi mà không thấy" cực khó debug và làm mất niềm tin của user, còn lợi ích scale thì thường chưa cần thiết ở giai đoạn này.

Khác biệt giữa `on` và `remote_apply` đo được. Thí nghiệm: một replica đồng bộ đặt `recovery_min_apply_delay = '3s'` (giả lập replica áp chậm), `INSERT` ở primary rồi đọc ngay ở replica:

```
on:           commit 27ms,   replica thấy: 0 hàng   ← commit xong nhưng replica CHƯA áp
remote_apply: commit 3015ms, replica thấy: 1 hàng   ← commit chờ replica áp xong
```

### Theo dõi lag

```sql
-- Trên replica
-- (now() - pg_last_xact_replay_timestamp() đứng riêng sẽ TĂNG MÃI khi primary rảnh —
--  không có transaction mới để áp — dù replica đã theo kịp hoàn toàn. Thí nghiệm:
--  primary rảnh 26 giây → công thức trần báo lag 26 giây, công thức dưới báo 0.)
SELECT CASE WHEN pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn()
            THEN interval '0'
            ELSE now() - pg_last_xact_replay_timestamp()
       END AS replication_lag;

-- Trên primary
SELECT client_addr, state,
       pg_wal_lsn_diff(sent_lsn, replay_lsn) AS lag_bytes
FROM pg_stat_replication;
```

---

## 8. Backup và khôi phục

### Ba phương pháp

| Phương pháp | Lệnh | Ưu | Nhược |
| --- | --- | --- | --- |
| **Logical dump** | `pg_dump` | Đơn giản, chọn được bảng, chuyển version được | Chậm khôi phục; chỉ về được thời điểm dump |
| **Physical backup** | `pg_basebackup` | Nhanh, toàn bộ cluster | Cùng version/kiến trúc |
| **PITR** | `pg_basebackup` + WAL archive | ⭐ Khôi phục về **bất kỳ giây nào** | Cấu hình phức tạp hơn |

```bash
# Logical dump, định dạng custom (nén, khôi phục song song được)
pg_dump -Fc -f backup.dump ecommerce

# ⚠️ pg_dump KHÔNG chứa role/user và quyền cấp ở mức cluster — dump riêng
pg_dumpall --globals-only -f globals.sql

# Khôi phục với 4 job song song (chạy globals.sql trước, để role đã tồn tại)
pg_restore -d ecommerce -j 4 backup.dump

# Chỉ schema, không dữ liệu — hữu ích để so schema giữa các môi trường
pg_dump --schema-only -f schema.sql ecommerce
```

Lệnh `--schema-only` rất hữu dụng trong thực tế: chạy nó ở dev và production rồi `diff` — bạn sẽ tìm ra ngay những chỗ schema đã lệch (thường là do vi phạm quy tắc "đừng sửa migration đã chạy" ở module [DDL và migration](01-ddl-and-migrations.md)).

Quên `--globals-only` là lỗi kinh điển: restore xong, mọi `GRANT ... TO app_user` báo `role "app_user" does not exist`, app không kết nối được.

### Ở production: đừng tự viết script backup

`pg_basebackup` + `archive_command` tự viết là đủ để **học** (bài 6). Ở production, dùng công cụ chuyên dụng — **pgBackRest** hoặc **WAL-G** — chúng lo nén, mã hóa, đẩy lên S3/GCS, backup song song, kiểm tra toàn vẹn, xoay vòng giữ bản cũ, và khôi phục PITR bằng một lệnh. Nếu dùng dịch vụ managed (RDS, Cloud SQL), PITR có sẵn — nhưng **diễn tập khôi phục** vẫn là việc của bạn.

Từ PG17, `pg_basebackup` có **incremental backup** gốc: chỉ chép các block đã đổi kể từ backup trước (cần `summarize_wal = on`), rồi `pg_combinebackup` ghép lại thành bản đầy đủ để khôi phục:

```bash
pg_basebackup -D incr1 --incremental=base/backup_manifest -c fast
pg_combinebackup base incr1 -o full1      # full1 là một data directory khôi phục được
```

Diễn tập đầy đủ (full → incremental → ghép → kiểm → khởi động) ở [Backup, PITR và replication](03-recovery-and-replication.md).

### PITR — vì sao nó quan trọng

Kịch bản: 14:32 ai đó chạy `UPDATE products SET price = 0` **thiếu `WHERE`**. Bạn phát hiện lúc 14:45.

Với dump hằng đêm: mất 14 tiếng dữ liệu.
Với PITR: khôi phục về **14:31:59**. Mất 13 phút.

Khác biệt giữa "một sự cố" và "một thảm họa".

### Điều quan trọng nhất về backup

> **Một backup chưa từng được thử khôi phục thì không phải backup — nó là một file bạn hy vọng dùng được.**

Lịch đề nghị:
- Backup: hằng ngày (tự động)
- **Test khôi phục: hằng tháng**, vào một database riêng, đo cả thời gian
- Ghi lại RTO (bao lâu để khôi phục) và RPO (mất bao nhiêu dữ liệu)

Biết RTO/RPO của mình bằng số là dấu hiệu bạn thật sự vận hành hệ thống, không chỉ chạy nó.

---

## 9. Checklist trước khi lên production

### Cấu hình
- [ ] `shared_buffers` ≈ 25% RAM
- [ ] `random_page_cost = 1.1` (nếu SSD)
- [ ] `statement_timeout` và `idle_in_transaction_session_timeout` đã đặt
- [ ] `max_connections` khớp với tổng pool của mọi instance
- [ ] `log_min_duration_statement = 1000` (log query > 1s)
- [ ] Timezone của database là UTC

### Connection
- [ ] Pool size theo công thức, **không** phải "càng nhiều càng tốt"
- [ ] `connectionTimeoutMillis` đã đặt
- [ ] `pool.on('error')` đã xử lý
- [ ] `application_name` đã đặt
- [ ] Liveness probe **không** query DB

### Bảo trì
- [ ] `pg_stat_statements` đã bật
- [ ] Autovacuum đã tune cho bảng nóng (`inventories`, `carts`)
- [ ] Có job dọn: reservation hết hạn, token cũ, idempotency key cũ, outbox đã publish

### Backup
- [ ] Backup tự động hằng ngày (pgBackRest / WAL-G / PITR của dịch vụ managed)
- [ ] `pg_dumpall --globals-only` (role, quyền) nằm trong quy trình backup
- [ ] WAL archive cho PITR, có `archive_timeout`
- [ ] **Đã thử khôi phục thành công ít nhất một lần**
- [ ] Biết RTO và RPO bằng số

### Bảo mật
- [ ] App dùng user **không phải** superuser
- [ ] User app chỉ có quyền cần thiết (không `DROP TABLE`)
- [ ] SSL bắt buộc cho connection từ ngoài
- [ ] Mật khẩu DB trong secret manager, không trong `.env` commit vào git
- [ ] Migration dùng user riêng (có DDL), app dùng user riêng (chỉ DML)

Điểm cuối là thói quen tốt ít người làm: nếu user của app không có quyền `ALTER TABLE`, thì một lỗ SQL injection cũng không thể `DROP TABLE`.

### Quan sát
- [ ] Dashboard các chỉ số ở mục 5 (gồm tuổi XID, replication slot, dung lượng đĩa)
- [ ] Alert khi connection > 80%, khi transaction > 5 phút
- [ ] Slow query log được review định kỳ

---

## 10. Bài tập

### Bài 1 — Tìm pool size tối ưu bằng thực nghiệm (⭐ bài phản trực giác)

Dùng `pgbench` hoặc script Node:

```bash
docker compose exec postgres createdb -U lab bench           # DB riêng, không làm bẩn DB lab
docker compose exec postgres pgbench -U lab -i -s 50 bench    # khởi tạo (~750 MB)
docker compose exec postgres pgbench -U lab -c 5   -T 30 bench
docker compose exec postgres pgbench -U lab -c 10  -T 30 bench
docker compose exec postgres pgbench -U lab -c 20  -T 30 bench
docker compose exec postgres pgbench -U lab -c 50  -T 30 bench
docker compose exec postgres pgbench -U lab -c 100 -T 30 bench
# xong bài: docker compose exec postgres dropdb -U lab bench
```

Vẽ đồ thị `concurrency` vs `TPS` (transaction/giây) và vs `latency`.

**Tìm điểm mà TPS ngừng tăng.** Đó là pool size tối ưu — và nó thường nhỏ hơn nhiều so với bạn nghĩ. Rồi so với công thức `core × 2 + đĩa`. Khớp không?

Sau đó xem `latency` ở `c=100`: nó tăng bao nhiêu lần so với `c=10` trong khi TPS gần như không đổi? Đây là dữ liệu để bạn phản biện khi ai đó đòi tăng pool size.

<details><summary>Đáp án</summary>

Chọn điểm nhỏ nhất gần vùng TPS đạt đỉnh mà p95 và lỗi vẫn nằm trong mục tiêu. Ví dụ nếu c=20 và c=50 có TPS gần nhau nhưng c=50 có p95 cao hơn, c=20 là lựa chọn mẫu. Đo nhiều lượt sau warm-up và so tăng latency bằng tỷ lệ `latency_c100 / latency_c10`. Tính cả số kết nối từ mọi replica của ứng dụng. Công thức theo số core cho điểm bắt đầu để đo.

</details>

### Bài 2 — Tạo bloat rồi dọn

```sql
-- 1. Tắt autovacuum cho một bảng test
ALTER TABLE test_bloat SET (autovacuum_enabled = false);

-- 2. UPDATE cùng hàng 100.000 lần
-- 3. Đo kích thước bảng và n_dead_tup
-- 4. Đo thời gian một query SELECT
-- 5. VACUUM (không FULL) → đo lại kích thước và query
-- 6. VACUUM FULL → đo lại
```

Trả lời:
- Sau `VACUUM` thường, kích thước bảng có giảm? **Vì sao?**
- Query nhanh lên sau bước nào?
- Sau `VACUUM FULL`, kích thước giảm bao nhiêu?
- Trong lúc `VACUUM FULL` chạy, mở session khác thử `SELECT` — chuyện gì xảy ra?

<details><summary>Đáp án</summary>

Sau VACUUM thường, khoảng trống bên trong bảng có thể được tái sử dụng. File thường giữ kích thước, trừ khi có vùng trống cắt được ở cuối. VACUUM FULL viết lại bảng, khóa Access Exclusive và làm SELECT phiên khác chờ. So `pg_relation_size`, `n_dead_tup` và cùng một SELECT trước/sau trên fixture. Nếu update một hàng nhiều lần cho kết quả nhỏ hơn dự kiến, xem HOT và page pruning. [Tài liệu PostgreSQL 18 về VACUUM](https://www.postgresql.org/docs/18/routine-vacuuming.html#VACUUM-FOR-SPACE-RECOVERY)

</details>

### Bài 3 — Diễn tập sự cố transaction dài

Làm **ba lượt**, mỗi lượt session 1 mở transaction theo một cách khác, rồi để nó nằm im (`idle in transaction`):

```sql
-- Session 1 — lượt A: READ COMMITTED, chỉ đọc
BEGIN;
SELECT 1;
-- Lượt B: REPEATABLE READ, chỉ đọc
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT 1;
-- Lượt C: READ COMMITTED, nhưng đã được cấp XID (như một endpoint đã UPDATE rồi quên COMMIT)
BEGIN;
SELECT pg_current_xact_id();
-- để đó, KHÔNG COMMIT

-- Session 2: xem session 1 đang giữ gì, sinh dead tuple, rồi VACUUM
SELECT state, backend_xid, backend_xmin
FROM pg_stat_activity WHERE state = 'idle in transaction';
UPDATE inventories SET stock_reserved = stock_reserved;
VACUUM (VERBOSE) inventories;
-- Đọc dòng "tuples: ... removed, ... are dead but not yet removable"
-- Xong lượt nào thì COMMIT ở session 1 rồi chạy VACUUM inventories; trước lượt sau
```

Rồi dùng câu query ở mục 3 để **tìm ra** session 1 ở cả ba lượt. Sau đó bật `idle_in_transaction_session_timeout = '30s'` và làm lại lượt C — lần này chuyện gì xảy ra với session 1, và với VACUUM?

<details><summary>Đáp án</summary>

**Phải thấy** (DB thực hành, `inventories` 50.000 hàng):

| Lượt | `backend_xid` / `backend_xmin` | Dòng `tuples:` của VACUUM |
| --- | --- | --- |
| A — RC, `SELECT 1` | trống / trống | `50000 removed`, `0 are dead but not yet removable` |
| B — RR, `SELECT 1` | trống / **có số** | `0 removed`, `50000 are dead but not yet removable` |
| C — RC, đã có XID | **có số** / trống | `0 removed`, `50000 are dead but not yet removable` |

(Các số XID cụ thể khác nhau giữa các máy; điều cần thấy là cột nào có giá trị.) Lượt A là bất ngờ đáng nhớ: transaction "quên COMMIT" không phải lúc nào cũng chặn VACUUM — mục 3 giải thích vì sao.

A không còn snapshot cấp câu lệnh trong lúc idle. B giữ snapshot của REPEATABLE READ qua các câu lệnh. C đã lấy XID nên có thể giữ mốc dọn dù không giữ snapshot cấp transaction. Với timeout 30 giây đặt cho phiên C, PostgreSQL kết thúc phiên idle và rollback transaction. Chạy VACUUM lại để dọn các phiên bản chết nếu không còn tác nhân khác giữ mốc.

</details>

### Bài 4 — Cài `pg_stat_statements` và tìm top query

Cài extension, chạy load test (hoặc dùng app một lúc), rồi chạy câu query ở mục 5.

Trả lời:
- Query nào tốn **tổng** thời gian nhiều nhất?
- Nó có phải query bạn **nghĩ** là chậm nhất không?
- Query có `mean_exec_time` cao nhất có nằm trong top 5 `total_exec_time` không?

Bài này thường cho một bất ngờ, và bất ngờ đó là bài học.

<details><summary>Đáp án</summary>

Dùng cùng một cửa sổ tải để so `ORDER BY total_exec_time DESC` với `ORDER BY mean_exec_time DESC`. Một câu 2 ms chạy 100.000 lần tốn khoảng 200 giây cộng dồn, hơn câu 300 ms chạy 10 lần. Đọc `calls`, `rows` và lượng I/O trước khi chọn câu tối ưu. Tên query đứng đầu phụ thuộc workload của bạn.

</details>

### Bài 5 — Partition bảng token

Partition `key_token_used_tokens` theo tháng:
- [ ] Tạo bảng partition theo `RANGE (used_at)`
- [ ] Tạo partition cho 3 tháng
- [ ] Insert dữ liệu, kiểm tra nó vào đúng partition (`SELECT tableoid::regclass, count(*) FROM ... GROUP BY 1`)
- [ ] `EXPLAIN` một query có `WHERE used_at >= ...` → xác nhận **partition pruning** (chỉ quét 1 partition)
- [ ] `DROP` một partition, đo thời gian
- [ ] So với `DELETE FROM` cùng lượng dữ liệu trên bảng không partition

Con số so sánh ở hai bước cuối là lý do partition tồn tại.

<details><summary>Đáp án</summary>

Dùng bảng lab có khóa ghép với cột partition. Đặt cả hai cận tháng trong truy vấn để kiểm chứng chỉ một partition.

```sql
CREATE TABLE used_tokens_lab (
    token_id bigint NOT NULL,
    used_at timestamptz NOT NULL,
    PRIMARY KEY (token_id, used_at)
) PARTITION BY RANGE (used_at);

CREATE TABLE used_tokens_2026_01 PARTITION OF used_tokens_lab
FOR VALUES FROM ('2026-01-01 00:00+00') TO ('2026-02-01 00:00+00');
CREATE TABLE used_tokens_2026_02 PARTITION OF used_tokens_lab
FOR VALUES FROM ('2026-02-01 00:00+00') TO ('2026-03-01 00:00+00');
CREATE TABLE used_tokens_2026_03 PARTITION OF used_tokens_lab
FOR VALUES FROM ('2026-03-01 00:00+00') TO ('2026-04-01 00:00+00');

EXPLAIN SELECT * FROM used_tokens_lab
WHERE used_at >= '2026-02-01 00:00+00' AND used_at < '2026-03-01 00:00+00';
```

Nạp cùng số hàng theo tháng vào bảng lab và bản sao thường. DROP partition bỏ cả quan hệ, còn DELETE ghi theo hàng, để lại tuple cần dọn. So thời gian thao tác, khóa và kích thước sau dọn. Nếu hệ thống đòi token duy nhất toàn cục, PRIMARY KEY ghép ở ví dụ chỉ duy nhất theo cặp ID và thời điểm, nên cần cơ chế giữ tính duy nhất riêng.

</details>

### Bài 6 — Diễn tập PITR (⭐ bài chốt của L4)

> **Tình huống.** 14:07 thứ Sáu, một đồng nghiệp chạy `UPDATE products SET price = 0;` — quên `WHERE`. Toàn bộ sàn bán hàng 0 đồng. Replica? Nó đã chép nguyên câu sai trong vòng một giây. Thứ duy nhất cứu bạn là **base backup + chuỗi WAL**: dựng lại database đúng như nó đã ở **14:06:59**.

Đây là bài **nên làm ít nhất một lần trong đời** — và là điều kiện "xong track" của L4. Backup chưa từng được restore thử thì chỉ là một file có tên đẹp.

Làm trên một cluster **bỏ đi được**, tách khỏi DB thực hành. Cách gọn nhất là một container dùng một lần (thoát ra là sạch):

```bash
docker run --rm -it --user postgres postgres:18 bash
```

Giữ **nguyên shell đó** từ bước 1 tới bước 6 — các bước dùng chung biến `$pitr_dir`. Gõ từng khối, đọc kết quả rồi mới sang khối sau.

**Bước 1 — Cluster có WAL archive**

```bash
pitr_dir="$(mktemp -d /tmp/pitr-lab.XXXXXX)"
export PGHOST="$pitr_dir" PGUSER=postgres PGDATABASE=postgres
mkdir "$pitr_dir/archive"
initdb -D "$pitr_dir/primary" -U postgres --auth=trust
cat >> "$pitr_dir/primary/postgresql.conf" <<CONF
port = 55433
listen_addresses = ''
unix_socket_directories = '$pitr_dir'
archive_mode = on
archive_command = 'if test -f "$pitr_dir/archive/%f"; then cmp -s "%p" "$pitr_dir/archive/%f"; else cp "%p" "$pitr_dir/archive/%f.tmp" && mv "$pitr_dir/archive/%f.tmp" "$pitr_dir/archive/%f"; fi'
archive_timeout = 60
CONF
pg_ctl -D "$pitr_dir/primary" -l "$pitr_dir/primary.log" -w start
psql -X -p 55433 -c 'SHOW archive_mode;'
```

→ **Phải thấy:** `on`. · **Ý nghĩa:** từ giờ mỗi file WAL 16MB đầy (hoặc bị ép đóng) sẽ được chép sang thư mục `archive`.

`archive_command` trông dài nhưng chỉ làm ba việc mà một lệnh archive tử tế phải làm:

1. **Không bao giờ ghi đè** một file WAL đã archive. File đã có và giống hệt → báo thành công (`cmp -s`); khác nội dung → báo lỗi để bạn biết có chuyện lạ.
2. **Chép ra tên tạm rồi mới đổi tên** (`.tmp` → tên thật). Máy sập giữa chừng thì archive chỉ có một file `.tmp` dở dang, không bao giờ có một file WAL "trông như thật" nhưng bị cắt cụt.
3. **Trả mã lỗi khác 0 khi thất bại.** PostgreSQL sẽ giữ WAL lại và thử lại, không xóa thứ chưa được lưu.

`archive_timeout = 60` ép đóng segment WAL ít nhất mỗi phút khi có ghi — để lúc DB ít việc, một segment không nằm chờ hàng giờ mà chưa được archive. Ở production, archive phải nằm **ngoài máy** (S3, máy khác); thư mục local ở đây chỉ để học. [Continuous archiving](https://www.postgresql.org/docs/18/continuous-archiving.html)

**Bước 2 — Dữ liệu và base backup**

```bash
psql -X -p 55433 \
  -c 'CREATE TABLE products (id int PRIMARY KEY, price numeric(12,2));' \
  -c 'INSERT INTO products SELECT g, 100000 + g FROM generate_series(1, 1000) g;'
pg_basebackup -p 55433 -D "$pitr_dir/base" -Fp -X stream -c fast
```

Base backup là **ảnh chụp** cả cluster lúc này: 1.000 sản phẩm.

**Bước 3 — Thêm dữ liệu SAU backup, ghi lại thời điểm**

```bash
psql -X -p 55433 -c 'INSERT INTO products SELECT g, 100000 + g FROM generate_series(1001, 1500) g;'
psql -XAt -p 55433 -c 'SELECT clock_timestamp();' > "$pitr_dir/target"
cat "$pitr_dir/target"
```

500 hàng này **không** có trong base backup — chúng chỉ sống trong WAL. Lát nữa khôi phục mà thấy chúng là bằng chứng WAL đã được replay. File `target` là "14:06:59" của bạn: mốc **sau** khi 500 hàng đã commit, **trước** sự cố.

**Bước 4 — Gây sự cố**

```bash
psql -X -p 55433 -c 'UPDATE products SET price = 0;'      # thiếu WHERE
wrong_segment="$(psql -XAt -p 55433 -c 'SELECT pg_walfile_name(pg_current_wal_insert_lsn());')"
psql -X -p 55433 -c 'SELECT pg_switch_wal();'             # đóng segment để nó được archive
sleep 3; ls "$pitr_dir/archive" | grep "$wrong_segment"
```

→ **Phải thấy:** `ls` in ra đúng tên segment chứa câu `UPDATE` sai. Chưa thấy thì chờ thêm vài giây rồi chạy lại dòng cuối. · **Ý nghĩa:** recovery phải **đọc tới** commit của câu sai mới biết "dừng ngay trước nó". Segment đó chưa vào archive thì recovery không tìm được điểm dừng và báo `FATAL: recovery ended before configured recovery target was reached`. Đó là lý do có `pg_switch_wal()`; ở production, `archive_timeout` làm việc này cho bạn.

**Bước 5 — Khôi phục vào thư mục MỚI, về thời điểm trước sự cố** (bấm giờ từ đây)

```bash
restore_started="$SECONDS"
cp -a "$pitr_dir/base" "$pitr_dir/restore"
cat >> "$pitr_dir/restore/postgresql.conf" <<CONF
port = 55434
archive_mode = off
restore_command = 'cp "$pitr_dir/archive/%f" "%p"'
recovery_target_time = '$(cat "$pitr_dir/target")'
recovery_target_action = 'promote'
CONF
touch "$pitr_dir/restore/recovery.signal"
pg_ctl -D "$pitr_dir/restore" -l "$pitr_dir/restore.log" -w start
```

Hai quy tắc vàng nằm trong khối này:

- **Không bao giờ khôi phục đè lên thư mục primary.** Khôi phục sai mốc thì bạn còn nguyên bản gốc để thử lại; đè lên thì mất luôn đường lùi.
- **`archive_mode = off` ở bản khôi phục**, để nó không ghi lẫn WAL của mình vào archive của primary.

`recovery.signal` là tấm biển "tôi đang khôi phục": khởi động lên, PostgreSQL không chạy như bình thường mà lấy WAL từ archive (`restore_command`), replay tới `recovery_target_time`, rồi `promote` thành DB đọc ghi bình thường.

**Bước 6 — Xác nhận, và đo**

```bash
sleep 2; psql -XAt -p 55434 -c 'SELECT pg_is_in_recovery();'   # chạy lại tới khi ra f
psql -X -p 55434 -c 'SELECT count(*), sum(price), count(*) FILTER (WHERE price = 0) AS bi_ve_0 FROM products;'
echo "RTO đo được: $((SECONDS - restore_started)) giây"
grep -E 'starting point-in-time|recovery stopping|archive recovery complete' "$pitr_dir/restore.log"
```

Rồi trả lời bằng số:

- **RTO:** từ bước 5 tới khi `SELECT` ở bước 6 trả kết quả mất bao lâu? (Trên máy thử với vài MB dữ liệu: vài giây. Với 100GB, phần lớn thời gian là chép base backup và replay WAL — hãy ước lượng cho dự án của bạn.)
- **RPO:** nếu sự cố là **mất cả máy** chứ không phải câu `UPDATE` sai, bạn mất tối đa bao nhiêu dữ liệu? Gợi ý: phần WAL chưa kịp ra archive ngoài máy — tức khoảng `archive_timeout` cộng thời gian chép, *nếu* archiver không bị kẹt. Bạn sẽ theo dõi điều gì để biết nó không kẹt? (`pg_stat_archiver`: `last_failed_time`, `failed_count`.)

Dọn dẹp: `exit` khỏi container — `--rm` xóa sạch mọi thứ.

Con số RTO là thứ bạn ghi vào runbook. Nếu bạn chưa biết nó, bạn chưa biết mình chịu được sự cố tới mức nào.

<details><summary>Đáp án</summary>

**Phải thấy:**

```
 count |     sum      | bi_ve_0
-------+--------------+---------
  1500 | 151125750.00 |       0        ← đủ 1.500 hàng (gồm 500 hàng chỉ có trong WAL), không hàng nào giá 0

LOG:  starting point-in-time recovery to <thời điểm trong file target>
LOG:  recovery stopping before commit of transaction ..., time <thời điểm câu UPDATE>
LOG:  archive recovery complete
```

Dòng `recovery stopping before commit` là khoảnh khắc đáng đóng khung: PostgreSQL đọc tới câu `UPDATE` sai, thấy nó commit **sau** mốc bạn chọn, và dừng ngay trước nó.

Bản phục hồi đúng phải có 1.500 hàng, tổng tiền **151.125.750,00** và không có giá bằng 0. Hàng 1.001–1.500 chứng minh WAL sau backup đã replay. Dòng log dừng trước commit của câu UPDATE chứng minh đúng mốc. RTO là thời gian thực đo từ lúc bắt đầu phục hồi tới khi kiểm tra truy vấn thành công. RPO cho mất máy phụ thuộc WAL đã chuyển ra nơi lưu bền vững. Theo dõi WAL chờ archive, độ trễ lần thành công gần nhất và lỗi từ `pg_stat_archiver`.

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được vì sao pool size nhỏ tốt hơn pool size lớn, kèm số liệu từ bài 1
- [ ] Kể được chuỗi 8 bước của sự cố cascading failure và 3 điểm chặn
- [ ] Nói được vì sao `VACUUM` không giảm kích thước bảng mà vẫn hữu ích
- [ ] Giải thích được vì sao một transaction mở gây bloat trên **toàn** database
- [ ] Biết `random_page_cost` làm gì và vì sao nên đổi trên SSD
- [ ] Biết `work_mem` được cấp cho mỗi operation, không phải mỗi connection
- [ ] Viết được câu `pg_stat_statements` và giải thích vì sao sắp theo `total_exec_time`
- [ ] Nêu được chi phí lớn nhất của partitioning (khóa partition trong PK, ảnh hưởng FK)
- [ ] Nêu được ba cách xử lý replication lag, và vì sao `synchronous_commit = on` chưa đủ cho read-your-writes
- [ ] Biết ba thứ giữ chân VACUUM mà không hiện là "transaction dài": replication slot, prepared transaction, transaction đã có XID
- [ ] **Đã làm bài 6: khôi phục PITR về một thời điểm cụ thể, và ghi lại RTO/RPO bằng số**

---

**Tiếp theo:** L5 — chọn theo nhu cầu. Gợi ý bắt đầu ở [JSONB và Full-text search](../8-specialized/01-jsonb-and-fulltext.md).

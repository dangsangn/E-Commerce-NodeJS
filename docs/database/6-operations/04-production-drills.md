# 04 — Bốn bài trực ca: một ngày giữ PostgreSQL sống

> 09:02 sáng thứ Hai. Kênh `#incident` hiện tin nhắn đầu tiên trong ngày: *"Checkout chậm quá, khách than."* Cùng lúc, lịch của bạn ghi: 11:00 họp chốt kế hoạch nâng PostgreSQL 17 lên 18, 14:00 team data xin "một tài khoản đọc báo cáo", 16:00 đội backend chạy migration thêm cột cho `orders`.
>
> Không việc nào trong danh sách đó là viết SQL hay. Tất cả là **vận hành**: nhìn đúng chỗ, đổi đúng cách, cấp đúng quyền, và khi có chuyện thì tìm ra nguyên nhân mà không tìm ra người để đổ lỗi.
>
> Module này là một ca trực, tua nhanh. Mỗi khung giờ là một bài diễn tập bạn **tự gây ra sự cố trên lab** rồi tự gỡ.

**Sau bài này bạn làm được:**

- Mở một phiên `psql` khi có báo động và trong 2 phút nói được: ai đang chạy, ai đang chờ, ai đang chặn ai, và đồng hồ đếm ngược nào đang chạy.
- Đặt ngưỡng cảnh báo từ **baseline và SLO** thay vì chép con số trên mạng.
- Chọn giữa nâng minor, `pg_upgrade`, dump/restore và logical replication; diễn tập `pg_upgrade` 17 → 18 thật, biết chỗ nào quay lui được và chỗ nào đã đốt cầu.
- Dựng bốn vai owner / migrator / app / readonly với `GRANT` và `DEFAULT PRIVILEGES`, rồi tự bắt được cái bẫy làm app báo `permission denied` ngay sau một migration.
- Đọc `pg_hba.conf` như một bảng luật "khớp dòng đầu tiên", bật TLS đúng mức `verify-full`, và biết log nào đang làm lộ mật khẩu.
- Tái tạo sự cố "migration 3 ms làm kẹt cả API", cầm máu trong vài giây, rồi viết postmortem không đổ lỗi.

**Điều kiện:** xong [DDL và Migration](./01-ddl-and-migrations.md) và [Vận hành và tuning](./02-ops-and-tuning.md) · đọc lướt [Backup, PITR và replication](./03-recovery-and-replication.md) · [DB thực hành](../labs/01-setup.md) chạy được · mở được **bốn** cửa sổ terminal cùng lúc

**Thời lượng:** ~1,5 tuần (mỗi khung giờ là một buổi tối)

---

## Mục lục

1. [Mental model — ca trực là bốn câu hỏi](#1-mental-model--ca-trực-là-bốn-câu-hỏi)
2. [08:30 — Giao ca: dựng phòng trực](#2-0830--giao-ca-dựng-phòng-trực)
3. [09:00 — Checkout chậm: đọc dấu hiệu sinh tồn](#3-0900--checkout-chậm-đọc-dấu-hiệu-sinh-tồn)
4. [11:00 — Nâng phiên bản mà không đốt cầu](#4-1100--nâng-phiên-bản-mà-không-đốt-cầu)
5. [14:00 — Xin quyền đọc báo cáo: bảo mật theo vai](#5-1400--xin-quyền-đọc-báo-cáo-bảo-mật-theo-vai)
6. [16:00 — Sự cố: migration 3 ms làm kẹt API](#6-1600--sự-cố-migration-3-ms-làm-kẹt-api)
7. [17:30 — Postmortem không đổ lỗi](#7-1730--postmortem-không-đổ-lỗi)
8. [Trade-offs](#8-trade-offs)
9. [Bài tập](#9-bài-tập)
10. [Tự đánh giá](#10-tự-đánh-giá)

---

## 1. Mental model — ca trực là bốn câu hỏi

Hãy hình dung bạn là **bác sĩ trực ở phòng hồi sức**. Bệnh nhân là database. Bác sĩ trực không mổ mỗi giờ; phần lớn thời gian họ nhìn monitor, và khi monitor kêu thì họ biết phải xem gì trước.

Một ca trực PostgreSQL xoay quanh bốn câu hỏi, ứng với bốn khung giờ của bài:

| Câu hỏi | Ở bệnh viện | Ở database | Khung giờ |
| --- | --- | --- | --- |
| **Có ổn không?** | Nhịp tim, huyết áp, SpO2 | Độ trễ, kết nối, lock, dead tuple, các đồng hồ đếm ngược | 09:00 |
| **Thay đổi có an toàn không?** | Ca mổ có lịch, có kế hoạch B | Nâng version có diễn tập, có đường quay lui | 11:00 |
| **Ai được vào đâu?** | Thẻ ra vào theo khoa | Role, `GRANT`, `pg_hba.conf`, TLS, audit | 14:00 |
| **Hỏng rồi thì sao?** | Cấp cứu, rồi hội chẩn | Cầm máu, điều tra, postmortem | 16:00 và 17:30 |

Ba nguyên tắc chạy xuyên suốt ca trực, nên nhớ ngay từ đầu:

> **Cảnh báo theo triệu chứng, điều tra theo nguyên nhân.** Người dùng không quan tâm `n_dead_tup`; họ quan tâm checkout mất 4 giây.
>
> **Cầm máu trước, chẩn đoán sau.** Trong lúc sự cố, mục tiêu là hệ thống hồi phục, không phải hiểu hết mọi thứ.
>
> **Không ai nhớ được gì lúc 3 giờ sáng.** Câu lệnh, ngưỡng, runbook phải được viết và diễn tập lúc 3 giờ chiều.

---

## 2. 08:30 — Giao ca: dựng phòng trực

Mọi bài trong module chạy trên một database **riêng**, `lab_drills`. Bạn sẽ tạo role, khóa bảng, kill session, thêm rồi xóa cột. Làm vậy trên database `lab` sẽ làm lệch đáp số của các module khác. Phòng trực riêng thì phá thoải mái, xong thì `DROP` một lệnh.

**⏸️ THỰC HÀNH 2.1** — dựng phòng trực. Chạy ở thư mục gốc repo:

```bash
docker compose exec -T postgres psql -X -U lab -d lab -c "CREATE DATABASE lab_drills"
LAB_URL=postgresql://lab:lab@127.0.0.1:5433/lab_drills bash docs/database/labs/reset.sh
export DRILLS=postgresql://lab:lab@127.0.0.1:5433/lab_drills
psql "$DRILLS" -X -c "SELECT count(*) FROM orders"
```

→ **Phải thấy:** `reset.sh` chạy khoảng nửa phút đến một phút, kết thúc bằng dòng `✅ DB sẵn sàng`, và câu cuối trả `300000`. · **Ý nghĩa:** bạn có bản sao đầy đủ dữ liệu lab để làm hỏng. Mở thêm cửa sổ terminal nào thì nhớ `export DRILLS=...` ở cửa sổ đó.

Một số bài cần thứ lab không cho phép đụng tới: sửa `pg_hba.conf`, bật archive, cài thêm PostgreSQL 17. Những bài đó chạy trong **container dùng một lần**: một `docker run --rm` sống vài chục giây rồi biến mất cùng mọi thứ bên trong. Mẫu chung:

```bash
docker run --rm -i --user postgres postgres:18 bash -s < ten-script.sh
```

`bash -s` đọc script từ stdin, nên bạn không cần mount thư mục nào. Script sai thì sửa rồi chạy lại; dựng lại rẻ hơn dọn dẹp.

---

## 3. 09:00 — Checkout chậm: đọc dấu hiệu sinh tồn

### Ba tầng nhìn

Khi có người báo "chậm", đừng nhảy ngay vào `pg_stat_activity`. Đi từ ngoài vào trong:

```
Tầng 1  TRIỆU CHỨNG     (người dùng thấy gì)     RED: Rate · Errors · Duration của endpoint
           │                                      → "checkout p95 từ 180 ms lên 4 s, từ 09:01"
           ▼
Tầng 2  TÀI NGUYÊN      (cái gì đang cạn)        USE: Utilization · Saturation · Errors
           │                                      → pool đầy? CPU? đĩa? số kết nối?
           ▼
Tầng 3  NGUYÊN NHÂN     (PostgreSQL nói gì)      pg_stat_activity · pg_locks · pg_stat_*
                                                  → ai chờ, chờ cái gì, ai chặn
```

Tầng 1 trả lời **có chuyện hay không** và **từ lúc nào**. Mốc thời gian đó là thứ quý nhất của cả ca trực: mọi thứ bạn tìm ở tầng 3 phải khớp với nó. Một transaction dài bắt đầu lúc 07:00 khó là nguyên nhân của một sự cố bắt đầu lúc 09:01.

### Bức ảnh đầu tiên: `pg_stat_activity`

`pg_stat_activity` là danh sách mọi tiến trình trong cluster, mỗi hàng một tiến trình, kèm trạng thái và thứ nó đang chờ. Cột cần thuộc:

| Cột | Đọc thế nào |
| --- | --- |
| `state` | `active` đang chạy câu lệnh · `idle` rảnh · `idle in transaction` đã `BEGIN` nhưng không làm gì |
| `wait_event_type`, `wait_event` | Đang chờ gì: `Lock` (lock), `IO` (đĩa), `Client` (chờ client gửi lệnh), `LWLock` (khóa nội bộ). Rỗng khi đang chạy CPU |
| `xact_start`, `query_start`, `state_change` | Transaction bắt đầu khi nào, câu hiện tại bắt đầu khi nào, đổi trạng thái lần cuối khi nào |
| `backend_xid`, `backend_xmin` | Transaction đã có XID (đã ghi) / đang giữ snapshot: hai thứ giữ chân `VACUUM` ([MVCC](../3-engine-internals/01-mvcc.md#8-transaction-dài--kẻ-thù-thầm-lặng)) |
| `application_name` | Ai gọi. Rẻ nhất trong mọi công cụ điều tra, nếu app chịu đặt nó |

**⏸️ THỰC HÀNH 3.1** — chụp ảnh nhóm. **Đoán trước:** bạn đang là người duy nhất dùng `lab_drills`. Câu dưới trả bao nhiêu hàng?

```sql
SELECT state, wait_event_type, wait_event, backend_type, count(*)
FROM pg_stat_activity
GROUP BY 1, 2, 3, 4
ORDER BY count(*) DESC;
```

→ **Phải thấy:** nhiều hơn bạn đoán, khoảng 7 nhóm: `io worker`, `checkpointer`, `walwriter`, `background writer`, `autovacuum launcher`, `logical replication launcher`, và các `client backend` (có cả phiên của bạn). · **Ý nghĩa:** `pg_stat_activity` thấy **cả cluster**, kể cả tiến trình nền. Khi điều tra, luôn lọc `backend_type = 'client backend'` và `datname = current_database()`, nếu không bạn sẽ đếm cả phiên của người khác và của chính PostgreSQL.

### Kẻ thù thầm lặng: `idle in transaction`

`active` lâu thì dễ thấy: có câu lệnh chạy chậm. `idle in transaction` thì nguy hiểm hơn vì **không làm gì cả** mà vẫn giữ lock, giữ kết nối, và nếu đã ghi thì giữ chân `VACUUM`. Nguồn gốc điển hình: code gọi API bên ngoài giữa `BEGIN` và `COMMIT`, hoặc một nhánh lỗi quên `ROLLBACK`.

**⏸️ THỰC HÀNH 3.2** — tạo một worker quên commit. Ở **cửa sổ A**:

```sql
-- psql "$DRILLS"
SET application_name = 'checkout-worker';
BEGIN;
UPDATE inventories SET stock_on_hand = stock_on_hand WHERE sku_id = 1;
-- dừng ở đây, đừng COMMIT
```

Ở **cửa sổ B**:

```sql
SELECT pid, application_name, state,
       backend_xid IS NOT NULL AS has_xid,
       now() - xact_start   AS xact_age,
       now() - state_change AS idle_for,
       left(query, 50)      AS last_query
FROM pg_stat_activity
WHERE state = 'idle in transaction' AND datname = current_database();
```

→ **Phải thấy:** một hàng `checkout-worker`, `idle in transaction`, `has_xid = t`, `xact_age` và `idle_for` tăng dần mỗi lần bạn chạy lại, `last_query` là câu `UPDATE`. · **Ý nghĩa:** cột `query` khi `idle` là **câu cuối cùng đã chạy**, không phải câu đang chạy. Nó là manh mối tìm ra endpoint nào quên commit.

Giờ dựng lưới an toàn. Ở cửa sổ A, gõ `ROLLBACK;` rồi chạy:

```sql
SET idle_in_transaction_session_timeout = '5s';
BEGIN;
UPDATE inventories SET stock_on_hand = stock_on_hand WHERE sku_id = 1;
-- đợi 8 giây rồi gõ:
SELECT 'con song';
```

→ **Phải thấy:** `FATAL:  terminating connection due to idle-in-transaction timeout`, theo sau là `server closed the connection unexpectedly`. Log server (`docker compose logs postgres --since 1m`) có đúng dòng `FATAL` đó. · **Ý nghĩa:** một bug âm thầm vừa biến thành một lỗi có tên, có giờ, nằm trong log. **Lỗi rõ ràng thì sửa được; lỗi âm thầm thì sống mãi.** Ở production đặt tham số này ở mức database hoặc role của app (ví dụ 60s), không đặt cho role chạy migration hay báo cáo.

### Bộ đếm cộng dồn nói dối về hiện tại

`pg_stat_database` và `pg_stat_user_tables` là **đồng hồ công-tơ mét**: chúng cộng dồn từ lần reset cuối, có thể là vài tháng trước. "Cache hit 99,26%" nghĩa là 99,26% **tính từ hồi đó**. Một sự cố 10 phút sáng nay gần như không làm con số ấy nhúc nhích.

> **Không bao giờ đọc một bộ đếm cộng dồn. Luôn lấy hiệu của hai lần chụp chia cho khoảng thời gian giữa chúng.** Prometheus và các exporter làm đúng việc này bằng `rate()`. Bạn sẽ làm bằng tay một lần để không bao giờ quên.

**⏸️ THỰC HÀNH 3.3** — đo "vừa rồi" thay vì "từ trước tới nay". Chụp lần một:

```sql
DROP TABLE IF EXISTS stat_snap;
CREATE TABLE stat_snap AS
SELECT clock_timestamp() AS taken_at, xact_commit, xact_rollback,
       blks_read, blks_hit, temp_files, temp_bytes, deadlocks
FROM pg_stat_database WHERE datname = current_database();
```

Tạo tải từ shell: 300 truy vấn theo khóa chính, một câu tổng hợp bị ép tràn ra đĩa vì `work_mem` nhỏ, và một transaction lỗi.

```bash
for i in $(seq 300); do echo "SELECT total_amount FROM orders WHERE id = $i;"; done | psql "$DRILLS" -X -q > /dev/null
psql "$DRILLS" -X -q -c "SET work_mem = '64kB'" \
  -c "SELECT customer_id, sum(total_amount) FROM orders GROUP BY customer_id ORDER BY 2 DESC LIMIT 1" \
  -c "BEGIN" -c "SELECT 1/0" -c "ROLLBACK"
```

Chụp lần hai và trừ:

```sql
SELECT round(extract(epoch FROM clock_timestamp() - s.taken_at)) AS seconds,
       d.xact_commit   - s.xact_commit   AS commits,
       d.xact_rollback - s.xact_rollback AS rollbacks,
       round(100.0 * (d.blks_hit - s.blks_hit)
             / nullif((d.blks_hit - s.blks_hit) + (d.blks_read - s.blks_read), 0), 2) AS hit_pct_window,
       d.temp_files - s.temp_files AS temp_files,
       pg_size_pretty(d.temp_bytes - s.temp_bytes) AS temp_written,
       d.deadlocks - s.deadlocks AS deadlocks
FROM pg_stat_database d, stat_snap s
WHERE d.datname = current_database();
```

→ **Phải thấy:** `commits` hơn 300 một chút (mỗi câu tự commit, cộng vài câu của bạn), `rollbacks` ít nhất 1, `temp_files` ít nhất 1 và `temp_written` vài MB (máy kiểm chứng: 3 file, 7440 kB). `hit_pct_window` có thể **thấp bất ngờ**: máy kiểm chứng ra 34%, trong khi tỷ lệ cộng dồn của cùng database là 99,26%. · **Ý nghĩa:** cùng một chỉ số, hai câu chuyện. Con số cộng dồn bảo "mọi thứ ổn"; con số cửa sổ bảo "vừa có một câu quét bảng không nằm sẵn trong `shared_buffers`". Lưu ý `blks_read` là "không có trong `shared_buffers`, phải xin hệ điều hành", có thể vẫn lấy từ page cache của OS chứ chưa chắc chạm đĩa. Xong bài thì `DROP TABLE stat_snap;`.

Vài cột đáng nhìn theo kiểu cửa sổ: `xact_rollback` tăng vọt (app đang lỗi hàng loạt), `deadlocks` > 0 (xem [Lock và deadlock](../4-transactions/02-locks-and-deadlocks.md)), `temp_bytes` tăng (sort/hash tràn đĩa, xem lại `work_mem` ở [Vận hành và tuning](./02-ops-and-tuning.md)).

### Bloat: rác chưa đổ

`pg_stat_user_tables` cho từng bảng: bao nhiêu lần quét tuần tự (`seq_scan`), bao nhiêu hàng sống/chết, lần cuối autovacuum chạy khi nào.

**⏸️ THỰC HÀNH 3.4** — tạo rác rồi đổ. Dùng bảng bản sao để không đụng `inventories`, và tắt autovacuum trên nó để rác không tự biến mất:

```sql
DROP TABLE IF EXISTS inv_drill;
CREATE TABLE inv_drill AS SELECT * FROM inventories;
ALTER TABLE inv_drill ADD PRIMARY KEY (sku_id);
ALTER TABLE inv_drill SET (autovacuum_enabled = off);
SELECT pg_sleep(1.5);   -- thống kê được gửi trễ tới ~1 giây
VACUUM ANALYZE inv_drill;
SELECT pg_size_pretty(pg_relation_size('inv_drill')) AS size_before;

UPDATE inv_drill SET stock_on_hand = stock_on_hand + 1;
UPDATE inv_drill SET stock_on_hand = stock_on_hand - 1;
SELECT pg_sleep(1.5);

SELECT relname, n_live_tup, n_dead_tup,
       round(100.0 * n_dead_tup / nullif(n_live_tup + n_dead_tup, 0), 1) AS dead_pct,
       pg_size_pretty(pg_relation_size(relid)) AS size
FROM pg_stat_user_tables WHERE relname = 'inv_drill';
```

**Đoán trước:** dữ liệu không đổi (cộng 1 rồi trừ 1). Bảng to ra bao nhiêu?

→ **Phải thấy:** `size_before = 2552 kB`; sau hai lần `UPDATE`: `n_live_tup = 50000`, `n_dead_tup = 100000`, `dead_pct = 66.7`, `size = 7640 kB`. · **Ý nghĩa:** mỗi `UPDATE` viết hàng mới, hàng cũ thành rác ([MVCC](../3-engine-internals/01-mvcc.md#5-hàng-chết-và-cái-giá-của-mvcc)). Dữ liệu giống hệt, bảng gấp ba.

Giờ đổ rác:

```sql
VACUUM inv_drill;
SELECT pg_sleep(1.5);
SELECT n_live_tup, n_dead_tup, pg_size_pretty(pg_relation_size(relid)) AS size
FROM pg_stat_user_tables WHERE relname = 'inv_drill';
```

→ **Phải thấy:** `n_dead_tup = 0` nhưng `size` **vẫn 7640 kB**. · **Ý nghĩa:** `VACUUM` dọn chỗ để **tái sử dụng**, không trả đĩa cho hệ điều hành. Dashboard nên theo dõi cả hai: tỷ lệ dead tuple (rác chưa dọn) và kích thước bảng so với baseline (đã phình và không tự xẹp). Giữ `inv_drill` lại cho bài tập 3.

### Ba đồng hồ đếm ngược không kêu tích tắc

Có ba thứ hỏng **từ từ rồi đột ngột**: hàng tuần không có triệu chứng gì, rồi một ngày database ngừng nhận ghi hoặc đầy đĩa. Không ai cảm nhận được chúng qua độ trễ, nên phải có cảnh báo riêng.

| Đồng hồ | Đếm ngược tới đâu | Ai làm nó chạy nhanh |
| --- | --- | --- |
| **Tuổi XID** (`age(datfrozenxid)`) | ~2,1 tỷ: PostgreSQL ngừng cấp XID mới để bảo vệ dữ liệu ([MVCC](../3-engine-internals/01-mvcc.md#9-freeze-và-transaction-id-wraparound)) | Autovacuum bị chặn bởi transaction dài, slot, prepared transaction |
| **Archive WAL** (`pg_stat_archiver`) | Đầy đĩa vì WAL không archive được thì không được xóa; và mất khả năng PITR | `archive_command` hỏng, kho lưu trữ hết quyền/hết chỗ |
| **Replication lag / slot** (`pg_stat_replication`, `pg_replication_slots`) | Replica đọc dữ liệu cũ; slot bị bỏ quên giữ WAL tới khi đầy đĩa | Replica yếu, mạng chậm, consumer CDC chết |

**⏸️ THỰC HÀNH 3.5** — đọc ba đồng hồ trên lab:

```sql
-- Đồng hồ 1: tuổi XID
SELECT datname,
       age(datfrozenxid)    AS xid_age,
       mxid_age(datminmxid) AS mxid_age,
       round(100.0 * age(datfrozenxid)
             / current_setting('autovacuum_freeze_max_age')::int, 1) AS pct_of_freeze_max
FROM pg_database ORDER BY xid_age DESC LIMIT 3;

-- Đồng hồ 2: archive WAL
SELECT current_setting('archive_mode') AS archive_mode,
       archived_count, failed_count, last_archived_time, last_failed_time,
       now() - last_archived_time AS since_last_archive
FROM pg_stat_archiver;

-- Đồng hồ 3: replication (chạy trên primary)
SELECT application_name, state, sync_state, write_lag, flush_lag, replay_lag,
       pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)) AS replay_behind
FROM pg_stat_replication;
```

→ **Phải thấy:** `xid_age` vài nghìn đến vài chục nghìn, `pct_of_freeze_max = 0.0`; `archive_mode = off`, `archived_count = 0`; truy vấn replication trả **0 hàng**. · **Ý nghĩa:** lab là một máy đơn, không archive, không replica. Ở production, hai câu sau **không được** trả như vậy. Một database production có `archive_mode = off` nghĩa là bạn không có PITR; một primary có replica mà `pg_stat_replication` rỗng nghĩa là replica đã rớt kết nối.

Trên **standby**, đo độ trễ bằng `now() - pg_last_xact_replay_timestamp()`. Cẩn thận: khi primary không có ghi mới, con số này tăng đều dù replica hoàn toàn bắt kịp. Kết hợp với độ lệch LSN ở primary trước khi báo động.

Đồng hồ archive dễ diễn tập nhất, vì làm hỏng nó chỉ cần một chữ. Dùng container dùng một lần:

**⏸️ THỰC HÀNH 3.6** — làm hỏng archive. Lưu thành `archive-drill.sh`, chạy bằng `docker run --rm -i --user postgres postgres:18 bash -s < archive-drill.sh`:

```bash
export PATH=/usr/lib/postgresql/18/bin:$PATH
cd /tmp
initdb -D a -U postgres --auth=trust > /dev/null
pg_ctl -D a -o "-p 5466 -k /tmp -c archive_mode=on" -l a.log -w start > /dev/null
P="psql -X -h /tmp -p 5466 -U postgres"
$P -q -c "ALTER SYSTEM SET archive_command = 'false'" -c "SELECT pg_reload_conf()" > /dev/null
$P -q -c "CREATE TABLE t AS SELECT g, repeat('x', 200) AS pad FROM generate_series(1, 300000) g" \
      -c "SELECT pg_switch_wal()" > /dev/null
sleep 5
echo "== khi archive hỏng"
$P -c "SELECT archived_count, failed_count, last_failed_wal FROM pg_stat_archiver" \
   -c "SELECT count(*) FILTER (WHERE name LIKE '%.ready') AS ready_files FROM pg_ls_archive_statusdir()" \
   -c "SELECT count(*) AS wal_files, pg_size_pretty(sum(size)) AS wal_size FROM pg_ls_waldir()"
grep -m2 "archive command failed" a.log
echo "== sửa archive_command"
mkdir -p /tmp/arch
$P -q -c "ALTER SYSTEM SET archive_command = 'test ! -f /tmp/arch/%f && cp %p /tmp/arch/%f'" \
      -c "SELECT pg_reload_conf()" > /dev/null
sleep 5
$P -c "SELECT archived_count, failed_count FROM pg_stat_archiver" \
   -c "SELECT count(*) FILTER (WHERE name LIKE '%.ready') AS ready_files FROM pg_ls_archive_statusdir()"
```

→ **Phải thấy:** khi hỏng: `archived_count = 0`, `failed_count = 6`, `ready_files = 6`, `wal_files = 6` / `96 MB`, log lặp lại `archive command failed with exit code 1`. Sau khi sửa: `archived_count = 6`, `ready_files = 0`, còn `failed_count` **vẫn là 6**. · **Ý nghĩa:** mỗi file `.ready` là một segment 16 MB đang bị giữ lại chờ archive; ở production nó tích lũy tới khi đầy đĩa. Và `failed_count` là bộ đếm cộng dồn: cảnh báo phải dựa trên **"có lỗi mới trong 5 phút qua"** hoặc **"`last_archived_time` cũ hơn N phút"**, không dựa trên `failed_count > 0`.

Lỗi làm mất 20 phút của người viết bài này khi soạn diễn tập: đặt `archive_command` bằng `-c` trên dòng lệnh khởi động rồi sửa bằng `ALTER SYSTEM`. Tham số trên dòng lệnh **thắng** `postgresql.auto.conf`, nên "bản sửa" không bao giờ có hiệu lực và `failed_count` cứ tăng. Khi một thay đổi cấu hình "không ăn", hỏi `SELECT setting, source FROM pg_settings WHERE name = '...'`.

### Đặt ngưỡng: từ baseline và SLO, không từ blog

Ngưỡng "cache hit phải > 99%" hay "replication lag > 10 giây là xấu" là điểm khởi đầu, không phải chân lý. Một hệ thống báo cáo có cache hit 95% có thể hoàn toàn khỏe; một hệ thống thanh toán lag 2 giây có thể đã vi phạm cam kết.

Quy trình đặt ngưỡng gồm ba bước:

1. **SLO trước.** Ví dụ: "99% request checkout trong 28 ngày có p95 dưới 300 ms". Đây là thứ duy nhất được phép **gọi người dậy lúc nửa đêm** (page).
2. **Baseline sau.** Ghi lại một tuần bình thường của từng chỉ số: kết nối active giờ cao điểm, transaction dài nhất, dead tuple của bảng nóng, tốc độ tăng tuổi XID. Ngưỡng cảnh báo là "lệch khỏi baseline đủ xa, đủ lâu".
3. **Đủ lâu và đủ đông.** p95 vượt SLO trong 1 phút với 3 request là nhiễu. Đặt điều kiện thời gian (5–10 phút) và số request tối thiểu.

| Tín hiệu | Mức | Ngưỡng khởi điểm, chỉnh theo baseline |
| --- | --- | --- |
| p95 / tỷ lệ lỗi của endpoint vượt SLO | **Page** | Vượt SLO ≥ 5 phút, có đủ request |
| Kết nối dùng / `max_connections` | Ticket, page nếu chạm trần | > 80% baseline cao điểm |
| Transaction dài nhất, `idle in transaction` lâu nhất | Ticket | > 5 phút (OLTP); job báo cáo dùng role riêng để loại khỏi luật này |
| Số phiên chờ `Lock` | Page nếu kéo dài | > vài phiên trong > 1 phút |
| Tỷ lệ dead tuple của bảng nóng, kích thước bảng | Ticket | Vượt xa baseline, autovacuum lâu không chạy |
| Tuổi XID | Ticket ở 50%, page ở ~80% của mốc mà autovacuum không theo kịp | So với `autovacuum_freeze_max_age` và tốc độ tăng mỗi ngày |
| Archive: lỗi mới, hoặc `last_archived_time` quá cũ | **Page** | Bất kỳ lỗi mới nào > 10 phút: PITR của bạn đang thủng |
| Replication lag, slot inactive giữ WAL | Ticket, page khi đe dọa đĩa | Theo RPO và dung lượng đĩa còn trống |
| Đĩa trống (từ metric OS/cloud) | Page | < 15–20%. Đầy đĩa = ngừng ghi |

Nhớ một câu: **page cho cái làm người dùng đau ngay bây giờ hoặc chắc chắn sẽ đau trong vài giờ; mọi thứ khác là ticket.** Một hệ thống page vì cache hit 98,9% sẽ dạy đội của bạn tắt điện thoại.

User cho monitoring không cần superuser. Role dựng sẵn `pg_monitor` đọc được mọi view thống kê, kể cả cột `query` của phiên người khác:

```sql
CREATE ROLE metrics_exporter LOGIN PASSWORD '...' IN ROLE pg_monitor;
```

---

## 4. 11:00 — Nâng phiên bản mà không đốt cầu

### Số phiên bản: hai chữ số, hai thế giới

PostgreSQL 18.7 nghĩa là **major 18, minor 7**.

- **Minor** (18.6 → 18.7): chỉ sửa lỗi và bảo mật, không đổi định dạng đĩa. Thay binary, khởi động lại là xong. Đọc release notes vì thỉnh thoảng có bước phụ như `REINDEX` một loại index bị ảnh hưởng.
- **Major** (17 → 18): định dạng catalog hệ thống thay đổi. Data directory của 17 **không** chạy được bằng binary 18. Phải chuyển dữ liệu bằng một trong ba cách dưới.

Ẩn dụ dễ nhớ: minor là **thay lốp**, major là **chuyển nhà**. Thay lốp thì làm định kỳ, đừng để ba năm. Chuyển nhà thì cần kế hoạch, cần diễn tập, và cần biết lối quay về nhà cũ còn mở tới khi nào.

### Bốn con đường

| Phương án | Downtime | Quay lui | Dùng khi | Cái bẫy |
| --- | --- | --- | --- | --- |
| **Minor** | Một lần restart (hoặc một lần failover có kế hoạch) | Cài lại binary cũ | Mọi bản sửa lỗi/bảo mật | Để quá lâu rồi nhảy nhiều minor cùng lúc, bỏ sót bước phụ trong release notes |
| **`pg_upgrade --copy`** | Tỉ lệ với dung lượng (chép file) | Cluster cũ còn nguyên | Dữ liệu vừa phải, đĩa đủ chỗ cho hai bản | Cần gấp đôi dung lượng |
| **`pg_upgrade --link`** | Vài giây đến vài phút, gần như không phụ thuộc dung lượng | Chỉ khi cluster mới **chưa từng khởi động** | Dữ liệu lớn, chấp nhận dựa vào backup để quay lui | Khởi động cluster mới là đốt cầu |
| **Dump/restore** | Tỉ lệ với dung lượng, thường lâu nhất | Cluster cũ còn nguyên | Database nhỏ; hoặc muốn đổi luôn encoding, locale, kiến trúc | Role nằm ngoài `pg_dump`, phải dump riêng bằng `pg_dumpall --globals-only` |
| **Logical replication** | Vài giây lúc cắt chuyển | Nguồn vẫn chạy tới lúc cắt | Downtime gần bằng 0 là yêu cầu cứng | Không chép DDL, không chép giá trị sequence (tới PG18), cần đủ khóa chính |

`pg_upgrade` còn có `--clone` (dùng reflink của filesystem như XFS, Btrfs: nhanh như link mà cluster cũ không bị đụng) và, từ PG18, `--swap` (chuyển thẳng thư mục dữ liệu, nhanh nhất khi có rất nhiều bảng, đổi lại cluster cũ không dùng lại được). Diễn tập dưới đây dùng `--link` vì nó dạy bài học quay lui rõ nhất.

### Diễn tập `pg_upgrade` 17 → 18

Container `postgres:18` chỉ có binary 18. Script dưới cài thêm PostgreSQL 17 qua `apt`, nên **cần mạng**. Nó tạo cluster 17 có 2 triệu đơn, rồi nâng lên 18.

**⏸️ THỰC HÀNH 4.1** — lưu thành `upgrade-drill.sh`, chạy bằng `docker run --rm -i --user root postgres:18 bash -s < upgrade-drill.sh` (mất vài phút cho lần tải gói):

```bash
apt-get update -qq > /dev/null
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq postgresql-17 postgresql-18 > /dev/null
cat > /tmp/drill.sh <<'DRILL'
B17=/usr/lib/postgresql/17/bin
B18=/usr/lib/postgresql/18/bin
cd /tmp
echo "== 1. Cluster 17 có dữ liệu"
$B17/initdb -D old -U postgres --auth=trust > /dev/null
$B17/pg_ctl -D old -o "-p 5417 -k /tmp" -l old.log -w start > /dev/null
$B17/psql -X -q -h /tmp -p 5417 -U postgres <<'SQL'
CREATE DATABASE shop;
\c shop
CREATE TABLE orders (id bigserial PRIMARY KEY, shop_id int NOT NULL, total numeric(12,2) NOT NULL);
INSERT INTO orders (shop_id, total) SELECT g % 200, (g % 997) * 1000 FROM generate_series(1, 2000000) g;
CREATE INDEX ON orders (shop_id);
ANALYZE;
SELECT version();
SELECT count(*), sum(total), max(id) FROM orders;
SQL
$B17/pg_ctl -D old -w stop > /dev/null

echo "== 2. Cluster 18 mặc định, chạy --check"
$B18/initdb -D new -U postgres --auth=trust > /dev/null
$B18/pg_upgrade -b $B17 -B $B18 -d old -D new -U postgres --check
echo "exit=$?"

echo "== 3. Khởi tạo lại cluster 18 cho khớp, --check lần hai"
rm -rf new
$B18/initdb -D new -U postgres --auth=trust --no-data-checksums > /dev/null
$B18/pg_upgrade -b $B17 -B $B18 -d old -D new -U postgres --check | tail -2

echo "== 4. Nâng cấp thật bằng --link"
time $B18/pg_upgrade -b $B17 -B $B18 -d old -D new -U postgres --link | tail -9
ls old/global | grep pg_control

echo "== 5. Khởi động 18 và đối soát"
$B18/pg_ctl -D new -o "-p 5418 -k /tmp" -l new.log -w start > /dev/null
$B18/psql -X -h /tmp -p 5418 -U postgres -d shop \
  -c "SELECT version()" \
  -c "SELECT count(*), sum(total), max(id) FROM orders" \
  -c "SELECT attname, n_distinct FROM pg_stats WHERE tablename = 'orders' ORDER BY attname"
$B18/pg_ctl -D new -w stop > /dev/null

echo "== 6. Thử quay về cluster 17"
$B17/pg_ctl -D old -o "-p 5417 -k /tmp" -l old2.log -w start
echo "exit=$?"
grep -A2 "could not find" old2.log
DRILL
chown -R postgres /tmp
gosu postgres bash /tmp/drill.sh
```

Đọc kết quả theo từng bước. Đây là bốn bài học, mỗi bài một dòng output.

→ **Phải thấy ở bước 2:** `old cluster does not use data checksums but the new one does`, `Failure, exiting`, `exit=1`. · **Ý nghĩa:** từ PG18, `initdb` **bật data checksums mặc định**, còn PG17 thì không. `pg_upgrade` đòi hai bên giống nhau. Đây đúng là việc của `--check`: bắt lỗi khi chưa đụng gì vào dữ liệu. **Chạy `--check` sớm, chạy nhiều lần, chạy ngay cả khi chắc chắn.**

→ **Phải thấy ở bước 3:** `*Clusters are compatible*`. · **Ý nghĩa:** khởi tạo lại với `--no-data-checksums` là xong. Muốn có checksums thì bật sau bằng `pg_checksums --enable` khi cluster dừng; đó là một bước riêng với downtime riêng, đừng gộp vào ngày nâng cấp.

→ **Phải thấy ở bước 4:** `Upgrade Complete`, kèm lời nhắc chạy `vacuumdb --all --analyze-in-stages --missing-stats-only` rồi `vacuumdb --all --analyze-only`; thời gian vài giây; và trong `old/global` chỉ còn `pg_control.old`. · **Ý nghĩa:** `--link` tạo hard link nên file dữ liệu không bị chép. Ở 179 MB, `--copy` và `--link` đều chỉ vài giây trên máy kiểm chứng (chi phí cố định như dump schema chiếm phần lớn). Khác biệt chỉ hiện ra khi dữ liệu lên hàng trăm GB: copy tăng theo dung lượng, link thì gần như không. `pg_control` của cluster cũ bị đổi tên để không ai vô tình khởi động nó.

→ **Phải thấy ở bước 5:** `PostgreSQL 18.7`, `count = 2000000`, `sum = 995991207000.00`, `max = 2000000` khớp với bước 1; `pg_stats` **đã có** `n_distinct` cho các cột (ví dụ `shop_id = 200`). · **Ý nghĩa:** từ PG18, `pg_upgrade` chuyển luôn thống kê của planner, nên query không bị "mù" ngay sau nâng cấp như các bản trước. Extended statistics thì không được chuyển, vì vậy vẫn chạy hai lệnh `vacuumdb` theo lời nhắc.

→ **Phải thấy ở bước 6:** `could not open file ".../old/global/pg_control"`, `exit=1`. · **Ý nghĩa:** cầu đã cháy. Cluster cũ và mới **dùng chung** file dữ liệu qua hard link; cluster 18 đã khởi động và ghi vào chúng. Từ giờ đường quay về 17 là **khôi phục từ backup**, không phải bật lại thư mục cũ.

> **`--link` nhanh như chớp và đốt cầu sau lưng.** Ranh giới không phải lúc chạy `pg_upgrade`, mà là **lần khởi động đầu tiên của cluster mới**. Trước ranh giới đó, đổi tên `pg_control.old` về `pg_control` là cluster cũ sống lại (bài tập 5 cho bạn chứng minh).

Một chuyện có thật lúc soạn bài: lần chạy đầu dùng binary 18 có sẵn trong image (18.6) với 17.12 từ `apt`. `--check` báo `Clusters are compatible`, nhưng bước nâng cấp thật thất bại ở `Restoring database schemas in the new cluster` với `ERROR: unrecognized parameter "pg_attver"`. Cài 18.7 (minor mới nhất lúc đó) thì qua. Hai bài học:

1. **`--check` xanh chưa phải là upgrade xanh.** `--check` kiểm điều kiện; chỉ lần chạy thật trên **bản sao dữ liệu thật** mới chứng minh được upgrade.
2. **Cài minor mới nhất của cả hai major trước khi nâng.** Binary đích cũ hơn nguồn là công thức cho những lỗi lạ kiểu này.

### Checklist ngày chuyển nhà

Đây là khung runbook. Mỗi dòng phải có **người làm** và **thời gian đo được từ lần diễn tập**:

1. Diễn tập trên bản sao dữ liệu production (restore từ backup thật, kiêm luôn bài kiểm backup). Ghi thời gian từng bước.
2. Cài binary đích, minor mới nhất, cùng **mọi extension** (ví dụ gói pgvector cho 18). `--check` có dòng `Checking for presence of required libraries` để bắt thiếu sót này.
3. `pg_upgrade --check` trên máy thật trước ngày G.
4. Backup mới + kiểm tra khôi phục được ([Backup, PITR và replication](./03-recovery-and-replication.md)). Với `--link`, đây là **lối thoát duy nhất** sau khi khởi động cluster mới.
5. Dừng ghi, dừng cluster cũ, chạy `pg_upgrade`. Ghi mốc giờ.
6. Khởi động cluster mới, đối soát: đếm hàng và tổng tiền theo shop, chạy truy vấn nghiệp vụ chính, `vacuumdb` theo lời nhắc.
7. Replica: `pg_upgrade` chỉ nâng primary. Standby phải dựng lại hoặc theo quy trình rsync trong tài liệu `pg_upgrade`. Kế hoạch đọc khi replica chưa sẵn sàng là gì?
8. Mở ghi. Theo dõi p95 các truy vấn chính so với baseline trước nâng cấp.

### Logical replication: chuyển nhà khi đang ở

Khi downtime vài phút cũng không chấp nhận được, dựng cluster 18 bên cạnh, cho nó **theo dõi** cluster 17 qua logical replication, rồi tới giờ G chỉ cần dừng ghi vài giây và chuyển endpoint.

```
Nguồn (17)  ──publication──▶  Đích (18)       ← schema tạo trước bằng pg_dump --schema-only
   │  ghi bình thường            │  chép dữ liệu ban đầu, rồi bám theo thay đổi
   ▼                             ▼
Giờ G:  dừng ghi nguồn → đợi lag = 0 → đồng bộ sequence → đối soát → trỏ app sang đích
```

Bước dễ quên nhất nằm ở giữa: **đồng bộ sequence**. Logical replication chép **hàng**, không chép **giá trị sequence** (tính tới PG18). Dữ liệu sang đủ, nhưng bộ đếm `id` bên đích vẫn đứng ở 1.

**⏸️ THỰC HÀNH 4.2** — chứng minh cái bẫy. Lưu thành `cutover-drill.sh`, chạy bằng `docker run --rm -i --user root postgres:18 bash -s < cutover-drill.sh`:

```bash
apt-get update -qq > /dev/null
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq postgresql-17 postgresql-18 > /dev/null
cat > /tmp/cut.sh <<'CUT'
B17=/usr/lib/postgresql/17/bin
B18=/usr/lib/postgresql/18/bin
cd /tmp
$B17/initdb -D src -U postgres --auth=trust > /dev/null
$B18/initdb -D dst -U postgres --auth=trust > /dev/null
$B17/pg_ctl -D src -o "-p 5417 -k /tmp -c wal_level=logical" -l src.log -w start > /dev/null
$B18/pg_ctl -D dst -o "-p 5418 -k /tmp" -l dst.log -w start > /dev/null
$B18/psql -X -q -h /tmp -p 5417 -U postgres -c "CREATE DATABASE shop"
$B18/psql -X -q -h /tmp -p 5418 -U postgres -c "CREATE DATABASE shop"
SRC="$B18/psql -X -q -h /tmp -p 5417 -U postgres -d shop"
DST="$B18/psql -X -q -h /tmp -p 5418 -U postgres -d shop"
$SRC -c "CREATE TABLE orders (id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, total int NOT NULL)" \
     -c "INSERT INTO orders (total) SELECT g FROM generate_series(1, 1000) g" \
     -c "CREATE PUBLICATION cutover FOR ALL TABLES"
$B17/pg_dump -h /tmp -p 5417 -U postgres --schema-only --no-publications shop | $DST > /dev/null
$DST -c "CREATE SUBSCRIPTION cutover CONNECTION 'host=/tmp port=5417 user=postgres dbname=shop' PUBLICATION cutover"
sleep 3
$SRC -c "INSERT INTO orders (total) VALUES (1001), (1002)"
sleep 2
echo "== nguồn";  $SRC -c "SELECT count(*), max(id) FROM orders"
echo "== đích";   $DST -c "SELECT count(*), max(id) FROM orders" -c "SELECT last_value, is_called FROM orders_id_seq"
echo "== giờ G: tắt subscription, ghi ở đích"
$DST -c "ALTER SUBSCRIPTION cutover DISABLE"
$DST -c "INSERT INTO orders (total) VALUES (9999) RETURNING id"
echo "== đồng bộ sequence rồi thử lại"
$DST -c "SELECT setval('orders_id_seq', (SELECT max(id) FROM orders))"
$DST -c "INSERT INTO orders (total) VALUES (9999) RETURNING id"
$DST -c "DROP SUBSCRIPTION cutover"
CUT
chown -R postgres /tmp
gosu postgres bash /tmp/cut.sh
```

→ **Phải thấy:** `NOTICE: created replication slot "cutover" on publisher`; nguồn và đích cùng `count = 1002`, `max = 1002`; nhưng sequence ở đích `last_value = 1`, `is_called = f`. Lệnh `INSERT` đầu tiên ở đích nổ `duplicate key value violates unique constraint "orders_pkey"` với `Key (id)=(1) already exists`. Sau `setval`, `INSERT` trả `id = 1003`. `DROP SUBSCRIPTION` in `dropped replication slot "cutover" on publisher`. · **Ý nghĩa:** nếu bỏ bước sequence, **đơn hàng đầu tiên sau cắt chuyển thất bại**, và mọi đơn tiếp theo cũng vậy tới khi sequence tự đếm vượt `max(id)`. Bước dọn slot cũng quan trọng: slot bị bỏ lại trên nguồn giữ WAL mãi mãi (đồng hồ số 3 ở mục 3).

Cách đồng bộ mọi sequence một lần: sau khi **dừng ghi** ở nguồn, sinh lệnh từ nguồn rồi chạy chúng ở đích.

```sql
-- chạy ở NGUỒN, chép output sang ĐÍCH
SELECT format('SELECT setval(%L, %s, true);',
              quote_ident(schemaname) || '.' || quote_ident(sequencename), last_value)
FROM pg_sequences
WHERE last_value IS NOT NULL;
```

Những giới hạn khác cần đọc trước khi chọn đường này: DDL không được chép (đóng băng migration trong thời gian chạy song song), bảng cần khóa chính hoặc `REPLICA IDENTITY` để chép `UPDATE`/`DELETE`, large object không được chép. Danh sách đầy đủ: [Restrictions của logical replication](https://www.postgresql.org/docs/18/logical-replication-restrictions.html). Cơ chế publication/subscription chi tiết ở [Backup, PITR và replication](./03-recovery-and-replication.md).

---

## 5. 14:00 — Xin quyền đọc báo cáo: bảo mật theo vai

Team data nhắn: *"Cho bọn em connection string của app được không, bọn em chỉ đọc thôi."*

Câu trả lời đúng là "không", nhưng câu trả lời **hữu ích** là "đây là tài khoản chỉ đọc của các bạn, 15 phút nữa có". Bảo mật mà làm chậm mọi người thì mọi người sẽ đi đường vòng.

### Mental model: chùm chìa khóa của tòa nhà

| Vai | Ẩn dụ | Có gì | Không có gì |
| --- | --- | --- | --- |
| **owner** (`NOLOGIN`) | Chủ tòa nhà, không ai đăng nhập bằng nó | Sở hữu schema và bảng; được `ALTER`, `DROP` | Không đăng nhập được |
| **migrator** | Đội thi công, có chìa của chủ trong ngày thi công | Thành viên của owner; chạy migration với `SET ROLE owner` | Không dùng trong app |
| **app** | Nhân viên, thẻ vào đúng các phòng làm việc | `SELECT/INSERT/UPDATE/DELETE` trên bảng nghiệp vụ, `USAGE` trên sequence | `DROP`, `TRUNCATE`, `ALTER`, tạo bảng |
| **readonly** | Khách tham quan, chỉ được nhìn | `SELECT` | Mọi thứ khác |

Vì sao tách app khỏi owner? Vì **quyền của app là trần thiệt hại của mọi lỗ hổng trong app**. Một lỗ SQL injection trong app chạy bằng owner có thể `DROP TABLE orders`. Cùng lỗ đó trong app chỉ có DML thì tệ nhất là đọc/sửa dữ liệu mà role được phép. Và nếu bạn dùng RLS ([Capstone multi-tenant](../2-data-modeling/capstones/03-multi-tenant.md#mini-lesson-row-level-security)), app chạy bằng owner hay superuser sẽ **bỏ qua** policy. RLS của bạn thành đồ trang trí.

### Dựng bốn vai

Role là đối tượng **cấp cluster**, không thuộc database nào. Vì vậy mọi role trong bài có tiền tố `drill_` và bị xóa ở cuối mục. Quên xóa thì chúng ở lại trong cluster lab mãi.

**⏸️ THỰC HÀNH 5.1** — dựng nhà và phát chìa (chạy bằng `psql "$DRILLS"`, user `lab` là superuser):

```sql
-- 1. Bốn vai
CREATE ROLE drill_owner    NOLOGIN;
CREATE ROLE drill_migrator LOGIN PASSWORD 'drill-mig' IN ROLE drill_owner;
CREATE ROLE drill_app      LOGIN PASSWORD 'drill-app';
CREATE ROLE drill_readonly LOGIN PASSWORD 'drill-ro';

-- 2. Nhà riêng cho ứng dụng
CREATE SCHEMA shop AUTHORIZATION drill_owner;
REVOKE ALL ON DATABASE lab_drills FROM PUBLIC;
GRANT CONNECT ON DATABASE lab_drills TO drill_migrator, drill_app, drill_readonly;
GRANT USAGE ON SCHEMA shop TO drill_app, drill_readonly;

-- 3. Quyền mặc định cho bảng SẼ được tạo bởi drill_owner
ALTER DEFAULT PRIVILEGES FOR ROLE drill_owner IN SCHEMA shop
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO drill_app;
ALTER DEFAULT PRIVILEGES FOR ROLE drill_owner IN SCHEMA shop
  GRANT USAGE, SELECT ON SEQUENCES TO drill_app;
ALTER DEFAULT PRIVILEGES FOR ROLE drill_owner IN SCHEMA shop
  GRANT SELECT ON TABLES TO drill_readonly;
```

Phần 3 là phần hay bị bỏ qua. `GRANT SELECT ON ALL TABLES IN SCHEMA` chỉ áp cho bảng **đang có**. Bảng do migration tuần sau tạo ra sẽ không có quyền gì. `ALTER DEFAULT PRIVILEGES` là lời dặn trước: "từ nay, bảng nào **drill_owner** tạo trong `shop` thì tự cấp quyền thế này".

Giờ đóng vai migrator chạy một migration, đúng quy trình (nhớ `SET ROLE`):

```bash
psql "postgresql://drill_migrator:drill-mig@127.0.0.1:5433/lab_drills" -X <<'SQL'
SET ROLE drill_owner;
CREATE TABLE shop.vouchers (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code text NOT NULL UNIQUE,
  percent_off int NOT NULL CHECK (percent_off BETWEEN 1 AND 50)
);
INSERT INTO shop.vouchers (code, percent_off) VALUES ('TET2026', 20);
RESET ROLE;
SQL
```

**⏸️ THỰC HÀNH 5.2** — thử từng chìa. **Đoán trước:** trong năm câu cuối, app được làm câu nào?

```bash
psql "postgresql://drill_app:drill-app@127.0.0.1:5433/lab_drills" -X <<'SQL'
INSERT INTO shop.vouchers (code, percent_off) VALUES ('FREESHIP', 10);
SELECT code, percent_off FROM shop.vouchers ORDER BY id;
DROP TABLE shop.vouchers;
TRUNCATE shop.vouchers;
CREATE TABLE shop.hack (i int);
CREATE TABLE public.hack (i int);
SELECT count(*) FROM public.orders;
SQL
psql "postgresql://drill_readonly:drill-ro@127.0.0.1:5433/lab_drills" -X \
  -c "SELECT count(*) FROM shop.vouchers" \
  -c "UPDATE shop.vouchers SET percent_off = 50"
```

→ **Phải thấy:** `INSERT 0 1` và `SELECT` trả 2 voucher (`TET2026`, `FREESHIP`); sau đó năm lỗi theo thứ tự: `must be owner of table vouchers`, `permission denied for table vouchers` (TRUNCATE là quyền riêng, không nằm trong `DELETE`), `permission denied for schema shop`, `permission denied for schema public`, `permission denied for table orders`. Readonly đếm được `2` và bị `permission denied` khi `UPDATE`. · **Ý nghĩa:** mỗi lỗi là một cánh cửa đóng đúng chỗ. Đáng chú ý `CREATE TABLE public.hack` bị từ chối: từ PG15, `PUBLIC` không còn quyền `CREATE` trên schema `public`. Ở PG14 trở về trước, mọi role đăng nhập được đều tạo bảng ở đó được.

### Cái bẫy: migrator quên `SET ROLE`

**⏸️ THỰC HÀNH 5.3** — một migration "bình thường" tuần sau:

```bash
psql "postgresql://drill_migrator:drill-mig@127.0.0.1:5433/lab_drills" -X \
  -c "CREATE TABLE shop.gift_cards (id bigint PRIMARY KEY, balance numeric(12,2) NOT NULL)" \
  -c "SELECT tablename, tableowner FROM pg_tables WHERE schemaname = 'shop' ORDER BY 1"
psql "postgresql://drill_app:drill-app@127.0.0.1:5433/lab_drills" -X -c "SELECT count(*) FROM shop.gift_cards"
```

→ **Phải thấy:** `gift_cards` có `tableowner = drill_migrator`, còn `vouchers` là `drill_owner`; app nhận `ERROR: permission denied for table gift_cards`. · **Ý nghĩa:** migration chạy thành công, CI xanh, deploy xong, và **app sập ở endpoint dùng bảng mới**. Default privileges chỉ áp cho đối tượng do **đúng role đã chỉ định** tạo ra. Migrator tạo bảng bằng chính mình nên không role nào khác có quyền. Xem bằng `\ddp shop` (quyền mặc định đã khai báo) và `\dp shop.*` (quyền thật trên từng bảng): `gift_cards` có cột quyền trống trơn.

> **Quyền mặc định là lời dặn gửi cho một người cụ thể.** Người khác làm thì lời dặn không có hiệu lực.

Phòng bằng hai lớp: template migration luôn bắt đầu bằng `SET ROLE <owner>`, và CI có một kiểm tra sau migration (bài tập 4 cho bạn viết nó).

Một vài công cụ khác đáng biết:

- `pg_read_all_data` (PG14+): role dựng sẵn đọc được mọi bảng. Tiện cho tài khoản BI, nhưng nó đọc **mọi thứ**, kể cả bảng token và dữ liệu cá nhân. Với dữ liệu nhạy cảm, cấp theo schema như trên vẫn an toàn hơn.
- Chữ `m` trong `\dp` (ví dụ `arwdDxtm`) là quyền `MAINTAIN` (PG17+): cho phép `VACUUM`, `ANALYZE`, `REINDEX`, `REFRESH MATERIALIZED VIEW` mà không cần là owner. Hợp với role chạy job bảo trì.

**Dọn dẹp** (bắt buộc, vì role sống ở cấp cluster):

```sql
DROP SCHEMA shop CASCADE;
DROP OWNED BY drill_owner, drill_migrator, drill_app, drill_readonly;
DROP ROLE drill_owner, drill_migrator, drill_app, drill_readonly;
GRANT CONNECT ON DATABASE lab_drills TO PUBLIC;
```

### Cửa ngoài cùng: `pg_hba.conf`, SCRAM và TLS

Quyền ở trên trả lời "vào rồi được làm gì". `pg_hba.conf` trả lời câu hỏi trước đó: **ai được gõ cửa, từ đâu, bằng cách nào.** Mỗi dòng là một luật `loại  database  user  địa chỉ  phương thức`. PostgreSQL đọc **từ trên xuống, dừng ở dòng khớp đầu tiên**, giống luật tường lửa.

| Phương thức | Nghĩa | Dùng khi |
| --- | --- | --- |
| `trust` | Không hỏi gì | Chỉ socket nội bộ trong container lab |
| `scram-sha-256` | Mật khẩu, không gửi mật khẩu qua mạng, chống replay | Mặc định cho mọi kết nối bằng mật khẩu |
| `md5` | Cơ chế cũ | Đã bị đánh dấu ngừng hỗ trợ; chuyển sang SCRAM |
| `cert` | Chứng chỉ client | Dịch vụ nội bộ, không muốn quản lý mật khẩu |
| `reject` | Từ chối | Chặn rõ ràng một nguồn trước các dòng rộng hơn |

Còn `host` và `hostssl`: `host` khớp kết nối TCP có hoặc không TLS; `hostssl` **chỉ** khớp kết nối đã mã hóa. Muốn bắt buộc TLS, dùng `hostssl` và đừng để dòng `host` nào khớp cùng user đó.

**⏸️ THỰC HÀNH 5.4** — phá cửa ngoài trong container dùng một lần. Lưu thành `hba-drill.sh`, chạy bằng `docker run --rm -i --user postgres postgres:18 bash -s < hba-drill.sh`:

```bash
export PATH=/usr/lib/postgresql/18/bin:$PATH
cd /tmp
initdb -D sec -U postgres --auth-local=trust --auth-host=scram-sha-256 > /dev/null
pg_ctl -D sec -o "-p 5499 -k /tmp -c listen_addresses=127.0.0.1" -l sec.log -w start > /dev/null
P="psql -X -h /tmp -p 5499 -U postgres"
APP="host=127.0.0.1 port=5499 user=drill_app dbname=postgres"
cp sec/pg_hba.conf sec/pg_hba.good

echo "== 1. Mật khẩu được lưu thế nào"
$P -c "CREATE ROLE drill_app LOGIN PASSWORD 'app-secret'" \
   -c "SELECT rolname, left(rolpassword, 14) AS stored FROM pg_authid WHERE rolname = 'drill_app'"
$P -c "SET password_encryption = 'md5'" -c "CREATE ROLE drill_legacy LOGIN PASSWORD 'old'"

echo "== 2. Gõ sai một chữ trong pg_hba.conf"
echo "host all drill_app 127.0.0.1/32 scram-sha265" >> sec/pg_hba.conf
$P -Atc "SELECT pg_reload_conf()"; sleep 1
$P -c "SELECT line_number, error FROM pg_hba_file_rules WHERE error IS NOT NULL"
grep "was not reloaded" sec.log

echo "== 3. Dòng trust nằm trên cùng"
{ echo "host all all 127.0.0.1/32 trust"; cat sec/pg_hba.good; } > sec/pg_hba.conf
$P -Atc "SELECT pg_reload_conf()"; sleep 1
PGPASSWORD=sai-be-bet psql -X "$APP" -Atc "SELECT 'mật khẩu sai mà vẫn vào: ' || current_user"

echo "== 4. Bắt buộc TLS"
cd sec && openssl req -new -x509 -days 2 -nodes -subj "/CN=db.lab.local" \
  -keyout server.key -out server.crt > /dev/null 2>&1 && chmod 600 server.key && cd ..
{ grep '^local' sec/pg_hba.good; echo "hostssl all drill_app 127.0.0.1/32 scram-sha-256"; } > sec/pg_hba.conf
$P -q -c "ALTER SYSTEM SET ssl = on" -c "SELECT pg_reload_conf()" > /dev/null; sleep 1
PGPASSWORD=app-secret psql -X "$APP sslmode=disable" -Atc "SELECT 1"
PGPASSWORD=app-secret psql -X "$APP sslmode=require" -Atc "SELECT ssl, version FROM pg_stat_ssl WHERE pid = pg_backend_pid()"
PGPASSWORD=app-secret psql -X "$APP sslmode=verify-full sslrootcert=/tmp/sec/server.crt" -Atc "SELECT 1"
PGPASSWORD=app-secret psql -X "host=db.lab.local hostaddr=127.0.0.1 port=5499 user=drill_app dbname=postgres sslmode=verify-full sslrootcert=/tmp/sec/server.crt" -Atc "SELECT 'verify-full ok'"

echo "== 5. Log đang chép mật khẩu"
$P -q -c "ALTER SYSTEM SET log_statement = 'ddl'" -c "SELECT pg_reload_conf()" > /dev/null; sleep 1
$P -q -c "ALTER ROLE drill_app PASSWORD 'new-secret-123'"
grep "new-secret" sec.log
```

Năm bước, năm bài học:

→ **Phải thấy ở bước 1:** `stored = SCRAM-SHA-256$`; tạo role với `md5` thì nhận `WARNING: setting an MD5-encrypted password` và `DETAIL: MD5 password support is deprecated and will be removed in a future release of PostgreSQL.` · **Ý nghĩa:** PostgreSQL không lưu mật khẩu, chỉ lưu verifier. Hệ thống cũ còn mật khẩu `md5` thì đặt lại mật khẩu khi `password_encryption = scram-sha-256` (mặc định) để chuyển.

→ **Phải thấy ở bước 2:** `pg_reload_conf()` vẫn trả `t`, nhưng `pg_hba_file_rules` chỉ ra `line_number = 127`, `invalid authentication method "scram-sha265"`, và log có `pg_hba.conf was not reloaded`. · **Ý nghĩa:** reload "thành công" không có nghĩa file mới có hiệu lực. File lỗi bị bỏ qua cả file, luật cũ được giữ. Đó là thiết kế an toàn, nhưng nếu bạn đang **siết** quyền thì bản siết đó chưa hề có tác dụng. Luôn hỏi `pg_hba_file_rules` sau khi sửa.

→ **Phải thấy ở bước 3:** `mật khẩu sai mà vẫn vào: drill_app`. · **Ý nghĩa:** dòng `trust` ở trên cùng khớp trước, các dòng `scram-sha-256` bên dưới không bao giờ được xét. **Dòng cụ thể lên trên, dòng rộng xuống dưới.**

→ **Phải thấy ở bước 4:** `sslmode=disable` bị từ chối với `no pg_hba.conf entry for host "127.0.0.1", user "drill_app", database "postgres", no encryption`; `sslmode=require` vào được, `pg_stat_ssl` báo `t|TLSv1.3`; `verify-full` nối bằng `127.0.0.1` bị từ chối với `server certificate for "db.lab.local" does not match host name "127.0.0.1"`; nối bằng tên `db.lab.local` thì in `verify-full ok`. · **Ý nghĩa:** `require` **mã hóa** nhưng **không kiểm** server là ai. Kẻ đứng giữa vẫn có thể giả làm database. Chỉ `verify-full` kiểm cả chứng chỉ lẫn tên máy. Mặc định của libpq là `prefer`: có TLS thì dùng, không có thì lặng lẽ gửi bản rõ. Connection string production nên ghi rõ `sslmode=verify-full`, và database ở cloud thường cấp sẵn file CA cho bạn.

→ **Phải thấy ở bước 5:** log có dòng `LOG:  statement: ALTER ROLE drill_app PASSWORD 'new-secret-123'`. · **Ý nghĩa:** bật audit DDL bằng `log_statement` là **chép mật khẩu ra log dạng chữ thường**, và log thường được gửi sang hệ thống tập trung mà nhiều người đọc được. Đổi mật khẩu bằng `\password` trong `psql` (client băm trước khi gửi), và giới hạn quyền đọc cùng thời gian lưu log.

### Audit: ai đã làm gì

Ba mức, từ rẻ tới đắt:

| Công cụ | Ghi gì | Giá |
| --- | --- | --- |
| `log_connections`, `log_disconnections` | Ai đăng nhập, từ đâu, bằng phương thức nào | Rất rẻ, nên bật |
| `log_statement = 'ddl'` | Mọi câu DDL, nguyên văn | Rẻ; cẩn thận mật khẩu như bước 5 |
| **pgaudit** (extension) | Log có cấu trúc theo lớp: `DDL`, `ROLE`, `READ`, `WRITE`; có thể audit theo đối tượng | Cần `shared_preload_libraries` và restart; log `READ`/`WRITE` trên bảng nóng rất tốn |

Thử pgaudit trong container dùng một lần (`apt-get install postgresql-18-pgaudit`, chạy với `shared_preload_libraries=pgaudit` và `pgaudit.log='ddl,role'`), cùng câu `ALTER ROLE ... PASSWORD` cho ra:

```
LOG:  AUDIT: SESSION,5,1,ROLE,ALTER ROLE,,,ALTER ROLE drill_r PASSWORD <REDACTED>,<not logged>
```

Mật khẩu được che. Còn `log_statement` thì không. Với hệ thống cần audit nghiêm túc (thanh toán, dữ liệu cá nhân), pgaudit là chuẩn thực tế; nhưng nhớ rằng **audit log chỉ có giá trị khi người bị audit không sửa được nó**: gửi sang nơi lưu trữ mà DBA cũng không xóa được.

### Secrets: mật khẩu sống ở đâu

- **Không** nằm trong git, kể cả `.env.example` có giá trị thật. Dùng secret manager của môi trường (AWS Secrets Manager, GCP Secret Manager, Vault, Kubernetes Secret có mã hóa) và nạp vào biến môi trường lúc chạy.
- **Mỗi dịch vụ một role**, để log `application_name` + user cho biết ai làm gì, và thu hồi một dịch vụ không làm sập dịch vụ khác.
- **Xoay mật khẩu không downtime** bằng hai role đăng nhập luân phiên (`app_blue`, `app_green`) cùng là thành viên của một role nhóm giữ quyền. Đổi mật khẩu role đang nghỉ, chuyển app sang nó, rồi tới lượt role kia. `ALTER ROLE ... PASSWORD` không ngắt kết nối đang mở, nên pool cũ vẫn chạy tới khi tự thay kết nối.
- Cloud có IAM authentication (token ngắn hạn thay mật khẩu) thì ưu tiên dùng: mật khẩu không tồn tại thì không lộ được.

---

## 6. 16:00 — Sự cố: migration 3 ms làm kẹt API

Đây là sự cố nổi tiếng nhất của PostgreSQL production, và [DDL và Migration](./01-ddl-and-migrations.md) đã kể nó như một câu chuyện. Hôm nay bạn **trực** nó: tự gây ra, đo nó, cầm máu, và viết lại nó thành postmortem.

### Quy trình ứng cứu: năm bước, đúng thứ tự

```
1. PHÁT HIỆN   cảnh báo hoặc người dùng báo     → ghi mốc giờ đầu tiên
2. CẦM MÁU     làm hệ thống hồi phục            → rollback thay đổi gần nhất, hủy phiên chặn
3. ĐIỀU TRA    vì sao xảy ra                    → bằng chứng: pg_stat_activity, pg_locks, log
4. SỬA GỐC     để không xảy ra lần nữa          → lock_timeout, retry, kiểm tra trong CI
5. HỌC         postmortem không đổ lỗi          → timeline, yếu tố góp phần, hành động có chủ
```

Hai vai trò đáng có ngay cả với đội ba người: **người chỉ huy** (quyết định, không gõ lệnh) và **người ghi chép** (ghi mọi mốc giờ và mọi lệnh đã chạy). Người ghi chép là lý do postmortem có timeline đúng thay vì timeline "theo trí nhớ".

### Tái tạo sự cố

Mở bốn cửa sổ, mỗi cửa sổ đã `export DRILLS=...`. Mỗi cửa sổ là một nhân vật.

**⏸️ THỰC HÀNH 6.1** — dựng hiện trường.

**Cửa sổ A — dashboard BI**, mở transaction rồi bỏ đó (người dùng mở tab rồi đi họp):

```sql
-- psql "$DRILLS"
SET application_name = 'bi-dashboard';
BEGIN;
SELECT count(*) FROM orders;
-- không COMMIT
```

**Cửa sổ B — migration**, nhanh nhất có thể, vì `ADD COLUMN` không giá trị mặc định chỉ sửa catalog:

```sql
-- psql "$DRILLS"
SET application_name = 'migration-042';
SET log_lock_waits = on;
\timing on
ALTER TABLE orders ADD COLUMN gift_note text;
```

**Cửa sổ C — API**, một truy vấn theo khóa chính, bình thường mất dưới 1 ms:

```sql
-- psql "$DRILLS"
SET application_name = 'api';
\timing on
SELECT status FROM orders WHERE id = 7;
```

**Đoán trước:** cửa sổ C, một truy vấn chỉ đọc, có bị treo không? Nó chỉ cần `ACCESS SHARE`, cùng loại với lock mà BI đang giữ.

→ **Phải thấy:** B treo; C **cũng treo**. · **Ý nghĩa:** C không xung đột với A. C xếp hàng **sau B**, và B đang chờ A. Hàng đợi lock của PostgreSQL không cho người đến sau chen lên trước một người đang chờ lock xung đột với mình. Một `ALTER` đứng chờ biến thành một bức tường chắn mọi truy vấn của bảng.

### Điều tra: ai chặn ai

**⏸️ THỰC HÀNH 6.2** — ở **cửa sổ D** (người trực):

```sql
SELECT pid, application_name AS app, state, wait_event_type AS wait_type,
       pg_blocking_pids(pid) AS blocked_by,
       round(extract(epoch FROM now() - coalesce(xact_start, query_start))) AS age_s,
       left(query, 45) AS query
FROM pg_stat_activity
WHERE datname = current_database() AND pid <> pg_backend_pid()
  AND backend_type = 'client backend'
ORDER BY coalesce(xact_start, query_start);
```

→ **Phải thấy** (PID trên máy bạn sẽ khác; máy kiểm chứng có thêm vài phiên `api` chạy nền):

```
  pid  |      app      |        state        | wait_type | blocked_by | age_s |                     query
-------+---------------+---------------------+-----------+------------+-------+----------------------------------------------
 33651 | bi-dashboard  | idle in transaction | Client    | {}         |     8 | SELECT count(*) FROM orders;
 33662 | migration-042 | active              | Lock      | {33651}    |     6 | ALTER TABLE orders ADD COLUMN gift_note text;
 33663 | api           | active              | Lock      | {33662}    |     5 | SELECT status FROM orders WHERE id = 7;
 33667 | api           | active              | Lock      | {33662}    |     4 | SELECT status FROM orders WHERE id = 14;
```

· **Ý nghĩa:** đọc `blocked_by` như mũi tên. Mọi `api` trỏ vào `migration-042`; `migration-042` trỏ vào `bi-dashboard`; `bi-dashboard` không trỏ vào ai và đang **không làm gì** (`idle in transaction`). Gốc cây là phiên có `blocked_by = {}` mà người khác trỏ tới.

Nhìn cùng cảnh đó từ phía lock:

```sql
SELECT l.pid, a.application_name AS app, l.mode, l.granted
FROM pg_locks l JOIN pg_stat_activity a USING (pid)
WHERE l.relation = 'orders'::regclass
ORDER BY l.granted DESC, a.query_start;
```

→ **Phải thấy:** đúng một hàng `granted = t` (`bi-dashboard`, `AccessShareLock`), một `AccessExclusiveLock` của `migration-042` với `granted = f`, và các `AccessShareLock` của `api` cũng `granted = f`. · **Ý nghĩa:** bằng chứng cho postmortem: ai giữ, ai chờ, chờ mức lock nào.

Và từ phía log, nhờ dòng `SET log_lock_waits = on` ở cửa sổ B:

```bash
docker compose logs postgres --since 2m | grep -A2 "still waiting"
```

→ **Phải thấy:**

```
LOG:  process 33662 still waiting for AccessExclusiveLock on relation 25788 of database 25674 after 1000.058 ms
DETAIL:  Process holding the lock: 33651. Wait queue: 33662, 33663.
STATEMENT:  ALTER TABLE orders ADD COLUMN gift_note text;
```

· **Ý nghĩa:** log ghi lại **khi sự cố đã qua**. `pg_stat_activity` chỉ cho bạn hiện tại; nếu bạn tới muộn 5 phút, chỉ log còn kể lại ai giữ, ai chờ. Đó là lý do production nên bật `log_lock_waits` ở mức server (ở bài này ta bật cho một phiên vì không được đổi cấu hình lab). Ngưỡng ghi log là `deadlock_timeout`, mặc định 1 giây.

### Cầm máu: hủy cái mình vừa thêm vào

Có hai lựa chọn: giết `bi-dashboard` (gốc cây), hoặc hủy `migration-042` (bức tường). Chọn cái nào?

> **Hủy thay đổi của mình trước khi giết công việc của người khác.** Migration là thứ vừa thay đổi và là thứ bạn kiểm soát; chạy lại nó lúc khác không mất gì. Phiên BI có thể là một báo cáo tài chính đã chạy 40 phút.

**⏸️ THỰC HÀNH 6.3** — ở cửa sổ D:

```sql
SELECT pg_cancel_backend(pid) FROM pg_stat_activity WHERE application_name = 'migration-042';
```

→ **Phải thấy:** cửa sổ B in `ERROR: canceling statement due to user request` kèm thời gian chờ vài giây; cửa sổ C **lập tức** trả `delivered` kèm `Time:` bằng đúng khoảng thời gian nó đã đứng chờ (máy kiểm chứng: một truy vấn khóa chính mất 4,6 giây). Đếm lại `SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock'` thì ra `0`. · **Ý nghĩa:** API hồi phục trong một giây, không ai mất dữ liệu, `bi-dashboard` không bị đụng tới. Sau đó mới xử lý gốc cây: nhắn chủ phiên BI, hoặc `pg_terminate_backend(<pid>)` nếu không ai nhận (phiên `idle in transaction` không có câu nào đang chạy để `cancel`, chỉ có thể `terminate`). Ở cửa sổ A, gõ `COMMIT;` để kết thúc.

### Sửa gốc: migration biết bỏ cuộc

Nguyên nhân gốc không phải "BI để transaction mở" (chuyện đó sẽ còn xảy ra) và không phải "người chạy migration bất cẩn". Nguyên nhân là **migration được phép chờ lock vô thời hạn**. Sửa bằng `lock_timeout` và thử lại có giãn cách:

**⏸️ THỰC HÀNH 6.4** — mở lại transaction ở cửa sổ A (`BEGIN; SELECT count(*) FROM orders;`), rồi ở cửa sổ B chạy vòng lặp này từ shell. Khoảng 10 giây sau khi nó bắt đầu, gõ `COMMIT;` ở cửa sổ A.

```bash
for attempt in 1 2 3 4 5; do
  echo "lần thử $attempt"
  psql "$DRILLS" -X -v ON_ERROR_STOP=1 \
    -c "SET lock_timeout = '2s'" \
    -c "ALTER TABLE orders ADD COLUMN gift_note text" && break
  sleep $((attempt * 2))
done
```

→ **Phải thấy:** vài lần `ERROR: canceling statement due to lock timeout`, rồi `ALTER TABLE` ngay khi cửa sổ A commit. Trên máy kiểm chứng, A giữ lock khoảng 9 giây: hai lần thất bại, lần thứ ba thành công, tổng 10 giây. · **Ý nghĩa:** trong suốt 10 giây đó, mỗi truy vấn API chờ **tối đa 2 giây** rồi được đi tiếp, thay vì kẹt vô thời hạn. **Một migration thất bại rẻ hơn một hệ thống đứng.** Xong bài thì dọn: `ALTER TABLE orders DROP COLUMN gift_note;`.

Lớp phòng thủ thứ hai, cho chính phiên BI: role dành cho công cụ BI nên có `idle_in_transaction_session_timeout` và `statement_timeout` riêng (`ALTER ROLE ... SET ...`), để một tab bị bỏ quên không giữ lock cả buổi chiều.

---

## 7. 17:30 — Postmortem không đổ lỗi

Hệ thống đã hồi phục. Việc cuối ca trực quan trọng không kém: biến 10 phút hỗn loạn thành một tài liệu giúp **cả đội** không gặp lại nó.

**Blameless** không có nghĩa là không ai chịu trách nhiệm. Nó nghĩa là câu hỏi trung tâm là **"hệ thống nào đã cho phép chuyện này xảy ra?"**, không phải **"ai đã làm?"**. Lý do rất thực dụng: nếu viết postmortem dẫn tới kỷ luật, lần sau mọi người sẽ giấu bằng chứng, và bạn mất thứ duy nhất giúp sửa hệ thống.

Một câu dễ nhớ: **người đi qua vũng nước không phải nguyên nhân của vũng nước.** Người chạy migration làm đúng điều mà công cụ và quy trình cho phép; quy trình đã không có `lock_timeout`.

Hai cái bẫy khi viết:

- **Dừng ở "lỗi do con người".** Đó là chỗ bắt đầu điều tra, không phải kết luận. Hỏi tiếp: vì sao một người làm đúng quy trình vẫn gây ra được chuyện này?
- **Nhầm hồi phục với sửa.** "p95 về bình thường lúc 16:11" chứng minh hệ thống đã hồi phục; nó không chứng minh cơ chế gây sự cố đã bị gỡ. Cơ chế chỉ được coi là sửa khi diễn tập lại (như thực hành 6.4) cho kết quả khác.

### Mẫu điền sẵn

Đây là postmortem cho ca trực hôm nay, ở quy mô production giả định. Chép khung này cho sự cố thật của bạn.

```markdown
# Postmortem: API đơn hàng đứng 10 phút do migration chờ lock

**Mức độ:** SEV-2 · **Thời lượng ảnh hưởng:** 16:01–16:11 (10 phút)
**Người viết:** người trực ca · **Ngày review:** hôm sau, 10:00

## Tóm tắt
Migration 042 (`ALTER TABLE orders ADD COLUMN gift_note text`) xếp hàng chờ
ACCESS EXCLUSIVE lock sau một transaction đang mở của dashboard BI. Mọi truy vấn
tới `orders` xếp hàng sau migration. Hủy migration lúc 16:10 làm hệ thống hồi phục
trong vòng một phút.

## Ảnh hưởng
- Endpoint đọc/ghi `orders` timeout; p95 checkout từ 180 ms lên > 10 s.
- ~1.200 request checkout lỗi (từ log API); không mất dữ liệu.

## Timeline (giờ máy chủ)
| Giờ   | Sự kiện | Nguồn |
|-------|---------|-------|
| 15:40 | Tab dashboard BI mở transaction trên `orders`, không commit | pg_stat_activity.xact_start |
| 16:01 | Deploy chạy migration 042; bắt đầu chờ lock | log: "still waiting for AccessExclusiveLock" |
| 16:02 | Cảnh báo p95 checkout vượt SLO | hệ thống cảnh báo |
| 16:05 | Người trực mở pg_stat_activity, thấy chuỗi chặn api → migration → bi | ghi chép ca trực |
| 16:10 | pg_cancel_backend(migration) | ghi chép ca trực |
| 16:11 | p95 về baseline; số phiên chờ Lock = 0 | dashboard |
| 16:25 | Liên hệ chủ phiên BI, phiên được đóng; migration chạy lại thành công | log |

## Yếu tố góp phần (không phải "nguyên nhân duy nhất")
1. Template migration không đặt `lock_timeout`, nên migration được chờ vô thời hạn.
2. Role BI không có `idle_in_transaction_session_timeout`.
3. Không có cảnh báo trên "số phiên chờ Lock"; mất 3 phút từ cảnh báo tới tìm đúng chỗ.
4. Pipeline deploy không hiển thị migration đang chờ lock (chỉ thấy "đang chạy").

## Điều đã làm tốt
- Chọn hủy migration thay vì giết phiên BI: hồi phục nhanh, không mất việc của ai.
- Truy vấn chuỗi chặn có sẵn trong runbook.

## Hành động
| # | Việc | Loại | Chủ | Hạn |
|---|------|------|-----|-----|
| 1 | Thêm `SET lock_timeout = '2s'` + retry giãn cách vào template migration | Phòng | Backend lead | +3 ngày |
| 2 | `ALTER ROLE bi_reader SET idle_in_transaction_session_timeout = '5min'` | Phòng | DBA | +1 ngày |
| 3 | Cảnh báo khi > 5 phiên chờ Lock trong > 1 phút | Phát hiện | SRE | +1 tuần |
| 4 | Bật `log_lock_waits` ở mức server | Phát hiện | DBA | +1 tuần |
| 5 | Diễn tập lại kịch bản trên staging sau khi xong #1 | Kiểm chứng | Backend lead | +2 tuần |
```

Ba điểm làm mẫu này tốt hơn một bản tường thuật:

- **Mỗi mốc giờ có nguồn.** Không có nguồn thì đó là trí nhớ, và trí nhớ lúc sự cố rất tệ.
- **"Yếu tố góp phần" ở số nhiều.** Sự cố production hiếm khi có một nguyên nhân. Ở đây cần đủ bốn điều kiện; gỡ bất kỳ một điều nào cũng làm sự cố nhỏ đi.
- **Mỗi hành động có chủ, có hạn, có loại.** Hành động không có chủ là lời ước. Cột "loại" giúp thấy bạn đang chỉ phòng, hay đã nghĩ tới phát hiện sớm hơn và kiểm chứng.

---

## 8. Trade-offs

| Quyết định | Được | Mất | Vì sao có đánh đổi này |
| --- | --- | --- | --- |
| Cảnh báo nhiều chỉ số nguyên nhân | Phát hiện sớm | Mệt mỏi vì cảnh báo, người trực bỏ qua cả cảnh báo thật | Chỉ số nguyên nhân dao động cả khi người dùng không bị ảnh hưởng |
| `idle_in_transaction_session_timeout` ngắn | Bug lộ ra sớm, không giữ lock/VACUUM | Job hợp lệ bị ngắt nếu dùng chung role | Timeout không biết ý định, chỉ biết thời gian; nên đặt theo role |
| `pg_upgrade --link` | Nâng cấp nhanh, không cần gấp đôi đĩa | Mất đường quay lui ngay khi khởi động cluster mới | Hai cluster dùng chung file dữ liệu |
| Logical replication cutover | Downtime vài giây | Đóng băng DDL, tự lo sequence, thêm thành phần phải giám sát | Nó chép hàng, không chép trạng thái toàn cluster |
| Tách owner/migrator/app/readonly | Giới hạn thiệt hại của lỗ hổng; RLS có tác dụng thật | Thêm role, thêm bẫy default privileges | Mỗi lớp quyền là một chỗ có thể cấu hình sai |
| `sslmode=verify-full` | Chống giả mạo server | Phải phân phối CA, quản lý tên máy và hạn chứng chỉ | Xác thực cần một bên thứ ba mà client tin |
| Audit chi tiết (pgaudit `read`, `write`) | Truy vết đầy đủ | Log khổng lồ, tốn I/O, chứa dữ liệu nhạy cảm | Mỗi câu lệnh được ghi thêm một lần |
| `lock_timeout` + retry trong migration | Không bao giờ chặn cả bảng quá vài giây | Migration có thể thất bại, deploy phải xử lý retry | Chấp nhận thất bại nhỏ có kiểm soát để tránh thất bại lớn |

---

## 9. Bài tập

### Bài 1 ⭐ — Đọc ảnh chụp lúc 3 giờ sáng

Người trực trước để lại kết quả này rồi đi ngủ:

```
  pid  |     app      |        state        | wait_type | blocked_by | age_s | query
-------+--------------+---------------------+-----------+------------+-------+--------------------------------------------
  4101 | refund-job   | idle in transaction | Client    | {}         |  2710 | UPDATE orders SET status = 'cancelled' WHERE id = 88
  4230 | api          | active              | Lock      | {4101}     |    41 | UPDATE orders SET status = 'shipping' WHERE id = 88
  4232 | api          | active              | Lock      | {4230}     |    39 | UPDATE orders SET status = 'delivered' WHERE id = 88
  4300 | report       | active              |           | {}         |   620 | SELECT shop_id, sum(total_amount) FROM orders ...
```

1. Phiên nào là gốc? Phiên `report` có phải thủ phạm không?
2. Vì sao 4232 bị 4230 chặn chứ không phải bị 4101 chặn trực tiếp?
3. Bạn chạy lệnh gì, với PID nào? Vì sao không dùng `pg_cancel_backend`?
4. Ngoài lock, phiên 4101 còn gây hại gì khác cho cả database?

<details>
<summary>Đáp án</summary>

1. Gốc là **4101** (`refund-job`): `blocked_by = {}`, các phiên khác trỏ về nó, đang `idle in transaction` 45 phút. `report` chạy 10 phút nhưng `blocked_by = {}` và **không ai trỏ vào nó**: chậm nhưng không chặn ai. Đừng giết nó chỉ vì nó lâu.
2. Cả ba cùng muốn sửa hàng `id = 88`. 4230 đến trước, đang chờ khóa hàng của 4101; 4232 xếp hàng sau 4230 trong hàng đợi của cùng hàng đó. `pg_blocking_pids` trả về người đứng **ngay trước** trong hàng chờ cũng như người đang giữ lock xung đột, nên chuỗi hiện ra là 4232 → 4230 → 4101.
3. `SELECT pg_terminate_backend(4101);`. Phiên `idle in transaction` không có câu lệnh nào đang chạy, nên `pg_cancel_backend` không có gì để hủy. Terminate làm transaction của nó rollback: `UPDATE ... 'cancelled'` của refund-job **mất**. Ghi lại để chạy lại job sau.
4. Nó đã `UPDATE`, nên có XID (`backend_xid`) và giữ chân `VACUUM` trên **toàn database** suốt 45 phút. Dead tuple của mọi bảng sinh ra trong thời gian đó chưa dọn được (bài 3 cho bạn đo điều này).

</details>

### Bài 2 ⭐ — Đặt ngưỡng từ baseline

Một tuần bình thường của hệ thống checkout:

- p95 checkout: 150–220 ms, SLO là 400 ms. Giờ cao điểm có ~40 request/giây, 3 giờ sáng có ~0,2 request/giây.
- Kết nối active cao điểm: 35, `max_connections = 100`, pool tổng của các instance là 80.
- Transaction dài nhất mỗi ngày: 2–3 giây, trừ job đối soát lúc 02:00 chạy 25 phút bằng role `recon_job`.

Viết ba luật cảnh báo (điều kiện, thời gian, page hay ticket) cho: độ trễ, kết nối, transaction dài.

<details>
<summary>Đáp án</summary>

Không có đáp án duy nhất. Một lời giải tốt có đủ các ý sau:

- **Độ trễ (page):** p95 > 400 ms liên tục 5–10 phút **và** có ít nhất ~1 request/giây trong cửa sổ. Không có điều kiện số request thì 3 giờ sáng, vài request lẻ cũng làm p95 nhảy loạn và page người trực vô cớ.
- **Kết nối (ticket, page khi chạm trần):** ticket khi active > ~60 (gần gấp đôi baseline cao điểm) trong 10 phút; page khi tổng kết nối tới gần 80 (trần pool), vì lúc đó request bắt đầu chờ pool và triệu chứng sắp xuất hiện. Ngưỡng 80% của `max_connections` không có nghĩa ở đây vì pool chặn trước ở 80.
- **Transaction dài (ticket):** > 5 phút cho mọi role **trừ** `recon_job`, hoặc so với baseline riêng của `recon_job` (ví dụ > 60 phút). Lý do tách theo role: một luật chung hoặc đặt ngưỡng quá cao (bỏ sót bug ở app), hoặc quá thấp (kêu mỗi đêm lúc 02:00 và dạy mọi người lờ nó đi).

Tiêu chí tự chấm: mỗi luật dẫn chiếu baseline hoặc SLO bằng số, có điều kiện thời gian, và nói rõ page hay ticket.

</details>

### Bài 3 ⭐⭐ — Ai đang giữ chân VACUUM

Dùng `inv_drill` từ thực hành 3.4.

1. Cửa sổ A: `SET application_name = 'refund-job'; BEGIN; UPDATE inventories SET stock_reserved = stock_reserved WHERE sku_id = 2;` rồi để đó.
2. Cửa sổ B: `UPDATE inv_drill SET stock_on_hand = stock_on_hand + 1;` rồi `VACUUM (VERBOSE) inv_drill;`. **Đoán trước:** dọn được bao nhiêu hàng chết?
3. Viết truy vấn tìm thủ phạm mà **không** biết trước nó là bảng nào hay app nào.
4. Ngắt thủ phạm, chạy `VACUUM (VERBOSE)` lần nữa.

<details>
<summary>Đáp án</summary>

Bước 2, dòng cần đọc trong output:

```
tuples: 0 removed, ... remain, 50000 are dead but not yet removable
```

Phiên A sửa một bảng **khác** (`inventories`), vậy mà vẫn chặn dọn `inv_drill`. Nó đã có XID, và mọi hàng chết sinh ra sau XID đó có thể vẫn "còn được nhìn thấy" trong mắt nó.

Bước 3:

```sql
SELECT pid, application_name, state, backend_xid, backend_xmin,
       round(extract(epoch FROM now() - xact_start)) AS xact_age_s
FROM pg_stat_activity
WHERE datname = current_database()
  AND (backend_xid IS NOT NULL OR backend_xmin IS NOT NULL)
ORDER BY xact_start;
```

Thủ phạm là `refund-job`, `idle in transaction`, có `backend_xid`. Dòng `removable cutoff:` trong output của `VACUUM VERBOSE` trùng với XID của nó. Bạn có thể thấy cả phiên đang chạy truy vấn này với `backend_xmin` khác rỗng: mọi câu đang chạy đều cầm một snapshot, nhưng snapshot đó mới, không phải thứ giữ hàng chết cũ. Lọc `datname`: phiên ở database khác không giữ hàng chết của bảng thường trong database này.

Bước 4: `SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE application_name = 'refund-job';` rồi `VACUUM (VERBOSE)` cho `tuples: 50000 removed, ..., 0 are dead but not yet removable`.

</details>

### Bài 4 ⭐⭐ — Sửa bẫy default privileges và chặn nó trong CI

Dựng lại bốn vai của thực hành 5.1 và tái tạo `gift_cards` do `drill_migrator` sở hữu (thực hành 5.3).

1. Thử sửa bằng `ALTER TABLE shop.gift_cards OWNER TO drill_owner;` (chạy bằng `drill_migrator`). **Đoán trước:** app đọc được chưa?
2. Sửa cho đúng.
3. Viết một truy vấn CI chạy sau mỗi migration, trả về **danh sách bảng có vấn đề** (rỗng = qua).

<details>
<summary>Đáp án</summary>

1. **Chưa.** App vẫn nhận `permission denied for table gift_cards`. Default privileges chỉ áp **lúc tạo** đối tượng. Đổi owner sau đó không kích hoạt lại chúng.
2. Đổi owner **và** cấp quyền tường minh, bằng owner mới:

   ```sql
   SET ROLE drill_owner;
   GRANT SELECT, INSERT, UPDATE, DELETE ON shop.gift_cards TO drill_app;
   GRANT SELECT ON shop.gift_cards TO drill_readonly;
   RESET ROLE;
   ```

   Sau đó app đọc được (`count = 0`).
3. Một lời giải:

   ```sql
   SELECT c.relname, pg_get_userbyid(c.relowner) AS owner,
          has_table_privilege('drill_app', c.oid, 'SELECT')      AS app_can_read,
          has_table_privilege('drill_readonly', c.oid, 'SELECT') AS ro_can_read
   FROM pg_class c
   WHERE c.relnamespace = 'shop'::regnamespace AND c.relkind IN ('r', 'p')
     AND (pg_get_userbyid(c.relowner) <> 'drill_owner'
          OR NOT has_table_privilege('drill_app', c.oid, 'SELECT')
          OR NOT has_table_privilege('drill_readonly', c.oid, 'SELECT'));
   ```

   Sau bước 2 truy vấn trả 0 hàng; trước bước 2 nó trả `gift_cards`. Nhớ khối dọn dẹp ở cuối mục 5 khi xong.

</details>

### Bài 5 ⭐⭐ — Quay về trước khi cầu cháy

Sửa `upgrade-drill.sh` (thực hành 4.1) để chứng minh: sau `pg_upgrade --link`, **nếu chưa khởi động cluster 18**, cluster 17 vẫn quay lại được.

Gợi ý: bỏ bước 5; trước bước 6, xử lý file `pg_control.old`. Kiểm tra bằng `SELECT version(), count(*) FROM orders` trên cổng 5417.

<details>
<summary>Đáp án</summary>

Thay bước 5 và 6 bằng:

```bash
echo "== Quay lui khi cluster 18 chưa từng khởi động"
mv old/global/pg_control.old old/global/pg_control
$B17/pg_ctl -D old -o "-p 5417 -k /tmp" -l old2.log -w start
$B17/psql -X -h /tmp -p 5417 -U postgres -d shop -Atc "SELECT version(), count(*) FROM orders"
```

Kết quả: `server started`, rồi `PostgreSQL 17.12 ...|2000000` (số minor tùy thời điểm bạn chạy). Lý do: `pg_upgrade --link` chỉ tạo hard link và đổi tên `pg_control`; file dữ liệu chưa bị ai ghi. Một khi cluster 18 khởi động, nó ghi vào chính các file dùng chung đó, và phương án này mất. Câu chốt cho runbook: **"điểm không quay lại" là lệnh `pg_ctl start` đầu tiên của cluster mới**, và trước lệnh đó phải có người xác nhận đối soát đã qua... trên một bản sao, vì đối soát trên cluster mới cũng cần khởi động nó. Đó là lý do diễn tập trên bản sao dữ liệu thật không phải tùy chọn.

</details>

### Bài 6 ⭐⭐ — Đọc `pg_hba.conf` như tường lửa

```
# TYPE    DATABASE  USER          ADDRESS          METHOD
local     all       postgres                       peer
hostssl   all       app_api       10.0.0.0/8       scram-sha-256
host      all       all           10.0.5.0/24      reject
host      all       all           10.0.0.0/8       scram-sha-256
hostssl   all       all           0.0.0.0/0        cert
```

Với mỗi kết nối, dòng nào khớp và kết quả ra sao?

1. `app_api` từ `10.0.5.7`, có TLS, mật khẩu đúng.
2. `app_api` từ `10.0.5.7`, **không** TLS, mật khẩu đúng.
3. `bi_reader` từ `10.0.9.20`, không TLS, mật khẩu đúng.
4. `bi_reader` từ `203.0.113.5` (Internet), có TLS, không có chứng chỉ client.
5. Đội bảo mật muốn mọi kết nối từ `10.0.0.0/8` phải dùng TLS. Sửa ít nhất.

<details>
<summary>Đáp án</summary>

1. Dòng 2 (`hostssl`, user khớp, địa chỉ khớp) → xác thực SCRAM → **vào**. Dòng `reject` ở dưới không bao giờ được xét.
2. Dòng 2 không khớp (`hostssl` cần TLS). Dòng 3: `host` khớp cả kết nối không TLS, `10.0.5.7` nằm trong `10.0.5.0/24` → **bị từ chối**. Có thể bất ngờ: `app_api` có TLS thì vào được từ subnet bị chặn, không TLS thì không.
3. Dòng 3 không khớp (`10.0.9.20` ngoài `10.0.5.0/24`). Dòng 4 khớp → SCRAM → **vào, không mã hóa**.
4. Dòng 2–4 không khớp (user hoặc địa chỉ). Dòng 5 khớp → đòi chứng chỉ client → **thất bại xác thực**.
5. Đổi dòng 4 từ `host` thành `hostssl`. Lưu ý dòng 3 vẫn để `host` là đúng: `reject` nên chặn mọi loại kết nối. Sau khi sửa, kiểm `pg_hba_file_rules` không có `error` rồi mới `pg_reload_conf()`.

</details>

### Bài 7 ⭐⭐⭐ — Biến thể sự cố: kẻ chặn đang chạy, không ngủ

Làm lại thực hành 6.1, nhưng ở cửa sổ A thay bằng một báo cáo **đang chạy**:

```sql
SET application_name = 'monthly-report';
SELECT count(*), pg_sleep(120) FROM (SELECT 1 FROM orders LIMIT 1) t;
```

1. Ảnh chụp của thực hành 6.2 khác gì? Cột nào giúp bạn phân biệt với lần trước?
2. Bạn cầm máu thế nào, theo thứ tự nào?
3. Viết phần "Yếu tố góp phần" và bảng "Hành động" cho postmortem của biến thể này. Có hành động nào khác với mẫu ở mục 7 không?

<details>
<summary>Đáp án</summary>

1. Gốc cây giờ là `monthly-report` với `state = active`, `wait_event_type = Timeout`, `wait_event = PgSleep` (một báo cáo thật sẽ có `IO` hoặc rỗng), `blocked_by = {}`. Lần trước gốc là `idle in transaction` với `wait_event_type = Client`. Cột `state` cho biết phiên gốc đang **làm việc**, chứ không phải bị bỏ quên.
2. Vẫn là `pg_cancel_backend` cho **migration** trước: hồi phục API ngay, không đụng báo cáo. Báo cáo sẽ tự xong; chạy lại migration sau đó, hoặc dùng vòng lặp `lock_timeout` của 6.4. Không có lý do giết báo cáo, trừ khi nó vượt `statement_timeout` của role báo cáo.
3. Yếu tố góp phần khác ở chỗ phiên gốc là **công việc hợp lệ**: báo cáo nặng chạy trên primary trong giờ làm việc, trùng lịch deploy. Hành động mới, ngoài `lock_timeout` (vẫn là hành động số 1): đưa báo cáo sang replica hoặc khung giờ riêng; đặt `statement_timeout` cho role báo cáo; pipeline deploy kiểm tra "có truy vấn nào > N phút trên bảng sắp migrate không" trước khi chạy. Hành động `idle_in_transaction_session_timeout` của mẫu mục 7 **không** giúp gì ở biến thể này. Đó là lý do postmortem phải dựa trên bằng chứng của sự cố cụ thể, không chép từ sự cố trước.

</details>

### Bài 8 ⭐⭐⭐ — Runbook nâng cấp cho chính dự án

Viết runbook một trang để nâng database của dự án từ major hiện tại lên major kế tiếp. Chọn một trong hai phương án (`pg_upgrade --link` hoặc logical replication) và **bảo vệ lựa chọn bằng số**: dung lượng dữ liệu, downtime chấp nhận được, thời gian đo từ diễn tập.

<details>
<summary>Đáp án</summary>

Không có đáp án duy nhất. Tự chấm theo danh sách, đạt khi có ít nhất 8/10:

- [ ] Ghi rõ version nguồn và đích **kèm minor**, và bước cài minor mới nhất của cả hai
- [ ] Liệt kê extension đang dùng (`SELECT extname, extversion FROM pg_extension`) và gói tương ứng cho major đích
- [ ] `pg_upgrade --check` (hoặc kiểm `REPLICA IDENTITY`/khóa chính cho mọi bảng nếu dùng logical) chạy trước ngày G
- [ ] Backup mới + **đã khôi phục thử** trước ngày G; nêu RTO đo được
- [ ] Mốc "điểm không quay lại" được gọi tên (khởi động cluster mới nếu `--link`; mở ghi ở đích nếu logical)
- [ ] Bước đối soát có truy vấn cụ thể (đếm hàng và tổng tiền theo shop) và tiêu chí đạt
- [ ] Logical: có bước đồng bộ sequence; `--link`: có bước `vacuumdb` theo lời nhắc
- [ ] Kế hoạch cho replica và cho chuỗi kết nối của app (DNS, pooler, biến môi trường)
- [ ] Thời gian mỗi bước lấy từ diễn tập, không ước lượng
- [ ] Mục "nếu thất bại ở bước X thì làm gì" cho ít nhất ba bước

</details>

---

## 10. Tự đánh giá

- [ ] Giải thích được ba tầng triệu chứng / tài nguyên / nguyên nhân, và vì sao cảnh báo page nên dựa trên tầng triệu chứng
- [ ] Từ `pg_stat_activity`, tìm được gốc của một chuỗi chặn và phân biệt "chậm" với "đang chặn người khác"
- [ ] Nói được vì sao `idle in transaction` nguy hiểm hơn một câu `active` chạy lâu, và đặt được timeout cho nó theo role
- [ ] Tính chỉ số theo cửa sổ từ hai lần chụp, và giải thích vì sao không đọc bộ đếm cộng dồn
- [ ] Kể tên ba đồng hồ đếm ngược, truy vấn cho mỗi cái, và vì sao `failed_count > 0` là luật cảnh báo sai
- [ ] Chọn được phương án nâng major cho một tình huống cụ thể và nói rõ điểm không quay lại của nó
- [ ] Giải thích vì sao `--check` xanh chưa đủ, và vì sao PG17 → PG18 hay vấp checksums
- [ ] Nhớ bước đồng bộ sequence khi cắt chuyển bằng logical replication
- [ ] Dựng được bốn vai owner/migrator/app/readonly và giải thích bẫy default privileges trong một câu
- [ ] Đọc một `pg_hba.conf` và nói được dòng nào khớp; biết khác biệt giữa `require` và `verify-full`
- [ ] Biết log nào có thể làm lộ mật khẩu và cách tránh
- [ ] Cầm máu sự cố lock theo nguyên tắc "hủy thay đổi của mình trước", rồi sửa gốc bằng `lock_timeout` + retry
- [ ] Viết được postmortem có timeline kèm nguồn, yếu tố góp phần ở số nhiều, và hành động có chủ

Hết ca trực thì dọn phòng:

```bash
docker compose exec -T postgres psql -X -U lab -d lab -c "DROP DATABASE lab_drills WITH (FORCE)"
docker compose exec -T postgres psql -X -U lab -d lab -c "SELECT rolname FROM pg_roles WHERE rolname LIKE 'drill%'"
```

Câu thứ hai phải trả **0 hàng**. Còn hàng nào thì quay lại khối dọn dẹp ở mục 5: role không biến mất cùng database.

> Một runbook chưa từng diễn tập thì không phải runbook. Nó là một tài liệu bạn **hy vọng** đúng, viết bởi một người đã không còn nhớ gì lúc 3 giờ sáng.

---

**Tiếp theo:** [Track 8 · Specialized](../8-specialized/): database của bạn đã sống được qua một ca trực thật. Giờ là lúc chọn công cụ cho những bài toán mà PostgreSQL thuần không giải gọn: tìm kiếm tiếng Việt, dữ liệu phân tích, kiến trúc nhiều kho.

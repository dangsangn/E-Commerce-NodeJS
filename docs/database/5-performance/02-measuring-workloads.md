# 02 — Đo workload và tìm nút thắt: đo trước, sửa sau

> **Thứ Sáu đen tối.** 20:00, marketing gửi email "Black Friday" tới 50.000 khách. 20:03, trang **Lịch sử đơn hàng** từ p95 80 ms vọt lên 900 ms. Kênh #incident bắt đầu nóng.
>
> Bạn A thêm ba index "cho chắc". Bạn B tăng pool từ 10 lên 50 connection mỗi pod. 20:09, 12 pod × 50 = 600 connection đập vào một Postgres có `max_connections = 100`. Log đỏ rực: `FATAL: sorry, too many clients already`. Trang lịch sử đơn không còn chậm nữa — nó **chết hẳn**.
>
> Sáng hôm sau, postmortem tìm ra nguyên nhân thật: một vòng lặp N+1 trong endpoint, mỗi trang bắn 21 câu SQL. Ba index mới không cái nào được dùng. Pool to hơn chỉ làm hàng đợi chuyển từ app sang DB.
>
> Module này dạy bạn làm điều ngược lại: **đo trước, đổi một biến, đo lại** — và biết đo **ở đâu**.

**Điều kiện:** [Index và EXPLAIN](./01-indexing-and-explain.md) (đọc plan, đọc `Buffers`) · [Tích hợp Node.js](../7-application/01-nodejs-integration.md) (pool của `pg`) · [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md#8-advisory-lock) (advisory lock) · Docker chạy được

**Thời lượng:** ~1,5 tuần

**Sau module này bạn làm được:**

- Nhìn một con số p95 tệ và chỉ ra thời gian đang nằm ở **pool, mạng, DB hay app** — trước khi sửa bất cứ thứ gì
- Bật `pg_stat_statements` (và biết vì sao việc đó cần restart) rồi đọc nó như đọc hóa đơn
- Nhận ra năm anti-pattern hiệu năng bằng **số đo**, không bằng cảm giác
- Chạy một benchmark `pgbench` mà người khác tin được
- Thiết kế pool ở app, chọn chế độ PgBouncer, và tính **budget kết nối** cho cả hệ thống

---

## Mục lục

1. [Mental model: hóa đơn thời gian của một request](#1-mental-model-hóa-đơn-thời-gian-của-một-request)
2. [Dựng phòng đo và bật pg_stat_statements](#2-dựng-phòng-đo-và-bật-pg_stat_statements)
3. [Đo có đối chứng: bất ngờ của khách 42](#3-đo-có-đối-chứng-bất-ngờ-của-khách-42)
4. [Năm anti-pattern, mỗi cái một phép đo](#4-năm-anti-pattern-mỗi-cái-một-phép-đo)
5. [Benchmark đúng cách với pgbench](#5-benchmark-đúng-cách-với-pgbench)
6. [Connection pooling: pool ở app và PgBouncer](#6-connection-pooling-pool-ở-app-và-pgbouncer)
7. [Trade-offs](#7-trade-offs)
8. [Bài tập](#bài-tập)
9. [Tự đánh giá](#tự-đánh-giá)

---

## 1. Mental model: hóa đơn thời gian của một request

Khi khách bấm "Lịch sử đơn hàng" và chờ 900 ms, 900 ms đó là một **hóa đơn** gồm nhiều dòng:

```
   Request "GET /orders/history" — 900 ms
   ├── chờ lấy connection từ pool ......  ?   ← pool cạn thì dòng này phình to
   ├── mạng app ↔ DB (mỗi câu một lượt)  ?   ← N+1 nhân dòng này lên 21 lần
   ├── DB thực thi (planning + execution) ?   ← EXPLAIN chỉ nhìn thấy dòng này
   ├── truyền + parse kết quả ............  ?   ← SELECT * làm dòng này béo
   └── code app (map, render JSON) .......  ?
```

`EXPLAIN ANALYZE` mà bạn đã luyện ở [Index và EXPLAIN](./01-indexing-and-explain.md) chỉ đọc được **một dòng** của hóa đơn. Nếu thời gian nằm ở dòng khác, tối ưu query đẹp đến mấy cũng không đổi được con số khách nhìn thấy.

> **Câu chốt:** đừng sửa trước khi biết thời gian nằm ở dòng nào của hóa đơn. Sửa nhầm dòng là cách nhanh nhất để vừa tốn công vừa thêm rủi ro.

### Hai bộ kính: RED cho dịch vụ, USE cho tài nguyên

Có hai phương pháp kinh điển, mỗi cái nhìn một phía:

| | **RED** — nhìn từ phía khách | **USE** — nhìn từ phía máy |
| --- | --- | --- |
| Áp cho | Mỗi endpoint, mỗi dịch vụ | Mỗi tài nguyên: CPU, RAM, đĩa, mạng, **pool connection** |
| Ba chữ | **R**ate (req/s) · **E**rrors (tỷ lệ lỗi) · **D**uration (p50/p95/p99) | **U**tilization (bận bao nhiêu %) · **S**aturation (hàng đợi dài bao nhiêu) · **E**rrors |
| Trả lời | "Khách đang khổ ở đâu, từ lúc nào?" | "Cái gì đang nghẽn?" |
| Ví dụ trong sự cố trên | `/orders/history`: p95 80 → 900 ms từ 20:03 | Pool: 10/10 bận, **38 request đang chờ** — saturation cao |

Mẹo nhớ: **RED là triệu chứng, USE là chẩn đoán.** Bác sĩ nghe bệnh nhân kể đau ở đâu (RED), rồi mới đo huyết áp, chụp phim (USE).

Pool connection cũng là một tài nguyên theo nghĩa USE — và hay bị quên nhất. Dòng "chờ lấy connection" không hiện ở đâu trong Postgres cả: DB thấy mọi thứ bình thường, trong khi app đang xếp hàng.

### Bốn luật của người đo

1. **Đo trước khi sửa.** Không có số "trước" thì số "sau" vô nghĩa. "Nhanh hơn" không phải kết quả; "từ 840 ms xuống 12 ms" mới là kết quả.
2. **Đổi một biến mỗi lượt.** Thêm index **và** tăng pool **và** đổi `work_mem` cùng lúc → nhanh hơn → bạn không biết cái nào có tác dụng, và hai cái kia ở lại mãi mãi.
3. **Lặp lại ≥ 3 lần, bỏ lượt đầu.** Lượt đầu phải đọc từ đĩa, lập plan lần đầu; các lượt sau đọc từ cache. So lượt lạnh với lượt nóng là so táo với cam.
4. **Percentile, không phải trung bình.** Trung bình 72 µs có thể giấu một request 75 ms (bạn sẽ thấy đúng con số này ở mục 5). Khách không cảm nhận trung bình; khách cảm nhận lần chậm nhất của họ.

> Hai câu hỏi đầu tiên khi p95 tăng mà `EXPLAIN` vẫn nhanh: **pool có đang có hàng đợi không** (dòng 1 của hóa đơn)? **mỗi request bắn bao nhiêu câu SQL** (dòng 2)?

---

## 2. Dựng phòng đo và bật pg_stat_statements

### Vì sao cần phòng đo riêng

Benchmark là việc ồn ào: chạy hàng triệu câu, tạo bảng bản sao, đổi cấu hình, restart. Làm trên DB `lab` mà các module khác dùng để tự chấm thì vừa làm lệch đáp số, vừa phải restart container chung. Ta dựng một **cluster dùng một lần** tên `pg_perf`: cùng image `postgres:18`, cùng seed, xóa khi xong. Dựng lại rẻ, nên cứ thoải mái phá.

```bash
docker network create pgperf
docker run -d --name pg_perf --network pgperf \
  -e POSTGRES_USER=lab -e POSTGRES_PASSWORD=lab -e POSTGRES_DB=lab \
  -p 127.0.0.1:5434:5432 postgres:18

# chờ vài giây cho server khởi động, rồi nạp seed (từ thư mục gốc repo)
cat docs/database/labs/seed/01-schema.sql docs/database/labs/seed/02-seed-data.sql \
    docs/database/labs/seed/99-verify.sql \
  | docker exec -i pg_perf psql -X -q -v ON_ERROR_STOP=1 --single-transaction -U lab -d lab -f -
```

Dòng cuối phải là `✅ DB sẵn sàng...` (mất khoảng 20–40 giây). Từ đây, hai hàm tắt dùng cho cả module (chạy được trong cả bash lẫn zsh):

```bash
pp() { docker exec -i pg_perf psql -X -U lab -d lab "$@"; }        # psql vào phòng đo
pb() { docker exec -i pg_perf pgbench -U lab -n "$@"; }            # pgbench trong container
```

Muốn mở phiên `psql` tương tác: `docker exec -it pg_perf psql -X -U lab -d lab`. Dùng `pgbench` **trong container** cũng giải quyết luôn chuyện phiên bản: client và server cùng là 18.

### `pg_stat_statements` — sổ cái của database

`pg_stat_statements` là extension ghi lại, cho **mỗi dạng câu SQL** (hằng số được thay bằng `$1`, `$2`), số lần gọi, tổng thời gian, số hàng, số buffer. Nó trả lời câu hỏi mà `EXPLAIN` không trả lời được: **trong một giờ qua, thời gian DB đã đi đâu?**

Nó cần cấp phát vùng nhớ chung lúc server khởi động, nên phải nằm trong `shared_preload_libraries` — và tham số đó **chỉ đổi được khi restart**.

**⏸️ THỰC HÀNH 2.1** — thử dùng khi chưa bật:

```sql
SHOW shared_preload_libraries;
CREATE EXTENSION pg_stat_statements;
SELECT count(*) FROM pg_stat_statements;
```

→ **Phải thấy:** `shared_preload_libraries` rỗng; `CREATE EXTENSION` **thành công** (!); nhưng câu `SELECT` báo `ERROR: pg_stat_statements must be loaded via "shared_preload_libraries"`. · **Ý nghĩa:** tạo extension chỉ tạo view và hàm trong database. Phần thu thập số liệu là thư viện phải nạp vào **mọi** process từ lúc khởi động. Container `ecommerce_postgres_lab` của bạn cũng đang ở trạng thái này.

**⏸️ THỰC HÀNH 2.2** — bật nó, và **cảm nhận** cái giá của restart. Mở **hai** terminal.

Terminal 1:

```sql
ALTER SYSTEM SET shared_preload_libraries = 'pg_stat_statements';
SELECT pg_reload_conf();
SELECT name, setting, pending_restart FROM pg_settings WHERE name = 'shared_preload_libraries';
```

Terminal 2 — một "khách hàng" đang chạy query dài, rồi restart ngay trong lúc đó:

```bash
docker exec -i pg_perf psql -X -U lab -d lab -c "SELECT pg_sleep(30)" &
docker restart pg_perf
```

Rồi kiểm tra lại (sau khi container lên):

```sql
SHOW shared_preload_libraries;
SELECT count(*) > 0 AS da_ghi FROM pg_stat_statements;
```

→ **Phải thấy:** sau `pg_reload_conf()`, `setting` vẫn rỗng nhưng `pending_restart = t` — Postgres nói thẳng "tôi ghi nhận rồi, nhưng phải restart". Câu `pg_sleep` ở terminal 2 chết với `FATAL: terminating connection due to administrator command` rồi `server closed the connection unexpectedly`. Sau restart, `shared_preload_libraries = pg_stat_statements` và `da_ghi = t`. · **Ý nghĩa:** `ALTER SYSTEM` ghi vào `postgresql.auto.conf` trong thư mục dữ liệu, nên nó sống qua restart. Còn restart thì **cắt mọi connection đang mở**: trên production, mọi request đang chạy dở sẽ lỗi. Đó là lý do `pg_stat_statements` nên được bật **ngay từ ngày đầu** dựng server, chứ không phải lúc 20:05 tối thứ Sáu.

> **Với container lab chính của bạn:** làm đúng hai lệnh SQL trên rồi `docker compose restart postgres`. Cái giá: mọi phiên `psql` đang mở bị ngắt, app đang chạy sẽ có vài giây lỗi kết nối. Dữ liệu không mất. Trên managed DB (RDS, Cloud SQL), extension này thường đã nằm sẵn trong preload hoặc đổi qua parameter group — vẫn kèm một lần reboot.

### Chuẩn bị bảng thí nghiệm

Theo quy ước của giáo trình, mọi thí nghiệm chạy trên **bảng bản sao**:

```sql
CREATE TABLE ord_perf AS SELECT * FROM orders ORDER BY id;
ALTER TABLE ord_perf ADD PRIMARY KEY (id);
CREATE INDEX ord_perf_shop_recent ON ord_perf (shop_id, placed_at DESC, id DESC);

CREATE TABLE oi_perf AS SELECT * FROM order_items ORDER BY id;
ALTER TABLE oi_perf ADD PRIMARY KEY (id);
CREATE INDEX oi_perf_order ON oi_perf (order_id);

VACUUM ANALYZE ord_perf;
VACUUM ANALYZE oi_perf;
```

`ord_perf_shop_recent` phục vụ màn hình "đơn mới nhất của shop" (mỗi shop đúng 1.500 đơn — xem [đặc điểm dữ liệu](../labs/README.md#đặc-điểm-dữ-liệu-cần-biết)). `oi_perf_order` là index trên khóa ngoại mà schema lab cố tình bỏ trống.

### Đọc sổ cái

Câu bạn sẽ chạy nhiều nhất đời (phiên bản đầy đủ có trong [Vận hành và tuning mục 5](../6-operations/02-ops-and-tuning.md#5-monitoring-những-câu-query-bạn-nên-biết-thuộc)):

```sql
SELECT calls,
       round(total_exec_time::numeric)    AS total_ms,
       round(mean_exec_time::numeric, 3)  AS mean_ms,
       rows,
       left(regexp_replace(query, '\s+', ' ', 'g'), 70) AS query
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 10;
```

Ba cột đọc theo thứ tự: **`total_exec_time`** (tổng tác động lên DB — sắp theo cột này), **`calls`** (gọi bao nhiêu lần — con số này lố là dấu hiệu N+1), **`rows / calls`** (mỗi lần trả bao nhiêu hàng — lố là dấu hiệu thiếu `LIMIT` hoặc `SELECT` thừa). Muốn bắt đầu một phép đo sạch: `SELECT pg_stat_statements_reset();`.

> Câu đố của sổ cái: query A chạy 2 giây, mỗi giờ một lần. Query B chạy 5 ms, 200.000 lần mỗi giờ. Cái nào ngốn DB nhiều hơn? A: 2 giây/giờ. B: **1.000 giây/giờ** — gấp 500 lần. Query "chậm" hiếm khi là query đắt.

---

## 3. Đo có đối chứng: bất ngờ của khách 42

Trở lại sự cố: trang lịch sử đơn của **một khách**. Ứng viên số một là query này:

```sql
SELECT id, placed_at, total_amount
FROM ord_perf
WHERE customer_id = 42
ORDER BY placed_at DESC, id DESC
LIMIT 20;
```

Theo quy tắc equality → sort ở [Index và EXPLAIN mục 3](./01-indexing-and-explain.md#3-thứ-tự-cột-trong-composite-index), index "sách giáo khoa" là `(customer_id, placed_at DESC, id DESC)`: nhảy thẳng tới khách 42, đọc sẵn theo thứ tự, khỏi sort.

**⏸️ THỰC HÀNH 3.1** — đo trước, tạo index, đo lại (chạy câu sau **hai lần** để có lượt nóng):

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, placed_at, total_amount FROM ord_perf WHERE customer_id = 42
ORDER BY placed_at DESC, id DESC LIMIT 20;

CREATE INDEX ord_perf_cust_recent ON ord_perf (customer_id, placed_at DESC, id DESC);

EXPLAIN (ANALYZE, BUFFERS)
SELECT id, placed_at, total_amount FROM ord_perf WHERE customer_id = 42
ORDER BY placed_at DESC, id DESC LIMIT 20;
```

**Đoán trước:** sau khi có index, plan còn node `Sort` không?

→ **Phải thấy:** trước: `Parallel Seq Scan`, `Rows Removed by Filter: 99998` (mỗi process trong 3), khoảng **3.700** buffers, ~9 ms (lượt lạnh ngay sau khi khởi động có thể vài chục ms). Sau: **vẫn có `Sort`** (`quicksort  Memory: 25kB`) nằm trên `Bitmap Heap Scan` + `Bitmap Index Scan on ord_perf_cust_recent`, `Heap Blocks: exact=6`, **9** buffers, 0,05–0,1 ms. Đúng **6 dòng**. · **Ý nghĩa:** index được dùng để **tìm**, nhưng không được dùng để **sắp**. Nhanh hơn khoảng 100 lần, nhưng không theo cách sách giáo khoa nói.

### Vì sao planner "lười" không dùng thứ tự của index?

Vì sort 6 dòng gần như **miễn phí**. Mỗi khách trong lab có đúng 6 đơn. Planner có hai lựa chọn:

| Kế hoạch | Làm gì | Cost ước tính |
| --- | --- | ---: |
| Bitmap Heap Scan + Sort | Gom 6 con trỏ, đọc 6 page **theo thứ tự vật lý**, sort 6 dòng trong RAM | **27,91** |
| Index Scan (bỏ Sort) | Đi dọc index theo thứ tự, mỗi mục nhảy một lần sang heap | ~28,2 |

Hai lựa chọn chênh nhau **1%**. Planner chọn cái rẻ hơn một chút, và nó đúng: sort 6 phần tử là vài trăm phép so sánh, nhỏ hơn sai số đo.

**⏸️ THỰC HÀNH 3.2** — ép planner đi đường kia để tự xem cost:

```sql
SET enable_bitmapscan = off;
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, placed_at, total_amount FROM ord_perf WHERE customer_id = 42
ORDER BY placed_at DESC, id DESC LIMIT 20;
RESET enable_bitmapscan;
```

→ **Phải thấy:** `Index Scan using ord_perf_cust_recent`, **không còn `Sort`**, cost tổng khoảng `28.2` (so với `27.91` ở 3.1), thời gian cùng cỡ. · **Ý nghĩa:** "bỏ được Sort" chỉ là một **lựa chọn** index mở ra, không phải mệnh lệnh. `enable_*` chỉ dùng để học và debug, đừng bao giờ để nó trong code.

### Vậy khi nào index thật sự xóa được node Sort?

Khi sort trở nên **đắt** — tức là có nhiều dòng phải sắp — và `LIMIT` cho phép dừng sớm. Shop có 1.500 đơn, cùng dạng query:

**⏸️ THỰC HÀNH 3.3** — đoán trước cho từng câu: có `Sort` hay không?

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, placed_at, total_amount FROM ord_perf WHERE shop_id = 42
ORDER BY placed_at DESC, id DESC LIMIT 20;          -- (a) 1.500 khớp, lấy 20

EXPLAIN (ANALYZE, BUFFERS)
SELECT id, placed_at, total_amount FROM ord_perf WHERE shop_id = 42
ORDER BY placed_at DESC, id DESC;                    -- (b) 1.500 khớp, lấy hết
```

→ **Phải thấy:** (a) `Limit` → `Index Scan using ord_perf_shop_recent`, **không có Sort**, `rows=20`, khoảng **24** buffers, < 0,1 ms. (b) quay về `Bitmap Heap Scan` (`Heap Blocks: exact=1500`) + `Sort` (`quicksort`, ~100 kB), khoảng **1.500** buffers, 1,5–2 ms. · **Ý nghĩa:** index thắng Sort khi **(nhiều dòng khớp) × (LIMIT nhỏ)**: đi dọc index, đọc 20 mục là dừng, 1.480 mục còn lại không bao giờ bị chạm. Khi phải lấy hết 1.500 dòng, đọc heap theo thứ tự vật lý rồi sort lại rẻ hơn nhảy 1.500 lần theo thứ tự index.

> **Câu chốt:** **Index cho planner thêm lựa chọn, không ra lệnh cho planner.** Muốn biết index có "đáng" không, đo trên phân phối thật: khách mua 6 đơn và khách sỉ mua 6.000 đơn cho ra hai plan khác nhau từ cùng một câu SQL.

Bài học phụ về **dữ liệu lab**: seed cho mỗi khách đúng 6 đơn, nên mọi khách đều "nhỏ". Ở production, phân phối lệch (vài khách sỉ có hàng nghìn đơn) là chuyện thường. Bài tập 1 cho bạn tự tạo một "khách sỉ" để thấy plan đổi.

---

## 4. Năm anti-pattern, mỗi cái một phép đo

Năm lỗi dưới đây chiếm phần lớn các sự cố "tự nhiên chậm" trong ứng dụng web. Mỗi cái có một phép đo, để lần sau bạn **chứng minh** chứ không chỉ "cảm thấy".

Chuẩn bị thư mục cho các script `pgbench` (file nằm trên máy bạn, được đưa vào container qua stdin bằng `-f -`):

```bash
mkdir -p /tmp/perf-lab
cd /tmp/perf-lab
```

### 4.1 N+1 — chết vì một nghìn nhát cắt

**Tình huống:** dashboard shop hiện 20 đơn mới nhất kèm danh sách sản phẩm trong từng đơn. Code "tự nhiên" nhất:

```ts
const orders = await repo.latestOrders(shopId, 20)        // 1 câu
for (const o of orders) {
  o.items = await repo.itemsOf(o.id)                       // + 20 câu
}
```

Mỗi câu đều nhanh và đều dùng index. Không câu nào hiện trong danh sách "query chậm". Đó chính là lý do N+1 sống lâu: **không có thủ phạm, chỉ có đồng phạm**.

Hai script `pgbench` mô phỏng hai cách viết. Bản N+1 lấy 20 `order_id` ngẫu nhiên thay cho 20 id thật của danh sách: mỗi lần tra vẫn là một lần nhảy index như thật, nên chi phí tương đương.

```bash
{
  echo '\set sid random(1, 200)'
  echo 'SELECT id FROM ord_perf WHERE shop_id = :sid ORDER BY placed_at DESC, id DESC LIMIT 20;'
  for i in $(seq 1 20); do
    echo '\set oid random(1, 300000)'
    echo 'SELECT product_name, quantity, line_total FROM oi_perf WHERE order_id = :oid;'
  done
} > n1.sql

cat > batch.sql <<'EOF'
\set sid random(1, 200)
SELECT o.id, oi.product_name, oi.quantity, oi.line_total
FROM (SELECT id FROM ord_perf
      WHERE shop_id = :sid
      ORDER BY placed_at DESC, id DESC
      LIMIT 20) o
JOIN oi_perf oi ON oi.order_id = o.id;
EOF
```

**⏸️ THỰC HÀNH 4.1** — đo cả hai, mỗi bản 3 lần, rồi đọc sổ cái:

```bash
pp -c "SELECT pg_stat_statements_reset()"
pb -c 1 -T 10 -f - lab < n1.sql      # lặp 3 lần
pb -c 1 -T 10 -f - lab < batch.sql   # lặp 3 lần
```

Rồi chạy câu "đọc sổ cái" ở mục 2.

→ **Phải thấy:** N+1: `latency average` ≈ **0,75 ms**/trang (~1.300 tps). Batch: ≈ **0,15 ms**/trang (~6.700 tps) — **nhanh gấp ~5 lần**. Trong `pg_stat_statements`: câu `... FROM oi_perf WHERE order_id = $1` có `calls` **gấp đúng 20 lần** câu danh sách và `mean_ms` chỉ ~**0,004**; câu batch có `mean_ms` ~0,06. · **Ý nghĩa:** cộng thời gian **DB** của N+1 (1 × 0,009 + 20 × 0,004 ≈ 0,09 ms) — gần bằng câu batch. DB không hề vất vả hơn! Thời gian chênh lệch nằm ở **21 lượt khứ hồi** (gửi câu, parse, chờ kết quả) — dòng 2 của hóa đơn.

Và đây mới là localhost, nơi một lượt khứ hồi tốn vài chục micro giây. Ở production, app và DB ở hai máy (thậm chí hai availability zone), một lượt khứ hồi 0,5–1 ms là bình thường:

```
N+1:   21 lượt × 0,5 ms  ≈ 10,5 ms chỉ để... chờ mạng
Batch:  1 lượt × 0,5 ms  ≈  0,5 ms
```

Trang 50 đơn thì 51 lượt. Trang có 3 tầng lồng nhau (đơn → dòng đơn → SKU) thì N+1 thành N×M+1.

**Cách sửa** (theo thứ tự ưu tiên):

- **Một câu JOIN** như `batch.sql` khi kết quả không bị nhân bản quá nhiều.
- **Hai câu, câu thứ hai dùng `= ANY($1)`**: lấy danh sách id, rồi `SELECT ... WHERE order_id = ANY($1)` với mảng id (bẫy `IN ($1)` ở [Tích hợp Node.js](../7-application/01-nodejs-integration.md)). Hai lượt khứ hồi cố định, bất kể N. Đây là cách các DataLoader (GraphQL) làm.
- Phát hiện sớm: test đếm số query mỗi endpoint; log cảnh báo khi một request bắn > 10 câu.

> **Câu chốt:** N+1 không làm DB chậm — nó làm **request** chậm. Sổ cái sẽ thấy một câu siêu nhanh với `calls` khổng lồ; đó là dấu vân tay.

### 4.2 `SELECT *` — mua cả xe tải để chở một hộp sữa

Bảng `products` trong lab rất gọn (~100 byte/hàng). Sản phẩm thật thì có `description` dài cả nghìn ký tự, `attributes` jsonb, ảnh... Ta mô phỏng bằng một bản sao có thêm cột mô tả ~1,3 KB:

```sql
CREATE TABLE prod_perf AS
SELECT p.*, repeat(md5(p.id::text), 40) AS description
FROM products p ORDER BY id;
ALTER TABLE prod_perf ADD PRIMARY KEY (id);
CREATE INDEX prod_perf_shop_list ON prod_perf (shop_id, created_at DESC) INCLUDE (id, name, status);
VACUUM ANALYZE prod_perf;
SELECT pg_size_pretty(pg_table_size('products')) AS goc,
       pg_size_pretty(pg_table_size('prod_perf')) AS co_mo_ta;
```

Màn hình "danh sách sản phẩm của shop" chỉ cần `id, name, status, created_at`.

**⏸️ THỰC HÀNH 4.2** — `SERIALIZE` (có từ PostgreSQL 17) đo luôn số byte phải gửi về client:

```sql
EXPLAIN (ANALYZE, BUFFERS, SERIALIZE)
SELECT * FROM prod_perf WHERE shop_id = 42 ORDER BY created_at DESC;

EXPLAIN (ANALYZE, BUFFERS, SERIALIZE)
SELECT id, name, status, created_at FROM prod_perf WHERE shop_id = 42 ORDER BY created_at DESC;
```

→ **Phải thấy:** bảng phình từ **2.144 kB** lên **32 MB**. `SELECT *`: `Bitmap Heap Scan` + `Sort`, khoảng **106** buffers, `Serialization: ... output=136kB`. Bản chọn cột: **`Index Only Scan`**, `Heap Fetches: 0`, **4** buffers, `output=7kB`. Cùng 100 sản phẩm. · **Ý nghĩa:** `SELECT *` thua hai lần: (1) gửi gấp ~19 lần số byte qua mạng, rồi app phải parse hết; (2) **mất Index Only Scan**, vì index không thể chứa mọi cột.

Đo ở tầng throughput:

```bash
printf '\\set sid random(1, 200)\nSELECT * FROM prod_perf WHERE shop_id = :sid ORDER BY created_at DESC;\n' > star.sql
printf '\\set sid random(1, 200)\nSELECT id, name, status, created_at FROM prod_perf WHERE shop_id = :sid ORDER BY created_at DESC;\n' > narrow.sql
pb -c 4 -j 4 -T 8 -f - lab < star.sql      # lặp 3 lần
pb -c 4 -j 4 -T 8 -f - lab < narrow.sql    # lặp 3 lần
```

→ **Phải thấy:** bản chọn cột đạt khoảng **3–3,5 lần** tps của `SELECT *` (máy kiểm chứng: ~10.000 so với ~33.000). · **Ý nghĩa:** chưa tính mạng thật. Qua mạng 1 Gbps, 136 kB mỗi request là ~1 ms chỉ để truyền.

`SELECT *` vẫn ổn ở chỗ nó **không** nằm trên đường nóng: script quản trị, debug, màn hình chi tiết một bản ghi cần gần hết các cột. Còn có một cái bẫy ngầm nữa: `SELECT *` trong code nghĩa là **thêm cột vào bảng sẽ âm thầm làm mọi query nặng thêm** — kể cả khi không màn hình nào cần cột đó.

### 4.3 OFFSET sâu — đếm bộ bài từ đầu để lấy lá thứ 100.000

Trang quản trị "tất cả đơn, mới nhất trước", mỗi trang 20 đơn:

```sql
CREATE INDEX ord_perf_recent ON ord_perf (placed_at DESC, id DESC);
```

**⏸️ THỰC HÀNH 4.3** — đoán trước: `OFFSET 100000` đọc bao nhiêu dòng để trả 20 dòng?

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT id, placed_at, total_amount FROM ord_perf
ORDER BY placed_at DESC, id DESC LIMIT 20 OFFSET 0;
EXPLAIN (ANALYZE, BUFFERS) SELECT id, placed_at, total_amount FROM ord_perf
ORDER BY placed_at DESC, id DESC LIMIT 20 OFFSET 10000;
EXPLAIN (ANALYZE, BUFFERS) SELECT id, placed_at, total_amount FROM ord_perf
ORDER BY placed_at DESC, id DESC LIMIT 20 OFFSET 100000;
EXPLAIN (ANALYZE, BUFFERS) SELECT id, placed_at, total_amount FROM ord_perf
ORDER BY placed_at DESC, id DESC LIMIT 20 OFFSET 280000;
```

→ **Phải thấy:** cả bốn câu cùng `Index Scan using ord_perf_recent`, nhưng `rows` của node đó là **20 → 10.020 → 100.020 → 280.020**. Buffers ~20 → ~9.400 → ~93.000 → ~260.000; thời gian < 0,1 ms → ~11 ms → ~45 ms → ~115 ms. · **Ý nghĩa:** `OFFSET n` không "nhảy" được: Postgres phải **đọc rồi vứt** n dòng. Ở đây mỗi dòng lại nằm ở một page heap khác (bảng xếp theo `id`, index theo ngày), nên buffers ≈ số dòng. Trang 5.000 chậm gấp nghìn lần trang 1 — và bot crawl hay vào đúng những trang đó.

**Keyset pagination** ("seek method"): thay vì "bỏ qua 100.000 dòng", nói "cho tôi 20 dòng **đứng sau** dòng cuối tôi đã thấy":

```sql
-- giả sử trang trước kết thúc ở dòng thứ 100.000; lấy "dấu trang" của nó
SELECT placed_at AS last_at, id AS last_id FROM ord_perf
ORDER BY placed_at DESC, id DESC LIMIT 1 OFFSET 99999 \gset

EXPLAIN (ANALYZE, BUFFERS)
SELECT id, placed_at, total_amount FROM ord_perf
WHERE (placed_at, id) < (:'last_at', :last_id)
ORDER BY placed_at DESC, id DESC
LIMIT 20;
```

→ **Phải thấy:** `Index Cond: (ROW(placed_at, id) < ROW(...))`, `rows=20`, khoảng **22** buffers, ~0,05 ms — nhanh như trang 1. (Dấu trang trên seed: `2025-01-01 12:00:00+00`, id `166829`.) · **Ý nghĩa:** điều kiện so sánh **cả bộ** `(placed_at, id)` khớp đúng thứ tự của index, nên Postgres nhảy thẳng tới vị trí dấu trang rồi đọc 20 mục. Trang bao nhiêu cũng như nhau.

Kiểm chứng hai cách cho cùng kết quả:

```sql
SELECT (SELECT array_agg(id) FROM (SELECT id FROM ord_perf ORDER BY placed_at DESC, id DESC
                                   LIMIT 20 OFFSET 100000) a)
     = (SELECT array_agg(id) FROM (SELECT id FROM ord_perf
                                   WHERE (placed_at, id) < (:'last_at', :last_id)
                                   ORDER BY placed_at DESC, id DESC LIMIT 20) b) AS cung_ket_qua;
```

→ **Phải thấy:** `cung_ket_qua = t`.

**Cái bẫy chết người: quên khóa tie-break.** Trên seed này mọi đơn cùng một giờ trong ngày, nên mỗi ngày có hàng trăm đơn **cùng `placed_at`**. Keyset chỉ theo `placed_at`:

**⏸️ THỰC HÀNH 4.4** — đếm số đơn bị "nuốt mất":

```sql
SELECT count(*) AS cung_ngay_bi_bo_qua
FROM ord_perf WHERE placed_at = :'last_at' AND id < :last_id;
```

→ **Phải thấy:** **322**. · **Ý nghĩa:** `WHERE placed_at < :last_at` nhảy sang ngày hôm trước, bỏ qua 322 đơn cùng ngày chưa hiển thị (ngày đó có 581 đơn). Không lỗi, không cảnh báo, chỉ là khách tìm mãi không thấy đơn của mình. **Khóa sắp xếp của keyset phải duy nhất** — thêm `id` vào cuối.

| | `OFFSET` | Keyset |
| --- | --- | --- |
| Tốc độ trang sâu | Tệ dần tuyến tính | Hằng số |
| Nhảy tới "trang 37" | ✅ | ❌ chỉ "trang sau / trang trước" |
| Ổn định khi có đơn mới chen vào | ❌ trùng hoặc sót dòng giữa hai trang | ✅ |
| Hợp với | Báo cáo admin ít trang, có tổng số trang | Feed, infinite scroll, API, export |

### 4.4 Hàm bọc cột — lần này kèm hai cú lừa mới

[Index và EXPLAIN mục 7](./01-indexing-and-explain.md#7-chín-lý-do-index-không-được-dùng) đã cho bạn thấy `placed_at::date = ...` không tra được index. Ở đây là anh em họ của nó, hay gặp trong báo cáo tháng:

**⏸️ THỰC HÀNH 4.5**

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*), sum(total_amount) FROM ord_perf
WHERE date_trunc('month', placed_at) = '2025-06-01';

EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*), sum(total_amount) FROM ord_perf
WHERE placed_at >= '2025-06-01' AND placed_at < '2025-07-01';
```

→ **Phải thấy:** câu đầu `Parallel Seq Scan` với `Filter: (date_trunc(...) = ...)`, ~20 ms; câu sau `Bitmap Index Scan on ord_perf_recent` với `Index Cond` là một khoảng, ~6–7 ms. Cả hai trả **16.369** đơn. Nhìn kỹ dòng `rows`: câu đầu planner **ước tính** ~625 dòng mỗi process (~1.900 tổng) trong khi thực tế 16.369 — lệch gần 9 lần. Câu sau ước tính ~15.900, sát thực tế. · **Ý nghĩa:** hàm bọc cột gây **hai** thiệt hại: không tra được index, **và** planner mất thống kê nên đoán mò (selectivity mặc định cho biểu thức). Ở query đơn thì chỉ chậm; trong một JOIN lớn, ước tính sai 9 lần có thể chọn sai cả thuật toán JOIN ([Planner mục 8](../3-engine-internals/02-planner-and-statistics.md#8-hiệu-ứng-domino--một-con-số-sai-kéo-đổ-cả-plan)).

Để ý buffers: hai câu đọc gần như cùng số page (~3.640). Một tháng có 16.000 đơn rải trên gần như mọi page của bảng, nên index chỉ tiết kiệm phần **đánh giá 300.000 lần hàm `date_trunc`**. Index giúp nhiều nhất khi khoảng hẹp; đừng kỳ vọng phép màu với khoảng chiếm 5% bảng.

Cú lừa thứ hai — thử "sửa" bằng expression index:

```sql
CREATE INDEX ord_perf_month ON ord_perf (date_trunc('month', placed_at));
```

→ **Phải thấy:** `ERROR: functions in index expression must be marked IMMUTABLE`. · **Ý nghĩa:** với `timestamptz`, "tháng 6" bắt đầu lúc nào **phụ thuộc múi giờ của phiên** (`TimeZone`). Cùng một hàng, phiên ở UTC và phiên ở `Asia/Ho_Chi_Minh` tính ra hai tháng khác nhau cho đơn đặt lúc 23:00 ngày 30/6 — nên kết quả không cố định, không index được. Viết lại thành khoảng (`>= ... AND < ...`) với mốc có múi giờ rõ ràng vừa nhanh vừa đúng.

> **Câu chốt:** **để cột "trần", đưa phép tính sang phía hằng số.** `placed_at >= X` thay vì `f(placed_at) = Y`.

### 4.5 Index dư — sống nhờ thắng sát nút

Ai đó thêm `(shop_id)` "cho query đếm đơn của shop", không để ý đã có `(shop_id, placed_at DESC, id DESC)`:

**⏸️ THỰC HÀNH 4.6**

```sql
CREATE INDEX ord_perf_shop ON ord_perf (shop_id);
SELECT indexrelname, pg_size_pretty(pg_relation_size(indexrelid)) AS size
FROM pg_stat_user_indexes WHERE relname = 'ord_perf' ORDER BY 1;

EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM ord_perf WHERE shop_id = 42;

BEGIN;
DROP INDEX ord_perf_shop;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM ord_perf WHERE shop_id = 42;
ROLLBACK;
```

**Đoán trước:** khi có cả hai, planner chọn index nào cho câu `count(*)`?

→ **Phải thấy:** `ord_perf_shop` chỉ **~2,1 MB** (deduplication của B-tree nén các giá trị trùng), `ord_perf_shop_recent` ~12 MB. Planner **chọn index dư** (`Index Only Scan using ord_perf_shop`, ~8 buffers). Bỏ nó đi (trong transaction), plan chuyển sang `Index Only Scan using ord_perf_shop_recent` với ~12 buffers, thời gian gần như bằng nhau. · **Ý nghĩa:** index dư **có** được dùng, nên `idx_scan` của nó > 0 và câu "tìm index không dùng" ở [Index và EXPLAIN mục 9](./01-indexing-and-explain.md#9-chi-phí-của-index-và-cách-tìm-index-vô-dụng) sẽ không bắt được nó. Nó sống nhờ thắng **4 buffers**. `idx_scan > 0` không chứng minh index cần thiết, chỉ chứng minh nó tồn tại.

Cái giá của nó thì phải trả ở mỗi lần ghi. Đo bằng một bảng rỗng có cùng bộ index, mỗi transaction chèn 100 đơn:

```bash
pp -c "CREATE TABLE ord_ins (LIKE ord_perf INCLUDING ALL)" \
   -c "ALTER TABLE ord_ins ALTER id ADD GENERATED BY DEFAULT AS IDENTITY" \
   -c "\d ord_ins"

cat > ins.sql <<'EOF'
\set sid random(1, 200)
INSERT INTO ord_ins (order_number, customer_id, shop_id, status, total_amount, placed_at)
SELECT 'X-' || g, 1 + (g * 7919) % 50000, :sid, 'pending', 100000, now()
FROM generate_series(1, 100) g;
EOF

# Có index dư (ord_ins_shop_id_idx là bản sao của ord_perf_shop):
pp -c "TRUNCATE ord_ins";  pb -c 4 -j 4 -T 10 -f - lab < ins.sql
# Không có:
pp -c "DROP INDEX ord_ins_shop_id_idx" -c "TRUNCATE ord_ins";  pb -c 4 -j 4 -T 10 -f - lab < ins.sql
# lặp cặp đo 3 lần (CREATE INDEX ord_ins_shop_id_idx ON ord_ins (shop_id) để có lại)
```

→ **Phải thấy:** `\d ord_ins` liệt kê 5 index (bản sao mọi index của `ord_perf`). Bỏ index dư thì nhanh hơn khoảng **5–10%** tps (máy kiểm chứng: ~1.600 so với ~1.700 transaction/giây, mỗi transaction 100 hàng; một lượt lạc loài rơi xuống ~1.140 — lý do phải đo 3 lần). · **Ý nghĩa:** một index dư không làm sập ai, nhưng nó là thuế **vĩnh viễn** trên mọi `INSERT`, mọi `UPDATE` không-HOT, mọi `VACUUM`, cộng thêm RAM cache. Mười index dư thì là chuyện khác hẳn (bài 3d của module trước: 6 index làm `INSERT` chậm ~9 lần).

**Quy tắc dọn:** nếu có `(a, b, ...)` thì `(a)` gần như luôn dư — trừ khi `(a)` là `UNIQUE`, hoặc bạn đã **đo** được lợi ích đáng kể trên workload thật. Dọn xong thí nghiệm:

```sql
DROP INDEX ord_perf_shop;
DROP TABLE ord_ins;
```

---

## 5. Benchmark đúng cách với pgbench

`pgbench` đi kèm PostgreSQL. Nó mở `-c` connection, mỗi connection chạy script của bạn lặp đi lặp lại trong `-T` giây, rồi in ra tps và latency. Dễ chạy — và cũng dễ chạy **sai**, cho ra những con số đẹp mà vô nghĩa.

### Giải phẫu một script

```bash
cat > lookup.sql <<'EOF'
\set cid random(1, 50000)
SELECT id, placed_at, total_amount
FROM ord_perf
WHERE customer_id = :cid
ORDER BY placed_at DESC, id DESC
LIMIT 20;
EOF
```

- `\set cid random(1, 50000)`: mỗi lượt một khách ngẫu nhiên — **tham số hóa**. Benchmark lặp lại đúng một `customer_id = 42` chỉ đo được... cache của khách 42.
- Phân phối đều (`random`) là giả định lạc quan. Đời thật có "khách nóng"; `random_zipfian` hoặc `random_exponential` mô phỏng điều đó.
- Một file = một "transaction" trong báo cáo của pgbench. File có nhiều câu thì latency là của **cả file**.

Cờ hay dùng:

| Cờ | Nghĩa |
| --- | --- |
| `-n` | Không `VACUUM` các bảng mẫu của pgbench (ta dùng script riêng nên luôn cần) |
| `-c 16 -j 4` | 16 client, chia cho 4 thread của pgbench |
| `-T 30` | Chạy 30 giây (ưu tiên hơn `-t` số lượt) |
| `-P 5` | In tiến độ mỗi 5 giây — thấy được dao động |
| `-M prepared` | Dùng prepared statement (giống driver thật hơn khi app dùng named query) |
| `-r` | Latency theo **từng câu** trong script |
| `-l --log-prefix=...` | Ghi log **từng transaction** để tính percentile |
| `-C` | Mở connection mới cho **mỗi** transaction (mô phỏng app không có pool) |

### Phép đo đầy đủ: trước và sau, 1/4/16 client

**⏸️ THỰC HÀNH 5.1** — baseline **không có** index của khách (index ở mục 3 phải bỏ trước):

```bash
pp -c "DROP INDEX IF EXISTS ord_perf_cust_recent"
pb -c 1  -j 1 -T 10 -f - lab < lookup.sql     # mỗi dòng lặp 3 lần
pb -c 4  -j 4 -T 10 -f - lab < lookup.sql
pb -c 16 -j 4 -T 10 -f - lab < lookup.sql
```

Rồi `pp -c "CREATE INDEX ord_perf_cust_recent ON ord_perf (customer_id, placed_at DESC, id DESC)"` và chạy lại đúng 9 lượt đó. Ghi vào bảng:

| | c=1 | c=4 | c=16 |
| --- | ---: | ---: | ---: |
| Không index: tps / latency | | | |
| Có index: tps / latency | | | |

→ **Phải thấy** (máy kiểm chứng, 16 core; máy bạn ra số khác nhưng **hình dạng** phải giống):

| | c=1 | c=4 | c=16 |
| --- | ---: | ---: | ---: |
| Không index | ~90 tps · ~10,5 ms | ~250–290 tps · ~14–16 ms | ~500 tps · **~31 ms** |
| Có index | 13.000–18.000 tps · ~0,06 ms | ~47.000–51.000 tps · ~0,08 ms | ~90.000 tps · ~0,17 ms |

· **Ý nghĩa:** ba bài học cùng lúc.
1. **Index nhân throughput ~200 lần** ở cùng số client. Đó là con số để đưa vào postmortem, không phải "nhanh hơn nhiều".
2. **Không index, thêm client thì latency tăng.** Từ 4 lên 16 client, tps chỉ gấp ~2 nhưng latency gấp ~2: mỗi query là một `Parallel Seq Scan` dùng 3 process, 16 client là ~48 process giành 16 core. Hàng đợi CPU — chữ **S** (saturation) trong USE — hiện ra dưới dạng latency.
3. **Lượt đầu ở c=1 thấp hơn hẳn** (máy kiểm chứng: 12.800 tps lượt 1, 17.000–18.400 các lượt sau). Đó là cache và plan đang ấm lên. Bỏ lượt đầu, hoặc chạy một lượt khởi động riêng.

### Trung bình nói dối: đọc percentile từ log

**⏸️ THỰC HÀNH 5.2** — ghi log từng transaction (log nằm **trong container**, vì pgbench chạy ở đó):

```bash
docker exec pg_perf sh -c 'rm -f /tmp/lk*'
pb -c 4 -j 4 -T 10 -P 5 -l --log-prefix=/tmp/lk -f - lab < lookup.sql
docker exec pg_perf sh -c 'head -3 /tmp/lk.*'
docker exec pg_perf sh -c 'cat /tmp/lk.*' | awk '{print $3}' | sort -n \
  | awk '{a[NR]=$1} END {print "n="NR, "p50="a[int(NR*0.50)], "p95="a[int(NR*0.95)],
                               "p99="a[int(NR*0.99)], "max="a[NR]}'
```

Mỗi thread ghi một file. Mỗi dòng: `client_id  số_thứ_tự  latency_µs  script  epoch_giây  µs`. Cột 3 là latency tính bằng **micro giây**.

→ **Phải thấy** (máy kiểm chứng): `latency average = 0.072 ms`, nhưng log cho **p50 ≈ 54 µs, p95 ≈ 118 µs, p99 ≈ 137 µs, max ≈ 75.000 µs** (75 ms). Mấy dòng đầu mỗi file có latency 3.000–5.000 µs. · **Ý nghĩa:** trung bình (72 µs) nằm **giữa** p50 và p95, không đại diện cho ai cả. Max gấp 1.000 lần p50: một lần dừng hình (lập plan lần đầu, hệ điều hành lên lịch lại...). Nếu SLO của bạn là "p99 < 1 ms" thì phải đo p99, và phải chạy đủ lâu để p99 có ý nghĩa (với 100 transaction, p99 chỉ là... 1 transaction).

Thêm một lượt so sánh giao thức:

```bash
pb -c 4 -j 4 -T 10 -M simple   -f - lab < lookup.sql
pb -c 4 -j 4 -T 10 -M prepared -f - lab < lookup.sql
```

→ **Phải thấy:** `prepared` cao hơn `simple` khoảng **1,4–1,8 lần** (máy kiểm chứng: ~47.000 so với ~68.000–85.000). · **Ý nghĩa:** với query chạy 50 µs, **lập plan** chiếm phần đáng kể; prepared statement lập plan một lần dùng nhiều lần. Đây là lý do benchmark phải dùng **đúng chế độ** app của bạn dùng — và là lý do PgBouncer hỗ trợ prepared statement là chuyện lớn (mục 6).

### Bảy cạm bẫy benchmark

| Cạm bẫy | Hậu quả | Cách tránh |
| --- | --- | --- |
| Chạy một lần, lấy số đẹp nhất | Báo cáo con số may mắn | ≥ 3 lần, báo khoảng hoặc trung vị |
| Không bỏ lượt khởi động | So cache lạnh với cache nóng | Một lượt warm-up, không ghi |
| Dữ liệu bé hơn RAM rất nhiều | Mọi thứ đều ở cache; production thì không | Dữ liệu ≈ production, hoặc ghi rõ "đo trên dữ liệu nằm hết trong RAM" |
| Tham số cố định (`customer_id = 42`) | Đo cache của một hàng | `\set ... random(...)`, phân phối gần thật |
| pgbench chạy cùng máy với DB | pgbench giành CPU với server | Ghi rõ; với số liệu quan trọng, chạy client ở máy khác |
| Đổi hai thứ giữa hai lượt đo | Không biết cái nào có tác dụng | Một biến mỗi lượt (luật số 2) |
| Benchmark TPC-B mặc định (`pgbench -i`) để quyết định cho app | Đo một workload không phải của bạn | Viết script từ query thật (lấy từ `pg_stat_statements`) |

> **Câu chốt:** một con số benchmark không kèm **số client, thời gian chạy, số lần lặp, kích thước dữ liệu và chế độ query** là một tin đồn, không phải một phép đo.

---

## 6. Connection pooling: pool ở app và PgBouncer

### Mental model: nhà hàng và số bàn

Postgres là một **nhà hàng** với số bàn cố định (`max_connections`, mặc định 100). Mỗi connection là một bàn có **một bồi bàn riêng** (một process, vài MB RAM). Mỗi transaction là một **bữa ăn**.

- **Pool ở app** = mỗi công ty (mỗi pod) **thuê sẵn** 10 bàn cho nhân viên mình. Nhân viên ăn xong trả bàn cho đồng nghiệp, khỏi phải xếp hàng xin bàn mới ở cửa. Nhưng 12 công ty × 10 bàn = 120 bàn: nhà hàng hết chỗ dù nửa số bàn đang trống.
- **PgBouncer** = một **lễ tân** đứng ở cửa. 600 khách đứng trong sảnh, lễ tân chỉ dẫn vào khi có bàn trống, và **dọn bàn ngay khi khách ăn xong** để người tiếp theo ngồi.

Chi tiết về vì sao connection Postgres đắt và công thức pool size có ở [Vận hành và tuning mục 1](../6-operations/02-ops-and-tuning.md#1-connection-pool--nguyên-nhân-sập-số-một). Ở đây ta **đo** những điều đó.

### 6.1 Pool ở app: thời gian chờ là một dòng riêng trên hóa đơn

Thí nghiệm này cần Node và driver `pg` (cài vào thư mục tạm, không đụng repo):

```bash
mkdir -p /tmp/pool-lab && cd /tmp/pool-lab && npm init -y >/dev/null && npm i pg
```

Tạo `pool-wait.mjs`:

```js
import pg from 'pg'

const HOLD_SECONDS = Number(process.argv[2] ?? 1)
const pool = new pg.Pool({
  connectionString: 'postgresql://lab:lab@127.0.0.1:5434/lab',
  max: 2,                          // cố tình nhỏ
  connectionTimeoutMillis: 10_000,
})

async function request(n) {
  const t0 = performance.now()
  const client = await pool.connect()          // chờ ở đây nếu pool hết chỗ
  const t1 = performance.now()
  try {
    await client.query('BEGIN')
    await client.query('SELECT pg_sleep($1)', [HOLD_SECONDS])  // "giữ transaction"
    await client.query('COMMIT')
  } finally {
    client.release()
  }
  const t2 = performance.now()
  console.log(`req ${n}: chờ pool ${(t1 - t0).toFixed(0).padStart(5)} ms | chạy SQL ${(t2 - t1).toFixed(0).padStart(5)} ms | tổng ${(t2 - t0).toFixed(0).padStart(5)} ms`)
}

const timer = setInterval(() =>
  console.log(`   [pool] total=${pool.totalCount} idle=${pool.idleCount} waiting=${pool.waitingCount}`), 500)
await Promise.all([1, 2, 3, 4, 5].map(request))
clearInterval(timer)
await pool.end()
```

**⏸️ THỰC HÀNH 6.1** — 5 request cùng lúc, pool 2, mỗi request giữ transaction 1 giây. **Đoán trước** request chậm nhất mất bao lâu, rồi chạy `node pool-wait.mjs 1`, sau đó `node pool-wait.mjs 0.2`.

→ **Phải thấy:**

```
   [pool] total=2 idle=0 waiting=3
req 1: chờ pool    19 ms | chạy SQL  1010 ms | tổng  1028 ms
req 2: chờ pool    16 ms | chạy SQL  1009 ms | tổng  1025 ms
   [pool] total=2 idle=0 waiting=1
req 4: chờ pool  1025 ms | chạy SQL  1004 ms | tổng  2029 ms
req 3: chờ pool  1025 ms | chạy SQL  1004 ms | tổng  2029 ms
req 5: chờ pool  2029 ms | chạy SQL  1003 ms | tổng  3032 ms
```

Với `0.2`: tổng của request 5 còn ~640 ms, trong đó chờ pool ~430 ms. · **Ý nghĩa:** "chạy SQL" luôn ~1 giây — **DB không hề chậm đi**. Nhưng request 5 mất 3 giây, 2/3 là xếp hàng. Nếu chỉ nhìn `pg_stat_statements` hay log query chậm, bạn sẽ không bao giờ thấy 2 giây đó. Và cách sửa hiệu quả nhất **không phải** tăng `max`, mà là **giữ connection ngắn lại** (lần chạy `0.2`): đừng gọi HTTP, đừng gửi email, đừng chờ người dùng khi đang giữ transaction.

> **Câu chốt:** đo thời gian **lấy connection** tách riêng thời gian **chạy query**. Một hệ thống không đo dòng này sẽ đổ lỗi cho database mãi mãi.

Ba chỉ số pool nên lên dashboard (dòng "Pool" trong bảng USE): `totalCount` (utilization), `waitingCount` (saturation), và số lần `connect()` timeout (errors).

### 6.2 PgBouncer: lễ tân và ba cách xếp bàn

Dựng PgBouncer (image cộng đồng `edoburu/pgbouncer`, cấu hình bằng biến môi trường) cùng network với `pg_perf`:

```bash
docker run -d --name pgbouncer_perf --network pgperf -p 127.0.0.1:6432:5432 \
  -e DB_HOST=pg_perf -e DB_USER=lab -e DB_PASSWORD=lab -e AUTH_TYPE=scram-sha-256 \
  -e POOL_MODE=transaction -e DEFAULT_POOL_SIZE=2 -e MAX_CLIENT_CONN=500 \
  -e ADMIN_USERS=lab \
  edoburu/pgbouncer:v1.26.1-p0
```

Kết nối **qua PgBouncer** là cổng 6432; vào **console quản trị** là database ảo `pgbouncer`:

```bash
docker exec -it pg_perf psql -X -h pgbouncer_perf -p 5432 -U lab -d lab        # qua bouncer (mật khẩu: lab)
docker exec -it pg_perf psql -X -h pgbouncer_perf -p 5432 -U lab -d pgbouncer  # console: SHOW POOLS; SHOW CONFIG;
```

(Có `psql` trên máy thì dùng `psql -h 127.0.0.1 -p 6432 -U lab -d lab` cho gọn.)

Ba chế độ khác nhau ở **thời điểm lễ tân thu hồi bàn**:

| Chế độ | Server connection thuộc về client trong | Tái dùng tốt? | Cái giá |
| --- | --- | --- | --- |
| `session` | Cả phiên, tới khi client ngắt | ❌ như không có pooler | Mọi tính năng của Postgres dùng được |
| `transaction` ⭐ | Từ `BEGIN` tới `COMMIT`/`ROLLBACK` (hoặc một câu lẻ) | ✅ | Mọi trạng thái **gắn với phiên** đều thành nguy hiểm (mục 6.3) |
| `statement` | Một câu | ✅✅ | Cấm transaction nhiều câu |

**⏸️ THỰC HÀNH 6.2** — đổi chế độ **ngay trên console** (không cần restart PgBouncer), thử từng cái. Trong console:

```sql
SET pool_mode = 'statement';
```

Rồi ở một terminal khác:

```bash
docker exec -i -e PGPASSWORD=lab pg_perf psql -X -h pgbouncer_perf -p 5432 -U lab -d lab \
  -c "BEGIN" -c "SELECT 1" -c "COMMIT"
```

→ **Phải thấy:** `FATAL: transaction blocks not allowed in statement pooling mode`, rồi connection bị đóng. · **Ý nghĩa:** statement mode chỉ hợp với workload thuần câu lẻ, autocommit. Checkout của bạn (trừ kho + tạo đơn trong một transaction) không chạy được ở đây.

Tiếp, trong console: `SET pool_mode = 'session';` và `SET default_pool_size = 5;`. Chạy 20 client trong 8 giây, và **trong lúc đó** gõ `SHOW POOLS;` ở console:

```bash
printf '\\set sid random(1, 200)\nSELECT id, placed_at, total_amount FROM ord_perf\nWHERE shop_id = :sid\nORDER BY placed_at DESC, id DESC\nLIMIT 20;\n' > shop.sql
docker exec -i -e PGPASSWORD=lab pg_perf pgbench -h pgbouncer_perf -p 5432 -U lab -n -c 20 -j 4 -T 8 -f - lab < shop.sql
```

→ **Phải thấy:** dòng `lab` trong `SHOW POOLS` có `cl_active = 5`, **`cl_waiting = 15`**. · **Ý nghĩa:** session mode giao bàn cho cả phiên; 15 client còn lại đứng ở sảnh **suốt cả bài đo**, dù 5 người đang ngồi phần lớn thời gian chỉ... nghĩ (thời gian giữa hai query). Với app có pool riêng (giữ connection lâu), session mode gần như không gộp được gì.

Cuối cùng trả về `SET pool_mode = 'transaction';` cho các thí nghiệm sau.

### 6.3 Ba cạm bẫy của transaction mode — tự tay gây ra

Transaction mode trả bàn sau mỗi transaction. Câu lẻ không có `BEGIN` cũng là một transaction. Vậy nên **hai câu liên tiếp của cùng một client có thể chạy trên hai server connection khác nhau**, và một server connection có thể mang "rác" của client trước sang client sau. PgBouncer mặc định tái dùng server connection **vừa rảnh gần nhất** (`server_round_robin = 0`), nên các thí nghiệm dưới đây lặp lại khá ổn định.

Mở **hai** terminal, cả hai kết nối **qua PgBouncer** (lệnh ở mục 6.2), gọi là A và B. Pool size đang là 5; muốn thí nghiệm ổn định nhất, đặt lại trong console `SET default_pool_size = 2;`.

**⏸️ THỰC HÀNH 6.3** — `SET` rò rỉ sang người khác:

```sql
-- A
SET statement_timeout = '50ms';
-- B
SHOW statement_timeout;
SELECT pg_sleep(0.1);
-- A (dọn)
RESET statement_timeout;
```

→ **Phải thấy:** B — người **không hề** đặt timeout — thấy `statement_timeout = 50ms` và câu `pg_sleep(0.1)` của B chết với `canceling statement due to statement timeout`. · **Ý nghĩa:** `SET` gắn với **server connection**, không với client. A đặt, A trả bàn, B ngồi vào bàn có sẵn "luật" của A. Ở production, đây là loại bug "thỉnh thoảng một request bị timeout vô cớ" mà không ai tái hiện được. **Sửa:** `SET LOCAL` bên trong `BEGIN ... COMMIT` (tự hết hiệu lực khi transaction kết thúc), hoặc đặt timeout ở mức role/database (`ALTER ROLE ... SET statement_timeout`).

**⏸️ THỰC HÀNH 6.4** — hai người cùng cầm một chìa khóa:

```sql
-- A: "tôi đang chạy job đồng bộ tồn kho, cấm người khác chạy"
SELECT pg_advisory_lock(42);
-- B: "để xem có ai đang chạy không"
SELECT pg_try_advisory_lock(42);
-- A (dọn)
SELECT pg_advisory_unlock_all();
```

→ **Phải thấy:** B nhận **`t`** — tức "khóa được, không ai giữ" — dù A vừa khóa xong. · **Ý nghĩa:** advisory lock **bản session** thuộc về server connection. A khóa rồi trả bàn; B ngồi vào đúng bàn đó, và vì cùng một process, Postgres coi B là chủ khóa (session lock cho phép khóa lặp). Hai job đồng bộ tồn kho chạy song song, đúng thứ khóa sinh ra để ngăn. Chiều ngược lại cũng hỏng: nếu A gọi `pg_advisory_unlock(42)` và câu đó rơi vào server connection **khác**, A nhận `false` kèm `WARNING: you don't own a lock of type ExclusiveLock`, còn khóa thật nằm lại trên connection cũ, chặn người khác vô thời hạn. **Sửa:** `pg_advisory_xact_lock` bên trong transaction ([Transaction và concurrency mục 8](../4-transactions/01-transactions-and-concurrency.md#8-advisory-lock)), hoặc cho job đó connection thẳng tới Postgres.

**⏸️ THỰC HÀNH 6.5** — `PREPARE` bằng SQL đi lạc:

```sql
-- A
PREPARE q AS SELECT 1 AS x;
-- B (giữ một bàn)
BEGIN;
SELECT pg_backend_pid();
-- A
EXECUTE q;
-- B
COMMIT;
-- A (thử lại)
EXECUTE q;
DEALLOCATE q;
```

→ **Phải thấy:** lần `EXECUTE q` đầu: `ERROR: prepared statement "q" does not exist`. Sau khi B `COMMIT`, lần thứ hai lại chạy được (`x = 1`). · **Ý nghĩa:** `PREPARE` bằng SQL nằm trên server connection nơi nó được tạo. Khi B đang chiếm bàn đó, A bị xếp sang bàn khác. Kết quả phụ thuộc **ai đang ngồi đâu** — tức là xổ số. (Bonus khó chịu: nếu A quên `DEALLOCATE`, client sau ngồi vào bàn đó và chạy `PREPARE q` sẽ nhận `prepared statement "q" already exists` — rác của người trước, vì transaction mode không chạy `DISCARD ALL` khi đổi client.)

**Prepared statement ở mức giao thức** (thứ driver `pg` dùng khi bạn đặt `name` cho query, hay `pgbench -M prepared`) thì khác: từ PgBouncer 1.21, tham số `max_prepared_statements` cho phép PgBouncer tự theo dõi và chuẩn bị lại trên server connection mới. Image đang dùng (1.26) để mặc định 200 — kiểm bằng `SHOW CONFIG;` trong console. Kiểm phiên bản trước khi tin bất kỳ lời khuyên nào trên mạng, vì tài liệu cũ vẫn ghi "PgBouncer không hỗ trợ prepared statement".

Tổng kết thành một bảng để dán cạnh màn hình:

| Thứ gắn với phiên | Qua transaction mode | Thay bằng |
| --- | --- | --- |
| `SET x = ...` | ❌ rò sang client khác | `SET LOCAL` trong transaction; `ALTER ROLE ... SET` |
| `pg_advisory_lock` | ❌ hai chủ, hoặc khóa mồ côi | `pg_advisory_xact_lock` trong transaction |
| `PREPARE` / `EXECUTE` bằng SQL | ❌ xổ số | Prepared statement mức giao thức + `max_prepared_statements` |
| Temp table, `LISTEN`, cursor `WITH HOLD` | ❌ | Connection thẳng tới Postgres |
| `SET LOCAL`, `pg_advisory_xact_lock`, mọi thứ trong `BEGIN...COMMIT` | ✅ | — |

> **Câu chốt:** ở transaction mode, **phiên là của PgBouncer, chỉ transaction là của bạn.** Cái gì sống lâu hơn một transaction thì đừng gửi qua đó. Migration runner (cần lock cả phiên, `CREATE INDEX CONCURRENTLY`) luôn đi đường thẳng tới Postgres — xem [DDL và Migration](../6-operations/01-ddl-and-migrations.md).

### 6.4 PgBouncer có làm nhanh hơn không? Đo đi rồi biết

Trong console: `SET default_pool_size = 5;`. Rồi so 50 client đi thẳng với 50 client qua PgBouncer (5 server connection):

**⏸️ THỰC HÀNH 6.6**

```bash
pb -c 50 -j 4 -T 10 -f - lab < shop.sql                                          # thẳng, lặp 3 lần
docker exec -i -e PGPASSWORD=lab pg_perf pgbench -h pgbouncer_perf -p 5432 -U lab -n \
  -c 50 -j 4 -T 10 -f - lab < shop.sql                                           # qua bouncer, lặp 3 lần
```

Trong lúc bản "qua bouncer" đang chạy, đếm backend ở phía Postgres:

```sql
SELECT application_name, count(*) FROM pg_stat_activity
WHERE datname = 'lab' AND backend_type = 'client backend' GROUP BY 1;
```

Rồi thử thứ mà nhà hàng không chịu nổi — 150 khách cùng lúc, trong khi `max_connections = 100`:

```bash
pb -c 150 -j 4 -T 5 -f - lab < shop.sql
docker exec -i -e PGPASSWORD=lab pg_perf pgbench -h pgbouncer_perf -p 5432 -U lab -n \
  -c 150 -j 4 -T 5 -f - lab < shop.sql
```

→ **Phải thấy:**
- 50 client: đi thẳng **nhanh hơn** (máy kiểm chứng: ~73.000–90.000 tps, latency ~0,6 ms) so với qua PgBouncer (~27.000–32.000 tps, ~1,6–1,8 ms). Phía Postgres chỉ có **5** backend `pgbench` khi đi qua bouncer, thay vì 50.
- 150 client: đi thẳng **chết ngay** với `FATAL: sorry, too many clients already`. Qua PgBouncer: chạy bình thường (~30.000 tps).

· **Ý nghĩa:** thật thà mà nói, PgBouncer **không làm query nhanh hơn**. Nó thêm một chặng mạng, là một process đơn luồng, và ở đây bị giới hạn 5 server connection — trên máy 16 core với query 50 µs, chừng đó là thiệt. Thứ nó mua được là **bảo vệ**: số backend Postgres cố định bất kể app có bao nhiêu client, và 150 (hay 5.000) client không thể đánh sập DB. Bạn trả latency để mua sự sống sót. PgBouncer đáng tiền khi số client **lớn hơn nhiều** số connection Postgres chịu được: nhiều pod, serverless, worker, cron.

### 6.5 Budget kết nối: làm phép tính trước khi scale

Connection là ngân sách chung của cả hệ thống. Viết nó ra như một bảng chi tiêu:

```
max_connections = 100
  − superuser_reserved_connections ............   3   (để bạn còn vào được lúc sự cố)
  − admin / psql / monitoring .................   5
  − migration runner (đi thẳng) ...............   2
  − replication / backup ......................   2
  ────────────────────────────────────────────────
  = còn cho ứng dụng ..........................  88
```

**Không có PgBouncer:** `số pod × pool max + số worker × pool max ≤ 88`. 6 pod API × 10 + 4 worker × 5 = 80: vừa. Autoscaler đẩy lên 12 pod là thành 140: sập đúng lúc traffic đông nhất — kịch bản mở đầu module.

**Có PgBouncer (transaction mode):** app nhìn thấy `max_client_conn` (hàng nghìn, rẻ), Postgres chỉ thấy `default_pool_size` × (số cặp database/user) ≤ 88. Lúc này pool size thật sự chỉ cần cỡ "vài lần số core" — vượt quá chỉ làm các query tranh nhau CPU (bài tập 1 của [Vận hành và tuning](../6-operations/02-ops-and-tuning.md#1-connection-pool--nguyên-nhân-sập-số-một) cho bạn thấy đường cong đó).

Ba luật khi viết budget:

1. **Tính ở mức tối đa autoscale**, không phải số pod hôm nay.
2. **Pool ở app vẫn cần** kể cả khi có PgBouncer: nó tiết kiệm bắt tay TCP/TLS và cho bạn chỉ số `waiting`. Nhưng đặt `max` nhỏ, và đặt `connectionTimeoutMillis` để fail nhanh.
3. **Có một đường thẳng** cho thứ cần phiên: migration, job dùng session lock, `LISTEN/NOTIFY`.

---

## 7. Trade-offs

| Lựa chọn | Bạn nhận được | Bạn phải trả |
| --- | --- | --- |
| Bật `pg_stat_statements` | Sổ cái thời gian DB theo từng dạng query | Một lần restart; overhead nhỏ (thường vài %) mỗi câu |
| JOIN / `= ANY` thay N+1 | Số lượt khứ hồi cố định | Code repository phức tạp hơn; JOIN có thể nhân bản dòng cha |
| Chọn cột thay `SELECT *` | Ít byte, mở ra Index Only Scan | Phải sửa query khi màn hình cần thêm cột |
| Keyset thay `OFFSET` | Trang sâu nhanh như trang đầu, không trùng/sót | Mất "nhảy tới trang N"; khóa sắp phải duy nhất |
| Benchmark kỹ (3 lần, warm-up, percentile) | Con số người khác tin được | Thời gian: một ma trận 3×3 × 3 lần × 30 s là ~15 phút |
| Pool ở app | Không bắt tay lại mỗi request; đo được hàng đợi | Tổng connection = pod × max, dễ vượt ngân sách |
| PgBouncer transaction mode | Hàng nghìn client trên vài chục connection; DB không bị đánh sập | Thêm một chặng; cấm `SET`, session lock, `PREPARE` SQL; thêm một thứ phải vận hành |
| PgBouncer session mode | Mọi tính năng Postgres | Gần như không gộp được gì |

**Trade-off cốt lõi của cả module:** đo tốn thời gian **trước** sự cố; không đo thì tốn thời gian **trong** sự cố, lúc 20:05 tối thứ Sáu, với ba index thừa và một database không nhận thêm connection.

---

## Bài tập

### Bài 1 — Khách sỉ làm đổi plan (⭐)

Ở mục 3, khách 42 có 6 đơn nên planner sort. Tạo một "khách sỉ": chuyển 6.000 đơn sang khách 7 (trên bản sao, không phải `orders`), rồi chạy lại query lịch sử đơn của khách 7 với `LIMIT 20` và không `LIMIT`.

```sql
UPDATE ord_perf SET customer_id = 7 WHERE id % 50 = 0;
VACUUM ANALYZE ord_perf;
-- EXPLAIN (ANALYZE, BUFFERS) query lịch sử đơn của khách 7, LIMIT 20 và không LIMIT
-- rồi chạy lại cho khách 42
```

Dự đoán trước: mỗi câu có node `Sort` không? Khách 7 có bao nhiêu đơn?

<details><summary>Đáp số</summary>

- `UPDATE 6000`; khách 7 có **6.006** đơn (6.000 đơn bị chuyển + 6 đơn vốn có). Khách 42 vẫn **6** đơn (không đơn nào của khách 42 có `id` chia hết cho 50).
- **`LIMIT 20`:** `Limit` → `Index Scan using ord_perf_cust_recent`, **không Sort**, `rows=20`, khoảng **22** buffers, < 0,1 ms. Giống trường hợp shop ở thực hành 3.3: nhiều dòng khớp × LIMIT nhỏ.
- **Không LIMIT:** `Bitmap Heap Scan` + `Sort` (`quicksort`, ~430 kB) trên 6.006 dòng, ~2–3 ms. Buffers chỉ khoảng **150**, ít hơn nhiều so với 6.000: `UPDATE` ghi 6.000 phiên bản mới **dồn vào cuối bảng** ([MVCC](../3-engine-internals/01-mvcc.md)), nên chúng nằm chung khoảng 150 page. Bitmap scan đọc chúng theo thứ tự vật lý rồi sort rẻ hơn nhảy 6.000 lần theo index.
- Khách 42 vẫn là `Bitmap Heap Scan` + `Sort` 6 dòng như cũ.

Cùng một câu SQL, cùng một index, ba plan khác nhau tùy **phân phối dữ liệu của tham số**. Đó là lý do benchmark phải dùng tham số ngẫu nhiên có phân phối gần thật.

</details>

### Bài 2 — Đọc sổ cái của một workload hỗn hợp

Reset `pg_stat_statements`, rồi chạy cùng lúc ba script với trọng số (pgbench chọn ngẫu nhiên theo trọng số mỗi lượt):

```bash
pp -c "SELECT pg_stat_statements_reset()"
pb -c 8 -j 4 -T 20 -f - lab < n1.sql        # chạy song song ở terminal 1
pb -c 4 -j 2 -T 20 -f - lab < star.sql      # terminal 2
pb -c 2 -j 1 -T 20 -f - lab < lookup.sql    # terminal 3
```

Chạy câu đọc sổ cái. Trả lời: (a) câu nào đứng đầu `total_exec_time`? (b) câu nào có `calls` lớn nhất, và nó có phải câu đứng đầu (a) không? (c) Nhìn `rows / calls`, câu nào trả nhiều dữ liệu nhất mỗi lần gọi? (d) Nếu chỉ được sửa **một** thứ, bạn sửa gì, và bằng chứng là cột nào?

<details><summary>Đáp số</summary>

Số tuyệt đối phụ thuộc máy. Máy kiểm chứng (20 giây):

| calls | total_ms | mean_ms | rows/calls | query |
| ---: | ---: | ---: | ---: | --- |
| 154.739 | 42.785 | 0,276 | 100 | `SELECT * FROM prod_perf ...` |
| 1.300.440 | 17.315 | 0,013 | 2,5 | `SELECT ... FROM oi_perf WHERE order_id = $1` |
| 240.223 | 7.296 | 0,030 | ~6 | `SELECT ... FROM ord_perf WHERE customer_id = $1 ...` |
| 65.022 | 1.239 | 0,019 | 20 | `SELECT id FROM ord_perf WHERE shop_id = $1 ...` |

- (a) `SELECT * FROM prod_perf` đứng đầu, ~60% tổng thời gian DB — dù nó chỉ chạy ở 4 client.
- (b) Câu tra `oi_perf` có `calls` lớn nhất, đúng **20 lần** `calls` của câu danh sách đơn (1.300.440 = 20 × 65.022): dấu vân tay N+1. Nó **không** đứng đầu (a).
- (c) `SELECT * FROM prod_perf`: 100 hàng mỗi lần, mỗi hàng ~1,3 KB.
- (d) Câu trả lời tốt nhất gắn với **bằng chứng**: "câu `oi_perf` chiếm X% total_exec_time và có calls = 20 × câu danh sách → N+1 → gộp thành một câu"; hoặc "SELECT * chiếm Y% total → chọn cột để có Index Only Scan". Nhớ: `pg_stat_statements` không đo thời gian mạng, nên **N+1 luôn bị đánh giá thấp** trong sổ cái — điểm cộng nếu bạn chỉ ra điều này.

</details>

### Bài 3 — Ma trận benchmark của chính bạn

Lấy query `searchProducts` hoặc "đơn của shop cần xử lý" từ [Index và EXPLAIN mục 8](./01-indexing-and-explain.md#8-index-cho-các-query-thật-của-dự-án), viết lại cho bảng lab (bản sao), viết script pgbench có tham số ngẫu nhiên. Chạy ma trận: {không index, index đề xuất} × {c=1, 4, 16} × 3 lần, cộng một lượt `-l` ở c=4 cho mỗi trạng thái để tính p50/p95/p99.

Nộp: bảng tps/latency, bảng percentile, và **một câu kết luận** dạng "Index X tăng throughput ở c=4 từ A lên B tps, p99 từ C xuống D µs; đổi lại `INSERT` chậm E%" (đo E bằng cách ở thực hành 4.6).

<details><summary>Tiêu chí tự chấm</summary>

- Có warm-up và ≥ 3 lần đo cho mỗi ô; báo khoảng chứ không phải một số.
- Tham số trong script là ngẫu nhiên, và bạn nói được phân phối đó có giống production không.
- Percentile lấy từ log, không suy ra từ `latency average`.
- Câu kết luận có **cả** lợi ích đọc **và** cái giá ghi. Thiếu vế sau là chưa đạt.
- Ghi rõ điều kiện đo: số core, dữ liệu có vừa RAM không, pgbench chạy cùng máy với DB.

</details>

### Bài 4 — Sửa code đang dùng PgBouncer (⭐)

Một đồng nghiệp viết job đồng bộ tồn kho, chạy qua PgBouncer transaction mode:

```ts
await pool.query("SET statement_timeout = '5s'")
const { rows } = await pool.query('SELECT pg_try_advisory_lock(9001) AS ok')
if (!rows[0].ok) return                       // đã có job khác chạy
try {
  await syncInventory(pool)                   // nhiều câu UPDATE, mỗi câu một transaction
} finally {
  await pool.query('SELECT pg_advisory_unlock(9001)')
}
```

Chỉ ra **ba** lỗi (gợi ý: đếm số lần `pool.query` có thể rơi vào server connection khác nhau), và viết lại.

<details><summary>Đáp số</summary>

1. `SET statement_timeout` (không `LOCAL`) áp lên **một** server connection ngẫu nhiên, rồi rò sang client khác (thực hành 6.3). Các câu sau của job có thể không có timeout, còn một request API vô tội thì có.
2. `pg_try_advisory_lock` bản session: khóa nằm trên server connection, không trên job. Job khác ngồi vào đúng connection đó sẽ "khóa được" (thực hành 6.4) → hai job chạy song song.
3. `pg_advisory_unlock` có thể chạy trên connection khác → trả `false` kèm `WARNING`, khóa thật **mồ côi** trên connection cũ, chặn mọi lần chạy sau cho tới khi connection đó bị đóng.

Ngoài ra, `pool.query` từng câu nghĩa là mỗi câu một client khác nhau từ pool app — kể cả không có PgBouncer, session lock cũng đã sai ([Tích hợp Node.js mục 4](../7-application/01-nodejs-integration.md#4-truyền-transaction-qua-các-tầng)).

Hai cách viết lại đúng:
- **Toàn bộ job trong một transaction**: `BEGIN; SET LOCAL statement_timeout = '5s'; SELECT pg_try_advisory_xact_lock(9001); ...các UPDATE...; COMMIT;` — khóa tự nhả khi transaction kết thúc. Hợp khi job ngắn.
- **Job dài**: dùng một connection string riêng **đi thẳng** tới Postgres (như migration runner), lấy **một** client (`pool.connect()`), giữ nó suốt job, `unlock` trong `finally`, `release()` sau cùng. `statement_timeout` đặt bằng `SET` trên chính client đó, hoặc `ALTER ROLE inventory_job SET statement_timeout = '5s'`.

</details>

### Bài 5 — Budget kết nối cho Black Friday

Hệ thống: Postgres `max_connections = 200`, 16 core. API: 8 pod bình thường, autoscale tối đa 30 pod, pool `max: 10`. Worker hàng đợi: 6 pod, pool `max: 5`. Có migration runner, Grafana (2 connection), và một replica dùng 1 connection replication.

(a) Không có PgBouncer: lúc đỉnh có vượt không? Vượt bao nhiêu? (b) Đề xuất cấu hình PgBouncer (`pool_mode`, `default_pool_size`, `max_client_conn`) và pool `max` ở app. (c) Thứ gì **không** được đi qua PgBouncer?

<details><summary>Đáp số</summary>

(a) Đỉnh: 30 × 10 + 6 × 5 = **330** connection ứng dụng, cộng ~3 (superuser dự phòng) + 2 (Grafana) + 2 (migration) + 1 (replication) ≈ **338** > 200 → thiếu ~140. Ngay cả lúc bình thường (8 × 10 + 30 = 110 + 8 ≈ 118) đã dùng hơn nửa ngân sách.

(b) Một lời giải hợp lý: PgBouncer `pool_mode = transaction`; `default_pool_size` ≈ 30–50 (vài lần số core: 16 core thì quá ~50 query đồng thời chỉ là tranh CPU — đo bằng đường cong ở bài 1 của Vận hành và tuning rồi chốt); `max_client_conn` ≥ 400 (rẻ, chỉ là socket); `reserve_pool_size` nhỏ cho lúc đột biến. Pool ở app giữ `max` nhỏ (5–10) với `connectionTimeoutMillis` vài giây để fail nhanh khi PgBouncer có hàng đợi. Tổng phía Postgres: ~50 + 8 (admin, migration, replication, dự phòng) — còn dư rộng trong 200.

(c) Migration runner (lock cả phiên, `CREATE INDEX CONCURRENTLY`), replication, công cụ quản trị, và mọi job dùng session advisory lock, `LISTEN/NOTIFY`, temp table. Cho chúng một connection string đi thẳng tới Postgres và tính vào budget.

</details>

---

## Tự đánh giá

- [ ] Kể được năm dòng của "hóa đơn thời gian" và chỉ ra dòng nào `EXPLAIN` **không** thấy
- [ ] Phân biệt RED và USE, và xếp được "pool có 38 request đang chờ" vào đúng chữ cái
- [ ] Giải thích vì sao bật `pg_stat_statements` cần restart, và restart gây ra gì cho connection đang mở
- [ ] Đọc sổ cái theo `total_exec_time`, nhận ra N+1 bằng `calls`
- [ ] Giải thích vì sao planner chọn `Sort` cho khách 42 dù có index khớp `ORDER BY`, và nêu điều kiện để index bỏ được `Sort`
- [ ] Với mỗi anti-pattern (N+1, `SELECT *`, `OFFSET` sâu, hàm bọc cột, index dư), nói được **phép đo** chứng minh nó
- [ ] Viết keyset pagination có khóa tie-break, và nói được chuyện gì xảy ra nếu thiếu
- [ ] Chạy pgbench với warm-up, 3 lần, c = 1/4/16, và tính p95/p99 từ log `-l`
- [ ] Tự tay tái hiện được rò rỉ `SET` và "hai chủ một khóa" qua PgBouncer transaction mode
- [ ] Viết được budget kết nối cho hệ thống nhiều pod, ở mức autoscale tối đa

---

## Dọn dẹp

```bash
docker rm -f pgbouncer_perf pg_perf
docker network rm pgperf
rm -rf /tmp/perf-lab /tmp/pool-lab
```

Container lab chính (`ecommerce_postgres_lab`) không bị đụng tới, trừ khi bạn đã chủ động bật `pg_stat_statements` cho nó ở mục 2.

---

**Tiếp theo:** hết track 5. Sang [Track 6 · Operations](../6-operations/), bắt đầu bằng [DDL và Migration](../6-operations/01-ddl-and-migrations.md): thay đổi schema mà không sập production — nơi budget kết nối và "đường thẳng tới Postgres" ở mục 6 trở thành chuyện sống còn.

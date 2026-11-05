# Lab 01 — Dựng môi trường thực hành

> Mục tiêu: sau 15 phút bạn gõ được câu SQL đầu tiên trên 1,3 triệu hàng dữ liệu.

---

## Bước 1 — Chạy PostgreSQL

Dự án đã có `docker-compose.yml` với MongoDB, Redis, MySQL. Thêm service PostgreSQL:

```yaml
  postgres:
    image: postgres:18
    container_name: ecommerce_postgres_lab
    environment:
      POSTGRES_USER: lab
      POSTGRES_PASSWORD: lab
      POSTGRES_DB: lab
    ports:
      - '5433:5432'          # 5433 vì 5432 có thể đã bị Postgres cài sẵn chiếm
    volumes:
      - pg_lab_data:/var/lib/postgresql   # PG 18+: mount thư mục cha, KHÔNG phải .../data
    healthcheck:
      test: ['CMD-SHELL', 'pg_isready -U lab -d lab']
      interval: 5s
      retries: 10

# nhớ thêm vào mục volumes ở cuối file:
#   pg_lab_data:
```

```bash
docker compose up -d postgres
docker compose ps postgres          # đợi tới khi healthy
```

> ### ⚠️ Gặp `permission denied ... /var/run/docker.sock`?
>
> Đây là lỗi phổ biến nhất ở bước này, và **không phải lỗi cấu hình dự án** — tài khoản của bạn chưa nằm trong group `docker`.
>
> Kiểm tra: `groups | grep -q docker && echo "OK" || echo "CHƯA có quyền docker"`
>
> **Sửa một lần cho xong:**
> ```bash
> sudo usermod -aG docker $USER
> newgrp docker          # hoặc đăng xuất rồi đăng nhập lại
> docker ps              # phải chạy được, không cần sudo
> ```
>
> **Hoặc tạm thời:** thêm `sudo` vào mọi lệnh docker (`sudo docker compose up -d postgres`).
>
> ⚠️ Nếu dùng `sudo`, nhớ dùng `sudo` **nhất quán** — container tạo bằng `sudo` không nhìn thấy được bằng lệnh không `sudo`.

> ⚠️ **Image `postgres:18` đổi chỗ lưu dữ liệu.** Từ bản 18, image chính thức lưu ở `/var/lib/postgresql/18/docker` và yêu cầu mount **`/var/lib/postgresql`**. Nếu copy cấu hình cũ mount vào `/var/lib/postgresql/data`, container sẽ báo lỗi và dừng ngay khi khởi động — đọc log bằng `docker compose logs postgres`.

> ⚠️ **Luôn đặt mật khẩu, kể cả ở máy local.** Nếu `POSTGRES_PASSWORD` rỗng, container khởi động ở chế độ `trust` — ai kết nối tới cổng đó cũng vào được, không cần mật khẩu.

<details>
<summary>Không dùng Docker được? Ba lựa chọn khác</summary>

**① Cài trực tiếp** *(cần quyền admin)*
```bash
sudo apt install postgresql-18          # Ubuntu/Debian (có thể cần thêm repo apt.postgresql.org)
brew install postgresql@18              # macOS
```

> macOS: `postgresql@18` là gói *keg-only* — Homebrew **không** tự đưa `psql` vào `PATH`. Thêm tay: `echo 'export PATH="$(brew --prefix postgresql@18)/bin:$PATH"' >> ~/.zshrc`, mở terminal mới, rồi `brew services start postgresql@18`.

**② PostgreSQL nhúng — KHÔNG cần root, không cần Docker** ⭐
```bash
mkdir -p ~/pg-lab && cd ~/pg-lab
npm init -y && npm install embedded-postgres
BIN=./node_modules/@embedded-postgres/linux-x64/native/bin   # macOS: darwin-arm64 / darwin-x64

$BIN/initdb -D ./data -U lab --auth=trust -E UTF8
mkdir -p /tmp/pgl
$BIN/pg_ctl -D ./data -o "-p 54329 -k /tmp/pgl -c listen_addresses=''" -l pg.log -w start
psql -h /tmp/pgl -p 54329 -U lab -d postgres -c "CREATE DATABASE lab;"

export LAB_URL="postgresql://lab@localhost/lab?host=/tmp/pgl&port=54329"
```
Dừng server: `$BIN/pg_ctl -D ./data stop`

> ⚠️ Gói này chỉ có **server** (`initdb`, `pg_ctl`, `postgres`), **không kèm `psql`**. Lệnh `psql` ở trên cần bạn cài client riêng theo [Bước 1b](#bước-1b--cài-psql-client). Không có quyền cài gì cả? Dùng Docker ở Bước 1 và gõ `psql` bên trong container.

> ⚠️ Đường dẫn socket (`-k`) phải **ngắn dưới 107 ký tự** — đó là giới hạn của Unix socket. Dùng `/tmp/pgl`, đừng dùng đường dẫn sâu.

**③ Postgres online miễn phí** — các dịch vụ như Neon hoặc Supabase có gói free. DB thực hành có **~1,3 triệu hàng, nặng ~208 MB**: **kiểm tra giới hạn dung lượng của gói free** trước khi nạp seed. Nạp qua `psql "$LAB_URL" -f ...` (vẫn cần `psql` ở máy bạn — Bước 1b). Chậm hơn khi làm bài `EXPLAIN` vì có độ trễ mạng.

</details>

---

## Bước 1b — Cài `psql` (client)

Mọi lệnh trong giáo trình gõ qua **`psql`** — chương trình dòng lệnh để nói chuyện với server. Server (Bước 1) và client là **hai thứ riêng**: container Docker chạy server, nhưng máy bạn vẫn chưa có `psql`.

Kiểm tra: `psql --version`. Đã ra số phiên bản → bỏ qua bước này.

| Môi trường | Cài `psql` |
| --- | --- |
| **Ubuntu / Debian** | `sudo apt install postgresql-client` |
| **macOS** | `brew install libpq` rồi `echo 'export PATH="$(brew --prefix libpq)/bin:$PATH"' >> ~/.zshrc` (hoặc `brew link --force libpq`) — `libpq` là gói *keg-only*, không tự vào `PATH` |
| **Windows** | Khuyên dùng **WSL2**: `wsl --install -d Ubuntu` trong PowerShell (quyền admin), khởi động lại, rồi làm **mọi thứ** trong terminal Ubuntu như dòng đầu bảng. Docker Desktop dùng chung được với WSL2 |
| **Không cài được gì** | Dùng `psql` có sẵn **bên trong container** (xem dưới) |

> Ubuntu/Debian cài từ kho mặc định có thể ra `psql` **cũ hơn** server 18. Vẫn kết nối được, `psql` chỉ in một dòng cảnh báo. Muốn đúng bản 18: thêm repo `apt.postgresql.org` rồi `sudo apt install postgresql-client-18`.

**Cách thay thế — `psql` trong container Docker** (image `postgres:18` có sẵn `psql`):

```bash
# Vào shell psql tương tác
docker exec -it ecommerce_postgres_lab psql -U lab -d lab

# Chạy một file SQL từ máy bạn: dùng -i (KHÔNG có -t) và dấu <
docker exec -i ecommerce_postgres_lab psql -U lab -d lab < seed/01-schema.sql
```

Đi theo cách này thì ở mọi chỗ giáo trình viết `psql "$LAB_URL" -f file.sql`, bạn thay bằng `docker exec -i ecommerce_postgres_lab psql -U lab -d lab < file.sql`.

---

## Bước 2 — Nạp dữ liệu

```bash
cd docs/database/labs
export LAB_URL='postgresql://lab:lab@localhost:5433/lab'

psql "$LAB_URL" -f seed/01-schema.sql
psql "$LAB_URL" -f seed/02-seed-data.sql      # khoảng 20–60 giây tùy máy
```

> **Đã kiểm chứng:** cả hai file đã được chạy thật trên PostgreSQL 18 — schema sạch, seed mất **khoảng 20–60 giây tùy máy** (máy kiểm chứng: ~20 giây), DB nặng **208 MB**. Nếu bạn gặp lỗi, đó là vấn đề môi trường chứ không phải file.

Thêm `export LAB_URL=...` vào `~/.zshrc` để khỏi gõ lại mỗi lần.

---

## Bước 3 — Kiểm tra

**Cách nhanh nhất — một lệnh, tự chấm:**

```bash
psql "$LAB_URL" -f seed/99-verify.sql
```

Mọi dòng phải hiện ✅. Có ❌ → seed chưa chạy đủ, chạy lại bước 2 và đọc thông báo lỗi **đầu tiên**.

<details>
<summary>Hoặc kiểm tra thủ công</summary>

```bash
psql "$LAB_URL" -c "
SELECT 'categories' t, count(*) FROM categories
UNION ALL SELECT 'shops',       count(*) FROM shops
UNION ALL SELECT 'customers',   count(*) FROM customers
UNION ALL SELECT 'products',    count(*) FROM products
UNION ALL SELECT 'skus',        count(*) FROM skus
UNION ALL SELECT 'inventories', count(*) FROM inventories
UNION ALL SELECT 'orders',      count(*) FROM orders
UNION ALL SELECT 'order_items', count(*) FROM order_items
UNION ALL SELECT 'reviews',     count(*) FROM reviews
ORDER BY 1;"
```

Kỳ vọng:

```
      t      | count
-------------+--------
 categories  |     12
 customers   |  50000
 inventories |  50000
 order_items | 750000
 orders      | 300000
 products    |  20000
 reviews     |  80000
 shops       |    200
 skus        |  50000
```

Các con số này là **chính xác tuyệt đối** (seed dùng `setseed(0.42)` nên tất định). Lệch dù chỉ một hàng → seed chưa chạy hết; chạy lại bước 2 và **đọc thông báo lỗi đầu tiên**.

Kiểm tra thêm ba con số quan trọng cho bài học về `NULL`:

```bash
psql "$LAB_URL" -tAc "
SELECT 'city NULL:      '||count(*) FILTER (WHERE city IS NULL) FROM customers
UNION ALL SELECT 'sku_id NULL:    '||count(*) FILTER (WHERE sku_id IS NULL) FROM order_items
UNION ALL SELECT 'SKU chưa bán:   '||count(*) FROM skus s
          WHERE NOT EXISTS (SELECT 1 FROM order_items oi WHERE oi.sku_id = s.id);"
```

Kỳ vọng: **5000 · 5474 · 10000**. Ba con số này là nguyên liệu cho bẫy `NOT IN` ở [module 03](../1-sql-foundations/03-null-and-three-valued-logic.md#5-cái-bẫy-not-in).

</details>

---

## Bước 4 — Mười lệnh `psql` cần thuộc

Vào shell: `psql "$LAB_URL"`

| Lệnh | Tác dụng |
| --- | --- |
| `\dt` | Liệt kê bảng |
| `\d orders` | **Mô tả bảng**: cột, kiểu, index, FK, constraint — lệnh dùng nhiều nhất |
| `\d+ orders` | Như trên + kích thước, comment |
| `\di` | Liệt kê index |
| `\x` | Bật/tắt hiển thị dọc — cứu tinh khi bảng nhiều cột |
| `\timing` | Bật đo thời gian mỗi query |
| `\e` | Mở editor để viết query dài |
| `\i file.sql` | Chạy file |
| `\copy (SELECT ...) TO 'out.csv' CSV HEADER` | Xuất kết quả |
| `\?` | Trợ giúp |

> `\d <bảng>` là công cụ debug tốt nhất của bạn. Sau **mỗi** lệnh DDL, chạy `\d` lên bảng vừa sửa và **đọc kỹ output** — nó cho thấy PostgreSQL thực sự hiểu ý bạn thế nào, không phải điều bạn nghĩ mình đã viết.

---

## Bước 5 — Ba cấu hình nên bật ngay

```sql
-- Luôn đo thời gian
\timing on

-- Thấy query nào chạy > 200ms trong log
ALTER DATABASE lab SET log_min_duration_statement = 200;

-- Thống kê query — công cụ quan trọng nhất ở track Performance
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
```

`pg_stat_statements` cần `shared_preload_libraries` trong `postgresql.conf`. Với Docker:

```yaml
    command: >
      postgres -c shared_preload_libraries=pg_stat_statements
               -c pg_stat_statements.track=all
```

Chưa cần ngay ở track 1 — nhưng bật sẵn thì khỏi phải quay lại.

---

## Câu SQL đầu tiên

```sql
SELECT s.name AS shop, count(*) AS so_don, sum(o.total_amount) AS doanh_thu
FROM orders o
JOIN shops s ON s.id = o.shop_id
WHERE o.status = 'delivered'
GROUP BY s.id, s.name
ORDER BY doanh_thu DESC
LIMIT 5;
```

Chạy được → môi trường sẵn sàng.

Chưa hiểu hết câu này? Bình thường — đó chính là nội dung [track 1 · SQL Foundations](../1-sql-foundations/).

Giờ thử thêm:

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT ...;   -- dán lại câu trên
```

Chưa cần hiểu output. Nhưng hãy nhìn nó một lần, vì trong 8 tháng tới bạn sẽ đọc nó hàng trăm lần.

---

## Gặp sự cố

| Triệu chứng | Nguyên nhân thường gặp |
| --- | --- |
| `psql: command not found` | Chưa cài client — [Bước 1b](#bước-1b--cài-psql-client) |
| `connection refused` | Container chưa `healthy` — `docker compose ps` |
| `port is already allocated` | Cổng 5433 bận — đổi sang 5434 |
| `password authentication failed` | `LAB_URL` không khớp biến môi trường trong compose |
| Seed chạy rất chậm (> 5 phút) | Bình thường trên máy yếu; hoặc Docker thiếu RAM |
| Bảng rỗng sau khi seed | Lỗi ở file trước bị bỏ qua — chạy lại và **đọc từ dòng lỗi đầu tiên** |

---

**Tiếp theo:** [Track 1 · SQL Foundations](../1-sql-foundations/). Chưa từng viết SQL thì bắt đầu ở [module 00](../1-sql-foundations/00-sql-basics.md).

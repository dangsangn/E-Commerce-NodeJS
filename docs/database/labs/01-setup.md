# Lab 01 — Dựng môi trường thực hành

> Mục tiêu: sau 15 phút bạn gõ được câu SQL đầu tiên trên 1,3 triệu hàng dữ liệu.

Bạn sẽ có hai bãi tập. Lab này dựng **bãi lớn**: 1.300.212 dòng, đủ để thấy query chậm thật và index cứu nó thật. [Lab 02 · Gian hàng ba phút](./02-mini-sql.md) là **bãi nhỏ**: vài dòng để bạn tính kết quả bằng đầu trước khi hỏi máy.

---

## Bước 1 — Chạy PostgreSQL

Repo đã khai báo sẵn service `postgres` (image `postgres:18`) và volume `pg_lab_data` trong `docker-compose.yml`. Mở terminal ở **thư mục gốc** `E-Commerce-NodeJS` rồi chạy:

```bash
docker compose up -d --wait postgres
docker compose exec -T postgres psql -X -U lab -d lab -c 'SHOW server_version;'
```

→ **Phải thấy:** một dòng bắt đầu bằng **18**. `--wait` giữ lệnh đầu tới khi container báo `healthy`, nên lệnh thứ hai không bị `connection refused`. Chạy lại hai lệnh này lúc container đã chạy cũng chẳng sao.

Compose chỉ mở cổng trên **`127.0.0.1:5433`**: máy bạn kết nối được, người khác trong cùng mạng Wi-Fi thì không. Cổng là 5433 chứ không phải 5432 vì 5432 thường đã bị một Postgres cài sẵn chiếm.

> ### ⚠️ Gặp `permission denied ... /var/run/docker.sock`?
>
> Đây là lỗi phổ biến nhất ở bước này, và **không phải lỗi cấu hình dự án** — tài khoản Linux của bạn chưa nằm trong group `docker`.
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
> **Hoặc tạm thời:** thêm `sudo` vào mọi lệnh docker. Nhớ dùng `sudo` **nhất quán** — container tạo bằng `sudo` không nhìn thấy được bằng lệnh không `sudo`.
>
> Dùng Docker Desktop (macOS, Windows, một số máy Linux)? Lỗi socket thường chỉ có nghĩa là **Docker Desktop chưa mở**. Mở nó lên, chờ biểu tượng cá voi đứng yên, rồi chạy lại. `docker context ls` cho biết bạn đang nói chuyện với daemon nào.

> ⚠️ **Image `postgres:18` đổi chỗ lưu dữ liệu.** Từ bản 18, image chính thức lưu ở `/var/lib/postgresql/18/docker` và yêu cầu mount **`/var/lib/postgresql`**. Nếu bạn copy cấu hình cũ mount vào `/var/lib/postgresql/data`, container báo lỗi rồi dừng ngay khi khởi động — đọc log bằng `docker compose logs postgres`.

> ⚠️ **Luôn đặt mật khẩu, kể cả ở máy local.** Nếu `POSTGRES_PASSWORD` rỗng, image từ chối khởi tạo; còn nếu ai đó "chữa cháy" bằng `POSTGRES_HOST_AUTH_METHOD=trust` thì bất kỳ ai tới được cổng đó cũng vào được, không cần mật khẩu.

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

> ⚠️ Gói này chỉ có **server** (`initdb`, `pg_ctl`, `postgres`), **không kèm `psql`** — cài client theo [Bước 1b](#bước-1b--cài-psql-client). Đường dẫn socket (`-k`) phải **ngắn dưới 107 ký tự** (giới hạn của Unix socket): dùng `/tmp/pgl`, đừng dùng đường dẫn sâu. `--auth=trust` chấp nhận được vì server chỉ nghe trên socket local (`listen_addresses=''`).

**③ Postgres online miễn phí** — Neon, Supabase... có gói free. DB thực hành nặng **khoảng 200 MB**: **kiểm tra giới hạn dung lượng của gói free** trước khi nạp. Bài `EXPLAIN` sẽ chậm hơn vì độ trễ mạng.

Với ① ② ③, đặt `LAB_URL` trỏ tới database thực hành, rồi đi tiếp như bình thường: script reset ở Bước 2 tự dùng `LAB_URL` khi biến này có giá trị.

</details>

---

## Bước 1b — Cài `psql` (client)

Mọi lệnh trong giáo trình gõ qua **`psql`** — chương trình dòng lệnh để nói chuyện với server. Server và client là **hai thứ riêng**: container chạy server, còn máy bạn có thể chưa có `psql`.

**Cách nhanh nhất — dùng `psql` có sẵn trong container**, không cài gì:

```bash
docker compose exec postgres psql -X -U lab -d lab
```

→ **Phải thấy:** dấu nhắc `lab=#`. Gõ `\q` để thoát.

**Muốn `psql` ngay trên máy** (tiện hơn khi chạy file, dùng `\e`, `\copy`): kiểm tra `psql --version`; chưa có thì cài:

| Môi trường | Cài `psql` |
| --- | --- |
| **Ubuntu / Debian** | `sudo apt install postgresql-client` |
| **macOS** | `brew install libpq` rồi `echo 'export PATH="$(brew --prefix libpq)/bin:$PATH"' >> ~/.zshrc` — `libpq` là gói *keg-only*, không tự vào `PATH` |
| **Windows** | Khuyên dùng **WSL2**: `wsl --install -d Ubuntu` trong PowerShell (quyền admin), khởi động lại, rồi làm **mọi thứ** trong terminal Ubuntu như dòng đầu bảng. Docker Desktop dùng chung được với WSL2 |

Rồi đặt địa chỉ kết nối một lần (thêm vào `~/.zshrc` hoặc `~/.bashrc` để khỏi gõ lại):

```bash
export LAB_URL='postgresql://lab:lab@127.0.0.1:5433/lab'
psql "$LAB_URL" -X -c 'SHOW server_version;'
```

> `psql` khác major với server (cũ hơn hay mới hơn 18) vẫn kết nối được, chỉ in một dòng cảnh báo. Đa số lệnh dùng bình thường; hiếm khi một lệnh `\d` hiển thị khác.

Từ đây, chỗ nào giáo trình viết `psql "$LAB_URL"`, bạn dùng một trong hai cách: `psql` trên máy, hoặc `docker compose exec postgres psql -X -U lab -d lab`. Bài cần **hai phiên song song** (transaction, lock) thì mở hai cửa sổ terminal, mỗi cửa sổ một phiên.

---

## Bước 2 — Nạp dữ liệu

Từ thư mục gốc repo, **một lệnh**:

```bash
bash docs/database/labs/reset.sh
```

Script làm ba việc trong **một transaction**: tạo schema (`01-schema.sql`), sinh dữ liệu (`02-seed-data.sql`), rồi tự chấm (`99-verify.sql`). Lỗi ở bất kỳ đâu → rollback toàn bộ, DB không bao giờ bị "nạp dở". Mặc định nó chạy `psql` trong container; nếu `LAB_URL` đã đặt, nó dùng `psql` trên máy với địa chỉ đó.

→ **Phải thấy:** sau khoảng **20–60 giây**, một bảng 21 dòng toàn ✅ và dòng cuối **`✅ DB sẵn sàng.`**

> ⚠️ Đây là **reset**: script xóa và tạo lại 9 bảng gốc, kèm mọi thứ phụ thuộc vào chúng (`CASCADE` — ví dụ view bạn tự tạo). Lần đầu thì không mất gì. Những lần sau, bài đang làm hãy lưu ra file `.sql` trước. Và chỉ chạy nó trên **database thực hành**, không bao giờ trên DB của dự án.

Bị lỗi? `psql` dừng ở lỗi **đầu tiên** — đọc đúng dòng đó, bỏ qua những dòng sau. Xem thêm [Gặp sự cố](#gặp-sự-cố).

---

## Bước 3 — Kiểm tra

Muốn chấm lại bất kỳ lúc nào (không reset):

```bash
docker compose exec -T postgres psql -X -U lab -d lab -f - < docs/database/labs/seed/99-verify.sql
# hoặc, nếu có psql trên máy:
psql "$LAB_URL" -X -f docs/database/labs/seed/99-verify.sql
```

Mọi dòng phải ✅. Có ❌ → script in tên kiểm tra bị lệch và thoát với mã lỗi. Thường gặp nhất: bạn đang dùng DB seed từ **phiên bản cũ** của giáo trình, hoặc đã sửa bảng gốc trong một bài thực hành. Reset là xong.

Các con số verifier kiểm (và vì sao chúng tồn tại) nằm ở [bảng số tự chấm](./README.md#các-con-số-để-tự-chấm). Ba con số quan trọng nhất cho bài học về `NULL`: **5.000** khách không khai thành phố · **5.474** dòng đơn mất SKU · **10.000** SKU chưa từng bán. Ba con số này là nguyên liệu cho cái bẫy `NOT IN` nổi tiếng ở [module 03](../1-sql-foundations/03-null-and-three-valued-logic.md#5-cái-bẫy-not-in).

---

## Bước 4 — Mười lệnh `psql` cần thuộc

| Lệnh | Tác dụng |
| --- | --- |
| `\dt` | Liệt kê bảng |
| `\d orders` | **Mô tả bảng**: cột, kiểu, index, FK, constraint — lệnh dùng nhiều nhất |
| `\d+ orders` | Như trên + kích thước, comment |
| `\di` | Liệt kê index |
| `\x` | Bật/tắt hiển thị dọc — cứu tinh khi bảng nhiều cột |
| `\timing on` | Đo thời gian mỗi query |
| `\e` | Mở editor để viết query dài |
| `\i file.sql` | Chạy file (đường dẫn tính trên **máy đang chạy `psql`**) |
| `\copy (SELECT ...) TO 'out.csv' CSV HEADER` | Xuất kết quả ra CSV trên máy đang chạy `psql` |
| `\q` | Thoát |

> `\d <bảng>` là công cụ debug tốt nhất của bạn. Sau **mỗi** lệnh DDL, chạy `\d` lên bảng vừa sửa và **đọc kỹ output** — nó cho thấy PostgreSQL thực sự hiểu ý bạn thế nào, không phải điều bạn nghĩ mình đã viết.

> Dùng `psql` trong container thì "máy đang chạy `psql`" là **container**: `\i` và `\copy` không thấy file trong repo của bạn. Muốn chạy file từ repo, truyền qua stdin như ở Bước 3.

---

## Bước 5 — Ba cấu hình nên bật

```sql
-- Luôn đo thời gian (chỉ cho phiên psql hiện tại)
\timing on

-- Thấy query nào chạy > 200ms trong log (docker compose logs postgres)
ALTER DATABASE lab SET log_min_duration_statement = 200;
```

Cấu hình thứ ba — **`pg_stat_statements`**, công cụ quan trọng nhất ở track Performance — chưa cần ngay ở track 1. Nó cần nạp thư viện lúc server khởi động: thêm vào service `postgres` trong `docker-compose.yml`

```yaml
    command: >
      postgres -c shared_preload_libraries=pg_stat_statements
               -c pg_stat_statements.track=all
```

rồi `docker compose up -d --wait postgres` (container được tạo lại, **dữ liệu trong volume vẫn còn**) và chạy `CREATE EXTENSION IF NOT EXISTS pg_stat_statements;` trong database `lab`. Bạn sẽ dùng nó ở bài [Đo workload](../5-performance/02-measuring-workloads.md).

---

## Câu SQL đầu tiên

Trong phiên `psql`, **đoán trước** rồi mới chạy:

```sql
SELECT count(*) AS so_don, count(DISTINCT shop_id) AS so_shop
FROM orders;
```

<details>
<summary>Kết quả</summary>

**300.000** đơn, **200** shop. Câu hỏi ngược để nhớ `DISTINCT`: bỏ chữ đó đi thì cột thứ hai ra bao nhiêu, và vì sao?

</details>

Giờ một câu "thật" hơn — 5 shop doanh thu cao nhất:

```sql
SELECT s.name AS shop, count(*) AS so_don, sum(o.total_amount) AS doanh_thu
FROM orders o
JOIN shops s ON s.id = o.shop_id
WHERE o.status = 'delivered'
GROUP BY s.id, s.name
ORDER BY doanh_thu DESC
LIMIT 5;
```

Chạy được → môi trường sẵn sàng. Chưa hiểu hết câu này? Bình thường — đó chính là nội dung [track 1 · SQL Foundations](../1-sql-foundations/).

Thử thêm:

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT ...;   -- dán lại câu trên vào chỗ ...
```

Chưa cần hiểu output. Nhưng hãy nhìn nó một lần, vì trong vài tháng tới bạn sẽ đọc nó hàng trăm lần.

---

## Gặp sự cố

| Triệu chứng | Nguyên nhân thường gặp → cách sửa |
| --- | --- |
| `permission denied ... docker.sock` | Chưa có quyền docker — xem [hộp cảnh báo ở Bước 1](#bước-1--chạy-postgresql) |
| `Cannot connect to the Docker daemon` | Docker Desktop / dịch vụ docker chưa chạy |
| `psql: command not found` | Chưa cài client — [Bước 1b](#bước-1b--cài-psql-client), hoặc dùng `psql` trong container |
| `connection refused` | Container chưa `healthy` — `docker compose ps`, xem `docker compose logs postgres` |
| `port is already allocated` | Cổng 5433 bận — đổi số bên trái trong `'127.0.0.1:5433:5432'` (vd 5434) và sửa `LAB_URL` theo |
| `password authentication failed` | `LAB_URL` sai user/mật khẩu; **hoặc** volume được tạo từ trước với mật khẩu khác — biến `POSTGRES_*` chỉ có tác dụng khi volume còn trống |
| Verifier có dòng ❌ | Đang dùng DB seed cũ hoặc đã sửa bảng gốc → chạy `reset.sh` |
| Seed chạy rất chậm (> 5 phút) | Máy yếu, hoặc Docker được cấp quá ít RAM/CPU |

Đọc thêm: [image PostgreSQL chính thức](https://hub.docker.com/_/postgres) · [các lệnh psql](https://www.postgresql.org/docs/18/app-psql.html).

---

**Tiếp theo:** [Lab 02 · Gian hàng ba phút](./02-mini-sql.md) → [Module 00 · SQL cơ bản](../1-sql-foundations/00-sql-basics.md). Đã viết SQL thạo thì vào thẳng [track 1 · SQL Foundations](../1-sql-foundations/).

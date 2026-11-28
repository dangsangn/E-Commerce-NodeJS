# 03 — Backup, PITR và replication: khi primary ngã lúc đang chốt đơn

> **Black Friday, 10:00.** Flash sale mở, mỗi giây vài trăm đơn. **10:01**, một bạn trong team chạy script "sửa giá vài sản phẩm" nhưng quên `WHERE`: cả catalog về giá 0đ. **10:02**, ổ đĩa của máy primary báo lỗi và Postgres ngừng trả lời. Slack đỏ rực. Ai đó gõ: *"Bình tĩnh, mình có replica mà!"*
>
> Đúng là có replica. Và replica đã chép **rất trung thành** câu `UPDATE` thiếu `WHERE` trong vòng vài mili-giây.

Module này dạy bạn đứng giữa ca trực đó mà không hoảng: biết **công cụ nào cứu được sự cố nào**, đo được **sẽ mất bao nhiêu dữ liệu và bao nhiêu phút**, và đã tự tay làm hỏng rồi sửa lại từng cơ chế trên cluster dùng một lần.

**Sau bài này bạn làm được:**

- Chọn đúng giữa `pg_dump`, base backup, incremental backup và PITR cho từng loại sự cố, và **đo RTO/RPO bằng số thật** thay vì đoán.
- Đọc được `pg_stat_archiver`, viết `archive_command` không tự bắn vào chân, hiểu vì sao sau PITR bạn đang ở **timeline 2**.
- Dựng streaming replication, đọc bốn cột LSN `sent/write/flush/replay` như đọc vận đơn, chọn mức `synchronous_commit` cho từng loại giao dịch.
- Nhìn thấy một replication slot bị bỏ quên **ăn đĩa** từng trăm MB, và chặn nó lại.
- Failover, **tự gây split-brain**, rồi dùng `pg_rewind` kéo primary cũ về làm standby.
- Dùng logical replication để chuyển dữ liệu sang cluster mới, và gặp tận mặt ba cái bẫy kinh điển: replica identity, DDL, sequence.

**Điều kiện:** xong [Vận hành và tuning](./02-ops-and-tuning.md) (đặc biệt mục Read replica và Backup) · hiểu WAL ở [Storage, index và WAL](../3-engine-internals/04-storage-index-wal.md) · có Docker.

**Thời lượng:** ~1,5 tuần. Mỗi thí nghiệm 10–20 phút.

---

## Mục lục

1. [Mental model — ảnh chụp, nhật ký và người đóng thế](#1-mental-model--ảnh-chụp-nhật-ký-và-người-đóng-thế)
2. [Phòng thí nghiệm dùng một lần](#2-phòng-thí-nghiệm-dùng-một-lần)
3. [Backup logic với pg_dump và pg_restore](#3-backup-logic-với-pg_dump-và-pg_restore)
4. [Backup vật lý: base backup và incremental](#4-backup-vật-lý-base-backup-và-incremental)
5. [PITR — hiểu cỗ máy thời gian](#5-pitr--hiểu-cỗ-máy-thời-gian)
6. [Streaming replication và synchronous_commit](#6-streaming-replication-và-synchronous_commit)
7. [Replication slot — cái neo giữ WAL](#7-replication-slot--cái-neo-giữ-wal)
8. [Failover, split-brain và pg_rewind](#8-failover-split-brain-và-pg_rewind)
9. [Logical replication](#9-logical-replication)
10. [Bản đồ chọn công cụ](#10-bản-đồ-chọn-công-cụ)
11. [Bài tập](#bài-tập)
12. [Tự đánh giá](#tự-đánh-giá)

---

## 1. Mental model — ảnh chụp, nhật ký và người đóng thế

Mọi cơ chế trong module này là tổ hợp của ba thứ:

| Thứ | Hình dung | Trong PostgreSQL | Cứu được | Không cứu được |
| --- | --- | --- | --- | --- |
| **Ảnh chụp** | Bức ảnh cả kho hàng lúc 2 giờ sáng | `pg_dump` (logic) hoặc base backup (vật lý) | Mất toàn bộ dữ liệu, cần quay về đúng lúc chụp | Mọi thứ xảy ra **sau** lúc chụp |
| **Nhật ký** | Camera ghi lại từng thao tác nhập/xuất kho | WAL, được archive liên tục | Kết hợp với ảnh chụp: tua tới **bất kỳ giây nào** | Không tự đứng một mình được: phải có ảnh chụp làm điểm xuất phát |
| **Người đóng thế** | Thủ kho dự bị luôn làm theo nhật ký, sẵn sàng thay ca | Standby qua streaming replication | Máy primary chết: thay trong vài giây | **Lỗi của con người**: người đóng thế làm theo y hệt, kể cả làm sai |

Và câu chốt đầu tiên của module, nên dán lên màn hình ca trực:

> **Replica bảo vệ bạn khỏi mất MÁY. Backup bảo vệ bạn khỏi mất TRÍ.**

Câu `UPDATE` thiếu `WHERE` lúc 10:01 là "mất trí": nó là một giao dịch hợp lệ, commit đàng hoàng, nên replica phát lại nó y nguyên. Chỉ có ảnh chụp + nhật ký mới đưa bạn về 10:00:59. Ổ đĩa chết lúc 10:02 là "mất máy": lúc này người đóng thế là lối thoát nhanh nhất.

### Hai con số mà sếp sẽ hỏi

- **RPO (Recovery Point Objective)**: được phép **mất bao nhiêu dữ liệu**, đo bằng thời gian. "RPO 1 phút" nghĩa là sau sự cố, tối đa 1 phút đơn hàng cuối có thể biến mất.
- **RTO (Recovery Time Objective)**: được phép **sập bao lâu**. "RTO 30 phút" nghĩa là từ lúc sự cố tới lúc khách đặt hàng lại được, tối đa 30 phút.

Mẹo nhớ: **P**oint là **điểm** trên trục dữ liệu (mất đến đâu), **T**ime là **thời gian** chết (sập bao lâu).

Hai con số này là **mục tiêu nghiệp vụ**, không phải thông số kỹ thuật. Shop bán giày có thể chịu RPO 5 phút; cổng thanh toán thì không. Việc của bạn là chọn cơ chế đáp ứng mục tiêu, rồi **đo** để chứng minh nó đáp ứng thật. Một RTO chưa từng đo là một lời hứa, không phải một con số.

### Ba sự cố, ba lối thoát

| Sự cố | Cơ chế cứu | Câu hỏi phải trả lời trước khi bấm nút |
| --- | --- | --- |
| Xóa nhầm hoặc ghi sai, đã lan sang replica | Base backup + WAL, khôi phục về **trước** thời điểm lỗi ([mục 5](#5-pitr--hiểu-cỗ-máy-thời-gian)) | Hàng nào cần giữ, hàng nào phải biến mất? Các đơn **hợp lệ** sau thời điểm lỗi xử lý thế nào? |
| Mất máy primary, standby còn sống | Cô lập primary cũ rồi promote standby ([mục 8](#8-failover-split-brain-và-pg_rewind)) | Standby đã nhận WAL tới đâu? App chuyển sang writer mới bằng cách nào? Primary cũ có thể "sống lại" không? |
| Chuyển một số bảng hoặc nâng major version | Logical replication ([mục 9](#9-logical-replication)) | Schema, sequence và các hàng đang thay đổi được đối soát thế nào? |

---

## 2. Phòng thí nghiệm dùng một lần

Mục 3 chạy trên DB lab của Compose (đọc là chính, ghi vào database riêng). Từ mục 4 trở đi, bạn sẽ **giết** primary, làm đầy đĩa, gây split-brain. Những việc đó không được làm trên DB lab. Ta dựng cluster trong một container dùng một lần: thoát shell là mọi thứ bốc hơi.

```bash
docker run --rm -it --user postgres postgres:18 bash
```

Trong shell của container, dán **khối chuẩn bị** này. Mỗi mục từ 4 đến 9 bắt đầu bằng một container mới và khối này:

```bash
lab="$(mktemp -d /tmp/rr.XXXXXX)"
export PGHOST="$lab" PGUSER=postgres PGDATABASE=postgres
mk() {   # mk <tên>: tạo cluster mới, chỉ nghe qua Unix socket trong $lab
  initdb -D "$lab/$1" -U postgres --auth=trust >/dev/null
  printf "listen_addresses = ''\nunix_socket_directories = '%s'\n" "$lab" >> "$lab/$1/postgresql.conf"
}
up()   { pg_ctl -D "$lab/$1" -o "-p $2" -l "$lab/$1.log" -w start >/dev/null && echo "$1 chạy ở cổng $2"; }
down() { pg_ctl -D "$lab/$1" -m fast -w stop >/dev/null && echo "$1 đã dừng"; }
```

Ba hàm nhỏ: `mk shop` tạo cluster tên `shop`, `up shop 5501` khởi động nó ở cổng 5501, `down shop` dừng nó. Log của cluster nằm ở `$lab/<tên>.log`, nên khi có gì lạ, `tail "$lab/shop.log"` là việc đầu tiên.

Hai lưu ý để khỏi mất công:

- **Đừng thêm `set -e`** vào shell tương tác. Một lệnh lỗi (mà ta sẽ cố tình gây ra rất nhiều) sẽ đóng shell, và `--rm` xóa sạch container cùng mọi thứ bạn vừa dựng.
- Nếu muốn chạy cả mục một lèo, lưu khối chuẩn bị và các khối của mục vào một file trên máy, rồi `docker run --rm -i --user postgres postgres:18 bash -s < file.sh`. Mọi "Phải thấy" trong bài được lấy từ cách chạy đó.

---

## 3. Backup logic với pg_dump và pg_restore

### Nó là gì

`pg_dump` kết nối như một client bình thường, mở một transaction `REPEATABLE READ`, rồi đọc ra **mô tả lại** database: các lệnh `CREATE TABLE`, dữ liệu dạng `COPY`, rồi index và constraint. Nó giống việc chép lại một cuốn sách bằng tay: không quan tâm sách gốc in trên giấy gì, chỉ quan tâm **nội dung**.

Vì vậy:

- Dump từ PostgreSQL 15 nạp vào 18 được. Dump từ x86 nạp vào ARM được. Chọn riêng một bảng được.
- Snapshot nhất quán: mọi bảng được đọc ở **cùng một thời điểm**, dù dump chạy 2 tiếng. Cái giá là snapshot đó giữ `xmin` suốt 2 tiếng, đúng loại "transaction dài" chặn VACUUM ở [MVCC](../3-engine-internals/01-mvcc.md#8-transaction-dài--kẻ-thù-thầm-lặng).
- Chỉ về được **đúng lúc dump**. Dump 2 giờ sáng, sự cố 10 giờ sáng: mất 8 tiếng.
- Một dump của một database **không** chứa role, mật khẩu, `postgresql.conf`, `pg_hba.conf`. Role cần `pg_dumpall --globals-only` riêng (xem [Vận hành và tuning, mục Backup](./02-ops-and-tuning.md#8-backup-và-khôi-phục)).

| Định dạng | Cờ | Khôi phục bằng | Song song | Dùng khi |
| --- | --- | --- | --- | --- |
| Plain SQL | `-Fp` (mặc định) | `psql -f` | Không | Đọc bằng mắt, so schema, DB nhỏ |
| Custom | `-Fc` | `pg_restore` | Khi restore (`-j`) | Lựa chọn mặc định hợp lý: nén, chọn lọc được |
| Directory | `-Fd` | `pg_restore` | Cả dump lẫn restore | DB lớn, muốn dump song song `-j` |

Luật phiên bản dễ nhớ: **`pg_dump` cùng hoặc mới hơn server nguồn, `pg_restore` cùng hoặc mới hơn `pg_dump`.** Máy bạn có client 19 còn lab chạy 18: dump bằng client 19 thì được, nhưng file đó chưa chắc `pg_restore` 18 đọc nổi. Trong bài này ta chạy cả hai **bên trong container lab** để khỏi phải nghĩ.

### ⏸️ Chuẩn bị database riêng

Chạy từ thư mục gốc repo. Đừng đụng database `lab` của bạn: tạo `lab_recov` và nạp seed vào đó.

```bash
docker compose exec -T postgres psql -X -U lab -d lab -c 'CREATE DATABASE lab_recov;'
LAB_URL=postgresql://lab:lab@127.0.0.1:5433/lab_recov bash docs/database/labs/reset.sh | tail -1
```

`reset.sh` cần `psql` trên máy (xem [Cài đặt lab](../labs/01-setup.md)). Lần nạp mất khoảng nửa phút đến một phút; vài dòng `NOTICE: table ... does not exist, skipping` ở đầu là bình thường (database còn trống), dòng cuối phải là `✅ DB sẵn sàng`.

**⏸️ THỰC HÀNH 3.1** — chụp ảnh và xem mục lục. **Đoán trước:** database ~200 MB thì file dump nặng bao nhiêu?

```bash
time docker compose exec -T postgres pg_dump -U lab -d lab_recov -Fc -f /tmp/lab_recov.dump
docker compose exec -T postgres ls -lh /tmp/lab_recov.dump
docker compose exec -T postgres psql -XAt -U lab -d lab_recov -c "SELECT pg_size_pretty(pg_database_size('lab_recov'));"
docker compose exec -T postgres pg_restore --list /tmp/lab_recov.dump | head -25
```

→ **Phải thấy:** dump mất **vài giây** (máy kiểm chứng: 3–5 giây), file khoảng **17 MB** trong khi database **209 MB**. Mục lục có header `Format: CUSTOM`, `Compression: gzip`, `Dumped from database version: 18.x`, rồi danh sách `TABLE public categories lab`, `TABLE public customers lab`... · **Ý nghĩa:** dump nhỏ hơn database cả chục lần vì nó **không chứa index** (chỉ chứa lệnh `CREATE INDEX`), không chứa hàng chết, và được nén. Đổi lại, restore phải **xây lại mọi index**: dump nhanh không có nghĩa restore nhanh.

Và nhìn kỹ chỗ file nằm: `/tmp` **bên trong container** của chính database. Một lệnh `docker compose down -v` là cả database lẫn "backup" cùng bay. Đó là backup đúng nghĩa đen của câu "để trứng vào một giỏ". Ở mục 4 ta sẽ nói về luật 3-2-1; còn bây giờ, nếu muốn giữ file, chép nó ra máy: `docker compose cp postgres:/tmp/lab_recov.dump /tmp/lab_recov.dump`.

**⏸️ THỰC HÀNH 3.2** — khôi phục và **bấm giờ**. Đây là lần đầu bạn đo RTO.

```bash
docker compose exec -T postgres psql -X -U lab -d lab -c 'CREATE DATABASE lab_recov_restore;'
time docker compose exec -T postgres pg_restore -U lab -d lab_recov_restore \
  --exit-on-error --no-owner -j 4 /tmp/lab_recov.dump
time docker compose exec -T postgres psql -X -U lab -d lab_recov_restore -f - \
  < docs/database/labs/seed/99-verify.sql | grep -E 'rows\)|❌|sẵn sàng'
```

→ **Phải thấy:** restore mất **vài giây** (máy kiểm chứng: 2,5–3 giây với `-j 4`, khoảng 3,5 giây với một job), kiểm tra mất 1–3 giây và chỉ in hai dòng `(21 rows)` và `✅ DB sẵn sàng...`, không có dòng `❌ SAI` nào. · **Ý nghĩa:** bạn vừa có **bằng chứng** chứ không phải hy vọng: file dump này dựng lại được đúng dữ liệu, trong một khoảng thời gian đo được. Con số "dump + restore + verify" chính là RTO của phương án dump cho database cỡ này.

**Đoán trước:** chạy lại đúng lệnh `pg_restore` vào `lab_recov_restore` lần nữa thì sao?

```bash
docker compose exec -T postgres pg_restore -U lab -d lab_recov_restore \
  --exit-on-error --no-owner /tmp/lab_recov.dump; echo "mã thoát: $?"
```

→ **Phải thấy:** `pg_restore: error: could not execute query: ERROR:  relation "categories" already exists`, mã thoát 1. · **Ý nghĩa:** restore vào database **không trống** là công thức trộn dữ liệu cũ với mới. `--exit-on-error` làm nó dừng ngay ở lỗi đầu. Không có cờ đó, `pg_restore` **chạy tiếp**, cuối cùng in `errors ignored on restore: N`, và một script backup tự động không kiểm mã thoát sẽ báo "thành công". Luôn restore vào **đích trống**, luôn có `--exit-on-error` (hoặc `--single-transaction`).

**Dọn dẹp:**

```bash
docker compose exec -T postgres rm /tmp/lab_recov.dump
docker compose exec -T postgres psql -X -U lab -d lab \
  -c 'DROP DATABASE lab_recov_restore;' -c 'DROP DATABASE lab_recov;'
```

### Đo RTO cho đúng

Con số vài giây ở trên đẹp vì database bé. Đừng nhân tuyến tính lên production: restore một database 500 GB bị chi phối bởi việc **xây lại index** và tốc độ đĩa, thường là hàng giờ. Cách duy nhất biết RTO thật là làm đúng như vừa làm, trên bản sao kích thước thật, và ghi lại:

| Bước | Ghi lại |
| --- | --- |
| Lấy file backup về máy restore | Thời gian tải (từ S3 về có thể chiếm phần lớn RTO) |
| `pg_restore -j N` | Thời gian, giá trị `N` đã thử |
| Kiểm tra dữ liệu | Truy vấn đối soát nào, kết quả |
| Chuyển app sang | Đổi connection string, khởi động lại app |
| **Tổng** | So với RTO mục tiêu. Không đạt thì đổi cơ chế, không đổi mục tiêu cho vừa |

### Khi nào dùng, khi nào không

**Dùng** `pg_dump` cho: database nhỏ đến vừa (vài chục GB), chuyển dữ liệu sang version hoặc kiến trúc khác, lấy riêng vài bảng, bản sao cho dev/staging, lớp bảo vệ **thứ hai** bên cạnh backup vật lý.

**Đừng** dựa vào `pg_dump` làm backup duy nhất khi: RPO tính bằng phút (dump chỉ về được mốc dump), database hàng trăm GB (restore hàng giờ), hoặc bạn cần khôi phục cả cluster gồm role và cấu hình.

---

## 4. Backup vật lý: base backup và incremental

### Nó là gì

Base backup là **bản sao từng file** của data directory, được chụp trong khi server vẫn chạy. Vì file thay đổi trong lúc chép, bản chụp tự nó không nhất quán. Thứ biến nó thành nhất quán là **WAL phát sinh trong lúc chụp**: khi khởi động, Postgres phát lại đoạn WAL đó để "là phẳng" các trang bị chép dở.

Nếu `pg_dump` là chép tay cuốn sách, base backup là **photo từng trang**: nhanh, trung thực tuyệt đối, nhưng bản photo chỉ đọc được bằng đúng loại máy đã in ra nó. Hệ quả:

- Restore = chép thư mục về và khởi động. Không xây lại index. Nhanh hơn dump rất nhiều với database lớn.
- Phải **cùng major version** và cùng kiến trúc. Base backup của 17 không khởi động được bằng binary 18.
- Luôn là **cả cluster**: mọi database, role, cấu hình. Không chọn riêng một bảng được.
- Là điểm xuất phát bắt buộc của PITR và của standby.

### Incremental backup (PostgreSQL 17+)

Chụp full hằng ngày một database 2 TB thì tốn cả đĩa lẫn băng thông. Từ PG17, `pg_basebackup --incremental` chỉ chép **các block đã đổi** kể từ một backup trước. Điều kiện: server bật `summarize_wal = on` để một tiến trình nền ghi lại "block nào đã bị đụng" từ WAL.

Một incremental **không tự khởi động được**. Nó như một cuốn sổ chỉ ghi "trang 37 đổi thành thế này", phải ghép với bản full. Công cụ ghép là `pg_combinebackup`. Chuỗi `full → incr1 → incr2` mà mất `incr1` là mất luôn khả năng dựng `incr2`.

**⏸️ THỰC HÀNH 4.1** — full, incremental, ghép, khởi động. Container mới + [khối chuẩn bị](#2-phòng-thí-nghiệm-dùng-một-lần), rồi:

```bash
mk shop
echo "summarize_wal = on" >> "$lab/shop/postgresql.conf"
up shop 5501
psql -X -p 5501 -q -c "CREATE TABLE orders(id bigint PRIMARY KEY, total numeric(12,2));" \
  -c "INSERT INTO orders SELECT g, g * 1000 FROM generate_series(1, 500000) g;"
pg_basebackup -p 5501 -D "$lab/full" -c fast
```

Bản full đã có. Giờ thêm 10.000 đơn (2% dữ liệu) và chụp incremental dựa trên **manifest** của bản full. **Đoán trước:** incremental nặng bao nhiêu phần trăm bản full?

```bash
psql -X -p 5501 -q -c "INSERT INTO orders SELECT g, g * 1000 FROM generate_series(500001, 510000) g;"
pg_basebackup -p 5501 -D "$lab/incr1" -c fast --incremental="$lab/full/backup_manifest"
du -sh "$lab/full" "$lab/incr1"
du -sh "$lab/incr1/pg_wal"
```

→ **Phải thấy:** `full` khoảng **74 MB**, `incr1` khoảng **23 MB**, trong đó `pg_wal` của `incr1` chiếm khoảng **17 MB** (một segment WAL 16 MB và file trạng thái). · **Ý nghĩa:** phần dữ liệu thật của incremental chỉ vài MB. Phần lớn còn lại là WAL bắt buộc để bản chụp nhất quán và các file nhỏ chép nguyên. Với database bé, tiết kiệm không ấn tượng; với 2 TB mà mỗi ngày đổi 3%, đó là khác biệt giữa chép 2 TB và chép 60 GB.

```bash
pg_combinebackup "$lab/full" "$lab/incr1" -o "$lab/combined"
pg_verifybackup "$lab/combined"
up combined 5503
psql -X -p 5503 -c "SELECT count(*), max(id) FROM orders;"
down combined; down shop
```

→ **Phải thấy:** `backup successfully verified`, rồi `510000 | 510000`. · **Ý nghĩa:** bản ghép là một data directory hoàn chỉnh, có đủ 10.000 đơn mới. `pg_verifybackup` đối chiếu từng file với manifest (kích thước, checksum): nó bắt được file thiếu hoặc hỏng, nhưng **không thay được** việc khởi động và truy vấn thử. Chạy cả hai.

### Ba loại backup cạnh nhau

| | `pg_dump` (logic) | Base backup (vật lý) | Incremental (PG17+) |
| --- | --- | --- | --- |
| Đơn vị | Một database | Cả cluster | Cả cluster, chỉ block đổi |
| Restore nhanh? | Chậm: xây lại index | Nhanh: chép file và chạy | Phải ghép trước, rồi như base backup |
| Khác major version | ✅ | ❌ | ❌ |
| Chọn từng bảng | ✅ | ❌ | ❌ |
| Làm nền cho PITR và standby | ❌ | ✅ | ✅ (sau khi ghép) |
| Rủi ro riêng | Snapshot dài chặn VACUUM | Kích thước bằng cả cluster | Mất một mắt xích là gãy cả chuỗi |

### Luật 3-2-1 và câu thần chú

**3** bản sao dữ liệu, trên **2** loại phương tiện khác nhau, **1** bản ở nơi khác (khác region, khác tài khoản cloud). Bản thêm cho thời đại ransomware: ít nhất một bản **không xóa được** trong N ngày (object lock), vì kẻ tấn công lấy được quyền admin thường xóa backup trước tiên.

Ở production, đừng tự viết script ghép `pg_basebackup` với `cp`. Dùng pgBackRest, Barman hoặc WAL-G: chúng lo nén, mã hóa, đẩy lên object storage, xoay vòng và kiểm toàn vẹn (xem [Ở production: đừng tự viết script backup](./02-ops-and-tuning.md#ở-production-đừng-tự-viết-script-backup)). Nhưng không công cụ nào làm thay bạn câu thần chú:

> **Backup chưa restore thử thì chưa phải backup. Nó là một file bạn _hy vọng_ dùng được.**

Lịch tối thiểu: restore thử định kỳ (hằng tháng là mức sàn), vào nơi riêng, chạy truy vấn đối soát, ghi thời gian từng bước như bảng ở [mục 3](#đo-rto-cho-đúng). Tốt hơn nữa: tự động hóa việc đó và báo đỏ khi nó hỏng.

---

## 5. PITR — hiểu cỗ máy thời gian

Bài diễn tập PITR đầy đủ sáu bước, có bấm giờ, nằm ở [Vận hành và tuning, Bài 6 — Diễn tập PITR](./02-ops-and-tuning.md#bài-6--diễn-tập-pitr--bài-chốt-của-l4). **Làm bài đó trước.** Mục này không lặp lại nó; mục này giải thích **những gì bạn đã bấm** và những thứ sẽ cắn bạn ở production.

### Cỗ máy gồm ba bộ phận

```
 base backup (02:00)      WAL archive: 000..01, 000..02, 000..03, ...           sự cố (10:01)
 ───────●──────────────────────────────────────────────────────────────────────────✖──────▶
        │ chép về, tạo recovery.signal                                       ▲
        └──── restore_command kéo từng segment về, phát lại ─────────────────┘
                                                              recovery_target_* : dừng ở đây
```

1. **Điểm xuất phát:** một base backup.
2. **Băng ghi hình:** chuỗi segment WAL liên tục từ lúc base backup bắt đầu tới mốc đích. Thiếu **một** segment ở giữa là băng đứt, mọi thứ sau chỗ đứt không tới được.
3. **Nút dừng:** `recovery_target_*` nói "tua tới đây thì dừng".

File `recovery.signal` trong data directory bảo Postgres: "đừng khởi động như bình thường, hãy vào chế độ khôi phục từ archive". `restore_command` là lệnh Postgres gọi để xin từng segment, ngược chiều với `archive_command`.

### Các kiểu nút dừng

| Tham số | Dừng ở | Dùng khi |
| --- | --- | --- |
| `recovery_target_time` | Một thời điểm | Biết giờ xảy ra sự cố. Phổ biến nhất |
| `recovery_target_lsn` | Một vị trí WAL | Đã tìm được LSN chính xác của giao dịch hỏng (ví dụ bằng `pg_waldump`) |
| `recovery_target_xid` | Một transaction ID | Biết XID của giao dịch hỏng |
| `recovery_target_name` | Một **điểm đánh dấu** tạo bằng `pg_create_restore_point()` | Trước mọi thao tác rủi ro: migration lớn, script sửa dữ liệu |
| `recovery_target = 'immediate'` | Ngay khi bản backup vừa nhất quán | Chỉ cần dựng lại bản backup, không tua thêm |

Hai tham số đi kèm quan trọng:

- `recovery_target_inclusive` (mặc định `on`): có phát lại **chính** giao dịch ở mốc đích không. Với `recovery_target_xid` trỏ vào giao dịch hỏng, bạn muốn `off`.
- `recovery_target_action`: tới đích thì làm gì. `pause` (mặc định khi bật hot standby): dừng lại ở chế độ chỉ đọc cho bạn **kiểm tra trước khi quyết**; `promote`: thành server ghi được ngay; `shutdown`: tắt máy.

`pause` là bạn thân của người trực ca: tua tới đích, nhìn dữ liệu, thấy chưa đúng thì **tắt đi chỉnh mốc rồi chạy lại** từ base backup. Một khi đã `promote` thì không tua tiếp được nữa.

### archive_command an toàn: bốn điều kiện

Postgres tin tuyệt đối vào **mã thoát** của `archive_command`. Trả 0 nghĩa là "đã cất an toàn", và từ đó segment trong `pg_wal` được phép tái chế. Một lệnh nói dối là một cuốn băng bị cắt mà không ai biết. Lệnh trong Bài 6 trông dài dòng vì nó thỏa cả bốn điều kiện:

```
if test -f "$archive/%f"; then cmp -s "%p" "$archive/%f";
else cp "%p" "$archive/%f.tmp" && mv "$archive/%f.tmp" "$archive/%f"; fi
```

(Đoạn trên là trích lược để đọc, `$archive` đứng thay cho đường dẫn thật; không dán vào `postgresql.conf` nguyên trạng.)

| Điều kiện | Vì sao | Phần nào trong lệnh lo việc đó |
| --- | --- | --- |
| **Trả lỗi khi lỗi** | Báo 0 khi chưa cất xong = WAL bị xóa mà archive không có | Chuỗi `&&`, không có `; echo ok` hay `|| true` ở cuối |
| **Không ghi đè** | Hai cluster (ví dụ bản PITR quên tắt archive) ghi trùng tên segment sẽ đè mất băng gốc | `test -f` rồi `cmp`: trùng tên mà khác nội dung thì báo lỗi |
| **Nguyên tử** | Chết giữa chừng để lại file dở mang tên thật, lần sau tưởng đã có | Chép vào `.tmp` rồi `mv` (đổi tên là nguyên tử trên cùng filesystem) |
| **Bền** | Chép xong nằm trong cache OS, mất điện là mất | Lệnh này **chưa** lo: `cp` không fsync. Công cụ thật (pgBackRest, WAL-G) lo phần này, và đẩy ra khỏi máy |

Từ PG15 còn có `archive_library` (module archive viết bằng C, nhanh hơn gọi shell mỗi segment). Các công cụ backup lớn đều có chế độ riêng; tự viết lệnh shell chỉ để học.

**⏸️ THỰC HÀNH 5.1** — archive hỏng thì DB **không chết**. Nó chết từ từ. Container mới + khối chuẩn bị, rồi dựng cluster với đúng lệnh archive của Bài 6 nhưng **cố tình chưa tạo** thư mục archive, mô phỏng bucket S3 bị thu hồi quyền ghi:

```bash
mk shop
cat >> "$lab/shop/postgresql.conf" <<CONF
archive_mode = on
archive_command = 'if test -f "$lab/archive/%f"; then cmp -s "%p" "$lab/archive/%f"; else cp "%p" "$lab/archive/%f.tmp" && mv "$lab/archive/%f.tmp" "$lab/archive/%f"; fi'
CONF
up shop 5501
psql -X -p 5501 -q -c "CREATE TABLE orders(id bigint PRIMARY KEY, status text);" \
  -c "INSERT INTO orders SELECT g, 'paid' FROM generate_series(1, 1000000) g;" -c "CHECKPOINT;"
sleep 2
psql -X -p 5501 -c "SELECT archived_count, failed_count, last_failed_wal FROM pg_stat_archiver;"
ls "$lab/shop/pg_wal/archive_status/" | grep -c ready
du -sh "$lab/shop/pg_wal"
grep -m1 "archive command failed" "$lab/shop.log"
```

→ **Phải thấy:** `archived_count = 0`, `failed_count` vài lần và tăng dần, `last_failed_wal = 000000010000000000000001`; khoảng **8 file `.ready`** đang xếp hàng; `pg_wal` khoảng **145 MB**; log có `archive command failed with exit code 1`. · **Ý nghĩa:** ứng dụng vẫn ghi bình thường, không ai thấy lỗi. Nhưng Postgres **không được xóa** một segment chưa archive thành công, nên `pg_wal` cứ phình. Để vài ngày là đầy đĩa, và đầy đĩa `pg_wal` thì primary **dừng hẳn**. Archive hỏng là quả bom hẹn giờ có đồng hồ đếm bằng GB.

Sửa "quyền S3":

```bash
mkdir "$lab/archive"
for i in $(seq 1 90); do
  n="$(psql -X -p 5501 -qAt -c "SELECT archived_count FROM pg_stat_archiver;")"
  [ "$n" -gt 0 ] && { echo "archiver chạy lại sau ~${i}s"; break; }
  sleep 1
done
sleep 3
psql -X -p 5501 -c "SELECT archived_count, failed_count, last_archived_wal FROM pg_stat_archiver;"
ls "$lab/shop/pg_wal/archive_status/" | grep -c ready
```

→ **Phải thấy:** sau vài giây (có khi tới khoảng một phút: archiver thử 3 lần rồi nghỉ một lúc trước vòng sau), `archived_count = 8`, `last_archived_wal = ...08`, và số `.ready` về **0**. · **Ý nghĩa:** hàng đợi tự xả khi đích sống lại, không cần restart. Hai chỉ số phải có cảnh báo: **`failed_count` tăng** và **tuổi của `last_archived_time`** vượt vài lần `archive_timeout`. Đừng chờ `pg_wal` co lại để xác nhận: segment đã archive được **tái sử dụng** chứ không xóa ngay, nên dung lượng thư mục có thể đứng yên.

Giữ nguyên container, làm tiếp 5.2.

**⏸️ THỰC HÀNH 5.2** — điểm đánh dấu, dừng để kiểm, và timeline. Bối cảnh: bạn sắp chạy một "migration hoàn tiền hàng loạt". Người cẩn thận đặt cột mốc trước.

```bash
pg_basebackup -p 5501 -D "$lab/base" -c fast
psql -X -p 5501 -q -c "INSERT INTO orders SELECT g, 'paid' FROM generate_series(1000001, 1000500) g;"
psql -X -p 5501 -c "SELECT pg_create_restore_point('truoc_migration');"
psql -X -p 5501 -q -c "UPDATE orders SET status = 'refunded';"
seg="$(psql -X -p 5501 -qAt -c "SELECT pg_walfile_name(pg_current_wal_lsn());")"
psql -X -p 5501 -qAt -c "SELECT pg_switch_wal();" >/dev/null
for i in $(seq 1 60); do [ -f "$lab/archive/$seg" ] && break; sleep 1; done
ls "$lab/archive/$seg"
```

Migration "hoàn tiền" **mọi** đơn. Sai to. Khôi phục về cột mốc, nhưng dừng lại để kiểm trước khi quyết:

```bash
cp -a "$lab/base" "$lab/pitr"
cat >> "$lab/pitr/postgresql.conf" <<CONF
restore_command = 'cp "$lab/archive/%f" "%p"'
recovery_target_name = 'truoc_migration'
recovery_target_action = 'pause'
CONF
touch "$lab/pitr/recovery.signal"
up pitr 5502
for i in $(seq 1 30); do
  s="$(psql -X -p 5502 -qAt -c "SELECT pg_get_wal_replay_pause_state();")"
  [ "$s" = paused ] && break; sleep 1
done
psql -X -p 5502 -c "SELECT pg_is_in_recovery(), pg_get_wal_replay_pause_state();" \
  -c "SELECT status, count(*) FROM orders GROUP BY status;"
psql -X -p 5502 -c "INSERT INTO orders VALUES (9999999, 'test');"
```

→ **Phải thấy:** `t | paused`, rồi `paid | 1000500` (đủ 500 đơn thêm sau base backup, không có hàng `refunded`), rồi `ERROR:  cannot execute INSERT in a read-only transaction`. · **Ý nghĩa:** bạn đang đứng **tại** cột mốc, trong trạng thái chỉ đọc. Đây là lúc cho người nghiệp vụ nhìn dữ liệu. Nếu mốc sai, `down pitr`, xóa thư mục, chỉnh mốc, làm lại: không tốn gì ngoài thời gian.

Dữ liệu đúng rồi. Nhả phanh:

```bash
psql -X -p 5502 -c "SELECT pg_wal_replay_resume();"
sleep 2
psql -X -p 5502 -c "SELECT pg_is_in_recovery(), timeline_id FROM pg_control_checkpoint();"
cat "$lab/pitr/pg_wal/00000002.history"
grep -E "recovery stopping|pausing|selected new timeline" "$lab/pitr.log"
down pitr; down shop
```

→ **Phải thấy:** `f | 2`; file history có đúng một dòng dạng `1	0/B012FA8	at restore point "truoc_migration"` (LSN trên máy bạn sẽ khác); log có `recovery stopping at restore point "truoc_migration"`, `pausing at the end of recovery`, `selected new timeline ID: 2`. · **Ý nghĩa:** server không còn ở "dòng thời gian 1" nữa. Xem ngay dưới đây.

### Timeline: đa vũ trụ của WAL

Sau khi promote ở cột mốc, server bắt đầu ghi WAL **mới**. Nhưng archive vẫn còn WAL **cũ** của dòng thời gian gốc, phía sau cột mốc: những WAL chứa câu `UPDATE` hoàn tiền. Cùng một vị trí LSN giờ có hai "lịch sử". Nếu cả hai cùng tên file, cái sau đè cái trước và archive thành mớ hỗn độn.

Postgres giải quyết bằng **timeline**: mỗi lần kết thúc recovery và promote, nó mở một nhánh mới với số lớn hơn. Tên segment WAL bắt đầu bằng số timeline (`00000002...` khác `00000001...`), và file `00000002.history` ghi lại "nhánh 2 tách khỏi nhánh 1 tại LSN này, vì lý do này". Giống phim du hành thời gian: quay về quá khứ và thay đổi thì bạn sống trong vũ trụ song song, vũ trụ cũ vẫn tồn tại trong archive.

Hệ quả thực tế:

- Một bản khôi phục **phải** dùng archive riêng hoặc được phép ghi chung archive nhờ tên khác timeline, nhưng tuyệt đối không được ghi đè segment của timeline cũ. Điều kiện "không ghi đè" của `archive_command` tồn tại vì thế.
- `recovery_target_timeline` mặc định là `latest`: khi khôi phục lần sau, Postgres đi theo nhánh **mới nhất** có trong archive. Muốn quay về một điểm trên nhánh cũ (ví dụ lần PITR đầu chọn sai mốc), bạn phải chỉ rõ timeline.
- Promote một standby trong failover ([mục 8](#8-failover-split-brain-và-pg_rewind)) cũng tạo timeline mới. Cùng một cơ chế.

### RPO của PITR không phải là archive_timeout

Bài 6 kết thúc bằng câu hỏi "vì sao thời gian chuyển segment chưa phải là giới hạn RPO". Câu trả lời: RPO là **commit cuối cùng nằm an toàn ở nơi sống sót sau sự cố**. Nếu cả máy primary cháy, thứ còn lại là archive ngoài máy. `archive_timeout = 60` chỉ hứa segment được **đóng** tối đa mỗi phút khi có hoạt động; còn phải cộng thời gian `archive_command` chép xong lên storage. Archive đang hỏng như 5.1 mà không ai biết thì RPO thực tế là **từ lúc nó bắt đầu hỏng**. Muốn RPO gần 0 khi mất máy, bạn cần thêm streaming tới một nơi khác (`pg_receivewal` hoặc standby đồng bộ), đó là chủ đề mục 6.

---

## 6. Streaming replication và synchronous_commit

### Cách nó chạy

Standby kết nối tới primary như một client đặc biệt. Ở primary, tiến trình **walsender** đẩy WAL ngay khi nó được ghi; ở standby, **walreceiver** nhận, ghi xuống đĩa, và tiến trình **startup** phát lại. Không chờ segment đầy, không qua archive. Độ trễ thường tính bằng mili-giây.

Theo dõi một gói WAL như theo dõi một kiện hàng của shop. Bốn cột LSN trong `pg_stat_replication` là bốn mốc trên vận đơn:

| Cột | Kiện hàng | Ý nghĩa | Mất nếu standby sập ở đây? |
| --- | --- | --- | --- |
| `sent_lsn` | Đã rời kho primary | walsender đã gửi tới đây | Có thể mất (đang trên đường) |
| `write_lsn` | Đã tới kho standby | standby đã `write()` vào OS | Mất nếu **máy** standby mất điện |
| `flush_lsn` | Đã cất vào kho chống cháy | standby đã fsync xuống đĩa | Không mất |
| `replay_lsn` | Đã bày lên kệ | standby đã phát lại, query trên standby **thấy** dữ liệu | Không mất |

Hai câu hỏi khác nhau, hai cột khác nhau: "nếu failover bây giờ, **mất bao nhiêu**?" nhìn `flush_lsn`. "Người đọc ở replica có thấy **dữ liệu cũ** không?" nhìn `replay_lsn`.

**⏸️ THỰC HÀNH 6.1** — dựng cặp primary/standby. Container mới + khối chuẩn bị:

```bash
mk pri
up pri 5501
psql -X -p 5501 -q -c "CREATE TABLE orders(id bigint PRIMARY KEY, total numeric(12,2));"
pg_basebackup -p 5501 -D "$lab/rep" -X stream -R -C -S rep_slot
echo "cluster_name = 'replica1'" >> "$lab/rep/postgresql.conf"
up rep 5502
psql -X -p 5501 -q -c "INSERT INTO orders VALUES (101, 250000);"
sleep 1
psql -X -p 5501 -x -c "SELECT application_name, state, sync_state, sent_lsn, write_lsn, flush_lsn, replay_lsn FROM pg_stat_replication;"
psql -X -p 5502 -c "SELECT pg_is_in_recovery(), count(*) FROM orders;"
```

Ba cờ của `pg_basebackup` làm hết việc nặng: `-R` ghi `primary_conninfo` và tạo `standby.signal` (khởi động là thành standby), `-C -S rep_slot` tạo replication slot tên `rep_slot` (để dành cho mục 7). `cluster_name` trở thành `application_name` mà primary nhìn thấy.

→ **Phải thấy:** `application_name = replica1`, `state = streaming`, `sync_state = async`, và **bốn LSN bằng nhau** (dạng `0/3004B60`). Trên standby: `t | 1`. · **Ý nghĩa:** khi rảnh, kiện hàng đã tới kệ. Bốn cột bằng nhau là trạng thái lý tưởng; chênh lệch giữa chúng mới là chỗ đáng xem.

**⏸️ THỰC HÀNH 6.2** — cố tình làm standby "bày hàng" chậm. `pg_wal_replay_pause()` dừng phát lại nhưng **vẫn nhận** WAL, giống một query dài trên standby đang chặn replay. **Đoán trước:** cột nào sẽ tụt lại?

```bash
psql -X -p 5502 -c "SELECT pg_wal_replay_pause();"
psql -X -p 5501 -q -c "INSERT INTO orders SELECT g, 99000 FROM generate_series(1000, 50999) g;"
sleep 1
psql -X -p 5501 -c "SELECT pg_size_pretty(pg_wal_lsn_diff(sent_lsn, flush_lsn))  AS chua_cat_kho,
                           pg_size_pretty(pg_wal_lsn_diff(sent_lsn, replay_lsn)) AS chua_len_ke,
                           replay_lag
                    FROM pg_stat_replication;"
psql -X -p 5502 -c "SELECT count(*) FROM orders;"
psql -X -p 5502 -c "SELECT pg_wal_replay_resume();"
sleep 1
psql -X -p 5502 -c "SELECT count(*) FROM orders;"
```

→ **Phải thấy:** `chua_cat_kho = 0 bytes`, `chua_len_ke` khoảng **vài MB** (máy kiểm chứng: 6761 kB), và `replay_lag` là một con số **rất nhỏ** (vài chục mili-giây). Standby vẫn đếm được **1** đơn; sau `resume` thì **50001**. · **Ý nghĩa:** hai bài học.

1. Standby này đã cất đủ WAL vào kho: failover ngay bây giờ **không mất gì** (RPO 0), chỉ tốn thêm thời gian phát lại. Nhưng người đọc ở replica đang thấy dữ liệu cũ 50.000 đơn.
2. `replay_lag` nói dối một cách rất lịch sự. Các cột `*_lag` chỉ được đo lại khi standby **báo vị trí mới**; replay đứng yên thì không có mẫu mới, con số đứng yên ở giá trị đẹp cuối cùng. **Tin LSN, nghi ngờ đồng hồ.** Mục [Theo dõi lag](./02-ops-and-tuning.md#theo-dõi-lag) ở module trước có cái bẫy anh em: lag tính bằng `pg_last_xact_replay_timestamp()` tăng mãi khi primary rảnh.

### synchronous_commit: commit chờ tới mốc nào

Mặc định replication là **bất đồng bộ**: primary báo commit cho app ngay khi WAL nằm trên đĩa của **chính nó**. Primary cháy trước khi gửi xong thì những commit cuối cùng chỉ còn trong ký ức của app. Muốn primary chờ standby, đặt `synchronous_standby_names`, rồi `synchronous_commit` quyết định chờ tới mốc nào trên vận đơn:

| `synchronous_commit` | Commit trả về khi | Mất gì nếu primary cháy | Giá |
| --- | --- | --- | --- |
| `off` | Chưa cần flush cả ở primary | Vài trăm ms giao dịch cuối (không hỏng dữ liệu, chỉ mất) | Nhanh nhất |
| `local` | Đã flush ở primary | Những gì chưa gửi sang standby | Như async |
| `remote_write` | Standby đã **write** | Mất nếu primary cháy **và** máy standby mất điện cùng lúc | Thêm một vòng mạng |
| `on` (mặc định) | Standby đã **flush** | Không mất | Vòng mạng + fsync ở standby |
| `remote_apply` | Standby đã **replay** | Không mất, và đọc ở standby thấy ngay | Chậm nhất; replay chậm là commit chậm |

Khi `synchronous_standby_names` rỗng, ba mức `remote_*` và `on` đều cư xử như `local`. Quan trọng hơn: `synchronous_commit` đặt được **cho từng transaction** (`SET LOCAL synchronous_commit = ...`). Thanh toán dùng `on`, log lượt xem sản phẩm dùng `off`, cùng một database.

**⏸️ THỰC HÀNH 6.3** — cái giá đầu tiên của đồng bộ: standby chết thì **ghi treo**. Tiếp tục container của 6.2:

```bash
psql -X -p 5501 -c "ALTER SYSTEM SET synchronous_standby_names = 'replica1';" -c "SELECT pg_reload_conf();"
sleep 1
psql -X -p 5501 -c "SELECT application_name, sync_state FROM pg_stat_replication;"
down rep
psql -X -p 5501 -c "INSERT INTO orders VALUES (102, 180000);" &
sleep 3
psql -X -p 5501 -c "SELECT pid, wait_event_type, wait_event, left(query, 40) AS query
                    FROM pg_stat_activity WHERE wait_event = 'SyncRep';"
```

→ **Phải thấy:** `sync_state = sync`; sau khi standby dừng, lệnh `INSERT` chạy nền **không trả về**, và `pg_stat_activity` cho thấy nó đang chờ `IPC | SyncRep`. · **Ý nghĩa:** primary đã ghi xong đơn 102 xuống đĩa của nó, nhưng **hứa** với app là chỉ báo commit khi `replica1` đã cất kho. Standby mất thì lời hứa không giữ được, và mọi checkout của Black Friday xếp hàng chờ. Một standby đồng bộ duy nhất biến "mất replica" thành "mất khả năng ghi".

**Đoán trước:** hủy câu lệnh đang chờ thì đơn 102 có tồn tại không?

```bash
psql -X -p 5501 -qAt -c "SELECT pg_cancel_backend(pid) FROM pg_stat_activity WHERE wait_event = 'SyncRep';"
wait
psql -X -p 5501 -c "SELECT * FROM orders WHERE id = 102;"
```

→ **Phải thấy:** `WARNING:  canceling wait for synchronous replication due to user request` kèm `DETAIL:  The transaction has already committed locally, but might not have been replicated to the standby.`, rồi `t` (lệnh hủy đã gửi) và `INSERT 0 1` từ lệnh chạy nền, và đơn 102 **có** trong bảng. · **Ý nghĩa:** commit không rút lại được. "Hủy" chỉ là thôi chờ. Đây là lý do một app nhận lỗi timeout lúc commit **không được** giả định giao dịch đã thất bại: nó có thể đã commit. Xử lý bằng idempotency key (xem [Tích hợp Node.js](../7-application/01-nodejs-integration.md)), không phải bằng "thử lại cho chắc".

Cách thoát trong thực tế: hoặc có **hai** standby với `synchronous_standby_names = 'ANY 1 (replica1, replica2)'` (quorum: chỉ cần một trong hai xác nhận), hoặc để công cụ HA tự gỡ đồng bộ khi standby mất, chấp nhận RPO > 0 trong lúc đó.

**⏸️ THỰC HÀNH 6.4** — `on` và `remote_apply` khác nhau đúng ở cột `replay_lsn`. Khởi động lại standby, dừng replay, và commit ở hai mức:

```bash
up rep 5502
sleep 1
psql -X -p 5502 -c "SELECT pg_wal_replay_pause();"
psql -X -p 5501 -c "SET synchronous_commit = on;" -c "INSERT INTO orders VALUES (103, 1);"
timeout 4 psql -X -p 5501 -c "SET synchronous_commit = remote_apply;" -c "INSERT INTO orders VALUES (104, 1);"
echo "psql thoát với mã $?"
psql -X -p 5502 -c "SELECT pg_wal_replay_resume();"
sleep 1
psql -X -p 5502 -c "SELECT id FROM orders WHERE id BETWEEN 102 AND 999 ORDER BY id;"
down rep; down pri
```

→ **Phải thấy:** đơn 103 với `on` trả `INSERT 0 1` **ngay**; đơn 104 với `remote_apply` treo cho tới khi `timeout` giết `psql` sau 4 giây, `psql thoát với mã 124`. Sau khi replay chạy lại, standby có đủ **102, 103, 104**. · **Ý nghĩa:** `on` chỉ cần standby cất kho, không cần bày lên kệ, nên replay dừng cũng không ảnh hưởng. `remote_apply` chờ bày lên kệ, nên một query dài trên standby có thể làm **checkout trên primary** chậm theo. Và lần thứ hai trong module: client chết giữa lúc chờ, nhưng đơn 104 vẫn được commit.

### Async hay sync?

| | Bất đồng bộ | Đồng bộ (`on`) |
| --- | --- | --- |
| RPO khi mất primary | Vài ms đến vài giây giao dịch cuối | 0 với các giao dịch đã báo commit |
| Độ trễ commit | Chỉ fsync local | Thêm một vòng mạng tới standby + fsync ở đó |
| Standby chết | Không ảnh hưởng ghi | Ghi **treo**, trừ khi có quorum hoặc HA gỡ đồng bộ |
| Standby ở region khác | Thoải mái | Mỗi commit chịu độ trễ liên region |
| Hợp với | Đa số web app, read replica | Tiền, tồn kho, nơi mất một commit đã báo thành công là không chấp nhận được |

---

## 7. Replication slot — cái neo giữ WAL

### Vì sao có slot

Không có slot, primary xóa WAL cũ theo nhịp checkpoint, không quan tâm standby đã nhận chưa. Standby mất mạng 2 tiếng quay lại thì WAL nó cần đã bị tái chế: `requested WAL segment ... has already been removed`, phải dựng lại standby từ đầu.

Replication slot là lời hứa của primary: **"tôi sẽ giữ mọi WAL từ vị trí `restart_lsn` của bạn trở đi, cho tới khi bạn xác nhận đã nhận"**. Rất tốt cho một standby đi vắng một lúc. Rất tệ cho một standby **không bao giờ quay lại**, vì primary vẫn giữ lời hứa với người đã khuất. Slot giống cái neo: tàu đi rồi mà neo còn thả, thì cả bến bị kéo lệch.

Logical slot (mục 9) còn giữ thêm `catalog_xmin`, và standby bật `hot_standby_feedback` qua slot thì giữ `xmin`: cả hai chặn VACUUM y như transaction dài ở [MVCC](../3-engine-internals/01-mvcc.md#8-transaction-dài--kẻ-thù-thầm-lặng). Một slot bỏ quên vừa ăn đĩa vừa gây bloat.

**⏸️ THỰC HÀNH 7.1** — slot ma ăn đĩa. Container mới + khối chuẩn bị. Ta đặt `max_wal_size` nhỏ để checkpoint dọn WAL thường xuyên, rồi tạo một slot cho "replica đã bị xóa mà quên dọn slot". **Đoán trước:** sau ba đợt ghi, `pg_wal` lớn bao nhiêu?

```bash
mk pri
echo "max_wal_size = 64MB" >> "$lab/pri/postgresql.conf"
up pri 5501
psql -X -p 5501 -c "SELECT pg_create_physical_replication_slot('replica_da_xoa', true);"
psql -X -p 5501 -q -c "CREATE TABLE events(id bigint, payload text);"
for round in 1 2 3; do
  psql -X -p 5501 -q -c "INSERT INTO events SELECT g, repeat('x', 200) FROM generate_series(1, 300000) g;" -c "CHECKPOINT;"
  du -sh "$lab/pri/pg_wal" | cut -f1
done
psql -X -p 5501 -c "SELECT slot_name, active, wal_status, restart_lsn,
  pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS dang_giu
  FROM pg_replication_slots;"
```

→ **Phải thấy:** `pg_wal` tăng đều theo từng đợt, khoảng **97M → 177M → 257M**, dù `max_wal_size` chỉ 64MB và vừa `CHECKPOINT`. Slot có `active = f`, `wal_status = extended`, `restart_lsn` **đứng yên** ở giá trị lúc tạo, `dang_giu` khoảng **234 MB**. · **Ý nghĩa:** `max_wal_size` không phải giới hạn cứng: slot thắng. Không có ai tiêu thụ slot, nên mỗi byte WAL từ giờ tới khi slot bị xóa đều được giữ lại. Trên production ghi 30 MB WAL mỗi phút, đó là 43 GB mỗi ngày.

**⏸️ THỰC HÀNH 7.2** — đặt trần. `max_slot_wal_keep_size` (mặc định `-1`, không giới hạn) cho phép primary **bỏ rơi** slot khi nó giữ quá mức:

```bash
psql -X -p 5501 -c "ALTER SYSTEM SET max_slot_wal_keep_size = '100MB';" -c "SELECT pg_reload_conf();"
psql -X -p 5501 -q -c "INSERT INTO events SELECT g, repeat('x', 200) FROM generate_series(1, 100000) g;" \
  -c "CHECKPOINT;" -c "CHECKPOINT;"
psql -X -p 5501 -c "SELECT slot_name, wal_status, restart_lsn, invalidation_reason FROM pg_replication_slots;"
du -sh "$lab/pri/pg_wal" | cut -f1
psql -X -p 5501 -c "SELECT pg_drop_replication_slot('replica_da_xoa');"
down pri
```

→ **Phải thấy:** `wal_status = lost`, `restart_lsn` rỗng, `invalidation_reason = wal_removed`; `pg_wal` về khoảng **65M**. · **Ý nghĩa:** đây là đánh đổi rõ ràng: **đĩa primary sống, standby tương ứng chết** (phải dựng lại). Với hầu hết hệ thống, đó là đánh đổi đúng: primary sập vì đầy đĩa kéo theo cả sàn, còn dựng lại một standby chỉ tốn thời gian của bạn.

Ba lớp phòng thủ, từ nhẹ tới nặng:

1. **Cảnh báo** trên `pg_replication_slots`: slot `active = f` quá N phút, hoặc `pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)` vượt ngưỡng. Cột `safe_wal_size` cho biết còn bao nhiêu byte trước khi slot bị bỏ rơi.
2. **Trần**: `max_slot_wal_keep_size` đặt theo dung lượng đĩa bạn chịu được mất.
3. **Hết hạn theo thời gian** (PG18): `idle_replication_slot_timeout` vô hiệu hóa slot không hoạt động quá lâu. Mặc định `0`, tức tắt.

Và một thói quen: khi xóa một replica hay một subscriber, **dòng đầu tiên trong runbook là xóa slot của nó**.

---

## 8. Failover, split-brain và pg_rewind

### Năm bước failover

1. **Xác nhận** primary chết thật, không phải mạng chập chờn giữa bạn và nó.
2. **Fencing**: bảo đảm primary cũ **không thể** nhận ghi nữa, kể cả nếu nó sống lại.
3. **Promote** standby có `flush_lsn` xa nhất.
4. **Chuyển hướng** app: DNS, virtual IP, cấu hình pooler, hoặc connection string nhiều host với `target_session_attrs=read-write`.
5. **Dựng lại** primary cũ thành standby của primary mới.

Bước 2 là bước người ta hay bỏ qua nhất, vì lúc sự cố ai cũng vội bấm promote. Và đó là cách bạn có hai primary.

**⏸️ THỰC HÀNH 8.1** — failover không fencing. Container mới + khối chuẩn bị:

```bash
mk a
up a 5501
psql -X -p 5501 -q -c "CREATE TABLE orders(id int PRIMARY KEY, note text);" \
  -c "INSERT INTO orders VALUES (101, 'trước sự cố');"
pg_basebackup -p 5501 -D "$lab/b" -X stream -R
up b 5502
sleep 1
psql -X -p 5502 -c "SELECT pg_is_in_recovery(), count(*) FROM orders;"
```

`a` là primary, `b` là standby (`t | 1`). Giờ `a` "chết", ta promote `b`, app bắt đầu ghi vào `b`. Rồi `a`, sau khi kỹ sư hạ tầng khởi động lại máy, **sống lại** với cấu hình cũ, và một instance app chưa đổi cấu hình vẫn trỏ vào nó:

```bash
down a
pg_ctl -D "$lab/b" -w promote
psql -X -p 5502 -c "INSERT INTO orders VALUES (102, 'ghi vào B sau failover');"
up a 5501
psql -X -p 5501 -c "INSERT INTO orders VALUES (103, 'ghi vào A cũ - split brain');"
psql -X -p 5501 -c "SELECT pg_is_in_recovery() AS a_recovery, string_agg(id::text, ',' ORDER BY id) FROM orders;"
psql -X -p 5502 -c "SELECT pg_is_in_recovery() AS b_recovery, string_agg(id::text, ',' ORDER BY id) FROM orders;"
```

→ **Phải thấy:** `server promoted`; `a` trả `f | 101,103`, `b` trả `f | 101,102`. · **Ý nghĩa:** **hai primary, hai lịch sử**. Khách A đặt đơn 103 trên `a`, khách B đặt đơn 102 trên `b`, cả hai nhận "đặt hàng thành công". Không có lệnh nào tự hợp nhất hai lịch sử này. Tệ hơn trong đời thật: cả hai bên cùng sinh `id` từ sequence, nên đơn 103 trên `a` và một đơn 103 tương lai trên `b` là **hai đơn khác nhau cùng một số**. Đó là split-brain, và nó là sự cố tốn kém nhất trong module này vì phải dọn **bằng tay, bằng nghiệp vụ**.

### Fencing: "bắn con ngựa kia trước"

Fencing là bảo đảm, **trước** khi promote, rằng primary cũ không nhận ghi được nữa. Các cách, từ mạnh tới yếu:

- **STONITH** ("Shoot The Other Node In The Head"): tắt nguồn máy cũ qua IPMI hoặc API của cloud (stop instance). Thô bạo nhưng chắc chắn.
- **Cắt đường vào**: gỡ virtual IP, đổi security group, rút máy khỏi load balancer, để app không thể tới được nó.
- **Tự fencing**: công cụ HA như Patroni giữ một "khóa leader" trong etcd/Consul có thời hạn. Node không gia hạn được khóa (vì mất mạng tới DCS) **tự** hạ mình xuống chỉ đọc, có watchdog để reboot nếu chính Postgres treo.

Ở production, đừng failover bằng tay theo kiểu thí nghiệm này. Dùng Patroni (hoặc dịch vụ managed). Thí nghiệm tồn tại để bạn hiểu công cụ đó đang bảo vệ bạn khỏi điều gì.

**⏸️ THỰC HÀNH 8.2** — dọn hiện trường bằng `pg_rewind`. `a` đã đi lệch khỏi `b`. Cách thô: xóa `a`, `pg_basebackup` lại từ đầu, chép cả cluster. Cách gọn: `pg_rewind` chỉ chép **những block đã khác nhau** từ điểm tách nhánh. Nhưng trước khi tua, **cứu chứng cứ**: đơn 103 là đơn thật của khách thật.

```bash
psql -X -p 5501 -c "COPY (SELECT * FROM orders WHERE id = 103) TO STDOUT;" > "$lab/chi_co_o_a.tsv"
down a
pg_rewind -D "$lab/a" --source-server="host=$lab port=5502 user=postgres dbname=postgres" -R --progress
up a 5501
sleep 1
psql -X -p 5501 -c "SELECT pg_is_in_recovery(), string_agg(id::text, ',' ORDER BY id) FROM orders;"
psql -X -p 5502 -c "SELECT state FROM pg_stat_replication;" -c "SELECT timeline_id FROM pg_control_checkpoint();"
cat "$lab/chi_co_o_a.tsv"
down a; down b
```

→ **Phải thấy:** `pg_rewind` in `servers diverged at WAL location 0/30000A0 on timeline 1`, `need to copy 51 MB (total source directory size is 70 MB)` (số MB tùy máy), rồi `Done!`. Sau khi khởi động, `a` trả `t | 101,102`: **đã là standby**, có đơn 102 của `b`, và **đơn 103 biến mất**. `b` thấy một standby `streaming`, đang ở timeline **2**. File chứng cứ còn dòng `103	ghi vào A cũ - split brain`. · **Ý nghĩa:** `pg_rewind` không hợp nhất gì cả: nó **chọn một lịch sử** và xóa lịch sử kia. Mọi giao dịch trên primary cũ sau điểm tách nhánh bị vứt. Đó là lý do bước cứu chứng cứ đứng trước, và lý do fencing đáng giá hơn mọi công cụ dọn dẹp.

Điều kiện để `pg_rewind` chạy được:

- Cluster đích (primary cũ) đã **tắt sạch** (`-m fast` là sạch; crash thì khởi động rồi tắt lại một lần).
- Đích bật `wal_log_hints = on` **hoặc** có data checksums. PG18 bật checksums mặc định khi `initdb`, nên thí nghiệm này chạy thẳng; cluster cũ hơn khởi tạo không có checksums thì phải bật `wal_log_hints` **từ trước** sự cố.
- WAL của đích từ điểm tách nhánh còn đủ (nếu không, `--restore-target-wal` để lấy từ archive).

---

## 9. Logical replication

### Vật lý so với logic

Streaming replication ở mục 6 gửi **thay đổi byte trên trang**: "trang 1234 của file 16384, offset 88, ghi các byte này". Nhanh và trung thực, nhưng chỉ đọc được bởi một cluster giống hệt về version và bố cục file.

Logical replication **giải mã** WAL thành thay đổi ở mức hàng: "bảng `products`, thêm hàng `(1001, 'Áo mới', 199000)`". Bên nhận chỉ cần có một bảng **tên và cột** khớp. Vì vậy nó chạy được giữa các major version, chỉ chép một vài bảng, hoặc gom dữ liệu từ nhiều nguồn về một nơi.

Hai khái niệm:

- **Publication** (ở nguồn): danh sách bảng được phát. `CREATE PUBLICATION ... FOR TABLE a, b` hoặc `FOR ALL TABLES`.
- **Subscription** (ở đích): đăng ký nhận. Khi tạo, nó (1) tạo một **logical slot** ở nguồn, (2) chép toàn bộ dữ liệu hiện có (initial sync), (3) nhận thay đổi liên tục.

Nguồn phải có `wal_level = logical` (mặc định là `replica`, đổi phải **restart**).

**⏸️ THỰC HÀNH 9.1** — chuyển `products` và `cart_events` sang cluster mới. Container mới + khối chuẩn bị:

```bash
mk old
echo "wal_level = logical" >> "$lab/old/postgresql.conf"
mk new
up old 5501; up new 5502
psql -X -p 5501 -q \
  -c "CREATE TABLE products(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, name text NOT NULL, price numeric(12,2));" \
  -c "CREATE TABLE cart_events(customer_id bigint, sku_id bigint, action text, at timestamptz DEFAULT now());" \
  -c "INSERT INTO products(name, price) SELECT 'Sản phẩm ' || g, 10000 * g FROM generate_series(1, 1000) g;" \
  -c "INSERT INTO cart_events(customer_id, sku_id, action) SELECT g % 50, g, 'add' FROM generate_series(1, 300) g;" \
  -c "CREATE PUBLICATION shop_pub FOR TABLE products, cart_events;"
pg_dump -p 5501 --schema-only --no-publications | psql -X -q -p 5502 >/dev/null
psql -X -p 5502 -c "CREATE SUBSCRIPTION shop_sub CONNECTION 'host=$lab port=5501 dbname=postgres user=postgres' PUBLICATION shop_pub;"
sleep 2
psql -X -p 5502 -c "SELECT (SELECT count(*) FROM products) AS products, (SELECT count(*) FROM cart_events) AS cart_events;"
psql -X -p 5502 -c "SELECT srrelid::regclass, srsubstate FROM pg_subscription_rel;"
```

Logical replication **không chép schema**, nên ta tự chép bằng `pg_dump --schema-only`. `cart_events` cố tình không có khóa chính: bảng log kiểu này rất hay gặp.

→ **Phải thấy:** `NOTICE:  created replication slot "shop_sub" on publisher`, đích có `1000 | 300`, và cả hai bảng ở trạng thái `r` (ready: chép xong, đang nhận thay đổi). · **Ý nghĩa:** slot ở nguồn chính là loại neo của mục 7: subscription bỏ đi mà không `DROP SUBSCRIPTION` là nguồn bắt đầu giữ WAL.

**⏸️ THỰC HÀNH 9.2** — bẫy thứ nhất: replica identity. **Đoán trước:** ba lệnh dưới đây chạy ở **nguồn**, lệnh nào lỗi?

```bash
psql -X -p 5501 -c "INSERT INTO products(name, price) VALUES ('Áo mới', 199000);"
psql -X -p 5501 -c "UPDATE products SET price = price * 0.9 WHERE id <= 10;"
psql -X -p 5501 -c "DELETE FROM cart_events WHERE customer_id = 7;"
```

→ **Phải thấy:** `INSERT 0 1`, `UPDATE 10`, rồi `ERROR:  cannot delete from table "cart_events" because it does not have a replica identity and publishes deletes` kèm `HINT:  To enable deleting from the table, set REPLICA IDENTITY using ALTER TABLE.` · **Ý nghĩa:** lỗi xảy ra ở **nguồn**, tức là production của bạn. Để gửi "xóa hàng X" sang đích, Postgres cần biết **X là hàng nào**: mặc định là khóa chính. Không có khóa chính thì không có cách nhận diện, và Postgres thà chặn `DELETE` còn hơn gửi đi một thay đổi mơ hồ. Bật publication cho một bảng không có khóa chính là có thể làm **chết một tính năng đang chạy**.

Sửa và đối soát:

```bash
psql -X -p 5501 -c "ALTER TABLE cart_events REPLICA IDENTITY FULL;" -c "DELETE FROM cart_events WHERE customer_id = 7;"
sleep 1
for port in 5501 5502; do
  psql -X -p $port -qAt -c "SELECT $port AS cong, (SELECT count(*) FROM products), (SELECT sum(price) FROM products), (SELECT count(*) FROM cart_events);"
done
```

→ **Phải thấy:** `DELETE 6`, và hai dòng đối soát giống hệt nhau ngoài số cổng: `1001|5005144000.00|294`. · **Ý nghĩa:** `REPLICA IDENTITY FULL` gửi **toàn bộ hàng cũ** làm định danh, và bên nhận phải tìm hàng khớp mọi cột: không có index phù hợp thì mỗi `UPDATE`/`DELETE` là một lần quét bảng ở đích. Đúng để chữa cháy, sai làm giải pháp lâu dài. Giải pháp tốt: thêm khóa chính, hoặc `REPLICA IDENTITY USING INDEX` trên một unique index có cột `NOT NULL`. Và đối soát bằng **số đếm + tổng tiền**, không chỉ số đếm.

**⏸️ THỰC HÀNH 9.3** — bẫy thứ hai: DDL không được chép. Một dev thêm cột `weight_g` ở nguồn như mọi migration bình thường:

```bash
psql -X -p 5501 -c "ALTER TABLE products ADD COLUMN weight_g int;" \
  -c "INSERT INTO products(name, price, weight_g) VALUES ('Giày', 850000, 900);"
sleep 3
psql -X -p 5502 -c "SELECT subname, apply_error_count FROM pg_stat_subscription_stats;"
grep -m1 "ERROR" "$lab/new.log"
```

→ **Phải thấy:** `apply_error_count` lớn hơn 0 và tăng dần; log đích có `ERROR:  logical replication target relation "public.products" is missing replicated column: "weight_g"`. · **Ý nghĩa:** nguồn chạy bình thường, nhưng replication **đã kẹt**: mọi thay đổi sau đó (của **mọi** bảng trong subscription) xếp hàng sau giao dịch không áp được. Slot ở nguồn giữ WAL từ đó. Kẹt vài ngày thì quay lại mục 7.

Thứ tự đúng khi đang chạy logical replication: **thêm cột ở đích trước, rồi mới ở nguồn** (xóa cột thì ngược lại). Sửa ngay bây giờ:

```bash
psql -X -p 5502 -c "ALTER TABLE products ADD COLUMN weight_g int;"
sleep 6
psql -X -p 5502 -c "SELECT id, name, weight_g FROM products ORDER BY id DESC LIMIT 2;"
```

→ **Phải thấy:** sau vài giây (worker thử lại theo chu kỳ), đích có `1002 | Giày | 900`. · **Ý nghĩa:** không mất gì, chỉ trễ. Logical replication đáng tin chính vì nó **dừng** thay vì đoán.

**⏸️ THỰC HÀNH 9.4** — bẫy thứ ba: sequence. Đến ngày chuyển writer sang cluster mới. **Đoán trước:** đơn đầu tiên ở cluster mới nhận `id` bao nhiêu?

```bash
psql -X -p 5502 -c "INSERT INTO products(name, price) VALUES ('Sản phẩm đầu tiên trên cụm mới', 1);"
psql -X -p 5502 -qAt -c "SELECT 'đích:  ' || last_value FROM products_id_seq;"
psql -X -p 5501 -qAt -c "SELECT 'nguồn: ' || last_value FROM products_id_seq;"
```

→ **Phải thấy:** `ERROR:  duplicate key value violates unique constraint "products_pkey"` với `Key (id)=(1) already exists.`; sequence ở đích `1`, ở nguồn `1002`. · **Ý nghĩa:** hàng được chép, nhưng **giá trị sequence thì không**: sequence ở đích vẫn đứng ở vạch xuất phát. Đến PG18, bạn phải tự đặt lại trước khi chuyển writer. PG19 thêm `CREATE PUBLICATION ... FOR ALL SEQUENCES` và `ALTER SUBSCRIPTION ... REFRESH SEQUENCES`, nhưng vẫn cần một bước chủ động trong runbook.

```bash
psql -X -p 5502 -c "SELECT setval('products_id_seq', (SELECT max(id) FROM products) + 1000);"
psql -X -p 5502 -c "INSERT INTO products(name, price) VALUES ('Sản phẩm đầu tiên trên cụm mới', 1) RETURNING id;"
psql -X -p 5502 -c "DROP SUBSCRIPTION shop_sub;"
psql -X -p 5501 -qAt -c "SELECT 'slot còn lại ở nguồn: ' || count(*) FROM pg_replication_slots;"
down new; down old
```

→ **Phải thấy:** `setval = 2002`, đơn mới nhận `id = 2003`; `DROP SUBSCRIPTION` in `NOTICE:  dropped replication slot "shop_sub" on publisher`; nguồn còn **0** slot. · **Ý nghĩa:** cộng thêm một khoảng đệm (ở đây 1000) thay vì lấy đúng `max(id)`: nếu nguồn còn lỡ nhận vài đơn trong lúc chuyển, chúng không đụng số với đơn mới. Và `DROP SUBSCRIPTION` dọn luôn slot ở nguồn: đó là cách **đúng** để kết thúc, khác với xóa container đích rồi quên.

### Nâng major version bằng logical replication

| Cách | Downtime | Khi nào chọn |
| --- | --- | --- |
| Dump/restore | Bằng thời gian dump + restore | DB nhỏ, chịu được dừng |
| `pg_upgrade` (`--link` hoặc copy) | Vài phút, không phụ thuộc nhiều vào kích thước với `--link` | Cùng máy hoặc cùng storage, mặc định hợp lý cho đa số |
| Logical replication | Vài giây đến vài phút lúc cắt chuyển | DB lớn, downtime gần 0, hoặc đổi luôn hạ tầng |

Runbook logical gồm: dựng cluster mới, chép schema, tạo subscription, chờ đồng bộ, theo dõi độ trễ và đối soát; tới giờ cắt: **dừng ghi ở nguồn**, chờ `latest_end_lsn` của subscription bắt kịp `pg_current_wal_lsn()` nguồn, đồng bộ sequence, đối soát lần cuối, chuyển endpoint, rồi dọn subscription và slot. Bước nâng cấp thật được diễn tập ở [Bốn bài trực ca, mục Nâng phiên bản](./04-production-drills.md#4-1100--nâng-phiên-bản-mà-không-đốt-cầu); bài 6 cuối module là phiên bản thu nhỏ chạy được.

Từ PG17 còn có `pg_createsubscriber`: biến một **physical standby** sẵn có thành logical subscriber, khỏi phải chép dữ liệu ban đầu qua initial sync, rất đáng cân nhắc cho database lớn.

### Những gì logical replication không chép (và một thứ có chép)

| Không chép | Hậu quả | Đối phó |
| --- | --- | --- |
| DDL | Replication kẹt khi cột lệch ([9.3](#9-logical-replication)) | Đổi schema ở đích trước, có quy trình migration hai phía |
| Giá trị sequence | Trùng khóa khi chuyển writer ([9.4](#9-logical-replication)) | `setval` có đệm trong runbook |
| Large object (`pg_largeobject`) | Mất dữ liệu đính kèm | Đừng dùng large object, hoặc chép riêng |
| `TRUNCATE` | **Có** chép (từ PG11), dễ bất ngờ theo chiều ngược lại | Biết trước khi bật publication |
| Role, quyền, cấu hình | Đích thiếu quyền | `pg_dumpall --globals-only` |

---

## 10. Bản đồ chọn công cụ

| Sự cố hoặc nhu cầu | Công cụ chính | RPO điển hình | RTO điển hình | Bẫy hay gặp |
| --- | --- | --- | --- | --- |
| `UPDATE`/`DELETE` sai | PITR sang **nơi riêng**, vá lại có chọn lọc | Tới giây trước lỗi | Phút đến giờ | Khôi phục đè lên production làm mất cả đơn hợp lệ sau lỗi |
| Mất máy primary | Promote standby | 0 (sync) hoặc vài giây (async) | Giây đến phút | Không fencing → split-brain |
| Mất cả region | Standby/backup ở region khác | Theo độ trễ liên region | Phút đến giờ | Chưa diễn tập DNS và app ở region kia |
| Lấy lại một bảng, gửi dev bản sao | `pg_dump` | Lúc dump | Phút | Quên role, quên `--exit-on-error` |
| Nâng major version | `pg_upgrade` hoặc logical replication | 0 | Phút hoặc giây | Sequence, DDL, extension |
| Ransomware xóa cả backup | Bản backup bất biến ở tài khoản khác | Theo lịch bản đó | Giờ | Backup chung quyền admin với production |

Câu chốt của cả module:

> **Replica cứu máy. Backup cứu trí. Diễn tập cứu bạn.**

---

## Bài tập

Làm trên container dùng một lần. Đáp số để tự chấm, đừng mở trước khi viết ra câu trả lời của mình.

### Bài 1 — RTO/RPO của một buổi sáng tồi tệ ⭐

Hệ thống: base backup lúc 02:00 hằng ngày, WAL archive liên tục lên S3, `archive_timeout = 60`. Lúc **14:32:10** một script chạy `UPDATE products SET price = 0`. Đội phát hiện lúc **14:45**. Đo được: tải base backup từ S3 mất 20 phút, phát lại WAL từ 02:00 tới 14:32 mất 25 phút, kiểm tra 10 phút.

1. Nếu khôi phục **đè lên production** về 14:32:09, RTO tính từ lúc phát hiện là bao nhiêu? Mất những dữ liệu gì?
2. Đề xuất cách khôi phục làm mất ít dữ liệu hơn. Đánh đổi là gì?

<details><summary>Đáp án</summary>

1. 20 + 25 + 10 = **55 phút** kỹ thuật, cộng thời gian ra quyết định và chuyển app. Mất: không chỉ lỗi, mà **mọi đơn hợp lệ từ 14:32:10 tới lúc dừng ghi** (khoảng 13 phút đơn Black Friday). PITR đè lên production là quay ngược **cả thế giới**, không phải chỉ câu lệnh sai.
2. Khôi phục sang **server riêng** về 14:32:09 (dùng `recovery_target_action = 'pause'` để kiểm), rồi chỉ chép lại cột `price` từ bản khôi phục sang production (`UPDATE ... FROM` qua `postgres_fdw` hoặc `COPY` ra rồi nạp vào bảng tạm). Production chạy tiếp trong lúc đó (có thể khóa tính năng đặt hàng hoặc bật chế độ bảo trì cho bảng giá). Đánh đổi: phức tạp hơn, phải xử lý các giá **được sửa hợp lệ** sau 14:32:10. Giảm thời gian tải 20 phút bằng cách giữ base backup gần (đĩa local hoặc cùng region), và giảm 25 phút phát lại bằng base backup/incremental dày hơn.

</details>

### Bài 2 — Đọc vận đơn ⭐

Lúc 10:02 primary chết. Lần đọc `pg_stat_replication` cuối cùng (một phút trước đó) cho thấy, với `pg_current_wal_lsn() = 0/5A000000`:

| replica | sent_lsn | flush_lsn | replay_lsn |
| --- | --- | --- | --- |
| r1 | 0/5A000000 | 0/5A000000 | 0/40000000 |
| r2 | 0/52000000 | 0/52000000 | 0/52000000 |

1. Mỗi replica tụt bao nhiêu byte so với primary ở cột flush, cột replay?
2. Dashboard "replica lag" của bạn chỉ vẽ `replay_lsn`. Nó khuyên promote replica nào? Bạn chọn replica nào, vì sao?
3. Đoán nguyên nhân tụt hậu của từng replica.

<details><summary>Đáp án</summary>

1. r1: flush tụt **0**, replay tụt `0x5A000000 − 0x40000000 = 0x1A000000` = **416 MB**. r2: flush và replay cùng tụt `0x5A000000 − 0x52000000 = 0x08000000` = **128 MB**.
2. Dashboard khuyên r2 (replay gần hơn). **Chọn r1**: nó đã cất kho mọi WAL, promote nó **không mất dữ liệu**, chỉ phải chờ phát lại 416 MB (RTO dài hơn một chút). Promote r2 mất 128 MB WAL giao dịch đã commit. Failover chọn theo flush/receive, không theo replay.
3. r1 nhận đủ mà phát lại chậm: một query dài trên r1 chặn replay (xung đột recovery, `max_standby_streaming_delay`), hoặc replay bị pause, hoặc đĩa r1 chậm. r2 chậm từ khâu **nhận**: mạng tới r2 hẹp, r2 ở region xa, hoặc walsender bị nghẽn.

</details>

### Bài 3 — Bắt lỗi archive_command ⭐⭐

Một đồng nghiệp đề xuất:

```
archive_command = 'cp %p /mnt/backup/wal/%f; echo "archived %f"'
```

`/mnt/backup` là một đĩa gắn vào **chính máy primary**. Tìm ít nhất bốn vấn đề và viết lại.

<details><summary>Đáp án</summary>

1. `; echo` làm lệnh **luôn trả 0**: `cp` lỗi (đĩa đầy, mất mount) vẫn báo thành công, Postgres tái chế segment, archive thủng mà không ai biết. Đây là lỗi chí mạng nhất.
2. **Ghi đè** không kiểm: một bản PITR hay một cluster clone quên tắt archive sẽ đè segment cùng tên của primary.
3. **Không nguyên tử**: chết giữa `cp` để lại file dở mang tên thật.
4. **Không bền**: `cp` không fsync.
5. **Cùng máy**: mất máy primary là mất archive. Vi phạm 3-2-1, và RPO khi mất máy là "mọi thứ từ base backup cuối cùng ra khỏi máy".

Viết lại tối thiểu: dùng dạng kiểm-tồn-tại + `.tmp` + `mv` của [Bài 6](./02-ops-and-tuning.md#bài-6--diễn-tập-pitr--bài-chốt-của-l4), đích nằm ngoài máy. Tốt hơn: `archive_command` của pgBackRest hoặc WAL-G, có fsync, kiểm tra, đẩy lên object storage.

</details>

### Bài 4 — Bao lâu thì slot ma làm sập primary? ⭐⭐

Primary còn trống 200 GB trên phân vùng chứa `pg_wal`. Tốc độ sinh WAL trung bình 30 MB/phút, giờ cao điểm 120 MB/phút. Một replica bị xóa lúc 18:00 thứ Sáu, slot của nó còn đó, `max_slot_wal_keep_size = -1`.

1. Theo tốc độ trung bình, primary đầy đĩa sau bao lâu?
2. Đặt `max_slot_wal_keep_size` bao nhiêu và cảnh báo gì?

<details><summary>Đáp án</summary>

1. 200 × 1024 / 30 ≈ 6.827 phút ≈ **114 giờ ≈ 4,7 ngày**: khoảng sáng thứ Tư. Nếu có flash sale ở mức 120 MB/phút thì chỉ còn khoảng **28 giờ**: tối thứ Bảy, đúng lúc không ai trực. Cuối tuần là lúc slot ma ra tay.
2. Đặt trần **nhỏ hơn hẳn** dung lượng trống, chừa chỗ cho WAL thường và tăng trưởng, ví dụ 50–100 GB (bằng khoảng nửa ngày đến một ngày WAL ở tốc độ trung bình, đủ để một replica mất mạng tạm thời kịp quay lại). Cảnh báo: slot `active = f` quá 15–30 phút; `pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)` vượt một ngưỡng; `wal_status` khác `reserved`; `safe_wal_size` sắp về 0. Và runbook xóa replica có dòng `pg_drop_replication_slot`.

</details>

### Bài 5 — Hậu split-brain ⭐⭐

Sau [THỰC HÀNH 8.2](#8-failover-split-brain-và-pg_rewind), bạn có file chứng cứ với đơn `103` chỉ tồn tại trên primary cũ. Đơn đó là đơn thật, khách đã thanh toán.

1. Có nên `INSERT` thẳng dòng đó vào primary mới không? Rủi ro gì?
2. Viết ba bước xử lý, theo hướng nghiệp vụ, không chỉ kỹ thuật.

<details><summary>Đáp án</summary>

1. Không nên chèn mù. Primary mới có sequence riêng: nó có thể **đã cấp** id 103 cho một đơn khác (hoặc sẽ cấp), nên chèn thẳng là trùng khóa hoặc tệ hơn, ghép nhầm `order_items` của hai đơn. Ngoài ra tồn kho trên primary mới không biết đơn 103 đã giữ hàng.
2. (a) Lấy **toàn bộ** giao dịch chỉ có ở primary cũ (không chỉ bảng `orders`: cả `order_items`, `payments`, thay đổi tồn kho), trước khi rewind. (b) Đối soát với hệ thống ngoài (cổng thanh toán, email đã gửi) để biết khách nào bị ảnh hưởng. (c) Nhập lại qua **luồng nghiệp vụ** (tạo đơn mới với id mới, tham chiếu mã đơn cũ, trừ tồn kho đúng), báo khách nếu số đơn đổi. Ghi postmortem: vì sao không có fencing.

</details>

### Bài 6 — Nâng cấp 15 lên 18 bằng logical replication ⭐⭐⭐

Lần này hai cluster ở **hai major version khác nhau**, nên cần hai container nối mạng. Đặc tả:

- Container `pg-old` chạy `postgres:15` với `wal_level=logical`; container `pg-new` chạy `postgres:18`; cùng một Docker network riêng.
- Trên `pg-old`: bảng `products` có identity, 5.000 hàng, publication `FOR ALL TABLES`.
- Chép schema sang `pg-new`, tạo subscription, chèn thêm hàng ở nguồn và chứng minh nó tới đích.
- Thực hiện **cắt chuyển**: dừng ghi nguồn, chứng minh đích đã bắt kịp bằng LSN, đồng bộ sequence, ghi một hàng ở đích thành công, dọn subscription và slot.
- Dọn container và network.

Gợi ý: `docker network create`, `docker run -d --name ... --network ... -e POSTGRES_PASSWORD=...`. Đích nối tới nguồn bằng tên container làm `host`. Để "dừng ghi", có thể `ALTER DATABASE postgres SET default_transaction_read_only = on` ở nguồn (phiên mới sẽ chỉ đọc). So `latest_end_lsn` của `pg_stat_subscription` ở đích với `confirmed_flush_lsn` của slot ở nguồn.

<details><summary>Đáp án</summary>

Các lệnh dưới đây đã chạy kiểm từ terminal host (zsh hoặc bash):

```bash
docker network create upg-net
docker run -d --name pg-old --network upg-net -e POSTGRES_PASSWORD=lab postgres:15 -c wal_level=logical
docker run -d --name pg-new --network upg-net -e POSTGRES_PASSWORD=lab postgres:18
sleep 6

docker exec -i pg-old psql -X -U postgres -q <<'SQL'
CREATE TABLE products(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, name text, price numeric(12,2));
INSERT INTO products(name, price) SELECT 'SP ' || g, 1000 * g FROM generate_series(1, 5000) g;
CREATE PUBLICATION upgrade_pub FOR ALL TABLES;
SQL
docker exec pg-old pg_dump -U postgres --schema-only --no-publications \
  | docker exec -i pg-new psql -X -q -U postgres >/dev/null
docker exec pg-new psql -X -U postgres -c "CREATE SUBSCRIPTION upgrade_sub
  CONNECTION 'host=pg-old user=postgres password=lab dbname=postgres' PUBLICATION upgrade_pub;"
sleep 3
docker exec pg-old psql -X -U postgres -c "INSERT INTO products(name, price) VALUES ('mới', 1);"
sleep 1
docker exec pg-new psql -X -U postgres -c "SELECT count(*), max(id) FROM products;"
```

Kỳ vọng `5001 | 5001` ở `pg-new` (PostgreSQL 18). Cắt chuyển:

```bash
docker exec pg-old psql -X -U postgres -c "ALTER DATABASE postgres SET default_transaction_read_only = on;"
docker exec pg-old psql -X -U postgres -c "SELECT slot_name, confirmed_flush_lsn, pg_current_wal_lsn() FROM pg_replication_slots;"
docker exec pg-new psql -X -U postgres -c "SELECT received_lsn, latest_end_lsn FROM pg_stat_subscription;"
docker exec pg-new psql -X -U postgres -c "SELECT setval('products_id_seq', (SELECT max(id) FROM products) + 1000);" \
  -c "INSERT INTO products(name, price) VALUES ('đơn đầu tiên trên PG18', 1) RETURNING id;"
docker exec pg-new psql -X -U postgres -c "DROP SUBSCRIPTION upgrade_sub;"
docker rm -f pg-old pg-new && docker network rm upg-net
```

Tự chấm: `confirmed_flush_lsn` ở nguồn bằng `pg_current_wal_lsn()` và bằng `latest_end_lsn` ở đích (máy kiểm chứng: cả ba cùng dạng `0/15E7xxx`); hàng mới ở đích nhận id `6002`; `DROP SUBSCRIPTION` báo đã xóa slot ở nguồn. Nếu bạn quên `setval`, lệnh `INSERT` ở đích báo trùng khóa `(id)=(1)`, đúng như 9.4.

Lưu ý: `ALTER DATABASE ... SET` chỉ áp cho **phiên mới**; ở production phải ngắt các kết nối đang mở hoặc dừng app trước khi đo LSN, nếu không một phiên cũ vẫn ghi được sau mốc bạn tưởng là cuối cùng.

</details>

### Bài 7 — Mỗi giao dịch một mức bền ⭐

Cluster có một standby đồng bộ. Chọn `synchronous_commit` cho từng giao dịch, và viết lệnh đặt nó **chỉ trong transaction đó**:

1. Ghi nhận thanh toán thành công từ cổng thanh toán.
2. Ghi log "khách xem sản phẩm" (hàng nghìn lần mỗi giây, mất vài trăm dòng không sao).
3. Khách đổi địa chỉ giao hàng, rồi trang tiếp theo đọc từ **replica** để hiển thị.

<details><summary>Đáp án</summary>

Cú pháp: `BEGIN; SET LOCAL synchronous_commit = ...; ...; COMMIT;`

1. `on` (hoặc `remote_apply` nếu sau đó có đọc ở replica). Mất một thanh toán đã báo thành công là không chấp nhận được.
2. `off`. Không chờ cả fsync local, chịu mất vài trăm ms log nếu primary crash, đổi lại commit rất nhanh. Không làm hỏng dữ liệu, chỉ có thể mất những giao dịch cuối.
3. `remote_apply` nếu bắt buộc đọc ở replica: commit chỉ trả về khi replica đã **bày lên kệ**. Rẻ hơn và đơn giản hơn: đọc trang đó từ primary (read-your-writes, xem [Vận hành và tuning, mục Read replica](./02-ops-and-tuning.md#7-read-replica)). `on` **không đủ**, như [THỰC HÀNH 6.4](#6-streaming-replication-và-synchronous_commit) đã cho thấy.

</details>

---

## Tự đánh giá

- [ ] Giải thích được bằng một câu vì sao replica không cứu được câu `UPDATE` thiếu `WHERE`
- [ ] Định nghĩa RPO và RTO, và đã **đo** RTO của `pg_dump`/`pg_restore` trên lab
- [ ] Nói được ba khác biệt giữa `pg_dump` và base backup, và khi nào incremental backup đáng dùng
- [ ] Biết vì sao một incremental mất mắt xích là gãy cả chuỗi, và `pg_verifybackup` kiểm gì, không kiểm gì
- [ ] Kể bốn điều kiện của một `archive_command` an toàn, và nhìn `pg_stat_archiver` biết archive đang hỏng
- [ ] Giải thích timeline và file `.history` cho đồng nghiệp trong 2 phút
- [ ] Chọn được `recovery_target_*` và `recovery_target_action` phù hợp cho một sự cố cho trước
- [ ] Đọc bốn cột `sent/write/flush/replay_lsn` và chọn đúng replica để promote
- [ ] Nêu được mức `synchronous_commit` nào chờ tới đâu, và vì sao timeout lúc commit không có nghĩa là giao dịch thất bại
- [ ] Đã tận mắt thấy slot ma giữ WAL, và biết ba lớp phòng thủ
- [ ] Đã tự gây split-brain, giải thích được fencing và việc `pg_rewind` **vứt** dữ liệu gì
- [ ] Đã dựng logical replication và gặp đủ ba bẫy: replica identity, DDL, sequence
- [ ] Viết được runbook cắt chuyển nâng major version bằng logical replication

---

**Tiếp theo:** [Bốn bài trực ca PostgreSQL](./04-production-drills.md): ghép monitoring, nâng cấp, quyền tối thiểu và điều tra sự cố vào một ca trực hoàn chỉnh.

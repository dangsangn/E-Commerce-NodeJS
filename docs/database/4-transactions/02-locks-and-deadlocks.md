# 02 — Lock và deadlock: ai chặn ai, ai chờ ai

> **14h00 thứ Sáu, hai ngày trước flash sale.** Bạn deploy một migration nhỏ xíu: `ALTER TABLE inventories ADD COLUMN note text`. Lệnh này chỉ sửa catalog, chạy mất vài mili giây. Bảy giây sau, Grafana đỏ rực: p99 của API checkout nhảy từ 80 ms lên 30 giây, connection pool cạn, Slack nổ thông báo.
>
> Thủ phạm không phải migration của bạn. Thủ phạm là một bạn phân tích dữ liệu đã mở DBeaver từ trưa, gõ `BEGIN; SELECT ... FROM inventories`, rồi đi ăn cơm. Transaction của bạn ấy **không làm gì cả**, nhưng nó giữ một cái khóa nhẹ nhất trên đời. Migration của bạn xếp hàng sau cái khóa đó. Và mọi `SELECT` của khách hàng xếp hàng **sau migration của bạn**.
>
> Cùng tuần đó, log production mỗi đêm có vài chục dòng `ERROR: deadlock detected`, đúng lúc khách mua combo "áo + quần". Không ai biết đọc nó.

Module [Transaction và Concurrency](./01-transactions-and-concurrency.md) đã dạy bạn **dùng** khóa: atomic `UPDATE`, `SELECT FOR UPDATE`, `SKIP LOCKED`, isolation level, `withRetry`. Module này dạy bạn **nhìn thấy** khóa: chúng nằm ở đâu, ai chặn ai, vì sao một lệnh vô hại làm treo cả hệ thống, và đọc một vụ deadlock như đọc biên bản tai nạn.

**Sau bài này bạn làm được:**

- Nói ngay một lệnh (`CREATE INDEX`, `ALTER TABLE`, `VACUUM`...) lấy khóa bảng mức nào và chặn những ai, không cần tra tài liệu.
- Giải thích vì sao FK dùng `FOR KEY SHARE`, và vì sao đổi một cột `UNIQUE` lại bị chặn bởi một lệnh `INSERT` ở bảng khác.
- Tự tái hiện sự cố "một ALTER làm kẹt mọi SELECT" và chặn nó bằng `lock_timeout`.
- Đọc log deadlock thật, tìm ra **root blocker** bằng `pg_locks` + `pg_blocking_pids`, và biết kill ai, không kill ai.
- Thiết kế đường ghi không deadlock: thứ tự khóa toàn cục, khóa sớm đúng mức, transaction ngắn, retry `40P01`/`40001` có jitter.

**Điều kiện:** xong [Transaction và Concurrency](./01-transactions-and-concurrency.md) · [DB thực hành](../labs/01-setup.md) · mở được **ba** cửa sổ `psql`

**Thời lượng:** ~1 tuần

---

## Mục lục

0. [Chuẩn bị phòng thí nghiệm](#0-chuẩn-bị-phòng-thí-nghiệm)
1. [Bức tranh lớn: bốn loại khóa trong một tòa nhà](#1-bức-tranh-lớn-bốn-loại-khóa-trong-một-tòa-nhà)
2. [Table lock: 8 mức, nhớ bằng "ai sợ ai"](#2-table-lock-8-mức-nhớ-bằng-ai-sợ-ai)
3. [Row lock: khóa viết lên chính hàng dữ liệu](#3-row-lock-khóa-viết-lên-chính-hàng-dữ-liệu)
4. [Hàng đợi khóa: một ALTER làm kẹt cả cửa hàng](#4-hàng-đợi-khóa-một-alter-làm-kẹt-cả-cửa-hàng)
5. [lock_timeout và họ hàng nhà timeout](#5-lock_timeout-và-họ-hàng-nhà-timeout)
6. [Predicate lock: camera an ninh của Serializable](#6-predicate-lock-camera-an-ninh-của-serializable)
7. [Advisory lock: phần module trước chưa kể](#7-advisory-lock-phần-module-trước-chưa-kể)
8. [Deadlock: phát hiện, quan sát, đọc biên bản](#8-deadlock-phát-hiện-quan-sát-đọc-biên-bản)
9. [Thiết kế để không deadlock](#9-thiết-kế-để-không-deadlock)
10. [Runbook: hệ thống treo, làm gì trong 5 phút](#10-runbook-hệ-thống-treo-làm-gì-trong-5-phút)
11. [Trade-offs](#11-trade-offs)
12. [Bài tập](#12-bài-tập)
13. [Tự đánh giá](#13-tự-đánh-giá)

---

## 0. Chuẩn bị phòng thí nghiệm

Như mọi module engine, ta thí nghiệm trên **bản sao** để không làm lệch đáp số các track khác:

```sql
DROP TABLE IF EXISTS inv_lab;
CREATE TABLE inv_lab (LIKE inventories);
INSERT INTO inv_lab SELECT * FROM inventories;
ALTER TABLE inv_lab ADD PRIMARY KEY (sku_id);
VACUUM ANALYZE inv_lab;
```

Mở ba cửa sổ `psql`, đặt tên bằng `SET application_name = 'A';` (rồi `'B'`, `'C'`) để nhận ra nhau trong `pg_stat_activity`, và bật `\timing on` ở cả ba. Trong module này, **thời gian chờ là dữ liệu**.

> **Quy ước bảng nhịp:** đọc từ trên xuống, mỗi dòng một nhịp. Chỉ gõ nhịp sau khi lệnh nhịp trước đã xong **hoặc** đang treo rõ ràng.

---

## 1. Bức tranh lớn: bốn loại khóa trong một tòa nhà

Hình dung database là một **tòa chung cư**:

| Trong tòa nhà | Trong PostgreSQL | Nằm ở đâu | Chặn ai |
| --- | --- | --- | --- |
| Thẻ ra vào cổng tòa nhà | **Table lock** (8 mức) | Bảng khóa trong shared memory, thấy trong `pg_locks` | Lệnh khác trên **cả bảng** |
| Ổ khóa trên cửa từng căn hộ | **Row lock** (4 mức) | **Ghi ngay trên hàng** (`xmax` của tuple), không nằm trong RAM | Người muốn khóa/sửa **đúng hàng đó** |
| Sổ đặt chỗ ở quầy lễ tân | **Advisory lock** | Bảng khóa trong shared memory | Chỉ những ai **tự nguyện** hỏi cùng một con số |
| Camera an ninh | **Predicate lock** (`SIReadLock`) | Bảng riêng của Serializable | **Không chặn ai**, chỉ ghi hình rồi phạt sau |

Ba luật nền, đúng cho mọi loại trừ một ngoại lệ có ghi chú:

1. **Khóa giữ tới hết transaction.** Không có "nhả khóa sớm" cho table lock và row lock. `COMMIT` hoặc `ROLLBACK` mới thả. (Ngoại lệ: advisory lock dạng session sống theo connection.)
2. **Đọc thường không lấy row lock.** Nhờ MVCC, `SELECT` không khóa hàng nào; nó chỉ lấy table lock nhẹ nhất. Đây là [luật vàng của MVCC](../3-engine-internals/01-mvcc.md#1-overview--bài-toán-người-đọc-và-người-ghi).
3. **Chờ là chuyện bình thường, chờ vòng tròn mới là deadlock.** Hai người tranh một hàng thì một người chờ, xong việc thì đi tiếp. Deadlock chỉ khi A chờ B và B (trực tiếp hay vòng vèo) chờ A.

> **Câu chốt:** table lock là thẻ ra vào, row lock là ổ khóa cửa, advisory lock là sổ hẹn, predicate lock là camera. Ba cái đầu bắt bạn **đứng chờ**; cái cuối bắt bạn **làm lại**.

---

## 2. Table lock: 8 mức, nhớ bằng "ai sợ ai"

### Tên gây lú: chữ ROW trong ROW EXCLUSIVE

Trước khi nhớ bảng, gỡ cái bẫy lớn nhất: **cả 8 mức dưới đây đều là table lock**, kể cả mấy mức có chữ `ROW`. `ROW EXCLUSIVE` không khóa hàng nào; nó là thẻ ra vào mà `INSERT`/`UPDATE`/`DELETE` cầm khi bước vào bảng. Chữ `ROW` chỉ là di tích lịch sử: "tôi vào để sửa vài hàng". Row lock thật nằm ở [mục 3](#3-row-lock-khóa-viết-lên-chính-hàng-dữ-liệu).

### Tám mức, chia bốn nhóm

| # | Mức | Ai lấy (ví dụ thường gặp) | Nhóm |
| :---: | --- | --- | --- |
| 1 | `ACCESS SHARE` | `SELECT` thường | 🟢 Dân thường |
| 2 | `ROW SHARE` | `SELECT ... FOR UPDATE/SHARE` | 🟢 Dân thường |
| 3 | `ROW EXCLUSIVE` | `INSERT`, `UPDATE`, `DELETE`, `MERGE` | 🟢 Dân thường |
| 4 | `SHARE UPDATE EXCLUSIVE` | `VACUUM` thường, `ANALYZE`, `CREATE INDEX CONCURRENTLY`, `ALTER TABLE ... SET (fillfactor)`, `VALIDATE CONSTRAINT` | 🟡 Bảo trì nhẹ |
| 5 | `SHARE` | `CREATE INDEX` thường | 🟠 Đóng băng ghi |
| 6 | `SHARE ROW EXCLUSIVE` | `CREATE TRIGGER`, `ADD FOREIGN KEY` (cả hai bảng) | 🟠 Đóng băng ghi |
| 7 | `EXCLUSIVE` | `REFRESH MATERIALIZED VIEW CONCURRENTLY` | 🔴 Gần như đóng cửa |
| 8 | `ACCESS EXCLUSIVE` | `DROP`, `TRUNCATE`, `VACUUM FULL`, phần lớn `ALTER TABLE`, `REFRESH MATERIALIZED VIEW` | 🔴 Đóng cửa hoàn toàn |

Ma trận xung đột đầy đủ (✗ = hai mức không thể cùng được cấp trên một bảng):

| Đang giữ ↓ / Muốn lấy → | 1 AS | 2 RS | 3 RX | 4 SUX | 5 S | 6 SRX | 7 X | 8 AX |
| --- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| 1 `ACCESS SHARE` | | | | | | | | ✗ |
| 2 `ROW SHARE` | | | | | | | ✗ | ✗ |
| 3 `ROW EXCLUSIVE` | | | | | ✗ | ✗ | ✗ | ✗ |
| 4 `SHARE UPDATE EXCLUSIVE` | | | | ✗ | ✗ | ✗ | ✗ | ✗ |
| 5 `SHARE` | | | ✗ | ✗ | | ✗ | ✗ | ✗ |
| 6 `SHARE ROW EXCLUSIVE` | | | ✗ | ✗ | ✗ | ✗ | ✗ | ✗ |
| 7 `EXCLUSIVE` | | ✗ | ✗ | ✗ | ✗ | ✗ | ✗ | ✗ |
| 8 `ACCESS EXCLUSIVE` | ✗ | ✗ | ✗ | ✗ | ✗ | ✗ | ✗ | ✗ |

Đừng học thuộc 64 ô. Học **ba câu hỏi** mà bạn thật sự gặp ở production, theo góc nhìn của ứng dụng:

> **"Đọc sợ một, khóa hàng sợ hai, ghi sợ bốn."**
>
> - `SELECT` thường chỉ sợ **một** mức: `ACCESS EXCLUSIVE`.
> - `SELECT ... FOR UPDATE` sợ **hai** mức: `EXCLUSIVE`, `ACCESS EXCLUSIVE`.
> - `INSERT`/`UPDATE`/`DELETE` sợ **bốn** mức: `SHARE`, `SHARE ROW EXCLUSIVE`, `EXCLUSIVE`, `ACCESS EXCLUSIVE`, tức mọi thứ từ nhóm 🟠 trở lên.

Và một câu cho đường chéo của ma trận:

> **"Từ mức 4 trở lên, ai cũng kỵ chính mình, trừ SHARE."** Hai `VACUUM` (hay hai `ANALYZE`) không chạy cùng lúc trên một bảng. Hai `CREATE INDEX` thường thì chạy song song được, vì cả hai chỉ cần "đừng ai ghi", không cần "đừng ai khác".

Ba nhóm 🟢 không bao giờ chặn nhau. Đó là lý do hệ thống của bạn chạy được hàng nghìn request song song: mọi request thường đều là "dân thường".

**⏸️ THỰC HÀNH 2.1** — đoán khóa của từng lệnh. Mẫu chạy trong **một** cửa sổ, `ROLLBACK` nên không thay đổi gì:

```sql
BEGIN;
CREATE INDEX ON inv_lab (updated_at);          -- thay dòng này bằng từng lệnh bên dưới
SELECT mode FROM pg_locks
WHERE pid = pg_backend_pid() AND relation = 'inv_lab'::regclass;
ROLLBACK;
```

Trước khi chạy, viết ra giấy mức bạn đoán cho mỗi lệnh:

```sql
SELECT count(*) FROM inv_lab;
SELECT * FROM inv_lab WHERE sku_id = 1 FOR UPDATE;
UPDATE inv_lab SET stock_reserved = stock_reserved WHERE sku_id = 1;
CREATE INDEX ON inv_lab (updated_at);
ALTER TABLE inv_lab ADD COLUMN note text;
ALTER TABLE inv_lab SET (fillfactor = 90);
ANALYZE inv_lab;
ALTER TABLE inv_lab ADD CONSTRAINT inv_lab_sku_fk
  FOREIGN KEY (sku_id) REFERENCES skus (id) NOT VALID;
```

→ **Phải thấy:** lần lượt `AccessShareLock`, `RowShareLock`, `RowExclusiveLock`, `ShareLock`, `AccessExclusiveLock`, `ShareUpdateExclusiveLock`, `ShareUpdateExclusiveLock`, và với FK là **hai dòng** `AccessShareLock` + `ShareRowExclusiveLock`. Một lệnh có thể cầm vài khóa; cái mạnh nhất quyết định nó chặn ai. · **Ý nghĩa:** `ADD COLUMN` nhanh như chớp nhưng cầm khóa mạnh nhất (8). `SET (fillfactor)` nghe đáng sợ nhưng chỉ ở mức 4, không chặn ai đọc hay ghi. **Tốc độ của lệnh và độ mạnh của khóa là hai trục khác nhau.** Đừng suy cái này từ cái kia.

Muốn thấy FK khóa cả bảng cha, thêm `OR relation = 'skus'::regclass` vào điều kiện: `skus` cũng nhận `ShareRowExclusiveLock`. Tức là trong lúc migration thêm FK vào bảng con, **mọi `UPDATE` trên bảng cha bị chặn**.

**⏸️ THỰC HÀNH 2.2** — `CREATE INDEX` đang chạy thì ai còn làm việc được?

| Nhịp | Phiên A | Phiên B |
| --- | --- | --- |
| 1 | `BEGIN;`<br>`CREATE INDEX inv_lab_upd_idx ON inv_lab (updated_at);`<br>(chưa commit: giả lập một lần tạo index đang chạy dở) | |
| 2 | | `SET lock_timeout = '1s';` |
| 3 | | Đoán trước từng lệnh **chạy** hay **timeout**, rồi chạy lần lượt:<br>`SELECT stock_on_hand FROM inv_lab WHERE sku_id = 1;`<br>`SELECT 1 FROM inv_lab WHERE sku_id = 1 FOR UPDATE;`<br>`UPDATE inv_lab SET stock_reserved = stock_reserved WHERE sku_id = 1;`<br>`VACUUM inv_lab;`<br>`BEGIN; CREATE INDEX inv_lab_hand_idx ON inv_lab (stock_on_hand); ROLLBACK;` |
| 4 | `ROLLBACK;` | |

→ **Phải thấy:** `SELECT` trả `198`; `FOR UPDATE` chạy ngay; `UPDATE` và `VACUUM` đều báo `ERROR: canceling statement due to lock timeout` sau đúng 1 giây; `CREATE INDEX` thứ hai **chạy được**. · **Ý nghĩa:** `CREATE INDEX` thường đóng băng **ghi**, không đóng băng **đọc**, kể cả đọc có khóa hàng. Trên `inventories` thật, điều đó nghĩa là khách vẫn xem được tồn kho nhưng **không ai đặt hàng được** trong suốt thời gian tạo index. Đó là lý do ở production bạn dùng `CREATE INDEX CONCURRENTLY` (mức 4, không chặn ghi), như công thức trong module [DDL và migration](../6-operations/01-ddl-and-migrations.md#4-bảy-công-thức-migration-an-toàn).

**Còn `LOCK TABLE` tự viết thì sao?** Gần như **không bao giờ** trong code ứng dụng: mỗi lệnh SQL đã tự lấy đúng mức nó cần, còn `LOCK TABLE ... IN EXCLUSIVE MODE` biến một bảng phục vụ nghìn request song song thành làn đường đơn. Trường hợp hiếm đáng dùng là job bảo trì cần vài trăm mili giây không ai ghi (ví dụ hoán đổi tên hai bảng), và khi đó luôn kèm `lock_timeout` ([mục 5](#5-lock_timeout-và-họ-hàng-nhà-timeout)).

---

## 3. Row lock: khóa viết lên chính hàng dữ liệu

Module trước đã dạy [bốn mức row lock và cách chọn](./01-transactions-and-concurrency.md#6-select-for-update-và-các-biến-thể). Ở đây ta đào ba chuyện module đó chưa nói: ma trận của chúng, chúng nằm ở đâu, và cái bẫy của cột `UNIQUE`.

### Ma trận 4×4: một cái cầu thang

| Đang giữ ↓ / Muốn lấy → | `KEY SHARE` | `SHARE` | `NO KEY UPDATE` | `UPDATE` |
| --- | :---: | :---: | :---: | :---: |
| `FOR KEY SHARE` | | | | ✗ |
| `FOR SHARE` | | | ✗ | ✗ |
| `FOR NO KEY UPDATE` | | ✗ | ✗ | ✗ |
| `FOR UPDATE` | ✗ | ✗ | ✗ | ✗ |

Đây là cầu thang thật sự: mỗi mức mạnh hơn thì sợ thêm một mức. Câu chốt: **"KEY SHARE chỉ sợ FOR UPDATE; FOR UPDATE sợ tất cả."**

Ai tự động lấy mức nào, không cần bạn viết `FOR ...`:

| Lệnh | Row lock trên hàng bị đụng |
| --- | --- |
| `UPDATE` không sửa cột khóa | `FOR NO KEY UPDATE` |
| `UPDATE` sửa cột khóa, hoặc `DELETE` | `FOR UPDATE` |
| `INSERT`/`UPDATE` hàng con có FK | `FOR KEY SHARE` trên **hàng cha** |

### Vì sao FK chọn mức yếu nhất

Khi bạn `INSERT` một sản phẩm vào shop 1, Postgres phải chắc chắn shop 1 **còn tồn tại** cho tới lúc bạn commit. Nó cần chặn đúng hai chuyện: ai đó **xóa** shop 1, hoặc ai đó **đổi khóa** của shop 1 (khiến FK trỏ vào hư không). Nó **không quan tâm** ai đổi tên shop, đổi mô tả, đổi logo.

`FOR KEY SHARE` được thiết kế chính xác cho câu "đừng xóa, đừng đổi khóa, còn lại tùy". Nếu FK dùng mức mạnh hơn, mỗi lần seller thêm sản phẩm sẽ chặn luôn việc shop đổi tên, và một shop đang chạy chương trình nhập hàng loạt sẽ "đóng băng" hồ sơ của chính mình.

"Khóa" ở đây được hiểu theo nghĩa rộng hơn bạn nghĩ: **mọi cột có unique index có thể làm đích của FK**, không chỉ cột mà FK thực sự trỏ tới. Đó là cái bẫy trong thực hành dưới đây.

**⏸️ THỰC HÀNH 3.1** — hai bảng tí hon cho tình huống "seller thêm sản phẩm trong lúc admin sửa shop":

```sql
DROP TABLE IF EXISTS product_lab, shop_lab;
CREATE TABLE shop_lab (
  id   bigint PRIMARY KEY,
  slug text   NOT NULL UNIQUE,
  name text   NOT NULL
);
CREATE TABLE product_lab (
  id      bigint PRIMARY KEY,
  shop_id bigint NOT NULL REFERENCES shop_lab (id),
  title   text   NOT NULL
);
INSERT INTO shop_lab VALUES (1, 'ao-thun-sai-gon', 'Áo Thun Sài Gòn');
CREATE EXTENSION IF NOT EXISTS pgrowlocks;   -- công cụ xem row lock, có sẵn trong contrib
```

| Nhịp | Phiên A (seller) | Phiên B (admin) |
| --- | --- | --- |
| 1 | `BEGIN;`<br>`INSERT INTO product_lab VALUES (100, 1, 'Áo polo');`<br>`SELECT locked_row, modes FROM pgrowlocks('shop_lab');` | |
| 2 | | `SET lock_timeout = '1s';`<br>Đoán trước sáu lệnh, rồi chạy lần lượt:<br>`UPDATE shop_lab SET name = 'Áo Thun SG' WHERE id = 1;`<br>`UPDATE shop_lab SET slug = 'ao-thun-sg' WHERE id = 1;`<br>`DELETE FROM shop_lab WHERE id = 1;`<br>`SELECT id FROM shop_lab WHERE id = 1 FOR SHARE;`<br>`SELECT id FROM shop_lab WHERE id = 1 FOR NO KEY UPDATE;`<br>`SELECT id FROM shop_lab WHERE id = 1 FOR UPDATE;` |
| 3 | `ROLLBACK;` | |

→ **Phải thấy:** ở nhịp 1, `pgrowlocks` cho một dòng với `modes = {"For Key Share"}`: Postgres tự khóa hàng shop dù bạn chỉ `INSERT` vào bảng sản phẩm. Ở nhịp 2: đổi `name` → `UPDATE 1` ngay; đổi `slug` → **timeout**; `DELETE` → **timeout**; `FOR SHARE` và `FOR NO KEY UPDATE` → chạy ngay; `FOR UPDATE` → **timeout**. Mỗi lỗi kèm `CONTEXT: while updating/deleting/locking tuple (...) in relation "shop_lab"`. · **Ý nghĩa:** đổi `slug` bị chặn dù **không FK nào trỏ vào `slug`**. Vì `slug` có `UNIQUE`, Postgres coi nó là "cột khóa", nên `UPDATE` đó lấy `FOR UPDATE`. Hệ quả thực tế: tính năng "shop đổi đường dẫn" sẽ chờ mọi transaction đang thêm sản phẩm vào shop đó.

### Row lock không nằm trong RAM

Đây là chi tiết giải thích vì sao Postgres khóa được hàng triệu hàng mà không hết bộ nhớ: row lock được **ghi vào chính hàng**, ở cột `xmax` mà bạn đã gặp trong [MVCC](../3-engine-internals/01-mvcc.md#3-nhìn-thấy-phiên-bản-xmin-xmax-ctid). Khi nhiều transaction cùng giữ khóa chia sẻ trên một hàng, `xmax` trỏ tới một **MultiXact** (một "nhóm chủ sở hữu") thay vì một XID.

**⏸️ THỰC HÀNH 3.2** — khóa 10.000 hàng rồi đếm khóa trong bộ nhớ:

```sql
BEGIN;
SELECT count(*) FROM (
  SELECT sku_id FROM inv_lab WHERE sku_id <= 10000 FOR NO KEY UPDATE
) t;
SELECT locktype, relation::regclass, mode
FROM pg_locks WHERE pid = pg_backend_pid() ORDER BY locktype, mode;
SELECT xmax = pg_current_xact_id()::xid AS xmax_la_toi, count(*)
FROM inv_lab WHERE sku_id <= 10001 GROUP BY 1;
ROLLBACK;
```

→ **Phải thấy:** đã khóa 10.000 hàng, nhưng `pg_locks` chỉ có **5 dòng**: `RowShareLock` trên `inv_lab` và `inv_lab_pkey`, `AccessShareLock` trên `pg_locks`, một `transactionid ExclusiveLock` và một `virtualxid ExclusiveLock`. Câu cuối cho `t | 10000` và `f | 1` (hàng 10.001 không bị khóa). · **Ý nghĩa:** row lock **không chiếm chỗ** trong bảng khóa chung, nên `pg_locks` không cho bạn thấy ai đang khóa hàng nào. Bạn chỉ thấy row lock trong `pg_locks` khi có người **đang chờ** nó, dưới một hình dạng lạ mà [mục 8](#8-deadlock-phát-hiện-quan-sát-đọc-biên-bản) sẽ giải mã.

Cái giá: khóa hàng là **một lần ghi** (phải sửa `xmax`, sinh WAL, làm page bẩn). `SELECT ... FOR UPDATE` trên 10.000 hàng là 10.000 lần ghi, không phải phép đọc miễn phí.

---

## 4. Hàng đợi khóa: một ALTER làm kẹt cả cửa hàng

### Mental model: quầy thu ngân không cho chen hàng

Mỗi bảng có một **hàng đợi khóa** (lock queue), xếp theo thứ tự đến. Khi bạn xin một khóa, Postgres hỏi hai câu:

1. Khóa tôi xin có xung đột với ai **đang giữ** không?
2. Khóa tôi xin có xung đột với ai **đang đứng chờ trước tôi** không?

Câu thứ hai là chỗ mọi người quên. Hình dung quầy thu ngân siêu thị. Một nhân viên kho đẩy xe hàng tới, cần **đóng quầy** để kiểm két (`ACCESS EXCLUSIVE`). Quầy đang có một khách thanh toán chậm (`ACCESS SHARE` của báo cáo). Nhân viên kho đứng chờ. Bây giờ bạn tới, chỉ mua một chai nước (`SELECT`, `ACCESS SHARE`). Bạn **tương thích** với vị khách đang thanh toán, nhưng bạn **không tương thích** với người đứng trước bạn, người sắp đóng quầy. Postgres không cho bạn chen lên, vì nếu cho, nhân viên kho sẽ chờ mãi khi khách cứ nối đuôi nhau (starvation).

> **Câu chốt:** ở Postgres, **không ai được chen hàng, kể cả người chỉ muốn nhìn.** Một lệnh DDL đang **chờ** nguy hiểm không kém một lệnh DDL đang **chạy**.

**⏸️ THỰC HÀNH 4.1** — tái hiện sự cố 14h00 thứ Sáu. Ba cửa sổ, `\timing on`:

Đặt tên ba phiên đúng như tiêu đề cột trước khi bắt đầu: `SET application_name = 'report';` (phiên A), `'migration'` (B), `'checkout'` (C). Câu quan sát chạy ở cửa sổ thứ tư, để A vẫn đúng là `idle in transaction`.

| Nhịp | Phiên A (`report`) | Phiên B (`migration`) | Phiên C (`checkout`) |
| --- | --- | --- | --- |
| 1 | `BEGIN;`<br>`SELECT count(*) FROM inv_lab;`<br>(rồi đi ăn cơm) | | |
| 2 | | `ALTER TABLE inv_lab ADD COLUMN note text;` → treo | |
| 3 | | | `SELECT stock_on_hand FROM inv_lab WHERE sku_id = 1;` → ??? |
| 4 | | | Đừng đợi. Sang cửa sổ thứ tư chạy câu quan sát bên dưới |
| 5 | `COMMIT;` (ăn xong, quay về) | | |

Câu quan sát ở nhịp 4:

```sql
SELECT application_name AS app, pid, state, wait_event_type AS wtype, wait_event,
       pg_blocking_pids(pid) AS blocked_by
FROM pg_stat_activity
WHERE application_name IN ('report', 'migration', 'checkout')
ORDER BY backend_start;

SELECT a.application_name AS app, l.mode, l.granted
FROM pg_locks l JOIN pg_stat_activity a USING (pid)
WHERE l.relation = 'inv_lab'::regclass
ORDER BY a.backend_start;
```

→ **Phải thấy:** câu `SELECT` một hàng của khách **treo**. Bảng quan sát giống thế này (PID khác trên máy bạn):

```text
    app    | pid  |        state        | wtype  | wait_event | blocked_by
-----------+------+---------------------+--------+------------+------------
 report    | 4074 | idle in transaction | Client | ClientRead | {}
 migration | 4076 | active              | Lock   | relation   | {4074}   ← chờ report
 checkout  | 4078 | active              | Lock   | relation   | {4076}   ← chờ MIGRATION, không phải report!

    app    |        mode         | granted
-----------+---------------------+---------
 report    | AccessShareLock     | t
 migration | AccessExclusiveLock | f
 checkout  | AccessShareLock     | f
```

Sau nhịp 5, cả `ALTER` lẫn `SELECT` chạy xong gần như cùng lúc. Trên máy kiểm chứng, A chần chừ khoảng 7 giây: `ALTER` báo `Time: 6969 ms`, còn câu `SELECT` lấy **một hàng** báo `Time: 5929 ms`. · **Ý nghĩa:** `checkout` bị chặn bởi `migration`, không phải bởi `report`, dù khóa của `checkout` và `report` giống hệt nhau. Ba điều rút ra:

- `report` là **root blocker**: `blocked_by = {}` nhưng có người trỏ tới, và nó **không chạy gì cả** (`idle in transaction`). Transaction quên đóng nguy hiểm vì thế, không chỉ vì [nó chặn VACUUM](../3-engine-internals/01-mvcc.md#8-transaction-dài--kẻ-thù-thầm-lặng).
- `granted = f` là dấu hiệu "đang đứng trong hàng". Đếm số dòng `f` là biết hàng dài cỡ nào.
- `pg_blocking_pids` tính cả người **đứng trước trong hàng** có khóa xung đột, nên nó vẽ đúng chuỗi `checkout → migration → report`.

Trên production, nhịp 3 không phải một câu `SELECT` mà là **mọi** request chạm vào bảng. Pool 20 connection cạn trong vài giây, các request sau chờ connection, rồi timeout ở tầng HTTP. Lệnh `ALTER` 5 ms làm sập checkout trong đúng khoảng thời gian bạn đồng nghiệp ăn cơm.

---

## 5. lock_timeout và họ hàng nhà timeout

### lock_timeout: "chờ quá X thì bỏ cuộc"

`lock_timeout` giới hạn thời gian **một câu lệnh chờ một khóa**. Hết hạn thì câu lệnh bị hủy với SQLSTATE `55P03` (`lock_not_available`), cùng mã với `NOWAIT`. Quan trọng: khi bỏ cuộc, nó **rời khỏi hàng đợi**, nên những người đứng sau được giải phóng.

**⏸️ THỰC HÀNH 5.1** — làm lại thực hành 4.1, nhưng ở nhịp 2 phiên `migration` chạy:

```sql
SET lock_timeout = '2s';
ALTER TABLE inv_lab ADD COLUMN note text;
```

Gõ câu `SELECT` của `checkout` khoảng 1 giây sau `ALTER`. Đoán trước: `checkout` chờ bao lâu?

→ **Phải thấy:** `migration` báo `ERROR: canceling statement due to lock timeout` với `Time: 2001 ms`. `checkout` trả `198` sau khoảng **1 giây** (thời gian còn lại của 2 giây timeout), không còn treo theo A nữa. Bật `\set VERBOSITY verbose` sẽ thấy mã `55P03`. · **Ý nghĩa:** `lock_timeout` biến "sập 7 giây (hay 7 phút)" thành "chậm tối đa 2 giây, rồi migration thử lại sau". **Thời gian khách phải chờ bị chặn trên bởi `lock_timeout` của kẻ đứng trước họ.** Đó là lý do nó là dòng bắt buộc đầu mọi migration.

Nhớ commit hoặc rollback phiên A trước khi đi tiếp.

### Bốn anh em timeout, mỗi người canh một chỗ

| Tham số | Canh cái gì | Hết hạn thì | Mã lỗi | Đặt ở đâu |
| --- | --- | --- | --- | --- |
| `lock_timeout` | Một câu lệnh **chờ khóa** quá lâu | Hủy câu lệnh | `55P03` | `SET` ở đầu migration (2–5 s); `SET LOCAL` cho đường request cần fail nhanh |
| `statement_timeout` | Một câu lệnh **chạy** (kể cả chờ) quá lâu | Hủy câu lệnh | `57014` | Theo role ứng dụng (ví dụ 5–30 s), nới riêng cho job |
| `idle_in_transaction_session_timeout` | Transaction mở mà **không làm gì** | **Cắt connection** | `25P03` | Theo role ứng dụng và role con người: thứ duy nhất chặn được kịch bản "đi ăn cơm" |
| `transaction_timeout` (PG17+) | Cả transaction kéo dài quá lâu | Cắt connection | `25P04` | Lưới an toàn cuối, đặt rộng tay |

Mặc định cả bốn đều **0 (tắt)**: để nguyên mặc định là không có gì ngăn sự cố ở mục 4. (`deadlock_timeout` không thuộc nhóm này: nó là "chờ bao lâu thì đi tìm vòng deadlock", xem [mục 8](#8-deadlock-phát-hiện-quan-sát-đọc-biên-bản).)

**Khi nào KHÔNG đặt `lock_timeout` thấp:** trên đường ghi bình thường của ứng dụng, ví dụ `UPDATE inventories` trong checkout. Ở đó chờ một hàng đang bị khóa là **đúng hành vi**: flash sale thì 200 người tranh một SKU, mỗi người chờ vài chục mili giây là chuyện bình thường. `lock_timeout = '100ms'` ở đây sẽ biến hàng đợi lành mạnh thành một trận mưa lỗi `55P03`. Dùng nó cho chỗ mà **chờ là triệu chứng bệnh**: migration, job bảo trì, endpoint thà báo "thử lại" còn hơn treo.

> **Câu chốt:** `lock_timeout` cho **kẻ mạnh** (DDL, job), `idle_in_transaction_session_timeout` cho **kẻ lười** (transaction bị quên), `statement_timeout` cho **kẻ chậm**. Đặt cả ba.

---

## 6. Predicate lock: camera an ninh của Serializable

### Là gì, vì sao tồn tại

Bạn đã gặp [write skew](./01-transactions-and-concurrency.md#write-skew--hiểu-bằng-ví-dụ): hai transaction đọc cùng một điều kiện, mỗi bên ghi một chỗ khác, kết quả vi phạm bất biến. Row lock không chặn được, vì chẳng ai ghi đè hàng của ai.

Serializable giải bằng **predicate lock** (trong `pg_locks` có `mode = 'SIReadLock'`). Nó là camera: ghi lại "transaction T đã **đọc** vùng dữ liệu này". Khi có người ghi vào vùng đó, Postgres ghi nhận một cạnh "đọc–ghi". Đủ một mẫu nguy hiểm thì một transaction bị hủy với `40001`.

Ba đặc điểm khác hẳn mọi khóa khác:

- **Không bao giờ chặn.** `granted` luôn là `t`. Không ai đứng chờ camera.
- **Sống lâu hơn transaction.** Sau `COMMIT`, `SIReadLock` có thể còn lại cho tới khi mọi transaction Serializable chồng thời gian với nó kết thúc, vì bằng chứng vẫn cần cho các phiên tòa sắp tới.
- **Có độ phân giải**: `tuple` → `page` → `relation`. Khi một transaction đọc quá nhiều, Postgres **gộp** khóa lên mức thô hơn để tiết kiệm bộ nhớ: quá 2 tuple trên một page thành khóa cả page (`max_pred_locks_per_page`), quá 32 page/tuple trên một bảng thành khóa **cả bảng** (`max_pred_locks_per_relation`, mặc định bằng `max_pred_locks_per_transaction / 2`).

Gộp lên thô thì camera mờ đi: nó không còn biết bạn đọc **hàng nào**, chỉ biết bạn đọc **bảng nào**. Mọi ai ghi vào bảng đó đều thành nghi phạm. Đó là nguồn của **báo động giả**.

**⏸️ THỰC HÀNH 6.1** — nhìn camera ở hai độ phân giải, một cửa sổ:

```sql
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT stock_on_hand FROM inv_lab WHERE sku_id = 1;
SELECT locktype, relation::regclass, page, tuple, granted
FROM pg_locks WHERE pid = pg_backend_pid() AND mode = 'SIReadLock';

SELECT count(*) FROM inv_lab WHERE stock_on_hand < 5;     -- seq scan, đọc cả bảng
SELECT locktype, relation::regclass, page, tuple, granted
FROM pg_locks WHERE pid = pg_backend_pid() AND mode = 'SIReadLock';
COMMIT;
```

→ **Phải thấy:** sau câu đầu có hai dòng: `page` trên `inv_lab_pkey` và `tuple` trên `inv_lab` (một hàng cụ thể, ví dụ page `0` tuple `1`), tất cả `granted = t`. Sau câu `count(*)` (kết quả `4540`), dòng `tuple` **biến mất**, thay bằng một dòng `relation` trên `inv_lab`. · **Ý nghĩa:** đọc bằng index thì camera chỉ quay đúng hàng bạn đọc; seq scan thì camera quay cả bảng, và khóa hàng cũ bị nuốt vào khóa bảng.

**⏸️ THỰC HÀNH 6.2** — báo động giả. Hai transaction ghi **hai SKU khác nhau**, không đụng gì tới nhau về logic:

| Nhịp | Phiên A | Phiên B |
| --- | --- | --- |
| 1 | `BEGIN ISOLATION LEVEL SERIALIZABLE;`<br>`SELECT count(*) FROM inv_lab WHERE stock_on_hand < 5;` | |
| 2 | | `BEGIN ISOLATION LEVEL SERIALIZABLE;`<br>`SELECT count(*) FROM inv_lab WHERE stock_on_hand < 5;` |
| 3 | `UPDATE inv_lab SET stock_reserved = stock_reserved WHERE sku_id = 1;` | |
| 4 | | `UPDATE inv_lab SET stock_reserved = stock_reserved WHERE sku_id = 2;` |
| 5 | `COMMIT;` | |
| 6 | | `COMMIT;` |

Rồi làm lại, nhưng đổi câu `SELECT` ở nhịp 1 và 2 thành `SELECT stock_on_hand FROM inv_lab WHERE sku_id = 3;`.

→ **Phải thấy:** lượt đầu, A commit; B nhận ở `COMMIT`:

```text
ERROR:  could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during commit attempt.
HINT:  The transaction might succeed if retried.
```

dù SKU 1 (tồn `198`) và SKU 2 (tồn `325`) đều **không nằm trong** tập `stock_on_hand < 5` mà hai bên đọc. Lượt hai, **cả hai commit**. Kết quả lặp lại ổn định qua nhiều lần chạy. · **Ý nghĩa:** Serializable đúng, nhưng có thể **khắt khe quá mức**: nó hủy cả những cặp thật ra vô hại. Ba bài học: (1) Serializable **bắt buộc** retry `40001`, đó là một phần hợp đồng, không phải tình huống hiếm; (2) transaction Serializable nên đọc **ít và qua index**; (3) báo cáo lớn đừng chạy ở Serializable chung với luồng ghi. Muốn báo cáo nhất quán mà không gây hủy oan, dùng `REPEATABLE READ` hoặc `SERIALIZABLE READ ONLY DEFERRABLE`.

Khi nào dùng Serializable thay cho row lock tự viết? Khi bất biến liên quan **tập hợp hàng** mà bạn không có một "hàng cha" để khóa, và tỷ lệ va chạm thấp. Khi tỷ lệ va chạm cao (flash sale cùng một SKU), atomic `UPDATE` trên một hàng rẻ hơn nhiều: chờ vài mili giây rẻ hơn làm lại cả transaction.

---

## 7. Advisory lock: phần module trước chưa kể

[Module trước](./01-transactions-and-concurrency.md#8-advisory-lock) đã dạy khi nào dùng advisory lock (migration runner, cron nhiều pod, chống double-submit) và bẫy `xact` vs `session`. Ở đây là ba sự thật vận hành.

**1. Chúng nằm trong `pg_locks`, với `locktype = 'advisory'`.** Khóa một số `bigint` được tách làm hai nửa 32-bit vào `classid` và `objid`; dạng hai tham số `(int, int)` thì đi thẳng vào hai cột đó. `objsubid = 1` cho dạng một số, `2` cho dạng hai số.

**2. Chúng tham gia phát hiện deadlock như mọi khóa khác.** Hai checkout cùng lấy `pg_advisory_xact_lock` theo thứ tự ngược nhau sẽ deadlock y như hai `UPDATE`.

**3. Chúng tốn chỗ trong bảng khóa chung.** Khác row lock, mỗi advisory lock là một slot trong shared memory, dung lượng tính theo `max_locks_per_transaction` (mặc định 64) × số connection. Trên DB thực hành (`max_connections = 100`), một transaction lấy 10.000 advisory lock vẫn qua, nhưng 20.000 thì nhận `ERROR: out of shared memory` kèm `HINT: You might need to increase "max_locks_per_transaction"`. Và bảng khóa đó là **của chung**: transaction tham lam làm cạn chỗ cho mọi phiên khác. Muốn khóa từng hàng thì dùng row lock, đó là việc của nó (thực hành 3.2: 10.000 hàng, 5 dòng `pg_locks`).

**⏸️ THỰC HÀNH 7.1** — deadlock bằng sổ hẹn:

| Nhịp | Phiên A | Phiên B |
| --- | --- | --- |
| 1 | `BEGIN;`<br>`SELECT pg_advisory_xact_lock(hashtext('checkout:customer:42'));` | |
| 2 | | `BEGIN;`<br>`SELECT pg_advisory_xact_lock(hashtext('checkout:customer:43'));` |
| 3 | Từ phiên C: `SELECT classid, objid, objsubid, mode, granted FROM pg_locks WHERE locktype = 'advisory';` | |
| 4 | `SELECT pg_advisory_xact_lock(hashtext('checkout:customer:43'));` → treo | |
| 5 | | `SELECT pg_advisory_xact_lock(hashtext('checkout:customer:42'));` |
| 6 | `COMMIT;` | `COMMIT;` |

→ **Phải thấy:** ở nhịp 3, hai dòng `classid = 0`, `objid` là `1279869176` và `651929265` (giá trị `hashtext` của hai chuỗi, tất định), `objsubid = 1`, `ExclusiveLock`, `granted = t`. Khoảng 1 giây sau nhịp 5, B nhận:

```text
ERROR:  deadlock detected
DETAIL:  Process … waits for ExclusiveLock on advisory lock [24910,0,651929265,1]; blocked by process ….
Process … waits for ExclusiveLock on advisory lock [24910,0,1279869176,1]; blocked by process ….
```

· **Ý nghĩa:** bốn số trong ngoặc là `[OID database, classid, objid, objsubid]` (OID database khác trên máy bạn). Advisory lock không có phép màu: nó là khóa thật, có hàng đợi thật, deadlock thật. Quy tắc thứ tự khóa ở [mục 9](#9-thiết-kế-để-không-deadlock) áp dụng cho nó y hệt.

---

## 8. Deadlock: phát hiện, quan sát, đọc biên bản

### Postgres phát hiện deadlock thế nào

Postgres **không ngăn** deadlock. Nó **phát hiện** rồi xử bắn một bên. Quy trình:

1. Một tiến trình phải chờ khóa. Nó **ngủ** `deadlock_timeout` (mặc định 1 giây).
2. Thức dậy mà vẫn chưa có khóa, nó vẽ **đồ thị chờ** (ai chờ ai) và tìm vòng tròn có đi qua chính nó.
3. Thấy vòng: **chính nó** tự hủy transaction của mình với `40P01`. Không thấy: ngủ tiếp, không kiểm lại nữa.

Vì sao không kiểm ngay lập tức? Vì vẽ đồ thị chờ phải khóa toàn bộ bảng khóa chung, đắt. Mà 99,9% lần chờ là chờ bình thường, kết thúc trong vài mili giây. Postgres đặt cược: "chờ 1 giây mà chưa xong thì mới đáng nghi".

Hai hệ quả thực tế:

- **Nạn nhân là người kiểm tra và tìm thấy vòng**, thường là người khép vòng sau cùng, nhưng không luôn luôn. Đừng viết code giả định "transaction nào bị hủy". Cả hai phía đều phải biết retry.
- **Mỗi deadlock tốn ít nhất `deadlock_timeout` của cả hai bên.** Hạ `deadlock_timeout` xuống 100 ms để "phát hiện nhanh hơn" nghĩa là chạy thuật toán đắt đó cho mọi lần chờ quá 100 ms. Nếu deadlock đủ thường xuyên để bạn muốn làm vậy, sửa thứ tự khóa thay vì chỉnh tham số.

### Một khóa hàng bị chờ trông thế nào

Ở [mục 3](#row-lock-không-nằm-trong-ram) ta thấy row lock không có trong `pg_locks`. Vậy khi phải chờ một hàng, bạn xếp hàng ở đâu? Câu trả lời đẹp một cách bất ngờ: mỗi transaction có ghi luôn giữ `ExclusiveLock` trên **chính XID của nó**. Muốn chờ một hàng, bạn xin `ShareLock` trên **XID của người đang giữ hàng**. Khi người đó commit hoặc rollback, khóa XID của họ được thả, bạn thức dậy.

> **Mental model:** bạn không xếp hàng trước **cánh cửa** (cửa không có sổ đăng ký), bạn đứng chờ **người cầm chìa khóa** đi về.

Đó là lý do mọi thông báo deadlock giữa hai `UPDATE` đều nói "waits for **ShareLock on transaction** …", chứ không nhắc gì tới hàng.

**⏸️ THỰC HÀNH 8.1** — tái hiện, quan sát, rồi bắt deadlock (ba phiên):

| Nhịp | Phiên A | Phiên B |
| --- | --- | --- |
| 1 | `SET application_name = 'A';` (nếu chưa đặt)<br>`BEGIN;`<br>`SELECT pg_current_xact_id();`<br>`UPDATE inv_lab SET stock_reserved = stock_reserved + 1 WHERE sku_id = 1;` | |
| 2 | | `SET application_name = 'B';`<br>`BEGIN;`<br>`SELECT pg_current_xact_id();`<br>`UPDATE inv_lab SET stock_reserved = stock_reserved + 1 WHERE sku_id = 2;` |
| 3 | `UPDATE inv_lab SET stock_reserved = stock_reserved + 1 WHERE sku_id = 2;` → treo | |
| 4 | Phiên C chạy hai câu quan sát bên dưới | |
| 5 | | `UPDATE inv_lab SET stock_reserved = stock_reserved + 1 WHERE sku_id = 1;` |
| 6 | `COMMIT;` | `COMMIT;` |

```sql
-- Phiên C, nhịp 4
SELECT application_name AS app, pid, state, wait_event_type, wait_event,
       pg_blocking_pids(pid) AS blocked_by
FROM pg_stat_activity WHERE application_name IN ('A', 'B') ORDER BY 1;

SELECT a.application_name AS app, l.locktype, l.transactionid AS xid,
       l.page, l.tuple, l.mode, l.granted
FROM pg_locks l JOIN pg_stat_activity a USING (pid)
WHERE a.application_name IN ('A', 'B') AND l.locktype IN ('transactionid', 'tuple')
ORDER BY 1, l.granted DESC, 2;
```

→ **Phải thấy:** ở nhịp 4, A có `wait_event = transactionid`, `blocked_by = {PID của B}`; B là `idle in transaction`. Bảng khóa (XID, `page`, `tuple` trên máy kiểm chứng; máy bạn sẽ khác. A có XID 1825, B có 1826):

```text
 app |   locktype    | xid  | page | tuple |     mode      | granted
-----+---------------+------+------+-------+---------------+---------
 A   | transactionid | 1825 |      |       | ExclusiveLock | t      ← A giữ XID của chính mình
 A   | tuple         |      |    0 |   158 | ExclusiveLock | t      ← A giữ "chỗ đứng đầu hàng" trước hàng của SKU 2
 A   | transactionid | 1826 |      |       | ShareLock     | f      ← A chờ XID của B
 B   | transactionid | 1826 |      |       | ExclusiveLock | t
```

Khoảng 1 giây sau nhịp 5, **một** phiên nhận `ERROR: deadlock detected` (trên máy kiểm chứng là B), phiên kia có `UPDATE 1` và commit được. `COMMIT` của nạn nhân in `ROLLBACK`. · **Ý nghĩa:** khóa `tuple` là vé xếp hàng trước một hàng cụ thể (để giữ thứ tự công bằng giữa nhiều người chờ), còn chờ thật sự thì chờ trên `transactionid`. Bây giờ bạn đọc được cụm "ShareLock on transaction 1826" bằng ngôn ngữ con người: "chờ transaction 1826 kết thúc".

### Đọc biên bản deadlock

Client chỉ nhận bản tóm tắt. Bản đầy đủ nằm trong **log server**. Với Docker: `docker logs ecommerce_postgres_lab --since 1m`. Đây là bản thật từ lần chạy thực hành 8.1:

```text
UTC [4591] ERROR:  deadlock detected
UTC [4591] DETAIL:  Process 4591 waits for ShareLock on transaction 1825; blocked by process 4590.
	Process 4590 waits for ShareLock on transaction 1826; blocked by process 4591.
	Process 4591: UPDATE inv_lab SET stock_reserved = stock_reserved + 1 WHERE sku_id = 1;
	Process 4590: UPDATE inv_lab SET stock_reserved = stock_reserved + 1 WHERE sku_id = 2;
UTC [4591] HINT:  See server log for query details.
UTC [4591] CONTEXT:  while updating tuple (318,82) in relation "inv_lab"
UTC [4591] STATEMENT:  UPDATE inv_lab SET stock_reserved = stock_reserved + 1 WHERE sku_id = 1;
```

Đọc theo năm bước, như đọc biên bản tai nạn giao thông:

1. **Ai bị xử?** Số trong ngoặc vuông đầu dòng, `[4591]`. Đó là nạn nhân, cũng là PID của dòng `STATEMENT`.
2. **Vòng tròn gồm ai?** Các dòng `Process X waits for ...; blocked by process Y`. Nối lại: `4591 → 4590 → 4591`. Vòng hai bên là phổ biến nhất; vòng ba bên trở lên nghĩa là có ba đường code tham gia.
3. **Mỗi bên chờ loại khóa gì?** `ShareLock on transaction` = chờ một **hàng** người kia đang giữ. `... on relation` = chờ **table lock**. `... on advisory lock` = sổ hẹn. Loại khóa cho bạn biết nên tìm lỗi ở đâu trong code.
4. **Mỗi bên đang chạy câu gì?** Các dòng `Process X: <SQL>`. Đây là câu **đang chờ**, không phải câu đã lấy khóa. Câu lấy khóa nằm **trước đó** trong cùng transaction, log không ghi. Đây là chỗ hay hiểu nhầm nhất: 4591 chờ ở câu `sku_id = 1`, nghĩa là **4590** đã khóa SKU 1 ở một câu trước đó.
5. **Hàng nào?** `CONTEXT: while updating tuple (318,82)` là `ctid` của hàng nạn nhân đang cố sửa. Tra `SELECT sku_id FROM inv_lab WHERE ctid = '(318,82)'` ngay lúc đó (sau này `ctid` đổi).

Kết luận biên bản: "hai transaction cập nhật SKU 1 và 2 theo thứ tự ngược nhau". Cách sửa: [mục 9](#9-thiết-kế-để-không-deadlock).

> Log chỉ đầy đủ khi có quyền đọc log server. Ở cloud (RDS, Cloud SQL), tìm trong log của dịch vụ với từ khóa `deadlock detected`. Ở client Node, `err.code === '40P01'` và `err.detail` chứa phần `Process ... waits for ...`.

### log_lock_waits: camera hành trình cho mọi lần chờ lâu

Deadlock thì tự có log. Còn những lần **chờ lâu mà không deadlock**, nguyên nhân của p99 xấu, thì mặc định im lặng. Bật `log_lock_waits` để Postgres ghi một dòng mỗi khi ai đó chờ khóa quá `deadlock_timeout`.

**⏸️ THỰC HÀNH 8.2**

| Nhịp | Phiên A | Phiên B |
| --- | --- | --- |
| 1 | `BEGIN;`<br>`UPDATE inv_lab SET stock_reserved = stock_reserved WHERE sku_id = 9;` | |
| 2 | | `SET log_lock_waits = on;` (cần superuser; user `lab` là superuser)<br>`UPDATE inv_lab SET stock_reserved = stock_reserved WHERE sku_id = 9;` → treo |
| 3 | Đếm thầm tới 3, rồi `COMMIT;` | `UPDATE 1` |

Sau đó đọc log: `docker logs ecommerce_postgres_lab --since 1m 2>&1 | grep -A3 'still waiting\|acquired'`.

→ **Phải thấy:** hai cặp dòng:

```text
LOG:  process … still waiting for ShareLock on transaction … after 1000.105 ms
DETAIL:  Process holding the lock: …. Wait queue: ….
CONTEXT:  while updating tuple (0,8) in relation "inv_lab"
LOG:  process … acquired ShareLock on transaction … after 2465.668 ms
```

· **Ý nghĩa:** dòng đầu nói **ai giữ** và **hàng đợi gồm ai** ngay lúc 1 giây; dòng sau nói tổng thời gian chờ. Ở production, đặt `log_lock_waits = on` trong cấu hình server (khuyến nghị trong [Vận hành và tuning](../6-operations/02-ops-and-tuning.md)). Đó là dấu vết duy nhất còn lại khi sự cố "API chậm 3 giây lúc 2h sáng" đã tự hết.

### Deadlock không chỉ đến từ thứ tự hàng: nâng cấp khóa

Thứ tự hàng ngược nhau là nguyên nhân số một. Nguyên nhân số hai tinh vi hơn: **hai người cùng giữ khóa yếu, rồi cùng muốn nâng cấp lên khóa mạnh**. Giống hai người cùng nắm tay nắm cửa, ai cũng muốn đẩy cửa vào nhưng ai cũng chờ người kia buông tay.

**⏸️ THỰC HÀNH 8.3** — "xem tồn rồi giữ hàng", viết theo kiểu ngây thơ:

| Nhịp | Phiên A | Phiên B |
| --- | --- | --- |
| 1 | `BEGIN;`<br>`SELECT stock_on_hand - stock_reserved AS available FROM inv_lab WHERE sku_id = 7 FOR SHARE;` | |
| 2 | | `BEGIN;`<br>(cùng câu `SELECT ... FOR SHARE`) |
| 3 | `UPDATE inv_lab SET stock_reserved = stock_reserved + 1 WHERE sku_id = 7;` → treo | |
| 4 | | (cùng câu `UPDATE`) |
| 5 | `COMMIT;` | `COMMIT;` |

Rồi làm lại, thay `FOR SHARE` bằng `FOR NO KEY UPDATE`. Đoán trước kết quả hai lượt.

→ **Phải thấy:** lượt đầu, **cả hai** `SELECT` chạy ngay (`FOR SHARE` không kỵ nhau), rồi khoảng 1 giây sau nhịp 4 một phiên nhận `deadlock detected` dù chỉ có **một hàng duy nhất**. Ai là nạn nhân tùy nhịp tay bạn: trên máy kiểm chứng, B gõ nhịp 4 chỉ 0,5 giây sau nhịp 3, nên A (người chờ trước) thức dậy khi vòng đã khép và tự hủy; gõ chậm hơn 1 giây thì A đã kiểm xong lúc chưa có vòng, và B thành nạn nhân như ở thực hành 8.1. Lượt hai, `SELECT` của B **treo** ngay ở nhịp 2, chờ A commit, rồi thấy `available` **nhỏ hơn đúng 1** so với A (Read Committed đọc lại bản mới nhất). Cả hai commit. · **Ý nghĩa:** **khóa sớm ở đúng mức bạn sẽ cần.** Nếu sắp ghi, khóa ngay bằng mức ghi (`FOR NO KEY UPDATE`), đừng khóa yếu rồi nâng cấp. Một hàng thôi cũng đủ deadlock.

---

## 9. Thiết kế để không deadlock

Deadlock là **lỗi thiết kế**, không phải xui. Retry chữa triệu chứng; thứ tự khóa chữa bệnh. Bốn quy tắc, theo thứ tự hiệu quả:

### Quy tắc 1: một thứ tự khóa toàn cục

Module trước đã chỉ cách [`ORDER BY sku_id` trước khi khóa](./01-transactions-and-concurrency.md#cách-tránh-thứ-tự-lock-cố-định) cho nhiều hàng cùng loại. Ở quy mô hệ thống, bạn cần thứ tự **giữa các loại tài nguyên**. Viết nó ra thành một "bản đồ khóa" trong README của module checkout:

```text
advisory 'checkout:customer:<id>'      ← 1. cửa vào: một khách một luồng checkout
  → carts (hàng của khách)             ← 2.
  → orders đã tồn tại (FOR NO KEY UPDATE) ← 3. xác nhận, hủy, hoàn hàng khóa đơn trước
  → inventories ORDER BY sku_id        ← 4. nhiều hàng: luôn tăng dần
  → coupons ORDER BY code              ← 5.
  → INSERT orders / order_items        ← 6. hàng mới, không ai tranh
```

Mọi đường ghi (checkout, hủy đơn, hoàn hàng, job dọn reservation) đi **xuôi** bản đồ, có thể bỏ bước nhưng không bao giờ đi ngược. Vì sao chắc chắn hết deadlock: một vòng chờ cần ít nhất một người giữ tài nguyên "sau" và chờ tài nguyên "trước". Nếu ai cũng chỉ đi xuôi, không ai ở vị trí đó.

Chỗ bản đồ hay bị phá: hai luồng **cùng chạm một đơn đã có**. Shop bấm "xác nhận": khóa `orders` rồi trừ `stock_on_hand`. Cùng giây đó khách bấm "hủy": code viết tự nhiên là hoàn kho `inventories` trước, rồi mới đổi `orders` sang `cancelled`. Hai luồng đi ngược chiều trên cùng một đơn và cùng các SKU. Theo bản đồ, luồng hủy phải khóa đơn (bước 3) **trước** khi hoàn kho (bước 4).

### Quy tắc 2: khóa sớm, khóa đúng mức

Như thực hành 8.3: lấy khóa mạnh nhất bạn sẽ cần **ngay từ đầu**. Đọc để quyết định ghi thì đọc bằng `FOR NO KEY UPDATE`. Và với FK: dùng `FOR NO KEY UPDATE` thay `FOR UPDATE` trên hàng cha để không kỵ với `FOR KEY SHARE` của các `INSERT` hàng con ([mục 3](#3-row-lock-khóa-viết-lên-chính-hàng-dữ-liệu)).

### Quy tắc 3: transaction ngắn và ít hàng

Xác suất deadlock tỷ lệ với **thời gian giữ khóa × số tài nguyên giữ**. Không gọi API thanh toán, không gửi email, không chờ người dùng trong transaction. Atomic `UPDATE ... WHERE stock_on_hand - stock_reserved >= $qty` khóa một hàng trong vài mili giây, tốt hơn `SELECT FOR UPDATE` + logic JS + `UPDATE`.

### Quy tắc 4: retry đúng cách, vì 1 và 2 không bao giờ hoàn hảo

Code `withRetry` có backoff và jitter đã có ở [module trước](./01-transactions-and-concurrency.md#retry-loop-đúng-cách). Checklist để kiểm code của bạn:

| Câu hỏi | Đúng | Sai thường gặp |
| --- | --- | --- |
| Retry mã nào? | `40P01` (deadlock), `40001` (serialization) | Retry mọi lỗi, kể cả `23505` (trùng khóa) |
| Retry cái gì? | **Cả transaction**, từ `BEGIN` | Retry câu lệnh vừa lỗi trong transaction đã abort |
| Bao nhiêu lần? | 3–5, rồi trả lỗi rõ ràng cho client | Vô hạn: biến deadlock thành livelock |
| Chờ bao lâu? | Backoff lũy thừa × hệ số ngẫu nhiên (jitter) | Cố định 50 ms: mọi nạn nhân cùng quay lại cùng lúc, va nhau lần nữa |
| Có an toàn khi chạy lại? | Tác dụng ngoài DB đi qua outbox, request có idempotency key | Đã gọi cổng thanh toán trước khi deadlock |
| Có đo không? | Đếm số lần retry theo mã lỗi, cảnh báo khi tăng | Retry im lặng; deadlock tăng 100 lần không ai biết |

`55P03` (lock_timeout, `NOWAIT`) thì sao? Tùy chỗ: migration và job thì retry **sau một quãng dài** (vài giây tới vài phút); request người dùng thì thường trả "hệ thống bận, thử lại" thay vì retry ngay, vì chính việc retry dồn dập làm hàng đợi dài thêm.

> **Câu chốt:** thứ tự khóa là **vắc-xin**, retry là **bảo hiểm**. Có bảo hiểm không có nghĩa là được phép không tiêm.

---

## 10. Runbook: hệ thống treo, làm gì trong 5 phút

Khi API đột nhiên chậm cả loạt, đi đúng ba bước.

**Bước 1: có phải chờ khóa không?**

```sql
SELECT wait_event_type, wait_event, state, count(*)
FROM pg_stat_activity WHERE datname = current_database()
GROUP BY 1, 2, 3 ORDER BY 4 DESC;
```

Nhiều dòng `wait_event_type = Lock` là đúng bệnh. Nếu là `IO` hoặc `LWLock` thì đó là chuyện của [Performance](../5-performance/), không phải module này.

**Bước 2: tìm root blocker**, người chặn người khác mà bản thân không bị ai chặn:

```sql
SELECT pid, application_name AS app, state,
       now() - xact_start          AS xact_age,
       pg_blocking_pids(pid)       AS blocked_by,
       left(query, 40)             AS last_query
FROM pg_stat_activity
WHERE pid IN (SELECT unnest(pg_blocking_pids(pid)) FROM pg_stat_activity)
  AND cardinality(pg_blocking_pids(pid)) = 0;
```

**Bước 3: quyết định**, theo trạng thái của root blocker:

| Root blocker đang | Hành động | Vì sao |
| --- | --- | --- |
| `idle in transaction` | `pg_terminate_backend(pid)` | Nó không chạy câu nào để hủy; chỉ cắt connection mới thả khóa |
| `active`, câu lệnh dài (báo cáo, batch) | `pg_cancel_backend(pid)` trước, không ăn thua mới terminate | Hủy câu lệnh là đủ; nhẹ tay hơn |
| (Bạn thấy một DDL đang **chờ**, `granted = f`) | **Không** kill nó trước; nó không phải root. Tìm người nó chờ | Kill nhầm DDL thì hàng đợi tạm thông nhưng root vẫn còn đó |

**⏸️ THỰC HÀNH 10.1** — dựng lại ba phiên của thực hành 4.1 (A để `idle in transaction`, B `ALTER` không có `lock_timeout`, C `SELECT`). Từ cửa sổ thứ tư:

1. Chạy câu root blocker.
2. Thử `SELECT pg_cancel_backend(pid)` với PID vừa tìm được, rồi xem lại `state` của nó.
3. Rồi `SELECT pg_terminate_backend(pid)`.

→ **Phải thấy:** câu root blocker trả **đúng một dòng**: `app = A` (hay `report`), `state = idle in transaction`, `blocked_by = {}`, `last_query` là câu `SELECT count(*)` đã chạy xong từ lâu. `pg_cancel_backend` trả `t` nhưng `state` **vẫn** là `idle in transaction`, B và C vẫn treo. Sau `pg_terminate_backend`, B và C chạy xong **ngay lập tức**; cửa sổ A nhận `FATAL: terminating connection due to administrator command`. · **Ý nghĩa:** `pg_cancel_backend` trả `t` chỉ có nghĩa là "đã gửi tín hiệu", không có nghĩa là "đã giải quyết". Với transaction bị quên, chỉ terminate mới thả khóa. Phòng bệnh: `idle_in_transaction_session_timeout` ([mục 5](#5-lock_timeout-và-họ-hàng-nhà-timeout)) làm đúng việc này tự động.

Dọn sau thực hành: `ALTER TABLE inv_lab DROP COLUMN IF EXISTS note;`.

---

## 11. Trade-offs

| Công cụ | Được gì | Trả giá gì | Dùng khi |
| --- | --- | --- | --- |
| Table lock tự động (để Postgres lo) | Đúng đắn mà không phải nghĩ | DDL có thể làm kẹt cả bảng qua hàng đợi | Luôn, kèm `lock_timeout` cho DDL |
| Row lock (`FOR NO KEY UPDATE`...) | Khóa chính xác, không tốn RAM | Mỗi khóa là một lần ghi; dễ deadlock nếu sai thứ tự | Đọc rồi quyết định ghi trên vài hàng |
| Serializable (predicate lock) | Chặn cả write skew mà không cần tự nghĩ khóa | Hủy oan (`40001`) khi đọc rộng; phải retry | Bất biến trên tập hàng, va chạm thấp |
| Advisory lock | Khóa được thứ chưa tồn tại | Chỉ hiệu quả khi mọi đường code tuân thủ; tốn slot bảng khóa | Loại trừ theo khái niệm nghiệp vụ |
| `lock_timeout` thấp | Không bao giờ treo lâu | Lỗi `55P03` khi tải cao | DDL, job, endpoint fail-fast |
| `deadlock_timeout` thấp | Phát hiện deadlock nhanh hơn | Chạy kiểm tra đắt cho mọi lần chờ | Hầu như không; sửa thứ tự khóa thay vào |
| Thứ tự khóa toàn cục | Loại bỏ deadlock tận gốc | Kỷ luật đội: mọi đường code phải theo bản đồ | Mọi hệ thống có ghi đồng thời |

Vì sao không có lựa chọn "hoàn hảo": mọi cơ chế đồng thời đều đổi giữa **chờ** (khóa), **làm lại** (Serializable, optimistic) và **kỷ luật** (thứ tự khóa, advisory). Bạn chỉ chọn được trả bằng đồng tiền nào.

---

## 12. Bài tập

Làm trên `inv_lab`, `shop_lab`, `product_lab`. Tự đoán và viết đáp án ra giấy trước khi mở.

### Bài 1 — Ai sợ ai

Phiên A giữ khóa của lệnh bên trái (trong `BEGIN` chưa commit). Phiên B (có `lock_timeout = '1s'`) chạy lệnh bên phải. Chạy hay timeout?

| # | Phiên A | Phiên B |
| --- | --- | --- |
| a | `ANALYZE inv_lab;` | `INSERT INTO inv_lab (sku_id, stock_on_hand) VALUES (999999, 1);` |
| b | `ANALYZE inv_lab;` | `ANALYZE inv_lab;` |
| c | `ALTER TABLE inv_lab ADD CONSTRAINT inv_lab_sku_fk FOREIGN KEY (sku_id) REFERENCES skus (id) NOT VALID;` | `UPDATE skus SET price = price WHERE id = 1;` |
| d | (như c) | `SELECT price FROM skus WHERE id = 1;` |
| e | `LOCK TABLE inv_lab IN EXCLUSIVE MODE;` | `SELECT stock_on_hand FROM inv_lab WHERE sku_id = 1;` |
| f | `LOCK TABLE inv_lab IN EXCLUSIVE MODE;` | `SELECT stock_on_hand FROM inv_lab WHERE sku_id = 1 FOR UPDATE;` |
| g | `SELECT stock_on_hand FROM inv_lab WHERE sku_id = 1 FOR UPDATE;` | `ALTER TABLE inv_lab SET (fillfactor = 90);` |
| h | `SELECT stock_on_hand FROM inv_lab WHERE sku_id = 1 FOR UPDATE;` | `TRUNCATE inv_lab;` |

<details><summary>Đáp án</summary>

| # | Kết quả | Lý do theo ma trận |
| --- | --- | --- |
| a | Chạy | `SHARE UPDATE EXCLUSIVE` (4) không kỵ `ROW EXCLUSIVE` (3): bảo trì nhẹ không chặn dân thường |
| b | **Timeout** | Mức 4 kỵ chính nó: hai `ANALYZE` không cùng lúc |
| c | **Timeout** | Thêm FK lấy `SHARE ROW EXCLUSIVE` (6) trên **cả `skus`**; `UPDATE` cần `ROW EXCLUSIVE` (3). Migration trên bảng con đóng băng ghi ở bảng cha |
| d | Chạy | Đọc chỉ sợ mức 8 |
| e | Chạy | `EXCLUSIVE` (7) chỉ còn cho đúng `ACCESS SHARE` |
| f | **Timeout** | `FOR UPDATE` lấy `ROW SHARE` (2), kỵ mức 7. "Khóa hàng sợ hai" |
| g | Chạy | `ROW SHARE` (2) không kỵ mức 4 |
| h | **Timeout** | `TRUNCATE` cần mức 8, kỵ mọi thứ |

Đã chạy kiểm chứng cả tám cặp. Nhớ `ROLLBACK` phiên A sau mỗi cặp; ở cặp a, phiên B cũng nên chạy trong `BEGIN ... ROLLBACK` để không để lại hàng rác.

</details>

### Bài 2 — Đọc biên bản

Một đêm log có đoạn này:

```text
ERROR:  deadlock detected
DETAIL:  Process 30018 waits for ExclusiveLock on advisory lock [24910,0,42,1]; blocked by process 30122.
Process 30122 waits for ShareLock on transaction 2092; blocked by process 30018.
```

Trả lời: (1) mỗi process đang chờ loại tài nguyên gì? (2) suy ra mỗi process đã **giữ** gì trước đó? (3) đề xuất cách sửa.

<details><summary>Đáp án</summary>

1. 30018 chờ một **advisory lock** (khóa số `42`, dạng một tham số vì `objsubid = 1`). 30122 chờ **transaction 2092** kết thúc, tức chờ một **hàng** mà transaction 2092 đang khóa.
2. 30122 chặn 30018 ở advisory lock, nên 30122 **đang giữ** advisory lock 42. 30018 chặn 30122 trên transaction 2092, nên 2092 là XID của 30018 và 30018 **đang giữ** một row lock (đã `UPDATE` hoặc `SELECT FOR ...` một hàng). Hai đường code đi ngược nhau: một bên "khóa hàng rồi lấy advisory", bên kia "lấy advisory rồi khóa hàng".
3. Đưa advisory lock vào bản đồ khóa và đặt nó **đầu tiên** cho mọi đường code (như bản đồ ở [mục 9](#quy-tắc-1-một-thứ-tự-khóa-toàn-cục)). Sau đó ai đến sau sẽ chờ ở advisory lock, trước khi kịp giữ hàng nào.

Đây là biên bản thật, sinh ra từ bài 3 dưới đây.

</details>

### Bài 3 ⭐ — Deadlock trộn tài nguyên

Tạo lại đúng biên bản ở bài 2 bằng hai phiên, chỉ dùng `pg_advisory_xact_lock(42)` và `UPDATE inv_lab ... WHERE sku_id = 1`. Sau đó sửa theo đáp số bài 2 và chứng minh hết deadlock bằng `\timing`.

<details><summary>Đáp án</summary>

Gây lỗi:

| Nhịp | Phiên A | Phiên B |
| --- | --- | --- |
| 1 | `BEGIN;`<br>`UPDATE inv_lab SET stock_reserved = stock_reserved WHERE sku_id = 1;` | |
| 2 | | `BEGIN;`<br>`SELECT pg_advisory_xact_lock(42);` |
| 3 | `SELECT pg_advisory_xact_lock(42);` → treo | |
| 4 | | `UPDATE inv_lab SET stock_reserved = stock_reserved WHERE sku_id = 1;` |
| 5 | `COMMIT;` | `COMMIT;` |

Trong khoảng 1 giây sau nhịp 4, một phiên nhận `deadlock detected`. Trên máy kiểm chứng nhịp 4 chạy đúng 1 giây sau nhịp 3, nạn nhân là A (người chờ trước) với `DETAIL` y hệt bài 2, còn B có `UPDATE 1` rồi commit. Bạn gõ chậm hơn thì nạn nhân có thể là B; vòng chờ vẫn là một.

Sửa: cả hai phiên đều `SELECT pg_advisory_xact_lock(42);` **rồi mới** `UPDATE`. Khi chạy lại, phiên đến sau treo ngay ở câu advisory cho tới khi phiên kia commit (trên máy kiểm chứng: `Time: 1471 ms` ở câu advisory, rồi `UPDATE 1` chỉ mất ~3 ms). Không có lỗi. Không thể deadlock vì cả hai cùng xếp hàng ở **cùng một cửa đầu tiên**: ai giữ được advisory thì không còn ai giữ thứ gì nó cần.

</details>

### Bài 4 ⭐ — Thiết kế migration không làm kẹt checkout

Một báo cáo giữ `ACCESS SHARE` trên `inventories` suốt 60 giây. Migration của bạn có `SET lock_timeout = '2s'` và tự retry tối đa 5 lần, nghỉ 10 giây giữa hai lần.

(1) Migration có thành công không? (2) Một request checkout tới đúng lúc migration đang chờ phải chờ tối đa bao lâu? (3) Viết khung script migration (bash + `psql`, hoặc Node) thực hiện chính sách này. (4) Vì sao **không** nên giải quyết bằng `lock_timeout = '60s'`?

<details><summary>Đáp án</summary>

1. **Không.** Năm lần thử rơi vào khoảng 0–2 s, 12–14 s, 24–26 s, 36–38 s, 48–50 s, đều nằm trong 60 s của báo cáo. Migration thất bại và báo lỗi. Đó là **kết cục tốt**: bạn biết có thứ giữ bảng quá lâu, đi tìm nó (runbook mục 10), không phải xin lỗi khách.
2. **Tối đa ~2 giây**, bằng `lock_timeout` của migration (thực hành 5.1 đo ra 2001 ms cho migration và phần còn lại cho request). Giữa các lần thử, checkout không bị ảnh hưởng gì.
3. Khung tham khảo, ý chính là lỗi `55P03` thì nghỉ rồi thử lại, lỗi khác thì dừng ngay:

   ```bash
   for i in 1 2 3 4 5; do
     out=$(psql -X -v ON_ERROR_STOP=1 "$DB_URL" 2>&1 <<'SQL'
   SET lock_timeout = '2s';
   SET statement_timeout = '30s';
   ALTER TABLE inventories ADD COLUMN note text;
   SQL
     ) && { echo "OK sau $i lần"; exit 0; }
     echo "$out" | grep -q 'lock timeout' || { echo "$out"; exit 1; }
     sleep 10
   done
   echo "Bỏ cuộc: có transaction giữ bảng quá lâu"; exit 1
   ```

4. Vì 60 giây chờ trong hàng đợi = 60 giây mọi `SELECT` checkout xếp hàng sau migration. `lock_timeout` dài chính là sự cố ở mục 4. Timeout ngắn + nhiều lần thử luôn tốt hơn một lần chờ dài.

</details>

### Bài 5 — Index có cứu Serializable không?

Ở thực hành 6.2, lượt đầu bị `40001` oan vì seq scan khóa cả bảng. Một đồng nghiệp đề xuất: `CREATE INDEX inv_lab_hand_idx ON inv_lab (stock_on_hand);` rồi chạy lại. Đoán: còn `40001` không? Kiểm bằng cách chạy lại thực hành 6.2 và câu `pg_locks` của thực hành 6.1 sau câu `count(*)`. Xong thì `DROP INDEX inv_lab_hand_idx;`.

<details><summary>Đáp án</summary>

**Vẫn `40001`** (kiểm ba lần liên tiếp, lần nào B cũng bị hủy). Plan đổi thành `Index Only Scan using inv_lab_hand_idx`, nhưng `pg_locks` cho thấy vẫn có một `SIReadLock` mức **`relation`** trên `inv_lab` (cộng vài khóa `page` trên index). Lý do: tập đọc có 4.540 hàng rải trên hàng trăm page, vượt ngưỡng 32 của `max_pred_locks_per_relation`, nên khóa bị gộp lên cả bảng. Index chỉ giúp Serializable khi tập đọc **nhỏ** (vài hàng, như `WHERE sku_id = 3` ở lượt hai). Với câu đọc rộng, hoặc chấp nhận retry, hoặc chạy nó ở mức isolation khác.

</details>

### Bài 6 — Kill ai?

3 giờ sáng, câu root blocker của bạn trả về:

```text
  pid  |   app     |        state        | xact_age | blocked_by | last_query
-------+-----------+---------------------+----------+------------+------------------------------
 13584 | dbeaver   | idle in transaction | 05:12:44 | {}         | SELECT count(*) FROM inventories
```

Còn `pg_stat_activity` có thêm `13590 migration` (`blocked_by = {13584}`) và 18 dòng `api` (`blocked_by = {13590}`). Bạn gõ lệnh gì, theo thứ tự nào? Làm gì để chuyện này không lặp lại?

<details><summary>Đáp án</summary>

1. `SELECT pg_terminate_backend(13584);` Không dùng `pg_cancel_backend`: phiên `idle in transaction` không có câu nào đang chạy, cancel trả `t` mà không thả khóa (đã kiểm ở thực hành 10.1).
2. **Không** kill 13590: nó là nạn nhân, không phải root. Sau khi 13584 chết, migration chạy vài mili giây rồi 18 request API chạy tiếp.
3. Phòng ngừa: (a) `ALTER ROLE <role của người dùng tool> SET idle_in_transaction_session_timeout = '5min';` (b) migration luôn có `lock_timeout` để lần sau nó tự rút lui sau vài giây; (c) bật `log_lock_waits` để có dấu vết; (d) người phân tích dữ liệu dùng replica, không dùng primary.

</details>

---

## 13. Tự đánh giá

- [ ] Kể được bốn loại khóa (table, row, advisory, predicate), mỗi loại nằm ở đâu và có chặn ai không
- [ ] Nói được "đọc sợ một, khóa hàng sợ hai, ghi sợ bốn" là sợ những mức nào
- [ ] Biết `CREATE INDEX` thường chặn ghi mà không chặn đọc, và vì sao production dùng `CONCURRENTLY`
- [ ] Giải thích được vì sao FK lấy `FOR KEY SHARE`, và vì sao đổi một cột `UNIQUE` lại bị một `INSERT` ở bảng con chặn
- [ ] Giải thích được vì sao `pg_locks` không cho thấy row lock, và row lock thật sự nằm ở đâu
- [ ] **Đã tự tái hiện** sự cố "một ALTER làm kẹt mọi SELECT" và chặn nó bằng `lock_timeout`
- [ ] Phân biệt được `lock_timeout`, `statement_timeout`, `idle_in_transaction_session_timeout`, `deadlock_timeout`, và biết đặt mỗi cái ở đâu
- [ ] Giải thích được vì sao Serializable có thể hủy oan, và index không phải lúc nào cũng cứu được
- [ ] Đọc được một log deadlock: nạn nhân là ai, ai chờ gì, câu lệnh in ra là câu **đang chờ** chứ không phải câu đã lấy khóa
- [ ] Hiểu "ShareLock on transaction" nghĩa là chờ một hàng
- [ ] Viết được câu tìm root blocker và biết khi nào cancel, khi nào terminate
- [ ] Vẽ được bản đồ khóa toàn cục cho luồng checkout của dự án và chỉ ra luồng nào dễ đi ngược

---

**Tiếp theo:** [Tích hợp Node.js](../7-application/01-nodejs-integration.md): đưa `withRetry`, `lock_timeout` và bản đồ khóa vào code thật, xử lý `40P01`/`55P03` theo mã lỗi ở tầng repository.

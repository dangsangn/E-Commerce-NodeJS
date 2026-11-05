# Checklist, bài tập xương sống và câu hỏi phỏng vấn

> File này không dạy kiến thức mới. Nó là **kế hoạch thực hành** và **thước đo tiến bộ**.
>
> Các module cho bạn kiến thức. File này biến nó thành kỹ năng. Khác biệt giữa hai thứ đó là số giờ bạn gõ vào `psql`.

---

## Mục lục

1. [Đường tắt 6 tuần: chuyển dự án sang PostgreSQL](#1-đường-tắt-6-tuần-chuyển-dự-án-sang-postgresql)
2. [Bảy bài tập xương sống](#2-bảy-bài-tập-xương-sống)
3. [Tự đánh giá: bạn đang ở mức nào](#3-tự-đánh-giá-bạn-đang-ở-mức-nào)
4. [Checklist review schema](#4-checklist-review-schema)
5. [Checklist review query](#5-checklist-review-query)
6. [Checklist review migration](#6-checklist-review-migration)
7. [Hai mươi bốn câu hỏi phỏng vấn thật](#7-hai-mươi-bốn-câu-hỏi-phỏng-vấn-thật)
8. [Mười lỗi phổ biến nhất](#8-mười-lỗi-phổ-biến-nhất)
9. [Đi tiếp từ đây](#9-đi-tiếp-từ-đây)

---

## 1. Đường tắt 6 tuần: chuyển dự án sang PostgreSQL

> ⚠️ **Đây không phải lộ trình cho người mới.** Nó dành cho người **đã thạo SQL** (đã qua L0 trong [ROADMAP](../ROADMAP.md), hoặc tương đương) và cần đưa dự án này sang PostgreSQL trong thời gian ngắn. Nó bỏ qua L0 và toàn bộ L2 · engine internals.
>
> Chưa từng viết SQL → dùng [ROADMAP](../ROADMAP.md), bắt đầu từ [Module 00](../1-sql-foundations/00-sql-basics.md).

Giả định ~8 giờ/tuần. Điều chỉnh theo thời gian bạn có — nhưng **giữ tỷ lệ 30% đọc / 70% code**.

### Tuần 1 — Nền tảng

| Ngày | Việc |
| --- | --- |
| 1 | Đọc [Bối cảnh dự án](01-project-context.md) + [Từ document sang quan hệ](../2-data-modeling/01-mongo-to-relational.md). Dựng Postgres trong Docker. Học 10 lệnh `\` |
| 2 | Bài tập module [Từ document sang quan hệ](../2-data-modeling/01-mongo-to-relational.md) (áp khung 5 câu hỏi, tìm chỗ dữ liệu mâu thuẫn, vẽ ERD) |
| 3 | Đọc [Kiểu dữ liệu](../2-data-modeling/03-data-types.md). Làm bài 2 (chứng minh float sai) và bài 3 (bẫy timezone) |
| 4 | Bài tập module [Kiểu dữ liệu](../2-data-modeling/03-data-types.md) còn lại. Quyết định enum cho 8 tập giá trị |
| 5 | Đọc [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md). Gõ lại bảng `users` + `shops` **bằng tay**, không copy |
| 6–7 | Bài tập module [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md): `resources`, `roles`, `role_grants`, `api_keys`, `carts`, `cart_items` |

**Mốc tuần 1:** có 8 bảng chạy được, và file `test_constraints.sql` với 12 ca cố tình sai — tất cả đều bị chặn đúng.

### Tuần 2 — Thiết kế

| Ngày | Việc |
| --- | --- |
| 1 | Đọc [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md) mục 1–3. Tự quyết định #1 và #2 **trước khi** đọc khuyến nghị |
| 2 | Đọc module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md) mục 4–5. Quyết định #3 và #4. Viết file ADR |
| 3–5 | Viết toàn bộ DDL: products, variations, skus, inventory, orders, discounts, comments |
| 6 | Seed data đầy đủ (bài 4 module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md)) — đây là lúc bạn phát hiện schema thiếu gì |
| 7 | Mở rộng `test_constraints.sql` lên 27 ca. Chạy checklist review schema (mục 4 file này) |

**Mốc tuần 2:** ~20 bảng, seed data thật, và file ADR ghi 4 quyết định + điều kiện đổi ý.

### Tuần 3 — Migration và index

| Ngày | Việc |
| --- | --- |
| 1 | Đọc [DDL và migration](../6-operations/01-ddl-and-migrations.md). **Làm bài 4 (diễn tập lock) ngay** — 10 phút, giá trị cao nhất |
| 2 | Port migration runner sang Postgres (advisory lock, transaction, lock_timeout) |
| 3 | Chuyển DDL thành migration. Test `up → down → up`. Trigger `updated_at` |
| 4 | Đọc [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) mục 1–5. Sinh 500.000 sản phẩm |
| 5 | Bài 2 + 3 module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md): đo trước/sau, bốn thí nghiệm index |
| 6 | Đọc module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) mục 6–9. Bài 4 (chẩn đoán query chậm) |
| 7 | Bài 5: kế hoạch index cho toàn schema, rồi hợp nhất |

**Mốc tuần 3:** migration runner chạy được, và bạn đọc được `EXPLAIN ANALYZE` không cần tra tài liệu.

### Tuần 4 — Truy vấn

| Ngày | Việc |
| --- | --- |
| 1 | Đọc [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md) mục 1–3. Bài 3 (diễn tập fan-out) — **phải tự mắc lỗi này** |
| 2 | Module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md) mục 4–6: window function, `DISTINCT ON`, `LATERAL`. Bài 2 câu 1–5 |
| 3 | Bài 2 câu 6–10. Với mỗi câu, tìm index cần thiết |
| 4 | Module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md) mục 7–8: CTE, `WITH RECURSIVE`, `ON CONFLICT`. Bài 4 + 6 |
| 5 | Module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md) mục 9–10: keyset pagination, `json_agg`. Bài 5 + 7 |
| 6–7 | Bài 1: dịch 10 query từ code hiện tại, `EXPLAIN` từng câu |

**Mốc tuần 4:** viết được query báo cáo phức tạp mà không tra cú pháp, và biết query của mình dùng index nào.

### Tuần 5 — Concurrency (⭐ tuần quan trọng nhất)

| Ngày | Việc |
| --- | --- |
| 1 | Đọc [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 1–4. **Làm bài 1 (tạo bug oversell)** |
| 2 | Bài 2: bốn dị thường × ba isolation level. Lập bảng 4×3 |
| 3 | Module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 5–6. Cài ba cách chống oversell, so sánh |
| 4 | Module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 7–8. Bài 3 (tạo deadlock rồi sửa). Advisory lock |
| 5 | Module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 9–10. Idempotency + luồng checkout hoàn chỉnh |
| 6 | Bài 4: load test 100 request đồng thời. **Phải ra đúng 10 đơn** |
| 7 | Bài 5–7: job dọn reservation, job đối soát, outbox |

**Mốc tuần 5:** luồng checkout chạy đúng dưới tải, có test chứng minh, và bạn hiểu **vì sao** nó đúng.

### Tuần 6 — Tích hợp và vận hành

| Ngày | Việc |
| --- | --- |
| 1 | Đọc [JSONB và full-text](../8-specialized/01-jsonb-and-fulltext.md). Cài full-text tiếng Việt + `unaccent` |
| 2 | Trigram, tìm gần đúng, chiến lược hai tầng. Bài 5 (benchmark ngưỡng ES) |
| 3 | Đọc [Vận hành và tuning](../6-operations/02-ops-and-tuning.md). **Bài 1 (tìm pool size tối ưu)** |
| 4 | Bài 2 (bloat) + bài 3 (transaction dài) + `pg_stat_statements` |
| 5 | Đọc [Tích hợp Node.js](../7-application/01-nodejs-integration.md). Bài 1 + bài 5 (so sánh công cụ) |
| 6 | Bài 2: migrate feature `rbac` đầy đủ, có test |
| 7 | Bài 4: checkout use-case + test concurrency. Chạy toàn bộ checklist |

**Mốc tuần 6:** một feature đã chạy Postgres end-to-end trong app thật, có test, có monitoring.

---

## 2. Bảy bài tập xương sống

Nếu bạn chỉ làm 7 bài tập trong toàn bộ bộ doc, làm 7 bài này. Chúng được chọn vì mỗi bài dạy một thứ **không học được bằng cách đọc**.

| # | Bài | Ở đâu | Dạy bạn gì |
| --- | --- | --- | --- |
| 1 | **Tạo ra bug oversell rồi tự sửa** | [Transaction và concurrency bài 1](../4-transactions/01-transactions-and-concurrency.md#14-bài-tập) | Race condition là thật, và atomic UPDATE giải quyết nó |
| 2 | **Diễn tập lock: ALTER TABLE chặn cả SELECT** | [DDL và migration bài 4](../6-operations/01-ddl-and-migrations.md#10-bài-tập) | Vì sao migration làm sập production |
| 3 | **Phá schema với 27 ca INSERT sai** | [Khóa và ràng buộc bài 5](../2-data-modeling/04-constraints-and-keys.md#13-bài-tập) + module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md) bài 5 | Schema chỉ tốt khi nó **từ chối** dữ liệu rác |
| 4 | **Diễn tập fan-out** | [Mẫu truy vấn nâng cao bài 3](../1-sql-foundations/09-advanced-query-patterns.md#11-bài-tập) | JOIN một-nhiều làm mọi aggregate sai **âm thầm** |
| 5 | **Đo trước/sau khi thêm index** | [Index và EXPLAIN bài 2–3](../5-performance/01-indexing-and-explain.md#11-bài-tập) | Index không phải phép màu; thứ tự cột quyết định |
| 6 | **Tìm pool size tối ưu bằng pgbench** | [Vận hành và tuning bài 1](../6-operations/02-ops-and-tuning.md#10-bài-tập) | Nhiều connection hơn ≠ nhanh hơn |
| 7 | **Load test checkout: 100 request, 10 hàng** | [Tích hợp Node.js bài 4](../7-application/01-nodejs-integration.md#8-bài-tập) | Tổng hợp mọi thứ, và nó là test bảo vệ bug đắt nhất |

Bốn bài đầu có điểm chung: chúng bắt bạn **tự tạo ra lỗi** trước khi học cách tránh. Đó không phải cách học chậm — đó là cách học duy nhất có hiệu quả với loại kiến thức này. Bạn sẽ không bao giờ quên bug mình đã tự tay tạo ra.

---

## 3. Tự đánh giá: bạn đang ở mức nào

Đọc từ trên xuống. Mức của bạn là mức cao nhất mà bạn tick được **hết**.

### Mức 1 — Biết dùng

- [ ] Viết được `CREATE TABLE` với kiểu đúng cho từng cột
- [ ] Biết dùng `numeric` cho tiền, `timestamptz` cho thời gian, và **giải thích được vì sao**
- [ ] Viết được `JOIN`, `GROUP BY`, subquery
- [ ] Biết đặt PK, FK, `UNIQUE`, `NOT NULL`
- [ ] Dùng được `psql` với 10 lệnh meta cơ bản
- [ ] Biết dùng parameter (`$1`) chứ không nối chuỗi vào SQL

### Mức 2 — Thiết kế được

- [ ] Chọn được tách bảng / cột / jsonb bằng khung 5 câu hỏi, và bảo vệ được lựa chọn
- [ ] Chọn `ON DELETE` đúng cho mỗi FK, có lý do
- [ ] Viết được partial unique index cho soft delete và "một mặc định mỗi nhóm"
- [ ] Diễn đạt được ràng buộc điều kiện bằng `CHECK`
- [ ] Biết khi nào cần bảng nối, khi nào `text[]` là đủ
- [ ] Đặt tên nhất quán và đặt tên constraint tường minh
- [ ] Phân biệt được "cần bất biến" (snapshot) và "cần vô định hình" (jsonb)

### Mức 3 — Tối ưu được

- [ ] Đọc `EXPLAIN ANALYZE` và chỉ ra node đắt nhất, **có tính `loops`**
- [ ] Sắp thứ tự cột composite index đúng (equality → sort → range)
- [ ] Nhận ra 5+ lý do index không được dùng
- [ ] Biết khi nào `Seq Scan` là đúng
- [ ] Dùng được `DISTINCT ON`, `LATERAL`, window function ở chỗ phù hợp
- [ ] Nhận ra fan-out khi đọc query
- [ ] Cài được keyset pagination, và biết vì sao `count(*)` đắt
- [ ] Tìm được index không dùng và index trùng lặp

### Mức 4 — Vận hành được

- [ ] Giải thích được lost update và write skew, biết cách chống từng cái
- [ ] Chọn đúng giữa atomic UPDATE / pessimistic / optimistic lock
- [ ] Biết `ORDER BY` trước khi lock để chống deadlock, và **vì sao** nó hiệu quả
- [ ] Viết được migration an toàn: `NOT VALID` → `VALIDATE`, `CONCURRENTLY`, `lock_timeout`
- [ ] Giải thích được expand–contract và nguyên tắc tương thích hai chiều
- [ ] Biết tính pool size, và vì sao nhỏ tốt hơn lớn
- [ ] Hiểu MVCC, bloat, VACUUM, và vì sao transaction dài gây hại toàn hệ thống
- [ ] Cài được idempotency và outbox pattern
- [ ] **Đã tự khôi phục PITR** về một thời điểm cụ thể ([Vận hành và tuning bài 6](../6-operations/02-ops-and-tuning.md#10-bài-tập)) và nói được RTO/RPO của mình **bằng số**
- [ ] Biết backup phải gồm cả role/quyền (`pg_dumpall --globals-only`), và vì sao replica không phải là backup

### Mức 5 — Ra quyết định kiến trúc

- [ ] Quyết định được jsonb vs cột vs bảng, với **ngưỡng số** cụ thể
- [ ] Quyết định được Postgres full-text vs Elasticsearch, dựa trên benchmark tự đo
- [ ] Thiết kế được chiến lược migration nhiều tháng, có rollback ở mọi bước
- [ ] Biết khi nào **không** partition, **không** thêm replica, **không** dùng Serializable
- [ ] Viết được ADR: quyết định + đánh đổi + **điều kiện đổi ý**
- [ ] Nói được khi nào MongoDB là lựa chọn đúng hơn Postgres
- [ ] Nghĩ được về việc "tối ưu này chuyển tải sang tài nguyên nào, và nó có dễ scale không"

**Sau 6 tuần theo lộ trình này, mục tiêu thực tế là mức 3 vững và chạm được phần đầu mức 4** (concurrency, migration an toàn, pool, VACUUM). Phần còn lại của mức 4 — khôi phục backup, replication, xử lý sự cố — cần thêm thời gian ở [Track 6 · Operations](../6-operations/) và va chạm với hệ thống đang chạy thật. Mức 5 càng vậy — nó đến từ kinh nghiệm, không từ tài liệu.

---

## 4. Checklist review schema

Dùng trước khi coi schema là xong. Cũng dùng khi review schema của người khác.

### Tính đúng đắn
- [ ] Mọi bảng có primary key
- [ ] Mọi FK có `ON DELETE` tường minh
- [ ] Mọi natural key nghiệp vụ có `UNIQUE` (không chỉ có surrogate `id`)
- [ ] Soft delete + partial unique index cho mọi cột unique
- [ ] Không có cột nullable mà "không biết" không phải trạng thái hợp lệ
- [ ] Mọi comment mô tả bất biến đã **được thử** biến thành constraint
- [ ] Không có hai cột biểu diễn cùng một sự thật (`isDeleted` + `deletedAt`)
- [ ] Không có hai boolean biểu diễn một trạng thái (`isDraft` + `isPublished`)

### Kiểu dữ liệu
- [ ] Không `float`/`double precision` cho tiền — **kiểm tra lại lần nữa**
- [ ] Không `timestamp` (chỉ `timestamptz`, hoặc `date` khi đúng nghiệp vụ)
- [ ] Không `char(n)` trừ mã ISO
- [ ] `jsonb` không `json`, và mỗi cột jsonb có lý do viết ra được
- [ ] Mọi array đã qua test 3 câu (module [Kiểu dữ liệu](../2-data-modeling/03-data-types.md) mục 8)
- [ ] Chuỗi rỗng vs NULL: đã chọn một cách và **nhất quán toàn schema**

### Hiệu năng
- [ ] **Mọi** cột FK có index (chỗ hay quên nhất)
- [ ] Bảng nối có index cho **cả hai** chiều
- [ ] Mọi query đã biết có index phù hợp
- [ ] Không có mảng/jsonb có thể lớn dần vô hạn
- [ ] Cột dẫn xuất được cache có constraint + kế hoạch đối soát

### Bảo trì
- [ ] Đặt tên nhất quán tuyệt đối
- [ ] Mọi constraint có tên đọc log là hiểu
- [ ] `COMMENT ON` cho mọi bảng và cột không tự giải thích
- [ ] ADR ghi các quyết định và điều kiện đổi ý
- [ ] Migration có rollback đã test

### Câu hỏi cuối
> **Một kỹ sư mới có hiểu được nghiệp vụ chỉ bằng cách đọc `\d` từng bảng không?**

---

## 5. Checklist review query

- [ ] Dùng parameter (`$1`), không nối chuỗi
- [ ] Identifier động (`ORDER BY`) qua **allowlist**
- [ ] Điều kiện lọc bảng phải của `LEFT JOIN` nằm trong `ON`, không trong `WHERE`
- [ ] Không có fan-out (JOIN một-nhiều rồi aggregate)
- [ ] Cột trong `WHERE` không bị bọc hàm (hoặc đã có expression index)
- [ ] Kiểu parameter khớp kiểu cột (không cast ngầm)
- [ ] Mọi phép chia có `nullif(..., 0)` ở mẫu số
- [ ] `ORDER BY` có cột unique làm tie-breaker (nếu phân trang)
- [ ] Có `LIMIT` — hoặc bạn **chắc chắn** kết quả bị chặn
- [ ] `date_trunc` theo ngày đã chuyển timezone địa phương
- [ ] `jsonb_agg` có `COALESCE(..., '[]')`
- [ ] `to_tsvector` có `coalesce(col, '')`
- [ ] Đã chạy `EXPLAIN (ANALYZE, BUFFERS)` và hiểu kế hoạch
- [ ] `rows` dự đoán không lệch thực tế quá 10×
- [ ] Không có `Sort` với `Disk`
- [ ] Không có `Nested Loop` với `loops` lớn

---

## 6. Checklist review migration

- [ ] Có `SET lock_timeout` và `statement_timeout`
- [ ] Trong transaction (hoặc `transactional = false` có lý do)
- [ ] Không có thao tác trong danh sách ⚠️ của [DDL và migration mục 3](../6-operations/01-ddl-and-migrations.md#3-bảng-tra-thao-tác-nào-an-toàn-thao-tác-nào-không) mà không dùng công thức an toàn
- [ ] `CREATE INDEX` ở production dùng `CONCURRENTLY`
- [ ] Constraint mới dùng `NOT VALID` → `VALIDATE`
- [ ] `SET NOT NULL` theo công thức 2 (CHECK trước)
- [ ] Backfill theo lô, không `UPDATE` một lần
- [ ] Idempotent (`IF NOT EXISTS` / `IF EXISTS`) nếu có thể
- [ ] Có `down()` và **đã test** `up → down → up`
- [ ] Migration schema và migration dữ liệu ở file riêng
- [ ] Thay đổi phá vỡ tương thích → đã có kế hoạch expand–contract
- [ ] Không sửa migration đã chạy ở production
- [ ] Đã đo thời gian trên bản copy có **cùng lượng dữ liệu** với production

---

## 7. Hai mươi bốn câu hỏi phỏng vấn thật

Đây là câu hỏi thật cho vị trí backend/senior. Tự trả lời **thành tiếng**, không đọc lại doc. Nếu bạn giải thích được cho một người khác hiểu, bạn thật sự biết.

### Nền tảng
1. `timestamp` và `timestamptz` khác nhau ở đâu về **bản chất**? Vì sao luôn chọn cái thứ hai?
2. Vì sao không dùng `float` cho tiền? Cho một ví dụ cụ thể sai như thế nào.
3. `NULL = NULL` trả về gì? Ba chỗ mà `NULL` gây bug bất ngờ?
4. `char(n)`, `varchar(n)`, `text` — khác nhau thế nào về hiệu năng ở Postgres?

### Thiết kế
5. Khi nào chuẩn hóa, khi nào snapshot? Lấy ví dụ giỏ hàng và đơn hàng.
6. Ba lý do kỹ thuật khiến mảng lớn dần vô hạn là anti-pattern?
7. `uuid` vs `bigint` cho khóa chính — đánh đổi gì? Bạn chọn gì cho marketplace, vì sao?
8. Khi nào dùng jsonb, khi nào là dấu hiệu bạn đang trốn việc thiết kế?
9. Vì sao `ref` của Mongoose và `FOREIGN KEY` là hai thứ khác **loại**, không phải hai cách viết cùng một thứ?

### Index
10. Cho index `(a, b, c)`: query `WHERE b = 1 AND c = 2` có dùng được không? Vì sao?
11. Thứ tự cột trong composite index quyết định theo quy tắc gì? Vì sao cột range đứng cuối?
12. Kể 5 lý do index không được dùng dù đã tạo.
13. Khi nào `Seq Scan` là lựa chọn **đúng**?
14. Vì sao FK không tự tạo index ở phía con, và hậu quả là gì?

### Concurrency
15. Mô tả lost update bằng timeline. Ba cách chống, và bạn chọn cách nào cho tồn kho?
16. Write skew là gì? Vì sao `FOR UPDATE` không chặn được nó?
17. Deadlock xảy ra thế nào? Cách chống hiệu quả nhất và **vì sao** nó hiệu quả?
18. Vì sao không publish Kafka trong transaction? Outbox giải quyết thế nào, và nó cho đảm bảo gì?

### Vận hành
19. Vì sao `ALTER TABLE ADD COLUMN` mất 3ms lại có thể làm sập hệ thống 5 phút?
20. Vì sao pool size 10 tốt hơn pool size 100? Và vì sao một transaction mở 2 giờ gây bloat trên **toàn** database?

21. Chiến lược backup của bạn cho RPO và RTO bao nhiêu? Bạn **biết** con số đó bằng cách nào?
22. 14:32 có người chạy `UPDATE products SET price = 0` thiếu `WHERE`. Kể từng bước khôi phục.
23. Bạn có read replica. Rủi ro gì khi đọc từ nó, và vì sao replica **không** phải là backup?
24. Transaction ID wraparound là gì? Dấu hiệu sớm, và những gì có thể làm autovacuum không freeze được?

Câu 19 và 20 là hai câu phân biệt rõ nhất giữa người đã vận hành hệ thống thật và người chỉ đọc tài liệu.

<details>
<summary>Ý chính cần có trong câu trả lời 21–24</summary>

**21.** `pg_dump` chỉ về được thời điểm dump (RPO = khoảng cách giữa hai lần dump). PITR = base backup + WAL archive: RPO cỡ `archive_timeout` (hoặc gần 0 nếu stream WAL liên tục), RTO = thời gian chép base backup + replay WAL. "Biết bằng cách nào" là phần chấm điểm: bằng **diễn tập khôi phục định kỳ** có bấm giờ — không phải bằng ước lượng. Thêm điểm nếu nhắc `pg_dumpall --globals-only` và công cụ như pgBackRest/WAL-G.

**22.** Không khôi phục đè primary. Dựng cluster mới từ base backup, `restore_command` lấy WAL từ archive, `recovery_target_time = '14:31:59'`, `recovery.signal`, để nó promote. Kiểm tra dữ liệu ở đó, rồi **trích dữ liệu đúng đưa ngược về** primary (vì primary có cả các ghi hợp lệ sau 14:32 mà bạn không muốn mất). Đo thời gian toàn bộ — đó là RTO thật.

**23.** Replication lag → user không thấy dữ liệu vừa ghi; xử lý bằng đọc primary sau khi ghi, hoặc `synchronous_commit = remote_apply` (`on` chưa đủ — nó không chờ replica áp). Replica không phải backup: `DROP TABLE` hay `UPDATE` thiếu `WHERE` được replicate sang ngay trong vài millisecond. Thêm điểm: `hot_standby_feedback`/replication slot có thể giữ xmin và làm **primary** phình.

**24.** XID là số 32-bit (~2,1 tỷ giá trị xoay vòng); hàng cũ phải được VACUUM "freeze" trước khi XID quay vòng, nếu không Postgres dừng cấp XID — **từ chối mọi ghi**. Theo dõi `age(datfrozenxid)`; autovacuum bắt đầu freeze bắt buộc ở 200 triệu (`autovacuum_freeze_max_age`). Thủ phạm chặn freeze: transaction dài đã có XID, prepared transaction bị bỏ quên, replication slot không dùng nhưng còn giữ xmin, autovacuum bị hủy liên tục hoặc ngân sách I/O (`autovacuum_vacuum_cost_limit`) quá thấp.

</details>

---

## 8. Mười lỗi phổ biến nhất

Xếp theo **tần suất × mức thiệt hại**. Đọc lại danh sách này mỗi khi bắt đầu một schema mới.

| # | Lỗi | Hậu quả | Đọc |
| --- | --- | --- | --- |
| 1 | Dùng `float` cho tiền | Sai số cộng dồn, báo cáo lệch, kế toán không đối chiếu được | [Kiểu dữ liệu](../2-data-modeling/03-data-types.md#2-tiền--kiểu-quan-trọng-nhất-và-cũng-bị-làm-sai-nhiều-nhất) |
| 2 | Mẫu "đọc rồi ghi" cho tồn kho | **Oversell** — bug đắt nhất của e-commerce | [Transaction](../4-transactions/01-transactions-and-concurrency.md#4-lost-update-bug-làm-bán-quá-tồn-kho) |
| 3 | Quên index cột FK | `DELETE` hàng cha quét toàn bộ bảng con | [Ràng buộc](../2-data-modeling/04-constraints-and-keys.md#6-foreign-key-và-năm-hành-vi-on-delete) |
| 4 | `ALTER TABLE` không `lock_timeout` | Sập lan khi có query dài đang chạy | [Migration](../6-operations/01-ddl-and-migrations.md#2-lock-vì-sao-alter-table-làm-sập-production) |
| 5 | `CREATE INDEX` không `CONCURRENTLY` ở production | Chặn mọi ghi suốt thời gian build | [Migration](../6-operations/01-ddl-and-migrations.md#3-bảng-tra-thao-tác-nào-an-toàn-thao-tác-nào-không) |
| 6 | Quên `client.release()` | Pool cạn → toàn bộ API treo | [Transaction](../4-transactions/01-transactions-and-concurrency.md#11-transaction-trong-nodejs--những-cái-bẫy) |
| 7 | Dùng `pool.query` thay `client.query` trong transaction | Atomicity bị phá **âm thầm** | [Transaction](../4-transactions/01-transactions-and-concurrency.md#11-transaction-trong-nodejs--những-cái-bẫy) |
| 8 | Fan-out: JOIN nhiều bảng con rồi aggregate | Mọi con số sai, và **trông như đúng** | [JOIN từ nguyên lý](../1-sql-foundations/04-joins-from-first-principles.md#5-bẫy-2--fan-out-khi-join-nhân-bản-dữ-liệu) |
| 9 | `timestamp` thay `timestamptz` | Flash sale mở sai giờ; báo cáo lệch múi giờ | [Kiểu dữ liệu](../2-data-modeling/03-data-types.md#5-thời-gian-timestamptz-và-cái-bẫy-timezone) |
| 10 | `UNIQUE` thường + soft delete | User không đăng ký lại được bằng email đã xóa | [Ràng buộc](../2-data-modeling/04-constraints-and-keys.md#5-unique-và-partial-unique-index) |

Chú ý các lỗi 2, 7, 8 có điểm chung: **chúng không báo lỗi**. Hệ thống chạy, log sạch, và dữ liệu sai. Đó là loại lỗi đắt nhất, và đó là lý do các bài tập "tự tạo ra lỗi" ở mục 2 quan trọng đến vậy.

---

## 9. Đi tiếp từ đây

### Kiến thức bộ doc này **chưa** bao gồm

Tôi giới hạn bộ doc ở những gì bạn cần cho dự án này. Một số chủ đề dưới đây đã có chỗ trong [ROADMAP](../ROADMAP.md) và đang được lên kế hoạch (📝); số còn lại nằm ngoài phạm vi — tự tìm hiểu khi bạn cần:

| Chủ đề | Khi nào cần | Trong bộ doc |
| --- | --- | --- |
| **Row-Level Security (RLS)** | Multi-tenant thật, hoặc dùng Supabase/PostgREST | 📝 L4 · Bảo mật |
| **PL/pgSQL sâu** | Logic nghiệp vụ phức tạp trong DB (thường nên tránh, nhưng đôi khi đúng) | Ngoài phạm vi |
| **Logical replication** | Sync sang data warehouse, hoặc migrate không downtime giữa hai Postgres | 📝 L4 · Replication, Nâng cấp không downtime |
| **CDC với Debezium** | Sync Postgres → Elasticsearch/Kafka mà không dual-write | 📝 L5 · Kiến trúc dữ liệu phân tán |
| **Citus / sharding** | Vượt khả năng một node ghi | 📝 L5 · Scale ghi |
| **TimescaleDB** | Dữ liệu chuỗi thời gian (metrics, event log) quy mô lớn | 📝 L5 · Extension |
| **pgvector** | Tìm kiếm semantic, RAG, recommendation bằng embedding | 📝 L5 · Extension |
| **PostGIS** | Tính khoảng cách giao hàng, tìm shop gần nhất | 📝 L5 · Extension |
| **`pg_repack`** | Dọn bloat ở production không downtime | Nhắc tới ở [Vận hành và tuning](../6-operations/02-ops-and-tuning.md), chưa có bài riêng |

Trong dự án này, **pgvector** và **PostGIS** là hai cái có khả năng cần nhất: gợi ý sản phẩm tương tự, và tính phí ship theo khoảng cách.

### Ba nguồn đáng đọc

1. **Tài liệu chính thức PostgreSQL** — nghiêm túc, nó là tài liệu tốt nhất trong giới database. Khi bạn có câu hỏi cụ thể, đọc nó trước Stack Overflow. Nhớ chọn đúng version.
2. **`Use The Index, Luke`** (use-the-index-luke.com) — sách miễn phí về index, giải thích B-tree và thứ tự cột rõ hơn bất kỳ nguồn nào khác.
3. **Blog của Hussein Nasser, Postgres Weekly, planet.postgresql.org** — theo dõi để biết tính năng mới và các bài học từ hệ thống thật.

### Một lời cuối

Bộ doc này dạy bạn **cách suy nghĩ**, không dạy bạn **đáp án**. Điều đó có nghĩa là:

- Khi bạn gặp một tình huống tôi không nói tới, bạn có khung để tự quyết
- Khi tôi đưa khuyến nghị mà hoàn cảnh của bạn khác, **bạn nên chọn khác** — và giờ bạn lập luận được vì sao
- Khi ai đó nói "phải làm thế này", bạn hỏi được "trong điều kiện nào?"

Câu hỏi đáng mang theo, và nó áp dụng cho mọi quyết định kỹ thuật chứ không riêng database:

> **"Tôi đang đánh đổi gì để lấy gì, và điều gì sẽ làm lựa chọn này trở thành sai?"**

Nếu trả lời được câu đó cho mỗi quyết định trong schema của mình, bạn không còn là người học PostgreSQL nữa. Bạn là người thiết kế hệ thống dữ liệu, và PostgreSQL chỉ là công cụ bạn dùng.

---

**Quay lại:** [ROADMAP](../ROADMAP.md) · [Bối cảnh dự án](01-project-context.md) · [Chỉ mục](../README.md)

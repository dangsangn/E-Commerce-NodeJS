# Lộ trình từ zero đến Database Expert

> Tài liệu này là **bản đồ khoảng 8 tháng**. Nó không dạy kiến thức — nó nói cho bạn biết **học gì, theo thứ tự nào, và làm sao biết mình đã thật sự nắm được**.
>
> Đọc một lần cho hết, rồi quay lại mỗi khi xong một cấp độ.

---

## Mục lục

1. [Expert nghĩa là gì — định nghĩa thành thật](#1-expert-nghĩa-là-gì--định-nghĩa-thành-thật)
2. [Bản đồ 6 cấp độ](#2-bản-đồ-6-cấp-độ)
3. [Kiểm tra đầu vào — bạn nên bắt đầu từ đâu](#3-kiểm-tra-đầu-vào--bạn-nên-bắt-đầu-từ-đâu)
4. [Chi tiết từng cấp độ](#4-chi-tiết-từng-cấp-độ)
5. [Phương pháp học — thứ quyết định bạn có tới đích không](#5-phương-pháp-học--thứ-quyết-định-bạn-có-tới-đích-không)
6. [Lịch học mẫu](#6-lịch-học-mẫu)
7. [Bảy dự án thực hành](#7-bảy-dự-án-thực-hành)
8. [Cách tự đánh giá](#8-cách-tự-đánh-giá)

---

## 1. Expert nghĩa là gì — định nghĩa thành thật

Trước khi vạch lộ trình, phải định nghĩa đích. Nếu không, bạn sẽ học mãi mà không biết mình đã tới chưa.

**Database expert KHÔNG phải là:**

| Ngộ nhận | Vì sao sai |
| --- | --- |
| Thuộc nhiều cú pháp SQL | Cú pháp tra được trong 10 giây. Không ai trả lương cho việc nhớ |
| Biết nhiều loại database | Biết rộng mà nông thì không giải được bài toán khó nào |
| Tối ưu được query chậm | Đây là **một kỹ năng**, không phải toàn bộ nghề |
| Có chứng chỉ | Chứng chỉ đo kiến thức đã chuẩn hóa, không đo khả năng ra quyết định |

**Database expert LÀ người có bốn năng lực này:**

```
1. MÔ HÌNH HÓA
   Nhìn một nghiệp vụ mơ hồ → ra được schema đúng, chịu được thay đổi 3 năm sau.

2. DỰ ĐOÁN
   Nhìn một câu query → biết nó sẽ chạy thế nào ở 10 triệu hàng, TRƯỚC khi chạy.
   Năng lực này đòi hỏi hiểu engine bên trong, không chỉ hiểu SQL.

3. CHẨN ĐOÁN
   Hệ thống chậm/sai lúc 2 giờ sáng → tìm ra nguyên nhân gốc bằng phương pháp,
   không phải bằng đoán mò hay thử ngẫu nhiên.

4. ĐÁNH ĐỔI
   Biết mình đang đổi gì lấy gì, và nói được điều kiện nào làm lựa chọn đó thành sai.
```

Năng lực **2** là ranh giới rõ nhất giữa senior và expert. Senior sửa được query chậm sau khi nó chậm. Expert biết nó sẽ chậm trước khi deploy — vì họ hiểu điều gì đang xảy ra bên dưới.

Năng lực **4** là ranh giới giữa expert và người chỉ giỏi kỹ thuật. Câu *"tùy tình huống"* chỉ có giá trị khi bạn nói được **tùy vào cái gì**.

> **Thước đo cuối cùng:** bạn có thể **ngồi trong một buổi design review và câu hỏi của bạn làm thay đổi thiết kế** — vì bạn thấy trước hậu quả mà người khác chưa thấy.

---

## 2. Bản đồ 6 cấp độ

```
                                                    ┌─────────────────────┐
                                                    │  L5 · CHUYÊN SÂU    │
                                                    │  Kiến trúc dữ liệu  │
                                                    │  Liên tục           │
                                                    └──────────▲──────────┘
                                          ┌─────────────────────┴──────────┐
                                          │  L4 · VẬN HÀNH PRODUCTION      │
                                          │  Backup, replication, sự cố    │
                                          │  ~6 tuần                       │
                                          └─────────────────▲──────────────┘
                                ┌──────────────────────────┴───────────────┐
                                │  L3 · ĐỒNG THỜI & HIỆU NĂNG              │
                                │  Transaction, lock, tuning có phương pháp│
                                │  ~8 tuần                                 │
                                └────────────────▲─────────────────────────┘
                      ┌──────────────────────────┴──────────────────────┐
                      │  L2 · BÊN TRONG ENGINE                          │
                      │  Storage, index internals, query planner, MVCC  │
                      │  ~6 tuần   ← ĐÂY LÀ CẤP ĐỘ TẠO RA EXPERT        │
                      └────────────────▲────────────────────────────────┘
            ┌──────────────────────────┴────────────────────────┐
            │  L1 · THIẾT KẾ DỮ LIỆU                            │
            │  Mô hình quan hệ, chuẩn hóa, ràng buộc, ERD       │
            │  ~5 tuần                                          │
            └────────────────▲──────────────────────────────────┘
  ┌──────────────────────────┴──────────────────────┐
  │  L0 · NGÔN NGỮ SQL                              │
  │  Từ SELECT đến window function. Nền của mọi thứ │
  │  ~7 tuần                                        │
  └─────────────────────────────────────────────────┘
```

**Tổng: ~32 tuần học nghiêm túc** (khoảng 8 tháng với 8–10 giờ/tuần), rồi L5 là học suốt đời.

### Cấp độ và thư mục

Thư mục đánh số theo **chủ đề**, cấp độ đánh số theo **thứ tự học**. Bảng này là nguồn sự thật duy nhất khi hai thứ có vẻ lệch nhau:

| Cấp | Học những gì | Ở đâu |
| --- | --- | --- |
| L0 | Ngôn ngữ SQL | `1-sql-foundations/` 00 → 10 |
| L1 | Thiết kế dữ liệu | `2-data-modeling/` |
| L2 | Bên trong engine | `3-engine-internals/` |
| L3 | Đồng thời, ứng dụng, hiệu năng | `4-transactions/` → `7-application/01` → `5-performance/` |
| L4 | Vận hành production | `6-operations/` |
| L5 | Chuyên sâu | `8-specialized/` · `7-application/02–03` |

### Vì sao thứ tự này, không phải thứ tự khác

Ba nguyên tắc chi phối thứ tự:

**① Ngôn ngữ trước mô hình.** Bạn cần đọc/viết SQL thành thạo trước khi bàn chuyện thiết kế — vì mọi thảo luận thiết kế đều diễn đạt bằng SQL. Học thiết kế mà chưa thạo SQL giống như học viết văn khi chưa thuộc mặt chữ.

**② Mô hình trước engine.** Hiểu *dữ liệu nên được tổ chức thế nào* trước khi hiểu *máy lưu nó ra sao*. Ngược lại sẽ dẫn tới tối ưu sớm — bạn sẽ chọn cấu trúc vì nó "nhanh" thay vì vì nó "đúng", và trả giá về sau.

**③ Engine trước hiệu năng.** Đây là điểm **quan trọng nhất và hay bị làm ngược nhất**.

> Hầu hết người học nhảy thẳng vào "tối ưu query" mà không hiểu engine. Kết quả: họ học được **một tập mẹo** ("thêm index vào cột trong WHERE") thay vì **một mô hình tư duy**.
>
> Mẹo hỏng khi gặp tình huống ngoài dự kiến. Mô hình tư duy thì không.
>
> Đó là lý do **L2 là cấp độ tạo ra expert**. Người dừng ở L1 là người dùng database giỏi. Người qua được L2 là người *hiểu* database.

---

## 3. Kiểm tra đầu vào — bạn nên bắt đầu từ đâu

Đừng học lại thứ bạn đã biết. Trả lời trung thực; **nếu phải ngập ngừng thì tính là chưa biết**.

> **Chưa từng viết SQL?** Bỏ qua bài kiểm tra này. Dựng [DB thực hành](./labs/01-setup.md) rồi vào thẳng [Module 00 · SQL cơ bản](./1-sql-foundations/00-sql-basics.md). Quay lại đây khi đã xong track 1 để tự đo mình.

### Bỏ qua được L0 nếu bạn trả lời được hết:

1. Vì sao `WHERE` không dùng được alias đặt ở `SELECT`, nhưng `ORDER BY` thì được?
2. `NULL = NULL` trả về gì? Vì sao `WHERE price > 100` bỏ sót hàng có `price IS NULL`?
3. `LEFT JOIN` + điều kiện ở `WHERE` khác gì so với đặt điều kiện đó ở `ON`?
4. `COUNT(*)` và `COUNT(col)` khác nhau ở đâu?
5. `HAVING` tồn tại để làm gì, khi đã có `WHERE`?
6. Vì sao `row_number() OVER (...)` không dùng được trong `WHERE`?
7. JOIN một–nhiều rồi `SUM` thì con số sai thế nào, và vì sao?

### Bỏ qua được L1 nếu:

8. Giải thích được 3NF bằng lời, không đọc định nghĩa sách
9. Biết khi nào **cố ý** phá chuẩn hóa, và ba điều kiện để việc đó hợp lệ
10. Chọn được `ON DELETE` đúng cho một FK mới, có lý do
11. Biết vì sao tiền không bao giờ dùng `float`

### Bỏ qua được L2 nếu:

12. Mô tả được cấu trúc một **page 8KB** của PostgreSQL *(module Storage còn 📝 — tạm thời phần `ctid`, fillfactor, page pruning và visibility map trong [MVCC](./3-engine-internals/01-mvcc.md) là đủ để trả lời)*
13. Giải thích được vì sao `UPDATE` sinh ra **hàng chết**, và nó liên quan gì tới `VACUUM`
14. Nói được planner dùng gì để **ước lượng số hàng**, và chuyện gì xảy ra khi ước lượng sai
15. Phân biệt được Nested Loop / Hash Join / Merge Join và biết khi nào planner chọn cái nào

### Bỏ qua được L3 nếu:

16. Vẽ được timeline của **lost update**, và biết ba cách chống
17. Giải thích được **write skew** và vì sao chỉ `SERIALIZABLE` chặn được
18. Biết vì sao một `ALTER TABLE` mất 3ms có thể làm sập hệ thống 5 phút

**Cách chấm:** trả lời trọn vẹn từ câu 1–7 → bắt đầu L1. Trọn 1–11 → L2. Trọn 1–15 → L3.

> Nếu bạn đang tự nhủ *"câu 12–15 tôi chưa từng nghĩ tới"* — đó là bình thường và đó chính là **khoảng cách giữa senior và expert**. L2 sinh ra để lấp khoảng đó.

---

## 4. Chi tiết từng cấp độ

Ký hiệu: ✅ đã có tài liệu · 📝 sẽ viết tiếp

### 🟢 L0 — Ngôn ngữ SQL (~7 tuần)

**Mục tiêu:** đọc bất kỳ câu SQL nào và biết nó làm gì. Viết được truy vấn phức tạp mà không tra cú pháp.

| # | Module | Trạng thái |
| --- | --- | --- |
| 0 | [**SQL cơ bản** — cho người chưa từng viết SQL](./1-sql-foundations/00-sql-basics.md) | ✅ |
| 1 | [Mô hình quan hệ — vì sao SQL tồn tại](./1-sql-foundations/01-relational-model.md) | ✅ |
| 2 | [**Thứ tự xử lý logic** — mental model quan trọng nhất](./1-sql-foundations/02-logical-query-processing.md) | ✅ ⭐ |
| 3 | [NULL và logic ba giá trị](./1-sql-foundations/03-null-and-three-valued-logic.md) | ✅ ⭐ |
| 4 | [JOIN từ nguyên lý](./1-sql-foundations/04-joins-from-first-principles.md) | ✅ ⭐ |
| 5 | [Gom nhóm và tổng hợp](./1-sql-foundations/05-aggregation-and-grouping.md) | ✅ |
| 6 | [Subquery và CTE](./1-sql-foundations/06-subqueries-and-ctes.md) | ✅ |
| 7 | [Window function](./1-sql-foundations/07-window-functions.md) | ✅ |
| 8 | [Ghi dữ liệu: INSERT/UPDATE/DELETE/UPSERT](./1-sql-foundations/08-dml-and-upsert.md) | ✅ |
| 9 | [Mẫu truy vấn nâng cao](./1-sql-foundations/09-advanced-query-patterns.md) | ✅ |
| 10 | [**Dự án 1 — 50 truy vấn**](./1-sql-foundations/10-project-50-queries.md) có đáp số tự chấm | ✅ |

**Lên cấp khi:** trả lời được cả 7 câu ở mục 3, và làm đúng ít nhất **45/50** câu của [Dự án 1](./1-sql-foundations/10-project-50-queries.md).

---

### 🔵 L1 — Thiết kế dữ liệu (~5 tuần)

**Mục tiêu:** nhìn một nghiệp vụ → ra schema đúng, và bảo vệ được từng quyết định.

| # | Module | Trạng thái |
| --- | --- | --- |
| 1 | [Từ document sang quan hệ](./2-data-modeling/01-mongo-to-relational.md) | ✅ |
| 2 | [Database diagram toàn dự án](./2-data-modeling/02-database-diagram.md) | ✅ |
| 3 | [Kiểu dữ liệu](./2-data-modeling/03-data-types.md) | ✅ |
| 4 | [Khóa và ràng buộc](./2-data-modeling/04-constraints-and-keys.md) | ✅ |
| 5 | [Workshop thiết kế schema](./2-data-modeling/05-schema-design-workshop.md) | ✅ |
| 6 | Chuẩn hóa 1NF→BCNF một cách hình thức | 📝 |
| 7 | Anti-pattern thiết kế (EAV, polymorphic FK, god table) | 📝 |
| 8 | Mô hình hóa thời gian: temporal table, slowly changing dimension | 📝 |
| ★ | [**Capstone thiết kế** — đặt phòng · sổ cái kép · SaaS multi-tenant · news feed](./2-data-modeling/capstones/) | ✅ |

**Lên cấp khi:** thiết kế được schema cho một nghiệp vụ mới hoàn toàn, có ADR ghi lại đánh đổi — cụ thể: đạt **≥ 14/20** rubric ở ít nhất một [capstone](./2-data-modeling/capstones/).

---

### 🟣 L2 — Bên trong engine (~6 tuần) ⭐ **cấp độ tạo ra expert**

**Mục tiêu:** nhìn query → dự đoán được nó chạy thế nào, **trước khi** chạy.

Ba module đầu là **lõi bắt buộc**: chúng đủ để đọc hiểu mọi `EXPLAIN` và mở khóa L3. Bốn module sau là phần đào sâu.

| # | Module | Trạng thái |
| --- | --- | --- |
| 1 | [**MVCC**: phiên bản hàng, xmin/xmax, snapshot, VACUUM, wraparound](./3-engine-internals/01-mvcc.md) | ✅ ⭐ |
| 2 | [**Planner và statistics**: cost model, ước lượng số hàng, vì sao chọn sai](./3-engine-internals/02-planner-and-statistics.md) | ✅ ⭐ |
| 3 | [**Thuật toán JOIN**: nested loop / hash / merge, khi nào chọn cái nào](./3-engine-internals/03-join-algorithms.md) | ✅ ⭐ |
| 4 | Storage: page 8KB, tuple header, TOAST, fillfactor | 📝 |
| 5 | B-tree internals: cấu trúc, page split, deduplication | 📝 |
| 6 | GIN / GiST / BRIN / Hash — cơ chế bên trong | 📝 |
| 7 | WAL: cơ chế ghi, checkpoint, full page write | 📝 |

**Lên cấp khi:** đọc một `EXPLAIN (ANALYZE, BUFFERS)` 30 dòng và giải thích được **từng** node, kể cả vì sao planner chọn node đó.

---

### 🟠 L3 — Đồng thời & hiệu năng (~8 tuần)

**Mục tiêu:** hệ thống đúng và nhanh khi có 1000 người dùng cùng lúc.

Học theo đúng thứ tự trong bảng: **đúng trước** (transaction), **nối vào ứng dụng** (Node.js), rồi mới **nhanh** (index, tuning).

| # | Module | Trạng thái |
| --- | --- | --- |
| 1 | [Transaction và concurrency](./4-transactions/01-transactions-and-concurrency.md) | ✅ ⭐ |
| 2 | Lock sâu: 8 mức table lock, row lock, predicate lock | 📝 |
| 3 | Deadlock: phát hiện, phân tích log, thiết kế phòng tránh | 📝 |
| 4 | [Tích hợp Node.js: pool, tham số hóa, truyền transaction qua các tầng](./7-application/01-nodejs-integration.md) | ✅ |
| 5 | [Index và EXPLAIN — áp dụng vào query thật](./5-performance/01-indexing-and-explain.md) | ✅ ⭐ |
| 6 | Phương pháp tuning: USE, RED, đo trước khi sửa | 📝 |
| 7 | Chống mẫu hiệu năng: N+1, SELECT *, OFFSET sâu, hàm bọc cột | 📝 |
| 8 | Benchmark đúng cách: pgbench, dữ liệu thật, đọc kết quả | 📝 |
| 9 | Connection pooling sâu: PgBouncer, chế độ, cạm bẫy | 📝 |

**Lên cấp khi:** nhận một hệ thống chậm lạ và tìm ra nguyên nhân gốc **bằng phương pháp**, không đoán.

---

### 🔴 L4 — Vận hành production (~6 tuần)

**Mục tiêu:** giữ database sống, an toàn, khôi phục được.

| # | Module | Trạng thái |
| --- | --- | --- |
| 1 | [DDL và migration an toàn](./6-operations/01-ddl-and-migrations.md) | ✅ |
| 2 | [Vận hành và tuning](./6-operations/02-ops-and-tuning.md) | ✅ |
| 3 | Backup & PITR: diễn tập khôi phục thật, đo RTO/RPO | 📝 |
| 4 | Replication: streaming, logical, failover, split-brain | 📝 |
| 5 | Monitoring: chỉ số nào quan trọng, ngưỡng cảnh báo | 📝 |
| 6 | Nâng cấp version không downtime | 📝 |
| 7 | Bảo mật: RLS, mã hóa, audit, nguyên tắc quyền tối thiểu | 📝 |
| 8 | Điều tra sự cố: quy trình, công cụ, viết postmortem | 📝 |

**Lên cấp khi:** tự khôi phục được database về **một thời điểm cụ thể trong quá khứ** và biết chính xác RTO/RPO của mình.

---

### ⚫ L5 — Chuyên sâu & kiến trúc (liên tục)

**Mục tiêu:** chọn đúng công cụ và kiến trúc cho bài toán dữ liệu.

| # | Module | Trạng thái |
| --- | --- | --- |
| 1 | [JSONB và full-text search](./8-specialized/01-jsonb-and-fulltext.md) | ✅ |
| 2 | ORM sâu: lợi và hại *(track 7)* | 📝 |
| 3 | Kiến trúc tầng dữ liệu: repository, unit of work, CQRS *(track 7)* | 📝 |
| 4 | Partitioning: chiến lược, pruning, bảo trì | 📝 |
| 5 | Scale ghi: sharding, Citus, đánh đổi | 📝 |
| 6 | OLTP vs OLAP: star schema, data warehouse, ETL/ELT | 📝 |
| 7 | Extension: PostGIS, pgvector, TimescaleDB | 📝 |
| 8 | Chọn database: khi nào **không** dùng quan hệ | 📝 |
| 9 | Kiến trúc dữ liệu phân tán: CAP, saga, event sourcing, CDC | 📝 |

**Không có "lên cấp".** Đây là nơi bạn ở lại và đào sâu theo nhu cầu công việc.

---

## 5. Phương pháp học — thứ quyết định bạn có tới đích không

Bạn nói sẽ học miệt mài. Tốt — nhưng **chăm chỉ sai cách là cách tốn thời gian hiệu quả nhất**. Bốn nguyên tắc dưới đây quan trọng hơn bất kỳ tài liệu nào trong thư mục này.

### ① Tỷ lệ 30/70

**30% đọc, 70% gõ.** Không có ngoại lệ.

Database là loại kiến thức mà đọc hiểu 90% nhưng làm được 30%. Khoảng cách đó chỉ đóng lại bằng cách tự gõ, tự gặp lỗi, tự đọc thông báo lỗi.

Nếu tuần này bạn đọc 5 tài liệu mà không mở `psql` lần nào — **tuần đó gần như bỏ đi**.

### ② Học bằng cách phá

Đây là phương pháp hiệu quả nhất cho database, và nó đi ngược trực giác.

```
Đọc lý thuyết
     ↓
Tự dựng lại tình huống trong psql
     ↓
CỐ TÌNH LÀM SAI  ← bước quan trọng nhất
     ↓
Quan sát hệ thống phản ứng thế nào
     ↓
Giải thích được VÌ SAO nó phản ứng như vậy
```

Ví dụ cụ thể: đừng chỉ đọc về deadlock. Mở **hai** cửa sổ `psql`, tự tạo ra một deadlock, đọc thông báo lỗi thật, rồi sửa bằng cách sắp thứ tự khóa.

Bạn sẽ không bao giờ quên bug mình đã tự tay tạo ra.

### ③ Giải thích ra tiếng nói

Sau mỗi module, **giải thích khái niệm đó thành tiếng** như đang dạy người khác — cho đồng nghiệp, cho con vịt cao su, hoặc viết ra.

Chỗ bạn ấp úng chính là chỗ bạn tưởng mình hiểu mà chưa hiểu. Không có cách nào phát hiện điều đó nhanh hơn.

### ④ Ôn ngắt quãng

Kiến thức database bị quên rất nhanh vì bạn không dùng tất cả mỗi ngày. Lịch ôn:

| Thời điểm | Làm gì |
| --- | --- |
| Sau 1 ngày | Đọc lại phần "Tiêu chí tự đánh giá" của module |
| Sau 1 tuần | Làm lại bài tập khó nhất, **không xem lại tài liệu** |
| Sau 1 tháng | Giải thích module đó cho người khác |
| Sau 3 tháng | Áp dụng vào tình huống mới trong công việc thật |

### Ba sai lầm phổ biến — tránh ngay từ đầu

| Sai lầm | Hậu quả | Cách tránh |
| --- | --- | --- |
| Học nhiều database cùng lúc | Biết rộng mà nông, không giải được bài khó nào | **Thạo PostgreSQL trước.** Nguyên lý chuyển sang DB khác gần như miễn phí |
| Học lý thuyết mà không có dữ liệu thật | Mọi thứ đều "nhanh" trên 100 hàng | Luôn thực hành trên **≥ 500.000 hàng** (xem [labs](./labs/)) |
| Nhảy cóc lên L2/L3 vì thấy hấp dẫn | Học được mẹo, không học được mô hình tư duy | Theo thứ tự. Dùng bài kiểm tra đầu vào để skip, không skip theo cảm tính |

---

## 6. Lịch học mẫu

Thiết kế cho **8–10 giờ/tuần**. Điều chỉnh theo thực tế, nhưng **giữ nguyên tỷ lệ 30/70**.

### Lịch tuần

| Buổi | Thời lượng | Nội dung |
| --- | --- | --- |
| T2 tối | 1.5h | Đọc module mới (lý thuyết) |
| T4 tối | 2h | Bài tập của module — gõ tay, không copy |
| T6 tối | 1.5h | Phần "cố tình phá" + đọc thông báo lỗi |
| T7 sáng | 3h | Dự án thực hành của cấp độ |
| CN | 1h | Ôn tập ngắt quãng + viết ghi chú "tôi đã học được gì" |

### Sổ tay học tập

Tạo `docs/database/my-notes/` và mỗi module viết một file ngắn:

```markdown
# <Tên module> — <ngày>

## Ba điều tôi học được
1.
2.
3.

## Điều làm tôi bất ngờ

## Điều tôi vẫn chưa chắc

## Áp dụng được vào dự án hiện tại ở đâu
```

Mục **"điều tôi vẫn chưa chắc"** là mục giá trị nhất. Nó là danh sách việc cần làm cho lần ôn sau — và sau 8 tháng, nhìn lại nó là cách rõ nhất để thấy mình đã đi được bao xa.

---

## 7. Bảy dự án thực hành

Lý thuyết không tạo ra expert. **Dự án tạo ra expert.** Mỗi cấp độ có một dự án bắt buộc.

| # | Cấp | Dự án | Đầu ra |
| --- | --- | --- | --- |
| 1 | L0 | [**50 truy vấn**](./1-sql-foundations/10-project-50-queries.md) — trả lời 50 câu hỏi nghiệp vụ trên [DB thực hành](./labs/), từ dễ đến khó, có đáp số tự chấm | File `.sql` + `EXPLAIN` cho 10 câu khó nhất |
| 2 | L1 | **Thiết kế lại toàn bộ schema dự án** — 32 bảng, đủ ràng buộc · rồi **một [capstone](./2-data-modeling/capstones/) ở domain khác** (đặt phòng / sổ cái / multi-tenant / feed) | DDL chạy được + ADR + test phá schema · capstone ≥ 14/20 |
| 3 | L2 | **Phòng thí nghiệm planner** — ép PostgreSQL chọn từng loại plan, giải thích vì sao | Báo cáo có `EXPLAIN` trước/sau |
| 4 | L3 | **Chống oversell dưới tải** — luồng checkout đúng với 100 request đồng thời | Code + test đồng thời chứng minh không bán quá |
| 5 | L3 | **Điều tra hiệu năng** — nhận DB chậm cố ý, tìm và sửa 5 vấn đề | Postmortem có số đo trước/sau |
| 6 | L4 | **Diễn tập thảm họa** — hỏng DB rồi khôi phục về thời điểm cụ thể | Quy trình + RTO/RPO đo được |
| 7 | L5 | **Tự chọn** — partition bảng lớn, dựng warehouse, hoặc tích hợp pgvector | Tùy dự án |

> **Dự án 5 và 6 là hai dự án phân biệt rõ nhất người học với người làm được việc.** Chúng không dạy kiến thức mới — chúng dạy bạn hành xử thế nào khi mọi thứ đang hỏng.

---

## 8. Cách tự đánh giá

### Thang 5 mức

| Mức | Tên | Dấu hiệu |
| --- | --- | --- |
| 1 | **Biết dùng** | Viết được query và DDL cho yêu cầu rõ ràng |
| 2 | **Thiết kế được** | Ra được schema cho nghiệp vụ mới, bảo vệ được lựa chọn |
| 3 | **Tối ưu được** | Đọc `EXPLAIN`, tìm đúng nút thắt, sửa có đo đạc |
| 4 | **Vận hành được** | Xử lý được sự cố production, khôi phục được dữ liệu |
| 5 | **Ra quyết định kiến trúc** | Chọn công cụ/mô hình, nêu được **ngưỡng số** để đổi ý |

### Ba câu hỏi kiểm tra thật

Không phải câu hỏi lý thuyết. Ba câu này đo đúng bốn năng lực ở mục 1:

**① "Query này sẽ chạy thế nào ở 50 triệu hàng?"**
Nhìn một câu SQL lạ và dự đoán plan **trước khi** chạy `EXPLAIN`. Rồi chạy và so.
→ Đo năng lực **dự đoán**. Tỷ lệ đoán đúng chính là thước đo L2 của bạn.

**② "Vì sao bạn chọn thế này?"**
Với mọi quyết định trong schema, trả lời được đánh đổi **và** điều kiện làm nó thành sai.
→ Đo năng lực **đánh đổi**.

**③ "Hệ thống chậm. Bắt đầu từ đâu?"**
Mô tả được **quy trình** chẩn đoán, không phải danh sách mẹo.
→ Đo năng lực **chẩn đoán**.

> Khi bạn trả lời được cả ba câu một cách tự nhiên, không cần chuẩn bị — bạn đã là expert, bất kể đã học bao lâu.

---

## Bắt đầu

1. Dựng [môi trường thực hành](./labs/) — 30 phút
2. Chưa từng viết SQL → vào [Module 00](./1-sql-foundations/00-sql-basics.md). Đã biết SQL → làm [bài kiểm tra đầu vào](#3-kiểm-tra-đầu-vào--bạn-nên-bắt-đầu-từ-đâu) (10 phút)
3. Vào cấp độ phù hợp và bắt đầu

Chúc bạn đi được xa. Tám tháng nghe dài, nhưng nó sẽ trôi qua dù bạn có học hay không — khác biệt chỉ là cuối chặng bạn đang ở đâu.

---

**Xem thêm:** [README](./README.md) · [Labs](./labs/) · [Reference](./reference/)

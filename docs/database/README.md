# Database — từ SQL cơ bản đến Expert

Thư mục học database, thiết kế cho người muốn đi **sâu và có hệ thống**, không phải tra cứu nhanh.

Dùng PostgreSQL làm công cụ, dùng chính dự án E-Commerce này làm sân tập.

---

## Vào đây trước

| Bạn là | Bắt đầu ở |
| --- | --- |
| 🌱 **Chưa từng viết SQL** | [labs/](./labs/) để dựng DB → **[Module 00 · SQL cơ bản](./1-sql-foundations/00-sql-basics.md)** → rồi theo [ROADMAP](./ROADMAP.md) |
| 🎯 **Muốn học bài bản từ đầu** | **[ROADMAP.md](./ROADMAP.md)** — lộ trình 6 cấp độ, có bài kiểm tra đầu vào để bỏ qua phần đã biết |
| ⚡ Muốn gõ SQL ngay | [labs/](./labs/) — dựng DB thực hành trong 15 phút |
| 🗺️ Muốn hiểu dự án này trước | [Database diagram toàn dự án](./2-data-modeling/02-database-diagram.md) |
| 🔧 Đang có vấn đề cụ thể | Bảng "Tra nhanh" phía dưới |

---

## Cấu trúc thư mục

```
docs/database/
├── ROADMAP.md              ⭐ Lộ trình 6 cấp độ — đọc file này trước
├── labs/                   Môi trường + dữ liệu thực hành
│
├── 1-sql-foundations/      L0 · Ngôn ngữ SQL (00 cơ bản → 09 nâng cao → 10 dự án)
├── 2-data-modeling/        L1 · Thiết kế dữ liệu
├── 3-engine-internals/     L2 · Bên trong engine
├── 4-transactions/         L3 · Giao dịch & đồng thời
├── 5-performance/          L3 · Hiệu năng
├── 6-operations/           L4 · Vận hành production
├── 7-application/          L3 (module 01) · L5 (module 02–03) · Tích hợp ứng dụng
├── 8-specialized/          L5 · Kiểu dữ liệu & tính năng chuyên biệt
│
└── reference/              Tra cứu: bối cảnh dự án, checklist, câu hỏi phỏng vấn
```

Mỗi track có `README.md` riêng liệt kê module và trạng thái.

### Thứ tự học

Số thư mục là **nơi cất tài liệu**. Thứ tự học do **cấp độ L0→L5** trong [ROADMAP](./ROADMAP.md#4-chi-tiết-từng-cấp-độ) quyết định. Hai thứ này trùng nhau, trừ đúng một chỗ: module Node.js ở track 7 được học **ngay sau track 4**, vì bạn cần gọi được transaction từ code trước khi tối ưu hiệu năng.

```
1 → 2 → 3 → 4 → 7/01 → 5 → 6 → 8 (+ 7/02–03)
L0   L1   L2   └──── L3 ────┘   L4   └── L5 ──┘
```

---

## Triết lý của bộ tài liệu

Không phải tài liệu tra cú pháp. Mỗi chủ đề trả lời năm câu:

1. **Nó là gì?**
2. **Vì sao nó tồn tại?** — vấn đề gì đã sinh ra nó
3. **Khi nào nên dùng?**
4. **Khi nào KHÔNG nên dùng?** — phần hay bị bỏ qua nhất
5. **Đánh đổi gì?**

Và mỗi tài liệu có **bài tập buộc bạn tự tạo ra lỗi** trước khi học cách tránh. Đó là cách học hiệu quả nhất cho database, vì bạn không bao giờ quên bug mình tự tay tạo ra.

---

## Tra nhanh — bạn đang cần gì

| Vấn đề | Đọc |
| --- | --- |
| Query trả sai kết quả khi có `NULL` | [NULL và logic ba giá trị](./1-sql-foundations/03-null-and-three-valued-logic.md) |
| `SUM` ra số sai sau khi JOIN | [JOIN từ nguyên lý](./1-sql-foundations/04-joins-from-first-principles.md) — mục fan-out |
| Không hiểu vì sao `WHERE` không dùng được alias | [Thứ tự xử lý logic](./1-sql-foundations/02-logical-query-processing.md) |
| Cần xếp hạng / top N mỗi nhóm | [Window function](./1-sql-foundations/07-window-functions.md) |
| Thêm sản phẩm vào giỏ bị trùng dòng | [DML và UPSERT](./1-sql-foundations/08-dml-and-upsert.md) |
| Không biết chọn kiểu cho cột tiền | [Kiểu dữ liệu](./2-data-modeling/03-data-types.md) |
| Cần thiết kế bảng mới | [Khóa và ràng buộc](./2-data-modeling/04-constraints-and-keys.md) |
| Muốn tự thiết kế một hệ thống từ đầu | [Capstone thiết kế](./2-data-modeling/capstones/) — đặt phòng, sổ cái kép, multi-tenant, news feed |
| Query chậm, không biết vì sao | [Index và EXPLAIN](./5-performance/01-indexing-and-explain.md) |
| Planner chọn Seq Scan dù đã có index | [Planner và statistics](./3-engine-internals/02-planner-and-statistics.md) |
| `rows=` trong EXPLAIN lệch xa thực tế | [Planner và statistics](./3-engine-internals/02-planner-and-statistics.md) — mục ước lượng sai |
| Không hiểu Nested Loop / Hash Join / Merge Join | [Thuật toán JOIN](./3-engine-internals/03-join-algorithms.md) |
| `UPDATE` nhiều làm bảng phình to | [MVCC](./3-engine-internals/01-mvcc.md) |
| Bán quá số lượng tồn kho | [Transaction và concurrency](./4-transactions/01-transactions-and-concurrency.md) ⭐ |
| Sắp chạy migration ở production | [DDL và migration](./6-operations/01-ddl-and-migrations.md) ⭐ |
| Database chậm dần theo thời gian | [Vận hành và tuning](./6-operations/02-ops-and-tuning.md) — mục VACUUM |
| Cần tìm kiếm tiếng Việt không dấu | [JSONB và full-text](./8-specialized/01-jsonb-and-fulltext.md) |
| Sắp phỏng vấn | [Checklist và câu hỏi phỏng vấn](./reference/02-checklists-and-interview.md) |

---

## Trạng thái nội dung

| Track | Module có sẵn | Còn viết tiếp |
| --- | --- | --- |
| 1 · SQL Foundations | 10 + dự án | — |
| 2 · Data Modeling | 5 + 4 capstone | 3 |
| 3 · Engine Internals | 3 | 4 |
| 4 · Transactions | 1 | 2 |
| 5 · Performance | 1 | 4 |
| 6 · Operations | 2 | 6 |
| 7 · Application | 1 | 2 |
| 8 · Specialized | 1 | 6 |

Từ **L0 đến L3** đã đủ module để đi liền mạch. Những module 📝 trong các cấp độ này là phần đào sâu, không chặn đường đi. Chỗ còn thiếu đáng kể nhất là **L4 · Backup và PITR**, vì đó là điều kiện lên cấp của L4.

Module chưa viết được liệt kê kèm đặc tả trong [ROADMAP](./ROADMAP.md) và README của từng track.

> **Lưu ý quan trọng:** phần thiết kế PostgreSQL trong bộ tài liệu này là **đề xuất để học**. Dự án hiện vẫn chạy MongoDB. Đừng đọc DDL ở đây như mô tả hệ thống đang chạy.

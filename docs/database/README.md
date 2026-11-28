# Database — từ SQL cơ bản đến Expert

Thư mục học database, thiết kế cho người muốn đi **sâu và có hệ thống**, không phải tra cứu nhanh.

Dùng PostgreSQL làm công cụ, dùng chính dự án E-Commerce này làm sân tập — học qua một shop có đơn hàng, tồn kho, khách hủy đơn và những cái bẫy thật, thay vì bảng `foo`/`bar`.

---

## Vào đây trước

| Bạn là | Bắt đầu ở |
| --- | --- |
| 🌱 **Chưa từng viết SQL** | [Dựng lab](./labs/01-setup.md) → [Gian hàng ba phút](./labs/02-mini-sql.md) → [SQL cơ bản](./1-sql-foundations/00-sql-basics.md) |
| 🎯 **Muốn học bài bản từ đầu** | **[ROADMAP.md](./ROADMAP.md)** — lộ trình 6 cấp độ, có bài kiểm tra đầu vào để bỏ qua phần đã biết |
| ⚡ Muốn gõ SQL ngay | [labs/](./labs/) — dựng DB thực hành trong 15 phút |
| 🧠 Học rồi mà hay quên | [24 câu ôn từ trí nhớ](./reference/03-recall-cards.md) — mỗi buổi 5 phút, che đáp án rồi tự trả lời |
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
├── 7-application/          L3 (module 01) · L5 (module 02) · Tích hợp ứng dụng
├── 8-specialized/          L5 · Kiểu dữ liệu & tính năng chuyên biệt
│
└── reference/              Tra cứu: bối cảnh dự án, checklist, câu hỏi phỏng vấn
```

Mỗi track có `README.md` riêng liệt kê module và trạng thái.

### Thứ tự học

Số thư mục là **nơi cất tài liệu**. Thứ tự học do **cấp độ L0→L5** trong [ROADMAP](./ROADMAP.md#4-chi-tiết-từng-cấp-độ) quyết định. Hai thứ này trùng nhau, trừ đúng một chỗ: module Node.js ở track 7 được học **ngay sau track 4**, vì bạn cần gọi được transaction từ code trước khi tối ưu hiệu năng.

```
1 → 2 → 3 → 4 → 7/01 → 5 → 6 → 8 (+ 7/02)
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

## Một buổi học 45 phút

Đọc nhiều mà không nhớ gì? Thường là vì chỉ *đọc*. Công thức dưới đây ép bạn *lấy kiến thức ra* khỏi đầu — đó mới là lúc trí nhớ được ghi.

1. **5 phút · Ôn trước khi học.** Che tài liệu, trả lời một câu của buổi trước. Không nhớ? Tốt — chỗ đó chính là chỗ cần học lại.
2. **10 phút · Đoán.** Đọc tình huống, **viết ra** kết quả bạn dự đoán (hoặc vẽ hai phiên đang chờ nhau) trước khi chạy gì cả.
3. **20 phút · Chạy và phá.** Chạy thử, so với dự đoán. Rồi đổi đúng một biến: thêm một NULL, thêm một hàng hòa, thêm một phiên ghi đồng thời — xem cái gì gãy.
4. **10 phút · Giải thích.** Viết một câu "vì sao kết quả là như vậy" bằng lời của bạn, và ghi lại điều bạn còn phân vân để mai ôn.

Đoán sai ở bước 2 không phải thất bại — đó là khoảnh khắc đáng giá nhất của buổi học, vì não nhớ rất lâu những lần nó bị bất ngờ.

## Trạng thái nội dung

| Track | Module có sẵn |
| --- | --- |
| 1 · SQL Foundations | 10 + dự án 50 truy vấn |
| 2 · Data Modeling | 6 + 4 capstone |
| 3 · Engine Internals | 4 |
| 4 · Transactions | 2 |
| 5 · Performance | 2 |
| 6 · Operations | 4 |
| 7 · Application | 2 |
| 8 · Specialized | 2 |

Mọi cấp độ L0→L5 đã có module để đi liền mạch. Một số module ở L2–L5 gộp nhiều chủ đề vào một bài dài (ví dụ Storage, B-tree, các họ index và WAL nằm chung một module) — mục lục ở đầu mỗi bài giúp bạn nhảy tới đúng phần.

> **Lưu ý quan trọng:** phần thiết kế PostgreSQL trong bộ tài liệu này là **đề xuất để học**. Dự án hiện vẫn chạy MongoDB. Đừng đọc DDL ở đây như mô tả hệ thống đang chạy.

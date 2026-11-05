# Track 2 · Data Modeling  (L1)

> **Mục tiêu:** nhìn một nghiệp vụ → ra schema đúng, và **bảo vệ được từng quyết định**.
>
> **Thời lượng:** ~5 tuần · **Điều kiện:** [Track 1](../1-sql-foundations/)

| # | Module | Nội dung cốt lõi | |
| --- | --- | --- | :---: |
| 01 | [Từ document sang quan hệ](./01-mongo-to-relational.md) | Khung 5 câu hỏi: tách bảng / cột / jsonb | ✅ |
| 02 | [**Database diagram toàn dự án**](./02-database-diagram.md) | ERD 32 bảng · 3 tầng thiết kế · khám bệnh 9 vấn đề | ✅ |
| 03 | [Kiểu dữ liệu](./03-data-types.md) | `numeric` cho tiền · `timestamptz` · `uuid` vs `bigint` · enum | ✅ |
| 04 | [Khóa và ràng buộc](./04-constraints-and-keys.md) | PK/FK/CHECK · partial unique index · `ON DELETE` | ✅ |
| 05 | [Workshop thiết kế](./05-schema-design-workshop.md) | 4 quyết định khó, có đánh đổi thật | ✅ |
| 06 | Chuẩn hóa 1NF→BCNF hình thức | Phụ thuộc hàm · dạng chuẩn · khi nào dừng | 📝 |
| 07 | Anti-pattern thiết kế | EAV · polymorphic FK · god table · magic string | 📝 |
| 08 | Mô hình hóa thời gian | Temporal table · SCD · bitemporal | 📝 |
| ★ | [**Capstone thiết kế**](./capstones/) | 4 nghiệp vụ mới, có rubric 20 điểm và lời giải tham khảo: [đặt phòng](./capstones/01-booking.md) · [sổ cái kép](./capstones/02-ledger.md) · [SaaS multi-tenant](./capstones/03-multi-tenant.md) · [news feed](./capstones/04-social-feed.md) | ✅ |

## Bắt đầu ở đâu

Nếu bạn mới vào dự án, đọc **02** trước — nó cho bạn bức tranh toàn cảnh và chỉ ra các vấn đề thật của schema hiện tại.

Nếu bạn muốn học lý thuyết trước, đọc theo thứ tự 01 → 03 → 04 → 05.

## Xong track này khi

Thiết kế được schema cho một nghiệp vụ **hoàn toàn mới**, có file ADR ghi lại: quyết định · đánh đổi · **điều kiện làm quyết định đó thành sai**.

Cách đo: làm ít nhất một [capstone](./capstones/) và đạt **≥ 14/20** theo rubric. Thứ tự gợi ý: 01 → 05, rồi capstone 1–3. Capstone 4 (news feed) để sau track 5 vì nó cần đọc `EXPLAIN`.

**Tiếp theo:** [Track 3 · Engine Internals](../3-engine-internals/)

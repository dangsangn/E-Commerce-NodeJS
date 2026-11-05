# Track 6 · Operations  (L4)

> **Mục tiêu:** giữ database **sống, an toàn, và khôi phục được**.
>
> **Thời lượng:** ~6 tuần · **Điều kiện:** [Track 4](../4-transactions/) · [Track 5](../5-performance/)

| # | Module | Nội dung cốt lõi | |
| --- | --- | --- | :---: |
| 01 | [**DDL và Migration**](./01-ddl-and-migrations.md) ⭐ | Lock · 7 công thức an toàn · expand–contract · migrate từ Mongo | ✅ |
| 02 | [Vận hành và tuning](./02-ops-and-tuning.md) | Connection pool · VACUUM/bloat · cấu hình · `pg_stat_statements` | ✅ |
| 03 | Backup và PITR | Diễn tập khôi phục thật · đo RTO/RPO | 📝 |
| 04 | Replication | Streaming · logical · failover · split-brain | 📝 |
| 05 | Monitoring | Chỉ số nào quan trọng · ngưỡng cảnh báo · dashboard | 📝 |
| 06 | Nâng cấp không downtime | Minor/major version · logical replication · pg_upgrade | 📝 |
| 07 | Bảo mật | RLS · mã hóa · audit · quyền tối thiểu | 📝 |
| 08 | Điều tra sự cố | Quy trình · công cụ · viết postmortem | 📝 |

## Bài tập đáng làm nhất

[Diễn tập lock: `ALTER TABLE` chặn cả `SELECT`](./01-ddl-and-migrations.md#10-bài-tập) — module 01 bài 4.

Mất 10 phút và dạy bạn **vì sao một lệnh chạy 3ms có thể làm sập hệ thống 5 phút**.

Và bài **không được bỏ** trước khi coi track là xong: [Diễn tập PITR](./02-ops-and-tuning.md#10-bài-tập) — module 02 bài 6. Khôi phục thật về một thời điểm, có bấm giờ.

## Xong track này khi

Tự khôi phục được database về **một thời điểm cụ thể trong quá khứ**, và biết chính xác **RTO/RPO bằng số** của mình.

> Một backup chưa từng được thử khôi phục thì không phải backup — nó là một file bạn **hy vọng** dùng được.

**Tiếp theo:** [Track 8 · Specialized](../8-specialized/) và [Track 7](../7-application/) module 02–03 — cấp L5, chọn theo nhu cầu

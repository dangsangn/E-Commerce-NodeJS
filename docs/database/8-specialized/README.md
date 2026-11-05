# Track 8 · Specialized  (L5)

> **Mục tiêu:** chọn đúng công cụ và kiến trúc cho từng bài toán dữ liệu.
>
> Track này **không có "lên cấp"** — đây là nơi bạn ở lại và đào sâu theo nhu cầu công việc.

| # | Module | Nội dung cốt lõi | |
| --- | --- | --- | :---: |
| 01 | [**JSONB và Full-text search**](./01-jsonb-and-fulltext.md) | Toán tử jsonb · GIN · **tìm kiếm tiếng Việt không dấu** · trigram | ✅ |
| 02 | Partitioning | Chiến lược · pruning · bảo trì · chi phí với FK | 📝 |
| 03 | Scale ghi | Sharding · Citus · đánh đổi thật | 📝 |
| 04 | OLTP vs OLAP | Star schema · data warehouse · ETL/ELT | 📝 |
| 05 | Extension | PostGIS (phí ship) · pgvector (gợi ý sản phẩm) · TimescaleDB | 📝 |
| 06 | Khi nào **không** dùng quan hệ | Graph · key-value · document · columnar | 📝 |
| 07 | Dữ liệu phân tán | CAP · saga · event sourcing · CDC | 📝 |

## Hai extension đáng quan tâm nhất cho dự án này

- **pgvector** — gợi ý "sản phẩm tương tự" bằng embedding
- **PostGIS** — tính phí ship theo khoảng cách, tìm shop gần nhất

## Nguyên tắc của track này

Mỗi module đều phải trả lời được: ***"ngưỡng nào thì chuyển sang công cụ này?"*** — bằng **số đo**, không phải cảm tính.

Ví dụ từ module 01: *"chuyển sang Elasticsearch khi p95 latency của endpoint search > 300ms, hoặc khi có > 500.000 sản phẩm published."*

Có ngưỡng nghĩa là bạn biết chính xác khi nào phải hành động, thay vì tranh luận cảm tính.

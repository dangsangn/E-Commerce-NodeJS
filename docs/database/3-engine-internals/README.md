# Track 3 · Engine Internals  (L2) ⭐

> **Đây là cấp độ tạo ra expert.**
>
> Người dừng ở Track 2 là người *dùng* database giỏi. Người qua được track này là người **hiểu** database — và đó là khác biệt giữa "sửa được query chậm" và "biết trước nó sẽ chậm".
>
> **Mục tiêu:** nhìn một câu query → dự đoán được nó chạy thế nào ở 50 triệu hàng, **trước khi** chạy.
>
> **Thời lượng:** ~6 tuần · **Điều kiện:** [Track 2](../2-data-modeling/)

| # | Module | Nội dung cốt lõi | |
| --- | --- | --- | :---: |
| 01 | [**MVCC**](./01-mvcc.md) ⭐ | Mỗi `UPDATE` là một hàng mới · `xmin/xmax/ctid` · snapshot · hàng chết · `VACUUM` · HOT · wraparound | ✅ |
| 02 | [**Planner và statistics**](./02-planner-and-statistics.md) ⭐ | Đọc `EXPLAIN` · cost model · selectivity · MCV/histogram · vì sao ước lượng sai và cách sửa | ✅ |
| 03 | [**Thuật toán JOIN**](./03-join-algorithms.md) ⭐ | Nested loop / hash / merge · điều kiện chọn từng cái · `work_mem` · ép planner để thí nghiệm | ✅ |
| 04 | [Storage, index và WAL](./04-storage-index-wal.md) | Page · tuple header · TOAST · B-tree (split, dedup) · GIN/GiST/BRIN/Hash · WAL · checkpoint · `synchronous_commit` | ✅ |

## Học theo thứ tự nào

**01 → 02 → 03 là lõi bắt buộc.** Ba module này đủ để:

- hiểu vì sao Track 4 (transaction) hoạt động như nó hoạt động → cần **01**
- đọc và giải thích mọi node trong `EXPLAIN` ở Track 5 (performance) → cần **02, 03**

Module 04 là phần **đào sâu**: nó làm mô hình tư duy của bạn chính xác hơn, nhưng không chặn đường sang L3. Hãy quay lại nó trước L4 — phần WAL trong đó là nền của backup và replication.

Các bài chính dùng [DB thực hành](../labs/) với PostgreSQL chuẩn. Module 04 mổ page thật bằng hai extension đi kèm PostgreSQL là `pageinspect` và `pgstattuple` (cần quyền superuser — user `lab` có sẵn). Bạn quan sát engine bằng chính những thứ PostgreSQL có sẵn: cột hệ thống (`xmin`, `ctid`), `EXPLAIN`, và các view `pg_stats`, `pg_stat_user_tables`.

## Vì sao track này quan trọng đến vậy

Không có nó, bạn học được **một tập mẹo** ("thêm index vào cột trong `WHERE`"). Mẹo hỏng khi gặp tình huống ngoài dự kiến.

Có nó, bạn có **mô hình tư duy** — và mô hình thì suy ra được cho tình huống mới.

## Xong track này khi

Đọc một `EXPLAIN (ANALYZE, BUFFERS)` dài 30 dòng và giải thích được **từng** node, kể cả **vì sao planner chọn node đó thay vì node khác**.

Kèm theo: hoàn thành [Dự án 3 — phòng thí nghiệm planner](../ROADMAP.md#7-bảy-dự-án-thực-hành). [Module 03 bài 4](./03-join-algorithms.md#10-bài-tập) chính là điểm khởi đầu của dự án đó.

**Tiếp theo:** [Track 4 · Transactions](../4-transactions/)

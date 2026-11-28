# Track 5 · Performance  (L3)

> **Mục tiêu:** tìm nút thắt bằng **phương pháp**, không phải bằng đoán mò.
>
> **Thời lượng:** ~4 tuần · **Điều kiện:** [Track 3](../3-engine-internals/) module 01–03 · [Track 4](../4-transactions/)

| # | Module | Nội dung cốt lõi | |
| --- | --- | --- | :---: |
| 01 | [**Index và EXPLAIN**](./01-indexing-and-explain.md) ⭐ | Leftmost prefix · thứ tự cột · partial/expression/covering · đọc plan | ✅ |
| 02 | [Đo workload và tìm nút thắt](./02-measuring-workloads.md) | USE/RED · anti-pattern · pgbench · PgBouncer | ✅ |

## Nguyên tắc xuyên suốt track này

> **Đo trước. Sửa một thứ. Đo lại.**
>
> Thêm ba index cùng lúc rồi thấy nhanh hơn thì bạn **không biết cái nào có tác dụng** — và bạn vừa thêm hai index vô dụng phải trả thuế ghi mãi mãi.

"Nhanh hơn" không phải kết quả. **"Từ 840ms xuống 12ms"** mới là kết quả.

## Xong track này khi

Nhận một database chậm bất thường và tìm ra nguyên nhân gốc bằng quy trình có hệ thống, kèm số đo trước/sau.

**Tiếp theo:** [Track 6 · Operations](../6-operations/)

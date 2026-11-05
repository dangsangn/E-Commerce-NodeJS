# Track 7 · Application Integration  (L3 · L5)

> **Mục tiêu:** nối database với ứng dụng mà không đánh mất những đảm bảo bạn đã xây.
>
> **Điều kiện:** [Track 4](../4-transactions/)
>
> Track này trải trên hai cấp độ. **Module 01 học ở L3**, ngay sau Track 4: bạn cần gọi được transaction đúng cách từ code trước khi bàn chuyện hiệu năng. **Module 02–03 là L5**: kiến trúc tầng dữ liệu, chỉ có ý nghĩa khi bạn đã vận hành hệ thống thật.

| # | Module | Nội dung cốt lõi | |
| --- | --- | --- | :---: |
| 01 · L3 | [**Tích hợp Node.js**](./01-nodejs-integration.md) | `pg`/Kysely/Drizzle/Prisma · bẫy map kiểu · truyền transaction · testing | ✅ |
| 02 · L5 | ORM sâu: lợi và hại | Khi ORM giúp · khi nó che mất thứ bạn cần thấy | 📝 |
| 03 · L5 | Kiến trúc tầng dữ liệu | Repository · unit of work · CQRS · read model | 📝 |

## Ba cạm bẫy quan trọng nhất

| Bẫy | Hậu quả |
| --- | --- |
| Quên `client.release()` | Pool cạn → **toàn bộ API treo** |
| Dùng `pool.query` thay `client.query` trong transaction | Atomicity bị phá **âm thầm** |
| `parseFloat()` trên `numeric` | Vứt bỏ toàn bộ lý do chọn `numeric` cho tiền |

Cả ba đều **không báo lỗi** — chúng chỉ làm hệ thống sai. Bẫy thứ hai chặn được ngay lúc compile bằng kiểu `TxClient` ([module 01 mục 4](./01-nodejs-integration.md#4-truyền-transaction-qua-các-tầng)).

**Tiếp theo:** sau module 01 → [Track 5 · Performance](../5-performance/). Sau module 02–03 → [Track 8 · Specialized](../8-specialized/)

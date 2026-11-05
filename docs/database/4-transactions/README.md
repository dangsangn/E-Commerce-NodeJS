# Track 4 · Transactions & Concurrency  (L3)

> **Mục tiêu:** hệ thống vẫn **đúng** khi có 1000 người dùng cùng lúc.
>
> Đây là nơi tiền thật bị mất khi làm sai. Bán 100 chiếc áo khi kho chỉ có 80 = 20 khách bị hủy đơn.
>
> **Thời lượng:** ~3 tuần · **Điều kiện:** [Track 3](../3-engine-internals/), tối thiểu phải xong [module 01 · MVCC](../3-engine-internals/01-mvcc.md)

| # | Module | Nội dung cốt lõi | |
| --- | --- | --- | :---: |
| 01 | [**Transaction và Concurrency**](./01-transactions-and-concurrency.md) ⭐ | MVCC · isolation · **chống oversell** · deadlock · idempotency · outbox | ✅ |
| 02 | Lock sâu | 8 mức table lock · row lock · predicate lock · advisory lock | 📝 |
| 03 | Deadlock trong thực tế | Đọc log · phân tích · thiết kế phòng tránh có hệ thống | 📝 |

## Bài tập quan trọng nhất của cả bộ tài liệu

[Tự tạo ra bug oversell rồi tự sửa](./01-transactions-and-concurrency.md#14-bài-tập) — module 01 bài 1.

Mất 15 phút, và nó dạy bạn thứ mà nhiều người chỉ học được sau một sự cố production.

## Xong track này khi

Cài được luồng checkout chịu được **100 request đồng thời** trên 10 sản phẩm tồn kho → **đúng 10 đơn thành công**, không phải 11.

**Tiếp theo:** [Track 7 · module 01 Tích hợp Node.js](../7-application/01-nodejs-integration.md), rồi [Track 5 · Performance](../5-performance/)

# Track 1 · SQL Foundations  (L0)

> **Mục tiêu:** đọc bất kỳ câu SQL nào và biết nó làm gì. Viết được truy vấn phức tạp mà không tra cú pháp.
>
> **Thời lượng:** ~7 tuần · **Điều kiện:** [dựng DB thực hành](../labs/01-setup.md)

Đây là track **nền móng**. Mọi track sau đều giả định bạn đã thạo phần này.

| # | Module | Nội dung cốt lõi |
| --- | --- | --- |
| 00 | [**SQL cơ bản**](./00-sql-basics.md) 🌱 | `psql` · `SELECT/WHERE/ORDER BY/LIMIT` · `LIKE` · `CASE` · hàm chuỗi/ngày · câu lệnh an toàn từ code · xem trước `GROUP BY`/`JOIN` |
| 01 | [Mô hình quan hệ](./01-relational-model.md) | Vì sao SQL tồn tại · bảng là tập hợp · khai báo vs mệnh lệnh |
| 02 | [**Thứ tự xử lý logic**](./02-logical-query-processing.md) ⭐ | 10 bước · giải 5 câu đố kinh điển của SQL |
| 03 | [**NULL và logic ba giá trị**](./03-null-and-three-valued-logic.md) ⭐ | Bảng chân lý · NULL ở 10 ngữ cảnh · bẫy `NOT IN` |
| 04 | [**JOIN từ nguyên lý**](./04-joins-from-first-principles.md) ⭐ | JOIN = tích Descartes + lọc · bẫy `ON`/`WHERE` · **fan-out** · `UNION`/`EXCEPT` |
| 05 | [Gom nhóm và tổng hợp](./05-aggregation-and-grouping.md) | Luật vàng `GROUP BY` · `FILTER` · `ROLLUP` |
| 06 | [Subquery và CTE](./06-subqueries-and-ctes.md) | 3 hình dạng · tương quan · `WITH RECURSIVE` · `LATERAL` |
| 07 | [Window function](./07-window-functions.md) | **Frame** · `ROWS` vs `RANGE` · 6 mẫu báo cáo |
| 08 | [DML và UPSERT](./08-dml-and-upsert.md) | `RETURNING` · cập nhật nguyên tử · `ON CONFLICT` |
| 09 | [Mẫu truy vấn nâng cao](./09-advanced-query-patterns.md) | Áp dụng vào chính dự án E-Commerce |
| 10 | [**Dự án 1 — 50 truy vấn**](./10-project-50-queries.md) 🏁 | 50 câu hỏi nghiệp vụ, dễ → khó, **có đáp số tự chấm** |

> **Chưa từng viết SQL?** Bắt đầu ở **00**. Module 01 trở đi giả định bạn đã gõ được `SELECT ... WHERE ... ORDER BY` không cần tra.
>
> **Đã biết SQL?** Lướt 00 trong 15 phút, làm bài tập cuối module để chắc chắn, rồi vào 01.

## Cách học: vừa đọc vừa gõ

Mỗi module xen kẽ **mốc thực hành** ngay trong phần lý thuyết:

> **⏸️ THỰC HÀNH 3.1** — dừng đọc, mở `psql` và chạy ngay:
> ```sql
> SELECT ...
> ```
> → **Phải thấy:** ... · **Ý nghĩa:** ...

Khi gặp ký hiệu **⏸️**, hãy **dừng lại và gõ thật**. Đó không phải minh hoạ — nó là chỗ khái niệm vừa học được chứng minh bằng dữ liệu thật trên máy bạn.

Cuối mỗi module còn có **Bài tập** (dài hơn, tổng hợp) và **Tiêu chí tự đánh giá**. Ba tầng này phục vụ ba mục đích khác nhau:

| Tầng | Khi nào | Mục đích |
| --- | --- | --- |
| ⏸️ Mốc thực hành | Ngay khi vừa đọc xong một khái niệm | Chứng minh khái niệm đó là thật |
| Bài tập cuối module | Sau khi đọc hết | Ghép nhiều khái niệm, tự tạo ra lỗi |
| Tiêu chí tự đánh giá | Trước khi sang module sau | Kiểm tra đã nắm chưa |

**36 mốc thực hành · 62 bài tập cuối module** trong track này (chưa kể 50 câu của Dự án 1).

## Ba module quan trọng nhất

Nếu thời gian eo hẹp, **02 · 03 · 04** là ba module bắt buộc. Chúng giải thích phần lớn các bug SQL thực tế:

- **02** → vì sao query **lỗi**
- **03** → vì sao query **trả sai** mà không báo lỗi
- **04** → vì sao con số **sai gấp nhiều lần** mà trông vẫn hợp lý

## Bốn bài tập bắt buộc

Chúng buộc bạn **tự tạo ra bug** trước khi học cách tránh — cách học hiệu quả nhất cho SQL.

1. [Đoán trước 9 câu chạy/lỗi](./02-logical-query-processing.md#8-bài-tập) — module 02 bài 1
2. [Tự tạo bug `NOT IN`](./03-null-and-three-valued-logic.md#9-bài-tập) — module 03 bài 2
3. [Tự tạo bug fan-out](./04-joins-from-first-principles.md#12-bài-tập) — module 04 bài 3
4. [Đo cập nhật nguyên tử vs đọc-rồi-ghi](./08-dml-and-upsert.md#10-bài-tập) — module 08 bài 3

## Xong track này khi

Trả lời được **cả 7 câu** trong [bài kiểm tra đầu vào L0](../ROADMAP.md#3-kiểm-tra-đầu-vào--bạn-nên-bắt-đầu-từ-đâu), và làm đúng ít nhất **45/50** câu của [Dự án 1](./10-project-50-queries.md).

**Tiếp theo:** [Track 2 · Data Modeling](../2-data-modeling/)

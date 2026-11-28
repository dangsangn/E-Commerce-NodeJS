# Lab 02 — Gian hàng ba phút

Bạn dựng báo cáo cho một shop nhỏ. Một khách chưa khai thành phố, một đơn đã hủy và một sản phẩm có hai review. Với mỗi câu, **viết kết quả dự đoán trước khi chạy**. Ghi thêm một câu giải thích sự khác biệt giữa kết quả dự đoán và kết quả thật.

## 1. Mở quầy

Mở một phiên `psql`. Các bảng tạm tồn tại trong phiên này. Chạy trọn khối khi muốn làm lại.

```sql
DROP TABLE IF EXISTS pg_temp.mini_customers, pg_temp.mini_orders, pg_temp.mini_reviews;

CREATE TEMP TABLE mini_customers (id int PRIMARY KEY, city text);
CREATE TEMP TABLE mini_orders (
  id int PRIMARY KEY,
  customer_id int NOT NULL,
  product_id int NOT NULL,
  status text NOT NULL,
  amount int NOT NULL
);
CREATE TEMP TABLE mini_reviews (id int PRIMARY KEY, product_id int NOT NULL, rating int);

INSERT INTO mini_customers VALUES (1, 'Hà Nội'), (2, NULL), (3, 'TP.HCM'), (4, 'Huế');
INSERT INTO mini_orders VALUES
  (101, 1, 7, 'delivered', 120), (102, 1, 7, 'delivered', 120),
  (103, 2, 7, 'cancelled', 90), (104, 3, 8, 'delivered', 80);
INSERT INTO mini_reviews VALUES (1, 7, 5), (2, 7, 3);
```

## 2. Đoán trước khi chạy

1. Marketing cần khách ngoài TP.HCM, kể cả khách chưa khai thành phố. `WHERE city <> 'TP.HCM'` trả các ID nào? Sửa bằng `IS DISTINCT FROM`.
2. Chăm sóc khách hàng cần số đơn đã giao của **mọi khách**. Sau `LEFT JOIN`, dùng `COUNT(*)` hay `COUNT(o.id)`? Thử lọc `o.status = 'delivered'` ở `ON` rồi ở `WHERE`.
3. Kế toán cần doanh thu đã giao và số review của sản phẩm 7. JOIN thẳng đơn với review sẽ tạo bao nhiêu hàng? `SUM(DISTINCT amount)` có khôi phục đúng doanh thu không?
4. Màn hình lịch sử chỉ hiện 1 đơn có giá trị cao nhất. Viết `ORDER BY amount DESC, id DESC LIMIT 1`. Nếu bỏ `id DESC`, điều gì xảy ra khi hai đơn bằng tiền?
5. Bạn vừa đổi số tiền đơn 104 thành 8 thay vì 80. Dùng `BEGIN` → `UPDATE ... RETURNING` → `ROLLBACK`. Giá trị nào hiện trong `RETURNING` và giá trị nào còn sau rollback?

<details>
<summary>Mở kết quả sau khi đã thử</summary>

1. `<>` trả 1 và 4. `IS DISTINCT FROM` trả 1, 2, 4 vì nó so sánh cả trường hợp NULL.
2. Đưa điều kiện trạng thái vào `ON` và đếm `o.id`. Kết quả theo ID khách là `2, 0, 1, 0`. `COUNT(*)` đếm cả dòng bù NULL của outer join. Đưa điều kiện trạng thái vào `WHERE` làm mất khách 2 và 4.
3. Có 4 dòng sau JOIN, tổng sai 480. `SUM(DISTINCT amount)` chỉ còn 120, vì hai đơn khác nhau có cùng giá trị. Gom đơn theo sản phẩm, gom review theo sản phẩm, rồi JOIN hai kết quả. Đáp án đúng là 240 và 2.
4. Kết quả là đơn 102. Với `amount` là khóa sắp xếp duy nhất, hệ quản trị được tự chọn thứ tự giữa hai hàng hòa.
5. `RETURNING` cho thấy 8 trong transaction, sau rollback đọc lại thấy 80.

**SQL để đối chiếu câu 2 và 3:**

```sql
SELECT c.id, count(o.id) AS delivered
FROM mini_customers c
LEFT JOIN mini_orders o ON o.customer_id = c.id AND o.status = 'delivered'
GROUP BY c.id ORDER BY c.id;

WITH sales AS (
  SELECT product_id, sum(amount) AS revenue
  FROM mini_orders WHERE status = 'delivered'
  GROUP BY product_id
), reviews_by_product AS (
  SELECT product_id, count(*) AS reviews
  FROM mini_reviews GROUP BY product_id
)
SELECT s.product_id, s.revenue, coalesce(r.reviews, 0) AS reviews
FROM sales s LEFT JOIN reviews_by_product r USING (product_id)
WHERE s.product_id = 7;
```

</details>

## 3. Đổi dữ liệu để thử lời giải

Thêm một review cho sản phẩm 7. Doanh thu vẫn phải là 240 và số review thành 3. Thêm một khách chưa mua gì và chưa khai thành phố. Báo cáo đơn phải hiện khách đó với 0 đơn, báo cáo marketing vẫn phải giữ người đó.

## 4. Ôn từ trí nhớ

Ngày mai hãy trả lời ba câu trước khi mở lại bài. `WHERE` giữ giá trị nào của logic ba giá trị? Kết quả của một JOIN có một hàng đại diện cho cái gì? Tại sao khóa sắp xếp cuối nên giúp phân biệt hai hàng hòa? Sau một tuần, làm lại câu 3 bằng SQL mà chưa xem lời giải.

**Đọc tiếp** [NULL](../1-sql-foundations/03-null-and-three-valued-logic.md) · [JOIN](../1-sql-foundations/04-joins-from-first-principles.md) · [50 truy vấn](../1-sql-foundations/10-project-50-queries.md).

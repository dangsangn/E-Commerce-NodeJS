# 07 — Window function

> Window function là tính năng **mạnh nhất** của SQL hiện đại mà bị dùng ít nhất. Nhiều kỹ sư viết SQL nhiều năm vẫn tránh nó vì cú pháp trông lạ.
>
> Đó là thiệt thòi lớn: rất nhiều bài toán cần **50 dòng code ứng dụng** hoặc một self-join đắt đỏ chỉ cần **một dòng** window function.
>
> Module này dành phần lớn dung lượng cho **frame** — phần mà hầu hết tài liệu bỏ qua, và cũng là phần tạo ra khác biệt giữa "biết dùng `row_number()`" và "thật sự hiểu window function".

**Điều kiện:** [module 02](./02-logical-query-processing.md) · [module 05](./05-aggregation-and-grouping.md)

---

## Mục lục

1. [Overview — vấn đề nó giải quyết](#1-overview--vấn-đề-nó-giải-quyết)
2. [Mental model — cửa sổ trượt](#2-mental-model--cửa-sổ-trượt)
3. [Cú pháp và ba thành phần](#3-cú-pháp-và-ba-thành-phần)
4. [Frame — phần quan trọng nhất](#4-frame--phần-quan-trọng-nhất)
5. [Các hàm window](#5-các-hàm-window)
6. [Sáu mẫu dùng thật](#6-sáu-mẫu-dùng-thật)
7. [Giới hạn và cách vượt qua](#7-giới-hạn-và-cách-vượt-qua)
8. [Trade-offs](#8-trade-offs)
9. [Bài tập](#9-bài-tập)

---

## 1. Overview — vấn đề nó giải quyết

### Khác biệt cốt lõi với aggregation

```
GROUP BY        : nhiều hàng  →  MỘT hàng      (mất chi tiết)
Window function : nhiều hàng  →  NHIỀU hàng    (giữ chi tiết, thêm thông tin)
```

Ví dụ cụ thể:

```sql
-- GROUP BY: mất từng đơn hàng
SELECT shop_id, avg(total_amount) FROM orders GROUP BY shop_id;
-- → 200 hàng

-- Window: giữ nguyên từng đơn, BIẾT THÊM trung bình của shop mình
SELECT id, shop_id, total_amount,
       avg(total_amount) OVER (PARTITION BY shop_id) AS tb_cua_shop,
       total_amount - avg(total_amount) OVER (PARTITION BY shop_id) AS chenh_lech
FROM orders;
-- → 300.000 hàng, mỗi hàng biết thêm bối cảnh
```

### Ba loại câu hỏi chỉ window function trả lời gọn

| Câu hỏi | Không có window |
| --- | --- |
| "Đơn này **xếp thứ mấy** trong shop?" | Self-join đếm số hàng lớn hơn — rất đắt |
| "Doanh thu tháng này so với **tháng trước**?" | Self-join lệch một tháng, hoặc xử lý ở app |
| "**Tổng cộng dồn** theo thời gian?" | Self-join tam giác — cực đắt trên bảng lớn |

---

## 2. Mental model — cửa sổ trượt

Hình dung bạn nhìn bảng qua **một khung cửa sổ**. Khung này **trượt** theo từng hàng, và với mỗi hàng bạn tính toán trên **những gì nhìn thấy trong khung**.

```
Hàng đang xét    Khung nhìn thấy         Kết quả
─────────────────────────────────────────────────
    1            [1]                     sum = 100
    2            [1,2]                   sum = 250
    3            [1,2,3]                 sum = 420
    4            [1,2,3,4]               sum = 600     ← cộng dồn
```

Ba câu hỏi định nghĩa cửa sổ:

1. **`PARTITION BY`** — cửa sổ bị chặn trong nhóm nào? (mỗi shop một cửa sổ riêng)
2. **`ORDER BY`** — trong nhóm, thứ tự thế nào?
3. **frame** — cửa sổ rộng tới đâu? (từ đầu tới đây? 7 hàng gần nhất? toàn bộ nhóm?)

> **Điểm mấu chốt:** hàng gốc **không bị mất**. Window function chỉ **thêm một cột** thông tin bối cảnh vào mỗi hàng.

### Nó chạy ở bước nào

Nhớ [mười bước](./02-logical-query-processing.md#3-mười-bước-theo-đúng-thứ-tự): window function tính ở **bước ⑥**, sau `GROUP BY` (④) và `HAVING` (⑤), trước `SELECT` (⑦).

Hệ quả trực tiếp — và đây là câu đố ⑤ ở module 02:

- ❌ Không dùng được ở `WHERE`, `GROUP BY`, `HAVING` (cả ba chạy trước)
- ✅ Dùng được ở `SELECT` và `ORDER BY`
- ✅ **Dùng được `count(*)` bên trong `OVER()`** — vì aggregate đã tính xong ở bước ④

```sql
-- Chạy được! aggregate ở bước ④, window ở bước ⑥
SELECT shop_id, count(*) AS so_don,
       rank() OVER (ORDER BY count(*) DESC) AS hang
FROM orders GROUP BY shop_id;
```

---

## 3. Cú pháp và ba thành phần

```sql
ham_window() OVER (
    PARTITION BY cot        -- ① chia nhóm (tùy chọn)
    ORDER BY     cot        -- ② thứ tự trong nhóm (tùy chọn)
    <frame>                 -- ③ phạm vi cửa sổ (tùy chọn)
)
```

Cả ba đều tùy chọn. `OVER ()` rỗng nghĩa là: **toàn bộ kết quả là một cửa sổ**.

```sql
SELECT id, total_amount,
       sum(total_amount) OVER ()                        AS tong_tat_ca,
       sum(total_amount) OVER (PARTITION BY shop_id)    AS tong_cua_shop,
       round(100.0 * total_amount / sum(total_amount) OVER (PARTITION BY shop_id), 2)
                                                        AS pct_trong_shop
FROM orders WHERE shop_id <= 3;
```

### Mệnh đề `WINDOW` — tránh lặp lại

Khi dùng cùng một định nghĩa cửa sổ nhiều lần:

```sql
SELECT shop_id, placed_at, total_amount,
       row_number() OVER w  AS stt,
       sum(total_amount) OVER w AS cong_don,
       lag(total_amount) OVER w AS don_truoc
FROM orders
WINDOW w AS (PARTITION BY shop_id ORDER BY placed_at)
ORDER BY shop_id, placed_at;
```

Gọn hơn và **đảm bảo ba cửa sổ giống hệt nhau** — tránh lỗi sửa một chỗ quên hai chỗ.

---

## 4. Frame — phần quan trọng nhất

Đây là phần mà hầu hết người dùng window function **không biết mình đang dùng**. Và nó là nguồn gốc của một bất ngờ lớn.

### Bất ngờ: mặc định thay đổi khi có `ORDER BY`

Frame mặc định **luôn** là `RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW`. Điều thay đổi là ý nghĩa của `CURRENT ROW`: với `RANGE`, "tới hàng hiện tại" nghĩa là tới **hết các hàng ngang hàng (peer)** với nó — các hàng có **cùng giá trị `ORDER BY`**.

```sql
-- KHÔNG có ORDER BY → mọi hàng trong partition đều là peer của nhau
sum(x) OVER (PARTITION BY shop_id)
--  ⇒ "tới hết peer của hàng hiện tại" = tới hết partition
--  ⇒ tổng của cả nhóm, mọi hàng giống nhau

-- CÓ ORDER BY → peer = các hàng cùng placed_at
sum(x) OVER (PARTITION BY shop_id ORDER BY placed_at)
--  ⇒ từ đầu partition tới hết các hàng cùng placed_at với hàng hiện tại
--  ⇒ TỔNG CỘNG DỒN, giá trị đổi theo từng hàng (hoặc từng nhóm hàng hòa)!
```

> ⚠️ **Thêm `ORDER BY` vào `OVER()` thay đổi ý nghĩa của `sum()` từ "tổng nhóm" thành "tổng cộng dồn".**
>
> Đây là bất ngờ số một với người mới. Nhiều người thêm `ORDER BY` vì nghĩ nó chỉ để sắp xếp, rồi không hiểu vì sao con số đổi.

Kiểm chứng ngay:

```sql
SELECT shop_id, placed_at, total_amount,
       sum(total_amount) OVER (PARTITION BY shop_id)                      AS tong_nhom,
       sum(total_amount) OVER (PARTITION BY shop_id ORDER BY placed_at)   AS cong_don
FROM orders WHERE shop_id = 1 ORDER BY placed_at LIMIT 10;
```

Hai cột cho số **hoàn toàn khác nhau**.

**⏸️ THỰC HÀNH 4.1** — mốc quan trọng nhất module. Chạy và nhìn kỹ hai cột:

```sql
SELECT placed_at::date, total_amount,
       sum(total_amount) OVER (PARTITION BY shop_id)                    AS tong_nhom,
       sum(total_amount) OVER (PARTITION BY shop_id ORDER BY placed_at) AS cong_don
FROM orders WHERE shop_id = 1 ORDER BY placed_at LIMIT 10;
```

→ **Phải thấy:** `tong_nhom` giống nhau ở mọi hàng; `cong_don` tăng dần — và các đơn **cùng ngày** có **cùng** giá trị `cong_don` (chúng là peer; mục `ROWS` vs `RANGE` ngay dưới giải thích). · **Ý nghĩa:** chỉ thêm `ORDER BY` vào `OVER()` đã đổi `sum` từ "tổng nhóm" thành "tổng cộng dồn". Đây là bất ngờ số một với người mới.


### Cú pháp frame

```sql
{ROWS | RANGE | GROUPS} BETWEEN <bắt đầu> AND <kết thúc>
```

Các mốc:

| Mốc | Nghĩa |
| --- | --- |
| `UNBOUNDED PRECEDING` | Từ hàng đầu tiên của partition |
| `n PRECEDING` | n hàng/giá trị trước |
| `CURRENT ROW` | Hàng hiện tại |
| `n FOLLOWING` | n hàng/giá trị sau |
| `UNBOUNDED FOLLOWING` | Tới hàng cuối của partition |

### `ROWS` vs `RANGE` vs `GROUPS` — khác biệt thật

Đây là chi tiết tinh tế nhất, và nó **gây ra bug thật**.

| Chế độ | Đếm theo | Xử lý giá trị bằng nhau |
| --- | --- | --- |
| `ROWS` | **Hàng vật lý** | Mỗi hàng riêng biệt |
| `RANGE` | **Giá trị logic** | Mọi hàng cùng giá trị `ORDER BY` được gộp |
| `GROUPS` | **Nhóm giá trị** | Đếm theo nhóm giá trị khác nhau |

Ví dụ minh họa:

```
placed_at có 3 đơn cùng ngày 2026-01-05:

ROWS  BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
  → hàng thứ nhất của ngày đó: chỉ tính tới chính nó
  → hàng thứ hai:               tính thêm hàng thứ nhất
  → mỗi hàng một giá trị khác nhau

RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
  → cả 3 hàng cùng ngày đều tính CẢ BA
  → cả 3 hàng có CÙNG một giá trị
```

> **Cái bẫy:** mặc định khi có `ORDER BY` là `RANGE`, không phải `ROWS`. Nếu cột `ORDER BY` có giá trị trùng, "tổng cộng dồn" của bạn sẽ **nhảy bậc** thay vì tăng đều.
>
> **Quy tắc thực dụng:** khi làm tổng cộng dồn, hãy viết `ROWS` **tường minh**:
> ```sql
> sum(x) OVER (ORDER BY d ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
> ```

### Ba frame dùng nhiều nhất

```sql
-- ① Tổng cộng dồn (running total)
sum(total_amount) OVER (ORDER BY placed_at
                        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)

-- ② Trung bình trượt 7 hàng gần nhất (moving average)
avg(total_amount) OVER (ORDER BY placed_at
                        ROWS BETWEEN 6 PRECEDING AND CURRENT ROW)

-- ③ So với toàn bộ nhóm (dù có ORDER BY)
sum(total_amount) OVER (PARTITION BY shop_id ORDER BY placed_at
                        ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
```

Frame ③ đáng chú ý: nó cho bạn **vừa sắp xếp vừa lấy tổng toàn nhóm** — thứ mà mặc định không cho.

---

## 5. Các hàm window

### Nhóm xếp hạng

```sql
row_number() OVER (ORDER BY total_amount DESC)   -- 1,2,3,4,5  (luôn khác nhau)
rank()       OVER (ORDER BY total_amount DESC)   -- 1,2,2,4,5  (nhảy số khi bằng)
dense_rank() OVER (ORDER BY total_amount DESC)   -- 1,2,2,3,4  (không nhảy)
percent_rank() OVER (...)                        -- 0.0 → 1.0
ntile(4)     OVER (ORDER BY total_amount)        -- chia 4 phần bằng nhau
```

| Cần gì | Dùng |
| --- | --- |
| Đúng N hàng, không quan tâm giá trị bằng nhau | `row_number()` |
| "Top 3" **kể cả** khi có đồng hạng | `rank()` hoặc `dense_rank()` |
| Phân nhóm phần trăm (quartile, decile) | `ntile()` |

> ⚠️ `row_number()` với `ORDER BY` không xác định duy nhất cho kết quả **không ổn định** giữa các lần chạy. Nếu thứ hạng quan trọng, luôn thêm một cột unique làm tie-breaker: `ORDER BY total_amount DESC, id`.

### Nhóm điều hướng — nhìn sang hàng khác

```sql
lag(total_amount, 1)        OVER (ORDER BY placed_at)   -- giá trị hàng trước
lead(total_amount, 1)       OVER (ORDER BY placed_at)   -- giá trị hàng sau
lag(total_amount, 1, 0)     OVER (ORDER BY placed_at)   -- mặc định 0 thay vì NULL
first_value(total_amount)   OVER w                      -- giá trị đầu cửa sổ
last_value(total_amount)    OVER w                      -- giá trị cuối cửa sổ
nth_value(total_amount, 3)  OVER w                      -- giá trị thứ 3
```

> ⚠️ **`last_value` gần như luôn cho kết quả bạn không mong đợi.** Frame mặc định là `RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW`, tức kết thúc ở **peer cuối cùng** của hàng hiện tại. Nên `last_value` trả về:
> - **chính hàng hiện tại**, nếu `ORDER BY` không có giá trị trùng;
> - giá trị của **hàng cuối trong nhóm hàng hòa**, nếu có trùng — và hàng nào đứng cuối trong nhóm hòa thì **không xác định**.
>
> Không trường hợp nào là "giá trị cuối của partition". Muốn giá trị cuối **thật sự**, phải mở rộng frame:
> ```sql
> last_value(x) OVER (ORDER BY d ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
> ```
> Đây là bằng chứng rõ nhất cho thấy **hiểu frame là bắt buộc**, không phải tùy chọn.

**⏸️ THỰC HÀNH 5.1** — tự dính bẫy `last_value`:

```sql
SELECT placed_at::date AS ngay, id, total_amount,
       last_value(total_amount) OVER (PARTITION BY shop_id ORDER BY placed_at)     AS cuoi_sai,
       last_value(total_amount) OVER (PARTITION BY shop_id ORDER BY placed_at, id) AS cuoi_sai_2,
       last_value(total_amount) OVER (PARTITION BY shop_id ORDER BY placed_at, id
              ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)            AS cuoi_dung
FROM orders WHERE shop_id = 1
ORDER BY placed_at, id LIMIT 10;
```

→ **Phải thấy:** `cuoi_sai` **giống nhau trong cùng một ngày** (ngày đầu có 4 đơn: cả 4 hàng cùng một giá trị) và bằng `total_amount` của **một** đơn trong ngày đó; ngày chỉ có một đơn thì bằng chính đơn đó. `cuoi_sai_2` — thêm `id` để `ORDER BY` không còn trùng — bằng đúng `total_amount` của **chính hàng đó**. `cuoi_dung` giống nhau ở mọi hàng: `460000.00`, giá trị đơn cuối cùng của shop. · **Ý nghĩa:** frame mặc định kết thúc ở peer cuối của hàng hiện tại. Trong DB thực hành mọi đơn có cùng giờ đặt ([đặc điểm dữ liệu](../labs/README.md#đặc-điểm-dữ-liệu-cần-biết)), nên `ORDER BY placed_at` hòa rất nhiều — giống dữ liệu thật khi bạn sắp theo ngày.


### Nhóm tổng hợp dùng làm window

Mọi hàm aggregate (`sum`, `avg`, `count`, `min`, `max`, và cả `FILTER`) đều dùng được với `OVER()`:

```sql
count(*) FILTER (WHERE status = 'cancelled') OVER (PARTITION BY shop_id) AS so_huy_cua_shop
```

---

## 6. Sáu mẫu dùng thật

### ① Top N mỗi nhóm

```sql
WITH xep_hang AS (
  SELECT o.shop_id, oi.product_name, sum(oi.quantity) AS so_luong,
         row_number() OVER (PARTITION BY o.shop_id ORDER BY sum(oi.quantity) DESC) AS rn
  FROM order_items oi JOIN orders o ON o.id = oi.order_id
  WHERE o.status = 'delivered'
  GROUP BY o.shop_id, oi.product_name
)
SELECT shop_id, product_name, so_luong FROM xep_hang WHERE rn <= 3;
```

Bắt buộc hai tầng — vì `WHERE rn <= 3` không dùng được cùng cấp với window function ([module 02](./02-logical-query-processing.md)).

### ② Tăng trưởng so với kỳ trước

```sql
WITH theo_thang AS (
  SELECT date_trunc('month', placed_at) AS thang, sum(total_amount) AS doanh_thu
  FROM orders WHERE status = 'delivered' GROUP BY 1
)
SELECT thang, doanh_thu,
       lag(doanh_thu) OVER (ORDER BY thang) AS thang_truoc,
       round(100.0 * (doanh_thu - lag(doanh_thu) OVER (ORDER BY thang))
             / nullif(lag(doanh_thu) OVER (ORDER BY thang), 0), 2) AS tang_truong_pct
FROM theo_thang ORDER BY thang;
```

`nullif(..., 0)` bắt buộc — tháng trước bằng 0 sẽ gây lỗi chia cho 0.

### ③ Tổng cộng dồn

```sql
SELECT date_trunc('day', placed_at)::date AS ngay,
       sum(total_amount) AS doanh_thu_ngay,
       sum(sum(total_amount)) OVER (ORDER BY date_trunc('day', placed_at)::date
                                    ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
         AS cong_don
FROM orders WHERE status = 'delivered' GROUP BY 1 ORDER BY 1;
```

`sum(sum(...))` trông lạ nhưng đúng: `sum()` bên trong là aggregate (bước ④), `sum() OVER` bên ngoài là window (bước ⑥).

> ⚠️ `ORDER BY` trong `OVER()` phải dùng **đúng biểu thức** đã có trong `GROUP BY` (`date_trunc('day', placed_at)::date`). Viết thiếu `::date` là PostgreSQL coi đó là một biểu thức khác, dựa trên cột `placed_at` chưa được gom, và báo `column "orders.placed_at" must appear in the GROUP BY clause` — window chạy **sau** `GROUP BY`, nên nó chỉ thấy những gì `GROUP BY` để lại.

### ④ Trung bình trượt 7 ngày

```sql
SELECT ngay, doanh_thu,
       round(avg(doanh_thu) OVER (ORDER BY ngay ROWS BETWEEN 6 PRECEDING AND CURRENT ROW), 0)
         AS tb_7_ngay
FROM (SELECT date_trunc('day', placed_at)::date AS ngay, sum(total_amount) AS doanh_thu
      FROM orders WHERE status = 'delivered' GROUP BY 1) t
ORDER BY ngay;
```

### ⑤ Phần trăm đóng góp

```sql
SELECT shop_id, sum(total_amount) AS doanh_thu,
       round(100.0 * sum(total_amount) / sum(sum(total_amount)) OVER (), 2) AS pct_thi_phan
FROM orders WHERE status = 'delivered' GROUP BY shop_id ORDER BY doanh_thu DESC;
```

`OVER ()` rỗng = tổng toàn bộ.

### ⑥ Loại bỏ trùng lặp giữ hàng mới nhất

```sql
-- Giữ review mới nhất của mỗi (khách, sản phẩm)
DELETE FROM reviews WHERE id IN (
  SELECT id FROM (
    SELECT id, row_number() OVER (PARTITION BY customer_id, product_id
                                  ORDER BY created_at DESC, id DESC) AS rn
    FROM reviews
  ) t WHERE rn > 1
);
```

> ⚠️ Chạy `SELECT` trước để xem sẽ xóa gì, **trước khi** chạy `DELETE`. Và bọc trong transaction.

---

## 7. Giới hạn và cách vượt qua

| Giới hạn | Cách vượt |
| --- | --- |
| Không dùng được ở `WHERE`/`HAVING` | Bọc vào CTE/subquery → hai tầng |
| Không lồng window trong window | Hai tầng CTE |
| `DISTINCT` + window có thể cho kết quả bất ngờ | Dùng `GROUP BY` rồi mới window |
| Không có "frame theo khoảng thời gian" trực quan | `RANGE BETWEEN interval '7 days' PRECEDING AND CURRENT ROW` (cần `ORDER BY` là kiểu ngày) |

### `RANGE` với interval — tính năng ít biết

```sql
-- Cửa sổ 7 NGÀY THEO LỊCH (không phải 7 hàng)
avg(doanh_thu) OVER (ORDER BY ngay
                     RANGE BETWEEN interval '6 days' PRECEDING AND CURRENT ROW)
```

Khác với `ROWS BETWEEN 6 PRECEDING` — cái đó đếm **6 hàng**, không phải 6 ngày. Nếu có ngày thiếu dữ liệu, `ROWS` sẽ với tay qua khỏi 7 ngày lịch.

Nhưng `RANGE` cũng chưa phải "trung bình 7 ngày" mà báo cáo thường muốn: nó chỉ trung bình **những ngày có hàng**. Ngày không có đơn không có hàng nào, nên không được tính là 0 — nó **biến mất** khỏi mẫu số. Muốn ngày trống được tính là 0, phải **sinh đủ lịch** bằng `generate_series` rồi `LEFT JOIN`.

**⏸️ THỰC HÀNH 7.1** — đếm xem `RANGE` lệch so với lịch đầy đủ bao nhiêu ngày (shop 2, đơn `delivered`):

```sql
WITH ngay_co_don AS (            -- chỉ những ngày CÓ đơn
  SELECT placed_at::date AS ngay, sum(total_amount) AS doanh_thu
  FROM orders WHERE shop_id = 2 AND status = 'delivered' GROUP BY 1
),
lich AS (                        -- lịch đầy đủ, không sót ngày nào
  SELECT generate_series(min(ngay), max(ngay), interval '1 day')::date AS ngay
  FROM ngay_co_don
),
so_sanh AS (
  SELECT l.ngay, n.doanh_thu,
         -- avg bỏ qua NULL → y hệt RANGE trên riêng ngay_co_don
         round(avg(n.doanh_thu) OVER (ORDER BY l.ngay
               RANGE BETWEEN interval '6 days' PRECEDING AND CURRENT ROW), 0) AS tb_range,
         round(avg(COALESCE(n.doanh_thu, 0)) OVER (ORDER BY l.ngay
               RANGE BETWEEN interval '6 days' PRECEDING AND CURRENT ROW), 0) AS tb_lich
  FROM lich l LEFT JOIN ngay_co_don n USING (ngay)
)
SELECT count(*) FILTER (WHERE doanh_thu IS NULL)  AS so_ngay_trong,
       count(*) FILTER (WHERE tb_range <> tb_lich) AS so_ngay_lech
FROM so_sanh;
```

→ **Phải thấy:** `so_ngay_trong = 52`, `so_ngay_lech = 252`. · **Ý nghĩa:** chỉ 52 ngày trống mà gần **một nửa** số điểm trên biểu đồ trung bình trượt bị lệch — mỗi ngày trống làm sai cả 7 cửa sổ chứa nó, và `tb_range` luôn **cao hơn** thực tế.

> Đây là phân biệt quan trọng khi làm báo cáo chuỗi thời gian, và là chỗ rất nhiều dashboard tính sai.

---

## 8. Trade-offs

| Được | Trả giá |
| --- | --- |
| Giải bài toán mà `GROUP BY` không làm được | Cú pháp lạ, người sau khó đọc |
| Một lần quét thay vì self-join đắt đỏ | Cần `Sort` hoặc `WindowAgg` — tốn `work_mem` |
| Giữ được chi tiết **và** có bối cảnh | Kết quả nhiều hàng hơn `GROUP BY` → truyền nhiều dữ liệu hơn |
| Frame linh hoạt | Frame mặc định gây bất ngờ (`RANGE` vs `ROWS`, `last_value`) |
| Rất nhanh khi index khớp `PARTITION BY, ORDER BY` | Không có index khớp → `Sort` tràn đĩa trên bảng lớn |

### Khi nào **không** dùng

| Tình huống | Dùng gì |
| --- | --- |
| Chỉ cần **một** hàng mỗi nhóm | `DISTINCT ON` — ngắn và nhanh hơn |
| Chỉ cần giá trị tổng hợp, không cần chi tiết | `GROUP BY` — trả ít hàng hơn nhiều |
| Cần N hàng con và nhiều cột của chúng | `LATERAL` |
| Tính toán phức tạp không diễn đạt được bằng SQL | Tầng ứng dụng |

### Về hiệu năng

```sql
EXPLAIN (ANALYZE)
SELECT shop_id, row_number() OVER (PARTITION BY shop_id ORDER BY placed_at) FROM orders;
```

Tìm node `WindowAgg` và `Sort` phía dưới nó. Nếu thấy `Sort Method: external merge Disk: ...` → dữ liệu tràn đĩa.

Hai cách chữa: tăng `work_mem` cho session đó, hoặc tạo index khớp `(shop_id, placed_at)` để PostgreSQL đọc sẵn theo thứ tự, bỏ hẳn bước `Sort`.

---

## 9. Bài tập

### Bài 1 — Chứng minh `ORDER BY` đổi ý nghĩa ⭐

```sql
SELECT id, shop_id, total_amount,
       sum(total_amount) OVER (PARTITION BY shop_id)                    AS a,
       sum(total_amount) OVER (PARTITION BY shop_id ORDER BY placed_at) AS b,
       sum(total_amount) OVER (PARTITION BY shop_id ORDER BY placed_at
                               ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS c
FROM orders WHERE shop_id = 1 ORDER BY placed_at, id LIMIT 15;
```

Trả lời:
- `a` và `b` khác nhau thế nào? Vì sao?
- `a` và `c` có bằng nhau không? Vì sao?
- Frame ngầm định của `b` là gì?

<details><summary>Đáp án</summary>

`a` = `c` = **6.871.858.000,00** ở mọi hàng (tổng cả shop 1). `b` là cộng dồn và **nhảy bậc theo ngày**: 4 hàng đầu (cùng ngày) đều là 17.152.000,00, hàng 5 là 24.424.000,00 và 5 hàng tiếp theo đều là 43.074.000,00. Frame ngầm định của `b`: `RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW` — tới hết các peer cùng `placed_at`.

</details>

### Bài 2 — `ROWS` vs `RANGE` ⭐⭐

Tạo dữ liệu có giá trị trùng rồi so sánh:

```sql
CREATE TEMP TABLE frame_demo AS
SELECT g AS id, (g / 3)::int AS nhom, 10 AS gia_tri FROM generate_series(1, 9) g;

SELECT id, nhom, gia_tri,
       sum(gia_tri) OVER (ORDER BY nhom ROWS  BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS rows_mode,
       sum(gia_tri) OVER (ORDER BY nhom RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS range_mode
FROM frame_demo ORDER BY id;
```

Hai cột khác nhau ở đâu? **Giải thích bằng định nghĩa `ROWS`/`RANGE`.**

Rồi: nếu bạn đang làm "tổng cộng dồn doanh thu theo ngày" và có nhiều đơn cùng ngày, cột nào cho kết quả bạn muốn?

<details><summary>Đáp án</summary>

`rows_mode`: 10, 20, 30, ..., 90 (tăng đều từng hàng). `range_mode`: **20, 20, 50, 50, 50, 80, 80, 80, 90** — các hàng cùng `nhom` (nhóm 0 có id 1–2, nhóm 1 có id 3–5, nhóm 2 có id 6–8) nhận cùng giá trị là tổng tới hết nhóm. Với báo cáo theo ngày, câu trả lời phụ thuộc đơn vị bạn muốn: mỗi **ngày** một giá trị → `RANGE` (hoặc tốt hơn: gom theo ngày trước rồi `ROWS`); mỗi **đơn** một giá trị → `ROWS` kèm tie-breaker `ORDER BY placed_at, id`.

</details>

### Bài 3 — Bẫy `last_value`

```sql
SELECT shop_id, placed_at, total_amount,
       first_value(total_amount) OVER w AS dau,
       last_value(total_amount)  OVER w AS cuoi
FROM orders WHERE shop_id = 1
WINDOW w AS (PARTITION BY shop_id ORDER BY placed_at)
ORDER BY placed_at LIMIT 10;
```

Cột `cuoi` có đúng là giá trị cuối cùng không? Sửa lại cho đúng, và **giải thích bằng frame mặc định**.

<details><summary>Đáp án</summary>

Frame mặc định với `ORDER BY` kết thúc ở hàng cuối cùng đồng hạng với hàng hiện tại. `last_value` đọc cuối frame đó. Mở frame đến cuối partition và phân định các đơn cùng thời điểm bằng `id`:

```sql
SELECT shop_id, placed_at, total_amount,
       first_value(total_amount) OVER w AS dau,
       last_value(total_amount) OVER w AS cuoi
FROM orders WHERE shop_id = 1
WINDOW w AS (
    PARTITION BY shop_id ORDER BY placed_at, id
    ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING
)
ORDER BY placed_at, id
LIMIT 10;
```

</details>

### Bài 4 — Ba hàm xếp hạng

```sql
SELECT product_name, sum(quantity) AS sl,
       row_number() OVER (ORDER BY sum(quantity) DESC) AS rn,
       rank()       OVER (ORDER BY sum(quantity) DESC) AS rk,
       dense_rank() OVER (ORDER BY sum(quantity) DESC) AS dr
FROM order_items GROUP BY product_name ORDER BY sl DESC, product_name LIMIT 405;
```

Tìm chỗ ba cột khác nhau. Với câu hỏi *"cho tôi top 3 sản phẩm bán chạy"*, dùng hàm nào? Có **hai** câu trả lời đúng tùy cách hiểu "top 3" — nêu cả hai.

<details><summary>Đáp án</summary>

**400** sản phẩm hòa ở `sl = 153`. Chúng cùng `rk = dr = 1` và có `rn` từ 1 đến 400. Mức kế tiếp có `rk = 401` và `dr = 2`. Lọc `row_number() <= 3` cho 3 hàng, `rank() <= 3` cho 400 hàng và `dense_rank() <= 3` cho 1.850 hàng (ba mức 153, 152, 151). Nếu cần chọn đúng ba hàng ổn định, thêm tiêu chí phân xử vào cửa sổ của `row_number()`, giữ nguyên cửa sổ của hai hàm xếp hạng để chúng vẫn nhận ra nhóm hòa.

</details>

### Bài 5 — Sáu báo cáo thật

Viết SQL cho:

1. Top 3 sản phẩm bán chạy **của mỗi shop**
2. Doanh thu theo tháng + % tăng trưởng so với tháng trước
3. Tổng doanh thu cộng dồn theo ngày trong 90 ngày gần nhất (tính tới đơn mới nhất: `placed_at > (SELECT max(placed_at) FROM orders) - interval '90 days'`)
4. Trung bình trượt 7 ngày của số đơn/ngày
5. Mỗi shop chiếm bao nhiêu % tổng doanh thu toàn sàn
6. Với mỗi khách hàng: số ngày kể từ đơn trước đó (gợi ý: `lag` trên `placed_at`)

Câu 6 là nền của phân tích **tần suất mua hàng** — một chỉ số kinh doanh quan trọng.

<details><summary>Đáp án (các câu có số cố định)</summary>

3. Giá trị cộng dồn ở ngày cuối = tổng doanh thu 90 ngày = **457.904.557.000,00**.
5. Shop đứng đầu (94) chiếm khoảng **0,99%**.
6. **250.000** khoảng cách (50.000 khách × 5, vì mỗi khách đúng 6 đơn); trung bình **77,1** ngày, nhỏ nhất **0**, lớn nhất **483**. Câu 2 và 4 phụ thuộc ngày tuyệt đối nên không có số chung.

</details>

### Bài 6 — So sánh với cách không dùng window

Bài toán: *"với mỗi đơn, cho biết nó xếp thứ mấy về giá trị trong shop của nó"*

Cách (b) chạy lại một subquery đếm **cho mỗi đơn**. Trên toàn bộ 300.000 đơn không index, mỗi lần đếm quét lại 300.000 đơn — cỡ **hàng giờ**. Vì vậy, đo trên một **mẫu**: các đơn của shop 1, chép ra bảng tạm.

```sql
CREATE TEMP TABLE don_shop1 AS SELECT * FROM orders WHERE shop_id = 1;
ANALYZE don_shop1;

-- a) Window function   — viết trên don_shop1
-- b) Subquery tương quan đếm số đơn lớn hơn (+1) — cũng trên don_shop1
```

`EXPLAIN (ANALYZE, BUFFERS)` cả hai. Chênh lệch bao nhiêu lần? Kiểm tra hai cách cho **cùng** thứ hạng (gợi ý: (b) tương đương `rank()`, không phải `row_number()`).

Rồi suy ra: (b) là O(n²) theo số đơn mỗi shop, (a) là một lần sort. Nếu mẫu lớn gấp 200 lần (toàn bảng), mỗi cách chậm đi khoảng bao nhiêu?

<details><summary>Đáp án</summary>

Trên 1.500 đơn: (a) khoảng **2–3 ms** (`WindowAgg` trên một `Sort`); (b) khoảng **300 ms** (`SubPlan` với `loops=1500`, mỗi vòng quét lại 1.500 hàng) — chênh **khoảng 100 lần**. Hai cách cho cùng thứ hạng ở cả 1.500 đơn khi (a) dùng `rank() OVER (PARTITION BY shop_id ORDER BY total_amount DESC)`. Toàn bảng: (a) chạy trên `orders` mất khoảng **0,4 giây** (cỡ 200 lần mẫu, cộng sort tràn đĩa); (b) nếu subquery quét cả `orders` thì mỗi vòng đắt hơn ~200 lần và số vòng nhiều hơn 200 lần — cỡ **40.000 lần** mẫu, tức **vài giờ**.

</details>

> Con số này là lý do window function tồn tại. Hãy ghi nhớ nó.

### Bài 7 — Tối ưu window function

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT shop_id, placed_at,
       row_number() OVER (PARTITION BY shop_id ORDER BY placed_at)
FROM orders;
```

1. Tìm node `Sort`. Nó tốn bao nhiêu thời gian? Có tràn đĩa (`Disk`) không?
2. Tạo `CREATE INDEX ON orders (shop_id, placed_at);`
3. Chạy lại. Node `Sort` còn không?
4. **Giải thích** vì sao index loại bỏ được bước sort

<details><summary>Đáp án</summary>

Dấu hiệu sort tràn đĩa là `Sort Method: external merge` và dòng `Disk`. B-tree `(shop_id, placed_at)` có cùng thứ tự mà `WindowAgg` cần, nên plan dùng index theo đúng chiều có thể bỏ `Sort`. Nếu vẫn thấy `Sort`, đối chiếu chi phí của quét toàn bảng với quét index và ghi lại lựa chọn thực tế.

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được khác biệt cốt lõi với `GROUP BY` (giữ hay mất chi tiết)
- [ ] Biết window function chạy ở **bước ⑥** và suy ra được nó dùng được ở đâu
- [ ] **Biết `ORDER BY` trong `OVER()` đổi frame mặc định** thành cộng dồn
- [ ] Phân biệt được `ROWS` và `RANGE`, và biết khi nào khác biệt đó gây bug
- [ ] Biết `last_value` cần mở rộng frame mới đúng
- [ ] Chọn được giữa `row_number` / `rank` / `dense_rank`
- [ ] Viết được top N mỗi nhóm bằng CTE hai tầng
- [ ] **Đã đo được** chênh lệch giữa window function và subquery tương quan ở bài 6

---

**Tiếp theo:** [08 — DML và UPSERT](./08-dml-and-upsert.md)

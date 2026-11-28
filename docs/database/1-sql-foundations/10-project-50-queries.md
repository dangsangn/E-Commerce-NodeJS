# 10 — Dự án 1: 50 truy vấn

> Chín module vừa rồi dạy bạn từng mảnh. Dự án này bắt bạn **ghép** chúng lại, trên những câu hỏi viết bằng ngôn ngữ nghiệp vụ, không bằng ngôn ngữ SQL.
>
> Đó chính là khoảng cách giữa "làm được bài tập" và "làm được việc": ngoài đời không ai nói với bạn *"hãy dùng `NOT EXISTS`"*. Người ta hỏi *"sản phẩm nào chưa bán được cái nào?"*, và chọn công cụ là việc của bạn.

**Điều kiện:** xong module [00](./00-sql-basics.md) → [09](./09-advanced-query-patterns.md) · [DB thực hành](../labs/01-setup.md) còn nguyên vẹn (chạy lại `99-verify.sql` nếu không chắc)

**Thời lượng:** 1–2 tuần · **Qua dự án khi:** đúng **≥ 45/50** câu, và nộp đủ đầu ra ở [mục 3](#3-đầu-ra-phải-nộp)

---

## Mục lục

1. [Vì sao dự án này tồn tại](#1-vì-sao-dự-án-này-tồn-tại)
2. [Luật chơi](#2-luật-chơi)
3. [Đầu ra phải nộp](#3-đầu-ra-phải-nộp)
4. [Nhóm A — Lọc và sắp xếp (câu 1–8)](#4-nhóm-a--lọc-và-sắp-xếp-câu-18)
5. [Nhóm B — NULL (câu 9–14)](#5-nhóm-b--null-câu-914)
6. [Nhóm C — Gom nhóm (câu 15–22)](#6-nhóm-c--gom-nhóm-câu-1522)
7. [Nhóm D — JOIN (câu 23–30)](#7-nhóm-d--join-câu-2330)
8. [Nhóm E — Subquery và CTE (câu 31–37)](#8-nhóm-e--subquery-và-cte-câu-3137)
9. [Nhóm F — Window function (câu 38–44)](#9-nhóm-f--window-function-câu-3844)
10. [Nhóm G — Tổng hợp (câu 45–50)](#10-nhóm-g--tổng-hợp-câu-4550)
11. [Đáp số](#11-đáp-số)
12. [Sau khi chấm](#12-sau-khi-chấm)

---

## 1. Vì sao dự án này tồn tại

Đọc hiểu SQL và **viết** SQL là hai kỹ năng khác nhau. Bạn có thể đọc hiểu cả chín module mà vẫn đứng hình trước một câu hỏi trống, vì khi đọc, người viết đã chọn sẵn công cụ cho bạn.

Dự án này luyện đúng kỹ năng còn thiếu đó: **dịch từ câu hỏi nghiệp vụ sang câu SQL**. Qua 50 câu, bạn sẽ bắt đầu nhận ra các **hình dạng** lặp lại:

| Câu hỏi nghe như | Hình dạng SQL thường là |
| --- | --- |
| "... chưa từng ...", "... không có ..." | Anti-join: `NOT EXISTS` |
| "... mỗi X, cái Y nhất" | Window function, hoặc `DISTINCT ON`, hoặc `LATERAL` |
| "... nhiều hơn trung bình" | Subquery hoặc CTE tính trung bình trước |
| "tỷ lệ ...", "bao nhiêu phần trăm" | `count(*) FILTER (...)` chia cho `count(*)`, và cẩn thận chia nguyên |
| "cộng dồn", "so với hôm trước" | `sum() OVER (ORDER BY ...)`, `lag()` |
| "tổng ... và số ..." từ hai bảng con | **Cảnh báo fan-out**: gom nhóm từng bảng con trước rồi mới JOIN |

Nhận ra hình dạng nhanh là điều phân biệt người viết SQL thạo với người mới.

---

## 2. Luật chơi

1. **Một câu hỏi, một câu SQL.** Dùng CTE (`WITH`) bao nhiêu tầng cũng được, nhưng phải là **một** câu lệnh chạy được. Không tính tay, không copy kết quả sang Excel.
2. **Viết trước, kiểm sau.** Viết xong **cả nhóm** rồi mới mở đáp số của nhóm đó. Mở đáp số sau từng câu sẽ biến dự án thành trò dò đáp án.
3. **Sai thì tìm nguyên nhân, đừng chỉnh cho khớp.** Nếu câu của bạn ra số khác, đừng sửa lung tung đến khi khớp. Hãy tìm xem **bạn đã hiểu câu hỏi khác đi ở chỗ nào**. Ghi nguyên nhân lại; đó là phần giá trị nhất của dự án.
4. **Câu hỏi có từ "xếp hạng", "top", "cao nhất"** luôn ghi rõ luật hòa. Tuân theo đúng luật đó, nếu không đáp số sẽ khác.
5. **Dùng cùng mốc báo cáo.** Seed neo thời gian ở 01/07/2025 UTC. Mọi câu về thời gian trong dự án tính **tương đối so với đơn mới nhất**. Quy ước dùng chung:

   ```sql
   -- Trích đoạn: đặt vào danh sách SELECT của một câu FROM orders.
   -- "N ngày trước đơn mới nhất" của một đơn:
   extract(day FROM (SELECT max(placed_at) FROM orders) - placed_at)::int  AS days_ago
   ```

   Đơn mới nhất có `days_ago = 0`. "Trong 7 ngày gần nhất" nghĩa là `days_ago` từ 0 tới 6.

6. **Không tạo index.** DB thực hành cố tình thiếu index. Vài câu sẽ chậm (vài giây), và **đó là dữ liệu cho bài `EXPLAIN`** của bạn. Nếu một câu chạy quá **1 phút**, hủy bằng `Ctrl+C` và xem gợi ý đi kèm câu đó.
7. **"Doanh thu"** trong dự án này nghĩa là tổng `total_amount` của đơn `delivered`, trừ khi câu hỏi nói khác.

---

## 3. Đầu ra phải nộp

Tạo `docs/database/my-notes/project-1/` (thư mục ghi chép theo [ROADMAP](../ROADMAP.md#6-lịch-học-mẫu)):

```
project-1/
├── answers.sql        50 câu, mỗi câu có comment: -- Q17 · <câu hỏi> · <đáp số của bạn>
├── explain.md         EXPLAIN (ANALYZE, BUFFERS) cho 10 câu CHẬM nhất, kèm 2–3 câu nhận xét mỗi câu
└── mistakes.md        mọi câu sai lần đầu: đã hiểu sai ở đâu, và bài học rút ra
```

Với `explain.md`, bạn **chưa** cần hiểu hết mọi node. Mục tiêu là tập thói quen: *đoán trước câu nào chậm nhất, rồi đo*. Ghi lại dự đoán của mình **trước** khi chạy, rồi so với kết quả đo. Bạn sẽ quay lại file này ở [L2 · Planner](../3-engine-internals/02-planner-and-statistics.md) và thấy rằng mình đã đọc được nhiều hơn hẳn.

---

## 4. Nhóm A — Lọc và sắp xếp (câu 1–8)

🏷️ [Module 00](./00-sql-basics.md) · [02](./02-logical-query-processing.md)

**Q1.** Có bao nhiêu SKU **không còn bán được**, tức là số lượng khả dụng (`stock_on_hand - stock_reserved`) bằng 0?

> Có một bảng số liệu đã công bố nói 4.199 SKU "hết hàng". Số của bạn nên khác con số đó. Vì sao?

**Q2.** Có bao nhiêu sản phẩm đang ở trạng thái nháp (`draft`) và chưa bị xóa mềm?

**Q3.** Có bao nhiêu shop đạt rating tuyệt đối 5.0? Liệt kê `id` của 2 shop đầu tiên theo `id` tăng dần.

**Q4.** Có bao nhiêu đơn có mã đơn (`order_number`) kết thúc bằng `00`?

**Q5.** Có bao nhiêu đơn có giá trị từ 5 triệu (tính) đến 10 triệu (không tính)?

**Q6.** Có bao nhiêu dòng đơn hàng có thành tiền (`line_total`) từ 10 triệu trở lên?

**Q7.** Giá trung bình của các SKU biến thể `Trắng / XL`, làm tròn tới đồng?

**Q8.** Có bao nhiêu đơn đã giao (`delivered`) trong 30 ngày gần nhất (`days_ago` từ 0 tới 29, theo đúng quy ước ở [mục 2](#2-luật-chơi))?

---

## 5. Nhóm B — NULL (câu 9–14)

🏷️ [Module 03](./03-null-and-three-valued-logic.md)

**Q9.** Marketing muốn gửi email cho mọi khách **không ở TP.HCM**, kể cả khách chưa khai thành phố. Danh sách có bao nhiêu người?

> Viết cách "tự nhiên" nhất trước, ghi số lại, rồi mới sửa.

**Q10.** Bao nhiêu phần trăm review có viết bình luận? Làm tròn 2 chữ số.

**Q11.** Những dòng đơn hàng mà SKU đã bị xóa khỏi hệ thống: có bao nhiêu dòng, và tổng thành tiền của chúng là bao nhiêu?

**Q12.** ⭐ Có bao nhiêu SKU **chưa từng xuất hiện trong dòng đơn**? Yêu cầu: **viết bằng `NOT IN`**, và phải ra đúng.

> ⚠️ Câu này có hai cái bẫy. Bẫy đầu là NULL: nếu bạn ra `0`, hãy đọc lại [module 03 mục 5](./03-null-and-three-valued-logic.md). Bẫy thứ hai là hiệu năng: nếu câu đã đúng mà chạy quá 1 phút, hủy nó, chạy `SET work_mem = '64MB';` rồi chạy lại. Ghi lại **cả hai** thời gian vào `explain.md`, rồi viết thêm một phiên bản bằng `NOT EXISTS` và đo. Bạn sẽ hiểu tường tận vì sao ở [L2 · Thuật toán JOIN](../3-engine-internals/03-join-algorithms.md).

**Q13.** Khách hàng đang ở bao nhiêu thành phố khác nhau, và bao nhiêu khách chưa khai thành phố? Trả về 1 hàng, 2 cột.

**Q14.** Kiểm tra chất lượng dữ liệu: có bao nhiêu sản phẩm **đã bị xóa mềm nhưng vẫn mang trạng thái `published`**?

> Con số này cho bạn biết gì về việc chỉ lọc `status = 'published'` ở trang chủ?

---

## 6. Nhóm C — Gom nhóm (câu 15–22)

🏷️ [Module 05](./05-aggregation-and-grouping.md)

**Q15.** Số đơn theo từng trạng thái. Xếp theo số đơn giảm dần; bằng nhau thì theo tên trạng thái A→Z. Trạng thái nào đứng thứ 2?

**Q16.** Tổng doanh thu toàn sàn.

**Q17.** 3 shop có doanh thu cao nhất. Cho `shop_id` và doanh thu của shop đứng đầu.

**Q18.** Có bao nhiêu shop **từng có ít nhất một** đơn bị hủy?

> Con số này nhỏ đến bất ngờ. Ghi nhận nó, vì câu 45 sẽ cần đến.

**Q19.** Danh mục nào có **ít** sản phẩm đang bán nhất (`published`, chưa xóa)? Cho tên danh mục và số sản phẩm.

**Q20.** Có bao nhiêu khách hàng từng có ít nhất một đơn bị hủy?

**Q21.** Có bao nhiêu sản phẩm có điểm review trung bình từ 4 trở lên?

**Q22.** Tổng giá trị đơn theo từng trạng thái, **kèm một dòng tổng cộng** ở cuối, trong **một** câu lệnh (gợi ý: `ROLLUP`). Dòng tổng cộng bằng bao nhiêu?

---

## 7. Nhóm D — JOIN (câu 23–30)

🏷️ [Module 04](./04-joins-from-first-principles.md)

**Q23.** Doanh thu theo thành phố **của shop**. Thành phố nào đứng cuối, và bao nhiêu?

**Q24.** 3 danh mục có doanh thu cao nhất, tính từ **dòng đơn hàng** (`line_total`) của đơn `delivered`. Dòng có SKU đã bị xóa không tính được danh mục, nên bỏ qua. Cho tên danh mục đứng đầu và doanh thu của nó.

**Q25.** ⭐ Với sản phẩm `id = 1`: tổng thành tiền ở các đơn `delivered`, và số review. Trả về 1 hàng, 2 cột.

> Viết bằng **một** chuỗi JOIN `products → skus → order_items` và `products → reviews` trước. Ghi lại con số. Rồi viết lại cho đúng. Câu sai lệch **gấp mấy lần**? Con số đó bằng gì?

**Q26.** Có bao nhiêu sản phẩm (chưa xóa) **không có review nào từ 4 sao trở lên**? Bắt buộc dùng `LEFT JOIN`.

> Điều kiện `rating >= 4` đặt ở `ON` hay ở `WHERE`? Thử cả hai.

**Q27.** Có bao nhiêu **đơn hàng** chứa ít nhất một dòng có SKU đã bị xóa?

**Q28.** Có bao nhiêu đơn mà khách và shop ở **cùng thành phố**?

**Q29.** Self join: có bao nhiêu **cặp** SKU thuộc cùng một sản phẩm mà giá chênh nhau hơn 4 triệu? Mỗi cặp chỉ đếm một lần.

**Q30.** Tổng số lượng (`quantity`) đã giao của sản phẩm `id = 42`, cộng qua mọi SKU của nó trong các đơn `delivered`.

---

## 8. Nhóm E — Subquery và CTE (câu 31–37)

🏷️ [Module 06](./06-subqueries-and-ctes.md)

**Q31.** Có bao nhiêu SKU có giá **cao hơn giá trung bình của các SKU cùng sản phẩm**?

**Q32.** Có bao nhiêu **sản phẩm** chưa từng bán được cái nào (không SKU nào của nó xuất hiện trong đơn hàng)?

**Q33.** Có bao nhiêu khách có tổng chi tiêu (đơn `delivered`) **cao hơn mức chi tiêu trung bình** của những khách đã có đơn `delivered`?

**Q34.** Có bao nhiêu shop đang có ít nhất một sản phẩm nháp (`draft`, chưa xóa)? Dùng `EXISTS`.

**Q35.** Có bao nhiêu shop có doanh thu vượt **120%** doanh thu trung bình của toàn bộ shop, tính shop chưa giao đơn là 0?

**Q36.** 3 đơn có giá trị cao nhất của shop `id = 1`, bằng nhau thì `id` nhỏ trước. Cho 3 `id` đơn.

**Q37.** Số đơn của từng ngày trong 7 ngày gần nhất (`days_ago` 0 → 6). Trả về 7 hàng.

> Ngày `days_ago = 0` có số đơn chỉ bằng khoảng một nửa các ngày khác. Đó không phải lỗi của bạn. Bạn có giải thích được nó từ công thức sinh dữ liệu ở `02-seed-data.sql` không? (Gợi ý: `(random() * 540)::int` làm tròn, chứ không cắt.)

---

## 9. Nhóm F — Window function (câu 38–44)

🏷️ [Module 07](./07-window-functions.md)

**Q38.** Shop có doanh thu cao nhất **trong mỗi thành phố**. Trả về 5 hàng: thành phố, `shop_id`, doanh thu. Cho `shop_id` đứng đầu ở Hà Nội và ở Hải Phòng.

**Q39.** Với mỗi danh mục, 2 SKU đắt nhất trong số các sản phẩm đang bán (`published`, chưa xóa). Luật hòa: cùng giá thì `id` nhỏ trước. Cho 2 `id` SKU của danh mục `id = 3`.

**Q40.** Doanh thu **cộng dồn** theo ngày trong 7 ngày gần nhất, từ ngày cũ nhất (`days_ago = 6`) tới ngày mới nhất. Giá trị cộng dồn ở ngày `days_ago = 3` là bao nhiêu?

**Q41.** Chỉ xét các ngày `days_ago` từ 1 tới 30: **lọc khoảng này trước**, rồi so số đơn của mỗi ngày với ngày liền trước nó **trong khoảng đó** (ngày liền trước = `days_ago` lớn hơn 1). Ngày `days_ago = 30` không có ngày liền trước trong khoảng nên không tính. Ngày nào tăng nhiều nhất? Cho `days_ago` và mức tăng.

**Q42.** Tỷ trọng tổng giá trị đặt hàng (tính từ `line_total` của **mọi** dòng có SKU còn tồn tại, không lọc trạng thái đơn) của từng danh mục trên tổng, làm tròn 2 chữ số. Danh mục đứng đầu chiếm bao nhiêu %?

**Q43.** Giá trị **trung vị** của đơn `delivered`? So với giá trị trung bình, cái nào lớn hơn, và điều đó nói gì về phân phối giá trị đơn?

**Q44.** Với mỗi khách, khoảng cách từ đơn đầu tiên tới đơn gần nhất là bao nhiêu ngày? Cho giá trị **trung bình** (làm tròn 1 chữ số), **lớn nhất** và **nhỏ nhất** qua mọi khách.

---

## 10. Nhóm G — Tổng hợp (câu 45–50)

🏷️ [Module 09](./09-advanced-query-patterns.md) · và mọi module trước

**Q45.** ⭐ Báo cáo tỷ lệ hủy đơn theo thành phố **của khách**, khách chưa khai thành phố gộp thành nhóm `(chưa rõ)`. 6 hàng: thành phố, số đơn, tỷ lệ hủy (%, 2 chữ số).

> Kết quả có một điểm bất thường rất lớn. Tìm nó, rồi dùng `02-seed-data.sql` để giải thích **vì sao** dữ liệu lại như vậy. Liên hệ với câu 18. Đây không chỉ là chuyện của dữ liệu giả: khi hai cột **tương quan** mạnh với nhau như thế, planner đoán sai số hàng. Bạn sẽ gặp lại đúng hiện tượng này ở [L2 · Planner](../3-engine-internals/02-planner-and-statistics.md).

**Q46.** Với mỗi sản phẩm, lấy review **mới nhất** (`created_at` lớn nhất; bằng nhau thì `id` lớn hơn). Có bao nhiêu sản phẩm mà review mới nhất là 5 sao? Gợi ý: `DISTINCT ON`.

**Q47.** Keyset pagination: trang trước kết thúc ở SKU có `(price, id) = (1000000, 500)`, sắp theo `price` rồi `id` tăng dần. Cho 3 `id` đầu tiên của trang tiếp theo. **Không** dùng `OFFSET`.

**Q48.** Trong `BEGIN` … `ROLLBACK`: nhập thêm 10 đơn vị cho **mọi** SKU có `stock_on_hand = 0`, và dùng `RETURNING` để đếm số SKU vừa cập nhật **trong cùng câu lệnh**. Sau `ROLLBACK`, kiểm tra lại số SKU có `stock_on_hand = 0`.

**Q49.** Kiểm tra rủi ro: có bao nhiêu SKU **đang bị giữ hàng** (`stock_reserved > 0`) mà sản phẩm của nó **đã bị xóa mềm**?

**Q50.** ⭐⭐ Báo cáo cấp thành phố **của shop**, một câu lệnh, 5 hàng, mỗi hàng gồm: số shop · số sản phẩm đang bán · doanh thu · tỷ lệ hủy (% trên tổng số đơn, 2 chữ số). Cho cả 4 con số của **TP.HCM**.

> Cách "tự nhiên" là JOIN `shops → orders` và `shops → products` trong cùng một câu rồi `GROUP BY`. Viết thử cách đó trước, và xem doanh thu TP.HCM ra bao nhiêu. Doanh thu đúng phải **khớp chính xác** con số ở câu 23.

---

## 11. Đáp số

Chỉ mở **sau khi** viết xong cả nhóm. Số viết theo kiểu Việt Nam: dấu `.` phân cách hàng nghìn, dấu `,` trước phần thập phân.

Ra đúng số rồi mà vẫn muốn so cách viết? Có [lời giải SQL tham khảo cho 50 câu](./solutions/50-queries.sql) — nhưng **chỉ mở sau khi câu của bạn đã ra đúng số**. Đọc lời giải trước khi tự vật lộn giống xem đáp án ô chữ: thấy hiểu ngay, quên ngay. Và đúng số chưa chắc đã đúng ý: thử bẻ query của bạn bằng dữ liệu nhỏ như ở [Gian hàng ba phút](../labs/02-mini-sql.md) — thêm một hàng trùng, một NULL, một nhóm rỗng — xem nó còn đứng vững không.

<details>
<summary><b>Nhóm A</b> (1–8)</summary>

| Câu | Đáp số |
| --- | --- |
| Q1 | **4.223**. Hơn 4.199 là 24 SKU còn hàng nhưng đã bị giữ hết |
| Q2 | **2.633** |
| Q3 | **10** shop · `id` 13, 35 |
| Q4 | **3.000** |
| Q5 | **71.427** |
| Q6 | **75.587** |
| Q7 | **2.514.311** |
| Q8 | **10.887**. Nếu ra 11.294, bạn đã lấy `days_ago` từ 0 tới **30**, tức 31 ngày |

</details>

<details>
<summary><b>Nhóm B</b> (9–14)</summary>

| Câu | Đáp số |
| --- | --- |
| Q9 | **40.000**. Cách "tự nhiên" `city <> 'TP.HCM'` cho 35.000, sót 5.000 khách NULL. Sửa bằng `IS DISTINCT FROM` hoặc `OR city IS NULL` |
| Q10 | **75,00** |
| Q11 | **5.474** dòng · **28.857.296.000,00** |
| Q12 | **10.000**. `NOT IN` không lọc NULL cho ra **0**. Đo trên máy kiểm chứng: `NOT IN` với `work_mem` mặc định 4MB chạy **hơn 2 phút** (phải hủy); với 64MB chạy khoảng **0,2 giây**; `NOT EXISTS` khoảng **0,08 giây** |
| Q13 | **5** thành phố · **5.000** khách |
| Q14 | **494** |

</details>

<details>
<summary><b>Nhóm C</b> (15–22)</summary>

| Câu | Đáp số |
| --- | --- |
| Q15 | `delivered` 203.636 · **`confirmed` 29.091** · `shipping` 29.091 · `pending` 26.182 · `cancelled` 12.000. `confirmed` và `shipping` hòa nhau, và luật hòa theo tên đặt `confirmed` lên trước |
| Q16 | **2.785.496.074.000,00** |
| Q17 | 94 · 34 · 74. Đầu bảng: shop **94**, **27.576.050.000,00** |
| Q18 | **8** |
| Q19 | **Thời trang nam** (`id = 1`), **1.038** sản phẩm |
| Q20 | **2.000** |
| Q21 | **8.000** |
| Q22 | **3.973.593.205.000,00** |

</details>

<details>
<summary><b>Nhóm D</b> (23–30)</summary>

| Câu | Đáp số |
| --- | --- |
| Q23 | Cuối bảng: **TP.HCM**, **460.394.170.000,00** |
| Q24 | **Sách**, **390.212.209.000,00** (tiếp theo: Thực phẩm, Thời trang nữ) |
| Q25 | **34.811.000,00** · **4** review. Câu fan-out cho 139.244.000,00, tức sai **gấp 4 lần**, đúng bằng số review |
| Q26 | **11.636**. Nếu đặt `rating >= 4` ở `WHERE`, `LEFT JOIN` biến thành `INNER JOIN` và kết quả sai |
| Q27 | **5.474**. Trùng với Q11 vì mỗi đơn có tối đa một dòng như vậy. Bạn kiểm chứng được điều đó không? |
| Q28 | **60.000** |
| Q29 | **1.804** |
| Q30 | **70** |

</details>

<details>
<summary><b>Nhóm E</b> (31–37)</summary>

| Câu | Đáp số |
| --- | --- |
| Q31 | **22.496** |
| Q32 | **4.000** |
| Q33 | **23.781** |
| Q34 | **190** |
| Q35 | **48** |
| Q36 | **10600 · 26600 · 42600** (cả ba cùng 9.962.000,00; chỉ luật hòa mới quyết định thứ tự) |
| Q37 | `days_ago` 0→6: **266 · 570 · 540 · 540 · 544 · 510 · 516** |

</details>

<details>
<summary><b>Nhóm F</b> (38–44)</summary>

| Câu | Đáp số |
| --- | --- |
| Q38 | Hà Nội → shop **10** · Hải Phòng → shop **178**. Đầy đủ: Cần Thơ 94 · Đà Nẵng 182 · Hải Phòng 178 · Hà Nội 10 · TP.HCM 6 |
| Q39 | **3935, 13623** |
| Q40 | **19.770.208.000,00** |
| Q41 | `days_ago` **22**, tăng **41** đơn. Nếu ra `days_ago` 30, tăng 71: bạn đã tính `lag` trên toàn bộ dữ liệu rồi mới lọc, nên ngày 30 được so với ngày 31 nằm ngoài khoảng. Window chạy **sau** `WHERE` ([module 07](./07-window-functions.md#nó-chạy-ở-bước-nào)): lọc ở đâu quyết định `lag` nhìn thấy gì |
| Q42 | **Sách 12,71%** |
| Q43 | Trung vị **13.495.500** · trung bình ≈ **13.678.800**. Trung bình lớn hơn trung vị: phân phối lệch phải, vài đơn rất lớn kéo trung bình lên |
| Q44 | Trung bình **385,6** ngày · lớn nhất **540** · nhỏ nhất **45** |

</details>

<details>
<summary><b>Nhóm G</b> (45–50)</summary>

| Câu | Đáp số |
| --- | --- |
| Q45 | Cần Thơ 60.000 · 0,00 · `(chưa rõ)` 30.000 · 0,00 · Đà Nẵng 60.000 · 0,00 · Hải Phòng 60.000 · 0,00 · Hà Nội 30.000 · 0,00 · **TP.HCM 60.000 · 20,00**. **Mọi** đơn hủy đều của khách TP.HCM, và (Q18) cũng chỉ rơi vào 8 shop. Nguyên nhân: đơn hủy là `g % 25 = 0`, khách là `1 + g % 50000`, nên `customer_id % 5 = 1`, tức luôn là TP.HCM |
| Q46 | **4.000** |
| Q47 | **4893 · 12298 · 23420** |
| Q48 | `RETURNING` đếm được **4.199** · trong transaction còn **0** · sau `ROLLBACK` lại là **4.199** |
| Q49 | **179** |
| Q50 | TP.HCM: **40** shop · **2.493** sản phẩm · **460.394.170.000,00** · **20,00%**. Phiên bản JOIN `orders` và `products` trong cùng một lượt (lọc sản phẩm đang bán ngay ở `ON`) cho doanh thu TP.HCM **35.346.418.513.000,00**, sai **gấp khoảng 76,8 lần**. Con số sai của bạn có thể khác tùy cách lọc, nhưng sẽ lớn hơn **hàng chục lần** |

</details>

---

## 12. Sau khi chấm

### Chấm điểm

- **≥ 45/50:** qua L0. Sang [L1 · Data Modeling](../2-data-modeling/).
- **40–44:** nhìn `mistakes.md`. Nếu lỗi tập trung ở một nhóm, đọc lại đúng module đó rồi làm lại **cả nhóm**, không chỉ những câu sai.
- **< 40:** chưa nên sang L1. Thiết kế dữ liệu được diễn đạt bằng SQL; thiếu nền ở đây, bạn sẽ học L1 như học thuộc lòng.

### Ba câu hỏi để tự nhìn lại

Viết câu trả lời vào cuối `mistakes.md`:

1. **Nhóm nào sai nhiều nhất?** Các lỗi đó có chung một nguyên nhân gốc không, ví dụ NULL hay fan-out?
2. **Có câu nào bạn ra đúng số mà vẫn không chắc vì sao nó đúng không?** Câu đó nguy hiểm hơn câu sai: lần sau dữ liệu khác, nó sẽ sai mà bạn không biết.
3. **Trong 10 câu chậm nhất, bạn đoán trước đúng bao nhiêu câu?** Ghi con số này lại. Nó là **điểm xuất phát** của năng lực "dự đoán" mà [L2](../3-engine-internals/) sẽ rèn. Làm lại bài đoán này sau khi xong L2 và so sánh hai con số.

### Làm lại sau 1 tháng

Theo [nguyên tắc ôn ngắt quãng](../ROADMAP.md#5-phương-pháp-học--thứ-quyết-định-bạn-có-tới-đích-không): sau một tháng, chọn ngẫu nhiên 10 câu, viết lại từ đầu **không** nhìn `answers.sql`. Nếu bạn viết lại nhanh hơn và gọn hơn lần đầu, kiến thức đã bám rễ.

---

**Tiếp theo:** [Track 2 · Data Modeling](../2-data-modeling/): từ đọc/viết SQL sang **thiết kế** thứ mà SQL truy vấn.

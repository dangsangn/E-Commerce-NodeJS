# Capstone 4 — Mạng xã hội: news feed

> **Thời lượng ước tính:** 10–14 giờ, chia ít nhất ba buổi. Buổi đầu thiết kế, buổi hai dựng seed lớn và **đo**, buổi ba viết ADR từ con số đo được.
>
> **Điều kiện tiên quyết:** xong [Track 2 · Data Modeling](../README.md) · [Index và EXPLAIN](../../5-performance/01-indexing-and-explain.md), vì quyết định lớn nhất của bài này được chọn bằng `EXPLAIN (ANALYZE, BUFFERS)`, không bằng cảm giác.
>
> **Bất biến linh hồn:** feed phải nhanh với người có 5 triệu follower **lẫn** người có 50. Và nó không bao giờ được cho bạn thấy bài của người đã chặn bạn.

---

## Mục lục

1. [Bản mô tả từ product owner](#1-bản-mô-tả-từ-product-owner)
2. [Vì sao bài này khó](#2-vì-sao-bài-này-khó)
3. [Việc của bạn](#3-việc-của-bạn)
4. [Gợi ý theo tầng](#4-gợi-ý-theo-tầng)
5. [Tiêu chí riêng của domain](#5-tiêu-chí-riêng-của-domain)
6. [Lời giải tham khảo](#6-lời-giải-tham-khảo)
7. [Mở rộng](#7-mở-rộng)

---

## 1. Bản mô tả từ product owner

> **Từ:** Chị Hạnh, PO dự án "Gần" · **Tới:** team backend
>
> Chào cả nhà, đây là bản mô tả giai đoạn 1 của mạng xã hội "Gần". Mình viết theo trải nghiệm người dùng, phần kỹ thuật nhờ các bạn.
>
> Người dùng **kết bạn** với nhau bằng nút "Theo dõi". Ai theo dõi ai thì thấy bài của người đó trên **trang chủ**, mới nhất ở trên, cuộn xuống thì tải thêm. Giai đoạn 1 chưa cần thuật toán xếp hạng, cứ theo thời gian là được.
>
> Mỗi bài có nút **Thích**. Giống Facebook, người dùng chọn được cảm xúc (thích, thương, haha, wow, buồn, phẫn nộ), bấm lại để đổi. Dưới bài hiển thị tổng số cảm xúc, và nút của mình phải sáng lên nếu mình đã bấm.
>
> Người dùng **bình luận** và **trả lời bình luận**. Đừng để sâu vô tận như Reddit, đọc rất rối. Ba tầng là đủ.
>
> Bài có thể gắn **#hashtag**. Trang Khám phá có mục "Đang thịnh hành" lấy hashtag nổi nhất 24 giờ qua.
>
> Trang cá nhân có danh sách bài của người đó, số người theo dõi và đang theo dõi. Khi xem trang của người khác, hiện thêm dòng "Có 12 người bạn biết cũng theo dõi người này".
>
> Người dùng có thể **chặn** người khác: chặn rồi thì **không thấy nhau nữa**. Cũng có thể **ẩn** một người: vẫn theo dõi nhưng bài người đó không lên trang chủ.
>
> Có **thông báo**: ai theo dõi mình, ai thả cảm xúc, ai bình luận hay trả lời mình.
>
> Người dùng xóa bài thì bài phải **biến mất khỏi trang chủ của mọi người**.
>
> **Số liệu dự kiến sau 12 tháng:** 2 triệu người dùng hoạt động mỗi ngày. Trung bình mỗi người theo dõi 150 tài khoản. Khoảng 300 tài khoản ca sĩ, KOL có từ 1 đến **5 triệu** người theo dõi. 1 triệu bài mới mỗi ngày, 20 triệu lượt cảm xúc mỗi ngày. Trang chủ được mở 50 triệu lần mỗi ngày, mỗi lần 20 bài. Khi một ca sĩ đăng MV mới, bài đó nhận **vài chục nghìn cảm xúc trong 5 phút đầu**.
>
> Trang chủ phải mở dưới 200 ms, kể cả với người theo dõi 5.000 tài khoản.

Đọc lại một lần nữa với cây bút đỏ. "Kết bạn" và "Theo dõi" trong cùng một câu là hai mô hình dữ liệu khác nhau. "Không thấy nhau nữa" là một chiều hay hai chiều? Bài đã có trong trang chủ của 5 triệu người rồi mới bị xóa thì sao? "24 giờ qua" tính từ đâu khi bạn chạy trên dữ liệu seed? Mỗi chỗ mơ hồ là một câu hỏi cho `00-questions.md`.

---

## 2. Vì sao bài này khó

Ba capstone trước có một điểm chung: đúng sai được quyết định bởi **ràng buộc**. Bài này thêm một chiều mới: thiết kế đúng về dữ liệu vẫn có thể **sai về quy mô**, và bạn chỉ biết khi đo.

**Khó thứ nhất: cùng một câu truy vấn, hai người dùng, hai thế giới.**
Trang chủ của bạn là "bài mới nhất của những người tôi theo dõi". Câu SQL cho nó dài năm dòng. Nhưng người theo dõi 8 tài khoản ít đăng và người theo dõi 5.000 tài khoản bắt Postgres làm hai việc rất khác nhau. Một plan nhanh cho người này có thể chậm gấp trăm lần cho người kia. Câu hỏi: **ai trả giá cho trang chủ, người viết lúc đăng bài hay người đọc lúc mở app?** Và cái giá ấy thay đổi thế nào khi người viết có 5 triệu follower?

**Khó thứ hai: con số dưới bài là cache, và cache có thể thành điểm nghẽn.**
"1,2 nghìn cảm xúc" là một con số đếm sẵn. Đếm lại mỗi lần hiển thị thì chậm. Đếm sẵn thì phải giữ cho đúng, và khi vài chục nghìn người cùng bấm vào **một** bài trong 5 phút, họ cùng tranh nhau sửa **một** hàng. Bạn đã gặp bài toán này dưới tên khác: một SKU flash sale bị mọi người cùng trừ tồn kho ([Workshop mục 5](../05-schema-design-workshop.md#5-quyết-định-4-tồn-kho--mô-hình-chống-oversell), [Lost update](../../4-transactions/01-transactions-and-concurrency.md#4-lost-update-bug-làm-bán-quá-tồn-kho)). Vỏ khác, ruột giống.

**Khó thứ ba: dữ liệu dẫn xuất phải biết "chết" đúng lúc.**
Nếu bạn quyết định dựng sẵn trang chủ cho từng người, bạn có một bảng **dẫn xuất** lớn hơn nhiều lần bảng gốc. Rồi người dùng xóa bài, chặn nhau, bỏ theo dõi. Bảng dẫn xuất phải phản ánh những thay đổi đó, hoặc truy vấn đọc phải tự che đi. **Ai là nguồn sự thật, ai chỉ là bản sao, và bản sao được phép sai trong bao lâu?**

> **Phép so sánh mang theo:** hãy nghĩ trang chủ như **hòm thư**. Fan-out on write giống bưu điện bỏ một bản sao lá thư vào hòm của từng người nhận ngay khi thư tới: mở hòm thì nhanh, nhưng một thông báo gửi 5 triệu hộ thì bưu điện kẹt cả ngày. Fan-out on read giống mỗi người tự đi tới nhà từng người quen để xem họ có gì mới: không ai phải sao chép gì, nhưng người quen 5.000 nhà thì đi mãi không xong. Hệ thống thật hầu như luôn là **kết hợp**, và đường ranh giới được vẽ bằng số đo.

---

## 3. Việc của bạn

### Truy vấn nghiệp vụ bắt buộc

| # | Truy vấn | Ghi chú |
| --- | --- | --- |
| Q1 | Trang chủ trang 1: 20 bài mới nhất của người tôi theo dõi | Không có bài đã xóa, của người chặn/bị chặn, của người tôi ẩn |
| Q2 | Trang chủ trang kế tiếp | Phân trang bằng **cursor**, không `OFFSET`. Hai bài cùng thời điểm không được mất hay lặp |
| Q3 | Trang cá nhân của một người, nhìn từ góc một người xem cụ thể | Có chặn thì rỗng |
| Q4 | Một bài (hoặc cả trang feed): tổng cảm xúc và cảm xúc **của tôi** | Không N+1 |
| Q5 | Toàn bộ bình luận của một bài, xếp như cây: cha rồi tới các con | Bình luận đã xóa còn con thì hiện `[đã xóa]` |
| Q6 | "Người bạn biết cũng theo dõi người này" | Người tôi theo dõi mà cũng theo dõi X |
| Q7 | Hashtag thịnh hành 24 giờ | Tính tới bài **mới nhất** trong dữ liệu, không phải `now()`, để chạy được trên seed |
| Q8 | Số thông báo chưa đọc và 20 thông báo mới nhất | |

### Yêu cầu riêng của bài này

1. **Đo trước khi quyết định feed.** Viết script seed tối thiểu 50.000 user, phân bố follower **lệch** (vài celebrity khoảng 20.000 follower, đa số dưới 100), 500.000 bài. Đo bằng `EXPLAIN (ANALYZE, BUFFERS)` ít nhất ba kiểu người đọc (theo dõi ít, trung bình, rất nhiều) với mỗi chiến lược bạn cân nhắc. Đo chi phí ghi khi một celebrity đăng bài. Mỗi phép đo chạy ít nhất năm lần, báo cáo **khoảng**, không báo một số.
2. **Chặn phải có chỗ đứng rõ ràng.** Viết ra: chặn được bảo vệ lúc ghi, lúc đọc, hay cả hai. Nếu bạn nói "lúc ghi", chứng minh bằng **hai session thật** rằng nó không bị đua.
3. **Mọi counter có kế hoạch đối soát**, kể cả khi bạn tin trigger của mình đúng.

### Bộ bài nộp

Đúng [bộ bảy file chuẩn của hub](./README.md#4-bộ-bài-nộp-chuẩn), database riêng `cap_feed`. Thêm hai file:

| File | Nội dung |
| --- | --- |
| `07-seed-big.sql` | Seed lớn, chạy lại được, có `setseed()` để ra cùng dữ liệu |
| `08-measurements.md` | Bảng số đo, plan rút gọn, máy đo, và ADR feed **trích** bảng này |

---

## 4. Gợi ý theo tầng

Mở từng gợi ý một, và chỉ khi đã bí ít nhất 20 phút.

<details><summary>Gợi ý 1 — Những câu hỏi đổi cả mô hình</summary>

Trước khi vẽ bảng nào, viết câu trả lời (hoặc giả định) cho ba câu:

- **"Kết bạn" hay "Theo dõi"?** Quan hệ hai chiều cần cả hai người đồng ý (Facebook bạn bè) và quan hệ một chiều (Instagram, X) là hai cấu trúc dữ liệu khác nhau. Một cái là cạnh vô hướng, một cái là cạnh có hướng. Chọn sai thì đổi cả bảng.
- **Chặn có tác dụng mấy chiều?** Nếu A chặn B, B có còn thấy A không? Và quan hệ theo dõi đang có giữa hai người đi đâu?
- **Celebrity là một loại tài khoản hay chỉ là một con số?** Nếu là con số, đường ranh nằm ở đâu, và chuyện gì xảy ra với người đang ở đúng ngưỡng, hôm nay 9.999 follower, mai 10.001?

Rồi với trang chủ, viết ra **hai câu SQL**: một câu tính trang chủ từ bảng theo dõi và bảng bài viết lúc đọc, một câu đọc từ một bảng đã dựng sẵn. Đừng tối ưu gì cả. Bạn sẽ đo chúng ở gợi ý 2.

</details>

<details><summary>Gợi ý 2 — Đồ thị, counter, và cách đo cho trung thực</summary>

**Đồ thị theo dõi.** Mỗi cạnh có hướng là một hàng. Truy vấn sẽ đi theo **cả hai chiều**: "tôi theo dõi ai" (dựng trang chủ) và "ai theo dõi tôi" (đẩy bài cho follower, đếm follower). Một khóa chính chỉ phục vụ được một chiều. Chiều kia cần gì?

**Counter.** Tự hỏi bốn câu cho mỗi con số đếm sẵn: nguồn sự thật là bảng nào? Ai cập nhật nó, trong cùng transaction hay sau? Điều gì ngăn nó âm? Query nào phát hiện nó lệch? Rồi tưởng tượng 300 người cùng bấm thích một bài trong cùng một giây, và đọc lại [mục 4 của Transaction](../../4-transactions/01-transactions-and-concurrency.md#4-lost-update-bug-làm-bán-quá-tồn-kho).

**Bảng dựng sẵn.** Nếu có, khóa của nó phải phục vụ đúng một truy vấn: "20 dòng mới nhất của user X, rồi 20 dòng tiếp theo sau cursor". Nhớ lại luật cột trái nhất và [keyset pagination](../../1-sql-foundations/09-advanced-query-patterns.md#9-phân-trang-offset-vs-keyset). Rồi nghĩ trước: bảng này lớn nhất hệ thống, sau này bạn sẽ muốn xóa dữ liệu cũ theo tuần. [Partition](../../6-operations/02-ops-and-tuning.md#6-partitioning) đòi khóa chính phải chứa cột gì?

**Seed lệch.** `random()` cho phân bố đều, nên mọi user giống nhau và bạn sẽ không thấy gì. Lũy thừa của `random()` đẩy giá trị về phía nhỏ, đủ để giả lập "vài người rất nổi tiếng, đa số vô danh":

```sql
SELECT setseed(0.1);
SELECT 1 + floor(10 * power(random(), 2))::int AS bucket, count(*)
FROM generate_series(1, 10000) GROUP BY 1 ORDER BY 1;
-- bucket 1: 3211 · bucket 2: 1298 · ... · bucket 10: 498   (số mũ càng lớn càng lệch)
```

Dùng nó để chọn **người được theo dõi**. Số người mỗi user theo dõi cũng nên lệch, ví dụ `floor(8 * exp(random() * 3.5))`.

**Đo cho trung thực.** Chạy mỗi query một lần để làm ấm cache, rồi đo năm lần. Ghi cả `Execution Time` lẫn dòng `Buffers` đầu tiên. Thời gian đổi theo máy, **số buffer thì không**: đó là con số để so sánh hai thiết kế. Đọc lại [mục 6 của Index và EXPLAIN](../../5-performance/01-indexing-and-explain.md#6-đọc-explain--hướng-dẫn-thực-chiến) nếu `Buffers: shared hit` còn lạ.

Chọn người đo cho khéo: **người theo dõi ít tài khoản ít đăng bài** là người dễ bị bỏ quên nhất, và có thể là người làm bạn bất ngờ nhất.

</details>

<details><summary>Gợi ý 3 — Cây bình luận, chặn đua, và hai bài học Postgres mới</summary>

**Bài học nhỏ 1: khóa ngoại tổng hợp và `NULL`.** Bạn đã dùng FK một cột. FK nhiều cột kiểm tra **cả bộ giá trị** phải tồn tại ở bảng cha, nên nó chặn được kiểu lỗi "cha thuộc nhóm khác". Ví dụ ở domain khác hẳn, thư mục trong ổ đĩa:

```sql
CREATE TABLE folders (
  drive_id  int  NOT NULL,
  id        int  NOT NULL,
  parent_id int,
  name      text NOT NULL,
  CONSTRAINT folders_pkey PRIMARY KEY (id),
  CONSTRAINT folders_drive_id_key UNIQUE (drive_id, id),
  CONSTRAINT folders_parent_fkey FOREIGN KEY (drive_id, parent_id)
    REFERENCES folders (drive_id, id)
);
INSERT INTO folders VALUES (1, 10, NULL, 'Ổ A gốc');   -- parent NULL: FK bỏ qua
INSERT INTO folders VALUES (2, 20, NULL, 'Ổ B gốc');
INSERT INTO folders VALUES (1, 11, 10,   'Ổ A / con'); -- cùng ổ: OK
INSERT INTO folders VALUES (2, 21, 10,   'lai hai ổ');
-- ERROR: insert or update on table "folders" violates foreign key constraint "folders_parent_fkey"
```

Hai điều phải mang theo. Một: bảng cha cần `UNIQUE` trên **đúng bộ cột** được tham chiếu, dù `id` đã là khóa chính. Hai: mặc định (`MATCH SIMPLE`), chỉ cần **một** cột FK là `NULL` thì cả FK bị bỏ qua. Đó là lý do gốc cây vào được. Đó cũng là lỗ hổng: ai đó cố tình để `NULL` một cột để lách. Cái gì bịt lỗ đó?

Giờ áp vào bình luận và hỏi tiếp: **FK chỉ so sánh được cột, không so sánh được biểu thức**. Bạn muốn "độ sâu của tôi = độ sâu của cha + 1". Nếu không so được biểu thức, bạn có thể **lưu** thứ gì để FK so giúp?

**Bài học nhỏ 2: `ltree` và cái bẫy thứ tự.** Cách khác để lưu cây là lưu nguyên đường đi (materialized path). Extension `ltree` có sẵn kiểu đó:

```sql
CREATE EXTENSION ltree;
CREATE TABLE nodes (path ltree PRIMARY KEY);
INSERT INTO nodes VALUES ('1'), ('1.2'), ('1.9'), ('1.10'), ('1.2.5');
SELECT path FROM nodes ORDER BY path;         -- 1 · 1.10 · 1.2 · 1.2.5 · 1.9   ← 10 đứng trước 2!
SELECT path FROM nodes WHERE path <@ '1.2';   -- 1.2 · 1.2.5   (cả nhánh, không cần đệ quy)
```

Nhãn được so như **chuỗi**, nên `1.10` đứng trước `1.2`. Dùng id làm nhãn thì phải đệm số không đằng trước, hoặc chấp nhận sắp sai. So với danh sách kề + [CTE đệ quy](../../1-sql-foundations/06-subqueries-and-ctes.md#5-cte-đệ-quy) bạn đã biết: cách nào hợp hơn **khi cây chỉ sâu ba tầng và không bao giờ di chuyển nhánh**? Lý do của bạn đi vào ADR.

**Chặn và đua.** Giả sử bạn chặn lúc ghi bằng trigger: "theo dõi thì kiểm tra không có chặn" và "chặn thì xóa theo dõi". Mở hai `psql`. Session A: `BEGIN;` rồi chèn một dòng chặn A↔B, **chưa commit**. Session B: B theo dõi A. B có thấy dòng chặn chưa commit không? Commit A rồi đếm số cặp vừa theo dõi vừa chặn nhau. Nếu ra 1, bạn cần một thứ để hai thao tác trên **cùng một cặp người** xếp hàng. [Advisory lock](../../4-transactions/01-transactions-and-concurrency.md#8-advisory-lock) khóa được một con số tùy ý, kể cả con số đại diện cho một cặp.

</details>

---

## 5. Tiêu chí riêng của domain

Thiếu một điều kiện thì bài không đạt, dù tổng rubric cao (xem [hub mục 5](./README.md#5-rubric-chung)):

1. **Quyết định feed có số đo.** `08-measurements.md` có ít nhất ba kiểu người đọc và chi phí ghi cho tác giả lớn, đo năm lần, báo cáo khoảng. ADR feed trích dẫn bảng đó và có ngưỡng đổi ý bằng con số.
2. **Bình luận không bao giờ có cha ở bài khác**, chặn ở mức A hoặc B, có lệnh phá trong `04-break.sql`.
3. **Feed phân trang keyset có tie-breaker.** Seed có hai bài cùng `created_at`, và bạn chứng minh trang 1 + trang 2 không mất, không lặp bài nào.
4. **Counter có `CHECK` không âm và query đối soát** chạy được, tìm ra ít nhất một chỗ lệch do bạn cố tình gây ra.
5. **Chặn có chỗ đứng.** Nêu rõ chặn được bảo vệ ở đâu, và nếu ở lúc ghi thì có kịch bản hai session chứng minh không đua.

---

## 6. Lời giải tham khảo

<details><summary>Mở sau khi đã tự chấm xong</summary>

### 6.1 Câu hỏi cho PO và giả định

| # | Câu hỏi | Ảnh hưởng nếu trả lời khác |
| --- | --- | --- |
| 1 | "Kết bạn" là quan hệ hai chiều cần đồng ý, hay theo dõi một chiều? | Hai chiều: cạnh vô hướng, cần trạng thái `pending/accepted`. **Đổi cả mô hình đồ thị** |
| 2 | Chặn có tác dụng hai chiều không? Theo dõi đang có thì sao? | Một chiều: feed chỉ lọc một hướng, không cần cắt follow |
| 3 | Xóa bài: biến mất ngay, hay chấp nhận trễ vài giây? Có khôi phục không? | Phải tức thì: truy vấn đọc phải lọc. Có khôi phục: xóa mềm |
| 4 | Celebrity được xác định thế nào? | Nếu là cờ thủ công thay vì ngưỡng: cột cờ, không cần job |
| 5 | Có sửa bình luận, sửa bài không? Có lịch sử sửa? | Có lịch sử: bảng `post_revisions` |
| 6 | Bài của chính mình có lên trang chủ của mình không? | Có: thêm nhánh "bài của tôi" vào Q1 |
| 7 | Trang chủ cuộn về quá khứ tới đâu? | Giới hạn 7 ngày: bảng dựng sẵn được cắt tỉa theo tuần |

**Giả định đã đặt:** G1 theo dõi là cạnh có hướng, không cần duyệt. G2 chặn có tác dụng hai chiều và cắt mọi theo dõi giữa hai người. G3 ẩn chỉ tác dụng lên trang chủ của người ẩn. G4 trang chủ giữ 7 ngày, cũ hơn thì xem trên trang cá nhân. G5 "Thích" trong yêu cầu là tổng mọi loại cảm xúc. G6 bài của mình không lên trang chủ của mình. G7 hashtag lưu chữ thường, không dấu.

### 6.2 Bất biến và ai bảo vệ

| # | Bất biến | Mức | Ai bảo vệ |
| --- | --- | --- | --- |
| I1 | Không ai tự theo dõi, tự chặn chính mình | A | `CHECK` |
| I2 | Một cặp chỉ theo dõi nhau một lần | A | PK `(follower_id, followee_id)` |
| I3 | Mỗi người tối đa một cảm xúc mỗi bài; đổi loại không tạo dòng mới | A | PK `(post_id, user_id)` + `ON CONFLICT DO UPDATE` |
| I4 | Bình luận cha phải cùng bài với bình luận con | B | FK tổng hợp `(post_id, parent_id, …)` |
| I5 | Cây bình luận sâu tối đa 3 tầng | B | Cột `parent_depth` + FK tổng hợp + `CHECK` |
| I6 | Counter không bao giờ âm | A | `CHECK (… >= 0)` |
| I7 | Counter bằng số đếm thật | C + D | Trigger cùng transaction · query đối soát R1 chạy đêm |
| I8 | Hai người đã chặn nhau thì không theo dõi nhau | C | Trigger hai phía + advisory lock theo cặp |
| I9 | Trang chủ không có bài của người chặn/bị chặn/bị ẩn, bài đã xóa | D | Truy vấn đọc Q1–Q3 lọc; test bằng seed nhỏ. Không lên được A–C vì `feed_items` là bản sao có thể cũ |
| I10 | Một bài không xuất hiện hai lần trong một trang chủ | A | PK `feed_items` |
| I11 | Bỏ theo dõi thì bài cũ của người đó rời trang chủ | D | App xóa `feed_items` của tác giả đó trong cùng transaction bỏ theo dõi; đối soát: `feed_items` không có follow tương ứng |
| I12 | Thông báo có đúng hình dạng theo loại | A | `CHECK` |
| I13 | Một hashtag chỉ có một cách viết | A | `CHECK` chữ thường + `UNIQUE` |

### 6.3 ERD

```mermaid
erDiagram
    users ||--o{ follows : "theo dõi (follower)"
    users ||--o{ follows : "được theo dõi (followee)"
    users ||--o{ blocks : ""
    users ||--o{ mutes : ""
    users ||--o{ posts : "đăng"
    posts ||--o{ reactions : ""
    users ||--o{ reactions : ""
    posts ||--o{ comments : ""
    comments ||--o{ comments : "trả lời (cùng bài)"
    posts ||--o{ post_hashtags : ""
    hashtags ||--o{ post_hashtags : ""
    users ||--o{ feed_items : "hòm thư"
    posts ||--o{ feed_items : "bản sao"
    users ||--o{ notifications : "nhận"

    users {
        bigint id PK
        text handle UK
        text feed_mode "push hoặc pull"
        int followers_count "cache"
    }
    follows {
        bigint follower_id PK
        bigint followee_id PK
    }
    posts {
        bigint id PK
        bigint author_id FK
        int like_count "cache"
        timestamptz deleted_at "xóa mềm"
    }
    comments {
        bigint id PK
        bigint post_id FK
        bigint parent_id FK
        smallint parent_depth FK
        smallint depth "0..2"
    }
    feed_items {
        bigint user_id PK
        timestamptz post_created_at PK
        bigint post_id PK
        bigint author_id "denormalize"
    }
```

### 6.4 DDL

```sql
CREATE TABLE users (
  id               bigint GENERATED ALWAYS AS IDENTITY,
  handle           text        NOT NULL,
  display_name     text        NOT NULL,
  followers_count  integer     NOT NULL DEFAULT 0,
  following_count  integer     NOT NULL DEFAULT 0,
  feed_mode        text        NOT NULL DEFAULT 'push',
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT users_pkey PRIMARY KEY (id),
  CONSTRAINT users_feed_mode_check CHECK (feed_mode IN ('push','pull')),
  CONSTRAINT users_handle_format CHECK (handle ~ '^[a-z0-9_]{3,30}$'),
  CONSTRAINT users_followers_count_nonneg CHECK (followers_count >= 0),
  CONSTRAINT users_following_count_nonneg CHECK (following_count >= 0)
);
CREATE UNIQUE INDEX users_handle_key ON users (handle);
-- Thêm SAU khi đo: thiếu nó, nhánh pull của feed quét tuần tự bảng users (mục 6.7).
CREATE INDEX users_pull_idx ON users (id) WHERE feed_mode = 'pull';
COMMENT ON COLUMN users.feed_mode IS
  'push: bài được fan-out vào feed_items. pull: celebrity, bài được kéo lúc đọc. Job đổi cờ có trễ: lên pull khi > 10.000 follower, về push khi < 8.000.';
COMMENT ON COLUMN users.followers_count IS
  'Cache. Nguồn sự thật là follows. Trigger giữ, job đối soát kiểm tra.';

CREATE TABLE follows (
  follower_id  bigint      NOT NULL,
  followee_id  bigint      NOT NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT follows_pkey PRIMARY KEY (follower_id, followee_id),
  CONSTRAINT follows_no_self CHECK (follower_id <> followee_id),
  CONSTRAINT follows_follower_fkey FOREIGN KEY (follower_id) REFERENCES users (id) ON DELETE CASCADE,
  CONSTRAINT follows_followee_fkey FOREIGN KEY (followee_id) REFERENCES users (id) ON DELETE CASCADE
);
-- PK phục vụ "tôi theo dõi ai". Chiều "ai theo dõi tôi" cần index riêng.
CREATE INDEX follows_followee_follower_idx ON follows (followee_id, follower_id);
COMMENT ON TABLE follows IS 'Cạnh có hướng follower_id -> followee_id. A theo dõi B không kéo theo B theo dõi A.';

CREATE TABLE blocks (
  blocker_id  bigint      NOT NULL,
  blocked_id  bigint      NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT blocks_pkey PRIMARY KEY (blocker_id, blocked_id),
  CONSTRAINT blocks_no_self CHECK (blocker_id <> blocked_id),
  CONSTRAINT blocks_blocker_fkey FOREIGN KEY (blocker_id) REFERENCES users (id) ON DELETE CASCADE,
  CONSTRAINT blocks_blocked_fkey FOREIGN KEY (blocked_id) REFERENCES users (id) ON DELETE CASCADE
);
CREATE INDEX blocks_blocked_blocker_idx ON blocks (blocked_id, blocker_id);
COMMENT ON TABLE blocks IS 'Lưu một chiều (ai bấm chặn), nhưng có hiệu lực HAI chiều khi đọc.';

CREATE TABLE mutes (
  muter_id    bigint      NOT NULL,
  muted_id    bigint      NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT mutes_pkey PRIMARY KEY (muter_id, muted_id),
  CONSTRAINT mutes_no_self CHECK (muter_id <> muted_id),
  CONSTRAINT mutes_muter_fkey FOREIGN KEY (muter_id) REFERENCES users (id) ON DELETE CASCADE,
  CONSTRAINT mutes_muted_fkey FOREIGN KEY (muted_id) REFERENCES users (id) ON DELETE CASCADE
);
CREATE INDEX mutes_muted_idx ON mutes (muted_id);

CREATE TABLE posts (
  id             bigint GENERATED ALWAYS AS IDENTITY,
  author_id      bigint      NOT NULL,
  body           text        NOT NULL,
  like_count     integer     NOT NULL DEFAULT 0,
  comment_count  integer     NOT NULL DEFAULT 0,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  deleted_at     timestamptz,
  CONSTRAINT posts_pkey PRIMARY KEY (id),
  CONSTRAINT posts_body_len CHECK (char_length(body) BETWEEN 1 AND 5000),
  CONSTRAINT posts_like_count_nonneg CHECK (like_count >= 0),
  CONSTRAINT posts_comment_count_nonneg CHECK (comment_count >= 0),
  CONSTRAINT posts_deleted_after_created CHECK (deleted_at IS NULL OR deleted_at >= created_at),
  CONSTRAINT posts_author_fkey FOREIGN KEY (author_id) REFERENCES users (id) ON DELETE CASCADE
);
CREATE INDEX posts_author_created_idx ON posts (author_id, created_at DESC, id DESC);
CREATE INDEX posts_created_idx ON posts (created_at);
COMMENT ON COLUMN posts.id IS
  'Identity tăng theo thứ tự ghi: range theo id gần như range theo thời gian, nên partition theo id được mà PK không đổi.';
COMMENT ON COLUMN posts.like_count IS 'Cache tổng cảm xúc mọi loại. Nguồn sự thật: reactions.';

CREATE TABLE reactions (
  post_id     bigint      NOT NULL,
  user_id     bigint      NOT NULL,
  kind        text        NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT reactions_pkey PRIMARY KEY (post_id, user_id),
  CONSTRAINT reactions_kind_check CHECK (kind IN ('like','love','haha','wow','sad','angry')),
  CONSTRAINT reactions_post_fkey FOREIGN KEY (post_id) REFERENCES posts (id) ON DELETE CASCADE,
  CONSTRAINT reactions_user_fkey FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE
);
CREATE INDEX reactions_user_idx ON reactions (user_id);

CREATE TABLE comments (
  id            bigint GENERATED ALWAYS AS IDENTITY,
  post_id       bigint      NOT NULL,
  parent_id     bigint,
  parent_depth  smallint,
  depth         smallint    NOT NULL,
  author_id     bigint      NOT NULL,
  body          text        NOT NULL,
  created_at    timestamptz NOT NULL DEFAULT now(),
  deleted_at    timestamptz,
  CONSTRAINT comments_pkey PRIMARY KEY (id),
  CONSTRAINT comments_post_id_id_depth_key UNIQUE (post_id, id, depth),
  CONSTRAINT comments_depth_max CHECK (depth BETWEEN 0 AND 2),
  CONSTRAINT comments_depth_consistent CHECK (
       (parent_id IS NULL     AND parent_depth IS NULL     AND depth = 0)
    OR (parent_id IS NOT NULL AND parent_depth IS NOT NULL AND depth = parent_depth + 1)),
  CONSTRAINT comments_body_len CHECK (char_length(body) BETWEEN 1 AND 2000),
  CONSTRAINT comments_post_fkey FOREIGN KEY (post_id) REFERENCES posts (id) ON DELETE CASCADE,
  CONSTRAINT comments_author_fkey FOREIGN KEY (author_id) REFERENCES users (id) ON DELETE CASCADE,
  -- Cha phải cùng bài VÀ có đúng độ sâu đã khai. parent_id NULL thì MATCH SIMPLE bỏ qua (gốc).
  CONSTRAINT comments_parent_fkey FOREIGN KEY (post_id, parent_id, parent_depth)
    REFERENCES comments (post_id, id, depth) ON DELETE CASCADE
);
CREATE INDEX comments_post_parent_idx ON comments (post_id, parent_id, created_at);
CREATE INDEX comments_author_idx ON comments (author_id);
COMMENT ON COLUMN comments.parent_depth IS
  'Bản sao depth của cha, chỉ để FK tổng hợp kiểm được depth = cha + 1. CHECK depth_consistent cấm để NULL khi có cha.';

CREATE TABLE hashtags (
  id          bigint GENERATED ALWAYS AS IDENTITY,
  tag         text        NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT hashtags_pkey PRIMARY KEY (id),
  CONSTRAINT hashtags_tag_format CHECK (tag ~ '^[a-z0-9_]{1,64}$')
);
CREATE UNIQUE INDEX hashtags_tag_key ON hashtags (tag);

CREATE TABLE post_hashtags (
  post_id     bigint NOT NULL,
  hashtag_id  bigint NOT NULL,
  CONSTRAINT post_hashtags_pkey PRIMARY KEY (post_id, hashtag_id),
  CONSTRAINT post_hashtags_post_fkey FOREIGN KEY (post_id) REFERENCES posts (id) ON DELETE CASCADE,
  CONSTRAINT post_hashtags_hashtag_fkey FOREIGN KEY (hashtag_id) REFERENCES hashtags (id) ON DELETE RESTRICT
);
CREATE INDEX post_hashtags_hashtag_idx ON post_hashtags (hashtag_id);

CREATE TABLE feed_items (
  user_id          bigint      NOT NULL,
  post_created_at  timestamptz NOT NULL,
  post_id          bigint      NOT NULL,
  author_id        bigint      NOT NULL,
  CONSTRAINT feed_items_pkey PRIMARY KEY (user_id, post_created_at, post_id),
  CONSTRAINT feed_items_user_fkey FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE,
  CONSTRAINT feed_items_post_fkey FOREIGN KEY (post_id) REFERENCES posts (id) ON DELETE CASCADE
);
CREATE INDEX feed_items_post_idx ON feed_items (post_id);
COMMENT ON TABLE feed_items IS
  'Read model, dựng lại được từ follows + posts. Chỉ chứa bài của tác giả push. PK chứa post_created_at để partition theo tuần.';
COMMENT ON COLUMN feed_items.author_id IS 'Denormalize để lọc chặn/ẩn trước LIMIT mà không cần join posts.';

CREATE TABLE notifications (
  id            bigint GENERATED ALWAYS AS IDENTITY,
  recipient_id  bigint      NOT NULL,
  actor_id      bigint      NOT NULL,
  kind          text        NOT NULL,
  post_id       bigint,
  comment_id    bigint,
  created_at    timestamptz NOT NULL DEFAULT now(),
  read_at       timestamptz,
  CONSTRAINT notifications_pkey PRIMARY KEY (id),
  CONSTRAINT notifications_kind_check CHECK (kind IN ('follow','reaction','comment','reply')),
  CONSTRAINT notifications_not_self CHECK (recipient_id <> actor_id),
  CONSTRAINT notifications_shape CHECK (
       (kind = 'follow'   AND post_id IS NULL     AND comment_id IS NULL)
    OR (kind = 'reaction' AND post_id IS NOT NULL AND comment_id IS NULL)
    OR (kind IN ('comment','reply') AND post_id IS NOT NULL AND comment_id IS NOT NULL)),
  CONSTRAINT notifications_recipient_fkey FOREIGN KEY (recipient_id) REFERENCES users (id) ON DELETE CASCADE,
  CONSTRAINT notifications_actor_fkey FOREIGN KEY (actor_id) REFERENCES users (id) ON DELETE CASCADE,
  CONSTRAINT notifications_post_fkey FOREIGN KEY (post_id) REFERENCES posts (id) ON DELETE CASCADE,
  CONSTRAINT notifications_comment_fkey FOREIGN KEY (comment_id) REFERENCES comments (id) ON DELETE CASCADE
);
CREATE INDEX notifications_recipient_idx ON notifications (recipient_id, created_at DESC, id DESC);
CREATE INDEX notifications_unread_idx ON notifications (recipient_id) WHERE read_at IS NULL;
CREATE INDEX notifications_actor_idx ON notifications (actor_id);
CREATE INDEX notifications_post_idx ON notifications (post_id) WHERE post_id IS NOT NULL;
CREATE INDEX notifications_comment_idx ON notifications (comment_id) WHERE comment_id IS NOT NULL;

-- Counter: trigger cùng transaction. Đổi loại cảm xúc (UPDATE kind) không đổi tổng nên không bắt UPDATE.
CREATE FUNCTION follows_counters() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE users SET following_count = following_count + 1 WHERE id = NEW.follower_id;
    UPDATE users SET followers_count = followers_count + 1 WHERE id = NEW.followee_id;
  ELSE
    UPDATE users SET following_count = following_count - 1 WHERE id = OLD.follower_id;
    UPDATE users SET followers_count = followers_count - 1 WHERE id = OLD.followee_id;
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER follows_counters_trg AFTER INSERT OR DELETE ON follows
  FOR EACH ROW EXECUTE FUNCTION follows_counters();

CREATE FUNCTION reactions_counter() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE posts SET like_count = like_count + 1 WHERE id = NEW.post_id;
  ELSE
    UPDATE posts SET like_count = like_count - 1 WHERE id = OLD.post_id;
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER reactions_counter_trg AFTER INSERT OR DELETE ON reactions
  FOR EACH ROW EXECUTE FUNCTION reactions_counter();

CREATE FUNCTION comments_counter() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE posts SET comment_count = comment_count + 1 WHERE id = NEW.post_id;
  ELSE
    UPDATE posts SET comment_count = comment_count - 1 WHERE id = OLD.post_id;
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER comments_counter_trg AFTER INSERT OR DELETE ON comments
  FOR EACH ROW EXECUTE FUNCTION comments_counter();

-- Chặn và theo dõi loại trừ nhau. Hai phía khóa CÙNG một advisory lock theo cặp (không phân biệt chiều).
CREATE FUNCTION lock_user_pair(a bigint, b bigint) RETURNS void LANGUAGE sql AS $$
  SELECT pg_advisory_xact_lock(hashtextextended(least(a, b) || ':' || greatest(a, b), 0))
$$;

CREATE FUNCTION follows_reject_if_blocked() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM lock_user_pair(NEW.follower_id, NEW.followee_id);
  IF EXISTS (SELECT 1 FROM blocks
             WHERE (blocker_id = NEW.follower_id AND blocked_id = NEW.followee_id)
                OR (blocker_id = NEW.followee_id AND blocked_id = NEW.follower_id)) THEN
    RAISE EXCEPTION 'cannot follow: a block exists between % and %',
      NEW.follower_id, NEW.followee_id USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER follows_reject_if_blocked_trg BEFORE INSERT ON follows
  FOR EACH ROW EXECUTE FUNCTION follows_reject_if_blocked();

CREATE FUNCTION blocks_cut_follows() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM lock_user_pair(NEW.blocker_id, NEW.blocked_id);
  DELETE FROM follows
   WHERE (follower_id = NEW.blocker_id AND followee_id = NEW.blocked_id)
      OR (follower_id = NEW.blocked_id AND followee_id = NEW.blocker_id);
  RETURN NULL;
END $$;
CREATE TRIGGER blocks_cut_follows_trg AFTER INSERT ON blocks
  FOR EACH ROW EXECUTE FUNCTION blocks_cut_follows();
```

Ba chỗ đáng dừng lại:

- **`parent_depth` trông thừa, nhưng nó là cái giá rẻ nhất để đẩy I5 từ trigger (C) lên FK (B).** FK không so được `depth - 1`, nên ta lưu sẵn độ sâu của cha rồi để FK kiểm nó khớp thật. `CHECK depth_consistent` bịt lỗ `MATCH SIMPLE`: có cha mà để `parent_depth` NULL thì bị chặn.
- **Vì sao advisory lock mà không `SERIALIZABLE`?** Đọc của trigger là đọc "có dòng chặn nào không", ghi là vào một bảng khác. Đây đúng là write skew, và `SERIALIZABLE` chặn được (đã thử, bỏ advisory lock: transaction commit sau nhận `could not serialize access due to read/write dependencies among transactions`), nhưng nó buộc **mọi** transaction theo dõi trên toàn hệ thống chạy ở mức đó và phải retry. Khóa theo cặp chỉ làm hai thao tác trên **cùng một cặp người** xếp hàng.
- **`feed_items` có FK tới `posts`.** Mỗi dòng fan-out trả thêm một lần kiểm FK. Ở số đo mục 6.7 đó là một phần đáng kể của chi phí ghi. Đổi lại, xóa cứng bài (yêu cầu pháp lý) dọn sạch bản sao nhờ `CASCADE` và index `feed_items_post_idx`.

### 6.5 Tự phá

Chạy sau seed nhỏ của mục 6.6. Cả 15 lệnh đều bị chặn đúng lỗi ghi trong comment (kiểm trên PostgreSQL 18.4).

```sql
\set ON_ERROR_STOP off
\set ON_ERROR_ROLLBACK on

INSERT INTO follows (follower_id, followee_id) VALUES (1, 1);
-- B1 ERROR: new row for relation "follows" violates check constraint "follows_no_self"
INSERT INTO follows (follower_id, followee_id) VALUES (1, 2);
-- B2 ERROR: duplicate key value violates unique constraint "follows_pkey"
INSERT INTO follows (follower_id, followee_id) VALUES (5, 1);
-- B3 ERROR: cannot follow: a block exists between 5 and 1        (alice đã chặn eve)
INSERT INTO reactions (post_id, user_id, kind) VALUES (3, 1, 'like');
-- B4 ERROR: duplicate key value violates unique constraint "reactions_pkey"
INSERT INTO reactions (post_id, user_id, kind) VALUES (1, 2, 'dislike');
-- B5 ERROR: new row for relation "reactions" violates check constraint "reactions_kind_check"

-- B6 trả lời bình luận 6 (thuộc bài 1) từ bài 3
INSERT INTO comments (post_id, parent_id, parent_depth, depth, author_id, body)
VALUES (3, 6, 0, 1, 2, 'lạc bài');
-- ERROR: insert or update on table "comments" violates foreign key constraint "comments_parent_fkey"

-- B7 nói dối độ sâu của cha (bình luận 4 sâu 2, khai là 0)
INSERT INTO comments (post_id, parent_id, parent_depth, depth, author_id, body)
VALUES (3, 4, 0, 1, 2, 'lách độ sâu');
-- ERROR: insert or update on table "comments" violates foreign key constraint "comments_parent_fkey"

-- B8 khai thật thì vượt tầng 3
INSERT INTO comments (post_id, parent_id, parent_depth, depth, author_id, body)
VALUES (3, 4, 2, 3, 2, 'quá sâu');
-- ERROR: new row for relation "comments" violates check constraint "comments_depth_max"

-- B9 để parent_depth NULL cho FK bỏ qua
INSERT INTO comments (post_id, parent_id, parent_depth, depth, author_id, body)
VALUES (3, 6, NULL, 1, 2, 'lách FK bằng NULL');
-- ERROR: new row for relation "comments" violates check constraint "comments_depth_consistent"

UPDATE posts SET like_count = -1 WHERE id = 1;
-- B10 ERROR: new row for relation "posts" violates check constraint "posts_like_count_nonneg"

-- B11 cache đã lệch về 0 (lệnh UPDATE hợp lệ), rồi gỡ một cảm xúc
UPDATE posts SET like_count = 0 WHERE id = 2;
DELETE FROM reactions WHERE post_id = 2 AND user_id = 1;
-- ERROR: new row for relation "posts" violates check constraint "posts_like_count_nonneg"

INSERT INTO blocks (blocker_id, blocked_id) VALUES (2, 2);
-- B12 ERROR: new row for relation "blocks" violates check constraint "blocks_no_self"
INSERT INTO feed_items (user_id, post_created_at, post_id, author_id)
SELECT user_id, post_created_at, post_id, author_id FROM feed_items LIMIT 1;
-- B13 ERROR: duplicate key value violates unique constraint "feed_items_pkey"
INSERT INTO notifications (recipient_id, actor_id, kind) VALUES (2, 1, 'reaction');
-- B14 ERROR: new row for relation "notifications" violates check constraint "notifications_shape"
INSERT INTO hashtags (tag) VALUES ('Coffee');
-- B15 ERROR: new row for relation "hashtags" violates check constraint "hashtags_tag_format"
```

B11 đáng giá nhất: nó cho thấy `CHECK` biến một cache lệch **âm thầm** thành một lỗi **ầm ĩ**. Cái giá là người dùng không gỡ được cảm xúc cho tới khi job đối soát R1 sửa cache. Đó là đánh đổi có chủ đích: lỗi to còn hơn số liệu sai lặng lẽ.

**Hai session thật** (node `pg`, hai `Client`, trên PostgreSQL 18.4):

| Kịch bản | Quan sát |
| --- | --- |
| A mở transaction, thả cảm xúc bài 7; B thả cảm xúc cùng bài | B đứng chờ, `pg_stat_activity`: `Lock / transactionid`. A giữ 500 ms thì B xong sau ~514 ms. **Mọi** cảm xúc vào cùng bài xếp hàng sau nhau |
| Thay `lock_user_pair` bằng hàm rỗng. A chặn (chưa commit); B theo dõi A | B **không chờ**, theo dõi thành công. Sau khi A commit: **1** cặp vừa chặn vừa theo dõi. I8 bị phá |
| Có advisory lock, cùng kịch bản | B chờ `Lock / advisory`; A commit thì B lỗi `cannot follow: a block exists between 4 and 2`. 0 cặp vi phạm |
| Có advisory lock, đảo thứ tự: B theo dõi (chưa commit), A chặn | A chờ `Lock / advisory`; B commit thì trigger của A thấy và xóa theo dõi đó. 0 cặp vi phạm |

Kịch bản thứ tư chạy đúng vì trong `READ COMMITTED`, mỗi câu lệnh của một hàm PL/pgSQL `VOLATILE` lấy snapshot mới: câu `DELETE` chạy **sau** khi chờ khóa xong nên thấy dòng theo dõi vừa commit.

### 6.6 Seed nhỏ và truy vấn

```sql
INSERT INTO users (handle, display_name) VALUES
  ('alice','Alice'), ('bob','Bob'), ('carol','Carol'), ('dave','Dave'), ('eve','Eve'), ('sontung','Sơn Tùng');
UPDATE users SET feed_mode = 'pull' WHERE handle = 'sontung';
INSERT INTO follows (follower_id, followee_id) VALUES
  (1,2),(1,3),(1,6),(1,5),(2,1),(2,3),(3,1),(3,6),(4,6),(5,6),(2,6),(4,3),(5,3);
INSERT INTO posts (author_id, body, created_at) VALUES
  (2, 'Bob: cà phê sáng #coffee',            '2026-10-20 07:00+07'),
  (3, 'Carol: chạy bộ 10km #running',        '2026-10-20 08:00+07'),
  (6, 'Sơn Tùng: MV mới #music',             '2026-10-20 09:00+07'),
  (3, 'Carol: lại cà phê #coffee',           '2026-10-20 10:00+07'),
  (5, 'Eve: spam #coffee',                   '2026-10-20 10:30+07'),
  (2, 'Bob: bài đã xóa',                     '2026-10-20 11:00+07'),
  (6, 'Sơn Tùng: hậu trường #music #coffee', '2026-10-20 12:00+07'),
  (3, 'Carol: tối nay #running #coffee',     '2026-10-20 12:00+07');   -- bài 7 và 8 TRÙNG giờ
UPDATE posts SET deleted_at = '2026-10-20 11:30+07' WHERE id = 6;
INSERT INTO feed_items (user_id, post_created_at, post_id, author_id)   -- fan-out cho tác giả push
SELECT f.follower_id, p.created_at, p.id, p.author_id
FROM posts p JOIN follows f ON f.followee_id = p.author_id
WHERE p.author_id IN (SELECT id FROM users WHERE feed_mode = 'push');
INSERT INTO reactions (post_id, user_id, kind) VALUES
  (3,1,'love'),(3,2,'like'),(3,4,'haha'),(2,1,'like'),(1,1,'like');
INSERT INTO reactions (post_id, user_id, kind) VALUES (3,2,'wow')        -- đổi loại: không thêm dòng
ON CONFLICT (post_id, user_id) DO UPDATE SET kind = EXCLUDED.kind, updated_at = now();
INSERT INTO comments (post_id, parent_id, parent_depth, depth, author_id, body, created_at) VALUES
  (3, NULL, NULL, 0, 1, 'Hay quá',          '2026-10-20 09:05+07'),
  (3, NULL, NULL, 0, 2, 'Bao giờ có tour?', '2026-10-20 09:10+07'),
  (3, 1, 0, 1, 3, '@alice đồng ý',          '2026-10-20 09:20+07'),
  (3, 3, 1, 2, 1, '@carol cảm ơn',          '2026-10-20 09:30+07'),
  (3, 2, 0, 1, 6, 'Tháng sau nhé',          '2026-10-20 09:40+07'),
  (1, NULL, NULL, 0, 3, 'Cà phê ở đâu?',    '2026-10-20 07:30+07');
INSERT INTO hashtags (tag) VALUES ('coffee'),('running'),('music');
INSERT INTO post_hashtags (post_id, hashtag_id) VALUES
  (1,1),(2,2),(3,3),(4,1),(5,1),(7,3),(7,1),(8,2),(8,1);
INSERT INTO blocks (blocker_id, blocked_id) VALUES (1,5);  -- cắt follow 1->5; bài 5 vẫn nằm trong hòm thư alice
INSERT INTO mutes (muter_id, muted_id) VALUES (2,3);
INSERT INTO notifications (recipient_id, actor_id, kind) VALUES (2,1,'follow');
INSERT INTO notifications (recipient_id, actor_id, kind, post_id) VALUES (6,1,'reaction',3);
INSERT INTO notifications (recipient_id, actor_id, kind, post_id, comment_id) VALUES (1,3,'reply',3,3);
```

**Q1 và Q2 — trang chủ hybrid.** Hai nguồn: hòm thư `feed_items` (tác giả push) và kéo trực tiếp bài của celebrity mình theo dõi (tác giả pull). Gộp, lọc, cắt. Trang kế thêm điều kiện cursor vào **cả hai nhánh**:

```sql
\set me 1
\set n 3
\set cur_ts '\'2026-10-20 12:00+07\''
\set cur_id 8
WITH candidates AS (
  (SELECT fi.post_created_at AS created_at, fi.post_id, fi.author_id
     FROM feed_items fi
    WHERE fi.user_id = :me
      AND (fi.post_created_at, fi.post_id) < (:cur_ts::timestamptz, :cur_id)  -- bỏ dòng này ở trang 1
    ORDER BY fi.post_created_at DESC, fi.post_id DESC
    LIMIT :n * 3)                                   -- lấy dư để bù dòng bị lọc phía sau
  UNION ALL
  (SELECT p.created_at, p.id, p.author_id
     FROM follows f
     JOIN users u ON u.id = f.followee_id AND u.feed_mode = 'pull'
     CROSS JOIN LATERAL (
       SELECT created_at, id, author_id FROM posts p
        WHERE p.author_id = f.followee_id AND p.deleted_at IS NULL
          AND (p.created_at, p.id) < (:cur_ts::timestamptz, :cur_id)       -- bỏ dòng này ở trang 1
        ORDER BY created_at DESC, id DESC
        LIMIT :n) p
    WHERE f.follower_id = :me)
)
SELECT c.created_at, c.post_id, p.author_id, p.body
  FROM candidates c
  JOIN posts p ON p.id = c.post_id AND p.deleted_at IS NULL
 WHERE NOT EXISTS (SELECT 1 FROM blocks b
                    WHERE (b.blocker_id = :me AND b.blocked_id = c.author_id)
                       OR (b.blocker_id = c.author_id AND b.blocked_id = :me))
   AND NOT EXISTS (SELECT 1 FROM mutes m WHERE m.muter_id = :me AND m.muted_id = c.author_id)
 ORDER BY c.created_at DESC, c.post_id DESC
 LIMIT :n;
```

Kết quả cho alice, `n = 3`: trang 1 (bỏ hai dòng cursor) là bài **8, 7, 4**; trang 2 với cursor là bài cuối trang 1, `(10:00, 4)`, là **3, 2, 1**. Bài 6 (đã xóa) và bài 5 của eve không bao giờ hiện, dù bài 5 vẫn còn trong `feed_items` của alice từ trước khi chặn: truy vấn đọc là lớp bảo vệ cuối của I9.

Để thấy vì sao cursor cần `post_id`: chạy trang 1 với `n = 1` (ra bài 8), rồi trang 2 với cursor `(12:00, 8)` như khối trên: ra **7, 4, 3**. Bài 7 cùng giờ với bài 8 vẫn được lấy nhờ `post_id` phá hòa. Nếu cursor chỉ là `created_at < '12:00'`, bài 7 biến mất vĩnh viễn.

**Q3 — trang cá nhân**, dùng `posts_author_created_idx`:

```sql
\set author 3
SELECT p.id, p.created_at, p.body, p.like_count, p.comment_count
  FROM posts p
 WHERE p.author_id = :author AND p.deleted_at IS NULL
   AND NOT EXISTS (SELECT 1 FROM blocks b
                    WHERE (b.blocker_id = :me AND b.blocked_id = :author)
                       OR (b.blocker_id = :author AND b.blocked_id = :me))
 ORDER BY p.created_at DESC, p.id DESC
 LIMIT 20;
```

**Q4 — cảm xúc của tôi cho cả một trang feed**, một câu, không N+1. PK `(post_id, user_id)` của `reactions` phục vụ đúng phép join này:

```sql
SELECT p.id, p.body, p.like_count, p.comment_count, r.kind AS my_reaction
  FROM posts p
  LEFT JOIN reactions r ON r.post_id = p.id AND r.user_id = :me
 WHERE p.id = ANY (ARRAY[1, 3, 4]) AND p.deleted_at IS NULL
 ORDER BY p.id;
-- 1 | like_count 1 | like · 3 | 3 | love · 4 | 0 | NULL
```

**Q5 — cây bình luận.** Đường đi là mảng id; id tăng theo thứ tự ghi nên sắp theo mảng là "cha trước, anh em theo thời gian":

```sql
WITH RECURSIVE tree AS (
  SELECT c.id, c.parent_id, c.depth, c.body, c.deleted_at, ARRAY[c.id] AS path
    FROM comments c
   WHERE c.post_id = 3 AND c.parent_id IS NULL
  UNION ALL
  SELECT c.id, c.parent_id, c.depth, c.body, c.deleted_at, t.path || c.id
    FROM comments c
    JOIN tree t ON c.post_id = 3 AND c.parent_id = t.id
)
SELECT repeat('    ', depth) ||
       CASE WHEN deleted_at IS NULL THEN body ELSE '[đã xóa]' END AS thread
  FROM tree
 ORDER BY path;
-- Hay quá / ····@alice đồng ý / ········@carol cảm ơn / Bao giờ có tour? / ····Tháng sau nhé
```

**Q6 — "người bạn biết cũng theo dõi X"**: một phép join đi PK theo chiều xuôi rồi tra PK lần nữa:

```sql
\set x 6
SELECT u.id, u.handle
  FROM follows mine
  JOIN follows theirs ON theirs.follower_id = mine.followee_id AND theirs.followee_id = :x
  JOIN users u ON u.id = mine.followee_id
 WHERE mine.follower_id = :me
 ORDER BY u.followers_count DESC, u.id
 LIMIT 3;
-- carol, bob
```

**Q7 — hashtag thịnh hành**, xếp theo số **tác giả** khác nhau, không theo số bài, để một tài khoản spam 100 bài không đẩy được tag lên top:

```sql
WITH anchor AS (SELECT max(created_at) AS t FROM posts WHERE deleted_at IS NULL)
SELECT h.tag, count(DISTINCT p.author_id) AS authors, count(*) AS posts
  FROM anchor a
  JOIN posts p ON p.created_at > a.t - interval '24 hours' AND p.created_at <= a.t
  JOIN post_hashtags ph ON ph.post_id = p.id
  JOIN hashtags h ON h.id = ph.hashtag_id
 WHERE p.deleted_at IS NULL
 GROUP BY h.tag
 ORDER BY authors DESC, posts DESC, h.tag
 LIMIT 10;
-- coffee 4 tác giả / 5 bài · music 1 / 2 · running 1 / 2
```

**Q8 — thông báo**, dùng partial index cho số chưa đọc:

```sql
SELECT count(*) AS unread FROM notifications WHERE recipient_id = :me AND read_at IS NULL;
SELECT n.kind, a.handle AS actor, n.post_id, n.created_at
  FROM notifications n JOIN users a ON a.id = n.actor_id
 WHERE n.recipient_id = :me
 ORDER BY n.created_at DESC, n.id DESC
 LIMIT 20;
```

**R1 — đối soát counter** (job đêm). Sau B11, nó tìm ra đúng bài 2: cache 0, thật 1.

```sql
SELECT p.id, p.like_count AS cached, count(r.*) AS actual
  FROM posts p LEFT JOIN reactions r ON r.post_id = p.id
 GROUP BY p.id
HAVING p.like_count <> count(r.*);
```

### 6.7 Số đo quyết định feed

**Seed lớn** (`07-seed-big.sql`, chạy khoảng 3–4 phút). Nạp lô thì tắt trigger rồi tính counter một lần ở cuối:

```sql
SELECT setseed(0.42);
ALTER TABLE follows DISABLE TRIGGER USER;
ALTER TABLE posts   DISABLE TRIGGER USER;
INSERT INTO users (handle, display_name)
SELECT 'user_' || g, 'User ' || g FROM generate_series(1, 50000) g;
INSERT INTO follows (follower_id, followee_id)              -- 10 celebrity, ~40% user theo dõi
SELECT u.id, c.id FROM generate_series(1, 10) c(id) JOIN users u ON u.id > 10 AND random() < 0.4;
INSERT INTO follows (follower_id, followee_id)              -- user 11..20 theo dõi ~5.000 tài khoản
SELECT h.id, 21 + floor(random() * 49980)::bigint
FROM generate_series(11, 20) h(id), generate_series(1, 5000)
ON CONFLICT DO NOTHING;
INSERT INTO follows (follower_id, followee_id)              -- phần còn lại: lệch cả hai phía
SELECT follower_id, followee_id FROM (
  SELECT u.id AS follower_id, 21 + floor(49980 * power(random(), 1.6))::bigint AS followee_id
  FROM users u
  CROSS JOIN LATERAL generate_series(1, floor(8 * exp(random() * 3.5))::int + u.id * 0) s
  WHERE u.id > 20) x
WHERE follower_id <> followee_id
ON CONFLICT DO NOTHING;
INSERT INTO posts (author_id, body, created_at)
SELECT 1 + floor(50000 * power(random(), 1.3))::bigint, 'post ' || g,
       '2026-10-20'::timestamptz - random() * interval '30 days'
FROM generate_series(1, 500000) g;
ALTER TABLE follows ENABLE TRIGGER USER;
ALTER TABLE posts   ENABLE TRIGGER USER;
UPDATE users u SET
  followers_count = (SELECT count(*) FROM follows f WHERE f.followee_id = u.id),
  following_count = (SELECT count(*) FROM follows f WHERE f.follower_id = u.id);
UPDATE users SET feed_mode = 'pull' WHERE followers_count > 10000;
INSERT INTO feed_items (user_id, post_created_at, post_id, author_id)  -- hòm thư 7 ngày
SELECT f.follower_id, p.created_at, p.id, p.author_id
FROM posts p
JOIN users a ON a.id = p.author_id AND a.feed_mode = 'push'
JOIN follows f ON f.followee_id = p.author_id
WHERE p.created_at > '2026-10-13';
VACUUM ANALYZE;
```

`+ u.id * 0` không phải lỗi gõ: nó buộc `generate_series` phụ thuộc hàng bên trái, nên `random()` được tính lại cho **mỗi** user thay vì một lần cho cả câu.

Kết quả: 3,89 triệu cạnh theo dõi. 10 celebrity có 19.780–20.042 follower; tài khoản push lớn nhất có 3.816. Trung vị follower 61, phân vị 99 là 260. Trung vị số người đang theo dõi 49. `feed_items` 7 ngày: **10,2 triệu dòng, 1,2 GB** (heap + 2 index), trong khi `posts` 30 ngày chỉ **91 MB**. Bản sao lớn gấp hơn 13 lần bản gốc.

**Đọc.** Ba người đọc, ba truy vấn, 20 bài, cache ấm, năm lần mỗi ô. PostgreSQL 18.4, laptop 16 nhân, `shared_buffers = 256MB`:

| Người đọc | Pull ngây thơ (`author_id IN (…)`) | Pull `LATERAL` từng người | Hybrid (Q1) |
| --- | --- | --- | --- |
| user 11716, theo dõi **8** tài khoản ít đăng | 160–175 ms · 238.408 buffers | 0,17–0,45 ms · 115 | 0,16–0,35 ms · 98 |
| user 54, theo dõi **50** | 33–41 ms · 39.825 | 1,06–1,10 ms · 995 | 0,50–0,52 ms · 457 |
| user 11, theo dõi **4.747** | 3,5–4,7 ms · 945 | 73–78 ms · 61.886 | 0,42–0,43 ms · 426 |

Đọc bảng theo cột, không theo hàng:

- **Pull ngây thơ** được planner chạy bằng cách đi ngược `posts_created_idx` từ bài mới nhất và hỏi từng bài "tác giả có trong danh sách không". Người theo dõi 10% toàn mạng gặp 20 bài khớp rất sớm: nhanh. Người theo dõi 8 tài khoản ít đăng phải đi gần hết 500.000 bài: chậm nhất. **Người dùng ít hoạt động nhất bị phạt nặng nhất.**
- **Pull `LATERAL`** ngược lại: mỗi người được theo dõi tốn một lần dò index. 8 lần thì rẻ, 4.747 lần thì 62 nghìn buffer.
- **Hybrid** gần như phẳng: dưới 0,6 ms cho cả ba, vì phần lớn công việc đã làm lúc ghi.

Không có plan pull nào thắng ở mọi hàng. Đó là lý do chính để trả tiền cho fan-out on write.

Một bài học phụ: lần đo đầu, hybrid cho user 11 mất **4,5 ms và 1.561 buffers**. Plan có `Seq Scan on users` để tìm 10 tài khoản pull. Thêm `users_pull_idx` (partial index chỉ 10 dòng) đưa nó về 0,42 ms. Index đó chỉ có trong DDL vì đã đo.

**Ghi.** Một bài mới, fan-out vào hòm thư của mọi follower bằng một câu `WITH np AS (INSERT INTO posts … RETURNING …) INSERT INTO feed_items SELECT …`, đo trong transaction rồi `ROLLBACK`, sáu lần:

| Tác giả | Dòng chèn vào `feed_items` | Thời gian |
| --- | --- | --- |
| Trung vị (61 follower) | 61 | 3–8 ms |
| Tài khoản push lớn nhất | 3.816 | 50–65 ms |
| Celebrity | 20.012 | 243–253 ms |

Khoảng **12 µs mỗi dòng**, gồm heap, hai index, hai lần kiểm FK. Ngoại suy cho ca sĩ 5 triệu follower trong bản mô tả: khoảng **60 giây và ~600 MB** cho **một** bài. Mười ca sĩ đăng cùng tối là mười phút ghi liên tục chỉ để sao chép. Đó là lý do celebrity đi đường pull.

### 6.8 ADR

**ADR-1: Trang chủ hybrid, ngưỡng 10.000 follower có trễ**

**Tôi chọn:** fan-out on write vào `feed_items` cho tác giả có ≤ 10.000 follower; celebrity (`feed_mode = 'pull'`) được kéo lúc đọc. Job đổi cờ lên pull khi vượt 10.000, về push khi dưới 8.000.
**Vì:** bảng số đo mục 6.7. Mỗi chiến lược pull có một kiểu người đọc làm nó chậm hơn hybrid 70–700 lần; hybrid phẳng dưới 0,6 ms. Chi phí ghi tăng tuyến tính ~12 µs/dòng nên giới hạn được bằng ngưỡng follower.
**Tôi chấp nhận đánh đổi:** `feed_items` lớn gấp 13 lần `posts`; bỏ theo dõi, chặn, xóa bài đều phải xử lý thêm ở bản sao hoặc lọc lúc đọc. Khoảng trễ 2.000 follower để một tài khoản ở sát ngưỡng không đổi mode qua lại mỗi ngày.
**Tôi sẽ đổi ý nếu:** một người dùng điển hình theo dõi > 50 tài khoản pull (nhánh pull tốn ~0,07 ms mỗi celebrity, 50 cái là ~3,5 ms, chạm mức pull ngây thơ); hoặc fan-out của tác giả push lớn nhất > 1 giây (~80.000 follower), khi đó hạ ngưỡng.

**ADR-2: Counter đồng bộ bằng trigger, có `CHECK` và đối soát**

**Tôi chọn:** `like_count`, `comment_count`, `followers_count`, `following_count` cập nhật bằng trigger trong cùng transaction; `CHECK >= 0`; R1 chạy đêm.
**Vì:** đơn giản, đọc rẻ (Q4 không cần `count(*)`), sai lệch chỉ xảy ra khi ai đó sửa tay, và R1 bắt được.
**Tôi chấp nhận đánh đổi:** mọi cảm xúc vào cùng một bài xếp hàng trên **một hàng** `posts` (đã thấy `Lock / transactionid` ở mục 6.5). Bài celebrity nhận vài chục nghìn cảm xúc trong 5 phút là ~100/giây vào một hàng.
**Tôi sẽ đổi ý nếu:** một bài nhận > 200 cảm xúc/giây kéo dài hơn 1 phút, hoặc p99 thời gian thả cảm xúc > 50 ms. Khi đó chuyển sang **counter phân mảnh** (N hàng `post_like_shards(post_id, shard, n)`, mỗi lần ghi chọn ngẫu nhiên một shard, đọc thì `sum`) hoặc **gộp theo lô**: chỉ chèn `reactions`, một job mỗi vài giây cộng dồn vào `like_count`. Cả hai biến I7 từ C thành D có trễ.

**ADR-3: Cây bình luận bằng danh sách kề + `depth` + FK tổng hợp**

**Tôi chọn:** `parent_id` + `parent_depth` + `depth`, FK `(post_id, parent_id, parent_depth) → (post_id, id, depth)`, đọc bằng CTE đệ quy.
**Vì:** cây sâu tối đa 3 tầng, không bao giờ chuyển nhánh, đọc theo cả bài chứ không theo nhánh con. Danh sách kề cho phép FK tổng hợp chặn I4 và I5 ở mức B. Materialized path (`ltree`) cũng chặn được độ sâu bằng `CHECK (nlevel(path) <= 3)`, nhưng không có FK nào kiểm "tiền tố của path là một bình luận có thật cùng bài".
**Tôi chấp nhận đánh đổi:** cột `parent_depth` chỉ tồn tại để phục vụ ràng buộc; CTE đệ quy chạy một vòng mỗi tầng.
**Tôi sẽ đổi ý nếu:** PO bỏ giới hạn độ sâu và có > 1.000 bình luận/bài với nhu cầu tải từng nhánh con ("xem thêm 40 trả lời"). Khi đó thêm cột path được trigger điền, dùng cho đọc, giữ FK cho ghi.

**ADR-4: Xóa mềm bài, dọn `feed_items` lười, partition theo thời gian khi cần**

**Tôi chọn:** xóa bài = `deleted_at`; Q1–Q3 lọc `deleted_at IS NULL` (bài biến mất ngay). `feed_items` của bài đã xóa được job dọn mỗi giờ. `feed_items` chỉ giữ 7 ngày; PK đã chứa `post_created_at` để chuyển sang `PARTITION BY RANGE (post_created_at)` theo tuần, xóa tuần cũ bằng `DROP` partition thay vì `DELETE` 10 triệu dòng. `posts` giữ PK `(id)`: id identity tăng theo thời gian nên partition theo range id cũng được mà các FK trỏ vào `posts(id)` không đổi.
**Vì:** xóa đồng bộ một bài đã fan-out tới 3.816 hòm thư là 3.816 dòng chết trong transaction của người dùng; lọc lúc đọc cho cùng kết quả hiển thị, gần như miễn phí vì Q1 vốn đã join `posts`.
**Tôi chấp nhận đánh đổi:** `feed_items` chứa dòng "ma" tới một giờ, nên Q1 phải lấy dư (`LIMIT n * 3`).
**Tôi sẽ đổi ý nếu:** `feed_items` vượt ~100 triệu dòng hoặc job xóa dữ liệu cũ chạy > 10 phút (lúc đó partition ngay); hoặc tỷ lệ dòng ma trong một trang > 1/3, khi đó trang chủ bắt đầu thiếu bài và phải dọn đồng bộ.

### Lời giải này sai khi nào

- **Trang chủ có thể ngắn hơn 20 bài.** Nhánh push lấy `n * 3` dòng rồi mới lọc chặn, ẩn, xóa. Một người ẩn 80% số người mình theo dõi sẽ thấy trang thiếu bài. Bản đúng hơn là vòng lặp ở app: thiếu thì xin thêm với cursor mới.
- **Đổi `feed_mode` không tự di chuyển dữ liệu.** Tài khoản vừa lên pull vẫn còn bài cũ trong hòm thư follower (vô hại, nhưng trùng nếu nhánh pull cũng trả bài đó; PK không cứu được vì hai nhánh khác nguồn). Tài khoản vừa về push thì bài cũ không có trong hòm thư. Job đổi cờ phải backfill hoặc dọn.
- **Chặn chỉ được lọc ở trang chủ và trang cá nhân.** Bình luận, cảm xúc, thông báo từ người đã chặn vẫn hiện. Mỗi truy vấn đọc mới phải nhớ thêm `NOT EXISTS`. Ở quy mô lớn, đây là chỗ hay rò nhất, và là ứng viên cho Row-Level Security.
- **Đo trên laptop, cache ấm, 50.000 user.** Hòm thư 1,2 GB vừa RAM; ở 2 triệu user nó sẽ là hàng chục GB và nhiều trang đọc từ đĩa. Số buffer vẫn so sánh được, số mili giây thì không.
- **Một cụm Postgres duy nhất.** Feed thật ở quy mô 5 triệu follower thường đặt hòm thư ở kho khác (Redis, Cassandra). Thiết kế này đúng tới khi một máy ghi không kịp fan-out.

</details>

---

## 7. Mở rộng

Mỗi biến thể dưới đây buộc bạn sửa mô hình, không chỉ thêm cột. Làm một cái, viết ADR mới.

1. **Trang chủ có xếp hạng.** PO muốn bài nhiều tương tác lên trước, không theo thời gian nữa. Cursor `(created_at, id)` hết dùng được, và điểm số thay đổi trong lúc người dùng đang cuộn. *Gợi ý:* điểm phải **đứng yên** trong suốt một phiên cuộn. Lưu điểm ở đâu, chụp lúc nào?
2. **Tài khoản riêng tư.** Theo dõi tài khoản riêng tư cần được duyệt; chưa duyệt thì không thấy bài. Đồ thị có trạng thái, và trigger chặn cũng phải hiểu trạng thái đó. *Gợi ý:* yêu cầu đang chờ và quan hệ đã duyệt có cùng vòng đời không? Nếu không, có nên cùng bảng?
3. **"Bạn thân".** Mỗi bài chọn được người xem: công khai, người theo dõi, hoặc một danh sách bạn thân. *Gợi ý:* fan-out on write giờ phải biết danh sách người nhận **lúc đăng**. Nhánh pull của celebrity thì sao?

---

### Tiêu chí tự đánh giá

- [ ] Tôi giải thích được vì sao pull ngây thơ lại **nhanh** cho người theo dõi 4.747 tài khoản và **chậm** cho người theo dõi 8, bằng plan.
- [ ] Tôi chỉ ra được chiến lược feed của mình tệ nhất với kiểu người dùng nào, và có số đo cho kiểu đó.
- [ ] Tôi biết vì sao FK một cột `parent_id` không chặn được bình luận "lạc bài", và vì sao `MATCH SIMPLE` cần thêm một `CHECK`.
- [ ] Tôi phân biệt được counter là cache hay nguồn sự thật, và có query tìm ra lúc nó lệch.
- [ ] Tôi mô tả được hàng nóng khi một bài celebrity nhận 100 cảm xúc mỗi giây, và hai cách thoát.
- [ ] Tôi biết trong thiết kế của mình, chặn được bảo vệ ở đâu lúc ghi, ở đâu lúc đọc, và đã thấy cuộc đua bằng hai session.
- [ ] Tôi giải thích được vì sao cursor phải có `id` phá hòa, bằng ví dụ hai bài cùng giờ.
- [ ] Tôi biết bảng nào lớn nhất sau một năm và khóa chính của nó đã sẵn sàng cho partition hay chưa.

---

**Quay lại:** [Capstone hub](./README.md) · đây là capstone cuối. Đạt ≥ 14/20 ở ít nhất một bài thì sang L2.

**Tiếp theo:** [L2 · MVCC](../../3-engine-internals/01-mvcc.md). Bạn vừa thấy hai transaction xếp hàng trên một hàng `posts`. MVCC giải thích vì sao người đọc trang chủ không bao giờ phải xếp hàng cùng họ.

# Capstone 1 — Đặt phòng khách sạn

> **Thời lượng ước tính:** 2–3 buổi (6–10 giờ). Buổi đầu chỉ hỏi và viết bất biến, chưa viết SQL.
>
> **Điều kiện tiên quyết:** [Khóa và ràng buộc](../04-constraints-and-keys.md) (đặc biệt mục `EXCLUDE`) · [Kiểu dữ liệu](../03-data-types.md) (tiền và `timestamptz`) · [Workshop thiết kế schema](../05-schema-design-workshop.md) (mô hình tồn kho) · đã đọc [quy trình 10 bước và rubric](./README.md#3-quy-trình-10-bước--mang-theo-vào-mọi-bài).
>
> **Bất biến linh hồn:** hai lượt ở của **cùng một phòng** không bao giờ được **chồng thời gian**, và số phòng đã bán của một loại phòng trong một đêm không bao giờ vượt số phòng có thật.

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

> Chào team,
>
> Chuỗi Sông Hàn có 38 khách sạn, tổng khoảng 6.000 phòng: phần lớn ở Đà Nẵng, Hội An, Phú Quốc, và **một khách sạn mới ở Tokyo** mở cửa quý sau. Hiện mỗi khách sạn dùng một phần mềm riêng, tối nào lễ tân cũng xuất Excel gửi về văn phòng. Ta cần một hệ thống đặt phòng chung.
>
> Khách vào web chọn khách sạn, chọn ngày đến, ngày đi, chọn **loại phòng** (Standard, Deluxe hướng biển, Suite…) và **gói giá** (gói linh hoạt hủy miễn phí trước 48 giờ, hoặc gói không hoàn tiền rẻ hơn khoảng 15%). Khi khách bấm "Đặt", giữ phòng cho khách **15 phút** để thanh toán. Quá 15 phút không trả tiền thì nhả cho người khác.
>
> Giá thay đổi theo mùa: cuối tuần đắt hơn, Tết đắt gấp đôi, mùa mưa giảm giá. Bộ phận revenue đổi giá **hằng ngày**, nhưng khách đã đặt thì giữ giá lúc đặt.
>
> Khách nhận phòng từ 14 giờ, trả phòng trước 12 giờ. Lễ tân **xếp phòng cụ thể** khi khách đến quầy. Một số khách VIP thì muốn đặt đúng phòng 1201 vì view đẹp, lễ tân xếp tay trước cho họ.
>
> **Tuyệt đối không được để hai khách cùng vào một phòng.** Năm ngoái ở Hội An xảy ra hai lần, một lần lên báo.
>
> Mùa cao điểm khoảng 2.500 booking mỗi ngày toàn chuỗi; đêm giao thừa trang tìm phòng nhận khoảng 200 lượt tìm mỗi giây. Ngoài web, booking còn đổ về từ các kênh OTA qua channel manager, và lễ tân cũng tạo booking cho khách vãng lai.
>
> Màn hình tôi cần: tìm phòng trống kèm tổng giá; công suất phòng theo đêm; lịch sử của một khách; doanh thu theo đêm; và mỗi sáng housekeeping cần biết **hôm nay** phòng nào phải dọn.
>
> Sales nói đối thủ "bán vượt vài phần trăm vì kiểu gì cũng có khách không đến". Ta có nên làm thế không thì tính sau.
>
> Cảm ơn team!

Đọc lại bản mô tả và đếm xem có bao nhiêu chỗ bạn **đang tự hiểu** mà PO chưa nói. "Đặt phòng" là đặt loại phòng hay đặt phòng? "Hôm nay" là hôm nay ở đâu? "Đêm giao thừa" đắt gấp đôi thì booking vắt qua giao thừa tính giá thế nào? Mỗi chỗ như vậy là một câu hỏi phải viết vào `00-questions.md`.

---

## 2. Vì sao bài này khó

Thoạt nhìn đây là bài "thêm `EXCLUDE` là xong". Không phải. Ba chỗ khó thật:

**Câu hỏi 1: khách mua cái gì — một loại phòng hay một phòng?**
Nếu khách mua *phòng 1201*, bất biến "không chồng lịch" nằm trên phòng, và `EXCLUDE` giải quyết gọn. Nhưng PO nói lễ tân xếp phòng **lúc khách đến**. Vậy suốt từ lúc đặt tới lúc nhận phòng, booking **chưa có phòng**, và `EXCLUDE` trên cột phòng không bảo vệ gì cả. Lúc đó cái gì ngăn bạn bán 7 phòng Deluxe khi khách sạn chỉ có 6? Đây là hai bất biến khác nhau, ở hai thời điểm khác nhau, cần hai cơ chế khác nhau.

**Câu hỏi 2: "thời gian" ở đây là gì?**
Khách trả phòng ngày 7, khách khác nhận phòng ngày 7: có chồng không? Theo nghiệp vụ là **không**. Vậy khoảng ở là `[ngày đến, ngày đi)`, mở bên phải. Và "ngày 7" là ngày 7 **ở Tokyo** hay ở Đà Nẵng? Hai nơi lệch nhau 2 giờ; lúc 23 giờ ở Đà Nẵng thì Tokyo đã sang ngày mới. Housekeeping ở Tokyo hỏi "hôm nay dọn phòng nào" mà server trả lời theo giờ Việt Nam là sai.

**Câu hỏi 3: giữ chỗ 15 phút thì "hết hạn" do ai quyết?**
Bạn muốn viết "hai booking không được chồng nhau, **trừ khi** một cái là hold đã hết hạn". Nghe hợp lý, nhưng constraint không được phép phụ thuộc vào `now()`. Một hàng hợp lệ lúc 10:00 không thể tự nhiên thành vi phạm lúc 10:16 mà không ai ghi gì vào bảng.

**Liên hệ với thứ bạn đã biết.** Giữ phòng 15 phút chính là giữ hàng 15 phút lúc checkout ở [Workshop mục 5 — tồn kho chống oversell](../05-schema-design-workshop.md#5-quyết-định-4-tồn-kho--mô-hình-chống-oversell). Khác biệt duy nhất: ở e-commerce, "hàng" là một con số cho mỗi SKU. Ở khách sạn, mỗi **đêm** là một mặt hàng riêng. Phòng Deluxe đêm 5/2 và phòng Deluxe đêm 6/2 không thay thế được cho nhau, giống như hai SKU khác nhau. Một booking 3 đêm là một đơn hàng mua **ba SKU cùng lúc**, và phải mua được cả ba hoặc không mua gì.

Nếu bạn nhận ra điều này, nửa bài đã xong.

---

## 3. Việc của bạn

### Các truy vấn nghiệp vụ bắt buộc

Schema của bạn phải viết được tất cả các truy vấn sau, mỗi truy vấn kèm index phục vụ nó:

| # | Truy vấn | Ghi chú |
| --- | --- | --- |
| Q1 | Với một khách sạn, một gói giá và khoảng `[ngày đến, ngày đi)`: các loại phòng **còn trống mọi đêm**, kèm số phòng còn lại và **tổng giá** | Đêm nào không có giá thì không bán được |
| Q2 | Công suất bán (%) theo từng đêm của một khách sạn trong một khoảng ngày | |
| Q3 | Lịch sử đặt phòng của một khách, mới nhất trước, kèm tổng tiền | |
| Q4 | Doanh thu **đã ghi nhận** theo đêm: chỉ đêm khách thực sự ở | Booking đã hủy không tính |
| Q5 | Phòng cần dọn **hôm nay**, theo ngày địa phương của từng khách sạn | Chạy một lần cho cả chuỗi |
| Q6 | Khách đến hôm nay mà lễ tân chưa xếp phòng | |
| Q7 | Job chạy mỗi phút: nhả các hold đã quá 15 phút | Nhiều worker chạy song song không được nhả trùng |
| Q8 | Truy vấn đối soát: tìm mọi chỗ dữ liệu dẫn xuất lệch với nguồn sự thật | Phải ra 0 dòng |

### Yêu cầu đặc thù của domain

1. Bất biến linh hồn được chặn ở **mức A hoặc B** (bảng mức ở [hub mục 3](./README.md#3-quy-trình-10-bước--mang-theo-vào-mọi-bài)). Code ứng dụng kiểm tra trước rồi mới ghi là **không** đạt.
2. Đổi giá hôm nay không làm đổi tiền của booking đặt hôm qua.
3. Máy trạng thái của booking phải được vẽ ra, và các chuyển trạng thái cấm phải bị chặn bởi database.
4. Phải chứng minh bằng **hai phiên psql thật** rằng hai người đặt cùng lúc không thể cùng thắng.

### Sản phẩm nộp

Đúng bộ 7 file ở [hub mục 4](./README.md#4-bộ-bài-nộp-chuẩn), trong `docs/database/my-capstones/booking/`, chạy trên database `cap_booking`.

---

## 4. Gợi ý theo tầng

Mở từng tầng một. Mở tầng sau chỉ khi đã kẹt ít nhất 30 phút ở tầng trước.

<details>
<summary>Gợi ý 1 — Những câu hỏi đổi cả mô hình</summary>

Ba câu hỏi mà câu trả lời khác đi thì **mô hình** đổi, không chỉ thêm cột:

1. **Booking gắn với loại phòng hay phòng?** Nếu chỉ gắn phòng: một cơ chế. Nếu gắn loại phòng rồi mới xếp phòng: cần bảo vệ **hai** thứ. Đọc kỹ PO: cả hai trường hợp đều có (khách thường và khách VIP).
2. **Một booking có nhiều phòng không?** Đoàn công ty đặt 10 phòng: một booking 10 phòng, hay 10 booking chung một mã đoàn? Câu trả lời quyết định bảng `bookings` có cột phòng hay cần bảng con.
3. **Đơn vị bán là đêm hay khoảng thời gian liên tục?** Khách sạn bán theo đêm. Nếu sau này có phòng nghỉ theo giờ (day-use), đơn vị đổi và mọi thứ đổi theo.

Và vài câu chỉ thêm cột, nhưng bỏ sót là sai: múi giờ của khách sạn; chính sách hủy lấy theo lúc đặt hay lúc hủy; booking vắt qua hai mùa giá tính thế nào.

Bài tập nhỏ: với mỗi câu, viết dòng **"ảnh hưởng"** như mẫu ở hub. Nếu bạn không viết được dòng đó, bạn chưa hiểu vì sao câu hỏi quan trọng.

</details>

<details>
<summary>Gợi ý 2 — Mini-lesson: range type, EXCLUDE có điều kiện, và múi giờ</summary>

Module [Khóa và ràng buộc](../04-constraints-and-keys.md#8-exclude--ràng-buộc-ít-người-biết-mà-rất-mạnh) mới giới thiệu `EXCLUDE` trong một đoạn. Bài này cần hiểu kỹ hơn. Ví dụ dưới dùng **cho thuê xe đạp**, không phải khách sạn, để bạn tự chuyển sang domain của mình.

**Range type** là một kiểu dữ liệu chứa cả một khoảng. `daterange` là khoảng ngày, `tstzrange` là khoảng thời điểm.

```sql
SELECT daterange('2027-02-05', '2027-02-08')            AS mac_dinh,
       daterange('2027-02-05', '2027-02-07', '[]')      AS dong_hai_dau,
       '[2027-02-05,2027-02-05)'::daterange             AS rong;
```

→ **Phải thấy:** `[2027-02-05,2027-02-08)` ở cả hai cột đầu, và `empty` ở cột cuối. · **Ý nghĩa:** `daterange` luôn được **chuẩn hóa** về dạng nửa mở `[a, b)`. Viết `[5, 7]` thì Postgres tự đổi thành `[5, 8)`. Một khoảng `[a, a)` là rỗng, và khoảng rỗng không chồng với bất cứ thứ gì, nên nó sẽ lọt qua `EXCLUDE`. Bạn phải tự chặn nó bằng `CHECK`.

Các toán tử bạn sẽ dùng:

```sql
SELECT '[2027-02-05,2027-02-08)'::daterange && '[2027-02-08,2027-02-10)' AS cham_mep_co_chong,
       '[2027-02-05,2027-02-08)'::daterange && '[2027-02-07,2027-02-10)' AS giao_nhau,
       '[2027-02-05,2027-02-08)'::daterange @> date '2027-02-07'          AS chua_ngay,
       upper('[2027-02-05,2027-02-08)'::daterange) - lower('[2027-02-05,2027-02-08)'::daterange) AS so_dem;
```

→ **Phải thấy:** `f | t | t | 3`. · **Ý nghĩa:** hai khoảng chạm mép **không** chồng nhau. Đây đúng là thứ nghiệp vụ muốn: người trả phòng ngày 8 và người nhận phòng ngày 8 không tranh nhau. `upper - lower` của một `daterange` là **số đêm**.

Muốn trải một khoảng thành từng đêm (để tính giá từng đêm, hoặc cập nhật tồn kho từng đêm):

```sql
SELECT d::date AS dem
FROM generate_series(date '2027-02-05', date '2027-02-08' - 1, interval '1 day') d;
```

→ **Phải thấy:** ba dòng 05, 06, 07. Đêm 08 không có, vì sáng 08 khách đã đi.

**`EXCLUDE` cần `btree_gist`** khi trộn cột thường với range:

```sql
CREATE TABLE bike_rentals_x (bike_id bigint, period tstzrange,
  EXCLUDE USING gist (bike_id WITH =, period WITH &&));
```

→ **Phải thấy:** `ERROR: data type bigint has no default operator class for access method "gist"`. · **Ý nghĩa:** index GiST mặc định không biết so sánh `=` trên `bigint`. Extension `btree_gist` dạy nó điều đó. `CREATE EXTENSION btree_gist;` rồi chạy lại.

**`EXCLUDE ... WHERE`** chỉ áp ràng buộc cho các hàng thỏa điều kiện, giống partial unique index:

```sql
CREATE EXTENSION btree_gist;
CREATE TABLE bike_rentals (
  id      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  bike_id bigint NOT NULL,
  period  tstzrange NOT NULL,
  status  text NOT NULL,
  CONSTRAINT bike_rentals_no_overlap_ex EXCLUDE USING gist
    (bike_id WITH =, period WITH &&) WHERE (status = 'active')
);
INSERT INTO bike_rentals (bike_id, period, status) VALUES
  (7, '[2027-01-01 08:00+07, 2027-01-01 10:00+07)', 'active');
INSERT INTO bike_rentals (bike_id, period, status) VALUES
  (7, '[2027-01-01 09:00+07, 2027-01-01 11:00+07)', 'returned');   -- được: không active
INSERT INTO bike_rentals (bike_id, period, status) VALUES
  (7, '[2027-01-01 09:00+07, 2027-01-01 11:00+07)', 'active');     -- bị chặn
```

→ **Phải thấy:** lệnh cuối báo `conflicting key value violates exclusion constraint "bike_rentals_no_overlap_ex"`, mã lỗi `23P01`.

Giờ thử điều mà ai cũng muốn làm: "hold hết hạn thì không tính nữa".

```sql
CREATE TABLE bike_holds (
  bike_id    bigint NOT NULL,
  period     tstzrange NOT NULL,
  expires_at timestamptz NOT NULL,
  EXCLUDE USING gist (bike_id WITH =, period WITH &&) WHERE (expires_at > now())
);
```

→ **Phải thấy:** `ERROR: functions in index predicate must be marked IMMUTABLE`. · **Ý nghĩa:** `EXCLUDE` được thực thi bằng một index. Index lưu sẵn "hàng nào thuộc về nó" lúc ghi, không tính lại mỗi giây. Một điều kiện có `now()` sẽ đổi kết quả theo thời gian mà không có lệnh ghi nào, nên Postgres cấm. Hệ quả cho thiết kế: **hết hạn phải là một lệnh ghi**. Ai đó (một job) phải đổi trạng thái hold thành `expired`. Cho đến khi job chạy, hold quá hạn vẫn chặn người khác. Bạn phải quyết định chấp nhận độ trễ đó bao lâu.

**Múi giờ: `date` không có múi giờ, nên phải biết nó là ngày của ai.**

```sql
SELECT (timestamptz '2027-01-10 23:30+07' AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AS ngay_o_vn,
       (timestamptz '2027-01-10 23:30+07' AT TIME ZONE 'Asia/Tokyo')::date       AS ngay_o_tokyo;
SELECT (date '2027-01-10' + time '14:00') AT TIME ZONE 'Asia/Tokyo' AS nhan_phong_tokyo_luc;
```

→ **Phải thấy:** `2027-01-10 | 2027-01-11`, rồi `2027-01-10 12:00:00+07` (nếu session của bạn đặt `TimeZone` là giờ Việt Nam). · **Ý nghĩa:** cùng một thời điểm là hai ngày lịch khác nhau. `current_date` dùng múi giờ của **session**, không phải của khách sạn. Chiều ngược lại, "14 giờ ngày 10 ở Tokyo" là 12 giờ giờ Việt Nam.

Một cái bẫy nữa, rất thật:

```sql
SELECT now() AT TIME ZONE 'Asia/Ho_Chi_Minh' AS gio_vn,
       now() AT TIME ZONE 'UTC+7'             AS utc_cong_7_posix;
```

→ **Phải thấy:** hai giờ lệch nhau **14 tiếng**. · **Ý nghĩa:** Postgres hiểu `'UTC+7'` theo quy ước POSIX, nơi dấu bị đảo: nó là **UTC−7**. Ai đó gõ `UTC+7` vào cấu hình khách sạn là mọi "hôm nay" lệch nửa ngày, không có lỗi nào báo. Chỉ nhận tên IANA (`Asia/Ho_Chi_Minh`).

</details>

<details>
<summary>Gợi ý 3 — Hai tầng bảo vệ, gần như lời giải</summary>

**Tầng 1 — tồn kho theo đêm (trước khi có phòng).** Tạo một bảng có một hàng cho mỗi cặp *(loại phòng, đêm)*, với `capacity` và `booked`, và `CHECK (booked <= capacity)`. Đặt booking 3 đêm = tăng `booked` của 3 hàng **trong cùng transaction** với `INSERT` booking. Hủy hoặc hết hạn = giảm lại. So với e-commerce: hàng này chính là `inventories` với `stock_reserved`, chỉ khác khóa chính có thêm `night`.

Ba câu tự trả lời:
- Ai tăng/giảm `booked`: code ứng dụng hay trigger? Có ba đường ghi (web, OTA, lễ tân); đường nào quên thì sao?
- Hai booking chồng đêm cùng tăng các hàng theo thứ tự khác nhau thì chuyện gì xảy ra? (Gợi ý: [deadlock](../../4-transactions/01-transactions-and-concurrency.md#7-deadlock-vì-sao-xảy-ra-làm-sao-tránh).)
- Đêm chưa có hàng trong bảng (chưa mở bán) thì `UPDATE` sửa 0 hàng và **không lỗi**. Làm sao phát hiện?

**Tầng 2 — không chồng lịch trên phòng (khi đã có phòng).** Cột phòng trên booking được phép `NULL` cho tới khi xếp. `EXCLUDE (room_id WITH =, stay WITH &&) WHERE (status IN (...))`. Câu hỏi: những trạng thái nào thật sự "chiếm phòng"? `NULL` có làm `EXCLUDE` báo trùng không?

**Giá.** Bảng giá có hiệu lực theo khoảng ngày, và hai mức giá của cùng gói + loại phòng không được chồng khoảng: đó lại là một `EXCLUDE`. Booking thì **chụp giá từng đêm** vào một bảng con lúc đặt, đừng chỉ lưu tổng.

**Máy trạng thái.** Liệt kê các cặp (từ → đến) hợp lệ vào một bảng nhỏ. Một trigger `BEFORE UPDATE` từ chối cặp không có trong bảng.

</details>

---

## 5. Tiêu chí riêng của domain

Điều kiện cần. Thiếu một cái là bài không đạt, dù tổng điểm rubric cao.

1. **Không chồng lịch trên phòng được chặn bởi `EXCLUDE`** (hoặc cơ chế mức A/B tương đương), và bạn có bản ghi hai phiên psql cho thấy phiên thứ hai nhận `23P01`.
2. **Không bán vượt theo loại phòng** được chặn bởi constraint, kể cả khi hai phiên cùng giữ phòng cuối cùng.
3. **Khoảng ở là nửa mở** và bài có ít nhất một test chứng minh "trả phòng ngày X, người khác nhận phòng ngày X" được chấp nhận.
4. **Ngày là ngày địa phương của khách sạn**, múi giờ lưu trên khách sạn, và Q5 không dùng `current_date`.
5. **Giá đã đặt không đổi** khi bảng giá đổi: có snapshot, và `04-break.sql` có lệnh chứng minh.

---

## 6. Lời giải tham khảo

<details>
<summary>Mở sau khi đã tự chấm xong</summary>

### a. Câu hỏi cho PO và giả định

| # | Câu hỏi | Ảnh hưởng nếu câu trả lời khác |
| --- | --- | --- |
| 1 | Khách đặt loại phòng hay phòng cụ thể? | Chỉ phòng cụ thể → bỏ hẳn bảng tồn kho theo đêm, `EXCLUDE` là đủ. Cả hai → cần hai tầng bảo vệ |
| 2 | Một booking nhiều phòng? | Có → tách `bookings` (đơn) và `booking_rooms` (dòng), `EXCLUDE` và tồn kho chuyển xuống bảng dòng |
| 3 | Có bán vượt (overbooking) có chủ đích không? | Có → `capacity` khác số phòng vật lý; `EXCLUDE` trên phòng vẫn giữ nguyên |
| 4 | Chính sách hủy áp theo lúc đặt hay lúc hủy? | Lúc đặt → snapshot hạn hủy miễn phí vào booking |
| 5 | Khách trả phòng sớm có nhả các đêm còn lại để bán không? | Có → cần trạng thái/đổi `stay` sau check-in, trigger tồn kho phức tạp hơn |
| 6 | Lễ tân có đổi phòng giữa chừng (phòng hỏng điều hòa)? | Có → một booking nhiều phòng theo thời gian → bảng `room_assignments` riêng |

**Giả định tôi tự đặt:**
- G1: một booking = một phòng; đoàn = nhiều booking (ngoài phạm vi).
- G2: không overbooking; `capacity` = số phòng vật lý của loại.
- G3: không đổi phòng giữa chừng, không trả phòng sớm có hoàn đêm.
- G4: một đơn vị tiền (VND, `numeric(14,0)`); Tokyo cũng niêm yết VND cho bài này.
- G5: hold giữ cả tồn kho lẫn (nếu có) phòng; job nhả hold chạy mỗi phút, chấp nhận trễ ≤ 1 phút.

### b. Bất biến và ai bảo vệ

| # | Bất biến | Mức | Ai chặn |
| --- | --- | --- | --- |
| I1 | Hai booking đang hoạt động của cùng phòng không có `stay` giao nhau | **A** | `bookings_room_no_overlap_ex` |
| I2 | Mỗi (loại phòng, đêm): số đã bán ≤ số phòng | **B** | `room_type_nights` + `CHECK (booked <= capacity)` |
| I3 | `booked` khớp số booking thật | **C** + D | trigger `bookings_inventory`; Q8 đối soát |
| I4 | `stay` có hai đầu, không rỗng, ≤ 30 đêm | **A** | `bookings_stay_bounded_ck`, `bookings_stay_max_ck` |
| I5 | Hai mức giá cùng gói + loại phòng không chồng ngày | **A** | `rates_no_overlap_ex` |
| I6 | Loại phòng, phòng, gói giá của booking thuộc **cùng khách sạn** | **A** | FK tổng hợp `(hotel_id, …)` |
| I7 | Chỉ các chuyển trạng thái hợp lệ | **C** | `booking_status_transitions` + trigger |
| I8 | Đã nhận phòng thì phải có phòng; `pending` thì phải có hạn hold | **A** | `bookings_in_house_has_room_ck`, `bookings_pending_has_hold_ck` |
| I9 | Hold quá hạn được nhả trong ≤ 1 phút | **D** | job Q7; cảnh báo nếu còn `pending` quá hạn > 5 phút |
| I10 | Đêm giá nằm trong `stay` của booking | **A** | FK `(booking_id, stay)` + `CHECK (stay @> night)` |
| I11 | Booking có **đủ** số đêm giá | **D** | không constraint nào đếm được hàng ở bảng khác; Q8b đối soát |
| I12 | Múi giờ khách sạn là tên IANA hợp lệ | **A** | `hotels_time_zone_valid_ck` |

I11 ở mức D vì `CHECK` chỉ thấy một hàng; muốn đẩy lên C cần constraint trigger `DEFERRABLE` đếm lúc commit. Chưa đáng với bài này.

### c. ERD

```mermaid
erDiagram
    hotels ||--o{ room_types : "có"
    hotels ||--o{ rate_plans : "có"
    room_types ||--o{ rooms : "gồm"
    room_types ||--o{ room_type_nights : "tồn kho theo đêm"
    rate_plans ||--o{ rates : "giá theo khoảng ngày"
    room_types ||--o{ rates : ""
    guests ||--o{ bookings : "đặt"
    room_types ||--o{ bookings : "loại đã bán"
    rate_plans ||--o{ bookings : ""
    rooms |o--o{ bookings : "xếp lúc nhận phòng"
    bookings ||--|{ booking_nights : "giá từng đêm"

    hotels {
        bigint id PK
        text time_zone "IANA"
        time checkin_time
    }
    room_type_nights {
        bigint room_type_id PK
        date night PK
        int capacity
        int booked "CHECK booked <= capacity"
    }
    bookings {
        bigint id PK
        bigint room_type_id FK
        bigint room_id FK "NULL tới khi xếp"
        daterange stay "[check_in, check_out)"
        text status
        timestamptz hold_expires_at
        timestamptz cancel_free_until "snapshot"
    }
    booking_nights {
        bigint booking_id PK
        date night PK
        numeric price "snapshot"
    }
    rates {
        bigint rate_plan_id FK
        bigint room_type_id FK
        daterange valid_nights "EXCLUDE &&"
        numeric price_per_night
    }
```

Máy trạng thái:

```
pending ──► confirmed ──► checked_in ──► checked_out
   │            │
   │            ├──► cancelled
   │            └──► no_show
   ├──► cancelled
   └──► expired          (mọi mũi tên khác đều cấm; 4 trạng thái cuối không đi đâu nữa)
```

### d. DDL

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TABLE hotels (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code          text NOT NULL,
  name          text NOT NULL,
  time_zone     text NOT NULL,
  checkin_time  time NOT NULL DEFAULT '14:00',
  checkout_time time NOT NULL DEFAULT '12:00',
  CONSTRAINT hotels_code_uk UNIQUE (code),
  -- Chỉ nhận tên IANA (chặn 'UTC+7' kiểu POSIX, mà Postgres hiểu là UTC−7);
  -- tên không tồn tại thì AT TIME ZONE ném lỗi ngay lúc INSERT
  CONSTRAINT hotels_time_zone_valid_ck
    CHECK (time_zone ~ '^(Africa|America|Asia|Atlantic|Australia|Europe|Indian|Pacific)/[A-Za-z_/-]+$'
           AND ('2000-01-01 00:00+00'::timestamptz AT TIME ZONE time_zone) IS NOT NULL)
);
COMMENT ON COLUMN hotels.time_zone IS
  'Mọi cột date của booking là ngày LỊCH ĐỊA PHƯƠNG của khách sạn này.';

CREATE TABLE room_types (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  hotel_id      bigint NOT NULL REFERENCES hotels(id) ON DELETE RESTRICT,
  code          text NOT NULL,
  name          text NOT NULL,
  max_occupancy smallint NOT NULL,
  CONSTRAINT room_types_hotel_code_uk UNIQUE (hotel_id, code),
  CONSTRAINT room_types_hotel_id_uk   UNIQUE (hotel_id, id),   -- đích cho FK tổng hợp
  CONSTRAINT room_types_max_occupancy_ck CHECK (max_occupancy BETWEEN 1 AND 20)
);

CREATE TABLE rooms (
  id                  bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  hotel_id            bigint NOT NULL,
  room_type_id        bigint NOT NULL,
  number              text NOT NULL,
  housekeeping_status text NOT NULL DEFAULT 'clean',
  CONSTRAINT rooms_room_type_fk FOREIGN KEY (hotel_id, room_type_id)
    REFERENCES room_types (hotel_id, id) ON DELETE RESTRICT,
  CONSTRAINT rooms_hotel_number_uk UNIQUE (hotel_id, number),
  CONSTRAINT rooms_hotel_id_uk     UNIQUE (hotel_id, id),
  CONSTRAINT rooms_housekeeping_ck
    CHECK (housekeeping_status IN ('clean','dirty','inspected','out_of_order'))
);
CREATE INDEX rooms_room_type_idx ON rooms (hotel_id, room_type_id);

CREATE TABLE guests (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  full_name  text NOT NULL,
  email      text NOT NULL,
  phone      text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX guests_email_uk ON guests (lower(email));

CREATE TABLE rate_plans (
  id                bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  hotel_id          bigint NOT NULL REFERENCES hotels(id) ON DELETE RESTRICT,
  code              text NOT NULL,
  name              text NOT NULL,
  free_cancel_hours integer,          -- NULL = không hoàn tiền
  CONSTRAINT rate_plans_hotel_code_uk UNIQUE (hotel_id, code),
  CONSTRAINT rate_plans_hotel_id_uk   UNIQUE (hotel_id, id),
  CONSTRAINT rate_plans_free_cancel_ck CHECK (free_cancel_hours IS NULL OR free_cancel_hours >= 0)
);

CREATE TABLE rates (
  id              bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  hotel_id        bigint NOT NULL,
  rate_plan_id    bigint NOT NULL,
  room_type_id    bigint NOT NULL,
  valid_nights    daterange NOT NULL,
  price_per_night numeric(14,0) NOT NULL,
  CONSTRAINT rates_rate_plan_fk FOREIGN KEY (hotel_id, rate_plan_id)
    REFERENCES rate_plans (hotel_id, id) ON DELETE CASCADE,
  CONSTRAINT rates_room_type_fk FOREIGN KEY (hotel_id, room_type_id)
    REFERENCES room_types (hotel_id, id) ON DELETE CASCADE,
  CONSTRAINT rates_price_ck CHECK (price_per_night > 0),
  CONSTRAINT rates_valid_bounded_ck
    CHECK (NOT isempty(valid_nights) AND NOT lower_inf(valid_nights) AND NOT upper_inf(valid_nights)),
  CONSTRAINT rates_no_overlap_ex EXCLUDE USING gist
    (rate_plan_id WITH =, room_type_id WITH =, valid_nights WITH &&)
);
CREATE INDEX rates_room_type_idx ON rates (hotel_id, room_type_id);
COMMENT ON COLUMN rates.valid_nights IS
  'Các ĐÊM áp giá, nửa mở [from, to). Đêm d = ngủ từ ngày d sang d+1.';

CREATE TABLE room_type_nights (
  room_type_id bigint  NOT NULL REFERENCES room_types(id) ON DELETE CASCADE,
  night        date    NOT NULL,
  capacity     integer NOT NULL,
  booked       integer NOT NULL DEFAULT 0,
  CONSTRAINT room_type_nights_pk PRIMARY KEY (room_type_id, night),
  CONSTRAINT room_type_nights_capacity_ck CHECK (capacity >= 0),
  CONSTRAINT room_type_nights_booked_ck   CHECK (booked >= 0 AND booked <= capacity)
);
COMMENT ON TABLE room_type_nights IS
  'Tồn kho bán được theo đêm. booked = số booking chưa cancelled/expired phủ đêm này. Trigger duy trì, Q8 đối soát.';

CREATE TABLE booking_status_transitions (
  from_status text NOT NULL,
  to_status   text NOT NULL,
  CONSTRAINT booking_status_transitions_pk PRIMARY KEY (from_status, to_status)
);
INSERT INTO booking_status_transitions VALUES
  ('pending','confirmed'), ('pending','expired'), ('pending','cancelled'),
  ('confirmed','checked_in'), ('confirmed','cancelled'), ('confirmed','no_show'),
  ('checked_in','checked_out');

CREATE TABLE bookings (
  id                bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  hotel_id          bigint NOT NULL,
  guest_id          bigint NOT NULL REFERENCES guests(id) ON DELETE RESTRICT,
  room_type_id      bigint NOT NULL,
  rate_plan_id      bigint NOT NULL,
  room_id           bigint,                       -- NULL tới khi lễ tân xếp phòng
  stay              daterange NOT NULL,           -- [check_in, check_out), ngày địa phương
  adults            smallint NOT NULL DEFAULT 1,
  status            text NOT NULL DEFAULT 'pending',
  hold_expires_at   timestamptz,
  cancel_free_until timestamptz,                  -- snapshot chính sách lúc đặt; NULL = không hoàn
  created_at        timestamptz NOT NULL DEFAULT now(),
  status_changed_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT bookings_room_type_fk FOREIGN KEY (hotel_id, room_type_id)
    REFERENCES room_types (hotel_id, id) ON DELETE RESTRICT,
  CONSTRAINT bookings_rate_plan_fk FOREIGN KEY (hotel_id, rate_plan_id)
    REFERENCES rate_plans (hotel_id, id) ON DELETE RESTRICT,
  CONSTRAINT bookings_room_fk FOREIGN KEY (hotel_id, room_id)
    REFERENCES rooms (hotel_id, id) ON DELETE RESTRICT,
  CONSTRAINT bookings_id_stay_uk UNIQUE (id, stay),   -- đích cho FK của booking_nights
  CONSTRAINT bookings_stay_bounded_ck
    CHECK (NOT isempty(stay) AND NOT lower_inf(stay) AND NOT upper_inf(stay)),
  CONSTRAINT bookings_stay_max_ck CHECK (upper(stay) - lower(stay) <= 30),
  CONSTRAINT bookings_adults_ck CHECK (adults BETWEEN 1 AND 20),
  CONSTRAINT bookings_status_ck CHECK (status IN
    ('pending','confirmed','checked_in','checked_out','cancelled','expired','no_show')),
  CONSTRAINT bookings_pending_has_hold_ck
    CHECK ((status = 'pending') = (hold_expires_at IS NOT NULL) OR status IN ('cancelled','expired')),
  CONSTRAINT bookings_in_house_has_room_ck
    CHECK (status NOT IN ('checked_in','checked_out') OR room_id IS NOT NULL),
  -- BẤT BIẾN LINH HỒN. room_id NULL thì "=" không bao giờ đúng, nên booking chưa xếp phòng không va nhau
  CONSTRAINT bookings_room_no_overlap_ex EXCLUDE USING gist
    (room_id WITH =, stay WITH &&)
    WHERE (status IN ('pending','confirmed','checked_in'))
);
CREATE INDEX bookings_guest_idx       ON bookings (guest_id, created_at DESC);
CREATE INDEX bookings_room_type_idx   ON bookings (hotel_id, room_type_id);
CREATE INDEX bookings_rate_plan_idx   ON bookings (hotel_id, rate_plan_id);
CREATE INDEX bookings_room_idx        ON bookings (hotel_id, room_id) WHERE room_id IS NOT NULL;
CREATE INDEX bookings_hold_expiry_idx ON bookings (hold_expires_at) WHERE status = 'pending';
CREATE INDEX bookings_arrival_idx     ON bookings (hotel_id, lower(stay));
CREATE INDEX bookings_departure_idx   ON bookings (hotel_id, upper(stay));
COMMENT ON COLUMN bookings.cancel_free_until IS
  'Snapshot: tính lúc đặt từ free_cancel_hours + giờ nhận phòng địa phương. Đổi chính sách sau không ảnh hưởng.';

-- FK mang theo stay để CHECK được "đêm nằm trong lượt ở" mà không cần trigger
CREATE TABLE booking_nights (
  booking_id bigint NOT NULL,
  stay       daterange NOT NULL,
  night      date NOT NULL,
  price      numeric(14,0) NOT NULL,
  CONSTRAINT booking_nights_pk PRIMARY KEY (booking_id, night),
  CONSTRAINT booking_nights_booking_fk FOREIGN KEY (booking_id, stay)
    REFERENCES bookings (id, stay) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT booking_nights_in_stay_ck CHECK (stay @> night),
  CONSTRAINT booking_nights_price_ck CHECK (price >= 0)
);
CREATE INDEX booking_nights_night_idx ON booking_nights (night);

-- Mức C: máy trạng thái
CREATE FUNCTION bookings_check_transition() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status THEN
    IF NOT EXISTS (SELECT 1 FROM booking_status_transitions
                   WHERE from_status = OLD.status AND to_status = NEW.status) THEN
      RAISE EXCEPTION 'chuyển trạng thái cấm: % -> %', OLD.status, NEW.status
        USING ERRCODE = 'check_violation';
    END IF;
    NEW.status_changed_at := now();
  END IF;
  IF NEW.stay IS DISTINCT FROM OLD.stay AND OLD.status <> 'pending' THEN
    RAISE EXCEPTION 'chỉ đổi ngày khi booking còn pending (hãy hủy và đặt lại)'
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER bookings_transition_tg
  BEFORE UPDATE OF status, stay ON bookings
  FOR EACH ROW EXECUTE FUNCTION bookings_check_transition();

-- Mức C: giữ room_type_nights.booked khớp với bookings, cho MỌI đường ghi
CREATE FUNCTION bookings_inventory() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  holds_old boolean := TG_OP = 'UPDATE' AND OLD.status NOT IN ('cancelled','expired');
  holds_new boolean := NEW.status NOT IN ('cancelled','expired');
  n_nights  integer;
  n_rows    integer;
BEGIN
  IF holds_old AND (NOT holds_new OR OLD.stay <> NEW.stay OR OLD.room_type_id <> NEW.room_type_id) THEN
    UPDATE room_type_nights SET booked = booked - 1
     WHERE room_type_id = OLD.room_type_id AND OLD.stay @> night;
  END IF;
  IF holds_new AND (NOT holds_old OR OLD.stay <> NEW.stay OR OLD.room_type_id <> NEW.room_type_id) THEN
    n_nights := upper(NEW.stay) - lower(NEW.stay);
    -- khóa theo thứ tự đêm tăng dần → hai booking chồng đêm không deadlock
    PERFORM 1 FROM room_type_nights
     WHERE room_type_id = NEW.room_type_id AND NEW.stay @> night
     ORDER BY night FOR UPDATE;
    UPDATE room_type_nights SET booked = booked + 1
     WHERE room_type_id = NEW.room_type_id AND NEW.stay @> night;
    GET DIAGNOSTICS n_rows = ROW_COUNT;
    IF n_rows <> n_nights THEN   -- đêm chưa mở bán: UPDATE sửa thiếu hàng mà không lỗi
      RAISE EXCEPTION 'loại phòng % chưa mở bán đủ % đêm trong %', NEW.room_type_id, n_nights, NEW.stay
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;
  RETURN NULL;
END $$;

CREATE TRIGGER bookings_inventory_tg
  AFTER INSERT OR UPDATE OF status, stay, room_type_id ON bookings
  FOR EACH ROW EXECUTE FUNCTION bookings_inventory();
```

### e. Dữ liệu mẫu và tự phá

Seed nhỏ (happy path). Chú ý khối "thủ tục đặt phòng": đó là việc ứng dụng làm trong **một transaction**, gồm booking và giá từng đêm lấy từ `rates`.

```sql
INSERT INTO hotels (code, name, time_zone) VALUES
  ('DAD', 'Sông Hàn Đà Nẵng', 'Asia/Ho_Chi_Minh'), ('TYO', 'Sông Hàn Tokyo', 'Asia/Tokyo');
INSERT INTO room_types (hotel_id, code, name, max_occupancy) VALUES
  (1, 'STD', 'Standard', 2), (1, 'DLX', 'Deluxe hướng biển', 3), (2, 'STD', 'Standard', 2);
INSERT INTO rooms (hotel_id, room_type_id, number) VALUES
  (1, 1, '101'), (1, 1, '102'), (1, 1, '103'), (1, 2, '201'), (1, 2, '202'), (2, 3, '301'), (2, 3, '302');
INSERT INTO guests (full_name, email) VALUES
  ('Nguyễn An', 'an@example.com'), ('Trần Bình', 'binh@example.com'),
  ('Lê Chi', 'chi@example.com'), ('Sato Ken', 'ken@example.jp');
INSERT INTO rate_plans (hotel_id, code, name, free_cancel_hours) VALUES
  (1, 'FLEX', 'Linh hoạt', 48), (1, 'NRF', 'Không hoàn tiền', NULL), (2, 'FLEX', 'Flexible', 24);
-- Tết 05/02 → 10/02/2027 giá gấp đôi
INSERT INTO rates (hotel_id, rate_plan_id, room_type_id, valid_nights, price_per_night) VALUES
  (1, 1, 1, '[2026-01-01,2027-02-05)', 1200000), (1, 1, 1, '[2027-02-05,2027-02-10)', 2400000),
  (1, 1, 1, '[2027-02-10,2028-01-01)', 1200000),
  (1, 1, 2, '[2026-01-01,2027-02-05)', 2000000), (1, 1, 2, '[2027-02-05,2027-02-10)', 4000000),
  (1, 1, 2, '[2027-02-10,2028-01-01)', 2000000),
  (1, 2, 1, '[2026-01-01,2028-01-01)', 1000000), (2, 3, 3, '[2026-01-01,2028-01-01)', 15000);
-- Mở bán 10/2026 → 03/2027; capacity = số phòng vật lý
INSERT INTO room_type_nights (room_type_id, night, capacity)
SELECT rt.id, d::date, (SELECT count(*) FROM rooms r WHERE r.room_type_id = rt.id)
FROM room_types rt
CROSS JOIN generate_series(date '2026-10-01', date '2027-03-31', interval '1 day') d;

-- Thủ tục đặt phòng: booking pending + snapshot hạn hủy + giá từng đêm, một câu lệnh
CREATE TEMP TABLE req (guest_id bigint, hotel_id bigint, room_type_id bigint, rate_plan_id bigint, stay daterange);
INSERT INTO req VALUES
  (1, 1, 1, 1, '[2027-02-04,2027-02-07)'),   -- 1: vắt qua Tết
  (2, 1, 1, 2, '[2027-02-05,2027-02-06)'),   -- 2
  (3, 1, 2, 1, '[2027-02-05,2027-02-08)'),   -- 3
  (1, 1, 1, 1, '[2026-12-01,2026-12-03)'),   -- 4: sẽ hủy
  (4, 2, 3, 3, '[2027-01-10,2027-01-12)'),   -- 5: Tokyo
  (4, 1, 2, 1, '[2027-02-06,2027-02-08)');   -- 6: khách bỏ thanh toán
WITH b AS (
  INSERT INTO bookings (hotel_id, guest_id, room_type_id, rate_plan_id, stay, hold_expires_at, cancel_free_until)
  SELECT q.hotel_id, q.guest_id, q.room_type_id, q.rate_plan_id, q.stay, now() + interval '15 minutes',
         ((lower(q.stay) + h.checkin_time) AT TIME ZONE h.time_zone) - make_interval(hours => rp.free_cancel_hours)
  FROM req q JOIN hotels h ON h.id = q.hotel_id JOIN rate_plans rp ON rp.id = q.rate_plan_id
  RETURNING id, stay, room_type_id, rate_plan_id
)
INSERT INTO booking_nights (booking_id, stay, night, price)
SELECT b.id, b.stay, n::date, r.price_per_night
FROM b
CROSS JOIN generate_series(lower(b.stay), upper(b.stay) - 1, interval '1 day') n
JOIN rates r ON r.rate_plan_id = b.rate_plan_id AND r.room_type_id = b.room_type_id
            AND r.valid_nights @> n::date;

UPDATE bookings SET status = 'confirmed', hold_expires_at = NULL WHERE id IN (1, 2, 3, 5);
UPDATE bookings SET status = 'cancelled' WHERE id = 4;
UPDATE bookings SET hold_expires_at = now() - interval '5 minutes' WHERE id = 6;  -- giả lập quá hạn
UPDATE bookings SET room_id = 2 WHERE id = 1;            -- VIP: xếp sẵn phòng 102

-- Nửa mở: trả phòng 102 ngày 07/02, khách khác nhận 102 ngày 07/02 → ĐƯỢC
INSERT INTO bookings (hotel_id, guest_id, room_type_id, rate_plan_id, room_id, stay, hold_expires_at)
VALUES (1, 3, 1, 1, 2, '[2027-02-07,2027-02-09)', now() + interval '15 minutes');

-- Hai booking quanh "hôm nay" ở Đà Nẵng, cho Q4–Q6
WITH t AS (SELECT (now() AT TIME ZONE time_zone)::date AS today FROM hotels WHERE id = 1),
b AS (
  INSERT INTO bookings (hotel_id, guest_id, room_type_id, rate_plan_id, stay, status, hold_expires_at)
  SELECT 1, g, 1, 1, daterange(t.today + off, t.today + off + 2), 'pending', now() + interval '15 minutes'
  FROM t, (VALUES (2, -2), (3, 0)) v(g, off)
  RETURNING id, stay
)
INSERT INTO booking_nights (booking_id, stay, night, price)
SELECT b.id, b.stay, n::date, 1200000
FROM b CROSS JOIN generate_series(lower(b.stay), upper(b.stay) - 1, interval '1 day') n;
UPDATE bookings SET status = 'confirmed', hold_expires_at = NULL WHERE id IN (8, 9);
UPDATE bookings SET status = 'checked_in', room_id = 1 WHERE id = 8;   -- vào 101 hai hôm trước, hôm nay trả
UPDATE rooms SET housekeeping_status = 'dirty' WHERE number = '202';
```

> Booking 7 (đặt tiếp phòng 102) để `pending` và không có đêm giá: Q8b sẽ bắt nó. Đó là cố ý, để bạn thấy đối soát mức D làm việc.

`04-break.sql`: 23 lệnh, mỗi lệnh phải lỗi. `ON_ERROR_ROLLBACK` cho mỗi lệnh lỗi tự lùi về savepoint riêng, và `ROLLBACK` cuối trả database về như cũ.

```sql
\set ON_ERROR_ROLLBACK on
\set VERBOSITY terse
BEGIN;
-- B1a. Múi giờ không tồn tại → time zone "Asia/Hanoi" not recognized
INSERT INTO hotels (code, name, time_zone) VALUES ('HAN', 'Hà Nội', 'Asia/Hanoi');
-- B1b. 'UTC+7' là POSIX, nghĩa là UTC−7 → hotels_time_zone_valid_ck
INSERT INTO hotels (code, name, time_zone) VALUES ('HAN', 'Hà Nội', 'UTC+7');
-- B2. Phòng khách sạn 2 mang loại phòng khách sạn 1 → rooms_room_type_fk
INSERT INTO rooms (hotel_id, room_type_id, number) VALUES (2, 1, '999');
-- B3. Trùng số phòng → rooms_hotel_number_uk
INSERT INTO rooms (hotel_id, room_type_id, number) VALUES (1, 1, '101');
-- B4. Hai mức giá chồng ngày → rates_no_overlap_ex (23P01)
INSERT INTO rates (hotel_id, rate_plan_id, room_type_id, valid_nights, price_per_night)
VALUES (1, 1, 1, '[2026-12-24,2026-12-26)', 1800000);
-- B5. Giá hiệu lực "mãi mãi" → rates_valid_bounded_ck
INSERT INTO rates (hotel_id, rate_plan_id, room_type_id, valid_nights, price_per_night)
VALUES (1, 2, 2, '[2027-01-01,)', 1500000);
-- B6. Ngày đi trước ngày đến → range lower bound must be less than or equal to range upper bound
INSERT INTO bookings (hotel_id, guest_id, room_type_id, rate_plan_id, stay, hold_expires_at)
VALUES (1, 1, 1, 1, daterange('2027-03-05', '2027-03-03'), now() + interval '15 minutes');
-- B7. Lượt ở 0 đêm → bookings_stay_bounded_ck
INSERT INTO bookings (hotel_id, guest_id, room_type_id, rate_plan_id, stay, hold_expires_at)
VALUES (1, 1, 1, 1, '[2027-03-05,2027-03-05)', now() + interval '15 minutes');
-- B8. Pending không có hạn hold → bookings_pending_has_hold_ck
INSERT INTO bookings (hotel_id, guest_id, room_type_id, rate_plan_id, stay)
VALUES (1, 1, 1, 1, '[2027-03-05,2027-03-06)');
-- B9. Bán vượt theo LOẠI: Deluxe đêm 06/02 đã 2/2 (hold quá hạn vẫn chiếm!) → room_type_nights_booked_ck
INSERT INTO bookings (hotel_id, guest_id, room_type_id, rate_plan_id, stay, hold_expires_at)
VALUES (1, 1, 2, 1, '[2027-02-06,2027-02-07)', now() + interval '15 minutes');
-- B10. Đêm chưa mở bán → "loại phòng 1 chưa mở bán đủ 2 đêm"
INSERT INTO bookings (hotel_id, guest_id, room_type_id, rate_plan_id, stay, hold_expires_at)
VALUES (1, 1, 1, 1, '[2027-05-01,2027-05-03)', now() + interval '15 minutes');
-- B11. Gói giá Tokyo cho booking Đà Nẵng → bookings_rate_plan_fk
INSERT INTO bookings (hotel_id, guest_id, room_type_id, rate_plan_id, stay, hold_expires_at)
VALUES (1, 1, 1, 3, '[2027-03-05,2027-03-06)', now() + interval '15 minutes');
-- B12. LINH HỒN: phòng 102 đã có booking 1 (04→07/02), xếp cho booking 2 (05→06/02)
--      → bookings_room_no_overlap_ex (23P01)
UPDATE bookings SET room_id = 2 WHERE id = 2;
-- B13. Phòng Đà Nẵng cho booking Tokyo → bookings_room_fk
UPDATE bookings SET room_id = 1 WHERE id = 5;
-- B14. Check-in khi chưa có phòng → bookings_in_house_has_room_ck
UPDATE bookings SET status = 'checked_in' WHERE id = 2;
-- B15. Hồi sinh booking đã hủy → chuyển trạng thái cấm: cancelled -> confirmed
UPDATE bookings SET status = 'confirmed', hold_expires_at = NULL WHERE id = 4;
-- B16. Trả phòng khi chưa nhận → chuyển trạng thái cấm: confirmed -> checked_out
UPDATE bookings SET status = 'checked_out', room_id = 3 WHERE id = 2;
-- B17. Đổi ngày booking đã confirmed → chỉ đổi ngày khi booking còn pending
UPDATE bookings SET stay = '[2027-02-05,2027-02-07)' WHERE id = 2;
-- B18. Đêm giá ngoài lượt ở → booking_nights_in_stay_ck
INSERT INTO booking_nights VALUES (2, '[2027-02-05,2027-02-06)', '2027-02-06', 1200000);
-- B19. Khai sai stay để lách B18 → booking_nights_booking_fk
INSERT INTO booking_nights VALUES (2, '[2027-02-05,2027-02-07)', '2027-02-06', 1200000);
-- B20. Sửa tay bộ đếm xuống âm → room_type_nights_booked_ck
UPDATE room_type_nights SET booked = booked - 5 WHERE room_type_id = 1 AND night = '2027-02-05';
-- B21. Email trùng khác hoa thường → guests_email_uk
INSERT INTO guests (full_name, email) VALUES ('An giả', 'AN@example.com');
-- B22. Xóa loại phòng còn phòng → RESTRICT của rooms_room_type_fk
DELETE FROM room_types WHERE id = 1;
ROLLBACK;
```

Tiêu chí riêng số 5 (giá đã đặt không đổi) được chứng minh bằng **thiết kế**, không bằng lỗi: thử `UPDATE rates SET price_per_night = 9999999 WHERE id = 2;` rồi chạy lại Q3. Tổng tiền booking 1 vẫn là 6.000.000, vì nó đọc `booking_nights`, không đọc `rates`.

**Hai phiên thật — bất biến linh hồn.** Mở hai cửa sổ psql vào `cap_booking`:

| Bước | Phiên A | Phiên B |
| --- | --- | --- |
| 1 | `BEGIN;` | `BEGIN;` |
| 2 | `INSERT INTO bookings (hotel_id, guest_id, room_type_id, rate_plan_id, room_id, stay, hold_expires_at) VALUES (1,1,1,1, 3, '[2027-03-10,2027-03-12)', now() + interval '15 minutes');` → `INSERT 0 1` | |
| 3 | | Cùng lệnh, phòng 3, `'[2027-03-11,2027-03-13)'` → **treo** |
| 4 | `COMMIT;` | |
| 5 | | `ERROR: conflicting key value violates exclusion constraint "bookings_room_no_overlap_ex"` (`23P01`) |

Ở bước 3, xem từ phiên thứ ba: `pg_stat_activity` của B có `wait_event_type = Lock`, `wait_event = transactionid`. B không thấy được dòng chưa commit của A, nhưng index của `EXCLUDE` thấy, nên B phải **chờ A quyết định**. A `ROLLBACK` thì B thành công; A `COMMIT` thì B lỗi. Không có khả năng thứ ba, và không cần dòng code ứng dụng nào.

Làm lại với giữ phòng **chưa xếp phòng** (Deluxe đêm cuối cùng còn trống): phiên B treo trên khóa hàng `room_type_nights`, rồi nhận `23514 ... room_type_nights_booked_ck` sau khi A commit. Read Committed đánh giá lại `booked + 1` trên phiên bản hàng mới nhất, rồi `CHECK` chặn. Đây đúng là cơ chế ở [Lost update](../../4-transactions/01-transactions-and-concurrency.md#4-lost-update-bug-làm-bán-quá-tồn-kho), với `CHECK` làm lưới an toàn.

### f. Truy vấn

```sql
-- Q1. Loại phòng còn trống mọi đêm + tổng giá: khách sạn 1, gói FLEX, [04/02, 08/02)
SELECT rt.code, rt.name,
       min(n.capacity - n.booked) AS rooms_left,
       sum(r.price_per_night)     AS total_price
FROM room_types rt
JOIN room_type_nights n ON n.room_type_id = rt.id
                       AND n.night >= date '2027-02-04' AND n.night < date '2027-02-08'
JOIN rates r ON r.room_type_id = rt.id AND r.rate_plan_id = 1 AND r.valid_nights @> n.night
WHERE rt.hotel_id = 1
GROUP BY rt.id, rt.code, rt.name
HAVING count(*) = date '2027-02-08' - date '2027-02-04'   -- đủ mọi đêm có tồn kho VÀ có giá
   AND min(n.capacity - n.booked) >= 1
ORDER BY total_price;

-- Q2. Công suất bán theo đêm
SELECT n.night, sum(n.booked) AS sold, sum(n.capacity) AS capacity,
       round(100.0 * sum(n.booked) / nullif(sum(n.capacity), 0), 1) AS occupancy_pct
FROM room_type_nights n JOIN room_types rt ON rt.id = n.room_type_id
WHERE rt.hotel_id = 1 AND n.night >= date '2027-02-03' AND n.night < date '2027-02-09'
GROUP BY n.night ORDER BY n.night;

-- Q3. Lịch sử của khách 1
SELECT b.id, h.code AS hotel, rt.code AS room_type, b.stay, b.status,
       (SELECT sum(price) FROM booking_nights bn WHERE bn.booking_id = b.id) AS total
FROM bookings b
JOIN hotels h ON h.id = b.hotel_id JOIN room_types rt ON rt.id = b.room_type_id
WHERE b.guest_id = 1
ORDER BY b.created_at DESC;

-- Q4. Doanh thu ghi nhận theo đêm: chỉ đêm đã qua, của khách thực sự ở
SELECT bn.night, sum(bn.price) AS revenue, count(*) AS room_nights
FROM booking_nights bn JOIN bookings b ON b.id = bn.booking_id
WHERE b.hotel_id = 1 AND b.status IN ('checked_in', 'checked_out')
  AND bn.night < (SELECT (now() AT TIME ZONE time_zone)::date FROM hotels WHERE id = 1)
GROUP BY bn.night ORDER BY bn.night;

-- Q5. Phòng cần dọn hôm nay, mỗi khách sạn theo NGÀY ĐỊA PHƯƠNG của nó
SELECT h.code AS hotel, r.number, r.housekeeping_status,
       CASE WHEN b.id IS NOT NULL THEN 'khách trả phòng hôm nay' ELSE 'đang bẩn' END AS reason
FROM hotels h
JOIN rooms r ON r.hotel_id = h.id
LEFT JOIN bookings b ON b.hotel_id = h.id AND b.room_id = r.id
                    AND b.status IN ('checked_in', 'checked_out')
                    AND upper(b.stay) = (now() AT TIME ZONE h.time_zone)::date
WHERE b.id IS NOT NULL OR r.housekeeping_status = 'dirty'
ORDER BY h.code, r.number;

-- Q6. Khách đến hôm nay chưa được xếp phòng
SELECT h.code, b.id, g.full_name, rt.code AS room_type, b.stay
FROM hotels h
JOIN bookings b ON b.hotel_id = h.id AND lower(b.stay) = (now() AT TIME ZONE h.time_zone)::date
JOIN guests g ON g.id = b.guest_id JOIN room_types rt ON rt.id = b.room_type_id
WHERE b.status = 'confirmed' AND b.room_id IS NULL;

-- Q7. Job nhả hold quá hạn. SKIP LOCKED: nhiều worker chạy song song không giẫm nhau
UPDATE bookings SET status = 'expired'
WHERE id IN (SELECT id FROM bookings
             WHERE status = 'pending' AND hold_expires_at < now()
             ORDER BY hold_expires_at LIMIT 500
             FOR UPDATE SKIP LOCKED)
RETURNING id, room_type_id, stay;

-- Q8. Đối soát bộ đếm tồn kho (phải 0 dòng)
SELECT n.room_type_id, n.night, n.booked, coalesce(a.actual, 0) AS actual
FROM room_type_nights n
LEFT JOIN (
  SELECT b.room_type_id, d::date AS night, count(*) AS actual
  FROM bookings b
  CROSS JOIN generate_series(lower(b.stay), upper(b.stay) - 1, interval '1 day') d
  WHERE b.status NOT IN ('cancelled', 'expired')
  GROUP BY 1, 2
) a ON a.room_type_id = n.room_type_id AND a.night = n.night
WHERE n.booked <> coalesce(a.actual, 0);

-- Q8b. Booking thiếu hoặc thừa đêm giá (phải 0 dòng)
SELECT b.id, upper(b.stay) - lower(b.stay) AS nights, count(bn.night) AS priced
FROM bookings b LEFT JOIN booking_nights bn ON bn.booking_id = b.id
GROUP BY b.id
HAVING count(bn.night) <> upper(b.stay) - lower(b.stay);
```

Kết quả trên seed: Q1 **trước** khi chạy Q7 chỉ ra Standard (8.400.000 = 1,2 triệu + 3 × 2,4 triệu), vì hold quá hạn của booking 6 vẫn chiếm Deluxe đêm 06–07/02. Chạy Q7 nhả booking 6, rồi Q1 ra thêm Deluxe 14.000.000. Đó là độ trễ ≤ 1 phút bạn chấp nhận ở G5, nhìn thấy bằng mắt. Q5 ra phòng 101 (khách trả hôm nay) và 202 (đang bẩn). Q8 ra 0 dòng; Q8b ra đúng booking 7.

Index phục vụ từng truy vấn: Q1, Q2 dùng PK `(room_type_id, night)` của `room_type_nights`; Q3 `bookings_guest_idx`; Q4 `booking_nights_night_idx`; Q5 `bookings_departure_idx`; Q6 `bookings_arrival_idx`; Q7 partial index `bookings_hold_expiry_idx`, chỉ chứa vài trăm hàng `pending` dù bảng có hàng triệu.

**Khối lượng sau 3 năm:** `bookings` ≈ 2.500/ngày × 365 × 3 ≈ 2,7 triệu hàng; `booking_nights` ≈ 2,2 đêm/booking ≈ 6 triệu. Cả hai đều nhỏ với Postgres, chưa cần partition. `room_type_nights` chỉ ≈ 38 khách sạn × 8 loại × 545 ngày ≈ 166.000 hàng, nhưng là bảng **nóng nhất**: mọi lượt đặt đều khóa hàng của nó.

### g. ADR

**ADR-1: Bán loại phòng, xếp phòng sau; bảo vệ bằng hai tầng**
**Tôi chọn:** booking giữ `room_type_id` bắt buộc, `room_id` nullable; tồn kho theo đêm chặn bán vượt theo loại, `EXCLUDE` chặn chồng lịch theo phòng.
**Vì:** PO nói rõ lễ tân xếp phòng lúc nhận. Gán phòng ngay lúc đặt làm lịch bị "phân mảnh": còn 2 đêm trống ở hai phòng khác nhau mà không bán được booking 2 đêm.
**Tôi chấp nhận đánh đổi:** hai cơ chế phải khớp nhau; một phòng `out_of_order` không tự giảm `capacity`.
**Tôi sẽ đổi ý nếu:** > 50% booking yêu cầu phòng cụ thể (ví dụ chuỗi villa), khi đó bỏ tầng tồn kho và chỉ dùng `EXCLUDE`.

**ADR-2: Bộ đếm theo (loại phòng, đêm) thay vì đếm động**
**Tôi chọn:** bảng `room_type_nights` với `CHECK (booked <= capacity)`, trigger duy trì.
**Vì:** đếm động (`COUNT` booking chồng ngày) không có constraint nào chặn được; muốn đúng phải khóa cả loại phòng. Q1 chạy 200 lần/giây đọc thẳng bộ đếm thay vì quét booking.
**Tôi chấp nhận đánh đổi:** dữ liệu dẫn xuất có thể lệch (cần Q8); booking dài khóa nhiều hàng; hàng của đêm giao thừa là điểm tranh chấp.
**Tôi sẽ đổi ý nếu:** thời gian chờ khóa p99 trên `room_type_nights` > 200 ms, hoặc > 20 booking/giây cho cùng một (loại phòng, đêm). Khi đó tách hàng thành nhiều "bucket" hoặc đưa giữ chỗ ra hàng đợi.

**ADR-3: Chụp giá từng đêm vào `booking_nights`**
**Tôi chọn:** mỗi đêm một hàng với giá lúc đặt, không lưu tổng.
**Vì:** booking vắt qua mùa giá có giá khác nhau mỗi đêm; doanh thu Q4 cần chia theo đêm; revenue đổi giá hằng ngày.
**Tôi chấp nhận đánh đổi:** gấp ~2,2 lần số hàng; đủ số đêm chỉ đối soát được (mức D).
**Tôi sẽ đổi ý nếu:** lưu trú trung bình > 30 đêm (căn hộ dịch vụ thuê tháng), khi đó giá theo kỳ thay vì theo đêm.

**ADR-4: Trigger cho tồn kho và máy trạng thái, không để ở code**
**Tôi chọn:** mức C, trigger trong database.
**Vì:** có ba đường ghi (web, OTA, lễ tân), có thể do ba team viết. Một đường quên trừ tồn kho là bán vượt.
**Tôi chấp nhận đánh đổi:** logic ẩn khỏi người đọc code ứng dụng; khó test đơn vị; mỗi lần đổi trạng thái tốn thêm vài truy vấn.
**Tôi sẽ đổi ý nếu:** chỉ còn **một** service ghi booking và nó có test tích hợp chạy `04-break.sql`; hoặc trigger chiếm > 30% thời gian của lệnh đặt phòng khi đo.

### h. Lời giải này sai khi nào

- **Đổi phòng giữa chừng.** Một `room_id` cho cả lượt ở; khách chuyển phòng ngày thứ hai thì mô hình không diễn đạt được.
- **Trả phòng sớm.** `checked_out` vẫn giữ `booked` các đêm còn lại; đêm đó không bán lại được. Trigger cấm đổi `stay` sau `pending` chặn luôn cách sửa ngây thơ.
- **Phòng hỏng.** Phòng `out_of_order` không tự giảm `capacity`. Phải có quy trình giảm `capacity` (và `CHECK` sẽ chặn nếu đã bán vượt số còn lại, đó là điều tốt).
- **Hold quá hạn vẫn chặn tới 1 phút**, như Q1 cho thấy. Đêm giao thừa, 1 phút là nhiều.
- **`booked` tính cả `checked_out` và `no_show`.** Đúng cho đêm đã qua, nhưng nếu ai đó muốn "nhả đêm còn lại khi no_show" thì phải sửa trigger.
- **Một đơn vị tiền.** Tokyo thật sẽ niêm yết JPY; cần cột `currency` trên `rates` và `booking_nights`, và báo cáo doanh thu không cộng thẳng được.
- **Phòng theo giờ** (day-use): đơn vị "đêm" sai hoàn toàn, xem Mở rộng.

</details>

---

## 7. Mở rộng

Mỗi biến thể buộc bạn thiết kế lại một phần. Không có lời giải, chỉ một gợi ý.

1. **Đổi phòng giữa chừng.** Khách ở 5 đêm, đêm thứ 3 chuyển phòng vì hỏng điều hòa. Gợi ý: `EXCLUDE` phải chuyển sang một bảng mà mỗi hàng là *một phòng trong một khoảng*, và bạn cần một bất biến mới: các khoảng đó phủ kín `stay` của booking, không hở không chồng.
2. **Bán vượt có chủ đích 5%.** Sales thắng: bán 105 phòng cho 100 phòng thật. Gợi ý: tầng nào nới, tầng nào **tuyệt đối không** được nới? Và ai xử lý khách thứ 101 khi tất cả cùng đến?
3. **Phòng nghỉ theo giờ** ở khách sạn sân bay: 6 giờ, 12 giờ. Gợi ý: `daterange` thành `tstzrange`, và câu hỏi khó là tồn kho "theo đêm" thay bằng gì khi đơn vị bán không còn rời rạc.

### Tiêu chí tự đánh giá

- [ ] Tôi giải thích được vì sao chỉ một `EXCLUDE` trên phòng **không** chống được bán vượt khi xếp phòng muộn.
- [ ] Tôi giải thích được vì sao `EXCLUDE ... WHERE (expires_at > now())` bị Postgres từ chối, và hệ quả của điều đó với hold.
- [ ] Tôi biết `[a, b)` chạm mép không chồng nhau, và khoảng rỗng lọt qua `EXCLUDE`.
- [ ] Tôi chỉ ra được bộ đếm theo đêm là cùng pattern với `stock_reserved` của e-commerce, và nó khác ở đâu.
- [ ] Tôi đã thấy hai phiên psql: phiên sau **chờ** rồi nhận `23P01`, và giải thích được vì sao nó phải chờ.
- [ ] Tôi biết "hôm nay" của một khách sạn được tính thế nào, và vì sao `'UTC+7'` là cái bẫy.
- [ ] Mỗi bất biến của tôi có mức A/B/C/D; cái nào ở mức D có truy vấn đối soát.
- [ ] `04-break.sql` của tôi bị chặn 100%, kể cả lệnh "đổi giá xong booking cũ vẫn giữ tiền".

---

**Tiếp theo:** [Capstone 2 · Ví điện tử — sổ cái kép](./02-ledger.md)

**Quay lại:** [Capstone hub](./README.md)

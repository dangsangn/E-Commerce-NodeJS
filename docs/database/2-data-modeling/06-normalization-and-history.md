# 06 — Chuẩn hóa, anti-pattern và lịch sử: một sự thật, một chỗ, một thời điểm

> **Thứ Hai, 9 giờ sáng.** Kế toán gửi một tin nhắn kèm ảnh chụp màn hình: báo cáo doanh thu tháng có **hai dòng** cho cùng một shop, "Góc Bếp" và "Góc Bếp Xanh". Tuần trước shop đổi tên, một job chỉ cập nhật được nửa số dòng trong bảng export.
>
> **10 giờ.** CSKH chuyển lên một khiếu nại: khách mở lại hóa đơn tháng 6 và thấy tổng tiền **tăng** 30%. Shop vừa tăng giá hôm qua, và trang hóa đơn đang JOIN sang giá **hiện tại** của SKU.
>
> Hai bug, hai hướng ngược nhau. Bug đầu xảy ra vì một sự thật bị **chép ra nhiều chỗ** trong khi nó chỉ nên sống ở một chỗ. Bug thứ hai xảy ra vì một sự thật **không được chép lại** trong khi nó là sự thật của một thời điểm khác. Module này dạy bạn phân biệt hai trường hợp đó, và có công cụ chính xác cho từng cái.

**Sau bài này bạn làm được:**

- Viết ra phụ thuộc hàm của một bảng, tìm khóa ứng viên bằng bao đóng, và gọi đúng tên dạng chuẩn mà bảng đang vi phạm.
- Tách bảng sao cho ghép lại **không mất và không thừa** một dòng nào, và biết lúc nào phép tách làm mất một ràng buộc.
- Nhận ra EAV, FK đa hình và "bảng ôm đồm" trong code review, chỉ ra chúng hỏng thế nào bằng một câu SQL, và đề xuất bản sửa.
- Chọn đúng mô hình thời gian: snapshot, valid time, bitemporal, hay SCD Type 1/2, và tự viết constraint chặn chồng lấn.

**Điều kiện:** [Khóa và ràng buộc](./04-constraints-and-keys.md) · [DB thực hành](../labs/01-setup.md) đã reset · **Thời lượng:** ~1 tuần

---

## Mục lục

0. [Chuẩn bị phòng thí nghiệm](#0-chuẩn-bị-phòng-thí-nghiệm)
1. [Ba con bệnh của một bảng phẳng](#1-ba-con-bệnh-của-một-bảng-phẳng)
2. [Phụ thuộc hàm: “biết A thì biết B”](#2-phụ-thuộc-hàm-biết-a-thì-biết-b)
3. [Bốn bậc thang chuẩn hóa](#3-bốn-bậc-thang-chuẩn-hóa)
4. [Khi nào cố ý phi chuẩn hóa](#4-khi-nào-cố-ý-phi-chuẩn-hóa)
5. [Ba anti-pattern hay gặp khi vội](#5-ba-anti-pattern-hay-gặp-khi-vội)
6. [Mô hình hóa thời gian](#6-mô-hình-hóa-thời-gian)
7. [Bài tập](#bài-tập)
8. [Tự đánh giá](#tự-đánh-giá)

---

## 0. Chuẩn bị phòng thí nghiệm

Mọi bảng của module này nằm trong một schema riêng tên `norm`. Bảng seed của bạn (`shops`, `orders`...) ở schema `public` không bị đụng tới, trừ một thí nghiệm có `ROLLBACK` ở mục 6.1.

```sql
DROP SCHEMA IF EXISTS norm CASCADE;
CREATE SCHEMA norm;
SET search_path = norm, public;
SET timezone = 'Asia/Ho_Chi_Minh';
```

Hai lệnh `SET` chỉ sống trong phiên `psql` hiện tại. Mở cửa sổ mới thì chạy lại hai dòng đó. Muốn làm lại cả module thì chạy lại cả khối: **dựng lại rẻ**, nên đừng ngại phá.

Mỗi mục tạo bảng riêng của nó, nên bạn có thể nhảy thẳng tới mục 5 hay mục 6. Bên trong một mục thì chạy các khối theo thứ tự.

---

## 1. Ba con bệnh của một bảng phẳng

Hãy hình dung một **cuốn sổ chép tay**. Mỗi lần có đơn mới, nhân viên chép lại tên shop và thành phố của shop vào dòng đó. Chép 1.500 lần cho 1.500 đơn. Ngày shop đổi tên, ai đó phải lật lại 1.500 trang và sửa đủ 1.500 chỗ. Chỉ cần sót một trang là cuốn sổ bắt đầu **tự mâu thuẫn với chính nó**.

Đó là toàn bộ động lực của chuẩn hóa. Database không thông minh hơn cuốn sổ: nếu bạn lưu một sự thật ở N chỗ, bạn có N cơ hội để nó lệch.

Đây là bảng phẳng gom một dòng cho mỗi SKU trong một đơn. Một đơn thuộc đúng một shop.

```sql
CREATE TABLE flat_checkout (
  order_id   int,
  sku_id     int,
  shop_id    int,
  shop_name  text,
  shop_city  text,
  quantity   int,
  unit_price int,
  PRIMARY KEY (order_id, sku_id)
);
INSERT INTO flat_checkout VALUES
  (10, 7, 1, 'Góc Bếp', 'Hà Nội',  2, 150),
  (10, 8, 1, 'Góc Bếp', 'Hà Nội',  1, 120),
  (11, 7, 1, 'Góc Bếp', 'Hà Nội',  1, 180),
  (12, 9, 2, 'Nhà Mây', 'Đà Nẵng', 3,  90);
```

Để ý: SKU 7 giá 150 ở đơn 10 và 180 ở đơn 11. Cả hai đều **đúng**. Giá trên dòng đơn là giá đã thỏa thuận lúc mua, không phải giá niêm yết. Ghi nhớ chi tiết này, mục 6 sẽ quay lại.

**⏸️ THỰC HÀNH 1.1** — gây ra **update anomaly**. Job đổi tên chỉ chạy cho đơn 10:

```sql
UPDATE flat_checkout SET shop_name = 'Góc Bếp Xanh' WHERE order_id = 10;

SELECT shop_name, sum(quantity * unit_price) AS doanh_thu
FROM flat_checkout GROUP BY shop_name ORDER BY shop_name;
```

→ **Phải thấy:** `UPDATE 2`, rồi ba dòng: `Góc Bếp | 180`, `Góc Bếp Xanh | 420`, `Nhà Mây | 270`. · **Ý nghĩa:** đây chính là ảnh chụp kế toán gửi. Một shop bị chẻ làm hai trong báo cáo, và không constraint nào kêu một tiếng, vì với database thì đây chỉ là hai chuỗi khác nhau.

**⏸️ THỰC HÀNH 1.2** — hai con bệnh còn lại. **Đoán trước:** xóa đơn duy nhất của Nhà Mây thì còn biết Nhà Mây ở thành phố nào không? Và thêm một shop mới chưa có đơn được không?

```sql
DELETE FROM flat_checkout WHERE order_id = 12;
SELECT count(*) AS dong_cua_nha_may FROM flat_checkout WHERE shop_id = 2;

INSERT INTO flat_checkout (shop_id, shop_name, shop_city) VALUES (3, 'Tiệm Gốm', 'Huế');
```

→ **Phải thấy:** `0`, rồi lỗi `null value in column "order_id" of relation "flat_checkout" violates not-null constraint`. · **Ý nghĩa:** **delete anomaly**: xóa đơn cuối cùng thì cả shop "bốc hơi" khỏi hệ thống. **Insert anomaly**: không ghi được một shop nếu nó chưa bán được gì, vì khóa của bảng là `(order_id, sku_id)` mà shop mới chưa có cả hai.

| Con bệnh | Triệu chứng | Gốc rễ |
| --- | --- | --- |
| Update anomaly | Sửa thiếu chỗ → dữ liệu tự mâu thuẫn | Một sự thật lưu ở nhiều dòng |
| Delete anomaly | Xóa sự thật A làm mất luôn sự thật B | Hai sự thật khác nhau dính vào cùng một dòng |
| Insert anomaly | Không ghi được B nếu chưa có A | Như trên |

> **Câu chốt:** ba con bệnh này có chung một nguyên nhân: **một dòng đang kể nhiều hơn một câu chuyện**. Dòng của `flat_checkout` vừa kể "đơn 10 có 2 cái SKU 7" vừa kể "shop 1 tên là Góc Bếp". Chuẩn hóa là nghệ thuật tách để mỗi bảng kể đúng một loại chuyện.

---

## 2. Phụ thuộc hàm: “biết A thì biết B”

Muốn tách cho đúng, bạn cần một ngôn ngữ chính xác hơn "cảm thấy nên tách". Ngôn ngữ đó là **phụ thuộc hàm** (functional dependency, FD).

`A → B` đọc là "A xác định B": trong **mọi trạng thái hợp lệ** của dữ liệu, hai dòng có cùng `A` thì bắt buộc cùng `B`. Giống như tra số CCCD: biết số CCCD thì biết đúng một họ tên. Ngược lại thì không: biết họ tên "Nguyễn Văn An" chưa chắc ra một số CCCD.

Với `flat_checkout`, nghiệp vụ cho ta ba câu:

| Phụ thuộc hàm | Lời nghiệp vụ |
| --- | --- |
| `order_id → shop_id` | Một đơn thuộc đúng một shop |
| `shop_id → shop_name, shop_city` | Một shop có một tên và một thành phố (tại một thời điểm) |
| `order_id, sku_id → quantity, unit_price` | Mỗi SKU xuất hiện tối đa một lần trong đơn, với số lượng và giá chốt của nó |

Một FD **tầm thường** là FD mà vế phải nằm sẵn trong vế trái, ví dụ `order_id, sku_id → sku_id`. Nó luôn đúng và không nói gì. Các dạng chuẩn chỉ quan tâm FD không tầm thường.

### Ba từ cần phân biệt: siêu khóa, khóa ứng viên, thuộc tính khóa

- **Siêu khóa** (superkey): tập cột xác định được **mọi** cột của bảng. `(order_id, sku_id, shop_name)` là siêu khóa, chỉ là thừa một cột.
- **Khóa ứng viên** (candidate key): siêu khóa **tối thiểu**, bỏ bất kỳ cột nào là hết xác định. Một bảng có thể có nhiều khóa ứng viên. Bạn chọn một cái làm `PRIMARY KEY`, những cái còn lại nên là `UNIQUE`.
- **Thuộc tính khóa** (prime attribute): cột nằm trong **ít nhất một** khóa ứng viên. Từ này quan trọng ở 3NF.

### Bao đóng: cách tìm khóa mà không cần đoán

**Bao đóng** của một tập cột `X`, viết `X⁺`, là mọi cột bạn suy ra được từ `X` bằng cách dùng FD liên tục. Thuật toán vừa với giấy nháp: bắt đầu từ `X`, gặp FD nào có vế trái nằm gọn trong tập hiện tại thì thêm vế phải vào, lặp tới khi không thêm được gì.

```text
{order_id}⁺         = {order_id} → thêm shop_id → thêm shop_name, shop_city
                    = {order_id, shop_id, shop_name, shop_city}          ← chưa đủ 7 cột
{order_id, sku_id}⁺ = {order_id, sku_id, shop_id, shop_name, shop_city,
                       quantity, unit_price}                             ← đủ 7 cột: siêu khóa
```

Bỏ `sku_id` thì không đủ, bỏ `order_id` cũng không đủ, nên `(order_id, sku_id)` là khóa ứng viên.

> **Mẹo tìm khóa nhanh:** cột nào **không bao giờ xuất hiện ở vế phải** của FD nào thì **bắt buộc** có mặt trong mọi khóa, vì không cột nào khác suy ra được nó. Ở đây `order_id` và `sku_id` không nằm bên phải ai cả, và hai cột đó đã đủ làm khóa. Vậy bảng có **đúng một** khóa ứng viên.

### Dữ liệu chỉ bác bỏ được FD, không chứng minh được FD

FD là phát biểu về **nghiệp vụ**, về mọi trạng thái hợp lệ trong tương lai. Dữ liệu hôm nay chỉ là một trạng thái. Nó có thể chỉ ra một FD **sai** (tìm được hai dòng cùng A khác B), nhưng không bao giờ chứng minh được một FD **đúng**.

Câu kiểm FD trên dữ liệu có khuôn cố định, chép lại mà dùng:

```text
SELECT <A>, count(DISTINCT <B>) FROM <bảng> GROUP BY <A> HAVING count(DISTINCT <B>) > 1;
-- 0 dòng: dữ liệu KHÔNG phản bác A → B (chưa phải bằng chứng)
-- ≥1 dòng: A → B chắc chắn SAI trên dữ liệu này
```

(Khối trên là khuôn có chỗ trống `<A>`, `<B>`, không chạy nguyên trạng.)

**⏸️ THỰC HÀNH 2.1** — soi `flat_checkout` sau hai thí nghiệm ở mục 1:

```sql
SELECT shop_id, count(DISTINCT shop_name) AS so_ten
FROM flat_checkout GROUP BY shop_id HAVING count(DISTINCT shop_name) > 1;

SELECT order_id FROM flat_checkout
GROUP BY order_id HAVING count(DISTINCT shop_id) > 1;
```

→ **Phải thấy:** câu đầu ra `1 | 2`, câu sau ra `0 rows`. · **Ý nghĩa:** nghiệp vụ nói `shop_id → shop_name`, dữ liệu nói "shop 1 có hai tên". Khi nghiệp vụ và dữ liệu cãi nhau, **dữ liệu sai**, và bảng này không có cách nào tự ngăn chuyện đó.

**⏸️ THỰC HÀNH 2.2** — bây giờ soi dữ liệu seed. **Đoán trước:** trên bảng `reviews`, `product_id → rating` có bị phản bác không? Còn `orders`, có shop nào mà mọi đơn cùng một trạng thái không?

```sql
SELECT product_id FROM public.reviews
GROUP BY product_id HAVING count(DISTINCT rating) > 1;

SELECT count(*) AS shop_vi_pham FROM (
  SELECT shop_id FROM public.orders
  GROUP BY shop_id HAVING count(DISTINCT status) > 1
) t;
```

→ **Phải thấy:** câu đầu `0 rows`, câu sau `192`. · **Ý nghĩa:** trên seed, mọi review của cùng một sản phẩm có **cùng rating** (đây là quirk của dữ liệu sinh bằng công thức, xem [Đặc điểm dữ liệu cần biết](../labs/README.md#đặc-điểm-dữ-liệu-cần-biết)). Nếu bạn "chuẩn hóa theo dữ liệu", bạn sẽ chuyển `rating` sang bảng `products`, tức là tuyên bố mọi người mua cùng một món phải chấm cùng một số sao. Vô lý. Còn `shop_id → status` bị 192 shop phản bác ngay. 8 shop còn lại có 100% đơn bị hủy, nhưng không ai muốn biến điều đó thành luật.

> **Câu chốt:** **hỏi nghiệp vụ trước, nhìn dữ liệu sau.** Dữ liệu là bị cáo, không phải thẩm phán.

---

## 3. Bốn bậc thang chuẩn hóa

Có một câu thần chú kinh điển giúp bạn nhớ 1NF đến 3NF trong một hơi: mỗi cột không phải khóa phải nói về **khóa**, về **cả khóa**, và **không gì ngoài khóa**.

| Dạng | Câu thần chú | Câu hỏi khi review | Vi phạm điển hình ở e-commerce |
| --- | --- | --- | --- |
| **1NF** | "về khóa" | Bảng có khóa không, và mỗi ô có phải **một** giá trị với cách bạn tra cứu nó không? | `tags = 'sale,bếp'` rồi tìm bằng `LIKE` |
| **2NF** | "về **cả** khóa" | Có cột không-khóa nào phụ thuộc vào **một phần** của khóa ứng viên ghép không? | `order_lines(order_id, sku_id, ..., shop_id)` |
| **3NF** | "không gì **ngoài** khóa" | Với mọi FD không tầm thường `X → A`: `X` là siêu khóa, **hoặc** `A` là thuộc tính khóa? | `orders(order_id, shop_id, shop_city)` |
| **BCNF** | "không ngoại lệ" | Với mọi FD không tầm thường `X → A`: `X` là siêu khóa? | Ví dụ phân công CSKH ở mục 3.4 |

Mỗi bậc là bậc trước cộng thêm một điều kiện. BCNF bỏ đi cái "hoặc" của 3NF, và mục 3.4 sẽ cho thấy cái "hoặc" đó tồn tại có lý do.

### 3.1 1NF: một ô, một giá trị (theo cách bạn dùng nó)

"Nguyên tử" không có nghĩa tuyệt đối. Một ngày `2025-07-01` có thể tách thành năm, tháng, ngày, nhưng nếu bạn luôn dùng nó như một ngày thì nó nguyên tử. Câu hỏi thật là: **bạn có phải mổ ô đó ra mỗi lần tra cứu không?**

**⏸️ THỰC HÀNH 3.1** — **Đoán trước:** muốn tìm sản phẩm gắn tag `sale`, đáp án đúng là sản phẩm 1 và 3. Hai câu dưới đây ra gì?

```sql
CREATE TABLE product_tags_csv (product_id int PRIMARY KEY, tags text);
INSERT INTO product_tags_csv VALUES
  (1, 'sale,bếp'),
  (2, 'wholesale,điện tử'),
  (3, 'bếp, sale');

SELECT product_id FROM product_tags_csv WHERE tags LIKE '%sale%';
SELECT product_id FROM product_tags_csv WHERE 'sale' = ANY (string_to_array(tags, ','));
```

→ **Phải thấy:** câu đầu ra `1, 2, 3` (thừa sản phẩm 2 vì "whole**sale**"), câu sau chỉ ra `1` (thiếu sản phẩm 3 vì phần tử là `' sale'` có dấu cách). · **Ý nghĩa:** cả hai cách đều sai, mỗi cách sai một kiểu. Khi một ô chứa danh sách, **mỗi câu truy vấn phải tự viết lại một bộ parser**, và mỗi bộ parser là một cơ hội để sai.

Bản sửa: mỗi tag một dòng, và để database canh định dạng.

```sql
CREATE TABLE product_tags (
  product_id int  NOT NULL,
  tag        text NOT NULL CHECK (tag = btrim(lower(tag))),
  PRIMARY KEY (product_id, tag)
);
INSERT INTO product_tags VALUES
  (1, 'sale'), (1, 'bếp'), (2, 'wholesale'), (2, 'điện tử'), (3, 'bếp'), (3, 'sale');

SELECT product_id FROM product_tags WHERE tag = 'sale' ORDER BY product_id;
INSERT INTO product_tags VALUES (4, ' Sale');
```

→ **Phải thấy:** `1, 3`, rồi lỗi `violates check constraint "product_tags_tag_check"`. · **Ý nghĩa:** so sánh bằng `=` trên một cột chuẩn là thứ không thể sai. Rác bị chặn ở cửa vào, thay vì làm lệch kết quả ở cửa ra.

> **Còn `text[]` và `jsonb` thì sao?** Chúng không tự động vi phạm 1NF. Một mảng `tags text[]` có GIN index và toán tử `@>` là lựa chọn hợp lý khi tag **không cần FK, không cần thuộc tính riêng, và không bị sửa lẻ từng phần tử**. Quy tắc quyết định nằm ở [Kiểu dữ liệu, mục Array](./03-data-types.md#8-array-khi-nào-chấp-nhận-được). Thứ vi phạm 1NF là chuỗi tự chế mà mọi người phải `split` bằng tay.

### 3.2 2NF và 3NF: mỗi cột về đúng chủ của nó

Quay lại `flat_checkout` với khóa `(order_id, sku_id)`:

- `shop_id` phụ thuộc vào `order_id`, **một phần** của khóa ghép → vi phạm **2NF**.
- Kể cả khi đã tách `shop_id` sang bảng đơn, `orders(order_id, shop_id, shop_name, shop_city)` vẫn có `order_id → shop_id → shop_name`. `shop_id` không phải siêu khóa của bảng đơn, `shop_name` không phải thuộc tính khóa → vi phạm **3NF**. Đây là **phụ thuộc bắc cầu**.

Cách sửa luôn là một: **mỗi vế trái của FD "lạc chỗ" thành khóa của một bảng mới**.

**⏸️ THỰC HÀNH 3.2** — tách thành ba bảng, mỗi bảng kể một loại chuyện. Tên bảng ở số ít để không đè lên bảng seed `shops`/`orders` trong `public`.

```sql
CREATE TABLE shop (
  shop_id   int  PRIMARY KEY,
  shop_name text NOT NULL,
  shop_city text NOT NULL
);
CREATE TABLE customer_order (
  order_id int PRIMARY KEY,
  shop_id  int NOT NULL REFERENCES shop
);
CREATE TABLE order_line (
  order_id   int NOT NULL REFERENCES customer_order,
  sku_id     int NOT NULL,
  quantity   int NOT NULL CHECK (quantity > 0),
  unit_price int NOT NULL CHECK (unit_price >= 0),
  PRIMARY KEY (order_id, sku_id)
);
INSERT INTO shop VALUES (1, 'Góc Bếp', 'Hà Nội'), (2, 'Nhà Mây', 'Đà Nẵng'), (3, 'Tiệm Gốm', 'Huế');
INSERT INTO customer_order VALUES (10, 1), (11, 1), (12, 2);
INSERT INTO order_line VALUES (10, 7, 2, 150), (10, 8, 1, 120), (11, 7, 1, 180), (12, 9, 3, 90);

UPDATE shop SET shop_name = 'Góc Bếp Xanh' WHERE shop_id = 1;

SELECT s.shop_name, sum(l.quantity * l.unit_price) AS doanh_thu
FROM order_line l
JOIN customer_order o USING (order_id)
JOIN shop s USING (shop_id)
GROUP BY s.shop_name ORDER BY s.shop_name;

DELETE FROM order_line WHERE order_id = 12;
DELETE FROM customer_order WHERE order_id = 12;
SELECT * FROM shop ORDER BY shop_id;
```

→ **Phải thấy:** `UPDATE 1` (một dòng, không phải hai), báo cáo ra `Góc Bếp Xanh | 600` và `Nhà Mây | 270`; sau khi xóa đơn 12, bảng `shop` vẫn đủ **3** shop, kể cả Tiệm Gốm chưa từng có đơn. · **Ý nghĩa:** cả ba con bệnh ở mục 1 biến mất cùng lúc. Đổi tên là sửa đúng một ô. Xóa đơn không kéo theo shop. Shop mới không cần chờ đơn đầu tiên.

### 3.3 Tách sao cho ghép lại được

Tách bảng giống tháo một chiếc đồng hồ để lau dầu. Tháo thì dễ, cái khó là **lắp lại đúng như cũ**. Một phép tách tốt phải qua hai phép kiểm:

1. **Lossless join** (ghép không mất mát): JOIN các bảng con lại phải ra **đúng** bảng ban đầu, không thiếu dòng và **không có dòng ma**.
2. **Bảo toàn phụ thuộc**: mỗi FD ban đầu vẫn kiểm được bên trong **một** bảng con, không cần JOIN. Mục 3.4 nói về phép kiểm này.

Quy tắc cho phép tách đôi: **phần cột chung phải là khóa (siêu khóa) của ít nhất một bảng con**. Ở mục 3.2, cột chung giữa `order_line` và `customer_order` là `order_id`, khóa của `customer_order`. Đạt.

**⏸️ THỰC HÀNH 3.3** — xem chuyện gì xảy ra khi tách sai. Ta tách `flat_checkout` theo `shop_id`, một cột **không** là khóa của bên nào. Chạy trên bản gốc 4 dòng (dựng lại bằng một bảng tạm):

```sql
CREATE TEMP TABLE fc AS
SELECT * FROM (VALUES
  (10, 7, 1, 2, 150), (10, 8, 1, 1, 120), (11, 7, 1, 1, 180), (12, 9, 2, 3, 90)
) v(order_id, sku_id, shop_id, quantity, unit_price);

SELECT count(*) AS so_dong_sau_khi_ghep
FROM (SELECT order_id, sku_id, shop_id FROM fc) a
JOIN (SELECT shop_id, quantity, unit_price FROM fc) b USING (shop_id);
```

→ **Phải thấy:** `10`, không phải `4`. · **Ý nghĩa:** shop 1 có 3 dòng mỗi bên nên ghép ra 3 × 3 = 9 dòng, cộng 1 dòng của shop 2. Sáu dòng ma trông y như thật, ví dụ "đơn 11 mua 2 cái SKU 7 giá 150". "Lossy" nghe như mất dữ liệu, nhưng thực tế phép tách sai thường **thêm** dòng giả. Thêm dòng giả còn tệ hơn, vì không ai đi tìm thứ mình không biết là thừa.

### 3.4 BCNF và cái giá của sự hoàn hảo

3NF có một ngoại lệ: FD `X → A` được tha nếu `A` là thuộc tính khóa. BCNF bỏ ngoại lệ đó. Nghe như BCNF luôn tốt hơn, nhưng ví dụ dưới đây cho thấy vì sao giáo trình nào cũng dừng lại ở 3NF một nhịp.

**Nghiệp vụ phân công CSKH:** mỗi khách, với mỗi ngành hàng, có **đúng một** nhân viên chăm sóc. Mỗi nhân viên chỉ phụ trách **một** ngành hàng.

```text
(customer_id, category) → agent        -- mỗi khách × ngành có một người phụ trách
agent → category                       -- mỗi nhân viên thuộc một ngành
Khóa ứng viên: (customer_id, category) và (customer_id, agent)
```

`agent → category`: `agent` không phải siêu khóa, nên **vi phạm BCNF**. Nhưng `category` là thuộc tính khóa, nên **đạt 3NF**.

Bảng 3NF ba cột `(customer_id, category, agent)` vẫn còn một update anomaly: câu "An thuộc ngành Điện tử" bị chép ở **mỗi** dòng có An. Chị An chuyển ngành mà job sót một dòng, thế là An thuộc hai ngành cùng lúc, y như bệnh của `flat_checkout` ở mục 1. BCNF hứa chữa bệnh đó. Hãy xem nó đòi giá gì.

**⏸️ THỰC HÀNH 3.4** — tách theo BCNF. Cột chung `agent` là khóa của `agents_bcnf`, nên phép tách lossless. **Đoán trước:** khách 1 có được gán **hai** nhân viên Điện tử không?

```sql
CREATE TABLE agents_bcnf (agent text PRIMARY KEY, category text NOT NULL);
CREATE TABLE customer_agents_bcnf (
  customer_id int  NOT NULL,
  agent       text NOT NULL REFERENCES agents_bcnf,
  PRIMARY KEY (customer_id, agent)
);
INSERT INTO agents_bcnf VALUES ('An', 'Điện tử'), ('Bình', 'Thời trang'), ('Chi', 'Điện tử');
INSERT INTO customer_agents_bcnf VALUES (1, 'An'), (1, 'Chi');

SELECT ca.customer_id, a.category, string_agg(ca.agent, ', ' ORDER BY ca.agent) AS agents
FROM customer_agents_bcnf ca JOIN agents_bcnf a USING (agent)
GROUP BY 1, 2;
```

→ **Phải thấy:** `INSERT 0 2` thành công, rồi `1 | Điện tử | An, Chi`. · **Ý nghĩa:** BCNF xóa được dư thừa nhưng **làm rơi** FD `(customer_id, category) → agent`. Hai cột đó giờ nằm ở hai bảng khác nhau, nên không còn `UNIQUE` nào gói được chúng. Đó là mất **bảo toàn phụ thuộc**: ràng buộc vẫn đúng về nghiệp vụ, nhưng không bảng nào canh nó.

Lý thuyết nói: có những bảng **không thể** vừa BCNF vừa bảo toàn phụ thuộc. 3NF thì luôn đạt được cả hai. Đó là lý do cái "hoặc" của 3NF tồn tại.

**⏸️ THỰC HÀNH 3.5** — lời giải thực dụng của PostgreSQL: **giữ dư thừa, nhưng cho nó một người gác**. Bảng ba cột vẫn còn, cặp `(agent, category)` bị FK ghép trói vào bảng nhân viên.

```sql
CREATE TABLE agents (
  agent    text PRIMARY KEY,
  category text NOT NULL,
  UNIQUE (agent, category)
);
CREATE TABLE support (
  customer_id int  NOT NULL,
  category    text NOT NULL,
  agent       text NOT NULL,
  PRIMARY KEY (customer_id, category),
  FOREIGN KEY (agent, category) REFERENCES agents (agent, category) ON UPDATE CASCADE
);
INSERT INTO agents VALUES ('An', 'Điện tử'), ('Bình', 'Thời trang'), ('Chi', 'Điện tử');
INSERT INTO support VALUES (1, 'Điện tử', 'An'), (2, 'Điện tử', 'An'), (1, 'Thời trang', 'Bình');

INSERT INTO support VALUES (1, 'Điện tử', 'Chi');      -- (a) khách 1 có người Điện tử rồi
INSERT INTO support VALUES (3, 'Thời trang', 'An');    -- (b) nói dối về ngành của An
UPDATE agents SET category = 'Gia dụng' WHERE agent = 'An';  -- (c) An chuyển ngành
SELECT * FROM support ORDER BY customer_id, category;
```

→ **Phải thấy:** (a) lỗi `duplicate key value violates unique constraint "support_pkey"`; (b) lỗi `violates foreign key constraint "support_agent_category_fkey"`; (c) `UPDATE 1`, và hai dòng của An trong `support` tự đổi sang `Gia dụng`. · **Ý nghĩa:** PK canh FD `(customer_id, category) → agent`, FK ghép canh FD `agent → category`, `ON UPDATE CASCADE` lo việc sửa đồng loạt. Bảng vẫn "chỉ" đạt 3NF, nhưng không còn anomaly nào lọt được.

Thử thêm: chuyển An sang `Thời trang` (`UPDATE agents SET category = 'Thời trang' WHERE agent = 'An';`). Bạn sẽ nhận lỗi `support_pkey`, vì khách 1 đã có Bình phụ trách Thời trang. Database đang buộc bạn **xử lý xung đột nghiệp vụ** trước, thay vì lặng lẽ tạo ra một khách có hai người phụ trách.

> **Câu chốt:** **dư thừa có người gác thì là cache; dư thừa không người gác là bom hẹn giờ.** Mục tiêu không phải là "đạt BCNF", mà là **không anomaly nào lọt được**. Kỹ thuật FK ghép này bạn sẽ dùng lại ở bài tập 1 và ở [Capstone SaaS multi-tenant](./capstones/03-multi-tenant.md).

### 3.5 Trên BCNF còn gì?

4NF xử lý **phụ thuộc đa trị**: hai danh sách độc lập bị nhét chung một bảng. Ví dụ `product_options(product_id, color, size)` khi mọi màu đi với mọi cỡ: thêm một màu mới phải thêm một dòng cho **mỗi** cỡ. Cách sửa là tách `product_colors` và `product_sizes`. Nhưng nếu không phải mọi tổ hợp đều có (đỏ chỉ có S, M), thì bảng ba cột lại đúng. Đó chính là bảng SKU. 5NF hiếm gặp tới mức bạn có thể sống cả sự nghiệp mà không cần gọi tên nó.

---

## 4. Khi nào cố ý phi chuẩn hóa

Có một câu nói vui trong giới database: *"Chuẩn hóa đến khi đau, phi chuẩn hóa đến khi chạy."* Chuẩn hóa là **mặc định**, không phải tôn giáo. Có những lúc chép một sự thật ra hai chỗ là quyết định đúng, với điều kiện bạn ký một **hợp đồng** cho bản sao đó.

| Trường hợp | Ví dụ trong dự án | Vì sao đáng | Hợp đồng phải có |
| --- | --- | --- | --- |
| **Snapshot** (thực ra *không* phải phi chuẩn hóa) | `order_items.unit_price`, `product_name` | Đây là sự thật **khác**: giá đã chốt, không phải giá niêm yết | Không bao giờ đồng bộ theo nguồn. Xem mục 6.1 |
| Tổng lưu sẵn | `orders.total_amount` | Danh sách đơn đọc hàng triệu lần, tính lại cần JOIN + SUM | Ghi trong **cùng transaction** với dòng đơn + câu đối soát |
| Số đếm, trung bình cache | `products.review_count`, `rating_avg` | Trang danh sách sản phẩm không thể `GROUP BY` mỗi lần tải | Chấp nhận trễ bao lâu? Ai tính lại? |
| Chép khóa để constraint làm việc | `support.category` ở mục 3.4, `shop_id` trên bảng con cho multi-tenant | Để `UNIQUE`/FK/RLS canh được bất biến trong một bảng | FK ghép, như mục 3.4 |
| Read model / materialized view | Báo cáo doanh thu theo ngày | Truy vấn nặng, dữ liệu cũ vài phút chấp nhận được | Lịch `REFRESH`, ai được đọc |

Trước khi chép một cột, trả lời ba câu. Thiếu câu nào thì **chưa được chép**:

1. **Nguồn sự thật ở đâu?** Khi hai bản lệch nhau, bản nào thắng?
2. **Ai giữ bản sao đồng bộ**, và có trong cùng transaction với nguồn không?
3. **Câu SQL đối soát là gì?** Một câu chạy được, trả về 0 dòng khi mọi thứ khớp.

**⏸️ THỰC HÀNH 4.1** — seed lưu `orders.total_amount` song song với các dòng đơn. Viết câu đối soát (câu 3) và chạy:

```sql
SELECT count(*) AS don_da_kiem,
       count(*) FILTER (WHERE x.s <> o.total_amount) AS don_lech
FROM public.orders o
JOIN (SELECT order_id, sum(line_total) AS s FROM public.order_items GROUP BY order_id) x
  ON x.order_id = o.id;
```

→ **Phải thấy:** `don_da_kiem` là `300000`, `don_lech` là `0`. · **Ý nghĩa:** bản sao đang khớp nguồn. Ở production, câu này chạy định kỳ và **báo động khi khác 0**. Một cột dư thừa không có câu đối soát giống một tài khoản ngân hàng không bao giờ được đối chiếu sao kê: mọi thứ vẫn ổn, cho tới ngày nó không ổn.

Để ý `order_items.line_total` là cột `GENERATED ALWAYS AS (unit_price * quantity) STORED`. Đó là dư thừa **trong cùng một dòng**, do chính database tính, nên không bao giờ lệch. Khi dữ liệu dẫn xuất chỉ cần các cột cùng dòng, đây là dạng phi chuẩn hóa rẻ nhất. Thêm về chủ đề này ở [Kiểu dữ liệu](./03-data-types.md#cột-dẫn-xuất-tính-hay-lưu).

---

## 5. Ba anti-pattern hay gặp khi vội

Ba thiết kế dưới đây có chung một kiểu cám dỗ: chúng làm **lúc viết** dễ hơn bằng cách làm **lúc đọc và lúc sửa** khó hơn. Chúng cũng có chung một kiểu chết: constraint của database không còn chỗ để bám vào.

### 5.1 EAV: bảng tính trá hình

**EAV** (Entity–Attribute–Value) lưu mọi thuộc tính thành dòng `(thực thể, tên thuộc tính, giá trị)`. PM vui vì thêm thuộc tính không cần migration. Ba tháng sau, không ai dám viết báo cáo.

Ẩn dụ dễ nhớ: EAV là **dựng một database bên trong database**, nhưng bỏ quên kiểu dữ liệu, `NOT NULL`, FK và chính tả.

**⏸️ THỰC HÀNH 5.1** — bốn cách EAV phản bội bạn. **Đoán trước** kết quả từng câu.

```sql
CREATE TABLE product_eav (
  product_id int,
  attr       text,
  value      text,
  PRIMARY KEY (product_id, attr)
);
INSERT INTO product_eav VALUES
  (1, 'weight_kg', '2'),        (1, 'color',  'đỏ'),
  (2, 'weight_kg', '10'),       (2, 'colour', 'xanh'),
  (3, 'weight_kg', 'nặng lắm'), (3, 'color',  'đen');

-- (a) sắp xếp theo cân nặng
SELECT product_id, value FROM product_eav WHERE attr = 'weight_kg' ORDER BY value;
-- (b) lọc hàng nặng hơn 5 kg
SELECT product_id FROM product_eav WHERE attr = 'weight_kg' AND value::numeric > 5;
-- (c) liệt kê màu
SELECT product_id, value FROM product_eav WHERE attr = 'color' ORDER BY product_id;
-- (d) dựng lại "một dòng một sản phẩm"
SELECT p.product_id, w.value AS weight_kg, c.value AS color
FROM (SELECT DISTINCT product_id FROM product_eav) p
LEFT JOIN product_eav w ON w.product_id = p.product_id AND w.attr = 'weight_kg'
LEFT JOIN product_eav c ON c.product_id = p.product_id AND c.attr = 'color'
ORDER BY p.product_id;
```

→ **Phải thấy:** (a) thứ tự `10`, `2`, `nặng lắm`: so sánh chuỗi, nên "10" đứng trước "2"; (b) lỗi `invalid input syntax for type numeric: "nặng lắm"`, cả câu chết vì một dòng; (c) chỉ sản phẩm 1 và 3, sản phẩm 2 mất vì ai đó gõ `colour`; (d) sản phẩm 2 có `color` rỗng, và đó là **một JOIN cho mỗi thuộc tính**. · **Ý nghĩa:** EAV không xóa lỗi kiểu dữ liệu, nó chỉ **dời lỗi từ lúc ghi sang lúc đọc**, tức là từ tay dev sang tay khách hàng.

**⏸️ THỰC HÀNH 5.2** — bản sửa: thuộc tính cốt lõi thành cột có kiểu, phần đuôi dài thưa thớt vào `jsonb` có `CHECK`.

```sql
CREATE TABLE product_specs (
  product_id int PRIMARY KEY,
  weight_kg  numeric(8,2) NOT NULL CHECK (weight_kg > 0),
  color      text NOT NULL,
  extra      jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(extra) = 'object')
);
INSERT INTO product_specs (product_id, weight_kg, color) VALUES (1, 2, 'đỏ'), (2, 10, 'xanh');
INSERT INTO product_specs (product_id, weight_kg, color) VALUES (3, 'nặng lắm', 'đen');
INSERT INTO product_specs (product_id, weight_kg) VALUES (4, 1.5);
INSERT INTO product_specs VALUES (5, 3, 'trắng', '{"warranty_months": 12}');

SELECT product_id FROM product_specs WHERE weight_kg > 5;
SELECT product_id FROM product_specs WHERE (extra ->> 'warranty_months')::int >= 12;
```

→ **Phải thấy:** `'nặng lắm'` bị từ chối ngay khi `INSERT` (`invalid input syntax for type numeric`); sản phẩm 4 thiếu màu bị chặn bởi `NOT NULL`; hai câu `SELECT` ra `2` và `5`. · **Ý nghĩa:** cùng một lỗi, nhưng giờ nó nổ ở **cửa vào**, trên máy dev, chứ không phải trong báo cáo cuối tháng. Không có cột `colour`, vì gõ sai tên cột là lỗi cú pháp.

**Khi nào EAV chấp nhận được:** thuộc tính do **người dùng cuối** tự định nghĩa lúc chạy (form khảo sát tùy biến, trường tùy chỉnh trong CRM), số thuộc tính hàng nghìn và rất thưa, và bạn không cần lọc/sắp xếp theo chúng ở quy mô lớn. Ngay cả lúc đó, hãy tách `value_num`, `value_text`, `value_date` và có bảng `attribute_defs` khai báo kiểu. Phân tích bốn phương án cho sản phẩm nhiều loại của dự án nằm ở [Workshop thiết kế, quyết định 1](./05-schema-design-workshop.md#2-quyết-định-1-ba-loại-sản-phẩm--table-inheritance).

### 5.2 FK đa hình: một cột, nhiều bảng cha, không ai canh

Hiện tại `Comment` trong code chỉ gắn với sản phẩm (`productId`). Một ngày PM muốn khách bình luận được cả **shop**. Cách nhanh nhất trông rất gọn: `target_type` + `target_id`. Đây là **FK đa hình** (polymorphic association), mặc định của vài ORM.

Vấn đề: `REFERENCES` chỉ trỏ được tới **một** bảng. Một cột có thể trỏ tới nhiều bảng thì không FK nào gắn vào được, và database mù hoàn toàn.

**⏸️ THỰC HÀNH 5.3** — **Đoán trước:** một bình luận cho sản phẩm 999 không tồn tại có lọt không? Xóa sản phẩm 1 thì bình luận của nó ra sao?

```sql
CREATE TABLE p_products (id int PRIMARY KEY, name text NOT NULL);
CREATE TABLE p_shops    (id int PRIMARY KEY, name text NOT NULL);
INSERT INTO p_products VALUES (1, 'Nồi gang'), (2, 'Ấm sứ');
INSERT INTO p_shops    VALUES (1, 'Góc Bếp');

CREATE TABLE comments_poly (
  id          int PRIMARY KEY,
  target_type text NOT NULL CHECK (target_type IN ('product', 'shop')),
  target_id   int  NOT NULL,
  body        text NOT NULL
);
INSERT INTO comments_poly VALUES
  (1, 'product', 1,   'Nồi nặng, nấu ngon'),
  (2, 'shop',    1,   'Giao nhanh'),
  (3, 'product', 999, 'Bình luận cho sản phẩm không tồn tại');
DELETE FROM p_products WHERE id = 1;

-- tìm bình luận mồ côi: phải JOIN có điều kiện sang MỌI bảng cha
SELECT c.id, c.target_type, c.target_id
FROM comments_poly c
LEFT JOIN p_products p ON c.target_type = 'product' AND p.id = c.target_id
LEFT JOIN p_shops    s ON c.target_type = 'shop'    AND s.id = c.target_id
WHERE p.id IS NULL AND s.id IS NULL
ORDER BY c.id;
```

→ **Phải thấy:** `INSERT 0 3` và `DELETE 1` đều thành công; câu cuối ra hai bình luận mồ côi, `1 | product | 1` và `3 | product | 999`. · **Ý nghĩa:** dữ liệu rác vào được, dữ liệu mồ côi ở lại được, và câu tìm rác phải biết **mọi** bảng cha. Thêm loại đích thứ ba là phải sửa mọi câu như vậy trong codebase.

**⏸️ THỰC HÀNH 5.4** — bản sửa phổ biến nhất: **mỗi đích một cột FK thật**, cộng một `CHECK` "đúng một đích" (exclusive arc).

```sql
CREATE TABLE comments (
  id         int PRIMARY KEY,
  product_id int REFERENCES p_products ON DELETE CASCADE,
  shop_id    int REFERENCES p_shops    ON DELETE CASCADE,
  body       text NOT NULL,
  CONSTRAINT comments_exactly_one_target
    CHECK (num_nonnulls(product_id, shop_id) = 1)
);
INSERT INTO comments VALUES (1, 2, NULL, 'Ấm đẹp'), (2, NULL, 1, 'Giao nhanh');
INSERT INTO comments VALUES (3, 999, NULL, 'ma');
INSERT INTO comments VALUES (4, NULL, NULL, 'không thuộc về đâu');
INSERT INTO comments VALUES (5, 2, 1, 'thuộc về hai nơi');
DELETE FROM p_products WHERE id = 2;
SELECT id, product_id, shop_id FROM comments ORDER BY id;
```

→ **Phải thấy:** dòng 3 bị FK chặn (`comments_product_id_fkey`), dòng 4 và 5 bị `comments_exactly_one_target` chặn; sau khi xóa sản phẩm 2, chỉ còn bình luận `2` của shop. · **Ý nghĩa:** mỗi quy tắc nghiệp vụ giờ có một constraint có tên, và `ON DELETE` được chọn **riêng cho từng loại cha**.

| Cách | Hợp khi | Cái giá |
| --- | --- | --- |
| Exclusive arc (mỗi đích một cột FK) | Ít loại đích (2–5), ít đổi | Thêm loại đích = thêm cột + sửa `CHECK` |
| Bảng siêu kiểu: `commentables(id)`, `products.commentable_id` và `shops.commentable_id` trỏ về nó | Nhiều loại đích, nhiều tính năng dùng chung (bình luận, báo cáo vi phạm, theo dõi) | Thêm một bảng và một bước khi tạo thực thể |
| Mỗi đích một bảng: `product_comments`, `shop_comments` | Hai loại có vòng đời, quyền, trường khác nhau | Câu "mọi bình luận của user" cần `UNION ALL` |
| Giữ `target_type/target_id` | **Nhật ký sự kiện bất biến** (audit log, activity feed) mà đích có thể bị xóa sau đó, và dòng log đã chứa snapshot đủ đọc | Chấp nhận không có tính toàn vẹn tham chiếu, có ghi rõ trong ADR |

### 5.3 Bảng ôm đồm: một bảng, nhiều vòng đời

"God table" là bảng gom nhiều thực thể có vòng đời khác nhau vào chung, phân biệt bằng một cột `kind` hay `type`. Dấu hiệu nhận biết từ xa: **nhiều cột nullable mà "có giá trị hay không" tùy vào `kind`**, và một cột `status` có tập giá trị là hợp của mọi nghiệp vụ.

**⏸️ THỰC HÀNH 5.5** — **Đoán trước:** bốn dòng dưới đây có dòng nào vô lý không? Database có chặn được dòng nào không?

```sql
CREATE TABLE order_records (
  id             int PRIMARY KEY,
  kind           text NOT NULL CHECK (kind IN ('order', 'payment', 'shipment', 'refund')),
  order_ref      int,
  status         text,
  amount         numeric(12,2),
  payment_method text,
  carrier        text,
  tracking_code  text,
  refund_reason  text
);
INSERT INTO order_records VALUES
  (1, 'order',    100, 'delivered', 500000, NULL,   NULL,  NULL,    NULL),
  (2, 'payment',  100, 'delivered', 500000, 'momo', NULL,  NULL,    NULL),
  (3, 'shipment', 100, 'paid',      NULL,   NULL,   'GHN', NULL,    NULL),
  (4, 'refund',   100, 'pending', -200000,  'momo', 'GHN', 'VN123', NULL);

SELECT kind, status,
       num_nulls(order_ref, status, amount, payment_method,
                 carrier, tracking_code, refund_reason) AS so_o_null
FROM order_records ORDER BY id;
```

→ **Phải thấy:** `INSERT 0 4`, và cột `so_o_null` là `4, 3, 4, 1`. · **Ý nghĩa:** một thanh toán "đã giao", một vận đơn "đã trả tiền" và không có mã vận đơn, một khoản hoàn tiền âm có cả hãng vận chuyển mà không có lý do. Cả bốn đều lọt. Muốn chặn bằng `CHECK`, bạn phải viết một biểu thức `CASE kind WHEN ...` khổng lồ mà không ai dám sửa.

**⏸️ THỰC HÀNH 5.6** — tách theo vòng đời. Mỗi bảng có `status` của riêng nó, và `CHECK` ngắn tới mức đọc là hiểu.

```sql
CREATE TABLE payments (
  id        int PRIMARY KEY,
  order_ref int NOT NULL,
  method    text NOT NULL CHECK (method IN ('cod', 'momo', 'card')),
  status    text NOT NULL CHECK (status IN ('pending', 'paid', 'failed')),
  amount    numeric(12,2) NOT NULL CHECK (amount > 0)
);
CREATE TABLE shipments (
  id            int PRIMARY KEY,
  order_ref     int NOT NULL,
  carrier       text NOT NULL,
  tracking_code text,
  status        text NOT NULL CHECK (status IN ('ready', 'in_transit', 'delivered')),
  CHECK (status = 'ready' OR tracking_code IS NOT NULL)
);
INSERT INTO payments  VALUES (2, 100, 'momo', 'delivered', 500000);
INSERT INTO shipments VALUES (3, 100, 'GHN', NULL, 'in_transit');
INSERT INTO payments  VALUES (2, 100, 'momo', 'paid', 500000);
INSERT INTO shipments VALUES (3, 100, 'GHN', 'VN123', 'in_transit');
```

→ **Phải thấy:** hai `INSERT` đầu bị chặn (`payments_status_check`, `shipments_check`), hai `INSERT` sau thành công. · **Ý nghĩa:** khi mỗi bảng chỉ kể một loại chuyện, bất biến của chuyện đó viết được bằng một dòng. (Ở schema thật, `order_ref` là FK tới `orders`; ở đây bỏ đi cho gọn.)

**Bài 90 giây.** Review sản phẩm, thanh toán và yêu cầu đổi trả đều có `status`. Viết ra ba trạng thái hợp lệ cho từng nghiệp vụ. Sau khi viết xong, bạn còn muốn dùng chung một cột `status text` với một enum chung không?

<details>
<summary>Một đáp án mẫu</summary>

Review: `pending_moderation`, `published`, `hidden`. Thanh toán: `pending`, `paid`, `failed`. Đổi trả: `requested`, `approved`, `rejected`. Ba tập gần như không giao nhau. Enum chung sẽ cho phép một review ở trạng thái `paid`. Bảng đọc (read model) gom nhiều loại thì được, vì nó dựng lại từ nguồn và không ai ghi tay vào đó.

</details>

---

## 6. Mô hình hóa thời gian

Mở lại bug thứ hai trong tình huống mở bài: hóa đơn tháng 6 "tự tăng giá". Gốc của nó là cùng một chữ "giá" nhưng ứng với **ba câu hỏi khác nhau**:

| Câu hỏi | Tên gọi | Ẩn dụ |
| --- | --- | --- |
| "Khách đã trả bao nhiêu cho đơn này?" | **Snapshot** | Tấm ảnh đã rửa: đóng khung, không bao giờ sửa |
| "Giá niêm yết **ngày 2/8** là bao nhiêu?" | **Valid time** (thời gian hiệu lực) | Lịch treo tường: sự thật đúng từ ngày nào tới ngày nào **ngoài đời** |
| "Ngày 2/8, **hệ thống tin** giá là bao nhiêu?" | **Transaction time** (thời gian ghi nhận) | Nhật ký của database: nó **biết** điều đó từ lúc nào tới lúc nào |

Cột `updated_at` không trả lời được câu nào trong ba câu. Nó chỉ biết lần sửa gần nhất xảy ra lúc mấy giờ, còn trước đó thế giới ra sao thì nó không nhớ.

> **Câu chốt:** sự thật thay đổi, và **hiểu biết của ta về sự thật** cũng thay đổi. Đó là hai trục thời gian khác nhau. Lẫn hai trục là nguồn gốc của mọi cuộc tranh cãi "nhưng hôm đó hệ thống hiện giá khác mà!".

Bạn có thể đã nghĩ: PostgreSQL vốn giữ nhiều phiên bản của mỗi hàng ([MVCC](../3-engine-internals/01-mvcc.md)), vậy lịch sử có sẵn rồi? Không. Phiên bản cũ của MVCC sống chỉ để các transaction đang chạy đọc nhất quán, và `VACUUM` sẽ dọn chúng. Đó là cơ chế đồng thời, không phải kho lưu trữ. **Muốn có lịch sử, bạn phải mô hình hóa nó thành dữ liệu.**

### 6.1 Snapshot: hóa đơn là ảnh chụp, không phải gương

Gương phản chiếu hiện tại, ảnh chụp giữ lại quá khứ. Hóa đơn phải là ảnh chụp. Seed của bạn đã làm đúng: `order_items` lưu `unit_price` và `product_name` lúc đặt, kèm `COMMENT ON TABLE` ghi rõ điều đó.

**⏸️ THỰC HÀNH 6.1** — tăng giá SKU 139 gấp đôi **trong một transaction rồi hủy**, để xem hóa đơn cũ có nhúc nhích không. **Nhớ chạy đến dòng `ROLLBACK`.**

```sql
BEGIN;
UPDATE public.skus SET price = price * 2 WHERE id = 139;

SELECT o.order_number, oi.unit_price AS gia_tren_hoa_don,
       s.price AS gia_niem_yet_bay_gio, o.total_amount
FROM public.order_items oi
JOIN public.orders o ON o.id = oi.order_id
JOIN public.skus   s ON s.id = oi.sku_id
WHERE oi.sku_id = 139
ORDER BY o.placed_at, o.id
LIMIT 3;
ROLLBACK;
```

→ **Phải thấy:** ba đơn `ORD-00127665`, `ORD-00137065`, `ORD-00201065`, đều có `gia_tren_hoa_don = 3329000.00`, `gia_niem_yet_bay_gio = 6658000.00`, và `total_amount` giữ nguyên. · **Ý nghĩa:** nếu trang hóa đơn hiển thị cột thứ ba (JOIN sang `skus.price`), bạn vừa tái hiện khiếu nại lúc 10 giờ. Snapshot không phải bản sao "lười đồng bộ" của giá niêm yết. Nó là một sự thật khác, có vòng đời khác.

**Snapshot gì?** Mọi thứ khách đã **đồng ý** lúc bấm "Đặt hàng": đơn giá, tên và phân loại sản phẩm, địa chỉ giao, mã và số tiền giảm giá, thuế suất. **Không** snapshot những gì cần **sống**: trạng thái sản phẩm còn bán không, tồn kho, ảnh đại diện hiện tại. Phân tích cụ thể cho dự án có ở [Workshop thiết kế, quyết định 3](./05-schema-design-workshop.md#4-quyết-định-3-đơn-hàng--snapshot-bao-nhiêu-là-đủ) và [Database diagram, phát hiện 5](./02-database-diagram.md#-phát-hiện-5--giỏ-hàng-sao-chép-dữ-liệu-sản-phẩm).

### 6.2 Valid time: khoảng thời gian và luật không chồng lấn

Lịch sử giá niêm yết là một chuỗi **khoảng hiệu lực**. Luật quan trọng nhất: với một SKU, hai khoảng **không được chồng lấn**, nếu không câu "giá ngày X là bao nhiêu" có hai đáp án.

Dùng **khoảng nửa mở** `[bắt đầu, kết thúc)`: bao gồm điểm đầu, không gồm điểm cuối. Ngày hôm qua kết thúc đúng lúc hôm nay bắt đầu, và **không ai sở hữu nửa đêm hai lần**. Đầu cuối bỏ trống (`[2025-08-01,)`) nghĩa là "tới khi có thông báo mới".

Ở [Khóa và ràng buộc](./04-constraints-and-keys.md#8-exclude--ràng-buộc-ít-người-biết-mà-rất-mạnh) bạn đã gặp `EXCLUDE USING gist (... WITH =, ... WITH &&)`. PostgreSQL 18 có cách viết gọn hơn cho đúng việc này: **khóa chính temporal** `WITHOUT OVERLAPS`. Bên dưới nó vẫn là một exclusion constraint dùng GiST, nên vẫn cần extension `btree_gist` để GiST hiểu được phép `=` trên `bigint`.

**⏸️ THỰC HÀNH 6.2**

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA public;

CREATE TABLE sku_prices (
  sku_id       bigint        NOT NULL,
  valid_during tstzrange     NOT NULL,
  price        numeric(12,2) NOT NULL CHECK (price >= 0),
  PRIMARY KEY (sku_id, valid_during WITHOUT OVERLAPS)
);
INSERT INTO sku_prices VALUES
  (7, '[2025-07-01 00:00+07, 2025-08-01 00:00+07)', 150000),
  (7, '[2025-08-01 00:00+07,)',                     180000);

SELECT price FROM sku_prices
WHERE sku_id = 7 AND valid_during @> timestamptz '2025-07-31 23:59+07';
SELECT price FROM sku_prices
WHERE sku_id = 7 AND valid_during @> timestamptz '2025-08-01 00:00+07';

INSERT INTO sku_prices VALUES (7, '[2025-07-15 00:00+07, 2025-08-03 00:00+07)', 99000);
INSERT INTO sku_prices VALUES (8, '[2025-07-15 00:00+07, 2025-08-03 00:00+07)', 99000);
```

→ **Phải thấy:** `150000.00` lúc 23:59 ngày 31/7 và `180000.00` đúng nửa đêm 1/8; khoảng chồng lấn của SKU 7 bị chặn với `conflicting key value violates exclusion constraint "sku_prices_pkey"` (SQLSTATE `23P01`); cùng khoảng đó cho SKU 8 thì vào được. · **Ý nghĩa:** điểm nửa đêm thuộc về đúng một khoảng. Luật "không chồng lấn" áp **theo từng SKU**, và nó đúng cả khi hai request chạy song song, điều mà code kiểu "SELECT kiểm tra rồi INSERT" không làm được.

`\d sku_prices` sẽ in `PRIMARY KEY (sku_id, valid_during WITHOUT OVERLAPS)`. Nếu bạn đang ở PostgreSQL 17 trở xuống, viết tương đương bằng `EXCLUDE USING gist (sku_id WITH =, valid_during WITH &&)` như module Khóa và ràng buộc.

**⏸️ THỰC HÀNH 6.3** — **đổi giá** là hai bước trong một transaction: đóng khoảng đang mở, rồi mở khoảng mới. Sau đó, tìm **lỗ hổng** trong lịch sử bằng `range_agg` (gộp các khoảng thành một multirange):

```sql
BEGIN;
UPDATE sku_prices
SET valid_during = tstzrange(lower(valid_during), '2025-09-01 00:00+07')
WHERE sku_id = 7 AND upper_inf(valid_during);
INSERT INTO sku_prices VALUES (7, '[2025-09-01 00:00+07,)', 165000);
COMMIT;

INSERT INTO sku_prices VALUES
  (9, '[2025-07-01 00:00+07, 2025-07-10 00:00+07)', 50000),
  (9, '[2025-07-12 00:00+07,)',                     55000);

SELECT sku_id, range_agg(valid_during) AS phu_song
FROM sku_prices GROUP BY sku_id ORDER BY sku_id;

SELECT sku_id
FROM (SELECT sku_id, range_agg(valid_during) AS m FROM sku_prices GROUP BY sku_id) t
WHERE (SELECT count(*) FROM unnest(t.m)) > 1;
```

→ **Phải thấy:** SKU 7 phủ liền một khoảng `{["2025-07-01 00:00:00+07",)}` dù có 3 dòng giá; SKU 9 ra **hai** khoảng, hở từ 10/7 đến 12/7; câu cuối chỉ ra `9`. · **Ý nghĩa:** constraint chặn được chồng lấn, nhưng **không** chặn được lỗ hổng. Lỗ hổng nghĩa là có những ngày SKU 9 không có giá. Câu thứ hai là câu đối soát bạn chạy định kỳ.

**⏸️ THỰC HÀNH 6.4** — PostgreSQL 18 có thêm **FK temporal**: một flash sale chỉ hợp lệ khi SKU **có giá niêm yết suốt** thời gian sale. **Đoán trước:** sale 9/7–13/7 cho SKU 9 có vào được không?

```sql
CREATE TABLE flash_sales (
  sku_id      bigint    NOT NULL,
  sale_during tstzrange NOT NULL,
  FOREIGN KEY (sku_id, PERIOD sale_during)
    REFERENCES sku_prices (sku_id, PERIOD valid_during)
);
INSERT INTO flash_sales VALUES (9, '[2025-07-09 00:00+07, 2025-07-13 00:00+07)');
INSERT INTO flash_sales VALUES (9, '[2025-07-01 00:00+07, 2025-07-05 00:00+07)');
```

→ **Phải thấy:** câu đầu bị chặn với `violates foreign key constraint "flash_sales_sku_id_sale_during_fkey"`, câu sau `INSERT 0 1`. · **Ý nghĩa:** khoảng 9/7–13/7 rơi đúng vào lỗ hổng 10/7–12/7. FK thường hỏi "cha có tồn tại không", FK temporal hỏi "cha có tồn tại **trong suốt** khoảng thời gian của con không".

### 6.3 Transaction time và bitemporal: khi chính dữ liệu cũng từng sai

Tình huống thật: SKU 7 đang bán 150.000. Ngày 1/8 lúc 8 giờ sáng, shop đặt giá mới **180.000** từ 1/8, nhưng tay nhanh hơn não, gõ thiếu một số 0 thành **15.000**. Ngày 3/8 lúc 10 giờ mới phát hiện và sửa. Trong hai ngày đó có khách đặt hàng giá 15.000. Shop đòi hủy đơn, khách khiếu nại, sếp hỏi: *"Rốt cuộc hôm 2/8 hệ thống hiện giá bao nhiêu?"*

Nếu bạn sửa bằng `UPDATE price = 180000`, câu trả lời biến mất vĩnh viễn. Bitemporal giải bài này bằng một nguyên tắc: **không bao giờ sửa hay xóa dữ liệu nghiệp vụ. Chỉ đóng `recorded_during` của dòng cũ và ghi dòng mới.** Mỗi dòng giờ mang hai khoảng: `valid_during` (đúng ngoài đời khi nào) và `recorded_during` (database tin điều đó khi nào).

PostgreSQL chưa có `SYSTEM VERSIONING` kiểu SQL:2011, nên ta tự mô hình. Ở production, `recorded_during` thường được trigger điền bằng `now()`. Ở đây ta ghi giờ tường minh để kết quả tái lập được.

**⏸️ THỰC HÀNH 6.5** — dựng lại ba ngày đó:

```sql
CREATE TABLE sku_prices_bt (
  sku_id          bigint        NOT NULL,
  valid_during    tstzrange     NOT NULL,
  recorded_during tstzrange     NOT NULL,
  price           numeric(12,2) NOT NULL CHECK (price >= 0),
  EXCLUDE USING gist (sku_id WITH =, valid_during WITH &&, recorded_during WITH &&)
);

-- 01/07 09:00 — shop nhập giá 150.000, hiệu lực từ 01/07
INSERT INTO sku_prices_bt VALUES
  (7, '[2025-07-01 00:00+07,)', '[2025-07-01 09:00+07,)', 150000);

-- 01/08 08:00 — shop đặt giá mới từ 01/08, gõ nhầm 15.000
BEGIN;
UPDATE sku_prices_bt
SET recorded_during = tstzrange(lower(recorded_during), '2025-08-01 08:00+07')
WHERE sku_id = 7 AND upper_inf(recorded_during)
  AND valid_during @> timestamptz '2025-08-01 00:00+07';
INSERT INTO sku_prices_bt VALUES
  (7, '[2025-07-01 00:00+07, 2025-08-01 00:00+07)', '[2025-08-01 08:00+07,)', 150000),
  (7, '[2025-08-01 00:00+07,)',                     '[2025-08-01 08:00+07,)',  15000);
COMMIT;

-- 03/08 10:00 — phát hiện, sửa thành 180.000
BEGIN;
UPDATE sku_prices_bt
SET recorded_during = tstzrange(lower(recorded_during), '2025-08-03 10:00+07')
WHERE sku_id = 7 AND upper_inf(recorded_during)
  AND valid_during @> timestamptz '2025-08-01 00:00+07';
INSERT INTO sku_prices_bt VALUES
  (7, '[2025-08-01 00:00+07,)', '[2025-08-03 10:00+07,)', 180000);
COMMIT;

SELECT lower(valid_during) AS hieu_luc_tu, upper(valid_during) AS hieu_luc_den,
       lower(recorded_during) AS ghi_nhan_tu, upper(recorded_during) AS ghi_nhan_den, price
FROM sku_prices_bt ORDER BY lower(recorded_during), lower(valid_during);
```

→ **Phải thấy:** 4 dòng. Dòng 150.000 gốc có `ghi_nhan_den = 2025-08-01 08:00`; dòng 15.000 sống trong sổ từ `2025-08-01 08:00` tới `2025-08-03 10:00`; chỉ có hai dòng có `ghi_nhan_den` trống. · **Ý nghĩa:** chỉ có `recorded_during` bị `UPDATE`, không dòng nào bị xóa, không giá nào bị ghi đè. Câu "UPDATE dòng 1/7" ở bước 2 tách khoảng hiệu lực `[1/7, ∞)` thành `[1/7, 1/8)` và giữ lại bản cũ cho lịch sử.

Bây giờ ba câu hỏi của sếp, cùng về **giá trưa ngày 2/8**:

```sql
-- Q1. Theo hiểu biết HIỆN TẠI, giá đúng là bao nhiêu?
SELECT price FROM sku_prices_bt
WHERE sku_id = 7 AND valid_during @> timestamptz '2025-08-02 12:00+07'
  AND upper_inf(recorded_during);

-- Q2. Lúc trưa 2/8, hệ thống TIN giá là bao nhiêu? (giá khách đã thấy)
SELECT price FROM sku_prices_bt
WHERE sku_id = 7 AND valid_during @> timestamptz '2025-08-02 12:00+07'
  AND recorded_during @> timestamptz '2025-08-02 12:00+07';

-- Q3. Hôm 15/7, hệ thống dự kiến giá ngày 2/8 sẽ là bao nhiêu?
SELECT price FROM sku_prices_bt
WHERE sku_id = 7 AND valid_during @> timestamptz '2025-08-02 12:00+07'
  AND recorded_during @> timestamptz '2025-07-15 12:00+07';
```

**Đoán trước** ba con số trước khi chạy.

→ **Phải thấy:** Q1 `180000.00`, Q2 `15000.00`, Q3 `150000.00`. · **Ý nghĩa:** một ngày, ba câu trả lời, **cả ba đều đúng** với câu hỏi của nó. Q2 cho thấy khách không gian lận: hệ thống lúc đó thật sự hiện 15.000. Q1 là giá dùng cho báo cáo đã điều chỉnh. Q3 cho biết trước khi shop đặt giá mới, mọi người đều nghĩ giá vẫn là 150.000.

Exclusion constraint ba cột cũng đáng một giây ngắm: không được có hai dòng cùng SKU mà **vừa** chồng lấn thời gian hiệu lực **vừa** chồng lấn thời gian ghi nhận. Nói cách khác: tại mỗi thời điểm, hệ thống chỉ được tin một giá cho mỗi ngày.

**Bitemporal có đắt không?** Có. Mỗi lần đổi là 1 `UPDATE` cộng 1–2 `INSERT`, mọi câu truy vấn phải nói rõ "theo hiểu biết lúc nào", và bảng chỉ phình ra. Chỉ dùng khi **sửa hồi tố** là chuyện có thật và có hậu quả: giá, thuế suất, lương, hợp đồng bảo hiểm, sổ cái kế toán. Với đa số bảng, một bảng `*_history` hoặc audit log là đủ.

### 6.4 SCD: lịch sử trong kho dữ liệu

**Slowly Changing Dimension** (SCD) là tên gọi trong data warehouse cho câu hỏi: khi một thuộc tính của "chiều" (shop, khách, sản phẩm) đổi, các con số **cũ** trong bảng sự kiện (fact) phải được tính theo giá trị nào?

Ví dụ: shop Nhà Mây (shop 2) chuyển từ Đà Nẵng ra Hà Nội ngày 1/7/2025. Báo cáo "doanh thu theo thành phố" quý 2 phải ghi doanh thu tháng 6 của Nhà Mây cho thành phố nào?

| Type | Làm gì | Trả lời được | Dùng khi |
| --- | --- | --- | --- |
| **0** | Không bao giờ đổi | Giá trị ban đầu | Ngày đăng ký, mã gốc |
| **1** | Ghi đè | Chỉ hiện tại | Sửa lỗi chính tả, thuộc tính không ai báo cáo theo lịch sử |
| **2** | Thêm phiên bản mới với khóa thay thế riêng | "Lúc xảy ra sự kiện, thuộc tính là gì" | Thuộc tính dùng để chia nhóm trong báo cáo: thành phố, hạng khách, ngành hàng |
| **3** | Thêm cột `previous_*` | Hiện tại và **một** giá trị trước | So sánh trước/sau một lần tái cơ cấu |
| **6** | 1 + 2 + 3: phiên bản kiểu Type 2, cộng cột `current_*` ghi đè trên mọi phiên bản | Cả "lúc đó" lẫn "bây giờ" trong một JOIN | Báo cáo cần xem cùng lúc hai góc |

**⏸️ THỰC HÀNH 6.6** — Type 2. Mỗi phiên bản của shop có một `shop_key` riêng, và fact trỏ vào **phiên bản**, không phải shop.

```sql
CREATE TABLE dim_shop (
  shop_key   int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  shop_id    int  NOT NULL,
  name       text NOT NULL,
  city       text NOT NULL,
  valid_from date NOT NULL,
  valid_to   date,
  is_current boolean NOT NULL DEFAULT true,
  CHECK (is_current = (valid_to IS NULL))
);
CREATE UNIQUE INDEX dim_shop_one_current ON dim_shop (shop_id) WHERE is_current;
CREATE TABLE fact_sales (
  sale_date date NOT NULL,
  shop_key  int  NOT NULL REFERENCES dim_shop,
  amount    int  NOT NULL
);
INSERT INTO dim_shop (shop_id, name, city, valid_from) VALUES
  (2, 'Nhà Mây',  'Đà Nẵng',   '2024-01-01'),
  (3, 'Tiệm Gốm', 'Hải Phòng', '2024-01-01');

-- Nạp fact: tra phiên bản ĐANG HIỆN HÀNH của shop tại thời điểm nạp
INSERT INTO fact_sales (sale_date, shop_key, amount)
SELECT v.sale_date::date, d.shop_key, v.amount
FROM (VALUES ('2025-06-15', 2, 100), ('2025-06-20', 2, 200), ('2025-06-10', 3, 70))
       AS v(sale_date, shop_id, amount)
JOIN dim_shop d ON d.shop_id = v.shop_id AND d.is_current;

-- 01/07: Nhà Mây chuyển ra Hà Nội — đóng phiên bản cũ, mở phiên bản mới
BEGIN;
UPDATE dim_shop SET valid_to = '2025-07-01', is_current = false
WHERE shop_id = 2 AND is_current;
INSERT INTO dim_shop (shop_id, name, city, valid_from)
VALUES (2, 'Nhà Mây', 'Hà Nội', '2025-07-01');
COMMIT;

INSERT INTO fact_sales
SELECT '2025-07-05', shop_key, 50 FROM dim_shop WHERE shop_id = 2 AND is_current;

SELECT d.city, sum(f.amount) AS doanh_thu
FROM fact_sales f JOIN dim_shop d USING (shop_key)
GROUP BY d.city ORDER BY d.city;

INSERT INTO dim_shop (shop_id, name, city, valid_from) VALUES (2, 'Nhà Mây', 'Huế', '2025-08-01');
```

→ **Phải thấy:** ba dòng `Đà Nẵng | 300`, `Hải Phòng | 70`, `Hà Nội | 50`; câu `INSERT` cuối bị chặn bởi `dim_shop_one_current` vì quên đóng phiên bản cũ. · **Ý nghĩa:** doanh thu ở đâu thì ghi cho ở đó. Partial unique index (kỹ thuật từ [Khóa và ràng buộc](./04-constraints-and-keys.md#partial-unique-index--kỹ-thuật-bạn-sẽ-dùng-hằng-tuần)) bảo đảm mỗi shop chỉ có một phiên bản hiện hành, nên job nạp dữ liệu không thể gắn fact vào hai phiên bản.

Để ý `shop_key` là **khóa thay thế của phiên bản**, còn `shop_id` là khóa nghiệp vụ, lặp lại qua các phiên bản. Một lỗi kinh điển là cho fact trỏ vào `shop_id`, và khi đó Type 2 thoái hóa thành Type 1.

**⏸️ THỰC HÀNH 6.7** — Type 6, cho câu hỏi của sếp: *"Doanh thu theo thành phố lúc bán, nhưng cho tôi thấy luôn shop đó bây giờ ở đâu."* Thêm cột `current_city` và ghi đè nó trên **mọi** phiên bản. **Đoán trước:** báo cáo theo `current_city` ra gì?

```sql
ALTER TABLE dim_shop ADD COLUMN current_city text;
UPDATE dim_shop d SET current_city = c.city
FROM dim_shop c WHERE c.shop_id = d.shop_id AND c.is_current;

SELECT d.city AS city_luc_ban, d.current_city, sum(f.amount) AS doanh_thu
FROM fact_sales f JOIN dim_shop d USING (shop_key)
GROUP BY 1, 2 ORDER BY 1;

SELECT d.current_city, sum(f.amount) AS doanh_thu
FROM fact_sales f JOIN dim_shop d USING (shop_key)
GROUP BY 1 ORDER BY 1;
```

→ **Phải thấy:** `UPDATE 3`; câu đầu ra `Đà Nẵng | Hà Nội | 300`, `Hải Phòng | Hải Phòng | 70`, `Hà Nội | Hà Nội | 50`; câu sau chỉ còn `Hải Phòng | 70` và `Hà Nội | 350`. · **Ý nghĩa:** câu sau chính là báo cáo bạn nhận được nếu dùng **Type 1** (ghi đè `city`): Đà Nẵng biến mất, 300 bán ở Đà Nẵng tháng 6 bị tính cho Hà Nội. Nếu đội Đà Nẵng có KPI theo doanh thu, họ vừa mất thưởng vì một lệnh `UPDATE`. Type 6 giữ cả hai góc nhìn trong một bảng. Type 3 là bản nghèo hơn: một cột `previous_city` trên dòng hiện tại, nhớ được đúng một lần chuyển. (Collation `en_US` xếp "Hải Phòng" trước "Hà Nội", không phải lỗi của bạn.)

> **SCD có phải chỉ cho data warehouse?** Tên gọi thì có. Ý tưởng thì không: bảng `customer_addresses` với `valid_from`/`valid_to` trong OLTP chính là Type 2. Biết tên gọi giúp bạn nói chuyện với đội data nhanh hơn mười phút.

### 6.5 Chọn mô hình nào

| Câu hỏi nghiệp vụ | Mô hình | Chi phí bạn trả |
| --- | --- | --- |
| "Khách đã đồng ý trả bao nhiêu?" | **Snapshot** trên dòng chứng từ | Vài cột chép thêm. Rẻ, nên làm mặc định cho mọi chứng từ |
| "Giá/thuế/khuyến mãi có hiệu lực ngày X?" | **Valid time**: range + `WITHOUT OVERLAPS`/`EXCLUDE` | Mỗi lần đổi là hai lệnh trong transaction; cần đối soát lỗ hổng |
| "Ai sửa gì, lúc nào?" (điều tra, tuân thủ) | **Audit log** / bảng `*_history` do trigger ghi | Bảng phình; không trả lời được "hiệu lực ngoài đời" |
| "Hôm đó hệ thống tin gì về ngày X?" | **Bitemporal** | Mọi truy vấn phải chọn hai mốc; logic ghi phức tạp nhất |
| "Báo cáo theo thuộc tính lúc xảy ra sự kiện" | **SCD Type 2** (hoặc 6) | Khóa thay thế cho phiên bản; job nạp phải tra đúng phiên bản |
| "Chỉ cần giá trị hiện tại" | **Type 1** / `UPDATE` thường | Mất lịch sử, và đó là lựa chọn có ý thức |

> **Câu chốt cả module:** **một sự thật, một chỗ, một thời điểm.** Hai bản ghi cùng nói về một sự thật ở cùng một thời điểm thì phải chuẩn hóa. Hai bản ghi nói về hai thời điểm khác nhau thì không phải dư thừa, đó là lịch sử, và lịch sử cần được mô hình hóa đàng hoàng.

---

## Bài tập

Làm trong schema `norm` (chạy lại khối ở mục 0 nếu mở phiên mới, nhưng đừng `DROP SCHEMA` nếu bài cần bảng của mục trước). Đáp số dưới đây lấy từ lần chạy thật trên seed chuẩn.

### Bài 1 — Voucher: khóa, dạng chuẩn và một bất biến khó bắt

Bảng `voucher_redemptions(order_id, voucher_code, customer_id, voucher_shop_id, discount_amount)`. Nghiệp vụ: một đơn dùng được nhiều voucher (một của shop, một của sàn); một voucher thuộc tối đa một shop (voucher sàn có `voucher_shop_id` rỗng); mỗi khách dùng mỗi mã **tối đa một lần**.

a) Viết các FD và tìm mọi khóa ứng viên.
b) Bảng vi phạm dạng chuẩn nào? Tách về BCNF.
c) ⭐ Sau khi tách, bất biến "mỗi khách dùng mỗi mã một lần" còn kiểm được bằng một `UNIQUE` không? Nếu không, sửa sao cho database canh được. Viết DDL và ba câu `INSERT` để chứng minh: một câu hợp lệ, một câu dùng lại mã, một câu khai sai khách của đơn.

<details>
<summary>Đáp án</summary>

a) Bốn FD:

```text
order_id → customer_id                        -- một đơn của một khách
voucher_code → voucher_shop_id                -- một mã thuộc tối đa một shop
order_id, voucher_code → discount_amount      -- số tiền giảm của mã trên đơn
customer_id, voucher_code → order_id          -- luật "mỗi khách dùng mỗi mã một lần"
```

`voucher_code` không nằm ở vế phải FD nào, nên nó có mặt trong mọi khóa. `{order_id, voucher_code}⁺` và `{customer_id, voucher_code}⁺` đều ra đủ 5 cột, và không cặp nào bỏ bớt được cột. Vậy có **hai** khóa ứng viên: `(order_id, voucher_code)` và `(customer_id, voucher_code)`. Thuộc tính khóa: `order_id`, `customer_id`, `voucher_code`.

b) `voucher_code → voucher_shop_id`: phụ thuộc vào **một phần** khóa, và `voucher_shop_id` không là thuộc tính khóa → vi phạm **2NF**. `order_id → customer_id`: `customer_id` là thuộc tính khóa nên 3NF tha, nhưng `order_id` không phải siêu khóa → vi phạm **BCNF**. Tách về BCNF: `orders(order_id, customer_id)`, `vouchers(voucher_code, shop_id)`, `redemptions(order_id, voucher_code, discount_amount)`. Mỗi phép tách có cột chung là khóa của một bên, nên lossless.

c) Không. `customer_id` giờ ở bảng `orders`, `voucher_code` ở `redemptions`, nên FD `customer_id, voucher_code → order_id` không còn nằm gọn trong bảng nào. Đây đúng là bài BCNF ở mục 3.4. Lời giải: quay về 3NF cho riêng chỗ này, tức chép `customer_id` vào `redemptions`, rồi trói nó bằng FK ghép.

```sql
CREATE TABLE ex_orders (
  order_id    int PRIMARY KEY,
  customer_id int NOT NULL,
  UNIQUE (order_id, customer_id)
);
CREATE TABLE ex_vouchers (voucher_code text PRIMARY KEY, shop_id int);
CREATE TABLE ex_redemptions (
  order_id        int  NOT NULL,
  customer_id     int  NOT NULL,
  voucher_code    text NOT NULL REFERENCES ex_vouchers,
  discount_amount int  NOT NULL CHECK (discount_amount > 0),
  PRIMARY KEY (order_id, voucher_code),
  UNIQUE (customer_id, voucher_code),
  FOREIGN KEY (order_id, customer_id) REFERENCES ex_orders (order_id, customer_id)
);
INSERT INTO ex_orders VALUES (1, 100), (2, 100), (3, 200);
INSERT INTO ex_vouchers VALUES ('FREESHIP', NULL), ('GOCBEP10', 1), ('NHAMAY5', 2);

INSERT INTO ex_redemptions VALUES (1, 100, 'FREESHIP', 30000), (1, 100, 'GOCBEP10', 10000);
INSERT INTO ex_redemptions VALUES (2, 100, 'FREESHIP', 30000);   -- dùng lại mã
INSERT INTO ex_redemptions VALUES (3, 100, 'NHAMAY5', 5000);     -- đơn 3 là của khách 200
```

Kết quả: `INSERT 0 2`; câu thứ hai lỗi `ex_redemptions_customer_id_voucher_code_key`; câu thứ ba lỗi `violates foreign key constraint "ex_redemptions_order_id_customer_id_fkey"`.

</details>

### Bài 2 — Dữ liệu có đang nói dối?

Trên seed, kiểm `order_items.sku_id → product_name` bằng câu kiểm FD ở mục 2 (bỏ các dòng `sku_id IS NULL`). Kết quả là gì? Có nên khai báo FD này trong thiết kế, ví dụ bằng cách bỏ cột `product_name` và JOIN sang `products`?

<details>
<summary>Đáp án</summary>

```sql
SELECT count(*) AS sku_co_nhieu_ten FROM (
  SELECT sku_id FROM public.order_items WHERE sku_id IS NOT NULL
  GROUP BY sku_id HAVING count(DISTINCT product_name) > 1
) t;
```

Ra `0`: dữ liệu không phản bác FD. Nhưng **không** được khai báo nó. `product_name` là snapshot: ngày shop đổi tên sản phẩm, đơn mới mang tên mới, đơn cũ giữ tên cũ, và FD sẽ bị phá **một cách đúng đắn**. Seed ra 0 chỉ vì chưa ai từng đổi tên sản phẩm. Bỏ cột và JOIN sang `products` sẽ tái hiện bug "hóa đơn tự đổi" của mục 6.1, lần này với tên hàng.

</details>

### Bài 3 ⭐ — Hóa đơn có khớp giá niêm yết không?

Ghi lịch sử giá của SKU 139 vào `sku_prices` (bảng của mục 6.2): **3.100.000** từ 01/01/2024 đến trước 01/09/2024, **3.329.000** từ 01/09/2024 trở đi. Viết truy vấn liệt kê mọi dòng đơn của SKU 139 có `unit_price` **khác** giá niêm yết tại `placed_at`. Có bao nhiêu dòng? Đó có phải bug không?

<details>
<summary>Đáp án</summary>

```sql
INSERT INTO sku_prices VALUES
  (139, '[2024-01-01 00:00+07, 2024-09-01 00:00+07)', 3100000),
  (139, '[2024-09-01 00:00+07,)',                     3329000);

SELECT o.order_number, o.placed_at::date AS ngay, oi.unit_price, p.price AS gia_niem_yet
FROM public.order_items oi
JOIN public.orders o ON o.id = oi.order_id
LEFT JOIN sku_prices p ON p.sku_id = oi.sku_id AND p.valid_during @> o.placed_at
WHERE oi.sku_id = 139 AND oi.unit_price IS DISTINCT FROM p.price
ORDER BY o.placed_at;
```

Ra **4** dòng: `ORD-00127665` (2024-04-08), `ORD-00137065` (2024-06-09), `ORD-00201065` (2024-08-02), `ORD-00063665` (2024-08-11), đều `3329000.00` so với `3100000.00`. `LEFT JOIN` + `IS DISTINCT FROM` để bắt cả dòng đơn rơi vào lỗ hổng giá (khi đó `p.price` là `NULL`).

Bug hay không tùy nghiệp vụ: chênh lệch có thể là giảm giá, giá flash sale, hoặc seed đơn giản chưa từng có lịch sử giá (ở đây là lý do thật: seed đặt `unit_price` bằng giá hiện tại). Đây là câu đối soát giữa **snapshot** và **valid time**, và đội tài chính rất thích nó.

</details>

### Bài 4 ⭐ — Thêm một lần đổi giá bitemporal

Tiếp tục `sku_prices_bt` của mục 6.3. Ngày **05/08 lúc 09:00**, shop báo: từ **10/08**, giá SKU 7 là **170.000**. Viết transaction ghi nhận điều này đúng kiểu bitemporal, rồi trả lời:

a) Bảng có bao nhiêu dòng?
b) Theo hiểu biết hiện tại, giá trưa 12/08?
c) Trưa 04/08, hệ thống tin giá trưa 12/08 là bao nhiêu?
d) Theo hiểu biết hiện tại, giá trưa 08/08?

<details>
<summary>Đáp án</summary>

```sql
BEGIN;
UPDATE sku_prices_bt
SET recorded_during = tstzrange(lower(recorded_during), '2025-08-05 09:00+07')
WHERE sku_id = 7 AND upper_inf(recorded_during)
  AND valid_during @> timestamptz '2025-08-10 00:00+07';
INSERT INTO sku_prices_bt VALUES
  (7, '[2025-08-01 00:00+07, 2025-08-10 00:00+07)', '[2025-08-05 09:00+07,)', 180000),
  (7, '[2025-08-10 00:00+07,)',                     '[2025-08-05 09:00+07,)', 170000);
COMMIT;
```

a) **6** dòng (4 cũ + 2 mới; một dòng cũ chỉ bị đóng `recorded_during`). b) `170000.00`. c) `180000.00`: lúc đó chưa ai biết về giá mới. d) `180000.00`: giá mới chưa có hiệu lực.

Nếu bạn quên bước `UPDATE` và chỉ `INSERT` dòng 170.000, exclusion constraint chặn với `23P01`, vì dòng 180.000 `[01/08, ∞)` đang mở cả hai trục.

</details>

### Bài 5 — SCD Type 2 lần thứ hai

Tiếp tục `dim_shop` của mục 6.4. Tiệm Gốm (shop 3) chuyển từ Hải Phòng vào **Đà Nẵng** ngày **03/07/2025**, và có một giao dịch **40** ngày 10/07/2025. Ghi nhận bằng Type 2 (nhớ cập nhật cả `current_city` của Type 6), rồi chạy lại báo cáo doanh thu theo `city` và theo `current_city`.

<details>
<summary>Đáp án</summary>

```sql
BEGIN;
UPDATE dim_shop SET valid_to = '2025-07-03', is_current = false
WHERE shop_id = 3 AND is_current;
INSERT INTO dim_shop (shop_id, name, city, valid_from) VALUES (3, 'Tiệm Gốm', 'Đà Nẵng', '2025-07-03');
UPDATE dim_shop SET current_city = 'Đà Nẵng' WHERE shop_id = 3;
COMMIT;
INSERT INTO fact_sales SELECT '2025-07-10', shop_key, 40 FROM dim_shop WHERE shop_id = 3 AND is_current;
```

Theo `city`: `Đà Nẵng | 340`, `Hải Phòng | 70`, `Hà Nội | 50`. Theo `current_city`: `Đà Nẵng | 110`, `Hà Nội | 350`. Đà Nẵng có 340 "lúc bán" (300 của Nhà Mây hồi tháng 6 + 40 của Tiệm Gốm) nhưng chỉ 110 nếu tính theo shop **đang** ở Đà Nẵng (70 + 40 của Tiệm Gốm). Hai con số đều đúng, chỉ là trả lời hai câu hỏi khác nhau.

</details>

### Bài 6 — Chọn mô hình thời gian

Với mỗi yêu cầu, chọn: snapshot, valid time, audit log, bitemporal, SCD Type 1, SCD Type 2.

a) Hiển thị địa chỉ giao hàng trên đơn đã giao năm ngoái.
b) Lên lịch trước chương trình phí vận chuyển 0đ cho tháng 12.
c) Thanh tra thuế hỏi: "Hóa đơn ngày 15/3 tính thuế suất bao nhiêu, và lúc đó các anh có biết thuế suất đã đổi từ 1/3 chưa?"
d) Báo cáo doanh thu theo hạng thành viên (Bạc/Vàng/Kim cương) **lúc mua hàng**.
e) Sửa lỗi chính tả trong tên hiển thị của danh mục.
f) Bộ phận an ninh muốn biết ai đã đổi email của tài khoản X, lúc nào.

<details>
<summary>Đáp án</summary>

a) Snapshot. b) Valid time (khoảng hiệu lực trong tương lai, `WITHOUT OVERLAPS`). c) Bitemporal: hai trục "thuế suất hiệu lực từ 1/3" và "hệ thống ghi nhận lúc nào". d) SCD Type 2 cho chiều khách hàng (hoặc snapshot hạng thành viên lên đơn, nếu chỉ báo cáo theo đơn). e) SCD Type 1. f) Audit log: câu hỏi là "ai sửa", không phải "đúng ngoài đời khi nào".

</details>

---

## Tự đánh giá

- [ ] Kể được ba anomaly và tạo lại được cả ba trên một bảng phẳng mà không xem bài
- [ ] Viết được FD của một bảng mới từ lời mô tả nghiệp vụ, và tính bao đóng để tìm **mọi** khóa ứng viên
- [ ] Giải thích được vì sao "câu kiểm FD trả 0 dòng" không phải bằng chứng, với ví dụ `reviews` của seed
- [ ] Đọc thuộc "về khóa, cả khóa, không gì ngoài khóa" và gắn được mỗi vế với 1NF/2NF/3NF
- [ ] Chỉ ra được một phép tách sinh dòng ma, và quy tắc cột chung phải là khóa của một bên
- [ ] Giải thích được vì sao BCNF có thể làm mất một ràng buộc, và dùng FK ghép để giữ ràng buộc đó
- [ ] Trả lời được ba câu hỏi hợp đồng trước khi phi chuẩn hóa một cột, và viết được câu đối soát
- [ ] Nhìn một PR có `target_type/target_id`, `attr/value` hoặc `kind` + mười cột nullable, nói được nó sẽ hỏng thế nào và đề xuất bản sửa
- [ ] Phân biệt được snapshot, valid time và transaction time bằng ví dụ giá trên sàn
- [ ] Viết được bảng giá có `WITHOUT OVERLAPS` (hoặc `EXCLUDE`), giao dịch đổi giá, và câu tìm lỗ hổng
- [ ] Trả lời được Q1/Q2/Q3 của mục 6.3 và giải thích vì sao cả ba đều đúng
- [ ] Giải thích được vì sao fact phải trỏ vào `shop_key` chứ không phải `shop_id` trong SCD Type 2

Dọn dẹp khi xong: `DROP SCHEMA norm CASCADE;`. Extension `btree_gist` ở `public` có thể giữ lại.

---

**Tiếp theo:** nếu bạn đi theo thứ tự lý thuyết của track, sang [Workshop thiết kế schema cho dự án](./05-schema-design-workshop.md) để dùng những công cụ này cho bốn quyết định khó của chính dự án. Nếu đã làm workshop, chứng minh bạn tự thiết kế được ở [Capstone thiết kế](./capstones/). [Capstone đặt phòng](./capstones/01-booking.md) dùng lại gần như toàn bộ mục 6.2, còn [Capstone sổ cái kép](./capstones/02-ledger.md) là nơi tư duy "không sửa, chỉ ghi thêm" của mục 6.3 trở thành luật.

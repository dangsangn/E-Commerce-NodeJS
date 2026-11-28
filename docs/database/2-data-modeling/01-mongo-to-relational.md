# 01 — Mental model: từ MongoDB sang PostgreSQL

> Doc này **không có SQL**. Cố ý.
>
> Lỗi phổ biến nhất của người chuyển từ Mongo sang Postgres không phải sai syntax — mà là **giữ nguyên cách nghĩ document rồi viết bằng SQL**. Kết quả: một cơ sở dữ liệu quan hệ dùng như kho JSON, mất hết ưu điểm của Postgres mà vẫn phải trả giá về độ cứng của nó. Tệ hơn cả hai lựa chọn ban đầu.
>
> Đọc doc này xong bạn sẽ trả lời được: *"Với field này, tôi nên tách bảng, nhúng cột, hay để jsonb?"* — và giải thích được **vì sao**.

---

## Mục lục

1. [Khác biệt gốc: ai chịu trách nhiệm về hình dạng dữ liệu](#1-khác-biệt-gốc-ai-chịu-trách-nhiệm-về-hình-dạng-dữ-liệu)
2. [Mental model: tủ tài liệu vs bảng kế toán](#2-mental-model-tủ-tài-liệu-vs-bảng-kế-toán)
3. [Bốn hệ quả bạn sẽ cảm nhận ngay](#3-bốn-hệ-quả-bạn-sẽ-cảm-nhận-ngay)
4. [Chuẩn hóa — thứ Mongo dạy bạn tránh, Postgres dạy bạn dùng](#4-chuẩn-hóa--thứ-mongo-dạy-bạn-tránh-postgres-dạy-bạn-dùng)
5. [Khung 5 câu hỏi: tách bảng / nhúng cột / jsonb](#5-khung-5-câu-hỏi-tách-bảng--nhúng-cột--jsonb)
6. [Áp khung vào 12 collection của dự án](#6-áp-khung-vào-12-collection-của-dự-án)
7. [Khi nào MongoDB vẫn là lựa chọn đúng hơn](#7-khi-nào-mongodb-vẫn-là-lựa-chọn-đúng-hơn)
8. [Trade-offs](#8-trade-offs)
9. [Bài tập](#9-bài-tập)

---

## 1. Khác biệt gốc: ai chịu trách nhiệm về hình dạng dữ liệu

Đây là **câu duy nhất** bạn cần nhớ từ doc này:

> **MongoDB:** application chịu trách nhiệm về hình dạng dữ liệu.
> **PostgreSQL:** database chịu trách nhiệm về hình dạng dữ liệu.

Mọi khác biệt khác đều là hệ quả của câu trên.

### Chứng minh bằng chính code của dự án

Nhìn [`skuSchema`](../../../src/features/product/model/sku.model.ts#L7-L33). Field `sku_product_id` khai báo `ref: 'Product'`. Câu hỏi: nếu bạn xóa cái `Product` đó đi, MongoDB có làm gì không?

**Không. Tuyệt đối không gì cả.** `ref` trong Mongoose là metadata cho hàm `populate()` ở tầng application. MongoDB server không biết nó tồn tại. Bạn có một SKU trỏ vào product không còn tồn tại — gọi là **orphan record** — và không ai báo cho bạn biết. Bug này thường chỉ lộ ra 6 tháng sau, khi trang chi tiết sản phẩm trả về `null` và crash ở tầng UI.

Postgres với `FOREIGN KEY` thì khác: hoặc nó **chặn** bạn xóa product, hoặc nó **xóa cascade** các SKU con, hoặc nó **set null** — tùy bạn khai báo. Nhưng nó **không bao giờ** để dữ liệu ở trạng thái mâu thuẫn. Đó không phải tính năng phụ, đó là lý do tồn tại của loại DB này.

Tương tự, `required: true` trong Mongoose là validation **của Mongoose**. Nếu bạn insert bằng `mongosh`, bằng script khác, bằng một service khác không dùng Mongoose — validation đó không chạy. `NOT NULL` trong Postgres thì áp dụng cho mọi đường vào, kể cả bạn cố tình.

### Vì sao điều này quan trọng hơn bạn nghĩ

Vì **số lượng đường vào dữ liệu luôn tăng theo thời gian**. Hôm nay chỉ có API Node.js. Sáu tháng sau có: script migration, cron job, admin dashboard, một service Python làm báo cáo, một bạn intern chạy `updateMany` bằng tay lúc 2 giờ sáng để "sửa nhanh data".

Validation ở tầng application bảo vệ được **một** đường vào. Constraint ở tầng database bảo vệ **tất cả**. Đó là lý do các hệ thống có dữ liệu tài chính — và đơn hàng là dữ liệu tài chính — gần như luôn đặt ràng buộc ở DB.

---

## 2. Mental model: tủ tài liệu vs bảng kế toán

### MongoDB là một tủ đựng hồ sơ

Mỗi document là một **tập hồ sơ** trong ngăn tủ. Muốn biết mọi thứ về một đơn hàng? Rút một tập ra, mọi thứ ở trong đó: thông tin khách, danh sách món, địa chỉ giao, giá. Một lần với tới, có đủ.

Đúng như [`orderSchema`](../../../src/features/order/model/index.ts#L15-L92) đang làm.

Điểm mạnh: **đọc theo hồ sơ cực nhanh**. Điểm yếu: câu hỏi *"tổng doanh thu tháng này theo từng shop"* buộc bạn mở **từng tập hồ sơ, đọc từng dòng, tự cộng lại**.

### PostgreSQL là một hệ thống sổ kế toán

Không có "tập hồ sơ". Có **các quyển sổ chuyên biệt**: sổ khách hàng, sổ đơn hàng, sổ chi tiết đơn, sổ sản phẩm. Mỗi sự thật được ghi **đúng một lần, ở đúng một quyển**. Các quyển liên kết với nhau bằng số tham chiếu.

Điểm mạnh: câu hỏi *"doanh thu tháng theo shop"* là một phép cộng trên **một** quyển sổ chi tiết. Sửa tên khách hàng: sửa **một** dòng ở sổ khách, mọi báo cáo tự đúng theo. Điểm yếu: xem một đơn hàng đầy đủ cần **mở nhiều quyển và ghép lại** — đó chính là `JOIN`.

### Điểm chốt của analogy

> MongoDB tối ưu cho **"cho tôi xem đối tượng này"**.
> PostgreSQL tối ưu cho **"trả lời câu hỏi này trên toàn bộ dữ liệu"**.

Một e-commerce cần **cả hai**. Trang chi tiết sản phẩm là câu hỏi loại 1. Báo cáo doanh thu, tồn kho, top sản phẩm bán chạy, tỷ lệ hủy đơn theo shop — tất cả là loại 2. Và loại 2 là loại mà business sẽ hỏi bạn ngày càng nhiều khi hệ thống lớn lên.

Postgres làm loại 1 **đủ nhanh** (JOIN trên index rất rẻ). Mongo làm loại 2 **rất đau** (aggregation pipeline dài, khó tối ưu, khó đọc). Đây là lý do thực tế mà nhiều dự án e-commerce chọn Postgres — không phải vì "SQL xịn hơn", mà vì đường cong độ đau về sau khác nhau.

---

## 3. Bốn hệ quả bạn sẽ cảm nhận ngay

### 3.1. Bạn phải thiết kế trước khi viết

Với Mongoose, bạn thêm một field bằng cách... thêm một field. Document cũ không có field đó, code xử lý `undefined`, xong.

Với Postgres, thêm cột là một lệnh `ALTER TABLE`, và bạn buộc phải trả lời ngay: *cột này kiểu gì? cho phép NULL không? nếu không thì hàng cũ điền giá trị gì?*

Nghe như thêm việc. Thực chất là **buộc bạn nghĩ trước những câu mà kiểu gì bạn cũng phải nghĩ** — chỉ khác là nghĩ lúc thiết kế (rẻ) thay vì lúc gặp bug production (đắt).

### 3.2. Bạn có transaction thật, dùng thoải mái

MongoDB có transaction từ 4.0, nhưng cần replica set (chính vì thế [`docker-compose.yml`](../../../docker-compose.yml) của dự án phải cấu hình `--replSet rs0` với cái healthcheck phức tạp kia). Và transaction Mongo có chi phí không nhỏ, nên thường bị dùng dè dặt.

Postgres sinh ra với transaction là mặc định. `BEGIN ... COMMIT` là chuyện thường ngày, không phải tính năng nâng cao. Điều này thay đổi hẳn cách bạn viết luồng checkout: *trừ tồn kho + tạo đơn + ghi nhận discount + xóa giỏ* trở thành một khối nguyên tử, hoặc thành công hết, hoặc không gì xảy ra. Module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) đào sâu chuyện này.

### 3.3. `NULL` là một khái niệm bạn phải học lại

Trong JavaScript, `undefined` và `null` khác nhau nhưng đều "falsy", bạn xử lý bằng `if`.

Trong SQL, `NULL` nghĩa là **"không biết"**, và nó lan truyền qua mọi phép toán:

- `NULL = NULL` → **không phải `true`**, mà là `NULL` (vì "không biết" có bằng "không biết" thì... không biết)
- `5 + NULL` → `NULL`
- `WHERE price > 100` **bỏ qua** mọi hàng có `price IS NULL`
- `COUNT(*)` đếm mọi hàng, nhưng `COUNT(price)` **bỏ qua** hàng `price IS NULL`

Đây là nguồn bug số một của người mới. Quy tắc sống còn: **so sánh NULL bằng `IS NULL` / `IS NOT NULL`, không bao giờ bằng `=`**.

Và hệ quả thiết kế: mỗi cột cho phép `NULL` là một trạng thái nữa mà code phải xử lý. Hãy mặc định `NOT NULL`, chỉ mở `NULL` khi *"không biết"* thật sự là một trạng thái nghiệp vụ hợp lệ. Ví dụ: `deletedAt IS NULL` = chưa xóa — đây là dùng `NULL` đúng, vì nó biểu diễn "sự kiện chưa xảy ra".

### 3.4. Không còn "field tự do", nhưng có `jsonb` khi thật cần

[`product_attributes: Schema.Types.Mixed`](../../../src/features/product/model/index.ts#L76-L79) là kiểu tự do — nhét gì vào cũng được.

Postgres có `jsonb` làm đúng việc đó, **và còn tốt hơn Mongo ở một điểm**: bạn index được vào bên trong nó bằng GIN index, query bằng toán tử chuyên dụng. Nhưng `jsonb` là **công cụ có chủ đích**, không phải chỗ trốn việc thiết kế. Module [JSONB và full-text](../8-specialized/01-jsonb-and-fulltext.md) nói rõ ranh giới.

---

## 4. Chuẩn hóa — thứ Mongo dạy bạn tránh, Postgres dạy bạn dùng

### Chuẩn hóa là gì, nói bằng tiếng người

> **Mỗi sự thật được lưu đúng một lần, ở đúng một chỗ.**

Hết. Ba dạng chuẩn 1NF/2NF/3NF trong sách giáo khoa chỉ là cách nói chính xác hóa câu trên.

### Vì sao nó tồn tại: bài toán trong chính dự án này

Xem [`cartProductSchema`](../../../src/features/cart/model/index.ts#L13-L45):

```ts
price:    { type: Number, required: true },
name:     { type: String, required: true },
thumb:    { type: String, required: true },
```

Giỏ hàng đang **copy** tên, giá, ảnh của sản phẩm vào trong nó. Bây giờ shop đổi tên sản phẩm từ *"Áo thun basic"* thành *"Áo thun basic 2024"*. Chuyện gì xảy ra với 5.000 giỏ hàng đang chứa sản phẩm đó?

Chúng vẫn hiện tên cũ. Vĩnh viễn. Đó là **update anomaly** — kinh điển.

Chuẩn hóa giải quyết bằng cách: giỏ hàng chỉ giữ `sku_id` và `quantity`. Tên, giá, ảnh **luôn đọc từ bảng gốc** khi hiển thị. Đổi tên một chỗ, 5.000 giỏ hàng đúng ngay.

### Nhưng — và đây là chỗ nhiều người hiểu sai

Với **đơn hàng** thì việc copy lại **đúng**.

[`order_products`](../../../src/features/order/model/index.ts#L75-L79) copy giá và tên sản phẩm — và nó **phải** làm vậy. Nếu đơn hàng chỉ giữ `sku_id` rồi đọc giá từ bảng SKU, thì khi shop tăng giá vào tuần sau, hóa đơn của khách **tự đổi số**. Kế toán sẽ không tha cho bạn.

> **Nguyên tắc:** giỏ hàng là **tham chiếu** đến hiện tại → chuẩn hóa. Đơn hàng là **bản ghi lịch sử** của quá khứ → sao chép có chủ đích.

Việc sao chép có chủ đích này có tên gọi: **snapshot** (hoặc *point-in-time copy*). Nó **không phải** vi phạm chuẩn hóa, vì `order_items.unit_price` và `skus.price` là **hai sự thật khác nhau**: một là "giá đã bán", một là "giá đang bán". Chúng chỉ tình cờ giống nhau vào thời điểm đặt hàng.

Nhận ra được sự phân biệt này là dấu hiệu bạn đã hiểu chuẩn hóa, chứ không chỉ học thuộc nó.

### Chuẩn hóa quá mức cũng là lỗi

Tách `usr_sex` thành bảng `genders(id, name)` với 3 dòng? Về lý thuyết là "chuẩn hơn". Thực tế: bạn thêm một JOIN vào mọi query user để tiết kiệm vài byte, và mỗi lần đọc code phải nhớ thêm một bảng. Không đáng.

Ranh giới thực dụng: **tách bảng khi giá trị có vòng đời riêng** (được thêm/sửa/xóa độc lập, có thuộc tính riêng, cần phân trang, cần query ngược). Đừng tách khi nó chỉ là một nhãn cố định.

---

## 5. Khung 5 câu hỏi: tách bảng / nhúng cột / jsonb

Đây là phần bạn nên in ra dán màn hình. Với **mỗi field** trong schema Mongo, hỏi 5 câu theo thứ tự:

```
┌─────────────────────────────────────────────────────────────┐
│ Q1. Nó là một tập hợp có thể lớn dần vô hạn?               │
│     → CÓ  ⇒ TÁCH BẢNG. Dừng, không cần hỏi tiếp.           │
├─────────────────────────────────────────────────────────────┤
│ Q2. Tôi có bao giờ cần query/filter/sort/JOIN theo nó?     │
│     → CÓ  ⇒ CỘT RIÊNG (hoặc bảng riêng nếu là tập hợp)     │
├─────────────────────────────────────────────────────────────┤
│ Q3. Nó có ràng buộc nghiệp vụ cần DB bảo vệ?               │
│     (unique, FK, khoảng giá trị, tổng phải khớp)            │
│     → CÓ  ⇒ CỘT RIÊNG. jsonb không ràng buộc được tử tế.   │
├─────────────────────────────────────────────────────────────┤
│ Q4. Cấu trúc của nó khác nhau tùy từng hàng?               │
│     → CÓ  ⇒ ứng viên cho JSONB                             │
├─────────────────────────────────────────────────────────────┤
│ Q5. Nó là bản ghi bất biến của quá khứ?                    │
│     → CÓ  ⇒ SNAPSHOT: cột riêng cho phần cần query,        │
│              jsonb cho phần chỉ để hiển thị lại            │
└─────────────────────────────────────────────────────────────┘
```

### Vì sao Q1 đứng đầu và có quyền dừng sớm

Vì mảng lớn dần vô hạn phá hệ thống theo **cả ba** hướng cùng lúc, và không có cách nào chữa mà không tách bảng:

1. **Kích thước hàng.** Postgres lưu hàng trong page 8KB. Hàng quá to bị đẩy sang vùng lưu ngoài (TOAST), mỗi lần đọc thành hai lần I/O.
2. **Chi phí ghi.** Postgres dùng MVCC: `UPDATE` **không sửa chỗ cũ**, nó **ghi cả một bản hàng mới**. Thêm 1 phần tử vào mảng 10.000 phần tử = viết lại toàn bộ 10.000 phần tử. Mongo cũng có vấn đề tương tự nhưng Postgres nặng hơn.
3. **Concurrency.** Hai request cùng thêm phần tử vào mảng của **cùng một hàng** → hàng đó bị lock → xếp hàng chờ nhau. Với bảng riêng, hai `INSERT` vào hai hàng khác nhau **không đụng nhau**.

Ví dụ sống trong dự án: [`discount_users_used`](../../../src/features/discount/models/index.ts#L46-L49). Mã giảm giá của một campaign lớn có 50.000 người dùng. Người thứ 50.001 áp mã → phải ghi lại mảng 50.000 phần tử, trong khi 200 người khác cũng đang áp mã cùng lúc. Đây không phải vấn đề lý thuyết, đây là kiểu bug làm sập flash sale.

Đó là lý do Q1 có quyền dừng khung quyết định.

### Vì sao Q3 quan trọng mà ít ai nhớ

Bạn **không thể** đặt `FOREIGN KEY` vào một khóa bên trong `jsonb`. Không thể đặt `UNIQUE` xuyên qua các phần tử của một mảng jsonb một cách sạch sẽ. `CHECK` trên jsonb thì viết được nhưng dài dòng và dễ sai.

Nghĩa là: mỗi field bạn nhét vào jsonb là một field bạn **tự nguyện từ bỏ sự bảo vệ của database**. Đôi khi đáng. Nhưng phải là quyết định có ý thức, không phải vì tiện.

---

## 6. Áp khung vào 12 collection của dự án

Đây là kết quả áp khung. **Đọc cột "Vì sao" chứ đừng chỉ đọc cột kết luận** — cột "Vì sao" mới là thứ bạn mang sang được dự án khác.

### Nhóm A — Chuyển gần như 1:1 (dễ, làm trước)

| Collection Mongo | Bảng Postgres | Ghi chú thiết kế |
| --- | --- | --- |
| `Users` | `users` | `usr_roles[]` (M:N) → tách bảng nối `user_roles`. Q1: một user có thể có nhiều role, và ta cần query ngược "ai có role admin" |
| `Shops` | `shops` | Gần như y nguyên. 1 shop ↔ 1 owner |
| `Resources` | `resources` | Y nguyên |
| `ApiKeys` | `api_keys` | `permissions: [String]` → tách `api_key_permissions` hoặc dùng `text[]`. Xem module [Kiểu dữ liệu](03-data-types.md) để cân |
| `KeyTokens` | `key_tokens` | `refreshTokensUsed: Array` → **tách bảng** `key_token_used_refresh_tokens`. Q1: mảng này chỉ lớn dần, không bao giờ nhỏ lại |
| `Comments` | `comments` | Cây tự tham chiếu. FK `parent_id` trỏ về chính bảng — Postgres làm việc này tự nhiên hơn Mongo nhiều (module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md) có `WITH RECURSIVE`) |

### Nhóm B — Cần suy nghĩ (phần thịt của bài học)

| Collection | Vấn đề | Hướng xử lý |
| --- | --- | --- |
| `Products` | [`product_variations[]`](../../../src/features/product/model/index.ts#L105-L112) là mảng nhúng có giới hạn 3 phần tử, mỗi phần tử có `options[]` bên trong | Q1: **có giới hạn** (max 3) nên không vô hạn. Nhưng Q2: ta cần filter "sản phẩm có màu Đỏ" → **tách 2 bảng**: `product_variations` (trục) + `product_variation_options` (giá trị). Đổi lại được filter theo option — thứ hiện tại không làm được |
| `Products` | `product_attributes: Mixed` — mỗi loại sản phẩm có thuộc tính khác nhau | Q4: **đúng là jsonb**. Đây là ca dùng jsonb đẹp nhất trong dự án. Xem module [JSONB và full-text](../8-specialized/01-jsonb-and-fulltext.md) |
| `Products` | 3 collection song song `Products`/`Clothes`/`Electronics` | Đây là *table inheritance* làm nửa vời. Postgres có 3 cách: single-table + jsonb, class-table-inheritance, hoặc partitioning. Module [Workshop thiết kế schema](05-schema-design-workshop.md) so sánh |
| `Skus` | [`sku_tier_idx: [Number]`](../../../src/features/product/model/sku.model.ts#L19) — toạ độ trong matrix biến thể, có unique index trên nó | `integer[]` giữ được, unique index trên array cũng chạy. Nhưng có cách sạch hơn: bảng `sku_options` nối SKU với từng option. Module [Workshop thiết kế schema](05-schema-design-workshop.md) cho bạn tự cân |
| `Inventories` | [`inven_reservation: Array`](../../../src/features/inventory/models/index.ts#L13) | Q1: **vô hạn** ⇒ tách bảng `inventory_reservations`. Đây là bảng quan trọng nhất cho module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) (chống oversell) |
| `Carts` | [`cart_products[]`](../../../src/features/cart/model/index.ts#L56-L60) nhúng, có copy `name`/`price`/`thumb` | Q1 + chuẩn hóa ⇒ tách `cart_items`, **bỏ** các field copy. Giỏ hàng đọc giá hiện tại qua JOIN |
| `Orders` | `order_products: Array`, `order_checkout: Object`, `order_shipping: Object`, `order_payment: Object` | Q5: snapshot. Nhưng tách theo mức độ cần query: `order_items` (bảng thật, cần báo cáo), tiền → **cột `numeric`** (cần cộng), địa chỉ → jsonb hoặc bảng `order_shipping_addresses` |
| `Discounts` | `discount_users_used[]`, `discount_product_ids[]` | Q1 ⇒ tách `discount_redemptions` + `discount_products`. `discount_value: Mixed` ⇒ `numeric` + `CHECK` theo `discount_type` |
| `Roles` | [`rol_grants[]`](../../../src/features/rbac/models/role.model.ts#L37-L43) nhúng resource/actions/attributes | Q1 + Q2 (cần query "role nào có quyền X") ⇒ tách `role_grants` với FK về `resources`. Bonus: FK sẽ chặn được typo tên resource — hiện tại `resource` chỉ là string tự do |

### Sơ đồ đích (khoảng 20 bảng)

```
users ──┬─< user_roles >── roles ──< role_grants >── resources
        │
        ├──< key_tokens ──< key_token_used_tokens
        │
        ├──1 carts ──< cart_items >── skus
        │
        ├──< orders ──┬──< order_items      (snapshot giá + tên)
        │             ├──< order_discounts  (mã đã áp)
        │             └──1 order_shipments  (địa chỉ, tracking)
        │
        ├──< comments (self-ref: parent_id)
        │
        └──1 shops ──< products ──┬──< product_images
                                  ├──< product_variations ──< product_variation_options
                                  ├──< skus ──┬──< sku_options
                                  │           └──1 inventories ──< inventory_reservations
                                  └──< discounts >── discount_products
                                          └──< discount_redemptions

Ký hiệu:  ──<  = một-nhiều      >──<  = nhiều-nhiều (qua bảng nối)     ──1  = một-một
```

Từ 12 collection thành ~20 bảng. Nghe như phức tạp hơn. Thực tế: **mỗi bảng đơn giản hơn nhiều**, và mỗi ràng buộc nghiệp vụ giờ có một chỗ rõ ràng để đặt.

---

## 7. Khi nào MongoDB vẫn là lựa chọn đúng hơn

Tôi sẽ không bán cho bạn ý tưởng "Postgres luôn thắng". Một kỹ sư giỏi biết công cụ mình đang không dùng mạnh ở đâu — và biết điều đó giúp bạn nhận ra khi nào mình đang chọn sai.

**Mongo tốt hơn khi:**

| Tình huống | Vì sao |
| --- | --- |
| Hình dạng dữ liệu thật sự không biết trước | Event log, dữ liệu crawl từ nhiều nguồn, tích hợp API bên thứ ba mà mỗi partner trả một shape khác. Ở đây "schema linh hoạt" là **yêu cầu**, không phải sự lười |
| Access pattern gần như chỉ "đọc cả đối tượng theo id" | CMS, catalog chỉ để hiển thị, cache tầng đọc. Không JOIN, không báo cáo phức tạp |
| Cần scale ghi theo chiều ngang, sớm | Sharding của Mongo là tính năng first-class. Postgres cần Citus hoặc tự làm — phức tạp hơn nhiều |
| Prototype cần đi cực nhanh, schema đổi hằng ngày | Không phải migration nào cũng đáng viết khi sản phẩm còn chưa biết mình là gì |
| Dữ liệu tự nhiên là cây/tài liệu lồng nhau sâu và luôn đọc cả cục | Cấu hình, template, nội dung soạn thảo dạng block |

**Thực tế thường gặp nhất: dùng cả hai.** Postgres cho dữ liệu giao dịch (đơn hàng, tồn kho, tiền — nơi tính đúng đắn là bắt buộc), Mongo hoặc Elasticsearch cho tầng đọc/tìm kiếm. Dự án này đã đi hướng đó với Elasticsearch (xem [thiết kế kiến trúc Elasticsearch](../../15.%20elasticsearch-architecture-design.md), [hướng dẫn triển khai Elasticsearch](../../16.%20elasticsearch-implementation-guide.md)).

**Câu hỏi đúng không phải "cái nào tốt hơn"** mà là: *"dữ liệu này, nếu sai một chút, có ai mất tiền không?"* Nếu có → Postgres. Nếu không → chọn theo access pattern.

---

## 8. Trade-offs

| Bạn nhận được (Postgres) | Bạn phải trả |
| --- | --- |
| DB bảo vệ tính đúng đắn dữ liệu ở **mọi** đường vào | Mất tự do thay đổi shape nhanh; mỗi thay đổi là một migration phải viết và review |
| JOIN và aggregate mạnh, optimizer tự chọn thuật toán | Phải học đọc `EXPLAIN` khi query chậm — Mongo ít ai phải học `explain()` sâu như vậy |
| Transaction ACID mặc định, rẻ, dùng thoải mái | Phải hiểu isolation level và lock, nếu không sẽ gặp deadlock (module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md)) |
| Không trùng lặp dữ liệu ⇒ update một chỗ là đúng mọi chỗ | Đọc một đối tượng đầy đủ cần JOIN nhiều bảng; dễ viết ra N+1 query nếu dùng ORM cẩu thả (module [Vận hành và tuning](../6-operations/02-ops-and-tuning.md)) |
| `numeric` chính xác tuyệt đối cho tiền | Chậm hơn số nguyên/float một chút — không đáng kể so với việc lệch tiền |
| Ecosystem cực giàu: PostGIS, full-text, pg_trgm, TimescaleDB, pgvector | Nhiều extension = nhiều thứ phải biết vận hành |
| Scale đọc dễ (read replica) | Scale ghi khó hơn Mongo; sharding không có sẵn |

**Trade-off cốt lõi, nói một câu:** bạn đổi **tốc độ thay đổi ở giai đoạn đầu** để lấy **sự an toàn và khả năng truy vấn ở giai đoạn sau**. Với e-commerce — nơi dữ liệu là tiền và câu hỏi business ngày càng nhiều — đây gần như luôn là cái đổi có lời.

---

## 9. Bài tập

Chưa gõ SQL. Bài tập của doc này là **bài tập tư duy** — và nó quan trọng hơn bài tập gõ lệnh.

### Bài 1 — Áp khung 5 câu hỏi (làm bằng giấy hoặc file markdown)

Mở [`src/features/discount/models/index.ts`](../../../src/features/discount/models/index.ts). Với **từng** field trong `DiscountSchema` (có 15 field), viết một dòng:

```
<tên field> → [CỘT | BẢNG RIÊNG | JSONB] — vì Q<số>: <lý do một câu>
```

Ba field bạn phải trả lời được thuyết phục:
- `discount_value: Mixed` — vì sao Mongo phải để `Mixed`, và Postgres nên làm gì? (gợi ý: nghĩ về `discount_type` là `'fixed_amount'` hay `'percentage'` — hai loại này có **miền giá trị hợp lệ khác nhau**)
- `discount_users_used: Array` — bạn đã biết đáp án, nhưng hãy viết ra **ba** hệ quả nếu để nguyên mảng
- `discount_uses_count: Number` — đây là **dữ liệu dẫn xuất** (đếm được từ bảng redemptions). Giữ hay bỏ? Hãy tự lập luận cả hai phía trước khi chọn

<details><summary>Đáp án</summary>

| Field | Vị trí và lý do |
| --- | --- |
| `discount_name`, `discount_description` | Cột văn bản vì là thông tin của một mã. |
| `discount_code` | Cột văn bản. Đặt UNIQUE theo phạm vi phát hành, ví dụ `(shop_id, code)`. |
| `discount_type`, `discount_value` | Hai cột. Dùng `numeric` cho giá trị, kiểm tra phần trăm trong khoảng 0–100 và số tiền cố định dương theo loại. |
| `discount_start_date`, `discount_end_date` | Hai cột `timestamptz`, kiểm tra kết thúc sau bắt đầu. |
| `discount_max_uses_per_user` | Cột số nguyên, với quy ước rõ cho trường hợp không giới hạn. |
| `discount_uses_count` | Tính từ bảng lượt sử dụng trước. Nếu cần cột cache để cấp quyền sử dụng nhanh, cập nhật cùng transaction và đối soát định kỳ. |
| `discount_users_used` | Bảng `discount_redemptions`. Mảng tăng kích thước document, khó bảo đảm FK cho từng người dùng và làm các lượt dùng đồng thời tranh cùng document. |
| `discount_shop_id` | Cột FK tới shop. |
| `discount_min_order_value` | Cột tiền `numeric` không âm. |
| `discount_is_active` | Cột boolean để bật/tắt thủ công. Tính hiệu lực từ cờ này và thời hạn. |
| `discount_applies_to` | Cột có tập giá trị giới hạn. |
| `discount_product_ids` | Bảng nối `discount_products` có cặp khóa duy nhất và hai FK. |

</details>

### Bài 2 — Tìm chỗ dữ liệu đang có thể mâu thuẫn

Trong schema Mongo hiện tại, tìm **ít nhất 3 trường hợp** mà dữ liệu có thể rơi vào trạng thái vô nghĩa mà DB không hề ngăn. Với mỗi cái, viết: (a) kịch bản cụ thể dẫn tới nó, (b) ràng buộc Postgres nào sẽ chặn được.

Gợi ý hướng tìm:
- [`sku_default`](../../../src/features/product/model/sku.model.ts#L23) — comment nói "đúng 1 SKU/SPU có `sku_default = true`". Ai đảm bảo điều đó?
- [`inven_sku_id`](../../../src/features/inventory/models/index.ts#L10) trỏ tới SKU đã bị xóa cứng
- [`cart_userId`](../../../src/features/cart/model/index.ts#L49-L54) có `ref: 'Shop'` — đọc comment ngay trên nó
- `discount_start_date` và `discount_end_date` — có gì đảm bảo end > start?
- [`product_ratingsAverage`](../../../src/features/product/model/index.ts#L80-L87) có `min: 1, max: 5` — validation này chạy ở đâu, và khi nào nó **không** chạy?

<details><summary>Đáp án</summary>

- Hai SKU cùng được đánh dấu mặc định cho một sản phẩm. `CREATE UNIQUE INDEX one_default_sku ON skus (product_id) WHERE is_default;` chặn trường hợp có hai. Để yêu cầu luôn có một, thêm bảo đảm ở luồng hoàn tất sản phẩm hoặc ràng buộc hoãn kiểm tra phù hợp.
- Xóa SKU còn được tham chiếu bởi tồn kho. FK `inventories.sku_id REFERENCES skus(id) ON DELETE RESTRICT` chặn xóa cho tới khi xử lý tồn.
- Giỏ khách trỏ nhầm collection. Dùng `carts.user_id NOT NULL REFERENCES users(id)` để bắt buộc đúng bảng đích.
- Ngày hết hạn trước ngày bắt đầu. Dùng cả `NOT NULL` và `CHECK (ends_at > starts_at)` khi hai mốc đều bắt buộc.
- Cập nhật trực tiếp điểm trung bình thành 6. Dùng `CHECK (rating_average BETWEEN 1 AND 5)` nếu điểm luôn có giá trị, hoặc để `NULL` khi chưa có review.

</details>

### Bài 3 — Vẽ lại ERD bằng tay

Đừng copy sơ đồ ở mục 6. Tự vẽ lại từ đầu bằng cách đọc 12 model. Sau đó so với sơ đồ của tôi và **tìm chỗ khác nhau**. Chỗ khác nhau là chỗ thú vị: có thể tôi thiếu, có thể bạn thiếu, có thể cả hai đều hợp lý theo hai hướng ưu tiên khác nhau. Ghi lại lý do bạn chọn khác — bạn sẽ cần nó ở module [Workshop thiết kế schema](05-schema-design-workshop.md).

<details><summary>Đáp án</summary>

Một ERD tối thiểu có nhánh Shop → Sản phẩm → SKU → Tồn kho, nhánh Khách → Giỏ → Dòng giỏ → SKU, nhánh Khách → Đơn → Dòng đơn và nhánh Mã giảm giá → Lượt dùng ← Khách. Kiểm tra từng cặp N–N có bảng nối, dòng đơn có snapshot và mối quan hệ tồn kho theo SKU. Nếu sơ đồ của bạn thể hiện cả dữ liệu nguồn và bảng đích, đánh dấu quan hệ nào là tham chiếu MongoDB và quan hệ nào là FK dự kiến của PostgreSQL.

</details>

### Tiêu chí tự đánh giá

Bạn xong doc này khi trả lời được, không cần mở lại tài liệu:

- [ ] Vì sao `ref` của Mongoose và `FOREIGN KEY` của Postgres là hai thứ **khác loại**, không phải hai cách viết cùng một thứ?
- [ ] Vì sao giỏ hàng nên chuẩn hóa mà đơn hàng nên snapshot? Nói được bằng một câu về *"sự thật nào đang được lưu"*
- [ ] Ba lý do kỹ thuật khiến mảng nhúng lớn dần vô hạn là anti-pattern
- [ ] `NULL = NULL` trả về gì, và vì sao?
- [ ] Một tình huống cụ thể mà bạn sẽ **chọn MongoDB** thay vì Postgres, và lý do

Nếu có câu chưa chắc, đọc lại đúng mục đó rồi mới sang module [Kiểu dữ liệu](03-data-types.md). Module [Kiểu dữ liệu](03-data-types.md) bắt đầu có SQL, và nó giả định bạn đã có mental model này.

---

**Tiếp theo:** [03 — Kiểu dữ liệu: chọn sai là nợ kỹ thuật vĩnh viễn](03-data-types.md)

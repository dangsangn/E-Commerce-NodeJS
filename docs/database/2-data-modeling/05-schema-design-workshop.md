# 05 — Workshop thiết kế schema cho dự án

> Đây là module **quan trọng nhất** của track này. Nó không dạy thêm cú pháp mới — nó dạy bạn **ra quyết định khi không có đáp án đúng duy nhất**.
>
> Bốn quyết định trong doc này là loại câu hỏi bạn sẽ bị hỏi trong design review, và bị hỏi trong phỏng vấn senior. Mỗi cái tôi trình bày các phương án, đánh đổi thật, và **khuyến nghị kèm lý do** — nhưng bạn có quyền chọn khác nếu lập luận được.
>
> Doc này ít SQL, nhiều lập luận. Phần SQL là bài tập của bạn.

---

## Mục lục

1. [Cách làm việc trong doc này](#1-cách-làm-việc-trong-doc-này)
2. [Quyết định #1: ba loại sản phẩm — table inheritance](#2-quyết-định-1-ba-loại-sản-phẩm--table-inheritance)
3. [Quyết định #2: biến thể sản phẩm — mảng toạ độ hay bảng nối](#3-quyết-định-2-biến-thể-sản-phẩm--mảng-toạ-độ-hay-bảng-nối)
4. [Quyết định #3: đơn hàng — snapshot bao nhiêu là đủ](#4-quyết-định-3-đơn-hàng--snapshot-bao-nhiêu-là-đủ)
5. [Quyết định #4: tồn kho — mô hình chống oversell](#5-quyết-định-4-tồn-kho--mô-hình-chống-oversell)
6. [Cụm bảng còn lại — spec ngắn](#6-cụm-bảng-còn-lại--spec-ngắn)
7. [Thứ tự tạo bảng và vì sao nó quan trọng](#7-thứ-tự-tạo-bảng-và-vì-sao-nó-quan-trọng)
8. [Bài tập lớn](#8-bài-tập-lớn)
9. [Checklist review schema](#9-checklist-review-schema)

---

## 1. Cách làm việc trong doc này

Bạn đã có `users`, `shops`, `user_roles` (mẫu ở module [Khóa và ràng buộc](04-constraints-and-keys.md)) và các bảng RBAC + cart (bài tập module [Khóa và ràng buộc](04-constraints-and-keys.md)). Doc này lo phần còn lại — và phần còn lại là phần khó.

**Quy tắc làm việc:** với mỗi quyết định, hãy **tự chọn trước khi đọc khuyến nghị của tôi**. Đọc phần "Các phương án", che phần "Khuyến nghị", tự quyết, rồi mới đọc tiếp. Chỗ bạn chọn khác tôi là chỗ học được nhiều nhất — hoặc tôi thiếu thông tin về dự án của bạn, hoặc bạn bỏ sót một đánh đổi.

---

## 2. Quyết định #1: ba loại sản phẩm — table inheritance

### Vấn đề

Dự án hiện có **ba collection song song**:

```ts
ProductModel // Products    — chung: name, price, thumb, shop, ...
ClothingModel // Clothes     — brand, color, size, material
ElectronicModel // Electronics — manufacturer, model
```

Cộng thêm [`product_attributes: Mixed`](../../../src/features/product/model/index.ts#L76-L79) trên `Products` — nghĩa là thuộc tính riêng theo loại đang được lưu ở **hai chỗ khác nhau**. Đó là dấu hiệu thiết kế chưa quyết xong.

Đây là bài toán kinh điển tên **table inheritance**: làm sao mô hình hóa "nhiều loại con của một loại cha, mỗi loại con có thuộc tính riêng".

### Bốn phương án

#### A. Single Table + JSONB

```
products (
  id, shop_id, name, price, type,
  attributes jsonb        ← {brand, color, size} hoặc {manufacturer, model}
)
```

| Ưu                                               | Nhược                                                           |
| ------------------------------------------------ | --------------------------------------------------------------- |
| Một bảng, mọi query đơn giản                     | Không `NOT NULL` được cho thuộc tính bắt buộc theo loại         |
| Thêm loại sản phẩm = 0 migration                 | Không FK từ trong jsonb                                         |
| Query "mọi sản phẩm" là `SELECT * FROM products` | Filter theo attribute cần GIN index và cú pháp jsonb            |
|                                                  | Không ai biết loại `CLOTHING` có những key gì mà không đọc code |

#### B. Class Table Inheritance (bảng con 1:1)

```
products         (id, shop_id, name, price, type, ...)
product_clothing (product_id PK/FK, brand, color, size, material)
product_electronics (product_id PK/FK, manufacturer, model)
```

| Ưu                                                         | Nhược                                                                                       |
| ---------------------------------------------------------- | ------------------------------------------------------------------------------------------- |
| Full constraint: `brand NOT NULL`, FK về `brands` nếu muốn | Thêm loại = migration tạo bảng mới                                                          |
| Schema tự tài liệu — đọc `\d` biết ngay                    | Query "mọi sản phẩm kèm thuộc tính" cần `LEFT JOIN` tất cả bảng con                         |
| Query theo loại rất nhanh và sạch                          | Không có gì đảm bảo `type = 'CLOTHING'` thì phải có hàng ở `product_clothing` (cần trigger) |
| Đây gần nhất với ý định của code hiện tại                  | Số bảng tăng theo số ngành hàng                                                             |

#### C. Entity–Attribute–Value (EAV)

```
products            (id, ...)
attribute_defs      (id, code, name, data_type, ...)
product_attributes  (product_id, attribute_def_id, value_text, value_num, ...)
```

| Ưu                                                        | Nhược                                                           |
| --------------------------------------------------------- | --------------------------------------------------------------- |
| Cực linh hoạt: admin thêm thuộc tính qua UI, không deploy | **Query cực khổ**: lấy 5 thuộc tính = 5 JOIN hoặc pivot         |
| Đây là cách Magento/Shopee thật sự làm                    | Mất kiểu dữ liệu (value lưu text hoặc phải nhiều cột value\_\*) |
| Filter theo thuộc tính động là bài toán tự nhiên của nó   | Hiệu năng kém nếu không cache/materialize                       |
|                                                           | Phức tạp cao — dễ làm sai, khó onboard người mới                |

#### D. Lai: cột chung + JSONB có schema kiểm soát

```
products        (id, shop_id, name, price, category_id, attributes jsonb)
categories      (id, code, name, attribute_schema jsonb)   ← JSON Schema của loại
```

`categories.attribute_schema` mô tả các key hợp lệ cho loại đó. Application validate `attributes` theo schema này (zod đã có trong `package.json`). DB giữ jsonb, nhưng shape **được tài liệu hóa trong dữ liệu**.

| Ưu                                                        | Nhược                                                        |
| --------------------------------------------------------- | ------------------------------------------------------------ |
| Linh hoạt như A, nhưng shape có tài liệu và validate được | Validation ở tầng app, không phải DB — mất bảo đảm tuyệt đối |
| Thêm loại = `INSERT` vào `categories`, không migration    | Cần viết tầng validate và giữ nó đồng bộ                     |
| Attribute schema là dữ liệu → admin sửa được              |                                                              |

### Khuyến nghị

> **Chọn D (lai), với đường thoát sang B cho vài loại quan trọng.**

Lý do:

1. **`product_type` phải là bảng, không phải enum** (đã kết luận ở module [Kiểu dữ liệu](03-data-types.md) mục 7). Đã có bảng `categories` thì đặt `attribute_schema` vào đó là gần như miễn phí.
2. **Dự án đã có `zod`** — hạ tầng validate theo schema động đã sẵn.
3. **Marketplace không kiểm soát được ngành hàng.** Shop sẽ bán thứ bạn không dự đoán. Phương án B buộc bạn migration mỗi lần mở ngành hàng mới — không khả thi ở quy mô marketplace.
4. **EAV (C) là over-engineering ở giai đoạn này.** Nó là đích đến khi bạn cần faceted filter phức tạp trên hàng triệu sản phẩm — và lúc đó, dự án đã có Elasticsearch ([thiết kế kiến trúc Elasticsearch](../../15.%20elasticsearch-architecture-design.md)) làm việc đó tốt hơn EAV. Đừng xây EAV để rồi Elasticsearch làm thay.

Đường thoát sang B: nếu một ngành hàng trở nên cực quan trọng (ví dụ 80% GMV là điện thoại) và bạn cần constraint chặt + query nhanh cho riêng nó, thêm bảng `product_electronics` cho **riêng** loại đó. Kiến trúc lai cho phép điều này mà không phá phần còn lại. Đây là **quyết định hoãn được** — dấu hiệu của một thiết kế tốt.

### Cảnh báo về `CREATE TABLE ... INHERITS`

Postgres có tính năng `INHERITS` nghe như đúng bài. **Đừng dùng nó** cho mục đích này. Lý do rất thực tế: PK và UNIQUE constraint **không** kế thừa xuống bảng con, và FK **không thể** trỏ tới bảng cha một cách bao trùm. Bạn mất chính những bảo đảm mà bạn rời Mongo để có. `INHERITS` ngày nay chủ yếu chỉ còn là nền cho declarative partitioning.

---

## 3. Quyết định #2: biến thể sản phẩm — mảng toạ độ hay bảng nối

### Vấn đề

Thiết kế hiện tại (xem thêm [thiết kế dữ liệu SPU–SKU](../../13.%20spu-sku-data-design.md)) dùng **matrix toạ độ**:

```ts
// products
product_variations: [
  { name: 'Color', options: ['Đỏ', 'Xanh', 'Đen'] }, // trục 0
  { name: 'Size', options: ['S', 'M', 'L'] }, // trục 1
]

// skus
sku_tier_idx: [0, 1] // = Đỏ / M
```

Cách này gọn và là cách Shopee/Lazada dùng ở tầng API. Nhưng nó có một tính chất đáng chú ý: **ý nghĩa của SKU phụ thuộc vào thứ tự phần tử trong mảng của bảng khác**.

### Hai phương án

#### A. Giữ toạ độ (`integer[]`)

```
product_variations        (id, product_id, axis_index, name)
product_variation_options (id, variation_id, option_index, value)
skus                      (id, product_id, tier_index integer[], price, ...)
```

#### B. Bảng nối SKU ↔ Option

```
product_variations        (id, product_id, position, name)
product_variation_options (id, variation_id, position, value)
sku_options               (sku_id, variation_option_id)   ← PK composite
skus                      (id, product_id, price, ...)
```

### So sánh trên các tình huống thật

| Tình huống                        | A (toạ độ)                                                                                                                       | B (bảng nối)                                                                                                     |
| --------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| "Lấy mọi SKU của product X"       | `WHERE product_id = X` — 1 query                                                                                                 | `WHERE product_id = X` — 1 query                                                                                 |
| "SKU này là màu gì, size gì"      | Phải đọc `product_variations`, rồi **index vào mảng bằng vị trí** trong code app                                                 | `JOIN sku_options → options` — SQL thuần                                                                         |
| "Tìm mọi sản phẩm có màu Đỏ"      | Rất khó. Phải tìm option 'Đỏ' ở bảng nào, tìm nó ở vị trí nào, rồi so `tier_index[i] = j` cho **mỗi sản phẩm với i,j khác nhau** | `JOIN` thẳng, một câu, dùng index                                                                                |
| Chặn hai SKU trùng biến thể       | `UNIQUE (product_id, tier_index)` — 1 dòng ✅                                                                                    | Cần logic: bảng nối không tự chặn "hai SKU có cùng **tập** option". Phải dùng hash cột generated hoặc trigger ⚠️ |
| Shop **xóa** option 'Đỏ'          | 💥 **Mọi `tier_index` sau nó bị lệch nghĩa**. Toàn bộ SKU của product đó sai. Phải remap thủ công                                | `ON DELETE RESTRICT` chặn nếu còn SKU dùng, hoặc `CASCADE` xóa đúng SKU đó. DB tự lo ✅                          |
| Shop **đổi thứ tự** trục biến thể | 💥 Tương tự, lệch toàn bộ                                                                                                        | Không ảnh hưởng gì ✅                                                                                            |
| Số bảng / độ phức tạp             | Ít hơn                                                                                                                           | Nhiều hơn 1 bảng                                                                                                 |

Hai dòng cuối phần "xóa/đổi thứ tự option" là điểm quyết định. Đó không phải tình huống lý thuyết: shop **sẽ** sửa danh sách biến thể của họ, và với phương án A, mỗi lần sửa là một cơ hội làm hỏng dữ liệu **âm thầm** — không có constraint nào phát hiện được, vì `[0,1]` vẫn là một mảng số hợp lệ.

Còn dòng "chặn SKU trùng" là điểm mạnh duy nhất và thật của phương án A.

### Khuyến nghị

> **Chọn B (bảng nối), và giải quyết vấn đề "chặn trùng" bằng một cột generated.**

Cách chặn trùng ở phương án B: thêm vào `skus` một cột chứa **dấu vân tay của tập option**, rồi `UNIQUE (product_id, fingerprint)`. Fingerprint = các `variation_option_id` đã sắp xếp, nối lại. Bạn không tính được nó bằng generated column (vì cần đọc bảng khác), nên hai lựa chọn: application tính khi tạo SKU, hoặc trigger tính.

Đây là bài tập 2 của doc này. Nó không hoàn hảo bằng một dòng `UNIQUE` của phương án A — bạn đang **đổi một constraint đơn giản để lấy tính đúng đắn khi dữ liệu biến thể thay đổi**. Với tôi đó là cái đổi có lời, vì lỗi loại "lệch toạ độ" là loại âm thầm và không thể phát hiện tự động; còn lỗi "SKU trùng" thì lộ ra ngay.

**Nếu bạn chọn A, đó cũng là lựa chọn hợp lệ** — với điều kiện bạn **cấm xóa và đổi thứ tự option** ở tầng nghiệp vụ (chỉ cho phép thêm option mới vào cuối, và "ẩn" thay vì xóa). Nhiều hệ thống thật làm đúng vậy. Nhưng hãy **viết luật đó ra thành constraint hoặc ít nhất một comment to trong schema**, đừng để nó là kiến thức khẩu truyền.

---

## 4. Quyết định #3: đơn hàng — snapshot bao nhiêu là đủ

### Vấn đề

[`orderSchema`](../../../src/features/order/model/index.ts#L15-L92) hiện snapshot **mọi thứ** vào `Object`/`Array` không kiểu:

```ts
order_checkout: Object // { totalPrice, totalDiscount, feeShip, totalCheckout }
order_shipping: Object // { street, city, state, country }
order_payment: Object // { method }
order_products: Array // [{ shopId, shop_discounts[], item_products[], ... }]
```

Nhớ lại module [Từ document sang quan hệ](01-mongo-to-relational.md) mục 4: **snapshot là đúng nghiệp vụ**. Hóa đơn phải bất biến. Câu hỏi không phải "có snapshot hay không" mà là **"snapshot vào cột hay vào jsonb"** — và câu trả lời khác nhau cho từng phần.

### Áp câu hỏi ranh giới của module [Kiểu dữ liệu](03-data-types.md)

> _"Tôi đọc nguyên khối, hay tôi hỏi câu hỏi về nó?"_

| Dữ liệu                                                   | Câu hỏi bạn sẽ hỏi về nó                                                         | Kết luận                                                                                          |
| --------------------------------------------------------- | -------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| `totalCheckout`, `totalPrice`, `totalDiscount`, `feeShip` | "Doanh thu tháng này?" "Đơn nào > 5 triệu?" "Tổng phí ship đã thu?"              | **CỘT `numeric(12,2)`** — bạn LUÔN hỏi câu hỏi về tiền                                            |
| `item_products[]`                                         | "Sản phẩm nào bán chạy nhất?" "SKU này đã bán bao nhiêu?" "Doanh thu theo shop?" | **BẢNG `order_items`** — đây là bảng bạn query nhiều nhất cho báo cáo                             |
| `shopId` trong mỗi nhóm                                   | "Đơn của shop này?" "Doanh thu shop?"                                            | **CỘT + FK.** Xem ghi chú dưới về multi-shop                                                      |
| `shop_discounts[]`                                        | "Mã này đã dùng bao nhiêu lần?" "Chi phí khuyến mãi tháng?"                      | **BẢNG `order_discounts`**                                                                        |
| `order_shipping` (địa chỉ)                                | "Đơn giao Hà Nội?" (có thể) — nhưng chủ yếu là in ra nhãn giao hàng              | **Cột cho phần cần lọc (city/province), jsonb hoặc text cho phần còn lại.** Cân theo nhu cầu thật |
| `order_payment: {method}`                                 | "Tỷ lệ đơn COD?"                                                                 | **CỘT `payment_method`** — chỉ 1 field, không lý do gì để jsonb                                   |
| Payload thô từ payment gateway                            | Không bao giờ query. Chỉ mở ra khi có tranh chấp                                 | **jsonb** ✅ Đây là ca dùng jsonb đúng nhất trong toàn dự án                                      |

Kết quả: gần như **mọi thứ** trở thành cột hoặc bảng, chỉ payload gateway ở lại jsonb. Điều này bình thường — snapshot có nghĩa là "sao chép giá trị", không có nghĩa là "sao chép vào dạng vô định hình".

### Ghi chú quan trọng: đơn hàng multi-shop

`order_products` được **nhóm theo shop**, nghĩa là **một đơn có thể chứa hàng của nhiều shop**. Đây là quyết định kiến trúc lớn và bạn phải chọn một trong hai:

**Phương án 1 — Một `orders` chứa nhiều shop, thêm tầng `order_shop_groups`:**

```
orders (id, user_id, total_amount, ...)
  └── order_shop_groups (id, order_id, shop_id, subtotal, discount_total, ...)
        └── order_items (id, group_id, sku_id, unit_price, quantity, ...)
```

**Phương án 2 — Tách thành nhiều đơn con (cách Shopee/Lazada làm):**

```
checkouts (id, user_id, grand_total, ...)      ← lần thanh toán
  └── orders (id, checkout_id, shop_id, subtotal, status, ...)  ← 1 đơn / 1 shop
        └── order_items (id, order_id, sku_id, unit_price, quantity, ...)
```

> **Khuyến nghị: phương án 2.**

Lý do là **vòng đời trạng thái**. `order_status` gồm `shipping`, `delivered`, `cancelled`. Nếu shop A đã giao mà shop B hủy, thì `orders.status` của phương án 1 phải là gì? Không có giá trị nào đúng. Bạn sẽ phải nhét status vào tầng `order_shop_groups`, và lúc đó `order_shop_groups` **chính là** một đơn hàng — chỉ mang tên khác.

Đây là một nguyên tắc thiết kế đáng ghi nhớ:

> **Thực thể nào có vòng đời trạng thái riêng thì phải là bảng riêng.** Nếu bạn thấy mình cần một cột status ở tầng con, tầng con đó đang muốn là một thực thể độc lập.

Phương án 2 cũng làm mọi thứ khác sạch theo: hoàn tiền theo từng shop, tracking number theo từng shop, hoa hồng theo từng shop, khiếu nại theo từng shop.

### Trade-off của snapshot dạng cột

| Được                                                                 | Mất                                    |
| -------------------------------------------------------------------- | -------------------------------------- |
| `SUM`, `GROUP BY`, index trên tiền và số lượng                       | Nhiều bảng và nhiều cột hơn jsonb      |
| Constraint bảo vệ: `CHECK (quantity > 0)`, `CHECK (unit_price >= 0)` | Đổi cấu trúc snapshot = migration      |
| FK về `skus`/`shops` để link về gốc                                  | Phải quyết định `ON DELETE` cho mọi FK |
| Báo cáo viết bằng SQL thuần, không bóc jsonb                         |                                        |
| Có thể `CHECK` tổng khớp với các dòng (qua trigger)                  |                                        |

---

## 5. Quyết định #4: tồn kho — mô hình chống oversell

Đây là bảng **quan trọng nhất** trong toàn bộ e-commerce, vì nó là chỗ **tiền thật bị mất khi làm sai**. Bán 100 cái áo khi chỉ có 80 cái = 20 khách hủy đơn, 20 lần xin lỗi, và mất uy tín shop.

Module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) sẽ dạy **cơ chế** (lock, isolation, transaction). Ở đây ta quyết định **cấu trúc**.

### Hiện trạng

```ts
inven_stock: { type: Number, required: true },
inven_reservation: { type: Array, default: [] },   // ← mảng không kiểu, không rõ chứa gì
```

Một số và một mảng bí ẩn. Ta cần rõ hơn nhiều.

### Ba mô hình

#### A. Một số duy nhất

```
inventories (sku_id PK, stock integer CHECK (stock >= 0))
```

Trừ trực tiếp khi đặt hàng, cộng lại khi hủy.

| Ưu                                               | Nhược                                                               |
| ------------------------------------------------ | ------------------------------------------------------------------- |
| Đơn giản nhất, nhanh nhất                        | Không phân biệt "đã bán" và "đang giữ trong 15 phút chờ thanh toán" |
| `CHECK (stock >= 0)` là toàn bộ bảo vệ cần thiết | Nếu user bỏ giữa checkout, hàng bị giữ vĩnh viễn (cần job dọn)      |
|                                                  | Không truy vết được ai giữ hàng, giữ lúc nào                        |

#### B. Hai cột: available + reserved

```
inventories (sku_id PK, stock_on_hand integer, stock_reserved integer,
             CHECK (stock_reserved >= 0),
             CHECK (stock_reserved <= stock_on_hand))
```

`available = stock_on_hand - stock_reserved` (có thể làm generated column).

| Ưu                                                 | Nhược                                                 |
| -------------------------------------------------- | ----------------------------------------------------- |
| Phân biệt được "có trong kho" và "khả dụng để bán" | Vẫn không biết **ai** đang giữ, và giữ tới khi nào    |
| Hai `CHECK` chặn được mọi trạng thái vô nghĩa      | Job dọn hàng giữ quá hạn không có dữ liệu để làm việc |
| Vẫn chỉ một hàng để lock                           |                                                       |

#### C. Bảng reservation riêng (mô hình đầy đủ)

```
inventories (sku_id PK, stock_on_hand integer CHECK (stock_on_hand >= 0), ...)

inventory_reservations (
  id, sku_id FK, quantity integer CHECK (quantity > 0),
  order_id FK NULL, cart_id FK NULL,
  status text CHECK (status IN ('held','committed','released','expired')),
  expires_at timestamptz NOT NULL,
  created_at timestamptz
)
```

`available = stock_on_hand - SUM(quantity WHERE status = 'held' AND expires_at > now())`

| Ưu                                                                                          | Nhược                                                 |
| ------------------------------------------------------------------------------------------- | ----------------------------------------------------- |
| Truy vết đầy đủ: ai giữ, bao nhiêu, tới khi nào, cho đơn nào                                | Tính `available` cần aggregate → chậm hơn đọc một cột |
| TTL ngay trong công thức: nếu `available` luôn tính bằng `SUM(... AND expires_at > now())` thì hàng giữ quá hạn tự khả dụng lại mà không cần job. ⚠️ Chỉ đúng khi **không** có cột cache — xem khuyến nghị dưới | Nhiều hàng hơn, nhiều I/O hơn                         |
| Audit trail khi có tranh chấp "sao tôi đặt được mà lại hết hàng"                            | Phức tạp hơn ở tầng application                       |
| Hỗ trợ được flash sale với TTL ngắn                                                         | Concurrency phức tạp hơn (module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md))                     |

### Khuyến nghị

> **Chọn C, nhưng giữ thêm cột `stock_reserved` trên `inventories` như cache.**

Nghĩa là kết hợp B và C: bảng reservation là **nguồn sự thật** (audit, TTL, truy vết), cột `stock_reserved` là **giá trị dẫn xuất được cache** để đọc nhanh (trang sản phẩm hỏi "còn hàng không?" rất nhiều lần).

Lý do phải cache: `available` là câu hỏi ở **hot path đọc**. Trang chi tiết sản phẩm hỏi nó mỗi lần load. Chạy `SUM` trên `inventory_reservations` cho mỗi lần load trang là chi phí bạn không muốn trả — nhất là trong flash sale, đúng lúc bảng đó có nhiều hàng nhất.

Cái giá: hai nguồn sự thật có thể lệch. Cách kiểm soát:

1. Mọi thay đổi reservation **phải** trong cùng transaction với việc cập nhật `stock_reserved` (module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) chỉ cách)
2. Có `CHECK (stock_reserved >= 0 AND stock_reserved <= stock_on_hand)` — nếu logic sai, DB chặn ngay chứ không để lệch âm thầm
3. Có job đối soát định kỳ so cột cache với `SUM` thật, log cảnh báo nếu lệch
4. **Có job giải phóng hàng giữ quá hạn** — chạy mỗi phút: chuyển reservation `held` đã quá `expires_at` sang `expired` **và** trừ `stock_reserved` tương ứng, trong cùng transaction. Đây là cái giá trực tiếp của cache: "TTL tự động" ở mô hình C mất đi, vì `stock_reserved` không tự biết reservation đã hết hạn. Không có job này, hàng khách bỏ dở checkout sẽ bị giữ **mãi mãi**

Đây là mẫu rất phổ biến trong hệ thống thật: **bảng chi tiết làm nguồn sự thật, cột tổng hợp làm cache, constraint làm lưới an toàn, job đối soát làm giám sát**. Nhận ra mẫu này và bạn sẽ dùng lại ở nhiều chỗ (`discount_uses_count`, `cart_count_product`, `product_sku_count` — cả ba đều là cùng bài toán).

### Câu hỏi thiết kế phải trả lời

Trước khi viết DDL, quyết định:

1. **Tồn kho gắn vào `sku_id` hay `(sku_id, warehouse_id)`?** Hiện tại [`inven_location`](../../../src/features/inventory/models/index.ts#L12) là `text` với default `'unKnow'` (sic). Nếu có nhiều kho thật, `location` phải là FK về bảng `warehouses`, và PK của `inventories` thành composite. Nếu chỉ một kho, `sku_id` làm PK là đủ. **Chọn theo thực tế, đừng xây kho đa điểm khi chưa cần** — nhưng biết rằng nâng cấp sau này sẽ đau.

2. **Reservation gắn với `cart_id` hay `order_id`?** Hàng được giữ **khi nào**? Ba thời điểm khả dĩ: lúc thêm vào giỏ (giữ lâu, khách hàng ghét vì "còn hàng mà không mua được"), lúc bắt đầu checkout (phổ biến nhất, TTL 10–15 phút), lúc thanh toán xong (đơn giản nhất nhưng có thể oversell). **Đây là quyết định nghiệp vụ, không phải kỹ thuật.** Chọn rồi ghi lý do vào comment của bảng.

3. **`expires_at` bao lâu?** Ngắn quá: khách đang nhập thẻ thì mất hàng. Dài quá: hàng bị giữ vô ích trong flash sale. 15 phút là mặc định hợp lý cho thanh toán online.

---

## 6. Cụm bảng còn lại — spec ngắn

Từ đây tôi chỉ cho **spec và những cái bẫy**. Thiết kế là việc của bạn.

### `products`

Nguồn: [`product/model/index.ts`](../../../src/features/product/model/index.ts)

- Cột chung: `shop_id` FK, `name`, `slug`, `description`, `thumb_*`, `category_id` FK, `attributes jsonb`
- Trạng thái: **gộp `isDraft` + `isPublished` thành `status`** (module [Kiểu dữ liệu](03-data-types.md) mục 6). Giá trị: `draft` / `published` / `archived`
- `deleted_at` thay `isDeleted` + `deletedAt`
- `rating_average numeric(2,1)` + `rating_count integer` — `numeric(2,1)` tự lo việc làm tròn 1 chữ số mà [`set:` hook](../../../src/features/product/model/index.ts#L85) đang làm
- `CHECK (rating_average BETWEEN 1 AND 5)`

**Bẫy 1:** `product_price`, `product_quantity` hiện nằm trên `Products`. Với SPU/SKU, giá và tồn thuộc **SKU**, không thuộc SPU. Bỏ chúng khỏi `products`.

**Bẫy 2:** `price_min`/`price_max`/`sku_count` là dữ liệu dẫn xuất từ `skus`. Áp mẫu ở mục 5: giữ làm cache + constraint + job đối soát, hoặc bỏ hẳn và tính bằng `JOIN`. Với trang danh sách sản phẩm (hiển thị "từ 199k"), cache là đáng — vì tính `MIN(price)` cho 40 sản phẩm mỗi lần load trang là 40 lần aggregate.

**Bẫy 3:** slug duy nhất trong phạm vi nào? Toàn hệ thống, hay trong mỗi shop? Hai shop cùng bán "áo thun basic" thì slug đụng nhau. Quyết định ảnh hưởng tới URL: `/product/ao-thun-basic` (toàn cục) vs `/shop/abc/ao-thun-basic` (theo shop). Chọn rồi làm unique index tương ứng.

### `product_images`

Tách [`product_images: [imageSchema]`](../../../src/features/product/model/index.ts#L49-L52).

- `product_id` FK cascade, `url`, `public_id`, `position integer`
- Cần "đúng một ảnh chính"? → partial unique index (module [Khóa và ràng buộc](04-constraints-and-keys.md) mục 5 bài toán B)
- `position` để sắp xứ tự → cần unique trong phạm vi product? Nếu có, cân nhắc `DEFERRABLE` vì đổi thứ tự sẽ tạm thời tạo trùng

### `skus`

Nguồn: [`sku.model.ts`](../../../src/features/product/model/sku.model.ts)

- `product_id` FK cascade, `shop_id` (hoặc lấy qua `products`? — xem bẫy dưới), `code`, `price numeric(12,2)`, `is_default`
- `code` duy nhất toàn hệ thống hay trong shop? Hiện Mongo đang unique toàn cục — hợp lý cho barcode, nhưng hai shop khác nhau tự đặt mã trùng thì bị chặn oan
- Partial unique index cho `is_default` (module [Khóa và ràng buộc](04-constraints-and-keys.md))
- Fingerprint cho chống trùng biến thể (quyết định #2)

**Bẫy: `sku_shop_id` là dữ liệu dư thừa.** SKU đã thuộc `product`, và `product` đã thuộc `shop`. Lưu `shop_id` trên `skus` nữa là **denormalize**. Có hai hướng:

- **Bỏ đi**, lấy qua JOIN. Sạch, không thể lệch
- **Giữ lại** để tránh JOIN ở query nóng, nhưng khi đó phải chặn được trường hợp `skus.shop_id ≠ products.shop_id`. Cách làm: composite FK `(product_id, shop_id) REFERENCES products(id, shop_id)` — cần `UNIQUE (id, shop_id)` trên `products`. Đây là kỹ thuật đẹp và ít người biết, đáng thử

Chọn hướng nào cũng được, nhưng **đừng giữ lại mà không có constraint** — đó là cách hiện tại và nó đảm bảo sẽ lệch.

### `orders`, `order_items`, `order_discounts`, `order_shipments`

Theo phương án 2 ở mục 4.

- `orders`: `checkout_id`, `user_id` (RESTRICT), `shop_id` (RESTRICT), `status` (native enum — module [Kiểu dữ liệu](03-data-types.md) mục 7), các cột tiền `numeric(12,2)`, `tracking_number`
- `order_items`: `order_id` (cascade), `sku_id` (SET NULL), **snapshot**: `product_name`, `sku_code`, `variant_label`, `thumb_url`, `unit_price`, `quantity`, `line_total` (generated column!)
- `order_discounts`: `order_id`, `discount_id`, snapshot `code` + `amount_applied`
- `order_shipments` hoặc cột trên `orders`: địa chỉ giao. Quyết định theo mục 4

**Bẫy: đơn hàng cần `CHECK` chống sửa sau khi chốt?** DB không có "immutable row" sẵn. Nếu cần, dùng trigger `BEFORE UPDATE` từ chối sửa khi `status` đã terminal. Đây là bài tập nâng cao ở module [DDL và migration](../6-operations/01-ddl-and-migrations.md).

**Bẫy: `order_number` cho khách.** `id uuid` không đưa cho khách được ("đơn hàng a3f1b2c4-..." — không ai đọc được qua điện thoại). Cần thêm `order_number text UNIQUE` dạng người đọc được (`ORD-20260907-00042`). Sinh nó thế nào mà không đụng khi có concurrency? Gợi ý: `sequence` của Postgres. Nhưng nhớ cái giá: số chạy reset theo ngày làm lộ số đơn mỗi ngày — đúng thứ ta chọn `uuid` để giấu (module [Kiểu dữ liệu](03-data-types.md) mục 3). Quyết định xem khối lượng đơn có phải bí mật không, rồi chọn phần đuôi tuần tự hay ngẫu nhiên.

### `discounts`, `discount_products`, `discount_redemptions`

Nguồn: [`discount/models/index.ts`](../../../src/features/discount/models/index.ts)

- `discounts`: `shop_id`, `code`, `type`, `value numeric`, `starts_at`/`ends_at timestamptz`, `min_order_value`, `max_uses_total`, `max_uses_per_user`, `applies_to`, `is_active`
- **Bắt buộc có:** `CHECK (ends_at > starts_at)` — luật đang thiếu hoàn toàn ở Mongo
- **Bắt buộc có:** `CHECK` điều kiện cho `value` theo `type` (module [Khóa và ràng buộc](04-constraints-and-keys.md) mục 4 nhóm 4)
- `discount_products`: bảng nối, composite PK
- `discount_redemptions`: `discount_id`, `user_id`, `order_id`, `redeemed_at`, `amount`

**Bẫy: chặn "một user dùng mã quá số lần cho phép".** Nếu `max_uses_per_user = 1` thì `UNIQUE (discount_id, user_id)` giải quyết gọn. Nếu là 3 thì `UNIQUE` không diễn đạt được, và `CHECK` chỉ thấy một hàng — đếm nhiều hàng thì không. Trước khi kết luận "phải để ứng dụng lo", hỏi: *có cách nào đưa con số cần kiểm tra vào **một hàng** không?* Gợi ý: nhìn lại vai trò của `stock_reserved` ở mục 5. (Lời giải đầy đủ ở [Database diagram toàn dự án](02-database-diagram.md) mục 9.6 — tự thử trước.)

**Bẫy: `code` unique toàn cục hay theo shop?** Mongo hiện unique toàn cục. Nhưng đây là marketplace — shop A dùng mã `SALE10`, shop B cũng muốn dùng `SALE10`. Toàn cục thì shop B bị chặn. Theo shop thì khách nhập `SALE10` phải biết áp cho shop nào. Cả hai đều có vấn đề — nghĩ về UX rồi quyết.

### `comments`

Nguồn: [`comment.model.ts`](../../../src/features/comments/infrastructure/database/models/comment.model.ts)

Cây tự tham chiếu — Postgres xử lý tốt hơn Mongo:

- `product_id` FK, `user_id` FK, `content`, `parent_id` FK **về chính bảng này**, `reply_to_user_id` FK SET NULL, `deleted_at`
- `CHECK (parent_id IS NULL OR parent_id <> id)` — chặn tự làm cha của mình
- Index `(product_id, parent_id)` cho query "comment gốc của sản phẩm"

**Bẫy: cây sâu.** Nếu cho phép reply nhiều tầng, `WITH RECURSIVE` (module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md)) lấy được cả cây. Nhưng nếu chỉ cần 2 tầng (comment + reply, như Shopee), đơn giản hơn nhiều: comment có `parent_id` thì không được làm cha của ai. Diễn đạt luật này cần trigger hoặc một cột `depth`.

Cẩn thận với phiên bản ngây thơ của cột `depth`: `CHECK (depth IN (0,1))` và để app tự set `depth = parent.depth + 1`. `CHECK` chỉ thấy một hàng, nên DB **không** biết `depth` có khớp với cha thật không — app ghi sai, hay một comment tự trỏ về chính nó, đều lọt. Để DB thật sự chặn, `depth` của cha phải đi vào **FK ghép** `(parent_id, parent_depth) REFERENCES comments (id, depth)`, kèm `CHECK (depth = parent_depth + 1)`. Tự viết DDL, rồi thử chèn một comment tự làm cha của chính nó — nó phải bị từ chối. (Lời giải ở [Database diagram toàn dự án](02-database-diagram.md) mục 9.7.)

### `key_tokens` + `key_token_used_tokens`

Nguồn: [`keyToken/models/index.ts`](../../../src/features/keyToken/models/index.ts) — xem thêm [đa thiết bị và secret stateless](../../5.1%20multi-device-and-stateless-secret-migration.md) về multi-device.

- `key_tokens`: `user_id` FK cascade, `secret_key`, `refresh_token`, `device_id`?, `expires_at`
- `key_token_used_tokens`: tách `refreshTokensUsed[]`. `key_token_id` FK cascade, `token`, `used_at`
- **Bảng này là bảng append-only lớn nhanh nhất trong hệ thống.** Đây là chỗ `bigint identity` tốt hơn `uuid` (module [Kiểu dữ liệu](03-data-types.md) mục 3), và là ứng viên cho partitioning theo thời gian (module [Vận hành và tuning](../6-operations/02-ops-and-tuning.md))
- Cần job xóa token cũ, hoặc partition rồi `DROP` partition — nhanh hơn `DELETE` rất nhiều

---

## 7. Thứ tự tạo bảng và vì sao nó quan trọng

FK yêu cầu bảng cha **tồn tại trước**. Nên thứ tự không tùy ý:

```
Tầng 0 (không FK ra ngoài):
    users, resources, categories, warehouses?

Tầng 1:
    user_credentials, roles, shops, api_keys

Tầng 2:
    user_roles, role_grants, products

Tầng 3:
    product_images, product_variations, skus, discounts

Tầng 4:
    product_variation_options, sku_options, inventories,
    discount_products, carts, checkouts

Tầng 5:
    cart_items, inventory_reservations, orders, comments

Tầng 6:
    order_items, order_discounts, order_shipments, discount_redemptions
```

Ba lý do phải để ý thứ tự này ngoài chuyện "để chạy được":

1. **Nó là bản đồ phụ thuộc của hệ thống.** Bảng ở tầng 0 là thực thể nền tảng. Bảng ở tầng 6 là bảng phái sinh nhiều nhất — và cũng là bảng khó thay đổi nhất về sau.
2. **Thứ tự `DROP` là thứ tự ngược lại.** Bạn sẽ cần điều này khi viết rollback của migration (module [DDL và migration](../6-operations/01-ddl-and-migrations.md)).
3. **Thứ tự seed dữ liệu test cũng theo đây.** Và thứ tự xóa dữ liệu test là ngược lại — hoặc dùng `TRUNCATE ... CASCADE` nếu bạn chắc chắn về hậu quả.

Nếu bạn gặp **phụ thuộc vòng** (A cần B, B cần A) khi vẽ sơ đồ này, đó là tín hiệu thiết kế: hoặc một trong hai FK nên nullable và thêm sau bằng `ALTER TABLE`, hoặc thiết kế đang thiếu một bảng trung gian.

---

## 8. Bài tập lớn

Đây là bài tập nhiều buổi. Làm theo thứ tự, đừng nhảy.

### Bài 1 — Quyết định và ghi lý do (làm trước khi viết SQL)

Tạo file `docs/database/my-schema-decisions.md`. Với **bốn** quyết định ở mục 2–5, viết:

```markdown
## Quyết định #N: <tên>

**Tôi chọn:** <phương án>
**Vì:** <2-3 câu lý do>
**Tôi chấp nhận đánh đổi:** <cái giá cụ thể>
**Tôi sẽ đổi ý nếu:** <điều kiện cụ thể khiến lựa chọn này thành sai>
```

Dòng cuối là dòng quan trọng nhất và cũng là dòng hay bị bỏ qua. Một quyết định kỹ thuật mà bạn không nêu được điều kiện làm nó sai thì bạn chưa hiểu nó — bạn chỉ đang tin nó.

File này là **artifact thật của nghề**. Nó có tên trong industry: ADR (Architecture Decision Record). Sáu tháng sau, khi ai đó hỏi "sao lại thiết kế thế này?", file này trả lời thay bạn.

<details><summary>Đáp án</summary>

| Quyết định | Mẫu ADR |
| --- | --- |
| Loại sản phẩm | Bảng chung và bảng chi tiết theo loại khi các thuộc tính riêng có ràng buộc rõ. Chấp nhận JOIN. Xem lại khi danh mục mới cần cấu hình liên tục. |
| Biến thể | Bảng nối SKU–option khi cần lọc và xác thực từng option. Chấp nhận thêm bảng và kiểm tra fingerprint. Xem lại nếu luôn chỉ đọc nguyên tập biến thể cùng sản phẩm. |
| Snapshot | Lưu tên/giá/phí và địa chỉ dùng khi đặt đơn. Chấp nhận lưu lặp để tái lập hóa đơn. Xem lại từng trường nếu tham chiếu đến dữ liệu có phiên bản bất biến. |
| Tồn kho | Giữ hàng tổng hợp theo SKU cùng reservation TTL trong transaction. Chấp nhận job dọn và đối soát. Xem lại nếu SKU cực nóng cần phân vùng quota hoặc xử lý qua hàng đợi. |

</details>

### Bài 2 — Viết DDL

Viết toàn bộ schema thành các file migration riêng, theo thứ tự tầng ở mục 7:

```
src/migrations/pg/
  001_extensions.sql          -- pgcrypto nếu cần, citext, btree_gist
  002_users.sql
  003_shops.sql
  004_rbac.sql
  005_categories_products.sql
  006_variations_skus.sql
  007_inventory.sql
  008_carts.sql
  009_discounts.sql
  010_orders.sql
  011_comments.sql
  012_auth_tokens.sql
```

Yêu cầu chất lượng cho **mỗi** file:

- [ ] Mọi cột đã quyết định `NULL`/`NOT NULL` có ý thức
- [ ] Mọi FK có `ON DELETE` tường minh (không dựa vào default)
- [ ] Mọi cột FK có index (tự tạo — module [Khóa và ràng buộc](04-constraints-and-keys.md) mục 6)
- [ ] Mọi constraint có **tên** tường minh
- [ ] Mọi bảng có `created_at`, `updated_at`
- [ ] Tiền là `numeric`, không `float`. Thời gian là `timestamptz`, không `timestamp`
- [ ] Có `COMMENT ON TABLE` cho mọi bảng, và `COMMENT ON COLUMN` cho cột không tự giải thích
- [ ] Mỗi file có phần `-- ROLLBACK` ở cuối (hoặc file `.down.sql` riêng)

<details><summary>Đáp án</summary>

Một bộ migration đạt khi tạo được schema từ database rỗng theo đúng thứ tự và rollback ngược thứ tự trên bản lab. Dùng phần spec ở mục 6–7 làm hợp đồng từng bảng. Ví dụ ở phần tồn kho, `sku_id` vừa là PK vừa là FK đến SKU, nên không cần lặp thêm index đơn cột. Đặt constraint `CHECK (stock_reserved BETWEEN 0 AND stock_on_hand)` cùng `NOT NULL` trên hai cột, tên ràng buộc tường minh và ghi lý do xóa cha. So danh sách FK/index từ catalog sau migration để phát hiện index ghép đã bao phủ cột FK.

</details>

### Bài 3 — Fingerprint chống trùng biến thể

Nếu bạn chọn phương án B ở quyết định #2, giải bài này:

> Làm sao đảm bảo hai SKU của cùng một product không có **cùng tập** `variation_option_id`?

Ba hướng, tự cân:

1. Cột `options_fingerprint text` do app tính (sort các option_id, nối bằng `-`), `UNIQUE (product_id, options_fingerprint)`
2. Cột `option_ids uuid[]` trên `skus` (denormalize) với `UNIQUE (product_id, option_ids)` — nhưng phải sort trước khi lưu, và phải đồng bộ với `sku_options`
3. Trigger `AFTER INSERT/UPDATE` trên `sku_options` tính lại fingerprint

Viết ra ưu/nhược của từng hướng rồi chọn. **Gợi ý về hướng 2:** `UNIQUE` trên array so sánh theo thứ tự phần tử, nên `[a,b]` và `[b,a]` là hai giá trị khác nhau — bạn phải sort. Ai đảm bảo việc sort? Đó chính là vấn đề.

<details><summary>Đáp án</summary>

Fingerprint do app tính dễ triển khai khi mọi writer đi qua cùng API. Chuẩn hóa bằng cách sắp xếp ID và loại trùng, rồi ghi fingerprint và các dòng option trong một transaction. Mảng sinh khóa duy nhất trực tiếp nhưng phải chuẩn hóa và bảo đảm đồng bộ nếu vừa có bảng nối vừa có mảng. Trigger tập trung quy tắc ở DB nhưng phải xử lý cả DELETE, thay SKU và trạng thái trung gian khi sửa nhiều option. Unique `(product_id, fingerprint)` cần kiểm tra trên **tập cuối cùng** của mỗi SKU, kể cả tập rỗng.

</details>

### Bài 4 — Seed dữ liệu thật

Viết `seed.sql` tạo một bối cảnh đầy đủ:

- 3 user (1 admin, 2 shop owner), 2 shop
- 2 category với `attribute_schema` khác nhau
- 1 sản phẩm **không** biến thể (1 SKU)
- 1 sản phẩm **2 trục** biến thể: Màu (Đỏ/Xanh/Đen) × Size (S/M/L) = 9 SKU
- Tồn kho cho mọi SKU, trong đó **1 SKU hết hàng** và **1 SKU đang có reservation**
- 1 giỏ hàng có 3 dòng
- 1 đơn đã hoàn thành, có snapshot giá **khác** giá hiện tại của SKU (để chứng minh snapshot hoạt động)
- 2 mã giảm giá: 1 percentage, 1 fixed_amount, 1 đã hết hạn
- Comment 2 tầng trên một sản phẩm

Đây là bài tập bị đánh giá thấp. Nhưng seed data là nơi bạn phát hiện schema mình thiếu gì — vì bạn buộc phải **điền dữ liệu thật vào từng cột** và sẽ gặp những chỗ "ơ, giá trị này lấy đâu ra?".

Đặc biệt chú ý điều kiện _"đơn có snapshot giá khác giá hiện tại"_. Nếu bạn không tạo được tình huống đó, nghĩa là schema của bạn **chưa snapshot thật** — nó đang tham chiếu.

<details><summary>Đáp án</summary>

Chọn ví dụ 10 SKU với `1 + 3 × 3`. Ghi snapshot giá vào dòng đơn trước, rồi cập nhật giá SKU trong fixture. Kiểm tra query hóa đơn vẫn trả `order_items.unit_price` cũ. Hai mã có thể gồm một mã phần trăm còn hiệu lực và một mã tiền cố định đã hết hạn, đáp ứng cả loại và mốc hạn. Kiểm tra mỗi SKU có một hàng tồn, đúng một hàng hết và một reservation khớp cột tồn đã giữ.

</details>

### Bài 5 — Phá schema, vòng hai

Mở rộng `test_constraints.sql` từ module [Khóa và ràng buộc](04-constraints-and-keys.md). Thêm tối thiểu 15 ca mới, gồm:

```sql
-- Tồn kho
-- 13. UPDATE inventories SET stock_on_hand = -1        → CHECK
-- 14. reservation quantity vượt stock khả dụng          → CHECK hoặc logic
-- 15. reservation với expires_at trong quá khứ          → CHECK? (hay hợp lệ?)

-- Biến thể
-- 16. hai SKU cùng product, cùng tập option             → fingerprint uniq
-- 17. hai SKU is_default cho cùng product               → partial uniq
-- 18. SKU trỏ tới option của product KHÁC               → ⚠️ bạn có chặn được không?

-- Đơn hàng
-- 19. order_item với quantity = 0                       → CHECK
-- 20. order_item với unit_price âm                      → CHECK
-- 21. DELETE user có đơn hàng                           → RESTRICT
-- 22. UPDATE order_items.line_total                     → generated column từ chối

-- Discount
-- 23. discount có ends_at < starts_at                   → CHECK
-- 24. discount percentage với value = 150               → CHECK điều kiện
-- 25. cùng user redeem quá max_uses_per_user            → ? (có chặn được không?)

-- Products
-- 26. product rating_average = 6                        → CHECK
-- 27. product price_min > price_max                     → CHECK
```

**Ca 18 là ca thú vị nhất.** SKU của product A gắn với variation option của product B — dữ liệu vô nghĩa hoàn toàn. FK thông thường **không chặn được** (vì `sku_options.variation_option_id` chỉ cần tồn tại ở `product_variation_options`, không quan tâm nó thuộc product nào).

Bạn có ba hướng: composite FK (cần thêm cột và unique constraint phù hợp), trigger, hoặc chấp nhận và validate ở app. Đây là bài toán thật, và cách bạn giải nó cho thấy bạn hiểu FK sâu đến đâu.

**Ca 25 cũng đáng suy nghĩ**: nếu `max_uses_per_user > 1`, không constraint nào **trên `discount_redemptions`** chặn được, vì nó cần đếm nhiều hàng. Nhưng nếu bạn đã thêm hàng đếm cho mỗi cặp (mã, user) với `CHECK (used_count <= max_uses)` như gợi ý ở mục 6, thì ca này phải bị `CHECK` đó chặn. Còn việc hai request song song không cùng lọt qua thì cần khóa đúng hàng đếm — module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md).

<details><summary>Đáp án</summary>

Ca 13, 16–17, 19–24 và 26–27 phải bị ràng buộc tương ứng từ đề chặn. Ca 15 có thể hợp lệ với dữ liệu lịch sử. Kiểm tra TTL ở nghiệp vụ tạo reservation. Ca 14 cần UPDATE tồn có điều kiện trong cùng transaction với insert reservation. Ca 18 dùng hai FK ghép trên cùng `product_id`, về `(sku_id, product_id)` và `(option_id, product_id)` của hai bảng cha. Ca 25 dùng hàng đếm `(discount_id, user_id)` với giới hạn và cập nhật có điều kiện, rồi ghi redemption cùng transaction. Chạy ca 14 và 25 thêm bằng hai phiên để kiểm tra tranh chấp.

</details>

---

## 9. Checklist review schema

Dùng bảng này để tự review trước khi coi là xong. Đây cũng chính là checklist tôi dùng khi review schema của người khác.

### Tính đúng đắn

- [ ] Mọi bảng có primary key
- [ ] Mọi FK có `ON DELETE` tường minh và **lý do** cho lựa chọn đó
- [ ] Không có cột nullable mà "không biết" không phải trạng thái nghiệp vụ hợp lệ
- [ ] Mọi natural key nghiệp vụ có `UNIQUE` (không chỉ có surrogate `id`)
- [ ] Soft delete đi kèm partial unique index cho mọi cột unique
- [ ] Mọi bất biến nghiệp vụ mà bạn diễn đạt được đã thành constraint
- [ ] Mọi comment mô tả bất biến đã được **thử biến** thành constraint

### Kiểu dữ liệu

- [ ] Không có `float`/`double precision` ở bất kỳ cột tiền nào
- [ ] Không có `timestamp` (chỉ `timestamptz`, hoặc `date` khi đúng)
- [ ] Không có `char(n)` trừ mã ISO cố định
- [ ] `jsonb` (không `json` — trừ cột cố ý lưu nguyên văn từng byte, như body webhook), và mỗi cột jsonb có lý do rõ ràng theo module [Kiểu dữ liệu](03-data-types.md) mục 9
- [ ] Mọi cột array đã qua test 3 câu

### Hiệu năng

- [ ] **Mọi** cột FK có index
- [ ] Mọi query bạn biết mình sẽ chạy đã có index phù hợp (module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) sẽ kiểm chứng)
- [ ] Không có mảng/jsonb nào có thể lớn dần vô hạn
- [ ] Cột dẫn xuất được cache có constraint + kế hoạch đối soát

### Khả năng bảo trì

- [ ] Đặt tên nhất quán tuyệt đối (số nhiều, snake*case, `_id`, `_at`, `is*`)
- [ ] Mọi constraint có tên tường minh, đọc log lỗi là hiểu
- [ ] `COMMENT ON` cho mọi bảng và mọi cột không tự giải thích
- [ ] Có file ADR ghi lại các quyết định và **điều kiện đổi ý**
- [ ] Migration có rollback

### Câu hỏi cuối, và nó là câu khó nhất

> **"Nếu tôi đưa schema này cho một kỹ sư mới, họ có hiểu được nghiệp vụ chỉ bằng cách đọc `\d` từng bảng không?"**

Nếu có → schema của bạn là tài liệu sống.
Nếu không → bạn còn kiến thức nằm ngoài schema, và kiến thức nằm ngoài schema là kiến thức sẽ mất.

---

**Tiếp theo:** chứng minh bạn thiết kế được hệ thống **chưa từng thấy lời giải** — [Capstone thiết kế](./capstones/), bốn nghiệp vụ ngoài e-commerce. Xong ít nhất một capstone là hết L1. Sau đó sang [L2 · Engine Internals — 01 MVCC](../3-engine-internals/01-mvcc.md): bạn đã biết dữ liệu **nên** được tổ chức thế nào, giờ là lúc xem máy **thực sự** lưu nó ra sao.

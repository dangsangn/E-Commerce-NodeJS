# 02 — Database Diagram toàn dự án: từ hiện trạng MongoDB đến thiết kế chuẩn

> Tài liệu này làm ba việc, theo đúng thứ tự một kỹ sư thật sẽ làm khi tiếp quản một hệ thống:
>
> 1. **Vẽ lại đúng hiện trạng** — 13 model MongoDB đang có, không tô hồng
> 2. **Khám bệnh hiện trạng** — chỉ ra chính xác chỗ nào sai và **vì sao** nó sai
> 3. **Dựng thiết kế chuẩn** — sơ đồ quan hệ đầy đủ ~30 bảng, giải thích từng quyết định
>
> **Mục tiêu học:** sau tài liệu này bạn không chỉ có sơ đồ cho dự án này, mà có **phương pháp** để tự dựng sơ đồ cho bất kỳ hệ thống nào.
>
> **Trạng thái:** phần hiện trạng là **thật** (đọc từ code, có link kèm số dòng). Phần thiết kế chuẩn là **đề xuất**. Dự án vẫn đang chạy MongoDB.

---

## Mục lục

1. [Overview — database diagram là gì và vì sao nó quan trọng](#1-overview--database-diagram-là-gì-và-vì-sao-nó-quan-trọng)
2. [Mental model — bản đồ, không phải ảnh chụp](#2-mental-model--bản-đồ-không-phải-ảnh-chụp)
3. [Cách đọc một ERD — ký hiệu chân quạ](#3-cách-đọc-một-erd--ký-hiệu-chân-quạ)
4. [Ba tầng thiết kế: Conceptual → Logical → Physical](#4-ba-tầng-thiết-kế-conceptual--logical--physical)
5. [Tầng 1 — Conceptual: bản đồ 8 vùng nghiệp vụ](#5-tầng-1--conceptual-bản-đồ-8-vùng-nghiệp-vụ)
6. [Hiện trạng — sơ đồ MongoDB as-is](#6-hiện-trạng--sơ-đồ-mongodb-as-is)
7. [Khám bệnh hiện trạng — 9 phát hiện](#7-khám-bệnh-hiện-trạng--9-phát-hiện)
8. [Tầng 2 — Logical: sơ đồ quan hệ toàn dự án](#8-tầng-2--logical-sơ-đồ-quan-hệ-toàn-dự-án)
9. [Mổ xẻ từng cụm bảng](#9-mổ-xẻ-từng-cụm-bảng)
10. [Tầng 3 — Physical: index, kiểu, phân vùng](#10-tầng-3--physical-index-kiểu-phân-vùng)
11. [Data flow — hành trình của một đơn hàng](#11-data-flow--hành-trình-của-một-đơn-hàng)
12. [Bảng đối chiếu đầy đủ: Mongo → Quan hệ](#12-bảng-đối-chiếu-đầy-đủ-mongo--quan-hệ)
13. [Mười hai nguyên tắc rút ra](#13-mười-hai-nguyên-tắc-rút-ra)
14. [Design smells — dấu hiệu thiết kế có mùi](#14-design-smells--dấu-hiệu-thiết-kế-có-mùi)
15. [Phương pháp: tự dựng diagram cho dự án mới](#15-phương-pháp-tự-dựng-diagram-cho-dự-án-mới)
16. [Trade-offs](#16-trade-offs)
17. [Bài tập](#17-bài-tập)

---

## 1. Overview — database diagram là gì và vì sao nó quan trọng

### What

**Database diagram** (thường gọi là ERD — Entity Relationship Diagram) là bản vẽ mô tả:

- Hệ thống lưu **những loại sự vật nào** (entity/bảng)
- Mỗi loại có **những thuộc tính gì** (attribute/cột)
- Các loại **liên hệ với nhau ra sao**, và **với số lượng bao nhiêu** (relationship + cardinality)

### Why — vấn đề nó giải quyết

Không có sơ đồ, kiến thức về cấu trúc dữ liệu tồn tại ở ba nơi và **cả ba đều không đáng tin**:

| Nơi lưu kiến thức | Vì sao không đáng tin |
| --- | --- |
| Trong đầu người viết code | Người đó nghỉ việc, hoặc đơn giản là quên |
| Rải rác trong 13 file model | Phải đọc hết mới thấy bức tranh; quan hệ giữa các file thì **vô hình** |
| Trong tài liệu văn xuôi | Lỗi thời sau 3 tháng, và không ai biết nó đã lỗi thời |

Sơ đồ giải quyết bằng cách đưa **toàn bộ cấu trúc lên một mặt phẳng nhìn được trong 30 giây**. Đó là khác biệt giữa "đọc 13 file rồi tự ghép trong đầu" và "nhìn một hình".

### Vì sao nó đặc biệt quan trọng với dự án này

Dự án này dùng MongoDB với Mongoose. Quan hệ giữa các collection được khai bằng `ref:`:

```ts
sku_product_id: { type: Schema.Types.ObjectId, ref: 'Product' }
```

Nhưng — và đây là điểm mấu chốt — **`ref` không được MongoDB kiểm tra**. Nó chỉ là chú thích cho hàm `populate()` ở tầng ứng dụng. Nghĩa là:

> Cấu trúc quan hệ của hệ thống này **chỉ tồn tại dưới dạng ý định**, không tồn tại dưới dạng ràng buộc.

Khi ý định không được ai kiểm tra, nó **trôi dạt**. Mục 7 sẽ cho bạn thấy nó đã trôi dạt tới mức nào — và đó là lý do dự án cần một sơ đồ ngay bây giờ, không phải sau này.

---

## 2. Mental model — bản đồ, không phải ảnh chụp

Hãy nghĩ về database diagram như **bản đồ thành phố**, không phải ảnh vệ tinh.

Ảnh vệ tinh cho bạn *mọi thứ*: từng viên gạch, từng cái cây. Nó chính xác tuyệt đối và **gần như vô dụng** khi bạn cần tìm đường.

Bản đồ thì **cố ý bỏ bớt**. Bản đồ tàu điện ngầm không vẽ đúng tỉ lệ khoảng cách — nó bóp méo địa lý để làm rõ *thứ bạn cần*: trạm nào nối trạm nào. Nó sai về mặt địa lý và đúng về mặt mục đích.

**Hệ quả quan trọng nhất của mental model này:**

> Một sơ đồ tốt được định nghĩa bởi **thứ nó bỏ đi**, không phải thứ nó chứa.

Vì vậy bạn cần **nhiều bản đồ cho cùng một thành phố**:

| Loại bản đồ | Trả lời câu hỏi | Bỏ đi cái gì |
| --- | --- | --- |
| Bản đồ vùng (conceptual) | "Hệ thống có những mảng nghiệp vụ nào?" | Mọi thuộc tính, mọi bảng phụ |
| Bản đồ đường (logical) | "Bảng nào nối bảng nào, với số lượng bao nhiêu?" | Kiểu dữ liệu cụ thể, index |
| Bản đồ hạ tầng (physical) | "Index ở đâu, dữ liệu lưu thế nào?" | Không bỏ gì — nhưng chỉ xem khi cần |

Đây chính là **ba tầng** ở mục 4. Sai lầm phổ biến nhất của người mới là cố nhét cả ba vào một hình — kết quả là một hình không ai đọc nổi và không trả lời được câu hỏi nào cho ra hồn.

---

## 3. Cách đọc một ERD — ký hiệu chân quạ

Trước khi xem sơ đồ, phải biết đọc ký hiệu. Tài liệu này dùng **crow's foot notation** (ký hiệu chân quạ) — chuẩn phổ biến nhất, và là ký hiệu Mermaid dùng.

### Ký hiệu ở mỗi đầu đường nối

Mỗi đầu của một đường quan hệ mang **hai thông tin**, đọc từ ngoài vào:

```
      ký hiệu xa ─┐ ┌─ ký hiệu gần
                  │ │
        A    ||---o{    B
             ↑↑   ↑↑
   "chính xác 1"  "không hoặc nhiều"
```

| Ký hiệu | Đọc là | Nghĩa |
| --- | --- | --- |
| `\|\|` | exactly one | Bắt buộc đúng 1 |
| `\|o` | zero or one | Tối đa 1, có thể không có |
| `}\|` | one or more | Ít nhất 1 |
| `}o` | zero or more | Bao nhiêu cũng được, kể cả 0 |

**Ký hiệu phía trong (gần entity) là số lượng; ký hiệu phía ngoài là bắt buộc hay không.**

### Đọc thử ba ví dụ từ dự án

```
users ||--o{ shops : "sở hữu"
```
> Một `user` sở hữu **không hoặc nhiều** `shop`. Mỗi `shop` thuộc về **đúng một** `user`.
>
> Dịch sang SQL: `shops.owner_id` là `NOT NULL` (đúng một) và không unique (nhiều shop chung owner được).

```
users ||--o| user_credentials : "có"
```
> Mỗi bản ghi credentials thuộc về **đúng một** user; mỗi user có **tối đa một** bản ghi credentials.
>
> Dịch sang SQL: `user_credentials.user_id` vừa là PK vừa là FK. PK chặn "nhiều hơn một", FK chặn "credentials không có chủ".
>
> ⚠️ Để ý ký hiệu là `||--o|`, **không** phải `||--||`. PK = FK chỉ bảo đảm được chiều **0..1** từ phía `users`: không gì ngăn bạn `INSERT` một user rồi quên `INSERT` credentials. Muốn một–một **bắt buộc cả hai chiều** thật sự, bạn cần một trong hai: (a) gộp về một bảng (cột `NOT NULL`), hoặc (b) FK hai chiều `DEFERRABLE INITIALLY DEFERRED` để hai hàng được insert trong cùng transaction và kiểm tra lúc `COMMIT` (module [Khóa và ràng buộc](04-constraints-and-keys.md) mục 6). Ở dự án này, "user nào cũng có mật khẩu" do luồng đăng ký trong ứng dụng bảo đảm — và sơ đồ nên vẽ đúng điều DB bảo đảm, không phải điều ta mong.

```
products }o--|| categories : "thuộc"
```
> Nhiều `product` thuộc **đúng một** `category`. Một `category` có **không hoặc nhiều** product.
>
> Dịch sang SQL: `products.category_id NOT NULL REFERENCES categories(id)`.

### Ba khái niệm nữa cần biết

**Quan hệ nhiều–nhiều (N–N) không tồn tại ở tầng vật lý.** Nó luôn được hiện thực bằng **một bảng nối** ở giữa:

```
users }o--o{ roles          ← tầng conceptual: nghĩ như vậy
users ||--o{ user_roles }o--|| roles   ← tầng logical: hiện thực như vậy
```

Đây là quy tắc không có ngoại lệ. Khi bạn thấy N–N trong sơ đồ conceptual, bạn biết chắc tầng logical sẽ mọc thêm một bảng.

**Weak entity (thực thể yếu)** — thực thể không tồn tại độc lập được. `order_items` không có nghĩa gì nếu không có `orders`. Dấu hiệu: khóa chính của nó chứa khóa của cha, hoặc FK của nó là `ON DELETE CASCADE`.

**Self-reference (tự tham chiếu)** — bảng trỏ về chính nó, tạo cấu trúc cây:

```
comments ||--o{ comments : "trả lời"
```

### Bảng tra Mermaid

Mọi sơ đồ dưới đây viết bằng Mermaid, render được trên GitHub, VS Code, và hầu hết trình đọc Markdown:

| Mermaid | Nghĩa |
| --- | --- |
| `A \|\|--o{ B` | A một – B nhiều (phổ biến nhất) |
| `A \|\|--\|\| B` | một – một |
| `A }o--o{ B` | nhiều – nhiều |
| `A \|\|--o\| B` | một – tối đa một |
| `PK` | Primary key |
| `FK` | Foreign key |
| `UK` | Unique key |

---

## 4. Ba tầng thiết kế: Conceptual → Logical → Physical

Đây là **phương pháp chuẩn của ngành**, và là phần quan trọng nhất nếu bạn muốn học thiết kế database bài bản. Đừng bỏ qua mục này để nhảy xuống xem hình.

```
┌──────────────────────────────────────────────────────────────────┐
│  TẦNG 1 — CONCEPTUAL  (ngôn ngữ: nghiệp vụ)                     │
│  "Hệ thống quan tâm tới những SỰ VẬT nào?"                      │
│                                                                  │
│  • Chỉ có thực thể + quan hệ. KHÔNG có cột, KHÔNG có kiểu.      │
│  • Người không biết code phải hiểu được.                        │
│  • Ngôn ngữ: "Khách hàng đặt Đơn hàng", không phải "orders.id"  │
│  ➜ Ai làm: Dev + Product/Business. Sản phẩm: sự đồng thuận.     │
└──────────────────────────────────────────────────────────────────┘
                              ↓  thêm thuộc tính, chuẩn hóa, đặt khóa
┌──────────────────────────────────────────────────────────────────┐
│  TẦNG 2 — LOGICAL  (ngôn ngữ: mô hình quan hệ)                  │
│  "Dữ liệu được tổ chức thành bảng nào, nối nhau ra sao?"        │
│                                                                  │
│  • Có bảng, cột, PK/FK, cardinality chính xác.                  │
│  • Đã chuẩn hóa. N–N đã tách thành bảng nối.                    │
│  • VẪN CHƯA phụ thuộc vào PostgreSQL hay MySQL.                 │
│  ➜ Ai làm: Dev. Sản phẩm: sơ đồ dùng để review thiết kế.        │
└──────────────────────────────────────────────────────────────────┘
                              ↓  chọn DBMS, tối ưu cho truy vấn thật
┌──────────────────────────────────────────────────────────────────┐
│  TẦNG 3 — PHYSICAL  (ngôn ngữ: PostgreSQL)                      │
│  "Chạy trên Postgres thì cụ thể thế nào?"                       │
│                                                                  │
│  • Kiểu cụ thể: numeric(12,2), timestamptz, uuid, jsonb         │
│  • Index, partial index, partition, denormalize có chủ đích     │
│  • Đây là tầng DUY NHẤT được phép hy sinh chuẩn hóa vì tốc độ   │
│  ➜ Ai làm: Dev. Sản phẩm: DDL chạy được.                        │
└──────────────────────────────────────────────────────────────────┘
```

> **Một lưu ý để khỏi bối rối:** các sơ đồ "tầng 2" ở mục 8–9 vẫn ghi kiểu `uuid`, `jsonb`, `timestamptz`. Đó là một sự gộp có chủ đích: dự án đã chốt PostgreSQL, nên tôi ghi luôn kiểu physical để khỏi vẽ hai lần. Một sơ đồ logical "thuần" (độc lập DBMS) sẽ chỉ ghi kiểu khái niệm — định danh, tiền, thời điểm, văn bản — và để tầng 3 quyết định chúng thành kiểu cụ thể nào.

### Vì sao phải tách ba tầng — lý do thực dụng

Người mới thường nhảy thẳng vào tầng 3: mở editor, gõ `CREATE TABLE`, vừa gõ vừa nghĩ. Ba hậu quả:

| Hậu quả | Vì sao xảy ra |
| --- | --- |
| Bỏ sót thực thể | Không bao giờ lùi lại nhìn toàn cảnh nên không thấy cái thiếu |
| Trộn lẫn "cần gì" với "tối ưu thế nào" | Denormalize khi chưa biết mình đang denormalize, rồi quên mất |
| Không thảo luận được với người ngoài kỹ thuật | Product owner không đọc được `CREATE TABLE`, nên không ai phát hiện bạn hiểu sai nghiệp vụ |

Hậu quả thứ ba là đắt nhất. **Lỗi hiểu sai nghiệp vụ phát hiện ở tầng 1 tốn 5 phút sửa; phát hiện sau khi có 2 triệu hàng dữ liệu thì tốn một dự án migration.**

### Khi nào cần cả ba tầng, khi nào không

| Tình huống | Làm tầng nào |
| --- | --- |
| Hệ thống mới, nghiệp vụ phức tạp | Cả ba. Tầng 1 bắt buộc có mặt người làm nghiệp vụ |
| Thêm một feature vào hệ thống có sẵn | Tầng 2 + 3 là đủ |
| Sửa một cột, thêm một index | Tầng 3. Đừng bày vẽ |
| Tiếp quản hệ thống lạ (← **chính là ta lúc này**) | **Dựng ngược**: đọc code → vẽ tầng 2 hiện trạng → suy ra tầng 1 → phát hiện lệch |

Cột cuối cùng mô tả đúng việc tài liệu này đang làm, và nó có tên trong ngành: **reverse engineering**. Giá trị lớn nhất của nó không phải là có được sơ đồ, mà là **chỗ mà sơ đồ suy ra được không khớp với nghiệp vụ mong đợi** — đó chính là danh sách bug của bạn. Mục 7 là danh sách đó.

---

## 5. Tầng 1 — Conceptual: bản đồ 8 vùng nghiệp vụ

Bắt đầu từ trên xuống. Trước khi nói về bảng, hãy trả lời: **hệ thống này gồm những mảng nghiệp vụ nào, và chúng phụ thuộc nhau ra sao?**

```mermaid
flowchart TB
    subgraph IAM["🔐 1. Định danh & Phân quyền"]
        U[Người dùng]
        R[Vai trò]
        P[Quyền hạn]
    end

    subgraph MER["🏪 2. Người bán"]
        S[Gian hàng]
    end

    subgraph CAT["📦 3. Danh mục sản phẩm"]
        PR[Sản phẩm]
        VA[Biến thể]
        SK[SKU]
    end

    subgraph INV["🏭 4. Tồn kho"]
        ST[Tồn kho]
        RS[Giữ hàng]
    end

    subgraph CART["🛒 5. Giỏ hàng"]
        C[Giỏ]
    end

    subgraph ORD["🧾 6. Đơn hàng"]
        O[Đơn hàng]
        OI[Dòng đơn]
    end

    subgraph PRM["🎟️ 7. Khuyến mãi"]
        D[Mã giảm giá]
    end

    subgraph SOC["💬 8. Tương tác"]
        CM[Bình luận]
    end

    U -->|sở hữu| S
    S -->|đăng bán| PR
    PR -->|có nhiều| SK
    SK -->|được đếm bởi| ST
    U -->|thêm vào| C
    C -->|chuyển thành| O
    SK -->|được đặt trong| OI
    O -->|gồm| OI
    D -->|áp cho| O
    U -->|viết| CM
    CM -->|về| PR
    R -.->|kiểm soát| PR
    R -.->|kiểm soát| O
    RS -.->|khóa tạm| ST

    style IAM fill:#e8eaf6,stroke:#3f51b5
    style CAT fill:#e0f2f1,stroke:#00897b
    style INV fill:#fff3e0,stroke:#fb8c00
    style ORD fill:#fce4ec,stroke:#d81b60
```

### Đọc được gì từ sơ đồ này

Sơ đồ conceptual không cho bạn biết cách code. Nó cho bạn biết **thứ tự làm việc và ranh giới rủi ro**:

| Quan sát | Hệ quả thực tế |
| --- | --- |
| Vùng 1 và 2 không phụ thuộc ai | → Migrate/xây trước tiên, rủi ro thấp nhất |
| Vùng 6 (Đơn hàng) phụ thuộc gần như tất cả | → Làm cuối cùng, và là vùng cần cẩn thận nhất |
| Vùng 4 (Tồn kho) là nơi duy nhất có "khóa tạm" | → Đây là vùng có tranh chấp đồng thời (xem [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md)) |
| Mũi tên `Giỏ → Đơn hàng` là **chuyển thành**, không phải **là** | → Hai thực thể khác nhau, vòng đời khác nhau. Đây là quyết định thiết kế, giải thích ở mục 9.5 |

Thứ tự phụ thuộc này chính là thứ tự migrate đã đề xuất ở [Tích hợp Node.js](../7-application/01-nodejs-integration.md#6-chiến-lược-migrate-feature-theo-feature). Không phải trùng hợp — **thứ tự phụ thuộc dữ liệu quyết định thứ tự làm việc an toàn.**

---

## 6. Hiện trạng — sơ đồ MongoDB as-is

Giờ vẽ **đúng những gì đang có trong code**, không sửa gì, không tô hồng.

Lưu ý khi đọc: MongoDB có thứ mà mô hình quan hệ không có — **document nhúng** (embedded). Sơ đồ dưới đây dùng quy ước:

- **Đường liền** `-->` : quan hệ qua `ObjectId` + `ref` (chỉ là ý định, **DB không kiểm tra**)
- **Khung `[[...]]`** : mảng/object **nhúng bên trong** document cha
- 🔴 : điểm có vấn đề, giải thích ở mục 7

```mermaid
flowchart TB
    Users["<b>Users</b><br/>usr_email UK<br/>usr_password<br/>usr_status<br/>🔴 usr_roles[ ]"]
    Shops["<b>Shops</b><br/>shop_owner → User<br/>🔴 shop_name (không required)<br/>shop_status"]
    Roles["<b>Roles</b><br/>rol_name<br/>🔴 rol_grants[[resource, actions[ ], attributes]]"]
    Resources["<b>Resources</b><br/>src_name UK"]
    ApiKeys["<b>ApiKeys</b><br/>key UK<br/>🔴 permissions[ ] = '0000'|'1111'|'2222'"]
    KeyTokens["<b>KeyTokens</b><br/>user → User<br/>secretKey<br/>🔴 refreshTokensUsed[ ]"]

    Products["<b>Products</b><br/>🔴 product_shop → <b>User</b>(!)<br/>product_price Decimal128<br/>product_quantity<br/>product_attributes Mixed<br/>isDraft / isPublished / isDeleted<br/>🔴 product_images[[url, public_id]]<br/>🔴 product_variations[[name, options[ ], images[ ]]]<br/>price_min / price_max / sku_count"]
    Clothes["<b>Clothes</b><br/>brand, color, size<br/>product_shop → Shop"]
    Electronics["<b>Electronics</b><br/>manufacturer, model<br/>product_shop → Shop"]
    Skus["<b>Skus</b><br/>sku_code UK<br/>sku_product_id → Product<br/>🔴 sku_shop_id → <b>User</b>(!)<br/>sku_tier_idx[ ]<br/>sku_price Decimal128<br/>sku_default"]

    Inventories["<b>Inventories</b><br/>inven_sku_id → Sku UK<br/>inven_shop_id → Shop<br/>inven_stock<br/>🔴 inven_reservation[ ] (không kiểu)"]

    Carts["<b>Carts</b><br/>🔴 cart_userId → <b>Shop</b>(!) UK<br/>cart_state<br/>🔴 cart_products[[productId, shopId,<br/>price, quantity, name, thumb]]"]

    Orders["<b>Orders</b><br/>order_userId → User<br/>🔴 order_checkout Object<br/>🔴 order_shipping Object<br/>🔴 order_payment Object<br/>🔴 order_products Array (không kiểu)<br/>order_status"]

    Discounts["<b>Discounts</b><br/>discount_code UK<br/>discount_shop_id → Shop<br/>🔴 discount_value Mixed<br/>🔴 discount_users_used[ ]<br/>🔴 discount_product_ids[ ]"]

    Comments["<b>Comments</b><br/>productId → Product<br/>userId → User<br/>parentId → Comment<br/>isDeleted"]

    Users --> Shops
    Users -.->|usr_roles| Roles
    Users --> KeyTokens
    Products -->|product_shop| Users
    Skus -->|sku_product_id| Products
    Skus -->|sku_shop_id| Users
    Inventories -->|inven_sku_id| Skus
    Inventories -->|inven_shop_id| Shops
    Carts -->|cart_userId| Shops
    Orders -->|order_userId| Users
    Discounts -->|discount_shop_id| Shops
    Comments -->|productId| Products
    Comments -->|userId| Users
    Comments -->|parentId| Comments
    Clothes -.-> Shops
    Electronics -.-> Shops
    Roles -.->|"rol_grants.resource<br/>(chuỗi tự do, KHÔNG ref)"| Resources

    style Products fill:#ffebee,stroke:#c62828,stroke-width:2px
    style Carts fill:#ffebee,stroke:#c62828,stroke-width:2px
    style Orders fill:#ffebee,stroke:#c62828,stroke-width:2px
    style Skus fill:#fff8e1,stroke:#f9a825
    style Discounts fill:#fff8e1,stroke:#f9a825
```

### Quan sát đầu tiên, trước khi phân tích sâu

Nhìn sơ đồ trên, ba điều đập vào mắt ngay:

1. **`Shops` gần như bị cô lập.** Nó tồn tại, nhưng `Products` và `Skus` lại trỏ về `Users`. Collection `Shops` đang bị **đi vòng qua**.
2. **`Orders` không nối với gì cả** ngoài `Users`. Không có đường nào tới `Products`, `Skus`, hay `Discounts` — vì mọi thứ đó bị **chôn trong `order_products: Array`** không kiểu.
3. **Rất nhiều khung `[[...]]`.** Tám mảng nhúng, trong đó bốn cái không có giới hạn kích thước.

Ba quan sát này là ba loại vấn đề khác nhau: **lệch tham chiếu**, **mất quan hệ**, và **nhúng quá đà**. Mục 7 mổ từng cái.

---

## 7. Khám bệnh hiện trạng — 9 phát hiện

Đây là phần giá trị nhất của việc vẽ lại sơ đồ. Mỗi phát hiện có: **bằng chứng trong code** → **hậu quả** → **cách chuẩn**.

### 🔴 Phát hiện 1 — Ba quy ước khác nhau cho "ai sở hữu"

Đây là phát hiện nghiêm trọng nhất. Trong cùng một codebase, câu hỏi *"sản phẩm này thuộc gian hàng nào?"* được trả lời theo **ba cách mâu thuẫn nhau**:

| File | Field | Trỏ tới |
| --- | --- | --- |
| [`product/model/index.ts:72`](../../../src/features/product/model/index.ts#L72-L75) | `product_shop` | **`'User'`** |
| [`product/model/sku.model.ts:17`](../../../src/features/product/model/sku.model.ts#L17) | `sku_shop_id` | **`'User'`** |
| [`product/model/index.ts:147`](../../../src/features/product/model/index.ts#L147-L150) | `clothingSchema.product_shop` | **`'Shop'`** |
| [`inventory/models/index.ts:8`](../../../src/features/inventory/models/index.ts#L8) | `inven_shop_id` | **`'Shop'`** |
| [`discount/models/index.ts:50`](../../../src/features/discount/models/index.ts#L50-L53) | `discount_shop_id` | **`'Shop'`** |
| [`cart/model/index.ts:49`](../../../src/features/cart/model/index.ts#L49-L54) | `cart_userId` | **`'Shop'`** (!) — comment ngay trên thừa nhận |

Ba nhóm: một số trỏ `User`, một số trỏ `Shop`, và `cart_userId` thì trỏ `Shop` trong khi tên field nói là `user`.

**Hậu quả:** `populate()` trả về `null` một cách im lặng khi id không thuộc collection được khai. Không lỗi, không cảnh báo — chỉ là dữ liệu biến mất khỏi response. Loại bug này nằm im cho tới khi có người thật bấm vào đúng trang đó.

**Vì sao nó xảy ra được:** vì **không có gì kiểm tra**. Nếu đây là PostgreSQL với `FOREIGN KEY`, lệnh `INSERT` đầu tiên sai đã bị chặn ngay lập tức:

```
ERROR: insert or update on table "products" violates foreign key constraint
DETAIL: Key (shop_id)=(6712...) is not present in table "shops".
```

> **Bài học thiết kế:** một quy ước mà hệ thống không tự kiểm tra được thì **không phải quy ước — nó là hy vọng**. Ràng buộc ở tầng database biến hy vọng thành sự bảo đảm.

**Cách chuẩn:** một cột `shop_id uuid NOT NULL REFERENCES shops(id)`, thống nhất ở mọi bảng. Câu hỏi "ai sở hữu" chỉ có **một** câu trả lời trong toàn hệ thống.

---

### 🔴 Phát hiện 2 — `Orders` đánh mất mọi quan hệ

[`order_products`](../../../src/features/order/model/index.ts#L75-L79) khai là `Array` không kiểu, bên trong chứa (theo comment):

```
[{ shopId, shop_discounts: [{code, shopId}], item_products: [{productId, price, quantity, name, thumb}], ... }]
```

Nghĩa là `shopId`, `productId`, mã giảm giá — **tất cả đều nằm trong một mảng vô định hình**.

**Hậu quả cụ thể, không phải lý thuyết:**

| Câu hỏi nghiệp vụ | Với thiết kế hiện tại |
| --- | --- |
| "Sản phẩm nào bán chạy nhất tháng này?" | Phải tải **mọi** đơn hàng về app, lặp qua từng mảng, tự cộng |
| "Doanh thu theo từng shop?" | Như trên |
| "SKU này đã bán bao nhiêu cái?" | Như trên |
| "Đơn nào chứa sản phẩm vừa bị thu hồi?" | Như trên |

Mỗi câu đều là câu hỏi **bình thường** mà business sẽ hỏi trong tháng đầu vận hành. Và mỗi câu đều đòi tải toàn bộ bảng đơn hàng về ứng dụng.

**Điểm tinh tế — đừng hiểu nhầm:** việc `order_products` **sao chép** `price` và `name` là **đúng**. Hóa đơn phải bất biến; nếu shop tăng giá tuần sau, hóa đơn cũ không được đổi số. Đó gọi là **snapshot** và nó là yêu cầu nghiệp vụ chính đáng.

Cái sai không phải "sao chép", mà là **"sao chép vào một mảng không kiểu"**.

> **Bài học thiết kế:** *"cần bất biến"* và *"cần vô định hình"* là **hai yêu cầu khác nhau**. Rất nhiều người gộp chúng làm một. Bảng `order_items` với các cột `unit_price`, `product_name` vừa bất biến (đã snapshot) vừa có cấu trúc (query được) — bạn được cả hai.

---

### 🔴 Phát hiện 3 — Bốn mảng nhúng có thể lớn vô hạn

| Field | Lớn tới đâu | Bằng chứng |
| --- | --- | --- |
| `discount_users_used` | = số người dùng mã. Campaign lớn: hàng chục nghìn | [discount:46](../../../src/features/discount/models/index.ts#L46-L49) |
| `discount_product_ids` | = số sản phẩm áp mã. Sale toàn shop: hàng nghìn | [discount:68](../../../src/features/discount/models/index.ts#L68-L71) |
| `refreshTokensUsed` | Chỉ tăng, không bao giờ giảm | [keyToken:17](../../../src/features/keyToken/models/index.ts#L17-L20) |
| `inven_reservation` | = số lượt giữ hàng đang chờ | [inventory:13](../../../src/features/inventory/models/index.ts#L13) |

**Ba vấn đề đồng thời, không phải một:**

1. **Kích thước document.** MongoDB giới hạn cứng 16MB/document. Với 50.000 ObjectId (12 byte mỗi cái) bạn chưa chạm trần, nhưng document đã nặng nề và mọi thao tác đọc đều kéo cả cục.

2. **Chi phí ghi.** Thêm 1 phần tử vào mảng 50.000 phần tử = ghi lại **toàn bộ** document. Không phải ghi thêm 12 byte.

3. **Tranh chấp ghi — nghiêm trọng nhất.** 200 người cùng áp mã giảm giá trong một đợt flash sale = 200 thao tác ghi vào **cùng một document**. Chúng phải xếp hàng chờ nhau. Đây là điểm nghẽn xuất hiện **đúng lúc bạn có nhiều khách nhất**.

**Cách chuẩn:** mỗi mảng thành một bảng. 200 người áp mã = 200 `INSERT` vào **200 hàng khác nhau** — chúng không hề đụng nhau.

> **Bài học thiết kế:** hỏi *"mảng này có trần trên không, và trần đó do đâu mà có?"* Nếu trần đến từ **quy luật nghiệp vụ** (tối đa 3 trục biến thể) thì nhúng được. Nếu trần đến từ **hy vọng** ("chắc không ai dùng nhiều thế đâu") thì phải tách bảng.

---

### 🔴 Phát hiện 4 — `Shops` bị đi vòng qua

`Shops` tồn tại với đầy đủ `shop_owner`, `shop_name`, `shop_status`. Nhưng `Products` và `Skus` lại trỏ thẳng về `Users`.

Nghĩa là hệ thống có **hai mô hình người bán cùng lúc**: một cái chính thức (collection `Shops`), một cái ngầm (`User` đóng vai shop).

**Hậu quả:** không trả lời được *"gian hàng này có bao nhiêu sản phẩm?"* bằng một truy vấn — vì `Product` không biết `Shop` nào, chỉ biết `User` nào. Và nếu một user mở **hai** gian hàng, mô hình này sụp đổ hoàn toàn.

**Câu hỏi thiết kế phải trả lời trước khi sửa:** *một user có được mở nhiều shop không?*

| Nếu | Thì |
| --- | --- |
| Một user = một shop (mãi mãi) | Bỏ hẳn `Shops`, gộp field vào `Users`. Đơn giản hơn |
| Một user có thể nhiều shop | Giữ `Shops`, và **mọi thứ thuộc gian hàng phải trỏ `shop_id`**, không phải `user_id` |

Thiết kế ở mục 8 chọn phương án thứ hai, vì marketplace thường phát triển theo hướng đó. Nhưng đây là **quyết định nghiệp vụ**, không phải kỹ thuật — và nó phải được quyết dứt khoát, không để lửng lơ như hiện tại.

---

### 🔴 Phát hiện 5 — Giỏ hàng sao chép dữ liệu sản phẩm

[`cartProductSchema`](../../../src/features/cart/model/index.ts#L13-L45) lưu `price`, `name`, `thumb` — bản sao từ `Products`.

**Hậu quả:** shop đổi tên sản phẩm hoặc đổi giá → 5.000 giỏ hàng đang chứa nó vẫn hiện **thông tin cũ, vĩnh viễn**. Khách thấy giá 199k trong giỏ, tới bước thanh toán mới biết giá thật là 249k.

**So sánh với Phát hiện 2 — đây là chỗ dễ nhầm nhất trong toàn bộ tài liệu:**

| | Giỏ hàng | Đơn hàng |
| --- | --- | --- |
| Bản chất | **Tham chiếu tới hiện tại** | **Bản ghi của quá khứ** |
| Câu hỏi nó trả lời | "Tôi *đang* định mua gì?" | "Tôi *đã* mua gì, giá bao nhiêu?" |
| Giá đổi thì sao? | **Phải** cập nhật theo | **Không được** đổi |
| Kết luận | **Chuẩn hóa** — chỉ giữ `sku_id` + `quantity` | **Snapshot** — sao chép giá và tên |

Hiện tại dự án làm **ngược cả hai**: giỏ hàng thì snapshot (sai), đơn hàng thì snapshot vào mảng không kiểu (đúng ý định, sai cách làm).

> **Bài học thiết kế:** trước khi quyết định sao chép hay tham chiếu, hỏi *"bản ghi này mô tả **hiện tại** hay **quá khứ**?"* Hiện tại → tham chiếu. Quá khứ → sao chép.

---

### 🔴 Phát hiện 6 — Một bất biến chỉ được ghi trong comment

[`sku.model.ts:22`](../../../src/features/product/model/sku.model.ts#L22-L23) viết:

```ts
// Exactly 1 SKU/SPU with sku_default = true — SKU displayed when the page is first opened
sku_default: { type: Boolean, default: false },
```

Comment **hứa** một luật. Nhưng không có gì thực thi nó. Không có chỉ mục unique, không có validation. Một sản phẩm có thể có 0, 1, hoặc 12 SKU mặc định.

Tương tự, `discount_start_date` và `discount_end_date` ([discount:30-37](../../../src/features/discount/models/index.ts#L30-L37)) không có gì đảm bảo `end > start`. Bạn tạo được mã giảm giá kết thúc **trước khi** bắt đầu — và bug sẽ biểu hiện thành "mã không dùng được", khiến bạn đi tìm lỗi trong logic thay vì trong dữ liệu.

**Cách chuẩn — biến lời hứa thành sự bảo đảm:**

```sql
-- "Tối đa một SKU mặc định cho mỗi sản phẩm"
CREATE UNIQUE INDEX skus_one_default_per_product
  ON skus (product_id) WHERE is_default AND deleted_at IS NULL;

-- "Ngày kết thúc phải sau ngày bắt đầu"
ALTER TABLE discounts ADD CONSTRAINT discounts_date_range_check
  CHECK (ends_at > starts_at);
```

> **Bài học thiết kế — nguyên tắc đáng nhớ nhất tài liệu này:**
>
> Khi bạn viết một comment mô tả bất biến dữ liệu, hãy dừng lại và hỏi: ***"cái này có thể là một constraint không?"***
>
> Comment là **tài liệu có thể sai**. Constraint là **tài liệu không thể sai** — vì nếu nó sai thì hệ thống báo lỗi ngay.

---

### 🟡 Phát hiện 7 — Ba collection cho ba loại sản phẩm, làm dở dang

Có `Products`, `Clothes`, `Electronics` — ba collection song song. **Đồng thời** `Products` lại có `product_attributes: Mixed` ([product:76](../../../src/features/product/model/index.ts#L76-L79)) cũng để chứa thuộc tính riêng theo loại.

Hai cơ chế cho cùng một mục đích, và không cơ chế nào hoàn chỉnh. `Clothes`/`Electronics` không có gì nối chúng với `Products` — chúng chỉ có `product_shop`, không có `product_id`.

Đây là dấu hiệu của một quyết định thiết kế **bị bỏ dở giữa chừng**. [Workshop thiết kế schema mục 2](05-schema-design-workshop.md#2-quyết-định-1-ba-loại-sản-phẩm--table-inheritance) phân tích bốn phương án và khuyến nghị một cách dứt điểm.

---

### 🟡 Phát hiện 8 — Ba cột cho cùng một trạng thái

[`Products`](../../../src/features/product/model/index.ts) có `isDraft`, `isPublished`, `isDeleted`, **và** `deletedAt`.

**Vấn đề 1 — `isDraft` + `isPublished`:** hai boolean tạo ra **bốn** tổ hợp, nhưng chỉ **hai** có nghĩa. `isDraft=true, isPublished=true` nghĩa là gì? Không ai biết, và dữ liệu đó **sẽ** xuất hiện.

**Vấn đề 2 — `isDeleted` + `deletedAt`:** hai nguồn sự thật cho cùng một câu hỏi. Chúng sẽ lệch nhau, và khi lệch thì tin cái nào?

**Cách chuẩn:**
```sql
status text NOT NULL DEFAULT 'draft'
  CHECK (status IN ('draft', 'published', 'archived')),   -- một cột, ba trạng thái hợp lệ
deleted_at timestamptz NULL                                -- NULL = còn sống, có giá trị = đã xóa lúc nào
```

Ít cột hơn, **nhiều thông tin hơn** (biết cả thời điểm xóa), và không tồn tại trạng thái vô nghĩa.

> **Bài học thiết kế:** khi hai cột boolean cùng mô tả một khía cạnh, hãy đếm số tổ hợp. Nếu có tổ hợp vô nghĩa, chúng phải là **một cột trạng thái**.

---

### 🟡 Phát hiện 9 — Tiền được biểu diễn theo hai cách

| Field | Kiểu |
| --- | --- |
| [`sku_price`](../../../src/features/product/model/sku.model.ts#L20) | `Decimal128` (thập phân chính xác) |
| [`product_price`](../../../src/features/product/model/index.ts#L59-L62) | `Decimal128` |
| [`cartProduct.price`](../../../src/features/cart/model/index.ts#L25-L28) | **`Number`** (float 64-bit) |
| `order_checkout.*` | Nằm trong `Object`, không kiểu |

Một luồng dữ liệu duy nhất — giá từ SKU → vào giỏ → tính tổng → ghi vào đơn — đi qua **ba cách biểu diễn khác nhau**, trong đó có một cái là dấu phẩy động.

`0.1 + 0.2 !== 0.3` trong JavaScript. Sai số một lần thì nhỏ; nhưng tiền thì được **cộng dồn** qua hàng nghìn dòng đơn, và cuối tháng kế toán không đối chiếu được.

**Cách chuẩn:** `numeric(12,2)` ở **mọi** cột tiền, không ngoại lệ. Chi tiết ở [Kiểu dữ liệu mục 2](03-data-types.md#2-tiền--kiểu-quan-trọng-nhất-và-cũng-bị-làm-sai-nhiều-nhất).

---

### Tổng kết khám bệnh

| # | Phát hiện | Mức độ | Nguyên nhân gốc |
| --- | --- | --- | --- |
| 1 | Ba quy ước "ai sở hữu" | 🔴 Nghiêm trọng | Không có FK để phát hiện lệch |
| 2 | `Orders` mất mọi quan hệ | 🔴 Nghiêm trọng | Nhầm "bất biến" với "vô định hình" |
| 3 | Bốn mảng lớn vô hạn | 🔴 Nghiêm trọng | Nhúng theo thói quen, không xét trần trên |
| 4 | `Shops` bị đi vòng qua | 🔴 Nghiêm trọng | Quyết định nghiệp vụ chưa dứt khoát |
| 5 | Giỏ hàng sao chép dữ liệu | 🟠 Trung bình | Nhầm "hiện tại" với "quá khứ" |
| 6 | Bất biến chỉ ghi trong comment | 🟠 Trung bình | Không biết DB diễn đạt được luật đó |
| 7 | Table inheritance dở dang | 🟡 Nhẹ | Quyết định bỏ giữa chừng |
| 8 | Ba cột một trạng thái | 🟡 Nhẹ | Thêm cột dần theo nhu cầu, không rà lại |
| 9 | Tiền hai kiểu | 🟡 Nhẹ | Không có quy ước chung |

**Điểm chung của phát hiện 1, 3, 4, 6:** tất cả đều là loại lỗi mà **PostgreSQL sẽ không cho phép tồn tại**. Đó không phải quảng cáo cho PostgreSQL — đó là minh họa cho một nguyên tắc rộng hơn: *hệ thống nào tự kiểm tra được tính đúng đắn của mình thì không trôi dạt.*

---

## 8. Tầng 2 — Logical: sơ đồ quan hệ toàn dự án

Giờ là thiết kế chuẩn. 12 collection ban đầu trở thành **32 bảng nghiệp vụ** (cộng 2 bảng hạ tầng).

Nghe như phức tạp hơn nhiều. Thực tế ngược lại: **mỗi bảng đơn giản hơn hẳn**, và mỗi luật nghiệp vụ có **một chỗ rõ ràng** để đặt.

> **Nếu bạn đã đọc [Từ document sang quan hệ](01-mongo-to-relational.md), bạn sẽ thấy ở đó tôi nói "~20 bảng" còn ở đây là 32.** Con số tăng lên là có thật, không phải lỗi đánh máy — và bản thân nó là một bài học.
>
> Module [Từ document sang quan hệ](01-mongo-to-relational.md) là **bản phác thảo nhanh** để bạn nắm nguyên tắc. Doc này là **mô hình logic đầy đủ**, nên nó bổ sung 12 bảng mà bản phác thảo bỏ qua: `user_credentials`, `categories`, `warehouses`, `checkouts`, `order_shipments`, `order_discounts`, `product_variation_options`, `sku_options`, `key_token_used_tokens`, `api_keys`, cộng 2 bảng hạ tầng `outbox_events` và `idempotency_keys`.
>
> **Bài học:** số bảng **luôn tăng** khi bạn đi từ phác thảo sang mô hình đầy đủ. Nếu ước lượng ban đầu của bạn không tăng chút nào, đó là dấu hiệu bạn chưa hỏi đủ câu hỏi khó — chứ không phải bạn đã phác thảo giỏi.

### Sơ đồ tổng quan — chỉ quan hệ

```mermaid
erDiagram
    users ||--o| user_credentials : "có"
    users ||--o{ user_roles : ""
    roles ||--o{ user_roles : ""
    roles ||--o{ role_grants : ""
    resources ||--o{ role_grants : ""
    users ||--o{ key_tokens : ""
    key_tokens ||--o{ key_token_used_tokens : ""

    users ||--o{ shops : "sở hữu"
    shops ||--o{ products : "đăng bán"
    categories ||--o{ products : "phân loại"
    products ||--o{ product_images : ""
    products ||--o{ product_variations : ""
    product_variations ||--o{ product_variation_options : ""
    products ||--|{ skus : "có ít nhất 1"
    skus ||--o{ sku_options : ""
    product_variation_options ||--o{ sku_options : ""

    warehouses ||--o{ inventories : ""
    skus ||--o{ inventories : "được đếm bởi (mỗi kho 1 dòng)"
    inventories ||--o{ inventory_reservations : "giữ tạm"

    users ||--o{ carts : ""
    carts ||--o{ cart_items : ""
    skus ||--o{ cart_items : ""

    users ||--o{ checkouts : ""
    checkouts ||--|{ orders : "tách theo shop"
    shops ||--o{ orders : ""
    orders ||--|{ order_items : ""
    skus |o--o{ order_items : "tham chiếu gốc"
    orders ||--o{ order_discounts : ""
    orders ||--o| order_shipments : ""

    shops ||--o{ discounts : ""
    discounts ||--o{ discount_products : ""
    products ||--o{ discount_products : ""
    discounts ||--o{ discount_redemptions : ""
    users ||--o{ discount_redemptions : ""
    orders ||--o{ discount_redemptions : ""

    products ||--o{ comments : ""
    users ||--o{ comments : "viết"
    comments ||--o{ comments : "trả lời"
```

### Bản đồ ASCII — dùng khi Mermaid không render

```
TẦNG 0 ─ không phụ thuộc ai
  users ─────┬─── user_credentials (1-1)
             │
  resources  │   categories   warehouses
             │
TẦNG 1       ▼
  roles ──< role_grants >── resources
  users ──< user_roles >── roles
  users ──< key_tokens ──< key_token_used_tokens
  users ──< shops
             │
TẦNG 2       ▼
  shops ──< products ──┬──< product_images
                       ├──< product_variations ──< product_variation_options
                       ├──< comments (tự tham chiếu: parent_id)
                       └──< skus ──┬──< sku_options >── product_variation_options
                                   ├──< inventories (1 dòng/kho) ──< inventory_reservations
                                   ├──< cart_items
                                   └──< order_items
TẦNG 3
  users ──1 carts ──< cart_items
  shops ──< discounts ──┬──< discount_products >── products
                        └──< discount_redemptions
TẦNG 4
  users ──< checkouts ──< orders ──┬──< order_items
                                   ├──< order_discounts
                                   └──1 order_shipments

HẠ TẦNG (không nối nghiệp vụ)
  outbox_events · idempotency_keys · schema_migrations

Ký hiệu:  ──<  một-nhiều      >──<  nhiều-nhiều qua bảng nối      ──1  một-một
```

**Thứ tự tầng này không phải để trang trí.** Nó là thứ tự bắt buộc khi `CREATE TABLE` (khóa ngoại yêu cầu bảng cha có trước), thứ tự khi seed dữ liệu, và thứ tự **ngược lại** khi `DROP`. Nó cũng là bản đồ rủi ro: bảng ở tầng càng sâu thì càng khó thay đổi về sau.

---

## 9. Mổ xẻ từng cụm bảng

Mỗi cụm: sơ đồ chi tiết → bảng giải thích → **quyết định thiết kế và lý do**.

> ⚠️ **Cảnh báo spoiler.** Mục này cho sẵn đáp án của bốn quyết định mà [Workshop thiết kế schema](05-schema-design-workshop.md) yêu cầu bạn **tự chọn trước khi đọc khuyến nghị**: mảng toạ độ hay `sku_options` (9.3), mô hình tồn kho (9.4), tách đơn theo shop (9.5), và các bẫy của khuyến mãi/bình luận (9.6–9.7). Nếu bạn sẽ làm workshop, hãy làm nó **trước**, rồi quay lại đây so đáp án. Nếu bạn chỉ cần bức tranh toàn cảnh để làm việc với dự án, cứ đọc tiếp.

### 9.1 — Định danh & Phân quyền

```mermaid
erDiagram
    users ||--o| user_credentials : ""
    users ||--o{ user_roles : ""
    roles ||--o{ user_roles : ""
    roles ||--o{ role_grants : ""
    resources ||--o{ role_grants : ""
    users ||--o{ key_tokens : ""
    key_tokens ||--o{ key_token_used_tokens : ""

    users {
        uuid id PK
        text email "UK qua lower(email), chỉ khi chưa xóa"
        text phone "NULL được"
        varchar name
        text status "CHECK active|pending|block"
        bool is_verified
        date date_of_birth "date, KHÔNG timestamptz"
        timestamptz deleted_at "NULL = còn hoạt động"
    }
    user_credentials {
        uuid user_id PK "vừa PK vừa FK"
        text password_hash "bcrypt/argon2: salt nằm sẵn trong chuỗi hash"
    }
    roles {
        uuid id PK
        text name UK
        text status
    }
    user_roles {
        uuid user_id PK "PK ghép"
        uuid role_id PK
        timestamptz granted_at "thuộc tính của QUAN HỆ"
        uuid granted_by FK
    }
    resources {
        uuid id PK
        text name UK "products, orders, users"
    }
    role_grants {
        uuid id PK
        uuid role_id FK
        uuid resource_id FK "FK thật, không phải chuỗi"
        text actions "text[] hoặc bảng con"
        text attributes
    }
    key_tokens {
        uuid id PK
        uuid user_id FK
        text secret_key
        text refresh_token
        timestamptz expires_at
    }
    key_token_used_tokens {
        bigint id PK "bigint: bảng log lớn nhanh"
        uuid key_token_id FK
        text token
        timestamptz used_at
    }
```

**Bốn quyết định và lý do:**

| Quyết định | Vì sao |
| --- | --- |
| Tách `user_credentials` thành bảng riêng | Mongoose dùng `select: false` để giấu mật khẩu. PostgreSQL **không có** cơ chế tương đương trực tiếp — quyền cấp cột (`GRANT SELECT (cột, ...)`) là thứ gần nhất, nhưng nó phân quyền theo **role DB** chứ không phải "mặc định không trả về", và dễ cấu hình sai ([Kiểu dữ liệu](03-data-types.md) mục 10). Tách bảng biến "kỷ luật đừng `SELECT *`" thành **cấu trúc** — `SELECT * FROM users` không thể rò rỉ hash |
| `user_roles` dùng PK ghép `(user_id, role_id)` | Vừa định danh hàng, vừa **chặn gán trùng** — một dòng code, hai bảo đảm. Thêm cột `id` vào đây là dư thừa và còn *cho phép* dữ liệu trùng nếu quên UNIQUE |
| `user_roles` có `granted_at`, `granted_by` | Mảng `usr_roles: [ObjectId]` không có chỗ nào chứa được thông tin này. Bảng nối cho bạn **nhật ký cấp quyền miễn phí** |
| `role_grants.resource_id` là FK thật | Hiện tại `rol_grants.resource` là **chuỗi tự do** — gõ sai `"prodcuts"` thì im lặng mất quyền. FK chặn ngay |

> **Bài học chung:** khi chuyển một mảng `[ObjectId]` thành bảng nối, hãy tự hỏi *"quan hệ này có thuộc tính riêng không?"* — ai cấp, cấp lúc nào, hết hạn khi nào. Câu trả lời thường là **có**, và đó là giá trị mà mảng không bao giờ chứa được.

---

### 9.2 — Người bán & Danh mục

```mermaid
erDiagram
    users ||--o{ shops : "sở hữu"
    shops ||--o{ products : "đăng bán"
    categories ||--o{ products : "phân loại"
    products ||--o{ product_images : ""

    shops {
        uuid id PK
        uuid owner_id FK "RESTRICT: không xóa user còn shop"
        varchar name "NOT NULL - hiện Mongo cho phép rỗng"
        text slug UK
        text status "CHECK active|inactive"
        timestamptz deleted_at
    }
    categories {
        uuid id PK
        text code UK "CLOTHING, ELECTRONICS..."
        text name
        jsonb attribute_schema "mô tả thuộc tính hợp lệ của loại"
    }
    products {
        uuid id PK
        uuid shop_id FK "RESTRICT"
        uuid category_id FK
        text name
        text slug
        text description
        jsonb attributes "thuộc tính động theo category"
        text status "draft|published|archived - GỘP 2 boolean"
        numeric rating_average "numeric(2,1): tự làm tròn 1 số lẻ"
        int rating_count
        numeric price_min "CACHE từ skus"
        numeric price_max "CACHE từ skus"
        int sku_count "CACHE từ skus"
        timestamptz deleted_at
    }
    product_images {
        uuid id PK
        uuid product_id FK "CASCADE"
        text url
        text public_id
        int position
    }
```

**Bốn quyết định và lý do:**

| Quyết định | Vì sao |
| --- | --- |
| `products.shop_id` → `shops`, **không phải** `users` | Sửa Phát hiện 1 và 4. Một câu trả lời duy nhất cho "ai sở hữu" |
| Bỏ `price` và `quantity` khỏi `products` | Giá và tồn thuộc **SKU**, không thuộc SPU. Một chiếc áo không có "một giá" — size S và size XL có thể khác giá |
| `categories.attribute_schema` là jsonb | Cho phép **thêm ngành hàng mới không cần migration**. Đây là phương án lai được phân tích ở [Workshop thiết kế schema](05-schema-design-workshop.md#2-quyết-định-1-ba-loại-sản-phẩm--table-inheritance) |
| `price_min`/`price_max`/`sku_count` là **cache có chủ đích** | Trang danh sách hiện "từ 199k" cho 40 sản phẩm mỗi lần tải. Tính `MIN(price)` 40 lần mỗi lần tải trang là chi phí không đáng trả |

> **Về cache — điểm quan trọng:** ba cột này **vi phạm chuẩn hóa một cách có ý thức**. Đó là hợp lệ ở tầng physical, với ba điều kiện bắt buộc: (1) có ràng buộc chặn giá trị vô nghĩa, (2) có job đối soát định kỳ so với giá trị thật, (3) **được ghi lại là quyết định có chủ đích**, không phải tai nạn.
>
> Khác biệt giữa "denormalize" và "dữ liệu lệch" chỉ nằm ở ba điều kiện đó.

---

### 9.3 — Biến thể & SKU

Đây là cụm phức tạp nhất về mặt mô hình hóa. Bài toán: *một chiếc áo có 3 màu × 4 size = 12 thứ bán được, nhưng chỉ **một** trang sản phẩm, **một** mô tả, **một** chùm đánh giá.*

```mermaid
erDiagram
    products ||--o{ product_variations : "trục biến thể"
    product_variations ||--o{ product_variation_options : "giá trị"
    products ||--|{ skus : "có ít nhất 1"
    skus ||--o{ sku_options : ""
    product_variation_options ||--o{ sku_options : ""

    product_variations {
        uuid id PK
        uuid product_id FK "CASCADE"
        text name "Màu sắc | Kích cỡ"
        int position "0, 1, 2 - tối đa 3 trục"
    }
    product_variation_options {
        uuid id PK
        uuid variation_id FK "CASCADE"
        text value "Đỏ | Xanh | S | M | L"
        int position
    }
    skus {
        uuid id PK
        uuid product_id FK "CASCADE"
        text code UK "mã kho người đọc được"
        numeric price "numeric(12,2)"
        bool is_default "partial UNIQUE: tối đa 1/product"
        text options_fingerprint "chặn 2 SKU trùng tổ hợp"
        timestamptz deleted_at
    }
    sku_options {
        uuid sku_id PK "PK ghép"
        uuid variation_option_id PK
    }
```

**Vì sao có `sku_options` mà không dùng mảng toạ độ**

Thiết kế hiện tại dùng [`sku_tier_idx: [Number]`](../../../src/features/product/model/sku.model.ts#L19) — toạ độ trong ma trận biến thể. `[0, 1]` nghĩa là "option thứ 0 của trục 0, option thứ 1 của trục 1".

Cách này gọn, và là cách các sàn lớn dùng ở tầng API. Nhưng nó có một điểm yếu chết người:

> **Ý nghĩa của `[0, 1]` phụ thuộc vào thứ tự phần tử trong mảng của một document khác.**

Shop xóa màu "Đỏ" khỏi danh sách option → **mọi toạ độ phía sau nó lệch một bậc** → toàn bộ SKU của sản phẩm đó trỏ sai màu. Và không có ràng buộc nào phát hiện được, vì `[0, 1]` vẫn là một mảng số hợp lệ.

| | Mảng toạ độ | Bảng nối `sku_options` |
| --- | --- | --- |
| Chặn 2 SKU trùng tổ hợp | ✅ Một dòng `UNIQUE` | ⚠️ Cần cột fingerprint |
| Shop **xóa** một option | 💥 Lệch toàn bộ, im lặng | ✅ FK chặn hoặc cascade đúng |
| Shop **đổi thứ tự** trục | 💥 Lệch toàn bộ, im lặng | ✅ Không ảnh hưởng |
| "Tìm sản phẩm màu Đỏ" | 💥 Gần như không làm được | ✅ Một câu JOIN |

Đổi **một ràng buộc đơn giản** lấy **tính đúng đắn khi dữ liệu thay đổi** — với tôi đó là cái đổi có lời, vì lỗi lệch toạ độ là loại **âm thầm và không phát hiện tự động được**, còn lỗi SKU trùng thì lộ ra ngay.

*Nếu bạn vẫn chọn mảng toạ độ, đó là lựa chọn hợp lệ — với điều kiện cấm xóa và cấm đổi thứ tự option ở tầng nghiệp vụ. Nhưng phải **viết luật đó ra**, đừng để nó là kiến thức truyền miệng.*

---

### 9.4 — Tồn kho ⭐ cụm quan trọng nhất

Đây là nơi **tiền thật bị mất khi thiết kế sai**. Bán 100 chiếc áo khi kho chỉ có 80 = 20 khách bị hủy đơn.

```mermaid
erDiagram
    warehouses ||--o{ inventories : ""
    skus ||--o{ inventories : ""
    inventories ||--o{ inventory_reservations : ""
    orders ||--o{ inventory_reservations : ""

    warehouses {
        uuid id PK
        text code UK
        text name
        text address
    }
    inventories {
        uuid sku_id PK "PK ghép (sku_id, warehouse_id)"
        uuid warehouse_id PK "1 SKU x 1 kho = 1 dòng"
        int stock_on_hand "CHECK >= 0"
        int stock_reserved "CHECK 0 <= reserved <= on_hand"
        int available "GENERATED: on_hand - reserved"
    }
    inventory_reservations {
        uuid id PK
        uuid sku_id FK "FK ghép (sku_id, warehouse_id)"
        uuid warehouse_id FK
        uuid order_id FK "NULL khi mới giữ"
        int quantity "CHECK > 0"
        text status "held|committed|released|expired"
        timestamptz expires_at "TTL 15 phút"
        timestamptz created_at
    }
```

**Vì sao PK là `(sku_id, warehouse_id)` chứ không phải `sku_id`.** Có bảng `warehouses` nghĩa là một SKU có thể nằm ở **nhiều** kho — mỗi kho một con số tồn riêng. PK chỉ là `sku_id` ("1 SKU = 1 dòng") thì mỗi SKU chỉ thuộc **một** kho, và bảng `warehouses` thành vô nghĩa. Nếu nghiệp vụ thật chỉ có một kho, cách nhất quán là bỏ hẳn `warehouses` + `warehouse_id` và để `sku_id` làm PK — đó là câu hỏi thiết kế số 1 ở [Workshop thiết kế schema](05-schema-design-workshop.md#câu-hỏi-thiết-kế-phải-trả-lời). Đừng giữ nửa vời cả hai.

**Vì sao cần cả bảng `inventory_reservations` lẫn cột `stock_reserved`**

Nhìn qua thì đây là dữ liệu trùng lặp. Nhưng hai thứ này phục vụ hai mục đích khác nhau:

| Thành phần | Vai trò |
| --- | --- |
| Bảng `inventory_reservations` | **Nguồn sự thật.** Ai giữ, bao nhiêu, cho đơn nào, tới khi nào. Có TTL, có nhật ký để tra khi khiếu nại |
| Cột `stock_reserved` | **Cache đọc nhanh + điểm đồng bộ hóa.** Trang sản phẩm hỏi "còn hàng không?" rất nhiều lần |
| `CHECK (stock_reserved <= stock_on_hand)` | **Lưới an toàn.** Nếu logic ứng dụng sai ở đâu đó, DB chặn ngay thay vì để lệch âm thầm |

Lý do thứ hai tinh tế hơn vẻ ngoài: cột `stock_reserved` nằm trên **một hàng duy nhất** của bảng `inventories` (một SKU ở một kho). Điều đó biến bài toán *"tổng các reservation không được vượt tồn kho"* — vốn là bài toán trên **một tập hàng**, rất khó khóa đúng — thành bài toán trên **một hàng**, vốn dễ khóa đúng.

Nghĩa là `stock_reserved` không chỉ là tối ưu tốc độ; nó là **điểm serialize** của toàn bộ luồng bán hàng. Chi tiết cơ chế ở [Transaction và concurrency mục 5](../4-transactions/01-transactions-and-concurrency.md#5-ba-cách-chống-oversell--chọn-cái-nào).

> **Bài học thiết kế — mẫu lặp lại nhiều nơi:**
>
> **Bảng chi tiết** làm nguồn sự thật · **cột tổng hợp** làm cache · **constraint** làm lưới an toàn · **job đối soát** làm giám sát.
>
> Nhận ra mẫu này và bạn dùng lại được ngay cho `discount_uses_count`, `cart_count_product`, `product_sku_count`, `rating_average` — cả bốn đều là **cùng một bài toán**.

---

### 9.5 — Giỏ hàng & Đơn hàng

```mermaid
erDiagram
    users ||--o{ carts : ""
    carts ||--o{ cart_items : ""
    skus ||--o{ cart_items : ""
    users ||--o{ checkouts : ""
    checkouts ||--|{ orders : "TÁCH theo shop"
    shops ||--o{ orders : ""
    orders ||--|{ order_items : ""
    skus |o--o{ order_items : ""
    orders ||--o| order_shipments : ""

    carts {
        uuid id PK
        uuid user_id FK "partial UNIQUE khi state=active"
        text state "active|pending|completed|failed"
    }
    cart_items {
        uuid id PK
        uuid cart_id FK "CASCADE"
        uuid sku_id FK
        int quantity "CHECK > 0"
        numeric price_seen_at_add "CHỈ để cảnh báo giá đổi"
    }
    checkouts {
        uuid id PK
        uuid user_id FK
        numeric grand_total
        text idempotency_key UK
    }
    orders {
        uuid id PK
        uuid checkout_id FK
        uuid shop_id FK "1 đơn = 1 shop"
        text order_number UK "ORD-20260911-00042"
        text status "enum có THỨ TỰ nghiệp vụ"
        numeric subtotal
        numeric discount_total
        numeric shipping_fee
        numeric total_amount
        text payment_method
    }
    order_items {
        uuid id PK
        uuid order_id FK "CASCADE"
        uuid sku_id FK "SET NULL - snapshot vẫn đủ"
        text product_name "SNAPSHOT"
        text sku_code "SNAPSHOT"
        text variant_label "SNAPSHOT: Đỏ / M"
        numeric unit_price "SNAPSHOT"
        int quantity
        numeric line_total "GENERATED: unit_price * quantity"
    }
    order_shipments {
        uuid order_id PK
        text recipient_name
        text phone
        text address_line
        text city
        text tracking_number
    }
```

**Quyết định lớn nhất: một đơn hàng = một gian hàng**

Hiện tại [`order_products`](../../../src/features/order/model/index.ts#L75-L79) gom hàng của **nhiều shop** vào **một** đơn. Thiết kế đề xuất tách ra: một lần thanh toán (`checkouts`) sinh ra **nhiều** đơn (`orders`), mỗi đơn thuộc đúng một shop.

Lý do, gọn một câu: shop A đã giao mà shop B hủy thì đơn chung **không có `status` nào đúng** — vòng đời trạng thái buộc phải tách. Hai phương án và lập luận đầy đủ nằm ở [Workshop thiết kế schema — ghi chú đơn hàng multi-shop](05-schema-design-workshop.md#ghi-chú-quan-trọng-đơn-hàng-multi-shop); ở đây chỉ giữ lại nguyên tắc rút ra:

> **Nguyên tắc đáng ghi nhớ và áp dụng rộng:**
>
> **Thực thể nào có vòng đời trạng thái riêng thì phải là bảng riêng.**
>
> Khi bạn thấy mình cần thêm cột `status` vào một bảng con, hãy dừng lại — bảng con đó đang muốn trở thành một thực thể độc lập.

**Ba quyết định nhỏ hơn nhưng đáng chú ý:**

| Quyết định | Vì sao |
| --- | --- |
| `order_items.sku_id` là `SET NULL`, không `CASCADE` | Đơn hàng là **chứng từ tài chính** — xóa SKU không được phép làm bay dòng đơn. Và vì đã snapshot đủ `product_name`/`unit_price`, dòng đơn vẫn hiển thị đầy đủ khi mất liên kết |
| `orders.order_number` tách khỏi `id` | `id` là uuid — không đọc qua điện thoại được. Khách cần mã kiểu `ORD-20260911-00042`. ⚠️ Nhưng số chạy reset theo ngày lại lộ đúng thứ mà ta chọn uuid để giấu: số đơn mỗi ngày ([Kiểu dữ liệu](03-data-types.md) mục 3). Muốn giấu thật thì phần đuôi phải không tuần tự |
| `cart_items.price_seen_at_add` | Giỏ hàng **không** snapshot giá (Phát hiện 5). Nhưng lưu giá **lúc thêm vào** cho phép hiện *"giá đã thay đổi từ 199k → 249k"*. Đây là dữ liệu cho **UX**, không phải nguồn tính tiền |

---

### 9.6 — Khuyến mãi

```mermaid
erDiagram
    shops ||--o{ discounts : ""
    discounts ||--o{ discount_products : ""
    products ||--o{ discount_products : ""
    discounts ||--o{ discount_redemptions : ""
    users ||--o{ discount_redemptions : ""
    orders ||--o{ discount_redemptions : ""

    discounts {
        uuid id PK
        uuid shop_id FK
        text code "UNIQUE theo shop hay toàn cục?"
        text type "fixed_amount|percentage"
        numeric value "CHECK phụ thuộc type"
        timestamptz starts_at
        timestamptz ends_at "CHECK ends_at > starts_at"
        numeric min_order_value
        int max_uses_total
        int max_uses_per_user
        int uses_count "CACHE"
        bool is_active
    }
    discount_products {
        uuid discount_id PK
        uuid product_id PK
    }
    discount_redemptions {
        uuid id PK
        uuid discount_id FK
        uuid user_id FK
        uuid order_id FK
        numeric amount_applied
        timestamptz redeemed_at
    }
```

**Ràng buộc quan trọng nhất — và nó minh họa một kỹ thuật hay:**

[`discount_value`](../../../src/features/discount/models/index.ts#L26-L29) hiện là `Mixed`. Tác giả buộc phải dùng `Mixed` vì **hai loại giảm giá có miền giá trị hợp lệ khác nhau**, mà Mongoose không diễn đạt được sự phụ thuộc đó:

- `percentage`: giá trị phải trong khoảng 0–100
- `fixed_amount`: giá trị chỉ cần > 0

PostgreSQL diễn đạt được bằng **CHECK có điều kiện**:

```sql
CONSTRAINT discounts_value_matches_type_check CHECK (
  (type = 'percentage'   AND value > 0 AND value <= 100) OR
  (type = 'fixed_amount' AND value > 0)
)
```

Từ giờ **không thể** tạo mã "giảm 150%".

> **Bài học thiết kế:** khi bạn thấy một field kiểu `Mixed`/`any`, hãy hỏi *"vô định hình vì dữ liệu thật sự đa dạng, hay vì công cụ không diễn đạt được ràng buộc?"*
>
> Trường hợp thứ hai phổ biến hơn nhiều — và đổi công cụ thì ràng buộc quay trở lại.

**Một bài toán tưởng là giới hạn của constraint:** nếu `max_uses_per_user = 1` thì `UNIQUE (discount_id, user_id)` trên `discount_redemptions` giải quyết gọn. Nếu là 3 thì `UNIQUE` hết dùng được — `CHECK` chỉ nhìn thấy **một hàng**, mà "đếm số redemption" là câu hỏi trên **một tập hàng**.

Nghe quen không? Đó đúng là bài toán của `stock_reserved` ở mục 9.4, và lời giải giống hệt: **biến bài toán trên tập hàng thành bài toán trên một hàng**. Thêm một hàng đếm cho mỗi cặp (mã, user), để `CHECK` canh nó:

```sql
CREATE TABLE discount_user_usage (
  discount_id uuid    NOT NULL REFERENCES discounts(id) ON DELETE RESTRICT,
  user_id     uuid    NOT NULL REFERENCES users(id)     ON DELETE RESTRICT,
  used_count  integer NOT NULL,
  max_uses    integer NOT NULL,   -- chép từ discounts.max_uses_per_user lúc tạo hàng
  PRIMARY KEY (discount_id, user_id),
  CONSTRAINT discount_user_usage_limit_check
    CHECK (used_count >= 0 AND used_count <= max_uses)
);

-- Mỗi lần dùng mã, trong CÙNG transaction với INSERT discount_redemptions:
INSERT INTO discount_user_usage (discount_id, user_id, used_count, max_uses)
SELECT d.id, $2, 1, d.max_uses_per_user FROM discounts d WHERE d.id = $1
ON CONFLICT (discount_id, user_id) DO UPDATE
  SET used_count = discount_user_usage.used_count + 1
  WHERE discount_user_usage.used_count < discount_user_usage.max_uses
RETURNING used_count;
-- 0 hàng trả về = hết lượt → ROLLBACK
```

Hàng đếm bị khóa trong lúc cập nhật, nên hai request cùng lúc của một user **xếp hàng** trên hàng đó thay vì cùng đọc "mới dùng 2 lần" rồi cùng ghi. (Thử bắn 30 request song song với `max_uses = 3`: đúng 3 cái thành công.) `CHECK` là lưới an toàn nếu code nào đó quên `WHERE`. Cái giá là đúng mẫu ở mục 9.4: thêm một cột đếm phải giữ khớp với `discount_redemptions`, và cần job đối soát. Cơ chế khóa nằm ở module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md).

> **Bài học:** "constraint chỉ thấy một hàng" là giới hạn thật — nhưng thường bạn **thiết kế lại dữ liệu** được để luật cần kiểm tra nằm trọn trong một hàng. Hỏi câu đó trước khi kết luận "phải để ứng dụng lo".

---

### 9.7 — Bình luận & Hạ tầng

```mermaid
erDiagram
    products ||--o{ comments : ""
    users ||--o{ comments : "viết"
    comments ||--o{ comments : "trả lời"

    comments {
        uuid id PK
        uuid product_id FK
        uuid user_id FK
        uuid parent_id FK "tự tham chiếu, NULL = gốc"
        int parent_depth FK "FK ghép (parent_id, parent_depth)"
        uuid reply_to_user_id FK "SET NULL"
        text content
        int depth "CHECK IN (0,1) và depth = parent_depth + 1"
        timestamptz deleted_at
    }
    outbox_events {
        bigint id PK
        text aggregate_type
        uuid aggregate_id
        text event_type
        jsonb payload
        timestamptz published_at "NULL = chưa publish"
    }
    idempotency_keys {
        uuid user_id PK, FK "PK ghép (user_id, key)"
        text key PK
        text request_hash "chống dùng lại key cho request khác"
        int response_code "NULL khi đang xử lý"
        jsonb response
        timestamptz created_at "dọn theo chính sách lưu"
    }
```

**Ba điểm đáng học:**

**`comments.depth` — dùng cột + FK ghép để thay một trigger.** Nếu nghiệp vụ chỉ cần 2 tầng (bình luận + trả lời), cách ngây thơ là cột `depth` với `CHECK (depth IN (0,1))` và để ứng dụng set `depth = parent.depth + 1`. Nhưng như thế DB **không** biết `depth` có khớp với cha thật hay không — app ghi sai `depth = 1` cho một reply của reply, hay cho một comment tự trỏ `parent_id` về chính nó, đều lọt. `CHECK` chỉ thấy một hàng, nên nó không chặn được vòng lặp trong cây.

Muốn DB bảo đảm thật, bắt FK mang theo **độ sâu của cha**:

```sql
CREATE TABLE comments (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  parent_id    uuid    NULL,
  parent_depth integer NULL,
  depth        integer NOT NULL,
  content      text    NOT NULL,
  -- (product_id, user_id, reply_to_user_id, deleted_at... lược bớt)

  CONSTRAINT comments_id_depth_key UNIQUE (id, depth),       -- đích cho FK ghép
  CONSTRAINT comments_parent_fkey
    FOREIGN KEY (parent_id, parent_depth)
    REFERENCES comments (id, depth) MATCH FULL ON DELETE CASCADE,
  CONSTRAINT comments_depth_check CHECK (depth IN (0, 1)),
  CONSTRAINT comments_root_check  CHECK ((parent_id IS NULL) = (depth = 0)),
  CONSTRAINT comments_depth_follows_parent_check
    CHECK (parent_depth IS NULL OR depth = parent_depth + 1)
);
```

FK ghép bảo đảm `parent_depth` **đúng là** `depth` của hàng cha; `CHECK` bảo đảm `depth = parent_depth + 1`. Ghép lại: độ sâu **tăng đúng 1** dọc mỗi cạnh cha → con, nên không thể có vòng (đi hết một vòng thì độ sâu phải quay về chính nó). `MATCH FULL` chặn kiểu lách "có `parent_id` nhưng bỏ trống `parent_depth`" — với FK mặc định (`MATCH SIMPLE`), chỉ cần một cột `NULL` là FK bỏ qua không kiểm tra. Thử nhanh: tự trỏ về chính mình → lỗi FK; khai sai độ sâu của cha → lỗi FK; trả lời một reply (tầng 3) → lỗi `comments_depth_check`.

**`outbox_events` — bảng không phục vụ nghiệp vụ nào.** Dự án có Kafka và RabbitMQ. Sau khi tạo đơn bạn muốn publish sự kiện `order.created`. Nhưng nếu publish **trong** transaction thì có hai kịch bản hỏng: Kafka thành công mà DB rollback (sự kiện cho đơn hàng không tồn tại), hoặc DB commit mà Kafka lỗi (đơn hàng không ai biết).

Giải pháp: ghi sự kiện **vào cùng database, cùng transaction**. Một worker riêng đọc và publish sau. Nếu transaction rollback thì sự kiện cũng rollback — nguyên tử.

**`idempotency_keys` — bảng chống tạo đơn trùng.** App mobile timeout rồi tự retry → server nhận hai request giống hệt → hai đơn hàng → khách bị trừ tiền hai lần. Bảng này lưu khóa của mỗi lần bấm nút; lần thứ hai nhận diện được và trả lại kết quả cũ.

> **Bài học thiết kế:** không phải bảng nào cũng đại diện cho một khái niệm nghiệp vụ. Một số bảng tồn tại để **bảo đảm tính đúng đắn của quy trình** — và chúng thường là thứ phân biệt hệ thống chạy được ở quy mô nhỏ với hệ thống chạy được ở quy mô thật.

---

## 10. Tầng 3 — Physical: index, kiểu, phân vùng

Tầng 3 là nơi sơ đồ gặp thực tế phần cứng. Tôi chỉ tóm tắt ở đây vì các doc khác đã đào sâu.

### Quy ước kiểu dữ liệu toàn hệ thống

| Loại | Kiểu | Lý do ngắn gọn |
| --- | --- | --- |
| Khóa chính | `uuid` (v7 nếu sinh được) | Marketplace không nên để lộ số lượng đơn hàng cho đối thủ qua id tuần tự |
| Khóa bảng log | `bigint GENERATED AS IDENTITY` | Nhỏ hơn, ghi tuần tự, không cần giấu |
| **Tiền** | `numeric(12,2)` | **Không bao giờ** `float` — xem Phát hiện 9 |
| Thời điểm | `timestamptz` | Không bao giờ `timestamp` — nó không mang thông tin múi giờ |
| Ngày (sinh nhật) | `date` | Sinh ngày 15/1 thì ở múi giờ nào cũng là 15/1 |
| Số đếm | `integer` | |
| Trạng thái | `text` + `CHECK`, hoặc enum gốc | Chọn theo việc giá trị thay đổi vì *code* hay vì *nghiệp vụ* |
| Thuộc tính động | `jsonb` | Không bao giờ `json` |
| Xóa mềm | `deleted_at timestamptz NULL` | Một cột, nhiều thông tin hơn `isDeleted` |

Chi tiết và lập luận đầy đủ: [Kiểu dữ liệu](03-data-types.md).

### Index tối thiểu bắt buộc

```sql
-- 1. MỌI cột khóa ngoại (PostgreSQL KHÔNG tự tạo — đây là chỗ hay quên nhất)
CREATE INDEX products_shop_id_idx  ON products (shop_id);
CREATE INDEX order_items_order_id_idx ON order_items (order_id);
-- ... cho mọi FK trong schema

-- 2. Chiều ngược của mọi bảng nối
--    PK ghép (user_id, role_id) KHÔNG giúp truy vấn theo role_id
CREATE INDEX user_roles_role_id_idx ON user_roles (role_id);

-- 3. Partial unique index cho xóa mềm
CREATE UNIQUE INDEX users_email_active_uniq
  ON users (lower(email)) WHERE deleted_at IS NULL;

-- 4. Partial unique index cho "tối đa một mặc định"
CREATE UNIQUE INDEX skus_one_default_per_product
  ON skus (product_id) WHERE is_default AND deleted_at IS NULL;

-- 5. Partial index cho trạng thái nóng
--    Sau 1 năm, 99% đơn ở trạng thái cuối → index này chỉ chứa 1% dữ liệu
CREATE INDEX orders_shop_pending_idx ON orders (shop_id, created_at)
  WHERE status IN ('pending', 'confirmed');
```

Nhóm 1 đáng nhấn mạnh: PostgreSQL tự tạo index cho khóa **chính**, nhưng **không** tạo cho khóa **ngoại**. Hậu quả: mỗi lần `DELETE` một hàng cha, PostgreSQL phải quét **toàn bộ** bảng con để kiểm tra ràng buộc. Với `order_items` 50 triệu hàng, xóa một đơn trở thành quét 50 triệu hàng.

Chi tiết: [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md).

### Ứng viên phân vùng

| Bảng | Phân vùng theo | Vì sao |
| --- | --- | --- |
| `key_token_used_tokens` | Tháng (`used_at`) | Lớn nhanh nhất, xóa được sau 30 ngày, **và không bảng nào trỏ tới nó** → dễ nhất, nên làm trước |
| `outbox_events` | Tháng | Append-only, xóa sau khi publish |
| `orders` / `order_items` | Tháng | **Chỉ khi > 50GB** — phân vùng buộc khóa phân vùng phải nằm trong PK, ảnh hưởng mọi FK trỏ tới |

> **Đừng phân vùng sớm.** Bảng 5GB không cần. Và hãy bắt đầu từ bảng không có FK trỏ tới — chi phí thấp nhất, học được nhiều nhất.

---

## 11. Data flow — hành trình của một đơn hàng

Sơ đồ ERD cho biết dữ liệu **nằm ở đâu**. Sơ đồ luồng cho biết nó **di chuyển thế nào**. Cả hai đều cần thiết.

```mermaid
sequenceDiagram
    autonumber
    participant U as Khách hàng
    participant API as API
    participant DB as PostgreSQL
    participant MQ as Kafka/RabbitMQ

    Note over U,DB: ① Duyệt sản phẩm
    U->>API: GET /products/ao-thun-basic
    API->>DB: products + images + variations + skus + inventories
    DB-->>API: 1 truy vấn (LATERAL), không N+1
    API-->>U: trang sản phẩm + trạng thái còn hàng

    Note over U,DB: ② Thêm vào giỏ
    U->>API: POST /cart/items {sku_id, qty}
    API->>DB: INSERT ... ON CONFLICT (cart_id, sku_id)<br/>DO UPDATE SET quantity = quantity + EXCLUDED
    Note right of DB: Một câu, nguyên tử.<br/>KHÔNG có race condition.
    DB-->>API: dòng giỏ sau khi cộng dồn

    Note over U,MQ: ③ Thanh toán — TOÀN BỘ trong 1 transaction
    U->>API: POST /checkout {Idempotency-Key}
    API->>DB: BEGIN
    API->>DB: INSERT idempotency_keys ON CONFLICT DO NOTHING
    alt Khóa đã tồn tại
        DB-->>API: không trả về hàng
        API-->>U: 200 + kết quả đã lưu (KHÔNG tạo đơn mới)
    else Request mới
        API->>DB: SELECT cart FOR UPDATE
        API->>DB: SELECT cart_items ORDER BY sku_id
        Note right of DB: ORDER BY = chống deadlock.<br/>Mọi transaction khóa cùng thứ tự.
        loop mỗi SKU (theo thứ tự)
            API->>DB: UPDATE inventories SET stock_reserved += qty<br/>WHERE available >= qty
            alt rowCount = 0
                DB-->>API: hết hàng
                API->>DB: ROLLBACK
                API-->>U: 409 Hết hàng
            end
            API->>DB: INSERT inventory_reservations (TTL 15 phút)
        end
        API->>DB: INSERT checkouts → orders (1 đơn/shop) → order_items
        Note right of DB: order_items SAO CHÉP giá và tên.<br/>Hóa đơn bất biến.
        API->>DB: UPDATE carts SET state = 'completed'
        API->>DB: INSERT outbox_events (order.created)
        API->>DB: COMMIT
        DB-->>API: thành công
        API-->>U: 201 + mã đơn hàng
    end

    Note over DB,MQ: ④ Sau khi commit — worker riêng
    MQ->>DB: SELECT outbox WHERE published_at IS NULL<br/>FOR UPDATE SKIP LOCKED
    MQ->>MQ: publish sự kiện
    MQ->>DB: UPDATE outbox SET published_at = now()
```

### Vì sao từng bước tồn tại

| Bước | Chống được gì |
| --- | --- |
| Idempotency key | Tạo đơn trùng do app tự retry khi mạng chập chờn |
| `SELECT cart FOR UPDATE` | Hai request cùng thanh toán một giỏ |
| `ORDER BY sku_id` trước khi khóa | **Deadlock** khi hai người mua chung vài SKU theo thứ tự ngược nhau |
| `UPDATE ... WHERE available >= qty` | **Bán quá tồn kho** — bug đắt nhất |
| Sao chép giá vào `order_items` | Hóa đơn tự đổi số khi shop đổi giá |
| Outbox thay vì publish trực tiếp | Sự kiện mồ côi, hoặc đơn hàng không ai biết |

**Ba việc tuyệt đối không làm trong transaction này:** gọi cổng thanh toán, gửi email, publish thẳng lên Kafka. Cả ba đều là **tác động ra ngoài hệ thống** — chúng không rollback được. Đó chính là lý do outbox tồn tại.

---

## 12. Bảng đối chiếu đầy đủ: Mongo → Quan hệ

Tra cứu nhanh. Cột cuối là phần đáng đọc.

| Collection Mongo | Bảng quan hệ | Thay đổi chính |
| --- | --- | --- |
| `Users` | `users` + `user_credentials` + `user_roles` | Tách mật khẩu ra bảng riêng; `usr_roles[]` → bảng nối |
| `Shops` | `shops` | `shop_name` thành `NOT NULL`; thêm `slug` cho SEO |
| `Roles` | `roles` + `role_grants` | `rol_grants[]` → bảng; `resource` chuỗi → **FK thật** |
| `Resources` | `resources` | Gần như y nguyên |
| `ApiKeys` | `api_keys` | `key` nên lưu **hash**, không lưu nguyên văn; `permissions[]` đổi từ mã số sang tên có nghĩa |
| `KeyTokens` | `key_tokens` + `key_token_used_tokens` | `refreshTokensUsed[]` → bảng (mảng chỉ tăng) |
| `Products` | `products` + `product_images` + `categories` | Bỏ `price`/`quantity` (chuyển xuống SKU); 2 boolean → 1 `status`; `Mixed` → `jsonb` có schema |
| `Clothes` / `Electronics` | *(gộp vào `categories.attribute_schema`)* | Kết thúc table-inheritance dở dang |
| `Skus` | `skus` + `sku_options` | Mảng toạ độ → bảng nối; `shop_id` lấy qua `products` |
| `Inventories` | `inventories` + `inventory_reservations` + `warehouses` | `inven_reservation[]` → bảng có TTL; `location` chuỗi → FK kho |
| `Carts` | `carts` + `cart_items` | **Bỏ** sao chép `price`/`name`/`thumb`; `cart_userId` sửa ref về `users` |
| `Orders` | `checkouts` + `orders` + `order_items` + `order_discounts` + `order_shipments` | Tách 1 đơn/shop; mảng không kiểu → bảng có cột; tiền → `numeric` |
| `Discounts` | `discounts` + `discount_products` + `discount_redemptions` | Hai mảng → hai bảng; `Mixed` → `numeric` + CHECK điều kiện |
| `Comments` | `comments` | Thêm `depth` chặn cây sâu; `isDeleted` → `deleted_at` |
| — | `outbox_events`, `idempotency_keys` | **Bảng mới** — bảo đảm tính đúng đắn của quy trình |

**12 collection → 32 bảng.** Đáng để nhìn lại con số này một lần nữa: nó **không** có nghĩa hệ thống phức tạp gấp gần 3 lần. Nó có nghĩa 20 khái niệm vốn đang **ẩn bên trong các mảng và các `Object` không kiểu** giờ đã có tên, có chỗ, và có ràng buộc bảo vệ.

---

## 13. Mười hai nguyên tắc rút ra

Đây là phần mang đi được sang dự án khác. Mỗi nguyên tắc kèm ví dụ cụ thể từ chính dự án này.

| # | Nguyên tắc | Ví dụ trong dự án |
| --- | --- | --- |
| 1 | **Một sự thật, một chỗ, một cách gọi tên** | "Ai sở hữu" đang có 3 quy ước (PH.1) |
| 2 | **Quy ước không được kiểm tra là hy vọng, không phải quy ước** | `ref` của Mongoose không chặn gì |
| 3 | **Mảng nhúng phải có trần trên đến từ nghiệp vụ, không đến từ hy vọng** | 3 trục biến thể = ok · `discount_users_used` = không (PH.3) |
| 4 | **"Hiện tại" thì tham chiếu, "quá khứ" thì sao chép** | Giỏ hàng ≠ Đơn hàng (PH.5) |
| 5 | **Cần bất biến ≠ cần vô định hình** | `order_products: Array` (PH.2) |
| 6 | **Bất biến diễn đạt được thì phải thành constraint, không để trong comment** | `sku_default` (PH.6) |
| 7 | **Hai boolean cùng mô tả một khía cạnh → một cột trạng thái** | `isDraft` + `isPublished` (PH.8) |
| 8 | **Thực thể có vòng đời trạng thái riêng thì phải là bảng riêng** | Tách đơn theo shop (9.5) |
| 9 | **Denormalize có chủ đích = cache + constraint + job đối soát + ghi lại lý do** | `stock_reserved`, `price_min` (9.2, 9.4) |
| 10 | **Bảng nối thường mang thuộc tính mà mảng không chứa được** | `user_roles.granted_at` (9.1) |
| 11 | **Kiểu `Mixed`/`any` thường là dấu hiệu công cụ yếu, không phải dữ liệu đa dạng** | `discount_value` (9.6) |
| 12 | **Một số bảng tồn tại để bảo vệ quy trình, không đại diện nghiệp vụ nào** | `outbox_events`, `idempotency_keys` (9.7) |

Nếu chỉ nhớ được ba: **số 2, số 4, số 8**. Chúng là ba nguyên tắc mà vi phạm gây hậu quả đắt nhất và khó sửa nhất về sau.

---

## 14. Design smells — dấu hiệu thiết kế có mùi

Danh sách tự kiểm khi review bất kỳ schema nào, kể cả của người khác.

| Mùi | Vì sao đáng ngờ | Cách kiểm chứng |
| --- | --- | --- |
| Cột tên `data`, `info`, `meta`, `extra` | Thường là chỗ trốn việc thiết kế | Hỏi: "trong đó có gì? ai biết?" |
| Mảng `[ObjectId]` hoặc `[id]` | Quan hệ N–N đang bị nén | Chạy test 3 câu ([Kiểu dữ liệu mục 8](03-data-types.md#8-array-khi-nào-chấp-nhận-được)) |
| Hai cột boolean cùng chủ đề | Có tổ hợp vô nghĩa | Đếm tổ hợp: có bao nhiêu cái hợp lệ? |
| Comment mô tả luật dữ liệu | Luật không được thực thi | Hỏi: "có thể thành constraint không?" |
| `Mixed`, `any`, `Object` không kiểu | Hoặc thiết kế chưa xong, hoặc công cụ yếu | Hỏi: "có bao nhiêu shape thật sự?" |
| Cùng khái niệm, nhiều tên (`shop` vs `user`) | Mô hình chưa thống nhất | `grep` tên field qua toàn repo |
| Bảng không có khóa chính | Không định danh được hàng | — |
| FK không có index | `DELETE` cha quét toàn bộ bảng con | `\d <bảng>` xem có index không |
| Cột tiền kiểu float | Sai số cộng dồn | `grep -i "price\|amount\|total"` xem kiểu |
| Cột `timestamp` không có `tz` | Lệch múi giờ | — |
| Bảng > 25 cột | Thường đang gộp 2–3 thực thể | Hỏi: "các cột này có cùng vòng đời không?" |
| Cột nullable mà "không biết" vô nghĩa | Thêm một nhánh `if` vĩnh viễn trong code | Hỏi: "NULL ở đây nghĩa là gì?" |

**Câu hỏi tổng quát nhất — và là câu tôi dùng khi review schema lạ:**

> *"Nếu đưa schema này cho một kỹ sư mới, họ có hiểu được **nghiệp vụ** chỉ bằng cách đọc cấu trúc bảng không?"*
>
> Có → schema là tài liệu sống.
> Không → còn kiến thức nằm ngoài schema, và **kiến thức nằm ngoài schema là kiến thức sẽ mất**.

---

## 15. Phương pháp: tự dựng diagram cho dự án mới

Đây là phần bạn mang đi được. Bảy bước, áp dụng cho hệ thống mới lẫn hệ thống kế thừa.

### Bước 1 — Liệt kê danh từ từ mô tả nghiệp vụ

Viết mô tả hệ thống bằng tiếng Việt thường, rồi **gạch chân mọi danh từ**:

> "**Người dùng** đăng ký tài khoản, mở **gian hàng**, đăng **sản phẩm**. Mỗi sản phẩm có nhiều **biến thể**. **Khách** thêm biến thể vào **giỏ hàng**, áp **mã giảm giá**, rồi tạo **đơn hàng**."

Danh từ → ứng viên thực thể. Đây không phải mẹo vặt — nó hiệu quả vì **cấu trúc dữ liệu phản chiếu cấu trúc nghiệp vụ**, và nghiệp vụ được mô tả bằng danh từ.

### Bước 2 — Loại bỏ ứng viên giả

Không phải danh từ nào cũng là bảng:

| Loại bỏ nếu | Ví dụ |
| --- | --- |
| Nó là **thuộc tính** của thứ khác | "tên", "giá", "địa chỉ" |
| Nó là **hành động** hóa danh từ | "việc thanh toán" → đó là quy trình |
| Nó là **từ đồng nghĩa** | "khách" và "người dùng" |
| Nó là **báo cáo**, không phải dữ liệu | "doanh thu" → tính ra được |

### Bước 3 — Nối các thực thể và hỏi "bao nhiêu"

Với **mỗi cặp** thực thể có liên quan, hỏi **hai chiều**:

```
Một USER có bao nhiêu SHOP?          → 0..N
Một SHOP thuộc bao nhiêu USER?       → đúng 1
⇒ users ||--o{ shops
```

Phải hỏi **cả hai chiều**. Bỏ một chiều là nguồn sai cardinality phổ biến nhất — và cardinality sai thì toàn bộ schema sai theo.

### Bước 4 — Với mỗi N–N, tạo bảng nối và hỏi nó có thuộc tính gì

```
USER }o--o{ ROLE   →   users ||--o{ user_roles }o--|| roles
```

Rồi hỏi: *"khi gán role cho user, có gì đáng ghi lại không?"* → `granted_at`, `granted_by`, `expires_at`.

**Câu hỏi này hầu như luôn có câu trả lời**, và đó chính là giá trị mà bảng nối cho bạn còn mảng thì không.

### Bước 5 — Với mỗi thuộc tính, chạy khung 5 câu hỏi

```
1. Là tập hợp có thể lớn vô hạn?     → CÓ: bảng riêng. DỪNG.
2. Có bao giờ cần lọc/sắp/JOIN theo? → CÓ: cột riêng
3. Có ràng buộc cần DB bảo vệ?       → CÓ: cột riêng (jsonb không ràng buộc được)
4. Cấu trúc khác nhau tùy từng hàng? → CÓ: ứng viên jsonb
5. Là bản ghi bất biến của quá khứ?  → CÓ: snapshot (cột cho phần cần query)
```

Chi tiết: [Từ document sang quan hệ mục 5](01-mongo-to-relational.md#5-khung-5-câu-hỏi-tách-bảng--nhúng-cột--jsonb).

### Bước 6 — Liệt kê truy vấn sẽ chạy, rồi thiết kế index

Viết ra **mọi câu hỏi** hệ thống phải trả lời:

```
- Sản phẩm của shop X, đã đăng bán, mới nhất trước, phân trang
- Chi tiết sản phẩm theo slug + toàn bộ SKU + tồn kho
- Đơn hàng của user Y, mới nhất trước
- Đơn cần xử lý của shop X
```

Rồi đi từ câu hỏi tới index — **không** phải "mỗi câu một index":

1. **Gom câu hỏi theo bảng và cột lọc.** Nhiều câu thường dùng chung một index ghép: `(shop_id, status, created_at)` phục vụ cả "sản phẩm đã đăng của shop X mới nhất trước" lẫn "mọi sản phẩm của shop X" (tiền tố `shop_id`). Thứ tự cột: cột lọc bằng (`=`) trước, cột sắp xếp/khoảng sau.
2. **Hợp nhất:** index nào là tiền tố của index khác thì bỏ đi.
3. **Cân chi phí ghi:** mỗi index làm **mọi** `INSERT` và mọi `UPDATE` chạm cột đó chậm thêm, và tốn RAM/đĩa. Bảng ghi nhiều (`inventories`, `cart_items`) đáng ít index hơn bảng chủ yếu đọc (`products`). Câu hiếm chạy (báo cáo hằng tháng) có thể chấp nhận chậm thay vì nuôi thêm một index.
4. **Đo, đừng đoán:** đây chỉ là bản nháp đầu. Index thật được chốt bằng `EXPLAIN ANALYZE` trên dữ liệu có kích thước thật, và rà lại bằng `pg_stat_user_indexes` để xóa index không ai dùng (module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md)).

Bước này hay bị bỏ qua, và hậu quả chỉ lộ ra khi có dữ liệu thật — lúc đó sửa đắt hơn nhiều.

### Bước 7 — Cố tình phá schema của chính mình ⭐

**Đây là bước quan trọng nhất và bị bỏ qua nhiều nhất.**

Viết một file `INSERT` **cố tình sai**, mỗi câu kèm ghi chú "tôi kỳ vọng constraint nào chặn nó":

```sql
-- Kỳ vọng: NOT NULL chặn
INSERT INTO users (name) VALUES ('không có email');
-- Kỳ vọng: FK chặn
INSERT INTO shops (owner_id, name) VALUES (gen_random_uuid(), 'shop ma');
-- Kỳ vọng: partial unique chặn
INSERT INTO skus (product_id, is_default) VALUES ($1, true);  -- lần 2
-- Kỳ vọng: CHECK chặn
INSERT INTO discounts (type, value) VALUES ('percentage', 150);
```

Ba kết quả, ba ý nghĩa:

| Kết quả | Nghĩa là |
| --- | --- |
| ✅ Bị chặn đúng dự đoán | Tốt. Đọc kỹ thông báo lỗi — tên constraint có dễ hiểu không? |
| ❌ **Không** bị chặn | Schema **thiếu ràng buộc**. Tìm và thêm |
| 🤔 Bị chặn bởi constraint **khác** dự đoán | Thú vị nhất — bạn đang hiểu sai một constraint nào đó |

> **Một schema chỉ tốt khi nó TỪ CHỐI được dữ liệu rác.** Nếu bạn chưa từng thử nhập rác, bạn không biết schema mình tốt hay không — bạn chỉ đang hy vọng.

---

## 16. Trade-offs

| Lợi ích | Chi phí |
| --- | --- |
| Toàn bộ cấu trúc nhìn được trong 30 giây | Sơ đồ phải được cập nhật, nếu không nó thành tài liệu nói dối |
| Phát hiện lệch thiết kế trước khi nó thành bug | Dựng sơ đồ cho hệ thống có sẵn tốn thời gian thật |
| Thảo luận được với người không biết code (tầng 1) | Phải duy trì nhiều tầng cho nhiều đối tượng |
| 30 bảng: mỗi bảng đơn giản, mỗi luật có chỗ đặt | Nhiều bảng hơn = nhiều JOIN hơn = dễ viết N+1 nếu dùng ORM cẩu thả |
| Ràng buộc ở DB chặn dữ liệu rác ở mọi đường vào | Mỗi thay đổi nghiệp vụ có thể cần migration; không "sửa nhanh" được |
| Chuẩn hóa: sửa một chỗ đúng mọi chỗ | Đọc một đối tượng đầy đủ cần JOIN nhiều bảng |

### Chi phí lớn nhất, nói thẳng

**Sơ đồ lỗi thời còn tệ hơn không có sơ đồ** — vì người đọc *tin* nó.

Ba cách chống, xếp theo hiệu quả:

1. **Sinh sơ đồ tự động từ schema thật.** Công cụ như SchemaSpy, `pg_dump --schema-only` + mermerd, hoặc DBeaver ERD đọc trực tiếp từ database. Sơ đồ sinh ra **không thể** lỗi thời.
2. **Coi sơ đồ như code**: nằm trong repo, đi kèm PR khi schema đổi, được review.
3. **Giữ tầng 1 thủ công** (nó đổi chậm), **sinh tự động tầng 2–3** (chúng đổi nhanh).

Cách 3 là cách thực dụng nhất trong dự án thật.

### Khi nào **không** cần bộ sơ đồ đầy đủ như thế này

Tôi sẽ không bán cho bạn ý tưởng "luôn phải có đủ ba tầng":

- **Prototype đang tìm product-market fit** — schema đổi hằng ngày, sơ đồ lỗi thời trước khi vẽ xong
- **Microservice chỉ có 3 bảng** — đọc `\d` nhanh hơn xem sơ đồ
- **Kho dữ liệu phân tích** — mô hình star schema có quy tắc riêng, ERD giao dịch không hợp

Bộ sơ đồ này đáng công khi: **nhiều người cùng làm**, **nghiệp vụ phức tạp**, và **dữ liệu sai thì có người mất tiền**. E-commerce thỏa cả ba.

---

## 17. Bài tập

### Bài 1 — Tự vẽ lại trước khi so sánh

**Đừng chép sơ đồ ở mục 8.** Tự đọc 13 file model rồi vẽ lại từ đầu (giấy, Excalidraw, hoặc gõ Mermaid).

Sau đó so với sơ đồ của tôi và **tìm chỗ khác nhau**. Với mỗi khác biệt, viết một dòng: *tôi thiếu, tôi thừa, hay hai cách đều hợp lý theo hai ưu tiên khác nhau?*

Chỗ khác biệt là chỗ học được nhiều nhất — nó buộc bạn phải **bảo vệ lựa chọn của mình**.

<details><summary>Đáp án</summary>

Đối chiếu ERD as-is và ERD quan hệ ở [mục 6 và 8](#6-hiện-trạng--sơ-đồ-mongodb-as-is). Một khác biệt có lý là vẽ `cart_products` lồng trong document ở sơ đồ hiện trạng, rồi vẽ `cart_items` thành bảng con ở sơ đồ đích. Thiếu đầu nối từ dòng giỏ đến SKU là thiếu quan hệ có thật. Thêm FK và đánh dấu là FK đang được MongoDB thực thi là thể hiện quá mức bảo đảm của hiện trạng.

</details>

### Bài 2 — Tự khám bệnh trước khi đọc mục 7

Che mục 7. Mở 13 file model và tự tìm vấn đề. Mục tiêu tối thiểu: **5/9 phát hiện**.

Gợi ý hướng tìm, không cho đáp án:
- `grep -rn "ref:" src/features/` rồi nhóm theo collection được trỏ tới. Thấy gì bất thường?
- Tìm mọi field kiểu `Array` hoặc `Mixed`. Cái nào có trần trên?
- Tìm mọi comment mô tả một luật. Luật nào được thực thi, luật nào không?
- Tìm mọi field liên quan tới tiền. Chúng cùng kiểu không?

<details><summary>Đáp án</summary>

Năm phát hiện mẫu từ model: giỏ trỏ sai loại chủ thể, tồn kho có thể còn tham chiếu SKU đã xóa, cờ SKU mặc định thiếu ràng buộc duy nhất theo sản phẩm, lượt dùng mã trong mảng có thể tăng không giới hạn, và ngày hết hạn mã không được đối chiếu với ngày bắt đầu. Với mỗi phát hiện, nêu nơi khai báo field, tình huống tạo dữ liệu sai và ràng buộc mục tiêu, chẳng hạn FK cho tham chiếu hay `CHECK (ends_at > starts_at)` cho thời hạn.

</details>

### Bài 3 — Ba tầng cho một feature mới

Yêu cầu nghiệp vụ mới: **"Khách hàng đánh giá sản phẩm sau khi nhận hàng, kèm ảnh, 1–5 sao. Shop trả lời được một lần cho mỗi đánh giá. Chỉ người **đã mua** mới được đánh giá."**

Làm đủ ba tầng:
- **Tầng 1:** thực thể + quan hệ, không thuộc tính. Vẽ bằng Mermaid
- **Tầng 2:** bảng, cột, PK/FK, cardinality
- **Tầng 3:** kiểu PostgreSQL cụ thể, index, constraint

Bốn câu hỏi thiết kế phải trả lời trong bài nộp:
1. Đánh giá gắn với `product_id` hay `order_item_id`? Mỗi lựa chọn cho phép và cấm điều gì?
2. Làm sao DB đảm bảo "chỉ người đã mua mới đánh giá được"? Constraint làm được tới đâu, và từ đâu thì cần ứng dụng?
3. "Shop trả lời **một lần**" — diễn đạt bằng ràng buộc nào?
4. `rating_average` trên `products` cập nhật thế nào? (Gợi ý: áp mẫu ở mục 9.4)

<details><summary>Đáp án</summary>

```mermaid
erDiagram
    ORDER_ITEM ||--o| REVIEW : allows
    REVIEW ||--o{ REVIEW_PHOTO : contains
    REVIEW ||--o| SHOP_REPLY : receives
```

Chọn một review mỗi dòng mua bằng `reviews.order_item_id bigint NOT NULL UNIQUE REFERENCES order_items(id)`. Lưu `rating smallint NOT NULL CHECK (rating BETWEEN 1 AND 5)`. `review_photos` có FK theo `review_id` và khóa duy nhất `(review_id, position)`. `shop_replies.review_id` vừa là PK vừa là FK, nên mỗi review có tối đa một phản hồi. Một review cho mỗi sản phẩm mỗi khách là chính sách khác, cần UNIQUE trên cặp khách–sản phẩm.

FK xác nhận dòng đơn tồn tại. Trước khi ghi, xác nhận người gọi sở hữu đơn và đơn đã giao, trong cùng transaction với điều kiện nhất quán cho trạng thái. Nếu nhiều writer có thể bỏ qua lớp ứng dụng, dùng routine được cấp quyền ghi hoặc trigger kiểm tra. Tính điểm trung bình từ review, hoặc duy trì tổng sao và số review như dữ liệu dẫn xuất có đối soát.

</details>

### Bài 4 — Sơ đồ hứa gì, DB giữ được gì?

(Áp khung 5 câu hỏi lên `Discounts` là bài 1 của module [Từ document sang quan hệ](01-mongo-to-relational.md#9-bài-tập) — nếu chưa làm, làm ở đó.)

Mục 3 đã chỉ ra một chỗ sơ đồ dễ "nói quá": `||--||` giữa `users` và `user_credentials` là lời hứa mà PK = FK không giữ được. Giờ tự làm tiếp với sơ đồ tổng quan ở mục 8. Với **từng** quan hệ dưới đây, viết: (a) ký hiệu hứa điều gì ở **mỗi** đầu, (b) ràng buộc SQL nào giữ được từng điều, (c) điều nào DB **không** giữ được và ai phải lo nó.

- `products ||--|{ skus` — "có ít nhất 1" SKU
- `checkouts ||--|{ orders`
- `skus |o--o{ order_items`
- `carts ||--o{ cart_items` so với `users ||--o{ carts` (nhớ partial unique index "một giỏ active")

Gợi ý: `NOT NULL`, `UNIQUE`, FK xử lý được đầu **"tối đa một"** và **"bắt buộc có cha"**. Đầu **"ít nhất một con"** thì khác hẳn — thử nghĩ xem vì sao, và `DEFERRABLE` (module [Khóa và ràng buộc](04-constraints-and-keys.md) mục 6) giúp được tới đâu.

<details><summary>Đáp án</summary>

| Quan hệ | Bảo đảm của SQL |
| --- | --- |
| Product → SKU | `skus.product_id NOT NULL` và FK bảo đảm mỗi SKU thuộc đúng một product. Điều kiện mỗi product đã xuất bản có ít nhất một SKU cần luồng xuất bản hoặc trigger ràng buộc hoãn kiểm tra. |
| Checkout → Order | FK bắt buộc bảo đảm đơn có checkout. Tạo mọi đơn của checkout trong một transaction bảo đảm luồng tạo, và quy định rõ có được xóa đơn cuối hay không. |
| SKU → Order item | FK nullable cho phép dòng đơn giữ snapshot khi SKU bị xóa, với `ON DELETE SET NULL`. Giữ `NOT NULL` và RESTRICT nếu chọn chính sách cấm xóa cứng. |
| Cart → Cart item, User → Cart | FK bắt buộc ở con bảo đảm có cha. Cha có thể không có con. Partial unique index theo `user_id WHERE state = 'active'` giới hạn tối đa một giỏ active. |

</details>

### Bài 5 — Sinh sơ đồ tự động

Sau khi có schema PostgreSQL chạy được ([Workshop thiết kế schema](05-schema-design-workshop.md) bài 2):

- [ ] Dùng DBeaver hoặc SchemaSpy sinh ERD tự động từ database thật
- [ ] So với sơ đồ tay ở mục 8 — có gì khác?
- [ ] Viết script sinh Mermaid từ `information_schema` (gợi ý: `information_schema.table_constraints` + `key_column_usage` cho FK)
- [ ] Thêm script đó vào `package.json` để chạy lại mỗi khi schema đổi

Bài này biến sơ đồ từ **tài liệu phải nhớ cập nhật** thành **sản phẩm sinh ra từ sự thật**. Đó là cách duy nhất nó không bao giờ lỗi thời.

<details><summary>Đáp án</summary>

Một kết quả sinh tự động cần giữ tên schema, thứ tự cột của FK ghép, NULL/NOT NULL và tính duy nhất ở phía con. Thử catalog PostgreSQL bằng câu sau, rồi chuyển từng cạnh sang Mermaid:

```sql
SELECT conrelid::regclass AS child_table,
       confrelid::regclass AS parent_table,
       conname, pg_get_constraintdef(oid) AS definition
FROM pg_constraint
WHERE contype = 'f'
ORDER BY child_table, conname;
```

Lấy cột con từ `conkey` và cột cha từ `confkey` cùng thứ tự nếu sinh bằng script. So ERD sinh tự động với sơ đồ tay. Ràng buộc như mỗi cha phải có ít nhất một con thường cần chú thích riêng. Cho lệnh npm chạy script trên schema đã migrate và ghi Mermaid ra stdout.

</details>

### Bài 6 — Review schema của người khác

Tìm một schema mã nguồn mở (Medusa, Saleor, Spree, Magento...). Dùng checklist mục 14 để review.

Nộp: 5 điều họ làm **tốt hơn** thiết kế của bạn, và 3 điều bạn **không đồng ý** kèm lý do.

Bài này rèn thứ khó dạy nhất: **đọc thiết kế của người khác và hiểu vì sao họ chọn như vậy** — kể cả khi bạn không đồng ý.

<details><summary>Đáp án</summary>

Một bài review đạt yêu cầu trích nguồn đúng phiên bản, ghi tên bảng, cột hoặc constraint và tác động tới luồng nghiệp vụ. Năm điểm có thể so gồm snapshot đơn, tiền tệ, lưu lịch sử trạng thái, FK/unique của quan hệ và truy cập dữ liệu xuyên tenant. Ba bất đồng nên mỗi mục nêu truy vấn hoặc bất biến bị ảnh hưởng, thiết kế đề xuất và chi phí đổi. Chẳng hạn, lưu snapshot giá ở dòng đơn đáng chấp nhận trùng lặp nếu hóa đơn phải tái lập sau khi giá SKU đổi.

</details>

### Tiêu chí tự đánh giá

- [ ] Đọc được ký hiệu chân quạ, nói ngay `||--o{` nghĩa là gì
- [ ] Phân biệt được ba tầng conceptual/logical/physical và biết tầng nào cho ai
- [ ] Giải thích được vì sao `ref` của Mongoose không ngăn được lệch dữ liệu
- [ ] Nói được vì sao giỏ hàng chuẩn hóa mà đơn hàng snapshot — bằng câu hỏi *"hiện tại hay quá khứ?"*
- [ ] Giải thích được "thực thể có vòng đời trạng thái riêng thì phải là bảng riêng" bằng ví dụ đơn đa shop
- [ ] Nêu được ba điều kiện để denormalize là hợp lệ chứ không phải dữ liệu lệch
- [ ] Áp được 7 bước ở mục 15 lên một nghiệp vụ mới mà không xem lại tài liệu
- [ ] **Đã tự vẽ lại sơ đồ ở bài 1 và tự tìm được ít nhất 5 phát hiện ở bài 2**

---

## Đọc tiếp

| Bạn muốn | Đọc |
| --- | --- |
| Hiểu **vì sao** chuyển sang mô hình quan hệ | [Từ document sang quan hệ](01-mongo-to-relational.md) |
| Chọn kiểu dữ liệu cho từng cột | [Kiểu dữ liệu](03-data-types.md) |
| Viết `CREATE TABLE` với ràng buộc đầy đủ | [Khóa và ràng buộc](04-constraints-and-keys.md) |
| Đào sâu 4 quyết định thiết kế khó | [Workshop thiết kế schema](05-schema-design-workshop.md) |
| Chống bán quá tồn kho | [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) |
| Bối cảnh dự án, thuật ngữ · toàn bộ lộ trình | [Bối cảnh dự án và thuật ngữ](../reference/01-project-context.md) · [README](../README.md) |

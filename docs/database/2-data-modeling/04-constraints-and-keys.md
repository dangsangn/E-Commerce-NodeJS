# 04 — Khóa và ràng buộc: để database tự bảo vệ dữ liệu

> Đây là doc **thay đổi cách bạn nghĩ về database** nhiều nhất trong bộ này.
>
> Đến từ MongoDB, bạn quen coi DB là **nơi lưu trữ** và application là **nơi kiểm tra**. Postgres cho bạn cơ hội đảo lại: DB trở thành nơi **định nghĩa dữ liệu hợp lệ là gì**, và không gì đi ngược định nghĩa đó lọt được vào — kể cả code sai của chính bạn, kể cả script chạy tay lúc 2 giờ sáng.
>
> Trong doc này tôi làm mẫu đầy đủ **hai bảng** (`users`, `shops`) để bạn thấy chuẩn mực. Từ bảng thứ ba trở đi là việc của bạn.

---

## Mục lục

1. [Triết lý: constraint là tài liệu chạy được](#1-triết-lý-constraint-là-tài-liệu-chạy-được)
2. [Primary key: surrogate vs natural](#2-primary-key-surrogate-vs-natural)
3. [NOT NULL và DEFAULT](#3-not-null-và-default)
4. [CHECK — nơi nghiệp vụ sống trong schema](#4-check--nơi-nghiệp-vụ-sống-trong-schema)
5. [UNIQUE và partial unique index](#5-unique-và-partial-unique-index)
6. [FOREIGN KEY và năm hành vi ON DELETE](#6-foreign-key-và-năm-hành-vi-on-delete)
7. [Generated column](#7-generated-column)
8. [EXCLUDE — ràng buộc ít người biết mà rất mạnh](#8-exclude--ràng-buộc-ít-người-biết-mà-rất-mạnh)
9. [Quy ước đặt tên](#9-quy-ước-đặt-tên)
10. [Làm mẫu đầy đủ: bảng users](#10-làm-mẫu-đầy-đủ-bảng-users)
11. [Làm mẫu đầy đủ: bảng shops](#11-làm-mẫu-đầy-đủ-bảng-shops)
12. [Trade-offs](#12-trade-offs)
13. [Bài tập](#13-bài-tập)

---

## 1. Triết lý: constraint là tài liệu chạy được

Có hai chỗ để đặt luật nghiệp vụ:

```
┌──────────────────────────────────────────────────────────┐
│  Application layer (Node.js, zod, class-validator)      │
│  ✓ Thông báo lỗi thân thiện, đa ngữ                     │
│  ✓ Diễn đạt được luật phức tạp, gọi API ngoài được      │
│  ✗ Bị bỏ qua bởi: script, service khác, query tay,      │
│    và bởi chính code của bạn ở nhánh code bạn quên      │
├──────────────────────────────────────────────────────────┤
│  Database layer (NOT NULL, CHECK, UNIQUE, FK, EXCLUDE)  │
│  ✓ KHÔNG THỂ bỏ qua. Mọi đường vào, mọi lúc             │
│  ✓ Là tài liệu luôn đúng — không bao giờ lỗi thời       │
│  ✗ Thông báo lỗi kỹ thuật, không đưa thẳng cho user     │
│  ✗ Chỉ diễn đạt được luật trong phạm vi hàng/bảng       │
└──────────────────────────────────────────────────────────┘
```

**Câu trả lời đúng là: cả hai.** Không phải chọn một. Application validate để cho **UX tốt** (báo lỗi rõ, sớm, đúng ngôn ngữ). Database constraint để bảo đảm **tính đúng đắn** (không gì lọt qua).

Nếu bạn chỉ được chọn một chỗ, hãy chọn database. Vì UX xấu thì người dùng phàn nàn và bạn sửa được. Dữ liệu hỏng thì bạn không sửa được — thông tin đã mất là mất vĩnh viễn.

### Constraint là dạng tài liệu duy nhất không bao giờ lỗi thời

Doc markdown mô tả "mỗi SPU có đúng một SKU mặc định" sẽ lỗi thời trong 6 tháng. Comment trong code — như comment thật đang có ở [`sku.model.ts:22`](../../../src/features/product/model/sku.model.ts#L22) nói *"Exactly 1 SKU/SPU with sku_default = true"* — cũng lỗi thời, và tệ hơn: nó **mô tả một điều không được đảm bảo**. Nó là lời hứa, không phải sự thật.

Một `CREATE UNIQUE INDEX ... WHERE is_default` thì **là** sự thật. Nó không thể lỗi thời, vì nếu nó sai thì hệ thống báo lỗi ngay.

> Khi bạn thấy một comment mô tả bất biến dữ liệu, hãy tự hỏi: *"đây có thể là một constraint không?"* Nếu có, biến nó thành constraint. Bạn vừa đổi một lời hứa thành một sự bảo đảm.

---

## 2. Primary key: surrogate vs natural

### Hai loại khóa chính

**Natural key** — dùng dữ liệu nghiệp vụ có sẵn:
```sql
CREATE TABLE resources (
  name text PRIMARY KEY,     -- 'products', 'orders', 'users'
  ...
);
```

**Surrogate key** — id nhân tạo, không mang nghĩa:
```sql
CREATE TABLE resources (
  id   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL UNIQUE,
  ...
);
```

### Cách quyết định

| Câu hỏi | Nếu CÓ |
| --- | --- |
| Giá trị có bao giờ **đổi**? (email đổi, mã sản phẩm đổi format, slug đổi) | → surrogate |
| Giá trị có do **bên ngoài** kiểm soát? (mã do đối tác cấp) | → surrogate |
| Nó dài (>32 byte) và bị **nhân bản qua nhiều FK**? | → surrogate |
| Có thể có **nhiều nguồn** cùng sinh giá trị này? | → surrogate |

Chỉ dùng natural key khi giá trị **thật sự bất biến vĩnh viễn** và ngắn. Ví dụ hợp lệ: mã ISO quốc gia (`'VN'`), mã tiền tệ (`'VND'`), code trạng thái nội bộ.

Điểm dễ sai: `resources.src_name` nghe như bất biến. Nhưng nếu ngày nào đó bạn đổi `'products'` thành `'catalog.products'` để phân nhóm module? Với natural key, bạn phải `UPDATE` cascade qua mọi bảng tham chiếu. Với surrogate key, bạn `UPDATE` một dòng.

> **Khuyến nghị cho dự án:** surrogate `uuid` cho tất cả. Nhất quán, và bạn không phải đoán tương lai.
>
> Nhưng **đừng bỏ UNIQUE trên natural key**. `resources.name` vẫn phải `NOT NULL UNIQUE`. Surrogate key là *danh tính kỹ thuật*; unique constraint trên natural key là *luật nghiệp vụ*. Cả hai đều cần. Đây là lỗi rất phổ biến: thêm `id uuid` rồi quên `UNIQUE` trên cột nghiệp vụ, và bạn có hai resource cùng tên.

### Composite primary key — dùng cho bảng nối

Bảng nối nhiều-nhiều không cần surrogate key:

```sql
CREATE TABLE user_roles (
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  role_id uuid NOT NULL REFERENCES roles(id) ON DELETE RESTRICT,
  granted_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, role_id)     -- ← composite: vừa là PK, vừa chặn trùng
);
```

Composite PK ở đây làm **hai việc cùng lúc**: định danh hàng, và đảm bảo một user không thể được gán cùng một role hai lần. Một dòng code, hai bảo đảm.

Thêm `id uuid` vào bảng này là dư thừa — nó không thêm khả năng gì mà lại **cho phép** dữ liệu trùng nếu bạn quên thêm UNIQUE.

**Lưu ý về thứ tự cột trong composite PK:** `PRIMARY KEY (user_id, role_id)` tạo index theo thứ tự đó, nên query `WHERE user_id = ?` dùng được index, còn `WHERE role_id = ?` thì **không**. Nếu bạn cần cả hai chiều (thường là có: "user này có role gì" và "role này có ai"), thêm index riêng cho chiều còn lại. Module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) giải thích cơ chế.

---

## 3. NOT NULL và DEFAULT

### Mặc định của bạn nên là NOT NULL

Mỗi cột nullable là một nhánh `if` nữa trong code, mãi mãi. Hãy đặt câu hỏi: ***"không biết" có phải một trạng thái nghiệp vụ hợp lệ của cột này không?***

| Cột | Nullable? | Vì sao |
| --- | --- | --- |
| `users.email` | `NOT NULL` | Không có email thì không phải user |
| `users.date_of_birth` | `NULL` được | Người dùng chưa cung cấp — "không biết" là trạng thái thật |
| `users.phone` | Chọn một cách rồi **nhất quán** | `NULL` = chưa nhập, hoặc `NOT NULL DEFAULT ''`. Đừng trộn |
| `products.deleted_at` | `NULL` được | `NULL` = chưa xóa. Đây là dùng NULL **đúng đắn nhất**: nó biểu diễn "sự kiện chưa xảy ra" |
| `orders.total_amount` | `NOT NULL` | Đơn không có tổng tiền là dữ liệu hỏng |

### DEFAULT có một hành vi bạn phải biết

`DEFAULT` chỉ áp dụng khi cột **không xuất hiện** trong `INSERT`:

```sql
CREATE TABLE t (id int, status text NOT NULL DEFAULT 'active');

INSERT INTO t (id) VALUES (1);                  -- status = 'active'  ✅
INSERT INTO t (id, status) VALUES (2, NULL);    -- ❌ LỖI: vi phạm NOT NULL
INSERT INTO t (id, status) VALUES (3, DEFAULT); -- status = 'active'  ✅
```

Dòng thứ hai là cái bẫy thật với ORM. Nhiều ORM sinh câu `INSERT` liệt kê **mọi** cột, điền `NULL` cho field bạn không set. Lúc đó `DEFAULT` **không chạy** và bạn nhận lỗi NOT NULL. Khi gặp lỗi này, hãy in ra SQL mà ORM sinh (`log: true`) trước khi đi tìm chỗ khác.

### `NOT NULL` thêm vào bảng đã có dữ liệu

Ở Postgres 11+, `ALTER TABLE ... ADD COLUMN x text NOT NULL DEFAULT 'y'` là **nhanh** (không rewrite bảng — Postgres lưu default vào catalog). Nhưng `ALTER TABLE ... ALTER COLUMN x SET NOT NULL` trên bảng lớn thì **quét toàn bảng** và giữ lock. Module [DDL và migration](../6-operations/01-ddl-and-migrations.md) chỉ cách làm việc này không downtime.

---

## 4. CHECK — nơi nghiệp vụ sống trong schema

`CHECK` là ràng buộc mạnh nhất mà cũng dễ viết nhất. Nó nhận một biểu thức boolean; hàng chỉ được chấp nhận nếu biểu thức trả `TRUE` **hoặc `NULL`**.

> ⚠️ **Cái bẫy quan trọng nhất của CHECK:** `NULL` được **coi là pass**. `CHECK (price > 0)` **không** chặn `price = NULL`. Nếu bạn cần chặn cả hai, cần `NOT NULL` riêng. Đây là lỗi rất phổ biến và rất khó thấy khi review.

### Bốn nhóm CHECK bạn sẽ dùng suốt

**Nhóm 1 — Miền giá trị:**
```sql
CHECK (price >= 0)
CHECK (quantity > 0)                        -- lưu ý: > 0, không phải >= 0
CHECK (rating BETWEEN 1 AND 5)              -- thay cho min/max của Mongoose
CHECK (stock >= 0)                          -- ⭐ constraint chống oversell, module "Transaction và concurrency"
```

`CHECK (stock >= 0)` xứng đáng được nhắc riêng: nó là **tấm lưới an toàn cuối cùng** chống bán quá tồn kho. Ngay cả khi logic application sai, ngay cả khi có race condition, DB sẽ từ chối transaction làm tồn kho âm. Module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) xây tiếp trên nền này.

**Nhóm 2 — Quan hệ giữa các cột cùng hàng:**
```sql
CHECK (end_date > start_date)                -- discount: thiếu ở Mongo hiện tại
CHECK (price_max >= price_min)               -- products: cũng đang thiếu
CHECK (discount_uses_count <= max_uses)      -- không vượt hạn mức
```

Đây là loại `CHECK` giá trị nhất, vì Mongoose gần như không diễn đạt được nó. Nhìn [`discount_start_date`/`discount_end_date`](../../../src/features/discount/models/index.ts#L30-L37): không có gì ngăn ai đó tạo mã sale kết thúc **trước khi** bắt đầu. Bug đó sẽ biểu hiện thành "mã không dùng được" và bạn mất một buổi debug logic thay vì thấy ngay lỗi ở tầng dữ liệu.

**Nhóm 3 — Tập giá trị hợp lệ (thay `enum` của Mongoose):**
```sql
CHECK (status IN ('active','pending','block'))
```

**Nhóm 4 — Ràng buộc điều kiện (đây là loại "senior"):**
```sql
-- Nếu type = 'percentage' thì value phải trong 0..100.
-- Nếu type = 'fixed_amount' thì value chỉ cần > 0.
CHECK (
  (type = 'percentage'   AND value > 0 AND value <= 100) OR
  (type = 'fixed_amount' AND value > 0)
)
```

Nhìn lại [`discount_value: Schema.Types.Mixed`](../../../src/features/discount/models/index.ts#L26-L29) trong Mongo. `Mixed` vì tác giả biết hai loại discount có ý nghĩa khác nhau, nhưng Mongoose không diễn đạt được sự phụ thuộc đó. Postgres diễn đạt được — và giờ **không thể** tạo mã "giảm 500%" nữa.

Đây là ví dụ hoàn hảo cho luận điểm ở module [Từ document sang quan hệ](01-mongo-to-relational.md): `Mixed` không phải vì dữ liệu vô định hình, mà vì **công cụ không diễn đạt được ràng buộc**. Đổi công cụ, ràng buộc trở lại được.

### Giới hạn của CHECK — biết để không dùng sai

`CHECK` **chỉ thấy được một hàng của chính nó**. Nó không thể:

- Truy vấn bảng khác → đó là việc của `FOREIGN KEY`
- Tổng hợp qua nhiều hàng (`SUM(order_items.total) = orders.total`) → cần trigger
- Gọi hàm không tất định (`now()`, `random()`) → Postgres cho phép về mặt cú pháp nhưng nó **sai**: constraint được đánh giá lại khi validate bảng, và `now()` lúc đó khác lúc insert

> Đừng viết `CHECK (start_date >= now())`. Nó có vẻ đúng ("sale không được bắt đầu trong quá khứ") nhưng sẽ làm `pg_dump`/restore của bạn fail — vì lúc restore, `now()` đã trôi qua và mọi hàng cũ trở thành không hợp lệ. Luật kiểu này thuộc tầng application.

---

## 5. UNIQUE và partial unique index

### UNIQUE cơ bản, và chuyện NULL

```sql
email text NOT NULL UNIQUE
-- hoặc composite:
UNIQUE (product_id, tier_index)
```

**Cái bẫy:** theo chuẩn SQL, `NULL` không bằng `NULL`, nên `UNIQUE` **cho phép nhiều hàng NULL**:

```sql
CREATE TABLE t (code text UNIQUE);
INSERT INTO t VALUES (NULL), (NULL), (NULL);   -- ✅ Cả 3 dòng đều vào được
```

Postgres 15+ cho bạn đổi hành vi này:
```sql
UNIQUE NULLS NOT DISTINCT (code)     -- giờ chỉ 1 hàng NULL được phép
```

Nhưng thường thì thứ bạn cần là `NOT NULL UNIQUE` — nếu cột phải duy nhất, nó hầu như luôn cũng phải bắt buộc.

### Partial unique index — kỹ thuật bạn sẽ dùng hằng tuần

Đây là thứ **Mongo không có tương đương gọn gàng**, và nó giải quyết hai bài toán rất thực tế trong dự án này.

#### Bài toán A: unique + soft delete

Bạn có `users.email UNIQUE` và soft delete bằng `deleted_at`. User `a@x.com` xóa tài khoản. Giờ họ muốn đăng ký lại bằng cùng email.

Với `UNIQUE` thường: **bị chặn**. Email vẫn bị chiếm bởi hàng đã xóa mềm. Bạn buộc phải hoặc xóa cứng, hoặc mangle email (`a@x.com.deleted.1699`) — cả hai đều bẩn.

Với partial unique index:

```sql
CREATE UNIQUE INDEX users_email_active_uniq
  ON users (lower(email))
  WHERE deleted_at IS NULL;
```

Đọc thành lời: *"email phải duy nhất **trong số các user chưa bị xóa**"*. Hàng đã xóa không tham gia index. Email được giải phóng ngay khi soft delete. Và bonus: index nhỏ hơn (chỉ chứa hàng active), nên nhanh hơn.

Để ý index này **kết hợp** hai kỹ thuật: expression (`lower(email)`) từ module [Kiểu dữ liệu](03-data-types.md), và partial (`WHERE`). Chúng ghép được với nhau.

#### Bài toán B: "đúng một hàng mặc định trong mỗi nhóm"

Đây là bất biến mà [comment ở `sku.model.ts:22`](../../../src/features/product/model/sku.model.ts#L22) hứa nhưng không đảm bảo:

```sql
CREATE UNIQUE INDEX skus_one_default_per_product
  ON skus (product_id)
  WHERE is_default AND deleted_at IS NULL;
```

Đọc thành lời: *"trong số các SKU đang là default và chưa xóa, mỗi `product_id` chỉ xuất hiện một lần"*. Nghĩa là **tối đa một** SKU default per product. Không thể có hai.

(Lưu ý: nó đảm bảo "tối đa một", không đảm bảo "đúng một". Ràng buộc "ít nhất một" khó hơn nhiều — cần deferred constraint hoặc trigger, vì lúc insert SKU đầu tiên thì chưa có gì để check. Trong thực tế "tối đa một" + logic app đảm bảo có một là đủ tốt.)

Kỹ thuật này áp được ở nhiều chỗ: một địa chỉ giao hàng mặc định per user, một thẻ thanh toán mặc định, một variant ảnh chính per product. Nhớ nó.

#### Bài toán C: "một giỏ active per user"

[`cart_userId`](../../../src/features/cart/model/index.ts#L49-L54) hiện có `unique: true` — nghĩa là một user **chỉ có đúng một giỏ, vĩnh viễn**. Nhưng `cart_state` có 4 trạng thái, gồm `completed` và `failed`. Nếu giỏ đã `completed` thì user không tạo giỏ mới được?

Có lẽ ý định thật là: *"một user có tối đa một giỏ **đang hoạt động**"*:

```sql
CREATE UNIQUE INDEX carts_one_active_per_user
  ON carts (user_id)
  WHERE state = 'active';
```

Giờ user có nhiều giỏ trong lịch sử nhưng chỉ một giỏ active. Đây vừa đúng nghiệp vụ hơn, vừa giữ được lịch sử.

Đây là ví dụ điển hình của việc **constraint đúng làm rõ nghiệp vụ**. Khi bạn buộc phải viết chính xác luật ra SQL, bạn phát hiện ra là mình chưa nghĩ rõ nó.

### `UNIQUE` constraint vs `UNIQUE INDEX` — khác nhau thật

| | `UNIQUE` constraint | `CREATE UNIQUE INDEX` |
| --- | --- | --- |
| Cú pháp | Trong `CREATE TABLE` | Lệnh riêng |
| FK trỏ tới được? | ✅ Có | ⚠️ **Chỉ khi index là index thường** — unique index *partial* (có `WHERE`) hoặc *expression* thì **không** làm được đích của FK |
| Hỗ trợ `WHERE` (partial)? | ❌ Không | ✅ Có |
| Hỗ trợ biểu thức? | ❌ Không | ✅ Có |
| Tạo được `CONCURRENTLY`? | ⚠️ Không trực tiếp — nhưng tạo unique index `CONCURRENTLY` trước rồi `ADD CONSTRAINT ... UNIQUE USING INDEX` (xem dưới) | ✅ Có — quan trọng ở production |

Quy tắc: dùng `UNIQUE` constraint cho trường hợp đơn giản (và khi cần FK trỏ tới). Dùng `CREATE UNIQUE INDEX` khi cần partial hoặc expression.

Thêm `UNIQUE` constraint vào bảng **lớn** đang chạy mà không khóa ghi lâu: xây index trước, rồi "nâng" nó thành constraint — bước thứ hai chỉ sửa catalog, gần như tức thì:

```sql
CREATE UNIQUE INDEX CONCURRENTLY shops_slug_key ON shops (slug);
ALTER TABLE shops ADD CONSTRAINT shops_slug_key UNIQUE USING INDEX shops_slug_key;
```

(Cách này chỉ dùng được với index thường — không partial, không biểu thức.)

> **Hệ quả quan trọng của dòng đầu bảng trên:** hai kỹ thuật tôi vừa khuyên dùng — unique index trên `lower(email)` và partial unique index cho soft delete — **không thể** làm đích của một `FOREIGN KEY`. Postgres yêu cầu đích của FK là một unique index **thường** (không partial, không biểu thức) hoặc một `UNIQUE`/`PRIMARY KEY` constraint.
>
> Trong thực tế điều này ít gây vướng, vì FK gần như luôn trỏ tới `id` (surrogate key). Nhưng nếu bạn định cho bảng khác tham chiếu tới `users.email`, bạn cần một `UNIQUE` constraint thật trên cột đó — và lúc đó bạn mất khả năng "giải phóng email khi soft delete". Đây là một đánh đổi cụ thể cần biết trước, không phải phát hiện lúc viết migration.

---

<a id="6-foreign-key-và-bảy-hành-vi-on-delete"></a>

## 6. FOREIGN KEY và năm hành vi ON DELETE

Đây là tính năng bạn **không có** ở MongoDB, và là lý do chính khiến dữ liệu quan hệ an toàn hơn ở Postgres.

```sql
shop_id uuid NOT NULL REFERENCES shops(id) ON DELETE RESTRICT
```

FK làm hai việc: (1) chặn insert/update giá trị không tồn tại ở bảng cha, (2) quyết định chuyện gì xảy ra khi hàng cha bị xóa/sửa.

### Năm hành vi `ON DELETE`

| Hành vi | Nghĩa | Dùng cho |
| --- | --- | --- |
| `NO ACTION` | Mặc định. Chặn xóa. Kiểm tra ở **cuối câu lệnh** — hoặc cuối transaction **nếu** FK khai báo `DEFERRABLE` | Khi cần hoãn kiểm tra (xem dưới) |
| `RESTRICT` | Chặn xóa, kiểm tra **ngay lập tức**, và **không bao giờ hoãn được** | ⭐ **Mặc định nên chọn.** An toàn: bắt bạn xử lý hàng con một cách tường minh |
| `CASCADE` | Xóa hàng cha → xóa luôn hàng con | Quan hệ **sở hữu thật sự** — con không có nghĩa khi không có cha |
| `SET NULL` | Hàng con trỏ về `NULL` | Quan hệ tùy chọn. Cột phải nullable |
| `SET DEFAULT` | Hàng con nhận giá trị default | Rất hiếm. Cần default trỏ tới hàng tồn tại |

**`NO ACTION` khác `RESTRICT` ở đâu, trong thực tế?** Một hiểu lầm phổ biến: "`NO ACTION` kiểm tra ở cuối transaction". Sai — khi FK **không** `DEFERRABLE` (mặc định), `NO ACTION` kiểm tra ở cuối **câu lệnh**, nên `DELETE` hàng cha vẫn lỗi ngay tại câu `DELETE`, y như `RESTRICT`. Khác biệt thật chỉ lộ ra khi FK khai báo `DEFERRABLE`: `NO ACTION` hoãn được tới `COMMIT`, `RESTRICT` thì không.

```sql
CREATE TABLE p (id int PRIMARY KEY);
CREATE TABLE c_na (p_id int REFERENCES p(id));   -- NO ACTION, không deferrable
CREATE TABLE c_nd (p_id int REFERENCES p(id) DEFERRABLE INITIALLY DEFERRED);
CREATE TABLE c_r  (p_id int REFERENCES p(id) ON DELETE RESTRICT
                   DEFERRABLE INITIALLY DEFERRED);
INSERT INTO p VALUES (1), (2), (3);
INSERT INTO c_na VALUES (1);
INSERT INTO c_nd VALUES (2);
INSERT INTO c_r  VALUES (3);

BEGIN;
DELETE FROM p WHERE id = 1;   -- ❌ lỗi NGAY tại câu này, không đợi COMMIT
ROLLBACK;

BEGIN;
DELETE FROM p WHERE id = 2;   -- ✅ được hoãn
INSERT INTO p VALUES (2);     -- trả lại hàng cha trước khi commit
COMMIT;                       -- ✅ thành công: lúc kiểm tra, hàng cha đã có lại

BEGIN;
DELETE FROM p WHERE id = 3;   -- ❌ lỗi ngay: "violates RESTRICT setting",
ROLLBACK;                     --    dù FK khai báo DEFERRABLE
```

Nên quy tắc chọn rất đơn giản: không cần hoãn → `RESTRICT` (nói rõ ý định); cần hoãn (tham chiếu vòng, đổi khóa theo thứ tự không tự nhiên) → `NO ACTION` + `DEFERRABLE`.

Còn `ON UPDATE` với cùng bộ hành vi — nhưng nếu bạn dùng surrogate key thì PK không bao giờ đổi, nên `ON UPDATE` thành vô nghĩa. **Đó là một lợi ích âm thầm nữa của surrogate key.**

### Cách chọn — câu hỏi duy nhất

> ***"Hàng con có còn ý nghĩa gì khi hàng cha biến mất?"***

- **Không còn nghĩa gì** → `CASCADE`. Ví dụ: `cart_items` khi `carts` bị xóa. Một dòng giỏ hàng không thuộc giỏ nào là rác.
- **Còn nghĩa, và mất nó là mất dữ liệu quan trọng** → `RESTRICT`. Ví dụ: `orders` khi `users` bị xóa. Đơn hàng là chứng từ tài chính; xóa user không được phép làm bay đơn hàng.
- **Còn nghĩa nhưng quan hệ là tùy chọn** → `SET NULL`. Ví dụ: `comments.reply_to_user_id` khi user đó bị xóa — comment vẫn còn nội dung, chỉ mất thông tin "trả lời ai".

### Áp cho dự án — bảng quyết định

| FK | Hành vi | Lý do |
| --- | --- | --- |
| `shops.owner_id` → `users` | `RESTRICT` | Không cho xóa user còn đang sở hữu shop. Phải chuyển shop hoặc đóng shop trước |
| `products.shop_id` → `shops` | `RESTRICT` | Shop đóng cửa không được làm bay sản phẩm (đơn hàng cũ còn tham chiếu tới) |
| `skus.product_id` → `products` | `CASCADE` | SKU không tồn tại độc lập với SPU |
| `product_images.product_id` → `products` | `CASCADE` | Ảnh thuộc sản phẩm |
| `cart_items.cart_id` → `carts` | `CASCADE` | Dòng giỏ thuộc giỏ |
| `cart_items.sku_id` → `skus` | `RESTRICT` **hoặc** `CASCADE` | Cần suy nghĩ — bài tập 4 |
| `orders.user_id` → `users` | `RESTRICT` | ⚠️ Chứng từ tài chính. Không bao giờ cascade |
| `order_items.order_id` → `orders` | `CASCADE` | Dòng đơn thuộc đơn |
| `order_items.sku_id` → `skus` | `SET NULL` | ⚠️ Điểm tinh tế — xem ghi chú dưới |
| `inventories.sku_id` → `skus` | `CASCADE` | Tồn kho của một SKU không còn nghĩa khi SKU mất |
| `inventory_reservations.(sku_id, warehouse_id)` → `inventories` | `CASCADE` | FK ghép, vì PK của `inventories` là `(sku_id, warehouse_id)` |
| `comments.parent_id` → `comments` | `CASCADE` | Xóa comment gốc → xóa cả nhánh trả lời |
| `comments.reply_to_user_id` → `users` | `SET NULL` | Comment vẫn còn nghĩa |
| `user_roles.user_id` → `users` | `CASCADE` | Gán quyền không có nghĩa khi user mất |
| `user_roles.role_id` → `roles` | `RESTRICT` | Không cho xóa role đang được gán cho ai đó |
| `role_grants.resource_id` → `resources` | `RESTRICT` | |
| `discount_redemptions.discount_id` | `RESTRICT` | Lượt dùng mã là dữ liệu đối soát tài chính (tiền đã giảm cho đơn nào). Mã đã có người dùng thì chỉ **tắt** (`is_active = false`), không xóa — `CASCADE` ở đây sẽ xóa luôn bằng chứng |
| `discount_redemptions.order_id` → `orders` | `RESTRICT` | Là dữ liệu đối soát |

**Ghi chú về `order_items.sku_id → SET NULL`:** đây là chỗ đáng suy nghĩ nhất bảng này.

`order_items` giữ **snapshot** tên và giá (module [Từ document sang quan hệ](01-mongo-to-relational.md) mục 4). Vậy khi SKU bị xóa cứng, dòng đơn hàng vẫn hiển thị đầy đủ được — nó có bản sao. `sku_id` chỉ còn dùng để "link về sản phẩm gốc nếu còn". `SET NULL` giữ được dòng đơn (bắt buộc, vì đó là chứng từ) mà không giả vờ tham chiếu tới thứ không còn tồn tại.

`RESTRICT` cũng là câu trả lời hợp lệ — nó nói "không bao giờ xóa cứng SKU đã từng bán". Thực tế nhiều hệ thống chọn cách này kết hợp soft delete. Cả hai đều đúng; điều quan trọng là **bạn chọn có ý thức và nhất quán**.

### Ba điều thực tế về FK ít ai nói

**1. FK không tự tạo index ở phía con.** Đây là bẫy hiệu năng phổ biến nhất liên quan tới FK.

Postgres tự index phía **cha** (vì đó là PK), nhưng **không** index cột FK ở phía con. Hệ quả:
- Mỗi lần bạn `DELETE` một hàng cha, Postgres phải **quét toàn bộ** bảng con để kiểm tra ràng buộc
- Mỗi `JOIN` từ cha xuống con cũng phải quét

Với `order_items` 50 triệu hàng, xóa một `order` trở thành sequential scan 50 triệu hàng. **Luôn tự tạo index trên mọi cột FK.** Module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) nhắc lại điều này.

**2. FK có chi phí ghi.** Mỗi `INSERT` vào bảng con phải kiểm tra hàng cha tồn tại (một index lookup) và lấy shared lock trên hàng cha. Bình thường không đáng kể. Nhưng nếu bạn insert 10 triệu hàng, tắt FK tạm thời rồi validate lại sau sẽ nhanh hơn nhiều — kỹ thuật này dùng khi bulk load/migration (module [DDL và migration](../6-operations/01-ddl-and-migrations.md)).

**3. `DEFERRABLE` cho phép hoãn kiểm tra tới cuối transaction:**

```sql
FOREIGN KEY (sku_id) REFERENCES skus(id) DEFERRABLE INITIALLY DEFERRED
```

Cần khi có tham chiếu vòng (A trỏ B, B trỏ A) hoặc khi bạn phải insert theo thứ tự không tự nhiên. Dùng dè dặt — nó làm lỗi lộ ra muộn hơn, khó debug hơn.

---

## 7. Generated column

Cột được tính tự động từ cột khác **cùng hàng**, DB tự lo, không thể lệch:

```sql
line_total numeric(12,2) GENERATED ALWAYS AS (unit_price * quantity) STORED
```

`STORED` = tính lúc ghi, lưu vào đĩa. (Postgres chưa hỗ trợ `VIRTUAL` — tính lúc đọc — cho tới bản 18.)

### Khi nào dùng

| Dùng | Ví dụ trong dự án |
| --- | --- |
| Giá trị dẫn xuất trong cùng hàng | `line_total = unit_price * quantity` |
| Cột chuẩn hóa để index/tìm kiếm | `email_normalized = lower(btrim(email))` — khi muốn **giữ nguyên văn** cột `email` gốc |
| Vector full-text search | `search_vector = to_tsvector('simple', name \|\| ' ' \|\| coalesce(description, ''))` — module [JSONB và full-text](../8-specialized/01-jsonb-and-fulltext.md) |

Ca thứ ba là ca mạnh nhất, và nó thay thế trực tiếp [`productSchema.index({ product_name: 'text', ... })`](../../../src/features/product/model/index.ts#L124).

Để ý `coalesce(description, '')`: thiếu nó, sản phẩm nào chưa có mô tả sẽ có `name || ' ' || NULL` = `NULL` → `search_vector` rỗng → **không tìm được kể cả theo tên**. Đừng thay bằng `concat_ws(' ', name, description)` cho tiện — `concat_ws` chỉ là `STABLE`, Postgres sẽ từ chối với lỗi `generation expression is not immutable`.

```sql
ALTER TABLE products ADD COLUMN search_vector tsvector
  GENERATED ALWAYS AS (to_tsvector('simple', name || ' ' || coalesce(description, ''))) STORED;
```

### Giới hạn phải biết

- Biểu thức **chỉ** dùng cột của hàng hiện tại. Không truy vấn bảng khác, không aggregate
- Hàm phải **immutable** — `now()` và `random()` không được. Đây là hạn chế thật: `to_tsvector(text)` (một tham số) chỉ là stable vì nó đọc `default_text_search_config` của session, nên bị từ chối; phải dùng dạng hai tham số có regconfig cố định — `to_tsvector('english', ...)` hoặc `to_tsvector('simple', ...)` — dạng này là immutable
- Không `INSERT`/`UPDATE` trực tiếp vào cột generated
- Đổi biểu thức: từ Postgres 17 có `ALTER TABLE ... ALTER COLUMN ... SET EXPRESSION AS (...)` — không phải drop + add nữa, nhưng với cột `STORED` nó vẫn **rewrite cả bảng** dưới khóa `ACCESS EXCLUSIVE`, nên bảng lớn vẫn cần lên lịch như một migration nặng

```sql
ALTER TABLE products ALTER COLUMN search_vector
  SET EXPRESSION AS (to_tsvector('english', name || ' ' || coalesce(description, '')));
```

Với `product_slug` từ [`pre('save')` hook](../../../src/features/product/model/index.ts#L126-L128): `slugify` có logic phức tạp (bỏ dấu tiếng Việt, xử lý ký tự đặc biệt). Bạn có thể viết bằng SQL nhưng sẽ không giống hệt thư viện JS. **Lời khuyên:** để application sinh slug, DB chỉ đảm bảo `NOT NULL UNIQUE`. Không phải mọi thứ đều nên đẩy xuống DB — biết khi nào dừng cũng là kỹ năng.

---

## 8. EXCLUDE — ràng buộc ít người biết mà rất mạnh

Ít người biết, nhưng khi cần thì không gì thay được. Nó tổng quát hóa `UNIQUE`: thay vì "không hai hàng nào **bằng nhau**", nó nói "không hai hàng nào **thỏa quan hệ X**".

Ca dùng kinh điển: **chống chồng lấn khoảng thời gian**.

Giả sử một sản phẩm không được có hai chương trình flash sale trùng giờ:

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TABLE flash_sales (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id uuid NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  period     tstzrange NOT NULL,

  EXCLUDE USING gist (product_id WITH =, period WITH &&)
);
```

Đọc thành lời: *"không tồn tại hai hàng có **cùng** `product_id` **và** khoảng `period` **giao nhau**"*. `&&` là toán tử "overlap" của range type.

Thử insert hai sale trùng giờ cho cùng sản phẩm → Postgres từ chối. Không cần một dòng code application nào.

Diễn đạt luật này ở tầng application đúng cách thì cần: đọc mọi sale hiện có của sản phẩm, kiểm tra chồng lấn, ghi mới — và **toàn bộ phải trong transaction có lock đúng**, nếu không hai request đồng thời sẽ cùng pass kiểm tra rồi cùng ghi. Đây là bài toán mà 9/10 lập trình viên viết sai. Một dòng `EXCLUDE` giải quyết đúng và triệt để.

Bạn không cần dùng nó ngay. Nhưng nhớ là **nó tồn tại** — ngày bạn gặp bài toán "không được chồng lấn" (lịch đặt phòng, ca làm việc, hiệu lực giá), bạn sẽ biết tìm ở đâu.

---

## 9. Quy ước đặt tên

Quy ước không có đúng/sai tuyệt đối. Nhưng **không có quy ước** thì chắc chắn sai. Đây là bộ tôi đề nghị cho dự án:

| Đối tượng | Quy ước | Ví dụ |
| --- | --- | --- |
| Bảng | `snake_case`, **số nhiều** | `products`, `order_items` |
| Cột | `snake_case`, **không prefix tên bảng** | `name`, không phải `product_name` |
| Khóa chính | `id` | |
| Khóa ngoại | `<bảng_số_ít>_id` | `product_id`, `shop_id` |
| Bảng nối | `<bảng1>_<bảng2>` | `user_roles`, `discount_products` |
| Boolean | `is_` / `has_` | `is_default`, `is_published` |
| Thời điểm | `_at` | `created_at`, `deleted_at` |
| Index | `<bảng>_<cột>_idx` | `orders_user_id_idx` |
| Unique index | `<bảng>_<cột>_uniq` | `users_email_active_uniq` |
| Constraint | `<bảng>_<mô tả>_check` | `discounts_date_range_check` |

### Điểm gây tranh luận: bỏ prefix

Mongoose hiện tại dùng prefix: `product_name`, `usr_email`, `sku_price`, `inven_stock`. Ở Mongo điều này **hợp lý** — document tự chứa, prefix giúp phân biệt field khi nhiều schema nhúng vào nhau.

Ở SQL thì tên bảng **đã** là namespace:

```sql
-- Với prefix: lặp thông tin, dài dòng
SELECT p.product_name, s.sku_price FROM products p JOIN skus s ...

-- Không prefix: rõ ràng hơn, và khi cần thì alias
SELECT p.name AS product_name, s.price FROM products p JOIN skus s ...
```

Tôi khuyên **bỏ prefix**. Nhưng nếu bạn muốn giữ để migration dễ đối chiếu với code Mongo hiện tại, đó cũng là lý do hợp lệ — chỉ cần **nhất quán tuyệt đối**. Điều tệ nhất là nửa bảng có prefix, nửa không.

### Luôn đặt tên constraint tường minh

Postgres tự đặt tên nếu bạn không đặt, nhưng tên tự sinh (`products_price_check1`) vô nghĩa khi đọc log lỗi. So sánh:

```
❌ ERROR: new row violates check constraint "products_check1"
✅ ERROR: new row violates check constraint "discounts_percentage_max_100_check"
```

Thông báo thứ hai tự giải thích. Đặt tên constraint là **đầu tư vào chính bạn ở 3 giờ sáng sáu tháng sau**.

---

## 10. Làm mẫu đầy đủ: bảng `users`

Đây là bảng đầu tiên, và tôi viết đầy đủ để bạn thấy chuẩn mực. Đọc kỹ **phần chú giải sau đó** — nó quan trọng hơn cả DDL.

Nguồn: [`src/features/user/models/index.ts`](../../../src/features/user/models/index.ts)

```sql
-- ============================================================
-- BẢNG: users
-- Nguồn Mongo: Users collection
-- ============================================================

CREATE TABLE users (
  -- Danh tính
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  -- Thông tin đăng nhập / liên hệ
  email       text        NOT NULL,
  phone       text        NULL,

  -- Hồ sơ
  name        varchar(150) NOT NULL DEFAULT '',
  slug        text        NULL,
  avatar_url  text        NULL,
  avatar_public_id text   NULL,
  sex         text        NULL,
  date_of_birth date      NULL,

  -- Trạng thái
  status      text        NOT NULL DEFAULT 'active',
  is_verified boolean     NOT NULL DEFAULT false,

  -- Vòng đời bản ghi
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  deleted_at  timestamptz NULL,

  -- ---------- Ràng buộc ----------
  CONSTRAINT users_status_check
    CHECK (status IN ('active','pending','block')),

  CONSTRAINT users_sex_check
    CHECK (sex IS NULL OR sex IN ('male','female','other')),

  CONSTRAINT users_email_format_check
    CHECK (email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),

  CONSTRAINT users_dob_sane_check
    CHECK (date_of_birth IS NULL
           OR date_of_birth BETWEEN DATE '1900-01-01' AND DATE '2100-01-01')
);

-- Email duy nhất, KHÔNG phân biệt hoa/thường, CHỈ trong số user chưa xóa
CREATE UNIQUE INDEX users_email_active_uniq
  ON users (lower(email))
  WHERE deleted_at IS NULL;

-- Phone duy nhất khi có giá trị, cũng chỉ trong số user chưa xóa
CREATE UNIQUE INDEX users_phone_active_uniq
  ON users (phone)
  WHERE phone IS NOT NULL AND deleted_at IS NULL;

COMMENT ON TABLE  users            IS 'Tài khoản người dùng. Mật khẩu ở bảng user_credentials.';
COMMENT ON COLUMN users.deleted_at IS 'NULL = đang hoạt động. Có giá trị = đã xóa mềm.';
```

Mật khẩu ở bảng riêng — đây là phương án 2 của mục `select: false` ở module [Kiểu dữ liệu](03-data-types.md):

```sql
CREATE TABLE user_credentials (
  user_id       uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  password_hash text        NOT NULL,   -- chuỗi bcrypt/argon2 đầy đủ, đã chứa salt
  updated_at    timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT user_credentials_hash_not_blank_check
    CHECK (length(btrim(password_hash)) > 0)
);
```

### Chú giải — mười quyết định và lý do

| # | Quyết định | Vì sao |
| --- | --- | --- |
| 1 | `id uuid` không phải `bigint` | Module [Kiểu dữ liệu](03-data-types.md) mục 3: marketplace không nên lộ số lượng, và dễ migrate từ ObjectId |
| 2 | `email text` + unique index trên `lower(email)`, **không** `UNIQUE` trên cột | Chặn được `An@x.com` vs `an@x.com` mà vẫn giữ nguyên văn user nhập |
| 3 | Unique index có `WHERE deleted_at IS NULL` | Cho phép đăng ký lại bằng email đã xóa mềm. Bonus: index nhỏ hơn |
| 4 | **Không** có `CHECK (email = lower(email))` | Hoa/thường giữ nguyên văn (quyết định 2) — so sánh không phân biệt hoa thường là việc của index `lower(email)`. Khoảng trắng thừa thì đã bị `users_email_format_check` chặn (regex không cho `[:space:]`). Nếu ép cả lowercase thì index `lower(email)` thành thừa, và phải chọn: hoặc giữ nguyên văn + index biểu thức (cách ở đây), hoặc lưu sẵn lowercase + `UNIQUE` thường — đừng làm cả hai. (Phương án thứ ba: kiểu `citext`, module [Kiểu dữ liệu](03-data-types.md) mục 4) |
| 5 | `name varchar(150)` | Giữ `maxLength: 150` của Mongoose — đây là giới hạn nghiệp vụ thật, đáng để DB chặn |
| 6 | `phone NULL` (không `DEFAULT ''`) | Chọn hướng "NULL = chưa có". Nhất quán toàn schema. Cho phép unique index hoạt động đúng — với `''` thì mọi user chưa nhập số sẽ đụng nhau |
| 7 | `date_of_birth date` không `timestamptz` | Ngày sinh không phụ thuộc timezone. Module [Kiểu dữ liệu](03-data-types.md) mục 5 |
| 8 | `status text` + `CHECK` (không native enum) | Module [Kiểu dữ liệu](03-data-types.md) mục 7: 3 giá trị, không cần thứ tự, `CHECK` ít hối hận nhất |
| 9 | Bỏ `isDeleted`, chỉ giữ `deleted_at` | Module [Kiểu dữ liệu](03-data-types.md) mục 6: một nguồn sự thật, nhiều thông tin hơn |
| 10 | Tách `user_credentials` | Biến kỷ luật "đừng SELECT *" thành cấu trúc. `SELECT * FROM users` **không thể** rò rỉ hash |

Để ý `users_sex_check` viết `sex IS NULL OR sex IN (...)`. Về mặt kỹ thuật `OR sex IS NULL` là **dư** (vì `CHECK` pass với `NULL`), nhưng tôi viết tường minh để người đọc thấy ngay rằng NULL là hợp lệ có chủ đích, không phải sơ suất. Đây là kiểu chi tiết phân biệt schema được viết cẩn thận với schema chỉ chạy được.

### Bảng nối `user_roles`

`usr_roles: [ObjectId]` là quan hệ nhiều-nhiều:

```sql
CREATE TABLE user_roles (
  user_id    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  role_id    uuid NOT NULL REFERENCES roles(id) ON DELETE RESTRICT,
  granted_at timestamptz NOT NULL DEFAULT now(),
  granted_by uuid NULL REFERENCES users(id) ON DELETE SET NULL,

  PRIMARY KEY (user_id, role_id)
);

-- Chiều ngược: "role này đang gán cho những ai"
CREATE INDEX user_roles_role_id_idx ON user_roles (role_id);
```

Ba điểm đáng chú ý:

- Composite PK vừa định danh vừa chặn gán trùng
- `granted_at`, `granted_by` là **thuộc tính của quan hệ** — thứ mà `[ObjectId]` trong Mongo không chỗ nào chứa được. Bảng nối cho bạn audit trail miễn phí
- Index cho `role_id` phải **tự tạo** — nhắc lại điều ở mục 6: FK không tự index phía con, và composite PK `(user_id, role_id)` không giúp query theo `role_id`

---

## 11. Làm mẫu đầy đủ: bảng `shops`

Nguồn: [`src/features/shop/models/index.ts`](../../../src/features/shop/models/index.ts)

```sql
CREATE TABLE shops (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  owner_id    uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,

  name        varchar(150) NOT NULL,
  slug        text        NOT NULL,
  description text        NOT NULL DEFAULT '',
  logo_url    text        NULL,

  status      text        NOT NULL DEFAULT 'active',

  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  deleted_at  timestamptz NULL,

  CONSTRAINT shops_status_check
    CHECK (status IN ('active','inactive')),

  CONSTRAINT shops_name_not_blank_check
    CHECK (length(btrim(name)) > 0),

  CONSTRAINT shops_slug_format_check
    CHECK (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$')
);

CREATE INDEX shops_owner_id_idx ON shops (owner_id);

CREATE UNIQUE INDEX shops_slug_active_uniq
  ON shops (slug) WHERE deleted_at IS NULL;
```

### Chú giải — bốn quyết định đáng bàn

**1. `owner_id ... ON DELETE RESTRICT`**

Không cho xóa user còn sở hữu shop. Nghiệp vụ buộc phải xử lý tường minh: chuyển quyền sở hữu, hoặc đóng shop trước.

So sánh với hiện trạng Mongo: [`shop_owner`](../../../src/features/shop/models/index.ts#L14-L18) có `ref: 'User'` nhưng không ai kiểm tra. Xóa user → shop thành mồ côi → mọi query `populate('shop_owner')` trả `null` → trang shop crash. Bug này chỉ lộ khi có người thật xóa tài khoản, thường là ở production.

**2. `name` là `NOT NULL` ở Postgres, nhưng Mongoose không có `required`**

Đọc lại [`shop_name`](../../../src/features/shop/models/index.ts#L19-L23): không `required`. Nghĩa là hiện tại **có thể tồn tại shop không tên**. Khi chuyển sang Postgres, bạn buộc phải quyết định: shop không tên có hợp lệ không?

Câu trả lời rõ ràng là **không**. Đây là ví dụ cho luận điểm ở module [Từ document sang quan hệ](01-mongo-to-relational.md) mục 3.1: Postgres **buộc bạn nghĩ trước** những câu mà kiểu gì bạn cũng phải nghĩ.

Và điều này cũng có nghĩa: khi migrate dữ liệu thật, bạn sẽ phát hiện các hàng vi phạm. Đó không phải rắc rối của migration — đó là **dữ liệu hỏng đã tồn tại sẵn** mà giờ mới lộ ra. Module [DDL và migration](../6-operations/01-ddl-and-migrations.md) nói về chuyện này.

**3. `slug NOT NULL` + unique + `CHECK` định dạng**

Mongo hiện không có slug cho shop. Nhưng URL `/shop/cua-hang-abc` đẹp hơn `/shop/6712f3a...` cho SEO — và marketplace thì SEO là sống còn. `CHECK` định dạng chặn slug rác (hoa, khoảng trắng, ký tự đặc biệt) ngay từ đầu.

**4. Thiếu gì so với một `shops` thật ở production?**

Nhìn schema này, tôi thấy nó **chưa đủ cho marketplace thật**. Cần thêm: địa chỉ shop (cho tính phí ship), số điện thoại liên hệ, thông tin thuế/kinh doanh, `rating_average` + `rating_count`, `commission_rate`, `verified_at`.

Tôi **không** thêm chúng, vì doc này dạy cách thiết kế chứ không phải xây sản phẩm. Nhưng đây là bài học nghề: khi thiết kế bảng, hãy hỏi *"vận hành thật cần biết gì về thực thể này?"* — không phải chỉ *"Mongo hiện có field gì?"*. Migration là **cơ hội tốt nhất** để sửa những thiếu sót của thiết kế cũ.

---

## 12. Trade-offs

| Bạn nhận được | Bạn phải trả |
| --- | --- |
| Dữ liệu **không thể** rơi vào trạng thái vô nghĩa | Mỗi thay đổi nghiệp vụ có thể cần migration; không "sửa nhanh" bằng cách nhét giá trị lạ |
| Schema là tài liệu luôn đúng | Đọc `\d` cần biết đọc SQL — rào cản với người mới vào dự án |
| Bug lộ ngay tại điểm ghi, không phải 6 tháng sau | Nhiều lỗi hơn ở giai đoạn phát triển (đây là **lợi ích** hóa trang thành phiền phức) |
| FK loại bỏ hẳn orphan record | Chi phí ghi tăng nhẹ; phải tự tạo index cho cột FK; thứ tự insert/delete bị ràng buộc |
| CHECK diễn đạt được luật mà Mongoose không thể | CHECK phức tạp làm khó hiểu schema; không dùng được hàm non-immutable |
| Partial unique index xử lý gọn soft-delete và "một mặc định" | Phải nhớ điều kiện `WHERE` khi debug "sao nó cho trùng?" |
| Constraint có tên → lỗi tự giải thích | Phải đặt tên tử tế, thêm việc lúc viết |

**Chi phí thật lớn nhất, nói thẳng:** thay đổi schema chậm hơn. Ở Mongo, thêm field là 0 công. Ở Postgres là một migration phải viết, review, test, deploy.

Đó là trade-off **đúng** với dữ liệu đơn hàng và tồn kho, và có thể là **sai** với một feature đang thử nghiệm nhanh. Biết được mình đang ở tình huống nào là công việc của bạn, không phải của tài liệu.

---

## 13. Bài tập

Từ đây bạn tự viết. Tôi cho spec và tiêu chí, không cho đáp án.

### Bài 1 — `resources` và `roles` (khởi động)

Nguồn: [`resource.model.ts`](../../../src/features/rbac/models/resource.model.ts), [`role.model.ts`](../../../src/features/rbac/models/role.model.ts)

Yêu cầu:
- `resources`: `id`, `name`, `slug`, `description`, timestamps. `name` duy nhất, không rỗng
- `roles`: `id`, `name`, `slug`, `status`, `description`, timestamps. `name` duy nhất, `status ∈ {active, block, pending}`

Câu hỏi phải trả lời trong comment của DDL:
- `roles.name` hiện có `enum: ['user','shop','admin']`. Giữ `CHECK` hay bỏ? **Gợi ý:** nếu giữ, bạn không thể tạo role mới (`moderator`, `shop_staff`) mà không migration. Mục đích của bảng `roles` là gì nếu tập role bị cố định trong schema?

<details><summary>Đáp án</summary>

```sql
CREATE TABLE resources (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL CONSTRAINT resources_name_unique UNIQUE,
    slug text NOT NULL,
    description text,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT resources_name_not_blank CHECK (btrim(name) <> '')
);

CREATE TABLE roles (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL CONSTRAINT roles_name_unique UNIQUE,
    slug text NOT NULL,
    status text NOT NULL DEFAULT 'pending',
    description text,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT roles_status_valid CHECK (status IN ('active', 'block', 'pending'))
);
```

Giữ miền `status` trong CHECK. Tên role do dữ liệu quản lý, nên thêm role bằng INSERT. `updated_at` cần được đặt khi update bằng ứng dụng hoặc trigger.

</details>

### Bài 2 — `role_grants` (tách mảng nhúng đầu tiên)

Tách [`rol_grants[]`](../../../src/features/rbac/models/role.model.ts#L37-L43) thành bảng.

Yêu cầu:
- FK về `roles` (cascade) và `resources` (restrict)
- Một role không được có hai grant cho cùng một resource
- `actions` là danh sách như `['create:any','read:own']` — bạn quyết định `text[]` hay bảng con thứ ba. **Chạy test 3 câu ở module [Kiểu dữ liệu](03-data-types.md) mục 8 và viết ra kết luận**
- `attributes text NOT NULL DEFAULT '*'`

Câu hỏi nâng cao: `actions` có định dạng `<verb>:<scope>` với verb ∈ {create,read,update,delete} và scope ∈ {any,own}. Có nên `CHECK` định dạng này? Lợi và hại?

<details><summary>Đáp án</summary>

```sql
CREATE TABLE role_grants (
    role_id bigint REFERENCES roles(id) ON DELETE CASCADE,
    resource_id bigint REFERENCES resources(id) ON DELETE RESTRICT,
    actions text[] NOT NULL,
    attributes text NOT NULL DEFAULT '*',
    PRIMARY KEY (role_id, resource_id),
    CHECK (cardinality(actions) > 0 AND
           array_position(actions, NULL) IS NULL AND
           actions <@ ARRAY['create:any', 'create:own', 'read:any', 'read:own',
                            'update:any', 'update:own', 'delete:any', 'delete:own'])
);
CREATE INDEX role_grants_resource_idx ON role_grants(resource_id);
```

Mảng phù hợp nếu tập nhỏ, không cần FK trên từng phần tử và thường đọc cả grant. CHECK kiểm soát miền và ngăn phần tử NULL. Nếu cần tra quyền theo metadata, hoặc mỗi quyền có vòng đời riêng, tách `role_grant_actions` với khóa gồm role, resource và action.

</details>

### Bài 3 — `api_keys` (quyết định array vs bảng nối)

Nguồn: [`apiKey/models/index.ts`](../../../src/features/apiKey/models/index.ts)

Chú ý: `key` là **secret**. Hai câu hỏi thiết kế:
1. Nên lưu `key` nguyên văn hay hash của nó? (nghĩ về việc DB bị dump/leak)
2. `permissions: ['0000','1111','2222']` — những chuỗi này nghĩa là gì? **Gợi ý:** magic string không tự giải thích là mùi code. Migration là dịp tốt để đổi thành tên có nghĩa

Thêm: `expires_at`, `last_used_at`, `revoked_at` — bạn tự quyết định có cần không, và giải thích.

<details><summary>Đáp án</summary>

Sinh secret có đủ entropy và chỉ hiển thị lúc tạo. Lưu ID/prefix công khai để tra và digest hoặc HMAC của secret để xác minh. Đổi mã quyền thành tên như `product:read`. Dùng bảng nối nếu quyền dùng chung hoặc có metadata và FK. `expires_at` giới hạn tuổi thọ, `revoked_at` thu hồi tức thời, `last_used_at` hỗ trợ audit. Nếu lưu lượt dùng gần nhất, cập nhật có giới hạn để tránh ghi vào cùng một hàng mỗi request.

</details>

### Bài 4 — `carts` và `cart_items` (bài đầu tiên có suy nghĩ thật)

Nguồn: [`cart/model/index.ts`](../../../src/features/cart/model/index.ts)

Yêu cầu:
- `carts`: `user_id` FK, `state` với 4 giá trị, timestamps
- **Đúng một giỏ `active` per user** (dùng partial unique index — mục 5 bài toán C)
- `cart_items`: FK về `carts` (cascade) và `skus`, `quantity` với `CHECK (quantity > 0)`
- Một SKU không xuất hiện hai lần trong cùng một giỏ
- **Bỏ** các field copy `name`/`price`/`thumb` (module [Từ document sang quan hệ](01-mongo-to-relational.md) mục 4 — chuẩn hóa)

Ba câu hỏi phải trả lời:
1. `cart_items.sku_id` nên `ON DELETE` gì? Suy nghĩ: shop xóa SKU khi user đang có nó trong giỏ — hành vi nào tốt cho user, hành vi nào tốt cho tính đúng đắn dữ liệu?
2. Bạn vừa bỏ field `price` khỏi `cart_items`. Nhưng nếu giá đổi giữa lúc user thêm vào giỏ và lúc checkout thì hiện gì? **Gợi ý:** đây là quyết định UX, không phải quyết định DB. Nhưng có một field bạn *có thể* thêm để phát hiện được sự thay đổi đó
3. `cart_count_product` là dữ liệu dẫn xuất. Giữ hay bỏ? Nếu giữ thì làm sao đảm bảo nó không lệch?

<details><summary>Đáp án</summary>

```sql
CREATE TABLE carts (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    state text NOT NULL DEFAULT 'active'
        CHECK (state IN ('active', 'pending', 'completed', 'failed')),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX carts_user_idx ON carts(user_id);
CREATE UNIQUE INDEX carts_one_active_per_user ON carts(user_id)
WHERE state = 'active';

CREATE TABLE cart_items (
    cart_id bigint REFERENCES carts(id) ON DELETE CASCADE,
    sku_id bigint REFERENCES skus(id) ON DELETE RESTRICT,
    quantity integer NOT NULL CHECK (quantity > 0),
    PRIMARY KEY (cart_id, sku_id)
);
CREATE INDEX cart_items_sku_idx ON cart_items(sku_id);
```

Index giới hạn **tối đa một** giỏ active. Nếu nghiệp vụ yêu cầu đúng một tại mọi lúc, phải có quy tắc tạo/chuyển giỏ trong transaction. RESTRICT hợp với việc ngừng bán bằng xóa mềm để báo lý do cho khách. Có thể lưu `price_seen` để cảnh báo đổi giá và định giá lại ở checkout. Đếm số dòng bằng `count(*)` khi đọc trước khi cân nhắc cache.

</details>

### Bài 5 — Phá schema của bạn (⭐ bài quan trọng nhất doc này)

Với mọi bảng bạn vừa tạo, viết một file `test_constraints.sql` chứa các câu `INSERT` **cố tình sai**. Mỗi câu kèm comment nói bạn kỳ vọng constraint nào chặn nó.

Danh sách tối thiểu — phải có 12 ca:

```sql
-- 1.  INSERT user không có email                → NOT NULL
-- 2.  INSERT hai user cùng email khác hoa/thường → users_email_active_uniq
-- 3.  INSERT user email không đúng định dạng     → users_email_format_check
-- 4.  INSERT user email có chữ HOA               → KHÔNG bị chặn (giữ nguyên văn — quyết định 4)
-- 5.  INSERT user status = 'banned'              → users_status_check
-- 6.  INSERT shop với owner_id không tồn tại     → FK violation
-- 7.  DELETE user đang sở hữu shop               → FK RESTRICT
-- 8.  DELETE user có user_roles                  → CASCADE (thành công, xóa cả grant)
-- 9.  INSERT hai user_roles giống nhau           → composite PK
-- 10. INSERT hai giỏ 'active' cho cùng user      → carts_one_active_per_user
-- 11. INSERT cart_item với quantity = 0          → CHECK
-- 12. INSERT hai cart_item cùng sku vào một giỏ  → UNIQUE
```

Chạy từng câu. Với mỗi câu:
- **Bị chặn đúng như dự đoán?** ✅ Đọc kỹ thông báo lỗi — nó có nói rõ constraint nào không? Nếu tên constraint vô nghĩa, đổi tên cho tốt hơn
- **Không bị chặn?** ❌ Schema thiếu ràng buộc. Tìm ra và thêm vào
- **Bị chặn nhưng bởi constraint khác dự đoán?** 🤔 Thú vị nhất. Nghĩa là bạn hiểu chưa đúng một constraint nào đó. Tìm hiểu tại sao

Sau đó **soft delete** user ở ca 2 và thử insert lại email đó. Nó phải **thành công** — nếu bị chặn, partial index của bạn viết sai.

File này giữ lại. Nó là bộ test schema của bạn, và bạn sẽ chạy lại nó mỗi lần đổi schema.

<details><summary>Đáp án</summary>

Dùng các ca 1–12 làm kết quả mong đợi. Đặt mỗi ca trong fixture riêng hoặc dùng SAVEPOINT và `ROLLBACK TO SAVEPOINT` sau lỗi để chạy được ca tiếp theo. Kiểm tra SQLSTATE `23502` cho NOT NULL, `23503` cho FK, `23505` cho unique và `23514` cho CHECK. Ca 4 và 8 phải thành công. Với ca 8, kiểm tra thêm các dòng `user_roles` của user đã biến mất. Ca 2 thành công sau xóa mềm chỉ khi index duy nhất giới hạn các hàng đang hoạt động. Ví dụ dùng `CREATE UNIQUE INDEX users_email_active_uniq ON users (lower(email)) WHERE deleted_at IS NULL;`.

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được vì sao `CHECK (price > 0)` **không** chặn `price = NULL`
- [ ] Viết được partial unique index cho "đúng một mặc định trong mỗi nhóm", không cần xem lại doc
- [ ] Chọn được `ON DELETE` cho một FK mới bất kỳ bằng câu hỏi *"hàng con còn nghĩa gì khi cha mất?"*
- [ ] Nói được vì sao phải **tự** tạo index cho cột FK, và điều gì xảy ra nếu không
- [ ] Nêu được 2 việc mà `UNIQUE INDEX` làm được nhưng `UNIQUE` constraint không, và 1 việc ngược lại
- [ ] Đã chạy đủ 12 ca ở bài 5 và **đọc** từng thông báo lỗi
- [ ] Giải thích được vì sao tách `user_credentials` tốt hơn kỷ luật "đừng SELECT *"

---

**Tiếp theo:** [Chuẩn hóa, anti-pattern và lịch sử](06-normalization-and-history.md) — vì sao một sự thật chỉ nên nằm một chỗ, những thiết kế "trông linh hoạt" mà hỏng, và cách lưu giá theo thời gian. Rồi tới [Workshop thiết kế schema cho dự án](05-schema-design-workshop.md) — bài tập lớn nhất: 20 bảng còn lại, gồm cả những quyết định thật sự khó.

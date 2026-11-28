# 01 — Transaction và Concurrency: bài toán oversell

> Đây là module quan trọng nhất cho một hệ thống e-commerce, vì đây là chỗ **tiền thật bị mất khi làm sai**.
>
> Bán 100 chiếc áo khi chỉ có 80 chiếc trong kho không phải bug hiển thị. Đó là 20 khách hàng bị hủy đơn, 20 lần xin lỗi, và một shop mất niềm tin vào nền tảng của bạn. Bug này **chỉ xuất hiện khi có tải** — nghĩa là nó xuất hiện đúng lúc flash sale, đúng lúc bạn có nhiều khách nhất.
>
> Module này có nhiều bài tập **hai cửa sổ psql**. Đó là cách duy nhất để thật sự hiểu concurrency: bạn phải **thấy** nó xảy ra.

**Điều kiện:** [MVCC](../3-engine-internals/01-mvcc.md) · [DB thực hành](../labs/01-setup.md) · mở được **hai** cửa sổ `psql` cùng lúc

---

## Mục lục

1. [ACID — bốn chữ, giải thích cho người dùng thật](#1-acid--bốn-chữ-giải-thích-cho-người-dùng-thật)
2. [MVCC — cơ chế nền của mọi thứ](#2-mvcc--cơ-chế-nền-của-mọi-thứ)
3. [Isolation level và các dị thường](#3-isolation-level-và-các-dị-thường)
4. [Lost update: bug làm bán quá tồn kho](#4-lost-update-bug-làm-bán-quá-tồn-kho)
5. [Ba cách chống oversell — chọn cái nào](#5-ba-cách-chống-oversell--chọn-cái-nào)
6. [SELECT FOR UPDATE và các biến thể](#6-select-for-update-và-các-biến-thể)
7. [Deadlock: vì sao xảy ra, làm sao tránh](#7-deadlock-vì-sao-xảy-ra-làm-sao-tránh)
8. [Advisory lock](#8-advisory-lock)
9. [Idempotency: chống tạo đơn trùng](#9-idempotency-chống-tạo-đơn-trùng)
10. [Luồng checkout hoàn chỉnh](#10-luồng-checkout-hoàn-chỉnh)
11. [Transaction trong Node.js — những cái bẫy](#11-transaction-trong-nodejs--những-cái-bẫy)
12. [Outbox pattern cho Kafka/RabbitMQ](#12-outbox-pattern-cho-kafkarabbitmq)
13. [Trade-offs](#13-trade-offs)
14. [Bài tập](#14-bài-tập)

---

## 1. ACID — bốn chữ, giải thích cho người dùng thật

| Chữ | Nghĩa | Ví dụ trong dự án |
| --- | --- | --- |
| **A**tomicity | Hoặc tất cả, hoặc không gì | Trừ tồn kho + tạo đơn + xóa giỏ: nếu tạo đơn fail, tồn kho **phải** hoàn nguyên |
| **C**onsistency | Đi từ trạng thái hợp lệ sang trạng thái hợp lệ — constraint không bao giờ bị vi phạm khi commit | `CHECK (stock_on_hand >= 0)`: không transaction nào commit được tồn kho âm |
| **I**solation | Transaction đồng thời không giẫm lên nhau — **mức độ** "không giẫm" do isolation level quyết định | Hai người cùng mua SKU cuối cùng: chỉ một người thắng (nếu bạn viết đúng cách ở mục 5) |
| **D**urability | Đã báo commit là đã ghi, kể cả mất điện ngay sau đó | Đơn hàng đã xác nhận không biến mất khi server crash — nó được dựng lại từ WAL |

> **Mẹo nhớ:** A = *tất cả hoặc không gì* · C = *luật không bao giờ gãy* · I = *không giẫm chân nhau* · D = *đã hứa là giữ*.
>
> **Chú thích cho người kỹ tính:** hầu hết constraint được kiểm **ngay lúc từng câu ghi**, nhưng constraint `DEFERRABLE` (ví dụ FK trì hoãn) chỉ kiểm **lúc commit** — nên giữa transaction bạn được chèn hàng con trước, hàng cha sau. Còn "đã hứa là giữ" đúng với cấu hình mặc định (`fsync`, `synchronous_commit = on`) và ổ đĩa không nói dối về việc flush; tắt `synchronous_commit` là bạn đổi một chút độ bền lấy tốc độ, chủ động.

Ba chữ đầu khá trực quan. **Isolation là chữ khó nhất và là toàn bộ nội dung module này** — vì "không giẫm chân nhau" có **nhiều mức độ**, và bạn phải chọn mức.

---

## 2. MVCC — cơ chế nền của mọi thứ

Mục này chỉ **nhắc lại**. Cơ chế đầy đủ (`xmin`/`xmax`, snapshot, hàng chết, `VACUUM`, HOT), kèm thí nghiệm, nằm ở module [MVCC](../3-engine-internals/01-mvcc.md). Bốn điều cần mang theo vào module này:

1. **`UPDATE` = viết phiên bản mới + đánh dấu phiên bản cũ hết hạn.** Nên người đọc không chặn người ghi và ngược lại. Chỉ **hai người cùng ghi một hàng** mới phải chờ nhau, và toàn bộ mục 4–8 xoay quanh cái "chờ" đó. Hệ quả phụ: `UPDATE` đắt hơn bạn tưởng (thường phải ghi thêm vào **mọi** index), nên ghi ít lần với nhiều hàng tốt hơn ghi nhiều lần với ít hàng. Đây cũng là lý do ở module [Từ document sang quan hệ](../2-data-modeling/01-mongo-to-relational.md) mảng nhúng lớn là vấn đề: sửa một phần tử là ghi lại cả mảng.
2. **Snapshot quyết định bạn thấy gì.** `READ COMMITTED` chụp snapshot ở đầu **mỗi câu lệnh**; `REPEATABLE READ` chụp ở **câu lệnh đầu tiên** rồi dùng tới hết transaction. Toàn bộ bảng dị thường ở mục 3 là hệ quả của câu này ([MVCC mục 4](../3-engine-internals/01-mvcc.md#4-snapshot--mỗi-transaction-thấy-một-thế-giới)).
3. **Hàng chết cần `VACUUM`, và transaction dài chặn `VACUUM` của cả database** ([MVCC mục 8](../3-engine-internals/01-mvcc.md#8-transaction-dài--kẻ-thù-thầm-lặng)). Một `BEGIN` bị quên `COMMIT` trong code có thể làm phình cả hệ thống.
4. **`count(*)` phải đếm thật**, vì mỗi snapshot thấy một số hàng khác nhau.

> **Quy tắc:** transaction phải **ngắn**. Đừng gọi API bên ngoài, đừng chờ user, đừng xử lý ảnh **ở trong** transaction. Mở, làm việc DB, commit ngay.

---

## 3. Isolation level và các dị thường

### Bốn mức, và Postgres thực sự có ba

| Mức | Postgres hỗ trợ | Ghi chú |
| --- | --- | --- |
| Read Uncommitted | Có tên nhưng **hành xử như Read Committed** | Postgres không bao giờ cho đọc dữ liệu chưa commit |
| **Read Committed** | ✅ **Mặc định** | 95% trường hợp dùng cái này |
| **Repeatable Read** | ✅ | Thực chất là snapshot isolation |
| **Serializable** | ✅ | Mạnh nhất, dùng SSI (Serializable Snapshot Isolation) |

### Các dị thường, và mức nào chặn được

| Dị thường | Nghĩa | Read Committed | Repeatable Read | Serializable |
| --- | --- | --- | --- | --- |
| Dirty read | Đọc dữ liệu chưa commit | ✅ Không xảy ra | ✅ | ✅ |
| Non-repeatable read | Đọc lại cùng hàng, giá trị khác | ❌ **Xảy ra** | ✅ | ✅ |
| Phantom read | Đọc lại cùng điều kiện, có hàng mới | ❌ **Xảy ra** | ✅ | ✅ |
| **Lost update** | Hai transaction ghi, một cái mất | ❌ **Xảy ra** | ⚠️ Bị chặn bằng lỗi | ⚠️ Bị chặn bằng lỗi |
| **Write skew** | Hai transaction đọc rồi ghi chéo, kết quả vi phạm bất biến | ❌ **Xảy ra** | ❌ **Xảy ra** | ✅ |

Hai dòng cuối in đậm là hai dòng làm sập e-commerce. Chúng ta sẽ mổ **lost update** ở mục 4.

### Read Committed — mặc định, và điều bạn phải biết về nó

Mỗi **câu lệnh** thấy dữ liệu đã commit tại thời điểm **câu lệnh đó bắt đầu**, không phải khi transaction bắt đầu.

```
Session A                              Session B
BEGIN;
SELECT stock_on_hand FROM inv_lab      -- thấy 50
  WHERE sku_id = 139;
                                       UPDATE inv_lab SET stock_on_hand = 30
                                         WHERE sku_id = 139;   -- tự commit
SELECT stock_on_hand FROM inv_lab      -- thấy 30 (!) — non-repeatable read
  WHERE sku_id = 139;
COMMIT;
```

(`inv_lab` là bảng bản sao dựng ở [mục 14](#chuẩn-bị-bảng-thí-nghiệm); bạn sẽ tự chạy kịch bản này ở bài 2.)

Hai `SELECT` giống hệt nhau trong **cùng một transaction** trả về hai giá trị khác nhau. Đây là hành vi đúng của Read Committed, và nếu logic của bạn giả định hai lần đọc giống nhau, bạn có bug.

### Repeatable Read — snapshot cố định

```sql
BEGIN ISOLATION LEVEL REPEATABLE READ;
```

Snapshot dữ liệu từ các transaction khác được chụp ở **câu lệnh đầu tiên ngoài nhóm điều khiển transaction**. Bạn vẫn thấy các thay đổi do mình ghi trong transaction đó. Hãy thử đọc tồn kho, tự `UPDATE` một đơn vị rồi đọc lần nữa trong cùng transaction. Lần đọc sau thấy số mới của bạn.

Cái giá: nếu bạn `UPDATE` một hàng đã bị transaction khác sửa và commit, bạn nhận lỗi:
```
ERROR: could not serialize access due to concurrent update
```
Ứng dụng **phải retry**. Đây không phải bug, đây là cơ chế — và code của bạn phải xử lý được nó.

### Serializable — như thể chạy tuần tự

```sql
BEGIN ISOLATION LEVEL SERIALIZABLE;
```

Postgres đảm bảo kết quả giống như các transaction chạy **lần lượt**. Nó phát hiện mọi xung đột, kể cả write skew — dị thường mà không mức nào khác chặn được.

Cái giá: nhiều lỗi serialization hơn, nên **bắt buộc** phải có retry loop. Và có chi phí theo dõi predicate lock.

**Khi nào dùng Serializable:** khi bất biến của bạn phụ thuộc vào dữ liệu **bạn đã đọc** chứ không chỉ dữ liệu bạn ghi. Ví dụ: "tổng số reservation của SKU này không được vượt tồn kho" — bạn đọc các reservation khác để quyết định có ghi được không. Đó là write skew, và chỉ Serializable chặn được (nếu bạn không dùng lock tường minh).

### Write skew — hiểu bằng ví dụ

```
Bất biến: tổng reservation ≤ stock_on_hand  (stock_on_hand = 10)
Hiện có: 1 reservation 6 cái

Session A (đặt 3)                  Session B (đặt 3)
BEGIN REPEATABLE READ;             BEGIN REPEATABLE READ;
SELECT sum(quantity) → 6           SELECT sum(quantity) → 6
-- 6 + 3 = 9 ≤ 10 ✅ OK            -- 6 + 3 = 9 ≤ 10 ✅ OK
INSERT reservation 3;              INSERT reservation 3;
COMMIT;  ✅                        COMMIT;  ✅

Kết quả: tổng = 6 + 3 + 3 = 12 > 10 💥
```

Điểm cốt lõi: **cả hai transaction đều ghi vào hàng khác nhau** (hai reservation mới), nên không có xung đột ghi. Repeatable Read không phát hiện được. Nhưng **kết luận của mỗi transaction dựa trên dữ liệu mà transaction kia đã làm sai lệch**.

Đây là lý do bảng reservation (module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md) mục 5) cần cẩn thận hơn một cột `stock` đơn giản.

---

## 4. Lost update: bug làm bán quá tồn kho

### Diễn tả bug bằng timeline

Code trông rất hợp lý:
```typescript
const inv = await getInventory(skuId)         // đọc stock
if (inv.stock < qty) throw new Error('Hết hàng')
await setStock(skuId, inv.stock - qty)        // ghi stock mới
```

Hai người cùng mua chiếc áo cuối cùng (stock = 1):

```
t   Session A (mua 1)                Session B (mua 1)          DB stock
──  ──────────────────────────────   ────────────────────────   ────────
0   BEGIN                                                          1
1   SELECT stock → 1                                               1
2                                    BEGIN                         1
3                                    SELECT stock → 1               1
4   1 >= 1 ✓ OK                                                    1
5                                    1 >= 1 ✓ OK                   1
6   UPDATE stock = 1 - 1 = 0                                        0
7   COMMIT                                                          0
8                                    UPDATE stock = 1 - 1 = 0       0
9                                    COMMIT                         0

Kết quả: 2 đơn hàng được tạo. Tồn kho = 0. Chỉ có 1 chiếc áo. 💥
```

Update của A **bị mất** — B ghi đè bằng giá trị tính từ dữ liệu cũ. Đó là **lost update**.

### Ba điều làm bug này đặc biệt nguy hiểm

1. **Không bao giờ xuất hiện khi test bằng tay.** Bạn phải click hai lần trong cùng ~5 millisecond
2. **Không lỗi, không cảnh báo.** Cả hai transaction commit thành công. Log sạch
3. **Xuất hiện đúng lúc tệ nhất.** Flash sale, sản phẩm hot, khuyến mãi — chính lúc nhiều người cùng mua một SKU

Và nó **không phụ thuộc ngôn ngữ hay ORM**. Mọi mẫu "đọc rồi ghi" đều có bug này, kể cả code Mongoose hiện tại.

---

## 5. Ba cách chống oversell — chọn cái nào

### Cách 1 — Atomic UPDATE có điều kiện ⭐ (tốt nhất cho tồn kho)

**Đừng đọc rồi ghi. Hãy để DB tự tính và tự kiểm tra trong một câu lệnh:**

```sql
UPDATE inventories
SET stock_reserved = stock_reserved + $2,
    updated_at = now()
WHERE sku_id = $1
  AND $2::integer > 0
  AND stock_on_hand - stock_reserved >= $2
RETURNING stock_on_hand - stock_reserved AS remaining;
```

Tầng application:
```typescript
if (!Number.isInteger(qty) || qty < 1 || qty > 2_147_483_647) {
  throw new RangeError('Số lượng phải là số nguyên dương trong phạm vi PostgreSQL integer')
}
const { rowCount } = await client.query(sql, [skuId, qty])
if (rowCount === 0) throw new OutOfStockError(skuId)
```

**Đoán trước:** nếu tồn khả dụng là 2, câu SQL trả bao nhiêu hàng với số lượng `0`, `-1`, `3` và `2`? Chạy lần lượt trong một `BEGIN`, đọc tồn sau mỗi lần, rồi `ROLLBACK`. Ba lần đầu trả 0 hàng. Lần cuối trả 1 hàng với `remaining = 0`. Tầng ứng dụng phân biệt số lượng sai và hết hàng.

**Vì sao nó đúng:** một câu `UPDATE` là **nguyên tử**. Postgres tự lock hàng khi ghi, và điều kiện `WHERE` được đánh giá **trên dữ liệu mới nhất** (ở Read Committed, `UPDATE` đọc lại hàng sau khi lấy được lock — hành vi này gọi là *EvalPlanQual*). Không có khoảng trống giữa "kiểm tra" và "ghi", vì chúng là **cùng một hành động**.

Chạy lại timeline ở mục 4:

```
t   Session A                        Session B                  DB
0   UPDATE ... WHERE avail >= 1                                  1
1   → lấy lock hàng, avail=1 ✓, ghi 0                            0
2                                    UPDATE ... WHERE avail >= 1
3                                    → CHỜ lock của A
4   COMMIT                                                        0
5                                    → lock được thả, ĐỌC LẠI
6                                    → avail = 0, 0 >= 1 ✗
7                                    → rowCount = 0 → "Hết hàng"

Kết quả: 1 đơn thành công, 1 đơn báo hết hàng. ĐÚNG ✅
```

| Ưu | Nhược |
| --- | --- |
| **Không bao giờ oversell**, ở mọi isolation level | Chỉ áp dụng được khi logic diễn đạt được trong một câu SQL |
| Nhanh nhất — một round-trip, lock giữ trong micro giây | Không đọc được giá trị cũ để hiển thị "chỉ còn 3 cái" |
| Ở Read Committed (mặc định): **không cần retry loop** | Ở Repeatable Read/Serializable: người chờ nhận lỗi `40001` thay vì đọc lại, nên **phải** retry |
| Không thể viết sai một cách âm thầm | |

Dòng thứ ba quan trọng: hành vi "chờ xong thì **đọc lại** hàng mới nhất rồi kiểm điều kiện" (EvalPlanQual) là của **Read Committed**. Ở `REPEATABLE READ` và `SERIALIZABLE`, transaction không được phép thấy dữ liệu mới hơn snapshot của nó, nên khi hàng đã bị người khác sửa và commit, Postgres trả `ERROR: could not serialize access due to concurrent update` (mã `40001`). Vẫn **đúng** (không oversell), nhưng code phải bắt lỗi và chạy lại cả transaction ([mục 7](#retry-loop-đúng-cách)). Bạn sẽ thấy cả hai hành vi ở bài 2.

**Đây là cách bạn nên dùng cho tồn kho.** Nó đơn giản nhất và khó làm sai nhất.

Và **luôn** kèm constraint làm lưới an toàn:
```sql
CHECK (stock_reserved >= 0 AND stock_reserved <= stock_on_hand)
```
Nếu logic app có bug ở đâu đó, DB chặn thay vì để dữ liệu lệch âm thầm.

### Cách 2 — Pessimistic lock (`SELECT FOR UPDATE`)

Khi bạn **cần** đọc rồi mới quyết định:

```sql
BEGIN;

SELECT stock_on_hand, stock_reserved
FROM inventories
WHERE sku_id = $1
FOR UPDATE;              -- ← khóa hàng này. Ai khác FOR UPDATE sẽ phải CHỜ

-- Giờ bạn có thể tính toán phức tạp ở tầng app một cách an toàn
-- (nhưng đừng lâu quá — bạn đang giữ lock)

UPDATE inventories SET stock_reserved = $2 WHERE sku_id = $1;
INSERT INTO inventory_reservations (...) VALUES (...);

COMMIT;                  -- ← lock được thả ở đây
```

| Ưu | Nhược |
| --- | --- |
| Diễn đạt được logic phức tạp | Lock giữ suốt transaction → giảm throughput |
| Đọc được giá trị trước khi quyết định | Rủi ro **deadlock** nếu lock nhiều hàng sai thứ tự |
| Dễ hiểu, dễ suy luận | Hàng nóng (SKU flash sale) thành điểm nghẽn: mọi người xếp hàng |

**Dùng khi:** cần đọc nhiều bảng để quyết định, hoặc logic không diễn đạt được bằng một câu SQL.

(Ví dụ trên dùng `FOR UPDATE` cho dễ nhận ra. Mục 6 giải thích vì sao trong thực tế bạn thường nên viết `FOR NO KEY UPDATE`.)

### Cách 3 — Optimistic lock (cột `version`)

```sql
-- Thêm cột:  version integer NOT NULL DEFAULT 0

UPDATE inventories
SET stock_reserved = $2, version = version + 1
WHERE sku_id = $1 AND version = $3;    -- ← version đọc được lúc trước
```

`rowCount = 0` nghĩa là có người khác đã sửa → **retry từ đầu**.

| Ưu | Nhược |
| --- | --- |
| Không giữ lock → throughput cao khi ít xung đột | **Bắt buộc** có retry loop ở app |
| Không deadlock | Xung đột cao (flash sale) → retry liên tục, tệ hơn cách 2 |
| Tốt cho dữ liệu ít bị tranh chấp | Cần thêm cột và kỷ luật dùng nó ở mọi query |

**Dùng khi:** cập nhật hồ sơ (user, shop, product) — nơi hai người cùng sửa là chuyện hiếm, nhưng nếu xảy ra bạn muốn biết chứ không âm thầm ghi đè.

### Bảng quyết định

| Tình huống | Cách dùng |
| --- | --- |
| Trừ/cộng tồn kho | **Cách 1** — atomic UPDATE |
| Tăng bộ đếm (`uses_count`, `view_count`) | **Cách 1** |
| Thêm vào giỏ | **Cách 1** — `ON CONFLICT DO UPDATE` (module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md) mục 8) |
| Checkout nhiều SKU + tạo đơn + áp mã | **Cách 2** — lock theo thứ tự cố định (mục 7) |
| Sửa thông tin sản phẩm/shop từ admin UI | **Cách 3** — báo "dữ liệu đã bị người khác sửa" |
| Bất biến trên **tập** hàng (tổng reservation ≤ stock) | **Serializable** hoặc lock hàng cha |

---

## 6. SELECT FOR UPDATE và các biến thể

### Bốn mức lock hàng

```sql
SELECT ... FOR UPDATE;         -- mạnh nhất: định xóa hàng hoặc đổi khóa (PK/UNIQUE)
SELECT ... FOR NO KEY UPDATE;  -- định sửa cột KHÔNG phải khóa. Không chặn FOR KEY SHARE
SELECT ... FOR SHARE;          -- nhiều người đọc-khóa được, nhưng chặn ghi
SELECT ... FOR KEY SHARE;      -- yếu nhất: chỉ chặn xóa hàng / đổi khóa. FK check dùng mức này
```

**Mặc định nên dùng `FOR NO KEY UPDATE`**, không phải `FOR UPDATE`. Lý do nằm ở dòng cuối: mỗi khi bạn `INSERT` một hàng con có FK (ví dụ `cart_items.cart_id`), Postgres khóa hàng cha ở mức `FOR KEY SHARE` để chắc hàng cha không bị xóa giữa chừng. `FOR UPDATE` xung đột với mức đó, `FOR NO KEY UPDATE` thì không. Bản thân một câu `UPDATE` thường (sửa cột không phải khóa) cũng chỉ lấy `FOR NO KEY UPDATE`, nên khóa trước bằng `FOR UPDATE` là khóa **mạnh hơn** cái bạn thật sự sắp làm. Chỉ dùng `FOR UPDATE` khi bạn sắp `DELETE` hàng đó hoặc đổi khóa của nó.

**⏸️ THỰC HÀNH 6.1** — hai bảng cha/con tí hon (bảng bổ sung, DB thực hành không có giỏ hàng):

```sql
DROP TABLE IF EXISTS cart_item_lab, cart_lab;
CREATE TABLE cart_lab (
  id          bigint PRIMARY KEY,
  customer_id bigint NOT NULL,
  state       text   NOT NULL DEFAULT 'active'
);
CREATE TABLE cart_item_lab (
  cart_id  bigint  NOT NULL REFERENCES cart_lab (id),
  sku_id   bigint  NOT NULL,
  quantity integer NOT NULL,
  PRIMARY KEY (cart_id, sku_id)
);
INSERT INTO cart_lab (id, customer_id) VALUES (1, 42);
```

```text
-- Session A                                   -- Session B
BEGIN;
SELECT id FROM cart_lab WHERE id = 1
  FOR UPDATE;
                                               INSERT INTO cart_item_lab VALUES (1, 139, 1);
ROLLBACK;
BEGIN;
SELECT id FROM cart_lab WHERE id = 1
  FOR NO KEY UPDATE;
                                               INSERT INTO cart_item_lab VALUES (1, 140, 1);
UPDATE cart_lab SET state = 'completed'
  WHERE id = 1;
                                               INSERT INTO cart_item_lab VALUES (1, 141, 1);
ROLLBACK;
```

→ **Phải thấy:** với `FOR UPDATE`, `INSERT` đầu tiên của B **treo** cho tới khi A `ROLLBACK`, rồi mới `INSERT 0 1`. Với `FOR NO KEY UPDATE`, hai `INSERT` sau của B chạy **ngay lập tức**, kể cả khi A đã `UPDATE` hàng giỏ. · **Ý nghĩa:** khách đang checkout giỏ (A khóa giỏ) thì một tab khác của chính họ vẫn thêm được món vào giỏ nếu A dùng `FOR NO KEY UPDATE`; với `FOR UPDATE`, tab kia đứng hình. Dùng mức khóa **vừa đủ** cho việc bạn sắp làm.

### Ba tùy chọn cực hữu ích

```sql
-- NOWAIT: fail ngay thay vì chờ
SELECT ... FOR UPDATE NOWAIT;
-- → ERROR: could not obtain lock on row
-- Dùng khi: thà báo user "thử lại" hơn là để họ chờ 30 giây

-- SKIP LOCKED: bỏ qua hàng đang bị khóa
SELECT ... FOR UPDATE SKIP LOCKED;
-- Dùng khi: xử lý hàng đợi (mục dưới)

-- Kèm lock_timeout
SET LOCAL lock_timeout = '3s';
SELECT ... FOR UPDATE;
```

### `SKIP LOCKED` — mẫu job queue trong Postgres

Đây là kỹ thuật rất đáng biết. Dự án có Kafka và RabbitMQ, nhưng cho những hàng đợi nhỏ, Postgres làm được và bạn không phải thêm hạ tầng:

```sql
BEGIN;

-- Nhiều worker chạy song song, mỗi worker lấy job KHÁC nhau
UPDATE inventory_reservations
SET status = 'processing'
WHERE id IN (
  SELECT id FROM inventory_reservations
  WHERE status = 'held' AND expires_at < now()
  ORDER BY expires_at
  LIMIT 100
  FOR UPDATE SKIP LOCKED       -- ← chìa khóa: worker khác không chờ, lấy job khác
)
RETURNING id, sku_id, quantity;

-- xử lý...
COMMIT;
```

Không có `SKIP LOCKED`, mọi worker cùng nhắm vào 100 job đầu và xếp hàng chờ nhau — throughput bằng một worker. Với `SKIP LOCKED`, 10 worker xử lý 1000 job song song.

### Cái bẫy: `FOR UPDATE` không chặn `INSERT`

```sql
-- Bạn lock mọi reservation hiện có của SKU
SELECT * FROM inventory_reservations WHERE sku_id = $1 FOR UPDATE;
-- Nhưng transaction khác vẫn INSERT được một reservation MỚI!
```

`FOR UPDATE` lock **các hàng đang tồn tại**. Nó không ngăn hàng mới xuất hiện — đó chính là **phantom**, và là gốc của write skew ở mục 3.

Ba cách giải:
1. **Serializable** — Postgres tự phát hiện
2. **Lock hàng cha**: `SELECT ... FROM inventories WHERE sku_id = $1 FOR NO KEY UPDATE` rồi mới đọc/ghi reservation. Mọi người đi qua cùng một cửa
3. **Atomic UPDATE trên cột cache** `stock_reserved` (cách 1 ở mục 5) — biến bài toán tập hợp thành bài toán một hàng

Cách 2 và 3 là lý do thiết kế ở module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md) mục 5 giữ cột `stock_reserved` trên `inventories`: nó cho bạn **một hàng duy nhất** làm điểm đồng bộ hóa. Đó không chỉ là cache cho hiệu năng — nó là **điểm serialize**.

---

## 7. Deadlock: vì sao xảy ra, làm sao tránh

### Cách nó xảy ra

```
Session A                          Session B
BEGIN;                             BEGIN;
UPDATE inv_lab                     UPDATE inv_lab
  SET ... WHERE sku_id = 1;          SET ... WHERE sku_id = 2;
-- giữ lock hàng 1                 -- giữ lock hàng 2

UPDATE inv_lab                     UPDATE inv_lab
  SET ... WHERE sku_id = 2;          SET ... WHERE sku_id = 1;
-- CHỜ lock hàng 2 (B đang giữ)    -- CHỜ lock hàng 1 (A đang giữ)

         💀 DEADLOCK — cả hai chờ nhau vĩnh viễn
```

Postgres tự phát hiện (sau `deadlock_timeout`, mặc định 1 giây) và **hủy một transaction**:
```
ERROR: deadlock detected
DETAIL: Process 123 waits for ShareLock on transaction 456; blocked by process 789.
```

### Cách tránh: thứ tự lock cố định

> **Quy tắc:** luôn lock các hàng theo **cùng một thứ tự xác định**, ở mọi nơi trong code.

```sql
-- ✅ Sắp xếp trước khi lock
SELECT * FROM inventories
WHERE sku_id = ANY($1)
ORDER BY sku_id          -- ← thứ tự xác định, cùng một thứ tự cho MỌI transaction
FOR NO KEY UPDATE;
```

Với thứ tự cố định, deadlock **không thể xảy ra**: nếu A giữ `sku_1` và cần `sku_2`, thì B (cũng theo thứ tự tăng dần) chưa thể giữ `sku_2` mà chưa qua `sku_1`.

Trong checkout, giỏ hàng có nhiều SKU — **luôn `ORDER BY sku_id`** trước khi lock. Một dòng `ORDER BY` loại bỏ hoàn toàn một lớp bug.

### Bốn nguyên tắc chống deadlock

1. **Thứ tự lock cố định** (quan trọng nhất)
2. **Transaction ngắn** — ít thời gian giữ lock = ít cơ hội đụng nhau
3. **Lock ít hàng nhất có thể** — dùng atomic UPDATE thay FOR UPDATE khi được
4. **Luôn có retry loop** — deadlock là chuyện sẽ xảy ra, không phải chuyện có thể ngăn 100%

### Retry loop đúng cách

```typescript
const RETRYABLE = new Set([
  '40001',  // serialization_failure
  '40P01',  // deadlock_detected
])

async function withRetry<T>(fn: () => Promise<T>, maxAttempts = 3): Promise<T> {
  for (let attempt = 1; ; attempt++) {
    try {
      return await fn()
    } catch (err: any) {
      if (!RETRYABLE.has(err.code) || attempt >= maxAttempts) throw err
      // exponential backoff + jitter: tránh mọi client retry cùng lúc
      const delay = 50 * 2 ** (attempt - 1) * (0.5 + Math.random())
      await new Promise(r => setTimeout(r, delay))
    }
  }
}
```

Hai chi tiết quan trọng:
- **Chỉ retry đúng error code.** Retry một lỗi constraint violation là vô nghĩa — nó sẽ fail y hệt
- **Jitter (yếu tố ngẫu nhiên).** Không có nó, 100 client cùng bị deadlock sẽ cùng retry sau đúng 50ms và deadlock lại

Retry **phải bọc cả transaction**, không chỉ một câu query. Retry một câu trong transaction đã abort thì vô nghĩa — sau lỗi, transaction ở trạng thái `aborted` và mọi lệnh tiếp theo đều fail.

---

## 8. Advisory lock

Lock **không gắn với hàng nào** — bạn tự định nghĩa nghĩa của nó. Postgres chỉ đảm bảo: cùng một khóa số, chỉ một session giữ được.

```sql
-- Lock theo transaction (tự thả khi commit/rollback) — nên dùng cái này
SELECT pg_advisory_xact_lock(hashtext('checkout:user:' || $1));

-- Lock theo session (phải tự thả — dễ rò rỉ nếu code lỗi)
SELECT pg_advisory_lock(12345);
SELECT pg_advisory_unlock(12345);

-- Không chờ, trả true/false (cẩn thận khi dùng ngoài BEGIN, xem ứng dụng 2)
SELECT pg_try_advisory_xact_lock(12345);
```

### Ba ứng dụng thật

**1. Migration runner** (đã nói ở module [DDL và migration](../6-operations/01-ddl-and-migrations.md)): đảm bảo chỉ một instance chạy migration.

```sql
SELECT pg_advisory_lock(hashtext('schema_migrations'));
```

**2. Cron job chạy trên nhiều pod:** chỉ một pod thực sự làm việc.

Cái bẫy: gọi `pg_try_advisory_xact_lock(...)` như một câu **lẻ** (autocommit) thì vô dụng. Câu lẻ là một transaction riêng, nên lock được thả **ngay khi câu đó xong**, trước cả khi job bắt đầu. Pod thứ hai gọi một giây sau vẫn nhận `true`. Hai cách đúng:

```sql
-- Cách 1: xact lock, và làm việc NGAY TRONG transaction đó
BEGIN;
SELECT pg_try_advisory_xact_lock(hashtext('job:cleanup_expired_reservations'));
-- false → ROLLBACK, thoát. true → làm việc ở đây
-- ...
COMMIT;   -- lock tự thả
```

```typescript
// Cách 2: session lock, khi job gồm NHIỀU transaction (ví dụ dọn theo lô)
const client = await pool.connect()
try {
  const { rows } = await client.query(
    "SELECT pg_try_advisory_lock(hashtext('job:cleanup_expired_reservations')) AS ok")
  if (!rows[0].ok) return                      // pod khác đang chạy → thoát
  try {
    await cleanupInBatches(client)             // mọi lô chạy trên CÙNG client này
  } finally {
    await client.query("SELECT pg_advisory_unlock(hashtext('job:cleanup_expired_reservations'))")
  }
} finally {
  client.release()
}
```

Session lock gắn với **connection**, không với transaction. Hai hệ quả: quên `unlock` thì connection quay về pool **vẫn giữ lock** (nên `unlock` phải nằm trong `finally`); và nếu đi qua **PgBouncer ở chế độ transaction pooling**, câu `lock` và câu `unlock` có thể rơi vào hai connection server khác nhau, nên session lock không dùng được ở đó. Khi đó chỉ dùng cách 1.

**3. Serialize theo entity nghiệp vụ:** "một user chỉ checkout một lần tại một thời điểm" — chống double-submit.

```sql
SELECT pg_advisory_xact_lock(hashtext('checkout:' || $1));   -- $1 = customer_id, gọi SAU BEGIN
```

Điểm mạnh: bạn lock được **thứ chưa tồn tại**. Không có hàng nào đại diện cho "quá trình checkout của user X", nhưng bạn vẫn cần loại trừ lẫn nhau. Advisory lock làm được điều mà row lock không làm được.

**Cảnh báo:** `hashtext()` trả `integer` 32-bit → **có thể trùng**. Hai khóa nghiệp vụ khác nhau có thể ra cùng số → chặn nhau vô cớ. Với vài chục loại khóa thì rủi ro không đáng kể; nếu bạn có hàng nghìn loại, hãy dùng dạng hai tham số `pg_advisory_xact_lock(classid, objid)` để phân vùng không gian khóa.

---

## 9. Idempotency: chống tạo đơn trùng

### Vấn đề

User bấm "Đặt hàng". Request đi, nhưng mạng chập chờn, app mobile timeout và **tự retry**. Server nhận **hai** request giống nhau và tạo **hai** đơn hàng. Khách bị trừ tiền hai lần.

Đây không phải chuyện hiếm — nó xảy ra mỗi ngày với mọi app mobile.

### Giải pháp: idempotency key

Client sinh một UUID cho **mỗi lần bấm nút** và gửi kèm:
```
POST /checkout
Idempotency-Key: 7f3a2b1c-...
```

Server (bảng bổ sung, chạy được trên DB thực hành; production dùng `users`/`uuid` thay cho `customers`/`bigint`):

```sql
CREATE TABLE idempotency_keys (
  key           text        NOT NULL,
  customer_id   bigint      NOT NULL REFERENCES customers (id) ON DELETE CASCADE,
  request_hash  text        NOT NULL,
  response      jsonb,
  response_code integer,
  created_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (customer_id, key),
  CHECK ((response IS NULL) = (response_code IS NULL))
);
```

Lấy `customer_id` từ phiên đăng nhập. Mỗi thao tác checkout có một key, dùng lại key đó khi timeout hoặc gửi lại cùng thao tác. Tính hash từ payload nghiệp vụ chuẩn hóa. Tất cả bước dưới đây dùng **một connection và một transaction `READ COMMITTED`**.

```
1. INSERT INTO idempotency_keys (customer_id, key, request_hash)
   VALUES ($1, $2, $3)
   ON CONFLICT (customer_id, key) DO NOTHING
   RETURNING key;

2. Có hàng → thực hiện checkout, ghi outbox và lưu response vào cùng hàng key.
             COMMIT thành công rồi mới trả response.
             Có lỗi → ROLLBACK cả đơn lẫn key.

3. Không có hàng → dùng câu SELECT RIÊNG:
   SELECT request_hash, response_code, response
   FROM idempotency_keys WHERE customer_id = $1 AND key = $2;
   ├── hash khác → kết thúc transaction, trả 422
   └── hash giống → kết thúc transaction, trả mã và body đã lưu
```

Bước kiểm `request_hash` là chi tiết quan trọng mà nhiều triển khai bỏ qua: nó chống việc client dùng lại key cho một request **khác nội dung** — do bug, hoặc cố ý. Không có nó, "mua 1 áo" và "mua 10 áo" cùng key sẽ nhận chung một response, và khách tưởng mình đã đặt 10 cái.

Còn chuyện hai request **cùng lúc** thì sao? Mẹo nằm ở chỗ INSERT key và tạo đơn ở **cùng một transaction**: unique index biến request thứ hai thành người xếp hàng. Khi A đang chạy, B dùng cùng key sẽ chờ kết quả ở unique index. Nếu A commit, B đọc response của A ở câu `SELECT` tiếp theo. Nếu A rollback, B có thể chèn key và xử lý. Nếu xóa key theo chính sách lưu trữ, lần gửi lại sau hạn có thể được xử lý như thao tác mới.

**Diễn tập gửi lại đơn.** Sau khi tạo bảng bổ sung, mở hai phiên trên lab. Dùng một key mới cho mỗi lượt.

| Nhịp | Phiên A | Phiên B |
| --- | --- | --- |
| 1 | `BEGIN;` rồi chèn `(1, 'retry-01', 'hash-01')` theo bước 1 | |
| 2 | Giữ transaction mở | `BEGIN;` rồi chèn cùng bộ giá trị theo bước 1. Dự đoán trước câu này chờ hay trả ngay |
| 3 | `UPDATE idempotency_keys SET response_code = 201, response = '{"orderId":101}' WHERE customer_id = 1 AND key = 'retry-01'; COMMIT;` | Câu chèn trả 0 hàng |
| 4 | | Chạy câu đọc ở bước 3 với khách 1 và key trên. Kỳ vọng hash cũ, mã 201, order 101. Sau đó `COMMIT;` |

Đổi lượt 3 thành `ROLLBACK` với một key khác. B lúc này nhận được key và có thể xử lý, rồi rollback để dọn lượt thử. Thử thêm khách 2 dùng cùng key. Khóa ghép cho phép khách 2 có hàng riêng. Sau bài, xóa các hàng của lượt thử hoặc drop bảng bổ sung nếu vừa tạo riêng để luyện.

`ON CONFLICT DO NOTHING ... RETURNING` (module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md) mục 8) là cách nguyên tử để làm bước 1–2. Không có nó, mẫu "SELECT rồi INSERT" có đúng cái race condition mà ta đang cố chống.

---

## 10. Luồng checkout hoàn chỉnh

Đây là bài tập tổng hợp — nó dùng gần như mọi thứ trong module này. Đọc từng bước và hiểu **vì sao** nó ở đó.

> ⚠️ **Đoạn dưới là mã minh hoạ luồng, KHÔNG chạy được nguyên trạng.** Hai quy ước:
>
> - Placeholder viết dạng `$user_id`, `$qty` cho dễ đọc — PostgreSQL thật dùng `$1`, `$2`, `$3`… đánh số lại từ đầu cho **mỗi** câu lệnh
> - `...` là phần lược bớt cho gọn (danh sách cột, danh sách giá trị)
>
> Dùng sơ đồ này để triển khai và test ở [bài tập 4](#14-bài-tập).

Áp dụng bước chèn key ở mục 9 ngay sau `BEGIN`. Chỉ nhánh chèn được key mới tiếp tục qua B0–B9. Lưu response vào hàng key trước `COMMIT`. Các thao tác sửa giỏ cần cùng khóa và kiểm tra giỏ còn `active` sau khi lấy khóa để giỏ dùng cho checkout có trạng thái nhất quán.

```sql
BEGIN;

-- ══ B0: Bảo vệ khỏi double-submit của cùng user ══
SELECT pg_advisory_xact_lock(hashtext('checkout:' || $user_id));

-- ══ B1: Lấy giỏ và lock nó ══
SELECT id FROM carts
WHERE user_id = $user_id AND state = 'active'
FOR NO KEY UPDATE;
-- → chặn hai request cùng checkout cùng giỏ, nhưng KHÔNG chặn INSERT vào
--   cart_items (FK check chỉ cần FOR KEY SHARE — mục 6, thực hành 6.1)

-- ══ B2: Đọc các dòng giỏ, SẮP THỨ TỰ để chống deadlock ══
SELECT ci.sku_id, ci.quantity, s.price, s.code, p.name, s.product_id
FROM cart_items ci
JOIN skus s     ON s.id = ci.sku_id
JOIN products p ON p.id = s.product_id
WHERE ci.cart_id = $cart_id
ORDER BY ci.sku_id;        -- ⚠️ THỨ TỰ CỐ ĐỊNH — mục 7

-- ══ B3: Giữ tồn kho cho TỪNG SKU (atomic, theo thứ tự trên) ══
-- Lặp trong app, mỗi SKU một câu:
UPDATE inventories
SET stock_reserved = stock_reserved + $qty
WHERE sku_id = $sku_id
  AND $qty > 0
  AND stock_on_hand - stock_reserved >= $qty
RETURNING stock_on_hand - stock_reserved AS remaining;
-- rowCount = 0 → ROLLBACK toàn bộ, trả lỗi "SKU X hết hàng"

INSERT INTO inventory_reservations (sku_id, quantity, status, expires_at)
VALUES ($sku_id, $qty, 'held', now() + interval '15 minutes')
RETURNING id;

-- ══ B4: Kiểm và áp mã giảm giá ══
SELECT * FROM discounts
WHERE code = $code AND is_active
  AND now() BETWEEN starts_at AND ends_at
FOR NO KEY UPDATE;        -- lock để đếm lượt dùng an toàn

-- Kiểm hạn mức tổng, nguyên tử:
UPDATE discounts
SET uses_count = uses_count + 1
WHERE id = $discount_id
  AND (max_uses_total IS NULL OR uses_count < max_uses_total)
RETURNING uses_count;
-- rowCount = 0 → mã đã hết lượt

-- Kiểm hạn mức theo user:
SELECT count(*) FROM discount_redemptions
WHERE discount_id = $discount_id AND user_id = $user_id;
-- >= max_uses_per_user → lỗi
-- (an toàn vì ta đã khóa hàng discount ở trên → serialize theo mã)

-- ══ B5: Tạo đơn (một đơn cho mỗi shop — module "Workshop thiết kế schema" quyết định #3) ══
INSERT INTO checkouts (user_id, grand_total, ...) VALUES (...) RETURNING id;
INSERT INTO orders (checkout_id, shop_id, order_number, subtotal, ...) 
VALUES (...) RETURNING id;

-- ══ B6: Snapshot các dòng đơn ══
INSERT INTO order_items
  (order_id, sku_id, product_name, sku_code, unit_price, quantity)
VALUES (...);        -- giá và tên COPY vào đây, không tham chiếu

INSERT INTO discount_redemptions (discount_id, user_id, order_id, amount)
VALUES (...);

-- ══ B7: Chuyển reservation từ 'held' sang 'committed' ══
UPDATE inventory_reservations
SET status = 'committed', order_id = $order_id
WHERE id = ANY($reservation_ids);

-- ══ B8: Đóng giỏ ══
UPDATE carts SET state = 'completed' WHERE id = $cart_id;

-- ══ B9: Ghi event vào outbox (mục 12) ══
INSERT INTO outbox_events (aggregate_type, aggregate_id, event_type, payload)
VALUES ('order', $order_id, 'order.created', $payload);

COMMIT;
```

### Vì sao từng bước ở đó

| Bước | Chống được gì |
| --- | --- |
| B0 advisory lock | Double-submit của cùng user (bổ sung cho idempotency key) |
| B1 `FOR NO KEY UPDATE` giỏ | Hai request cùng checkout cùng giỏ |
| B2 `ORDER BY sku_id` | Deadlock khi hai người mua các SKU chung theo thứ tự ngược |
| B3 atomic `UPDATE` có `WHERE` | **Oversell** — bug chính của module này |
| B4 khóa hàng mã + atomic increment | Vượt hạn mức mã giảm giá |
| B6 snapshot | Giá đơn hàng đổi khi shop đổi giá |
| B7 `committed` | Reservation bị job dọn hết hạn xóa oan |
| B9 outbox | Event bị mất khi message broker down |

### Ba điều **không** được làm trong transaction này

```
❌ Gọi API cổng thanh toán       → chậm (giây), giữ lock quá lâu
❌ Gửi email xác nhận            → chậm, và nếu transaction rollback thì email đã gửi rồi
❌ Publish message lên Kafka     → nếu commit fail, message đã đi ra ngoài
```

Cả ba đều là **side effect ra ngoài hệ thống** — chúng không rollback được. Đó chính là lý do cần outbox pattern (mục 12).

---

## 11. Transaction trong Node.js — những cái bẫy

### Mẫu đúng

```typescript
async function withTransaction<T>(
  pool: Pool,
  fn: (client: PoolClient) => Promise<T>,
): Promise<T> {
  const client = await pool.connect()
  let broken: Error | undefined
  try {
    await client.query('BEGIN')
    const result = await fn(client)
    const commit = await client.query('COMMIT')
    if (commit.command !== 'COMMIT') {
      throw new Error('PostgreSQL đã rollback transaction')
    }
    return result
  } catch (err) {
    // ROLLBACK cũng có thể fail (mất mạng, server restart) → connection đã hỏng
    await client.query('ROLLBACK').catch((e) => { broken = e })
    throw err
  } finally {
    client.release(broken)   // ⚠️ BẮT BUỘC. Truyền lỗi vào → pool HỦY connection hỏng
  }                          //    thay vì cho request sau mượn lại
}
```

### Bốn cái bẫy — mỗi cái đều đã làm sập hệ thống thật

**Bẫy 1 — Quên `client.release()`**

Connection không bao giờ về pool. Pool có 20 connection → sau 20 request lỗi, hệ thống **treo hoàn toàn**, mọi request chờ connection vĩnh viễn. `finally` là bắt buộc, không phải tùy chọn.

**Bẫy 2 — Dùng `pool.query()` thay vì `client.query()` trong transaction**

```typescript
await withTransaction(pool, async (client) => {
  await client.query('UPDATE inventories ...')    // ✅ trong transaction
  await pool.query('INSERT INTO orders ...')      // ❌ CONNECTION KHÁC!
})                                                 //    → tự commit riêng
                                                   //    → ROLLBACK không hủy được nó
```

`pool.query()` lấy một connection **bất kỳ** từ pool. Nó không nằm trong transaction của bạn. Đây là bug rất khó thấy khi review, và nó phá vỡ atomicity một cách âm thầm.

Cách phòng: mọi hàm repository **phải nhận `client` làm tham số**, không tự lấy từ pool. Đây là lý do kiến trúc của bạn nên truyền `client` xuống, không dùng singleton pool ở tầng repository.

**Bẫy 3 — Việc chậm bên trong transaction**

```typescript
await withTransaction(pool, async (client) => {
  await client.query('UPDATE inventories ...')
  await uploadImageToCloudinary(file)       // ❌ 3 giây! Lock giữ 3 giây!
  await client.query('INSERT INTO orders ...')
})
```

Ba giây giữ lock trên hàng tồn kho nóng = mọi người khác xếp hàng ba giây. Và nhớ [mục 2](#2-mvcc--cơ-chế-nền-của-mọi-thứ): transaction dài cũng ngăn `VACUUM`.

**Bẫy 4 — Query không `await`**

```typescript
await withTransaction(pool, async (client) => {
  client.query('UPDATE inventories ... WHERE ... AND stock_on_hand - stock_reserved >= $2')  // ❌ thiếu await!
  await client.query('INSERT INTO orders ...')
})
```

Với `node-postgres`, các query trên **cùng một client** được xếp hàng và gửi lần lượt, nên `UPDATE` vẫn chạy trước `COMMIT`. Cái nguy hiểm thật nằm ở chỗ khác:

- **Không ai đọc kết quả.** `rowCount = 0` ("hết hàng") bị bỏ qua, và đơn vẫn được tạo: đúng cái oversell mà mục 5 cố chặn.
- **Không ai bắt lỗi.** Nếu `UPDATE` lỗi (vi phạm CHECK, deadlock), promise bị reject mà không có ai `catch`: Node in `unhandledRejection` và mặc định **tắt process**. Trong lúc đó transaction đã bị abort, mọi câu sau lỗi `current transaction is aborted`, và nếu `COMMIT` vẫn được gửi, Postgres âm thầm trả về `ROLLBACK` thay vì báo lỗi (bạn sẽ thấy dòng `COMMIT → ROLLBACK` này ở bài 1 phần C).

Bật `@typescript-eslint/no-floating-promises`. Đây là bug mà TypeScript không bắt được nếu bạn không cấu hình lint.

### Isolation level và retry

```typescript
await withRetry(() =>
  withTransaction(pool, async (client) => {
    await client.query('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE')
    // ...
  })
)
```

Chú ý thứ tự: `withRetry` **bọc ngoài** `withTransaction`. Retry phải tạo transaction mới, không thể retry bên trong transaction đã abort.

---

## 12. Outbox pattern cho Kafka/RabbitMQ

### Vấn đề: hai hệ thống, không có transaction chung

Dự án có `kafkajs` và `amqplib` trong [`package.json`](../../../package.json). Sau khi tạo đơn, bạn muốn publish event `order.created`.

```typescript
await withTransaction(pool, async (client) => {
  await createOrder(client, ...)
  await kafka.send({ topic: 'orders', messages: [...] })   // ❌
})
```

Hai kịch bản lỗi, cả hai đều xấu:

- **Kafka thành công, DB rollback** → có event cho đơn hàng **không tồn tại**. Hệ thống downstream xử lý đơn ảo
- **DB commit, Kafka fail** → đơn hàng tồn tại nhưng **không ai biết**. Không gửi email, không trừ kho ở hệ thống khác, không tính hoa hồng

Đây là bài toán **dual-write**, và nó không có cách giải bằng cách "cẩn thận hơn". Bạn không thể có transaction bao trùm hai hệ thống khác nhau.

### Giải pháp: transactional outbox

Ghi event **vào cùng database, trong cùng transaction** (bảng bổ sung, chạy được trên DB thực hành; production thường dùng `uuid` cho `aggregate_id`):

```sql
CREATE TABLE outbox_events (
  id             bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  aggregate_type text        NOT NULL,           -- 'order'
  aggregate_id   bigint      NOT NULL,
  event_type     text        NOT NULL,           -- 'order.created'
  payload        jsonb       NOT NULL,
  created_at     timestamptz NOT NULL DEFAULT now(),
  claimed_at     timestamptz,                    -- worker nào đó đã nhận lúc nào
  published_at   timestamptz,
  attempts       integer     NOT NULL DEFAULT 0
);

CREATE INDEX outbox_unpublished_idx ON outbox_events (id)
  WHERE published_at IS NULL;                    -- partial index: chỉ event chưa publish
```

Trong transaction checkout, `INSERT` vào `outbox_events` như một bảng bình thường (bước B9 ở mục 10). Nếu transaction rollback, event **cũng rollback**. Nguyên tử, không có kịch bản lệch.

Một worker riêng đọc và publish. Cách viết "dễ" nhất là `BEGIN; SELECT ... FOR UPDATE SKIP LOCKED; publish lên Kafka; UPDATE ... SET published_at; COMMIT;`, nhưng nó **phạm đúng quy tắc** ở [mục 2](#2-mvcc--cơ-chế-nền-của-mọi-thứ) và [mục 10](#ba-điều-không-được-làm-trong-transaction-này): giữ lock và giữ transaction mở trong lúc chờ mạng. Kafka chậm 30 giây là transaction mở 30 giây. Chấp nhận được với lô nhỏ và broker ổn định, nhưng cách an toàn hơn là tách ba bước, mỗi bước một transaction ngắn:

```sql
-- Bước 1: NHẬN một lô (transaction ngắn, tự commit)
UPDATE outbox_events
SET claimed_at = now(), attempts = attempts + 1
WHERE id IN (
  SELECT id FROM outbox_events
  WHERE published_at IS NULL
    AND (claimed_at IS NULL OR claimed_at < now() - interval '5 minutes')  -- lô của worker đã chết
  ORDER BY id
  LIMIT 100
  FOR UPDATE SKIP LOCKED          -- ← nhiều worker song song, mục 6
)
RETURNING id, attempts, event_type, payload;

-- Bước 2: publish lên Kafka, NGOÀI transaction (sắp lại theo id ở app: RETURNING không giữ thứ tự)

-- Bước 3: chỉ gửi về cặp (id, attempts) đã được broker xác nhận
UPDATE outbox_events e
SET published_at = now()
FROM unnest($1::bigint[], $2::integer[]) AS ack(id, attempt)
WHERE e.id = ack.id AND e.attempts = ack.attempt AND e.published_at IS NULL;
```

Worker chết giữa bước 2 và 3 thì sao? Sau 5 phút, worker khác có thể nhận lại và gửi **lần nữa**. Giá trị `attempts` giúp lượt cũ tránh đánh dấu nhầm lượt mới khi thời hạn nhận lô đã qua. Dùng cùng event ID trong thông điệp để consumer nhận ra bản phát lại.

### Đảm bảo mà bạn nhận được

Outbox lưu sự kiện cùng với thay đổi nghiệp vụ. Khi worker tiếp tục thử và broker phục hồi, sự kiện chưa xác nhận có thể được gửi lại cho tới khi thành công. Đây là mô hình **at-least-once**. Theo dõi backlog, số lần thử và tuổi của event cũ nhất để phát hiện luồng ngừng tiến triển.

Consumer nên **idempotent**. Một cách là ghi event ID đã xử lý và áp dụng hiệu ứng dữ liệu trong cùng transaction. Với tác vụ ngoài DB, dùng cơ chế idempotency của dịch vụ đích nếu có. Thử phát lại cùng event ID và kiểm kết quả nghiệp vụ chỉ thay đổi một lần.

`ORDER BY id` cho thứ tự **gần đúng**, không chặt. Hai lý do: (1) `id` được cấp lúc `INSERT`, không phải lúc `COMMIT`. Transaction cấp id 101 có thể commit **trước** transaction cấp id 100, nên worker có thể thấy và publish 101 khi 100 chưa xuất hiện; (2) nhiều worker song song với `SKIP LOCKED` thì không có thứ tự toàn cục. Nếu bạn cần thứ tự chặt theo aggregate (mọi event của cùng một đơn phải đúng thứ tự), dùng `aggregate_id` làm partition key khi publish lên Kafka **và** để consumer kiểm tra phiên bản/thời điểm của aggregate, thay vì tin vào thứ tự đến.

---

## 13. Trade-offs

| Bạn nhận được | Bạn phải trả |
| --- | --- |
| MVCC: đọc không chặn ghi | `UPDATE` sinh hàng chết → cần VACUUM; transaction dài gây bloat |
| Read Committed mặc định: throughput cao | Lost update và write skew **có thể xảy ra** — bạn phải chủ động phòng |
| Serializable: đúng đắn tuyệt đối | Nhiều lỗi serialization → bắt buộc retry loop; chi phí theo dõi |
| Atomic UPDATE: đúng và nhanh nhất | Chỉ dùng được khi logic gói được vào một câu SQL |
| `FOR UPDATE`: diễn đạt logic phức tạp | Giảm throughput; rủi ro deadlock; hàng nóng thành điểm nghẽn |
| Optimistic lock: không giữ lock | Bắt buộc retry; tệ khi xung đột cao |
| `SKIP LOCKED`: job queue song song thật | Mất thứ tự xử lý nghiêm ngặt |
| Outbox: không mất event, không event ảo | Thêm một bảng, một worker, và độ trễ nhỏ; consumer phải idempotent |
| Advisory lock: lock được thứ chưa tồn tại | Không tự động — quên thả (bản session) là rò rỉ; `hashtext` có thể trùng |

**Trade-off cốt lõi:** mọi cơ chế đảm bảo tính đúng đắn đều **giảm concurrency**. Mục tiêu không phải "khóa nhiều nhất" mà là **khóa ít nhất mà vẫn đúng**.

Thứ tự ưu tiên khi thiết kế, từ rẻ tới đắt:

```
1. Atomic UPDATE có điều kiện       ← rẻ nhất, dùng được thì dùng
2. UNIQUE / CHECK constraint         ← DB tự chặn, không cần lock
3. FOR UPDATE trên một hàng          ← lock hẹp
4. FOR UPDATE trên nhiều hàng (có ORDER BY)
5. Serializable + retry              ← đắt nhất, nhưng đúng nhất
```

Luôn đi từ trên xuống. Rất nhiều bài toán mà người ta dùng mức 5 thực ra giải được ở mức 1.

---

## 14. Bài tập

### Chuẩn bị bảng thí nghiệm

Mọi bài dưới đây chạy trên **bản sao**, không động vào `inventories` gốc (bạn sẽ làm lệch đáp số của các module khác). Khối này giống [MVCC mục 3](../3-engine-internals/01-mvcc.md#chuẩn-bị-bảng-thí-nghiệm), cộng thêm một **bảng bổ sung** cho reservation mà DB thực hành không có:

```sql
DROP TABLE IF EXISTS inv_lab;
CREATE TABLE inv_lab (LIKE inventories);
INSERT INTO inv_lab SELECT * FROM inventories;
ALTER TABLE inv_lab ADD PRIMARY KEY (sku_id);

DROP TABLE IF EXISTS inventory_reservations;
CREATE TABLE inventory_reservations (
  id         bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  sku_id     bigint      NOT NULL,
  quantity   integer     NOT NULL CHECK (quantity > 0),
  status     text        NOT NULL DEFAULT 'held'
             CHECK (status IN ('held', 'committed', 'expired')),
  order_id   bigint,
  expires_at timestamptz NOT NULL DEFAULT now() + interval '15 minutes'
);

-- Chọn một SKU đang có đúng 1 cái trong kho
SELECT sku_id, stock_on_hand, stock_reserved
FROM inv_lab WHERE stock_on_hand = 1 ORDER BY sku_id LIMIT 1;
```

→ **Phải thấy:** `sku_id = 139`, `stock_on_hand = 1`, `stock_reserved = 0` (tồn kho trong seed là tất định). Các bài dưới dùng SKU 139. · **Ý nghĩa:** `LIKE inventories` chỉ chép cột và `NOT NULL`, **không** chép `CHECK`. Bản sao `inv_lab` chưa có constraint `stock_reserved <= stock_on_hand` mà bảng gốc có ([`01-schema.sql`](../labs/seed/01-schema.sql)). Bài 1 phần C tận dụng đúng điều đó.

> Hai cửa sổ `psql` gọi là **Session 1** và **Session 2**. Chạy **đúng thứ tự từ trên xuống**: một dòng chỉ có ở một cột nghĩa là chỉ gõ ở cửa sổ đó. Nếu một lệnh "treo" (không trả về), đó là đang **chờ lock**: để nguyên, chuyển sang cửa sổ kia làm bước tiếp theo.

### Bài 1 — Tự tạo ra bug oversell (⭐⭐ bài quan trọng nhất bộ tài liệu)

**Phần A — làm cách sai (đọc → app tự tính → ghi), xem nó vỡ:**

```text
-- Session 1                              -- Session 2
UPDATE inv_lab SET stock_on_hand = 1, stock_reserved = 0 WHERE sku_id = 139;
BEGIN;                                    BEGIN;
SELECT stock_on_hand - stock_reserved     SELECT stock_on_hand - stock_reserved
  AS con_lai, stock_reserved                AS con_lai, stock_reserved
  FROM inv_lab WHERE sku_id = 139;          FROM inv_lab WHERE sku_id = 139;
-- thấy con_lai = 1, reserved = 0          -- thấy con_lai = 1, reserved = 0
-- app: còn 1 ≥ 1 → bán! reserved mới = 0 + 1 = 1
UPDATE inv_lab SET stock_reserved = 1
  WHERE sku_id = 139;
                                          -- app cũng tính: 0 + 1 = 1
                                          UPDATE inv_lab SET stock_reserved = 1
                                            WHERE sku_id = 139;      -- ← treo
COMMIT;
                                          COMMIT;

SELECT stock_on_hand, stock_reserved FROM inv_lab WHERE sku_id = 139;
```

**Phần B — làm cách đúng (atomic UPDATE), xem nó chặn:**

```text
-- Session 1                              -- Session 2
UPDATE inv_lab SET stock_on_hand = 1, stock_reserved = 0 WHERE sku_id = 139;
BEGIN;                                    BEGIN;
UPDATE inv_lab
  SET stock_reserved = stock_reserved + 1
  WHERE sku_id = 139
    AND stock_on_hand - stock_reserved >= 1;
                                          UPDATE inv_lab
                                            SET stock_reserved = stock_reserved + 1
                                            WHERE sku_id = 139
                                              AND stock_on_hand - stock_reserved >= 1;  -- ← treo
COMMIT;
                                          COMMIT;
```

**Phần C — quên điều kiện, và constraint làm lưới an toàn:**

Giả sử ở một chỗ khác trong code, ai đó viết atomic UPDATE nhưng **quên** điều kiện `>= 1`:

```text
-- Session 1                              -- Session 2
UPDATE inv_lab SET stock_on_hand = 1, stock_reserved = 0 WHERE sku_id = 139;
BEGIN;                                    BEGIN;
UPDATE inv_lab
  SET stock_reserved = stock_reserved + 1
  WHERE sku_id = 139;
                                          UPDATE inv_lab
                                            SET stock_reserved = stock_reserved + 1
                                            WHERE sku_id = 139;      -- ← treo
COMMIT;
                                          COMMIT;

SELECT stock_on_hand, stock_reserved FROM inv_lab WHERE sku_id = 139;
```

Giờ thêm constraint mà bảng gốc `inventories` vẫn có:

```sql
ALTER TABLE inv_lab ADD CONSTRAINT inv_lab_reserved_le_on_hand
  CHECK (stock_reserved <= stock_on_hand);
```

Sửa dữ liệu, thêm lại constraint, rồi chạy lại đúng kịch bản "quên điều kiện" ở trên:

```sql
UPDATE inv_lab SET stock_on_hand = 1, stock_reserved = 0 WHERE sku_id = 139;
ALTER TABLE inv_lab ADD CONSTRAINT inv_lab_reserved_le_on_hand
  CHECK (stock_reserved <= stock_on_hand);
```

> Bài này mất 15 phút và nó là bài dạy nhiều nhất trong toàn bộ bộ tài liệu. Đừng đọc — **làm**.

<details><summary>Đáp án</summary>

→ **Phải thấy:** `UPDATE` của Session 2 **treo** cho tới khi Session 1 `COMMIT`, rồi trả `UPDATE 1` bình thường. Cả hai `COMMIT` thành công. Câu cuối: `stock_on_hand = 1, stock_reserved = 1`. · **Ý nghĩa:** hai khách đều được báo "đặt hàng thành công", nhưng kho chỉ ghi nhận **một** lượt giữ hàng. Lock có chặn: Session 2 phải chờ. Nhưng chờ xong, nó ghi đè bằng con số đã tính từ dữ liệu **cũ**. Lock không cứu được bạn khi phép tính nằm ở app. Đây chính là lost update ở mục 4, không lỗi, không cảnh báo.

→ **Phải thấy:** Session 1 `UPDATE 1`. Session 2 treo, và ngay khi Session 1 `COMMIT` thì trả **`UPDATE 0`**. Kiểm tra lại: `stock_reserved = 1`. · **Ý nghĩa:** Session 2 chờ xong thì **đọc lại** hàng mới nhất (EvalPlanQual, mục 5), thấy còn 0 nên điều kiện sai, không ghi gì. App thấy `rowCount = 0` và báo "hết hàng". Một khách mua được, một khách bị từ chối: đúng.

→ **Phải thấy:** cả hai thành công, và `stock_reserved = 2` > `stock_on_hand = 1`. Lần này không mất update nào (cộng dồn đúng), nhưng giữ hàng **vượt** tồn kho, lặng lẽ.

→ **Phải thấy:** **lỗi** `check constraint "inv_lab_reserved_le_on_hand" of relation "inv_lab" is violated by some row`. Postgres không cho thêm constraint khi dữ liệu **đã** sai. (Ở production, đây là lúc bạn phát hiện bug đã chạy mấy tháng.)

→ **Phải thấy:** lần này `UPDATE` của Session 2 treo, rồi khi Session 1 `COMMIT` thì báo **lỗi** `new row for relation "inv_lab" violates check constraint "inv_lab_reserved_le_on_hand"` (chi tiết cho thấy SKU 139, tồn 1 và đã giữ 2). `COMMIT` của Session 2 in ra **`ROLLBACK`**. Kiểm tra lại: `stock_reserved = 1`. · **Ý nghĩa:** atomic UPDATE chỉ đúng khi **mọi** chỗ trong code đều viết đủ điều kiện. Constraint thì đúng với **mọi** câu ghi, kể cả câu của người mới vào team, script migration, hay thao tác tay trong `psql`. Nó không thay cho atomic UPDATE (khách vẫn nhận lỗi 500 thay vì "hết hàng" đẹp đẽ), nhưng nó biến "dữ liệu sai lặng lẽ" thành "lỗi ồn ào". Và để ý dòng `COMMIT` → `ROLLBACK`: transaction đã lỗi thì `COMMIT` không báo lỗi mà âm thầm hủy, nên code phải kiểm tra lỗi ở **từng câu** ([mục 11, bẫy 4](#11-transaction-trong-nodejs--những-cái-bẫy)).

Phần A ghi hai lần cùng giá trị 1 từ snapshot ở app. Hai request báo thành công nhưng chỉ có một lượt giữ hàng trong DB. Phần B kiểm tra lại số còn lại ngay trong câu UPDATE, nên sau khi chờ chỉ có một lệnh trả về hàng:

```sql
UPDATE inv_lab
SET stock_reserved = stock_reserved + 1
WHERE sku_id = 139 AND stock_on_hand - stock_reserved >= 1
RETURNING stock_reserved;
```

App coi kết quả rỗng là hết hàng. Phần C cộng dồn nhưng thiếu điều kiện. Sau khi gắn CHECK và sửa fixture, lần cộng vượt tồn phải bị lỗi `23514` và transaction lỗi phải rollback.

</details>

### Bài 2 — Isolation level bằng mắt

Với mỗi mức (`READ COMMITTED`, `REPEATABLE READ`, `SERIALIZABLE`), dựng lại kịch bản hai session và ghi lại chuyện gì xảy ra. Mỗi kịch bản: Session 1 mở bằng `BEGIN ISOLATION LEVEL <mức>;`, Session 2 cũng vậy ở c) và d) (ở a) và b) Session 2 chỉ chạy một câu lẻ, tự commit).

**a) Non-repeatable read:** kịch bản ở [mục 3](#read-committed--mặc-định-và-điều-bạn-phải-biết-về-nó), trên SKU 139 (đặt lại `stock_on_hand = 50` trước). Lần đọc thứ hai của Session 1 thấy 50 hay 30?

**b) Phantom read:** `DELETE FROM inventory_reservations;` trước. Session 1 `SELECT count(*) FROM inventory_reservations WHERE sku_id = 139;` → Session 2 `INSERT INTO inventory_reservations (sku_id, quantity) VALUES (139, 1);` → Session 1 đếm lại. Số đổi ở mức nào?

**c) Lost update:** kịch bản bài 1 phần A. Mức nào chặn được, và **chặn bằng cách nào** (lỗi hay chờ)? Làm thêm với kịch bản phần B (atomic UPDATE): ở mức nào Session 2 nhận `UPDATE 0`, ở mức nào nhận lỗi?

**d) Write skew:** kịch bản ở [mục 3](#write-skew--hiểu-bằng-ví-dụ). Chuẩn bị:

```sql
UPDATE inv_lab SET stock_on_hand = 10, stock_reserved = 0 WHERE sku_id = 139;
DELETE FROM inventory_reservations;
INSERT INTO inventory_reservations (sku_id, quantity) VALUES (139, 6);
```

Rồi **cả hai** session, sau `BEGIN ISOLATION LEVEL <mức>;`, chạy:

```sql
SELECT i.stock_on_hand,
       (SELECT sum(quantity) FROM inventory_reservations
        WHERE sku_id = 139 AND status IN ('held', 'committed')) AS da_giu
FROM inv_lab i WHERE i.sku_id = 139;
-- thấy 10 và 6 → 6 + 3 ≤ 10 → được đặt
INSERT INTO inventory_reservations (sku_id, quantity) VALUES (139, 3);
```

rồi Session 1 `COMMIT`, Session 2 `COMMIT`, và kiểm tra `SELECT sum(quantity) FROM inventory_reservations WHERE sku_id = 139;`. Mức nào chặn?

Lập bảng 4 dòng × 3 cột. Bảng này bạn nên giữ lại — nó là bảng bạn sẽ tra khi thiết kế luồng mới.

<details><summary>Đáp án</summary>

| Kịch bản | `READ COMMITTED` | `REPEATABLE READ` | `SERIALIZABLE` |
| --- | --- | --- | --- |
| a) Non-repeatable read | **Xảy ra**: lần hai thấy 30 | Không: vẫn thấy 50 | Không: vẫn thấy 50 |
| b) Phantom read | **Xảy ra**: 0 → 1 | Không: vẫn 0 | Không: vẫn 0 |
| c) Lost update (đọc → tính ở app → ghi) | **Xảy ra**: Session 2 chờ, rồi `UPDATE 1`, cả hai commit, `stock_reserved = 1` | Chặn bằng **chờ rồi lỗi**: Session 2 chờ, rồi `ERROR: could not serialize access due to concurrent update` (40001), `COMMIT` in `ROLLBACK` | Như `REPEATABLE READ` |
| c') Atomic UPDATE (phần B) | Session 2 chờ, rồi `UPDATE 0` | Session 2 chờ, rồi lỗi 40001 | Session 2 chờ, rồi lỗi 40001 |
| d) Write skew | **Xảy ra**: tổng 12 > 10 | **Xảy ra**: tổng 12 > 10 | Chặn: `COMMIT` của Session 2 lỗi `could not serialize access due to read/write dependencies among transactions` (40001), tổng 9 |

Hai điều rút ra: (1) ở `REPEATABLE READ`/`SERIALIZABLE`, **mọi** xung đột ghi đều thành lỗi 40001, kể cả atomic UPDATE, nên retry loop là bắt buộc; (2) chỉ `SERIALIZABLE` bắt được write skew, và nó bắt ở **`COMMIT`**, không phải ở câu `INSERT`.

</details>

### Bài 3 — Tự tạo deadlock rồi sửa

**Phần A:** dựng deadlock theo kịch bản mục 7, trên `inv_lab`:

```text
-- Session 1                                  -- Session 2
BEGIN;                                        BEGIN;
UPDATE inv_lab SET stock_reserved =
  stock_reserved WHERE sku_id = 1;
                                              UPDATE inv_lab SET stock_reserved =
                                                stock_reserved WHERE sku_id = 2;
UPDATE inv_lab SET stock_reserved =
  stock_reserved WHERE sku_id = 2;   -- ← treo
                                              UPDATE inv_lab SET stock_reserved =
                                                stock_reserved WHERE sku_id = 1;
COMMIT;                                       COMMIT;
```

**Phần B:** sửa bằng `ORDER BY sku_id`. Cả hai session cùng khóa các SKU cần dùng **trước**, theo cùng một thứ tự, dù danh sách đầu vào ngược nhau:

```text
-- Session 1                                  -- Session 2
BEGIN;                                        BEGIN;
SELECT sku_id FROM inv_lab
WHERE sku_id = ANY(ARRAY[1, 2])
ORDER BY sku_id FOR NO KEY UPDATE;
                                              SELECT sku_id FROM inv_lab
                                              WHERE sku_id = ANY(ARRAY[2, 1])
                                              ORDER BY sku_id FOR NO KEY UPDATE;   -- ← treo
COMMIT;
                                              COMMIT;
```

Giải thích vì sao khóa theo cùng thứ tự loại được vòng chờ trong thí nghiệm này.

**Phần C:** viết `withRetry` với backoff + jitter và test nó bằng cách cố tình gây deadlock trong lúc chạy.

<details><summary>Đáp án</summary>

→ **Phải thấy:** khoảng 1 giây sau lệnh cuối của Session 2 (`deadlock_timeout`), **một** trong hai session nhận `ERROR: deadlock detected` kèm `DETAIL: Process … waits for ShareLock on transaction …; blocked by process ….` (hai dòng, mỗi process một dòng); session còn lại chạy tiếp được. `COMMIT` của session bị hủy in ra `ROLLBACK`. · **Ý nghĩa:** Postgres không ngăn deadlock, nó **phát hiện** rồi hủy một bên. Đọc kỹ `DETAIL`: nó nói rõ ai chờ ai. Đây là thông báo lỗi bạn sẽ gặp ở production.

→ **Phải thấy:** Session 2 **chờ** (không lỗi) cho tới khi Session 1 `COMMIT`, rồi trả về hai hàng `1, 2`. Không có deadlock. Chứng minh deadlock không còn xảy ra được — không chỉ "không xảy ra lần này" mà **giải thích vì sao nó không thể xảy ra**.

Trong hai phiên, mỗi bên giữ một hàng và đòi hàng bên kia. PostgreSQL hủy một transaction với `40P01`. Bản sửa lấy các khóa hàng theo cùng thứ tự tăng `sku_id`. Nếu mọi writer dùng cùng quy tắc trên cùng tài nguyên, chu trình đòi khóa sẽ cần đi từ một khóa lớn về một khóa nhỏ, trái với quy tắc. Trên lỗi `40P01` hoặc `40001`, rollback rồi chạy lại **toàn bộ transaction** với số lần thử hữu hạn và backoff có jitter. Với lỗi khác, trả lỗi cho caller.

</details>

### Bài 4 — Cài luồng checkout

Cài đủ luồng ở mục 10 bằng TypeScript. Yêu cầu:

- [ ] `withTransaction` helper với `finally { client.release() }`
- [ ] `withRetry` bọc **ngoài** transaction
- [ ] Mọi repository nhận `client` làm tham số (không dùng `pool` trực tiếp)
- [ ] Idempotency key (mục 9)
- [ ] Reservation với TTL 15 phút
- [ ] Rollback đúng khi một SKU hết hàng — **kiểm chứng** rằng các SKU trước đó cũng được hoàn nguyên
- [ ] Outbox event

Rồi **load test**:
```
100 request đồng thời mua cùng 1 SKU có stock = 10
→ Kỳ vọng: đúng 10 đơn thành công, 90 đơn báo hết hàng
→ Kiểm tra: stock_reserved = 10 (không phải 11, không phải 9)
```

Nếu bạn ra 11 đơn thành công, có bug. Tìm nó. Đó là bài tập.

<details><summary>Đáp án</summary>

Lấy chỗ cho idempotency key bằng khóa duy nhất theo khách và lưu dấu vân tay payload. Khóa các SKU theo thứ tự rồi UPDATE có điều kiện và kiểm tra số hàng trả về. Ghi reservation, đơn và outbox bằng cùng client. Ném lỗi hết hàng khi thiếu bất kỳ SKU nào để rollback cả các lần giữ trước đó. Đặt retry ngoài transaction và để publisher thực hiện sau commit. Test 100 request có key riêng, xác nhận số đơn thành công, số reservation hợp lệ và `stock_reserved` cùng bằng 10. Gửi lại cùng key để đối chiếu đúng một đơn.

</details>

### Bài 5 — Job dọn reservation hết hạn

Dùng `inv_lab` và `inventory_reservations` ở phần [chuẩn bị](#chuẩn-bị-bảng-thí-nghiệm). Viết job dùng `SKIP LOCKED`:
- Tìm reservation `status='held'` và `expires_at < now()`
- Đổi status thành `expired`
- **Giảm** `stock_reserved` tương ứng trên `inventories`
- Cả hai trong một transaction

Câu hỏi phải trả lời:
1. Chạy 5 worker song song, làm sao đảm bảo không worker nào xử lý trùng?
2. Nếu job crash sau khi update reservation nhưng trước khi update `stock_reserved`, chuyện gì xảy ra? (gợi ý: nếu cả hai trong một transaction thì không xảy ra — nhưng bạn có chắc code mình làm vậy?)
3. Làm sao job này **idempotent** — chạy lại trên cùng dữ liệu không gây sai?

<details><summary>Đáp án</summary>

Trong mỗi transaction, chọn các reservation `held` đã hết hạn bằng `FOR UPDATE SKIP LOCKED` với LIMIT. Chuyển trạng thái và lấy dữ liệu qua `RETURNING sku_id, quantity`. Gom theo SKU để mỗi hàng tồn được UPDATE đúng một lần và trừ đúng tổng. Ví dụ với schema lab:

```sql
WITH picked AS (
    SELECT id FROM inventory_reservations
    WHERE status = 'held' AND expires_at < now()
    ORDER BY id LIMIT 100 FOR UPDATE SKIP LOCKED
), expired AS (
    UPDATE inventory_reservations r SET status = 'expired'
    FROM picked WHERE r.id = picked.id
    RETURNING r.sku_id, r.quantity
), amounts AS (
    SELECT sku_id, sum(quantity) AS quantity FROM expired GROUP BY sku_id
)
UPDATE inv_lab i
SET stock_reserved = i.stock_reserved - a.quantity
FROM amounts a WHERE i.sku_id = a.sku_id;
```

Mỗi worker giữ khóa riêng trên các reservation đã chọn. Nếu ghi thất bại, bản sửa trạng thái và tồn kho cùng rollback. Chạy lại chỉ thấy `held`, nên không trừ lần hai. Khi các worker có thể cập nhật cùng nhiều SKU, dùng quy tắc khóa hàng tồn chung với checkout hoặc retry lỗi deadlock ở biên transaction.

</details>

### Bài 6 — Job đối soát cột cache

Viết job kiểm tra `stock_reserved` khớp với `SUM` thật từ `inventory_reservations`:

```sql
SELECT i.sku_id, i.stock_reserved AS cached, COALESCE(r.actual, 0) AS actual
FROM inv_lab i
LEFT JOIN LATERAL (
  SELECT sum(quantity) AS actual FROM inventory_reservations
  WHERE sku_id = i.sku_id AND status IN ('held', 'committed')
) r ON true
WHERE i.stock_reserved <> COALESCE(r.actual, 0);
```

Để ý điều kiện **không** có `expires_at > now()`. Reservation `committed` (đã thành đơn) vẫn chiếm `stock_reserved` dù đã quá hạn giữ chỗ; còn reservation `held` đã hết hạn thì vẫn được tính cho tới khi job ở bài 5 chuyển nó sang `expired` **và** trừ `stock_reserved` trong cùng transaction. Thêm `expires_at > now()` vào đây sẽ sinh **báo động giả** cho cả hai loại.

Trên DB thực hành, câu này trả về **hàng nghìn** dòng ngay từ đầu, vì seed có sẵn `stock_reserved` mà không có reservation tương ứng. Muốn thử job, chạy `UPDATE inv_lab SET stock_reserved = 0;` rồi chỉ tạo reservation qua code của bạn.

Ở hệ thống thật, nếu có dòng nào trả về, bạn có bug ở đâu đó. Job này nên chạy hằng ngày và **báo động** khi lệch. Đây là mẫu "trust but verify" — và nó là dấu hiệu của hệ thống được vận hành nghiêm túc.

<details><summary>Đáp án</summary>

Seed có tồn đã giữ sẵn và bảng reservation trống, nên câu đối soát ban đầu trả các SKU có `stock_reserved <> 0`. Trên fixture sạch, tạo một lượt `held` và một lượt `committed` đã hết TTL. Cả hai vẫn phải được tính cho tới khi có chuyển trạng thái trừ cache tương ứng. Sửa thử một giá trị cache trên fixture để chứng minh job cảnh báo đúng SKU và số lệch. Không tự reset giá trị trong job đối soát.

</details>

### Bài 7 — Outbox

Cài `outbox_events` + worker. Rồi test kịch bản lỗi:
Bảng `outbox_events` ở [mục 12](#12-outbox-pattern-cho-kafkarabbitmq) chạy được trên DB thực hành.

1. Tắt Kafka, tạo đơn → đơn phải tạo thành công, event nằm trong outbox
2. Bật Kafka → worker phải publish event tồn đọng
3. Kill worker giữa lúc publish → event phải được publish lại (at-least-once)
4. Chứng minh consumer của bạn xử lý được event trùng

<details><summary>Đáp án</summary>

Ghi event với ID ổn định trong cùng transaction tạo đơn. Worker claim event theo trạng thái hoặc lease, publish và chỉ đánh dấu thành công sau ACK. Crash sau publish trước lúc đánh dấu có thể gửi lại cùng ID. Consumer dùng bảng `processed_events(event_id PRIMARY KEY)` và ghi dấu xử lý cùng transaction với side effect DB. Kiểm tra khi Kafka tắt đơn và event vẫn tồn tại, khi bật lại event được xử lý, và gửi cùng ID hai lần chỉ tạo một side effect.

</details>

### Tiêu chí tự đánh giá

- [ ] Vẽ được timeline của lost update và giải thích cho người khác
- [ ] **Đã tự tạo ra** bug oversell ở bài 1 và tự sửa được
- [ ] Giải thích được vì sao atomic `UPDATE ... WHERE` đúng ở cả Read Committed
- [ ] Nói được write skew là gì và vì sao chỉ Serializable chặn được
- [ ] Chọn được đúng cách (atomic / pessimistic / optimistic) cho một bài toán mới
- [ ] Biết `ORDER BY` trước khi lock là cách chống deadlock, và **vì sao** nó hiệu quả
- [ ] Biết `SKIP LOCKED` dùng để làm gì
- [ ] Kể được 4 cái bẫy transaction trong Node.js
- [ ] Biết vì sao mặc định nên khóa bằng `FOR NO KEY UPDATE`, không phải `FOR UPDATE`
- [ ] Giải thích được vì sao không publish Kafka trong transaction, và outbox giải quyết thế nào
- [ ] Nêu được thứ tự ưu tiên 5 cơ chế từ rẻ tới đắt

---

**Tiếp theo:** [Tích hợp Node.js](../7-application/01-nodejs-integration.md): đưa mọi đảm bảo vừa học vào code mà không đánh rơi chúng giữa các tầng.

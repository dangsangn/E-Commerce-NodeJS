# 03 — Kiểu dữ liệu: chọn sai là nợ kỹ thuật vĩnh viễn

> Vì sao module này đứng **trước** module [Khóa và ràng buộc](04-constraints-and-keys.md) — trước cả `CREATE TABLE` đầu tiên?
>
> Vì kiểu dữ liệu là quyết định **khó đảo ngược nhất** trong toàn bộ schema. Đổi tên bảng: 1 lệnh. Thêm index: 1 lệnh. Đổi `float` thành `numeric` trên bảng 50 triệu đơn hàng ở production: một dự án nhiều tuần, có downtime, và phải rà lại mọi phép tính tiền đã chạy sai trong quá khứ.
>
> Doc này chỉ tập trung vào **những kiểu bạn thật sự dùng hằng ngày** và những cái bẫy có thật. Postgres có hơn 40 kiểu built-in; bạn cần thạo khoảng 10.

---

## Mục lục

1. [Nguyên tắc chọn kiểu](#1-nguyên-tắc-chọn-kiểu)
2. [Tiền — kiểu quan trọng nhất và cũng bị làm sai nhiều nhất](#2-tiền--kiểu-quan-trọng-nhất-và-cũng-bị-làm-sai-nhiều-nhất)
3. [Khóa chính: uuid vs bigint identity](#3-khóa-chính-uuid-vs-bigint-identity)
4. [Chuỗi: text, varchar, char, citext](#4-chuỗi-text-varchar-char-citext)
5. [Thời gian: timestamptz và cái bẫy timezone](#5-thời-gian-timestamptz-và-cái-bẫy-timezone)
6. [Số nguyên và boolean](#6-số-nguyên-và-boolean)
7. [Enum: ba cách làm, chọn cách nào](#7-enum-ba-cách-làm-chọn-cách-nào)
8. [Array: khi nào chấp nhận được](#8-array-khi-nào-chấp-nhận-được)
9. [JSONB: giới thiệu và ranh giới](#9-jsonb-giới-thiệu-và-ranh-giới)
10. [Bảng tra: Mongoose → PostgreSQL](#10-bảng-tra-mongoose--postgresql)
11. [Bài tập](#11-bài-tập)

---

## 1. Nguyên tắc chọn kiểu

Bốn nguyên tắc, xếp theo độ ưu tiên. Khi hai nguyên tắc xung đột, cái trên thắng.

1. **Kiểu hẹp nhất mà vẫn đúng nghiệp vụ.** Kiểu càng hẹp, DB càng bắt được nhiều lỗi thay cho bạn. `boolean` tốt hơn `text` chứa `'true'/'false'`. `date` tốt hơn `text` chứa `'2026-01-15'`.
2. **Chính xác thắng nhanh** — với dữ liệu tài chính, không có ngoại lệ.
3. **Đừng tối ưu byte quá sớm.** Chênh lệch giữa `int` và `smallint` là 2 byte/hàng. Trên 10 triệu hàng là 20MB — không ai quan tâm. Nhưng dùng `smallint` rồi tràn ở 32.767 thì là sự cố production.
4. **Kiểu phải nói lên ý nghĩa.** Người đọc `\d orders` phải hiểu được nghiệp vụ. `status text` không nói gì; `status order_status_enum` thì nói rõ.

---

## 2. Tiền — kiểu quan trọng nhất và cũng bị làm sai nhiều nhất

### Vấn đề thật đang tồn tại trong dự án

Hiện tại tiền được biểu diễn theo **hai cách khác nhau**:

```ts
// src/features/product/model/sku.model.ts:20
sku_price: { type: Schema.Types.Decimal128, required: true },

// src/features/cart/model/index.ts:25-28
price: { type: Number, required: true },      // ← Number = IEEE-754 double
```

`Decimal128` là thập phân chính xác. `Number` trong JS là **số thực dấu phẩy động 64-bit**. Chúng không tương đương, và hệ thống đang trộn cả hai trong cùng một luồng dữ liệu: giá đọc từ SKU (`Decimal128`) → ghi vào giỏ (`Number`) → tính tổng → ghi vào đơn.

### Vì sao float sai với tiền

Chạy thử trong `node`:

```js
0.1 + 0.2              // 0.30000000000000004
0.1 + 0.2 === 0.3      // false
1.005 * 100            // 100.49999999999999  →  Math.round() ra 100, không phải 101
```

Nguyên nhân: hệ nhị phân **không biểu diễn được** 0.1 một cách hữu hạn, giống như hệ thập phân không biểu diễn được 1/3. Máy lưu số gần đúng nhất. Sai số một lần thì nhỏ. Nhưng tiền thì được **cộng dồn**: 10.000 dòng đơn hàng, mỗi dòng lệch 0.000001, và cuối tháng báo cáo lệch — không nhiều, chỉ đủ để kế toán không đối chiếu được và bạn mất hai ngày đi tìm.

Postgres cũng có kiểu float và nó sai đúng như vậy:

```sql
SELECT 0.1::float8 + 0.2::float8 = 0.3::float8;   -- false
SELECT 0.1::numeric + 0.2::numeric = 0.3::numeric; -- true
```

### Hai lựa chọn đúng

**Lựa chọn A — `numeric(precision, scale)`** *(khuyến nghị cho dự án này)*

```sql
price numeric(12, 2) NOT NULL    -- tối đa 12 chữ số, 2 chữ số sau dấu thập phân
```

`numeric` là thập phân chính xác tuyệt đối. `12, 2` cho phép tới 9.999.999.999,99 — đủ cho VND ở mức tỷ. Nếu bán hàng giá trị lớn (bất động sản, xe), dùng `numeric(15, 2)`.

**Chọn scale theo đơn vị tiền tệ, không chọn bừa:**

| Tiền tệ | Scale | Vì sao |
| --- | --- | --- |
| VND | `numeric(12, 0)` hoặc `(12, 2)` | VND không có đơn vị nhỏ hơn đồng. Scale 0 phản ánh đúng thực tế. Nhưng scale 2 an toàn hơn nếu sau này tính chiết khấu % ra số lẻ |
| USD, EUR | `numeric(12, 2)` | Có cent |
| Đa tiền tệ | `numeric(18, 6)` + cột `currency char(3)` | Scale rộng để chứa tỷ giá quy đổi |

**Lựa chọn B — số nguyên đơn vị nhỏ nhất**

```sql
price_cents bigint NOT NULL      -- 199.99 USD lưu thành 19999
```

Đây là cách Stripe làm. Ưu điểm: nhanh nhất, không bao giờ có vấn đề làm tròn, map sang `BigInt` của JS không mất mát. Nhược điểm: **mọi** chỗ đọc/ghi phải nhớ chia/nhân 100 — quên một chỗ là lệch 100 lần, và bug đó rất khó thấy khi review.

> **Khuyến nghị:** dùng `numeric(12, 2)`. Với VND, có thể `numeric(12, 0)` nhưng tôi vẫn nghiêng về scale 2 — chiết khấu 13% của 999.000đ là 129.870đ, tính ra số lẻ ở bước trung gian, và bạn muốn giữ được nó trước khi làm tròn ở bước cuối.

### Cái bẫy Node.js mà bạn sẽ gặp trong 30 phút đầu

Driver `pg` trả `numeric` về dưới dạng **string**, không phải number:

```js
const { rows } = await pool.query('SELECT price FROM skus LIMIT 1')
console.log(rows[0].price)        // '199.99'  ← string!
console.log(typeof rows[0].price) // 'string'
console.log(rows[0].price + 10)   // '199.9910'  ← nối chuỗi, không phải cộng
```

Đây **không phải bug**, đây là quyết định thiết kế đúng: `numeric` có thể chứa số vượt khoảng biểu diễn của JS `number`, nên trả về `number` sẽ **âm thầm làm mất chính xác** — đúng cái mà ta chọn `numeric` để tránh.

Cách xử lý đúng: dùng thư viện decimal ở tầng application (`decimal.js`, `big.js`), hoặc tính toán bằng SQL ngay trong DB. Cách **sai** mà rất nhiều người làm: `parseFloat(rows[0].price)` — bạn vừa vứt bỏ toàn bộ lý do chọn `numeric`.

Module [Tích hợp Node.js](../7-application/01-nodejs-integration.md) sẽ nói cụ thể cách wire chuyện này trong repository layer.

### Cột dẫn xuất: tính hay lưu?

`order_checkout.totalCheckout` hiện là dữ liệu **dẫn xuất** — cộng từ các dòng đơn. Có ba cách:

| Cách | Khi nào dùng | Rủi ro |
| --- | --- | --- |
| Tính lúc query (`SUM`) | Bảng nhỏ, ít đọc | Chậm khi báo cáo nhiều |
| `GENERATED ALWAYS AS (...) STORED` | Công thức chỉ dùng cột **cùng hàng**. Ví dụ `line_total = unit_price * quantity` | Không dùng được cho tổng qua nhiều hàng |
| Cột thường + trigger/app cập nhật | Tổng qua nhiều hàng, cần đọc nhanh | Có thể lệch nếu logic sai ở đâu đó |

Với `order_items.line_total`, generated column là lựa chọn đẹp — DB tự tính, không thể lệch:

```sql
line_total numeric(12,2) GENERATED ALWAYS AS (unit_price * quantity) STORED
```

Với `orders.total_amount` (tổng qua nhiều dòng), bạn phải lưu — vì đơn hàng là snapshot bất biến, tổng đã chốt phải giữ nguyên kể cả sau này có sửa dòng nào. Và thêm một constraint kiểm tra chéo là thói quen tốt (module [Khóa và ràng buộc](04-constraints-and-keys.md)).

---

## 3. Khóa chính: uuid vs bigint identity

Đây là quyết định bạn ra **một lần** cho cả dự án và gần như không đổi được. Hãy dành 10 phút đọc kỹ.

### `bigint` với `GENERATED ALWAYS AS IDENTITY`

```sql
id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY
```

> **Lưu ý version:** `IDENTITY` là cú pháp chuẩn SQL, có từ Postgres 10. Bạn sẽ thấy rất nhiều tutorial cũ dùng `serial` / `bigserial`. `bigserial` vẫn chạy nhưng đã **lỗi thời** — nó tạo sequence rời rạc dễ bị lệch quyền và lệch owner khi dump/restore. Dùng `IDENTITY` cho code mới. `ALWAYS` chặn việc app tự nhét id vào (an toàn hơn `BY DEFAULT`).

### `uuid`

```sql
id uuid PRIMARY KEY DEFAULT gen_random_uuid()
```

`gen_random_uuid()` có sẵn từ Postgres 13, không cần extension. Bản cũ hơn cần `CREATE EXTENSION pgcrypto`.

### So sánh thẳng

| Tiêu chí | `bigint identity` | `uuid` (v4) |
| --- | --- | --- |
| Kích thước | 8 byte | 16 byte |
| Kích thước index | Nhỏ. Quan trọng vì **mọi FK đều nhân bản khóa này** | Gấp đôi. Với 15 FK trong schema, chênh lệch cộng dồn đáng kể |
| Locality khi ghi | Tuần tự → luôn ghi vào cuối B-tree → cache friendly | Ngẫu nhiên → ghi rải khắp index → nhiều page bị dirty, index phình (page split) |
| Sinh id ở client | Không. Phải round-trip xuống DB | **Được**. App tự sinh id trước khi insert |
| Rò rỉ thông tin | **Có.** `/orders/1042` cho khách biết bạn có ~1042 đơn. Còn cho phép dò tuần tự (IDOR) | Không |
| Merge dữ liệu từ nhiều nguồn | Đụng id, phải remap | Không bao giờ đụng |
| Debug bằng mắt | `WHERE id = 42` — dễ | `WHERE id = 'a3f1...'` — copy/paste, mỏi mắt |
| Migrate từ ObjectId hiện tại | Phải tạo bảng mapping | Cũng cần mapping, nhưng dễ sinh deterministic từ ObjectId (UUID v5) |

### Có lựa chọn thứ ba, và nó thường là đúng nhất

**UUID v7** — ordered UUID. Nó nhúng timestamp vào phần đầu nên **tăng dần theo thời gian**, lấy được locality ghi của `bigint` mà vẫn giữ tính không dò được của `uuid`.

Postgres 18 có `uuidv7()` built-in. Nếu bạn đang dùng 16/17, sinh nó ở tầng application (`uuidv7` trên npm) hoặc dùng extension `pg_uuidv7`.

### Khuyến nghị cho dự án này

> **Dùng `uuid` (v7 nếu sinh được ở app, v4 nếu không).**

Ba lý do cụ thể, không phải theo trend:

1. **Đây là marketplace nhiều shop.** Id tuần tự làm lộ khối lượng kinh doanh cho đối thủ — họ tạo 2 đơn cách nhau 1 tuần, trừ id, biết bạn có bao nhiêu đơn/tuần.
2. **Bạn đang migrate từ ObjectId.** Code hiện tại đã quen id dạng string 24 ký tự. Chuyển sang uuid ít vỡ code hơn chuyển sang số nguyên.
3. **Có Elasticsearch và message queue trong hệ thống** (Kafka, RabbitMQ trong `package.json`). Sinh được id ở phía producer trước khi ghi DB làm luồng event đơn giản hơn nhiều — bạn không phải chờ DB trả id mới publish được event.

**Hai giới hạn của lý do 1, phải biết để không tự lừa mình:**

- **UUID v7 lộ thời điểm tạo.** 48 bit đầu là timestamp mili-giây — ai có id là đọc được hàng đó tạo lúc nào. Nó vẫn không cho đếm số lượng, nhưng nếu thời điểm tạo là bí mật (ví dụ id tài khoản lộ ngày đăng ký), dùng v4 cho id công khai.
- **Giấu id mà để lộ ở chỗ khác thì vô ích.** Mã đơn cho khách kiểu `ORD-20260911-00042` (module [Database diagram toàn dự án](02-database-diagram.md) mục 9.5) có số chạy reset theo ngày → đối thủ đặt một đơn cuối ngày là biết hôm đó bạn có ~42 đơn. Nếu muốn giấu khối lượng thật, phần đuôi của mã hiển thị cũng phải không tuần tự (ngẫu nhiên, hoặc sequence được xáo trộn).

**Nhưng:** với các bảng log/append-only thuần túy nội bộ — ví dụ `key_token_used_tokens` — `bigint identity` vẫn tốt hơn. Không nhất thiết phải nhất quán toàn bộ; nhất quán *trong một cụm bảng liên quan* là đủ.

---

## 4. Chuỗi: text, varchar, char, citext

### Sự thật làm nhiều người bất ngờ

Trong PostgreSQL, `text` và `varchar(n)` có **hiệu năng giống nhau hoàn toàn**. Không có chuyện `varchar(50)` nhanh hơn `text`. Postgres lưu chuỗi cùng một cách; `varchar(n)` chỉ thêm một `CHECK` độ dài. Đây là khác biệt so với MySQL và SQL Server, nơi độ dài khai báo ảnh hưởng storage.

Nên quy tắc là:

| Kiểu | Dùng khi | Ví dụ trong dự án |
| --- | --- | --- |
| `text` | **Mặc định.** Chuỗi không có giới hạn nghiệp vụ rõ ràng | `product_description`, `shop_description` |
| `varchar(n)` | Có giới hạn **nghiệp vụ thật**, và bạn muốn DB chặn | `usr_name varchar(150)` — vì [Mongoose đang khai `maxLength: 150`](../../../src/features/user/models/index.ts#L15) |
| `char(n)` | Gần như không bao giờ. Nó **đệm khoảng trắng** đến đủ n ký tự → bug so sánh chuỗi | Ngoại lệ hợp lý duy nhất: mã ISO cố định như `currency char(3)` |

Cái bẫy của `varchar(n)`: nới rộng (`varchar(50)` → `varchar(100)`) là thao tác nhanh, không rewrite bảng. Nhưng **thu hẹp** thì phải quét toàn bảng và có thể fail. Nên khi không chắc, chọn `text` — bạn luôn thêm `CHECK` sau được.

### `citext` — chuỗi không phân biệt hoa thường

Vấn đề thật: [`usr_email`](../../../src/features/user/models/index.ts#L16) khai `unique: true`. Nhưng `'An@gmail.com'` và `'an@gmail.com'` là hai chuỗi khác nhau với `text` → unique index **không chặn**. Bạn có hai account cùng email, và luồng "quên mật khẩu" bắt đầu hành xử kỳ lạ.

Hai cách chữa:

**Cách A — extension `citext`:**
```sql
CREATE EXTENSION IF NOT EXISTS citext;
-- rồi:  email citext NOT NULL UNIQUE
```

**Cách B — unique index trên biểu thức** *(khuyến nghị)*:
```sql
email text NOT NULL,
-- rồi tạo index riêng:
CREATE UNIQUE INDEX users_email_lower_uniq ON users (lower(email));
```

Tôi nghiêng về **cách B**, vì: không cần extension (dễ port sang managed service như RDS/Supabase), rõ ràng khi đọc, và bạn giữ được nguyên văn email người dùng nhập (hữu ích khi hiển thị lại) trong khi vẫn chặn trùng. Nhược điểm: mọi query tìm theo email phải viết `WHERE lower(email) = lower($1)` để dùng được index — dễ quên. Cân nhắc bọc vào một hàm repository duy nhất.

Đây là ứng dụng đầu tiên của **expression index** — module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) sẽ đào sâu.

---

## 5. Thời gian: timestamptz và cái bẫy timezone

### Quy tắc, nói ngay từ đầu

> **Luôn dùng `timestamptz`. Không dùng `timestamp`. Không có ngoại lệ đáng để bạn tìm.**

### Vì sao — và vì sao tên hai kiểu này gây hiểu lầm

Cả hai tên đều **sai lệch**:

- `timestamp` (đầy đủ: `timestamp without time zone`) — lưu một chuỗi ngày-giờ **không có ngữ cảnh**. `'2026-01-15 10:00:00'` là 10 giờ ở đâu? Không ai biết. Nó là một tờ giấy ghi giờ.
- `timestamptz` (`timestamp with time zone`) — **không lưu timezone**. Nó lưu một **thời điểm tuyệt đối** (microsecond từ epoch, quy về UTC), rồi hiển thị theo timezone của session khi bạn đọc.

Nghĩa là `timestamptz` là kiểu **đúng đắn về mặt vật lý**: nó biểu diễn "khoảnh khắc này trong lịch sử", điều duy nhất có nghĩa với `created_at`, `order_placed_at`, `discount_start_date`.

### Kịch bản đau thật

Bạn để `discount_start_date timestamp`. Server dev ở Việt Nam (UTC+7), server production ở Singapore, và team marketing ở Mỹ nhập giờ khuyến mãi qua admin panel.

Flash sale hẹn 00:00 ngày 15. Với `timestamp`, DB lưu đúng chuỗi `'2026-01-15 00:00:00'` và câu `WHERE now() >= start_date` so sánh nó với giờ hệ thống — mà giờ hệ thống thì tùy `TimeZone` của session, tùy cấu hình container, tùy ai deploy. Sale mở sớm 7 tiếng hoặc muộn 7 tiếng. Với `timestamptz`, thời điểm là tuyệt đối, mọi timezone đều tính ra cùng một khoảnh khắc.

Chi phí lưu trữ của cả hai: **8 byte, y hệt nhau**. Không có lý do gì để chọn cái sai.

### Các kiểu thời gian khác

| Kiểu | Dùng khi | Lưu ý |
| --- | --- | --- |
| `timestamptz` | 95% trường hợp | Mặc định của bạn |
| `date` | Chỉ có ngày, không giờ, và **không phụ thuộc timezone** | [`usr_date_of_birth`](../../../src/features/user/models/index.ts#L25) — sinh ngày 15/1 thì ở đâu cũng là 15/1. Đây là ca dùng `date` đúng |
| `timestamp` | Giờ "địa phương" theo nghĩa nghiệp vụ, tách rời thời điểm tuyệt đối | Ví dụ: "cửa hàng mở 9:00 giờ địa phương ở mọi chi nhánh". Rất hiếm |
| `interval` | Khoảng thời gian | `now() + interval '15 minutes'` cho TTL của reservation tồn kho — bạn sẽ dùng ở module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) |
| `time` | Chỉ giờ trong ngày | Giờ mở/đóng cửa shop |

### Cấu hình cần làm ngay

Đặt timezone của DB về UTC và **giữ nguyên**:

```sql
ALTER DATABASE ecommerce SET timezone TO 'UTC';
```

Chuyển đổi sang giờ địa phương là việc của tầng hiển thị, không phải của DB. Khi cần, `AT TIME ZONE` làm việc đó:

```sql
SELECT created_at AT TIME ZONE 'Asia/Ho_Chi_Minh' FROM orders;
```

### Cột `created_at` / `updated_at`

Mongoose `timestamps: true` tự lo hai field này. Postgres không tự động — bạn phải khai:

```sql
created_at timestamptz NOT NULL DEFAULT now(),
updated_at timestamptz NOT NULL DEFAULT now()
```

`created_at` xong rồi. Nhưng `updated_at` thì `DEFAULT` chỉ chạy lúc `INSERT`, không tự cập nhật khi `UPDATE`. Bạn có hai lựa chọn: để application luôn set nó (dễ quên ở một query nào đó), hoặc viết **một trigger** dùng chung cho mọi bảng. Đây là bài tập ở module [DDL và migration](../6-operations/01-ddl-and-migrations.md) — trigger `set_updated_at()` là đoạn PL/pgSQL đầu tiên hầu như ai cũng viết.

> Một lưu ý nhỏ về `now()`: nó trả thời điểm **bắt đầu transaction**, không phải thời điểm gọi. Nghĩa là hai `INSERT` trong cùng transaction có `created_at` **giống nhau chính xác**. Thường là tính năng (nhất quán trong một đơn vị công việc), nhưng nếu bạn cần thời gian thật theo từng lệnh thì dùng `clock_timestamp()`.

---

## 6. Số nguyên và boolean

### Số nguyên

| Kiểu | Khoảng | Dùng cho |
| --- | --- | --- |
| `smallint` | ±32.767 | Tránh dùng. 2 byte tiết kiệm không bù được rủi ro tràn |
| `integer` | ±2,1 tỷ | **Mặc định** cho mọi số đếm: `quantity`, `stock`, `uses_count` |
| `bigint` | ±9,2 × 10¹⁸ | Khóa chính, bộ đếm có thể rất lớn, số tiền dạng cents |

Đừng dùng `integer` cho khóa chính của bảng sự kiện lớn. 2,1 tỷ nghe rất nhiều cho tới khi bạn có một bảng log ghi 1000 hàng/giây (= hết sau 24 ngày). Khóa chính luôn `bigint`.

### Boolean

`boolean` nhận `TRUE/FALSE/NULL`. Ba trạng thái — và trạng thái thứ ba thường là lỗi thiết kế.

Dự án hiện có nhiều cờ boolean:
```ts
isDraft, isPublished, isDeleted, usr_verified, sku_default, status (ApiKey)
```

Ba nhận xét nghề:

1. **Luôn `NOT NULL DEFAULT false`.** Một `isPublished` = NULL nghĩa là gì? Không ai biết, và mọi `WHERE isPublished = false` sẽ **bỏ sót** hàng đó (nhớ mục NULL ở module [Từ document sang quan hệ](01-mongo-to-relational.md)).

2. **`isDraft` + `isPublished` là hai boolean biểu diễn một trạng thái duy nhất** → tồn tại 4 tổ hợp mà chỉ 2 hợp lệ. Đã có `isDraft=true, isPublished=true` trong dữ liệu thật thì nghĩa là gì? Cân nhắc gộp thành `status` (enum: `draft` / `published` / `archived`). Đây là bài tập ở module [Workshop thiết kế schema](05-schema-design-workshop.md).

3. **Thay `isDeleted boolean` bằng `deleted_at timestamptz NULL`.** Bạn để ý dự án đang có **cả hai** (`isDeleted` + `deletedAt`) — đó là dư thừa, và hai nguồn sự thật thì sẽ có lúc lệch nhau. Chỉ `deleted_at` là đủ: `NULL` = còn sống, có giá trị = đã xóa **và bạn biết xóa lúc nào**. Nhiều thông tin hơn với ít cột hơn. Module [Khóa và ràng buộc](04-constraints-and-keys.md) sẽ chỉ cách kết hợp nó với partial unique index — một kỹ thuật rất thực dụng.

---

## 7. Enum: ba cách làm, chọn cách nào

Dự án có nhiều tập giá trị cố định: `ORDER_STATUS` (6 giá trị), `CART_STATE` (4), `USER_STATUS` (3), `SHOP_STATUS` (2), `ROLE_NAME` (3), `productType` (4), `discount_type` (2), `discount_applies_to` (2).

Postgres cho bạn ba cách, và **không có cách nào thắng tuyệt đối**.

### Cách A — `CHECK` constraint trên `text`

```sql
status text NOT NULL DEFAULT 'pending'
  CONSTRAINT orders_status_check
  CHECK (status IN ('pending','confirmed','shipping','delivered','cancelled','failed'))
```

| Ưu | Nhược |
| --- | --- |
| Thêm/bớt giá trị = `ALTER ... DROP CONSTRAINT` + `ADD CONSTRAINT`, đơn giản. ⚠️ `ADD CONSTRAINT` quét cả bảng dưới khóa `ACCESS EXCLUSIVE` — bảng lớn thì thêm `NOT VALID` rồi `VALIDATE CONSTRAINT` riêng (module [DDL và migration](../6-operations/01-ddl-and-migrations.md)) | Không có thứ tự tự nhiên (`ORDER BY status` sắp theo alphabet) |
| Mọi ORM đều hiểu, không cần xử lý đặc biệt | Tốn nhiều byte hơn (lưu cả chuỗi mỗi hàng) |
| Đọc `\d` là thấy hết giá trị hợp lệ | |

### Cách B — kiểu `ENUM` gốc của Postgres

```sql
CREATE TYPE order_status AS ENUM
  ('pending','confirmed','shipping','delivered','cancelled','failed');

-- dùng:  status order_status NOT NULL DEFAULT 'pending'
```

| Ưu | Nhược |
| --- | --- |
| Chỉ 4 byte/hàng | **Xóa một giá trị là không thể** (không có `DROP VALUE`). Phải tạo type mới rồi migrate cả cột |
| Có **thứ tự** theo lúc khai báo → `ORDER BY status` sắp đúng luồng nghiệp vụ (rất tiện với order status) | Trước PG12, `ADD VALUE` không chạy được trong transaction |
| Tự động là một domain rõ ràng, tái dùng nhiều bảng | Một số ORM xử lý enum lượm thượm |

### Cách C — bảng tra (lookup table) + FK

```sql
CREATE TABLE order_statuses (
  code        text PRIMARY KEY,
  label       text NOT NULL,
  sort_order  integer NOT NULL,
  is_terminal boolean NOT NULL DEFAULT false
);
-- dùng:  status text NOT NULL REFERENCES order_statuses(code)
```

| Ưu | Nhược |
| --- | --- |
| Thêm giá trị = `INSERT`, không migration, không lock | Thêm một JOIN nếu cần label |
| Đính kèm được **metadata**: nhãn đa ngữ, thứ tự, có phải trạng thái cuối, màu badge trên UI | Nặng tay cho những tập chỉ có 2 giá trị |
| Admin sửa được qua UI | |

### Quy tắc quyết định — dùng cái này

```
Tập giá trị có thể thay đổi do người vận hành (không cần deploy)?
   → CÓ:   Cách C (bảng tra)
   → KHÔNG: ↓
Giá trị có metadata kèm theo (nhãn, thứ tự, cấu hình)?
   → CÓ:   Cách C
   → KHÔNG: ↓
Cần ORDER BY theo thứ tự nghiệp vụ, và tập rất ổn định?
   → CÓ:   Cách B (native enum)
   → KHÔNG: Cách A (CHECK) ← mặc định an toàn nhất
```

### Áp cho dự án

| Tập giá trị | Chọn | Vì sao |
| --- | --- | --- |
| `order_status` | **B (native enum)** | Rất ổn định, và `ORDER BY` theo luồng `pending → delivered` là thứ bạn sẽ cần trên dashboard |
| `cart_state`, `user_status`, `shop_status`, `discount_type`, `discount_applies_to` | **A (CHECK)** | Nhỏ, ổn định, không cần thứ tự. `CHECK` là lựa chọn ít hối hận nhất |
| `product_type` (`ELECTRONICS`/`CLOTHING`/`SHOES`/`OTHER`) | **C (bảng tra)** | Đây là **danh mục sản phẩm** — chắc chắn sẽ thêm loại mới, và mỗi loại cần kèm cấu hình thuộc tính riêng. Nếu để enum, mỗi lần mở ngành hàng mới là một migration |
| `role_name` | **C (chính là bảng `roles` đang có)** | Đã là bảng rồi. Đừng thêm enum trùng lặp lên nó |

Nhận xét về `product_type`: đây là chỗ hay bị chọn sai. Nhìn vào nó lúc này thì thấy "4 giá trị cố định, dùng enum thôi". Nhưng nghĩ về **vòng đời**: một marketplace tồn tại 2 năm sẽ mở thêm ngành hàng bao nhiêu lần? Câu hỏi *"giá trị này thay đổi vì code hay vì business?"* là câu hỏi phân định giữa enum và bảng tra.

---

## 8. Array: khi nào chấp nhận được

Postgres có array gốc cho mọi kiểu: `text[]`, `integer[]`, `uuid[]`.

Nó **hoạt động thật** — có index (GIN), có toán tử (`@>` chứa, `&&` giao nhau, `= ANY(...)`), có `unnest()` để bung thành hàng. Không phải đồ chơi.

Nhưng **90% trường hợp mà người mới muốn dùng array, câu trả lời đúng là bảng nối.**

### Test ba câu để quyết định

Array chấp nhận được khi **cả ba** đều đúng:

1. **Số phần tử nhỏ và có chặn trên** (dưới ~20, và bạn biết vì sao nó không vượt)
2. **Phần tử không có thuộc tính riêng** — chỉ là giá trị trơ, không cần `created_at`, không cần `created_by`
3. **Không cần JOIN hay query ngược từ phần tử** — bạn không bao giờ hỏi "tìm mọi hàng có chứa X" như một truy vấn chính

Nếu một điều kiện sai → bảng nối.

### Áp vào dự án

| Field | Kết luận | Lý do |
| --- | --- | --- |
| [`sku_tier_idx: [Number]`](../../../src/features/product/model/sku.model.ts#L19) | `integer[]` **được** | Tối đa 3 phần tử (bị chặn bởi giới hạn 3 trục), là toạ độ trơ, và unique index trên array chạy tốt. Nhưng module [Workshop thiết kế schema](05-schema-design-workshop.md) sẽ cho bạn cân với phương án bảng `sku_options` — có đánh đổi thật |
| [`variationSchema.options: [String]`](../../../src/features/product/model/index.ts#L27) | **Bảng nối** | Vi phạm test 3: ta muốn filter "sản phẩm nào có màu Đỏ" |
| [`api_keys.permissions: [String]`](../../../src/features/apiKey/models/index.ts#L23-L27) | `text[]` được, nhưng bảng nối tốt hơn | Chỉ 3 giá trị enum nên array ổn. Nhưng nếu sau này cần audit "key nào có quyền X, cấp lúc nào, ai cấp" thì phải tách |
| [`discount_product_ids: Array`](../../../src/features/discount/models/index.ts#L68-L71) | **Bảng nối, dứt khoát** | Vi phạm cả 3: không chặn trên (mã sale có thể áp cho 5.000 sản phẩm), cần FK về `products`, và cần query ngược "sản phẩm này đang có mã nào" — đây là query của **trang chi tiết sản phẩm**, tức là hot path |
| [`discount_users_used: Array`](../../../src/features/discount/models/index.ts#L46-L49) | **Bảng nối, dứt khoát** | Vi phạm cả 3, cộng thêm vấn đề lock ghi đã nói ở module [Từ document sang quan hệ](01-mongo-to-relational.md) |
| [`refreshTokensUsed: Array`](../../../src/features/keyToken/models/index.ts#L17-L20) | **Bảng nối** | Chỉ lớn dần. Và bạn sẽ muốn `used_at` cho mỗi token — đó là thuộc tính riêng, vi phạm test 2 |
| [`rol_grants[]`](../../../src/features/rbac/models/role.model.ts#L37-L43) | **Bảng nối** | Phần tử là object có 3 thuộc tính, cần FK về `resources` |

Để ý: `discount_product_ids` vi phạm cả ba test — đó là dấu hiệu rõ nhất của một quan hệ nhiều-nhiều đang bị nén vào một mảng.

---

## 9. JSONB: giới thiệu và ranh giới

`json` vs `jsonb`: mặc định dùng **`jsonb`**. `json` lưu nguyên văn text (giữ khoảng trắng, giữ thứ tự khóa, giữ khóa trùng), phải parse lại mỗi lần đọc, và **không có GIN index** — chỉ index được từng biểu thức bằng B-tree, kiểu `CREATE INDEX ON t ((payload->>'type'))`. `jsonb` lưu dạng binary đã parse, có GIN để tìm theo bất kỳ khóa nào. Muốn truy vấn vào bên trong thì luôn là `jsonb`.

Ngoại lệ duy nhất đáng nhớ: khi bạn cần **đúng từng byte** đã nhận. `jsonb` chuẩn hóa dữ liệu — `'{"b":1, "a":2, "a":3}'::jsonb` thành `{"a": 3, "b": 1}`: mất khoảng trắng, đổi thứ tự khóa, bỏ khóa trùng.

### Ba ca dùng jsonb hợp lý

1. **Cấu trúc thật sự khác nhau theo từng hàng** → [`product_attributes`](../../../src/features/product/model/index.ts#L76-L79). Áo có `{brand, color, size, material}`, điện thoại có `{manufacturer, ram, storage, screen}`. Không có tập cột chung.

2. **Snapshot chỉ để hiển thị lại, không bao giờ query vào bên trong** → `order_payment: { method: 'COD' }`, hoặc payload thô từ payment gateway để đối soát khi có tranh chấp.

3. **Payload từ hệ thống ngoài mà bạn không kiểm soát shape** → webhook body, response API đối tác. ⚠️ Nhưng nếu lưu **để làm bằng chứng**, `jsonb` không phải "nguyên bản": chữ ký HMAC của webhook ký trên **từng byte** của body, mà `jsonb` đã đổi thứ tự khóa và bỏ khoảng trắng → không verify lại được chữ ký khi có tranh chấp. Cách đúng: lưu **cả hai** — body thô làm bằng chứng, `jsonb` để truy vấn:

   ```sql
   CREATE TABLE webhook_events (
     id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
     provider    text        NOT NULL,
     raw_body    text        NOT NULL,   -- đúng từng byte đã nhận, để verify lại chữ ký
     signature   text        NOT NULL,
     payload     jsonb       NOT NULL,   -- bản đã parse, để query và index
     received_at timestamptz NOT NULL DEFAULT now()
   );
   ```

### Ba ca dùng jsonb sai — và giá phải trả

| Dùng sai | Vì sao sai |
| --- | --- |
| Nhét tiền vào jsonb (`order_checkout: {totalPrice, totalDiscount, ...}`) | Bạn mất `numeric`, mất khả năng `SUM`, mất `CHECK (total >= 0)`. Mọi báo cáo doanh thu phải bóc jsonb và cast — chậm và dễ sai. Tiền phải là **cột** |
| Nhét FK vào jsonb (`{shopId: "..."}` bên trong `order_products`) | Không có FK ⇒ orphan record quay lại. Đúng cái bạn rời Mongo để tránh |
| Dùng jsonb để "sau này linh hoạt" | Đây là lười thiết kế được đặt tên đẹp. Bạn vẫn phải biết shape để code — chỉ là biết bằng cách đọc code chứ không đọc schema. Sáu tháng sau không ai biết trong đó có gì |

### Ranh giới, gọn một câu

> **jsonb cho dữ liệu bạn *đọc lại nguyên khối*. Cột cho dữ liệu bạn *hỏi câu hỏi về nó*.**

Đơn hàng thể hiện rõ nhất sự phân đôi này:

```
order_checkout: { totalPrice, totalDiscount, feeShip, totalCheckout }
        ↓
Bạn cần SUM(totalCheckout) theo tháng?  →  CỘT numeric
Bạn cần lọc đơn có feeShip = 0?         →  CỘT numeric
Bạn chỉ hiện lại nguyên cục lên hóa đơn PDF?  →  jsonb được

⇒ Kết luận: 4 CỘT numeric. Vì tiền thì bạn LUÔN hỏi câu hỏi về nó.
```

Module [JSONB và full-text](../8-specialized/01-jsonb-and-fulltext.md) sẽ dạy toán tử (`->`, `->>`, `@>`, `#>>`), GIN index, và `jsonb_path_query`. Ở đây bạn chỉ cần biết **ranh giới quyết định**.

---

## 10. Bảng tra: Mongoose → PostgreSQL

Dán lên tường. Nhưng nhớ: **đây là gợi ý mặc định, không phải quy tắc máy móc** — cột "Cảnh báo" là chỗ bạn phải suy nghĩ.

| Mongoose | PostgreSQL | Cảnh báo |
| --- | --- | --- |
| `String` | `text` | `varchar(n)` nếu có `maxLength` nghiệp vụ thật |
| `String` + `unique` + là email | `text` + unique index trên `lower(email)` | `unique` thường không đủ, phân biệt hoa thường |
| `Number` (số đếm) | `integer` | |
| `Number` (**tiền**) | `numeric(12,2)` | ⚠️ **Không bao giờ** `float`/`double precision` |
| `Schema.Types.Decimal128` | `numeric(12,2)` | Driver `pg` trả về **string** — xem mục 2 |
| `Boolean` | `boolean NOT NULL DEFAULT false` | ⚠️ Luôn `NOT NULL`, tránh boolean 3 trạng thái |
| `Date` (thời điểm) | `timestamptz` | ⚠️ **Không** `timestamp` |
| `Date` (chỉ ngày) | `date` | Ngày sinh, ngày hết hạn theo lịch |
| `ObjectId` | `uuid` | Cần bảng mapping khi migrate — module [DDL và migration](../6-operations/01-ddl-and-migrations.md) |
| `ObjectId` + `ref` | `uuid REFERENCES other(id)` | ✅ Đây là nâng cấp lớn nhất: giờ DB **thực sự** kiểm tra |
| `enum: [...]` | `CHECK` / native enum / bảng tra | Xem mục 7, chọn theo vòng đời giá trị |
| `[String]` | `text[]` hoặc bảng nối | Chạy test 3 câu ở mục 8 |
| `[ObjectId]` | **bảng nối** — gần như luôn luôn | Cần FK cho từng phần tử |
| `[subSchema]` (mảng object nhúng) | **bảng con** | Đây là quan hệ một-nhiều đang bị nén |
| `Schema.Types.Mixed` | `jsonb` | Xem ranh giới ở mục 9 |
| `Object` (shape cố định) | các **cột riêng** | ⚠️ Shape cố định thì không có lý do để jsonb |
| `Array` (không kiểu) | jsonb hoặc bảng con | Quyết định theo Q1/Q5 của module [Từ document sang quan hệ](01-mongo-to-relational.md) |
| `timestamps: true` | `created_at`/`updated_at timestamptz DEFAULT now()` | `updated_at` cần trigger — module [DDL và migration](../6-operations/01-ddl-and-migrations.md) |
| `select: false` | *(không có tương đương)* | ⚠️ Postgres không có. Bảo vệ [`usr_password`](../../../src/features/user/models/index.ts#L19-L20) bằng cách **không `SELECT *`**, hoặc tách bảng `user_credentials`, hoặc dùng column-level `GRANT` |
| `default: value` | `DEFAULT value` | `DEFAULT` chỉ chạy khi cột **không xuất hiện** trong INSERT. Truyền `null` tường minh → lưu `NULL`, không lấy default |
| `required: true` | `NOT NULL` | ✅ Nâng cấp: áp dụng cho mọi đường vào |
| `trim: true` | *(không có)* | Làm ở tầng app, hoặc `CHECK (name = btrim(name))` để DB chặn |
| `set: (v) => ...` | generated column, hoặc trigger | [`ratingsAverage` set làm tròn](../../../src/features/product/model/index.ts#L85) → `numeric(2,1)` là đã đủ, không cần logic |
| `pre('save')` hook | trigger `BEFORE INSERT/UPDATE` | [Sinh `product_slug`](../../../src/features/product/model/index.ts#L126-L128) → trigger hoặc để app làm |

### Ghi chú riêng về `select: false`

Đây là thứ Postgres **không có tương đương trực tiếp**, và nó ảnh hưởng thật đến bảo mật. Mongoose đang dùng `select: false` cho `usr_password` và `usr_salt` — nghĩa là `find()` mặc định không trả chúng về, giảm rủi ro rò rỉ hash mật khẩu qua API.

Ba phương án ở Postgres, từ dễ đến kỹ:

1. **Kỷ luật code**: cấm `SELECT *`, luôn liệt kê cột. Đơn giản, nhưng dựa vào con người.
2. **Tách bảng** `user_credentials(user_id PK, password_hash)`: hash mật khẩu nằm ở bảng khác, `SELECT * FROM users` không bao giờ chạm tới. Đây là phương án tôi khuyên — nó biến kỷ luật thành **cấu trúc**.
3. **Column-level privilege**: thu quyền đọc **cả bảng**, rồi chỉ cấp lại từng cột được phép. Mạnh nhất, nhưng cần quản lý role DB cẩn thận, và mọi câu `SELECT *` của role đó sẽ lỗi `permission denied`.

```sql
REVOKE SELECT ON users FROM app_user;
GRANT SELECT (id, email, name, status) ON users TO app_user;   -- không có password_hash
```

⚠️ Cái bẫy: viết `REVOKE SELECT (password_hash) ON users FROM app_user` khi role **đang có** `SELECT` trên cả bảng thì **không có tác dụng gì** — quyền cấp bảng vẫn bao trùm mọi cột, role vẫn đọc được hash. Quyền cột chỉ có nghĩa khi role **không** có quyền cấp bảng.

Bản thân `usr_salt` cũng không cần mang sang: bcrypt/argon2 nhúng salt ngay trong chuỗi hash (`$2b$10$<salt><hash>`), nên một cột `password_hash` là đủ. Dự án đã dùng bcrypt ([`genSalt` + `hash`](../../../src/features/auth/services/index.ts#L96-L97)) và `usr_salt` thực tế luôn là chuỗi rỗng.

---

## 11. Bài tập

### Bài 1 — Chọn kiểu cho `users` (tự viết, chưa cần `CREATE TABLE` hoàn chỉnh)

Mở [`src/features/user/models/index.ts`](../../../src/features/user/models/index.ts). Với 12 field, viết bảng 3 cột: `field | kiểu PG | NOT NULL?` và **một câu lý do** cho mỗi dòng.

Bốn field bạn phải suy nghĩ thật, không máy móc:
- `usr_email` — chỉ `text UNIQUE` là đủ chưa? (đã có gợi ý ở mục 4)
- `usr_date_of_birth` — `timestamptz` hay `date`? Vì sao?
- `usr_sex` — `text`? enum? bảng tra? Cân nhắc: giá trị hợp lệ có thể mở rộng theo yêu cầu sản phẩm không?
- `usr_password` + `usr_salt` — có nên nằm cùng bảng `users`? (mục 10 có ba phương án, chọn một và bảo vệ lựa chọn)

Và một câu hỏi thiết kế: nhiều field đang có `default: ''` (chuỗi rỗng). Ở Postgres bạn nên dùng `DEFAULT ''` hay `NULL`? **Gợi ý:** `''` và `NULL` mang hai nghĩa khác nhau — "có giá trị, là rỗng" vs "không biết". `usr_phone` của người chưa nhập số điện thoại là cái nào? Chọn một và **dùng nhất quán toàn schema** — điều tệ nhất là trộn cả hai, vì lúc đó mọi query phải viết `WHERE phone IS NOT NULL AND phone <> ''`.

<details><summary>Đáp án</summary>

| Field | Kiểu và tính bắt buộc | Lý do |
| --- | --- | --- |
| `usr_slug` | `text`, nullable | Có thể chưa chọn đường dẫn công khai. |
| `usr_name` | `text`, nullable | Có thể chưa cung cấp tên. Kiểm tra độ dài nếu cần. |
| `usr_email` | `text NOT NULL` | Tạo unique index trên `lower(email)` theo chính sách không phân biệt hoa/thường. |
| `usr_phone` | `text`, nullable | Có dấu + và có thể chưa khai. |
| `usr_password` | `text NOT NULL` trong bảng credentials | Lưu chuỗi hash của thư viện xác thực, tách quyền đọc khỏi bảng hồ sơ. |
| `usr_salt` | Bỏ cột riêng nếu chuỗi hash chứa salt | Migrate hash cũ cùng dữ liệu cần để xác minh, rồi nâng cấp khi đăng nhập. |
| `usr_avatar`, `usr_avatar_public_id` | Hai cột `text` nullable | Có thể chưa có ảnh, URL và ID lưu trữ có mục đích riêng. |
| `usr_sex` | `text` nullable với tập hợp theo chính sách | Cho phép giá trị chưa khai và xem xét bảng tra nếu cần quản lý nhãn. |
| `usr_date_of_birth` | `date`, nullable | Ngày sinh là ngày trên lịch. |
| `usr_roles` | Bảng nối có hai cột FK bắt buộc | Một người có thể có nhiều vai trò. |
| `usr_status`, `usr_verified` | `text NOT NULL` với CHECK, `boolean NOT NULL` | Giới hạn miền giá trị nghiệp vụ. Trạng thái xác minh mặc định false. |

Dùng `NULL` cho thuộc tính tùy chọn chưa có giá trị. Model hiện có 13 thuộc tính khai báo, chưa tính timestamps tự sinh.

</details>

### Bài 2 — Chứng minh float sai, bằng tay

Trong `psql`, tự tìm cách chạy để thấy:

```sql
-- a) Chứng minh float8 cộng sai
-- b) Chứng minh numeric cộng đúng
-- c) Cộng 0.01 mười nghìn lần bằng float8 → lệch bao nhiêu so với 100?
--    (gợi ý: generate_series(1, 10000) rồi SUM)
-- d) Cùng phép đó với numeric → kết quả?
```

Bài (c) là bài quan trọng nhất. Nó cho bạn thấy sai số **cộng dồn** — và 10.000 dòng đơn hàng là con số một shop nhỏ đạt được trong vài tháng. Hãy tự chạy và **nhớ con số bạn thấy**.

<details><summary>Đáp án</summary>

```sql
SELECT 0.1::float8 + 0.2::float8, 0.1::numeric + 0.2::numeric;
SELECT sum(0.01::float8) AS float_total,
       sum(0.01::float8) - 100 AS float_error,
       sum(0.01::numeric) AS numeric_total
FROM generate_series(1, 10000);
```

`numeric` cho đúng 0,3 và 100,00 ở hai phép thử. `float8` xấp xỉ các số thập phân này bằng nhị phân. Ghi lại sai số thực đo vì nó phụ thuộc thứ tự cộng.

</details>

### Bài 3 — Cái bẫy timezone, tự dựng lại

```sql
CREATE TABLE tz_demo (
  id   int,
  ts   timestamp,
  tstz timestamptz
);

SET timezone = 'Asia/Ho_Chi_Minh';
INSERT INTO tz_demo VALUES (1, '2026-01-15 10:00:00', '2026-01-15 10:00:00');

-- Giờ đổi timezone của session và SELECT lại:
SET timezone = 'UTC';
SELECT * FROM tz_demo;
```

Trả lời: cột nào đổi giá trị hiển thị, cột nào không? **Và giải thích vì sao đó chính là hành vi đúng của mỗi kiểu.** Nếu bạn giải thích được câu này, bạn sẽ không bao giờ chọn sai kiểu thời gian nữa.

<details><summary>Đáp án</summary>

Sau khi đổi phiên sang UTC, `ts` vẫn hiển thị `2026-01-15 10:00:00`, còn `tstz` hiển thị `2026-01-15 03:00:00+00`. `timestamp` giữ giờ địa phương đã nhập. `timestamptz` biểu diễn một thời điểm, chuyển múi giờ khi hiển thị. Dùng `date` nếu nghiệp vụ chỉ có ngày trên lịch.

</details>

### Bài 4 — Quyết định enum

Với 8 tập giá trị của dự án (mục 7), tự lập bảng: `tập | cách chọn (A/B/C) | lý do`. Làm **trước** khi so với bảng của tôi. Chỗ bạn chọn khác tôi: viết ra lý do — có thể bạn đúng, vì bạn biết roadmap sản phẩm mà tôi không biết.

<details><summary>Đáp án</summary>

Dùng bảng [Áp cho dự án ở mục 7](#7-enum-ba-cách-làm-chọn-cách-nào) để đối chiếu từng tập. Một đáp án hợp lệ chọn CHECK cho tập nhỏ ít thay đổi, enum khi thứ tự nghiệp vụ là một phần ổn định của kiểu, và bảng tra khi cần nhãn hoặc người vận hành thêm giá trị. Ví dụ, trạng thái cần nhãn và cờ kết thúc phù hợp bảng tra. Loại giảm giá cố định/phần trăm phù hợp CHECK khi logic của ứng dụng cũng phân nhánh theo hai loại đó.

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được vì sao `pg` trả `numeric` về dạng string, và vì sao `parseFloat()` là sai
- [ ] Nêu được 3 lý do chọn `uuid` cho dự án này, **và** 1 trường hợp nên dùng `bigint`
- [ ] Nói được `timestamp` và `timestamptz` khác nhau ở đâu về **bản chất** (không phải "một cái có timezone")
- [ ] Chạy được test 3 câu để quyết định `text[]` vs bảng nối, áp được lên một field mới bất kỳ
- [ ] Nói được ranh giới jsonb vs cột, bằng câu hỏi *"tôi đọc nguyên khối hay hỏi câu hỏi về nó?"*
- [ ] Chỉ ra được vì sao `isDeleted` + `deletedAt` là dư thừa, và nên giữ cái nào

---

**Tiếp theo:** [04 — Khóa và ràng buộc: để database tự bảo vệ dữ liệu](04-constraints-and-keys.md) — nơi bạn viết `CREATE TABLE` đầu tiên, và tôi làm mẫu đầy đủ hai bảng.

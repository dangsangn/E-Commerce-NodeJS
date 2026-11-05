# Bối cảnh dự án và thuật ngữ

> Bộ tài liệu này viết theo phong cách **Senior Staff Engineer kèm cặp một kỹ sư đang chuyển từ MongoDB sang PostgreSQL**.
>
> **Cam kết của tài liệu:** không dạy syntax để bạn copy. Dạy **cách ra quyết định**. Mỗi khái niệm đều trả lời: *Nó là gì? Vì sao tồn tại? Khi nào dùng? Khi nào KHÔNG dùng? Cái giá phải trả là gì?*
>
> **Vai trò:** bạn viết code, tôi là người hướng dẫn. Vì vậy mỗi doc có phần **Bài tập** kèm **tiêu chí tự đánh giá** — tôi cho bạn đặc tả và gợi ý, không cho bạn đáp án hoàn chỉnh. Chỉ 2 bảng đầu tiên (`users`, `shops`) được làm mẫu đầy đủ để bạn thấy "hàng thành phẩm" trông thế nào.

---

## File này dùng để làm gì

Đây **không** phải lộ trình học. Lộ trình duy nhất là [ROADMAP](../ROADMAP.md), bắt đầu từ SQL cơ bản.

File này cho bạn ba thứ mà các module khác giả định bạn đã có:

1. **Bối cảnh:** dự án hiện chạy gì, và vì sao lại học PostgreSQL qua chính nó
2. **Môi trường cho DB của dự án:** tách biệt với [DB thực hành](../labs/01-setup.md) dùng để làm bài tập
3. **Bảng thuật ngữ Mongo ↔ PostgreSQL:** để khỏi vướng từ vựng khi đọc

> **Đã thạo SQL, chỉ có 1 tuần và cần chuẩn bị chuyển dự án sang PostgreSQL?** Đọc theo thứ tự: [Từ document sang quan hệ](../2-data-modeling/01-mongo-to-relational.md) → [Kiểu dữ liệu](../2-data-modeling/03-data-types.md) → [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md) → [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md) → [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md). Ba module đầu cho bạn nền, workshop cho bạn schema, còn transaction cứu bạn khỏi bug bán quá tồn kho, loại bug đắt nhất của mọi hệ thống e-commerce.
>
> Đây là đường tắt để **làm được việc**, không phải đường để **thành expert**. Nó bỏ qua toàn bộ L0 và L2.

---

## Bối cảnh: dự án hiện tại đang có gì

Đây là một marketplace nhiều shop, viết bằng Express + TypeScript + Mongoose, kiến trúc feature-based (`src/features/<domain>/`).

12 collection đang tồn tại:

```
Users ──┬── Shops ──── Products ──┬── Skus ──── Inventories
        │       (SPU)             └── Comments
        ├── KeyTokens                  (self-ref tree)
        ├── Carts (1 cart / user, nhúng cart_products[])
        ├── Orders (snapshot toàn bộ đơn vào Array/Object)
        ├── Roles (nhúng rol_grants[]) ──── Resources
        └── Discounts (nhúng discount_users_used[], discount_product_ids[])
                ApiKeys (độc lập)
```

Bốn "điểm nóng" mà bạn sẽ gặp lại trong toàn bộ bộ doc này — nhớ tên chúng, vì mỗi doc sẽ mổ một góc:

| Điểm nóng | Ở đâu trong code | Vì sao nó là bài học tốt |
| --- | --- | --- |
| **Mảng nhúng không giới hạn** | [`discount_users_used`](../../../src/features/discount/models/index.ts#L46-L49), [`inven_reservation`](../../../src/features/inventory/models/index.ts#L13), [`rol_grants`](../../../src/features/rbac/models/role.model.ts#L37-L43) | Mảng lớn dần vô hạn là anti-pattern ở cả Mongo và Postgres. Dạy bạn khi nào phải tách bảng |
| **Snapshot dạng schema-less** | [`order_products: Array`](../../../src/features/order/model/index.ts#L75-L79), [`order_checkout: Object`](../../../src/features/order/model/index.ts#L32-L36) | Snapshot là **yêu cầu nghiệp vụ đúng** (giá lúc mua phải bất biến). Nhưng `Array` không kiểu là sai cách làm. Dạy bạn phân biệt "cần bất biến" ≠ "cần vô định hình" |
| **Tiền dùng `Decimal128` lẫn `Number`** | [`sku_price: Decimal128`](../../../src/features/product/model/sku.model.ts#L20) vs [`cartProduct.price: Number`](../../../src/features/cart/model/index.ts#L25-L28) | Một hệ thống có 2 cách biểu diễn tiền là mầm mống sai lệch số học. Postgres buộc bạn chọn một |
| **Không có ràng buộc tham chiếu** | Mọi `ref:` trong Mongoose | Mongoose `ref` chỉ là **gợi ý cho `populate()`**, DB không kiểm tra gì. Postgres FK thì kiểm tra thật. Đây là khác biệt lớn nhất bạn sẽ cảm nhận |

---

## Chuẩn bị môi trường cho DB của dự án

### 1. Thêm PostgreSQL vào docker-compose

Dự án đã có `mongodb`, `redis`, `mysql-master/slave` trong [`docker-compose.yml`](../../../docker-compose.yml). Bạn thêm service mới — **tự viết**, đây là spec:

- image `postgres:18` — cùng bản với DB thực hành ở [labs](../labs/01-setup.md). Chú ý: từ bản 18 volume phải mount vào `/var/lib/postgresql`, không phải `/var/lib/postgresql/data`
- map port host `5433` → container `5432` (5432 có thể đã bị Postgres cài local chiếm)
- biến môi trường: `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB=ecommerce`
- volume đặt tên để dữ liệu không mất khi `docker compose down`
- `healthcheck` dùng `pg_isready -U <user> -d ecommerce`

> **Gợi ý một cái bẫy:** nếu bạn để `POSTGRES_PASSWORD` rỗng, container sẽ khởi động ở chế độ `trust` — ai kết nối cũng vào được, không cần mật khẩu. Tiện khi học, thảm họa khi lộ port. Luôn set mật khẩu, kể cả ở dev.

### 2. Kết nối bằng `psql`

```bash
docker compose exec postgres psql -U <user> -d ecommerce
```

10 lệnh meta bạn sẽ dùng hằng ngày — học thuộc ngay, chúng tiết kiệm cho bạn hàng giờ:

| Lệnh | Tác dụng |
| --- | --- |
| `\l` | liệt kê database |
| `\dt` | liệt kê bảng |
| `\d products` | **mô tả bảng**: cột, kiểu, index, FK, constraint. Lệnh dùng nhiều nhất |
| `\d+ products` | như trên + kích thước, mô tả cột, storage |
| `\di` | liệt kê index |
| `\df` | liệt kê function |
| `\dn` | liệt kê schema |
| `\x` | bật/tắt chế độ hiển thị dọc (cứu tinh khi bảng nhiều cột) |
| `\timing` | bật đo thời gian mỗi query |
| `\e` | mở editor để viết query dài |

`\d <tên bảng>` là công cụ debug tốt nhất của bạn. Sau mỗi bài tập DDL, hãy chạy `\d` lên bảng vừa tạo và **đọc kỹ output** — nó cho bạn thấy Postgres đã thực sự hiểu ý bạn thế nào, không phải ý bạn nghĩ mình đã viết.

### 3. Một GUI (tùy chọn)

`psql` là đủ để học và tốt hơn cho việc hiểu. Nhưng nếu muốn nhìn ERD trực quan: DBeaver (miễn phí, đa nền tảng) hoặc pgAdmin. **Lời khuyên:** giai đoạn học, dùng `psql`. GUI che mất SQL mà nó sinh ra, và SQL đó chính là thứ bạn cần đọc được.

---

## Cách học bộ doc này cho hiệu quả

**Nguyên tắc: không đọc quá 1 doc mỗi ngày mà không code.**

PostgreSQL là loại kiến thức mà đọc hiểu 90% nhưng làm được 30%. Khoảng cách đó chỉ đóng lại bằng cách tự gõ, tự gặp lỗi, tự đọc thông báo lỗi. Postgres có thông báo lỗi thuộc hàng tốt nhất trong giới database — nó thường nói cho bạn chính xác cột nào, constraint nào, và đôi khi cả cách sửa. Hãy tập **đọc lỗi trước khi Google**.

Vòng lặp học đề nghị:

```
Đọc phần lý thuyết của doc
        ↓
Làm bài tập của doc đó trong psql (tự gõ, không copy)
        ↓
Chạy \d để kiểm tra kết quả thực tế
        ↓
Cố tình phá: INSERT dữ liệu sai, xóa hàng cha, nhập trùng
        ↓  → Postgres chặn bạn? Tốt, ràng buộc đúng.
        ↓  → Postgres cho qua? Ràng buộc còn thiếu. Quay lại sửa.
        ↓
Đối chiếu tiêu chí tự đánh giá ở cuối doc
```

Bước "cố tình phá" là bước nhiều người bỏ qua và cũng là bước dạy nhiều nhất. Một schema chỉ tốt khi nó **từ chối** dữ liệu rác. Nếu bạn không thử nhập rác, bạn không biết schema mình có tốt hay không.

---

## Đừng tin doc này một cách mù quáng

Ba lời cảnh báo thật lòng:

1. **Bộ doc này thiết kế lại schema, chứ không phải mô tả schema đang chạy.** Dự án hiện tại chạy MongoDB. Mọi DDL trong đây là **đề xuất** để bạn học, không phải hiện trạng. Đừng đọc nó như tài liệu hệ thống.

2. **Không phải cứ chuyển sang Postgres là tốt hơn.** Module [Từ document sang quan hệ](../2-data-modeling/01-mongo-to-relational.md) có một phần nói thẳng về việc *khi nào MongoDB là lựa chọn đúng hơn*. Một kỹ sư giỏi biết công cụ mình đang không dùng mạnh ở đâu.

3. **Version matters.** Mọi thứ trong bộ doc này viết và **chạy kiểm chứng trên PostgreSQL 18**; gần như toàn bộ vẫn đúng từ bản 15 trở lên. Vài tính năng tôi dùng (`MERGE`, `generated column` kiểu `STORED`, `nullsnotdistinct` trong UNIQUE) không có ở bản 11–12 cũ. Khi Google, luôn kiểm tra bạn đang đọc doc của version nào — Postgres đổi khá nhiều qua các bản.

---

## Bảng thuật ngữ đối chiếu nhanh

Để bạn không bị vướng từ vựng khi đọc các doc sau:

| MongoDB | PostgreSQL | Lưu ý quan trọng |
| --- | --- | --- |
| database | database | Postgres còn có **schema** — một tầng namespace nữa bên trong database |
| collection | table | |
| document | row | |
| field | column | Column có **kiểu cố định**, đây là khác biệt gốc |
| `_id` (ObjectId) | primary key (`uuid` hoặc `bigint`) | Postgres không tự sinh id, bạn phải khai báo |
| index | index | Postgres nhiều loại index hơn nhiều (B-tree, GIN, GiST, BRIN, Hash) |
| `ref` + `populate()` | `FOREIGN KEY` + `JOIN` | `ref` không được DB kiểm tra, `FK` thì có |
| aggregation pipeline | `SELECT` + JOIN/CTE/window | |
| `$lookup` | `JOIN` | JOIN được optimizer chọn thuật toán, `$lookup` thì không |
| replica set | streaming replication | |
| sharding | partitioning + Citus (extension) | Postgres không sharding sẵn như Mongo |
| schema-on-read (linh hoạt) | schema-on-write (ràng buộc) | Đây là toàn bộ nội dung module [Từ document sang quan hệ](../2-data-modeling/01-mongo-to-relational.md) |

---

## Tiếp theo

→ Quay về [ROADMAP](../ROADMAP.md) và bắt đầu ở cấp độ phù hợp. Người chưa từng viết SQL bắt đầu ở [Module 00 · SQL cơ bản](../1-sql-foundations/00-sql-basics.md).

Khi tới L1, hãy đọc [Từ document sang quan hệ](../2-data-modeling/01-mongo-to-relational.md) **trước** mọi module thiết kế khác. Nó ngắn, và nó quyết định bạn sẽ thiết kế schema đúng hay chỉ dịch máy móc từ Mongoose sang `CREATE TABLE`.

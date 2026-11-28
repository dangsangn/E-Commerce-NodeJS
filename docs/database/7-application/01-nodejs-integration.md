# 01 — Tích hợp Node.js: từ Mongoose sang PostgreSQL

> Bạn đã có schema, index, query, và hiểu concurrency. Giờ là câu hỏi cuối: **viết code Node.js thế nào cho đúng?**
>
> Doc này có hai phần. Phần đầu: chọn driver/ORM — quyết định ảnh hưởng cả dự án. Phần hai: các mẫu code cụ thể cho kiến trúc hiện tại, gồm những cái bẫy mà chỉ gặp khi đã viết thật.

---

## Mục lục

1. [Chọn công cụ: pg vs Kysely vs Drizzle vs Prisma vs TypeORM](#1-chọn-công-cụ-pg-vs-kysely-vs-drizzle-vs-prisma-vs-typeorm)
2. [Bảy cái bẫy khi map kiểu dữ liệu](#2-bảy-cái-bẫy-khi-map-kiểu-dữ-liệu)
3. [Repository pattern trong kiến trúc hiện tại](#3-repository-pattern-trong-kiến-trúc-hiện-tại)
4. [Truyền transaction qua các tầng](#4-truyền-transaction-qua-các-tầng)
5. [Xử lý lỗi Postgres](#5-xử-lý-lỗi-postgres)
6. [Chiến lược migrate feature theo feature](#6-chiến-lược-migrate-feature-theo-feature)
7. [Testing](#7-testing)
8. [Bài tập](#8-bài-tập)

---

## 1. Chọn công cụ: pg vs Kysely vs Drizzle vs Prisma vs TypeORM

Đây là quyết định bạn ra **một lần** và sống với nó. Tôi trình bày thật, gồm cả nhược điểm.

### `pg` — driver thuần

```typescript
const { rows } = await pool.query<Product>(
  `SELECT id, name, price FROM products WHERE shop_id = $1 AND status = $2`,
  [shopId, 'published'],
)
```

| Ưu | Nhược |
| --- | --- |
| Kiểm soát hoàn toàn SQL — mọi thứ trong các module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md), [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md) và [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) áp dụng trực tiếp | Không type-safe: `rows` là `any` trừ khi bạn tự khai |
| Không có tầng trừu tượng nào che mất chuyện gì đang xảy ra | Viết tay nhiều, dễ sai chính tả tên cột |
| Không thể sinh ra query mà bạn không mong đợi | Không có migration tool sẵn |
| Nhẹ nhất, ít phụ thuộc nhất | Map row → object phải tự làm |
| ⭐ **Học được nhiều nhất** | |

### Kysely — query builder type-safe

```typescript
const products = await db
  .selectFrom('products')
  .select(['id', 'name', 'price'])
  .where('shop_id', '=', shopId)
  .where('status', '=', 'published')
  .execute()
// products: { id: string; name: string; price: string }[]  ← suy ra TỪ schema
```

| Ưu | Nhược |
| --- | --- |
| **Type-safe hoàn toàn**, suy ra kiểu từ schema TypeScript | Cần định nghĩa type schema (hoặc sinh bằng `kysely-codegen`) |
| SQL sinh ra **dự đoán được 1:1** với code bạn viết | Query rất phức tạp vẫn phải viết raw SQL |
| Không magic, không lazy loading ẩn | Cộng đồng nhỏ hơn Prisma |
| Hỗ trợ tốt CTE, window function, `LATERAL` | |

### Drizzle — schema-first, gần SQL

```typescript
const products = await db
  .select({ id: productsTable.id, name: productsTable.name })
  .from(productsTable)
  .where(and(eq(productsTable.shopId, shopId), eq(productsTable.status, 'published')))
```

| Ưu | Nhược |
| --- | --- |
| Type-safe, schema định nghĩa bằng TypeScript | Cú pháp `and(eq(...))` dài dòng hơn Kysely |
| `drizzle-kit` sinh migration từ schema, và **cho sửa SQL sinh ra** | Còn khá mới, API còn đổi |
| Nhẹ, chạy được cả edge runtime | |

### Prisma — ORM đầy đủ

```typescript
const products = await prisma.product.findMany({
  where: { shopId, status: 'published' },
  include: { shop: true, skus: { include: { inventory: true } } },
})
```

| Ưu | Nhược |
| --- | --- |
| DX tốt nhất, type-safe, tài liệu xuất sắc | **Che mất SQL** — khó biết query nào được sinh ra |
| Prisma Migrate rất tiện | Không hỗ trợ tốt: `LATERAL`, window function, `DISTINCT ON`, partial index |
| Prisma Studio để xem dữ liệu | Từng có vấn đề N+1 với `include` lồng sâu |
| Cộng đồng lớn | Khó áp các kỹ thuật module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) (`FOR UPDATE SKIP LOCKED` cần raw query) |

### TypeORM

Dự án đã có `class-validator` và `class-transformer` — TypeORM cùng hệ sinh thái decorator. Nhưng: bảo trì thất thường, migration hay có vấn đề, và Active Record pattern làm khó test. **Không khuyến nghị cho code mới.**

### Khuyến nghị

> **Giai đoạn học: `pg` thuần. Khi vào sản xuất: Kysely (hoặc `pg` + kỷ luật).**

Lý do cụ thể cho **hoàn cảnh của bạn**:

1. **Bạn đang học PostgreSQL, không học ORM.** Prisma sẽ che đúng những thứ bạn cần thấy. Bạn không thể học `EXPLAIN` nếu không biết query nào được chạy.
2. **Dự án cần các tính năng nâng cao.** `FOR UPDATE SKIP LOCKED` (module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md)), `LATERAL` (module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md)), partial index (module [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md)), `DISTINCT ON` — Prisma làm những thứ này bằng `$queryRaw`, tức là bạn quay về SQL thuần nhưng **mất** type safety, tệ hơn cả hai lựa chọn.
3. **Kiến trúc hiện tại đã có repository interface** ([`comment.repository.interface.ts`](../../../src/features/comments/application/interfaces/comment.repository.interface.ts)) — bạn có thể đổi implementation sau mà không sửa use-case. Đây là kiến trúc tốt và nó cho bạn **quyền hoãn quyết định**.
4. **Kysely là điểm giữa tốt nhất:** type-safe như Prisma, SQL dự đoán được như `pg`.

Nếu bạn ưu tiên tốc độ ra sản phẩm hơn kiểm soát, Prisma là lựa chọn hợp lý — chỉ cần biết bạn đang đổi gì lấy gì, và chuẩn bị dùng `$queryRaw` cho phần checkout.

---

## 2. Bảy cái bẫy khi map kiểu dữ liệu

Đây là những thứ làm bạn mất thời gian trong tuần đầu.

### Bẫy 1 — `numeric` về dưới dạng string

```typescript
const { rows } = await pool.query('SELECT price FROM skus LIMIT 1')
rows[0].price              // '199000.00'  ← STRING
rows[0].price + 1000       // '199000.001000'  ← nối chuỗi!
```

Đây là **tính năng** (module [Kiểu dữ liệu](../2-data-modeling/03-data-types.md) mục 2): `numeric` có thể vượt khoảng của JS `number`.

**Cách xử lý đúng:**
```typescript
import Decimal from 'decimal.js'

// Trong repository, map ngay khi đọc
const price = new Decimal(rows[0].price)
const total = price.mul(quantity)      // chính xác tuyệt đối

// Khi ghi, gửi lại dạng string
await client.query('... VALUES ($1)', [total.toFixed(2)])
```

**Cách sai** mà rất nhiều người làm:
```typescript
parseFloat(rows[0].price)   // ❌ vừa vứt bỏ toàn bộ lý do chọn numeric
```

Nếu bạn muốn `pg` tự parse (chỉ khi bạn **chắc** giá trị nhỏ):
```typescript
import pg from 'pg'
pg.types.setTypeParser(1700, (val) => parseFloat(val))   // 1700 = OID của numeric
```
Tôi **không** khuyên làm vậy cho cột tiền. Làm cho `rating_average` thì được.

### Bẫy 2 — `bigint` cũng về dạng string

Cùng lý do: `bigint` vượt `Number.MAX_SAFE_INTEGER` (2^53). `count(*)` trả về `bigint` → string.

```typescript
const { rows } = await pool.query('SELECT count(*) FROM products')
rows[0].count            // '500000'  ← string
Number(rows[0].count)    // ✅ an toàn với count (không vượt 2^53)
```

### Bẫy 3 — `timestamptz` thành `Date` của JS, và mất timezone

```typescript
rows[0].created_at       // Date object chứa một thời điểm, các getter local dùng timezone của Node
```

`Date` của JS không mang timezone. Nếu bạn cần biết "giờ nào ở VN", chuyển ở tầng hiển thị (`Intl.DateTimeFormat` với `timeZone`), hoặc để Postgres làm (`AT TIME ZONE`).

Và luôn set `TZ=UTC` cho process Node ở production — để log và tính toán nhất quán với DB.

### Bẫy 3b — `timestamp` (không tz) và `date`: bị hiểu theo giờ LOCAL của Node

`timestamptz` an toàn vì Postgres gửi kèm offset. Hai kiểu kia thì **không có offset**, và `pg` đành hiểu chúng theo timezone của process Node:

```typescript
// Process chạy với TZ=Asia/Ho_Chi_Minh
const { rows } = await pool.query(
  `SELECT '2026-01-01 00:00:00'::timestamp AS ts, '2026-01-01'::date AS d`)
rows[0].ts.toISOString()   // '2025-12-31T17:00:00.000Z'  ← lệch 7 tiếng
rows[0].d.toISOString()    // '2025-12-31T17:00:00.000Z'  ← NGÀY HÔM TRƯỚC!
```

Cùng code, chạy với `TZ=UTC` thì ra `2026-01-01T00:00:00.000Z` — tức là kết quả **phụ thuộc máy chạy**. Bug `date` lệch một ngày rất hay gặp: ngày sinh, ngày hết hạn voucher hiển thị sai một ngày ở frontend.

Cách chữa:
- `timestamp` không tz: đừng dùng cho thời điểm (module [Kiểu dữ liệu](../2-data-modeling/03-data-types.md) đã nói) — đổi sang `timestamptz`
- `date`: giữ nó là **chuỗi**, vì "một ngày" không phải một thời điểm:

```typescript
import pg from 'pg'
pg.types.setTypeParser(1082, (val) => val)   // 1082 = OID của date → '2026-01-01'
```

### Bẫy 4 — `DEFAULT` không chạy khi bạn truyền `null`

```typescript
// Cột: status text NOT NULL DEFAULT 'active'
await pool.query('INSERT INTO users (email, status) VALUES ($1, $2)', [email, null])
// ❌ ERROR: null value in column "status" violates not-null constraint
```

Nhớ module [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md) mục 3: `DEFAULT` chỉ chạy khi cột **không xuất hiện** trong INSERT. Query builder hay sinh câu liệt kê mọi cột với `null` — đó là nguồn lỗi này.

Cách chữa: chỉ đưa vào INSERT những cột thực sự có giá trị (build câu động), hoặc truyền `DEFAULT` tường minh.

### Bẫy 5 — Mảng cần `= ANY($1)`, không phải `IN ($1)`

```typescript
// ❌ Không chạy
await pool.query('SELECT * FROM products WHERE id IN ($1)', [[id1, id2, id3]])

// ✅ Đúng
await pool.query('SELECT * FROM products WHERE id = ANY($1)', [[id1, id2, id3]])
```

`= ANY($1::uuid[])` nhận **một** parameter là mảng. Đây cũng an toàn hơn việc build `IN ($1,$2,$3)` động — không có nguy cơ nhầm số placeholder.

### Bẫy 6 — Không bao giờ nối chuỗi vào SQL

```typescript
// ❌❌ SQL INJECTION
await pool.query(`SELECT * FROM products WHERE name = '${name}'`)

// ✅ Luôn dùng parameter
await pool.query('SELECT * FROM products WHERE name = $1', [name])
```

Parameter **không** dùng được cho **tên** bảng/cột (chúng là identifier, không phải value). Nếu cần động (ví dụ `ORDER BY` theo cột user chọn), dùng **allowlist**:

```typescript
const SORTABLE = { price: 'price', name: 'name', newest: 'created_at' } as const
const col = SORTABLE[sortKey] ?? 'created_at'      // ← không bao giờ nhận input thô
const dir = direction === 'asc' ? 'ASC' : 'DESC'
await pool.query(`SELECT * FROM products ORDER BY ${col} ${dir} LIMIT $1`, [limit])
```

Dự án đã từng có bug injection trong search filter (xem [Sửa lỗi injection trong bộ lọc tìm kiếm sản phẩm](../../17.%20product-search-filter-injection-fix.md)) — bài học đó áp dụng y nguyên cho SQL, và ở SQL thì hậu quả nặng hơn.

### Bẫy 7 — `snake_case` ↔ `camelCase`

Postgres dùng `snake_case`, TypeScript dùng `camelCase`.

Ba cách:
1. **Map tường minh trong repository** — nhiều code nhưng rõ ràng nhất, và là chỗ đúng để làm
2. `AS` trong SQL: `SELECT created_at AS "createdAt"` (nhớ dấu ngoặc kép — không có nó Postgres lowercase tên)
3. Thư viện tự chuyển (`postgres.js` có sẵn, Kysely có plugin `CamelCasePlugin`)

Tôi khuyên cách 1 hoặc 3. Cách 2 làm SQL rối và dễ quên dấu ngoặc kép.

---

## 3. Repository pattern trong kiến trúc hiện tại

Kiến trúc hiện tại đã tốt cho việc này. Feature `comments` dùng clean architecture:

```
src/features/comments/
├── domain/entities/comment.entity.ts               ← entity thuần, không phụ thuộc DB
├── application/
│   ├── interfaces/comment.repository.interface.ts  ← ⭐ PORT
│   └── use-cases/comment.use-case.ts               ← logic nghiệp vụ
├── infrastructure/
│   ├── database/models/comment.model.ts            ← Mongoose model
│   └── repositories/comment.repository.ts          ← ADAPTER
└── presentation/                                    ← controller + route
```

> **Đây chính là kiến trúc làm việc migrate trở nên khả thi.** Use-case phụ thuộc **interface**, không phụ thuộc Mongoose. Đổi implementation = viết một class mới, không sửa logic nghiệp vụ.

### Thêm adapter Postgres

```
infrastructure/repositories/
├── comment.mongo.repository.ts      ← cái hiện tại, đổi tên
└── comment.pg.repository.ts         ← cái mới
```

```typescript
export class CommentPgRepository implements ICommentRepository {
  constructor(private readonly db: Queryable) {}
  // Queryable = Pick<Pool | PoolClient, 'query'> — xem mục 4

  async findByProductId(
    productId: string,
    limit: number,
    cursor?: { createdAt: string; id: string },   // lấy từ hàng cuối của trang trước
  ) {
    const { rows } = await this.db.query<CommentRow>(
      `SELECT c.id, c.content, c.parent_id, c.created_at,
              c.created_at::text AS cursor_created_at,
              u.name AS user_name, u.avatar_url AS user_avatar
       FROM comments c
       JOIN users u ON u.id = c.user_id
       WHERE c.product_id = $1
         AND c.parent_id IS NULL
         AND c.deleted_at IS NULL
         AND ($3::timestamptz IS NULL OR (c.created_at, c.id) < ($3, $4::uuid))
       ORDER BY c.created_at DESC, c.id DESC
       LIMIT $2`,
      [productId, limit, cursor?.createdAt ?? null, cursor?.id ?? null],
    )
    return rows.map(toCommentEntity)
  }
}
```

Ba chi tiết đáng học từ đoạn này:

- **`($3::timestamptz IS NULL OR ...)`** — mẫu tham số tùy chọn. Nó cho bạn một câu SQL duy nhất phục vụ cả trang đầu và trang sau, thay vì build SQL động. Cast `::timestamptz` là cần thiết để Postgres biết kiểu của parameter khi nó là `NULL`
- **Cursor là cặp `(created_at, id)`, so sánh theo hàng** — `created_at` không unique; hai comment cùng thời điểm mà cursor chỉ có `created_at` thì cái nằm ở ranh giới trang bị **bỏ qua vĩnh viễn**. `id` là tie-breaker, và `ORDER BY` phải khớp đúng cặp đó (module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md)). Thêm nữa: lấy cursor từ `cursor_created_at` (text), **không** từ `created_at` đã thành `Date` — `Date` của JS chỉ giữ millisecond, Postgres giữ microsecond, và cursor bị cắt sẽ nhảy cóc qua các hàng nằm trong cùng millisecond. Thử với 10 comment cách nhau 50µs, trang 3 hàng: cursor `Date` chỉ đi được 3 hàng rồi dừng, cursor text đi đủ 10
- **`toCommentEntity`** — hàm map riêng, đặt ở ranh giới. Nó là chỗ duy nhất biết về `snake_case`, `numeric` là string, `Date` từ `timestamptz`. Mọi thứ phía trong dùng entity sạch

### Đổi adapter ở một chỗ

```typescript
// composition root
const commentRepo = process.env.COMMENTS_DB === 'postgres'
  ? new CommentPgRepository(pool)
  : new CommentMongoRepository()

const commentUseCase = new CommentUseCase(commentRepo)
```

Feature flag cho từng feature — đây là hạ tầng cho chiến lược migrate ở mục 6.

### Về các feature khác

Các feature khác (`product`, `order`, `cart`) dùng static class method gọi Mongoose trực tiếp:

```typescript
export class ProductRepository {
  static searchProducts = async ({ query, page, limit }) => {
    return ProductModel.find(...)      // gắn chặt với Mongoose
  }
}
```

Không có interface, nên chúng **không** thay được implementation mà không sửa service. Khi migrate, việc đầu tiên cho mỗi feature là **trích ra interface** — refactor này có giá trị độc lập, vì nó làm code test được.

Static method cũng khó truyền `client` transaction (mục 4). Chuyển sang instance method (nhận `Queryable` hoặc `TxClient` — mục 4) là bước cần thiết.

---

## 4. Truyền transaction qua các tầng

Đây là **vấn đề thiết kế thật** khi chuyển sang SQL, và nó không có ở Mongoose (vì Mongoose ẩn session).

### Vấn đề

Use-case checkout cần gọi nhiều repository, tất cả trong **cùng một transaction**:

```typescript
async checkout(userId: string) {
  await cartRepo.lock(cartId)              // phải cùng transaction
  await inventoryRepo.reserve(skuId, qty)  // phải cùng transaction
  await orderRepo.create(order)            // phải cùng transaction
}
```

Nhớ bẫy 2 ở module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 11: nếu mỗi repository tự lấy connection từ pool, chúng ở **các transaction khác nhau** và `ROLLBACK` không hủy được nhau. Atomicity bị phá **âm thầm**.

### Cách 1 — Truyền `client` tường minh ⭐

```typescript
import type { Pool, PoolClient } from 'pg'

// Đọc/ghi lẻ, không cần transaction: nhận cả Pool lẫn PoolClient
export type Queryable = Pick<Pool | PoolClient, 'query'>

// Client đang ở TRONG transaction. Brand chỉ tồn tại ở tầng type:
// không ai "tự tạo" được TxClient — chỉ withTransaction cấp ra.
declare const txBrand: unique symbol
export type TxClient = PoolClient & { readonly [txBrand]: true }

export class InventoryRepository {
  // Ghi phải nằm trong transaction → đòi TxClient
  async reserve(tx: TxClient, skuId: string, qty: number): Promise<boolean> {
    if (!Number.isInteger(qty) || qty < 1 || qty > 2_147_483_647) {
      throw new RangeError('Số lượng phải là số nguyên dương trong phạm vi PostgreSQL integer')
    }
    const { rowCount } = await tx.query(
      `UPDATE inventories
       SET stock_reserved = stock_reserved + $2, updated_at = now()
       WHERE sku_id = $1 AND $2::integer > 0 AND stock_on_hand - stock_reserved >= $2`,
      [skuId, qty],
    )
    return rowCount === 1
  }

  // Đọc lẻ → Queryable là đủ
  async getStock(db: Queryable, skuId: string) {
    const { rows } = await db.query<{ stock_on_hand: number }>(
      'SELECT stock_on_hand FROM inventories WHERE sku_id = $1', [skuId])
    return rows[0]
  }
}

// Use-case
async checkout(userId: string) {
  return withTransaction(this.pool, async (tx) => {
    await this.cartRepo.lock(tx, cartId)
    const ok = await this.inventoryRepo.reserve(tx, skuId, qty)
    if (!ok) throw new OutOfStockError(skuId)
    return this.orderRepo.create(tx, order)
  })
}
```

Vì sao cần `TxClient` thay vì chỉ `Queryable`: `Queryable` nhận **cả `Pool`** — nên `inventoryRepo.reserve(this.pool, ...)` vẫn compile, và query chạy ngoài transaction đúng kiểu bug "âm thầm" ở trên. Với `TxClient`, `tsc --strict` chặn cả hai cách viết sai:

```
reserve(pool, 'x', 1)
→ error TS2345: Argument of type 'Pool' is not assignable to parameter of type 'TxClient'.

const c = await pool.connect(); reserve(c, 'x', 1)
→ error TS2345: Argument of type 'PoolClient' is not assignable to parameter of type 'TxClient'.
    Property '[txBrand]' is missing in type 'PoolClient' ...
```

Quy tắc: method **ghi** hoặc cần nhất quán với các bước khác → `TxClient`. Method chỉ **đọc lẻ** → `Queryable`.

| Ưu | Nhược |
| --- | --- |
| **Tường minh** — đọc code là biết cái gì trong transaction | Mọi method có thêm một tham số |
| Type-safe: truyền `pool` hay client "trần" vào method cần transaction là lỗi compile (nhờ `TxClient`) | Hơi lặp |
| Không magic, không phụ thuộc async context | |

### Cách 2 — `AsyncLocalStorage` (unit of work ẩn)

```typescript
const txStorage = new AsyncLocalStorage<PoolClient>()

function db(): Queryable {
  return txStorage.getStore() ?? pool     // tự lấy client của transaction hiện tại — hoặc lặng lẽ rơi về pool
}

// Repository không cần tham số
async reserve(skuId: string, qty: number) {
  return db().query(`UPDATE inventories ...`)
}
```

| Ưu | Nhược |
| --- | --- |
| Repository sạch, không tham số thêm | **Ẩn** — đọc code không biết có transaction hay không |
| Không phải sửa mọi signature | Dễ vô tình chạy ngoài transaction mà không ai biết |
| | Rắc rối khi có callback không giữ async context |

### Khuyến nghị

> **Cách 1 (truyền tường minh).**

Vì lỗi loại "query này ngoài transaction" là lỗi **âm thầm** và làm mất tính đúng đắn dữ liệu. Với cách 1 + `TxClient`, TypeScript bắt lỗi lúc compile. Với cách 2, bạn phát hiện nó sau một sự cố mất dữ liệu.

Một tham số thêm là cái giá rất nhỏ cho việc **không thể** viết sai.

### Helper hoàn chỉnh

```typescript
export async function withTransaction<T>(
  pool: Pool,
  fn: (tx: TxClient) => Promise<T>,
  opts?: { isolationLevel?: 'READ COMMITTED' | 'REPEATABLE READ' | 'SERIALIZABLE' },
): Promise<T> {
  const client = await pool.connect()
  let broken = false
  try {
    await client.query('BEGIN')
    if (opts?.isolationLevel) {
      await client.query(`SET TRANSACTION ISOLATION LEVEL ${opts.isolationLevel}`)
    }
    const result = await fn(client as TxClient)   // ← chỗ DUY NHẤT tạo ra TxClient
    const commit = await client.query('COMMIT')
    if (commit.command !== 'COMMIT') {
      throw new Error('PostgreSQL đã rollback transaction')
    }
    return result
  } catch (err) {
    try {
      await client.query('ROLLBACK')
    } catch {
      broken = true          // ROLLBACK cũng fail → connection hỏng, đừng trả về pool
    }
    throw err
  } finally {
    client.release(broken)   // ⚠️ luôn luôn; true → pool hủy connection thay vì tái dùng
  }
}
```

Các chi tiết:

- `isolationLevel` là literal union, không phải string tự do — vì nó được nội suy vào SQL. Đây là allowlist ở dạng type
- `release(true)` khi `ROLLBACK` fail: connection có thể đã đứt hoặc còn kẹt trong transaction hỏng. Trả nó về pool nghĩa là request kế tiếp nhận một connection hỏng — một lỗi "ngẫu nhiên" rất khó lần
- Kiểm command tag để phát hiện trường hợp callback đã nuốt một lỗi SQL và PostgreSQL trả `ROLLBACK` cho lệnh `COMMIT`. Callback vẫn cần ném lại lỗi gốc hoặc dùng savepoint đúng chỗ
- `client as TxClient` chỉ xuất hiện **một lần** trong cả codebase, ở đây. Nếu bạn thấy `as TxClient` ở chỗ khác khi review, đó là người ta đang lách type

### Gọi lồng: `withTransaction` trong `withTransaction` không phải transaction lồng

Postgres không có transaction lồng. Gọi `withTransaction(pool, ...)` bên trong `fn` sẽ lấy **một connection khác** từ pool → một transaction **độc lập**, commit/rollback riêng (và nếu pool đang cạn, hai tầng chờ nhau → treo). Với `TxClient`, bạn không thể vô tình truyền tx vào đó — nhưng vẫn có thể vô tình gọi lại với `pool`.

Khi cần "làm thử một bước, fail thì bỏ riêng bước đó nhưng giữ transaction ngoài", dùng **savepoint** trên chính `tx`:

```typescript
export async function withSavepoint<T>(tx: TxClient, fn: () => Promise<T>): Promise<T> {
  await tx.query('SAVEPOINT sp')
  try {
    const result = await fn()
    await tx.query('RELEASE SAVEPOINT sp')
    return result
  } catch (err) {
    await tx.query('ROLLBACK TO SAVEPOINT sp')   // transaction ngoài vẫn sống
    throw err
  }
}
```

Đây là cách các ORM cài "nested transaction" / propagation `NESTED`. Giữ savepoint ít và ngắn — mỗi savepoint là một subtransaction, nhiều quá có chi phí thật.

---

## 5. Xử lý lỗi Postgres

### Lỗi có mã, hãy dùng mã

```typescript
import type { DatabaseError } from 'pg'

export const PG_ERRORS = {
  UNIQUE_VIOLATION:      '23505',
  FOREIGN_KEY_VIOLATION: '23503',
  NOT_NULL_VIOLATION:    '23502',
  CHECK_VIOLATION:       '23514',
  EXCLUSION_VIOLATION:   '23P01',
  SERIALIZATION_FAILURE: '40001',
  DEADLOCK_DETECTED:     '40P01',
  LOCK_NOT_AVAILABLE:    '55P03',
  QUERY_CANCELED:        '57014',
} as const
```

### Map sang lỗi nghiệp vụ

Đây là chỗ việc **đặt tên constraint tường minh** (module [Khóa và ràng buộc](../2-data-modeling/04-constraints-and-keys.md) mục 9) trả cổ tức:

```typescript
function mapDbError(err: unknown): Error {
  const e = err as DatabaseError
  if (e.code !== PG_ERRORS.UNIQUE_VIOLATION) return err as Error

  switch (e.constraint) {
    case 'users_email_active_uniq':
      return new ConflictError('Email đã được sử dụng')
    case 'carts_one_active_per_user':
      return new ConflictError('Bạn đã có giỏ hàng đang hoạt động')
    case 'skus_one_default_per_product':
      return new ConflictError('Sản phẩm đã có SKU mặc định')
    default:
      return new ConflictError('Dữ liệu đã tồn tại')
  }
}
```

Nếu constraint tên là `users_email_key1`, `switch` này không viết được. Đây là lý do thực dụng để đặt tên tử tế — không phải thẩm mỹ.

### Ba nguyên tắc

**1. Đừng "check rồi insert" — hãy insert rồi bắt lỗi.**

```typescript
// ❌ Có race condition
if (await userExists(email)) throw new ConflictError('Email tồn tại')
await createUser(email)

// ✅ Nguyên tử
try {
  await createUser(email)
} catch (err) {
  throw mapDbError(err)
}
```

Cách thứ hai vừa đúng hơn (không race) vừa nhanh hơn (một query thay vì hai). Đây là mẫu **"ask forgiveness, not permission"** và nó là mẫu đúng khi DB đã có constraint.

**Nhưng cẩn thận khi nó nằm trong transaction.** Một lỗi bất kỳ làm transaction Postgres chuyển sang trạng thái *aborted*: mọi câu sau đó đều fail với `25P02 current transaction is aborted, commands ignored until end of transaction block`. Nên trong `withTransaction`, "bắt lỗi rồi làm tiếp" **không chạy** — bạn chỉ còn cách `ROLLBACK`. Nếu lỗi đó nghĩa là hủy cả transaction (thường là vậy), cứ để nó bay ra. Nếu muốn đi tiếp, có hai cách:

```typescript
// a. ON CONFLICT: không có lỗi nào xảy ra, transaction không bị abort
const { rowCount } = await tx.query(
  `INSERT INTO users (email) VALUES ($1)
   ON CONFLICT (lower(email)) WHERE deleted_at IS NULL DO NOTHING
   RETURNING id`,
  [email],
)
if (rowCount === 0) { /* email đã tồn tại — xử lý tiếp trong cùng transaction */ }

// b. Savepoint (mục 4): lỗi chỉ hủy phần trong savepoint
await withSavepoint(tx, () => createUser(tx, email)).catch((err) => { throw mapDbError(err) })
```

Chú ý cách (a) phải lặp lại **đúng** biểu thức và điều kiện của partial unique index (`lower(email)` + `WHERE deleted_at IS NULL`) thì Postgres mới nhận ra index để làm trọng tài.

**2. Không để lộ chi tiết DB ra API.**

```typescript
// ❌ Rò rỉ cấu trúc DB cho attacker
res.status(500).json({ error: err.message })
// → 'duplicate key value violates unique constraint "users_email_active_uniq"'

// ✅
logger.error({ code: err.code, constraint: err.constraint, detail: err.detail })
res.status(409).json({ error: 'Email đã được sử dụng' })
```

**3. Chỉ retry đúng error code** (module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 7). Retry một `CHECK_VIOLATION` là vô nghĩa — nó sẽ fail y hệt.

---

## 6. Chiến lược migrate feature theo feature

Nhắc lại khuyến nghị module [DDL và migration](../6-operations/01-ddl-and-migrations.md) mục 8, giờ cụ thể ở tầng code.

### Thứ tự và lý do

| Đợt | Feature | Vì sao ở đây |
| --- | --- | --- |
| 1 | `rbac`, `apiKey` | Ít dữ liệu, ít phụ thuộc, không phải hot path. **Rủi ro thấp nhất** — chỗ để mắc lỗi |
| 2 | `user`, `shop`, `keyToken` | Nền tảng, nhiều thứ phụ thuộc vào. Làm sớm để các đợt sau JOIN được |
| 3 | `product`, `sku`, `inventory` | Phức tạp nhất về schema (SPU/SKU, biến thể) |
| 4 | `discount` | Nhiều ràng buộc nghiệp vụ |
| 5 | `cart` | Phụ thuộc product + sku |
| 6 | `order` | Nhiều dữ liệu, quan hệ phức tạp, **rủi ro cao nhất** — làm cuối khi đã thạo |
| 7 | `comments` | Đã có kiến trúc tốt nhất, dễ nhất — nhưng để cuối vì không cấp bách |

### Vấn đề giai đoạn giữa: không JOIN được giữa hai DB

Khi `product` đã ở Postgres mà `order` còn ở Mongo, query "sản phẩm nào bán chạy" phải ghép ở tầng application. Ba cách sống với nó:

1. **Chấp nhận và ghép ở app** cho các query báo cáo (chậm hơn nhưng chạy được)
2. **Giữ một bảng chiếu (projection)** ở Postgres: `order_items_projection` được sync từ Mongo qua outbox/CDC
3. **Nhóm các feature phụ thuộc nhau vào cùng một đợt** — đây là lý do `product`+`sku`+`inventory` đi cùng nhau

Cách 3 là cách tốt nhất: **thiết kế các đợt theo ranh giới phụ thuộc**, để mỗi đợt tự chứa được các JOIN quan trọng của nó.

### Feature flag

```typescript
const DB_BACKEND = {
  rbac:     process.env.DB_RBAC     ?? 'mongo',
  product:  process.env.DB_PRODUCT  ?? 'mongo',
  order:    process.env.DB_ORDER    ?? 'mongo',
} as const
```

Cho phép: bật Postgres cho một feature ở staging, đo, rồi bật production; và **rollback trong 1 phút** bằng cách đổi env var.

Rollback nhanh là điều làm migration bớt đáng sợ. Nếu bạn không có đường lùi, mỗi lần deploy là một lần nín thở.

---

## 7. Testing

### Ba tầng

| Tầng | Test gì | Cần DB? |
| --- | --- | --- |
| Unit | Use-case với repository giả (in-memory) | ❌ |
| Integration | Repository với DB thật | ✅ |
| E2E | API endpoint đầy đủ | ✅ |

Repository interface (đã có ở `comments`) làm tầng unit khả thi: use-case test được với một implementation in-memory, nhanh và không cần Docker.

### Integration test — Testcontainers

```typescript
import { PostgreSqlContainer } from '@testcontainers/postgresql'

let container: StartedPostgreSqlContainer
let pool: Pool

beforeAll(async () => {
  container = await new PostgreSqlContainer('postgres:18').start()
  pool = new Pool({ connectionString: container.getConnectionUri() })
  await runMigrations(pool)
}, 60_000)

afterAll(async () => {
  await pool.end()
  await container.stop()
})
```

### Cô lập test — dùng transaction rollback

Cách nhanh nhất và sạch nhất:

```typescript
beforeEach(async () => {
  client = await pool.connect()
  await client.query('BEGIN')
})

afterEach(async () => {
  await client.query('ROLLBACK')    // ⭐ dữ liệu test biến mất, không cần dọn
  client.release()
})
```

Mỗi test chạy trong transaction rồi rollback → không test nào ảnh hưởng test khác, và **không cần `TRUNCATE`** (nhanh hơn nhiều).

**Điều kiện để cách này chạy:** code được test phải dùng **chính `client` đó** — tức là repository nhận `client` qua tham số (cách 1 ở mục 4). Nó hợp với **integration test cho repository**.

**Nó không chạy với use-case tự gọi `withTransaction(pool, ...)`.** Use-case lấy một connection **khác** từ pool, mở transaction riêng và `COMMIT` thật — dữ liệu ghi xuống DB, không nằm trong transaction của test, và `ROLLBACK` ở `afterEach` không xóa được gì. Test sau thấy rác của test trước. Đây đúng là trường hợp của test checkout và test concurrency bên dưới (100 request đồng thời nghĩa là nhiều connection, nhiều transaction độc lập).

Với những test đó, cô lập theo cách khác:

| Cách | Làm thế nào | Khi nào |
| --- | --- | --- |
| `TRUNCATE` giữa các test | `TRUNCATE orders, order_items, inventories ... RESTART IDENTITY CASCADE` trong `beforeEach` | Đơn giản nhất. Test phải chạy tuần tự trên cùng DB |
| Database riêng cho mỗi worker, clone từ template | Chạy migration một lần vào `app_template`, rồi mỗi worker/file test: `CREATE DATABASE test_w1 TEMPLATE app_template` (vài chục ms) | Muốn chạy test song song mà không giẫm chân nhau. Template không được có connection nào đang mở lúc clone |

Cũng không test được `COMMIT`-time behavior (deferred constraint, trigger chạy lúc commit) bằng transaction rollback — lý do thêm để có ít nhất vài test dùng `TRUNCATE`/template.

### Test concurrency

Module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) nói nhiều về race condition. **Chúng phải có test**, vì đây là loại bug không lộ ra khi test tuần tự:

```typescript
it('không bán quá tồn kho khi 100 request đồng thời', async () => {
  await setStock(skuId, 10)

  const results = await Promise.allSettled(
    Array.from({ length: 100 }, () => checkoutUseCase.execute({ userId: randomUser(), skuId, qty: 1 })),
  )

  const ok = results.filter(r => r.status === 'fulfilled')
  expect(ok).toHaveLength(10)                       // đúng 10 đơn

  const inv = await getInventory(skuId)
  expect(inv.stock_reserved).toBe(10)               // không phải 11
})
```

> Test này là test **giá trị nhất** trong toàn bộ test suite của bạn. Nó bảo vệ đúng cái bug đắt nhất. Viết nó, và chạy nó trong CI.

---

## 8. Bài tập

### Bài 1 — Dựng hạ tầng DB

- [ ] `src/dbs/postgres.ts` với pool cấu hình đúng (module [Vận hành và tuning](../6-operations/02-ops-and-tuning.md) mục 1)
- [ ] `withTransaction` helper có `isolationLevel`
- [ ] `withRetry` với backoff + jitter (module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 7)
- [ ] `mapDbError` với các mã lỗi và constraint của bạn
- [ ] Graceful shutdown: `pool.end()` khi nhận SIGTERM
- [ ] Health check: `SELECT 1` với timeout ngắn — và **tách** liveness/readiness

<details><summary>Đáp án</summary>

Dùng một Pool cấp tiến trình. `withTransaction` lấy client, BEGIN ở isolation level nằm trong allowlist, chạy callback, COMMIT hoặc ROLLBACK rồi release trong finally. Mọi query trong transaction dùng cùng client. Đặt retry ngoài để mỗi lần dùng transaction mới. Ánh xạ lỗi theo SQLSTATE và tên constraint, chẳng hạn `23505` cho xung đột unique và `40001` cho retry. Readiness dùng query có timeout, còn liveness kiểm tra tiến trình. Khi nhận SIGTERM, ngừng nhận request mới, đợi request đang chạy và đóng pool.

</details>

### Bài 2 — Migrate feature `rbac` (đợt 1)

Làm đầy đủ theo clean architecture:
- [ ] Trích interface `IRoleRepository`, `IResourceRepository`
- [ ] Viết implementation Postgres
- [ ] Viết implementation in-memory (cho unit test)
- [ ] Feature flag chọn implementation
- [ ] Integration test với Testcontainers
- [ ] So sánh kết quả Mongo vs Postgres trên cùng dữ liệu (script đối chiếu)

Bước cuối là bước quan trọng nhất và hay bị bỏ: **chứng minh** implementation mới trả cùng kết quả, đừng chỉ tin.

<details><summary>Đáp án</summary>

Dùng cùng một contract test cho bản in-memory và bản Postgres, với fixture role, resource và grants giống nhau. Nạp cùng fixture vào Mongo, quy đổi ID cũ bằng bảng mapping và so tập role/grant đã chuẩn hóa, gồm cả chủ thể không có quyền. Giá trị mặc định, thứ tự nếu public API cam kết và lỗi nghiệp vụ phải khớp. Chỉ bật cờ sau khi các trường hợp chính khớp và có thể quay về implementation cũ.

</details>

### Bài 3 — Repository `product` với query thật

Cài `ProductPgRepository` với:
- [ ] `searchProducts` — full-text (module [JSONB và full-text](../8-specialized/01-jsonb-and-fulltext.md)) + filter + **keyset** pagination (module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md))
- [ ] `findBySlug` — trả cấu trúc lồng bằng `json_agg` (module [Mẫu truy vấn nâng cao](../1-sql-foundations/09-advanced-query-patterns.md) mục 10)
- [ ] `findByShop` — dùng đúng index đã thiết kế (module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) mục 8)
- [ ] Map `numeric` → `Decimal`, `snake_case` → `camelCase`

Rồi bật log SQL và **đếm số query** cho mỗi endpoint. Có N+1 không?

<details><summary>Đáp án</summary>

Giữ mọi bộ lọc và cursor trong query tham số hóa. Query list trả một dòng mỗi product bằng EXISTS để lọc theo SKU, và khớp thứ tự với index phân trang. Query slug dùng các aggregate riêng cho các mảng con để tránh fan-out. Repository chuyển chuỗi numeric sang Decimal và ánh xạ tên trường một chỗ. Bật log và so số query khi số sản phẩm tăng từ 1 lên 20. Số query tăng theo số sản phẩm là dấu hiệu N+1.

</details>

### Bài 4 — Checkout use-case (bài lớn nhất)

Cài đủ luồng module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 10:
- [ ] `withRetry(withTransaction(...))` đúng thứ tự lồng
- [ ] Idempotency key
- [ ] Mọi method ghi của repository nhận `TxClient` (thử truyền `pool` — phải lỗi compile)
- [ ] Lock theo thứ tự `ORDER BY sku_id`
- [ ] Atomic UPDATE cho tồn kho
- [ ] Reservation với TTL
- [ ] Outbox event
- [ ] Map lỗi sang HTTP status đúng (409 hết hàng, 422 mã không hợp lệ...)

Test bắt buộc:
- [ ] 100 request đồng thời, stock = 10 → đúng 10 thành công
- [ ] Cùng idempotency key gửi 2 lần → 1 đơn
- [ ] Một SKU hết hàng → **toàn bộ** rollback, các SKU khác hoàn nguyên
- [ ] Kafka down → đơn vẫn tạo, event nằm trong outbox

<details><summary>Đáp án</summary>

Kiểm tra idempotency key trong phạm vi khách, khóa tồn theo thứ tự SKU và giữ hàng bằng UPDATE có điều kiện. Sau đó ghi reservation, đơn và outbox. Toàn bộ dùng TxClient cùng transaction. Nếu gặp lỗi, rollback transaction. Retry `40001` và `40P01` ở ngoài. Cùng key và payload trả lại đơn đã commit. Cùng key nhưng khác payload thì báo xung đột. Test tải phải kiểm tra cả số đơn, tồn và outbox đã commit. Khi Kafka tắt, sự kiện còn trong outbox để gửi sau.

</details>

### Bài 5 — So sánh công cụ bằng tay

Viết **cùng một** query (`searchProducts` với filter + phân trang) bằng ba cách: `pg` thuần, Kysely, Prisma.

So sánh:
- Số dòng code
- SQL sinh ra (bật log — với Prisma dùng `log: ['query']`)
- Type safety (thử cố tình gõ sai tên cột — cái nào bắt được lúc compile?)
- Query nào bạn **không** viết được mà không dùng raw SQL?

Rồi chọn một và **ghi lý do vào file ADR**. Đây là quyết định bạn nên ghi lại — người sau sẽ hỏi.

<details><summary>Đáp án</summary>

Cố định cùng contract lọc, khóa phụ `id`, thứ tự và kích thước trang trước khi viết ba phiên bản. Mỗi bản phải trả cùng dữ liệu trên fixture có hàng trùng thời điểm. `pg` dùng SQL tham số hóa và cần type mapping chủ động. Kysely kiểm tra tên cột theo kiểu schema khi dùng API builder. Prisma kiểm tra trường model qua client đã sinh. Với raw SQL, kiểm tra type/name vẫn phụ thuộc cách gọi và các công cụ bổ sung. Đánh giá bằng SQL thực sinh, lỗi cố tình, plan và chi phí bảo trì của nhóm.

</details>

### Bài 6 — Script đối chiếu Mongo vs Postgres

Viết script đọc **cả hai** DB và so sánh:
```
=== ĐỐI CHIẾU: products ===
Mongo:    12.043 documents
Postgres: 12.043 rows          ✅
Lệch field:
  ⚠️  3 sản phẩm khác price (làm tròn Decimal128 → numeric)
  ⚠️  1 sản phẩm thiếu ở Postgres: <ObjectId> (shop_id không tồn tại)
```

Script này là cách duy nhất để **tự tin** rằng migration đúng. Nó cũng là thứ bạn cho người review xem khi đề xuất cutover.

<details><summary>Đáp án</summary>

Đối chiếu theo ID nguồn ổn định. Đọc từng lô có thứ tự từ mỗi DB, chuẩn hóa ngày về cùng độ chính xác và múi giờ, so tiền dưới dạng decimal, và xử lý NULL/lỗ hổng theo quy tắc đã chốt. Báo thiếu ở mỗi phía, khác giá trị và tổng số hàng riêng. Dùng snapshot hoặc cùng mốc cutover để tránh báo sai vì ghi đồng thời. Kiểm thử bằng một sản phẩm thiếu và một chênh lệch giá đã cài sẵn.

</details>

### Tiêu chí tự đánh giá

- [ ] Giải thích được vì sao `pg` trả `numeric` là string, và vì sao `parseFloat` là sai
- [ ] Nêu được 3 lý do cụ thể chọn công cụ bạn đã chọn cho dự án này
- [ ] Giải thích được vì sao truyền `client` tường minh tốt hơn `AsyncLocalStorage`, và vì sao cần `TxClient` thay vì `Queryable` cho method ghi
- [ ] Biết `= ANY($1)` thay vì `IN ($1)` cho mảng
- [ ] Biết cách xử lý `ORDER BY` động an toàn (allowlist)
- [ ] Map được error code Postgres sang lỗi nghiệp vụ, và biết vì sao tên constraint quan trọng
- [ ] Giải thích được vì sao "insert rồi bắt lỗi" tốt hơn "check rồi insert"
- [ ] Biết cô lập integration test bằng transaction rollback, và vì sao nó không dùng được cho use-case tự mở transaction
- [ ] **Đã viết được test concurrency chứng minh không oversell**

---

**Tiếp theo:** [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md): hệ thống đã **đúng**, giờ làm nó **nhanh**.

# 02 — Kiến trúc tầng dữ liệu: ORM, repository, unit of work và CQRS

> **Thứ Hai, 9 giờ sáng, hai ticket cùng lúc.**
>
> Ticket 1: *"Khách đặt hàng lỗi 500, nhưng giỏ hàng của họ đã trống trơn."* Bạn mở [`OrderService.createOrder`](../../../src/features/order/service/index.ts) và thấy chính code của dự án đã thú nhận từ trước:
>
> ```typescript
> // 6. Clear cart after successful order placement
> //    Note: clearCart currently does not accept a session
> //    → For more safety, refactor clearCart to accept a session
> await CartService.removeProductsFromCart({ userId, productIds })
> ```
>
> Tồn kho và đơn nằm trong transaction. Giỏ hàng thì **không**. Commit fail sau bước 6 là giỏ đã mất mà đơn không có.
>
> Ticket 2: *"Trang danh sách đơn của shop mất gần nửa giây."* Log cho thấy mỗi lần tải trang có **21 câu SQL**, câu nào cũng nhanh.
>
> Hai ticket, không ticket nào là "lỗi SQL". Cả hai là lỗi **kiến trúc tầng dữ liệu**: ai mở transaction, ai được dùng connection nào, và một dòng code trông như đọc thuộc tính thực ra bắn bao nhiêu câu query.

**Điều kiện:** xong [Tích hợp Node.js](./01-nodejs-integration.md) (pool, `TxClient`, `withTransaction`) · [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) (đặc biệt mục outbox) · [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) · [DB thực hành](../labs/01-setup.md) đang chạy

**Thời lượng:** ~1 tuần

**Sau bài này bạn làm được:**

- Nhìn một đoạn code ORM và **đoán trước** nó bắn bao nhiêu câu SQL, rồi chứng minh bằng bộ đếm query.
- Kể tên ba chỗ ORM "nói dối" về kiểu dữ liệu (`bigint`, `numeric`, JSON) và chặn chúng ở đúng một chỗ.
- Chỉ ra một bước "lọt ra ngoài transaction" chỉ bằng cách đọc chữ ký hàm, như ticket 1 ở trên.
- Thiết kế repository nói bằng ngôn ngữ nghiệp vụ, không phải bản sao của ORM.
- Leo thang CQRS từng bậc: query service → materialized view → projection bất đồng bộ, và biết **dừng ở bậc nào**.

---

## Mục lục

1. [Overview — ba câu hỏi mọi tầng dữ liệu phải trả lời](#1-overview--ba-câu-hỏi-mọi-tầng-dữ-liệu-phải-trả-lời)
2. [Mental model — phiên dịch viên, quầy giao dịch, phong bì niêm phong](#2-mental-model--phiên-dịch-viên-quầy-giao-dịch-phong-bì-niêm-phong)
3. [Cùng một bài toán, bốn công cụ, bao nhiêu câu SQL?](#3-cùng-một-bài-toán-bốn-công-cụ-bao-nhiêu-câu-sql)
4. [N+1 — con bug lịch sự nhất](#4-n1--con-bug-lịch-sự-nhất)
5. [Kiểu dữ liệu — chỗ ORM nói dối nhỏ nhẹ](#5-kiểu-dữ-liệu--chỗ-orm-nói-dối-nhỏ-nhẹ)
6. [Transaction propagation — ORM không biết bạn quên](#6-transaction-propagation--orm-không-biết-bạn-quên)
7. [Migration — ai giữ chìa khóa schema?](#7-migration--ai-giữ-chìa-khóa-schema)
8. [Khi nào thoát ra SQL thô](#8-khi-nào-thoát-ra-sql-thô)
9. [Repository — hợp đồng nói bằng ngôn ngữ nghiệp vụ](#9-repository--hợp-đồng-nói-bằng-ngôn-ngữ-nghiệp-vụ)
10. [Unit of work — ai mở phong bì thì người đó dán](#10-unit-of-work--ai-mở-phong-bì-thì-người-đó-dán)
11. [Domain model và persistence model](#11-domain-model-và-persistence-model)
12. [CQRS — cái thang bốn bậc](#12-cqrs--cái-thang-bốn-bậc)
13. [Trade-offs](#13-trade-offs)
14. [Bài tập](#14-bài-tập)
15. [Tự đánh giá](#15-tự-đánh-giá)

> **Chuẩn bị chung.** Mọi đoạn Node trong bài chạy trong một **project tạm ngoài repo**, đừng cài gì vào dự án:
>
> ```bash
> mkdir -p /tmp/arch-lab && cd /tmp/arch-lab && npm init -y && npm i pg kysely drizzle-orm typeorm reflect-metadata
> ```
>
> Số liệu trong bài đo trên PostgreSQL 18.6, `pg` 8.23.1, Kysely 0.29.9, Drizzle ORM 0.45.4, TypeORM 1.1.3, với DB thực hành vừa `reset.sh`. Phiên bản khác có thể sinh SQL hơi khác, nhưng **số câu query** và **kiểu trả về** là thứ bạn cần đối chiếu.

---

## 1. Overview — ba câu hỏi mọi tầng dữ liệu phải trả lời

Tầng dữ liệu (data access layer) là mọi đoạn code nằm giữa "nghiệp vụ muốn gì" và "PostgreSQL chạy câu gì". Nghe như chuyện chọn thư viện. Thực ra nó là chuyện **biên giới**, và biên giới nào cũng phải trả lời ba câu hỏi:

| Câu hỏi | Trả lời sai thì | Ví dụ trong bài |
| --- | --- | --- |
| **Câu SQL nào chạy, và bao nhiêu câu?** | Trang chậm dù câu nào cũng "nhanh" | 21 câu cho 20 đơn hàng (mục 3, 4) |
| **Những bước nào chung một transaction?** | Dữ liệu lệch, không ai báo lỗi | Giỏ hàng xóa ngoài transaction (ticket 1, mục 6, 10) |
| **Ai được phép đọc dữ liệu cũ, cũ bao lâu?** | Dashboard sai, hoặc checkout chậm vì gánh báo cáo | Materialized view, projection (mục 12) |

ORM, query builder hay SQL tay chỉ là cách bạn **gõ**. Kiến trúc là thứ quyết định bạn **không thể gõ sai** cái gì.

> **Câu chốt của module:** Thư viện quyết định bạn viết gì. Kiến trúc quyết định bạn không thể viết sai gì.

Module này đi hai nửa. Nửa đầu (mục 3–8) mổ xẻ công cụ: ORM giúp gì, giấu gì, và giấu ở đâu. Nửa sau (mục 9–12) dựng kiến trúc quanh công cụ đó để những thứ bị giấu không cắn được bạn.

---

## 2. Mental model — phiên dịch viên, quầy giao dịch, phong bì niêm phong

Bốn hình ảnh, mỗi hình một khái niệm. Giữ chúng trong đầu suốt bài.

**ORM là phiên dịch viên.** Bạn nói tiếng TypeScript, PostgreSQL nói tiếng SQL. Phiên dịch giỏi giúp bạn nói chuyện trôi chảy. Nhưng phiên dịch có thói quen riêng: có người hỏi lại 20 lần cho chắc (N+1), có người dịch "một trăm nghìn đồng" thành "100000" và bỏ mất hai số lẻ (kiểu `numeric`). Bạn không cần đuổi phiên dịch, bạn cần **thỉnh thoảng nghe lén** họ dịch gì. Đó là bật log SQL.

**Repository là quầy giao dịch ngân hàng.** Bạn nói "rút 2 triệu", nhân viên lo phần còn lại. Bạn không được vào kho tiền tự lấy. Quầy giao dịch tốt nói ngôn ngữ của **khách** ("rút", "chuyển", "khóa thẻ"), không phải ngôn ngữ của kho ("mở két số 3, đếm 40 tờ").

**Unit of work là phong bì niêm phong.** Mọi giấy tờ của một giao dịch bỏ vào cùng một phong bì. Hoặc cả phong bì được gửi đi, hoặc cả phong bì bị hủy. Tờ nào bị gửi riêng bằng đường khác (như giỏ hàng ở ticket 1) thì phong bì có niêm phong đẹp đến đâu cũng vô nghĩa.

**Read model là bảng điểm dán ngoài cửa lớp.** Sổ điểm gốc nằm trong phòng giáo vụ, chỉ một người được sửa. Bảng điểm ngoài cửa là bản sao, cập nhật mỗi chiều, ai đi ngang cũng đọc được ngay mà không phải xếp hàng vào phòng. Nó có thể cũ vài tiếng, và **ai cũng biết điều đó**.

| Hình ảnh | Khái niệm | Câu hỏi nó trả lời |
| --- | --- | --- |
| Phiên dịch viên | ORM / query builder | Code của tôi thành SQL gì? |
| Quầy giao dịch | Repository | Nghiệp vụ được phép yêu cầu dữ liệu bằng những câu nào? |
| Phong bì niêm phong | Unit of work (`withTransaction`) | Những thay đổi nào sống chết cùng nhau? |
| Bảng điểm ngoài cửa | Read model (query service, materialized view, projection) | Ai được đọc bản sao, cũ tối đa bao lâu? |

Bức tranh tổng thể khi dự án chuyển sang PostgreSQL:

```
  HTTP ─► Controller ─► Use-case (OrderService.createOrder)
                           │
                           ├─ withTransaction(pool, tx => …)      ← phong bì: MỞ và DÁN ở đây, không ở đâu khác
                           │     ├─ inventoryRepo.reserve(tx, …)   ← quầy giao dịch, nhận đúng phong bì
                           │     ├─ orderRepo.create(tx, …)
                           │     ├─ cartRepo.removeItems(tx, …)    ← ticket 1 được sửa ở đây
                           │     └─ outbox.enqueue(tx, …)
                           │
  HTTP ─► Controller ─► OrderQueryService.listForShop(pool, …)     ← đường đọc: SQL thẳng ra DTO, không qua aggregate
                           │
                           └─ shop_daily_revenue (materialized view) / shop_sales_projection
```

---

## 3. Cùng một bài toán, bốn công cụ, bao nhiêu câu SQL?

Module [Tích hợp Node.js](./01-nodejs-integration.md#1-chọn-công-cụ-pg-vs-kysely-vs-drizzle-vs-prisma-vs-typeorm) đã so ưu nhược từng công cụ. Ở đây ta làm việc mà bảng so sánh không làm được: **cho bốn công cụ cùng giải một bài, rồi đếm**.

Bài toán: *"Trang quản lý của shop 2: 20 đơn mới nhất, mỗi đơn kèm danh sách item."* Đây đúng là endpoint của ticket 2.

Trước khi đo, hãy hiểu cái thang trừu tượng:

| Bậc | Bạn viết | Ai quyết định SQL | Thoát hiểm khi cần SQL đặc biệt |
| --- | --- | --- | --- |
| SQL tay (`pg`) | Chuỗi SQL | Bạn, 100% | Không cần thoát, bạn đã ở dưới đáy |
| Query builder (Kysely) | Chuỗi method, ánh xạ gần 1:1 sang SQL | Bạn, qua cú pháp TypeScript | `sql\`...\`` template |
| ORM nhẹ (Drizzle) | Schema TS + query API hoặc relational API | Bạn ở API thường, thư viện ở relational API | `sql\`...\`` template |
| ORM đầy đủ (TypeORM, Prisma) | Entity + quan hệ + method `find` | Thư viện | `query()` / `$queryRaw` |

Càng lên cao, bạn viết càng ít, và **càng ít thấy** chuyện gì xảy ra. Không bậc nào "đúng". Câu hỏi là bạn có nghe lén được phiên dịch hay không.

**⏸️ THỰC HÀNH 3.1** — gắn máy nghe lén. Tạo file `counter.mjs` trong `/tmp/arch-lab`. Nó vá `pg.Client.prototype.query`, nên đếm được **mọi** câu SQL từ mọi thư viện dùng driver `pg` (Kysely, Drizzle, TypeORM đều dùng):

```javascript
// counter.mjs
import pg from 'pg'
export const log = { n: 0, sql: [], on: false }
const orig = pg.Client.prototype.query
pg.Client.prototype.query = function (q, ...rest) {
  if (log.on) { log.n++; log.sql.push(typeof q === 'string' ? q : q.text) }
  return orig.call(this, q, ...rest)
}
export function reset() { log.n = 0; log.sql = []; log.on = true }
export const URL = 'postgresql://lab:lab@127.0.0.1:5433/lab'
```

Rồi viết bài toán bằng `pg` theo hai cách: cách "ngây thơ" mà ai mới chuyển từ Mongoose cũng viết, và cách một câu.

```javascript
// n1-pg.mjs
import { log, reset, URL } from './counter.mjs'
import pg from 'pg'
const pool = new pg.Pool({ connectionString: URL })

reset()   // Cách 1: lấy đơn, rồi lặp lấy item cho từng đơn
const { rows: orders } = await pool.query(
  'SELECT id FROM orders WHERE shop_id = $1 ORDER BY placed_at DESC, id DESC LIMIT 20', [2])
for (const o of orders) {
  await pool.query('SELECT count(*) AS n FROM order_items WHERE order_id = $1', [o.id])
}
console.log('ngây thơ:', orders.length, 'đơn,', log.n, 'câu SQL')

reset()   // Cách 2: một câu
const { rows } = await pool.query(`
  SELECT o.id, o.order_number, count(oi.id)::int AS item_count
  FROM orders o LEFT JOIN order_items oi ON oi.order_id = o.id
  WHERE o.shop_id = $1
  GROUP BY o.id ORDER BY o.placed_at DESC, o.id DESC LIMIT 20`, [2])
console.log('một câu:', rows.length, 'đơn,', log.n, 'câu SQL', rows[0])
await pool.end()
```

**Đoán trước:** cách 1 bao nhiêu câu?

→ **Phải thấy:** `ngây thơ: 20 đơn, 21 câu SQL` và `một câu: 20 đơn, 1 câu SQL { id: '135343', order_number: 'ORD-00135343', item_count: 4 }`. · **Ý nghĩa:** 1 câu lấy danh sách + N câu lấy chi tiết = **N+1**. Để ý luôn `id: '135343'` là **chuỗi**, không phải số. Mục 5 sẽ quay lại chuyện này.

Giờ cho cả bốn công cụ cùng làm bài này. Bảng dưới là số đếm thật bằng `counter.mjs` (mã TypeORM ở mục 4; với Kysely và Drizzle, chỉ cần đổi một lời gọi `jsonArrayFrom` hoặc `with`):

| Cách viết | Số câu SQL | SQL thực sự chạy |
| --- | :---: | --- |
| `pg`, vòng lặp | **21** | 1 câu `orders` + 20 câu `order_items WHERE order_id = $1` |
| `pg`, JOIN + GROUP BY | **1** | Đúng câu bạn viết |
| Kysely, `jsonArrayFrom` | **1** | Subquery `coalesce(json_agg(agg), '[]')` trong `SELECT` |
| Drizzle, `db.query.orders.findMany({ with: { items } })` | **1** | `left join lateral (select coalesce(json_agg(json_build_array(...)), '[]'::json) ...)` |
| TypeORM, quan hệ `lazy: true`, `await order.items` trong vòng lặp | **21** | Giống hệt `pg` vòng lặp |
| TypeORM, `find({ relations: { items: true }, take: 20 })` | **2** | 1 câu `SELECT DISTINCT` lấy 20 id, 1 câu JOIN lấy đơn + item |

Hai dòng 21 nằm ở hai đầu cái thang: SQL tay viết vụng và ORM đầy đủ dùng lazy load. **N+1 không phải lỗi của ORM. Nó là lỗi của việc không đếm.**

Còn thời gian? Trên máy kiểm chứng (Node và PostgreSQL cùng máy, round-trip dưới 1ms), sau khi có hai index `order_items(order_id)` và `orders(shop_id, placed_at DESC, id DESC)`, bỏ lần chạy đầu cho ấm cache:

| Cách viết | Thời gian mỗi lần |
| --- | --- |
| Vòng lặp 21 câu | 10–13 ms |
| JOIN + GROUP BY rồi mới LIMIT | 5–8 ms |
| Kysely `jsonArrayFrom` / Drizzle `with` (subquery tương quan + `json_agg`) | 2–3 ms |
| `pg`, subquery tương quan đếm item (không gom JSON) | ~1 ms |

Chênh 5–10 lần ngay trên localhost, dù không câu nào trong vòng lặp chậm. Đặt DB sang máy khác với round-trip 1ms, vòng lặp tự cộng thêm ~20ms. Ticket 2 ("câu nào cũng nhanh mà trang vẫn chậm") chính là thế này.

> ⚠️ DB thực hành **cố tình thiếu** index `order_items(order_id)`. Nếu bạn chưa tạo nó ở [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md), mỗi câu lẻ trong vòng lặp phải quét 750.000 item: đo trên máy kiểm chứng, vòng lặp mất ~420–470 ms, còn dạng subquery tương quan thì tệ hơn nữa (~630–740 ms) vì nó cũng tra theo `order_id`. Bài học phụ: **đổi sang một câu không thay được index**. Đếm câu trước, rồi `EXPLAIN` câu còn lại.

---

## 4. N+1 — con bug lịch sự nhất

N+1 lịch sự vì nó không bao giờ báo lỗi, không bao giờ làm sai dữ liệu, và chạy rất nhanh trên máy dev có 3 đơn hàng. Nó chỉ lộ mặt khi shop có 20 đơn trên một trang, và DB nằm ở một máy khác.

### Lazy load: dấu `await` vô hại nhất thế giới

ORM đầy đủ có tính năng **lazy loading**: quan hệ chỉ được tải khi bạn chạm vào. Với TypeORM, quan hệ khai `lazy: true` trở thành một `Promise`:

```javascript
// typeorm-lazy.mjs (rút gọn; đã chạy thật với TypeORM 1.1.3)
const Order = new EntitySchema({
  name: 'Order', tableName: 'orders',
  columns: { id: { type: 'bigint', primary: true }, shop_id: { type: 'bigint' },
             total_amount: { type: 'numeric' }, placed_at: { type: 'timestamptz' } },
  relations: { items: { type: 'one-to-many', target: 'OrderItem', inverseSide: 'order', lazy: true } },
})
// ... OrderItem có quan hệ many-to-one 'order' qua joinColumn order_id

const orders = await repo.find({ where: { shop_id: '2' }, order: { placed_at: 'DESC', id: 'DESC' }, take: 20 })
let total = 0
for (const o of orders) {
  const items = await o.items       // ← trông như đọc thuộc tính
  total += items.length
}
```

→ Đo thật: **20 đơn, 80 item, 21 câu SQL**. Câu thứ hai trở đi có dạng `... FROM "order_items" "items" WHERE "items"."order_id" IN ($1)`: một `IN` với **đúng một** phần tử. ORM biết dùng `IN`, nó chỉ không biết bạn sắp hỏi thêm 19 lần nữa.

Đổi sang `relations: { items: true }` thì còn **2 câu**. Câu đầu là `SELECT DISTINCT "distinctAlias"."Order_id" ...` để lấy đúng 20 id đơn (vì `LIMIT 20` trên một JOIN sẽ cắt theo **hàng item**, không theo đơn), câu sau JOIN đơn với item theo 20 id đó. ORM làm đúng, chỉ cần bạn **nói trước**.

> **Luật của lazy load:** dữ liệu nào bạn biết chắc sẽ dùng thì nói trước. Lazy load chỉ hợp lý cho thứ **có thể** không dùng tới.

### Hôm nay trong repo: N+1 đã có sẵn, chỉ là trên Mongo

Mở [`CheckoutService.checkoutReview`](../../../src/features/checkout/service/index.ts):

```typescript
for (const shopOrder of shop_order_ids) {
  for (const item of item_products) {
    const product = await ProductRepository.getProductPublishedById(item.productId, [...])
    // ...
  }
}
```

Một giỏ 3 shop × 4 sản phẩm là **12 lần** gọi MongoDB tuần tự, mỗi lần một round-trip. Còn `createOrder` gọi `checkoutReview` **lần nữa** để kiểm giá, nên mỗi lần đặt hàng trả phí đó hai lần. Đây chính là N+1, chỉ không có chữ "SQL" trong tên.

Còn feature `comments` thì làm đúng: [`MongoCommentRepository.findComments`](../../../src/features/comments/infrastructure/repositories/comment.repository.ts) dùng `.populate('userId', ...)`. Mongoose gom mọi `userId` của trang rồi chạy **một** truy vấn `$in` cho mỗi path được populate, không phải một truy vấn cho mỗi comment.

Khi chuyển sang PostgreSQL, bản đúng của `checkoutReview` là **một** câu với mảng (bẫy 5 ở [Tích hợp Node.js](./01-nodejs-integration.md#bẫy-5--mảng-cần--any1-không-phải-in-1)):

```sql
-- $1 = mảng sku_id gom từ cả giỏ, ví dụ '{5,17,42}'
SELECT s.id AS sku_id, s.price, p.shop_id, p.status
FROM skus s JOIN products p ON p.id = s.product_id
WHERE s.id = ANY($1::bigint[]);
```

Ứng dụng nhận về một `Map<skuId, row>` rồi kiểm từng item trong bộ nhớ. 12 round-trip thành 1.

### Bắt N+1 trước khi production bắt bạn

Ba lưới, từ rẻ đến đắt:

1. **Test đếm query.** Dùng đúng `counter.mjs` ở trên trong integration test: `expect(log.n).toBeLessThanOrEqual(3)` cho endpoint danh sách. Thêm một đơn vào fixture, số câu **không được tăng**. Đây là test N+1 hiệu quả nhất, vì nó kiểm **hình dạng** chứ không kiểm thời gian.
2. **Log SQL ở môi trường dev.** Kysely có option `log`, Drizzle có `logger: true`, TypeORM có `logging: ['query']`, Prisma có `log: ['query']`. Một trang bắn ra 21 dòng log giống nhau là thấy ngay.
3. **`pg_stat_statements` ở production.** Một câu có `calls` gấp hàng chục lần số request của endpoint là ứng viên N+1 (xem [Điều tra query chậm và đo workload](../5-performance/02-measuring-workloads.md)).

> **Câu dễ nhớ:** N+1 không làm chậm một câu nào. Nó làm chậm **cuộc trò chuyện**.

---

## 5. Kiểu dữ liệu — chỗ ORM nói dối nhỏ nhẹ

Module [Tích hợp Node.js](./01-nodejs-integration.md#2-bảy-cái-bẫy-khi-map-kiểu-dữ-liệu) đã liệt kê bẫy kiểu ở tầng `pg`. Ở đây ta hỏi câu khó hơn: **khi thêm một tầng ORM lên trên, các bẫy đó đi đâu?** Câu trả lời ngắn: chúng không biến mất, chúng **đổi chỗ trốn**.

**⏸️ THỰC HÀNH 5.1** — chạy và nhìn từng kiểu:

```javascript
// types.mjs
import pg from 'pg'
import { URL } from './counter.mjs'
const pool = new pg.Pool({ connectionString: URL })
const { rows } = await pool.query(`
  SELECT o.id, o.total_amount, count(*) AS n_items, sum(oi.quantity) AS qty,
         avg(oi.unit_price) AS avg_price, o.placed_at
  FROM orders o JOIN order_items oi ON oi.order_id = o.id
  WHERE o.id = 1 GROUP BY o.id`)
for (const [k, v] of Object.entries(rows[0])) console.log(k, typeof v, JSON.stringify(v))
console.log('total + 1000 =', rows[0].total_amount + 1000)
await pool.end()
```

**Đoán trước:** `sum(oi.quantity)` cộng các `integer`, vậy nó về JS là gì?

→ **Phải thấy:**

```
id string "1"
total_amount string "23080000.00"
n_items string "2"
qty string "5"
avg_price string "4532000.000000000000"
placed_at object "2025-03-07T12:00:00.000Z"
total + 1000 = 23080000.001000
```

· **Ý nghĩa:** `sum(integer)` trả `bigint`, nên `qty` cũng là chuỗi. Trong 6 cột chỉ `placed_at` không phải chuỗi. Và `+ 1000` không cộng mà **nối chuỗi**: một đơn 23 triệu thành 23 tỷ.

Bảng kiểu thật mà các công cụ trả về cho **cùng** bảng `orders`:

| Cột PostgreSQL | `pg` | Kysely | Drizzle | TypeORM | Prisma |
| --- | --- | --- | --- | --- | --- |
| `id bigint` | `'135343'` chuỗi | chuỗi (driver `pg`) | `number` nếu khai `mode: 'number'` | chuỗi | `bigint` của JS |
| `total_amount numeric(12,2)` | `'11474000.00'` | chuỗi | `'11474000.00'` | chuỗi | đối tượng `Decimal` |
| `numeric` đi qua `json_agg` | số JS | số JS | `'1778000'` (mất `.00`) | — | — |
| `placed_at timestamptz` | `Date` | `Date` | `Date` | `Date` | `Date` |

Cột Prisma lấy theo tài liệu Prisma, **không chạy** trong bài này (Prisma cần bước sinh client, nằm ngoài phạm vi project tạm). Các cột còn lại là kết quả chạy thật.

Ba chỗ trốn đáng sợ nhất:

**1. `bigint` thành chuỗi, và phép so sánh `===` âm thầm sai.** Hôm nay [`OrderService.getOrderDetail`](../../../src/features/order/service/index.ts) kiểm quyền bằng `order.order_userId.toString() !== userId`: cả hai vế đều là chuỗi nên đúng. Chuyển sang PostgreSQL, `order.customer_id` là `'1'`. Nếu ở đâu đó `userId` đã thành `number` (ví dụ đọc từ JWT rồi `Number()`), thì `'1' !== 1` luôn là `true` và **mọi khách đều bị từ chối xem đơn của chính mình**. Ngược lại còn tệ hơn: một phép so sánh `==` lỏng lẻo ở chỗ khác sẽ cho qua.

Drizzle cho bạn `mode: 'number'` để biến `bigint` thành `number`. Tiện, nhưng bạn vừa ký giấy cam đoan id không bao giờ vượt 2^53. Với id tăng dần thì thường đúng, với id sinh từ snowflake hay hash thì không.

**2. `numeric` đi qua JSON thì đi qua `JSON.parse`.** Khi Drizzle gom item bằng `json_agg`, PostgreSQL in `unit_price` thành số JSON `1778000.00`, driver `JSON.parse` nó thành `number` 1778000, rồi Drizzle đổi lại thành chuỗi `'1778000'`. Với `numeric(12,2)` thì giá trị không sai (chỉ mất định dạng). Với `numeric` lớn hơn 15–16 chữ số, **giá trị** sẽ sai, vì `number` của JS là double. Cùng một cột tiền, đọc thẳng và đọc qua quan hệ cho ra **hai hình dạng khác nhau**.

**3. Phép tính tiền bằng `number`.** Hôm nay `checkoutReview` lấy giá `Decimal128` bằng `Number(product.product_price)` rồi cộng `rawPrice += itemTotal`. Giá nguyên VND thì ổn. Thêm voucher giảm 7,5% là gặp `0.1 + 0.2 = 0.30000000000000004`.

### Quy tắc: kiểu chỉ được "dịch" ở một chỗ

Chỗ đó là **mapper** ở ranh giới repository (mục 11). Phía ngoài mapper là hàng PostgreSQL với chuỗi và snake_case. Phía trong là domain với `Money`, `OrderId`, `Date`. Không một controller, use-case hay template nào được thấy `'11474000.00'` thô.

> **Câu dễ nhớ:** ORM không đổi kiểu dữ liệu của PostgreSQL. Nó chỉ đổi **chỗ bạn phát hiện ra** kiểu đó.

---

## 6. Transaction propagation — ORM không biết bạn quên

*Transaction propagation* là câu hỏi: khi hàm A đang trong transaction gọi hàm B, B chạy trong transaction nào? Module [Tích hợp Node.js](./01-nodejs-integration.md#4-truyền-transaction-qua-các-tầng) đã trả lời cho `pg` bằng `TxClient`. ORM trả lời khác nhau, nhưng cái bẫy thì giống nhau đến kinh ngạc.

| Công cụ | Cách mở transaction | Bên trong callback, bạn phải dùng | Bẫy |
| --- | --- | --- | --- |
| `pg` | `withTransaction(pool, tx => …)` (tự viết) | `tx` | Dùng `pool` → câu chạy ở connection khác |
| Kysely | `db.transaction().execute(trx => …)` | `trx` | Dùng `db` |
| Drizzle | `db.transaction(tx => …)` | `tx` | Dùng `db` |
| Prisma | `prisma.$transaction(async tx => …)` | `tx` | Dùng `prisma` |
| TypeORM | `dataSource.transaction(manager => …)` | `manager` | Dùng repository lấy từ `dataSource` |

Năm thư viện, một cái bẫy: **trong callback, biến bên ngoài vẫn còn đó và vẫn chạy được**. Không ai cấm bạn gõ `db` thay cho `tx`.

**⏸️ THỰC HÀNH 6.1** — tự tay làm lọt một câu ra ngoài transaction:

```javascript
// leak.mjs
import pg from 'pg'
import { drizzle } from 'drizzle-orm/node-postgres'
import { sql } from 'drizzle-orm'
import { URL } from './counter.mjs'
const pool = new pg.Pool({ connectionString: URL })
const db = drizzle(pool)

await db.execute(sql`CREATE TABLE IF NOT EXISTS arch_audit (id serial PRIMARY KEY, note text)`)
await db.execute(sql`TRUNCATE arch_audit`)
try {
  await db.transaction(async (tx) => {
    await tx.execute(sql`INSERT INTO arch_audit(note) VALUES ('qua tx')`)
    await db.execute(sql`INSERT INTO arch_audit(note) VALUES ('qua db - quên đổi')`)
    throw new Error('boom')
  })
} catch (e) { console.log('lỗi:', e.message) }
console.log((await pool.query('SELECT note FROM arch_audit ORDER BY id')).rows)
await pool.end()
```

**Đoán trước:** transaction đã rollback. Bảng còn mấy hàng?

→ **Phải thấy:** `lỗi: boom` rồi `[ { note: 'qua db - quên đổi' } ]`. · **Ý nghĩa:** hàng "qua tx" đã rollback đúng. Hàng "qua db" chạy trên **connection khác** của pool, tự commit ngay, và sống sót. Đây chính xác là ticket 1, chỉ khác tên biến.

Giờ làm điều tương tự với pool chỉ có **một** connection (cấu hình hay gặp trong test):

```javascript
// hang.mjs — như leak.mjs nhưng pool max: 1
const pool = new pg.Pool({ connectionString: URL, max: 1, connectionTimeoutMillis: 3000 })
const db = drizzle(pool)
await db.transaction(async (tx) => {
  await tx.execute(sql`SELECT 1`)
  await db.execute(sql`SELECT 2`)     // quên đổi db → tx
})
```

→ **Phải thấy:** sau khoảng **3 giây**, lỗi `Failed query: SELECT 2` với `cause: timeout exceeded when trying to connect`. · **Ý nghĩa:** connection duy nhất đang bị transaction giữ, `db` đứng chờ connection thứ hai không bao giờ có. Bỏ `connectionTimeoutMillis` (mặc định của `pg` là 0, tức chờ vô hạn) thì test **treo mãi mãi**.

> **Câu dễ nhớ:** Quên `tx` ở test thì treo, ở production thì sai âm thầm. Hãy chọn treo: cho test chạy với pool `max: 1`.

### Transaction "lồng" thực ra là savepoint

Gọi `tx.transaction(...)` bên trong `db.transaction(...)` thì sao? Đo thật với Drizzle, log SQL là:

```
begin
INSERT ... ('ngoài')
savepoint sp1
INSERT ... ('trong')
rollback to savepoint sp1
commit
```

Kết quả: chỉ còn hàng `'ngoài'`. PostgreSQL không có transaction lồng, ORM giả lập bằng savepoint đúng như helper `withSavepoint` ở [Tích hợp Node.js](./01-nodejs-integration.md#gọi-lồng-withtransaction-trong-withtransaction-không-phải-transaction-lồng). Nhưng chú ý: điều này chỉ xảy ra khi bạn gọi trên **`tx`**. Gọi `db.transaction(...)` lần nữa bên trong là mở **một transaction độc lập** trên connection khác, đúng cái bẫy ở trên.

### Chặn bằng kiểu, không bằng trí nhớ

Ý tưởng `TxClient` của module trước áp dụng được cho ORM: method ghi **chỉ nhận kiểu transaction**. Với Drizzle 0.45, kiểu đó lấy thẳng từ chữ ký `db.transaction`, và nó đã khác kiểu `db` sẵn (có thêm `rollback`, `setTransaction`):

```typescript
type Tx = Parameters<Parameters<typeof db.transaction>[0]>[0]
type Db = typeof db | Tx                        // cho method chỉ đọc: nhận cả hai

function removeItems(tx: Tx, cartId: string) { /* ... */ }
removeItems(db, 'x')
// → error TS2739: Type 'NodePgDatabase<...> & { $client: Pool; }' is missing the following
//   properties from type 'PgTransaction<...>': schema, nestedIndex, rollback, setTransaction
```

Đó là kết quả `tsc --strict` thật. Thư viện khác có thể không phân biệt hai kiểu này (transaction có cùng cấu trúc với db). Vậy nên luật là: **viết đúng dòng sai ở trên và biên dịch thử**. Không báo lỗi thì thêm "brand" như `TxClient`. Đừng tin, hãy biên dịch.

### Hôm nay trong repo, và ngày mai

| | Hôm nay (Mongo) | Khi chuyển sang PostgreSQL |
| --- | --- | --- |
| Mở transaction | `mongoose.startSession()` + `startTransaction()` trong service | `withTransaction(pool, tx => …)` trong use-case |
| Truyền xuống | Tham số `session` (có hàm nhận, có hàm không) | Tham số `tx: TxClient` ở **mọi** method ghi |
| Bước lọt ra ngoài | `CartService.removeProductsFromCart` không nhận `session` | `cartRepo.removeItems(tx, …)`: quên `tx` là lỗi compile |
| `releaseInventory` khi hủy đơn | `cartId: ''` vì đơn không lưu `cartId` | Không cần `cartId`: reservation gắn `order_id` |

Mongo cho phép quên vì `session` là tham số **tùy chọn** (`session?: ClientSession` ở `updateOrderStatus`). Bài học không phải "Mongo kém". Bài học là: **tham số transaction tùy chọn thì sớm muộn sẽ bị bỏ quên**.

---

## 7. Migration — ai giữ chìa khóa schema?

ORM nào cũng muốn giữ chìa khóa schema: bạn sửa entity, nó tự tính ra DDL. Nghe như một điều tốt. Hãy xem nó tính ra gì.

**⏸️ THỰC HÀNH 7.1** — chạy trên DB thực hành, bảng nháp tự dọn ở cuối:

```sql
CREATE TABLE sync_demo (id int PRIMARY KEY, full_name text);
INSERT INTO sync_demo VALUES (1, 'Nguyễn Văn A'), (2, 'Trần Thị B');
```

Rồi trong Node, khai một entity TypeORM mà dev đã "đổi tên cho đẹp" `full_name` → `name`, và in ra DDL mà `synchronize` sẽ chạy trước khi chạy nó:

```javascript
// sync.mjs
import 'reflect-metadata'
import { DataSource, EntitySchema } from 'typeorm'
import { URL } from './counter.mjs'
const Demo = new EntitySchema({ name: 'SyncDemo', tableName: 'sync_demo',
  columns: { id: { type: 'int', primary: true }, name: { type: 'text', nullable: true } } })
const ds = new DataSource({ type: 'postgres', url: URL, entities: [Demo], synchronize: false })
await ds.initialize()
const plan = await ds.driver.createSchemaBuilder().log()
plan.upQueries.forEach((q) => console.log(q.query))
await ds.synchronize()
console.log(await ds.query('SELECT * FROM sync_demo ORDER BY id'))
await ds.destroy()
```

→ **Phải thấy:** `ALTER TABLE "sync_demo" RENAME COLUMN "full_name" TO "name"`, dữ liệu còn nguyên. · **Ý nghĩa:** TypeORM đoán đây là đổi tên. Lần này nó đoán đúng.

Giờ làm lại từ đầu (`DROP TABLE sync_demo;` rồi tạo lại như trên), nhưng lần này dev "tiện tay" đổi luôn kiểu: `name: { type: 'varchar', length: 100, nullable: true }`.

**Đoán trước:** dữ liệu còn không?

→ **Phải thấy:**

```
ALTER TABLE "sync_demo" RENAME COLUMN "full_name" TO "name"
ALTER TABLE "sync_demo" DROP COLUMN "name"
ALTER TABLE "sync_demo" ADD "name" character varying(100)
[ { id: 1, name: null }, { id: 2, name: null } ]
```

· **Ý nghĩa:** nó đổi tên, rồi **xóa** cột vừa đổi tên, rồi thêm cột mới rỗng. Hai cái tên khách hàng biến mất, không có lỗi, không có cảnh báo. Một `ALTER COLUMN ... TYPE varchar(100)` là đủ, nhưng thuật toán so sánh không nghĩ ra.

Dọn: `DROP TABLE sync_demo;`

Bài học không phải "TypeORM tệ". Mọi công cụ sinh DDL bằng cách **so sánh hai trạng thái** đều phải đoán ý định: đổi tên hay xóa-rồi-thêm? Đổi kiểu tại chỗ hay tạo mới? PostgreSQL có lock gì khi chạy câu đó? Máy so sánh không biết bảng có 10 triệu hàng, không biết bản app cũ còn đang chạy và đọc cột `full_name`.

### Quy tắc giữ chìa khóa

1. **`synchronize: true` (TypeORM) hay `db push` (Prisma, Drizzle) chỉ dành cho máy dev của riêng bạn.** Không bao giờ ở staging hay production.
2. **ORM được viết nháp, người được ký.** `drizzle-kit generate`, `prisma migrate dev --create-only`, `typeorm migration:generate` sinh ra file SQL. Bạn đọc từng dòng như đọc một PR, sửa nếu cần, rồi commit file đó.
3. **Mọi thay đổi phá vỡ đi theo expand–contract**: thêm cột mới, ghi cả hai, chuyển đọc, rồi mới xóa cột cũ (xem [DDL và migration](../6-operations/01-ddl-and-migrations.md#4-bảy-công-thức-migration-an-toàn)). Không công cụ sinh DDL nào tự làm việc này cho bạn.
4. **`lock_timeout` ở đầu mọi migration** ([DDL và migration](../6-operations/01-ddl-and-migrations.md#cách-phòng--hai-dòng-bạn-phải-thêm-vào-mọi-migration)).

Hôm nay repo đã có thói quen tốt: [`src/migrations/`](../../../src/migrations/) gồm `001_create_api_keys.ts` → `005_fix_sku_tier_unique_index.ts`, đánh số, chạy tuần tự, review được. Khi sang PostgreSQL, giữ đúng thói quen đó, chỉ đổi nội dung thành SQL.

> **Câu dễ nhớ:** Máy so sánh schema biết hai trạng thái. Nó không biết con đường giữa chúng. Con đường là việc của bạn.

---

## 8. Khi nào thoát ra SQL thô

Mọi công cụ đều có cửa thoát hiểm. Câu hỏi là **khi nào** mở nó, và mở xong thì **để SQL ở đâu**.

### Tín hiệu nên thoát

| Bạn cần | Query builder (Kysely) | ORM đầy đủ | Nên làm |
| --- | --- | --- | --- |
| `FOR UPDATE SKIP LOCKED` | Có sẵn: `.forUpdate().skipLocked()` | Tùy ORM, thường phải raw | Builder nếu có, không thì raw |
| `ON CONFLICT` với partial unique index | Có, nhưng phải khớp đúng biểu thức index | Thường không | SQL tay, có test |
| Window function, `DISTINCT ON`, `LATERAL` | Có | Rất hạn chế | Builder hoặc raw |
| Bulk insert bằng `unnest($1::bigint[], $2::int[])` | Qua `sql` template | Không | Raw |
| Câu báo cáo 40 dòng tối ưu bằng `EXPLAIN` | Viết được nhưng khó đọc hơn SQL | Không | Raw, để nguyên hình dạng SQL |

Ví dụ thật: câu claim outbox ở [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md#giải-pháp-transactional-outbox) dùng `FOR UPDATE SKIP LOCKED`. Kysely biên dịch `db.selectFrom('inventories').select('sku_id').where('sku_id', '=', 5).forUpdate().skipLocked()` thành đúng:

```sql
select "sku_id" from "inventories" where "sku_id" = $1 for update skip locked
```

Không cần thoát. Còn với ORM đầy đủ, bạn sẽ viết raw, và câu hỏi tiếp theo mới là câu quan trọng.

### Thoát rồi thì SQL sống ở đâu?

Ba luật:

1. **SQL thô chỉ sống trong repository hoặc query service.** Không bao giờ trong controller, không trong use-case. Use-case gọi `inventoryRepo.claimBatch(tx, 100)`, không biết bên dưới là builder hay raw.
2. **Kiểu trả về khai tường minh, và đi qua mapper.** `$queryRaw` hay `sql\`\`` trả về thứ mà type checker không kiểm được. Mapper là chỗ duy nhất được "tin" hình dạng hàng.
3. **Mỗi câu raw có ít nhất một integration test chạy trên PostgreSQL thật.** Builder bắt lỗi tên cột lúc compile. Raw thì không, nên test phải làm thay.

> **Câu dễ nhớ:** Thoát ra SQL không phải thất bại của ORM. Rải SQL khắp nơi mới là thất bại của kiến trúc.

### Vậy dự án này dùng gì?

Module [Tích hợp Node.js](./01-nodejs-integration.md#khuyến-nghị) đã khuyên: học bằng `pg`, sản xuất bằng Kysely hoặc `pg` có kỷ luật. Sau mục 3–7, bạn có thêm bằng chứng tự đo: luồng checkout cần `FOR UPDATE`, `SKIP LOCKED`, atomic `UPDATE ... WHERE stock_on_hand - stock_reserved >= $2`, outbox. Đó là những thứ ORM đầy đủ đẩy bạn ra raw. Còn màn hình admin `rbac` gồm vài bảng CRUD thì ORM nào cũng làm tốt. **Không ai cấm dùng hai công cụ**, miễn ranh giới rõ: mỗi feature một lựa chọn, ghi trong ADR.

---

## 9. Repository — hợp đồng nói bằng ngôn ngữ nghiệp vụ

Repository là quầy giao dịch. Một quầy tốt có ba đặc điểm: nói bằng **động từ nghiệp vụ**, trả về **kiểu của domain**, và **không lộ** kho phía sau.

### Hôm nay trong repo: một quầy tốt và một vết rò

Feature `comments` có interface đúng nghĩa ([`comment.repository.interface.ts`](../../../src/features/comments/application/interfaces/comment.repository.interface.ts)), use-case phụ thuộc vào interface chứ không vào Mongoose. Đó là lý do module trước chọn nó làm ví dụ đổi adapter. Nhưng nhìn kỹ một dòng:

```typescript
deleteMany(condition: any): Promise<void>
```

`condition: any` là cửa sau của kho. Use-case truyền `{ productId, commentIds }`, rồi [adapter Mongo](../../../src/features/comments/infrastructure/repositories/comment.repository.ts) dịch nó sang `$or`. Hợp đồng không nói `condition` được có những gì, nên adapter PostgreSQL phải **đoán** bằng cách đọc code adapter Mongo. Đổi thành:

```typescript
// Minh họa
deleteThreadOfRoot(productId: string, rootCommentId: string): Promise<number>
```

Tên method giờ **là** quy tắc nghiệp vụ ("xóa gốc thì xóa cả con"), và adapter nào cũng biết phải làm gì.

Các feature khác (`order`, `product`, `cart`) dùng class với **static method** gọi Mongoose trực tiếp, không có interface. Chúng không phải repository theo nghĩa quầy giao dịch, chúng là **lối tắt vào kho**.

### Ba kiểu repository, và vì sao chọn kiểu thứ ba

| Kiểu | Ví dụ | Vấn đề |
| --- | --- | --- |
| Generic repository | `find(where: any)`, `update(id, patch: any)` | Bọc lại ORM, thêm một tầng mà không thêm quy tắc. Ai cũng gọi được mọi thứ |
| Repository theo bảng | `OrderItemRepository`, `OrderRepository` riêng | Use-case phải tự ráp đơn và item, quy tắc rơi vãi |
| Repository theo aggregate, method theo ý định | `orders.create(tx, order)`, `inventory.reserve(tx, skuId, qty)` | Tốn công đặt tên. Đó chính là điểm hay |

*Aggregate* là cụm dữ liệu phải nhất quán cùng nhau: một `Order` cùng các `OrderItem` của nó. Repository làm việc với **cả cụm**: `create` ghi cả `orders` lẫn `order_items` trong một lần gọi, không bắt use-case tự gọi hai repository.

```typescript
// Minh họa, cho PostgreSQL. Query/Tx là Queryable/TxClient của module Tích hợp Node.js.
export interface IOrderRepository {
  create(tx: TxClient, order: NewOrder): Promise<Order>
  findForUpdate(tx: TxClient, orderId: OrderId): Promise<Order | null>   // SELECT ... FOR UPDATE
  saveStatus(tx: TxClient, order: Order): Promise<void>                    // chỉ ghi phần đổi
}

export interface IInventoryRepository {
  reserve(tx: TxClient, skuId: SkuId, qty: number): Promise<boolean>       // atomic UPDATE có điều kiện
  release(tx: TxClient, skuId: SkuId, qty: number): Promise<void>
}
```

Để ý thứ **không có** trong interface: không có `findOrdersByShopWithPagination`. Danh sách cho màn hình không phải việc của repository. Đó là việc của **query service** ở mục 12. Repository phục vụ **ghi** (và đọc để ghi), query service phục vụ **xem**. Tách hai thứ này là bậc đầu tiên của CQRS, và nó gần như miễn phí.

### Khi nào KHÔNG cần repository

Script migration một lần, job báo cáo đêm, công cụ admin nội bộ: SQL thẳng trong một file là đủ. Repository có giá khi có **nhiều use-case** cùng chạm một aggregate và cần **cùng quy tắc**. Một bảng cấu hình ba cột không cần quầy giao dịch.

---

## 10. Unit of work — ai mở phong bì thì người đó dán

Unit of work là phong bì: ranh giới mà mọi thay đổi bên trong hoặc cùng commit, hoặc cùng rollback. Module trước đã viết sẵn phong bì đó là `withTransaction(pool, fn)` cấp ra `TxClient`. Ở đây ta không viết lại nó. Ta trả lời câu hỏi kiến trúc: **ai được cầm phong bì**?

Ba luật:

1. **Use-case mở và đóng. Repository không bao giờ tự mở.** Repository tự mở transaction thì hai repository là hai phong bì, và ticket 1 quay lại.
2. **Mọi thứ trong phong bì phải rollback được.** Gọi Kafka, gửi email, gọi cổng thanh toán đều không rollback được. Chúng đi qua outbox ([Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md#12-outbox-pattern-cho-kafkarabbitmq)).
3. **Phong bì mỏng và ngắn.** Đọc dữ liệu tham khảo, gọi API ngoài, tính toán nặng làm **trước** khi mở. Bên trong chỉ còn đọc-để-ghi và ghi.

### `createOrder` hôm nay và ngày mai

```typescript
// Minh họa: OrderService.createOrder phiên bản PostgreSQL. Không chạy nguyên trạng.
async createOrder(input: CreateOrderInput): Promise<Order> {
  // NGOÀI phong bì: đọc giá, kiểm voucher. Một câu SQL cho cả giỏ (mục 4).
  const priced = await this.checkoutQuery.priceCart(this.pool, input.items)

  return withRetry(() =>
    withTransaction(this.pool, async (tx) => {
      for (const line of sortBySkuId(priced.lines)) {          // thứ tự cố định → tránh deadlock
        const ok = await this.inventory.reserve(tx, line.skuId, line.qty)
        if (!ok) throw new OutOfStockError(line.skuId)
      }
      const order = await this.orders.create(tx, Order.place(input.customerId, priced))
      await this.carts.removeItems(tx, input.cartId, priced.skuIds)   // ← ticket 1: giờ trong phong bì
      await this.outbox.enqueue(tx, OrderPlaced.from(order))           // ← email, Kafka: đi sau commit
      return order
    }),
  )
}
```

So từng bước với [phiên bản Mongo hiện tại](../../../src/features/order/service/index.ts):

| Bước | Hôm nay | Ngày mai | Vì sao |
| --- | --- | --- | --- |
| Kiểm giá | `checkoutReview` gọi lại, N lần Mongo | `priceCart`, 1 câu `= ANY` | Mục 4 |
| Mở transaction | `startSession` trong service | `withTransaction` trong use-case | Một chỗ duy nhất cầm phong bì |
| Giữ hàng | `reserveInventory` theo `productId` | `reserve(tx, skuId, qty)` theo SKU, sắp theo `sku_id` | Đúng biến thể, tránh deadlock ([Khóa và deadlock](../4-transactions/02-locks-and-deadlocks.md)) |
| Xóa giỏ | **Ngoài** session | Trong `tx` | Ticket 1 |
| Báo cho hệ thống khác | Chưa có | `outbox.enqueue(tx, …)` | Không dual-write |
| Retry | Không | `withRetry` bọc **ngoài** `withTransaction` | Retry cả phong bì, không retry từng tờ |

**⏸️ THỰC HÀNH 10.1** — chứng minh phong bì bằng SQL thuần, không cần Node. Chạy trong `psql` trên DB `lab`. Bảng `outbox_events` lấy đúng định nghĩa ở [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md#giải-pháp-transactional-outbox) (nếu đã có thì bỏ qua lệnh tạo):

```sql
CREATE TABLE IF NOT EXISTS outbox_events (
  id             bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  aggregate_type text        NOT NULL,
  aggregate_id   bigint      NOT NULL,
  event_type     text        NOT NULL,
  payload        jsonb       NOT NULL,
  created_at     timestamptz NOT NULL DEFAULT now(),
  claimed_at     timestamptz,
  published_at   timestamptz,
  attempts       integer     NOT NULL DEFAULT 0
);

SELECT sku_id, stock_on_hand, stock_reserved FROM inventories WHERE sku_id = 2;

BEGIN;
UPDATE inventories SET stock_reserved = stock_reserved + 1, updated_at = now()
WHERE sku_id = 2 AND stock_on_hand - stock_reserved >= 1;
INSERT INTO orders (id, order_number, customer_id, shop_id, status, total_amount, placed_at)
VALUES (9000002, 'ORD-LAB-9000002', 1, 1, 'pending', 1000000, now());
INSERT INTO outbox_events (aggregate_type, aggregate_id, event_type, payload)
VALUES ('order', 9000002, 'order.created', NULL);          -- bước cuối hỏng: payload NULL
SELECT 1;
ROLLBACK;

SELECT sku_id, stock_on_hand, stock_reserved FROM inventories WHERE sku_id = 2;
SELECT count(*) FROM orders WHERE id = 9000002;
```

→ **Phải thấy:** trước: `2 | 325 | 0`. Sau `UPDATE 1` và `INSERT 0 1`, bước outbox báo `null value in column "payload" ... violates not-null constraint`, rồi `SELECT 1` báo `current transaction is aborted, commands ignored until end of transaction block`. Sau `ROLLBACK`: vẫn `2 | 325 | 0`, và `count = 0`. · **Ý nghĩa:** tồn kho đã giữ, đơn đã tạo, nhưng outbox hỏng nên **cả phong bì** bị hủy. Không có trạng thái "đơn có mà event không". Đó là điều mà ticket 1 thiếu.

---

## 11. Domain model và persistence model

Hai mô hình, hai câu hỏi khác nhau:

- **Persistence model** trả lời: dữ liệu **nằm** thế nào? Bảng, cột, kiểu PostgreSQL, snake_case, khóa ngoại.
- **Domain model** trả lời: dữ liệu **cư xử** thế nào? Đơn nào được hủy, tiền cộng ra sao, trạng thái nào đi được sang trạng thái nào.

### Hôm nay trong repo: một hình dạng cho ba việc

[`OrderModel`](../../../src/features/order/model/index.ts) lưu `order_products` là một mảng lồng, chính là `shop_order_ids_new` mà `checkoutReview` trả về. Cùng một hình dạng làm ba việc: lưu trong Mongo, xử lý trong service, trả ra API. Với document database, điều đó tự nhiên và tiện.

Sang PostgreSQL, hình dạng lưu trữ **buộc phải** khác: `orders` một hàng, `order_items` nhiều hàng, `total_amount` là `numeric` về JS thành chuỗi, `id` là `bigint` về JS thành chuỗi. Nếu để hình dạng đó chảy thẳng lên use-case, mọi bẫy ở mục 5 sẽ đi theo.

### Mapper: chỗ duy nhất hai thế giới gặp nhau

```typescript
// Minh họa
type OrderRow = {                       // persistence: đúng như pg trả về
  id: string; customer_id: string; status: string
  total_amount: string; placed_at: Date
}
type OrderItemRow = { sku_id: string | null; product_name: string; unit_price: string; quantity: number }

class Order {                           // domain: có hành vi
  private constructor(
    readonly id: OrderId, readonly customerId: CustomerId,
    private status: OrderStatus, readonly lines: OrderLine[], readonly placedAt: Date,
  ) {}

  get total(): Money { return Money.sum(this.lines.map((l) => l.subtotal)) }

  cancel(): void {                      // quy tắc đang nằm trong OrderService.cancelOrder hôm nay
    if (this.status !== 'pending') throw new CannotCancelError(this.status)
    this.status = 'cancelled'
  }

  static fromRows(o: OrderRow, items: OrderItemRow[]): Order {
    return new Order(
      OrderId.parse(o.id), CustomerId.parse(o.customer_id), OrderStatus.parse(o.status),
      items.map((i) => new OrderLine(i.sku_id, i.product_name, Money.of(i.unit_price), i.quantity)),
      o.placed_at,
    )
  }
}
```

Để ý `Money.of(i.unit_price)` nhận **chuỗi** và giữ nguyên độ chính xác (bên trong dùng `Decimal` như bẫy 1 ở [Tích hợp Node.js](./01-nodejs-integration.md#bẫy-1--numeric-về-dưới-dạng-string)). `OrderId.parse` là chỗ duy nhất quyết định id là `string` hay `bigint`, nên lỗi `'1' !== 1` ở mục 5 không có chỗ để xảy ra.

Còn quy tắc "chỉ hủy được đơn `pending`" hôm nay nằm giữa [`OrderService.cancelOrder`](../../../src/features/order/service/index.ts), lẫn với code mở session. Đưa nó vào `Order.cancel()` thì test được bằng một dòng, không cần DB.

### Đừng xây lâu đài cho bảng ba cột

| Nên tách domain model | Không cần |
| --- | --- |
| `Order`, `Inventory`, `Discount`: có quy tắc chuyển trạng thái, tiền, bất biến | `rbac`, `apiKey`, bảng cấu hình: CRUD thuần |
| Nhiều use-case cùng sửa một aggregate | Một màn hình, một bảng |
| Quy tắc đáng test không cần DB | Quy tắc thực chất là constraint (`CHECK`, `UNIQUE`): để PostgreSQL giữ |

Dòng cuối quan trọng: `stock_reserved <= stock_on_hand` đã là `CHECK` trong schema lab. Đừng viết lại nó trong domain rồi tin vào bản đó. **Bất biến mà database giữ được thì để database giữ**, domain chỉ giữ những gì database không diễn đạt nổi.

---

## 12. CQRS — cái thang bốn bậc

CQRS (Command Query Responsibility Segregation) nghe như kiến trúc của công ty có 200 kỹ sư. Thực ra nó chỉ là một câu: **đường ghi và đường đọc không bắt buộc dùng chung một mô hình**. Bạn có thể làm điều đó ở bốn mức độ, và mỗi bậc thang trả thêm một cái giá.

| Bậc | Là gì | Độ tươi | Cái giá | Leo lên khi |
| :---: | --- | --- | --- | --- |
| 0 | Một mô hình cho mọi thứ | Tức thời | Không | Mặc định |
| 1 | Tách **query service**: SQL thẳng ra DTO, cùng bảng | Tức thời | Gần như không | Màn hình danh sách cần JOIN/aggregate mà aggregate không có |
| 2 | **Materialized view**, refresh định kỳ | Cũ bằng chu kỳ refresh | Chi phí refresh, cần unique index | Câu đọc nặng, chạy nhiều, chấp nhận cũ vài phút |
| 3 | **Projection bất đồng bộ** từ event (outbox) | Cũ bằng độ trễ worker | Worker, idempotency, rebuild, đối soát | Cần cập nhật tăng dần, hoặc read model ở hệ thống khác |

> **Câu dễ nhớ:** Đừng leo thang khi chưa có số đo. Mỗi bậc là một thứ bạn phải trực đêm.

### Bậc 1 — Query service

Repository ở mục 9 không có method danh sách. Danh sách đi qua một lớp riêng, trả thẳng DTO cho màn hình, không dựng `Order` aggregate:

```typescript
// Minh họa
export class OrderQueryService {
  constructor(private readonly db: Queryable) {}
  listForShop(shopId: string, limit = 20): Promise<ShopOrderListItem[]> { /* câu SQL bên dưới */ }
}
```

**⏸️ THỰC HÀNH 12.1** — câu SQL của `listForShop`, một câu thay cho 21:

```sql
\timing on
SELECT o.id, o.order_number, o.status, o.total_amount, li.item_count, li.items
FROM orders o
CROSS JOIN LATERAL (
  SELECT count(*)::int AS item_count,
         json_agg(json_build_object('name', oi.product_name, 'qty', oi.quantity)
                  ORDER BY oi.id) AS items
  FROM order_items oi
  WHERE oi.order_id = o.id
) li
WHERE o.shop_id = 2
ORDER BY o.placed_at DESC, o.id DESC
LIMIT 3;
```

→ **Phải thấy:** đơn đầu tiên là `135343 | ORD-00135343 | delivered | 11474000.00 | 4`, cột `items` là một mảng JSON 4 phần tử bắt đầu bằng `{"name" : "Sản phẩm 1601", "qty" : 2}`. · **Ý nghĩa:** một round-trip, hình dạng đúng như màn hình cần. Không aggregate nào bị dựng ra chỉ để vứt đi. Nếu chưa có index `order_items(order_id)`, câu này mất ~160ms ngay cả với `LIMIT 3` (máy kiểm chứng). Có hai index ở mục 3 thì ~1,7ms.

Query service được đọc từ **bất kỳ** connection nào (`Queryable`), không cần `TxClient`, vì nó không ghi.

### Bậc 2 — Materialized view

Dashboard doanh thu theo ngày của shop không cần tươi từng giây. Tính trước và lưu lại:

**⏸️ THỰC HÀNH 12.2** — tạo và đo:

```sql
\timing on
CREATE MATERIALIZED VIEW shop_daily_revenue AS
SELECT shop_id,
       (placed_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AS day,
       count(*)          AS orders,
       sum(total_amount) AS revenue
FROM orders
WHERE status <> 'cancelled'
GROUP BY shop_id, day;

SELECT count(*) FROM shop_daily_revenue;

-- So sánh: đọc từ bảng gốc vs đọc từ view
SELECT (placed_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AS day, count(*) AS orders, sum(total_amount) AS revenue
FROM orders WHERE shop_id = 2 AND status <> 'cancelled'
  AND placed_at >= timestamptz '2025-06-25 00:00+07'
GROUP BY day ORDER BY day DESC;

SELECT day, orders, revenue FROM shop_daily_revenue
WHERE shop_id = 2 AND day >= date '2025-06-25' ORDER BY day DESC;
```

→ **Phải thấy:** view có **97343** hàng, tạo mất khoảng 0,4 giây. Hai câu đọc cho **cùng 5 hàng**, đầu tiên là `2025-07-01 | 2 | 39234000.00`. Đọc bảng gốc ~18–30ms, đọc view ~1ms (máy kiểm chứng, chưa thêm index cho bảng gốc). · **Ý nghĩa:** chi phí không biến mất, nó **dời chỗ** từ lúc đọc sang lúc refresh.

Giờ xem cái giá của sự cũ. Chạy trong transaction để không làm bẩn lab:

```sql
BEGIN;
INSERT INTO orders (id, order_number, customer_id, shop_id, status, total_amount, placed_at)
VALUES (9000001, 'ORD-LAB-9000001', 1, 2, 'pending', 1000000, timestamptz '2025-07-01 15:00+07');
SELECT orders, revenue FROM shop_daily_revenue WHERE shop_id = 2 AND day = date '2025-07-01';
REFRESH MATERIALIZED VIEW shop_daily_revenue;
SELECT orders, revenue FROM shop_daily_revenue WHERE shop_id = 2 AND day = date '2025-07-01';
ROLLBACK;
```

**Đoán trước:** câu `SELECT` đầu tiên thấy 2 hay 3 đơn?

→ **Phải thấy:** trước refresh `2 | 39234000.00` (đơn mới **không có**), sau refresh `3 | 40234000.00`, và `REFRESH` mất ~0,3–0,5 giây. · **Ý nghĩa:** view là ảnh chụp. Nó chỉ đổi khi bạn bấm máy lại.

`REFRESH` thường khóa view ở mức `ACCESS EXCLUSIVE`: trong lúc refresh, dashboard **chờ**. Muốn người đọc không chờ thì dùng `CONCURRENTLY`:

```sql
REFRESH MATERIALIZED VIEW CONCURRENTLY shop_daily_revenue;
```

→ **Phải thấy:** `ERROR: cannot refresh materialized view "public.shop_daily_revenue" concurrently` với `HINT: Create a unique index with no WHERE clause on one or more columns of the materialized view.` Thêm `CREATE UNIQUE INDEX ON shop_daily_revenue (shop_id, day);` rồi chạy lại thì thành công, nhưng mất ~1,4 giây (gấp ba lần refresh thường). · **Ý nghĩa:** `CONCURRENTLY` tính bản mới rồi so từng hàng với bản cũ, nên chậm hơn, đổi lại người đọc không bị chặn. Unique index là thứ nó dùng để ghép cặp hàng cũ với hàng mới.

Ai bấm máy? Một job định kỳ (cron, `pg_cron`, hoặc worker của app) chạy mỗi N phút. Và màn hình **phải hiện** "cập nhật lúc 14:05", để người dùng biết họ đang nhìn bảng điểm ngoài cửa, không phải sổ gốc.

Dọn sau thực hành: `DROP MATERIALIZED VIEW shop_daily_revenue;`

### Bậc 3 — Projection bất đồng bộ

Materialized view tính lại **toàn bộ** mỗi lần. Khi dữ liệu lớn, hoặc read model nằm ở hệ thống khác (Elasticsearch cho tìm kiếm, Redis cho bộ đếm), bạn cập nhật **tăng dần** theo từng event. Event đến từ outbox, bạn đã có nó từ [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md#12-outbox-pattern-cho-kafkarabbitmq).

Outbox giao **at-least-once**: cùng một event có thể đến hai lần. Projection phải **idempotent**: áp dụng hai lần cho kết quả như một lần. Cách làm: ghi event id vào bảng "đã xử lý" **trong cùng transaction** với việc cập nhật projection.

**⏸️ THỰC HÀNH 12.3** — projection doanh thu theo shop:

```sql
CREATE TABLE shop_sales_projection (
  shop_id      bigint PRIMARY KEY,
  orders_count integer       NOT NULL,
  revenue      numeric(14,2) NOT NULL,
  updated_at   timestamptz   NOT NULL DEFAULT now()
);
CREATE TABLE processed_events (
  consumer     text   NOT NULL,
  event_id     bigint NOT NULL,
  processed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (consumer, event_id)
);
```

Áp dụng event #501 "đơn của shop 2, 1.000.000đ". Chạy khối dưới **hai lần** (lần hai giả lập broker giao lại):

```sql
BEGIN;
WITH first_time AS (
  INSERT INTO processed_events (consumer, event_id) VALUES ('shop_sales', 501)
  ON CONFLICT DO NOTHING
  RETURNING event_id
)
INSERT INTO shop_sales_projection AS p (shop_id, orders_count, revenue)
SELECT 2, 1, 1000000 FROM first_time
ON CONFLICT (shop_id) DO UPDATE
SET orders_count = p.orders_count + 1,
    revenue      = p.revenue + EXCLUDED.revenue,
    updated_at   = now();
COMMIT;

SELECT shop_id, orders_count, revenue FROM shop_sales_projection;
```

→ **Phải thấy:** lần 1 `INSERT 0 1`, lần 2 `INSERT 0 0`, và bảng chỉ có `2 | 1 | 1000000.00`. · **Ý nghĩa:** lần hai, `ON CONFLICT DO NOTHING` làm CTE `first_time` rỗng, nên `SELECT ... FROM first_time` không sinh hàng nào để cộng. Đánh dấu và cộng nằm trong **một** câu, **một** transaction: không có khe hở nào để "đã đánh dấu mà chưa cộng".

Projection có thể sai: bug trong consumer, event bị bỏ qua, ai đó sửa tay. Hai công cụ phải có **trước** khi lên production:

**Rebuild từ nguồn sự thật:**

```sql
BEGIN;
TRUNCATE shop_sales_projection;
INSERT INTO shop_sales_projection (shop_id, orders_count, revenue)
SELECT shop_id, count(*), sum(total_amount) FROM orders WHERE status <> 'cancelled' GROUP BY shop_id;
COMMIT;
SELECT count(*) AS shops, sum(orders_count) AS orders, sum(revenue) AS revenue FROM shop_sales_projection;
```

→ **Phải thấy:** `INSERT 0 192`, tổng `192 | 288000 | 3812631518000.00`, shop 2 là `1500 | 28891871000.00`. (192 chứ không phải 200: giữ câu hỏi này cho Bài 4.)

**Đối soát:** so projection với nguồn, in ra chỗ lệch:

```sql
UPDATE shop_sales_projection SET revenue = revenue + 1 WHERE shop_id = 3;   -- giả lập bug

SELECT shop_id, p.revenue - s.r AS chenh
FROM shop_sales_projection p
FULL JOIN (SELECT shop_id, count(*) AS c, sum(total_amount) AS r
           FROM orders WHERE status <> 'cancelled' GROUP BY shop_id) s USING (shop_id)
WHERE p.orders_count IS DISTINCT FROM s.c OR p.revenue IS DISTINCT FROM s.r;
```

→ **Phải thấy:** đúng một hàng `3 | 1.00`. · **Ý nghĩa:** `FULL JOIN` + `IS DISTINCT FROM` bắt được cả ba kiểu lệch: shop có ở nguồn mà thiếu ở projection, thừa ở projection, và lệch giá trị (kể cả khi một bên là `NULL`). Chạy câu này mỗi đêm, báo động khi có hàng.

Dọn sau thực hành: `DROP TABLE shop_sales_projection, processed_events;`

### Những thứ projection bắt bạn trả lời

| Câu hỏi | Nếu không trả lời |
| --- | --- |
| Event đến trùng thì sao? | Doanh thu nhân đôi. Giải: `processed_events` như trên |
| Event đến sai thứ tự (hủy đến trước tạo)? | Bộ đếm âm. Giải: projection theo từng đơn có `version`, hoặc chỉ cộng dồn những gì giao hoán được |
| Rebuild thế nào, mất bao lâu? | Bug một lần là sai mãi mãi |
| Trễ bao nhiêu là báo động? | Không ai biết projection đã ngừng từ hôm qua. Theo dõi tuổi event cũ nhất chưa xử lý |
| Người dùng thấy gì khi trễ? | Ticket "em vừa đặt đơn sao dashboard không có". Hiện "cập nhật lúc …" |

> **Câu dễ nhớ:** Projection không có nút rebuild thì không phải read model. Nó là một bản sai đang chờ ngày bị phát hiện.

---

## 13. Trade-offs

| Lựa chọn | Được | Mất | Vì sao có đánh đổi này |
| --- | --- | --- | --- |
| ORM đầy đủ | Viết CRUD nhanh, quan hệ tự nối, migration sinh sẵn | Không thấy SQL, N+1 qua lazy load, kiểu "lạ", phải raw cho phần khó | Càng trừu tượng thì càng phải đoán ý bạn |
| Query builder | Type-safe, SQL đoán được 1:1 | Viết nhiều hơn ORM, tự lo quan hệ | Bạn vẫn là người quyết định SQL |
| SQL tay | Toàn quyền, tận dụng hết PostgreSQL | Không type-safe, tự map mọi thứ | Không có ai đoán hộ, cũng không có ai che hộ |
| Repository theo ý định | Quy tắc tập trung, đổi adapter được, test use-case không cần DB | Tốn công đặt tên, thêm một tầng | Hợp đồng hẹp thì phải nghĩ trước khi mở rộng |
| Unit of work tường minh (`TxClient`) | Không thể quên transaction, đọc là biết | Mọi method ghi thêm một tham số | Tường minh luôn dài hơn ngầm định |
| Domain model tách riêng | Quy tắc test được không cần DB, kiểu an toàn | Mapper, hai bộ type | Hai câu hỏi khác nhau cần hai mô hình |
| Query service (CQRS bậc 1) | Danh sách nhanh, đúng hình dạng màn hình | Thêm một lớp | Gần như miễn phí, nên làm sớm |
| Materialized view (bậc 2) | Đọc rẻ | Dữ liệu cũ, chi phí refresh, cần unique index để refresh không chặn | Chi phí dời từ lúc đọc sang lúc refresh |
| Projection (bậc 3) | Cập nhật tăng dần, read model ở bất kỳ đâu | Worker, idempotency, thứ tự, rebuild, đối soát, giám sát | Nhất quán cuối cùng phải được **vận hành**, không tự có |

---

## 14. Bài tập

### Bài 1 — Đếm N+1 trong repo ⭐

Đọc [`CheckoutService.checkoutReview`](../../../src/features/checkout/service/index.ts) và [`OrderService.createOrder`](../../../src/features/order/service/index.ts). Một khách đặt giỏ gồm **2 shop**, shop A có 3 sản phẩm, shop B có 5 sản phẩm, **không** dùng voucher.

1. `checkoutReview` gọi `getProductPublishedById` bao nhiêu lần?
2. `createOrder` gọi `reserveInventory` bao nhiêu lần?
3. Tổng số lần gọi `getProductPublishedById` trong cả quy trình "xem trang checkout rồi bấm đặt hàng"?
4. Viết câu SQL thay thế cho mọi lần gọi ở câu 1, chạy thử với ba SKU `5, 17, 42`.

<details><summary>Đáp án</summary>

1. **8** lần (3 + 5), tuần tự, mỗi lần một round-trip.
2. **8** lần, mỗi lần một `findOneAndUpdate`. Bản PostgreSQL vẫn là 8 câu `UPDATE` có điều kiện (mỗi SKU một điều kiện tồn kho riêng), và **điều đó chấp nhận được**: N câu ghi có lý do khác N câu đọc thừa. Có thể gom bằng `UPDATE ... FROM unnest(...)` nhưng phải xử lý trường hợp một SKU thiếu hàng.
3. **16**: 8 lần khi xem trang checkout, 8 lần nữa vì `createOrder` gọi lại `checkoutReview`.
4. ```sql
   SELECT s.id AS sku_id, s.price, p.shop_id, p.status
   FROM skus s JOIN products p ON p.id = s.product_id
   WHERE s.id = ANY('{5,17,42}'::bigint[])
   ORDER BY s.id;
   ```
   Giá: `5 | 2042000.00`, `17 | 4343000.00`, `42 | 732000.00`. Thêm `p.status` vào kết quả là có lý do: SKU 17 thuộc sản phẩm 7 đang `draft`, đúng trường hợp `checkoutReview` phải từ chối. Ứng dụng kiểm `status` trong bộ nhớ chứ không lọc trong `WHERE`, để phân biệt "không tồn tại" với "chưa bán".

</details>

### Bài 2 — Đoán kiểu ⭐

Không chạy, đoán `typeof` của từng giá trị khi đọc bằng `pg` mặc định, rồi chạy để chấm:

```sql
SELECT 1::int AS a, 1::bigint AS b, count(*) AS c, sum(quantity) AS d,
       avg(quantity) AS e, 1.5::float8 AS f, now() AS g
FROM order_items WHERE order_id = 1;
```

<details><summary>Đáp án</summary>

`a` number · `b` string · `c` string (`count` trả `bigint`) · `d` string (`sum(integer)` trả `bigint`) · `e` string (`avg(integer)` trả `numeric`) · `f` number · `g` object (`Date`).

Ba chuỗi trong số đó (`c`, `d`, `e`) đến từ **hàm tổng hợp** trên cột `integer`, tức là bạn không khai kiểu đó ở đâu cả. Đây là lý do mapper phải xử lý kết quả của mọi câu, không chỉ các cột bạn khai `bigint`/`numeric`.

</details>

### Bài 3 — Tìm chỗ lọt phong bì ⭐⭐

Đọc lại [`OrderService.cancelOrder`](../../../src/features/order/service/index.ts) và [`inventory/repository`](../../../src/features/inventory/repository/index.ts). Liệt kê **mọi** vấn đề về ranh giới transaction và tính đúng đắn mà bản PostgreSQL phải sửa. Gợi ý: có ít nhất bốn.

<details><summary>Đáp án (tiêu chí chấm)</summary>

Đạt khi tìm được ≥ 4 trong các ý sau:

1. **Kiểm trạng thái nằm ngoài transaction.** `getOrderById` và kiểm `order_status !== PENDING` chạy **trước** `startSession`. Hôm nay MongoDB có thể vô tình cứu bạn: hai transaction cùng sửa một document sẽ có một cái bị hủy vì write conflict. Nhưng chép nguyên cấu trúc này sang PostgreSQL `READ COMMITTED` thì request hủy thứ hai chỉ **chờ khóa hàng** rồi chạy tiếp, và tồn kho được trả về **hai lần**. Bản PostgreSQL: `findForUpdate(tx, orderId)` (`SELECT ... FOR UPDATE`) bên trong transaction, hoặc `UPDATE orders SET status = 'cancelled' WHERE id = $1 AND status = 'pending'` rồi kiểm `rowCount` trước khi trả kho.
2. **`releaseInventory` không kiểm kết quả.** Nếu không tìm thấy dòng tồn kho, `findOneAndUpdate` trả `null` và vòng lặp vẫn chạy tiếp. Bản PostgreSQL: kiểm `rowCount === 1`, không thì throw.
3. **`cartId: ''`**: reservation gắn với giỏ chứ không với đơn, nên `$pull` theo `cartId` rỗng không gỡ được reservation nào. Bản PostgreSQL: reservation có `order_id`.
4. **Không truyền `skuId`**: giữ và trả hàng theo `productId`. Với sản phẩm nhiều biến thể, trả nhầm biến thể (chính comment trong repository đã cảnh báo).
5. **Không có event**: hủy đơn không báo cho ai (hoàn tiền, email). Bản PostgreSQL: `outbox.enqueue(tx, OrderCancelled…)`.
6. `session?` tùy chọn ở `updateOrderStatus`: lần sau có người gọi mà quên. Bản PostgreSQL: `tx: TxClient` bắt buộc.

</details>

### Bài 4 — Đọc projection như người trực sự cố ⭐⭐

1. Sau khi rebuild ở Thực hành 12.3, projection có **192** shop. DB lab có 200 shop. Tám shop kia đi đâu? Có phải bug không?
2. Viết khối SQL áp dụng event `order.cancelled` (event id 777, đơn 1.000.000đ của shop 2) một cách idempotent. Chạy hai lần. Shop 2 phải thế nào?
3. Nếu event 777 (hủy) đến **trước** event tạo đơn tương ứng thì projection sai thế nào? Đề xuất một thiết kế chịu được.

<details><summary>Đáp án</summary>

1. Không phải bug của projection. DB lab có 8 shop mà **100% đơn bị hủy** (một quirk cố ý của seed). Câu rebuild lọc `status <> 'cancelled'` nên tám shop đó không có hàng nào để `GROUP BY`. Nhưng đây là **câu hỏi sản phẩm**: dashboard nên hiện shop đó với doanh thu 0, hay không hiện? Nếu cần hiện, rebuild bằng `shops LEFT JOIN` và `coalesce(..., 0)`. Bài học: đối soát `FULL JOIN` ở trên sẽ **không** báo lệch, vì cả hai phía cùng thiếu tám shop đó. Đối soát chỉ tốt bằng định nghĩa của nó.
2. ```sql
   WITH first_time AS (
     INSERT INTO processed_events (consumer, event_id) VALUES ('shop_sales', 777)
     ON CONFLICT DO NOTHING
     RETURNING event_id
   )
   UPDATE shop_sales_projection AS p
   SET orders_count = p.orders_count - 1,
       revenue      = p.revenue - 1000000,
       updated_at   = now()
   FROM first_time
   WHERE p.shop_id = 2;
   ```
   Lần 1 `UPDATE 1`, lần 2 `UPDATE 0`. Shop 2 từ `1500 | 28891871000.00` thành `1499 | 28890871000.00` và đứng yên ở đó.
3. Với bộ đếm cộng dồn, hủy đến trước sẽ trừ một đơn **chưa từng được cộng**: số đơn tạm thời thấp hơn thật (và âm với shop mới). Khi event tạo đến sau, tổng lại đúng, nhưng chỉ vì phép cộng giao hoán. Nếu event tạo bị **mất**, sai vĩnh viễn. Thiết kế chịu được: projection **theo từng đơn** (`order_id` khóa chính, `status`, `amount`, `version` lấy từ đơn), mỗi event chỉ áp dụng khi `version` mới hơn bản đang có (`UPDATE ... WHERE version < $v`). Tổng theo shop tính bằng `GROUP BY` trên bảng đó, hoặc một materialized view trên bảng đó. Đạt khi nêu được **khóa theo aggregate + so phiên bản**, không chỉ "sắp xếp event theo id" (outbox không cam kết thứ tự chặt, xem [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md#đảm-bảo-mà-bạn-nhận-được)).

</details>

### Bài 5 — Chọn bậc CQRS ⭐⭐

Với mỗi yêu cầu, chọn bậc 0–3 ở mục 12 và một câu lý do:

1. Trang "Đơn của tôi" của khách: 10 đơn mới nhất kèm ảnh sản phẩm đầu tiên.
2. Dashboard admin: doanh thu toàn sàn theo ngày trong 2 năm, xem vài lần mỗi ngày.
3. Ô tìm kiếm sản phẩm dùng Elasticsearch, phải phản ánh giá mới trong vòng 1 phút.
4. Số "còn lại X sản phẩm" trên trang chi tiết, hiện cho khách trước khi bấm mua.

<details><summary>Đáp án</summary>

1. **Bậc 1.** Query service, một câu với `LATERAL`. Khách vừa đặt đơn phải thấy ngay, nên không được cũ.
2. **Bậc 2.** Materialized view theo ngày, refresh mỗi giờ hoặc mỗi đêm. Câu gốc quét cả bảng `orders`, chạy vài lần mỗi ngày, ai cũng chấp nhận số của "hôm qua".
3. **Bậc 3.** Read model ở hệ thống khác, chỉ cập nhật tăng dần được, nên đi qua outbox → worker → index. Cần đối soát và nút reindex.
4. **Bậc 0 hoặc 1**, đọc thẳng `inventories`. Không cache con số này ở read model. Nhưng nhớ: con số hiển thị **không** phải lời hứa, chỉ có `UPDATE` có điều kiện lúc checkout mới quyết định ([Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md#4-lost-update-bug-làm-bán-quá-tồn-kho)).

Đạt khi 4/4 đúng bậc và lý do nhắc tới **độ tươi chấp nhận được**, không chỉ tới tốc độ.

</details>

### Bài 6 — ADR chọn kiến trúc tầng dữ liệu ⭐⭐⭐

Viết một ADR (Architecture Decision Record) một trang cho việc chuyển feature `order` sang PostgreSQL. Phải có: công cụ (pg / Kysely / Drizzle / ORM), cách truyền transaction, hình dạng `IOrderRepository`, có tách domain model không, read model cho trang danh sách đơn của shop, và cách migration được review.

<details><summary>Đáp án</summary>

Mỗi mục 0–2 điểm, đạt khi ≥ 9/12:

| Mục | 2 điểm khi |
| --- | --- |
| Công cụ | Nêu ≥ 2 truy vấn cụ thể của checkout (`FOR UPDATE`, atomic `UPDATE` có điều kiện, outbox claim) và công cụ xử lý chúng thế nào |
| Transaction | Use-case mở, repository nhận kiểu transaction bắt buộc. Có câu "đã thử truyền `db`/`pool` và `tsc` báo lỗi" |
| Repository | Method theo ý định, trả domain type, không có `any`, không có method danh sách |
| Domain | Nêu quy tắc nào vào `Order` (ví dụ `cancel()`), quy tắc nào để constraint giữ |
| Read model | Chọn bậc có lý do bằng **độ tươi** và **số đo** (số câu SQL, thời gian) |
| Migration | File SQL được review, `lock_timeout`, không `synchronize`/`push` ngoài máy dev, có kế hoạch expand–contract cho đổi tên cột |

</details>

---

## 15. Tự đánh giá

- [ ] Nhìn một vòng lặp có `await` bên trong và đoán được số câu SQL, rồi chứng minh bằng bộ đếm query
- [ ] Giải thích được vì sao `relations`/`with`/`include` khác lazy load, và khi nào lazy load hợp lý
- [ ] Kể được ba chỗ kiểu dữ liệu "đổi chỗ trốn" khi có ORM: `bigint` thành chuỗi, `numeric` qua JSON, tiền tính bằng `number`
- [ ] Tự tay làm lọt một câu ra ngoài transaction, giải thích vì sao pool `max: 1` biến nó thành treo, và vì sao "transaction lồng" là savepoint
- [ ] Đọc DDL mà ORM sinh ra và chỉ được câu nào làm mất dữ liệu
- [ ] Chỉ ra vết rò `condition: any` và bước lọt phong bì trong `createOrder` của repo hiện tại, và nói cách sửa
- [ ] Phát biểu ba luật của unit of work, và khi nào để constraint của PostgreSQL giữ bất biến thay cho domain model
- [ ] Chọn được bậc CQRS cho một màn hình dựa trên **độ tươi** và **số đo**, không theo cảm giác
- [ ] Viết được consumer projection idempotent, câu rebuild và câu đối soát

---

**Tiếp theo:** [Track 8 · Specialized](../8-specialized/): tầng dữ liệu đã có kiến trúc. Giờ là lúc mở rộng PostgreSQL theo chiều khác, với JSONB, full-text search và những cách tổ chức dữ liệu khi một bảng không còn đủ.


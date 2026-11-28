# 01 — JSONB và Full-text search

> Hai chủ đề, một điểm chung: chúng là chỗ Postgres làm được **những việc mà người ta tưởng phải dùng MongoDB hoặc Elasticsearch**.
>
> Nhưng "làm được" không có nghĩa là "nên làm". Phần quan trọng nhất của doc này là hai mục **ranh giới**: khi nào jsonb là đúng, và khi nào Postgres full-text đã hết sức và bạn cần Elasticsearch.

---

## Mục lục

1. [JSONB: toán tử bạn thật sự dùng](#1-jsonb-toán-tử-bạn-thật-sự-dùng)
2. [Index cho JSONB](#2-index-cho-jsonb)
3. [Thiết kế product_attributes](#3-thiết-kế-product_attributes)
4. [Ranh giới: khi nào JSONB là sai](#4-ranh-giới-khi-nào-jsonb-là-sai)
5. [Full-text search: cách nó hoạt động](#5-full-text-search-cách-nó-hoạt-động)
6. [Tìm kiếm tiếng Việt — vấn đề thật](#6-tìm-kiếm-tiếng-việt--vấn-đề-thật)
7. [Trigram: tìm gần đúng và chống lỗi chính tả](#7-trigram-tìm-gần-đúng-và-chống-lỗi-chính-tả)
8. [Khi nào Postgres đủ, khi nào cần Elasticsearch](#8-khi-nào-postgres-đủ-khi-nào-cần-elasticsearch)
9. [Bài tập](#9-bài-tập)

---

## 1. JSONB: toán tử bạn thật sự dùng

### Bốn toán tử truy xuất — nhớ sự khác biệt `>` và `>>`

```sql
-- Dữ liệu mẫu:
-- attributes = {"brand": "Nike", "size": ["S","M","L"], "specs": {"weight": 250}}

attributes -> 'brand'              -- → "Nike"    (jsonb, CÓ dấu ngoặc kép)
attributes ->> 'brand'             -- → Nike      (text, KHÔNG dấu ngoặc kép)
attributes -> 'size' -> 0          -- → "S"       (jsonb)
attributes ->> 'size' -> 0         -- ❌ LỖI: ->> trả text, không chained được
attributes #> '{specs,weight}'     -- → 250       (jsonb, đường dẫn)
attributes #>> '{specs,weight}'    -- → 250       (text, đường dẫn)
```

**Quy tắc dễ nhớ:** một dấu `>` trả **jsonb** (chain tiếp được), hai dấu `>>` trả **text** (kết thúc chuỗi). Đây là lỗi cú pháp phổ biến nhất khi mới dùng jsonb.

Và khi so sánh, nhớ cast:
```sql
WHERE (attributes ->> 'weight')::numeric > 200      -- ✅
WHERE attributes ->> 'weight' > '200'                -- ❌ so sánh CHUỖI: '90' > '200' là TRUE!
```

Cái bẫy so sánh chuỗi này gây bug thật và khó thấy — `'90' > '200'` đúng theo alphabet.

### Ba toán tử kiểm tra — đây là những cái dùng được index

```sql
attributes @> '{"brand": "Nike"}'          -- CHỨA (containment) ⭐ dùng GIN index
attributes ? 'brand'                        -- có KHÓA này?
attributes ?| array['brand','manufacturer'] -- có BẤT KỲ khóa nào?
attributes ?& array['brand','color']        -- có TẤT CẢ khóa?
```

`@>` là toán tử quan trọng nhất — nó là toán tử duy nhất khai thác GIN index tốt cho việc lọc theo giá trị:

```sql
-- ✅ Dùng GIN index
SELECT * FROM products WHERE attributes @> '{"brand": "Nike"}';

-- ❌ KHÔNG dùng GIN index (dù kết quả giống nhau)
SELECT * FROM products WHERE attributes ->> 'brand' = 'Nike';
```

Hai câu trên trả về cùng kết quả nhưng khác nhau hoàn toàn về hiệu năng. Nhớ điều này — nó là khác biệt giữa 2ms và 2 giây.

`@>` cũng lồng được:
```sql
WHERE attributes @> '{"specs": {"ram": 8}}'      -- khớp cả cấu trúc lồng
```

### Hàm hữu dụng

```sql
jsonb_build_object('a', 1, 'b', 2)      -- dựng object (module "Mẫu truy vấn nâng cao" mục 10)
jsonb_agg(...)                           -- gom hàng thành array
jsonb_object_keys(attributes)            -- liệt kê khóa
jsonb_array_elements(attributes->'size') -- bung array thành HÀNG (như $unwind)
jsonb_each_text(attributes)              -- bung thành cặp (key, value)
attributes || '{"new": 1}'::jsonb        -- gộp (merge)
attributes - 'brand'                      -- xóa khóa
jsonb_set(attributes, '{specs,ram}', '16') -- sửa giá trị theo đường dẫn
jsonb_path_query(attributes, '$.size[*]') -- JSONPath (PG12+)
```

`jsonb_array_elements` là tương đương của `$unwind` — hữu ích khi bạn cần lọc theo phần tử của một mảng jsonb:

```sql
-- Sản phẩm nào có size 'M'?
SELECT DISTINCT p.* FROM products p,
  jsonb_array_elements_text(p.attributes -> 'size') AS sz
WHERE sz = 'M';

-- Nhưng cách này TỐT hơn (dùng được index):
SELECT * FROM products WHERE attributes @> '{"size": ["M"]}';
```

Câu thứ hai ngắn hơn, nhanh hơn, và dùng được GIN index. Bài học: **khi bạn thấy mình `unnest` một mảng jsonb để lọc, thường có cách viết bằng `@>`.**

---

## 2. Index cho JSONB

### Ba loại index, ba mức đánh đổi

```sql
-- 1. GIN mặc định (jsonb_ops): hỗ trợ @>, ?, ?|, ?&, và JSONPath @?, @@
CREATE INDEX products_attrs_gin ON products USING gin (attributes);

-- 2. GIN jsonb_path_ops: NHỎ hơn ~30% và nhanh hơn, nhưng chỉ hỗ trợ @>, @?, @@
--    (KHÔNG hỗ trợ toán tử khóa ?, ?|, ?&)
CREATE INDEX products_attrs_path ON products USING gin (attributes jsonb_path_ops);

-- 3. B-tree trên một khóa cụ thể: nhỏ nhất, nhanh nhất, nhưng chỉ một khóa
CREATE INDEX products_brand_idx ON products ((attributes ->> 'brand'));
```

### Chọn loại nào

| Nhu cầu | Index |
| --- | --- |
| Lọc theo nhiều khóa khác nhau, không biết trước khóa nào | GIN mặc định |
| Chỉ dùng `@>` (hoặc JSONPath `@?`/`@@`), không cần `?`, muốn index nhỏ | GIN `jsonb_path_ops` |
| **Một khóa** được query rất nhiều (`brand`) | **B-tree expression** — nhỏ hơn GIN hàng chục lần |
| Khóa đó được query cực nhiều và cần sort | B-tree expression, hoặc **trích ra thành cột thật** |

> **Lời khuyên thực dụng:** nếu một khóa jsonb được query nhiều đến mức bạn phải index riêng cho nó, hãy nghĩ lại — **có lẽ nó nên là một cột thật.** Index expression là giải pháp trung gian, không phải đích đến.

Đây là dấu hiệu chung: khi bạn bắt đầu index từng khóa jsonb, jsonb đã hết vai trò "shape linh hoạt" và đang làm việc của cột.

---

## 3. Thiết kế product_attributes

Nhớ quyết định #1 ở module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md): phương án lai — `categories.attribute_schema` mô tả shape, `products.attributes` chứa dữ liệu.

### Cấu trúc

```sql
-- categories định nghĩa những gì hợp lệ
INSERT INTO categories (code, name, attribute_schema) VALUES
('CLOTHING', 'Quần áo', '{
  "type": "object",
  "required": ["brand", "material"],
  "properties": {
    "brand":    {"type": "string", "filterable": true},
    "material": {"type": "string", "filterable": true},
    "care":     {"type": "string", "filterable": false}
  }
}'),
('ELECTRONICS', 'Điện tử', '{
  "type": "object",
  "required": ["manufacturer"],
  "properties": {
    "manufacturer": {"type": "string", "filterable": true},
    "warranty_months": {"type": "integer", "filterable": true},
    "ram_gb":  {"type": "integer", "filterable": true}
  }
}');
```

Tầng application dùng `zod` (đã có trong dự án) build validator từ `attribute_schema` và validate `attributes` trước khi ghi.

Cờ `filterable` là chi tiết đáng chú ý: nó cho frontend biết thuộc tính nào hiện lên làm bộ lọc, và cho backend biết thuộc tính nào cần index. Nó biến "schema mô tả" thành "schema điều khiển hành vi" — và đó là điều làm phương án lai đáng giá.

### Truy vấn thực tế

```sql
-- Lọc theo nhiều thuộc tính (dùng GIN)
SELECT * FROM products
WHERE category_id = $1
  AND attributes @> '{"brand": "Nike", "material": "Cotton"}'
  AND status = 'published';

-- Đếm số sản phẩm theo từng brand (dữ liệu cho faceted filter)
SELECT attributes ->> 'brand' AS brand, count(*)
FROM products
WHERE category_id = $1 AND status = 'published'
GROUP BY 1 ORDER BY 2 DESC;

-- Lọc theo khoảng số (cần cast)
SELECT * FROM products
WHERE (attributes ->> 'ram_gb')::int >= 8;
```

Câu thứ ba là chỗ jsonb yếu: `(attributes ->> 'ram_gb')::int >= 8` **không** dùng được GIN (GIN chỉ làm containment, không làm so sánh khoảng). Bạn cần B-tree expression index:

```sql
CREATE INDEX products_ram_idx ON products (((attributes ->> 'ram_gb')::int))
  WHERE attributes ? 'ram_gb';
```

Đây là **partial index**, nên query phải lặp lại đúng điều kiện `WHERE` của index thì planner mới dám dùng — nó không tự suy ra "`(attributes->>'ram_gb')::int >= 8` thì chắc chắn có khóa `ram_gb`":

```sql
-- ❌ Không dùng products_ram_idx → Seq Scan
SELECT * FROM products WHERE (attributes ->> 'ram_gb')::int >= 32;

-- ✅ Có thêm predicate của index → Bitmap Index Scan on products_ram_idx
SELECT * FROM products
WHERE attributes ? 'ram_gb'
  AND (attributes ->> 'ram_gb')::int >= 32;
```

Và một cái bẫy ghi: vì index chứa biểu thức `::int`, Postgres phải tính nó cho **mọi** hàng có khóa `ram_gb` lúc `INSERT`/`UPDATE`. Một sản phẩm gửi `{"ram_gb": "8GB"}` hay `{"ram_gb": 8.5}` sẽ làm `INSERT` **fail** với `invalid input syntax for type integer` — index vô tình biến thành một ràng buộc kiểu. Validate ở tầng app (zod) trước khi ghi, và nếu muốn lỗi rõ ràng ở tầng DB thì thêm constraint có tên (lỗi `23514` với tên constraint, thay vì lỗi cast khó hiểu):

```sql
ALTER TABLE products ADD CONSTRAINT products_ram_gb_int_check
  CHECK (NOT attributes ? 'ram_gb' OR (attributes ->> 'ram_gb') ~ '^[0-9]+$');
```

Nhưng nếu bạn phải làm điều này cho 5 thuộc tính số, đó là tín hiệu rõ: những thuộc tính đó nên là cột, hoặc bạn cần EAV/Elasticsearch. **Lọc theo khoảng trên thuộc tính động là điểm yếu cấu trúc của jsonb**, không phải thứ tune được.

---

## 4. Ranh giới: khi nào JSONB là sai

Nhắc lại câu ranh giới từ module [Kiểu dữ liệu](../2-data-modeling/03-data-types.md), giờ với các dấu hiệu cụ thể:

> **jsonb cho dữ liệu bạn đọc lại nguyên khối. Cột cho dữ liệu bạn hỏi câu hỏi về nó.**

### Sáu dấu hiệu bạn đang dùng jsonb sai

| Dấu hiệu | Nghĩa là gì |
| --- | --- |
| Bạn viết `WHERE (data->>'x')::numeric > $1` | `x` cần là **cột** — jsonb không index được khoảng tử tế |
| Bạn muốn `FOREIGN KEY` tới một id trong jsonb | Không làm được. Tách ra cột hoặc bảng |
| Bạn muốn `SUM` một giá trị trong jsonb | Tiền/số lượng phải là cột `numeric` |
| Bạn `ORDER BY` một khóa jsonb | Cần cột hoặc ít nhất expression index |
| **Mọi** hàng đều có **cùng** tập khóa | Đó là một schema cố định. Dùng cột |
| Bạn phải đọc code app để biết trong jsonb có gì | Bạn đã mất tài liệu hóa — đúng cái Postgres cho bạn miễn phí |

Dấu hiệu thứ năm là dấu hiệu quyết định. Nếu 100% sản phẩm loại `CLOTHING` đều có `brand`, `material`, `size` — thì với **loại đó**, cột là đúng. Đó chính là "đường thoát sang phương án B" mà tôi nói ở module [Workshop thiết kế schema](../2-data-modeling/05-schema-design-workshop.md): khi một ngành hàng trở nên quan trọng và shape của nó ổn định, tách bảng con cho nó.

### Ba ca jsonb đúng đắn trong dự án

```sql
-- 1. Thuộc tính động theo ngành hàng (đã bàn ở mục 3)
products.attributes jsonb

-- 2. Payload thô từ payment gateway — bằng chứng khi tranh chấp
payment_transactions.gateway_response jsonb

-- 3. Snapshot chỉ để hiển thị lại, không bao giờ query vào trong
order_shipments.address_snapshot jsonb
```

Ca 2 là ca đẹp nhất: bạn **không bao giờ** query vào trong nó (bạn không viết `WHERE gateway_response @> ...`), nhưng khi khách khiếu nại "tôi đã trả tiền", bạn mở nó ra và có toàn bộ bằng chứng nguyên bản. Đó là jsonb đúng vai: **lưu trữ có giá trị pháp lý, không phải dữ liệu vận hành**.

---

## 5. Full-text search: cách nó hoạt động

### Ba khái niệm

```sql
-- tsvector: văn bản đã được xử lý thành các "lexeme" có trọng số
SELECT to_tsvector('english', 'The running shoes are amazing');
-- → 'amaz':5 'run':2 'shoe':3
--   (bỏ stop word "the","are"; "running"→"run"; "amazing"→"amaz")

-- tsquery: truy vấn tìm kiếm
SELECT to_tsquery('english', 'running & shoes');   -- → 'run' & 'shoe'

-- @@ : toán tử khớp
SELECT to_tsvector('english', 'running shoes') @@ to_tsquery('english', 'run');
-- → true
```

Điểm cốt lõi: cả hai bên đều được **chuẩn hóa** (stemming, bỏ stop word) trước khi so. Nên "running" khớp "run", "shoes" khớp "shoe". Đây là điều `LIKE` không làm được.

### Ba hàm tạo tsquery — chọn đúng cái

```sql
to_tsquery('english', 'run & shoe')            -- cú pháp toán tử, LỖI nếu input sai định dạng
plainto_tsquery('english', 'running shoes')     -- mọi từ AND với nhau, an toàn với input người dùng
websearch_to_tsquery('english', '"running shoes" -kids')  -- ⭐ cú pháp như Google
```

> **Luôn dùng `websearch_to_tsquery` cho input từ người dùng.** Nó không bao giờ throw lỗi khi gặp input lạ, và nó hỗ trợ `"cụm từ chính xác"`, `-loại trừ`, `or`. `to_tsquery` sẽ crash nếu user gõ dấu `&` hay `(`.

Đây là chi tiết thực tế: dùng `to_tsquery` với input người dùng nghĩa là ai đó gõ `áo & ` sẽ làm API của bạn trả 500.

### Cột generated + GIN index — cách làm đúng

Thay thế [`productSchema.index({ product_name: 'text', product_description: 'text' })`](../../../src/features/product/model/index.ts#L124):

```sql
ALTER TABLE products ADD COLUMN search_vector tsvector
  GENERATED ALWAYS AS (
    setweight(to_tsvector('simple', coalesce(name, '')), 'A') ||
    setweight(to_tsvector('simple', coalesce(description, '')), 'B')
  ) STORED;

CREATE INDEX products_search_gin ON products USING gin (search_vector);
```

Ba chi tiết quan trọng:

- **`setweight(..., 'A')` cho tên, `'B'` cho mô tả** → khớp ở tên được xếp hạng cao hơn. Có 4 mức A > B > C > D. Đây là cách bạn nói "tên sản phẩm quan trọng hơn mô tả"
- **`coalesce(..., '')`** bắt buộc — `to_tsvector` với `NULL` trả `NULL`, và `NULL || bất kỳ gì` cũng là `NULL`. Không có `coalesce`, một sản phẩm không có mô tả sẽ có `search_vector = NULL` và **không bao giờ tìm được**
- **`'simple'` không phải `'english'`** — vì đây là tiếng Việt. Xem mục 6

Generated column nghĩa là Postgres tự cập nhật `search_vector` mỗi khi `name` hoặc `description` đổi. Bạn không phải viết trigger, không thể quên.

### Xếp hạng kết quả

```sql
SELECT id, name,
       ts_rank(search_vector, query) AS rank
FROM products, websearch_to_tsquery('simple', $1) query
WHERE search_vector @@ query
  AND status = 'published'
ORDER BY rank DESC
LIMIT 20;
```

Cú pháp `FROM products, websearch_to_tsquery(...) query` là mẹo hay: nó tính tsquery **một lần** và dùng lại ở cả `WHERE` và `ORDER BY`. Không làm vậy, Postgres có thể tính lại nó nhiều lần.

`ts_rank_cd` là biến thể tính cả **khoảng cách giữa các từ** — "áo thun nam" gần nhau được điểm cao hơn cách xa nhau. Chậm hơn một chút, kết quả tốt hơn.

**Cảnh báo hiệu năng (nhắc lại module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md)):** `ORDER BY ts_rank(...)` **không index được** — rank tính động cho từng query. Nếu từ khóa khớp 100.000 sản phẩm, Postgres tính rank cho cả 100.000 rồi sắp. Đây là giới hạn cấu trúc, và nó dẫn tới mục 8.

---

## 6. Tìm kiếm tiếng Việt — vấn đề thật

### Vấn đề 1: không có cấu hình tiếng Việt sẵn

Postgres có `english`, `french`, `russian`... **không có `vietnamese`**. Dùng `'english'` cho tiếng Việt là sai: nó áp stemming tiếng Anh vào từ tiếng Việt, và bỏ stop word tiếng Anh (vô nghĩa với tiếng Việt).

**Giải pháp: dùng `'simple'`.** Nó không stemming, không bỏ stop word — chỉ tách từ và lowercase. Với tiếng Việt (ngôn ngữ không biến hình) đây thực ra khá phù hợp: "áo" và "áo" là cùng một từ, không cần stemming.

### Vấn đề 2: dấu

Người Việt gõ "ao thun" muốn tìm "áo thun". Với `'simple'`, "ao" ≠ "áo" → không tìm được.

**Giải pháp: extension `unaccent`.**

```sql
CREATE EXTENSION IF NOT EXISTS unaccent;

SELECT unaccent('Áo thun nam cổ tròn');
-- → 'Ao thun nam co tron'
```

Nhưng có một trở ngại: `unaccent()` được khai là **stable**, không **immutable** — nên **không dùng được trực tiếp trong generated column hay index**. Postgres sẽ báo lỗi.

Lý do nó chỉ stable: nó đọc từ một file dictionary có thể thay đổi. Nhưng trên thực tế bạn không đổi file đó, nên bọc lại là an toàn:

```sql
CREATE OR REPLACE FUNCTION vn_unaccent(text)
RETURNS text AS $$
  SELECT public.unaccent('public.unaccent'::regdictionary, $1);
$$ LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE;
```

Hai chi tiết trong một dòng, và cả hai đều bắt buộc:

- **Dạng hai tham số** chỉ rõ dictionary — không phụ thuộc dictionary mặc định, đó là điều làm nó tất định.
- **Ghi rõ schema** (`public.unaccent`, `'public.unaccent'::regdictionary`, giả định extension cài ở `public`). Từ PG17, các thao tác bảo trì (`CREATE INDEX`, `REINDEX`, `VACUUM`, `REFRESH MATERIALIZED VIEW`...) chạy hàm với `search_path` bị khóa về `pg_catalog, pg_temp`. Bản không ghi schema `unaccent('unaccent', $1)` chạy được khi bạn gọi tay, nhưng `CREATE INDEX ... (vn_unaccent(name))` báo `function unaccent(unknown, text) does not exist` — và tệ hơn, `pg_dump` → `pg_restore` cũng fail đúng lỗi đó khi dựng lại cột generated. Bạn chỉ phát hiện lúc khôi phục backup.

Cách khác là giữ thân hàm như cũ và gắn `SET search_path = public, pg_temp` vào định nghĩa hàm — `CREATE INDEX` cũng chạy được. Chọn cách nào cũng được; điều quan trọng là **thử `CREATE INDEX` và một vòng dump → restore** trước khi tin hàm của mình.

> ⚠️ **Cảnh báo thật:** nếu bạn nâng cấp Postgres hoặc đổi dictionary `unaccent`, các index dùng hàm này có thể trở nên không nhất quán và cần `REINDEX`. Đây là đánh đổi có ý thức — ghi nó vào file ADR của bạn.

Giờ dùng được trong generated column:

```sql
ALTER TABLE products ADD COLUMN search_vector tsvector
  GENERATED ALWAYS AS (
    setweight(to_tsvector('simple', vn_unaccent(coalesce(name, ''))), 'A') ||
    setweight(to_tsvector('simple', vn_unaccent(coalesce(description, ''))), 'B')
  ) STORED;
```

Và query **phải** áp cùng phép biến đổi:

```sql
WHERE search_vector @@ websearch_to_tsquery('simple', vn_unaccent($1))
```

**Cả hai bên phải qua cùng một hàm.** Quên một bên là tìm không ra gì. Đây là lý do nên bọc query search vào **một** hàm repository duy nhất — cùng lý do với `lower(email)` ở module [Kiểu dữ liệu](../2-data-modeling/03-data-types.md).

### Vấn đề 3: tách từ

Tiếng Việt viết rời: "áo thun" là **một** khái niệm nhưng **hai** token. Postgres tách thành `ao` và `thun` riêng biệt, nên "thun áo" cũng khớp — thứ tự bị mất.

Cách xử lý một phần: dùng `websearch_to_tsquery` với dấu ngoặc kép để tìm cụm chính xác:
```sql
websearch_to_tsquery('simple', '"ao thun"')   -- → phrase search
```

Nhưng nó không giải quyết được vấn đề gốc: Postgres không có từ điển tiếng Việt để biết "áo thun" là một cụm danh từ. Đây là **giới hạn thật** và là một trong những lý do chính đẩy các dự án tiếng Việt sang Elasticsearch (có plugin `vi_analyzer`).

Trước khi kết luận "phải sang Elasticsearch", biết rằng còn vài lựa chọn ở giữa — đều là extension/hạ tầng thêm, nên cân nhắc như một quyết định kiến trúc (ghi ADR):

| Lựa chọn | Giải quyết gì | Lưu ý |
| --- | --- | --- |
| **Tách từ ở tầng app** | Chạy bộ tách từ tiếng Việt (VnCoreNLP, pyvi...) trước khi ghi: `"áo thun nam"` → `"áo_thun nam"`, lưu vào một cột riêng để dựng `tsvector`; query cũng đi qua cùng bộ tách | Không cần extension. Nhưng phải tách **cả hai phía** bằng cùng một phiên bản tokenizer — đổi tokenizer là phải tính lại toàn bộ cột |
| **RUM index** (extension `rum`) | Lưu vị trí từ trong index → `ORDER BY` độ liên quan và phrase search chạy **bằng index**, không phải tính `ts_rank` cho mọi hàng khớp | Index lớn hơn GIN, ghi chậm hơn |
| **ParadeDB `pg_search`** | Index BM25 (cùng thuật toán xếp hạng với Elasticsearch) ngay trong Postgres | Extension bên thứ ba; dịch vụ managed (RDS, Cloud SQL) thường **không** cho cài |
| **PGroonga** | Full-text đa ngôn ngữ dựa trên Groonga, mạnh với ngôn ngữ không tách từ bằng khoảng trắng | Cùng vấn đề về managed service |

---

## 7. Trigram: tìm gần đúng và chống lỗi chính tả

Full-text search khớp **từ hoàn chỉnh**. Nó không giúp khi user gõ sai chính tả, hoặc khi bạn cần `LIKE '%...%'`.

```sql
CREATE EXTENSION IF NOT EXISTS pg_trgm;
```

Trigram cắt **từng từ** thành các đoạn 3 ký tự, sau khi đệm hai khoảng trắng ở đầu và một ở cuối mỗi từ. Hai chuỗi giống nhau khi có nhiều trigram chung:

```sql
SELECT show_trgm('ao thun');
-- → {"  a","  t"," ao"," th","ao ",hun,thu,"un "}

SELECT show_trgm('áo thun');
-- → {0x9381bd,0xd4138f,0xee6f1b,"  t"," th",hun,thu,"un "}
```

Để ý hai điều. Không có trigram nào vắt qua hai từ (không có `'o t'`) — mỗi từ được cắt riêng. Và trigram chứa ký tự có dấu được lưu dưới dạng **mã băm** (`0x...`), nên `'áo'` và `'ao'` không có trigram chung nào ở phần đó. Đó là lý do bên dưới ta so trigram trên `vn_unaccent(name)`, không phải trên `name`.

### Hai ứng dụng

**1. Làm `LIKE '%...%'` dùng được index**

```sql
CREATE INDEX products_name_trgm ON products USING gin (name gin_trgm_ops);

SELECT * FROM products WHERE name ILIKE '%thun%';   -- ✅ giờ dùng được index!
```

Đây là câu trả lời cho lý do #3 ở module [Index và EXPLAIN](../5-performance/01-indexing-and-explain.md) mục 7 ("`LIKE` bắt đầu bằng `%` vô dụng"). Trigram index giải quyết được.

**2. Tìm gần đúng (fuzzy) — chống lỗi chính tả**

Với tiếng Việt, so trigram trên chuỗi **đã bỏ dấu** — nếu không, `similarity('áo thun', 'ao thnu')` chỉ được `0.14` (dưới ngưỡng), còn sau `vn_unaccent` là `0.45`. Index cũng phải dựng trên đúng biểu thức đó:

```sql
CREATE INDEX products_name_unaccent_trgm ON products
  USING gin (vn_unaccent(name) gin_trgm_ops);

SELECT name, similarity(vn_unaccent(name), vn_unaccent($1)) AS sim
FROM products
WHERE vn_unaccent(name) % vn_unaccent($1)  -- % = "tương tự" (theo ngưỡng pg_trgm.similarity_threshold)
ORDER BY sim DESC
LIMIT 10;
```

User gõ "ao thnu nam" (đánh máy sai) vẫn tìm ra "Áo thun nam ...", và `EXPLAIN` cho thấy `Bitmap Index Scan on products_name_unaccent_trgm`. Đây là tính năng mà full-text search **không** làm được, và nó cải thiện đáng kể trải nghiệm tìm kiếm thật.

Điều chỉnh độ nhạy:
```sql
SET pg_trgm.similarity_threshold = 0.3;    -- mặc định 0.3; thấp hơn = khoan dung hơn
```

### Kết hợp cả hai: chiến lược tìm kiếm nhiều tầng

Đây là mẫu thực dụng cho một ô tìm kiếm thật:

```sql
WITH q AS (
  SELECT websearch_to_tsquery('simple', vn_unaccent($1)) AS tsq,
         vn_unaccent($1)                                AS plain
),
-- Tầng 1: full-text (chính xác, xếp hạng tốt) — SẮP theo rank TRƯỚC khi cắt LIMIT
fts AS (
  SELECT p.id, p.name, ts_rank(p.search_vector, q.tsq) AS score, 1 AS tier
  FROM products p, q
  WHERE p.search_vector @@ q.tsq AND p.status = 'published'
  ORDER BY score DESC, p.id
  LIMIT 20
),
-- Tầng 2: trigram — chỉ chạy khi tầng 1 có ít hơn 5 kết quả
fuzzy AS (
  SELECT p.id, p.name, similarity(vn_unaccent(p.name), q.plain) AS score, 2 AS tier
  FROM products p, q
  WHERE vn_unaccent(p.name) % q.plain AND p.status = 'published'
    AND (SELECT count(*) FROM fts) < 5
  ORDER BY score DESC, p.id
  LIMIT 20
)
SELECT id, name, score, tier FROM (
  SELECT * FROM fts
  UNION ALL
  -- khử trùng: sản phẩm đã có ở tầng 1 thì không lấy lại ở tầng 2
  SELECT * FROM fuzzy f WHERE NOT EXISTS (SELECT 1 FROM fts WHERE fts.id = f.id)
) t
ORDER BY tier, score DESC, id      -- tầng trước, điểm cao trước
LIMIT 20;
```

Ba lỗi hay gặp khi viết câu này, và vì sao bản trên tránh được:

- **`LIMIT` không có `ORDER BY`** trong CTE nghĩa là lấy 20 hàng *bất kỳ* khớp, không phải 20 hàng tốt nhất. Xếp hạng phải xảy ra **trước** khi cắt
- **`DISTINCT ON (id) ... ORDER BY id`** để khử trùng sẽ bắt kết quả cuối sắp theo `id` — toàn bộ công xếp hạng bị vứt. Khử trùng bằng `NOT EXISTS`, rồi mới sắp theo `tier, score`
- **Tầng 2 lọc trên `vn_unaccent(name)`** nên cần index trên **đúng biểu thức đó** (`products_name_unaccent_trgm` ở trên). Index `gin (name gin_trgm_ops)` không giúp gì

**Phải thấy** khi `EXPLAIN (ANALYZE)` (thử trên bảng 50.000 sản phẩm tên tiếng Việt):
- Từ khóa có kết quả (`'áo thun'`): mọi hàng là `tier = 1`; nhánh tầng 2 có `One-Time Filter: ((InitPlan ...).col1 < 5)` và các node bên dưới là `(never executed)` — tầng 2 không tốn gì
- Từ khóa gõ sai (`'ao thnu nam co tron'`): tầng 1 trả 0 hàng, tầng 2 chạy qua `Bitmap Index Scan on products_name_unaccent_trgm`

Ý tưởng: ưu tiên kết quả chính xác; chỉ khi không đủ mới hạ tiêu chuẩn xuống tìm gần đúng. Nó cho trải nghiệm "không bao giờ trả về 0 kết quả" mà vẫn giữ chất lượng khi có kết quả tốt.

---

## 8. Khi nào Postgres đủ, khi nào cần Elasticsearch

Dự án đã có tài liệu về Elasticsearch ([thiết kế kiến trúc Elasticsearch](../../15.%20elasticsearch-architecture-design.md), [hướng dẫn triển khai Elasticsearch](../../16.%20elasticsearch-implementation-guide.md)). Đây là phần giúp bạn quyết định **có thật sự cần nó không** — và câu trả lời thẳng thắn hơn bạn tưởng.

### Postgres full-text đủ khi

| Điều kiện | Ngưỡng thực tế |
| --- | --- |
| Số document | Dưới ~1 triệu sản phẩm |
| Kiểu tìm kiếm | Khớp từ khóa + filter đơn giản |
| Yêu cầu ranking | Cơ bản (`ts_rank` + trọng số cột) |
| Faceted filter | Vài facet, `GROUP BY` chịu được |
| Độ trễ chấp nhận | Dưới 200ms cho từ khóa phổ biến |
| Team | Nhỏ, không muốn thêm hạ tầng phải vận hành |

**Lợi ích rất thật của việc ở lại Postgres:** dữ liệu tìm kiếm **luôn nhất quán tuyệt đối** với dữ liệu nghiệp vụ (cùng transaction!), không có sync lag, không có một hệ thống nữa để monitor, backup, và nâng cấp. Đây không phải lợi ích nhỏ — đồng bộ hai hệ thống là nguồn bug và công việc vận hành liên tục.

### Cần Elasticsearch khi

| Dấu hiệu | Vì sao Postgres không theo được |
| --- | --- |
| Trên vài triệu document và tìm kiếm là tính năng cốt lõi | GIN index lớn, `ts_rank` không index được → sắp xếp trở thành nút cổ chai |
| Cần **relevance tuning** nghiêm túc: boost theo field, decay theo thời gian, personalization | `ts_rank` cho ít cần điều khiển |
| Faceted search nhiều chiều, đếm chính xác trên mọi facet | Mỗi facet là một `GROUP BY` — chi phí cộng dồn |
| Autocomplete/suggest độ trễ dưới 50ms | Cần completion suggester chuyên dụng |
| **Phân tích tiếng Việt tử tế** (tách từ ghép) | ⭐ Đây thường là lý do quyết định — ES có plugin, Postgres không |
| Aggregation phân tích trên dữ liệu tìm kiếm | ES aggregation framework mạnh hơn nhiều |
| Cần scale tầng tìm kiếm độc lập với DB giao dịch | Tách được tải đọc nặng ra khỏi DB chính |

### Khuyến nghị cho dự án này

> **Bắt đầu với Postgres full-text. Chuyển sang Elasticsearch khi bạn có bằng chứng đo được rằng cần.**

Lý do — và đây là lời khuyên nghề nghiệp thật:

1. **Bạn đang học Postgres.** Làm full-text bằng Postgres dạy bạn nguyên lý (tokenize, stemming, ranking, index ngược) mà bạn sẽ mang sang ES. Học ES trước khi hiểu nguyên lý là học cách gọi API, không phải học tìm kiếm.
2. **Nhất quán dữ liệu là miễn phí khi ở cùng DB.** Với ES, bạn phải giải bài toán sync (CDC, dual-write, hay outbox — nhớ module [Transaction và concurrency](../4-transactions/01-transactions-and-concurrency.md) mục 12) và bài toán đó không đơn giản.
3. **Ngưỡng chuyển đổi là con số đo được, không phải cảm giác.** Đặt ngưỡng cụ thể trong ADR của bạn: *"chuyển sang ES khi p95 latency của endpoint search > 300ms, hoặc khi có > 500.000 sản phẩm published"*. Có ngưỡng nghĩa là bạn sẽ biết chính xác khi nào phải hành động, thay vì tranh luận cảm tính.

Và khi bạn chuyển: **Postgres vẫn là nguồn sự thật**, ES chỉ là index đọc. Đừng bao giờ để ES thành nơi lưu dữ liệu chính — nó không có transaction, không có FK, và có thể mất dữ liệu khi reindex.

---

## 9. Bài tập

### Bài 1 — JSONB cơ bản

Với `products.attributes`, viết query:

1. Tìm mọi sản phẩm `brand = 'Nike'` bằng **hai** cách (`@>` và `->>`). `EXPLAIN` cả hai. **Giải thích chênh lệch.**
2. Đếm số sản phẩm theo từng `brand` (dữ liệu cho faceted filter)
3. Tìm sản phẩm có `ram_gb >= 8` (nhớ cast, và tự tìm hiểu vì sao GIN không giúp)
4. Liệt kê mọi khóa xuất hiện trong `attributes` của một category, kèm số lần xuất hiện (gợi ý: `jsonb_object_keys`)
5. Cập nhật một khóa lồng bên trong mà không ghi đè cả object (gợi ý: `jsonb_set`)

<details><summary>Đáp án</summary>

```sql
SELECT id FROM products WHERE attributes @> '{"brand":"Nike"}';
SELECT id FROM products WHERE attributes ->> 'brand' = 'Nike';

SELECT attributes ->> 'brand' AS brand, count(*)
FROM products WHERE jsonb_typeof(attributes -> 'brand') = 'string'
GROUP BY 1;

SELECT id FROM products
WHERE CASE WHEN jsonb_typeof(attributes -> 'ram_gb') = 'number'
           THEN (attributes ->> 'ram_gb')::numeric >= 8
           ELSE false END;

SELECT k.key, count(*)
FROM products p
CROSS JOIN LATERAL jsonb_object_keys(p.attributes) AS k(key)
WHERE p.category_id = 1
GROUP BY k.key;

UPDATE products
SET attributes = jsonb_set(attributes, '{dimensions,width}', '12'::jsonb, true)
WHERE id = 1 AND jsonb_typeof(attributes -> 'dimensions') = 'object';
```

Hai cách tìm Nike tương đương trên dữ liệu có brand kiểu chuỗi. GIN phục vụ containment, còn phép so sánh trích chuỗi có thể dùng B-tree biểu thức. Phạm vi số nên cân nhắc cột có kiểu số hoặc index B-tree trên biểu thức số chuẩn hóa. `jsonb_set` tạo được khóa cuối khi các khóa cha đã tồn tại. [Tài liệu PostgreSQL 18 về index JSONB](https://www.postgresql.org/docs/18/datatype-json.html#JSON-INDEXING)

</details>

### Bài 2 — Đo chi phí ba loại index jsonb

Với 500.000 sản phẩm có `attributes`:

```sql
-- Tạo cả ba, so kích thước:
CREATE INDEX a ON products USING gin (attributes);
CREATE INDEX b ON products USING gin (attributes jsonb_path_ops);
CREATE INDEX c ON products ((attributes ->> 'brand'));

SELECT relname, pg_size_pretty(pg_relation_size(oid))
FROM pg_class WHERE relname IN ('a','b','c');
```

Rồi đo tốc độ cho ba loại query: `@> '{"brand":"Nike"}'`, `? 'brand'`, `->>'brand' = 'Nike'`.

Lập bảng 3×3. Kết luận: khi nào dùng loại nào? Và **đo cả thuế ghi**: `INSERT` 10.000 hàng với mỗi loại index.

<details><summary>Đáp án</summary>

| Điều kiện | GIN mặc định | GIN path_ops | B-tree biểu thức brand |
| --- | --- | --- | --- |
| `@>` | Hỗ trợ | Hỗ trợ | Cần query khác dùng biểu thức brand |
| `?` | Hỗ trợ | Không hỗ trợ | Không hỗ trợ |
| `->>'brand' = ...` | Không hỗ trợ trực tiếp | Không hỗ trợ trực tiếp | Hỗ trợ |

“Hỗ trợ” là index có thể dùng cho điều kiện, còn planner có thể chọn quét bảng nếu khớp phần lớn dữ liệu. Đo insert trên các bản sao cùng dữ liệu và mỗi bản chỉ có một index ứng viên, thêm bản đối chứng không có index. So thời gian ghi, kích thước và thời gian đọc ở cùng selectivity.

</details>

### Bài 3 — Full-text search tiếng Việt (⭐ bài chính doc này)

Cài đầy đủ:

- [ ] Extension `unaccent` và hàm `vn_unaccent` immutable
- [ ] Cột `search_vector` generated, có `setweight` cho tên và mô tả
- [ ] GIN index (cân nhắc partial: chỉ `status = 'published'`)
- [ ] Hàm repository nhận từ khóa, trả kết quả xếp hạng

Test đủ 6 ca — **mỗi ca phải trả về đúng sản phẩm**:
```
"áo thun"   → khớp chính xác
"ao thun"   → không dấu
"AO THUN"   → hoa
"thun áo"   → sai thứ tự (nó có khớp không? bạn muốn nó khớp không?)
"ao thnu"   → sai chính tả (cần trigram — bài 4)
"áo -nam"   → loại trừ (websearch syntax)
```

Với mỗi ca, `EXPLAIN (ANALYZE)` và kiểm tra GIN index có được dùng.

**Câu hỏi bẫy:** tạo một sản phẩm có `description = NULL` và tìm nó bằng tên. Có ra không? Nếu không, bạn đã quên `coalesce` — sửa và hiểu vì sao.

<details><summary>Đáp án</summary>

Trong biểu thức tạo vector, bọc cả tên và mô tả bằng `coalesce(col, '')` trước chuẩn hóa. Dùng cùng hàm chuẩn hóa và cấu hình từ vựng khi tạo query. Với `websearch_to_tsquery` không có dấu nháy kép, hai từ thường nối AND, nên sai thứ tự vẫn khớp. Dấu nháy kép yêu cầu cụm từ. `ao thnu` cần phương án gần đúng. `áo -nam` yêu cầu từ `áo` và loại dòng có từ `nam`. Dùng kết quả 6 fixture để kiểm tra, và kiểm tra plan có dùng GIN khi đủ dữ liệu và đủ chọn lọc.

</details>

### Bài 4 — Trigram

- [ ] Cài `pg_trgm`, tạo GIN trigram index trên `name`
- [ ] Chứng minh `ILIKE '%thun%'` dùng được index (EXPLAIN trước/sau)
- [ ] Cài tìm gần đúng với `similarity()`, test với 5 từ khóa gõ sai
- [ ] Thử các ngưỡng `similarity_threshold` khác nhau (0.1 / 0.3 / 0.5) — ngưỡng nào cho kết quả tốt nhất với dữ liệu của bạn?
- [ ] Cài chiến lược hai tầng ở mục 7 và đo latency

<details><summary>Đáp án</summary>

Dùng `CREATE INDEX products_name_trgm_idx ON products USING gin (name gin_trgm_ops);`. Với từ đủ dài và đủ chọn lọc, `ILIKE '%thun%'` có thể dùng bitmap scan qua index. Tìm gần đúng với `WHERE name % $1` rồi xếp `ORDER BY similarity(name, $1) DESC, id`. Dùng toán tử `%` để planner có điều kiện truy cập index. Hạ ngưỡng tăng khả năng tìm đúng từ gõ sai nhưng cũng thêm kết quả nhiễu. Đo tỷ lệ tìm đúng và latency trên cùng bộ từ thử. Nếu tìm kiếm đã chuẩn hóa dấu, index và biểu thức lọc phải cùng dùng dạng chuẩn hóa.

</details>

### Bài 5 — Benchmark: khi nào Postgres hết sức

Đây là bài tập **kỹ sư senior** — nó cho bạn dữ liệu để ra quyết định kiến trúc.

1. Sinh 100.000 sản phẩm với tên và mô tả tiếng Việt thật (ghép từ danh sách từ)
2. Đo p50/p95/p99 latency cho: từ khóa hiếm, từ khóa phổ biến (khớp >10% dữ liệu), từ khóa phổ biến + 3 filter
3. Tăng lên 500.000 → đo lại
4. Tăng lên 2.000.000 → đo lại
5. Vẽ đồ thị latency theo số document

Rồi trả lời:
- Ở mốc nào p95 vượt 300ms?
- Query nào chậm nhất, và **vì sao**? (gợi ý: xem `ORDER BY ts_rank` trong EXPLAIN)
- Với dữ liệu này, bạn đặt ngưỡng chuyển sang Elasticsearch ở đâu?

Nộp kết quả vào file ADR của bạn. **Đây là cách một quyết định kiến trúc nên được ra: bằng số đo, không bằng ý kiến.**

<details><summary>Đáp án</summary>

Chạy cùng bộ truy vấn ở ba kích thước, với số query, warm-up và concurrency cố định. Ghi p50/p95/p99 cùng số ứng viên khớp. Query phổ biến thường phải tính rank và xếp nhiều ứng viên trước LIMIT. So số hàng ở node trước Sort với query hiếm. Ngưỡng đổi kiến trúc là mốc workload đại diện vi phạm SLO bền vững sau khi đã thử lọc, index và giới hạn hợp lý. Báo đúng mốc đo được. Nếu mọi mốc còn dưới 300 ms, chưa xác định được ngưỡng từ thí nghiệm.

</details>

### Tiêu chí tự đánh giá

- [ ] Nói được khác biệt `->` và `->>`, và khi nào phải cast
- [ ] Giải thích được vì sao `@>` dùng được GIN mà `->>` thì không
- [ ] Kể được 6 dấu hiệu jsonb đang bị dùng sai
- [ ] Biết vì sao phải bọc `unaccent` thành hàm `IMMUTABLE`, và rủi ro của việc đó
- [ ] Biết vì sao `coalesce` là bắt buộc trong `to_tsvector`
- [ ] Biết vì sao dùng `websearch_to_tsquery` cho input người dùng
- [ ] Giải thích được vì sao `ORDER BY ts_rank` không index được
- [ ] Nêu được 3 điều kiện cụ thể để chuyển sang Elasticsearch, kèm ngưỡng số

---

**Tiếp theo:** các module L5 khác trong [Track 8](./README.md), và [checklist tổng hợp](../reference/02-checklists-and-interview.md) để tự đánh giá.

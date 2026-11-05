# Labs — môi trường thực hành

> Không có phòng lab thì không có expert. Mọi tài liệu trong thư mục này giả định bạn **đã dựng xong DB thực hành** và đang gõ lệnh song song khi đọc.

---

## Vì sao cần DB riêng để thực hành

Ba lý do, và cả ba đều quan trọng:

**① Bạn cần dữ liệu lớn từ ngày đầu.** Trên 100 hàng, *mọi* query đều nhanh và *mọi* index đều vô dụng. Bạn sẽ học ra kết luận sai. DB này có **~1,3 triệu hàng** — đủ để `EXPLAIN` nói lên điều gì đó thật.

**② Bạn cần được phép phá.** Phương pháp học hiệu quả nhất cho database là cố tình làm sai rồi quan sát. Bạn không làm thế trên DB dự án được.

**③ Bạn cần dữ liệu tất định.** Seed dùng `setseed()` nên chạy lại bao nhiêu lần cũng ra **y hệt** — đáp án bài tập của bạn khớp được với đáp án tham chiếu.

---

## Dựng trong 15 phút

→ **[01-setup.md](./01-setup.md)**

---

## Nội dung DB thực hành

9 bảng, rút gọn từ chính dự án này nên kiến thức chuyển thẳng sang được:

```
categories ──< products ──< skus ──┬──1 inventories
                  │                 └──< order_items >── orders ──< customers
                  └──< reviews                              │
shops ──< products                                          └── shops
```

| Bảng | Số hàng | Có gì đặc biệt để luyện tập |
| --- | --- | --- |
| `categories` | 12 | — |
| `shops` | 200 | — |
| `customers` | 50.000 | **~10% có `city = NULL`** — để luyện bài NULL |
| `products` | 20.000 | 3 trạng thái; **~3% xóa mềm** (`deleted_at`) |
| `skus` | 50.000 | 1–4 biến thể mỗi sản phẩm |
| `inventories` | 50.000 | **~8% hết hàng** (`stock_on_hand = 0`) |
| `orders` | 300.000 | 5 trạng thái, trải 18 tháng |
| `order_items` | 750.000 | Có `line_total` là **generated column** · **5.474 dòng có `sku_id = NULL`** |
| `reviews` | 80.000 | **~25% `comment` là NULL** |

Những chỗ in đậm là **cố tình** — chúng là nguyên liệu cho các bài tập về `NULL`, xóa mềm, partial index và hết hàng.

### Các con số đã được kiểm chứng

Seed đã được **chạy thật** trên PostgreSQL 18. Dùng bảng này để tự chấm bài tập:

| Sự kiện | Con số chính xác | Phục vụ bài học |
| --- | ---: | --- |
| Khách hàng có `city IS NULL` | 5.000 | Bẫy `WHERE` loại bỏ NULL |
| Review có `comment IS NULL` | 20.000 | `count(*)` vs `count(col)` |
| Dòng đơn có `sku_id IS NULL` | 5.474 | **Bẫy `NOT IN`** |
| SKU **chưa từng** được bán | 10.000 | Anti-join |
| Sản phẩm **chưa từng** được bán | 4.000 | Anti-join qua 2 bảng |
| SKU hết hàng (`stock_on_hand = 0`) | 4.199 | Lọc tồn kho |
| Sản phẩm đã xóa mềm | 606 | `deleted_at IS NULL` |
| Tích Descartes `orders × shops` | 60.000.000 | Quy mô CROSS JOIN |
| Kích thước DB | ~208 MB | |

> Nếu bài tập của bạn ra số khác bảng này, **không phải bạn sai** — hãy kiểm tra xem seed đã chạy đủ chưa (`02-seed-data.sql` phải chạy tới dòng `ANALYZE`).

### Đặc điểm dữ liệu cần biết

Seed sinh dữ liệu bằng công thức số học (`g % 25`, `1 + g % 50000`...), nên dữ liệu **đều đặn hơn đời thật rất nhiều**. Biết trước các đặc điểm dưới đây, bạn sẽ không hoang mang khi gặp hòa hạng, cột toàn số giống nhau, hay một nhóm ra 0:

| Đặc điểm | Con số kiểm chứng | Hệ quả khi làm bài |
| --- | --- | --- |
| Mỗi shop có **đúng 1.500 đơn** | 200 shop × 1.500 | "Shop nhiều đơn nhất" → 200 shop hòa nhau. Xếp hạng theo **doanh thu** thì khác nhau (192 shop có đơn `delivered`: từ ~4,2 tỷ tới ~25,4 tỷ) |
| Mỗi khách có **đúng 6 đơn** | 50.000 khách × 6 | Mọi khách đều đã mua; "khách chưa có đơn" luôn ra 0 |
| Mỗi sản phẩm có **đúng 4 review, cùng một rating** | 20.000 sản phẩm × 4 | Không có sản phẩm nào thiếu review; `avg(rating)` của sản phẩm luôn là số nguyên; "review mới nhất" của một sản phẩm cũng có cùng rating với mọi review khác của nó |
| Mọi `placed_at` (và `reviews.created_at`) có **cùng một giờ trong ngày** | 1 giá trị giờ duy nhất | Chỉ khác nhau theo **ngày**, nên `ORDER BY placed_at` có rất nhiều hàng hòa. Báo cáo "theo giờ trong ngày" chỉ ra một cột |
| Ngày tuyệt đối **không cố định** | `placed_at = now() - N ngày` lúc seed, trải 541 ngày | Luôn tính thời gian **tương đối so với `max(placed_at)`**, đừng so với `now()` |
| **Mọi** đơn `cancelled` thuộc khách **TP.HCM** và chỉ **8 shop** | 12.000 đơn hủy; shop 1, 26, 51, 76, 101, 126, 151, 176 | Tỷ lệ hủy theo thành phố khách: TP.HCM 20%, nơi khác 0%. Theo shop thì cực đoan hơn: 8 shop đó hủy **100%** (không có đơn nào khác, nên doanh thu `NULL`/0), 192 shop còn lại hủy **0%** |
| **10.000 SKU chưa từng bán** | `id` 40.001 → 50.000 | Nguyên liệu cho anti-join |
| **5.000 khách `city IS NULL`** | `id` chia hết cho 10 | Bẫy `WHERE city <> ...` |
| **5.474 dòng đơn `sku_id IS NULL`** | `id` chia hết cho 137 | Bẫy `NOT IN` |

> Những đặc điểm này **có chủ đích hoặc chấp nhận được** cho việc học. Chúng chỉ trở thành vấn đề nếu bạn đặt câu hỏi "top 1" dựa trên chúng. Khi một câu hỏi ra kết quả hòa đến khó tin, kiểm tra bảng này trước khi nghi ngờ câu SQL của mình.

---

## Hai điều schema này CỐ TÌNH làm khác production

Đọc kỹ, vì nếu không bạn sẽ tưởng tôi mâu thuẫn với [track 2 · Data Modeling](../2-data-modeling/).

**① Khóa chính là `bigint`, không phải `uuid`.**
Lý do thuần thực dụng: khi luyện tập bạn gõ `WHERE id = 42` hàng trăm lần. Gõ `WHERE id = 'a3f1b2c4-...'` hàng trăm lần thì mệt và dễ sai. Production vẫn nên dùng `uuid` với lý do đã nêu ở [doc kiểu dữ liệu](../2-data-modeling/03-data-types.md#3-khóa-chính-uuid-vs-bigint-identity).

**② Thiếu index một cách có chủ đích.**
Schema chỉ có index phục vụ **tính đúng đắn** (PK, UNIQUE, partial unique). **Không có** index phục vụ hiệu năng.

Đó không phải thiếu sót — đó là **thiết kế bài tập**. Ở [track 5 · Performance](../5-performance/) bạn sẽ tự đo query chậm, tự thêm index, tự đo lại. Nếu tôi thêm sẵn index, bạn mất luôn phần học giá trị nhất.

> **Bài học ẩn trong chính điều này:** một schema "đúng" phụ thuộc vào **mục đích**. Schema tối ưu cho việc học khác schema tối ưu cho production. Nhận ra được điều đó là một phần của việc trở thành expert.

---

## Quy ước khi làm bài tập

1. **Gõ tay, không copy.** Trí nhớ cơ bắp là thật, và lỗi gõ sai dạy bạn đọc thông báo lỗi.
2. **`EXPLAIN` trước khi chạy** với mọi query bạn nghĩ sẽ chậm. Đoán trước plan, rồi kiểm chứng — đây là cách rèn năng lực **dự đoán** ở [ROADMAP mục 1](../ROADMAP.md#1-expert-nghĩa-là-gì--định-nghĩa-thành-thật).
3. **Cố tình làm sai** ít nhất một lần mỗi buổi. Đọc thông báo lỗi đầy đủ.
4. **Ghi lại số đo.** "Nhanh hơn" không phải kết quả; "từ 840ms xuống 12ms" mới là.

---

## Dựng lại từ đầu

Khi nào cũng làm được, và nên làm sau mỗi lần bạn phá hỏng gì đó:

```bash
psql "$LAB_URL" -f seed/01-schema.sql
psql "$LAB_URL" -f seed/02-seed-data.sql
psql "$LAB_URL" -f seed/99-verify.sql     # tự chấm: mọi dòng phải ✅
```

Mất khoảng 20–60 giây tùy máy. Đừng ngại phá — dựng lại rẻ.

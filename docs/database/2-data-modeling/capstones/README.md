# Capstone thiết kế — bốn nghiệp vụ không phải e-commerce

> Track 2 dạy bạn thiết kế **một** hệ thống: sàn thương mại điện tử của dự án này. Đó là bài học tốt, nhưng nó có một điểm mù: bạn đã đọc lời giải trước khi tự giải.
>
> Bốn capstone ở đây đổi luật chơi. Mỗi bài là một nghiệp vụ **bạn chưa từng thấy schema của nó**, một bản mô tả mơ hồ như product owner thật hay viết, và một rubric chấm điểm. Lời giải tham khảo nằm cuối bài, giấu trong `<details>`. Chỉ mở nó **sau khi** bạn đã nộp bài cho chính mình.

---

## Mục lục

1. [Vì sao cần capstone ở domain khác](#1-vì-sao-cần-capstone-ở-domain-khác)
2. [Bốn bài và thứ nó dạy](#2-bốn-bài-và-thứ-nó-dạy)
3. [Quy trình 10 bước — mang theo vào mọi bài](#3-quy-trình-10-bước--mang-theo-vào-mọi-bài)
4. [Bộ bài nộp chuẩn](#4-bộ-bài-nộp-chuẩn)
5. [Rubric chung](#5-rubric-chung)
6. [Cách tự chấm cho trung thực](#6-cách-tự-chấm-cho-trung-thực)

---

## 1. Vì sao cần capstone ở domain khác

Có một khác biệt lớn giữa **hiểu một thiết kế** và **tạo ra được một thiết kế**.

Hãy nghĩ tới việc học nấu ăn. Đọc kỹ một công thức phở, nấu theo từng bước, ra bát phở ngon — đó là **hiểu**. Đứng trước tủ lạnh có thịt gà, nấm và miến, không có công thức nào, rồi nấu ra một món ăn được — đó là **tạo ra**. Kỹ năng thứ hai mới là thứ người ta gọi là "biết nấu ăn".

Track 2 cho bạn công thức phở. Capstone là cái tủ lạnh.

Ba thứ chỉ học được khi đổi domain:

| Thứ | Vì sao e-commerce không dạy được |
| --- | --- |
| **Hỏi đúng câu trước khi vẽ** | Bạn đã biết sàn TMĐT hoạt động thế nào, nên không bao giờ phải hỏi. Ở domain lạ, bỏ sót một câu hỏi là thiết kế sai từ gốc |
| **Nhận ra pattern dưới lớp vỏ khác** | "Giữ chỗ phòng khách sạn" và "giữ hàng trong giỏ" là cùng một bài toán. Bạn chỉ thấy điều đó khi gặp nó lần thứ hai, ở chỗ khác |
| **Bất biến mà bạn chưa từng gặp** | Hai lịch đặt không được chồng nhau. Tổng nợ luôn bằng tổng có. Tenant A không bao giờ được đọc dữ liệu tenant B. Mỗi domain có một bất biến "linh hồn", và schema giỏi là schema bảo vệ được nó |

---

## 2. Bốn bài và thứ nó dạy

| # | Capstone | Bất biến linh hồn | Pattern master học được | Làm khi |
| --- | --- | --- | --- | --- |
| 1 | [**Đặt phòng khách sạn**](./01-booking.md) | Hai lượt đặt cùng phòng **không được chồng thời gian** | `EXCLUDE` + range type · giữ chỗ có hạn · giá theo thời điểm | Xong track 2 |
| 2 | [**Ví điện tử — sổ cái kép**](./02-ledger.md) | Mỗi giao dịch: **tổng nợ = tổng có**. Số dư không bao giờ được tự sửa | Double-entry · bảng bất biến (append-only) · số dư là dữ liệu dẫn xuất · idempotency | Xong track 2 *(phần đồng thời cần track 4)* |
| 3 | [**SaaS nhiều khách hàng**](./03-multi-tenant.md) | Tenant A **không bao giờ** thấy dữ liệu tenant B, kể cả khi code có bug | `tenant_id` trong khóa · FK tổng hợp · Row-Level Security · audit log | Xong track 2 |
| 4 | [**Mạng xã hội — news feed**](./04-social-feed.md) | Feed phải nhanh với người có 5 triệu follower **lẫn** người có 50 | Đồ thị quan hệ · read model · fan-out on write vs on read · cây bình luận | Xong track 5 *(cần đọc `EXPLAIN`)* |

**Thứ tự gợi ý:** 1 → 2 → 3 → 4. Bài 1 gần với e-commerce nhất (giữ chỗ ≈ giữ hàng), nên là bước đệm. Bài 4 là bài duy nhất mà quyết định thiết kế phụ thuộc vào **số đo hiệu năng**, nên để cuối.

Không bắt buộc làm cả bốn để lên L2. **Làm ít nhất một bài, đạt rubric ≥ 14/20.** Nhưng mỗi bài bạn làm thêm là một pattern mới nằm sẵn trong đầu khi gặp hệ thống thật.

---

## 3. Quy trình 10 bước — mang theo vào mọi bài

[Mục 15 của Database diagram](../02-database-diagram.md#15-phương-pháp-tự-dựng-diagram-cho-dự-án-mới) cho bạn bảy bước để dựng diagram. Bảy bước đó đủ để vẽ. Chưa đủ để **thiết kế**. Quy trình dưới đây thêm ba bước mà người thiết kế giỏi luôn làm và người mới hay bỏ: **bất biến**, **vòng đời**, **khối lượng**. Thêm vào đó là bước 0, hỏi trước khi làm, và bước cuối, tự phá.

```
0. HỎI          Liệt kê câu hỏi cho product owner. Ghi lại giả định bạn tự đặt.
1. DANH TỪ      Gạch chân danh từ → ứng viên thực thể. Loại ứng viên giả.
2. QUAN HỆ      Mỗi cặp: hỏi "bao nhiêu" HAI chiều. N–N → bảng nối có thuộc tính gì?
3. BẤT BIẾN     Viết mọi câu "không bao giờ được…" / "luôn luôn phải…".     ← mới
4. VÒNG ĐỜI     Thực thể nào có trạng thái? Vẽ máy trạng thái. Bước nào không quay lại? ← mới
5. THUỘC TÍNH   Khung 5 câu hỏi: bảng / cột / jsonb / snapshot.
6. RÀNG BUỘC    Mỗi bất biến ở bước 3 → constraint nào chặn? Không chặn được → ghi rõ ai chặn.
7. LỊCH SỬ      Cái gì cần biết "lúc đó nó là gì"? Ghi đè, snapshot, hay bảng lịch sử?
8. KHỐI LƯỢNG   Bảng nào lớn nhất sau 3 năm? Truy vấn nóng nhất? → index, partition. ← mới
9. TỰ PHÁ       Viết file test cố tình vi phạm từng bất biến. Mỗi lệnh phải bị chặn.
```

### Bước 0 vì sao đứng đầu

Mô tả nghiệp vụ **luôn** thiếu. Không phải vì product owner lười. Họ không biết bạn cần biết gì. Người thiết kế giỏi không đoán im lặng; họ viết ra:

```markdown
## Câu hỏi cho PO
1. Một khách đặt nhiều phòng trong một lần được không?          ← ảnh hưởng: có bảng booking_rooms không
2. Hủy phòng có hoàn tiền một phần không?                       ← ảnh hưởng: có bảng refunds không

## Giả định tôi tự đặt (vì chưa có câu trả lời)
- G1: Giá phòng không đổi giữa chừng một lượt đặt
- G2: ...
```

Mỗi câu hỏi phải có dòng **"ảnh hưởng"**: nếu câu trả lời khác đi thì schema đổi ở đâu. Câu hỏi không làm đổi schema là câu hỏi chưa cần hỏi.

### Bước 3 là bước quan trọng nhất

Bất biến là thứ **phân biệt dữ liệu đúng với dữ liệu sai**. Mọi thứ khác trong thiết kế (tên bảng, kiểu cột, index) đều phục vụ nó.

Cách viết bất biến tốt: một câu, kiểm chứng được bằng một query.

```
❌ "Dữ liệu booking phải hợp lệ"                   ← không kiểm được
✅ "Hai booking confirmed của cùng một phòng
    không có khoảng [check_in, check_out) giao nhau" ← viết được query tìm vi phạm
```

Rồi với mỗi bất biến, phân loại ai bảo vệ nó:

| Mức | Ai bảo vệ | Ví dụ |
| --- | --- | --- |
| **A** | Constraint khai báo (`CHECK`, `UNIQUE`, FK, `EXCLUDE`) | Ngày trả phòng sau ngày nhận phòng |
| **B** | Pattern dữ liệu + constraint (cột đếm, FK tổng hợp, bảng bất biến) | Tối đa 3 lượt dùng mã giảm giá mỗi người |
| **C** | Trigger hoặc transaction có khóa | Tổng nợ = tổng có trong một giao dịch |
| **D** | Chỉ code ứng dụng, kèm job đối soát | Email xác nhận đã được gửi |

**Quy tắc master:** đẩy mỗi bất biến lên mức cao nhất có thể (A trước, D sau cùng). Mỗi bất biến bạn để ở mức D phải có **một dòng giải thích vì sao không lên được** và **một job đối soát** phát hiện khi nó bị vi phạm.

### Bước 8 không phải tối ưu sớm

Bạn không cần tạo partition ngay. Nhưng bạn cần **biết** bảng nào sẽ lớn, vì quyết định ở bước 2–7 có thể khiến việc partition về sau gần như bất khả thi (ví dụ: khóa chính không chứa cột thời gian). Ước lượng thô là đủ:

```
ledger_entries: 2 dòng/giao dịch × 200.000 giao dịch/ngày × 365 × 3 năm ≈ 440 triệu dòng
→ cần nghĩ tới partition theo thời gian ngay từ đầu → PK nên chứa created_at?
```

---

## 4. Bộ bài nộp chuẩn

Mỗi capstone yêu cầu cùng một bộ sản phẩm. Tạo thư mục `docs/database/my-capstones/<tên-bài>/`:

| File | Nội dung | Chiếm điểm |
| --- | --- | --- |
| `00-questions.md` | Câu hỏi cho PO + giả định tự đặt (bước 0) | Hiểu nghiệp vụ |
| `01-invariants.md` | Danh sách bất biến, mỗi cái gán mức A/B/C/D | Bất biến |
| `02-erd.md` | ERD bằng Mermaid | Mô hình |
| `03-schema.sql` | DDL chạy được trên database trống | Ràng buộc, kiểu |
| `04-break.sql` | Mỗi bất biến ít nhất một lệnh vi phạm, kèm comment lỗi mong đợi | Tự phá |
| `05-queries.sql` | Các truy vấn nghiệp vụ đề bài yêu cầu | Truy vấn, index |
| `06-adr.md` | ≥ 3 ADR theo mẫu ở [Workshop mục 8](../05-schema-design-workshop.md#8-bài-tập-lớn) | Đánh đổi |

Mỗi bài dùng **database riêng**, không dùng lab DB:

```sql
CREATE DATABASE cap_booking;   -- hoặc cap_ledger, cap_tenant, cap_feed
\c cap_booking
\i docs/database/my-capstones/booking/03-schema.sql
\i docs/database/my-capstones/booking/04-break.sql
```

`04-break.sql` chạy xong mà **có lệnh nào không bị chặn** thì đó là bất biến bạn tưởng đã bảo vệ nhưng thật ra chưa. Đây là phần giá trị nhất của cả bộ.

Vài bài có thêm sản phẩm riêng, ví dụ file đo hiệu năng ở capstone 4, hoặc kết quả thí nghiệm hai phiên ghi cuối `04-break.sql` ở capstone 2. Đề bài của từng capstone nói rõ.

> **Về trigger:** bất biến mức C (mục 3) thường cần trigger viết bằng PL/pgSQL, mà track 2 chưa dạy cú pháp này. Bạn có hai lựa chọn, đều được chấp nhận khi chấm: (1) viết trigger, học cú pháp tối thiểu qua [khối `DO` ở module DML](../../1-sql-foundations/08-dml-and-upsert.md) và các trigger mẫu trong [DDL và migration](../../6-operations/01-ddl-and-migrations.md); hoặc (2) ghi rõ trong `01-invariants.md` rằng bất biến đó được bảo vệ ở mức C bằng trigger **sẽ viết sau**, kèm mô tả trigger làm gì. Lời giải tham khảo dùng trigger thật. Đọc nó là cách học PL/pgSQL nhanh nhất, vì mỗi trigger chỉ dài 10–20 dòng và làm đúng một việc.

---

## 5. Rubric chung

Năm tiêu chí, mỗi tiêu chí 0–4 điểm. Tổng 20.

| Tiêu chí | 0–1 · Chưa đạt | 2–3 · Đạt | 4 · Xuất sắc |
| --- | --- | --- | --- |
| **① Hiểu nghiệp vụ** | Không có câu hỏi, đoán im lặng | Có câu hỏi và giả định, đa số có dòng "ảnh hưởng" | Tìm ra câu hỏi mà nếu trả lời khác thì **đổi cả mô hình** (không chỉ thêm cột) |
| **② Bất biến và ràng buộc** | Bất biến chỉ nằm trong code | Bất biến linh hồn được chặn ở mức A hoặc B | Mọi bất biến đều được gán mức; mỗi cái ở mức D có job đối soát; `04-break.sql` bị chặn **100%** |
| **③ Mô hình** | Cardinality sai, hoặc nhồi mọi thứ vào jsonb | ERD đúng, kiểu dữ liệu đúng (tiền `numeric`, giờ `timestamptz`) | Có xử lý lịch sử (bước 7) và vòng đời (bước 4) đúng chỗ, không thừa |
| **④ Truy vấn và quy mô** | Truy vấn đề bài không viết được trên schema | Viết được mọi truy vấn; có index cho truy vấn nóng | Có ước lượng khối lượng; chỉ ra được bảng nào cần partition và PK đã sẵn sàng cho nó |
| **⑤ Đánh đổi** | Không có ADR | ≥ 3 ADR có đủ "chọn / vì / đánh đổi" | Mỗi ADR có **điều kiện đổi ý bằng con số** ("nếu > 10.000 booking/giờ thì…") |

**Ngưỡng:** ≥ 14 là đạt capstone. ≥ 18 là thiết kế bạn có thể mang vào design review thật mà không ngượng.

Mỗi capstone có thêm vài **tiêu chí riêng** của domain, nằm ở cuối bài đó. Chúng không cộng điểm, nhưng là **điều kiện cần**: thiếu một cái thì bài không đạt, dù tổng điểm cao.

---

## 6. Cách tự chấm cho trung thực

Tự chấm bài mình là việc khó nhất, vì bạn luôn hiểu ý mình muốn nói. Ba quy tắc:

1. **Chấm sau một đêm.** Viết xong hôm nay, chấm ngày mai. Khoảng cách làm bạn đọc bài mình như đọc bài người khác.
2. **Chạy, đừng đọc.** Tiêu chí ② chấm bằng kết quả `04-break.sql`, không chấm bằng cảm giác "chắc là chặn được".
3. **So với lời giải theo đúng thứ tự.** Mở lời giải tham khảo, đi từng bất biến: lời giải chặn được mà bạn không chặn → trừ điểm. **Bạn chặn được mà lời giải không chặn → cộng vào ghi chú "tôi làm tốt hơn"**. Lời giải tham khảo không phải đáp án duy nhất. Nó là *một* thiết kế tốt, và mỗi bài có mục "lời giải này sai khi nào" để bạn thấy giới hạn của nó.

> Nếu bạn làm cùng người khác: **đổi bài cho nhau chấm**, mỗi người viết `04-break.sql` cho schema của người kia. Không gì dạy nhanh hơn việc nhìn người khác phá được thứ bạn tưởng không phá được.

---

**Bắt đầu:** [Capstone 1 · Đặt phòng khách sạn](./01-booking.md)

**Quay lại:** [Track 2 · Data Modeling](../README.md) · [ROADMAP](../../ROADMAP.md)

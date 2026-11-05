# Capstone 2 — Ví điện tử: sổ cái kép

> **Thời lượng ước tính:** 10–14 giờ. Khoảng 6 giờ cho thiết kế và DDL, 2 giờ tự phá, 2–3 giờ cho phần đồng thời, phần còn lại cho truy vấn và ADR.
>
> **Điều kiện tiên quyết:** xong [Track 2 · Data Modeling](../README.md), đã đọc [Capstone hub](./README.md). Phần **đồng thời** (yêu cầu R3, R4) dùng kiến thức của [Transaction và concurrency](../../4-transactions/01-transactions-and-concurrency.md). Chưa học track 4 thì cứ làm mọi phần khác trước, nộp bài, rồi quay lại làm R3–R4 sau khi xong track 4.
>
> **Bất biến linh hồn:** mỗi giao dịch, **tổng tiền vào bằng tổng tiền ra**. Số dư không bao giờ được sửa tay; nó chỉ thay đổi khi có bút toán mới.

---

## Mục lục

1. [Bản mô tả từ product owner](#1-bản-mô-tả-từ-product-owner)
2. [Vì sao bài này khó](#2-vì-sao-bài-này-khó)
3. [Việc của bạn](#3-việc-của-bạn)
4. [Gợi ý theo tầng](#4-gợi-ý-theo-tầng)
5. [Tiêu chí riêng của domain](#5-tiêu-chí-riêng-của-domain)
6. [Lời giải tham khảo](#6-lời-giải-tham-khảo)
7. [Mở rộng](#7-mở-rộng)

---

## 1. Bản mô tả từ product owner

> **Từ:** Hạnh, PO sản phẩm VíXanh
> **Gửi:** team backend
>
> Chào các bạn, bên mình chuẩn bị viết lại phần lõi tiền của VíXanh. Bản cũ lưu số dư thẳng trong bảng `users` và đã gây quá nhiều sự cố. Mình tóm tắt nghiệp vụ như sau.
>
> Khách **nạp tiền** từ tài khoản ngân hàng liên kết vào ví. Có tiền rồi thì khách **chuyển cho bạn bè** (miễn phí) hoặc **thanh toán ở cửa hàng** đối tác. Cửa hàng (merchant) chịu phí nền tảng từ 1% đến 2% tùy hợp đồng, trừ thẳng vào tiền họ nhận. Merchant có thể **hoàn tiền** cho khách, toàn bộ hoặc một phần. Khách và merchant đều **rút tiền** về ngân hàng được; lệnh rút mất 1–2 ngày làm việc, và thỉnh thoảng ngân hàng trả lệnh về vì sai số tài khoản.
>
> Hiện có 2 triệu tài khoản, 400 nghìn người dùng hoạt động mỗi tháng, 5.000 merchant. Trung bình **300.000 giao dịch mỗi ngày**. Ngày lương (mùng 5 và 20) và tuần Tết thì gấp 8 lần. Hai mươi chuỗi cà phê lớn chiếm 40% lượng thanh toán, và lúc 7–9 giờ sáng một chuỗi có thể nhận **50 thanh toán mỗi giây**.
>
> Mấy điều bắt buộc:
>
> - Số dư của khách **không bao giờ được âm**. Đây là điều kiện trong giấy phép trung gian thanh toán.
> - Hồi beta có lần app bị timeout rồi tự gửi lại yêu cầu, khách bị **trừ tiền hai lần**. Không được để chuyện đó lặp lại.
> - Kế toán muốn mọi thứ **khớp đến từng đồng**. Cuối tháng phải xuất sao kê cho từng khách, và CFO cần báo cáo doanh thu phí theo ngày.
> - Thỉnh thoảng bộ phận CSKH nhập nhầm, cần có cách **sửa giao dịch sai**.
> - Pháp chế yêu cầu lưu lịch sử giao dịch **10 năm**. Nhưng khách cũng có quyền yêu cầu **xóa tài khoản** theo Nghị định 13 về dữ liệu cá nhân.
> - Năm sau bên mình muốn mở **ví USD** cho du học sinh.
>
> Cảm ơn team!

Đọc lại lần hai. Bản mô tả này nghe đầy đủ, nhưng nó im lặng ở những chỗ quyết định cả mô hình: tiền nạp vào **từ đâu** ra trong sổ sách, "số dư không âm" áp cho **ai**, phí có được trả lại khi hoàn tiền không, và "sửa giao dịch" nghĩa là sửa cái gì.

---

## 2. Vì sao bài này khó

Bài 1 (đặt phòng) có bất biến khó nhưng **nằm gọn trong hai hàng**: hai booking chồng nhau. `EXCLUDE` nhìn từng cặp hàng và chặn được. Bài này khác ở ba câu hỏi:

**Khó 1 — Bất biến trải trên nhiều hàng, và các hàng đến lần lượt.** "Tiền vào bằng tiền ra" là một câu về **tổng** của một nhóm hàng. Module [Khóa và ràng buộc](../04-constraints-and-keys.md#4-check--nơi-nghiệp-vụ-sống-trong-schema) đã nói rõ: `CHECK` chỉ nhìn một hàng. Tệ hơn, khi bạn chèn dòng thứ nhất của một giao dịch, giao dịch **đương nhiên** đang lệch, vì dòng thứ hai chưa tới. Vậy ai kiểm tra, và kiểm tra **lúc nào**?

**Khó 2 — Số dư là một con số được lưu, hay một câu hỏi được tính?** Nếu tính từ lịch sử, sau 10 năm bạn cộng trên vài tỷ hàng mỗi lần khách mở app. Nếu lưu, bạn có hai nguồn sự thật, và phải trả lời: làm sao biết con số lưu còn đúng?

**Khó 3 — "Không âm" dưới tải đồng thời.** Ví có 100.000đ, hai lệnh chi 80.000đ đến cùng một mili giây. Cả hai đọc thấy đủ tiền. Cả hai ghi. Cách "đọc rồi kiểm rồi ghi" mà ai cũng viết đầu tiên chính là bug.

### Bạn đã gặp bài này rồi, dưới lớp vỏ khác

Mở lại [Workshop · Quyết định #4: tồn kho](../05-schema-design-workshop.md#5-quyết-định-4-tồn-kho--mô-hình-chống-oversell). Ở đó, bảng reservation là **nguồn sự thật**, cột `stock_reserved` là **cache**, `CHECK` là **lưới an toàn**, job đối soát là **giám sát**. Ví điện tử là đúng mẫu đó, với hai điểm nâng cấp: nguồn sự thật **không bao giờ được sửa**, và mỗi thay đổi luôn có **ít nhất hai vế**.

Phép so sánh dễ nhớ nhất là sổ cái của kế toán viết bằng mực. Ghi sai thì không tẩy. Người kế toán ghi thêm một bút toán đảo ngược, rồi ghi bút toán đúng. Tiền trong sổ giống năng lượng trong vật lý: **không tự sinh ra, không tự mất đi, chỉ chuyển từ tài khoản này sang tài khoản khác**. Mọi thiết kế tốt cho bài này đều xuất phát từ câu đó.

---

## 3. Việc của bạn

Thiết kế schema cho lõi tiền của VíXanh, theo [quy trình 10 bước](./README.md#3-quy-trình-10-bước--mang-theo-vào-mọi-bài). Schema của bạn phải trả lời được tám câu hỏi nghiệp vụ sau, bằng SQL thuần:

| # | Câu hỏi | Ai hỏi |
| --- | --- | --- |
| **Q1** | Tài khoản nào có số dư đang lưu **khác** số dư tính từ lịch sử? *(phải ra 0 hàng)* | Job đối soát đêm |
| **Q2** | Số dư ví của khách X lúc 23:59:59 ngày 15/09/2026, giờ Việt Nam | CSKH khi có khiếu nại |
| **Q3** | Sao kê tháng 9/2026 của khách X: số dư đầu kỳ, từng dòng kèm số dư chạy, số dư cuối kỳ | Khách, cuối tháng |
| **Q4** | Bảng cân đối thử: tổng số dư theo loại tài khoản, và tổng cộng **phải bằng 0** | Kế toán |
| **Q5** | Doanh thu phí **ròng** theo ngày trong tháng 9 (đã trừ phí trả lại khi hoàn tiền) | CFO |
| **Q6** | Giao dịch nào không cân, hoặc có ít hơn hai dòng? *(phải ra 0 hàng)* | Job giám sát mỗi giờ |
| **Q7** | Top 10 merchant theo doanh số ròng tháng 9 (đã trừ hoàn tiền) | Đội kinh doanh |
| **Q8** | Thanh toán nào bị hoàn **nhiều hơn** số tiền gốc? *(phải ra 0 hàng)* | Kiểm soát rủi ro |

Thêm sáu yêu cầu riêng của domain:

- **R1.** Mọi biến động tiền là một giao dịch có từ hai dòng trở lên, và cân.
- **R2.** Không có `UPDATE`/`DELETE` trên lịch sử tiền. Sửa sai bằng giao dịch đảo.
- **R3.** Ví khách không âm, **kể cả khi hai lệnh chi đến cùng lúc**. Chứng minh bằng hai phiên thật. *(cần track 4)*
- **R4.** App gửi lại cùng một yêu cầu không được trừ tiền hai lần, kể cả khi lần đầu chưa xong. *(cần track 4)*
- **R5.** Tiền không dùng kiểu số thực. Một giao dịch chỉ có một loại tiền.
- **R6.** Ước lượng khối lượng sau 10 năm. Chỉ ra bảng nào cần partition, theo cột nào, và khóa chính hiện tại có cho phép làm điều đó mà không đổi khóa không.

**Bài nộp:** đúng bộ 7 file ở [hub mục 4](./README.md#4-bộ-bài-nộp-chuẩn), database riêng tên `cap_ledger`. Riêng R3 và R4, ghi kết quả hai phiên (timeline, thời gian chờ, lỗi nhận được) vào cuối `04-break.sql` dưới dạng comment.

---

## 4. Gợi ý theo tầng

Mở từng tầng một. Mỗi tầng mở ra là bạn bớt được một phần bài học, nên hãy kẹt ít nhất 30 phút trước khi mở tầng tiếp theo.

<details>
<summary>Gợi ý 1 — Đừng bắt đầu từ bảng <code>transfers(from, to, amount)</code></summary>

Đó là thiết kế mà gần như ai cũng nghĩ ra đầu tiên. Thử đưa ba nghiệp vụ vào nó:

1. **Thanh toán 100.000đ ở quán phở có phí 1,5%.** Khách mất 100.000đ, quán nhận 98.500đ, nền tảng nhận 1.500đ. Có mấy bên? Một hàng `from/to` chứa được mấy bên?
2. **Nạp tiền.** `to` là ví khách. `from` là ai? Nếu để `NULL`, thì tổng tiền trong hệ thống vừa tăng lên từ hư không. Kế toán sẽ hỏi bạn tiền đó ở đâu ra.
3. **Rút tiền bị ngân hàng trả về sau hai ngày.** Trong hai ngày đó, tiền đang ở đâu?

Khi trả lời xong ba câu, bạn sẽ thấy cần một khái niệm rộng hơn "ví": **tài khoản**, bao gồm cả những tài khoản không thuộc về ai cả, đại diện cho thế giới bên ngoài hoặc cho chính nền tảng. Rồi tự hỏi: một giao dịch có bao nhiêu "dòng"?

Câu hỏi cuối cho tầng này: tài khoản đại diện cho "tiền đã vào từ ngân hàng" sau một tháng hoạt động sẽ có số dư dương hay âm? Điều đó nói gì về câu "số dư không bao giờ được âm" của PO?

</details>

<details>
<summary>Gợi ý 2 — Bất biến nhiều hàng có hai cách giữ, và cả hai cần công cụ mới</summary>

Có hai chiến lược cho "tổng các dòng của một giao dịch bằng 0":

| Chiến lược | Ý tưởng | Câu hỏi bạn phải trả lời |
| --- | --- | --- |
| **Kiểm tra lúc COMMIT** | Cho chèn từng dòng tự do, nhưng ngay trước khi transaction kết thúc, DB kiểm tổng | Ai đó có quyền owner chèn trực tiếp thì sao? |
| **Một cửa vào duy nhất** | Ứng dụng không có quyền `INSERT`. Chỉ một hàm được ghi, hàm nhận **tất cả dòng một lần**, tự kiểm rồi mới chèn | Ai bảo đảm không có cửa thứ hai? |

Cả hai đều dùng tính năng track 2 chưa dạy. Cú pháp trigger cơ bản có ở [Vận hành · mục 6](../../6-operations/01-ddl-and-migrations.md#6-trigger-updated_at-và-những-thứ-constraint-không-làm-được). Dưới đây là hai bài học nhỏ, ví dụ **cố tình** ở domain khác.

**Bài học nhỏ 1 — Constraint trigger hoãn tới COMMIT.** Bài toán quen: "đơn hàng phải có ít nhất một dòng". Lúc `INSERT` đơn, chưa có dòng nào, nên kiểm tra ngay là sai. Phải kiểm lúc `COMMIT`:

```sql
CREATE TABLE orders      (id int PRIMARY KEY);
CREATE TABLE order_lines (order_id int REFERENCES orders (id), sku text, qty int);

CREATE FUNCTION orders_need_lines() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM order_lines WHERE order_id = NEW.id) THEN
    RAISE EXCEPTION 'đơn % không có dòng nào', NEW.id;
  END IF;
  RETURN NULL;                         -- trigger AFTER: giá trị trả về bị bỏ qua
END $$;

CREATE CONSTRAINT TRIGGER orders_need_lines
  AFTER INSERT ON orders
  DEFERRABLE INITIALLY DEFERRED        -- ← chạy lúc COMMIT, không phải lúc INSERT
  FOR EACH ROW EXECUTE FUNCTION orders_need_lines();

BEGIN;
INSERT INTO orders VALUES (1);         -- chưa có dòng nào, nhưng chưa bị kiểm
INSERT INTO order_lines VALUES (1, 'AO-DO-M', 2);
COMMIT;                                -- ✅ lúc này mới kiểm: có dòng → qua

INSERT INTO orders VALUES (2);         -- autocommit: COMMIT ngay sau câu lệnh
-- ❌ ERROR:  đơn 2 không có dòng nào

BEGIN;
INSERT INTO orders VALUES (3);
SET CONSTRAINTS orders_need_lines IMMEDIATE;   -- kiểm ngay bây giờ, khỏi chờ COMMIT
-- ❌ ERROR:  đơn 3 không có dòng nào
ROLLBACK;
```

Ba điều cần để ý. Constraint trigger **phải** là `AFTER ... FOR EACH ROW`. `DEFERRABLE INITIALLY DEFERRED` là thứ làm nó chờ tới `COMMIT`, giống hệt FK deferrable bạn đã gặp ở module [Khóa và ràng buộc](../04-constraints-and-keys.md). Và lỗi xuất hiện ở câu `COMMIT`, không phải ở câu `INSERT`, nên code ứng dụng phải bắt lỗi ở `COMMIT`.

**Bài học nhỏ 2 — `SECURITY DEFINER` và quyền.** Một bảng chỉ cho ghi qua một hàm:

```sql
CREATE TABLE audit_log (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                        actor text NOT NULL, action text NOT NULL,
                        at timestamptz NOT NULL DEFAULT now());

CREATE FUNCTION log_event(p_actor text, p_action text) RETURNS bigint
LANGUAGE sql
SECURITY DEFINER                       -- chạy với quyền của OWNER hàm, không phải người gọi
SET search_path = public, pg_temp      -- bắt buộc đi kèm SECURITY DEFINER (xem dưới)
AS $$ INSERT INTO audit_log (actor, action) VALUES (lower(p_actor), p_action) RETURNING id $$;

DO $$ BEGIN CREATE ROLE demo_app NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
REVOKE ALL ON audit_log FROM PUBLIC;
GRANT SELECT ON audit_log TO demo_app;              -- đọc được, không ghi được
REVOKE EXECUTE ON FUNCTION log_event(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION log_event(text, text) TO demo_app;

SET ROLE demo_app;
SELECT log_event('An', 'login');                     -- ✅ ghi qua cửa chính
INSERT INTO audit_log (actor, action) VALUES ('x', 'giả mạo');
-- ❌ ERROR:  permission denied for table audit_log
RESET ROLE;
```

`SECURITY DEFINER` giống chìa khóa két giao cho thủ quỹ: nhân viên không có chìa, nhưng nhờ thủ quỹ mở được, và thủ quỹ chỉ làm đúng một việc. `SET search_path` là bắt buộc. Thiếu nó, người gọi có thể tạo một bảng `audit_log` giả trong schema của họ và đánh lừa hàm ghi vào đó với quyền owner.

Giờ nghĩ về **số dư**. Bạn cần nó để chặn âm, và bạn cần nó nhanh. Câu hỏi then chốt: để hai lệnh chi cùng lúc **phải xếp hàng**, chúng cần cùng tranh chấp **một thứ gì đó**. Bảng lịch sử thì chỉ có `INSERT`; hai `INSERT` không bao giờ chờ nhau. Vậy thứ gì là điểm xếp hàng?

</details>

<details>
<summary>Gợi ý 3 — Gần đáp án: các mảnh ghép</summary>

- **Ba bảng lõi:** tài khoản, giao dịch (phần đầu), dòng bút toán. Mỗi dòng có **số tiền có dấu**: dương là tài khoản nhận, âm là tài khoản chi. Bất biến thành `SUM(amount) = 0` theo giao dịch.
- **Tài khoản hệ thống** cho thế giới bên ngoài (tiền qua ngân hàng), doanh thu phí, và tiền đang trên đường rút. Chúng **được âm**. "Không âm" chỉ áp cho tài khoản của khách và merchant.
- **Số dư là cache** đặt trên tài khoản, cập nhật trong **cùng transaction** với dòng bút toán. `CHECK (balance >= 0)` trên cache chính là thứ chặn chi quá. Và câu `UPDATE` vào hàng tài khoản chính là **điểm xếp hàng** của gợi ý 2.
- **Deadlock:** A chuyển cho B, B chuyển cho A cùng lúc. Nếu mỗi bên khóa ví mình trước, chuyện gì xảy ra? Xem lại [Transaction · mục 7](../../4-transactions/01-transactions-and-concurrency.md#7-deadlock-vì-sao-xảy-ra-làm-sao-tránh).
- **Không ai được tự sửa cache.** Một trigger `BEFORE UPDATE OF balance` có thể phân biệt "được trigger khác gọi" với "người gõ tay" bằng `pg_trigger_depth()`.
- **Chỉ ghi thêm:** `REVOKE` chặn ứng dụng, nhưng **không** chặn owner. Cần thêm trigger `BEFORE UPDATE OR DELETE` (và `BEFORE TRUNCATE`) báo lỗi.
- **Sửa sai** là một giao dịch mới với các dòng đổi dấu, trỏ về giao dịch gốc. Một giao dịch không thể bị đảo hai lần: đó là một partial unique index.
- **Một loại tiền mỗi giao dịch:** FK tổng hợp `(account_id, currency)` trỏ tới `UNIQUE (id, currency)` của tài khoản. Kỹ thuật này bạn đã thấy ở track 2.
- **Idempotency:** `UNIQUE (client, key)` đặt ngay trên bảng giao dịch, kèm hash của nội dung yêu cầu. Nghĩ xem: vì mọi thứ xảy ra trong **một** transaction DB, bạn có còn cần trạng thái `in_progress` như [Transaction · mục 9](../../4-transactions/01-transactions-and-concurrency.md#9-idempotency-chống-tạo-đơn-trùng) không?
- **Partition:** khóa chính của bảng dòng có chứa cột bạn định partition không? Nếu partition theo thời gian, khóa chính phải chứa cột thời gian. Còn cột nào khác **tăng theo thời gian** mà đã nằm sẵn trong khóa?

</details>

---

## 5. Tiêu chí riêng của domain

Không cộng điểm, nhưng thiếu một điều là bài **không đạt** (xem [hub mục 5](./README.md#5-rubric-chung)):

1. **Giao dịch lệch 1 đồng bị DB chặn**, không phải bị code ứng dụng chặn. `04-break.sql` có ít nhất một ca lệch, một ca thiếu dòng, và một ca chèn lén dòng vào giao dịch cũ.
2. **Lịch sử tiền không sửa, không xóa được**, kể cả bằng user owner của bảng. `REVOKE` thôi là chưa đủ.
3. **R3 được chứng minh bằng hai phiên thật**, có timeline ghi lại phiên nào chờ bao lâu và nhận lỗi gì. Lập luận trên giấy không tính.
4. **Gửi lại cùng một yêu cầu trả về đúng giao dịch cũ** và số giao dịch trong DB không tăng. Gửi cùng key với nội dung khác thì bị từ chối.
5. **Q1 tồn tại và chạy ra 0 hàng.** Có cache mà không có đối soát là chưa xong.

---

## 6. Lời giải tham khảo

<details>
<summary>Mở sau khi đã tự chấm xong</summary>

### 6.1 Câu hỏi cho PO và giả định

| # | Câu hỏi | Ảnh hưởng nếu câu trả lời khác |
| --- | --- | --- |
| 1 | Tiền nạp vào và rút ra được ghi đối ứng với tài khoản nào? | **Đổi cả mô hình**: nếu không có đối ứng, không có sổ cái kép, chỉ còn bảng lịch sử một vế |
| 2 | "Không âm" áp cho ví khách, merchant, hay mọi tài khoản? | Tài khoản hệ thống **buộc phải âm** (xem 6.4). Quyết định cái nào cần cache số dư |
| 3 | Hoàn tiền có trả lại phí cho merchant không? Tỷ lệ thế nào? | Số dòng của giao dịch refund, Q5 |
| 4 | Phí lẻ đồng làm tròn thế nào? | Nằm ở tầng tính phí. Sổ cái chỉ ghi kết quả nguyên đồng |
| 5 | "Sửa giao dịch" là sửa số tiền, hay hủy rồi làm lại? | **Đổi cả mô hình** nếu PO thật sự muốn sửa: mất tính bất biến. Đề xuất: đảo + ghi mới |
| 6 | Merchant đã rút hết tiền mà phải hoàn cho khách thì sao? | Merchant được âm không. Giả định: không, hoàn tiền bị từ chối |
| 7 | Xóa tài khoản theo Nghị định 13 có xóa lịch sử giao dịch không? | Lịch sử tiền thuộc nghĩa vụ lưu trữ 10 năm. Chỉ ẩn danh thông tin cá nhân trên `users`, `ON DELETE RESTRICT` |
| 8 | Một lệnh có trộn VND và USD không (quy đổi)? | Có thì cần tài khoản FX (mục 7). Giả định: không |

**Giả định tự đặt:** G1, đơn vị tiền là đồng nguyên, không có phần lẻ. G2, mỗi người/merchant có tối đa một tài khoản cho mỗi loại tiền. G3, ứng dụng tính phí và gửi sẵn các dòng; DB không biết công thức phí, chỉ biết các dòng phải cân. G4, mốc thời gian nghiệp vụ là giờ Việt Nam (`Asia/Ho_Chi_Minh`).

### 6.2 Bất biến và ai bảo vệ

| # | Bất biến | Mức | Ai chặn |
| --- | --- | --- | --- |
| I1 | Tổng dòng của mỗi giao dịch = 0, và có ≥ 2 dòng | **C** | Constraint trigger hoãn tới COMMIT trên cả hai bảng |
| I2 | Dòng bút toán khác 0; một tài khoản xuất hiện tối đa một lần trong giao dịch | A | `CHECK`, khóa chính `(transaction_id, account_id)` |
| I3 | Mọi dòng cùng loại tiền với giao dịch **và** với tài khoản | B | Hai FK tổng hợp tới `UNIQUE (id, posted_at, currency)` và `UNIQUE (id, currency)` |
| I4 | Lịch sử tiền không bị sửa, xóa | C | `REVOKE` cho ứng dụng + trigger chặn cả owner |
| I5 | Ví khách và merchant không âm | A (trên cache) | `CHECK (balance >= 0)`; cache được trigger giữ khớp (I6) |
| I6 | `balance` = `SUM(amount)` của tài khoản đó | C + D | Trigger cập nhật trong cùng transaction; trigger chặn sửa tay; **Q1** đối soát |
| I7 | Tài khoản hệ thống không có cache, tài khoản khác thì có | A | `CHECK ((kind = 'system') = (balance IS NULL))` |
| I8 | Một yêu cầu (client, key) tạo tối đa một giao dịch | A | `UNIQUE (client_id, idempotency_key)` |
| I9 | Một giao dịch bị đảo hoặc tất toán tối đa một lần | B | Partial unique index trên `related_transaction_id` |
| I10 | Ví bị khóa không được chi | C | Hàm `post_transaction` |
| I11 | Tổng hoàn tiền ≤ số tiền thanh toán gốc | **D** | Ứng dụng. Job: **Q8**. Lên C được bằng hàm hoàn tiền riêng, khóa giao dịch gốc |
| I12 | Lệnh rút không treo quá 3 ngày làm việc | **D** | Ngân hàng là hệ thống ngoài; DB không biết họ đã chuyển tiền chưa. Job: truy vấn ở 6.6 |

### 6.3 ERD

```mermaid
erDiagram
    users ||--o{ accounts : "sở hữu ví"
    merchants ||--o{ accounts : "sở hữu tài khoản"
    accounts ||--o{ ledger_entries : "nhận/chi"
    ledger_transactions ||--|{ ledger_entries : "gồm ít nhất 2 dòng"
    ledger_transactions |o--o{ ledger_transactions : "đảo / hoàn / tất toán"

    users {
        bigint id PK
        text full_name
        text phone UK
    }
    merchants {
        bigint id PK
        text name
        int fee_bps "CHECK 0..1000"
    }
    accounts {
        bigint id PK
        text kind "user_wallet|merchant|system"
        bigint user_id FK "NULL trừ ví user"
        bigint merchant_id FK "NULL trừ merchant"
        text code "NULL trừ system"
        char currency "UK cùng id cho FK tổng hợp"
        bigint balance "CACHE, NULL nếu system, >= 0"
        text status "active|frozen|closed"
    }
    ledger_transactions {
        bigint id PK
        text kind
        char currency
        text client_id "UK cùng idempotency_key"
        text idempotency_key
        text request_hash
        bigint related_transaction_id FK
        timestamptz posted_at
    }
    ledger_entries {
        bigint transaction_id PK "FK cùng posted_at, currency"
        bigint account_id PK "FK cùng currency"
        bigint amount "khác 0, tổng theo giao dịch = 0"
        char currency
        timestamptz posted_at
    }
```

### 6.4 DDL

Ba quyết định đáng nói trước khi đọc code.

**Dấu của số tiền.** Một cột `amount` có dấu thay vì cặp `debit`/`credit`. Kế toán quen nợ/có, nhưng với lập trình viên, "dương là nhận, âm là chi" khiến mọi truy vấn số dư là một `SUM`. Hệ quả: tài khoản `bank_clearing` âm 3 tỷ nghĩa là "3 tỷ đã đi vào hệ thống từ ngân hàng". Số âm ở đây là **đúng**, và đó là lý do "không âm" không thể áp cho mọi tài khoản.

**Tài khoản hệ thống không có cache.** Mọi thanh toán đều ghi một dòng vào `fee_revenue`. Nếu nó có cột `balance`, **mọi thanh toán của cả hệ thống** phải xếp hàng trên một hàng duy nhất. Cache chỉ cần ở nơi có `CHECK` cần chặn, nên tài khoản hệ thống để `balance` là `NULL` và tính bằng `SUM` khi cần.

**Chặn sửa tay số dư bằng `pg_trigger_depth()`.** Khi trigger trên `ledger_entries` cập nhật `accounts`, trigger bảo vệ trên `accounts` chạy ở độ sâu 2. Khi người dùng gõ `UPDATE accounts SET balance = …`, nó chạy ở độ sâu 1 và bị từ chối.

```sql
-- ============ Người sở hữu ============
CREATE TABLE users (
  id          bigint      GENERATED ALWAYS AS IDENTITY,
  full_name   text        NOT NULL,
  phone       text        NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT users_pk PRIMARY KEY (id),
  CONSTRAINT users_phone_uq UNIQUE (phone)
);

CREATE TABLE merchants (
  id          bigint      GENERATED ALWAYS AS IDENTITY,
  name        text        NOT NULL,
  fee_bps     integer     NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT merchants_pk PRIMARY KEY (id),
  CONSTRAINT merchants_fee_bps_chk CHECK (fee_bps BETWEEN 0 AND 1000)
);
COMMENT ON COLUMN merchants.fee_bps IS
  'Phí nền tảng theo basis point (100 = 1%). Chỉ dùng để TÍNH phí lúc thanh toán; số phí thật nằm trong ledger_entries.';

-- ============ Tài khoản sổ cái ============
CREATE TABLE accounts (
  id          bigint      GENERATED ALWAYS AS IDENTITY,
  kind        text        NOT NULL,
  user_id     bigint,
  merchant_id bigint,
  code        text,
  currency    char(3)     NOT NULL DEFAULT 'VND',
  balance     bigint,
  status      text        NOT NULL DEFAULT 'active',
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT accounts_pk PRIMARY KEY (id),
  CONSTRAINT accounts_id_currency_uq UNIQUE (id, currency),
  CONSTRAINT accounts_kind_chk CHECK (kind IN ('user_wallet', 'merchant', 'system')),
  CONSTRAINT accounts_owner_chk CHECK (
       (kind = 'user_wallet' AND user_id IS NOT NULL AND merchant_id IS NULL AND code IS NULL)
    OR (kind = 'merchant'    AND merchant_id IS NOT NULL AND user_id IS NULL AND code IS NULL)
    OR (kind = 'system'      AND code IS NOT NULL AND user_id IS NULL AND merchant_id IS NULL)),
  CONSTRAINT accounts_currency_chk CHECK (currency ~ '^[A-Z]{3}$'),
  CONSTRAINT accounts_status_chk CHECK (status IN ('active', 'frozen', 'closed')),
  CONSTRAINT accounts_balance_cached_chk CHECK ((kind = 'system') = (balance IS NULL)),
  CONSTRAINT accounts_balance_non_negative_chk CHECK (balance >= 0),
  CONSTRAINT accounts_user_fk FOREIGN KEY (user_id)
    REFERENCES users (id) ON DELETE RESTRICT,
  CONSTRAINT accounts_merchant_fk FOREIGN KEY (merchant_id)
    REFERENCES merchants (id) ON DELETE RESTRICT,
  CONSTRAINT accounts_user_currency_uq UNIQUE (user_id, currency),
  CONSTRAINT accounts_merchant_currency_uq UNIQUE (merchant_id, currency),
  CONSTRAINT accounts_code_currency_uq UNIQUE (code, currency)
);
COMMENT ON COLUMN accounts.balance IS
  'CACHE của SUM(ledger_entries.amount). Chỉ trigger trên ledger_entries được đổi. NULL với tài khoản hệ thống (không cache, được âm).';
COMMENT ON COLUMN accounts.code IS
  'Mã tài khoản hệ thống: bank_clearing, fee_revenue, withdrawal_in_flight.';

-- ============ Giao dịch (header) ============
CREATE TABLE ledger_transactions (
  id                      bigint      GENERATED ALWAYS AS IDENTITY,
  kind                    text        NOT NULL,
  currency                char(3)     NOT NULL,
  client_id               text        NOT NULL,
  idempotency_key         text        NOT NULL,
  request_hash            text        NOT NULL,
  related_transaction_id  bigint,
  memo                    text,
  posted_at               timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ledger_transactions_pk PRIMARY KEY (id),
  CONSTRAINT ledger_transactions_id_posted_currency_uq UNIQUE (id, posted_at, currency),
  CONSTRAINT ledger_transactions_idempotency_uq UNIQUE (client_id, idempotency_key),
  CONSTRAINT ledger_transactions_kind_chk CHECK (kind IN
    ('topup', 'transfer', 'payment', 'refund', 'withdrawal', 'withdrawal_settle', 'reversal')),
  CONSTRAINT ledger_transactions_related_chk CHECK (
    (kind IN ('refund', 'reversal', 'withdrawal_settle')) = (related_transaction_id IS NOT NULL)),
  CONSTRAINT ledger_transactions_related_fk FOREIGN KEY (related_transaction_id)
    REFERENCES ledger_transactions (id) ON DELETE RESTRICT
);
COMMENT ON COLUMN ledger_transactions.client_id IS
  'Ai gửi yêu cầu (vd user:42, merchant:7, ops:bank-webhook). Phạm vi của idempotency_key.';
COMMENT ON COLUMN ledger_transactions.related_transaction_id IS
  'refund → payment gốc; reversal → giao dịch bị đảo; withdrawal_settle → withdrawal gốc.';

-- Một giao dịch chỉ được "kết thúc" một lần: hoặc đảo, hoặc tất toán rút tiền.
CREATE UNIQUE INDEX ledger_transactions_one_closure_uq
  ON ledger_transactions (related_transaction_id)
  WHERE kind IN ('reversal', 'withdrawal_settle');
CREATE INDEX ledger_transactions_posted_idx
  ON ledger_transactions (posted_at);
CREATE INDEX ledger_transactions_related_idx
  ON ledger_transactions (related_transaction_id)
  WHERE related_transaction_id IS NOT NULL;

-- ============ Bút toán (lines) ============
CREATE TABLE ledger_entries (
  transaction_id  bigint      NOT NULL,
  account_id      bigint      NOT NULL,
  amount          bigint      NOT NULL,
  currency        char(3)     NOT NULL,
  posted_at       timestamptz NOT NULL,
  CONSTRAINT ledger_entries_pk PRIMARY KEY (transaction_id, account_id),
  CONSTRAINT ledger_entries_amount_nonzero_chk CHECK (amount <> 0),
  CONSTRAINT ledger_entries_transaction_fk FOREIGN KEY (transaction_id, posted_at, currency)
    REFERENCES ledger_transactions (id, posted_at, currency) ON DELETE RESTRICT,
  CONSTRAINT ledger_entries_account_fk FOREIGN KEY (account_id, currency)
    REFERENCES accounts (id, currency) ON DELETE RESTRICT
);
COMMENT ON COLUMN ledger_entries.amount IS
  'Đơn vị nhỏ nhất của currency (VND: đồng). Dương = tài khoản nhận, âm = tài khoản chi. Tổng theo transaction_id luôn = 0.';
COMMENT ON COLUMN ledger_entries.posted_at IS
  'Bản sao posted_at của header (FK tổng hợp bảo đảm khớp). Để sao kê/số dư quá khứ không phải JOIN.';

-- FK account_id: index này phủ luôn sao kê và số dư tại thời điểm.
CREATE INDEX ledger_entries_account_posted_idx
  ON ledger_entries (account_id, posted_at) INCLUDE (amount);

-- ============ Trigger 1: tổng = 0 khi COMMIT ============
CREATE FUNCTION ledger_check_balanced(p_tx bigint) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_lines int; v_sum bigint;
BEGIN
  SELECT count(*), coalesce(sum(amount), 0) INTO v_lines, v_sum
  FROM ledger_entries WHERE transaction_id = p_tx;
  IF v_lines < 2 OR v_sum <> 0 THEN
    RAISE EXCEPTION 'giao dịch % không cân: % dòng, tổng = %', p_tx, v_lines, v_sum
      USING ERRCODE = 'check_violation';
  END IF;
END $$;

CREATE FUNCTION ledger_entries_balanced_trg() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN PERFORM ledger_check_balanced(NEW.transaction_id); RETURN NULL; END $$;

CREATE FUNCTION ledger_transactions_balanced_trg() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN PERFORM ledger_check_balanced(NEW.id); RETURN NULL; END $$;

CREATE CONSTRAINT TRIGGER ledger_entries_balanced
  AFTER INSERT ON ledger_entries
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION ledger_entries_balanced_trg();

CREATE CONSTRAINT TRIGGER ledger_transactions_balanced
  AFTER INSERT ON ledger_transactions
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION ledger_transactions_balanced_trg();

-- ============ Trigger 2: chỉ ghi thêm ============
CREATE FUNCTION ledger_append_only_trg() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'sổ cái chỉ được ghi thêm: % trên % bị cấm, hãy tạo giao dịch đảo',
    TG_OP, TG_TABLE_NAME USING ERRCODE = 'insufficient_privilege';
END $$;

CREATE TRIGGER ledger_transactions_append_only
  BEFORE UPDATE OR DELETE ON ledger_transactions
  FOR EACH ROW EXECUTE FUNCTION ledger_append_only_trg();
CREATE TRIGGER ledger_transactions_no_truncate
  BEFORE TRUNCATE ON ledger_transactions
  FOR EACH STATEMENT EXECUTE FUNCTION ledger_append_only_trg();
CREATE TRIGGER ledger_entries_append_only
  BEFORE UPDATE OR DELETE ON ledger_entries
  FOR EACH ROW EXECUTE FUNCTION ledger_append_only_trg();
CREATE TRIGGER ledger_entries_no_truncate
  BEFORE TRUNCATE ON ledger_entries
  FOR EACH STATEMENT EXECUTE FUNCTION ledger_append_only_trg();

-- ============ Trigger 3: số dư cache đi theo bút toán ============
CREATE FUNCTION ledger_entries_apply_balance_trg() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  UPDATE accounts SET balance = balance + NEW.amount
  WHERE id = NEW.account_id AND balance IS NOT NULL;  -- tài khoản hệ thống: không cache, không khóa
  RETURN NULL;
END $$;

CREATE TRIGGER ledger_entries_apply_balance
  AFTER INSERT ON ledger_entries
  FOR EACH ROW EXECUTE FUNCTION ledger_entries_apply_balance_trg();

-- ============ Trigger 4: không ai được tự sửa số dư ============
CREATE FUNCTION accounts_guard_balance_trg() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF coalesce(NEW.balance, 0) <> 0 THEN
      RAISE EXCEPTION 'tài khoản mới phải có số dư 0, tiền chỉ vào qua giao dịch'
        USING ERRCODE = 'check_violation';
    END IF;
    NEW.balance := CASE WHEN NEW.kind = 'system' THEN NULL ELSE 0 END;
  ELSIF pg_trigger_depth() < 2 THEN
    RAISE EXCEPTION 'accounts.balance chỉ đổi qua ledger_entries'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER accounts_guard_balance
  BEFORE INSERT OR UPDATE OF balance ON accounts
  FOR EACH ROW EXECUTE FUNCTION accounts_guard_balance_trg();

-- ============ Cửa vào duy nhất cho ứng dụng ============
CREATE FUNCTION post_transaction(
  p_client_id text, p_idempotency_key text, p_kind text, p_currency char(3),
  p_lines jsonb, p_related bigint DEFAULT NULL, p_memo text DEFAULT NULL
) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_id bigint;
  v_hash text := md5(concat_ws('|', p_kind, p_currency, p_lines::text, p_related));
  v_old_hash text;
BEGIN
  INSERT INTO ledger_transactions
    (kind, currency, client_id, idempotency_key, request_hash, related_transaction_id, memo)
  VALUES (p_kind, p_currency, p_client_id, p_idempotency_key, v_hash, p_related, p_memo)
  ON CONFLICT (client_id, idempotency_key) DO NOTHING
  RETURNING id INTO v_id;

  IF v_id IS NULL THEN                        -- đã thấy key này: retry
    SELECT id, request_hash INTO v_id, v_old_hash
    FROM ledger_transactions
    WHERE client_id = p_client_id AND idempotency_key = p_idempotency_key;
    IF v_old_hash <> v_hash THEN
      RAISE EXCEPTION 'idempotency key % đã dùng cho một yêu cầu khác', p_idempotency_key
        USING ERRCODE = 'unique_violation';
    END IF;
    RETURN v_id;                              -- trả lại giao dịch cũ, không ghi gì thêm
  END IF;

  IF EXISTS (SELECT 1
             FROM jsonb_to_recordset(p_lines) AS l(account_id bigint, amount bigint)
             JOIN accounts a ON a.id = l.account_id
             WHERE l.amount < 0 AND a.status <> 'active') THEN
    RAISE EXCEPTION 'tài khoản bị khóa không được chi tiền'
      USING ERRCODE = 'check_violation';
  END IF;

  INSERT INTO ledger_entries (transaction_id, account_id, amount, currency, posted_at)
  SELECT v_id, l.account_id, l.amount, p_currency, t.posted_at
  FROM jsonb_to_recordset(p_lines) AS l(account_id bigint, amount bigint)
  CROSS JOIN (SELECT posted_at FROM ledger_transactions WHERE id = v_id) AS t
  ORDER BY l.account_id;                      -- thứ tự khóa cố định → không deadlock

  RETURN v_id;
END $$;

-- ============ Quyền ============
-- Role là đối tượng của cả cluster, không thuộc database: tạo nếu chưa có.
DO $$ BEGIN CREATE ROLE wallet_app NOLOGIN;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
REVOKE ALL ON users, merchants, accounts, ledger_transactions, ledger_entries FROM PUBLIC;
GRANT SELECT ON users, merchants, accounts, ledger_transactions, ledger_entries TO wallet_app;
GRANT INSERT ON users, merchants TO wallet_app;
GRANT INSERT (kind, user_id, merchant_id, code, currency), UPDATE (status) ON accounts TO wallet_app;
REVOKE EXECUTE ON FUNCTION post_transaction(text, text, text, char, jsonb, bigint, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION post_transaction(text, text, text, char, jsonb, bigint, text) TO wallet_app;
```

**Ghi chú về hai cách giữ I1.** Lời giải dùng **cả hai** cơ chế của gợi ý 2, nhưng giao cho chúng hai việc khác nhau. Constraint trigger là **bảo đảm**: nó chặn mọi đường ghi, kể cả owner viết migration hay sửa dữ liệu lúc 2 giờ sáng. Hàm `SECURITY DEFINER` là **cửa vào**: nó gom idempotency, kiểm ví bị khóa, và sắp thứ tự khóa. Nếu chỉ được chọn một để giữ I1, hãy chọn trigger (ADR-1).

### 6.5 Tự phá

Trước hết là dữ liệu mẫu, cũng là bằng chứng **dữ liệu đúng được nhận**: 9 tài khoản (1–3 hệ thống, 4–6 ví của An, Bình, Chi, 7–9 merchant), 20 giao dịch tháng 9–10/2026, rồi happy path qua `post_transaction` với quyền ứng dụng.

```sql
-- Dữ liệu mẫu: ghi trực tiếp bằng owner để đặt được thời điểm quá khứ.
SET timezone = 'Asia/Ho_Chi_Minh';

INSERT INTO accounts (kind, code) VALUES
  ('system', 'bank_clearing'), ('system', 'fee_revenue'), ('system', 'withdrawal_in_flight');
INSERT INTO users (full_name, phone) VALUES
  ('An', '0901000001'), ('Bình', '0901000002'), ('Chi', '0901000003');
INSERT INTO accounts (kind, user_id) SELECT 'user_wallet', id FROM users ORDER BY id;
INSERT INTO merchants (name, fee_bps) VALUES
  ('Phở Hòa', 150), ('Cà phê Mộc', 100), ('Sách Cũ', 200);
INSERT INTO accounts (kind, merchant_id) SELECT 'merchant', id FROM merchants ORDER BY id;
-- id: 1 bank_clearing, 2 fee_revenue, 3 withdrawal_in_flight, 4 An, 5 Bình, 6 Chi,
--     7 Phở Hòa, 8 Cà phê Mộc, 9 Sách Cũ

-- Hàm chỉ dùng để seed dữ liệu quá khứ (ghi trực tiếp với quyền owner).
CREATE FUNCTION pg_temp.seed(p_at timestamptz, p_kind text, p_key text,
                             p_lines jsonb, p_related bigint DEFAULT NULL)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE v_id bigint;
BEGIN
  INSERT INTO ledger_transactions (kind, currency, client_id, idempotency_key,
                                   request_hash, related_transaction_id, posted_at)
  VALUES (p_kind, 'VND', 'seed', p_key, 'seed', p_related, p_at) RETURNING id INTO v_id;
  INSERT INTO ledger_entries (transaction_id, account_id, amount, currency, posted_at)
  SELECT v_id, l.account_id, l.amount, 'VND', p_at
  FROM jsonb_to_recordset(p_lines) AS l(account_id bigint, amount bigint)
  ORDER BY l.account_id;
  RETURN v_id;
END $$;

SELECT pg_temp.seed('2026-09-01 09:00+07', 'topup',   'k1',  '[{"account_id":1,"amount":-2000000},{"account_id":4,"amount":2000000}]');
SELECT pg_temp.seed('2026-09-01 10:00+07', 'topup',   'k2',  '[{"account_id":1,"amount":-1000000},{"account_id":5,"amount":1000000}]');
SELECT pg_temp.seed('2026-09-02 08:00+07', 'topup',   'k3',  '[{"account_id":1,"amount":-500000},{"account_id":6,"amount":500000}]');
SELECT pg_temp.seed('2026-09-03 12:00+07', 'transfer','k4',  '[{"account_id":4,"amount":-300000},{"account_id":5,"amount":300000}]');
SELECT pg_temp.seed('2026-09-05 07:30+07', 'payment', 'k5',  '[{"account_id":4,"amount":-150000},{"account_id":7,"amount":147750},{"account_id":2,"amount":2250}]');
SELECT pg_temp.seed('2026-09-05 08:15+07', 'payment', 'k6',  '[{"account_id":5,"amount":-60000},{"account_id":8,"amount":59400},{"account_id":2,"amount":600}]');
SELECT pg_temp.seed('2026-09-10 19:00+07', 'payment', 'k7',  '[{"account_id":6,"amount":-200000},{"account_id":9,"amount":196000},{"account_id":2,"amount":4000}]');
SELECT pg_temp.seed('2026-09-12 10:00+07', 'refund',  'k8',  '[{"account_id":9,"amount":-49000},{"account_id":2,"amount":-1000},{"account_id":6,"amount":50000}]', 7);
SELECT pg_temp.seed('2026-09-15 14:00+07', 'withdrawal', 'k9', '[{"account_id":4,"amount":-500000},{"account_id":3,"amount":500000}]');
SELECT pg_temp.seed('2026-09-16 09:00+07', 'withdrawal_settle', 'k10', '[{"account_id":3,"amount":-500000},{"account_id":1,"amount":500000}]', 9);
SELECT pg_temp.seed('2026-09-20 11:00+07', 'payment', 'k11', '[{"account_id":5,"amount":-80000},{"account_id":7,"amount":78800},{"account_id":2,"amount":1200}]');
SELECT pg_temp.seed('2026-09-20 15:00+07', 'reversal','k12', '[{"account_id":5,"amount":80000},{"account_id":7,"amount":-78800},{"account_id":2,"amount":-1200}]', 11);
SELECT pg_temp.seed('2026-09-30 23:30+07', 'payment', 'k13', '[{"account_id":4,"amount":-45000},{"account_id":8,"amount":44550},{"account_id":2,"amount":450}]');
SELECT pg_temp.seed('2026-10-01 05:00+07', 'payment', 'k14', '[{"account_id":6,"amount":-120000},{"account_id":7,"amount":118200},{"account_id":2,"amount":1800}]');
SELECT pg_temp.seed('2026-10-02 09:00+07', 'topup',   'k15', '[{"account_id":1,"amount":-300000},{"account_id":6,"amount":300000}]');
SELECT pg_temp.seed('2026-10-03 10:00+07', 'withdrawal', 'k16', '[{"account_id":5,"amount":-200000},{"account_id":3,"amount":200000}]');
SELECT pg_temp.seed('2026-10-04 10:00+07', 'reversal','k17', '[{"account_id":5,"amount":200000},{"account_id":3,"amount":-200000}]', 16);
SELECT pg_temp.seed('2026-10-05 20:00+07', 'payment', 'k18', '[{"account_id":4,"amount":-300000},{"account_id":9,"amount":294000},{"account_id":2,"amount":6000}]');
SELECT pg_temp.seed('2026-10-05 21:00+07', 'payment', 'k19', '[{"account_id":5,"amount":-500000},{"account_id":7,"amount":492500},{"account_id":2,"amount":7500}]');
SELECT pg_temp.seed('2026-10-10 16:00+07', 'withdrawal', 'k20', '[{"account_id":6,"amount":-100000},{"account_id":3,"amount":100000}]');

-- Happy path qua cửa chính, bằng quyền của ứng dụng
SET ROLE wallet_app;
-- Chuyển 10.000 từ An (4) sang Chi (6)
SELECT post_transaction('user:1', 'k-happy-1', 'transfer', 'VND',
  '[{"account_id":4,"amount":-10000},{"account_id":6,"amount":10000}]') AS first_call;
-- App timeout, gửi lại y hệt
SELECT post_transaction('user:1', 'k-happy-1', 'transfer', 'VND',
  '[{"account_id":4,"amount":-10000},{"account_id":6,"amount":10000}]') AS retry;
-- Cùng key nhưng client khác: là yêu cầu khác, hợp lệ
SELECT post_transaction('user:2', 'k-happy-1', 'transfer', 'VND',
  '[{"account_id":5,"amount":-5000},{"account_id":4,"amount":5000}]') AS other_client;
-- Khóa ví được (app có quyền UPDATE status)
UPDATE accounts SET status = 'active' WHERE id = 6;
RESET ROLE;
SELECT id, balance FROM accounts WHERE id IN (4,5,6) ORDER BY id;
SELECT count(*) AS tx_count FROM ledger_transactions;
```

Kết quả happy path: lần gọi đầu trả về giao dịch 21, lần gửi lại trả về **đúng 21**, cùng key nhưng client khác tạo giao dịch 23. Số dư sau đó: An 700.000, Bình 735.000, Chi 440.000.

Rồi tới bài phá:

```sql
-- Chạy sau 03-schema.sql + seed. Mỗi khối phải báo ERROR đúng như comment.
-- psql -v ON_ERROR_STOP=0 -f 04-break.sql

-- B1. Giao dịch lệch 10 đồng → bị chặn lúc COMMIT, không phải lúc INSERT
BEGIN;
INSERT INTO ledger_transactions (kind, currency, client_id, idempotency_key, request_hash)
VALUES ('transfer', 'VND', 'break', 'b1', 'x');
INSERT INTO ledger_entries (transaction_id, account_id, amount, currency, posted_at)
SELECT id, 4, -100, 'VND', posted_at FROM ledger_transactions WHERE idempotency_key = 'b1'
UNION ALL
SELECT id, 5,   90, 'VND', posted_at FROM ledger_transactions WHERE idempotency_key = 'b1';
COMMIT;
-- ❌ ERROR: giao dịch ... không cân: 2 dòng, tổng = -10

-- B2. Header không có dòng nào
INSERT INTO ledger_transactions (kind, currency, client_id, idempotency_key, request_hash)
VALUES ('topup', 'VND', 'break', 'b2', 'x');
-- ❌ ERROR: giao dịch ... không cân: 0 dòng, tổng = 0

-- B3. Lén thêm một dòng vào giao dịch cũ đã cân (giao dịch 4)
INSERT INTO ledger_entries (transaction_id, account_id, amount, currency, posted_at)
SELECT id, 6, 5000, 'VND', posted_at FROM ledger_transactions WHERE id = 4;
-- ❌ ERROR: giao dịch 4 không cân: 3 dòng, tổng = 5000

-- B4. Dòng 0 đồng
BEGIN;
INSERT INTO ledger_entries (transaction_id, account_id, amount, currency, posted_at)
SELECT id, 6, 0, 'VND', posted_at FROM ledger_transactions WHERE id = 4;
-- ❌ ERROR: ... violates check constraint "ledger_entries_amount_nonzero_chk"
ROLLBACK;

-- B5. Một tài khoản xuất hiện hai lần trong cùng giao dịch
BEGIN;
INSERT INTO ledger_entries (transaction_id, account_id, amount, currency, posted_at)
SELECT id, 4, 1, 'VND', posted_at FROM ledger_transactions WHERE id = 4;
-- ❌ ERROR: duplicate key value violates unique constraint "ledger_entries_pk"
ROLLBACK;

-- B6. Dòng có posted_at khác header (lùi ngày một bút toán)
BEGIN;
INSERT INTO ledger_entries (transaction_id, account_id, amount, currency, posted_at)
VALUES (4, 6, 1, 'VND', '2020-01-01');
-- ❌ ERROR: ... violates foreign key constraint "ledger_entries_transaction_fk"
ROLLBACK;

-- B7. Giao dịch USD ghi vào ví VND
BEGIN;
INSERT INTO ledger_transactions (kind, currency, client_id, idempotency_key, request_hash)
VALUES ('transfer', 'USD', 'break', 'b7', 'x');
INSERT INTO ledger_entries (transaction_id, account_id, amount, currency, posted_at)
SELECT id, 4, -100, 'USD', posted_at FROM ledger_transactions WHERE idempotency_key = 'b7';
-- ❌ ERROR: ... violates foreign key constraint "ledger_entries_account_fk"
ROLLBACK;

-- B8. Sửa một bút toán
UPDATE ledger_entries SET amount = amount + 1 WHERE transaction_id = 5 AND account_id = 2;
-- ❌ ERROR: sổ cái chỉ được ghi thêm: UPDATE trên ledger_entries bị cấm, hãy tạo giao dịch đảo

-- B9. Xóa một giao dịch
DELETE FROM ledger_transactions WHERE id = 11;
-- ❌ ERROR: sổ cái chỉ được ghi thêm: DELETE trên ledger_transactions bị cấm, hãy tạo giao dịch đảo

-- B10. Xóa sạch bút toán
TRUNCATE ledger_entries;
-- ❌ ERROR: sổ cái chỉ được ghi thêm: TRUNCATE trên ledger_entries bị cấm, hãy tạo giao dịch đảo

-- B11. Tự sửa số dư cache (kể cả owner)
UPDATE accounts SET balance = 999000000 WHERE id = 4;
-- ❌ ERROR: accounts.balance chỉ đổi qua ledger_entries

-- B12. Tạo ví có sẵn tiền
INSERT INTO accounts (kind, user_id, currency, balance)
SELECT 'user_wallet', 1, 'USD', 1000000;
-- ❌ ERROR: tài khoản mới phải có số dư 0, tiền chỉ vào qua giao dịch

-- B13. Chi quá số dư (An có 705.000)
SELECT post_transaction('user:1', 'b13', 'transfer', 'VND',
  '[{"account_id":4,"amount":-10000000},{"account_id":5,"amount":10000000}]');
-- ❌ ERROR: ... violates check constraint "accounts_balance_non_negative_chk"

-- B14. Đảo một giao dịch lần thứ hai (giao dịch 11 đã đảo bởi 12)
SELECT post_transaction('ops:1', 'b14', 'reversal', 'VND',
  '[{"account_id":5,"amount":80000},{"account_id":7,"amount":-78800},{"account_id":2,"amount":-1200}]', 11);
-- ❌ ERROR: duplicate key value violates unique constraint "ledger_transactions_one_closure_uq"

-- B15. Tất toán một lệnh rút đã bị đảo (giao dịch 16 đã đảo bởi 17)
SELECT post_transaction('ops:bank', 'b15', 'withdrawal_settle', 'VND',
  '[{"account_id":3,"amount":-200000},{"account_id":1,"amount":200000}]', 16);
-- ❌ ERROR: duplicate key value violates unique constraint "ledger_transactions_one_closure_uq"

-- B16. Hoàn tiền không chỉ ra thanh toán gốc
SELECT post_transaction('merchant:3', 'b16', 'refund', 'VND',
  '[{"account_id":9,"amount":-1000},{"account_id":6,"amount":1000}]');
-- ❌ ERROR: ... violates check constraint "ledger_transactions_related_chk"

-- B17. Dùng lại idempotency key cho yêu cầu khác (key 'k-happy-1' có ở happy path)
SELECT post_transaction('user:1', 'k-happy-1', 'transfer', 'VND',
  '[{"account_id":4,"amount":-99000},{"account_id":6,"amount":99000}]');
-- ❌ ERROR: idempotency key k-happy-1 đã dùng cho một yêu cầu khác

-- B18. Ví bị khóa không được chi
UPDATE accounts SET status = 'frozen' WHERE id = 6;   -- (setup, phải thành công)
SELECT post_transaction('user:3', 'b18', 'transfer', 'VND',
  '[{"account_id":6,"amount":-1000},{"account_id":4,"amount":1000}]');
-- ❌ ERROR: tài khoản bị khóa không được chi tiền
UPDATE accounts SET status = 'active' WHERE id = 6;   -- (dọn, phải thành công)

-- B19. Xóa user còn ví
DELETE FROM users WHERE id = 1;
-- ❌ ERROR: ... violates foreign key constraint "accounts_user_fk" on table "accounts"

-- B20. Hai ví VND cho cùng một user
INSERT INTO accounts (kind, user_id) VALUES ('user_wallet', 1);
-- ❌ ERROR: duplicate key value violates unique constraint "accounts_user_currency_uq"

-- B21. Ví user mà lại gắn merchant
INSERT INTO accounts (kind, user_id, merchant_id, currency) VALUES ('user_wallet', 2, 1, 'USD');
-- ❌ ERROR: ... violates check constraint "accounts_owner_chk"

-- B22–B24. Ứng dụng đi đường vòng, không qua post_transaction
SET ROLE wallet_app;
INSERT INTO ledger_transactions (kind, currency, client_id, idempotency_key, request_hash)
VALUES ('topup', 'VND', 'app', 'b22', 'x');
-- ❌ ERROR: permission denied for table ledger_transactions
UPDATE accounts SET balance = 0 WHERE id = 4;
-- ❌ ERROR: permission denied for table accounts
DELETE FROM ledger_entries;
-- ❌ ERROR: permission denied for table ledger_entries
RESET ROLE;
```

Kết quả trên PostgreSQL 18.4: **24/24 lệnh bị chặn** đúng lỗi ghi trong comment. Số dư ba ví trước và sau khi chạy không đổi.

**Hai phiên thật: chi quá số dư (R3).** Chuẩn bị một lần: ví Dũng có 100.000đ.

```sql
-- Chuẩn bị: ví Dũng có 100.000đ
INSERT INTO users (full_name, phone) VALUES ('Dũng', '0901000004');
INSERT INTO accounts (kind, user_id)
SELECT 'user_wallet', id FROM users WHERE phone = '0901000004';
SELECT post_transaction('bank', 'topup-dung', 'topup', 'VND',
  jsonb_build_array(jsonb_build_object('account_id', 1, 'amount', -100000),
                    jsonb_build_object('account_id', a.id, 'amount', 100000)))
FROM accounts a JOIN users u ON u.id = a.user_id WHERE u.phone = '0901000004';
```

Mở hai cửa sổ `psql`. Phiên A chuyển 80.000đ cho An và **giữ transaction 1 giây**:

```sql
SELECT a.id AS dung FROM accounts a JOIN users u ON u.id = a.user_id
WHERE u.phone = '0901000004' \gset
BEGIN;
SELECT post_transaction('user:dung', 'race-a', 'transfer', 'VND',
  jsonb_build_array(jsonb_build_object('account_id', :dung, 'amount', -80000),
                    jsonb_build_object('account_id', 4, 'amount', 80000)));
SELECT pg_sleep(1);
COMMIT;
```

Trong lúc A đang ngủ, phiên B chuyển 80.000đ cho Bình:

```sql
SELECT a.id AS dung FROM accounts a JOIN users u ON u.id = a.user_id
WHERE u.phone = '0901000004' \gset
\timing on
SELECT post_transaction('user:dung', 'race-b', 'transfer', 'VND',
  jsonb_build_array(jsonb_build_object('account_id', :dung, 'amount', -80000),
                    jsonb_build_object('account_id', 5, 'amount', 80000)));
```

Kết quả đo trên PG 18.4, hai tiến trình `psql` thật: B **đứng chờ 815 ms** (chính là phần còn lại của giây A giữ khóa hàng `accounts` của Dũng), rồi nhận `ERROR: new row for relation "accounts" violates check constraint "accounts_balance_non_negative_chk"`. A commit bình thường. Số dư cuối: **20.000đ**. Chạy lại bằng hai kết nối Node `pg` cho kết quả tương tự (chờ 811 ms, mã lỗi `23514`). B thấy số dư mới chứ không phải 100.000đ là nhờ hành vi của `UPDATE` ở Read Committed: sau khi chờ khóa, nó **đọc lại phiên bản mới nhất** của hàng rồi mới tính `balance + amount` ([Transaction · mục 5](../../4-transactions/01-transactions-and-concurrency.md#5-ba-cách-chống-oversell--chọn-cái-nào), cách 1).

Đối chứng với cách ngây thơ, "tính `SUM` rồi mới `INSERT`", trên một bảng không có cache: cả hai phiên đều thấy 100.000đ, cả hai cùng chi, **số dư cuối −60.000đ**. Bảng chỉ có `INSERT` thì không có hàng nào để tranh chấp, và đó chính là lý do cache trên `accounts` không chỉ để đọc nhanh: nó là **điểm xếp hàng**.

**Hai phiên thật: deadlock.** Phiên A chuyển 4→5, phiên B chuyển 5→4, mỗi phiên chèn dòng của mình trước (khóa ví mình), chờ 300 ms, rồi chèn dòng kia: sau khoảng 1,3 giây Postgres báo `40P01 deadlock detected` cho một phiên. Cùng kịch bản qua `post_transaction` (chèn theo `ORDER BY account_id`): B chờ A khoảng 300 ms rồi cả hai cùng thành công. Thử tải: 8 phiên × 40 lệnh chuyển ngược chiều giữa hai ví, phiên bản chèn "bên chi trước" bị **223 deadlock trên 320 lệnh** và mất 224 giây; phiên bản `ORDER BY account_id` được **0 deadlock** trong 0,5 giây.

**Hai phiên thật: retry khi lần đầu chưa COMMIT (R4).** A gọi `post_transaction(..., 'pay-777', ...)` và giữ transaction 1 giây. B gửi lại y hệt sau 200 ms: B **đứng chờ** ở unique index của `(client_id, idempotency_key)` khoảng 810 ms, rồi `ON CONFLICT DO NOTHING` không chèn gì, hàm trả về **đúng id giao dịch của A**. Đếm trong DB: 1 giao dịch. Không cần trạng thái `in_progress`, vì toàn bộ công việc nằm trong một transaction DB: hoặc nó đã commit trọn vẹn, hoặc nó chưa tồn tại.

### 6.6 Truy vấn

Index `ledger_entries (account_id, posted_at) INCLUDE (amount)` phục vụ Q2, Q3, Q5 và cả việc dò từng merchant ở Q7. Index trên `ledger_transactions (posted_at)` phục vụ Q6. Q1 và Q4 quét toàn bộ, nên là job ban đêm, không phải truy vấn của API.

```sql
SET timezone = 'Asia/Ho_Chi_Minh';

-- Q1. Đối soát cache với lịch sử (job đêm) — phải ra 0 hàng
SELECT a.id, a.kind, a.balance AS cached, coalesce(sum(e.amount), 0) AS from_entries
FROM accounts a
LEFT JOIN ledger_entries e ON e.account_id = a.id
WHERE a.balance IS NOT NULL
GROUP BY a.id
HAVING a.balance <> coalesce(sum(e.amount), 0);

-- Q2. Số dư ví An (id 4) lúc 23:59:59 ngày 15/09/2026 giờ VN
SELECT coalesce(sum(amount), 0) AS balance_at
FROM ledger_entries
WHERE account_id = 4
  AND posted_at < timestamptz '2026-09-16 00:00+07';

-- Q3. Sao kê tháng 9/2026 của Chi (id 6): đầu kỳ + từng dòng + số dư chạy
WITH params AS (
  SELECT 6::bigint AS account_id,
         timestamptz '2026-09-01 00:00+07' AS from_ts,
         timestamptz '2026-10-01 00:00+07' AS to_ts
), opening AS (
  SELECT coalesce(sum(e.amount), 0) AS balance
  FROM ledger_entries e, params p
  WHERE e.account_id = p.account_id AND e.posted_at < p.from_ts
)
SELECT e.posted_at, t.kind, t.id AS transaction_id, e.amount,
       o.balance + sum(e.amount) OVER (ORDER BY e.posted_at, e.transaction_id) AS running_balance
FROM ledger_entries e
JOIN ledger_transactions t ON t.id = e.transaction_id
CROSS JOIN params p
CROSS JOIN opening o
WHERE e.account_id = p.account_id
  AND e.posted_at >= p.from_ts AND e.posted_at < p.to_ts
ORDER BY e.posted_at, e.transaction_id;

-- Q3-bẫy. Cùng câu hỏi nhưng cắt tháng theo UTC — SAI
SELECT sum(amount) AS closing_if_utc_month
FROM ledger_entries
WHERE account_id = 6
  AND posted_at < (timestamp '2026-10-01 00:00' AT TIME ZONE 'UTC');

-- Q4. Bảng cân đối thử — dòng TỔNG phải bằng 0
SELECT CASE WHEN GROUPING(a.kind) = 1 THEN 'TỔNG' ELSE a.kind END AS kind,
       sum(e.amount) AS total
FROM ledger_entries e
JOIN accounts a ON a.id = e.account_id
GROUP BY ROLLUP (a.kind)
ORDER BY GROUPING(a.kind), a.kind;

-- Q5. Doanh thu phí ròng theo ngày, tháng 9
SELECT (e.posted_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AS day,
       sum(e.amount) AS fee_net
FROM ledger_entries e
WHERE e.account_id = (SELECT id FROM accounts WHERE code = 'fee_revenue' AND currency = 'VND')
  AND e.posted_at >= timestamptz '2026-09-01 00:00+07'
  AND e.posted_at <  timestamptz '2026-10-01 00:00+07'
GROUP BY 1
ORDER BY 1;

-- Q6. Giao dịch không cân hoặc thiếu dòng — phải ra 0 hàng
SELECT t.id, count(e.account_id) AS lines, coalesce(sum(e.amount), 0) AS total
FROM ledger_transactions t
LEFT JOIN ledger_entries e ON e.transaction_id = t.id
WHERE t.posted_at >= timestamptz '2026-09-01 00:00+07'   -- job: now() - interval '2 hours'
GROUP BY t.id
HAVING count(e.account_id) < 2 OR coalesce(sum(e.amount), 0) <> 0;

-- Q7. Top merchant theo doanh số ròng tháng 9
SELECT m.name,
       count(*) FILTER (WHERE t.kind = 'payment')                       AS payments,
       sum(e.amount) FILTER (WHERE t.kind = 'payment')                  AS received,
       coalesce(-sum(e.amount) FILTER (WHERE t.kind <> 'payment'), 0)   AS refunded_or_reversed,
       sum(e.amount)                                                    AS net_volume
FROM ledger_entries e
JOIN ledger_transactions t ON t.id = e.transaction_id
JOIN accounts a            ON a.id = e.account_id AND a.kind = 'merchant'
JOIN merchants m           ON m.id = a.merchant_id
WHERE t.kind IN ('payment', 'refund', 'reversal')
  AND e.posted_at >= timestamptz '2026-09-01 00:00+07'
  AND e.posted_at <  timestamptz '2026-10-01 00:00+07'
GROUP BY m.id, m.name
ORDER BY net_volume DESC
LIMIT 10;

-- Q8. Thanh toán bị hoàn vượt số tiền gốc — phải ra 0 hàng
WITH paid AS (
  SELECT e.transaction_id AS payment_id, -e.amount AS paid
  FROM ledger_entries e
  JOIN ledger_transactions t ON t.id = e.transaction_id AND t.kind = 'payment'
  JOIN accounts a            ON a.id = e.account_id AND a.kind = 'user_wallet'
), refunded AS (
  SELECT r.related_transaction_id AS payment_id, sum(e.amount) AS refunded
  FROM ledger_transactions r
  JOIN ledger_entries e ON e.transaction_id = r.id
  JOIN accounts a       ON a.id = e.account_id AND a.kind = 'user_wallet'
  WHERE r.kind = 'refund'
  GROUP BY r.related_transaction_id
)
SELECT p.payment_id, p.paid, r.refunded
FROM paid p
JOIN refunded r USING (payment_id)
WHERE r.refunded > p.paid;

-- Job I12. Lệnh rút chưa tất toán, chưa đảo sau 3 ngày (mốc cố định để chạy lại được; job thật dùng now())
SELECT w.id, w.posted_at, -e.amount AS amount
FROM ledger_transactions w
JOIN ledger_entries e ON e.transaction_id = w.id AND e.amount < 0
WHERE w.kind = 'withdrawal'
  AND w.posted_at < timestamptz '2026-10-25 00:00+07' - interval '3 days'
  AND NOT EXISTS (SELECT 1 FROM ledger_transactions c
                  WHERE c.related_transaction_id = w.id
                    AND c.kind IN ('withdrawal_settle', 'reversal'));
```

Kết quả trên dữ liệu mẫu, sau bài phá nhưng **trước** phần hai phiên (phần đó thêm ví Dũng nên Q4 sẽ khác, dòng TỔNG thì vẫn là 0):

| Truy vấn | Kết quả |
| --- | --- |
| Q1 | 0 hàng |
| Q2 | An lúc 23:59:59 ngày 15/09: **1.050.000** |
| Q3 | Chi tháng 9: đầu kỳ 0 → nạp 500.000 → trả 200.000 → được hoàn 50.000 → cuối kỳ **350.000**. Nếu cắt tháng theo UTC, giao dịch 05:00 sáng 01/10 giờ Việt Nam (22:00 ngày 30/09 UTC) bị kéo vào tháng 9 và cuối kỳ thành **230.000**: sai 120.000 |
| Q4 | merchant 1.303.400 · system −3.178.400 · user_wallet 1.875.000 · **TỔNG 0** |
| Q5 | 05/09: 2.850 · 10/09: 4.000 · 12/09: −1.000 (hoàn phí) · 20/09: 0 (thanh toán bị đảo cùng ngày) · 30/09: 450 |
| Q6 | 0 hàng |
| Q7 | Phở Hòa 147.750 · Sách Cũ 147.000 · Cà phê Mộc 103.950 |
| Q8 | 0 hàng (thanh toán 7: trả 200.000, đã hoàn 50.000) |
| Lệnh rút treo | Giao dịch 20 (rút 100.000 của Chi, 10/10, chưa tất toán) |

### 6.7 ADR

**ADR-1: Giữ "tổng = 0" bằng constraint trigger hoãn tới COMMIT**

**Tôi chọn:** constraint trigger `DEFERRABLE INITIALLY DEFERRED` trên cả `ledger_entries` và `ledger_transactions`, cộng thêm hàm `post_transaction` làm cửa vào cho ứng dụng.
**Vì:** trigger chặn **mọi** đường ghi, kể cả owner, script migration, công cụ admin. Hàm `SECURITY DEFINER` chỉ chặn được người không có quyền owner; một lần ai đó "sửa nhanh bằng psql" là đủ thủng.
**Tôi chấp nhận đánh đổi:** mỗi dòng chèn kéo theo một lần `SUM` lúc COMMIT (giao dịch 3 dòng = 4 lần kiểm). Lỗi xuất hiện ở `COMMIT`, nên code ứng dụng phải bắt lỗi ở đó. Trigger vẫn bị tắt bởi `session_replication_role = replica` (xem 6.8).
**Tôi sẽ đổi ý nếu:** tải ghi vượt **3.000 giao dịch/giây** kéo dài và `pg_stat_user_functions` cho thấy `ledger_check_balanced` chiếm **> 15%** thời gian ghi. Khi đó chuyển kiểm tra vào hàm ghi (kiểm một lần trên jsonb đầu vào), bỏ trigger, và chạy Q6 mỗi 5 phút thay vì mỗi giờ.

**ADR-2: Số dư cache chỉ cho ví khách và merchant**

**Tôi chọn:** `accounts.balance` có giá trị với `user_wallet` và `merchant`, là `NULL` với `system`. Trigger cập nhật cache trong cùng transaction với bút toán.
**Vì:** cache tồn tại để có chỗ đặt `CHECK (balance >= 0)` và để có **một hàng làm điểm xếp hàng**. Tài khoản hệ thống không cần cả hai thứ đó, mà cache trên chúng biến `fee_revenue` thành hàng nóng mà mọi thanh toán phải chờ.
**Tôi chấp nhận đánh đổi:** số dư tài khoản hệ thống phải tính bằng `SUM` trên hàng trăm triệu dòng. Một merchant cực lớn vẫn là hàng nóng: mỗi thanh toán giữ khóa hàng merchant tới lúc COMMIT.
**Tôi sẽ đổi ý nếu:** một merchant vượt **200 thanh toán/giây** trong giờ cao điểm (hiện tại 50), thì chia thành N tài khoản con và gom định kỳ; hoặc cần hạn mức cho một tài khoản hệ thống (ví dụ quỹ khuyến mãi không được âm quá 500 triệu), thì bật cache cho riêng tài khoản đó.

**ADR-3: Tiền là `bigint` đơn vị nhỏ nhất, kèm `currency`**

**Tôi chọn:** `amount bigint` tính bằng đơn vị nhỏ nhất của loại tiền (đồng với VND, cent với USD), cột `currency char(3)` trên mọi bảng.
**Vì:** module [Kiểu dữ liệu](../03-data-types.md#2-tiền--kiểu-quan-trọng-nhất-và-cũng-bị-làm-sai-nhiều-nhất) khuyến nghị `numeric` cho **giá sản phẩm**, vì giá còn đi qua phép nhân phần trăm chiết khấu. Sổ cái thì khác: nó không nhân chia gì cả, chỉ cộng. Phép chia (tính phí) xảy ra **trước** khi ghi sổ, ở tầng ứng dụng, và kết quả đã làm tròn về đồng. `bigint` cộng nhanh hơn, nhỏ hơn (8 byte cố định), và ép mọi người làm tròn **trước** khi ghi.
**Tôi chấp nhận đánh đổi:** mọi chỗ hiển thị phải biết số chữ số thập phân của từng loại tiền (VND 0, USD 2). Quên một chỗ là lệch 100 lần ở ví USD.
**Tôi sẽ đổi ý nếu:** cần lưu phần lẻ dưới đơn vị nhỏ nhất, ví dụ lãi tiết kiệm cộng dồn theo ngày hoặc tỷ giá quy đổi, thì dùng `numeric(19,4)` cho các bảng đó (không nhất thiết cho sổ cái).

**ADR-4: Khóa chính `(transaction_id, account_id)`, sẵn sàng partition theo dải `transaction_id`**

**Tôi chọn:** chưa partition. Khóa chính `ledger_entries` là `(transaction_id, account_id)`; khi cần, partition **cả hai bảng** theo `RANGE` của id giao dịch.
**Vì:** ước lượng 300.000 giao dịch/ngày × khoảng 2,5 dòng ≈ **750.000 dòng/ngày ≈ 275 triệu dòng/năm**. Đo thực tế trên PG 18 với cùng cấu trúc và hai index: khoảng **150 byte/dòng**, tức khoảng **40 GB/năm, 400 GB sau 10 năm** chỉ riêng `ledger_entries`. Partition là cần, chủ yếu để tách dữ liệu quá 10 năm và để `VACUUM` làm việc trên mảnh nhỏ. `id` tăng theo thời gian, nên dải id gần như là dải thời gian. Đã kiểm trên PG 18: partition theo id **giữ nguyên mọi khóa**, kể cả FK tự tham chiếu `related_transaction_id` và FK tổng hợp. Partition theo `posted_at` thì PG từ chối khóa chính hiện tại (`unique constraint on partitioned table must include all partitioning columns`), buộc đổi khóa của **cả hai** bảng và của FK tự tham chiếu.
**Tôi chấp nhận đánh đổi:** sao kê lọc theo `posted_at` không được cắt tỉa partition, phải dò index của từng partition, trừ khi thêm điều kiện dải id (lấy từ một bảng nhỏ "tháng → id đầu tiên").
**Tôi sẽ đổi ý nếu:** `ledger_entries` vượt **500 triệu dòng** (khoảng 2 năm), thì partition theo dải id hàng tháng. Nếu sau đó sao kê p95 vượt **50 ms** vì phải dò quá **60 partition**, thì chuyển sang partition theo `posted_at` và chấp nhận đổi khóa.

### 6.8 Lời giải này sai khi nào

- **Khi trigger bị tắt.** `SET session_replication_role = replica` (mà `pg_restore --disable-triggers` và logical replication dùng) tắt **mọi** trigger, kể cả constraint trigger và FK. Đã thử: dưới chế độ đó, một giao dịch một dòng lệch 777đ và một lần sửa tay số dư đều lọt, và **Q1, Q6 bắt được cả hai**. Đó là lý do hai job đối soát không phải đồ trang trí.
- **`posted_at` là lúc BEGIN, không phải lúc COMMIT.** `now()` cố định từ đầu transaction. Một transaction mở lúc 23:59:59 và commit lúc 00:00:02 mang ngày hôm trước, **sau** khi sao kê hôm trước có thể đã chốt. Giữ transaction ngắn, và chốt sao kê, báo cáo phí với độ trễ vài phút. Cùng lý do đó, job Q6 không được dùng "id lớn nhất đã kiểm" làm mốc: id cấp lúc chèn, commit theo thứ tự khác.
- **Ứng dụng tự gửi thời điểm.** Khi viết bài thử bằng Node, lần đầu gửi `posted_at` từ đối tượng `Date` của JavaScript: nó chỉ có độ chính xác mili giây, mất phần micro giây, và FK tổng hợp từ chối. Đó là thiết kế đúng (dòng phải khớp header tuyệt đối), nhưng nó nhắc bạn: để DB sinh thời gian, đừng để ứng dụng gửi.
- **Merchant cực nóng.** Xem ADR-2. Ở 50 thanh toán/giây ổn, ở vài trăm thì hàng merchant thành nút thắt.
- **I11 và I12 vẫn ở mức D.** Hoàn tiền vượt gốc chỉ được phát hiện sau, không bị chặn trước.
- **Id có lỗ.** Mỗi lần retry, `INSERT ... ON CONFLICT` vẫn tiêu một giá trị sequence (trong dữ liệu mẫu, giao dịch happy path là 21 và 23, không có 22). Đừng dùng id làm số chứng từ liên tục cho cơ quan thuế.
- **Không có quy đổi tiền tệ.** Ví USD hoạt động được, nhưng chuyển từ ví VND sang ví USD là không thể (mục 7).

</details>

---

## 7. Mở rộng

Mỗi biến thể dưới đây buộc bạn sửa mô hình, không chỉ thêm cột. Làm ít nhất một cái.

**Mở rộng A — Quy đổi tiền tệ.** Du học sinh nạp VND rồi chuyển sang ví USD theo tỷ giá trong ngày. Bất biến "tổng = 0" giờ không còn đúng nguyên dạng, vì không thể cộng VND với USD.
*Gợi ý:* giao dịch có bốn dòng, hai dòng mỗi loại tiền, đi qua một cặp tài khoản FX của nền tảng. Bất biến trở thành "tổng = 0 **theo từng loại tiền** trong giao dịch". Hai FK tổng hợp về `currency` trong lời giải phải đổi thế nào?

**Mở rộng B — Giữ tiền hai bước (pre-authorization).** Khách đặt xe; app giữ 150.000đ lúc đặt, chỉ trừ thật số tiền cuối cùng (có thể ít hơn) lúc kết thúc chuyến, phần dư nhả ra. Khách thấy hai con số: "số dư" và "số dư khả dụng".
*Gợi ý:* tiền đang giữ là một tài khoản tạm, hay một bảng giữ chỗ có hạn như [Quyết định #4](../05-schema-design-workshop.md#5-quyết-định-4-tồn-kho--mô-hình-chống-oversell)? Lệnh giữ quá 7 ngày phải tự nhả.

**Mở rộng C — Một merchant nhận 2.000 thanh toán/giây.** Một chuỗi bán lẻ tổ chức flash sale qua VíXanh. Lời giải tham khảo xếp hàng mọi thanh toán trên một hàng `accounts`.
*Gợi ý:* chia merchant thành 32 tài khoản con, chọn ngẫu nhiên khi ghi, gom về tài khoản chính mỗi phút. Merchant không cần `CHECK` khi **nhận** tiền, chỉ khi **chi** (hoàn tiền, rút). Điều đó cho bạn tự do gì?

### Tiêu chí tự đánh giá

- [ ] Giải thích được vì sao `bank_clearing` âm là **đúng**, và nó âm bao nhiêu nghĩa là gì
- [ ] Nói được vì sao `CHECK` không giữ được "tổng = 0", và vì sao kiểm ở cuối **câu lệnh** cũng chưa đủ
- [ ] Phân biệt được vai trò của constraint trigger (bảo đảm) và hàm `SECURITY DEFINER` (cửa vào), và chọn được cái nào khi chỉ được giữ một
- [ ] Giải thích được vì sao "tính `SUM` rồi mới `INSERT`" để lọt chi quá, còn `UPDATE` cache có `CHECK` thì không, bằng ngôn ngữ khóa hàng
- [ ] Tự dựng lại được deadlock hai chiều và sửa bằng một dòng `ORDER BY`
- [ ] Giải thích được vì sao idempotency ở đây không cần trạng thái `in_progress`, và khi nào thì cần lại
- [ ] Viết được truy vấn số dư tại một thời điểm quá khứ, và chỉ ra chỗ cắt tháng theo UTC làm sai sao kê
- [ ] Nói được bảng nào cần partition sau 10 năm, theo cột nào, và khóa chính của bạn có cho phép không, kèm con số

---

**Tiếp theo:** [Capstone 3 · SaaS nhiều khách hàng](./03-multi-tenant.md)

**Quay lại:** [Capstone hub](./README.md)

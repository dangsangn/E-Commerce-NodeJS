# Capstone 3 — SaaS nhiều khách hàng

> **Thời lượng ước tính:** 10–14 giờ (4 giờ hỏi và thiết kế, 4 giờ DDL + Row-Level Security, 3 giờ tự phá và truy vấn, 2 giờ ADR).
>
> **Điều kiện tiên quyết:** [Khóa và ràng buộc](../04-constraints-and-keys.md) · [Workshop thiết kế schema](../05-schema-design-workshop.md) · [Capstone hub](./README.md). Nên đọc lướt [Transaction và concurrency](../../4-transactions/01-transactions-and-concurrency.md) mục 4 trước phần giới hạn gói cước.
>
> **Bất biến linh hồn:** dữ liệu của công ty A **không bao giờ** đọc được, ghi được hay liên kết được từ ngữ cảnh của công ty B, **kể cả khi một API quên viết `WHERE org_id = ...`**.

---

## Mục lục

1. [Bản mô tả từ product owner](#1-bản-mô-tả-từ-product-owner)
2. [Vì sao bài này khó](#2-vì-sao-bài-này-khó)
3. [Việc của bạn](#3-việc-của-bạn)
4. [Gợi ý theo tầng](#4-gợi-ý-theo-tầng)
5. [Tiêu chí riêng của domain](#5-tiêu-chí-riêng-của-domain)
6. [Lời giải tham khảo](#6-lời-giải-tham-khảo)
7. [Mở rộng](#7-mở-rộng)
8. [Tiêu chí tự đánh giá](#tiêu-chí-tự-đánh-giá)

---

## 1. Bản mô tả từ product owner

> **Từ:** Hà — Product Owner, TaskFlow
> **Gửi:** team backend
> **Chủ đề:** Viết lại database trước khi ký hợp đồng enterprise
>
> TaskFlow là phần mềm quản lý dự án cho doanh nghiệp. Mỗi khách hàng là một **công ty** (trong code ta gọi là organization). Công ty có **thành viên**, thành viên tạo **project**, trong project có **task**. Task có người được giao, hạn chót, trạng thái, **bình luận** và **file đính kèm**.
>
> Số liệu hiện tại: **8.000 công ty**, khoảng **150.000 người dùng**, 70% công ty dùng gói Free. Công ty lớn nhất có 3.500 người và **1,8 triệu task**. Công ty nhỏ nhất có 2 người và 11 task. Tổng cộng ta dự kiến **40 triệu task** và **120 triệu bình luận** sau ba năm.
>
> Một số điều team cần biết:
>
> - Một người có thể làm cho **nhiều công ty** (freelancer, agency). Họ đăng nhập một lần và chuyển qua lại giữa các công ty. Trang **"Việc của tôi"** phải gom task được giao cho họ từ mọi công ty họ tham gia.
> - Vai trò trong công ty: chủ sở hữu, quản trị, thành viên, khách. Một người có thể là quản trị ở công ty này và khách ở công ty khác.
> - Gói **Free tối đa 5 project**. Gói Pro 50. Enterprise thì theo hợp đồng.
> - Xóa project thì cho vào **thùng rác**, khôi phục được trong 30 ngày.
> - Khách hỏi rất nhiều câu kiểu "**ai đã đổi hạn chót của task này?**". Ta cần biết ai sửa gì, lúc nào.
> - Khi một công ty hủy hợp đồng, họ được **xuất toàn bộ dữ liệu**, rồi ta phải **xóa sạch** trong vòng 30 ngày (điều khoản hợp đồng).
> - Báo cáo "task quá hạn" đang bị khách ở Nhật phàn nàn là sai giờ.
>
> Và điều quan trọng nhất: năm ngoái một đối thủ của ta bị lộ dữ liệu vì **một API quên lọc theo công ty**, khách A xem được task của khách B. Báo chí viết ba ngày. **Chuyện đó không được xảy ra với ta.** Khách enterprise sắp ký còn hỏi: "dữ liệu của chúng tôi có nằm chung database với công ty khác không?"
>
> Cảm ơn team!

Đọc lại bản mô tả và đếm những chỗ Hà **không nói**. Ít nhất năm chỗ trong đó sẽ đổi schema của bạn.

---

## 2. Vì sao bài này khó

Hai capstone trước có bất biến linh hồn nằm trên **dữ liệu**: hai booking không chồng nhau, tổng nợ bằng tổng có. Bài này khác. Bất biến linh hồn nằm trên **mọi truy vấn**. Không có hàng nào "sai" khi khách A đọc được task của khách B. Hàng đó hoàn toàn đúng. Cái sai là **ai đang nhìn nó**.

Hãy hình dung một tòa nhà văn phòng cho thuê. Cách cũ là dặn bảo vệ "nhớ đừng cho người công ty A vào tầng của công ty B". Cách đúng là **thẻ từ**: cửa tự từ chối, kể cả khi bảo vệ quên. Code ứng dụng là người bảo vệ. Database phải là thẻ từ.

Ba câu hỏi làm bài này khó:

1. **Làm sao để database tự chặn khi code quên `WHERE org_id = ...`?** `CHECK` chỉ nhìn một hàng, FK chỉ nhìn khóa. Không constraint nào bạn đã học biết "người đang hỏi là ai". Bạn cần một cơ chế mới.
2. **Nhưng có những truy vấn xuyên tenant hoàn toàn hợp lệ.** Trang "Việc của tôi" gom task từ ba công ty. Job billing đếm project của 8.000 công ty. Bức tường phải có cửa. Cửa đặt ở đâu để nó không trở thành lỗ hổng?
3. **"Tối đa 5 project" là luật trên nhiều hàng.** `CHECK` không đếm được. Và hai người cùng bấm "Tạo project" một lúc thì sao?

Câu 3 bạn đã gặp. Nó chính là `stock_reserved` ở [Workshop mục 5](../05-schema-design-workshop.md#5-quyết-định-4-tồn-kho--mô-hình-chống-oversell) và giới hạn lượt dùng mã giảm giá ở [Database diagram mục 9.6](../02-database-diagram.md#96--khuyến-mãi): **đưa con số cần kiểm tra vào một hàng**. Còn câu "task không được trỏ sang project của công ty khác" có họ hàng gần là bẫy `skus.shop_id` ở [Workshop mục 6](../05-schema-design-workshop.md#6-cụm-bảng-còn-lại--spec-ngắn). Ở đó nó là kỹ thuật "đẹp, đáng thử". Ở đây nó là bắt buộc.

---

## 3. Việc của bạn

### Truy vấn nghiệp vụ phải viết được

| # | Truy vấn | Bẫy cần để ý |
| --- | --- | --- |
| **Q1** | Task đang mở được giao cho tôi, **ở mọi công ty tôi tham gia**, sắp theo hạn chót | Hợp lệ xuyên tenant. Cơ chế cô lập của bạn cho phép nó bằng cách nào? |
| **Q2** | Số task quá hạn theo từng project của công ty hiện tại | "Hôm nay" là hôm nay ở đâu? |
| **Q3** | Activity feed của một project: 20 thay đổi gần nhất (ai, sửa gì, giá trị cũ → mới), có phân trang | Lấy từ lịch sử, không phải từ trạng thái hiện tại |
| **Q4** | Mức dùng của công ty so với gói: số project / giới hạn, số thành viên, dung lượng file | Con số trên màn hình có khớp với thực tế không? |
| **Q5** | Tìm task theo tiêu đề (chứa chuỗi, không phân biệt hoa thường) trong công ty hiện tại | Index nào, khi công ty bé và công ty khổng lồ cùng nằm một bảng? |
| **Q6** | Thành viên của công ty kèm vai trò và số task đang mở của mỗi người | |
| **Q7** | Job đối soát: công ty không còn chủ sở hữu nào, bộ đếm lệch với thực tế | Chạy bằng role nào? |
| **Q8** | Xuất toàn bộ dữ liệu của một công ty (bước 1 của offboarding) | |

### Yêu cầu riêng của domain

- **Chọn mô hình cô lập** (database riêng / schema riêng / bảng chung) và bảo vệ lựa chọn bằng một ADR có con số.
- Nếu chọn bảng chung: bảo vệ bất biến linh hồn ở **tầng database**, và `04-break.sql` phải chạy bằng **role mà ứng dụng thật dùng**, không phải `postgres`.
- Lịch sử thay đổi (bước 7 của quy trình) đủ để trả lời "ai đổi hạn chót của task này, từ ngày nào sang ngày nào".
- Có kế hoạch offboarding: xuất, rồi xóa sạch một công ty mà không khóa cả hệ thống.

### Bộ bài nộp

Đúng bảy file ở [hub mục 4](./README.md#4-bộ-bài-nộp-chuẩn), trong thư mục `docs/database/my-capstones/multi-tenant/`, database riêng `cap_tenant`.

---

## 4. Gợi ý theo tầng

Mở từng tầng một. Mở tầng sau chỉ khi đã kẹt ở tầng trước ít nhất 30 phút.

<details>
<summary>Gợi ý 1 — Chọn mô hình cô lập trước khi vẽ bảng nào</summary>

Câu hỏi đầu tiên không phải "có những bảng nào", mà là "**dữ liệu của các khách nằm cách nhau bao xa**". Có ba mô hình:

| | Database riêng mỗi tenant | Schema riêng mỗi tenant | Bảng chung + `tenant_id` |
| --- | --- | --- | --- |
| Cô lập | Mạnh nhất: khác database, không JOIN nhầm được | Trung bình: một `search_path` sai là đọc nhầm | Yếu nhất **nếu chỉ dựa vào code**. Cần RLS để bù |
| Số tenant hợp lý (kinh nghiệm thực tế) | Vài chục đến vài trăm | Vài trăm đến vài nghìn | Không giới hạn thực tế |
| Migration | Chạy N lần, có lần sẽ hỏng giữa chừng | Chạy N lần | Chạy một lần |
| Connection | Mỗi database cần pool riêng. `max_connections` mặc định là 100 | Một pool, nhưng phải đổi `search_path` mỗi request | Một pool |
| Catalog | N bản sao của mọi bảng | 8.000 tenant × 10 bảng × ~3 index ≈ 240.000 relation. `pg_dump`, autovacuum, bộ nhớ cache catalog của mỗi connection đều phình | Một bộ bảng |
| Truy vấn xuyên tenant (Q1, billing) | N truy vấn, gom ở app | `UNION ALL` qua N schema | Một truy vấn |
| Khôi phục **một** tenant từ backup | Dễ: restore một database | Khá dễ: `pg_dump -n` | Khó: phải lọc theo `tenant_id` từng bảng |
| Noisy neighbour | Tách hẳn được (đặt sang server khác) | Chung tài nguyên | Chung tài nguyên **và** chung thống kê của planner |

Với số liệu của Hà (8.000 công ty, 70% Free, trang "Việc của tôi" xuyên công ty), hãy tự tính: mô hình nào còn sống được ở 20.000 công ty?

Rồi trước khi vẽ, viết ra các câu hỏi cho PO. Gợi ý một số hướng:

- Hạ gói từ Pro (12 project) xuống Free (tối đa 5) thì sao? Chặn hạ gói, hay cho phép nhưng khóa tạo mới?
- Project trong thùng rác có tính vào giới hạn 5 không?
- Thành viên rời công ty thì task đang giao cho họ thế nào? Bình luận họ viết thế nào?
- "Xóa sạch" có bao gồm lịch sử thay đổi không? Còn file trên object storage?
- Khách enterprise "không chung database" là yêu cầu hợp đồng thật, hay chỉ là câu hỏi?

</details>

<details>
<summary>Gợi ý 2 — tenant_id nằm trong khóa, và mini-lesson Row-Level Security</summary>

### `tenant_id` không chỉ là một cột lọc

Nếu bạn chọn bảng chung, mỗi bảng thuộc tenant có `org_id NOT NULL`. Nhưng chỉ có cột thì chưa đủ. Câu hỏi: **task của công ty 1 có thể trỏ sang project của công ty 2 không?**

Với FK đơn `project_id REFERENCES projects (id)`: **có**. Và tệ hơn, kiểm tra FK của Postgres **bỏ qua RLS**. Thí nghiệm dưới đây (bảng đồ chơi `boards`/`cards`, RLS đã bật, app đang ở ngữ cảnh tenant 1, chỉ nhìn thấy board 10):

```sql
INSERT INTO cards VALUES (1, 100, 20);        -- board 20 thuộc tenant 2
-- INSERT 0 1   ← thành công. Card của tenant 1 giờ gắn vào board tenant 2,
--               và việc chèn thành công cũng tiết lộ "board 20 có tồn tại"
```

Cách sửa nằm ở **khóa**, không ở code: đưa `tenant_id` vào cả hai đầu của FK.

```sql
ALTER TABLE boards ADD CONSTRAINT uq_boards_tenant_id UNIQUE (tenant_id, id);
ALTER TABLE cards  ADD CONSTRAINT fk_cards_board
  FOREIGN KEY (tenant_id, board_id) REFERENCES boards (tenant_id, id);

INSERT INTO cards VALUES (1, 100, 20);
-- ERROR:  insert or update on table "cards" violates foreign key constraint "fk_cards_board"
-- DETAIL:  Key is not present in table "boards".
```

Giờ một card **không thể** trỏ ra ngoài tenant của nó, dù code viết gì. Lưu ý `DETAIL` không in giá trị khóa: Postgres cố ý giấu khi bảng có RLS.

Tự hỏi tiếp: còn những FK nào trong bài nối hai bảng thuộc tenant? "Người được giao task" trỏ vào đâu thì đảm bảo được họ là thành viên **của chính công ty đó**?

### Mini-lesson: Row-Level Security

FK ghép chặn **liên kết** sai. Nó không chặn **đọc** sai: `SELECT * FROM tasks` quên `WHERE` vẫn trả task của mọi công ty. Đó là việc của **Row-Level Security (RLS)**: Postgres tự gắn thêm một điều kiện vào **mọi** truy vấn trên bảng, theo người đang hỏi.

**Cái gì:** một policy là một biểu thức boolean. `USING (...)` lọc hàng được **nhìn thấy** (SELECT, và hàng mà UPDATE/DELETE được chạm tới). `WITH CHECK (...)` kiểm tra hàng **mới** khi INSERT/UPDATE.

**"Người đang hỏi là tenant nào"** lấy từ đâu? Từ một biến cấu hình tự đặt tên, ứng dụng gán ở đầu mỗi transaction:

```sql
-- bảng đồ chơi, tạo bằng role demo_owner; app dùng role demo_app (không phải chủ bảng)
ALTER TABLE notes ENABLE ROW LEVEL SECURITY;
CREATE POLICY by_tenant ON notes
  USING      (tenant_id = current_setting('app.tenant_id', true)::bigint)
  WITH CHECK (tenant_id = current_setting('app.tenant_id', true)::bigint);
```

Đối số thứ hai `true` nghĩa là "biến chưa tồn tại thì trả NULL, đừng báo lỗi". `tenant_id = NULL` không bao giờ đúng, nên **quên đặt tenant = thấy 0 hàng**. Hỏng theo hướng an toàn.

Kết quả chạy thật, bằng `demo_app` (bảng có 1 note của tenant 1, 1 note của tenant 2):

| Tình huống | Kết quả |
| --- | --- |
| Chưa đặt gì, `SELECT count(*) FROM notes` | `0` |
| `BEGIN; SET LOCAL app.tenant_id = '1';` rồi `SELECT` | chỉ note của tenant 1 |
| Cũng transaction đó, `INSERT ... VALUES (2, ...)` | `ERROR: new row violates row-level security policy for table "notes"` |
| Sau `COMMIT`, `SELECT count(*) FROM notes` | `ERROR: invalid input syntax for type bigint: ""` |
| `SET LOCAL` **ngoài** transaction | `WARNING: SET LOCAL can only be used in transaction blocks`, không có tác dụng |
| `BEGIN; SET app.tenant_id = '1'; COMMIT;` (không `LOCAL`) rồi `SELECT` | **vẫn thấy note của tenant 1** |

Ba dòng cuối là ba cái bẫy:

1. **Sau khi `SET LOCAL` hết hạn, biến không về NULL mà về chuỗi rỗng `''`.** `''::bigint` nổ. Vẫn an toàn (lỗi thì không lộ gì), nhưng request kế tiếp trên connection đó sẽ lỗi khó hiểu. Bọc bằng `NULLIF(current_setting('app.tenant_id', true), '')`.
2. **`SET LOCAL` ngoài `BEGIN` chỉ là cảnh báo**, không phải lỗi. Code quên mở transaction sẽ chạy tiếp mà không có ngữ cảnh.
3. **`SET` không `LOCAL` sống qua `COMMIT`, tới hết connection.** Với connection pool (của `pg`, hay PgBouncer ở transaction mode, xem [Vận hành mục 1](../../6-operations/02-ops-and-tuning.md#1-connection-pool--nguyên-nhân-sập-số-một)), connection đó được trao cho request kế tiếp, có thể của **khách khác**. Request đó quên đặt tenant thì nó thấy dữ liệu của khách trước. Đây chính xác là kiểu lỗi Hà sợ.

**Quy tắc:** mỗi request = một transaction, dòng đầu tiên đặt ngữ cảnh bằng `SET LOCAL`. Trong Node.js, `SET` không nhận tham số bind (`SET LOCAL app.tenant_id = $1` báo `syntax error at or near "$1"`), nên dùng hàm tương đương:

```sql
SELECT set_config('app.tenant_id', $1, true);   -- true = is_local, y hệt SET LOCAL
```

**Ai không bị RLS chặn?** Kết quả thật trên cùng bảng:

| Role | Thấy bao nhiêu note (không đặt tenant) |
| --- | --- |
| `demo_app` (thường) | 0 |
| `demo_owner` (chủ bảng), chỉ `ENABLE` | **2**: chủ bảng mặc định bỏ qua policy |
| `demo_owner` sau `ALTER TABLE notes FORCE ROW LEVEL SECURITY` | 0 |
| `postgres` (superuser) | **2**: superuser luôn bỏ qua, `FORCE` cũng không chặn |
| `demo_admin` (`LOGIN BYPASSRLS`) | **2** |

Hệ quả cho thiết kế:

- **Ứng dụng không được kết nối bằng role sở hữu bảng**, càng không bằng superuser. Nếu app chạy bằng `postgres`, RLS của bạn là trang trí. Nhiều dự án test RLS bằng `psql -U postgres`, thấy "chạy đúng", rồi phát hiện nó chưa bao giờ có tác dụng.
- `FORCE` bảo vệ trước chính bạn: migration hay script vận hành chạy bằng role chủ bảng cũng bị lọc.
- `BYPASSRLS` là cửa có chủ đích cho job nội bộ (billing, offboarding). Role đó phải là role riêng, connection string riêng, không bao giờ nằm trong API.

**Khi nào KHÔNG dùng RLS:** khi mỗi tenant đã có database riêng (không còn gì để lọc), hoặc khi đội không kiểm soát được việc đặt ngữ cảnh ở mọi đường vào database (job, script, công cụ BI kết nối thẳng). RLS cũng không thay được phân quyền trong ứng dụng: nó biết "công ty nào", nó không tự biết "khách thì không được xóa task" trừ khi bạn viết policy cho điều đó.

**Cái giá:** policy là điều kiện gắn vào mọi câu, nên mọi index cần chứa cột tenant; và lỗi do RLS thường là "0 hàng" chứ không phải exception, nên khó debug hơn.

</details>

<details>
<summary>Gợi ý 3 — Gần lời giải: hai chế độ ngữ cảnh, bộ đếm, lịch sử, xóa mềm</summary>

**Q1 xuyên tenant.** Một policy `org_id = tenant hiện tại` sẽ chặn Q1. Đừng mở cửa bằng role `BYPASSRLS` cho API. Thay vào đó, nghĩ về **hai chế độ ngữ cảnh**: chế độ công ty (đặt `app.tenant_id`) và chế độ cá nhân (chỉ đặt `app.user_id`). Viết thêm một policy **chỉ cho SELECT**, chỉ có hiệu lực khi tenant **chưa** đặt, cho phép thấy task mà `assignee_id` là chính mình. Hai policy cùng loại permissive được OR với nhau. Vì sao policy đó an toàn? Vì FK ghép `(org_id, assignee_id) → memberships` đã đảm bảo: được giao task ở công ty X **nghĩa là** đang là thành viên công ty X.

**Giới hạn gói.** Đưa con số vào một hàng: một bảng gói đăng ký có `project_count` và `max_projects`, với `CHECK (project_count <= max_projects)`. Trigger trên `projects` tăng/giảm bộ đếm. Ba câu tự trả lời:

- Hai request đồng thời cùng tạo project thứ 5 và thứ 6: vì sao `UPDATE` cùng một hàng đếm lại an toàn, còn trigger `SELECT count(*)` thì không? (Nhớ lại lost update ở [Transaction mục 4](../../4-transactions/01-transactions-and-concurrency.md#4-lost-update-bug-làm-bán-quá-tồn-kho).)
- `max_projects` là bản sao từ bảng gói. Làm sao FK giữ bản sao này đồng bộ khi gói đổi giới hạn? (Gợi ý: FK ghép tới `UNIQUE (code, max_projects)`, và `ON UPDATE`.)
- App có được phép tự `UPDATE` bộ đếm không? Nếu không, ai được?

**Lịch sử.** Một bảng `audit_log` chỉ thêm, ghi bằng trigger `AFTER` trên các bảng cần theo dõi, lưu `diff` dạng jsonb chỉ gồm những cột đổi. Để app **không giả mạo được** lịch sử: không cấp `INSERT/UPDATE/DELETE` cho role của app; trigger là `SECURITY DEFINER` (chạy với quyền của chủ hàm). Diff một `UPDATE` bằng jsonb:

```sql
SELECT jsonb_object_agg(n.key, jsonb_build_array(o.value, n.value))
FROM jsonb_each(to_jsonb(NEW)) n JOIN jsonb_each(to_jsonb(OLD)) o USING (key)
WHERE n.value IS DISTINCT FROM o.value;
-- {"status": ["todo", "done"], "completed_at": [null, "2026-..."]}
```

**Xóa mềm.** Unique tên project chỉ trong số project chưa xóa: partial unique index trên `(org_id, lower(name)) WHERE deleted_at IS NULL` ([Khóa và ràng buộc mục 5](../04-constraints-and-keys.md#5-unique-và-partial-unique-index)). Rồi một câu khó: **FK không nhìn thấy `deleted_at`**. Thêm task vào project đang nằm trong thùng rác vẫn qua FK. Ai chặn? Và nếu một người xóa project đúng lúc người khác thêm task thì sao?

**Offboarding.** Có nên `ON DELETE CASCADE` từ `organizations` xuống mọi bảng, để "xóa sạch" là một câu `DELETE`? Nghĩ về: một transaction xóa 1,8 triệu task + 5 triệu bình luận giữ khóa bao lâu, sinh bao nhiêu WAL; và một câu `DELETE` gõ nhầm `id` thì mất gì.

</details>

---

## 5. Tiêu chí riêng của domain

Thiếu một điều kiện dưới đây thì bài không đạt, dù tổng điểm rubric cao.

1. **Mọi bảng thuộc tenant có `org_id NOT NULL`, và mọi FK giữa hai bảng thuộc tenant là FK ghép có `org_id`.** `04-break.sql` có lệnh cố tạo liên kết chéo tenant, và nó bị FK chặn.
2. **RLS bật và `FORCE` trên mọi bảng app ghi trực tiếp; break test chạy bằng role không sở hữu bảng, không `BYPASSRLS`.** Có ít nhất: đọc hàng tenant khác trả **0 hàng**, ghi hàng với `org_id` tenant khác bị `WITH CHECK` chặn, quên đặt ngữ cảnh thì không đọc/ghi được gì.
3. **Ngữ cảnh tenant chỉ được đặt bằng `SET LOCAL` / `set_config(..., true)` trong transaction.** Có một đoạn giải thích vì sao `SET` thường là lỗ hổng khi có connection pool.
4. **Giới hạn gói không vượt được, kể cả với hai request đồng thời**, và bạn đã chứng minh bằng hai session thật.
5. **Role của app không sửa, không xóa, không giả mạo được lịch sử thay đổi.**

---

## 6. Lời giải tham khảo

<details>
<summary>Mở sau khi đã tự chấm xong</summary>

### 6a. Câu hỏi cho PO và giả định

| # | Câu hỏi | Ảnh hưởng nếu câu trả lời khác |
| --- | --- | --- |
| 1 | Khách enterprise "không chung database" là **điều khoản hợp đồng** hay câu hỏi? | **Đổi cả mô hình**: nếu là điều khoản, cần mô hình lai (bảng chung cho Free/Pro, database riêng cho enterprise) và id phải duy nhất toàn cục để di chuyển tenant |
| 2 | Hạ gói khi đang vượt giới hạn mới: chặn, hay cho phép rồi khóa tạo mới? | Chặn → `CHECK` trên hàng đếm là đủ. Cho phép → `CHECK` phải bỏ, luật chuyển vào trigger `BEFORE INSERT` |
| 3 | Project trong thùng rác có tính vào giới hạn không? | Bộ đếm đếm "chưa xóa" hay "tất cả"; khôi phục project có thể bị chặn |
| 4 | Thành viên rời công ty: task của họ ra sao? | FK `assignee` là `SET NULL` hay `RESTRICT` (bắt bàn giao trước) |
| 5 | "Xóa sạch" có gồm lịch sử thay đổi và file trên object storage? | `audit_log` có FK về `organizations` không; cần job dọn file |
| 6 | Có nhân viên hỗ trợ của TaskFlow cần xem dữ liệu khách không? Có ghi lại không? | Thêm role `BYPASSRLS` riêng + audit truy cập, hay cấm hẳn |
| 7 | Hạn chót là ngày hay thời điểm? | `date` + múi giờ công ty, hay `timestamptz` |

**Giả định tự đặt:**

- G1: Bảng chung cho mọi tenant. Câu hỏi 1 trả lời "chỉ là câu hỏi"; đổi ý xem ADR-1.
- G2: Hạ gói bị **chặn** khi đang vượt giới hạn gói mới.
- G3: Project trong thùng rác **không** tính vào giới hạn; khôi phục bị chặn nếu đã đầy.
- G4: Rời công ty → task về "chưa giao"; bình luận giữ nguyên tác giả.
- G5: Hạn chót là **ngày** theo múi giờ của công ty.
- G6: Lịch sử bị xóa cùng tenant khi offboarding (hợp đồng nói "toàn bộ dữ liệu").
- G7: Chỉ project được xóa mềm. Task, bình luận, file xóa cứng (lịch sử vẫn còn trong `audit_log`).

### 6b. Bất biến

| # | Bất biến | Mức | Ai bảo vệ |
| --- | --- | --- | --- |
| I1 | App không đọc/sửa/xóa hàng của tenant khác ngữ cảnh | **A** | RLS `USING` + `FORCE`, app dùng role không sở hữu bảng |
| I2 | App không tạo/chuyển hàng sang tenant khác | **A** | RLS `WITH CHECK` |
| I3 | Task, bình luận, file không trỏ sang bản ghi của tenant khác | **A** | FK ghép `(org_id, …)` |
| I4 | Người được giao task là thành viên của chính công ty đó | **A** | FK ghép `(org_id, assignee_id) → memberships` |
| I5 | Số project chưa xóa ≤ giới hạn gói | **B** | Hàng đếm + `CHECK`, trigger `SECURITY DEFINER` duy trì, app không có quyền `UPDATE` bộ đếm |
| I6 | Giới hạn trên hàng đếm luôn khớp với gói | **A** | FK ghép `(plan_code, max_projects)` `ON UPDATE CASCADE` |
| I7 | Tên project không trùng (không phân biệt hoa thường) trong một công ty, trong số chưa xóa | **A** | Partial unique index |
| I8 | Task `done` ⇔ có `completed_at` | **A** | `CHECK` |
| I9 | Không thêm/chuyển task vào project đã xóa mềm | **C** | Trigger `BEFORE` + `FOR SHARE` (FK không thấy `deleted_at`) |
| I10 | Lịch sử chỉ thêm, app không giả mạo/sửa/xóa được | **B** | Chỉ trigger `SECURITY DEFINER` ghi; app chỉ có `SELECT` |
| I11 | Project chỉ xóa mềm từ app | **A** | Không cấp `DELETE` trên `projects` cho app |
| I12 | Mỗi công ty luôn có ít nhất một chủ sở hữu | **D** | App chặn xóa/hạ quyền owner cuối; job Q7 phát hiện. Không lên C vì cần constraint trigger trì hoãn trên nhiều hàng, phức tạp hơn giá trị |
| I13 | File trên object storage không mồ côi | **D** | Job so `attachments.storage_key` với bucket |
| I14 | Múi giờ công ty là tên múi giờ hợp lệ | **D** | Validate ở app (danh sách `pg_timezone_names`) |

### 6c. ERD

```mermaid
erDiagram
    plans ||--o{ org_subscriptions : "giới hạn (code, max_projects)"
    organizations ||--|| org_subscriptions : "có đúng 1"
    organizations ||--o{ memberships : ""
    users ||--o{ memberships : "thuộc nhiều org"
    organizations ||--o{ projects : ""
    projects ||--o{ tasks : "FK (org_id, project_id)"
    memberships |o--o{ tasks : "giao cho (org_id, assignee_id)"
    tasks ||--o{ comments : "FK (org_id, task_id)"
    tasks ||--o{ attachments : "FK (org_id, task_id)"
    organizations ||--o{ audit_log : "chỉ trigger ghi"

    organizations {
        bigint id PK
        text slug UK
        text timezone
        text status
    }
    org_subscriptions {
        bigint org_id PK, FK
        text plan_code FK
        int max_projects FK "bản sao, FK ghép giữ đồng bộ"
        int project_count "CHECK <= max_projects"
    }
    memberships {
        bigint org_id PK, FK
        bigint user_id PK, FK
        text role
    }
    projects {
        bigint org_id PK, FK
        bigint id PK
        text name "UK (org_id, lower(name)) khi chưa xóa"
        timestamptz deleted_at
    }
    tasks {
        bigint org_id PK, FK
        bigint id PK
        bigint project_id FK
        bigint assignee_id FK "NULL được"
        text status
        date due_on
    }
    audit_log {
        bigint org_id PK, FK
        timestamptz occurred_at PK
        bigint id PK
        bigint actor_user_id "không FK"
        jsonb diff
    }
```

### 6d. DDL

Chạy bằng superuser trên database trống `cap_tenant` (phần 0 tạo role ở mức cluster). Toàn bộ phần sau `SET ROLE cap_owner` được tạo bởi chủ bảng, để app không bao giờ là chủ.

```sql
-- ============================================================
-- 0. Vai trò (chạy bằng superuser, một lần cho cả cluster)
-- ============================================================
CREATE ROLE cap_owner NOLOGIN;                      -- sở hữu mọi bảng; migration chạy bằng SET ROLE cap_owner
CREATE ROLE app_user LOGIN NOBYPASSRLS;             -- API dùng role này; KHÔNG sở hữu bảng nào
CREATE ROLE cap_provisioner LOGIN BYPASSRLS;        -- chỉ worker đăng ký / billing / offboarding dùng

CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE SCHEMA pm AUTHORIZATION cap_owner;
GRANT USAGE ON SCHEMA pm TO app_user, cap_provisioner;
ALTER ROLE app_user        SET search_path = pm, public;
ALTER ROLE cap_provisioner SET search_path = pm, public;

SET ROLE cap_owner;
SET search_path = pm, public;

-- ============================================================
-- 1. Ngữ cảnh phiên: tenant và user hiện tại
-- ============================================================
CREATE FUNCTION app_tenant() RETURNS bigint
LANGUAGE sql STABLE AS
$$ SELECT NULLIF(current_setting('app.tenant_id', true), '')::bigint $$;

CREATE FUNCTION app_user_id() RETURNS bigint
LANGUAGE sql STABLE AS
$$ SELECT NULLIF(current_setting('app.user_id', true), '')::bigint $$;

COMMENT ON FUNCTION app_tenant() IS
  'NULLIF bắt buộc: sau khi SET LOCAL hết hiệu lực, current_setting trả '''' chứ không phải NULL';

-- ============================================================
-- 2. Bảng toàn cục (không thuộc tenant nào)
-- ============================================================
CREATE TABLE plans (
  code           text PRIMARY KEY,
  name           text NOT NULL,
  max_projects   integer NOT NULL,
  price_monthly  numeric(12,2) NOT NULL,
  CONSTRAINT ck_plans_max_projects_positive CHECK (max_projects > 0),
  CONSTRAINT ck_plans_price_nonneg          CHECK (price_monthly >= 0),
  CONSTRAINT uq_plans_code_limit            UNIQUE (code, max_projects)  -- đích của FK ghép
);

CREATE TABLE organizations (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  slug        text NOT NULL,
  name        text NOT NULL,
  timezone    text NOT NULL DEFAULT 'Asia/Ho_Chi_Minh',
  status      text NOT NULL DEFAULT 'active',
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_organizations_slug     UNIQUE (slug),
  CONSTRAINT ck_organizations_slug     CHECK (slug ~ '^[a-z0-9][a-z0-9-]{2,39}$'),
  CONSTRAINT ck_organizations_status   CHECK (status IN ('active','suspended','offboarding'))
);
COMMENT ON COLUMN organizations.timezone IS 'Quyết định "hôm nay" khi tính task quá hạn; validate ở tầng app (mức D)';

CREATE TABLE users (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  email       text NOT NULL,
  full_name   text NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uq_users_email_lower ON users (lower(email));

-- ============================================================
-- 3. Thành viên và gói cước
-- ============================================================
CREATE TABLE memberships (
  org_id     bigint NOT NULL,
  user_id    bigint NOT NULL,
  role       text   NOT NULL,
  joined_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT pk_memberships PRIMARY KEY (org_id, user_id),
  CONSTRAINT fk_memberships_org  FOREIGN KEY (org_id)  REFERENCES organizations (id) ON DELETE RESTRICT,
  CONSTRAINT fk_memberships_user FOREIGN KEY (user_id) REFERENCES users (id)         ON DELETE RESTRICT,
  CONSTRAINT ck_memberships_role CHECK (role IN ('owner','admin','member','guest'))
);
-- "Tôi thuộc những org nào" — truy vấn hợp lệ xuyên tenant, nên index dẫn đầu bằng user_id
CREATE INDEX ix_memberships_user ON memberships (user_id);

CREATE TABLE org_subscriptions (
  org_id         bigint PRIMARY KEY,
  plan_code      text    NOT NULL,
  max_projects   integer NOT NULL,          -- bản sao giới hạn của gói, giữ đồng bộ bằng FK ghép
  project_count  integer NOT NULL DEFAULT 0,
  CONSTRAINT fk_org_subscriptions_org  FOREIGN KEY (org_id) REFERENCES organizations (id) ON DELETE CASCADE,
  CONSTRAINT fk_org_subscriptions_plan FOREIGN KEY (plan_code, max_projects)
      REFERENCES plans (code, max_projects) ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT ck_org_subscriptions_count_nonneg CHECK (project_count >= 0),
  CONSTRAINT ck_org_subscriptions_within_plan  CHECK (project_count <= max_projects)
);
CREATE INDEX ix_org_subscriptions_plan ON org_subscriptions (plan_code, max_projects);
COMMENT ON COLUMN org_subscriptions.project_count IS
  'Số project CHƯA xóa mềm. Chỉ trigger trg_projects_count được ghi; app_user không có quyền UPDATE';

-- ============================================================
-- 4. Dữ liệu của tenant: mọi bảng có org_id, mọi khóa bắt đầu bằng org_id
-- ============================================================
CREATE TABLE projects (
  org_id      bigint NOT NULL,
  id          bigint GENERATED ALWAYS AS IDENTITY,
  name        text   NOT NULL,
  created_by  bigint NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  deleted_at  timestamptz,
  CONSTRAINT pk_projects PRIMARY KEY (org_id, id),
  CONSTRAINT fk_projects_org     FOREIGN KEY (org_id)     REFERENCES organizations (id) ON DELETE RESTRICT,
  CONSTRAINT fk_projects_creator FOREIGN KEY (created_by) REFERENCES users (id)         ON DELETE RESTRICT,
  CONSTRAINT ck_projects_name    CHECK (length(btrim(name)) BETWEEN 1 AND 200)
);
CREATE UNIQUE INDEX uq_projects_org_name_alive ON projects (org_id, lower(name)) WHERE deleted_at IS NULL;
CREATE INDEX ix_projects_creator ON projects (created_by);

CREATE TABLE tasks (
  org_id        bigint NOT NULL,
  id            bigint GENERATED ALWAYS AS IDENTITY,
  project_id    bigint NOT NULL,
  title         text   NOT NULL,
  status        text   NOT NULL DEFAULT 'todo',
  assignee_id   bigint,
  due_on        date,
  completed_at  timestamptz,
  created_by    bigint NOT NULL,
  created_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT pk_tasks PRIMARY KEY (org_id, id),
  CONSTRAINT fk_tasks_project  FOREIGN KEY (org_id, project_id)
      REFERENCES projects (org_id, id) ON DELETE CASCADE,
  CONSTRAINT fk_tasks_assignee FOREIGN KEY (org_id, assignee_id)
      REFERENCES memberships (org_id, user_id) ON DELETE SET NULL (assignee_id),
  CONSTRAINT fk_tasks_creator  FOREIGN KEY (created_by) REFERENCES users (id) ON DELETE RESTRICT,
  CONSTRAINT ck_tasks_status   CHECK (status IN ('todo','in_progress','done')),
  CONSTRAINT ck_tasks_done_has_completed_at CHECK ((status = 'done') = (completed_at IS NOT NULL)),
  CONSTRAINT ck_tasks_title    CHECK (length(btrim(title)) BETWEEN 1 AND 500)
);
COMMENT ON CONSTRAINT fk_tasks_assignee ON tasks IS
  'Người được giao phải là thành viên CỦA CÙNG org. Rời org → assignee_id về NULL, org_id giữ nguyên';
CREATE INDEX ix_tasks_project       ON tasks (org_id, project_id);
CREATE INDEX ix_tasks_open_due      ON tasks (org_id, project_id, due_on) WHERE status <> 'done';
CREATE INDEX ix_tasks_assignee      ON tasks (assignee_id, org_id);   -- FK + "task của tôi ở mọi org"
CREATE INDEX ix_tasks_creator       ON tasks (created_by);
-- Ngoại lệ: GIN trigram không dẫn đầu bằng org_id; planner tự BitmapAnd với ix_tasks_project
CREATE INDEX ix_tasks_title_trgm    ON tasks USING gin (title gin_trgm_ops);

CREATE TABLE comments (
  org_id      bigint NOT NULL,
  id          bigint GENERATED ALWAYS AS IDENTITY,
  task_id     bigint NOT NULL,
  author_id   bigint NOT NULL,
  body        text   NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT pk_comments PRIMARY KEY (org_id, id),
  CONSTRAINT fk_comments_task   FOREIGN KEY (org_id, task_id) REFERENCES tasks (org_id, id) ON DELETE CASCADE,
  CONSTRAINT fk_comments_author FOREIGN KEY (author_id) REFERENCES users (id) ON DELETE RESTRICT,
  CONSTRAINT ck_comments_body   CHECK (length(body) BETWEEN 1 AND 20000)
);
CREATE INDEX ix_comments_task   ON comments (org_id, task_id, created_at);
CREATE INDEX ix_comments_author ON comments (author_id);

CREATE TABLE attachments (
  org_id        bigint NOT NULL,
  id            bigint GENERATED ALWAYS AS IDENTITY,
  task_id       bigint NOT NULL,
  file_name     text   NOT NULL,
  content_type  text   NOT NULL,
  byte_size     bigint NOT NULL,
  storage_key   text   NOT NULL,
  uploaded_by   bigint NOT NULL,
  created_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT pk_attachments PRIMARY KEY (org_id, id),
  CONSTRAINT fk_attachments_task     FOREIGN KEY (org_id, task_id) REFERENCES tasks (org_id, id) ON DELETE CASCADE,
  CONSTRAINT fk_attachments_uploader FOREIGN KEY (uploaded_by) REFERENCES users (id) ON DELETE RESTRICT,
  CONSTRAINT uq_attachments_storage_key UNIQUE (storage_key),
  CONSTRAINT ck_attachments_size     CHECK (byte_size BETWEEN 1 AND 104857600)
);
COMMENT ON TABLE attachments IS
  'Chỉ metadata. File thật ở object storage: xóa dòng không xóa file → job dọn file mồ côi (mức D)';
CREATE INDEX ix_attachments_task     ON attachments (org_id, task_id);
CREATE INDEX ix_attachments_uploader ON attachments (uploaded_by);

CREATE TABLE audit_log (
  org_id         bigint NOT NULL,
  id             bigint GENERATED ALWAYS AS IDENTITY,
  occurred_at    timestamptz NOT NULL DEFAULT now(),
  actor_user_id  bigint,                 -- cố ý KHÔNG có FK: lịch sử phải sống lâu hơn user
  table_name     text   NOT NULL,
  row_id         bigint NOT NULL,
  project_id     bigint,
  action         text   NOT NULL,
  diff           jsonb  NOT NULL,
  CONSTRAINT pk_audit_log PRIMARY KEY (org_id, occurred_at, id),   -- sẵn cho partition theo occurred_at
  CONSTRAINT fk_audit_log_org FOREIGN KEY (org_id) REFERENCES organizations (id) ON DELETE RESTRICT,
  CONSTRAINT ck_audit_log_action CHECK (action IN ('INSERT','UPDATE','DELETE'))
);
CREATE INDEX ix_audit_log_project_feed ON audit_log (org_id, project_id, occurred_at DESC, id DESC);

-- ============================================================
-- 5. Trigger
-- ============================================================
-- 5a. Bộ đếm project + giới hạn gói (CHECK nằm trên org_subscriptions)
CREATE FUNCTION trg_projects_count() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pm, pg_temp AS $$
DECLARE
  v_org   bigint;
  v_delta integer := 0;
BEGIN
  IF TG_OP = 'INSERT' THEN
    v_org := NEW.org_id;
    v_delta := CASE WHEN NEW.deleted_at IS NULL THEN 1 ELSE 0 END;
  ELSIF TG_OP = 'DELETE' THEN
    v_org := OLD.org_id;
    v_delta := CASE WHEN OLD.deleted_at IS NULL THEN -1 ELSE 0 END;
  ELSE
    v_org := NEW.org_id;
    v_delta := (CASE WHEN NEW.deleted_at IS NULL THEN 1 ELSE 0 END)
             - (CASE WHEN OLD.deleted_at IS NULL THEN 1 ELSE 0 END);
  END IF;
  IF v_delta <> 0 THEN
    UPDATE org_subscriptions SET project_count = project_count + v_delta WHERE org_id = v_org;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'org % chưa có subscription', v_org;
    END IF;
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER projects_count AFTER INSERT OR DELETE OR UPDATE OF deleted_at ON projects
  FOR EACH ROW EXECUTE FUNCTION trg_projects_count();

-- 5b. Không thêm/chuyển task vào project đã xóa mềm (FK không nhìn thấy deleted_at)
CREATE FUNCTION trg_tasks_project_alive() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE v_deleted timestamptz;
BEGIN
  SELECT deleted_at INTO v_deleted
    FROM projects WHERE org_id = NEW.org_id AND id = NEW.project_id
    FOR SHARE;                               -- chặn xóa mềm chạy song song
  IF FOUND AND v_deleted IS NOT NULL THEN
    RAISE EXCEPTION 'project % đã bị xóa, không nhận task mới', NEW.project_id
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;                                -- không tìm thấy → để FK báo lỗi
END $$;
CREATE TRIGGER tasks_project_alive BEFORE INSERT OR UPDATE OF project_id ON tasks
  FOR EACH ROW EXECUTE FUNCTION trg_tasks_project_alive();

-- 5c. Audit log: chỉ trigger được ghi, app không ghi tay, không sửa, không xóa
CREATE FUNCTION trg_audit() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pm, pg_temp AS $$
DECLARE
  v_old  jsonb := CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END;
  v_new  jsonb := CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END;
  v_row  jsonb := coalesce(v_new, v_old);
  v_diff jsonb;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    SELECT jsonb_object_agg(n.key, jsonb_build_array(o.value, n.value))
      INTO v_diff
      FROM jsonb_each(v_new) n JOIN jsonb_each(v_old) o USING (key)
     WHERE n.value IS DISTINCT FROM o.value;
    IF v_diff IS NULL THEN RETURN NULL; END IF;   -- UPDATE không đổi gì → không ghi
  ELSE
    v_diff := v_row;
  END IF;
  INSERT INTO audit_log (org_id, actor_user_id, table_name, row_id, project_id, action, diff)
  VALUES ((v_row->>'org_id')::bigint, app_user_id(), TG_TABLE_NAME, (v_row->>'id')::bigint,
          CASE TG_TABLE_NAME WHEN 'projects' THEN (v_row->>'id')::bigint
                             ELSE (v_row->>'project_id')::bigint END,
          TG_OP, v_diff);
  RETURN NULL;
END $$;
CREATE TRIGGER projects_audit AFTER INSERT OR UPDATE OR DELETE ON projects
  FOR EACH ROW EXECUTE FUNCTION trg_audit();
CREATE TRIGGER tasks_audit AFTER INSERT OR UPDATE OR DELETE ON tasks
  FOR EACH ROW EXECUTE FUNCTION trg_audit();

-- ============================================================
-- 6. Row-Level Security
-- ============================================================
-- Bảng app ghi trực tiếp: ENABLE + FORCE (chủ bảng cũng bị lọc)
ALTER TABLE projects    ENABLE ROW LEVEL SECURITY;  ALTER TABLE projects    FORCE ROW LEVEL SECURITY;
ALTER TABLE tasks       ENABLE ROW LEVEL SECURITY;  ALTER TABLE tasks       FORCE ROW LEVEL SECURITY;
ALTER TABLE comments    ENABLE ROW LEVEL SECURITY;  ALTER TABLE comments    FORCE ROW LEVEL SECURITY;
ALTER TABLE attachments ENABLE ROW LEVEL SECURITY;  ALTER TABLE attachments FORCE ROW LEVEL SECURITY;
ALTER TABLE memberships ENABLE ROW LEVEL SECURITY;  ALTER TABLE memberships FORCE ROW LEVEL SECURITY;
ALTER TABLE organizations ENABLE ROW LEVEL SECURITY; ALTER TABLE organizations FORCE ROW LEVEL SECURITY;
ALTER TABLE users       ENABLE ROW LEVEL SECURITY;  ALTER TABLE users       FORCE ROW LEVEL SECURITY;
-- Bảng chỉ trigger SECURITY DEFINER ghi: ENABLE, KHÔNG FORCE (để hàm của chủ bảng ghi được
-- kể cả khi người gọi là cap_provisioner chưa SET app.tenant_id)
ALTER TABLE org_subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_log         ENABLE ROW LEVEL SECURITY;

-- Chế độ tenant: app.tenant_id đã đặt
CREATE POLICY tenant_isolation ON projects    USING (org_id = app_tenant()) WITH CHECK (org_id = app_tenant());
CREATE POLICY tenant_isolation ON tasks       USING (org_id = app_tenant()) WITH CHECK (org_id = app_tenant());
CREATE POLICY tenant_isolation ON comments    USING (org_id = app_tenant()) WITH CHECK (org_id = app_tenant());
CREATE POLICY tenant_isolation ON attachments USING (org_id = app_tenant()) WITH CHECK (org_id = app_tenant());
CREATE POLICY tenant_isolation ON memberships USING (org_id = app_tenant()) WITH CHECK (org_id = app_tenant());
CREATE POLICY tenant_isolation ON organizations USING (id = app_tenant());
CREATE POLICY tenant_read ON org_subscriptions FOR SELECT USING (org_id = app_tenant());
CREATE POLICY tenant_read ON audit_log         FOR SELECT USING (org_id = app_tenant());
CREATE POLICY colleagues ON users FOR SELECT USING (
  id = app_user_id()
  OR id IN (SELECT m.user_id FROM memberships m WHERE m.org_id = app_tenant()));

-- Chế độ cá nhân: app.tenant_id KHÔNG đặt, chỉ app.user_id. Chỉ đọc.
CREATE POLICY personal_read ON memberships FOR SELECT
  USING (app_tenant() IS NULL AND user_id = app_user_id());
CREATE POLICY personal_read ON tasks FOR SELECT
  USING (app_tenant() IS NULL AND assignee_id = app_user_id());
CREATE POLICY personal_read ON projects FOR SELECT
  USING (app_tenant() IS NULL
         AND org_id IN (SELECT m.org_id FROM memberships m WHERE m.user_id = app_user_id()));
CREATE POLICY personal_read ON organizations FOR SELECT
  USING (app_tenant() IS NULL
         AND id IN (SELECT m.org_id FROM memberships m WHERE m.user_id = app_user_id()));

-- ============================================================
-- 7. Quyền
-- ============================================================
GRANT SELECT ON plans, organizations, users, memberships, org_subscriptions, audit_log TO app_user;
GRANT UPDATE (name, timezone) ON organizations TO app_user;
GRANT INSERT, UPDATE, DELETE ON memberships TO app_user;
GRANT SELECT, INSERT, UPDATE ON projects TO app_user;            -- không DELETE: chỉ xóa mềm
GRANT SELECT, INSERT, UPDATE, DELETE ON tasks, comments, attachments TO app_user;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA pm TO cap_provisioner;

RESET ROLE;
```

Năm điểm đáng chú ý:

1. **`PRIMARY KEY (org_id, id)`** trên mọi bảng thuộc tenant. FK ghép cần đích là khóa ghép, và index của PK tự dẫn đầu bằng `org_id`. `id` vẫn là identity toàn cục, nên id không bao giờ trùng giữa các tenant, điều cần thiết khi một ngày phải di chuyển một tenant sang database khác.
2. **`ON DELETE SET NULL (assignee_id)`** (Postgres 15+). Không có danh sách cột, `SET NULL` sẽ đặt **cả** `org_id` về NULL, mà `org_id` là `NOT NULL`. Đây là chi tiết chỉ xuất hiện khi FK là FK ghép.
3. **Hai loại bảng RLS.** Bảng app ghi trực tiếp: `ENABLE` + `FORCE`. Bảng chỉ trigger `SECURITY DEFINER` ghi (`org_subscriptions`, `audit_log`): `ENABLE` không `FORCE`, để hàm của chủ bảng ghi được cả khi người gọi là `cap_provisioner` chưa đặt tenant. Nếu `FORCE` ở đây, `UPDATE` bộ đếm sẽ âm thầm chạm 0 hàng; `IF NOT FOUND THEN RAISE` trong trigger là lưới an toàn cho đúng trường hợp đó.
4. **Bộ đếm không bao giờ do app ghi.** App chỉ có `SELECT` trên `org_subscriptions` và `audit_log`. Trigger `SECURITY DEFINER` có `SET search_path` cố định để không bị lừa bởi một hàm cùng tên trong schema khác.
5. **Ba ngoại lệ của "mọi index dẫn đầu bằng `org_id`"**: `ix_tasks_assignee (assignee_id, org_id)` phục vụ Q1 (xuyên tenant, không có `org_id` để dẫn đầu) và đồng thời phục vụ FK `SET NULL` (cả hai cột so bằng nên thứ tự không quan trọng); `ix_memberships_user` cho "tôi thuộc những công ty nào"; và index trigram (xem mục 6f). Mỗi ngoại lệ phải có lý do viết ra được.

### 6e. Seed và break test

Seed nhỏ, chạy hai phần: phần đăng ký bằng `cap_provisioner`, phần dữ liệu bằng `app_user` qua đúng con đường của API (mỗi request một transaction, `SET LOCAL` ở đầu). Break test và truy vấn dựa vào id của seed này (project 1, 2 của Acme; project 3 của Globex; Initech đã dùng 5/5).

```sql
-- 01-seed-provision.sql — chạy bằng cap_provisioner
INSERT INTO plans (code, name, max_projects, price_monthly) VALUES
  ('free', 'Free', 5, 0), ('pro', 'Pro', 50, 290000), ('enterprise', 'Enterprise', 10000, 0);

INSERT INTO organizations (slug, name) VALUES ('acme', 'Acme'), ('globex', 'Globex'), ('initech', 'Initech');
INSERT INTO org_subscriptions (org_id, plan_code, max_projects) VALUES
  (1, 'free', 5), (2, 'pro', 50), (3, 'free', 5);

INSERT INTO users (email, full_name) VALUES
  ('an@mail.vn', 'An'), ('binh@mail.vn', 'Bình'), ('chi@mail.vn', 'Chi'), ('dung@mail.vn', 'Dũng');
INSERT INTO memberships (org_id, user_id, role) VALUES
  (1, 1, 'owner'), (1, 2, 'admin'),
  (2, 3, 'owner'), (2, 1, 'member'),
  (3, 4, 'owner');

-- 02-seed-app.sql — chạy bằng app_user
-- Acme (org 1), người thao tác: An (user 1)
BEGIN;
SET LOCAL app.tenant_id = '1';
SET LOCAL app.user_id   = '1';
INSERT INTO projects (org_id, name, created_by) VALUES (1, 'Website', 1), (1, 'Mobile App', 1);
INSERT INTO tasks (org_id, project_id, title, assignee_id, due_on, created_by) VALUES
  (1, 1, 'Thiết kế trang chủ',      1, current_date - 3, 1),
  (1, 1, 'Viết nội dung giới thiệu', 2, current_date - 1, 1),
  (1, 1, 'Cấu hình CDN',             1, current_date + 5, 1),
  (1, 2, 'Màn hình đăng nhập',       2, current_date - 10, 1),
  (1, 2, 'Push notification',     NULL, NULL, 1);
UPDATE tasks SET status = 'done', completed_at = now() WHERE org_id = 1 AND title = 'Cấu hình CDN';
UPDATE tasks SET status = 'in_progress' WHERE org_id = 1 AND title = 'Thiết kế trang chủ';
INSERT INTO comments (org_id, task_id, author_id, body) VALUES (1, 1, 2, 'Em gửi wireframe rồi nhé');
INSERT INTO attachments (org_id, task_id, file_name, content_type, byte_size, storage_key, uploaded_by)
VALUES (1, 1, 'wireframe.png', 'image/png', 524288, 'org1/t1/wireframe.png', 2);
COMMIT;

-- Globex (org 2), người thao tác: Chi (user 3)
BEGIN;
SET LOCAL app.tenant_id = '2';
SET LOCAL app.user_id   = '3';
INSERT INTO projects (org_id, name, created_by) VALUES (2, 'Website', 3);   -- trùng tên với Acme: hợp lệ
INSERT INTO tasks (org_id, project_id, title, assignee_id, due_on, created_by) VALUES
  (2, 3, 'Audit bảo mật', 1, current_date - 2, 3),
  (2, 3, 'Thiết kế trang chủ mới', 3, current_date + 1, 3);
COMMIT;

-- Initech (org 3): 5 project = đúng giới hạn gói Free
BEGIN;
SET LOCAL app.tenant_id = '3';
SET LOCAL app.user_id   = '4';
INSERT INTO projects (org_id, name, created_by)
SELECT 3, 'P' || g, 4 FROM generate_series(1, 5) g;
COMMIT;
```


Break test chạy bằng role của app: `psql -U app_user -d cap_tenant -f 04-break.sql`. Mỗi khối là một transaction kết thúc bằng `ROLLBACK`.

```sql
-- Chạy: psql -U app_user -d cap_tenant -f 04-break.sql
-- Mỗi khối là một transaction riêng, kết thúc bằng ROLLBACK: lệnh lỗi không làm hỏng khối sau.

-- ── B1. Task trỏ sang project của tenant khác (Acme → project 3 của Globex) ──
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
INSERT INTO tasks (org_id, project_id, title, created_by) VALUES (1, 3, 'Lén gắn vào Globex', 1);
-- ERROR: insert or update on table "tasks" violates foreign key constraint "fk_tasks_project"
-- DETAIL: Key is not present in table "projects".   ← không in giá trị khóa: bảng có RLS
ROLLBACK;

-- ── B2. Giao task cho người không thuộc org (Chi chỉ ở Globex) ──
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
INSERT INTO tasks (org_id, project_id, title, assignee_id, created_by) VALUES (1, 1, 'Giao nhầm', 3, 1);
-- ERROR: ... violates foreign key constraint "fk_tasks_assignee"
ROLLBACK;

-- ── B3. Đọc dữ liệu tenant khác khi RLS bật: không lỗi, 0 dòng ──
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
SELECT count(*) AS globex_tasks_seen_by_acme FROM tasks WHERE org_id = 2;   -- 0
UPDATE tasks SET title = 'hack' WHERE org_id = 2;                            -- UPDATE 0
DELETE FROM comments WHERE org_id = 2;                                       -- DELETE 0
ROLLBACK;

-- ── B4. Ghi dòng với org_id của tenant khác ──
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
INSERT INTO projects (org_id, name, created_by) VALUES (2, 'Cài vào Globex', 1);
-- ERROR: new row violates row-level security policy for table "projects"
ROLLBACK;

-- ── B5. "Chuyển" dòng của mình sang tenant khác bằng UPDATE ──
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
UPDATE comments SET org_id = 2 WHERE org_id = 1;
-- ERROR: new row violates row-level security policy for table "comments"
ROLLBACK;

-- ── B6. Quên SET tenant: không đọc được gì, không ghi được gì ──
BEGIN;
SELECT count(*) AS projects_without_context FROM projects;                   -- 0
INSERT INTO projects (org_id, name, created_by) VALUES (1, 'Không ngữ cảnh', 1);
-- ERROR: new row violates row-level security policy for table "projects"
ROLLBACK;

-- ── B7. Vượt giới hạn gói: Initech (Free, đã 5/5) tạo project thứ 6 ──
BEGIN; SET LOCAL app.tenant_id = '3'; SET LOCAL app.user_id = '4';
INSERT INTO projects (org_id, name, created_by) VALUES (3, 'P6', 4);
-- ERROR: new row for relation "org_subscriptions" violates check constraint "ck_org_subscriptions_within_plan"
ROLLBACK;

-- ── B8. Lách giới hạn bằng xóa mềm rồi khôi phục ──
BEGIN; SET LOCAL app.tenant_id = '3'; SET LOCAL app.user_id = '4';
UPDATE projects SET deleted_at = now() WHERE org_id = 3 AND name = 'P1';      -- 4/5
INSERT INTO projects (org_id, name, created_by) VALUES (3, 'P6', 4);          -- 5/5, hợp lệ
UPDATE projects SET deleted_at = NULL WHERE org_id = 3 AND name = 'P1';
-- ERROR: ... violates check constraint "ck_org_subscriptions_within_plan"
ROLLBACK;

-- ── B9. App tự sửa bộ đếm ──
BEGIN; SET LOCAL app.tenant_id = '3';
UPDATE org_subscriptions SET project_count = 0 WHERE org_id = 3;
-- ERROR: permission denied for table org_subscriptions
ROLLBACK;

-- ── B10. Giả mạo / xóa dấu vết audit ──
BEGIN; SET LOCAL app.tenant_id = '1';
INSERT INTO audit_log (org_id, table_name, row_id, action, diff) VALUES (1, 'tasks', 1, 'UPDATE', '{}');
-- ERROR: permission denied for table audit_log
ROLLBACK;
BEGIN; SET LOCAL app.tenant_id = '1';
DELETE FROM audit_log WHERE org_id = 1;
-- ERROR: permission denied for table audit_log
ROLLBACK;

-- ── B11. Xóa cứng project từ app ──
BEGIN; SET LOCAL app.tenant_id = '1';
DELETE FROM projects WHERE org_id = 1 AND id = 2;
-- ERROR: permission denied for table projects
ROLLBACK;

-- ── B12. Trùng tên project (khác hoa thường) trong cùng org ──
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
INSERT INTO projects (org_id, name, created_by) VALUES (1, 'WEBSITE', 1);
-- ERROR: duplicate key value violates unique constraint "uq_projects_org_name_alive"
ROLLBACK;

-- ── B13. Thêm task vào project đã xóa mềm ──
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
UPDATE projects SET deleted_at = now() WHERE org_id = 1 AND id = 2;
INSERT INTO tasks (org_id, project_id, title, created_by) VALUES (1, 2, 'Vào project đã xóa', 1);
-- ERROR: project 2 đã bị xóa, không nhận task mới
ROLLBACK;

-- ── B14. Task done mà không có completed_at ──
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
UPDATE tasks SET status = 'done' WHERE org_id = 1 AND id = 2;
-- ERROR: ... violates check constraint "ck_tasks_done_has_completed_at"
ROLLBACK;

-- ── B15. Personal mode chỉ cho ĐỌC: không ghi xuyên tenant ──
BEGIN; SET LOCAL app.user_id = '1';
UPDATE tasks SET title = 'sửa từ trang My Tasks' WHERE assignee_id = 1;      -- UPDATE 0
ROLLBACK;

-- ── Các lệnh dưới chạy bằng cap_provisioner (BYPASSRLS) ──
\c - cap_provisioner

-- B16. Bản sao giới hạn lệch với gói
BEGIN;
UPDATE org_subscriptions SET max_projects = 999 WHERE org_id = 1;
-- ERROR: ... violates foreign key constraint "fk_org_subscriptions_plan"
ROLLBACK;

-- B17. Hạ giới hạn gói Free xuống 3 khi Initech đang dùng 5
BEGIN;
UPDATE plans SET max_projects = 3 WHERE code = 'free';
-- ERROR: new row for relation "org_subscriptions" violates check constraint "ck_org_subscriptions_within_plan"
ROLLBACK;

-- B18. Xóa tenant còn dữ liệu bằng một câu DELETE
BEGIN;
DELETE FROM organizations WHERE id = 1;
-- ERROR: update or delete on table "organizations" violates foreign key constraint ... (RESTRICT)
ROLLBACK;
```

Kết quả chạy thật: **18 khối, mọi lệnh vi phạm đều bị chặn đúng lỗi ghi trong comment** (B3, B6, B15 trả 0 hàng thay vì lỗi, đúng như RLS hoạt động). Happy path chạy trước đó (3 công ty, 4 người, 8 project, 7 task) được chấp nhận toàn bộ, kèm 17 dòng `audit_log` tự sinh.

**Bằng chứng hai session** (Node.js, hai `pg.Client` thật):

| Thí nghiệm | Session A | Session B | Kết quả |
| --- | --- | --- | --- |
| Trigger ngây thơ `SELECT count(*) ≥ max` (database riêng, đang 4/5) | `INSERT` project thứ 5, chưa commit | `INSERT` project thứ 5 | Cả hai thành công, **6 project trên gói 5** |
| Hàng đếm + `CHECK` (schema trên, đang 4/5) | `INSERT`, chưa commit | `INSERT` → chờ (`wait_event = transactionid`) | A commit → B nhận `violates check constraint "ck_org_subscriptions_within_plan"`, đếm cuối = 5/5 |
| Xóa mềm project vs thêm task, trigger **có** `FOR SHARE` | `UPDATE projects SET deleted_at = now()`, chưa commit | `INSERT INTO tasks` → chờ | A commit → B nhận `project 2 đã bị xóa, không nhận task mới` |
| Như trên, trigger **không** `FOR SHARE` | như trên | `INSERT` thành công ngay | Task mới nằm trong project đã xóa |

Dòng cuối là lý do có `FOR SHARE`: kiểm tra FK chỉ lấy khóa `FOR KEY SHARE`, không xung đột với `UPDATE` một cột không phải khóa như `deleted_at`, nên B đọc phiên bản cũ và đi tiếp.

**Bằng chứng pool:** `pg.Pool` với `max: 1`, request 1 chạy `SET app.tenant_id = '1'` (thiếu `LOCAL`) rồi trả connection; request 2 không đặt gì, `SELECT count(*) FROM tasks` trả **5**, tức toàn bộ task của Acme. Làm lại với `set_config(..., true)` trong transaction: request kế tiếp trả **0**.

### 6f. Truy vấn và index

```sql
-- Q1. Task đang mở được giao cho tôi, ở MỌI org tôi tham gia (personal mode: chỉ app.user_id)
BEGIN; SET LOCAL app.user_id = '1';
SELECT o.name AS org, p.name AS project, t.title, t.status, t.due_on
FROM tasks t
JOIN projects p      ON p.org_id = t.org_id AND p.id = t.project_id AND p.deleted_at IS NULL
JOIN organizations o ON o.id = t.org_id
WHERE t.assignee_id = app_user_id()
  AND t.status <> 'done'
ORDER BY t.due_on NULLS LAST, t.org_id, t.id
LIMIT 50;
COMMIT;

-- Q2. Task quá hạn theo từng project của org hiện tại, "hôm nay" theo múi giờ của org
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
SELECT p.name AS project, count(*) AS overdue, min(t.due_on) AS oldest_due
FROM tasks t
JOIN projects p      ON p.org_id = t.org_id AND p.id = t.project_id AND p.deleted_at IS NULL
JOIN organizations o ON o.id = t.org_id
WHERE t.org_id = app_tenant()
  AND t.status <> 'done'
  AND t.due_on < (now() AT TIME ZONE o.timezone)::date
GROUP BY p.id, p.name
ORDER BY overdue DESC;
COMMIT;

-- Q3. Activity feed của một project (project + task của nó), 20 sự kiện mới nhất, keyset
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
SELECT a.occurred_at, u.full_name AS actor, a.table_name, a.row_id, a.action, a.diff
FROM audit_log a
LEFT JOIN users u ON u.id = a.actor_user_id
WHERE a.org_id = app_tenant() AND a.project_id = 1
  -- trang sau: AND (a.occurred_at, a.id) < ($cursor_ts, $cursor_id)
ORDER BY a.occurred_at DESC, a.id DESC
LIMIT 20;
COMMIT;

-- Q4. Mức dùng so với gói của org hiện tại (+ đối soát bộ đếm)
BEGIN; SET LOCAL app.tenant_id = '3'; SET LOCAL app.user_id = '4';
SELECT s.plan_code,
       s.project_count || '/' || s.max_projects AS projects_used,
       round(100.0 * s.project_count / s.max_projects, 1) AS pct,
       (SELECT count(*) FROM memberships m WHERE m.org_id = s.org_id) AS members,
       (SELECT coalesce(sum(byte_size), 0) FROM attachments a WHERE a.org_id = s.org_id) AS storage_bytes,
       (SELECT count(*) FROM projects p WHERE p.org_id = s.org_id AND p.deleted_at IS NULL)
         = s.project_count AS counter_ok
FROM org_subscriptions s
WHERE s.org_id = app_tenant();
COMMIT;

-- Q5. Tìm task theo tiêu đề trong org hiện tại
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
SELECT t.id, t.title, t.status
FROM tasks t
WHERE t.org_id = app_tenant()
  AND t.title ILIKE '%' || 'trang chủ' || '%'
ORDER BY t.created_at DESC
LIMIT 20;
COMMIT;

-- Q6. Thành viên của org và số task đang mở của từng người
BEGIN; SET LOCAL app.tenant_id = '1'; SET LOCAL app.user_id = '1';
SELECT u.full_name, m.role, count(t.id) AS open_tasks
FROM memberships m
JOIN users u ON u.id = m.user_id
LEFT JOIN tasks t ON t.org_id = m.org_id AND t.assignee_id = m.user_id AND t.status <> 'done'
WHERE m.org_id = app_tenant()
GROUP BY u.full_name, m.role
ORDER BY open_tasks DESC, u.full_name;
COMMIT;
```

Q7, Q8 chạy bằng `cap_provisioner` (job nội bộ, cần nhìn mọi tenant):

```sql
-- Q7. Đối soát (job, chạy bằng cap_provisioner): org không có owner, bộ đếm lệch
SELECT o.id, o.slug, 'no_owner' AS problem
FROM organizations o
WHERE NOT EXISTS (SELECT 1 FROM memberships m WHERE m.org_id = o.id AND m.role = 'owner')
UNION ALL
SELECT s.org_id, o.slug, 'counter_drift'
FROM org_subscriptions s
JOIN organizations o ON o.id = s.org_id
WHERE s.project_count <> (SELECT count(*) FROM projects p
                          WHERE p.org_id = s.org_id AND p.deleted_at IS NULL);

-- Q8. Xuất dữ liệu một tenant (offboarding bước 1) — mỗi bảng một file
\copy (SELECT * FROM projects WHERE org_id = 1 ORDER BY id) TO 'export_org1_projects.csv' CSV HEADER
\copy (SELECT * FROM tasks    WHERE org_id = 1 ORDER BY id) TO 'export_org1_tasks.csv'    CSV HEADER
```

Kết quả trên seed: Q1 của An trả 2 task, **một của Acme, một của Globex**; cùng user đó ở ngữ cảnh Acme chỉ thấy task Acme. Q2 trả Website 2 quá hạn, Mobile App 1. Q3 trả 6 sự kiện với diff kiểu `{"status": ["todo", "in_progress"]}`. Q4 của Initech: `5/5`, `100.0%`, `counter_ok = t`. Q5 tìm "trang chủ" ở Acme trả 1 task, không trả task "Thiết kế trang chủ mới" của Globex. Q7 trả 0 dòng.

**Khối lượng sau 3 năm và index:**

| Bảng | Ước lượng | Hệ quả |
| --- | --- | --- |
| `tasks` | 40 triệu | PK `(org_id, id)`, index đều dẫn đầu bằng `org_id` |
| `comments` | 120 triệu | Chỉ đọc theo task: `(org_id, task_id, created_at)` |
| `audit_log` | ~15 sự kiện/task × 40 triệu ≈ **600 triệu** | Lớn nhất. PK đã chứa `occurred_at`, sẵn sàng partition theo tháng; xóa lịch sử cũ = `DROP` partition |

**Noisy neighbour, thấy tận mắt.** Thêm 100.000 task cho Acme và 20 task cho Initech rồi `ANALYZE`, cùng một câu Q5 cho ra hai plan: Initech dùng `ix_tasks_project` (đọc hết 20 task của mình rồi lọc tiêu đề), Acme dùng `ix_tasks_title_trgm` rồi lọc `org_id`. Khi Initech lên 3.000 task cạnh 400.000 task của Globex, planner kết hợp cả hai index bằng `BitmapAnd`. Nghĩa là cùng một API, độ trễ phụ thuộc vào **hàng xóm** của bạn lớn cỡ nào, và planner chỉ có **một bộ thống kê cho cả bảng**. Khi một tenant đủ lớn để làm lệch mọi ước lượng, hai đường ra là partition theo `org_id` cho nhóm tenant lớn, hoặc chuyển tenant đó ra database riêng (ADR-1). Đó cũng là lý do index trigram **không** dẫn đầu bằng `org_id`: GIN không ghép được cột `bigint` (trừ khi thêm extension `btree_gin`), và planner đã tự `BitmapAnd` với `ix_tasks_project`.

Một kiểm chứng khác: vì hai policy trên `tasks` được OR, ở chế độ công ty, `SELECT count(*) FROM tasks` ra plan `BitmapOr` của `ix_tasks_project` **và** `ix_tasks_assignee`. Chi phí nhỏ (task của một người là ít), nhưng đó là cái giá thật của chế độ cá nhân.

### 6g. ADR

**ADR-1: Bảng chung + RLS, không database/schema riêng**

- **Tôi chọn:** mọi tenant chung bảng, `org_id` trong mọi khóa, RLS `FORCE`.
- **Vì:** 8.000 tenant, 70% Free với vài chục task: schema riêng là ~240.000 relation và 8.000 lần chạy migration; database riêng thì vượt xa `max_connections`. Trang "Việc của tôi" là một truy vấn thay vì N.
- **Tôi chấp nhận đánh đổi:** cô lập phụ thuộc vào cấu hình đúng (role, `FORCE`, `SET LOCAL`); khôi phục một tenant phải lọc từng bảng; noisy neighbour chung thống kê.
- **Tôi sẽ đổi ý nếu:** một tenant vượt **20% số hàng của `tasks`** hoặc **10 triệu task** → tách tenant đó ra database riêng (mô hình lai); hoặc hợp đồng bắt buộc cô lập vật lý cho từ **5 khách** trở lên.

**ADR-2: `PRIMARY KEY (org_id, id)` thay vì `PRIMARY KEY (id)` + `UNIQUE (org_id, id)`**

- **Tôi chọn:** khóa chính ghép, `id` identity toàn cục.
- **Vì:** FK ghép cần đích là `(org_id, id)`; dùng nó làm PK thì chỉ một index thay vì hai, và index đó dẫn đầu bằng `org_id`.
- **Tôi chấp nhận đánh đổi:** tra theo `id` đơn lẻ (ví dụ URL `/tasks/123`) phải kèm `org_id`; ORM nào giả định PK một cột sẽ khó chịu.
- **Tôi sẽ đổi ý nếu:** hơn **30% truy vấn** tra theo `id` không có ngữ cảnh tenant (ví dụ webhook từ bên ngoài chỉ có id) → thêm `UNIQUE (id)`.

**ADR-3: Giới hạn gói bằng hàng đếm + `CHECK`, không bằng trigger `count(*)`**

- **Tôi chọn:** `org_subscriptions.project_count` + `CHECK (project_count <= max_projects)`, trigger chỉ cộng/trừ.
- **Vì:** `UPDATE` cùng một hàng tự xếp hàng các request đồng thời; trigger `count(*)` cho hai session cùng thấy 4 và cùng chèn (đã chứng minh: 6/5).
- **Tôi chấp nhận đánh đổi:** mọi lần tạo/xóa project của một công ty tranh khóa trên một hàng; bộ đếm có thể lệch nếu ai đó tắt trigger → job Q7.
- **Tôi sẽ đổi ý nếu:** giới hạn áp cho thứ được tạo **hơn ~50 lần/giây mỗi tenant** (ví dụ số task, số API call) → hàng đếm thành điểm nghẽn; chuyển sang đếm gần đúng có đối soát, hoặc chia bộ đếm thành nhiều slot.

**ADR-4: Lịch sử bằng trigger + jsonb diff, actor không có FK**

- **Tôi chọn:** `audit_log` chỉ thêm, ghi bằng trigger `SECURITY DEFINER`, `diff` jsonb, `actor_user_id` không FK.
- **Vì:** không đường ghi nào của app có thể quên ghi lịch sử; jsonb diff không cần đổi schema khi bảng gốc thêm cột; lịch sử phải sống lâu hơn user bị xóa.
- **Tôi chấp nhận đánh đổi:** mỗi lần ghi tốn thêm một `INSERT`; diff jsonb không có kiểu, báo cáo trên nó chậm; `actor_user_id` lấy từ `app.user_id` mà app tự khai.
- **Tôi sẽ đổi ý nếu:** `audit_log` vượt **200 triệu hàng** → partition theo tháng (PK đã sẵn); hoặc lượng ghi lịch sử chiếm hơn **30% thời gian ghi** → chuyển sang logical decoding / CDC ra kho riêng.

**Offboarding (kèm ADR-1):** `organizations` **không** cascade xuống dữ liệu (`RESTRICT`, đã thấy ở B18). Quy trình: chuyển `status = 'offboarding'`, xuất bằng Q8, xóa theo lô 10.000 hàng từ lá lên gốc (`attachments`, `comments`, `tasks`, `projects`, `memberships`, `audit_log`), mỗi lô một transaction, cuối cùng xóa `organizations` (kéo theo `org_subscriptions`). Chậm hơn một câu `DELETE`, nhưng không giữ khóa hàng giờ và không có câu lệnh nào gõ nhầm là mất cả công ty. Trong phạm vi một công ty thì `tasks → projects`, `comments → tasks` là `CASCADE`: đó là "dữ liệu con thuộc về cha", và app không có quyền xóa cứng project.

### Lời giải này sai khi nào

- **Khi app bị chiếm quyền.** RLS chặn **bug** (quên `WHERE`), không chặn kẻ tấn công điều khiển được app: kẻ đó tự `set_config('app.tenant_id', '2', true)` được. Muốn chặn cả chuyện đó cần ngữ cảnh do database tự xác minh (ví dụ hàm `SECURITY DEFINER` kiểm tra JWT ký số), phức tạp hơn nhiều.
- **Khi có đường vào database không đi qua quy ước `SET LOCAL`**: công cụ BI, script vận hành chạy bằng `cap_provisioner`, replica cho analytics. Mọi role đó phải được liệt kê và kiểm soát riêng.
- **Khi khách enterprise yêu cầu cô lập vật lý thật.** Bảng chung không trả lời được "dữ liệu của chúng tôi có nằm chung database không" bằng câu "không".
- **Khi luật hạ gói là "cho phép nhưng khóa tạo mới"** (G2 sai): `CHECK` trên hàng đếm sẽ chặn chính thao tác hạ gói.
- **Bất biến I12 (luôn có owner) ở mức D.** Một bug ở endpoint "rời công ty" có thể tạo công ty không ai quản trị được cho tới khi job Q7 chạy.
- **Diff trong `audit_log` chứa nguyên giá trị.** Nếu sau này task có trường nhạy cảm, lịch sử giữ nó mãi. Cần danh sách cột loại trừ.

</details>

---

## 7. Mở rộng

Mỗi biến thể dưới đây buộc bạn sửa thiết kế, không chỉ thêm cột.

1. **Vai trò tùy biến theo từng công ty.** Công ty muốn tự định nghĩa vai trò ("Kế toán: chỉ xem project Tài chính"). *Gợi ý:* vai trò giờ là dữ liệu của tenant, cần bảng riêng có `org_id`, và `memberships.role` thành FK ghép; còn policy RLS có nên đọc bảng quyền đó không, và chi phí mỗi truy vấn là bao nhiêu?
2. **Trường tùy biến trên task** (mỗi công ty thêm "Khách hàng", "Ngân sách", "Sprint"). *Gợi ý:* đọc lại bốn phương án table inheritance ở [Workshop mục 2](../05-schema-design-workshop.md#2-quyết-định-1-ba-loại-sản-phẩm--table-inheritance); định nghĩa trường thuộc tenant nào, và giá trị có được lọc/sắp xếp không?
3. **Chuyển một khách enterprise sang database riêng, không downtime.** *Gợi ý:* vì `id` là identity toàn cục nên không đụng nhau khi chép; câu hỏi khó là làm sao app biết tenant nào nằm ở database nào, và Q1 "Việc của tôi" giờ phải hỏi hai nơi.

---

### Tiêu chí tự đánh giá

- [ ] Tôi giải thích được ba mô hình cô lập và chọn được một mô hình **bằng con số**, không bằng cảm giác.
- [ ] Tôi chỉ ra được vì sao FK đơn `project_id → projects(id)` để lọt liên kết chéo tenant ngay cả khi RLS bật.
- [ ] Tôi biết `USING` và `WITH CHECK` khác nhau ở đâu, và lệnh nào trả "0 hàng" thay vì lỗi.
- [ ] Tôi kể được ba loại role bỏ qua RLS và vì sao app không được dùng role nào trong ba loại đó.
- [ ] Tôi giải thích được vì sao `SET` (không `LOCAL`) là lỗ hổng khi có connection pool, và vì sao sau `SET LOCAL` biến trả `''` chứ không phải NULL.
- [ ] Tôi cho phép được truy vấn xuyên tenant hợp lệ (Q1) mà không cho API role `BYPASSRLS`.
- [ ] Tôi chứng minh được bằng hai session rằng giới hạn gói không bị vượt.
- [ ] Tôi biết vì sao FK không chặn được task mới trong project đã xóa mềm, và cần khóa gì để chặn đúng khi có đồng thời.
- [ ] Tôi có kế hoạch offboarding không dựa vào một câu `DELETE ... CASCADE`.

---

**Tiếp theo:** [Capstone 4 · Mạng xã hội — news feed](./04-social-feed.md)

**Quay lại:** [Capstone hub](./README.md)

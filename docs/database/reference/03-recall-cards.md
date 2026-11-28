# 24 câu ôn từ trí nhớ

Che cột bên phải, viết đáp án và cho mỗi câu một ví dụ riêng. Mỗi buổi chọn **ba câu cũ và một câu mới**. Một đáp án đúng kèm lý do tính 1 điểm. Một câu còn mơ hồ được làm lại trước khi học phần mới.

| Khi nào ôn | Bạn làm gì |
| --- | --- |
| Cuối buổi | Tóm tắt bằng một câu hỏi và tự trả lời khi đã đóng bài |
| Ngày hôm sau | Chạy một ví dụ rất nhỏ từ trí nhớ |
| Sau một tuần | Đổi một điều kiện, ví dụ thêm NULL, thêm hàng hòa hoặc thêm một phiên đồng thời |
| Sau một tháng | Tìm cùng mẫu trong repo hoặc tự nghĩ một nghiệp vụ mới |

## L0 · Đọc đúng SQL

| Câu hỏi | Đáp án ngắn để kiểm |
| --- | --- |
| 1. `WHERE city <> 'Huế'` xử lý NULL ra sao? | So sánh cho UNKNOWN. `WHERE` giữ TRUE. Dùng `IS DISTINCT FROM` nếu cần giữ NULL |
| 2. Vì sao một khách biến mất dù dùng LEFT JOIN? | Bộ lọc ở WHERE có thể loại dòng bù NULL. Điều kiện khớp đặt ở ON khi cần giữ khách |
| 3. Mỗi sản phẩm có 3 dòng đơn và 2 review. JOIN ra bao nhiêu hàng? | 6 hàng cho sản phẩm. Gom riêng từng nhánh trước khi nối |
| 4. Hai đơn cùng ngày. “Mới nhất” đã có một đáp án chưa? | Cần tie-break bằng khóa ổn định, ví dụ `ORDER BY placed_at DESC, id DESC` |

## L1 · Giữ dữ liệu đúng

| Câu hỏi | Đáp án ngắn để kiểm |
| --- | --- |
| 5. Mỗi dòng bảng hóa đơn đại diện cho thực thể nào? | Nếu là dòng đơn, khóa và số tiền phải ở đúng grain. Tổng đơn thuộc bảng đơn |
| 6. Giá niêm yết đổi. Hóa đơn phản ánh giá nào? | Giá đã bán lưu trên dòng đơn. Giá hiện hành lưu ở SKU hoặc lịch giá |
| 7. Một FK nullable có thể hợp lệ khi nào? | Ví dụ SKU bị xóa, dòng đơn vẫn tồn tại với snapshot. Nêu hành vi ON DELETE |
| 8. Biết shop_id thì biết shop_name. Nên ghi cặp này ở đâu? | Tên hiện hành ở bảng shop. Tên lịch sử là một sự thật theo thời điểm riêng |

## L2 · Giải thích engine

| Câu hỏi | Đáp án ngắn để kiểm |
| --- | --- |
| 9. UPDATE vì sao có thể làm bảng lớn lên? | MVCC tạo phiên bản hàng mới. Phiên bản cũ được giữ tới khi không còn cần |
| 10. Vì sao có index mà planner quét cả bảng? | Nếu lọc khớp nhiều hàng, quét tuần tự có thể rẻ hơn nhiều lần đi tìm heap |
| 11. `actual rows=30 loops=200` cho biết gì? | Khoảng 30 hàng mỗi vòng, khoảng 6.000 hàng qua node. Xem buffers và node cha để hiểu chi phí |
| 12. WAL và checkpoint giúp gì khi tiến trình bị dừng? | WAL cho phép replay từ mốc recovery. Checkpoint làm giới hạn công việc phải phát lại |

## L3 · Đồng thời và hiệu năng

| Câu hỏi | Đáp án ngắn để kiểm |
| --- | --- |
| 13. Kiểm tồn rồi ghi ở hai câu có thể gặp gì? | Hai phiên đọc cùng tồn. Ghép điều kiện và cập nhật vào một UPDATE hoặc dùng khóa phù hợp |
| 14. A chờ B. Khi nào trở thành deadlock? | Có vòng chờ quay lại A. Áp cùng thứ tự khóa, retry toàn bộ transaction khi lỗi phù hợp |
| 15. Mạng ngắt sau commit. Client gửi lại checkout thế nào? | Dùng lại key cho cùng thao tác, kiểm theo khách và hash, trả response đã lưu |
| 16. Sửa xong query nhanh hơn thật chưa? | So kết quả, buffers, thời gian nhiều lượt và cả tải ghi. Giữ các biến khác ổn định |

## L4 · Trực ca và khôi phục

| Câu hỏi | Đáp án ngắn để kiểm |
| --- | --- |
| 17. Primary mất và standby còn. Bước trước promote là gì? | Cô lập primary cũ khỏi đường ghi, xác định vị trí replay và chuyển writer endpoint sau promote |
| 18. UPDATE nhầm đã tới replica. Dùng gì để quay về trước lỗi? | Phục hồi sang cluster riêng từ base backup và chuỗi WAL tới thời điểm đích |
| 19. RTO và RPO đo khác nhau ra sao? | RTO là thời gian chấp nhận gián đoạn. RPO là mức mất dữ liệu chấp nhận được, đo bằng mốc cuối phục hồi so với sự cố |
| 20. Một ALTER chặn traffic. Bằng chứng tối thiểu là gì? | Timeline, wait event, PID/blocker, transaction giữ khóa và biến động p95 |

## L5 · Chọn kiến trúc

| Câu hỏi | Đáp án ngắn để kiểm |
| --- | --- |
| 21. Partition và shard ảnh hưởng chiều nào? | Partition chia bảng logic thành phần. Shard phân dữ liệu và truy vấn qua node theo khóa phân phối |
| 22. Vì sao dashboard cũ trong khi checkout đã mới? | Read model có chu kỳ refresh hoặc projection bất đồng bộ. Cần đo độ trễ và có cách dựng lại |
| 23. Worker nhận một event hai lần. Làm sao để tổng không bị cộng hai lần? | Ghi nhận ID đã xử lý cùng transaction với cập nhật projection hoặc thiết kế phép ghi idempotent |
| 24. Lưu sự kiện và quan sát thay đổi dữ liệu khác nhau ở đâu? | Event sourcing dùng sự kiện nghiệp vụ làm nguồn sự thật. CDC đọc thay đổi đã xảy ra ở nguồn hiện có |

**Bài ôn cuối tuần.** Chọn một câu, đổi bối cảnh từ e-commerce sang đặt phòng hoặc sổ cái. Nếu lời giải vẫn đúng, nói rõ bất biến chung. Nếu lời giải thay đổi, chỉ ra giả định đã đổi. [Capstone](../2-data-modeling/capstones/)

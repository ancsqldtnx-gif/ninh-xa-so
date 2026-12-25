# Giai đoạn 1 – Chính sách bảo toàn dữ liệu và nhật ký kiểm toán

**Phạm vi:** Tài liệu thiết kế và kiểm soát trước triển khai.  
**Trạng thái:** Đã rà soát mã nguồn/migration và cấu trúc DB chỉ đọc; chưa áp dụng thay đổi schema hoặc dữ liệu.  
**Môi trường:** Không áp dụng Production; không chứa dữ liệu thật.

## 1. Mục tiêu bắt buộc

- Hồ sơ nghiệp vụ phải có khả năng lưu giữ tối thiểu 10 năm, hoặc lâu hơn nếu lịch lưu trữ pháp lý yêu cầu.
- Không tự động xóa hồ sơ chỉ vì đã hoàn thành, đã lưu trữ hoặc đã quá một mốc thời gian kỹ thuật.
- Bản ghi nhật ký kiểm toán phải có thể tra cứu độc lập, không bị xóa dây chuyền cùng hồ sơ nghiệp vụ.
- Tệp đính kèm phải được sao lưu riêng khỏi metadata trong PostgreSQL.
- Có bản sao độc lập, kiểm tra tính toàn vẹn và diễn tập phục hồi.
- Không thu thập hoặc giữ dữ liệu cá nhân nhiều hơn mức cần thiết; thời hạn 10 năm không phải lý do để giữ mọi trường dữ liệu vô thời hạn.

## 2. Phát hiện từ mã nguồn/migration hiện tại

1. Migration `20261225003835_report_history_archive_and_retention.sql` cho phép `permanently_delete_report` xóa hồ sơ khi đã lưu trữ đủ 12 tháng, có lý do và người duyệt khác người lưu trữ.
2. `report_workflow_history.report_id` có quan hệ `ON DELETE CASCADE` với hồ sơ phản ánh. Nếu hồ sơ bị xóa vật lý, lịch sử phân công liên quan có thể bị xóa theo.
3. `report_activity` hiện không có FK tới `reports`, do đó các dòng hoạt động có thể tồn tại sau khi hồ sơ gốc bị xóa. Tuy nhiên, điều này không tự chứng minh log là bất biến/chống sửa.
4. Trigger `capture_report_activity` đang sao chép một số trường nội dung phản ánh, địa điểm và thông tin liên hệ vào JSON `before`/`after`. Điều này làm tăng lượng dữ liệu cá nhân được nhân bản trong log và cần được rà soát theo nguyên tắc tối thiểu hóa dữ liệu.
5. Migration có mô tả “immutable report activity”, nhưng hiện trạng quyền/RLS và trigger cần được rà soát thêm trước khi gọi nhật ký là bất biến. Chủ sở hữu DB hoặc vai trò đặc quyền vẫn có khả năng vượt qua kiểm soát ứng dụng.

## 3. Chính sách nghiệp vụ đề xuất

### 3.1 Không xóa vật lý theo lịch tự động

- Tạm dừng mọi luồng xóa vật lý hồ sơ cho đến khi chính sách lưu trữ mới được duyệt và kiểm thử.
- `archive` chỉ là chuyển trạng thái khỏi danh sách đang xử lý; không phải xóa dữ liệu.
- Hồ sơ hoàn thành được giữ trong kho lưu trữ có phân quyền.
- Không chạy thao tác `DELETE`, `TRUNCATE`, cascade hoặc dọn dữ liệu cũ trong quá trình triển khai giai đoạn này.

### 3.2 Mốc thời gian lưu trữ

Đề xuất mốc mặc định để thiết kế là **ít nhất 10 năm kể từ ngày hồ sơ kết thúc/đóng**, nhưng phải đối chiếu lịch lưu trữ hồ sơ và quy định áp dụng trước khi đưa thành chính sách chính thức. Nếu quy định yêu cầu dài hơn thì dùng mốc dài hơn.

Mỗi nhóm hồ sơ cần có:
- `record_class`: loại hồ sơ;
- `closed_at`: thời điểm kết thúc nghiệp vụ đã xác nhận;
- `retention_until`: ngày sớm nhất có thể xem xét tiêu hủy;
- `legal_hold`: cờ tạm dừng tiêu hủy khi có khiếu nại, thanh tra, tranh chấp hoặc yêu cầu hợp pháp;
- `disposition_status`: trạng thái chưa đến hạn/đang rà soát/được duyệt tiêu hủy/đã tiêu hủy.

Không được tính `retention_until` từ `archived_at` nếu ngày lưu trữ chỉ là ngày chuyển hồ sơ khỏi hộp thư. Không tự động suy ra `closed_at` khi chưa có dữ liệu xác nhận.

### 3.3 Điều kiện tiêu hủy trong tương lai

Chỉ xem xét tiêu hủy khi đồng thời:
1. Đã hết thời hạn theo lịch lưu trữ được duyệt;
2. Không có `legal_hold`;
3. Có người có thẩm quyền phê duyệt theo quy trình;
4. Có bản sao lưu hợp lệ và đã xác minh khả năng phục hồi;
5. Có biên bản/quyết định tiêu hủy và nhật ký độc lập;
6. Việc tiêu hủy bao gồm dữ liệu bản sao và tệp đính kèm theo chính sách, không chỉ xóa dòng PostgreSQL.

Không nên giữ nguyên dữ liệu cá nhân trong log sau khi đã có căn cứ hợp pháp phải xóa/ẩn danh. Quy trình tiêu hủy phải xử lý cả bản chính, bản sao và bản trích xuất theo yêu cầu pháp luật.

## 4. Thiết kế nhật ký kiểm toán

- Nhật ký phải có mã hồ sơ ổn định, mã sự kiện, loại sự kiện, thời điểm UTC, tác nhân, nguồn thao tác và phiên bản schema.
- Không ghi nguyên văn mô tả phản ánh, số điện thoại, địa chỉ chi tiết hoặc dữ liệu nhạy cảm vào `details` nếu không thật sự cần.
- Thay dữ liệu cá nhân bằng tham chiếu đến hồ sơ gốc hoặc giá trị đã giảm định danh khi có thể.
- Hạn chế quyền `UPDATE`/`DELETE` đối với vai trò ứng dụng; kiểm tra quyền của `PUBLIC`, `anon`, `authenticated`, `service_role` và owner.
- Với yêu cầu chống sửa đổi mạnh, xuất log định kỳ sang kho độc lập chỉ-ghi-thêm hoặc lưu bản snapshot ký số/hash-chain bên ngoài DB. Hash trong cùng DB không đủ chống lại quản trị viên DB có đặc quyền.
- Không gọi log hiện tại là “bất biến” cho tới khi có kiểm thử sửa/xóa bằng từng vai trò và có bản sao ngoài hệ thống.

## 5. Thay đổi kỹ thuật dự kiến – CHƯA ÁP DỤNG

Các thay đổi cần thiết sẽ được thực hiện bằng migration mới, chỉ sau khi chạy thành công trên Supabase Local với dữ liệu giả:

1. Thay thế `permanently_delete_report` bằng cơ chế từ chối xóa vật lý mặc định trong thời gian chính sách 10 năm chưa được duyệt/triển khai.
2. Bổ sung trường phân loại và lịch lưu trữ có kiểm soát; không tự đặt ngày kết thúc cho hồ sơ cũ nếu chưa có căn cứ.
3. Rà soát FK của `report_workflow_history`; bảo đảm lịch sử không bị cascade-delete. Phương án có thể là `RESTRICT`/lưu snapshot độc lập, sau khi đánh giá các luồng hiện có.
4. Rà soát log `report_activity`, giảm việc sao chép PII vào JSON `before`/`after`.
5. Tạo kiểm thử quyền cho xóa hồ sơ, sửa log, truy cập log và xử lý `legal_hold`.
6. Tạo kiểm thử migration từ đầu (`supabase db reset`) và kiểm thử nâng cấp trên bản DB giả lập trước khi đề xuất triển khai.

**Không áp dụng trực tiếp các câu SQL dự kiến lên project đang vận hành.** Đây là danh sách thiết kế, không phải migration có thể chạy ngay.

## 6. Điều kiện nghiệm thu giai đoạn 1

- [ ] Không còn đường đi xóa vật lý hồ sơ ngoài quy trình đã được phê duyệt.
- [ ] Xóa hồ sơ gốc không làm mất lịch sử phân công cần lưu.
- [ ] Nhật ký không nhân bản dữ liệu cá nhân quá mức cần thiết.
- [ ] Có bản sao DB và bản sao Storage riêng biệt.
- [ ] Manifest SHA-256 xác nhận đủ file và không bị thay đổi.
- [ ] Phục hồi thành công trên môi trường cô lập; số lượng bản ghi và tệp được đối chiếu.
- [ ] Có tài liệu người chịu trách nhiệm, lịch sao lưu, thời gian phục hồi mục tiêu (RTO) và điểm mất dữ liệu tối đa chấp nhận (RPO).
- [ ] Được người quản trị duyệt trước khi áp dụng vào bất kỳ môi trường dùng chung nào.

## 7. Ranh giới an toàn

Trong giai đoạn này không sửa UI, không đổi tab, không chỉnh luồng nghiệp vụ khác, không sửa quyền người dùng thật, không ghi dữ liệu vào DB đang dùng chung và không triển khai Production. Mọi dữ liệu kiểm thử phải là dữ liệu giả, ví dụ `NX-TEST-0001`.

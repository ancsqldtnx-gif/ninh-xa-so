# NINH XÁ SỐ — Đặc tả hoàn thiện RPC và kiểm thử V1.1

## Kết quả CI mới nhất — 23/12/2026, run `51328155802`

Commit được kiểm thử: `7d4067250d5b264f596c8079241dae2075d731fa`.
- Build/typecheck/Cloudflare dry-run: success.
- PostgreSQL migration test: success; log xác nhận `workflow V1.1 extended 50-case acceptance tests passed`; concurrency và backup/restore hai snapshot đều thành công.
- Supabase Local Integration: success; log xác nhận `workflow V1.1 extended 50-case acceptance tests passed`, backup/restore thành công, bootstrap quản trị viên giả lập thành công, Security/Performance Advisors trả về `No issues found`; stack local đã dừng.
- Preview deployment: run `51328155769` đã triển khai thành công commit Preview được ghi nhận trước đó. Đây là xác nhận deployment, không thay thế kiểm thử trực quan trình duyệt.
- Workflow YAML trước lần đồng bộ này vẫn ghi nhãn `49-case` dù SQL đã chạy 50 ca; đã sửa nhãn CI thành `50-case` trong commit đồng bộ tài liệu này. Cần CI chạy lại để xác nhận chính phiên bản nhãn mới.

### UI Preview đã tích hợp — chưa kết nối nghiệp vụ

- Giữ nguyên 3 mục quản trị cấp cao: `Hộp thư phản ánh`, `Quản trị bảng tin`, `Kênh liên hệ`.
- Bên trong bảng điều hành quy trình có 7 phân hệ xem trước: Tổng quan điều hành; Phân công & xử lý; Chuyển cơ quan & theo dõi; Nhật ký & kiểm tra; Nhân sự & phân quyền; Báo cáo & thống kê; Danh mục & cấu hình.
- Danh sách hồ sơ hiện chỉ hiển thị trạng thái; đã bỏ thao tác UPDATE trực tiếp từ trình duyệt để thống nhất với nguyên tắc mọi thay đổi workflow phải đi qua RPC có audit.
- Phân hệ workflow Preview có bộ chọn hồ sơ lấy từ danh sách hộp thư đã tải; chỉ truyền mã hồ sơ, lĩnh vực, trạng thái legacy và ngày tạo. Không đưa contact/mô tả vào component này; danh sách tối đa 200 hồ sơ, chưa phân trang.
- Phân hệ workflow Preview không gọi RPC, không truy vấn bảng workflow, không tạo dữ liệu mẫu và không ghi dữ liệu. Số liệu báo cáo chỉ đếm các hồ sơ đã tải theo trạng thái legacy, không suy diễn workflow state. Đây là bản duyệt cấu trúc UI, chưa phải giao diện nghiệp vụ đã kết nối.
- Chưa kiểm tra trực quan trên thiết bị thật; deployment và build đã thành công, cần người duyệt mở Preview để xác nhận bố cục thực tế.

### Kết quả hardening bảo mật

- Thu hồi quyền SELECT toàn bảng và chỉ cấp SELECT cho các cột nghiệp vụ an toàn; browser roles không đọc được `lookup_secret_hash`.
- Thu hồi UPDATE trực tiếp; mọi thay đổi trạng thái hồ sơ phải đi qua RPC có audit.
- Citizen INSERT chỉ được cấp quyền theo cột cần thiết; RLS buộc trạng thái ban đầu `received/new`, không cho client tự đặt ID hoặc trạng thái hệ thống.
- RESTORE-02 xác minh quyền theo cột sau khi thu hồi SELECT toàn bảng.
- Đóng hồ sơ bị chặn nếu còn task open/in_progress/blocked; task phải completed hoặc cancelled trước khi đóng.
- Áp dụng deadline bị chặn cho hồ sơ closed/rejected.
- Task assignee phải còn đúng vai trò theo task_type; không thể dùng vai trò task khác để đọc hoặc cập nhật.
- Thu hồi role lập tức thu hồi quyền đọc hồ sơ và child tables tương ứng; actor history không thay thế vai trò đang hoạt động.
- Reviewer chỉ xem hồ sơ đang chờ kiểm tra hoặc hồ sơ mình đã kiểm tra; reviewer không liên quan không đọc được hồ sơ đã đóng.
- Rà soát tĩnh: 14/14 bảng workflow có RLS; 32 hàm SECURITY DEFINER đều đặt `search_path = ''`; 34 hàm nội bộ đều có `REVOKE ALL`; 21 public wrappers đều SECURITY INVOKER; không phát hiện policy `USING (true)` trong candidate. RPC cập nhật task đã đối chiếu vai trò đang hoạt động với `task_type`; deadline không thể áp dụng cho hồ sơ đã đóng.
- CI xác nhận schema nội bộ không được expose qua Supabase Data API.

Toàn bộ kiểm thử trên chạy trong PostgreSQL/Supabase local cô lập của CI. Không có migration hoặc ghi dữ liệu lên Supabase dùng chung, không thay đổi Production hay dữ liệu công dân thật.

### Các giới hạn phải giữ trước khi bật workflow thật

- Migration workflow V1.1 vẫn là candidate review-only tại `docs/technical/report-workflow-v1.1-migration-candidate.sql`; không có file workflow trong `supabase/migrations`. CI áp dụng candidate trực tiếp trên Supabase local biệt lập.
- Chưa bootstrap vai trò cho tài khoản thật; quyết định hiện tại vẫn là một tài khoản operator + reviewer. Chưa tự gán system_admin.
- UI workflow chưa kết nối RPC. Bước kế tiếp là tích hợp các thao tác phân công, kết quả, kiểm tra, duyệt đóng, chuyển cơ quan và thời hạn qua RPC trên Preview để anh duyệt; chỉ bật nghiệp vụ sau khi có phê duyệt riêng cho migration trên môi trường dùng chung.
- `contact` hiện là cột đọc được bởi người dùng có quyền xem hồ sơ; trước khi mở rộng nhiều tài khoản, cần quyết định có giới hạn riêng thông tin liên hệ theo vai trò hay không.
- Quyền vai trò hiện được thực thi bằng các kiểm tra role trong RLS/RPC; chưa có bảng `role_permissions` cho phép cấu hình quyền động. Không được làm giao diện giả định có thể chỉnh ma trận quyền cho đến khi thiết kế này được quyết định.
- `admin_members` hiện vừa là cổng vào trang quản trị ở frontend, vừa được RLS coi là nhóm legacy có quyền đọc toàn bộ hồ sơ. Không thêm nhân sự có vai trò hạn chế vào `admin_members`; trước khi mở rộng nhiều tài khoản phải tách quyền vào trang quản trị khỏi quyền đọc hồ sơ, chuyển frontend sang kiểm tra `user_roles` và loại bỏ bypass legacy sau khi bootstrap/đối soát an toàn.
- Cần chốt biện pháp rate-limit riêng cho tiếp nhận/tra cứu công khai trước khi mở rộng tải thật.
- `deadline_policies.duration_hours` hiện chưa được dùng để tự tính hoặc giới hạn `p_due_at`; RPC vẫn nhận hạn cụ thể do operator truyền vào. Cần chốt đây là hạn mặc định hay mức trần, và khi operator vượt chính sách có bắt buộc lý do hay không, trước khi dùng SLA thật.
- Chưa có kiểm thử E2E UI với backend workflow thật; CI hiện chứng minh migration và quyền trong môi trường biệt lập, không chứng minh luồng người dùng đã hoạt động với Supabase dùng chung.

## Cập nhật cổng bảo mật RLS và Advisors — 23/12/2026

Phần này là trạng thái mới nhất, thay thế các dòng trạng thái cũ nếu có mâu thuẫn.

### Truy nguyên 6 cảnh báo Advisors

Lần Supabase local thành công trước đó (run `51305750455`) phát hiện đúng 6 cảnh báo:
- 4 cảnh báo `Multiple Permissive Policies`: do các policy `ci broad ...` được tạo có chủ đích trong `feature_migration_smoke.sql` nhưng không được dọn sau kiểm thử.
- 2 cảnh báo `RLS Policy Always True`: do hai policy CI-only `ci broad ... update` trên `reports` và `public_announcements`.
- Không có bằng chứng 6 policy này được migration candidate tạo ra. Tuy nhiên, để test làm bẩn trạng thái DB trước Advisors là lỗi CI cần khắc phục.

Đã sửa:
- Smoke test xóa toàn bộ 6 policy CI-only sau khi hoàn tất các kiểm tra, thu hồi SELECT tạm cấp cho `anon`, và tự xác nhận không còn policy `ci broad %`.
- Candidate gộp quyền đọc `reports` thành một permissive policy, bỏ policy legacy trùng và policy workflow bị khai báo lặp.
- Thêm RLS-01 kiểm tra chỉ còn một permissive SELECT policy cho `authenticated` trên `reports`.

### Rà soát quyền đọc theo vai trò

Candidate đã chuyển từ một predicate dùng chung sang predicate riêng theo bảng:
- `report_assignments`: operator hoặc người được giao còn vai trò processor đang hoạt động.
- `report_tasks`: operator hoặc đúng người được giao với vai trò khớp `task_type` (processor/transfer_coordinator).
- `report_transfers`: operator hoặc đúng điều phối viên còn vai trò transfer_coordinator đang hoạt động.
- `report_outcomes`: operator, processor còn vai trò và được giao hồ sơ nộp kết quả, hoặc reviewer còn vai trò và có quyền xem hồ sơ.
- `report_reviews`: operator, reviewer còn vai trò ghi nhận quyết định, hoặc processor còn vai trò đã nộp outcome tương ứng.
- `report_closures`: operator hoặc reviewer còn vai trò có quyền xem hồ sơ đã được mình kiểm tra. Smoke test dùng reviewer riêng để xác nhận người kiểm tra đọc được bản ghi đóng sau khi operator phê duyệt.
- `report_deadlines`: operator hoặc processor còn vai trò đang được giao hồ sơ.
- `report_events`: operator, reviewer còn vai trò trong phạm vi hồ sơ, hoặc actor còn vai trò intake/processor/transfer_coordinator tương ứng.
- `report_relations`: chỉ đọc quan hệ khi người dùng có quyền xem cả hai hồ sơ.
- `report_public_updates`: chỉ operator; bản nháp truyền thông không được lộ cho tác giả lịch sử hay người xử lý hồ sơ.
- `user_roles`: người dùng chỉ xem vai trò của mình; system_admin xem danh sách.
- `workflow_settings` và `workflow_admin_events`: system_admin.

Vai trò intake đã được giới hạn ở trạng thái `new`, `checking`, `awaiting_assignment`; không còn mặc nhiên đọc toàn bộ hồ sơ. System_admin không tự động được cấp quyền đọc hồ sơ công dân. Quyền operator hiện tại vẫn bao quát nghiệp vụ, phù hợp quyết định một tài khoản điều hành của anh.

### Kiểm thử mới và trạng thái

- Acceptance nền: 38 kiểm tra.
- Bổ sung: PRIV-06, AUDIT-04, RLS-01, PRIV-07 (processor/coordinator), PRIV-08 (intake), PRIV-09 (safe report columns), PRIV-10 (column-level citizen INSERT và chặn UPDATE trực tiếp), PRIV-11 (thu hồi quyền đọc theo role), STATE-11 (chặn đóng khi còn task), STATE-12 (chặn deadline cho hồ sơ đã đóng), AUTH-11 (đối chiếu vai trò với loại task).
- Tổng hiện tại: 50 kiểm tra có nhãn; PRIV-12 kiểm tra processor đã hết phân công không còn đọc được dòng assignment lịch sử hoặc hồ sơ, trong khi operator vẫn đọc được lịch sử. Cả 50 ca đã đạt trên run `51328155802` ở cả PostgreSQL migration test và Supabase Local Integration.

Các lỗi trước đây đã được xử lý:
- PRIV-08: fixture intake dùng ID riêng, tránh va chạm hồ sơ có sẵn.
- RESTORE-02: kiểm tra đúng quyền SELECT theo cột sau khi thu hồi SELECT toàn bảng, không còn kỳ vọng quyền cũ.
- Migration candidate và các bản SQL tham chiếu đã được phục hồi về cấu trúc sạch; không còn đoạn SQL lặp hoặc policy bị cắt dở.
- AUTH-11: task update bắt buộc role khớp loại nhiệm vụ; kiểm thử cả hai chiều sau khi thu hồi role, dùng user fixture riêng `777…`.
- STATE-12: chặn áp dụng deadline cho hồ sơ đã đóng.
- Supabase local Advisors: `No issues found`; không còn 6 cảnh báo do policy CI-only bị sót.

### Giới hạn môi trường

- Không chạy migration trên Supabase dùng chung.
- Không thay đổi Production hoặc dữ liệu thật.
- Không tạo Supabase branch trả phí.
- Đã tích hợp UI cấu trúc trên Preview; chưa kết nối RPC hoặc dữ liệu workflow.
- Các thay đổi hiện tại chỉ ở Preview branch và test/docs; chưa phải migration phát hành.
> Trạng thái: tài liệu thiết kế bổ sung, chưa phải migration SQL được phép chạy.
> Branch: dev/ninh-xa-so-next
> Quyết định tài khoản: một tài khoản điều hành chính ở giai đoạn hiện tại; tài khoản đó được mang operator + reviewer. Không bắt buộc tách người review/approve cho đến khi có quyết định thay đổi.

## 1. Phạm vi hoàn thiện
Tài liệu SQL/RLS/RPC draft hiện đã có SQL cho phân công hồ sơ, gửi kết quả, thẩm định, phê duyệt đóng, mở lại, chuyển cơ quan, task, deadline policy, public updates, role management và tạo hồ sơ liên quan. Các phần này vẫn là draft review-only; còn thiếu peer-review độc lập, test ma trận đầy đủ, backup/restore và Supabase advisors trong môi trường biệt lập:
- quản lý vai trò có kiểm soát và bootstrap tài khoản điều hành;
- tạo/giao/hoàn thành/hủy nhiệm vụ;
- công bố thông tin tiến độ cho công dân;
- tạo hồ sơ mới liên quan hồ sơ cũ;
- thiết lập và quản lý chính sách thời hạn;
- kiểm soát append-only và bảo vệ nhật ký;
- test tự động các điều kiện quyền và state transition.

## 2. RPC bổ sung — hợp đồng nghiệp vụ

### 2.1 Quản trị vai trò
**Bootstrap lần đầu (ngoài RPC, chạy riêng chỉ sau phê duyệt):**
- Đối chiếu chính xác UUID trong auth.users và public.admin_members.
- Chỉ gán operator và reviewer cho đúng tài khoản điều hành chính.
- Không tự gán vai trò cho toàn bộ admin_members.
- Không ghi UUID giả định, email suy đoán hay dùng user_metadata để quyết định quyền.
- Nếu cần quản trị kỹ thuật độc lập, phải có quyết định riêng về người mang system_admin; không tự suy ra rằng operator đồng nghĩa system_admin.

**RPC dự kiến:**
- workflow_admin_set_user_role(p_user_id uuid, p_role_key text, p_is_active boolean, p_reason text) returns uuid
  - Chỉ system_admin được gọi.
  - Không cho phép người gọi tự cấp system_admin cho chính mình.
  - Không cho phép thu hồi vai trò cuối cùng còn hiệu lực của system_admin nếu tổ chức đã quyết định bắt buộc phải có vai trò này.
  - Ghi event quản trị riêng, actor, subject, role trước/sau và lý do; không ghi token hoặc thông tin xác thực.
  - Nếu chưa có bootstrap system_admin, thao tác cấp vai trò ban đầu phải qua quy trình triển khai có kiểm soát, không mở RPC cho anon/authenticated.

### 2.2 Nhiệm vụ
- workflow_create_task(p_report_id uuid, p_assignee_id uuid, p_task_type text, p_title text, p_description text, p_due_at timestamptz) returns uuid
  - Chỉ operator được tạo/giao nhiệm vụ.
  - Người nhận phải có role đang hoạt động phù hợp: `processing` → processor; `agency_followup` → transfer_coordinator. SQL thêm cột `task_type` vào `report_tasks`.
  - Khóa report trước khi ghi; chỉ tạo task cho report chưa closed/rejected; hạn nhiệm vụ nếu có phải nằm trong tương lai.
  - Ghi event task_created.
- workflow_update_task(p_task_id uuid, p_status text, p_note text) returns void
  - Người được giao được chuyển open → in_progress → completed/blocked; operator có thể điều chỉnh/hủy.
  - Không cho chuyển từ completed/cancelled ngược về open; muốn làm lại thì tạo task mới.
  - Mọi chuyển trạng thái ghi event; không xóa task.
  - Không được dùng task completion để tự động đóng report.

### 2.3 Chính sách thời hạn
- workflow_admin_create_deadline_policy(p_name text, p_category text, p_duration_hours int) returns uuid
  - Chỉ system_admin; duration 1..8760 giờ.
- workflow_admin_deactivate_deadline_policy(p_policy_id uuid, p_reason text) returns void
  - Chỉ system_admin; không xóa policy đã áp dụng.
- `workflow_apply_deadline` đã kiểm tra due_at > now(), khóa hồ sơ trước khi ghi và kiểm tra category của policy khớp category hồ sơ.
- Mỗi lần đổi hạn tạo bản ghi mới; không sửa/xóa hạn cũ. Truy vấn hiện hành chọn bản ghi mới nhất theo created_at, id.

### 2.4 Cập nhật công khai cho công dân
- workflow_create_public_update(p_report_id uuid, p_content text) returns uuid
  - Chỉ operator; nội dung 3..5000 ký tự; không cho đính kèm ghi chú nội bộ.
  - Bản ghi mặc định is_published=false.
- workflow_publish_public_update(p_update_id uuid) returns void
  - Chỉ operator; kiểm tra report tồn tại và không chứa trường nội bộ.
  - Ghi published_at, actor, event.
- workflow_unpublish_public_update(p_update_id uuid, p_reason text) returns void
  - Chỉ operator; giữ nguyên bản ghi và lịch sử, ghi event unpublish; không xóa.
- Public read phải qua RPC riêng chỉ trả đúng whitelist: report_code, public-safe status, published content, published_at. Không expose report UUID, contact, lookup hash, internal event, assignment, outcome, review, closure hoặc transfer notes.
- Không tạo view public nếu chưa xác nhận PostgreSQL version và security_invoker=true; ưu tiên RPC với return columns được khai báo rõ. Không trả nguyên row reports.

### 2.5 Hồ sơ liên quan
- `workflow_create_related_report(p_source_report_id uuid, p_category text, p_description text, p_location_text text, p_contact text default null) returns table(report_id uuid, report_code text, lookup_secret text)
  - Chỉ operator; tạo một hồ sơ mới với loại quan hệ cố định `related_to`. Không tạo bản ghi mới chỉ để gắn nhãn duplicate; trường hợp trùng cần quy trình liên kết hai hồ sơ đã tồn tại riêng.
  - Sinh report_code và lookup secret bằng pgcrypto ở server-side; chỉ trả secret một lần trong response, lưu duy nhất SHA-256.
  - Không sao chép contact, lookup secret hoặc dữ liệu cá nhân từ hồ sơ nguồn. Người điều hành phải nhập nội dung, vị trí và liên hệ mới nếu có.
  - Khóa hồ sơ nguồn và ghi report mới, relation, event của hồ sơ mới và hồ sơ nguồn trong cùng transaction.

## 3. Quy tắc nhật ký bất biến
- Với client API, không cấp INSERT/UPDATE/DELETE trên report_events, report_reviews, report_closures; chỉ RPC được ghi.
- Tạo trigger từ chối UPDATE/DELETE đối với report_events, report_reviews, report_closures trong luồng ứng dụng; ngoại lệ bảo trì chỉ DB owner/service role theo quy trình vận hành có audit.
- Cần hiểu giới hạn: DB owner/superuser có thể vô hiệu trigger hoặc sửa bảng. “Bất biến” ở đây là bất biến với tài khoản ứng dụng, không phải chống được chủ DB độc hại.
- Không ghi dữ liệu nhạy cảm không cần thiết trong details; JSON phải theo whitelist event schema, không chứa secret/hash/token/password.
- Event insert nằm trong cùng transaction với thay đổi nghiệp vụ. Nếu event insert thất bại, toàn bộ transaction phải rollback.

## 4. Yêu cầu bảo mật trước migration cuối
1. Rà soát mọi function mới: owner, SECURITY INVOKER/DEFINER, search_path, EXECUTE mặc định của PUBLIC, role grants.
2. Public RPC dùng SECURITY INVOKER. Chỉ implementation trong schema không expose mới dùng SECURITY DEFINER; cố định search_path, xác thực auth.uid()/role hoặc secret, revoke EXECUTE mặc định và cấp quyền tối thiểu. Phải xác minh ninh_xa_internal không nằm trong exposed schemas.
3. Lưu ý function SECURITY DEFINER chạy bằng quyền owner và có thể bypass RLS. Không coi RLS là lớp bảo vệ bên trong function definer; mỗi RPC phải tự kiểm tra authorization và scope.
4. RLS policy gọi helper phải có EXECUTE grant tối thiểu cho authenticated; helper không được expose cho anon.
5. Không cấp quyền ghi trực tiếp vào bảng role, setting, assignment, task, transfer, outcome, review, closure, deadline, event, relation, public update.
6. system_admin là quản trị cấu hình/quyền kỹ thuật; không tự động có quyền đọc toàn bộ nội dung phản ánh hoặc thay thế operator.
7. Phải rà soát policy hiện tại trên public.reports; không nới hoặc thay policy hiện hữu chỉ để tiện workflow.
8. Public status lookup tiếp tục dùng secret hash hiện tại; không để lộ hash hoặc cho phép enumerate report code.

## 5. Bộ kiểm thử chấp nhận mở rộng (48 kiểm tra có nhãn)
Mỗi test phải chạy trên DB biệt lập có schema/roles/extensions tương đương; test role phải dùng JWT claim/session thực tế, không chỉ SET ROLE đơn giản.

| ID | Tình huống | Kết quả mong đợi |
|---|---|---|
| AUTH-01 | anon đọc workflow tables | Bị từ chối |
| AUTH-02 | authenticated không có role gọi RPC phân công | Bị từ chối |
| AUTH-03 | operator tạo assignment | Thành công |
| AUTH-04 | processor cố phân công | Bị từ chối |
| AUTH-05 | processor gửi kết quả hồ sơ không được giao | Bị từ chối |
| AUTH-06 | coordinator sửa transfer không được giao | Bị từ chối |
| AUTH-07 | operator + reviewer cùng user thẩm định và phê duyệt | Thành công trong giai đoạn hiện tại |
| AUTH-08 | bật require_distinct_closure_actors, cùng user review/approve | Bị từ chối |
| AUTH-09 | user cố ghi trực tiếp user_roles | Bị từ chối |
| AUTH-10 | user cố gọi private helper qua PostgREST | Bị từ chối |
| AUTH-11 | processor cập nhật/đọc agency_followup khi mất vai trò điều phối; coordinator cập nhật/đọc processing khi mất vai trò xử lý | Cả hai bị từ chối và không nhìn thấy task sai vai trò; operator xác nhận trạng thái lưu vẫn open |
| SECURITY-01 | public wrapper không SECURITY DEFINER; implementation đặc quyền ở schema nội bộ; ACL đúng whitelist | public wrapper invoker; nội bộ không expose; chỉ anon/authenticated được gọi đúng hàm theo whitelist |
| SECURITY-02 | system_admin gọi RPC nghiệp vụ operator; operator gọi RPC quản trị vai trò | Cả hai đều bị từ chối |
| STATE-01 | phân công report đã closed | Bị từ chối |
| STATE-02 | review outcome cũ khi đã có outcome mới | Bị từ chối |
| STATE-03 | approve không có positive review | Bị từ chối |
| STATE-04 | approve khi report không awaiting_closure | Bị từ chối |
| STATE-05 | approve hai lần | Lần hai bị từ chối |
| STATE-06 | reopen report đang mở | Bị từ chối |
| STATE-07 | reopen report đã đóng | Thành công, closure cũ được giữ |
| STATE-08 | transfer đang chờ phản hồi; processor gửi outcome trước khi cơ quan phản hồi; sau responded mới gửi outcome | Gửi sớm bị từ chối; responded chỉ đưa hồ sơ về in_progress, không tự đóng; sau đó mới gửi outcome được |
| STATE-09 | task completed rồi chuyển open | Bị từ chối |
| STATE-10 | đổi policy deadline | Deadline đã áp dụng cũ không đổi |
| STATE-11 | đóng hồ sơ khi còn task chưa hoàn thành | Bị từ chối; không tạo closure |
| STATE-12 | áp dụng deadline cho hồ sơ đã đóng | Bị từ chối; không tạo deadline |
| AUDIT-01 | event insert bị ép lỗi | Transaction nghiệp vụ rollback |
| AUDIT-02 | client sửa/xóa event | Bị từ chối |
| AUDIT-03 | review/closure bị client sửa/xóa | Bị từ chối |
| AUDIT-04 | event JSON chứa UUID của assignment/task/transfer/outcome/review/closure/deadline/public update hoặc nhân sự | Không chứa; chi tiết được đọc từ bảng con theo RLS hồ sơ |
| PRIV-01 | public lookup | Chỉ trả fields whitelist |
| PRIV-02 | public lookup thử secret sai | Không trả thông tin hồ sơ |
| PRIV-03 | public update chưa publish | Công dân không đọc được |
| PRIV-04 | public update đã publish | Công dân chỉ đọc đúng nội dung công khai |
| PRIV-05 | public response | Không có contact, secret, internal note, assignment |
| PRIV-06 | người chỉ xem được một đầu quan hệ hồ sơ | Không đọc được quan hệ, dấu hiệu tồn tại hồ sơ kia hoặc ID qua `report_events` |
| DATA-01 | migration trên snapshot dữ liệu cũ | Không đổi report id/code/status/contact/hash |
| DATA-02 | hồ sơ cũ resolved/transferred | Không tự map thành closed |
| DATA-03 | hồ sơ mới | workflow_status new; legacy status behavior unchanged |
| CONC-01 | hai operator phân công cùng report đồng thời | Chỉ một primary assignment active |
| CONC-02 | hai approve cùng report đồng thời | Chỉ một closure thành công |
| CONC-03 | hai outcome submit đồng thời | Mỗi outcome/audit nhất quán, status cuối không sai |
| RESTORE-01 | restore backup trước migration | Khôi phục được |
| RESTORE-02 | restore backup sau migration test | Khôi phục được cả workflow |
| RLS-01 | chỉ một permissive SELECT policy có scope trên reports; không còn policy CI-only | Đạt |
| PRIV-07 | processor/coordinator chỉ xem hồ sơ và bản ghi đúng phạm vi | Đạt |
| PRIV-08 | intake chỉ xem hàng đợi tiếp nhận chưa phân công | Đạt |
| PRIV-09 | browser roles chỉ SELECT cột an toàn, không đọc lookup_secret_hash | Đạt |
| PRIV-10 | citizen INSERT theo cột whitelist; không tự đặt trạng thái hoặc UPDATE hồ sơ | Đạt |
| PRIV-11 | Thu hồi role processor/transfer_coordinator; case và child rows chỉ còn hiển thị trong đúng scope của role đang hoạt động; không còn role thì không đọc được dữ liệu riêng tư | Đạt theo từng role; không lộ task loại khác hoặc lịch sử sau thu hồi |




- Added `workflow_classify_legacy_report`: operator-only, reason required, only unresolved legacy `resolved`/`transferred` records, only non-terminal workflow targets (`checking`, `awaiting_assignment`, `in_progress`, `paused`), refuses rows with pre-existing workflow child records, preserves the legacy status and appends an audit event.
### Legacy report compatibility rule
- Existing received maps to workflow new; verifying maps to checking; processing maps to in_progress.
- Existing resolved and transferred remain workflow_status IS NULL; they are not silently treated as closed or actively transferred because the old record does not prove a two-step closure or a current agency-transfer record.
- Workflow assignment, task creation, transfer creation and deadline application reject unclassified legacy rows. The operator-only RPC workflow_classify_legacy_report records a reason and an audit event, and permits only checking, awaiting_assignment, in_progress or paused; it cannot classify an old report directly as closed or awaiting_agency. Existing workflow records require separate reconciliation.
- The original reports.status, report code, contact and lookup secret hash remain unchanged.

## 6. Cổng nghiệm thu trước khi xin duyệt migration

- [x] SQL RPC bổ sung đã được implement trong migration candidate.
- [x] Candidate tổng hợp chạy trong một transaction trên PostgreSQL 17 CI biệt lập.
- [x] 49 kiểm tra acceptance có nhãn đều pass.
- [x] Kiểm thử concurrency cho phân công, đóng hồ sơ, chuyển cơ quan và gửi outcome pass.
- [x] Backup trước/sau migration candidate và restore cả hai snapshot vào database riêng pass.
- [x] Supabase local stack integration trong CI pass; Data API xác nhận schema nội bộ không expose.
- [x] Supabase local Security/Performance Advisors: `No issues found`.
- [ ] Peer-review độc lập bởi một reviewer khác chưa được thực hiện; không tự coi CI và rà soát nội bộ là peer-review.
- [x] Migration candidate được giữ tại `docs/technical/report-workflow-v1.1-migration-candidate.sql`, KHÔNG nằm trong `supabase/migrations`; CI áp dụng trực tiếp candidate review-only lên Supabase local biệt lập, tránh tự động chạy trên project dùng chung.
- [ ] Xác minh Auth UUID của tài khoản điều hành và bootstrap vai trò theo phê duyệt riêng; chưa tự gán `system_admin`.
- [ ] Kết nối 7 phân hệ UI Preview với RPC thật, thay các thao tác ghi trạng thái legacy bằng RPC và kiểm thử end-to-end.
- [ ] Anh duyệt riêng bản migration cuối và thời điểm triển khai lên Supabase dùng chung.

### 6.1. Kết quả kiểm thử đã xác minh

Run `51318020104`, commit `0655ea67a7dff8da5d9d8335581b2a465f855be7`:
- Build/typecheck và Cloudflare Worker dry-run: success.
- PostgreSQL 17 migration test: success.
- Smoke test và 49-case acceptance: success; bổ sung kiểm tra reviewer không có lịch sử không được xem hồ sơ đã đóng.
- Concurrency tests: success.
- Backup/restore pre-workflow và post-workflow snapshots: success.
- Supabase local stack integration: success; candidate review-only được áp dụng trực tiếp trên local stack, gồm Data API isolation, smoke, 49-case acceptance, concurrency, backup/restore và Advisors.
- Advisors trả về `No issues found`.
- Preview deployment run `51318020109`: success. Có thay đổi giao diện cấu trúc quản trị ở chế độ xem trước; chưa tích hợp RPC hoặc thao tác ghi nghiệp vụ.

Đây là bằng chứng trên CI cô lập với dữ liệu fixture tổng hợp. Không phải kiểm thử ghi trên Supabase dùng chung, không dùng snapshot dữ liệu công dân thật và không chứng minh khả năng phục hồi Auth/Storage production đầy đủ.

### 6.2. Trạng thái implement và giới hạn còn lại

- [x] SQL RPC: phân loại hồ sơ legacy, phân công, gửi outcome, review, đóng, mở lại, chuyển cơ quan, task, deadline, public update, lookup whitelist, role management và hồ sơ liên quan.
- [x] Security hardening: SECURITY DEFINER nội bộ có search_path rỗng; public wrappers SECURITY INVOKER; ACL theo whitelist; schema nội bộ không expose qua Data API.
- [x] Nhật ký quản trị `workflow_admin_events` được bảo vệ append-only bằng trigger; kiểm thử không thể UPDATE/DELETE kể cả trong ngữ cảnh DB owner của fixture CI.
- [x] RLS riêng theo bảng; quan hệ hồ sơ chỉ đọc khi có quyền xem cả hai đầu.
- [x] Event payload giảm thiểu UUID của bảng con/nhân sự; actor_id vẫn giữ để bảo đảm quy trách nhiệm kiểm toán.
- [x] reports: thu hồi SELECT toàn bảng, chỉ cấp SELECT cột an toàn; không cho browser đọc lookup_secret_hash.
- [x] reports: thu hồi UPDATE trực tiếp; citizen INSERT chỉ theo cột whitelist và RLS buộc trạng thái ban đầu received/new.
- [x] Closure guard: không thể đóng hồ sơ khi còn task chưa completed/cancelled.
- [x] Deadline guard: không thể áp dụng thời hạn cho hồ sơ closed/rejected.
- [x] Task role guard: processor chỉ cập nhật processing task; transfer_coordinator chỉ cập nhật agency_followup task.
- [x] Legacy mapping: received → new; verifying → checking; processing → in_progress; resolved/transferred giữ NULL và cần operator phân loại có lý do/audit.
- [x] Lock order report-first cho task/transfer/public update; transfer draft không đổi trạng thái case; cancel khôi phục trạng thái trước chuyển.
- [x] Outcome không được gửi khi hồ sơ đang chờ cơ quan phản hồi; chỉ tiếp tục sau khi cơ quan responded hoặc transfer được hủy.
- [x] Related report: server-side code/secret generation, secret một lần, hash SHA-256, không sao chép contact/secret.
- [x] AUTH-11: task update kiểm tra role đúng với `processing`/`agency_followup`; STATE-12: không áp dụng deadline cho hồ sơ đã đóng.
- [x] PRIV-11: thu hồi role chặn quyền đọc hồ sơ và child tables ngoài phạm vi role còn hoạt động; kiểm tra processor/coordinator riêng và trường hợp không còn role. Đạt trên PostgreSQL và Supabase local CI run `51321931403` (attempt 4).
- [ ] Intake role hiện chỉ có quyền đọc hàng đợi new/checking/awaiting_assignment; chưa có RPC riêng để intake chuyển new → checking/awaiting_assignment. Giai đoạn một tài khoản operator hiện tại vẫn xử lý được; nếu tách nhân sự tiếp nhận sau này phải bổ sung RPC và test state transition.
- [x] Đã chuẩn bị script bootstrap một lần `supabase/operations/bootstrap_workflow_admin_v1_1.sql`; script chỉ nhận Auth UUID qua tham số, xác nhận `admin_members` có đúng một tài khoản, từ chối nếu đã có `system_admin`, và ghi ba sự kiện audit cho `system_admin` + `operator` + `reviewer`. CI Supabase local đã xác nhận cấp đủ 3 vai trò và 3 audit event trên dữ liệu giả lập cô lập.
- [ ] Chưa chạy bootstrap trên Supabase dùng chung. Chỉ thực hiện sau khi chủ dự án xác minh UUID Auth chính xác và phê duyệt cấp bộ quyền trên cho tài khoản duy nhất.
- [ ] Citizen submit hiện vẫn dùng direct INSERT tương thích luồng cũ; mã hồ sơ và secret được tạo ở client bằng crypto.getRandomValues (secret 24 bytes) rồi SHA-256. Cần xem xét RPC tạo hồ sơ server-side ở giai đoạn hardening tiếp theo; không phải lý do để expose hash.
- [x] Đã bỏ thao tác cập nhật trạng thái trực tiếp từ giao diện Preview; trạng thái hiện chỉ hiển thị. Trước khi dùng nghiệp vụ phải tích hợp RPC thay thế, kiểm tra quyền và chạy end-to-end.
- [ ] Chưa có kiểm thử end-to-end trên UI mới vì giao diện workflow hiện chỉ là cấu trúc xem trước, chưa kết nối RPC.

### 6.3. Rollback

File `docs/technical/report-workflow-rollback-v1.1.sql` là rollback không phá hủy: revert UI trước, revoke quyền gọi RPC workflow, giữ nguyên bảng và lịch sử để tránh mất audit. Không DROP bảng/cột workflow trong incident rollback.

### 6.4. Bảo vệ hồ sơ cũ

- Existing resolved/transferred không tự động trở thành closed hoặc awaiting_agency.
- `workflow_classify_legacy_report` chỉ cho operator, bắt buộc lý do và audit event; chỉ cho checking, awaiting_assignment, in_progress hoặc paused.
- Hồ sơ legacy có workflow record sẵn cần reconciliation riêng, không ghi đè lịch sử.

### 6.5. Trạng thái môi trường

- Supabase dùng chung: chưa thay đổi schema, dữ liệu, grants hoặc role.
- Production: không thay đổi.
- Preview: nhánh `dev/ninh-xa-so-next`; gồm migration candidate review-only, bootstrap script thủ công, tests, tài liệu, CI và giao diện cấu trúc quản trị xem trước. Chưa tích hợp RPC, chưa có thao tác workflow ghi dữ liệu.
- Preview deployment ở commit `7b9814b2637cb727f44cf0cbdea7d3d7837a8b22` (run `51325449690`): success; build compatibility của bản trước và bản hiện tại đều đạt, HTML/assets được xác minh.
- CI tại commit `7b9814b2637cb727f44cf0cbdea7d3d7837a8b22`, run `51325449659` attempt 1: Build/typecheck 11/11, PostgreSQL migration test 19/19, Supabase local integration 25/25 bước thành công. 49-case acceptance, concurrency, backup/restore và bootstrap đều đạt; Supabase Advisors báo `No issues found`. Cổng Supabase local được cấp riêng theo workflow run để tránh xung đột cổng 54322.
- Chưa có migration được phép chạy lên Supabase dùng chung; chưa có phê duyệt triển khai. Candidate vẫn nằm ngoài `supabase/migrations` để tránh tự động áp dụng.

### 6.6. Rà soát bảo mật độc lập bổ sung và giao diện Preview

- Đã đối chiếu trực tiếp schema/grants/RLS trên Supabase dùng chung bằng truy vấn chỉ đọc. `public.reports` bật RLS; SELECT policy chỉ cho thành viên `admin_members` xem hàng. Tuy nhiên role `authenticated` vẫn có table-level SELECT và column SELECT trên `lookup_secret_hash`; vì vậy quản trị viên hợp lệ có thể đọc hash. Đây là rủi ro thật ở schema hiện tại, dù frontend không select cột này.
- Candidate V1.1 đã có ACL hardening: revoke table-wide SELECT; chỉ grant các cột UI cần thiết cho authenticated; không grant SELECT trên `lookup_secret_hash`; giữ INSERT cột whitelist cho luồng gửi phản ánh và RPC tra cứu secret. Acceptance PRIV-09 xác nhận không có table-wide SELECT và không role trình duyệt nào đọc được hash; kiểm tra an toàn cột UI vẫn có quyền.
- Rà soát tĩnh 32 hàm SECURITY DEFINER trong candidate: tất cả có `SET search_path = ''`; đều có lệnh revoke quyền mặc định khỏi PUBLIC/anon/authenticated trước khi cấp quyền cần thiết. Đây là kiểm tra tĩnh bổ sung, không thay thế peer-review độc lập.
- Supabase local integration run `51325449659` trên commit `7b9814b2637cb727f44cf0cbdea7d3d7837a8b22`: hoàn tất thành công 25/25 bước; migration candidate review-only được áp dụng trên stack cô lập, Data API isolation, 49-case acceptance, concurrency, backup/restore, bootstrap và Advisors đều đạt; Advisors trả `No issues found`.
- Giao diện Preview mới giữ nguyên đúng 3 tab cấp cao `Hộp thư phản ánh`, `Quản trị bảng tin`, `Kênh liên hệ`; trong Hộp thư có 2 nhóm điều hướng: Điều hành nghiệp vụ (5 mục) và Quản trị hệ thống (3 mục). Màn hình Tổng quan dùng dữ liệu `reports` hiện có, chỉ tính tối đa 200 hồ sơ mới nhất và hiển thị rõ giới hạn; Hộp thư dùng danh sách hiện tại. Phân công, chuyển cơ quan, nhật ký, nhân sự, báo cáo và danh mục vẫn là màn hình xem trước/disabled, không gọi RPC, không ghi dữ liệu và không suy diễn trạng thái workflow. Nút đăng xuất luôn có ở sidebar.
- Các lỗi TypeScript/JSX phát sinh trong lần tích hợp đầu đã được sửa. Build/typecheck, Cloudflare Worker dry-run, build compatibility bundle, deploy Preview và xác minh HTML/assets đều pass ở run mới nhất. Chưa có kiểm thử end-to-end trên trình duyệt/thiết bị thật; cần người dùng duyệt trực quan và kiểm tra responsive.
- Supabase dùng chung và Production vẫn chưa bị thay đổi. Việc xử lý ACL live cần migration đã được chủ dự án phê duyệt; không tự ý chạy GRANT/REVOKE trên project dùng chung.

# NINH XÁ SỐ — Đặc tả hoàn thiện RPC và kiểm thử V1.1

## Kết quả CI mới nhất — 23/12/2026, 10:46 UTC

Run `51312547325`, commit `a6bc7b20d998d8004fc6f887d4da2806459ef34c`: cả ba job đều thành công:
- Build/typecheck/Cloudflare dry-run: success.
- PostgreSQL migration test: success; 45-case acceptance, concurrency và backup/restore hai snapshot đều success.
- Supabase local integration: success; CLI v3, migration, smoke, Data API isolation, 45-case acceptance, concurrency, backup/restore và Security/Performance Advisors đều hoàn tất. Advisors trả về `No issues found`.
- Preview deployment: success ở run `51312547234`. Đây là deployment nhánh Preview; chưa có thay đổi giao diện workflow.

Các hardening mới đã được kiểm thử:
- Thu hồi quyền SELECT toàn bảng và chỉ cấp SELECT cho các cột nghiệp vụ an toàn; browser roles không đọc được `lookup_secret_hash`.
- Thu hồi UPDATE trực tiếp; mọi thay đổi trạng thái hồ sơ phải đi qua RPC có audit.
- Citizen INSERT chỉ được cấp quyền theo cột cần thiết; RLS buộc trạng thái ban đầu `received/new`, không cho client tự đặt ID/trạng thái hệ thống.
- RESTORE-02 xác minh quyền theo cột thay vì đòi SELECT toàn bảng.

Tất cả kiểm thử trên chạy trong PostgreSQL/Supabase local cô lập của CI. Không có migration hoặc ghi dữ liệu lên Supabase dùng chung, không thay đổi Production hay dữ liệu công dân thật.

Rà soát quyền tra cứu công dân:
- Combined migration candidate cấp `EXECUTE` cho `anon` trên hàm nội bộ tra cứu có secret gate và public wrapper; smoke test xác nhận secret đúng trả nội dung đã publish, secret sai không trả nội dung.
- File supplementary SQL độc lập từng lệch grant; đã đồng bộ để phản ánh đúng quyền tối thiểu của hàm tra cứu, không cấp quyền đọc bảng.
- Không thay đổi quyền hay schema trên Supabase dùng chung.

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
- `report_assignments`: operator hoặc đúng người được giao.
- `report_tasks`: operator, người được giao task hoặc người tạo task.
- `report_transfers`: operator hoặc đúng điều phối viên của lần chuyển.
- `report_outcomes`: operator, người nộp kết quả hoặc reviewer có quyền xem hồ sơ.
- `report_reviews`: operator, reviewer ghi nhận quyết định hoặc người nộp outcome tương ứng.
- `report_closures`: operator, người yêu cầu/duyệt đóng hoặc reviewer có quyền xem hồ sơ.
- `report_deadlines`: operator hoặc processor đang được giao hồ sơ.
- `report_events`: operator, actor của event trong phạm vi hồ sơ hoặc reviewer có quyền xem hồ sơ.
- `report_relations`: chỉ đọc quan hệ khi người dùng có quyền xem cả hai hồ sơ.
- `report_public_updates`: operator, tác giả, processor đang được giao hoặc reviewer có quyền xem hồ sơ.
- `user_roles`: người dùng chỉ xem vai trò của mình; system_admin xem danh sách.
- `workflow_settings` và `workflow_admin_events`: system_admin.

Vai trò intake đã được giới hạn ở trạng thái `new`, `checking`, `awaiting_assignment`; không còn mặc nhiên đọc toàn bộ hồ sơ. System_admin không tự động được cấp quyền đọc hồ sơ công dân. Quyền operator hiện tại vẫn bao quát nghiệp vụ, phù hợp quyết định một tài khoản điều hành của anh.

### Kiểm thử mới và trạng thái

- Acceptance nền: 38 kiểm tra.
- Bổ sung: PRIV-06, AUDIT-04, RLS-01, PRIV-07 (processor/coordinator), PRIV-08 (intake), PRIV-09 (safe report columns), PRIV-10 (column-level citizen INSERT và chặn UPDATE trực tiếp).
- Tổng hiện tại: 45 kiểm tra có nhãn; tất cả đều đạt trên run `51312547325`.

Các lỗi trước đây đã được xử lý:
- PRIV-08: fixture intake dùng ID riêng, tránh va chạm hồ sơ có sẵn.
- RESTORE-02: kiểm tra đúng quyền SELECT theo cột sau khi thu hồi SELECT toàn bảng, không còn kỳ vọng quyền cũ.
- Migration candidate và các bản SQL tham chiếu đã được phục hồi về cấu trúc sạch; không còn đoạn SQL lặp hoặc policy bị cắt dở.
- Supabase local Advisors: `No issues found`; không còn 6 cảnh báo do policy CI-only bị sót.

### Giới hạn môi trường

- Không chạy migration trên Supabase dùng chung.
- Không thay đổi Production hoặc dữ liệu thật.
- Không tạo Supabase branch trả phí.
- Chưa tích hợp UI workflow.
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

## 5. Bộ kiểm thử chấp nhận mở rộng (38 tình huống gốc + 2 kiểm tra bảo mật bổ sung)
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




- Added `workflow_classify_legacy_report`: operator-only, reason required, only unresolved legacy `resolved`/`transferred` records, only non-terminal workflow targets (`checking`, `awaiting_assignment`, `in_progress`, `paused`), refuses rows with pre-existing workflow child records, preserves the legacy status and appends an audit event.
### Legacy report compatibility rule
- Existing received maps to workflow new; verifying maps to checking; processing maps to in_progress.
- Existing resolved and transferred remain workflow_status IS NULL; they are not silently treated as closed or actively transferred because the old record does not prove a two-step closure or a current agency-transfer record.
- Workflow assignment, task creation, transfer creation and deadline application reject unclassified legacy rows. The operator-only RPC workflow_classify_legacy_report records a reason and an audit event, and permits only checking, awaiting_assignment, in_progress or paused; it cannot classify an old report directly as closed or awaiting_agency. Existing workflow records require separate reconciliation.
- The original reports.status, report code, contact and lookup secret hash remain unchanged.

## 6. Cổng nghiệm thu trước khi xin duyệt migration

- [x] SQL RPC bổ sung đã được implement trong candidate; vẫn cần peer-review độc lập.
- [x] Candidate tổng hợp chạy trong một transaction trên PostgreSQL 17 CI biệt lập.
- [x] Toàn bộ ma trận acceptance 38 tình huống pass tại commit e9ac6bd48923473881c3f107d6f8093f4e1f58e4.
- [x] Backup trước/sau migration candidate và restore cả hai snapshot vào database riêng trong CI pass.
- [ ] Chạy candidate trên Supabase branch/project biệt lập và snapshot dữ liệu đã ẩn danh.
- [ ] Supabase Security/Performance Advisors trên môi trường biệt lập; xử lý từng finding.
- [ ] Peer-review function owner, internal SECURITY DEFINER, public invoker wrappers, search_path, grants, exposed schemas, RLS, triggers và lock order.
- [ ] Xác minh Auth UUID tài khoản điều hành; chưa gán role khi chưa được phê duyệt.
- [ ] Tích hợp RPC vào UI Preview và kiểm thử end-to-end.
- [ ] A duyệt riêng bản migration cuối và thời điểm triển khai Supabase dùng chung.

### 6.1. Kết quả kiểm thử đã xác minh

Commit `e9ac6bd48923473881c3f107d6f8093f4e1f58e4`:
- Build/typecheck và dependency audit: success.
- Áp dụng candidate tổng hợp một transaction trên PostgreSQL 17 CI: success.
- Smoke tests và ma trận acceptance 38 tình huống: success.
- Concurrency tests: success cho phân công, đóng hồ sơ, dispatch chuyển cơ quan và gửi outcome đồng thời.
- Restore tests: backup trước workflow và sau workflow được restore vào hai database riêng; xác minh legacy fields, workflow schema và audit history: success.
- Đây là PostgreSQL CI tương thích Supabase tối thiểu, không phải Supabase project biệt lập hoàn chỉnh; không thay thế Supabase Advisors hoặc kiểm thử trên snapshot ẩn danh.

### 6.2. Trạng thái implement

- [x] SQL bổ sung: role management sau bootstrap, task, deadline policy, public update, lookup whitelist, related report và legacy classification.
- [x] SECURITY-01/02: kiểm tra ACL PUBLIC và tách quyền system_admin/operator.
- [x] Legacy mapping: received → new; verifying → checking; processing → in_progress; resolved/transferred giữ NULL và cần operator phân loại có lý do/audit.
- [x] Null-state fail-closed: assignment, task, transfer, deadline và các hành động trạng thái từ chối hồ sơ legacy chưa phân loại.
- [x] Lock order report-first cho task/transfer/public update; transfer draft không đổi trạng thái case; cancel khôi phục trạng thái trước chuyển.
- [x] Outcome không được gửi khi hồ sơ đang chờ cơ quan phản hồi; chỉ tiếp tục sau khi cơ quan responded hoặc transfer được hủy.
- [x] Related report: server-side code/secret generation, secret một lần, hash SHA-256, không sao chép contact/secret.
- [x] Test matrix 38 tình huống gốc và backup/restore CI pass tại commit đã nêu; PRIV-06/AUDIT-04 là hai kiểm tra bổ sung, chưa xác nhận restore mới.
- [ ] PRIV-06 bổ sung đã được thêm vào acceptance SQL; chờ chạy CI/Supabase biệt lập để xác nhận.
- [ ] AUDIT-04 đã được thêm để kiểm tra payload event không lặp UUID bảng con/nhân sự; chờ chạy CI để xác nhận.
- [ ] Supabase local-stack Advisors/integration CI và peer-review độc lập đang được bổ sung; chưa có kết quả pass.
- [ ] PRIV-06 chống rò rỉ metadata quan hệ hai hồ sơ qua audit event: đã sửa candidate và thêm test; chưa có kết quả chạy.
- [ ] AUDIT-04 giảm thiểu UUID nội bộ trong payload event: đã sửa candidate và thêm test; chưa có kết quả chạy.
- [ ] UI workflow chưa tích hợp; không có app source/UI changes trong các commit hiện tại.
- [ ] Chưa tạo file migration trong supabase/migrations bằng Supabase CLI; candidate đang ở docs/technical/report-workflow-v1.1-migration-candidate.sql.

### 6.3. Rollback

File `docs/technical/report-workflow-rollback-v1.1.sql` là rollback không phá hủy: revert UI trước, revoke quyền gọi RPC workflow, giữ nguyên bảng và lịch sử để tránh mất audit. Không DROP bảng/cột workflow trong incident rollback.

### 6.4. Bảo vệ hồ sơ cũ

- Existing resolved/transferred không tự động trở thành closed hoặc awaiting_agency.
- workflow_classify_legacy_report chỉ cho operator, bắt buộc lý do và audit event; chỉ cho checking, awaiting_assignment, in_progress hoặc paused.
- Hồ sơ legacy có workflow record sẵn cần reconciliation riêng, không ghi đè lịch sử.

### 6.5. Trạng thái môi trường

- Supabase dùng chung: chưa thay đổi schema, dữ liệu hoặc role.
- Production: không thay đổi.
- Preview: các commit hiện tại chỉ cập nhật SQL candidate, tests, tài liệu và CI workflow; không sửa giao diện hay app source.
- Build và database CI đã pass tại commit nêu trên; deployment Preview ở commit mới nhất vẫn cần xác nhận riêng.

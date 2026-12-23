# NINH XÁ SỐ — Hồ sơ migration quy trình phản ánh V1.1

> **Trạng thái:** Candidate SQL đã được kiểm thử CI PostgreSQL 17; vẫn là bản review-only, chưa phải migration được phép chạy trên Supabase dùng chung.
> **Phạm vi:** Bổ sung workflow backend; không thay đổi giao diện ứng dụng, không gán role người dùng, không chạy trên Supabase.
> **Preview branch:** dev/ninh-xa-so-next
> **Commit kiểm thử đầy đủ:** e9ac6bd48923473881c3f107d6f8093f4e1f58e4
> **Supabase project hiện hữu:** utmjwnkdtptqdnndqkpj — chỉ được kiểm tra đọc; Preview và Production cùng dùng project này.

## 1. Hiện trạng đã xác minh

- Bảng hiện hữu: public.reports, public.admin_members, public.public_announcements, public.contact_hub_content.
- reports.status hiện dùng các giá trị legacy: received, verifying, processing, resolved, transferred.
- Cơ chế admin_members hiện là quyền quản trị chung; chưa có ma trận vai trò nghiệp vụ.
- Chưa có bảng workflow trong Supabase dùng chung; các bảng mới chỉ nằm trong SQL candidate và CI.
- Không có role nghiệp vụ nào được gán trên Supabase dùng chung trong quá trình này.

## 2. Cách bảo toàn dữ liệu legacy

Migration candidate bổ sung workflow_status riêng và không sửa reports.status, report_code, contact, lookup_secret_hash hoặc report id.

| Trạng thái cũ | workflow_status sau migration | Lý do |
|---|---|---|
| received | new | Tương đương rõ ràng |
| verifying | checking | Tương đương rõ ràng |
| processing | in_progress | Tương đương rõ ràng |
| resolved | NULL | Chưa có bằng chứng đã qua hai cấp thẩm định/đóng |
| transferred | NULL | Chưa có bản ghi cơ quan nhận, người theo dõi và tiến trình chuyển tương ứng |

Hồ sơ resolved/transferred không được tự động coi là closed hoặc awaiting_agency. Workflow assignment, task, transfer và deadline đều từ chối thao tác khi workflow_status còn NULL.

RPC workflow_classify_legacy_report cho phép operator phân loại thủ công hồ sơ legacy chưa có workflow record, bắt buộc lý do và audit event. Chỉ cho phép các đích checking, awaiting_assignment, in_progress hoặc paused; không cho phép phân loại thẳng sang closed hay awaiting_agency. Nếu hồ sơ đã có workflow record, cần reconciliation riêng.

## 3. Cấu trúc và RPC

Candidate bổ sung user_roles, role_permissions, workflow_settings, report_assignments, report_tasks, report_transfers, report_outcomes, report_reviews, report_closures, report_deadlines, deadline_policies, report_events, report_relations, report_public_updates và workflow_admin_events.

Các RPC bao gồm:
- Quản lý vai trò sau bootstrap system_admin; không tự tạo system_admin và không tự gán role.
- Phân công, gửi kết quả, thẩm định, phê duyệt đóng, mở lại và phân loại hồ sơ legacy.
- Tạo/cập nhật task, deadline, chuyển cơ quan và public updates.
- Tạo hồ sơ liên quan với report_code và lookup secret sinh ở server; secret chỉ trả một lần, lưu SHA-256, không sao chép contact/secret hồ sơ nguồn.
- Public lookup chỉ trả whitelist report_code, public_status, content, published_at.

Các RPC đặc quyền trong public dùng SECURITY DEFINER có chủ đích; search_path được cố định rỗng, kiểm tra auth.uid()/role hoặc secret, revoke EXECUTE khỏi PUBLIC và anon, chỉ grant tối thiểu cho authenticated hoặc anon đối với public lookup. Đây là điểm cần peer-review độc lập trước khi triển khai.

## 4. Candidate và kiểm thử

- File tổng hợp một transaction: docs/technical/report-workflow-v1.1-migration-candidate.sql.
- SQL nguồn: docs/technical/report-workflow-sql-rls-rpc-draft-v1.1.md và docs/technical/report-workflow-supplementary-rpcs-v1.1.sql.
- Bộ kiểm thử 38 tình huống: supabase/tests/report_workflow_v1_1_smoke.sql, supabase/tests/report_workflow_v1_1_acceptance.sql, supabase/tests/report_workflow_v1_1_concurrency.sh và supabase/tests/report_workflow_v1_1_restore.sh.
- Rollback không phá hủy: docs/technical/report-workflow-rollback-v1.1.sql.

CI PostgreSQL 17 đã:
1. Áp dụng MVP schema và migration hiện hữu.
2. Seed sentinel legacy trước workflow migration.
3. Tạo backup trước migration.
4. Áp dụng candidate tổng hợp trong một transaction.
5. Chạy smoke tests và toàn bộ ma trận acceptance 38 tình huống.
6. Chạy concurrency tests cho phân công, phê duyệt đóng, gửi chuyển cơ quan và gửi kết quả.
7. Tạo backup sau migration và restore cả hai snapshot vào database riêng.
8. Build/typecheck thành công.

Kết quả ở commit e9ac6bd48923473881c3f107d6f8093f4e1f58e4: database-migration-test success; build/typecheck success. Đây là PostgreSQL CI tương thích Supabase tối thiểu, không phải một Supabase project biệt lập hoàn chỉnh.

## 5. Kế hoạch rollback

Rollback ứng dụng theo hai bước:
1. Revert giao diện về bản tương thích trước workflow.
2. Chạy docs/technical/report-workflow-rollback-v1.1.sql để revoke EXECUTE trên các RPC workflow mới.

Rollback cố ý giữ nguyên bảng, cột, event, assignment, deadline và lịch sử workflow; không DROP dữ liệu. Nếu cần khôi phục schema/data sau sự cố, phải dùng backup đã xác minh và có kế hoạch phục hồi riêng. Không chạy rollback trên Supabase dùng chung nếu chưa có phê duyệt.

## 6. Các cổng còn thiếu trước khi chạy Supabase thật

- [ ] Peer-review độc lập toàn bộ SECURITY DEFINER, RLS, grants, trigger, lock order và error disclosure.
- [ ] Có Supabase branch/project biệt lập tương đương để chạy candidate và Supabase Security/Performance Advisors.
- [ ] Kiểm thử restore trên Supabase branch/project biệt lập, không chỉ PostgreSQL CI.
- [ ] Xác minh Auth UUID của tài khoản điều hành và phê duyệt role riêng; hiện chưa gán operator/reviewer/system_admin trên Supabase.
- [ ] Chốt quy trình vận hành hồ sơ legacy resolved/transferred và giao diện phân loại.
- [ ] Sinh migration file trong repo bằng Supabase CLI sau khi candidate được duyệt; file hiện vẫn nằm trong docs, không nằm trong supabase/migrations.
- [ ] Tích hợp RPC vào giao diện Preview, kiểm thử luồng UI và trình a duyệt.
- [ ] Có phê duyệt riêng bằng văn bản trước mọi thay đổi trên Supabase dùng chung.

## 7. Những gì chưa làm

- Chưa chạy migration lên Supabase dùng chung.
- Chưa ghi dữ liệu, thay đổi schema hoặc gán role trên Supabase dùng chung.
- Chưa thay đổi mã nguồn giao diện/ứng dụng; các thay đổi hiện tại là SQL candidate, test harness, tài liệu và CI workflow.
- Chưa thay đổi Production.
- Chưa xác nhận deployment Preview ở commit mới nhất; build và CI database tests đã pass.

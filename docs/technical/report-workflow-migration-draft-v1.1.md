# NINH XÁ SỐ — Hồ sơ migration quy trình phản ánh V1.1 (bản duyệt)

> **Trạng thái:** Bản dự thảo để rà soát. Không phải migration có thể chạy trực tiếp.  
> **Phạm vi:** Chỉ bổ sung cấu trúc; không đổi giao diện, không cập nhật dữ liệu hồ sơ cũ, không cấp quyền người dùng, không chạy trên Supabase.  
> **Cơ sở kiểm tra:** Preview branch `dev/ninh-xa-so-next`, commit `15cb2481e3bb98ce183c779ec6136f365748d111`; Supabase project `utmjwnkdtptqdnndqkpj` được kiểm tra chỉ đọc.

## 1. Hiện trạng đã xác minh

- Supabase ghi nhận 3 migration: `20261222001329_report_lookup_images_announcements`, `20261223045115_create_contact_hub_content`, `20261223045244_tighten_contact_hub_table_grants`.
- Bảng nghiệp vụ hiện có: `reports`, `admin_members`, `public_announcements`, `contact_hub_content`.
- `reports.status` hiện chỉ chấp nhận `received`, `verifying`, `processing`, `resolved`, `transferred`.
- Có 2 hồ sơ hiện mang trạng thái `transferred`; không có hồ sơ nào được tự động coi là đã đóng.
- `admin_members` hiện là cơ chế nhận diện quản trị viên chung; chưa có RBAC theo vai trò nghiệp vụ.
- Các bảng mới phải bật RLS. Hiện chưa có dữ liệu gán vai trò nghiệp vụ cho người dùng.

## 2. Nguyên tắc migration

1. Giữ nguyên `reports.id`, `report_code`, `lookup_secret_hash`, nội dung và trạng thái hiện có.
2. Thêm cột `workflow_status` riêng, nullable đối với hồ sơ cũ. Hồ sơ mới được gán `new` khi insert. Không backfill trạng thái cũ.
3. Không tự động quy đổi `resolved` hoặc `transferred` sang `closed`.
4. Không tự động gán tất cả `admin_members` thành `operator` hay vai trò có quyền cao. Bảng `user_roles` ban đầu để trống; chỉ gán sau khi có danh sách người và vai trò được duyệt.
5. Giai đoạn đầu: tạo bảng, constraint, index, bật RLS và thu hồi quyền truy cập trực tiếp. Chưa cấp quyền Data API cho `anon`/ `authenticated`. Giai đoạn kế tiếp mới thêm RPC/policy theo ma trận quyền đã duyệt.
6. Không dùng `SECURITY DEFINER` công khai trong `public`. Hàm đặc quyền (nếu thật sự cần) phải đặt trong `ninh_xa_internal`, cố định `search_path`, kiểm tra `auth.uid()`, thu hồi EXECUTE mặc định và chỉ cấp quyền tối thiểu.
7. Các thao tác thay đổi trạng thái, phân công, phê duyệt và ghi nhật ký phải nằm trong cùng transaction; lỗi ghi nhật ký phải làm rollback thao tác nghiệp vụ.

## 3. SQL cấu trúc dự kiến — CHỈ ĐỂ REVIEW

Đoạn dưới là bản phác thảo cấu trúc. Trước khi biến thành migration chính thức, cần rà soát lại constraint, khóa ngoại, policy/RPC và chạy thử trên database biệt lập. Không chạy đoạn này trên project đang dùng chung.

```sql
-- A. Trạng thái quy trình mới, tách khỏi cột status cũ để tương thích ứng dụng hiện tại.
alter table public.reports
  add column workflow_status text;

alter table public.reports
  add constraint reports_workflow_status_check
  check (
    workflow_status is null or workflow_status in (
      'new', 'checking', 'awaiting_assignment', 'in_progress',
      'awaiting_citizen', 'awaiting_agency', 'awaiting_review',
      'awaiting_closure', 'closed', 'paused', 'rejected'
    )
  );

create or replace function ninh_xa_internal.set_initial_report_workflow_status()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.workflow_status is null then
    new.workflow_status := 'new';
  end if;
  return new;
end;
$$;

create trigger reports_set_initial_workflow_status
before insert on public.reports
for each row execute function ninh_xa_internal.set_initial_report_workflow_status();

-- B. RBAC. Không tự động thêm user_roles cho admin_members.
create table public.user_roles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  role_key text not null check (role_key in (
    'system_admin', 'operator', 'intake', 'processor',
    'transfer_coordinator', 'reviewer'
  )),
  is_active boolean not null default true,
  assigned_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (user_id, role_key)
);

create table public.role_permissions (
  role_key text not null check (role_key in (
    'system_admin', 'operator', 'intake', 'processor',
    'transfer_coordinator', 'reviewer'
  )),
  permission_key text not null,
  primary key (role_key, permission_key)
);

-- C. Phân công và nhiệm vụ.
create table public.report_assignments (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  assigned_by uuid not null references auth.users(id) on delete restrict,
  assignee_id uuid not null references auth.users(id) on delete restrict,
  is_primary boolean not null default true,
  is_active boolean not null default true,
  assignment_note text,
  assigned_at timestamptz not null default now(),
  ended_at timestamptz
);

create table public.report_tasks (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  assignment_id uuid references public.report_assignments(id) on delete restrict,
  title text not null check (char_length(btrim(title)) between 3 and 180),
  description text,
  assignee_id uuid not null references auth.users(id) on delete restrict,
  created_by uuid not null references auth.users(id) on delete restrict,
  status text not null default 'open'
    check (status in ('open', 'in_progress', 'blocked', 'completed', 'cancelled')),
  due_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now()
);

-- D. Chuyển cơ quan và kết quả xử lý.
create table public.report_transfers (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  coordinator_id uuid not null references auth.users(id) on delete restrict,
  agency_name text not null check (char_length(btrim(agency_name)) between 2 and 240),
  transfer_reference text,
  sent_at timestamptz,
  acknowledged_at timestamptz,
  expected_response_at timestamptz,
  response_received_at timestamptz,
  status text not null default 'draft'
    check (status in ('draft', 'sent', 'acknowledged', 'responded', 'overdue', 'cancelled')),
  response_summary text,
  created_at timestamptz not null default now()
);

create table public.report_outcomes (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  submitted_by uuid not null references auth.users(id) on delete restrict,
  outcome_text text not null check (char_length(btrim(outcome_text)) between 3 and 10000),
  evidence_note text,
  created_at timestamptz not null default now()
);

-- E. Thẩm định và đóng hồ sơ hai cấp.
create table public.report_reviews (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  reviewer_id uuid not null references auth.users(id) on delete restrict,
  decision text not null check (decision in ('approved', 'returned')),
  review_note text,
  reviewed_at timestamptz not null default now()
);

create table public.report_closures (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid references auth.users(id) on delete restrict,
  closure_reason text not null check (char_length(btrim(closure_reason)) between 3 and 5000),
  status text not null default 'pending_review'
    check (status in ('pending_review', 'returned', 'pending_approval', 'approved', 'cancelled')),
  requested_at timestamptz not null default now(),
  approved_at timestamptz
);

-- F. Hạn xử lý: chính sách hệ thống và hạn áp dụng từng hồ sơ tách biệt.
create table public.deadline_policies (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 3 and 180),
  category text,
  duration_hours integer not null check (duration_hours between 1 and 8760),
  is_active boolean not null default true,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table public.report_deadlines (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  policy_id uuid references public.deadline_policies(id) on delete set null,
  applied_by uuid not null references auth.users(id) on delete restrict,
  due_at timestamptz not null,
  reason text,
  created_at timestamptz not null default now()
);

-- G. Nhật ký, quan hệ hồ sơ và cập nhật công khai.
create table public.report_events (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  actor_id uuid references auth.users(id) on delete set null,
  event_type text not null,
  from_status text,
  to_status text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table public.report_relations (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  related_report_id uuid not null references public.reports(id) on delete restrict,
  relation_type text not null check (relation_type in ('reopened_from', 'related_to', 'duplicate_of')),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  check (report_id <> related_report_id),
  unique (report_id, related_report_id, relation_type)
);

create table public.report_public_updates (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  author_id uuid not null references auth.users(id) on delete restrict,
  content text not null check (char_length(btrim(content)) between 3 and 5000),
  is_published boolean not null default false,
  published_at timestamptz,
  created_at timestamptz not null default now()
);

-- H. Index cơ bản cho tra cứu theo hồ sơ, người phụ trách và thời hạn.
create index report_assignments_report_active_idx
  on public.report_assignments(report_id, is_active);
create index report_assignments_assignee_active_idx
  on public.report_assignments(assignee_id, is_active);
create index report_tasks_report_status_idx
  on public.report_tasks(report_id, status);
create index report_tasks_assignee_due_idx
  on public.report_tasks(assignee_id, due_at);
create index report_transfers_report_status_idx
  on public.report_transfers(report_id, status);
create index report_deadlines_report_due_idx
  on public.report_deadlines(report_id, due_at desc);
create index report_events_report_created_idx
  on public.report_events(report_id, created_at desc);
create index report_relations_related_idx
  on public.report_relations(related_report_id);
create index report_public_updates_report_published_idx
  on public.report_public_updates(report_id, published_at desc)
  where is_published = true;

-- I. Bật RLS và đóng toàn bộ quyền truy cập trực tiếp ở giai đoạn cấu trúc.
alter table public.user_roles enable row level security;
alter table public.role_permissions enable row level security;
alter table public.report_assignments enable row level security;
alter table public.report_tasks enable row level security;
alter table public.report_transfers enable row level security;
alter table public.report_outcomes enable row level security;
alter table public.report_reviews enable row level security;
alter table public.report_closures enable row level security;
alter table public.deadline_policies enable row level security;
alter table public.report_deadlines enable row level security;
alter table public.report_events enable row level security;
alter table public.report_relations enable row level security;
alter table public.report_public_updates enable row level security;

revoke all on public.user_roles, public.role_permissions,
  public.report_assignments, public.report_tasks, public.report_transfers,
  public.report_outcomes, public.report_reviews, public.report_closures,
  public.deadline_policies, public.report_deadlines, public.report_events,
  public.report_relations, public.report_public_updates
from public, anon, authenticated;
```

**Lưu ý:** Đây chưa phải SQL cuối cùng. Trước khi chạy cần bổ sung policy/RPC và rà soát kỹ trigger, quyền thực thi, tính nguyên tử, chống tự phê duyệt và quyền xem theo phạm vi hồ sơ. Đặc biệt, không được mở quyền trực tiếp chỉ vì đã bật RLS.

## 4. Quy tắc quyền phải được hiện thực ở tầng database

- Chỉ `operator` mới có quyền phân công người xử lý và đầu mối theo dõi chuyển cơ quan.
- `reviewer` được thẩm định, không được tự cấp quyền phê duyệt đóng hồ sơ.
- `operator` phê duyệt đóng hồ sơ sau khi có kết quả thẩm định đạt yêu cầu.
- Giai đoạn hiện tại dùng **một tài khoản điều hành duy nhất**. Tài khoản này do người điều hành chính quản lý và được phép thực hiện cả thẩm định lẫn phê duyệt đóng hồ sơ. Hai bước vẫn là hai hành động nghiệp vụ riêng, phải lưu người thực hiện, thời điểm, quyết định và ghi chú độc lập.
- Không áp dụng quy tắc chặn cùng một tài khoản thực hiện review và approve ở giai đoạn hiện tại. Thiết kế vẫn phải cho phép chuyển sang bắt buộc hai tài khoản khác nhau khi tổ chức có thêm nhân sự; khi đó thay đổi bằng cấu hình/chính sách quyền, không thiết kế lại toàn bộ dữ liệu.
- `system_admin` quản trị cấu hình và phân quyền; không mặc nhiên được xem là người có thẩm quyền nghiệp vụ.
- Nhật ký nội bộ không được trả về API tra cứu công dân. Công dân chỉ xem dữ liệu từ `report_public_updates` đã công bố.
- Thay đổi `deadline_policies` không được tự động thay đổi các hạn đã áp dụng trong `report_deadlines`.
- Đóng/mở lại hồ sơ phải ghi sự kiện và quan hệ hồ sơ; không xóa lịch sử cũ.

## 5. Ma trận quyền nghiệp vụ định hướng

Ma trận dưới đây là cơ sở thiết kế, không có nghĩa là quyền đã được cấp trong hệ thống. Một tài khoản có thể mang nhiều vai trò. Ở giai đoạn hiện tại, tài khoản điều hành chính được cấu hình các quyền cần thiết để điều hành, thẩm định và phê duyệt; việc gán quyền thật chỉ thực hiện sau khi có phê duyệt riêng.

| Hành động | system_admin | operator | intake | processor | transfer_coordinator | reviewer |
|---|---:|---:|---:|---:|---:|---:|
| Quản lý vai trò và cấu hình | Có | Không | Không | Không | Không | Không |
| Xem tổng quan điều hành | Có giới hạn kỹ thuật | Có | Theo phân công | Theo phân công | Theo phân công | Theo phạm vi thẩm định |
| Tiếp nhận, kiểm tra thông tin ban đầu | Không mặc nhiên | Có | Có | Không | Không | Không |
| Phân công người xử lý | Không mặc nhiên | Có | Không | Không | Không | Không |
| Ghi nhận tiến độ/kết quả xử lý | Không mặc nhiên | Có | Không | Có | Theo nhiệm vụ chuyển cơ quan | Không |
| Giao đầu mối theo dõi chuyển cơ quan | Không mặc nhiên | Có | Không | Không | Không | Không |
| Cập nhật tiến độ chuyển cơ quan | Không mặc nhiên | Có | Không | Không | Có | Không |
| Thẩm định kết quả | Không mặc nhiên | Có nếu đồng thời có quyền reviewer | Không | Không | Không | Có |
| Phê duyệt đóng hồ sơ | Không mặc nhiên | Có | Không | Không | Không | Không |
| Áp dụng hạn cho hồ sơ | Không mặc nhiên | Có | Không | Không | Không | Không |
| Thiết lập khung hạn mặc định | Có | Không | Không | Không | Không | Không |
| Công bố cập nhật cho công dân | Không mặc nhiên | Có | Không | Không | Không | Không |
| Xem nhật ký nội bộ | Theo nhiệm vụ quản trị, có kiểm soát | Có | Theo phạm vi | Theo hồ sơ được giao | Theo hồ sơ được giao | Theo hồ sơ thẩm định |

**Nguyên tắc triển khai quyền:** `system_admin` là quyền quản trị kỹ thuật/cấu hình, không tự động đồng nghĩa với thẩm quyền nghiệp vụ. `operator` là vai trò điều hành và phê duyệt đóng hồ sơ. Tài khoản hiện tại có thể đồng thời mang `operator` và `reviewer` để thực hiện đủ hai bước. Các vai trò còn lại được cấp khi có nhân sự và phân công thực tế. Không gán quyền chỉ dựa trên việc tài khoản đang có trong `admin_members`.

## 6. Kế hoạch kiểm thử chấp nhận

| Nhóm | Kiểm thử | Kết quả bắt buộc |
|---|---|---|
| Tương thích | Đọc hồ sơ cũ trước migration | ID, mã, nội dung, hash và trạng thái không đổi |
| Tương thích | Hồ sơ cũ `resolved` | Không tự chuyển thành `closed` |
| Tương thích | Hồ sơ cũ `transferred` | Không tự chuyển thành `closed`; đưa vào danh sách rà soát thủ công |
| Tiếp nhận | Tạo hồ sơ mới | `workflow_status = new`, cột status cũ vẫn tương thích |
| Tiếp nhận | Công dân gửi dữ liệu vượt giới hạn | Bị từ chối bởi constraint/policy |
| RBAC | Người không có vai trò nghiệp vụ gọi API nội bộ | Bị từ chối |
| RBAC | Intake thử phân công | Bị từ chối |
| RBAC | Processor thử tự phân công | Bị từ chối |
| RBAC | Operator phân công | Thành công và có event cùng transaction |
| RBAC | User bị thu hồi vai trò | Quyền mới bị chặn sau khi token/session được làm mới theo thiết kế |
| Nhiệm vụ | Người không được giao sửa nhiệm vụ | Bị từ chối |
| Nhiệm vụ | Hoàn thành nhiệm vụ | Lưu người thực hiện, thời điểm và lịch sử |
| Chuyển cơ quan | Tạo bản chuyển ở trạng thái draft | Chưa hiển thị là đã gửi |
| Chuyển cơ quan | Ghi nhận đã gửi/đã nhận/đã phản hồi | Có mốc thời gian và đầu mối theo dõi |
| Chuyển cơ quan | Quá hạn phản hồi | Cảnh báo đúng, không tự đóng hồ sơ |
| Kết quả | Processor gửi kết quả | Lưu kết quả và bằng chứng tham chiếu |
| Thẩm định | Reviewer trả lại | Hồ sơ không được đóng |
| Thẩm định | Reviewer thông qua | Chỉ chuyển sang chờ phê duyệt |
| Đóng hồ sơ | Chưa có review đạt yêu cầu | Operator không thể đóng |
| Đóng hồ sơ | Hai bước thẩm định và phê duyệt đủ điều kiện | Đóng hồ sơ và ghi event nguyên tử |
| Một tài khoản điều hành | Cùng tài khoản thực hiện review rồi approve | Được phép ở giai đoạn hiện tại; lưu riêng hai sự kiện và dấu thời gian |
| Mở rộng sau này | Bật chính sách yêu cầu hai tài khoản khác nhau | Từ thời điểm chính sách có hiệu lực, cùng tài khoản không thể tự review và approve |
| Mở lại | Mở lại hồ sơ đã đóng | Lưu quan hệ `reopened_from`, giữ nguyên lịch sử đóng trước |
| Liên kết | Tạo hồ sơ mới liên quan | Không gộp/xóa hai hồ sơ |
| Hạn xử lý | Đổi chính sách thời hạn | Hạn đã áp dụng không đổi |
| Nhật ký | Thử sửa/xóa event bằng API | Bị từ chối |
| Nhật ký | Giao dịch nghiệp vụ lỗi khi ghi event | Toàn giao dịch rollback |
| Riêng tư | Công dân tra cứu bằng mã và secret đúng | Chỉ nhận trường được phép |
| Riêng tư | Công dân thử đọc bảng event/nội bộ | Bị từ chối |
| Riêng tư | Công dân đọc public updates chưa công bố | Không nhìn thấy |
| Đồng thời | Hai operator cùng phân công một hồ sơ | Không tạo trạng thái phân công mâu thuẫn |
| Đồng thời | Hai người cùng phê duyệt/đóng | Chỉ một giao dịch hợp lệ |
| Khôi phục | Rollback thử trên database biệt lập | Khôi phục schema mà không làm mất dữ liệu hồ sơ |
| Hiệu năng | Danh sách hồ sơ và nhật ký với dữ liệu lớn | Dùng index, không quét toàn bảng không cần thiết |

## 7. Các cổng bắt buộc trước khi triển khai

- [ ] Chốt ma trận quyền chi tiết theo từng vai trò và từng hành động.
- [x] Chốt giai đoạn hiện tại dùng một tài khoản điều hành; cùng tài khoản được review và approve, nhưng phải ghi nhận thành hai hành động độc lập.
- [ ] Thiết kế công tắc/chính sách để sau này có thể yêu cầu hai tài khoản khác nhau khi tổ chức mở rộng.
- [ ] Lập danh sách tài khoản hiện có trong `admin_members` và đề xuất vai trò; không tự động gán.
- [ ] Chốt cách chuyển tiếp các hồ sơ cũ, đặc biệt 2 hồ sơ `transferred`.
- [ ] Hoàn thiện RPC, RLS, grants, transaction, audit và kiểm thử bảo mật.
- [ ] Kiểm tra backup/restore có thể khôi phục; kiểm tra migration trên Supabase branch/database biệt lập trước.
- [ ] Chỉ sau khi có phê duyệt riêng mới áp dụng migration. Vì Preview và Production đang dùng chung Supabase, không được coi migration là thao tác riêng của Preview.

## 8. Trạng thái sau bước chuẩn bị

- Chưa thay đổi schema Supabase.
- Chưa chạy migration.
- Chưa thay đổi dữ liệu hồ sơ hoặc tài khoản.
- Chưa sửa mã nguồn ứng dụng.
- Chưa deploy Preview hay Production.

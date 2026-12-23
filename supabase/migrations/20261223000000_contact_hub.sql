-- Editable public contact hub content, guarded by the existing admin membership check.
create table if not exists public.contact_hub_content (
  id smallint primary key default 1 check (id = 1),
  content jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);
alter table public.contact_hub_content enable row level security;

revoke all privileges on table public.contact_hub_content from public, anon, authenticated;
grant select on table public.contact_hub_content to anon, authenticated;
grant insert, update on table public.contact_hub_content to authenticated;

drop policy if exists "public can read contact hub" on public.contact_hub_content;
create policy "public can read contact hub" on public.contact_hub_content
  for select to anon, authenticated using (true);
drop policy if exists "admins can insert contact hub" on public.contact_hub_content;
create policy "admins can insert contact hub" on public.contact_hub_content
  for insert to authenticated with check (ninh_xa_internal.current_user_is_admin());
drop policy if exists "admins can update contact hub" on public.contact_hub_content;
create policy "admins can update contact hub" on public.contact_hub_content
  for update to authenticated
  using (ninh_xa_internal.current_user_is_admin())
  with check (ninh_xa_internal.current_user_is_admin());

insert into public.contact_hub_content (id, content)
values (1, '{
  "eyebrow":"KÊNH TIẾP NHẬN THÔNG TIN, PHẢN ÁNH",
  "title":"Lắng nghe ý kiến, cùng xây dựng Ninh Xá.",
  "description":"Kênh này tiếp nhận thông tin về an ninh, trật tự, vệ sinh môi trường, trật tự đô thị và các vấn đề dân sinh tại địa phương. TDP ghi nhận, rà soát, xác minh bước đầu; đồng thời phối hợp hoặc chuyển thông tin đến cơ quan có thẩm quyền khi cần thiết.",
  "guidanceTitle":"Cách gửi phản ánh hiệu quả",
  "guidanceItems":[
    "Chọn đúng lĩnh vực và ghi rõ địa điểm xảy ra sự việc.",
    "Trình bày khách quan: nêu thời gian, diễn biến và tình trạng hiện tại; đính kèm hình ảnh nếu có.",
    "Lưu mã tiếp nhận và mã bí mật sau khi gửi để tra cứu, theo dõi thông tin phản ánh."
  ],
  "emergencyTitle":"Trường hợp khẩn cấp",
  "emergencyText":"Không chờ phản hồi qua kênh trực tuyến. Gọi 113 khi cần hỗ trợ về an ninh, trật tự; 114 khi xảy ra cháy, sự cố cứu nạn; 115 khi cần cấp cứu y tế.",
  "privacyText":"Vui lòng chỉ cung cấp thông tin cần thiết. Không đăng tải công khai dữ liệu cá nhân, hình ảnh nhạy cảm hoặc nội dung quy kết khi chưa được kiểm chứng. Hãy mô tả sự việc bằng thông tin cụ thể, khách quan.",
  "channelsTitle":"Liên hệ và tiếp nhận trực tiếp",
  "channelsDescription":"Chọn đúng đầu mối để được hướng dẫn hoặc hỗ trợ kịp thời.",
  "channels":[
    {"id":"emergency-police","group":"emergency","name":"Công an","description":"An ninh, trật tự","phone":"113","color":"red","icon":"🛡️"},
    {"id":"emergency-fire","group":"emergency","name":"PCCC và cứu nạn","description":"Cháy, sự cố cứu nạn","phone":"114","color":"red","icon":"🔥"},
    {"id":"emergency-medical","group":"emergency","name":"Cấp cứu y tế","description":"Cấp cứu y tế khẩn cấp","phone":"115","color":"green","icon":"✚"}
  ],
  "warningText":"Chỉ sử dụng các số khẩn cấp cho tình huống cần hỗ trợ khẩn cấp thực sự."
}'::jsonb)
on conflict (id) do nothing;

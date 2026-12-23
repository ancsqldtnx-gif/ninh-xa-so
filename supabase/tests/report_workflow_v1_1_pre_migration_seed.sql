-- Legacy data sentinels created before workflow V1.1 is applied in isolated CI.
-- These rows prove that additive workflow migration preserves legacy fields and statuses.
insert into public.reports(
  id, report_code, category, description, location_text, contact, status, lookup_secret_hash
) values
  ('77777777-7777-4777-8777-777777777777','NXS-7777777777','Khác',
   'Hồ sơ resolved dùng làm sentinel kiểm thử tương thích dữ liệu.',
   'Khu vực sentinel 7','CONTACT-SENTINEL-7','resolved',repeat('7',64)),
  ('88888888-8888-4888-8888-888888888888','NXS-8888888888','Khác',
   'Hồ sơ transferred dùng làm sentinel kiểm thử tương thích dữ liệu.',
   'Khu vực sentinel 8','CONTACT-SENTINEL-8','transferred',repeat('8',64)),
  ('12121212-1212-4121-8121-121212121212','NXS-1212121212','Khác',
   'Hồ sơ received dùng kiểm tra ánh xạ trạng thái cũ.',
   'Khu vực sentinel 12','CONTACT-SENTINEL-12','received',repeat('1',64)),
  ('13131313-1313-4131-8131-131313131313','NXS-1313131313','Khác',
   'Hồ sơ verifying dùng kiểm tra ánh xạ trạng thái cũ.',
   'Khu vực sentinel 13','CONTACT-SENTINEL-13','verifying',repeat('3',64)),
  ('14141414-1414-4141-8141-141414141414','NXS-1414141414','Khác',
   'Hồ sơ processing dùng kiểm tra ánh xạ trạng thái cũ.',
   'Khu vực sentinel 14','CONTACT-SENTINEL-14','processing',repeat('4',64))
on conflict (id) do nothing;

# Quy trình sao lưu và phục hồi – Ninh Xá Số

**Trạng thái:** Runbook chuẩn bị; chưa chạy sao lưu dữ liệu thật và chưa chứng minh phục hồi.  
**Mục tiêu lưu trữ:** Tối thiểu 10 năm theo chính sách hồ sơ được duyệt.  
**Nguyên tắc:** Sao lưu PostgreSQL và nội dung Storage là hai việc riêng; phải kiểm tra cả hai.

## 1. Những gì cần sao lưu

1. PostgreSQL: schema, dữ liệu nghiệp vụ, migration/DDL, roles/grants phù hợp.
2. Supabase Storage: nội dung file thực tế của từng bucket.
3. Metadata Storage: bucket/object metadata và cấu hình/policy cần thiết.
4. Cấu hình ứng dụng: danh sách biến môi trường theo tên (không ghi giá trị bí mật), cấu hình Auth, redirect URLs, chính sách Storage, migration và phiên bản ứng dụng.
5. Nhật ký và biên bản: thời điểm, người thực hiện, project ref, phiên bản CLI, kết quả xác minh.

## 2. Điều kiện trước khi sao lưu

- Chạy trên máy Windows được kiểm soát, tài khoản Windows riêng và ổ đĩa đã bật mã hóa (ví dụ BitLocker nếu thiết bị hỗ trợ).
- Không lưu bản dump trong repository, thư mục đồng bộ công khai hoặc thư mục chia sẻ không kiểm soát.
- Không đưa connection string, mật khẩu DB, `service_role`/secret key vào mã nguồn, chat, log terminal hoặc file hướng dẫn.
- Dùng Supabase CLI chính thức; kiểm tra `supabase --version`, `supabase db dump --help`, `supabase storage --help` và `supabase storage cp --help` trước khi thao tác vì CLI thay đổi theo phiên bản.
- Supabase CLI dùng Docker để chạy `pg_dump` trong một số luồng dump; cần Docker Desktop và tài nguyên đủ. Nếu Docker chưa sẵn sàng thì dừng, không chuyển sang chạy SQL tùy tiện trên project thật.
- Trước mỗi lệnh, xác nhận rõ target là project ref dự kiến. Không chạy `db push`, `db reset`, `migration up` hoặc lệnh ghi lên remote trong quy trình backup.

## 3. Xuất database

Tài liệu Supabase hiện hướng dẫn xuất riêng roles, schema và data bằng `supabase db dump` với `--remote` trỏ tới connection string. Ví dụ lệnh theo tài liệu hiện hành:

```powershell
# Lấy connection string qua Supabase Dashboard > Connect.
# Nhập trong phiên PowerShell riêng; không ghi vào file .ps1.
$secure = Read-Host "Database connection string" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
  $env:SUPABASE_DB_URL = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
  supabase db dump --remote="$env:SUPABASE_DB_URL" -f roles.sql --role-only
  if ($LASTEXITCODE -ne 0) { throw "roles dump failed" }
  supabase db dump --remote="$env:SUPABASE_DB_URL" -f schema.sql
  if ($LASTEXITCODE -ne 0) { throw "schema dump failed" }
  supabase db dump --remote="$env:SUPABASE_DB_URL" -f data.sql --use-copy --data-only
  if ($LASTEXITCODE -ne 0) { throw "data dump failed" }
}
finally {
  Remove-Item Env:\SUPABASE_DB_URL -ErrorAction SilentlyContinue
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  $secure.Dispose()
}
```

**Cảnh báo:** `data.sql` có thể chứa password hashes, MFA secrets và refresh tokens. Đây là dữ liệu cực kỳ nhạy cảm. Chỉ thực hiện khi đã chuẩn bị thư mục được mã hóa và quyền truy cập phù hợp. Không gửi các file này cho AI hoặc đưa lên GitHub.

Lệnh trên là mẫu theo tài liệu Supabase; trước khi chạy phải kiểm tra lại `--help` của phiên bản CLI đã cài và xem `Target:` in ra có đúng project. Nếu có lỗi hoặc target không rõ, dừng và không thử lệnh thay thế trên môi trường thật. SecureString chỉ giảm nguy cơ lộ khi nhập; khi CLI nhận tham số, connection string có thể xuất hiện trong danh sách tiến trình cục bộ. Chỉ chạy trên máy Windows do quản trị viên kiểm soát, không chia sẻ màn hình và đóng các công cụ giám sát tiến trình trong lúc chạy nếu phù hợp.

## 4. Sao lưu Storage

Database dump không thay thế bản sao nội dung file. Metadata object và bytes của file là hai phần khác nhau.

- Liệt kê toàn bộ bucket và cấu hình private/public, giới hạn file, MIME types.
- Sao chép nội dung từng bucket ra thư mục backup ngoài Supabase bằng Supabase CLI (`supabase storage cp`) hoặc công cụ S3-compatible được cấu hình chính thức.
- Trước khi chạy, đọc `supabase storage cp --help`; sử dụng remote target tường minh. Không đoán cú pháp nguồn/đích hoặc dùng lệnh xóa/di chuyển.
- Đối chiếu số file, tổng dung lượng và đường dẫn tương đối giữa nguồn và bản sao.
- Với bucket private, chỉ dùng credential có quyền cần thiết; không bật bucket public để thuận tiện sao lưu.
- Giữ metadata như bucket, path, MIME type, kích thước, thời điểm và mã hồ sơ liên kết trong manifest riêng.

## 5. Cấu trúc thư mục gợi ý

Đặt ngoài thư mục mã nguồn, ví dụ ổ mã hóa `D:`:

```text
D:\NINH_XA_BACKUP\
  2026-12-25T230000Z\
    database\
      roles.sql
      schema.sql
      data.sql
    storage\
      <bucket-name>\...
    metadata\
      backup-notes.txt
      backup-manifest.json
```

Không đặt tên file bằng họ tên, số điện thoại hoặc địa chỉ của cư dân. Dùng mã hồ sơ nội bộ/đường dẫn trung tính.

## 6. Tạo và kiểm tra manifest SHA-256

Sau khi đã có bản sao DB và Storage ở thư mục cục bộ, chạy công cụ kiểm tra manifest:

```powershell
python scripts\data_protection\backup_manifest.py create "D:\NINH_XA_BACKUP\2026-12-25T230000Z"
python scripts\data_protection\backup_manifest.py verify "D:\NINH_XA_BACKUP\2026-12-25T230000Z"
```

Kết quả `PASS` chỉ xác nhận file hiện tại trùng với manifest đã tạo. Nó **không** chứng minh bản sao lấy đủ dữ liệu từ nguồn, dump có thể restore, hoặc file không bị thay đổi trước thời điểm tạo manifest. Manifest phải được giữ cùng bản sao và thêm một bản manifest ở vị trí độc lập.

## 7. Phục hồi – chỉ trên môi trường cô lập

- Không restore vào project đang vận hành hoặc project Preview đang dùng chung DB.
- Chuẩn bị Supabase Local hoặc project thử nghiệm riêng, hoàn toàn không kết nối tới dữ liệu thật.
- Phục hồi database theo hướng dẫn Supabase phù hợp với phiên bản PostgreSQL và CLI; kiểm tra roles, grants, RLS, triggers, functions và extensions.
- Khôi phục Storage objects riêng; xác nhận bucket policy và private access trước khi mở môi trường.
- Đối chiếu row counts của bảng nghiệp vụ, quan hệ FK, tệp đính kèm, checksum và các trường liên kết.
- Thử đăng nhập bằng tài khoản test, quyền admin giả lập và người dùng không có quyền; không dùng tài khoản cư dân thật.
- Lưu biên bản thời gian bắt đầu/kết thúc, lỗi, chênh lệch và người nghiệm thu.

## 8. Tần suất và bản sao độc lập

Đề xuất ban đầu, cần điều chỉnh theo tải thực tế:

- Database: hằng ngày và trước mọi thay đổi schema.
- Storage: hằng ngày hoặc ngay sau đợt tải tệp quan trọng.
- Manifest/integrity check: sau mỗi lần backup.
- Restore drill: hằng quý trên môi trường cô lập.
- Kiểm tra khả năng đọc của phương tiện lưu trữ: hằng năm; chuyển đổi phương tiện/định dạng khi cần.

Mục tiêu 3-2-1: ít nhất 3 bản sao, trên 2 loại phương tiện, trong đó 1 bản tách địa điểm/tài khoản. Một ổ cứng cắm vào cùng máy không đủ là bản sao độc lập khi có ransomware, cháy hoặc mất máy. Nếu chưa có nơi lưu bản sao ngoài địa điểm, phải ghi rõ đây là rủi ro chưa được khắc phục.

## 9. Nhật ký mỗi lần sao lưu

Ghi tối thiểu: thời điểm UTC, người thực hiện, project ref, phiên bản Supabase CLI, danh sách bucket, số file, tổng bytes, số bản ghi bảng chính, kết quả manifest, nơi lưu bản sao, mã khóa/mã hồ sơ backup (không ghi khóa bí mật), lỗi và người xác minh.

## 10. Tài liệu Supabase tham chiếu

- Backup/restore CLI: https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore
- CLI `db dump`: https://supabase.com/docs/reference/cli/supabase-db-dump
- Download Storage objects: https://supabase.com/docs/guides/storage/management/download-objects
- CLI `storage cp`: https://supabase.com/docs/reference/cli/supabase-storage-cp
- Local development: https://supabase.com/docs/guides/local-development

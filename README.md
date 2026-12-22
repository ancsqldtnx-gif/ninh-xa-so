# NINH XÁ SỐ — PWA MVP

Ứng dụng web cài được lên màn hình chính (PWA), gồm:
- Cổng người dân gửi phản ánh.
- Cấp mã tiếp nhận ngẫu nhiên.
- Khu vực quản trị đăng nhập email/mật khẩu.
- Quản trị viên xem danh sách và cập nhật trạng thái.
- RLS: người dân chỉ được gửi; không được đọc danh sách phản ánh.
- Không có chức năng công khai danh tính người gửi.

## 1. Chuẩn bị tài khoản miễn phí

Tạo tài khoản:
1. GitHub: https://github.com
2. Supabase: https://supabase.com
3. Cloudflare: https://cloudflare.com

Không nhập mật khẩu, service-role key hoặc thông tin nhạy cảm vào mã nguồn hay gửi trong chat.

## 2. Tạo cơ sở dữ liệu Supabase

1. Tạo một project Supabase trên gói Free, chọn region gần Việt Nam nhất trong danh sách được cung cấp.
2. Vào **SQL Editor** → **New query**.
3. Mở file `supabase/schema.sql`, sao chép toàn bộ và chạy.
4. Vào **Project Settings → API** (hoặc API Keys), lấy Project URL và publishable key (hoặc anon key cũ).
5. Vào **Authentication → Users**, tạo người dùng quản trị bằng email/mật khẩu.
6. Sao chép UUID của người dùng vừa tạo.
7. Quay lại SQL Editor, chạy câu lệnh sau và thay UUID:
   ```sql
   insert into public.admin_members (user_id)
   values ('UUID-TAI-KHOAN-QUAN-TRI');
   ```
8. Không tạo tài khoản đăng ký công khai cho quản trị. Chỉ thêm người được ủy quyền vào `admin_members`.

## 3. Chạy thử trên máy

Cần cài Node.js bản LTS: https://nodejs.org

1. Giải nén thư mục dự án.
2. Sao chép `.env.example` thành `.env.local`.
3. Điền hai giá trị:
   ```env
   VITE_SUPABASE_URL=https://YOUR-PROJECT.supabase.co
   VITE_SUPABASE_ANON_KEY=YOUR_PUBLISHABLE_OR_ANON_KEY
   ```
   Chỉ dùng publishable/anon key ở frontend. TUYỆT ĐỐI KHÔNG dùng `service_role` hoặc secret key.
4. Mở Terminal tại thư mục dự án:
   ```bash
   npm install
   npm run dev
   ```
5. Mở địa chỉ localhost mà Vite hiển thị.

## 4. Đưa mã nguồn lên GitHub

1. Tạo repository mới tên `ninh-xa-so`.
2. Chọn **Private** trong giai đoạn thử nghiệm nếu dữ liệu nghiệp vụ/chính sách nội bộ chưa được duyệt công khai.
3. Đưa toàn bộ mã nguồn lên repository. Không đưa `.env.local` lên GitHub.
4. Nếu dùng Git trên máy:
   ```bash
   git init
   git add .
   git commit -m "Initial Ninh Xa So PWA MVP"
   git branch -M main
   git remote add origin https://github.com/USERNAME/ninh-xa-so.git
   git push -u origin main
   ```

## 5. Deploy bằng Cloudflare Workers Static Assets

Repository có `wrangler.jsonc` để deploy thư mục `dist` dưới dạng static assets và bật fallback SPA cho React Router.

1. Trong Cloudflare Dashboard → Workers & Pages, chọn Worker `ninh-xa-so` hoặc tạo Worker đúng tên này nếu chưa có.
2. Nếu dùng Git integration, kết nối repository và nhánh muốn triển khai.
3. Build command: `npm run build`.
4. Deploy command: `npx wrangler deploy`.
5. Root directory: `/`.
6. Khai báo hai biến ở phần **Build variables**:
   - `VITE_SUPABASE_URL`
   - `VITE_SUPABASE_ANON_KEY`
7. Chỉ dùng publishable/anon key. Không đưa service_role hoặc secret key vào biến `VITE_*`.

Không tự đổi tên Worker hoặc tạo Worker mới nếu đang muốn giữ nguyên địa chỉ `workers.dev` hiện tại. Cần xác nhận cấu hình Cloudflare production trước khi merge nhánh phát triển.

## 6. Cài như ứng dụng

- Android/Chrome: mở website → menu ⋮ → Install app / Add to Home screen.
- iPhone/iPad: mở bằng Safari → Share → Add to Home Screen → bật Open as Web App nếu có.
- Máy tính: Chrome/Edge có thể hiện biểu tượng Install trên thanh địa chỉ hoặc trong menu.

PWA cần HTTPS khi triển khai. Chế độ cài đặt không biến website thành ứng dụng native và dữ liệu vẫn cần mạng để đồng bộ.

## 7. Kiểm thử bắt buộc trước khi dùng thật

- Gửi thử một phản ánh giả từ cửa sổ ẩn danh.
- Xác nhận có mã tiếp nhận và mã bí mật; thử tra cứu bằng đúng cặp mã, rồi thử sai mã bí mật và xác nhận không trả dữ liệu.
- Đăng nhập quản trị, xác nhận nhìn thấy phản ánh.
- Cập nhật trạng thái và tải lại trang.
- Đăng xuất, thử mở khu quản trị.
- Kiểm tra người chưa đăng nhập không thể đọc bảng `reports` qua API.
- Kiểm tra tài khoản thường (nếu có) không thể đọc hoặc cập nhật phản ánh.

## 8. Giới hạn của MVP ban đầu (trước nhánh nâng cấp)

- Bản MVP ban đầu chưa có ảnh đính kèm, tra cứu trạng thái, bảng tin duyệt, phân công cán bộ hoặc nhật ký thao tác chi tiết. Nhánh phát triển hiện bổ sung ảnh riêng tư, tra cứu trạng thái và bảng tin có duyệt; bản đồ, thông báo đẩy, phân công và nhật ký vẫn chưa có.
- Với bản nâng cấp, người gửi phải tự lưu cả mã tiếp nhận và mã bí mật (mã bí mật chỉ hiển thị một lần); mất mã bí mật thì không thể tra cứu trực tuyến. Các phản ánh cũ hoặc gửi từ frontend cũ không có mã bí mật nên không tra cứu được bằng cơ chế mới.
- Chưa có quy trình chống spam nâng cao/rate limit. Trước khi mở công khai rộng rãi cần bổ sung chống spam, sao lưu, chính sách lưu trữ/xóa dữ liệu, thông báo quyền riêng tư và đầu mối tiếp nhận.
- Không nhập hồ sơ vụ việc nhạy cảm, dữ liệu điều tra, thông tin định danh không cần thiết hoặc dữ liệu chưa được phép thu thập lên hệ thống.
- Đây là công cụ tiếp nhận/phối hợp, không thay thế hệ thống nghiệp vụ chính thức của cơ quan có thẩm quyền.

## 9. Cấu hình chi phí

Mục tiêu 0 đồng dựa trên gói miễn phí của các nhà cung cấp. Hạn mức, chính sách và khả năng tạm dừng dự án có thể thay đổi. Theo dõi dung lượng, lưu lượng và trạng thái dự án Supabase/Cloudflare thường xuyên. Không bật dịch vụ trả phí hoặc thêm phương thức thanh toán nếu chưa được phê duyệt.


## 10. Các tính năng nâng cấp trong nhánh `dev/ninh-xa-so-next`

- Mỗi phản ánh mới có mã tiếp nhận và mã bí mật ngẫu nhiên. Mã bí mật chỉ hiển thị một lần sau khi gửi; người dân cần lưu cả hai mã để tra cứu trạng thái.
- Tra cứu công khai chỉ trả về mã tiếp nhận, trạng thái và thời điểm cập nhật. Không trả nội dung phản ánh, vị trí, liên hệ hoặc ảnh.
- Cho phép chọn tối đa 5 ảnh JPG/PNG/WebP và HEIC/HEIF nếu trình duyệt đọc được. Trình duyệt nén ảnh về JPEG trước khi tải; bucket `report-images` private, giới hạn 5 MiB/ảnh. RLS giới hạn 5 ảnh ở máy chủ; chỉ admin mới xem và xóa ảnh.
- Bảng tin dùng bảng riêng `public_announcements`. Bản nháp không hiển thị công khai; quản trị viên phải duyệt/đăng. Nội dung phải được biên tập, loại bỏ dữ liệu cá nhân và thông tin chưa kiểm chứng trước khi công khai.
- GitHub Actions chạy TypeScript/Vite build, Wrangler dry-run và smoke tests PostgreSQL cho migration/RLS.

### Nâng cấp cơ sở dữ liệu cho tính năng mới

**Không chạy lại `supabase/schema.sql` trên cơ sở dữ liệu đang có dữ liệu.** File đó là schema khởi tạo MVP. Với dự án đã vận hành, chỉ áp dụng migration:

`supabase/migrations/20261222000000_report_lookup_images_announcements.sql`

Migration đã được áp dụng trên đúng dự án Supabase của ứng dụng (Project Ref `utmjwnkdtptqdnndqkpj`) và được ghi nhận trong lịch sử với version `20261222001329`. Đã kiểm tra quyền đọc bảng `reports`, quyền chèn các cột công khai, RLS restrictive cho reports/storage/announcements và bucket ảnh private. Không chạy lại migration này trên dự án khác hoặc chạy schema khởi tạo trên cơ sở dữ liệu đang có dữ liệu.

Trước khi phát hành frontend, tiếp tục chạy các kiểm tra đọc tại `supabase/verify_report_features.sql` trên đúng Project Ref. Chỉ triển khai sau khi toàn bộ kiểm tra quyền và luồng ứng dụng đạt.

Các phản ánh cũ không có mã bí mật nên không thể tra cứu trực tuyến bằng cơ chế mới. Trong thời gian chuyển phiên bản, migration vẫn cho phép bản frontend cũ gửi phản ánh nhưng các bản gửi theo luồng cũ sẽ không có mã bí mật để tra cứu. Sau khi cập nhật xong frontend, phản ánh mới gửi bằng phiên bản mới sẽ có đủ hash mã bí mật.

### Lưu ý vận hành và quyền riêng tư

- Mã bí mật là thông tin truy cập trạng thái. Không gửi cho quản trị viên, không đăng lên nhóm công khai; hệ thống chỉ hiển thị một lần sau khi gửi.
- Ảnh gốc được lưu trong bucket riêng tư; không dùng URL công khai và không tự động đưa ảnh lên bảng tin.
- Bảng tin không phải nơi công bố nguyên văn phản ánh. Người duyệt cần biên tập thành thông báo độc lập, loại bỏ tên, số điện thoại, địa chỉ nhà riêng, khuôn mặt và cáo buộc chưa xác minh.
- Đây vẫn là công cụ tiếp nhận/phối hợp của TDP, không thay thế hệ thống nghiệp vụ chính thức hoặc quy trình khẩn cấp.
- Nhánh phát triển chưa được merge/deploy; cần kiểm thử trên thiết bị thật và kiểm tra quyền Storage/RLS trên đúng Supabase project trước khi đưa vào vận hành.

### Cloudflare preview deployment

Workflow `.github/workflows/deploy-preview.yml` triển khai nhánh `dev/ninh-xa-so-next` thành Worker riêng `ninh-xa-so-preview`; không ghi đè Worker production `ninh-xa-so`. Trước khi job có thể deploy, repository cần cấu hình bốn GitHub Actions secrets: `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`. Cloudflare API token chỉ cần quyền triển khai Workers trong đúng account. Không đưa token vào mã nguồn hoặc chat. Nếu thiếu bất kỳ secret nào, job preview sẽ bị bỏ qua.

Sau khi preview deploy thành công, kiểm thử trên thiết bị thật: gửi phản ánh giả, lưu cả hai mã, tra cứu đúng/sai mã, đăng nhập admin, xem/xóa ảnh, tạo/duyệt/sửa thông báo, cài PWA và kiểm tra cập nhật. Không dùng dữ liệu cá nhân hoặc phản ánh thật trong kiểm thử.


<!-- Preview deployment note: Cloudflare static-asset checks retry during version propagation. -->

export type DemoStatus = 'received' | 'verifying' | 'processing' | 'resolved' | 'transferred'

export type DemoReport = {
  id: string
  code: string
  category: string
  description: string
  location: string
  status: DemoStatus
  createdAt: string
  contact: string
}

export type DemoAnnouncement = {
  id: string
  title: string
  body: string
  status: 'draft' | 'published'
  updatedAt: string
}

export const demoReports: DemoReport[] = [
  { id: 'demo-01', code: 'DEMO-NXS-001', category: 'Vệ sinh môi trường', description: 'Tình huống giả lập: rác tồn tại ở điểm tập kết sau ngày thu gom.', location: 'Khu vực minh họa A', status: 'received', createdAt: '2026-12-20T08:15:00+07:00', contact: 'LIÊN HỆ GIẢ' },
  { id: 'demo-02', code: 'DEMO-NXS-002', category: 'Giao thông', description: 'Tình huống giả lập: vật cản làm hẹp lối đi chung.', location: 'Khu vực minh họa B', status: 'verifying', createdAt: '2026-12-20T09:20:00+07:00', contact: 'LIÊN HỆ GIẢ' },
  { id: 'demo-03', code: 'DEMO-NXS-003', category: 'Đường, điện, thoát nước', description: 'Tình huống giả lập: nắp hố ga có dấu hiệu mất an toàn.', location: 'Khu vực minh họa C', status: 'processing', createdAt: '2026-12-21T10:05:00+07:00', contact: 'LIÊN HỆ GIẢ' },
  { id: 'demo-04', code: 'DEMO-NXS-004', category: 'Trật tự đô thị', description: 'Tình huống giả lập: hàng hóa lấn chiếm lối đi.', location: 'Khu vực minh họa D', status: 'resolved', createdAt: '2026-12-21T11:10:00+07:00', contact: 'LIÊN HỆ GIẢ' },
  { id: 'demo-05', code: 'DEMO-NXS-005', category: 'An ninh, trật tự', description: 'Tình huống giả lập: đề nghị kiểm tra điểm mất an toàn.', location: 'Khu vực minh họa E', status: 'transferred', createdAt: '2026-12-21T14:30:00+07:00', contact: 'LIÊN HỆ GIẢ' },
  { id: 'demo-06', code: 'DEMO-NXS-006', category: 'Phòng cháy, chữa cháy', description: 'Tình huống giả lập: lối thoát hiểm bị che khuất.', location: 'Khu vực minh họa F', status: 'received', createdAt: '2026-12-22T07:40:00+07:00', contact: 'LIÊN HỆ GIẢ' },
  { id: 'demo-07', code: 'DEMO-NXS-007', category: 'Khác', description: 'Tình huống giả lập: phản ánh thiếu thông tin thời điểm xảy ra.', location: 'Chưa xác định - dữ liệu giả', status: 'verifying', createdAt: '2026-12-22T08:55:00+07:00', contact: 'KHÔNG CÓ' },
  { id: 'demo-08', code: 'DEMO-NXS-008', category: 'Vệ sinh môi trường', description: 'Tình huống giả lập: nội dung gần trùng với phản ánh DEMO-NXS-001.', location: 'Khu vực minh họa A', status: 'processing', createdAt: '2026-12-22T13:25:00+07:00', contact: 'LIÊN HỆ GIẢ' },
  { id: 'demo-09', code: 'DEMO-NXS-009', category: 'Giao thông', description: 'Tình huống giả lập: đề nghị kiểm tra biển báo bị che khuất.', location: 'Khu vực minh họa G', status: 'resolved', createdAt: '2026-12-23T09:00:00+07:00', contact: 'LIÊN HỆ GIẢ' },
  { id: 'demo-10', code: 'DEMO-NXS-010', category: 'Đường, điện, thoát nước', description: 'Tình huống giả lập: nước thoát chậm sau mưa.', location: 'Khu vực minh họa H', status: 'transferred', createdAt: '2026-12-23T15:45:00+07:00', contact: 'LIÊN HỆ GIẢ' },
  { id: 'demo-11', code: 'DEMO-NXS-011', category: 'Trật tự đô thị', description: 'Tình huống giả lập: cần xác minh thông tin do người khác cung cấp.', location: 'Khu vực minh họa I', status: 'received', createdAt: '2026-12-24T08:00:00+07:00', contact: 'KHÔNG CÓ' },
  { id: 'demo-12', code: 'DEMO-NXS-012', category: 'Khác', description: 'Tình huống giả lập: dữ liệu để kiểm tra lọc danh sách và cập nhật trạng thái.', location: 'Khu vực minh họa J', status: 'verifying', createdAt: '2026-12-24T08:30:00+07:00', contact: 'LIÊN HỆ GIẢ' }
]

export const demoAnnouncements: DemoAnnouncement[] = [
  { id: 'news-01', title: 'Thông báo lịch vệ sinh môi trường (giả lập)', body: 'Nội dung minh họa để kiểm tra bản nháp và trạng thái đăng.', status: 'published', updatedAt: '2026-12-20T08:00:00+07:00' },
  { id: 'news-02', title: 'Khuyến nghị an toàn điện (giả lập)', body: 'Thông tin minh họa; không phải khuyến cáo chính thức.', status: 'published', updatedAt: '2026-12-21T09:00:00+07:00' },
  { id: 'news-03', title: 'Lịch tiếp nhận ý kiến (giả lập)', body: 'Bản nháp dùng để thử chức năng biên tập.', status: 'draft', updatedAt: '2026-12-22T10:00:00+07:00' },
  { id: 'news-04', title: 'Thông tin phòng cháy (giả lập)', body: 'Bản nháp chưa được duyệt công khai.', status: 'draft', updatedAt: '2026-12-22T14:00:00+07:00' },
  { id: 'news-05', title: 'Nhắc nhở giữ gìn lối đi chung (giả lập)', body: 'Nội dung ví dụ để kiểm tra hiển thị bảng tin.', status: 'published', updatedAt: '2026-12-23T07:30:00+07:00' },
  { id: 'news-06', title: 'Thông tin phối hợp xử lý (giả lập)', body: 'Bản nháp cần rà soát trước khi đăng.', status: 'draft', updatedAt: '2026-12-24T08:15:00+07:00' }
]

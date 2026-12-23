import { useState, type ReactNode } from 'react'
import './workflow-admin-preview.css'

type SectionKey =
  | 'overview'
  | 'inbox'
  | 'assignment'
  | 'transfer'
  | 'audit'
  | 'staff'
  | 'reports'
  | 'catalog'

type Props = {
  children: ReactNode
  sessionEmail: string
  reportCount: number
  onLogout: () => void
}

const groups: { title: string; items: { key: SectionKey; label: string; description: string }[] }[] = [
  {
    title: 'ĐIỀU HÀNH NGHIỆP VỤ',
    items: [
      { key: 'overview', label: 'Tổng quan điều hành', description: 'Theo dõi hàng đợi, hồ sơ quá hạn và tiến độ xử lý.' },
      { key: 'inbox', label: 'Hộp thư phản ánh', description: 'Tiếp nhận, đọc và sàng lọc hồ sơ người dân gửi đến.' },
      { key: 'assignment', label: 'Phân công & xử lý', description: 'Giao người phụ trách, nhiệm vụ và theo dõi kết quả.' },
      { key: 'transfer', label: 'Chuyển cơ quan & theo dõi', description: 'Ghi nhận nơi tiếp nhận, đầu mối phối hợp và phản hồi.' },
      { key: 'audit', label: 'Nhật ký & kiểm tra', description: 'Theo dõi lịch sử thao tác, kết quả kiểm tra và phê duyệt.' },
    ],
  },
  {
    title: 'QUẢN TRỊ HỆ THỐNG',
    items: [
      { key: 'staff', label: 'Nhân sự & phân quyền', description: 'Quản lý tài khoản và vai trò được giao.' },
      { key: 'reports', label: 'Báo cáo & thống kê', description: 'Tổng hợp khối lượng, tiến độ và kết quả giải quyết.' },
      { key: 'catalog', label: 'Danh mục & cấu hình', description: 'Quản lý danh mục nghiệp vụ và khung thời hạn.' },
    ],
  },
]

const previews: Record<Exclude<SectionKey, 'inbox'>, { eyebrow: string; title: string; summary: string; bullets: string[] }> = {
  overview: {
    eyebrow: 'ĐIỀU HÀNH',
    title: 'Tổng quan điều hành',
    summary: 'Một màn hình tổng hợp để người điều hành nắm được toàn bộ hàng đợi và điểm nghẽn xử lý.',
    bullets: ['Hồ sơ mới cần tiếp nhận', 'Hồ sơ đang xử lý và chờ bổ sung', 'Hồ sơ chờ cơ quan phối hợp', 'Hồ sơ chờ kiểm tra và phê duyệt kết thúc'],
  },
  assignment: {
    eyebrow: 'ĐIỀU HÀNH',
    title: 'Phân công & xử lý',
    summary: 'Mỗi hồ sơ có người phụ trách, nhiệm vụ cụ thể, thời hạn và lịch sử cập nhật riêng.',
    bullets: ['Phân công người xử lý theo thẩm quyền', 'Tạo và theo dõi nhiệm vụ', 'Cập nhật kết quả xử lý', 'Cảnh báo hồ sơ sắp đến hạn hoặc quá hạn'],
  },
  transfer: {
    eyebrow: 'PHỐI HỢP',
    title: 'Chuyển cơ quan & theo dõi',
    summary: 'Quản lý việc chuyển hồ sơ và theo dõi phản hồi từ cơ quan có thẩm quyền.',
    bullets: ['Ghi rõ cơ quan nhận và căn cứ chuyển', 'Chỉ định đầu mối theo dõi', 'Ghi nhận trạng thái tiếp nhận và phản hồi', 'Lưu lịch sử phối hợp, không làm mất hồ sơ gốc'],
  },
  audit: {
    eyebrow: 'KIỂM SOÁT',
    title: 'Nhật ký & kiểm tra',
    summary: 'Tách bạch kết quả xử lý, bước kiểm tra và quyết định phê duyệt kết thúc hồ sơ.',
    bullets: ['Nhật ký thao tác theo từng hồ sơ', 'Kiểm tra kết quả và yêu cầu bổ sung', 'Phê duyệt hoặc trả lại kết quả', 'Lưu riêng các bước kiểm tra và phê duyệt'],
  },
  staff: {
    eyebrow: 'QUẢN TRỊ HỆ THỐNG',
    title: 'Nhân sự & phân quyền',
    summary: 'Cấp quyền theo nhiệm vụ thực tế; một tài khoản hiện tại có thể kiêm nhiệm điều hành và kiểm tra.',
    bullets: ['Quản lý tài khoản được phép truy cập', 'Gán vai trò theo nhiệm vụ', 'Lưu lịch sử cấp, thu hồi quyền', 'Không tự tạo hoặc tự gán tài khoản quản trị khi chưa xác minh'],
  },
  reports: {
    eyebrow: 'QUẢN TRỊ HỆ THỐNG',
    title: 'Báo cáo & thống kê',
    summary: 'Thống kê theo trạng thái, thời hạn, nhóm vấn đề và kết quả xử lý.',
    bullets: ['Khối lượng tiếp nhận theo thời gian', 'Tỷ lệ đúng hạn và quá hạn', 'Thời gian xử lý trung bình', 'Số hồ sơ chuyển cơ quan và kết quả phối hợp'],
  },
  catalog: {
    eyebrow: 'QUẢN TRỊ HỆ THỐNG',
    title: 'Danh mục & cấu hình',
    summary: 'Cấu hình danh mục nghiệp vụ và khung thời hạn, không tự ý thay đổi thời hạn hồ sơ đã áp dụng.',
    bullets: ['Danh mục lĩnh vực phản ánh', 'Khung thời hạn theo nhóm việc', 'Quy tắc cảnh báo và nhắc việc', 'Lưu phiên bản cấu hình và lịch sử thay đổi'],
  },
}

export default function WorkflowAdminPreview({ children, sessionEmail, reportCount, onLogout }: Props) {
  const [active, setActive] = useState<SectionKey>('inbox')
  const selected = active === 'inbox' ? null : previews[active]

  return (
    <div className="workflow-admin-preview">
      <aside className="workflow-admin-sidebar" aria-label="Điều hướng nghiệp vụ quản trị">
        <div className="workflow-admin-account">
          <span className="workflow-admin-account-label">TÀI KHOẢN ĐIỀU HÀNH</span>
          <strong>{sessionEmail}</strong>
          <button type="button" className="workflow-admin-logout" onClick={onLogout}>Đăng xuất</button>
        </div>
        {groups.map(group => (
          <div className="workflow-admin-nav-group" key={group.title}>
            <p>{group.title}</p>
            {group.items.map(item => (
              <button
                type="button"
                key={item.key}
                className={active === item.key ? 'active' : ''}
                aria-current={active === item.key ? 'page' : undefined}
                onClick={() => setActive(item.key)}
              >
                {item.label}
              </button>
            ))}
          </div>
        ))}
      </aside>
      <div className="workflow-admin-main">
        {active === 'inbox' ? children : selected && (
          <section className="workflow-admin-placeholder">
            <div className="workflow-admin-placeholder-head">
              <div>
                <p className="eyebrow">{selected.eyebrow}</p>
                <h2>{selected.title}</h2>
                <p className="muted">{selected.summary}</p>
              </div>
              {active === 'overview' && (
                <div className="workflow-admin-count">
                  <strong>{reportCount}</strong>
                  <span>Hồ sơ đang có trong danh sách quản trị hiện tại</span>
                </div>
              )}
            </div>
            <div className="workflow-admin-preview-note">
              <strong>Bản xem trước cấu trúc</strong>
              <span>Chưa kết nối thao tác nghiệp vụ hoặc ghi dữ liệu. Các chức năng sẽ chỉ được kích hoạt sau khi backend được phê duyệt và triển khai an toàn.</span>
            </div>
            <div className="workflow-admin-preview-grid">
              {selected.bullets.map((item, index) => (
                <article key={item}>
                  <span>{String(index + 1).padStart(2, '0')}</span>
                  <strong>{item}</strong>
                  <p>{selected.description}</p>
                </article>
              ))}
            </div>
          </section>
        )}
      </div>
    </div>
  )
}

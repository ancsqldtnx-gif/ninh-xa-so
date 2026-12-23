import { useState, type ReactNode } from 'react'
import { statusLabels, type Report, type ReportStatus } from './lib'
import './workflow-admin-preview.css'

type SectionKey = 'overview' | 'inbox' | 'assignment' | 'transfer' | 'audit' | 'staff' | 'reports' | 'catalog'

type Props = {
  children: ReactNode
  sessionEmail: string
  reports: Report[]
  onLogout: () => void
}

const groups: { title: string; items: { key: SectionKey; label: string }[] }[] = [
  {
    title: 'ĐIỀU HÀNH NGHIỆP VỤ',
    items: [
      { key: 'overview', label: 'Tổng quan điều hành' },
      { key: 'inbox', label: 'Hộp thư phản ánh' },
      { key: 'assignment', label: 'Phân công & xử lý' },
      { key: 'transfer', label: 'Chuyển cơ quan & theo dõi' },
      { key: 'audit', label: 'Nhật ký & kiểm tra' },
    ],
  },
  {
    title: 'QUẢN TRỊ HỆ THỐNG',
    items: [
      { key: 'staff', label: 'Nhân sự & phân quyền' },
      { key: 'reports', label: 'Báo cáo & thống kê' },
      { key: 'catalog', label: 'Danh mục & cấu hình' },
    ],
  },
]

const sections: Record<Exclude<SectionKey, 'inbox' | 'overview'>, { eyebrow: string; title: string; summary: string; notice: string; features: string[] }> = {
  assignment: {
    eyebrow: 'ĐIỀU HÀNH NGHIỆP VỤ',
    title: 'Phân công & xử lý',
    summary: 'Giao người phụ trách, xác định nhiệm vụ, thời hạn và theo dõi tiến độ trên từng hồ sơ.',
    notice: 'Chưa có dữ liệu phân công để hiển thị. Backend workflow V1.1 chưa được áp dụng vào cơ sở dữ liệu dùng chung.',
    features: ['Danh sách hồ sơ chờ phân công', 'Người phụ trách và đơn vị xử lý', 'Nhiệm vụ, thời hạn và mức độ ưu tiên', 'Kết quả xử lý và yêu cầu bổ sung'],
  },
  transfer: {
    eyebrow: 'PHỐI HỢP LIÊN CƠ QUAN',
    title: 'Chuyển cơ quan & theo dõi',
    summary: 'Theo dõi hồ sơ chuyển đến cơ quan có thẩm quyền, đầu mối phối hợp và phản hồi.',
    notice: 'Chưa có dữ liệu chuyển cơ quan trong mô hình workflow mới. Không suy diễn trạng thái từ trường trạng thái cũ.',
    features: ['Cơ quan nhận và căn cứ chuyển', 'Đầu mối được giao theo dõi', 'Ngày gửi, ngày tiếp nhận và hạn phản hồi', 'Kết quả phối hợp và tài liệu liên quan'],
  },
  audit: {
    eyebrow: 'KIỂM SOÁT NGHIỆP VỤ',
    title: 'Nhật ký & kiểm tra',
    summary: 'Theo dõi dấu vết thao tác, kiểm tra kết quả và quyết định phê duyệt kết thúc hồ sơ.',
    notice: 'Nhật ký workflow chưa được kết nối. Lịch sử cũ không được tự động coi là bằng chứng kiểm tra hoặc phê duyệt.',
    features: ['Dòng thời gian thao tác theo hồ sơ', 'Kết quả kiểm tra và nội dung yêu cầu sửa', 'Quyết định phê duyệt hoặc trả lại', 'Dấu vết người thực hiện và thời điểm'],
  },
  staff: {
    eyebrow: 'QUẢN TRỊ HỆ THỐNG',
    title: 'Nhân sự & phân quyền',
    summary: 'Quản lý tài khoản được phép truy cập và phân quyền theo nhiệm vụ thực tế.',
    notice: 'Hiện hệ thống chỉ xác thực tư cách quản trị qua admin_members. Chưa có dữ liệu vai trò chi tiết để cấp hoặc thu hồi tại màn hình này.',
    features: ['Danh sách tài khoản quản trị đã được cấp quyền', 'Vai trò điều hành, tiếp nhận, xử lý và kiểm tra', 'Lịch sử cấp và thu hồi quyền', 'Kiểm tra quyền trước từng thao tác nhạy cảm'],
  },
  reports: {
    eyebrow: 'QUẢN TRỊ HỆ THỐNG',
    title: 'Báo cáo & thống kê',
    summary: 'Tổng hợp khối lượng tiếp nhận, trạng thái và tiến độ xử lý theo dữ liệu hiện có.',
    notice: 'Số liệu hiện tại chỉ phản ánh tối đa 200 hồ sơ mới nhất được giao diện tải về; chưa phải thống kê toàn bộ kho hồ sơ.',
    features: ['Khối lượng tiếp nhận theo thời gian', 'Cơ cấu hồ sơ theo trạng thái hiện có', 'Tỷ lệ đúng hạn và quá hạn khi có dữ liệu thời hạn', 'Kết quả xử lý và phối hợp liên cơ quan'],
  },
  catalog: {
    eyebrow: 'QUẢN TRỊ HỆ THỐNG',
    title: 'Danh mục & cấu hình',
    summary: 'Quản lý danh mục nghiệp vụ, khung thời hạn và quy tắc cảnh báo.',
    notice: 'Chưa có cấu hình thời hạn workflow được kích hoạt. Không thay đổi hoặc tự áp thời hạn lên hồ sơ hiện hữu.',
    features: ['Danh mục lĩnh vực phản ánh', 'Khung thời hạn theo nhóm việc', 'Quy tắc cảnh báo sắp đến hạn và quá hạn', 'Phiên bản cấu hình và lịch sử điều chỉnh'],
  },
}

const statusOrder: ReportStatus[] = ['received', 'verifying', 'processing', 'transferred', 'resolved']

function formatDate(value: string) {
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? 'Chưa xác định' : date.toLocaleString('vi-VN')
}

export default function WorkflowAdminPreview({ children, sessionEmail, reports, onLogout }: Props) {
  const [active, setActive] = useState<SectionKey>('inbox')
  const selected = active === 'inbox' || active === 'overview' ? null : sections[active]
  const counts = statusOrder.map(status => ({ status, count: reports.filter(report => report.status === status).length }))
  const latest = [...reports].sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime()).slice(0, 5)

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
        {active === 'inbox' ? children : active === 'overview' ? (
          <section className="workflow-screen">
            <div className="workflow-screen-heading">
              <div><p className="eyebrow">ĐIỀU HÀNH NGHIỆP VỤ</p><h2>Tổng quan điều hành</h2><p className="muted">Tổng hợp nhanh tình hình từ danh sách hồ sơ hiện đang tải trong màn hình quản trị.</p></div>
              <span className="workflow-preview-tag">DỮ LIỆU ĐANG CÓ</span>
            </div>
            <div className="workflow-preview-note"><strong>Giới hạn số liệu</strong><span>Đây là thống kê trên tối đa 200 hồ sơ mới nhất do giao diện tải về, không đại diện cho toàn bộ kho dữ liệu. Chưa có bảng phân công, thời hạn và nhật ký workflow được kết nối.</span></div>
            <div className="workflow-stat-grid">
              <article><span>Hồ sơ đã tải</span><strong>{reports.length}</strong><small>Trên tối đa 200 hồ sơ mới nhất</small></article>
              {counts.map(item => <article key={item.status}><span>{statusLabels[item.status]}</span><strong>{item.count}</strong><small>Trong danh sách đang tải</small></article>)}
            </div>
            <div className="workflow-panel">
              <div className="workflow-panel-heading"><div><h3>Hồ sơ mới tiếp nhận gần đây</h3><p>Danh sách rút gọn từ dữ liệu hiện có</p></div><button type="button" className="workflow-text-action" onClick={() => setActive('inbox')}>Mở hộp thư</button></div>
              {latest.length === 0 ? <div className="workflow-empty">Chưa có hồ sơ trong danh sách đang tải.</div> : <div className="workflow-table-wrap"><table className="workflow-table"><thead><tr><th>Mã hồ sơ</th><th>Lĩnh vực</th><th>Thời điểm tiếp nhận</th><th>Trạng thái</th></tr></thead><tbody>{latest.map(report => <tr key={report.id}><td><strong>{report.report_code}</strong></td><td>{report.category}</td><td>{formatDate(report.created_at)}</td><td>{statusLabels[report.status]}</td></tr>)}</tbody></table></div>}
            </div>
          </section>
        ) : selected ? (
          <section className="workflow-screen">
            <div className="workflow-screen-heading">
              <div><p className="eyebrow">{selected.eyebrow}</p><h2>{selected.title}</h2><p className="muted">{selected.summary}</p></div>
              <span className="workflow-preview-tag">BẢN XEM TRƯỚC</span>
            </div>
            <div className="workflow-preview-note"><strong>Chưa kích hoạt thao tác nghiệp vụ</strong><span>{selected.notice} Các nút ghi dữ liệu sẽ chỉ được mở sau khi migration, RPC, RLS và kiểm thử phân quyền được phê duyệt.</span></div>
            <div className="workflow-panel">
              <div className="workflow-panel-heading"><div><h3>Các nội dung của phân hệ</h3><p>Cấu trúc chức năng dự kiến</p></div><button type="button" className="workflow-disabled-action" disabled>Chưa khả dụng</button></div>
              <div className="workflow-feature-grid">{selected.features.map((feature, index) => <article key={feature}><span>{String(index + 1).padStart(2, '0')}</span><strong>{feature}</strong><small>Chờ kết nối backend và dữ liệu nghiệp vụ</small></article>)}</div>
            </div>
            {active === 'staff' && <div className="workflow-panel workflow-account-panel"><h3>Tài khoản đang đăng nhập</h3><p>{sessionEmail}</p><small>Đã xác thực qua danh sách admin_members. Vai trò chi tiết chưa được cấu hình.</small></div>}
          </section>
        ) : null}
      </div>
    </div>
  )
}

import { useState, type ReactNode } from 'react'
import { statusLabels, type Report, type ReportStatus } from './lib'
import './workflow-admin-preview.css'

type SectionKey = 'overview' | 'intake' | 'coordination' | 'followup' | 'staff' | 'reports' | 'catalog' | 'announcements' | 'contacts'
type PrimaryKey = 'overview' | 'inbox' | 'system'

type Props = {
  children: ReactNode
  sessionEmail: string
  reports: Report[]
  onLogout: () => void
  announcementsNode: ReactNode
  contactsNode: ReactNode
}

const sections: Record<Exclude<SectionKey, 'intake' | 'overview' | 'announcements' | 'contacts'>, { eyebrow: string; title: string; summary: string; notice: string; features: string[] }> = {
  coordination: {
    eyebrow: 'ĐIỀU PHỐI NGHIỆP VỤ',
    title: 'Điều phối xử lý',
    summary: 'Phân công người phụ trách, giao nhiệm vụ, theo dõi tiến độ và phối hợp với cơ quan có thẩm quyền.',
    notice: 'Chưa có dữ liệu phân công và chuyển cơ quan để hiển thị. Backend workflow V1.1 chưa được áp dụng vào cơ sở dữ liệu dùng chung.',
    features: ['Danh sách hồ sơ chờ phân công và người phụ trách', 'Nhiệm vụ, đơn vị xử lý, thời hạn và mức độ ưu tiên', 'Cơ quan nhận, căn cứ chuyển và đầu mối theo dõi', 'Ngày gửi, ngày tiếp nhận và hạn phản hồi của cơ quan phối hợp', 'Yêu cầu bổ sung thông tin và cập nhật tiến độ xử lý'],
  },
  followup: {
    eyebrow: 'THEO DÕI VÀ KIỂM SOÁT',
    title: 'Theo dõi kết quả',
    summary: 'Theo dõi kết quả xử lý, phản hồi, kiểm tra và phê duyệt trước khi kết thúc hồ sơ.',
    notice: 'Nhật ký, kết quả và quy trình kiểm tra workflow chưa được kết nối. Trạng thái cũ không được tự động coi là bằng chứng đã kiểm tra hoặc phê duyệt kết thúc.',
    features: ['Dòng thời gian tiến độ và các mốc xử lý theo hồ sơ', 'Kết quả xử lý, tài liệu và phản hồi của cơ quan phối hợp', 'Kết quả kiểm tra và nội dung yêu cầu chỉnh sửa, bổ sung', 'Quyết định phê duyệt hoặc trả lại hồ sơ', 'Xác nhận kết thúc hồ sơ và dấu vết người thực hiện'],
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

export default function WorkflowAdminPreview({ children, sessionEmail, reports, onLogout, announcementsNode, contactsNode }: Props) {
  const [primary, setPrimary] = useState<PrimaryKey>('overview')
  const [inboxSection, setInboxSection] = useState<'intake' | 'coordination' | 'followup'>('intake')
  const [systemSection, setSystemSection] = useState<'staff' | 'reports' | 'catalog' | 'announcements' | 'contacts'>('staff')
  const selectedSection: SectionKey = primary === 'inbox' ? inboxSection : primary === 'system' ? systemSection : 'overview'
  const selected = selectedSection === 'overview' || selectedSection === 'intake' || selectedSection === 'announcements' || selectedSection === 'contacts' ? null : sections[selectedSection]
  const counts = statusOrder.map(status => ({ status, count: reports.filter(report => report.status === status).length }))
  const latest = [...reports].sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime()).slice(0, 5)

  return (
    <div className="workflow-admin-preview">
      <header className="workflow-admin-header">
        <div className="workflow-admin-account">
          <span className="workflow-admin-account-label">TÀI KHOẢN ĐIỀU HÀNH</span>
          <strong>{sessionEmail}</strong>
        </div>
        <button type="button" className="workflow-admin-logout" onClick={onLogout}>Đăng xuất</button>
      </header>

      <div className="workflow-admin-main">
        <nav className="workflow-primary-tabs" aria-label="Khu vực quản lý" role="tablist">
          <button type="button" role="tab" aria-selected={primary === 'overview'} className={primary === 'overview' ? 'active' : ''} onClick={() => setPrimary('overview')}>Tổng quan điều hành</button>
          <button type="button" role="tab" aria-selected={primary === 'inbox'} className={primary === 'inbox' ? 'active' : ''} onClick={() => setPrimary('inbox')}>Hộp thư phản ánh</button>
          <button type="button" role="tab" aria-selected={primary === 'system'} className={primary === 'system' ? 'active' : ''} onClick={() => setPrimary('system')}>Quản trị hệ thống</button>
        </nav>
        {primary === 'inbox' && (
          <nav className="workflow-subtabs" aria-label="Các bước quản lý phản ánh" role="tablist">
            <button type="button" role="tab" aria-selected={inboxSection === 'intake'} className={inboxSection === 'intake' ? 'active' : ''} onClick={() => setInboxSection('intake')}>Tiếp nhận</button>
            <button type="button" role="tab" aria-selected={inboxSection === 'coordination'} className={inboxSection === 'coordination' ? 'active' : ''} onClick={() => setInboxSection('coordination')}>Điều phối xử lý</button>
            <button type="button" role="tab" aria-selected={inboxSection === 'followup'} className={inboxSection === 'followup' ? 'active' : ''} onClick={() => setInboxSection('followup')}>Theo dõi kết quả</button>
          </nav>
        )}
        {primary === 'system' && (
          <nav className="workflow-subtabs workflow-system-tabs" aria-label="Các mục quản trị hệ thống" role="tablist">
            <button type="button" role="tab" aria-selected={systemSection === 'staff'} className={systemSection === 'staff' ? 'active' : ''} onClick={() => setSystemSection('staff')}>Nhân sự &amp; phân quyền</button>
            <button type="button" role="tab" aria-selected={systemSection === 'reports'} className={systemSection === 'reports' ? 'active' : ''} onClick={() => setSystemSection('reports')}>Báo cáo &amp; thống kê</button>
            <button type="button" role="tab" aria-selected={systemSection === 'catalog'} className={systemSection === 'catalog' ? 'active' : ''} onClick={() => setSystemSection('catalog')}>Danh mục &amp; cấu hình</button>
            <button type="button" role="tab" aria-selected={systemSection === 'announcements'} className={systemSection === 'announcements' ? 'active' : ''} onClick={() => setSystemSection('announcements')}>Quản trị bảng tin</button>
            <button type="button" role="tab" aria-selected={systemSection === 'contacts'} className={systemSection === 'contacts' ? 'active' : ''} onClick={() => setSystemSection('contacts')}>Kênh liên hệ</button>
          </nav>
        )}
        <div className="workflow-module-content">
          <div className="workflow-module-panel" hidden={primary !== 'inbox' || inboxSection !== 'intake'}>{children}</div>
          <div className="workflow-module-panel" hidden={primary !== 'system' || systemSection !== 'announcements'}>{announcementsNode}</div>
          <div className="workflow-module-panel" hidden={primary !== 'system' || systemSection !== 'contacts'}>{contactsNode}</div>
        </div>
        {primary === 'overview' ? (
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
              <div className="workflow-panel-heading"><div><h3>Hồ sơ mới tiếp nhận gần đây</h3><p>Danh sách rút gọn từ dữ liệu hiện có</p></div><button type="button" className="workflow-text-action" onClick={() => { setPrimary('inbox'); setInboxSection('intake') }}>Mở tiếp nhận</button></div>
              {latest.length === 0 ? <div className="workflow-empty">Chưa có hồ sơ trong danh sách đang tải.</div> : <div className="workflow-table-wrap"><table className="workflow-table"><thead><tr><th>Mã hồ sơ</th><th>Lĩnh vực</th><th>Thời điểm tiếp nhận</th><th>Trạng thái</th></tr></thead><tbody>{latest.map(report => <tr key={report.id}><td><strong>{report.report_code}</strong></td><td>{report.category}</td><td>{formatDate(report.created_at)}</td><td>{statusLabels[report.status]}</td></tr>)}</tbody></table></div>}
            </div>
          </section>
        ) : ((primary === 'inbox' && (inboxSection === 'coordination' || inboxSection === 'followup')) || (primary === 'system' && (systemSection === 'staff' || systemSection === 'reports' || systemSection === 'catalog'))) && selected ? (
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
            {primary === 'system' && systemSection === 'staff' && <div className="workflow-panel workflow-account-panel"><h3>Tài khoản đang đăng nhập</h3><p>{sessionEmail}</p><small>Đã xác thực qua danh sách admin_members. Vai trò chi tiết chưa được cấu hình.</small></div>}
          </section>
        ) : null}
      </div>
    </div>
  )
}

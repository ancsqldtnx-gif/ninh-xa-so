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
  coordinationNode: ReactNode
  qrManagementNode: ReactNode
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

const featureGroups: Partial<Record<SectionKey, { title: string; start: number; end: number }[]>> = {
  coordination: [
    { title: 'Phân công & nhiệm vụ', start: 0, end: 2 },
    { title: 'Chuyển cơ quan & phối hợp', start: 2, end: 4 },
    { title: 'Theo dõi xử lý', start: 4, end: 5 },
  ],
  followup: [
    { title: 'Tiến độ & kết quả', start: 0, end: 2 },
    { title: 'Kiểm tra & phê duyệt', start: 2, end: 5 },
  ],
  staff: [
    { title: 'Tài khoản & vai trò', start: 0, end: 2 },
    { title: 'Kiểm soát quyền', start: 2, end: 4 },
  ],
  reports: [
    { title: 'Tiếp nhận & trạng thái', start: 0, end: 2 },
    { title: 'Hiệu quả xử lý', start: 2, end: 4 },
  ],
  catalog: [
    { title: 'Danh mục & thời hạn', start: 0, end: 2 },
    { title: 'Cảnh báo & quản trị thay đổi', start: 2, end: 4 },
  ],
}

const statusOrder: ReportStatus[] = ['received', 'verifying', 'processing', 'transferred', 'resolved']

function formatDate(value: string) {
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? 'Chưa xác định' : date.toLocaleString('vi-VN')
}

export default function WorkflowAdminPreview({ children, sessionEmail, reports, onLogout, announcementsNode, contactsNode, coordinationNode, qrManagementNode }: Props) {
  const [primary, setPrimary] = useState<PrimaryKey>('overview')
  const [inboxSection, setInboxSection] = useState<'intake' | 'coordination' | 'followup' | null>(null)
  const [systemSection, setSystemSection] = useState<'staff' | 'reports' | 'catalog' | 'announcements' | 'contacts' | null>(null)
  const [featureGroup, setFeatureGroup] = useState<number | null>(null)
  const selectedSection: SectionKey | null = primary === 'inbox' ? inboxSection : primary === 'system' ? systemSection : 'overview'
  const selected = selectedSection === null || selectedSection === 'overview' || selectedSection === 'intake' || selectedSection === 'announcements' || selectedSection === 'contacts' ? null : sections[selectedSection]
  const [followStatus, setFollowStatus] = useState<ReportStatus | 'all'>('all')
  const [followId, setFollowId] = useState<string | null>(null)
  const followReports = [...reports].filter(r => followStatus === 'all' || r.status === followStatus).sort((a, b) => new Date(b.updated_at).getTime() - new Date(a.updated_at).getTime())
  const followReport = followReports.find(r => r.id === followId)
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
        <nav className="workflow-primary-tabs" role="tablist" aria-label="Khu vực quản lý">
          <button type="button" role="tab" aria-selected={primary === 'overview'} className={primary === 'overview' ? 'active' : ''} onClick={() => { setPrimary('overview'); setInboxSection(null); setSystemSection(null); setFeatureGroup(null) }}>
            <svg className="workflow-primary-icon" viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="3" width="8" height="8" rx="1.5"/><rect x="14" y="3" width="7" height="5" rx="1.5"/><rect x="14" y="11" width="7" height="10" rx="1.5"/><rect x="3" y="14" width="8" height="7" rx="1.5"/></svg>
            <span>Tổng quan</span>
          </button>
          <button type="button" role="tab" aria-selected={primary === 'inbox'} className={primary === 'inbox' ? 'active' : ''} onClick={() => { setPrimary('inbox'); setInboxSection(null); setSystemSection(null); setFeatureGroup(null) }}>
            <svg className="workflow-primary-icon" viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="4" width="18" height="16" rx="2"/><path d="M3 13h5l2 3h4l2-3h5M7 8h10"/></svg>
            <span>Hộp thư phản ánh</span>
          </button>
          <button type="button" role="tab" aria-selected={primary === 'system'} className={primary === 'system' ? 'active' : ''} onClick={() => { setPrimary('system'); setInboxSection(null); setSystemSection(null); setFeatureGroup(null) }}>
            <svg className="workflow-primary-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3.2 14 4l2.1-.7 1.5 1.5-.7 2.1.8 2 .8 1.9-.8 2 .7 2.1-1.5 1.5-2.1-.7-2 .8-1.9.8-2-.8-2.1.7-1.5-1.5.7-2.1-.8-2-.8-1.9.8-2-.7-2.1 1.5-1.5 2.1.7z"/><circle cx="12" cy="12" r="3"/></svg>
            <span>Quản trị hệ thống</span>
          </button>
        </nav>
        {primary === 'inbox' && (
          <nav className="workflow-subtabs" role="tablist" aria-label="Các bước quản lý phản ánh">
            <button type="button" role="tab" aria-selected={inboxSection === 'intake'} className={inboxSection === 'intake' ? 'active' : ''} onClick={() => { setInboxSection('intake'); setFeatureGroup(null) }}>Tiếp nhận</button>
            <button type="button" role="tab" aria-selected={inboxSection === 'coordination'} className={inboxSection === 'coordination' ? 'active' : ''} onClick={() => { setInboxSection('coordination'); setFeatureGroup(null) }}>Điều phối xử lý</button>
            <button type="button" role="tab" aria-selected={inboxSection === 'followup'} className={inboxSection === 'followup' ? 'active' : ''} onClick={() => { setInboxSection('followup'); setFeatureGroup(null) }}>Theo dõi kết quả</button>
          </nav>
        )}
        {primary === 'system' && (
          <nav className="workflow-subtabs workflow-system-tabs" role="tablist" aria-label="Các mục quản trị hệ thống">
            <button type="button" role="tab" aria-selected={systemSection === 'staff'} className={systemSection === 'staff' ? 'active' : ''} onClick={() => { setSystemSection('staff'); setFeatureGroup(null) }}>Nhân sự &amp; phân quyền</button>
            <button type="button" role="tab" aria-selected={systemSection === 'reports'} className={systemSection === 'reports' ? 'active' : ''} onClick={() => { setSystemSection('reports'); setFeatureGroup(null) }}>Báo cáo &amp; thống kê</button>
            <button type="button" role="tab" aria-selected={systemSection === 'catalog'} className={systemSection === 'catalog' ? 'active' : ''} onClick={() => { setSystemSection('catalog'); setFeatureGroup(null) }}>Danh mục &amp; cấu hình</button>
            <button type="button" role="tab" aria-selected={systemSection === 'announcements'} className={systemSection === 'announcements' ? 'active' : ''} onClick={() => { setSystemSection('announcements'); setFeatureGroup(null) }}>Quản trị bảng tin</button>
            <button type="button" role="tab" aria-selected={systemSection === 'contacts'} className={systemSection === 'contacts' ? 'active' : ''} onClick={() => { setSystemSection('contacts'); setFeatureGroup(null) }}>Kênh liên hệ</button>
          </nav>
        )}
        <div className="workflow-module-content">
          <div className="workflow-module-panel" hidden={primary !== 'inbox' || inboxSection !== 'intake'}>{children}</div>
          <div className="workflow-module-panel" hidden={primary !== 'inbox' || inboxSection !== 'coordination'}>{coordinationNode}</div>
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
            <div className="overview-metrics">
              {[{ label: 'Tổng phản ánh đã tải', count: reports.length, tone: 'total' }, { label: 'Đang xử lý', count: counts.find(x => x.status === 'processing')?.count ?? 0, tone: 'processing' }, { label: 'Đã hoàn thành', count: counts.find(x => x.status === 'resolved')?.count ?? 0, tone: 'resolved' }].map(item => <article key={item.tone} className={'overview-metric ' + item.tone}><span>{item.label}</span><strong>{item.count}</strong></article>)}
            </div>
            <div className="workflow-panel overview-progress">
              <div className="workflow-panel-heading"><div><h3>Tiến độ xử lý phản ánh</h3><p>Phân bổ theo 5 trạng thái trong danh sách đã tải</p></div></div>
              <div className="overview-bar" aria-hidden="true">{counts.map((item, i) => <span key={item.status} className={'overview-color-' + i} style={{width: (reports.length ? item.count / reports.length * 100 : 0) + '%'}} />)}</div>
              <div className="overview-legend">{counts.map((item, i) => <div key={item.status}><i className={'overview-color-' + i}/><span>{statusLabels[item.status]}</span><strong>{item.count} · {reports.length ? Math.round(item.count / reports.length * 100) : 0}%</strong></div>)}</div>
            </div>
            <div className="workflow-panel overview-attention">
              <div className="workflow-panel-heading"><div><h3>Công việc cần chú ý</h3><p>Theo trạng thái phản ánh hiện có</p></div><button type="button" className="workflow-text-action" onClick={() => { setPrimary('inbox'); setInboxSection('intake'); setSystemSection(null); setFeatureGroup(null) }}>Mở tiếp nhận</button></div>
              <div className="overview-attention-grid">{counts.filter(item => item.status !== 'resolved').map(item => <article key={item.status}><span>{statusLabels[item.status]}</span><strong>{item.count}</strong></article>)}</div>
              <p className="muted">Chưa đủ dữ liệu để xác định hồ sơ chưa phân công hoặc quá hạn.</p>
            </div>
            <div className="workflow-panel">
              <div className="workflow-panel-heading"><div><h3>Phản ánh gần đây</h3><p>Danh sách rút gọn từ dữ liệu hiện có</p></div><button type="button" className="workflow-text-action" onClick={() => { setPrimary('inbox'); setInboxSection('intake'); setSystemSection(null); setFeatureGroup(null) }}>Mở tiếp nhận</button></div>
              {latest.length === 0 ? <div className="workflow-empty">Chưa có hồ sơ trong danh sách đang tải.</div> : <div className="workflow-table-wrap"><table className="workflow-table"><thead><tr><th>Mã hồ sơ</th><th>Lĩnh vực</th><th>Thời điểm tiếp nhận</th><th>Trạng thái</th></tr></thead><tbody>{latest.map(report => <tr key={report.id}><td><strong>{report.report_code}</strong></td><td>{report.category}</td><td>{formatDate(report.created_at)}</td><td>{statusLabels[report.status]}</td></tr>)}</tbody></table></div>}
            </div>
          </section>
        ) : primary === 'inbox' && inboxSection === 'followup' ? (
          <section className="workflow-screen">
            <div className="workflow-screen-heading">
              <div><p className="eyebrow">THEO DÕI VÀ KIỂM SOÁT</p><h2>Theo dõi kết quả</h2><p className="muted">Theo dõi trạng thái và thời điểm cập nhật của các phản ánh đã tải.</p></div>
            </div>
            <div className="workflow-preview-note"><strong>Phạm vi dữ liệu</strong><span>Danh sách tối đa 200 hồ sơ đã tải. Thời điểm cập nhật không phải nhật ký xử lý; chưa có dữ liệu kiểm tra, phê duyệt hoặc kết quả riêng.</span></div>
            <div className="overview-metrics">{statusOrder.map(status => <article key={status} className="overview-metric"><span>{statusLabels[status]}</span><strong>{reports.filter(r => r.status === status).length}</strong></article>)}</div>
            <div className="workflow-panel">
              <div className="workflow-panel-heading"><div><h3>Danh sách theo dõi</h3><p>Hiển thị {followReports.length}/{reports.length} phản ánh đã tải</p></div>
                <label>Trạng thái <select value={followStatus} onChange={e => { setFollowStatus(e.target.value as ReportStatus | 'all'); setFollowId(null) }}><option value="all">Tất cả</option>{statusOrder.map(status => <option key={status} value={status}>{statusLabels[status]}</option>)}</select></label>
              </div>
              {followReports.length === 0 ? <div className="workflow-empty">Không có phản ánh phù hợp.</div> : <div className="workflow-table-wrap"><table className="workflow-table"><thead><tr><th>Mã phản ánh</th><th>Lĩnh vực</th><th>Trạng thái</th><th>Cập nhật gần nhất</th><th>Chi tiết</th></tr></thead><tbody>{followReports.map(r => <tr key={r.id}><td><strong>{r.report_code}</strong></td><td>{r.category}</td><td>{statusLabels[r.status]}</td><td>{formatDate(r.updated_at)}</td><td><button type="button" className="workflow-text-action" onClick={() => setFollowId(followId === r.id ? null : r.id)}>{followId === r.id ? 'Đóng' : 'Xem'}</button></td></tr>)}</tbody></table></div>}
              {followReport && <div className="workflow-preview-note"><strong>Chi tiết {followReport.report_code}</strong><span>Địa điểm: {followReport.location_text}</span><span>Nội dung: {followReport.description}</span><span>Tiếp nhận: {formatDate(followReport.created_at)} · Cập nhật: {formatDate(followReport.updated_at)}</span>{followReport.transfer_agency && <span>Cơ quan chuyển: {followReport.transfer_agency}</span>}</div>}
            </div>
          </section>
        ) : (primary === 'system' && (systemSection === 'staff' || systemSection === 'reports' || systemSection === 'catalog')) && selected ? (
          <section className="workflow-screen system-workspace">
            <div className="workflow-screen-heading">
              <div><p className="eyebrow">{selected.eyebrow}</p><h2>{selected.title}</h2><p className="muted">{selected.summary}</p></div>
              <span className="workflow-preview-tag">BẢN XEM TRƯỚC</span>
            </div>
            <div className="workflow-preview-note"><strong>Chưa kích hoạt thao tác nghiệp vụ</strong><span>{selected.notice} Các nút ghi dữ liệu sẽ chỉ được mở sau khi migration, RPC, RLS và kiểm thử phân quyền được phê duyệt.</span></div>
            <div className="workflow-panel">
              <div className="workflow-panel-heading"><div><h3>Các nội dung của phân hệ</h3><p>Cấu trúc chức năng dự kiến</p></div><button type="button" className="workflow-disabled-action" disabled>Chưa khả dụng</button></div>
              <div className="workflow-feature-groups">{selectedSection && (featureGroups[selectedSection] ?? [{ title: 'Nội dung chức năng', start: 0, end: selected.features.length }]).map((group, groupIndex) => (
                <section className="workflow-feature-group" key={group.title}>
                  <button type="button" className="workflow-text-action" aria-expanded={featureGroup === groupIndex} onClick={() => setFeatureGroup(featureGroup === groupIndex ? null : groupIndex)}>{group.title} {featureGroup === groupIndex ? '−' : '+'}</button>
                  {featureGroup === groupIndex && <div className="workflow-feature-grid">{selected.features.slice(group.start, group.end).map((feature, index) => <article key={feature}><span>{String(group.start + index + 1).padStart(2, '0')}</span><strong>{feature}</strong><small>Chờ kết nối backend và dữ liệu nghiệp vụ</small></article>)}</div>}
                </section>
              ))}</div>
            </div>
            {primary === 'system' && systemSection === 'catalog' && <div className="workflow-module-panel">{qrManagementNode}</div>}
            {primary === 'system' && systemSection === 'staff' && <div className="workflow-panel workflow-account-panel"><h3>Tài khoản đang đăng nhập</h3><p>{sessionEmail}</p><small>Đã xác thực qua danh sách admin_members. Vai trò chi tiết chưa được cấu hình.</small></div>}
          </section>
        ) : null}
      </div>
    </div>
  )
}

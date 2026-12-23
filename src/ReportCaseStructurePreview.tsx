import { useEffect, useState } from 'react'
import { statusLabels, type Report, type ReportStatus } from './lib'

type PreviewReport = Pick<Report, 'id' | 'report_code' | 'category' | 'status' | 'created_at'>

type PreviewTab = 'overview' | 'assignment' | 'transfer' | 'audit' | 'roles' | 'reports' | 'settings'

const tabs: { id: PreviewTab; label: string }[] = [
  { id: 'overview', label: 'Tổng quan điều hành' },
  { id: 'assignment', label: 'Phân công & xử lý' },
  { id: 'transfer', label: 'Chuyển cơ quan & theo dõi' },
  { id: 'audit', label: 'Nhật ký & kiểm tra' },
  { id: 'roles', label: 'Nhân sự & phân quyền' },
  { id: 'reports', label: 'Báo cáo & thống kê' },
  { id: 'settings', label: 'Danh mục & cấu hình' }
]

const queues = [
  { key: 'new', label: 'Mới tiếp nhận', detail: 'Hồ sơ vừa được ghi nhận, chờ kiểm tra thông tin.' },
  { key: 'checking', label: 'Đang kiểm tra', detail: 'Rà soát nội dung, lĩnh vực và phạm vi xử lý.' },
  { key: 'awaiting_assignment', label: 'Chờ phân công', detail: 'Đã đủ thông tin ban đầu, chờ người điều hành giao việc.' },
  { key: 'in_progress', label: 'Đang xử lý', detail: 'Người được giao đang thực hiện nhiệm vụ.' },
  { key: 'awaiting_citizen', label: 'Chờ người dân bổ sung', detail: 'Cần thêm thông tin trước khi tiếp tục xử lý.' },
  { key: 'awaiting_agency', label: 'Chờ cơ quan phản hồi', detail: 'Đã chuyển cơ quan có thẩm quyền và đang theo dõi.' },
  { key: 'awaiting_review', label: 'Chờ kiểm tra kết quả', detail: 'Người xử lý đã nộp kết quả, chờ người kiểm tra.' },
  { key: 'awaiting_closure', label: 'Chờ duyệt kết thúc', detail: 'Đã có ý kiến kiểm tra đạt, chờ người điều hành duyệt.' }
]

const stages = [
  { number: '01', title: 'Tiếp nhận', owner: 'Đầu mối tiếp nhận', detail: 'Ghi nhận phản ánh, kiểm tra thông tin tối thiểu và cấp mã hồ sơ.' },
  { number: '02', title: 'Phân loại, xác minh', owner: 'Tiếp nhận / Điều hành', detail: 'Xác định lĩnh vực, phạm vi và thông tin cần làm rõ.' },
  { number: '03', title: 'Phân công', owner: 'Người điều hành', detail: 'Chỉ định người phụ trách, nhiệm vụ, thời hạn và yêu cầu đầu ra.' },
  { number: '04', title: 'Xử lý tại TDP', owner: 'Người được phân công', detail: 'Cập nhật tiến độ, tài liệu và kết quả thực hiện.' },
  { number: '05', title: 'Chuyển cơ quan', owner: 'Điều phối chuyển cơ quan', detail: 'Ghi đơn vị tiếp nhận, ngày chuyển, số tham chiếu và hạn phản hồi.' },
  { number: '06', title: 'Nhận phản hồi', owner: 'Điều phối / Người xử lý', detail: 'Ghi nhận văn bản, nội dung trả lời và tài liệu liên quan.' },
  { number: '07', title: 'Kiểm tra kết quả', owner: 'Người kiểm tra', detail: 'Đạt yêu cầu hoặc trả lại để bổ sung, làm rõ.' },
  { number: '08', title: 'Duyệt kết thúc', owner: 'Người điều hành', detail: 'Chỉ kết thúc hồ sơ sau khi có bước kiểm tra và phê duyệt.' }
]

const roles = [
  { key: 'operator', name: 'Điều hành nghiệp vụ', scope: 'Toàn bộ quy trình', permissions: 'Xem hồ sơ trong phạm vi điều hành; phân công; điều phối; áp dụng thời hạn; duyệt kết thúc và mở lại hồ sơ.' },
  { key: 'intake', name: 'Tiếp nhận', scope: 'Hàng đợi đầu vào', permissions: 'Kiểm tra thông tin ban đầu; phân loại sơ bộ; chỉ xem hồ sơ ở giai đoạn tiếp nhận được phép.' },
  { key: 'processor', name: 'Người xử lý', scope: 'Hồ sơ được giao', permissions: 'Thực hiện nhiệm vụ; cập nhật tiến độ; nộp kết quả; không tự phân công hoặc duyệt kết thúc.' },
  { key: 'transfer_coordinator', name: 'Điều phối chuyển cơ quan', scope: 'Lần chuyển được giao', permissions: 'Ghi nhận gửi, xác nhận tiếp nhận, phản hồi và tình trạng quá hạn; không tự kết thúc hồ sơ.' },
  { key: 'reviewer', name: 'Kiểm tra kết quả', scope: 'Hồ sơ chờ kiểm tra', permissions: 'Đánh giá kết quả; chấp thuận hoặc trả lại; không tự thay đổi phân công.' },
  { key: 'system_admin', name: 'Quản trị hệ thống', scope: 'Cấu hình nền tảng', permissions: 'Quản lý vai trò, chính sách thời hạn, danh mục và cấu hình; không mặc nhiên có quyền đọc hồ sơ công dân.' }
]

const transferStates = [
  { key: 'draft', label: 'Dự thảo' },
  { key: 'sent', label: 'Đã gửi' },
  { key: 'acknowledged', label: 'Đã xác nhận tiếp nhận' },
  { key: 'responded', label: 'Đã có phản hồi' },
  { key: 'overdue', label: 'Quá hạn phản hồi' },
  { key: 'cancelled', label: 'Đã hủy' }
]

export default function ReportCaseStructurePreview({ reports = [] }: { reports?: PreviewReport[] }) {
  const [tab, setTab] = useState<PreviewTab>('overview')
  const [selectedReportId, setSelectedReportId] = useState('')

  useEffect(() => {
    if (!reports.length) {
      setSelectedReportId('')
      return
    }
    if (!reports.some(report => report.id === selectedReportId)) {
      setSelectedReportId(reports[0].id)
    }
  }, [reports, selectedReportId])

  const selectedReport = reports.find(report => report.id === selectedReportId) ?? reports[0] ?? null
  const legacyStatusCounts: { status: ReportStatus; count: number }[] = [
    { status: 'received', count: reports.filter(report => report.status === 'received').length },
    { status: 'verifying', count: reports.filter(report => report.status === 'verifying').length },
    { status: 'processing', count: reports.filter(report => report.status === 'processing').length },
    { status: 'resolved', count: reports.filter(report => report.status === 'resolved').length },
    { status: 'transferred', count: reports.filter(report => report.status === 'transferred').length }
  ]
  const [assignmentView, setAssignmentView] = useState<'assignments' | 'tasks' | 'results'>('assignments')
  const [transferView, setTransferView] = useState<'active' | 'history' | 'overdue'>('active')
  const [auditView, setAuditView] = useState<'internal' | 'citizen'>('internal')

  return <section className="panel workflow-preview">
    <div className="dash-head workflow-preview-heading">
      <div>
        <p className="eyebrow">ĐIỀU HÀNH NGHIỆP VỤ</p>
        <h2>Quản lý tiếp nhận và xử lý phản ánh</h2>
        <p className="muted">Một đầu mối quản lý xuyên suốt: tiếp nhận, phân công, xử lý, phối hợp cơ quan, kiểm tra và duyệt kết thúc.</p>
      </div>
      <span className="workflow-preview-state">PREVIEW · CHƯA KẾT NỐI</span>
    </div>

    <div className="workflow-preview-notice" role="note">
      Đây là giao diện xem trước trên Preview. Danh sách hồ sơ bên dưới lấy từ hộp thư quản trị hiện có; không truy vấn bảng workflow, không gọi RPC và không ghi dữ liệu. Các thao tác nghiệp vụ chỉ mở sau khi migration được phê duyệt riêng.
    </div>

    {selectedReport ? <div className="workflow-case-context">
      <div className="workflow-case-summary">
        <span>HỒ SƠ ĐANG CHỌN · DỮ LIỆU HIỆN CÓ</span>
        <strong>{selectedReport.report_code}</strong>
        <small>{selectedReport.category} · {statusLabels[selectedReport.status]} · {new Date(selectedReport.created_at).toLocaleString('vi-VN')}</small>
      </div>
      <label className="workflow-case-picker">Chọn hồ sơ
        <select value={selectedReport.id} onChange={event => setSelectedReportId(event.target.value)}>
          {reports.map(report => <option value={report.id} key={report.id}>{report.report_code} · {report.category}</option>)}
        </select>
      </label>
      <p className="workflow-data-limit">Đang hiển thị {reports.length} hồ sơ đã tải từ hộp thư (truy vấn hiện giới hạn 200 hồ sơ, chưa có phân trang đầy đủ). Số liệu dưới đây chỉ phản ánh danh sách đã tải.</p>
    </div> : <div className="workflow-case-context workflow-case-empty">
      Chưa có hồ sơ trong danh sách đã tải. Hãy quay lại hộp thư và làm mới danh sách.
    </div>}

    <nav className="workflow-preview-tabs" role="tablist" aria-label="Các phân hệ điều hành nghiệp vụ">
      {tabs.map(item => <button
        type="button"
        role="tab"
        aria-selected={tab === item.id}
        className={tab === item.id ? 'active' : ''}
        key={item.id}
        onClick={() => setTab(item.id)}
      >{item.label}</button>)}
    </nav>

    {tab === 'overview' && <div className="workflow-preview-body" role="tabpanel">
      <div className="workflow-preview-kpis">
        <div><span>Hồ sơ đã tải</span><strong>{reports.length}</strong><small>Dữ liệu hộp thư hiện có</small></div>
        <div><span>Hồ sơ có workflow</span><strong>—</strong><small>Chưa kết nối backend</small></div>
        <div><span>Đang xử lý theo workflow</span><strong>—</strong><small>Không suy diễn từ trạng thái cũ</small></div>
        <div><span>Chờ cơ quan / quá hạn</span><strong>—</strong><small>Chưa có dữ liệu workflow</small></div>
      </div>
      <div className="workflow-preview-section-title"><div><h3>Hàng đợi điều hành</h3><p>Các trạng thái vận hành tách biệt; chuyển cơ quan không đồng nghĩa hồ sơ đã kết thúc. Số lượng chỉ hiển thị sau khi kết nối workflow.</p></div></div>
      <div className="workflow-queue-grid">
        {queues.map(item => <article className="workflow-queue-card" key={item.key}>
          <span className="workflow-queue-key">{item.key}</span>
          <h4>{item.label}</h4>
          <p>{item.detail}</p>
          <strong>— hồ sơ</strong>
        </article>)}
      </div>
      <div className="workflow-preview-section-title"><div><h3>Vòng đời một phản ánh</h3><p>Luồng nghiệp vụ chuẩn từ lúc tiếp nhận đến khi có kết quả và thông tin lại cho người phản ánh.</p></div></div>
      <div className="workflow-stage-grid">
        {stages.map(stage => <article className="workflow-stage-card" key={stage.number}>
          <span className="workflow-stage-number">{stage.number}</span>
          <div><h4>{stage.title}</h4><small>{stage.owner}</small><p>{stage.detail}</p></div>
        </article>)}
      </div>
      <div className="workflow-preview-rule"><strong>Nguyên tắc kết thúc hồ sơ</strong><p>Phải có kết quả được nộp, bước kiểm tra và quyết định duyệt kết thúc. Một tài khoản hiện có thể mang đồng thời vai trò điều hành và kiểm tra theo quyết định giai đoạn đầu.</p></div>
    </div>}

    {tab === 'assignment' && <div className="workflow-preview-body" role="tabpanel">
      <div className="workflow-preview-section-title"><div><h3>Phân công và xử lý</h3><p>Quản lý trách nhiệm, nhiệm vụ, thời hạn và đầu ra trên cùng một hồ sơ.</p></div></div>
      {selectedReport && <div className="workflow-selected-case-line">Hồ sơ đang xem: <strong>{selectedReport.report_code}</strong> · {selectedReport.category} · {statusLabels[selectedReport.status]}</div>}
      <nav className="workflow-subtabs" role="tablist" aria-label="Phân hệ phân công và xử lý">
        <button type="button" role="tab" aria-selected={assignmentView === 'assignments'} className={assignmentView === 'assignments' ? 'active' : ''} onClick={() => setAssignmentView('assignments')}>Phân công</button>
        <button type="button" role="tab" aria-selected={assignmentView === 'tasks'} className={assignmentView === 'tasks' ? 'active' : ''} onClick={() => setAssignmentView('tasks')}>Nhiệm vụ</button>
        <button type="button" role="tab" aria-selected={assignmentView === 'results'} className={assignmentView === 'results' ? 'active' : ''} onClick={() => setAssignmentView('results')}>Kết quả & kiểm tra</button>
      </nav>
      {assignmentView === 'assignments' && <article className="workflow-module-card workflow-detail-panel">
        <span className="workflow-module-step">01 · PHÂN CÔNG</span>
        <h4>Người phụ trách chính</h4>
        <ul><li>Người điều hành chọn người có vai trò xử lý đang hoạt động.</li><li>Lưu người giao, người nhận, thời điểm và ghi chú giao việc.</li><li>Phân công mới kết thúc phân công chính cũ nhưng không xóa lịch sử.</li><li>Chỉ người điều hành mới được tạo hoặc thay đổi phân công.</li></ul>
        <div className="workflow-empty-state">Danh sách hồ sơ chờ phân công sẽ hiển thị khi kết nối dữ liệu thật.</div>
      </article>}
      {assignmentView === 'tasks' && <article className="workflow-module-card workflow-detail-panel">
        <span className="workflow-module-step">02 · NHIỆM VỤ</span>
        <h4>Theo dõi công việc được giao</h4>
        <ul><li>Giao nhiệm vụ, người thực hiện, yêu cầu đầu ra và hạn hoàn thành.</li><li>Trạng thái: mới giao, đang làm, chờ bổ sung, hoàn thành hoặc hủy.</li><li>Người xử lý chỉ cập nhật nhiệm vụ thuộc phạm vi được giao.</li><li>Không cho người xử lý tự giao việc cho người khác.</li></ul>
        <div className="workflow-empty-state">Chưa có nhiệm vụ hiển thị. Preview không tạo dữ liệu minh họa.</div>
      </article>}
      {assignmentView === 'results' && <article className="workflow-module-card workflow-detail-panel">
        <span className="workflow-module-step">03 · KẾT QUẢ & KIỂM TRA</span>
        <h4>Nộp kết quả, kiểm tra và duyệt kết thúc</h4>
        <ul><li>Người xử lý nộp kết quả và tài liệu cần thiết.</li><li>Người kiểm tra chấp thuận hoặc trả lại để bổ sung, nêu rõ lý do.</li><li>Người điều hành duyệt kết thúc sau khi kết quả được chấp thuận.</li><li>Cùng một tài khoản được giữ đồng thời vai trò operator và reviewer theo quyết định giai đoạn đầu.</li></ul>
        <div className="workflow-empty-state">Kết quả và quyết định sẽ được lưu thành lịch sử riêng khi backend được phê duyệt kết nối.</div>
      </article>}
      <div className="workflow-preview-rule"><strong>Không tự động hoàn tất</strong><p>Không đóng hồ sơ chỉ vì đã chuyển cơ quan, đã nhận phản hồi hoặc đã có người nộp kết quả. Mỗi bước phải có người chịu trách nhiệm và nhật ký tương ứng.</p></div>
    </div>}

    {tab === 'transfer' && <div className="workflow-preview-body" role="tabpanel">
      <div className="workflow-preview-section-title"><div><h3>Chuyển cơ quan và theo dõi phản hồi</h3><p>Hồ sơ vẫn nằm trong hệ thống theo dõi của TDP sau khi chuyển đến cơ quan có thẩm quyền.</p></div></div>
      {selectedReport && <div className="workflow-selected-case-line">Hồ sơ đang xem: <strong>{selectedReport.report_code}</strong> · {selectedReport.category} · {statusLabels[selectedReport.status]}</div>}
      <div className="workflow-transfer-states">
        {transferStates.map((state, index) => <div className="workflow-transfer-state" key={state.key}>
          <span>{String(index + 1).padStart(2, '0')}</span><strong>{state.label}</strong><small>{state.key}</small>
        </div>)}
      </div>
      <nav className="workflow-subtabs" role="tablist" aria-label="Theo dõi chuyển cơ quan">
        <button type="button" role="tab" aria-selected={transferView === 'active'} className={transferView === 'active' ? 'active' : ''} onClick={() => setTransferView('active')}>Đang theo dõi</button>
        <button type="button" role="tab" aria-selected={transferView === 'history'} className={transferView === 'history' ? 'active' : ''} onClick={() => setTransferView('history')}>Lịch sử chuyển</button>
        <button type="button" role="tab" aria-selected={transferView === 'overdue'} className={transferView === 'overdue' ? 'active' : ''} onClick={() => setTransferView('overdue')}>Chờ phản hồi / quá hạn</button>
      </nav>
      <div className="workflow-transfer-table-wrap">
        <table className="workflow-transfer-table">
          <thead><tr><th>Hồ sơ</th><th>Cơ quan tiếp nhận</th><th>Người điều phối</th><th>Ngày chuyển</th><th>Hạn phản hồi</th><th>Trạng thái</th></tr></thead>
          <tbody><tr><td colSpan={6}><div className="workflow-empty-state">{transferView === 'active' ? 'Chưa có hồ sơ đang theo dõi chuyển cơ quan.' : transferView === 'history' ? 'Lịch sử chuyển cơ quan sẽ hiển thị đầy đủ, không ghi đè lần chuyển trước.' : 'Chưa có dữ liệu chờ phản hồi hoặc quá hạn.'} Dữ liệu chỉ xuất hiện sau khi kết nối backend được phê duyệt.</div></td></tr></tbody>
        </table>
      </div>
      <div className="workflow-preview-rule"><strong>Điểm kiểm soát</strong><p>Phải ghi nhận cơ quan nhận, số tham chiếu, ngày gửi, người điều phối và hạn đề nghị phản hồi. Quá hạn chỉ là trạng thái theo dõi, không phải kết luận hồ sơ.</p></div>
    </div>}

    {tab === 'audit' && <div className="workflow-preview-body" role="tabpanel">
      <div className="workflow-preview-section-title"><div><h3>Nhật ký và kiểm tra</h3><p>Tách nhật ký nội bộ khỏi các mốc tiến độ được phép công khai cho người phản ánh.</p></div></div>
      {selectedReport && <div className="workflow-selected-case-line">Hồ sơ đang xem: <strong>{selectedReport.report_code}</strong> · {statusLabels[selectedReport.status]}</div>}
      <nav className="workflow-subtabs" role="tablist" aria-label="Phân loại nhật ký">
        <button type="button" role="tab" aria-selected={auditView === 'internal'} className={auditView === 'internal' ? 'active' : ''} onClick={() => setAuditView('internal')}>Nhật ký nội bộ</button>
        <button type="button" role="tab" aria-selected={auditView === 'citizen'} className={auditView === 'citizen' ? 'active' : ''} onClick={() => setAuditView('citizen')}>Tiến độ công khai</button>
      </nav>
      {auditView === 'internal' ? <div className="workflow-tracking-grid">
        <article className="workflow-tracking-card">
          <span className="workflow-tracking-label internal">NỘI BỘ TDP</span>
          <h4>Nhật ký nghiệp vụ</h4>
          <ul><li>Người thực hiện, thời điểm và hành động.</li><li>Trạng thái trước/sau, phân công, nhiệm vụ và thời hạn.</li><li>Ý kiến kiểm tra, lý do trả lại và quyết định duyệt kết thúc.</li><li>Lịch sử chuyển cơ quan và phản hồi.</li></ul>
          <p>Chỉ người có quyền phù hợp mới được xem; không cho sửa/xóa lịch sử nghiệp vụ qua giao diện.</p>
        </article>
        <article className="workflow-tracking-card">
          <span className="workflow-tracking-label internal">KIỂM SOÁT</span>
          <h4>Đối chiếu và truy vết</h4>
          <ul><li>Đối chiếu người thực hiện với vai trò tại thời điểm thao tác.</li><li>Kiểm tra chuỗi tiếp nhận, phân công, xử lý, kiểm tra và đóng hồ sơ.</li><li>Ghi nhận sự kiện bất thường và lỗi thao tác.</li></ul>
          <p>Nhật ký là dữ liệu kiểm soát, không phải nội dung để biên tập hoặc xóa thủ công.</p>
        </article>
      </div> : <div className="workflow-tracking-grid">
        <article className="workflow-tracking-card">
          <span className="workflow-tracking-label citizen">NGƯỜI PHẢN ÁNH</span>
          <h4>Mốc tiến độ công khai</h4>
          <ul><li>Đã tiếp nhận và đang xem xét.</li><li>Đang xử lý hoặc đã chuyển cơ quan có thẩm quyền.</li><li>Đã có thông tin phản hồi hoặc hoàn tất theo dõi.</li></ul>
          <p>Chỉ nội dung đã được duyệt công khai mới được trả về qua mã hồ sơ và mã bí mật.</p>
        </article>
        <article className="workflow-tracking-card">
          <span className="workflow-tracking-label citizen">GIỚI HẠN CÔNG KHAI</span>
          <h4>Dữ liệu không được hiển thị</h4>
          <ul><li>Ghi chú nội bộ và nhận xét kiểm tra.</li><li>Danh tính cán bộ, số điện thoại và địa chỉ chi tiết.</li><li>Tài liệu riêng tư hoặc thông tin của hồ sơ khác.</li></ul>
          <p>Không tự động biến nhật ký nội bộ thành mốc tiến độ công khai.</p>
        </article>
      </div>}
      <div className="workflow-preview-rule"><strong>Kiểm soát hai bước</strong><p>Người kiểm tra ghi nhận quyết định kiểm tra; người điều hành duyệt kết thúc. Giai đoạn hiện tại cho phép cùng một tài khoản mang hai vai trò theo quyết định đã thống nhất.</p></div>
    </div>}

    {tab === 'roles' && <div className="workflow-preview-body" role="tabpanel">
      <div className="workflow-preview-section-title"><div><h3>Nhân sự và phân quyền</h3><p>Phân quyền theo nhiệm vụ; không cấp quyền chỉ dựa trên việc đăng nhập hoặc thuộc danh sách quản trị cũ.</p></div></div>
      <div className="workflow-current-account"><strong>Tài khoản điều hành giai đoạn 1</strong><span>operator + reviewer</span><p>Một tài khoản hiện tại đảm nhiệm điều hành và kiểm tra. Chưa tự động cấp vai trò system_admin; việc bootstrap cần xác minh UUID và phê duyệt riêng.</p></div>
      <div className="workflow-role-list">
        {roles.map(role => <article key={role.key} className="workflow-role-card">
          <div><h4>{role.name}</h4><span>{role.scope}</span><small>{role.key}</small></div>
          <p>{role.permissions}</p>
        </article>)}
      </div>
      <div className="workflow-preview-rule"><strong>Nguyên tắc quyền</strong><p>Quyền đọc hồ sơ, quyền thực hiện nghiệp vụ và quyền quản trị hệ thống được tách riêng. Quản trị hệ thống không mặc nhiên được đọc toàn bộ dữ liệu công dân.</p></div>
    </div>}

    {tab === 'reports' && <div className="workflow-preview-body" role="tabpanel">
      <div className="workflow-preview-section-title"><div><h3>Báo cáo và thống kê</h3><p>Thống kê phục vụ điều hành, không tự suy diễn kết luận về trách nhiệm hay vi phạm.</p></div></div>
      <div className="workflow-report-grid">
        <article className="workflow-report-card"><span>Hồ sơ trong danh sách đã tải</span><strong>{reports.length}</strong><small>Tối đa 200 hồ sơ, chưa phân trang</small></article>
        {legacyStatusCounts.map(item => <article className="workflow-report-card" key={item.status}><span>{statusLabels[item.status]} · trạng thái cũ</span><strong>{item.count}</strong><small>Dữ liệu hiện có, không phải workflow state</small></article>)}
      </div>
      <div className="workflow-preview-rule"><strong>Giới hạn số liệu</strong><p>Đây là số lượng theo trạng thái legacy trên danh sách tối đa 200 hồ sơ đã tải. Không suy diễn trạng thái mới, thời hạn hoặc kết quả workflow khi backend chưa được kết nối.</p></div>
    </div>}

    {tab === 'settings' && <div className="workflow-preview-body" role="tabpanel">
      <div className="workflow-preview-section-title"><div><h3>Danh mục và cấu hình</h3><p>Các cấu hình nền tảng được quản lý riêng, không lẫn với thao tác xử lý từng hồ sơ.</p></div></div>
      <div className="workflow-system-grid">
        <article className="workflow-module-card"><span className="workflow-module-step">SYSTEM ADMIN</span><h4>Nhân sự & phân quyền</h4><p>Tạo, kích hoạt, thu hồi vai trò; ghi nhật ký thay đổi quyền.</p><span className="workflow-locked">Chờ bootstrap system_admin</span></article>
        <article className="workflow-module-card"><span className="workflow-module-step">SYSTEM ADMIN</span><h4>Chính sách thời hạn</h4><p>Thiết lập khung thời hạn theo nhóm việc; người điều hành áp dụng cho từng hồ sơ.</p><span className="workflow-locked">Chờ bootstrap system_admin</span></article>
        <article className="workflow-module-card"><span className="workflow-module-step">SYSTEM ADMIN</span><h4>Danh mục & cấu hình</h4><p>Quản lý lĩnh vực, cơ quan phối hợp, quy tắc hiển thị và tham số vận hành.</p><span className="workflow-locked">Chờ bootstrap system_admin</span></article>
      </div>
      <div className="workflow-preview-rule"><strong>Chưa mở quyền cấu hình</strong><p>Không tự cấp system_admin cho tài khoản hiện tại. Việc cấp quyền chỉ thực hiện sau khi xác minh UUID Auth và có phê duyệt riêng.</p></div>
    </div>}
  </section>
}

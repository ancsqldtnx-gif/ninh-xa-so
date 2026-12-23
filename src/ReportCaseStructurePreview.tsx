import { useState } from 'react'

type PreviewTab = 'overview' | 'process' | 'roles' | 'tracking'

const stages = [
  { number: '01', title: 'Tiếp nhận', owner: 'Đầu mối tiếp nhận', detail: 'Ghi nhận phản ánh, kiểm tra thông tin tối thiểu và cấp mã hồ sơ.' },
  { number: '02', title: 'Phân loại, xác minh', owner: 'Tiếp nhận / Lãnh đạo', detail: 'Phân loại lĩnh vực, đánh giá phạm vi và xác minh thông tin ban đầu.' },
  { number: '03', title: 'Phân công', owner: 'Lãnh đạo TDP', detail: 'Chỉ định người phụ trách, nội dung công việc và thời hạn xử lý.' },
  { number: '04', title: 'Xử lý tại TDP', owner: 'Người được phân công', detail: 'Thực hiện nhiệm vụ, cập nhật tiến độ và ghi nhật ký nội bộ.' },
  { number: '05', title: 'Chuyển cơ quan', owner: 'Điều phối', detail: 'Ghi rõ đơn vị tiếp nhận, ngày chuyển, số tham chiếu và hạn đề nghị phản hồi.' },
  { number: '06', title: 'Nhận kết quả', owner: 'Điều phối / Người xử lý', detail: 'Ghi nhận nội dung phản hồi, tài liệu và kết quả từ cơ quan có thẩm quyền.' },
  { number: '07', title: 'Kiểm tra, duyệt', owner: 'Lãnh đạo / Người kiểm tra', detail: 'Đánh giá kết quả, yêu cầu bổ sung hoặc quyết định hoàn tất theo dõi.' },
  { number: '08', title: 'Thông tin người phản ánh', owner: 'Đầu mối được giao', detail: 'Cập nhật mốc tiến độ được phép công khai; không hiển thị ghi chú nội bộ.' }
]

const roles = [
  { name: 'Lãnh đạo TDP', scope: 'Toàn quyền điều hành', permissions: 'Xem toàn bộ hồ sơ; phân công; điều phối; quản lý nhân sự; duyệt kết quả; mở lại hồ sơ.' },
  { name: 'Tiếp nhận', scope: 'Đầu vào hồ sơ', permissions: 'Tiếp nhận, đọc hồ sơ được phép, bổ sung thông tin và cập nhật trạng thái ban đầu.' },
  { name: 'Người xử lý', scope: 'Hồ sơ được giao', permissions: 'Chỉ xem hồ sơ được phân công; cập nhật tiến độ và ghi chú nội bộ; không tự phân công hoặc đóng hồ sơ.' },
  { name: 'Điều phối', scope: 'Phối hợp liên cơ quan', permissions: 'Ghi nhận việc chuyển cơ quan, theo dõi thời hạn và cập nhật phản hồi của đơn vị tiếp nhận.' },
  { name: 'Kiểm tra kết quả', scope: 'Khâu kiểm soát', permissions: 'Kiểm tra kết quả, yêu cầu bổ sung hoặc đề xuất hoàn tất; không tự ý thay đổi phân công.' },
  { name: 'Quản trị hệ thống', scope: 'Quyền nền tảng', permissions: 'Quản lý tài khoản quản trị theo cơ chế hiện có; quyền này không thay thế nhật ký nghiệp vụ.' }
]

export default function ReportCaseStructurePreview() {
  const [tab, setTab] = useState<PreviewTab>('overview')

  return <section className="panel workflow-preview">
    <div className="dash-head workflow-preview-heading">
      <div>
        <p className="eyebrow">ĐIỀU HÀNH NGHIỆP VỤ</p>
        <h2>Quản lý tiếp nhận và xử lý phản ánh</h2>
        <p className="muted">Theo dõi xuyên suốt từ lúc tiếp nhận đến khi có kết quả và thông tin lại cho người phản ánh.</p>
      </div>
      <span className="workflow-preview-state">BẢN DUYỆT CẤU TRÚC</span>
    </div>

    <div className="workflow-preview-notice" role="note">
      Đây là bản xem cấu trúc chức năng. Chưa kết nối thao tác ghi dữ liệu, chưa tạo hồ sơ giả và chưa thay đổi cơ sở dữ liệu.
    </div>

    <div className="workflow-preview-kpis">
      <div><span>Tổng hồ sơ</span><strong>—</strong><small>Chưa kết nối dữ liệu</small></div>
      <div><span>Đang xử lý</span><strong>—</strong><small>Chưa kết nối dữ liệu</small></div>
      <div><span>Chờ cơ quan phản hồi</span><strong>—</strong><small>Chưa kết nối dữ liệu</small></div>
      <div><span>Đến hạn / quá hạn</span><strong>—</strong><small>Chưa kết nối dữ liệu</small></div>
    </div>

    <nav className="workflow-preview-tabs" role="tablist" aria-label="Cấu trúc quản lý phản ánh">
      <button type="button" role="tab" aria-selected={tab === 'overview'} className={tab === 'overview' ? 'active' : ''} onClick={() => setTab('overview')}>Tổng quan</button>
      <button type="button" role="tab" aria-selected={tab === 'process'} className={tab === 'process' ? 'active' : ''} onClick={() => setTab('process')}>Quy trình xử lý</button>
      <button type="button" role="tab" aria-selected={tab === 'roles'} className={tab === 'roles' ? 'active' : ''} onClick={() => setTab('roles')}>Nhân sự & phân quyền</button>
      <button type="button" role="tab" aria-selected={tab === 'tracking'} className={tab === 'tracking' ? 'active' : ''} onClick={() => setTab('tracking')}>Nhật ký & theo dõi</button>
    </nav>

    {tab === 'overview' && <div className="workflow-preview-body">
      <div className="workflow-preview-section-title"><div><h3>Vòng đời một phản ánh</h3><p>Một hồ sơ có thể được xử lý tại TDP hoặc chuyển cơ quan có thẩm quyền nhưng vẫn tiếp tục được theo dõi.</p></div></div>
      <div className="workflow-stage-grid">
        {stages.map((stage, index) => <article className="workflow-stage-card" key={stage.number}>
          <span className="workflow-stage-number">{stage.number}</span>
          <div><h4>{stage.title}</h4><small>{stage.owner}</small><p>{stage.detail}</p></div>
          {index < stages.length - 1 && <span className="workflow-stage-arrow" aria-hidden="true">→</span>}
        </article>)}
      </div>
      <div className="workflow-preview-rule"><strong>Nguyên tắc đóng hồ sơ</strong><p>Không tự động đóng khi vừa chuyển cơ quan hoặc vừa nhận phản hồi. Hồ sơ chỉ hoàn tất theo dõi sau bước kiểm tra và duyệt kết quả của người có thẩm quyền.</p></div>
    </div>}

    {tab === 'process' && <div className="workflow-preview-body">
      <div className="workflow-preview-section-title"><div><h3>Các bước xử lý và đầu ra cần lưu</h3><p>Thông tin tối thiểu để người tiếp nhận, người xử lý và lãnh đạo cùng theo dõi một hồ sơ thống nhất.</p></div></div>
      <div className="workflow-process-list">
        {stages.map(stage => <article key={stage.number} className="workflow-process-row">
          <span className="workflow-stage-number">{stage.number}</span>
          <div><h4>{stage.title}</h4><p>{stage.detail}</p><small>Phụ trách: {stage.owner}</small></div>
        </article>)}
      </div>
      <div className="workflow-preview-rule"><strong>Trạng thái không đồng nghĩa với kết luận pháp lý</strong><p>Trạng thái chỉ phản ánh tiến độ ghi nhận và phối hợp của TDP; không thay thế kết luận hoặc quyết định của cơ quan có thẩm quyền.</p></div>
    </div>}

    {tab === 'roles' && <div className="workflow-preview-body">
      <div className="workflow-preview-section-title"><div><h3>Vai trò và phạm vi truy cập</h3><p>Phân quyền theo nhiệm vụ; chỉ lãnh đạo được nhìn toàn bộ và điều hành toàn quy trình.</p></div></div>
      <div className="workflow-role-list">
        {roles.map(role => <article key={role.name} className="workflow-role-card">
          <div><h4>{role.name}</h4><span>{role.scope}</span></div>
          <p>{role.permissions}</p>
        </article>)}
      </div>
      <div className="workflow-preview-rule"><strong>Kiểm soát dữ liệu</strong><p>Ghi chú nội bộ không được hiển thị cho người dân. Người xử lý chỉ được truy cập hồ sơ đang được giao; mọi thay đổi nghiệp vụ phải có nhật ký người thực hiện và thời điểm.</p></div>
    </div>}

    {tab === 'tracking' && <div className="workflow-preview-body">
      <div className="workflow-preview-section-title"><div><h3>Nhật ký và thông tin tiến độ</h3><p>Tách rõ thông tin nội bộ với các mốc được phép cung cấp cho người phản ánh.</p></div></div>
      <div className="workflow-tracking-grid">
        <article className="workflow-tracking-card">
          <span className="workflow-tracking-label internal">NỘI BỘ TDP</span>
          <h4>Nhật ký xử lý nội bộ</h4>
          <ul><li>Người thực hiện, thời điểm và nội dung cập nhật.</li><li>Ghi chú xác minh, phân công, hạn xử lý và tài liệu liên quan.</li><li>Ý kiến kiểm tra, yêu cầu bổ sung và lịch sử chuyển trạng thái.</li></ul>
          <p>Chỉ người có quyền phù hợp mới được xem.</p>
        </article>
        <article className="workflow-tracking-card">
          <span className="workflow-tracking-label citizen">NGƯỜI PHẢN ÁNH</span>
          <h4>Tiến độ được công khai</h4>
          <ul><li>Đã tiếp nhận và đang xem xét.</li><li>Đang xử lý hoặc đã chuyển cơ quan có thẩm quyền.</li><li>Đã có thông tin phản hồi hoặc hoàn tất theo dõi.</li></ul>
          <p>Không công khai danh tính, số điện thoại, địa chỉ chi tiết, ảnh hoặc ghi chú nội bộ.</p>
        </article>
      </div>
      <div className="workflow-preview-rule"><strong>Cơ chế kiểm soát</strong><p>Người dân tra cứu bằng mã tiếp nhận và mã bí mật. Mỗi mốc công khai phải được chủ động đánh dấu; nội dung nội bộ mặc định không hiển thị.</p></div>
    </div>}
  </section>
}

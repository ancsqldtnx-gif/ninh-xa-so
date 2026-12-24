import { useMemo, useState, type FormEvent } from 'react'
import { demoAnnouncements, demoReports, type DemoAnnouncement, type DemoReport, type DemoStatus } from './demo-fixtures'
import DemoCustomization from './DemoCustomization'
import './demo-workbench.css'

const statusLabels: Record<DemoStatus, string> = {
  received: 'Đã tiếp nhận',
  verifying: 'Đang xác minh',
  processing: 'Đang xử lý',
  resolved: 'Đã xử lý',
  transferred: 'Đã chuyển cơ quan có thẩm quyền'
}
const statusOrder: DemoStatus[] = ['received', 'verifying', 'processing', 'resolved', 'transferred']

export default function DemoWorkbench() {
  const [open, setOpen] = useState(false)
  const [reports, setReports] = useState<DemoReport[]>(() => demoReports.map(item => ({ ...item })))
  const [announcements, setAnnouncements] = useState<DemoAnnouncement[]>(() => demoAnnouncements.map(item => ({ ...item })))
  const [filter, setFilter] = useState<'all' | DemoStatus>('all')
  const [lookupCode, setLookupCode] = useState('DEMO-NXS-001')
  const [lookupSecret, setLookupSecret] = useState('DEMO-SECRET-001')
  const [lookupMessage, setLookupMessage] = useState('')
  const [newTitle, setNewTitle] = useState('Thông báo kiểm thử mới (giả lập)')
  const [newBody, setNewBody] = useState('Nội dung minh họa, không phải thông báo chính thức.')
  const [activeTab, setActiveTab] = useState<'reports' | 'announcements' | 'contacts' | 'customization'>('reports')
  const [notice, setNotice] = useState('')
  const [customizationVersion, setCustomizationVersion] = useState(0)

  const visibleReports = useMemo(() => filter === 'all' ? reports : reports.filter(item => item.status === filter), [filter, reports])
  const published = announcements.filter(item => item.status === 'published')
  const drafts = announcements.filter(item => item.status === 'draft')

  function reset() {
    setCustomizationVersion(v => v + 1)
    setReports(demoReports.map(item => ({ ...item })))
    setAnnouncements(demoAnnouncements.map(item => ({ ...item })))
    setFilter('all')
    setLookupCode('DEMO-NXS-001')
    setLookupSecret('DEMO-SECRET-001')
    setLookupMessage('')
    setNotice('Đã khôi phục bộ dữ liệu giả lập ban đầu.')
  }

  function addReport() {
    const number = reports.length + 1
    const suffix = String(number).padStart(3, '0')
    setReports(current => [{
      id: 'demo-new-' + Date.now(),
      code: 'DEMO-NXS-' + suffix,
      category: 'Khác',
      description: 'Tình huống giả lập mới do người kiểm thử tạo.',
      location: 'Khu vực kiểm thử - không có địa chỉ thật',
      status: 'received',
      createdAt: new Date().toISOString(),
      contact: 'KHÔNG CÓ'
    }, ...current])
    setNotice('Đã thêm phản ánh giả lập trong phiên trình duyệt này.')
  }

  function checkLookup(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const found = reports.find(item => item.code === lookupCode.trim().toUpperCase())
    if (!found || lookupSecret.trim() !== 'DEMO-SECRET-001') {
      setLookupMessage('Không tìm thấy thông tin phù hợp. (Tình huống kiểm thử)')
      return
    }
    setLookupMessage('Tìm thấy ' + found.code + ' · ' + statusLabels[found.status] + '. Chỉ hiển thị trạng thái, không hiển thị nội dung hoặc liên hệ.')
  }

  function updateStatus(id: string, status: DemoStatus) {
    setReports(current => current.map(item => item.id === id ? { ...item, status } : item))
    setNotice('Đã cập nhật trạng thái giả lập. Không có dữ liệu máy chủ nào thay đổi.')
  }

  function toggleAnnouncement(item: DemoAnnouncement) {
    setAnnouncements(current => current.map(entry => entry.id === item.id ? { ...entry, status: entry.status === 'draft' ? 'published' : 'draft', updatedAt: new Date().toISOString() } : entry))
    setNotice('Đã đổi trạng thái thông báo giả lập.')
  }

  function addAnnouncement(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!newTitle.trim() || !newBody.trim()) return
    setAnnouncements(current => [{ id: 'news-new-' + Date.now(), title: newTitle.trim(), body: newBody.trim(), status: 'draft', updatedAt: new Date().toISOString() }, ...current])
    setNotice('Đã tạo bản nháp giả lập. Bản nháp không xuất hiện trong danh sách công khai bên dưới.')
    setNewTitle('')
    setNewBody('')
  }

  return <>
    <button type="button" className="demo-launch" onClick={() => setOpen(true)}>DỮ LIỆU KIỂM THỬ</button>
    {open && <div className="demo-backdrop" role="presentation" onMouseDown={event => { if (event.target === event.currentTarget) setOpen(false) }}>
      <section className="demo-workbench" role="dialog" aria-modal="true" aria-labelledby="demo-title">
        <header className="demo-header">
          <div><span className="demo-kicker">MÔ PHỎNG ĐỘC LẬP · KHÔNG KẾT NỐI MÁY CHỦ</span><h2 id="demo-title">Bàn kiểm thử NINH XÁ SỐ</h2></div>
          <button type="button" className="demo-close" onClick={() => setOpen(false)} aria-label="Đóng bàn kiểm thử">×</button>
        </header>
        <div className="demo-warning"><strong>CHẾ ĐỘ DEMO — KHÔNG PHẢI DỮ LIỆU THẬT.</strong> Mọi thay đổi chỉ nằm trong bộ nhớ của tab đang mở; tải lại trang hoặc đóng tab sẽ khôi phục dữ liệu ban đầu. Không gọi Supabase, không ghi dữ liệu thật.</div>
        <nav className="demo-tabs" aria-label="Nhóm dữ liệu kiểm thử">
          <button type="button" className={activeTab === 'reports' ? 'active' : ''} onClick={() => setActiveTab('reports')}>Phản ánh ({reports.length})</button>
          <button type="button" className={activeTab === 'announcements' ? 'active' : ''} onClick={() => setActiveTab('announcements')}>Bảng tin ({announcements.length})</button>
          <button type="button" className={activeTab === 'contacts' ? 'active' : ''} onClick={() => setActiveTab('contacts')}>Liên hệ mẫu</button>
          <button type="button" className={activeTab === 'customization' ? 'active' : ''} onClick={() => setActiveTab('customization')}>Tùy biến hệ thống</button>
        </nav>
        {notice && <p className="demo-notice" role="status">{notice}</p>}
        {activeTab === 'reports' && <div className="demo-content">
          <div className="demo-toolbar"><div><strong>{reports.length} phản ánh giả lập</strong><small>Phủ đủ 5 trạng thái; có tình huống thiếu liên hệ và nội dung gần trùng.</small></div><button type="button" onClick={addReport}>+ Thêm phản ánh giả</button></div>
          <div className="demo-lookup"><form onSubmit={checkLookup}><strong>Thử tra cứu riêng tư</strong><label>Mã tiếp nhận<input value={lookupCode} onChange={event => setLookupCode(event.target.value)} /></label><label>Mã bí mật<input value={lookupSecret} onChange={event => setLookupSecret(event.target.value)} /></label><div className="demo-inline-actions"><button type="submit">Tra cứu</button><button type="button" className="secondary" onClick={() => { setLookupCode('DEMO-NXS-001'); setLookupSecret('SAI-MA'); setLookupMessage('') }}>Thử mã sai</button></div>{lookupMessage && <p role="status">{lookupMessage}</p>}<small>Mã thử đúng: DEMO-NXS-001 / DEMO-SECRET-001. Đây không phải cơ chế tra cứu thật.</small></form></div>
          <div className="demo-filter"><label htmlFor="demo-status-filter">Lọc trạng thái</label><select id="demo-status-filter" value={filter} onChange={event => setFilter(event.target.value as 'all' | DemoStatus)}><option value="all">Tất cả</option>{statusOrder.map(status => <option value={status} key={status}>{statusLabels[status]}</option>)}</select></div>
          <div className="demo-report-list">{visibleReports.map(item => <article className="demo-report" key={item.id}><div className="demo-report-head"><strong>{item.code}</strong><span>{statusLabels[item.status]}</span></div><b>{item.category}</b><p>{item.description}</p><small>Vị trí: {item.location} · Liên hệ: {item.contact}</small><label>Cập nhật trạng thái<select value={item.status} onChange={event => updateStatus(item.id, event.target.value as DemoStatus)}>{statusOrder.map(status => <option key={status} value={status}>{statusLabels[status]}</option>)}</select></label></article>)}</div>
          {visibleReports.length === 0 && <p className="demo-empty">Không có phản ánh giả lập ở trạng thái này.</p>}
        </div>}
        {activeTab === 'announcements' && <div className="demo-content">
          <div className="demo-summary"><span><b>{published.length}</b> đã đăng</span><span><b>{drafts.length}</b> bản nháp</span></div>
          <form className="demo-create-news" onSubmit={addAnnouncement}><strong>Tạo thông báo giả lập</strong><label>Tiêu đề<input value={newTitle} onChange={event => setNewTitle(event.target.value)} required maxLength={160} /></label><label>Nội dung<textarea value={newBody} onChange={event => setNewBody(event.target.value)} required maxLength={3000} rows={3} /></label><button type="submit">Tạo bản nháp</button></form>
          <div className="demo-news-list">{announcements.map(item => <article className="demo-news" key={item.id}><div><strong>{item.title}</strong><span className={item.status === 'published' ? 'published' : 'draft'}>{item.status === 'published' ? 'Đã đăng (demo)' : 'Bản nháp (demo)'}</span></div><p>{item.body}</p><button type="button" className="secondary" onClick={() => toggleAnnouncement(item)}>{item.status === 'draft' ? 'Đăng thử' : 'Chuyển về nháp'}</button></article>)}</div>
          <div className="demo-public-news"><strong>Góc nhìn công khai trong demo</strong>{published.map(item => <p key={item.id}>{item.title}</p>)}</div>
        </div>}
        {activeTab === 'contacts' && <div className="demo-content"><p><strong>Nội dung liên hệ minh họa</strong></p><div className="demo-contact-grid"><article><b>Kênh phản ánh (giả)</b><p>Đầu mối tiếp nhận minh họa</p><small>Số điện thoại: 0000 000 000</small></article><article><b>Kênh khẩn cấp (giả)</b><p>Chỉ là dữ liệu mẫu, không sử dụng khi có tình huống thật.</p><small>Số điện thoại: 111</small></article><article><b>Ghi chú kiểm thử</b><p>Kiểm tra nội dung dài, thiếu thông tin và hiển thị trên màn hình nhỏ.</p><small>Không chứa dữ liệu cá nhân thật.</small></article></div></div>}
        <div hidden={activeTab !== 'customization'}><DemoCustomization key={customizationVersion} /></div>
        <footer className="demo-footer"><span>Đang chạy cục bộ trong bộ nhớ trình duyệt</span><button type="button" className="secondary" onClick={reset}>Khôi phục dữ liệu demo</button><button type="button" onClick={() => setOpen(false)}>Đóng</button></footer>
      </section>
    </div>}
  </>
}

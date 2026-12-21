import { useEffect, useState, type FormEvent } from 'react'
import { useRegisterSW } from 'virtual:pwa-register/react'
import { isConfigured, supabase, makeReportCode, statusLabels, type Report, type ReportStatus } from './lib'

const categories = ['An ninh, trật tự', 'Phòng cháy, chữa cháy', 'Vệ sinh môi trường', 'Trật tự đô thị', 'Giao thông', 'Đường, điện, thoát nước', 'Khác']
const statuses: ReportStatus[] = ['received', 'verifying', 'processing', 'resolved', 'transferred']
type InstallPromptEvent = Event & { prompt: () => Promise<void>; userChoice: Promise<{ outcome: 'accepted' | 'dismissed' }> }

export default function App() {
  const [tab, setTab] = useState<'public' | 'admin'>('public')
  const [sentCode, setSentCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [notice, setNotice] = useState('')
  const [sessionEmail, setSessionEmail] = useState('')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [reports, setReports] = useState<Report[]>([])
  const [filter, setFilter] = useState('all')
  const [installPrompt, setInstallPrompt] = useState<InstallPromptEvent | null>(null)
  const [isInstalled, setIsInstalled] = useState(false)
  const [installHelp, setInstallHelp] = useState('')
  const { needRefresh, updateServiceWorker } = useRegisterSW({ immediate: true })

  useEffect(() => {
    const standalone = window.matchMedia('(display-mode: standalone)').matches || (navigator as Navigator & { standalone?: boolean }).standalone === true
    setIsInstalled(standalone)
    const onBeforeInstall = (event: Event) => {
      event.preventDefault()
      setInstallPrompt(event as InstallPromptEvent)
    }
    const onInstalled = () => { setIsInstalled(true); setInstallPrompt(null); setInstallHelp('') }
    window.addEventListener('beforeinstallprompt', onBeforeInstall)
    window.addEventListener('appinstalled', onInstalled)
    return () => {
      window.removeEventListener('beforeinstallprompt', onBeforeInstall)
      window.removeEventListener('appinstalled', onInstalled)
    }
  }, [])

  async function handleInstall() {
    if (isInstalled) { setInstallHelp('Ứng dụng đã được cài trên thiết bị này.'); return }
    if (installPrompt) {
      await installPrompt.prompt()
      const choice = await installPrompt.userChoice
      setInstallPrompt(null)
      setInstallHelp(choice.outcome === 'accepted' ? 'Đã xác nhận cài đặt. Nếu biểu tượng chưa xuất hiện, kiểm tra màn hình chính của thiết bị.' : 'Anh/chị có thể cài đặt lại bất cứ lúc nào từ menu trình duyệt.')
      return
    }
    const isIOS = /iphone|ipad|ipod/i.test(navigator.userAgent)
    setInstallHelp(isIOS
      ? 'Trên iPhone/iPad: mở trang bằng Safari, nhấn Chia sẻ → Thêm vào màn hình chính → Thêm.'
      : 'Trên Android/Chrome: mở menu ⋮ → Cài đặt ứng dụng hoặc Thêm vào màn hình chính. Trên máy tính, tìm biểu tượng Cài đặt ở thanh địa chỉ hoặc menu trình duyệt.')
  }

  useEffect(() => {
    if (!supabase) return
    supabase.auth.getSession().then(({ data }) => setSessionEmail(data.session?.user.email ?? ''))
    const { data: listener } = supabase.auth.onAuthStateChange((_event, session) => {
      setSessionEmail(session?.user.email ?? '')
    })
    return () => listener.subscription.unsubscribe()
  }, [])

  async function submitReport(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (!supabase) return
    const formElement = e.currentTarget
    const form = new FormData(formElement)
    const description = String(form.get('description') || '').trim()
    const location = String(form.get('location') || '').trim()
    if (description.length < 15 || location.length < 3) {
      setNotice('Vui lòng mô tả ít nhất 15 ký tự và ghi vị trí đủ rõ.')
      return
    }
    setBusy(true); setNotice('')
    const code = makeReportCode()
    const { error } = await supabase.from('reports').insert({
      report_code: code,
      category: String(form.get('category')),
      description,
      location_text: location,
      contact: String(form.get('contact') || '').trim() || null
    })
    setBusy(false)
    if (error) setNotice('Chưa gửi được phản ánh. Vui lòng thử lại hoặc liên hệ TDP qua kênh trực tiếp.')
    else {
      setSentCode(code)
      formElement.reset()
    }
  }

  async function login(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (!supabase) return
    setBusy(true); setNotice('')
    const { error } = await supabase.auth.signInWithPassword({ email, password })
    setBusy(false)
    setNotice(error ? 'Đăng nhập không thành công. Kiểm tra tài khoản và mật khẩu.' : '')
  }

  async function loadReports() {
    if (!supabase) return
    const { data, error } = await supabase.from('reports').select('*').order('created_at', { ascending: false }).limit(200)
    if (error) setNotice('Không tải được danh sách. Tài khoản có thể chưa được cấp quyền quản trị.')
    else setReports((data ?? []) as Report[])
  }

  useEffect(() => {
    if (sessionEmail && tab === 'admin') void loadReports()
  }, [sessionEmail, tab])

  async function updateStatus(id: string, status: ReportStatus) {
    if (!supabase) return
    const { error } = await supabase.from('reports').update({ status }).eq('id', id)
    if (error) setNotice('Cập nhật thất bại. Kiểm tra quyền quản trị.')
    else { setNotice('Đã cập nhật trạng thái.'); await loadReports() }
  }

  async function logout() {
    await supabase?.auth.signOut()
    setReports([])
  }

  const visibleReports = filter === 'all' ? reports : reports.filter(r => r.status === filter)

  return <div className="app-shell">
    <header className="topbar">
      <div className="brand"><div className="brand-mark">NX</div><div><strong>NINH XÁ SỐ</strong><span>CỔNG THÔNG TIN AN NINH · ĐÔ THỊ · CỘNG ĐỒNG</span></div></div>
      <div className="top-actions"><button className="install-hint" onClick={() => void handleInstall()}>{isInstalled ? 'Đã cài đặt' : 'Cài ra màn hình'}</button>{needRefresh[0] && <button className="update-hint" onClick={() => void updateServiceWorker(true)}>Cập nhật ứng dụng</button>}</div>
    </header>
    {installHelp && <div className="alert install-help" role="status">{installHelp}</div>}

    <main>
      <section className="hero">
        <div className="hero-copy"><p className="eyebrow">TỔ DÂN PHỐ NINH XÁ</p><h1>Kết nối cộng đồng.<br/><em>Chung tay giữ gìn</em> khu dân cư.</h1><p className="hero-sub">Tiếp nhận thông tin, phản ánh về an ninh và trật tự đô thị để phối hợp xử lý đúng thẩm quyền.</p></div>
        <div className="hero-stamp"><span>AN TOÀN</span><b>·</b><span>VĂN MINH</span><b>·</b><span>KẾT NỐI</span></div>
      </section>

      <nav className="tabs">
        <button className={tab === 'public' ? 'active' : ''} onClick={() => {setTab('public');setNotice('')}}>Người dân</button>
        <button className={tab === 'admin' ? 'active' : ''} onClick={() => {setTab('admin');setNotice('')}}>Quản trị</button>
      </nav>

      {!isConfigured && <div className="alert warning">Ứng dụng chưa kết nối cơ sở dữ liệu. Hãy làm theo README để cấu hình Supabase trước khi nhận phản ánh thật.</div>}
      {notice && <div className="alert">{notice}</div>}

      {tab === 'public' ? <section className="content-grid">
        <div className="panel intro-panel">
          <p className="eyebrow">KÊNH TIẾP NHẬN PHẢN ÁNH</p><h2>Thông tin của anh/chị<br/>sẽ được tiếp nhận.</h2>
          <p>Hãy cung cấp nội dung và vị trí cụ thể. TDP sẽ xem xét, xác minh và phối hợp hoặc chuyển thông tin đến cơ quan có thẩm quyền.</p>
          <div className="notice-card"><strong>Trường hợp khẩn cấp</strong><p>Không chờ phản hồi trên website. Gọi 113 (công an), 114 (cứu hỏa), 115 (cấp cứu) khi phù hợp.</p></div>
          <div className="privacy-note"><span>⌑</span><p>Không đăng thông tin cá nhân, hình ảnh nhạy cảm hoặc cáo buộc chưa được kiểm chứng lên nơi công cộng. Chỉ cung cấp thông tin cần thiết trong biểu mẫu.</p></div>
        </div>
        <div className="panel form-panel">
          {sentCode ? <div className="success-state"><div className="check">✓</div><p className="eyebrow">ĐÃ GHI NHẬN YÊU CẦU</p><h2>Cảm ơn anh/chị.</h2><p>Mã tiếp nhận của anh/chị:</p><div className="code-box">{sentCode}</div><p className="small-muted">Hãy lưu mã này để đối chiếu khi liên hệ TDP. Đây chưa phải xác nhận kết luận hoặc thời hạn giải quyết.</p><button className="primary" onClick={() => setSentCode('')}>Gửi phản ánh khác</button></div> :
          <form onSubmit={submitReport}>
            <div className="form-heading"><h2>Gửi phản ánh</h2><span>* Thông tin bắt buộc</span></div>
            <label>Nhóm nội dung *</label><select name="category" required>{categories.map(c => <option key={c}>{c}</option>)}</select>
            <label>Địa điểm xảy ra sự việc *</label><input name="location" required minLength={3} placeholder="Ví dụ: ngõ..., gần nhà số..., khu vực..." />
            <label>Nội dung phản ánh *</label><textarea name="description" required minLength={15} rows={5} placeholder="Mô tả sự việc, thời điểm và tình trạng hiện tại. Tránh suy đoán hoặc nêu thông tin không kiểm chứng." />
            <label>Thông tin liên hệ (không bắt buộc)</label><input name="contact" placeholder="Số điện thoại hoặc cách liên hệ" />
            <p className="consent">Khi gửi, anh/chị xác nhận thông tin cung cấp là trung thực theo hiểu biết của mình và đồng ý để người được phân quyền tiếp nhận sử dụng nhằm xử lý phản ánh.</p>
            <button className="primary full" disabled={!isConfigured || busy}>{busy ? 'Đang gửi…' : 'Gửi phản ánh'}</button>
          </form>}
        </div>
      </section> : <section className="admin-area">
        {!sessionEmail ? <div className="panel login-panel"><p className="eyebrow">KHU VỰC NỘI BỘ</p><h2>Đăng nhập quản trị</h2><p className="muted">Chỉ tài khoản đã được cấp quyền mới xem được phản ánh.</p><form onSubmit={login}><label>Email quản trị</label><input type="email" value={email} onChange={e=>setEmail(e.target.value)} required/><label>Mật khẩu</label><input type="password" value={password} onChange={e=>setPassword(e.target.value)} required/><button className="primary full" disabled={!isConfigured || busy}>{busy ? 'Đang đăng nhập…' : 'Đăng nhập'}</button></form></div> :
        <div className="panel dashboard"><div className="dash-head"><div><p className="eyebrow">BẢNG ĐIỀU HÀNH</p><h2>Hộp thư phản ánh</h2><p className="muted">{sessionEmail}</p></div><button className="outline" onClick={logout}>Đăng xuất</button></div>
          <div className="dash-tools"><select value={filter} onChange={e=>setFilter(e.target.value)}><option value="all">Tất cả trạng thái</option>{statuses.map(s=><option value={s} key={s}>{statusLabels[s]}</option>)}</select><button className="outline" onClick={()=>void loadReports()}>Làm mới</button></div>
          {visibleReports.length === 0 ? <div className="empty">Chưa có phản ánh trong danh sách này.</div> : <div className="report-list">{visibleReports.map(r=><article className="report-card" key={r.id}><div className="report-top"><strong>{r.category}</strong><span>{new Date(r.created_at).toLocaleString('vi-VN')}</span></div><div className="report-code">{r.report_code}</div><p className="report-location">⌖ {r.location_text}</p><p>{r.description}</p>{r.contact && <p className="contact">Liên hệ: {r.contact}</p>}<div className="status-row"><label>Trạng thái xử lý</label><select value={r.status} onChange={e=>void updateStatus(r.id,e.target.value as ReportStatus)}>{statuses.map(s=><option value={s} key={s}>{statusLabels[s]}</option>)}</select></div></article>)}</div>}
        </div>}
      </section>}
    </main>
    <footer><span>NINH XÁ SỐ · BẢN THỬ NGHIỆM 0.1</span><span>Tiếp nhận và phối hợp xử lý đúng thẩm quyền</span></footer>
  </div>
}

import { useEffect, useMemo, useState } from 'react'
import { supabase } from './lib'
import DescriptionTextarea from './DescriptionTextarea'

type Contact = {
  id: string
  group: 'report' | 'emergency'
  name: string
  description: string
  phone: string
  color: 'red' | 'green' | 'gold' | 'blue'
  icon: string
}
type HubContent = {
  eyebrow: string
  title: string
  description: string
  guidanceTitle: string
  guidanceItems: string[]
  emergencyTitle: string
  emergencyText: string
  privacyText: string
  channelsTitle: string
  channelsDescription: string
  channels: Contact[]
  warningText: string
}
const defaults: HubContent = {
  eyebrow: 'KÊNH TIẾP NHẬN THÔNG TIN, PHẢN ÁNH',
  title: 'Lắng nghe ý kiến, cùng xây dựng Ninh Xá.',
  description: 'Kênh này tiếp nhận thông tin về an ninh, trật tự, vệ sinh môi trường, trật tự đô thị và các vấn đề dân sinh tại địa phương. TDP ghi nhận, rà soát, xác minh bước đầu; đồng thời phối hợp hoặc chuyển thông tin đến cơ quan có thẩm quyền khi cần thiết.',
  guidanceTitle: 'Cách gửi phản ánh hiệu quả',
  guidanceItems: [
    'Chọn đúng lĩnh vực và ghi rõ địa điểm xảy ra sự việc.',
    'Trình bày khách quan: nêu thời gian, diễn biến và tình trạng hiện tại; đính kèm hình ảnh nếu có.',
    'Lưu mã tiếp nhận và mã bí mật sau khi gửi để tra cứu, theo dõi thông tin phản ánh.'
  ],
  emergencyTitle: 'Trường hợp khẩn cấp',
  emergencyText: 'Không chờ phản hồi qua kênh trực tuyến. Gọi 113 khi cần hỗ trợ về an ninh, trật tự; 114 khi xảy ra cháy, sự cố cứu nạn; 115 khi cần cấp cứu y tế.',
  privacyText: 'Vui lòng chỉ cung cấp thông tin cần thiết. Không đăng tải công khai dữ liệu cá nhân, hình ảnh nhạy cảm hoặc nội dung quy kết khi chưa được kiểm chứng. Hãy mô tả sự việc bằng thông tin cụ thể, khách quan.',
  channelsTitle: 'Liên hệ và tiếp nhận trực tiếp',
  channelsDescription: 'Chọn đúng đầu mối để được hướng dẫn hoặc hỗ trợ kịp thời.',
  channels: [
    { id: 'emergency-police', group: 'emergency', name: 'Công an', description: 'An ninh, trật tự', phone: '113', color: 'red', icon: '🛡️' },
    { id: 'emergency-fire', group: 'emergency', name: 'PCCC và cứu nạn', description: 'Cháy, sự cố cứu nạn', phone: '114', color: 'red', icon: '🔥' },
    { id: 'emergency-medical', group: 'emergency', name: 'Cấp cứu y tế', description: 'Cấp cứu y tế khẩn cấp', phone: '115', color: 'green', icon: '✚' }
  ],
  warningText: 'Chỉ sử dụng các số khẩn cấp cho tình huống cần hỗ trợ khẩn cấp thực sự.'
}
const colors = ['red', 'green', 'gold', 'blue'] as const
function normalize(raw: unknown): HubContent {
  if (!raw || typeof raw !== 'object') return defaults
  const value = raw as Partial<HubContent>
  return {
    ...defaults,
    ...value,
    guidanceItems: Array.isArray(value.guidanceItems) ? value.guidanceItems : defaults.guidanceItems,
    channels: Array.isArray(value.channels) ? value.channels : defaults.channels
  }
}
function tel(phone: string) {
  return phone.replace(/[^+0-9,;]/g, '')
}

export default function ContactHub({ mode = 'public' }: { mode?: 'public' | 'admin' }) {
  const [content, setContent] = useState<HubContent>(defaults)
  const [draft, setDraft] = useState<HubContent>(defaults)
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [message, setMessage] = useState('')
  const [preview, setPreview] = useState(false)
  const [editorTab, setEditorTab] = useState<'overview' | 'guidance' | 'emergency' | 'reports' | 'emergencyContacts'>('overview')
  const [loadError, setLoadError] = useState(false)
  const isAdmin = mode === 'admin'

  async function loadContent() {
    if (!supabase) { setLoading(false); setLoadError(true); return }
    setLoading(true)
    const { data, error } = await supabase.from('contact_hub_content').select('content').eq('id', 1).maybeSingle()
    if (error) {
      setLoadError(true)
      setMessage('Chưa tải được nội dung từ máy chủ. Vui lòng thử tải lại.')
    } else {
      const next = normalize(data?.content)
      setContent(next)
      setDraft(next)
      setLoadError(false)
      setMessage('')
    }
    setLoading(false)
  }
  useEffect(() => { void loadContent() }, [])

  const displayContent = isAdmin && preview ? draft : content
  const reportContacts = useMemo(() => displayContent.channels.filter(item => item.group === 'report'), [displayContent.channels])
  const emergencyContacts = useMemo(() => displayContent.channels.filter(item => item.group === 'emergency'), [displayContent.channels])

  function update<K extends keyof HubContent>(key: K, value: HubContent[K]) {
    setDraft(previous => ({ ...previous, [key]: value }))
  }
  function updateContact(id: string, key: keyof Contact, value: string) {
    setDraft(previous => ({
      ...previous,
      channels: previous.channels.map(item => item.id === id ? { ...item, [key]: value } as Contact : item)
    }))
  }
  function addContact(group: Contact['group']) {
    setDraft(previous => ({
      ...previous,
      channels: [...previous.channels, {
        id: crypto.randomUUID(), group, name: '', description: '', phone: '',
        color: group === 'emergency' ? 'red' : 'blue', icon: group === 'emergency' ? '☎️' : '📞'
      }]
    }))
  }
  function removeContact(id: string) {
    if (!window.confirm('Xóa đầu mối liên hệ này khỏi nội dung công khai?')) return
    setDraft(previous => ({ ...previous, channels: previous.channels.filter(item => item.id !== id) }))
  }
  async function save() {
    if (!supabase || saving) return
    const invalid = draft.channels.some(item => !item.name.trim() || !item.phone.trim() || !tel(item.phone))
    if (invalid) { setMessage('Mỗi đầu mối cần có tên và số điện thoại hợp lệ trước khi lưu.'); return }
    if (!window.confirm('Xuất bản nội dung hiện tại lên trang người dân? Hãy kiểm tra kỹ các số điện thoại trước khi xác nhận.')) return
    setSaving(true)
    setMessage('')
    try {
      const { data: userData, error: userError } = await supabase.auth.getUser()
      if (userError || !userData.user) throw new Error('Phiên đăng nhập đã hết hạn.')
      const { error } = await supabase.from('contact_hub_content').upsert({
        id: 1, content: draft, updated_by: userData.user.id, updated_at: new Date().toISOString()
      })
      if (error) throw error
      setContent(draft)
      setMessage('Đã lưu và cập nhật nội dung công khai.')
    } catch (error) {
      setMessage(error instanceof Error ? error.message : 'Lưu thất bại. Hãy kiểm tra quyền quản trị và kết nối.')
    } finally { setSaving(false) }
  }

  if (loading) return <div className="panel"><p className="muted">Đang tải nội dung kênh liên hệ…</p></div>
  if (loadError && !isAdmin) return <div className="notice-card"><strong>Chưa tải được thông tin liên hệ</strong><p>Vui lòng thử lại khi kết nối ổn định. Nếu là tình huống nguy hiểm, hãy gọi số khẩn cấp đã biết tại địa phương.</p><button className="outline" onClick={() => void loadContent()}>Thử tải lại</button></div>

  if (isAdmin && !preview) return <section className="panel contact-editor">
    <div className="dash-head"><div><p className="eyebrow">QUẢN TRỊ NỘI DUNG</p><h2>Kênh tiếp nhận và liên hệ</h2><p className="muted">Chỉnh sửa từng nhóm nội dung theo tab. Thay đổi chỉ có hiệu lực sau khi anh nhấn xuất bản.</p></div><button className="outline" onClick={() => void loadContent()}>Tải lại</button></div>
    {message && <p className="alert" role="status">{message}</p>}
    <div className="contact-editor-tabs" role="tablist" aria-label="Nhóm nội dung kênh liên hệ">
      <button type="button" role="tab" aria-selected={editorTab === 'overview'} className={editorTab === 'overview' ? 'active' : ''} onClick={() => setEditorTab('overview')}>Thông tin chung</button>
      <button type="button" role="tab" aria-selected={editorTab === 'guidance'} className={editorTab === 'guidance' ? 'active' : ''} onClick={() => setEditorTab('guidance')}>Hướng dẫn phản ánh</button>
      <button type="button" role="tab" aria-selected={editorTab === 'emergency'} className={editorTab === 'emergency' ? 'active' : ''} onClick={() => setEditorTab('emergency')}>Trường hợp khẩn cấp</button>
      <button type="button" role="tab" aria-selected={editorTab === 'reports'} className={editorTab === 'reports' ? 'active' : ''} onClick={() => setEditorTab('reports')}>Đầu mối phản ánh</button>
      <button type="button" role="tab" aria-selected={editorTab === 'emergencyContacts'} className={editorTab === 'emergencyContacts' ? 'active' : ''} onClick={() => setEditorTab('emergencyContacts')}>Số khẩn cấp</button>
    </div>
    <div className="contact-editor-tab-panel" role="tabpanel">
      {editorTab === 'overview' && <div className="contact-editor-grid">
        <label>Nhãn khu vực<input value={draft.eyebrow} onChange={e => update('eyebrow', e.target.value)} /></label>
        <label>Tiêu đề chính<input value={draft.title} onChange={e => update('title', e.target.value)} /></label>
        <label className="wide">Mô tả kênh tiếp nhận<DescriptionTextarea rows={4} value={draft.description} onChange={e => update('description', e.target.value)} /></label>
        <label>Tiêu đề khu vực liên hệ<input value={draft.channelsTitle} onChange={e => update('channelsTitle', e.target.value)} /></label>
        <label>Mô tả khu vực liên hệ<DescriptionTextarea rows={2} value={draft.channelsDescription} onChange={e => update('channelsDescription', e.target.value)} /></label>
      </div>}
      {editorTab === 'guidance' && <div className="contact-editor-grid">
        <label className="wide">Tiêu đề hướng dẫn<input value={draft.guidanceTitle} onChange={e => update('guidanceTitle', e.target.value)} /></label>
        <div className="wide"><strong>Các bước hướng dẫn</strong>{draft.guidanceItems.map((item, index) => <div className="contact-editor-row" key={index}><DescriptionTextarea rows={2} value={item} onChange={e => update('guidanceItems', draft.guidanceItems.map((v, i) => i === index ? e.target.value : v))} /><button className="outline danger-outline" onClick={() => update('guidanceItems', draft.guidanceItems.filter((_, i) => i !== index))}>Xóa bước</button></div>)}<button className="outline" onClick={() => update('guidanceItems', [...draft.guidanceItems, ''])}>+ Thêm bước hướng dẫn</button></div>
        <label className="wide">Lưu ý về quyền riêng tư<DescriptionTextarea rows={4} value={draft.privacyText} onChange={e => update('privacyText', e.target.value)} /></label>
      </div>}
      {editorTab === 'emergency' && <div className="contact-editor-grid">
        <label className="wide">Tiêu đề trường hợp khẩn cấp<input value={draft.emergencyTitle} onChange={e => update('emergencyTitle', e.target.value)} /></label>
        <label className="wide">Nội dung hướng dẫn khẩn cấp<DescriptionTextarea rows={5} value={draft.emergencyText} onChange={e => update('emergencyText', e.target.value)} /></label>
        <label className="wide">Cảnh báo cuối khu vực liên hệ<DescriptionTextarea rows={2} value={draft.warningText} onChange={e => update('warningText', e.target.value)} /></label>
      </div>}
      {editorTab === 'reports' && <div className="contact-editor-list">
        <div className="dash-head"><div><h3>Đầu mối tiếp nhận phản ánh</h3><p className="muted">Quản lý các cán bộ hoặc bộ phận phụ trách tiếp nhận phản ánh dân sinh.</p></div><button className="primary" onClick={() => addContact('report')}>+ Thêm đầu mối</button></div>
        {draft.channels.filter(item => item.group === 'report').map(item => <ContactEditorCard key={item.id} item={item} updateContact={updateContact} removeContact={removeContact} />)}
        {draft.channels.every(item => item.group !== 'report') && <p className="empty">Chưa có đầu mối tiếp nhận phản ánh trực tiếp.</p>}
      </div>}
      {editorTab === 'emergencyContacts' && <div className="contact-editor-list">
        <div className="dash-head"><div><h3>Danh bạ liên hệ khẩn cấp</h3><p className="muted">Kiểm tra tính chính xác và phạm vi phục vụ trước khi công khai các số điện thoại.</p></div><button className="primary" onClick={() => addContact('emergency')}>+ Thêm số khẩn cấp</button></div>
        {draft.channels.filter(item => item.group === 'emergency').map(item => <ContactEditorCard key={item.id} item={item} updateContact={updateContact} removeContact={removeContact} />)}
        {draft.channels.every(item => item.group !== 'emergency') && <p className="empty">Chưa có số liên hệ khẩn cấp.</p>}
      </div>}
    </div>
    <div className="contact-editor-actions"><button className="outline" onClick={() => { setDraft(content); setMessage('Đã hủy các thay đổi chưa lưu.') }}>Hủy thay đổi</button><button className="outline" onClick={() => setPreview(true)}>Xem trước giao diện</button><button className="primary" disabled={saving} onClick={() => void save()}>{saving ? 'Đang lưu…' : 'Lưu và xuất bản'}</button></div>
  </section>

  return <section className={isAdmin ? 'contact-preview' : 'contact-public'}>
    {isAdmin && <div className="contact-preview-bar"><strong>Xem trước nội dung</strong><button className="outline" onClick={() => setPreview(false)}>Quay lại chỉnh sửa</button></div>}
    <div className="panel intro-panel">
      <p className="eyebrow">{displayContent.eyebrow}</p><h2>{displayContent.title.replace(/xây\s+dựng/gi, match => match.replace(/\s+/, '\u00a0'))}</h2><p>{displayContent.description}</p>
      <div className="notice-card"><strong>{displayContent.guidanceTitle}</strong>{displayContent.guidanceItems.map((item, index) => <p key={index}><b>{index + 1}.</b> {item}</p>)}</div>
      <div className="notice-card"><strong>{displayContent.emergencyTitle}</strong><p>{displayContent.emergencyText}</p></div>
      <div className="privacy-note"><span aria-hidden="true">•</span><p>{displayContent.privacyText}</p></div>
    </div>
    {(reportContacts.length > 0 || emergencyContacts.length > 0) && <div className="panel contact-cards-panel">
      <p className="eyebrow">KẾT NỐI TRỰC TIẾP</p><h2>{displayContent.channelsTitle}</h2><p className="muted">{displayContent.channelsDescription}</p>
      {reportContacts.length > 0 && <><h3>Đầu mối tiếp nhận phản ánh</h3><div className="contact-card-list">{reportContacts.map(item => <ContactCard key={item.id} item={item} preview={isAdmin} />)}</div></>}
      {emergencyContacts.length > 0 && <><h3>Liên hệ khẩn cấp</h3><div className="contact-card-list">{emergencyContacts.map(item => <ContactCard key={item.id} item={item} preview={isAdmin} />)}</div></>}
      <div className="contact-warning">⚠️ {displayContent.warningText}</div>
    </div>}
  </section>
}

function ContactEditorCard({ item, updateContact, removeContact }: {
  item: Contact
  updateContact: (id: string, key: keyof Contact, value: string) => void
  removeContact: (id: string) => void
}) {
  return <div className="contact-edit-card">
    <div className="contact-edit-heading"><strong>{item.name || 'Đầu mối mới'}</strong><button className="outline danger-outline" onClick={() => removeContact(item.id)}>Xóa đầu mối</button></div>
    <div className="contact-editor-grid">
      <label>Tên đơn vị / đầu mối<input value={item.name} onChange={e => updateContact(item.id, 'name', e.target.value)} /><small className="field-help">Ví dụ: Tổ trưởng TDP</small></label>
      <label>Số điện thoại<input type="tel" value={item.phone} onChange={e => updateContact(item.id, 'phone', e.target.value)} /><small className="field-help">Nhập số điện thoại</small></label>
      <label>Mô tả chức năng<DescriptionTextarea rows={2} value={item.description} onChange={e => updateContact(item.id, 'description', e.target.value)} /><small className="field-help">Ví dụ: Tiếp nhận phản ánh dân sinh</small></label>
      <label>Biểu tượng (emoji)<input value={item.icon} onChange={e => updateContact(item.id, 'icon', e.target.value)} maxLength={8} /></label>
      <label>Màu sắc<select value={item.color} onChange={e => updateContact(item.id, 'color', e.target.value)}>{colors.map(color => <option key={color} value={color}>{color === 'red' ? 'Đỏ' : color === 'green' ? 'Xanh lá' : color === 'gold' ? 'Vàng' : 'Xanh dương'}</option>)}</select></label>
    </div>
  </div>
}
function ContactCard({ item, preview }: { item: Contact; preview: boolean }) {
  const number = tel(item.phone)
  return <a className={`contact-call-card contact-${item.color}`} href={preview ? undefined : `tel:${number}`} onClick={preview ? event => event.preventDefault() : undefined} aria-label={`${item.name}, gọi ${item.phone}`}>
    <span className="contact-call-icon" aria-hidden="true">{item.icon || '☎️'}</span>
    <span className="contact-call-copy"><strong>{item.name}</strong><small>{item.description}</small></span>
    <span className="contact-call-action"><strong>{item.phone}</strong><small>☎ Gọi ngay</small></span>
  </a>
}

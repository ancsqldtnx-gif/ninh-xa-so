import { useEffect, useState, type FormEvent } from 'react'
import { supabase } from './lib'
import './work-items.css'

const categories = ['An ninh, trật tự', 'Phòng cháy, chữa cháy', 'Vệ sinh môi trường', 'Trật tự đô thị', 'Giao thông', 'Đường, điện, thoát nước', 'Khác']
const priorities = ['Thấp', 'Bình thường', 'Cao', 'Khẩn cấp']
const statuses = ['Chưa xử lý', 'Đang xử lý', 'Chờ phối hợp', 'Đã hoàn thành', 'Đã hủy']

type Attachment = { path: string; name: string; mime_type: string; size: number }
type WorkItem = {
  id: string
  work_code: string
  report_id: string | null
  title: string
  category: string
  location_text: string
  description: string
  priority: string
  assignee: string
  due_date: string | null
  status: string
  attachments: Attachment[] | null
  created_at: string
  updated_at: string
}
type Activity = { id: number; event_type: string; summary: string; details: Record<string, unknown>; actor_label: string | null; created_at: string }

type Props = { reportId?: string; reportCode?: string; standalone?: boolean }

function newWorkCode() {
  return 'CV-NXS-' + Date.now().toString(36).toUpperCase() + '-' + crypto.randomUUID().slice(0, 6).toUpperCase()
}

function WorkItems({ reportId, reportCode, standalone = false }: Props) {
  const [items, setItems] = useState<WorkItem[]>([])
  const [loading, setLoading] = useState(true)
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)
  const [formOpen, setFormOpen] = useState(false)
  const [editingId, setEditingId] = useState<string | null>(null)
  const [title, setTitle] = useState('')
  const [category, setCategory] = useState(categories[0])
  const [location, setLocation] = useState('')
  const [description, setDescription] = useState('')
  const [priority, setPriority] = useState('Bình thường')
  const [assignee, setAssignee] = useState('')
  const [dueDate, setDueDate] = useState('')
  const [status, setStatus] = useState('Chưa xử lý')
  const [selectedFiles, setSelectedFiles] = useState<File[]>([])
  const [activities, setActivities] = useState<Record<string, Activity[]>>({})
  const [expandedHistory, setExpandedHistory] = useState<string | null>(null)
  const [fileLinks, setFileLinks] = useState<Record<string, { name: string; url: string }[]>>({})
  const [statusBusy, setStatusBusy] = useState<string | null>(null)

  async function load() {
    if (!supabase) { setLoading(false); setMessage('Chưa kết nối cơ sở dữ liệu.'); return }
    setLoading(true)
    let query = supabase.from('work_items').select('id,work_code,report_id,title,category,location_text,description,priority,assignee,due_date,status,attachments,created_at,updated_at').order('created_at', { ascending: false }).limit(100)
    query = standalone ? query.is('report_id', null) : query.eq('report_id', reportId!)
    const { data, error } = await query
    if (error) setMessage('Chưa tải được công việc. Cần kiểm tra migration và quyền quản trị.')
    else { setItems((data ?? []) as WorkItem[]); setMessage('') }
    setLoading(false)
  }

  useEffect(() => { void load() }, [reportId, standalone])

  function resetForm() {
    setEditingId(null); setTitle(''); setCategory(categories[0]); setLocation(''); setDescription('')
    setPriority('Bình thường'); setAssignee(''); setDueDate(''); setStatus('Chưa xử lý'); setSelectedFiles([])
  }

  function editItem(item: WorkItem) {
    setEditingId(item.id); setTitle(item.title); setCategory(item.category); setLocation(item.location_text)
    setDescription(item.description); setPriority(item.priority); setAssignee(item.assignee)
    setDueDate(item.due_date ?? ''); setStatus(item.status); setSelectedFiles([]); setFormOpen(true)
  }

  async function uploadFiles(itemId: string, workCode: string, current: Attachment[]) {
    if (!supabase || selectedFiles.length === 0) return current
    const added: Attachment[] = []
    let failed = 0
    for (const file of selectedFiles) {
      const safeName = file.name.replace(/[^\p{L}\p{N}._-]/gu, '_').slice(0, 100) || 'tep-dinh-kem'
      const path = workCode + '/' + crypto.randomUUID() + '-' + safeName
      const { error } = await supabase.storage.from('work-item-files').upload(path, file, { contentType: file.type, upsert: false })
      if (error) failed += 1
      else added.push({ path, name: file.name, mime_type: file.type, size: file.size })
    }
    if (added.length) {
      const next = [...current, ...added]
      const { error } = await supabase.from('work_items').update({ attachments: next }).eq('id', itemId)
      if (error) { setMessage('Đã lưu công việc nhưng chưa cập nhật được danh sách tệp đính kèm. Cần kiểm tra lại tệp đã tải lên.'); return current }
      if (failed) setMessage('Công việc đã lưu; có ' + failed + ' tệp chưa tải lên được.')
      return next
    }
    if (failed) setMessage('Công việc đã lưu nhưng tệp đính kèm chưa tải lên được.')
    return current
  }

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || busy) return
    if (title.trim().length < 3 || location.trim().length < 3 || description.trim().length < 15) {
      setMessage('Tên công việc tối thiểu 3 ký tự, địa điểm 3 ký tự và mô tả hiện trạng 15 ký tự.')
      return
    }
    if (selectedFiles.length + (editingId ? (items.find(item => item.id === editingId)?.attachments?.length ?? 0) : 0) > 5) {
      setMessage('Mỗi công việc được đính kèm tối đa 5 tệp.')
      return
    }
    setBusy(true); setMessage('')
    try {
      let saved: WorkItem
      if (editingId) {
        const current = items.find(item => item.id === editingId)
        const { data, error } = await supabase.from('work_items').update({
          title: title.trim(), category, location_text: location.trim(), description: description.trim(),
          priority, assignee: assignee.trim(), due_date: dueDate || null, status
        }).eq('id', editingId).select('id,work_code,report_id,title,category,location_text,description,priority,assignee,due_date,status,attachments,created_at,updated_at').single()
        if (error || !data) throw error ?? new Error('Không lưu được')
        saved = data as WorkItem
        saved.attachments = await uploadFiles(saved.id, saved.work_code, current?.attachments ?? [])
        if (!selectedFiles.length) setMessage('Đã cập nhật công việc và ghi nhận lịch sử.')
      } else {
        const workCode = newWorkCode()
        const { data, error } = await supabase.from('work_items').insert({
          work_code: workCode, report_id: reportId ?? null, title: title.trim(), category,
          location_text: location.trim(), description: description.trim(), priority,
          assignee: assignee.trim(), due_date: dueDate || null, status
        }).select('id,work_code,report_id,title,category,location_text,description,priority,assignee,due_date,status,attachments,created_at,updated_at').single()
        if (error || !data) throw error ?? new Error('Không tạo được công việc')
        saved = data as WorkItem
        saved.attachments = await uploadFiles(saved.id, saved.work_code, [])
        if (!selectedFiles.length) setMessage('Đã tạo công việc ' + saved.work_code + (reportCode ? ' và liên kết với phản ánh ' + reportCode + '.' : '.'))
      }
      setItems(current => editingId ? current.map(item => item.id === saved.id ? saved : item) : [saved, ...current])
      resetForm(); setFormOpen(false)
    } catch {
      setMessage('Chưa lưu được công việc. Kiểm tra kết nối, migration và quyền quản trị; làm mới danh sách để xác nhận.')
    } finally { setBusy(false) }
  }

  async function changeStatus(item: WorkItem, nextStatus: string) {
    if (!supabase || statusBusy) return
    setStatusBusy(item.id); setMessage('')
    const { data, error } = await supabase.from('work_items').update({ status: nextStatus })
      .eq('id', item.id).select('id,status,updated_at').single()
    if (error || !data) setMessage('Không cập nhật được trạng thái công việc.')
    else setItems(current => current.map(value => value.id === item.id ? { ...value, status: data.status, updated_at: data.updated_at } : value))
    setStatusBusy(null)
  }

  async function toggleHistory(item: WorkItem) {
    if (expandedHistory === item.id) { setExpandedHistory(null); return }
    if (!supabase) return
    const { data, error } = await supabase.from('work_item_activity')
      .select('id,event_type,summary,details,actor_label,created_at')
      .eq('work_item_id', item.id).order('created_at', { ascending: true }).limit(300)
    if (error) setMessage('Không tải được lịch sử công việc.')
    else { setActivities(current => ({ ...current, [item.id]: (data ?? []) as Activity[] })); setExpandedHistory(item.id) }
  }

  async function loadFiles(item: WorkItem) {
    if (!supabase) return
    if (fileLinks[item.id]) { setFileLinks(current => { const next = { ...current }; delete next[item.id]; return next }); return }
    const attachments = item.attachments ?? []
    if (!attachments.length) { setMessage('Công việc này chưa có tệp đính kèm.'); return }
    const { data, error } = await supabase.storage.from('work-item-files').createSignedUrls(attachments.map(file => file.path), 300)
    if (error) { setMessage('Không mở được tệp đính kèm. Kiểm tra quyền quản trị Storage.'); return }
    setFileLinks(current => ({ ...current, [item.id]: (data ?? []).flatMap((entry, index) => entry.signedUrl ? [{ name: attachments[index].name, url: entry.signedUrl }] : []) }))
  }

  return <section className={standalone ? 'work-items-standalone' : 'work-items-related'}>
    {standalone ? <div className="work-items-heading"><div><h3>Công việc độc lập</h3><p>Công việc do Ban quản trị chủ động tạo, không gắn với phản ánh của người dân.</p></div><button type="button" className="outline" onClick={() => void load()}>Làm mới</button></div> :
      <div className="work-items-related-heading"><strong>Công việc liên quan</strong><span>{items.length} công việc</span></div>}
    {message && <p className="work-items-message" role="status">{message}</p>}
    <div className="work-items-actions"><button type="button" className="outline" onClick={() => { resetForm(); setFormOpen(value => !value) }}>{formOpen ? 'Đóng biểu mẫu' : '+ Tạo công việc'}</button>{!standalone && <button type="button" className="work-items-refresh" onClick={() => void load()}>Làm mới</button>}</div>
    {formOpen && <form className="work-item-form" onSubmit={save}>
      <div className="work-item-form-heading"><strong>{editingId ? 'Chỉnh sửa công việc' : standalone ? 'Tạo công việc độc lập' : 'Tạo công việc liên quan'}</strong>{reportCode && <span>Liên kết phản ánh: {reportCode}</span>}</div>
      <label>Tên công việc / nội dung chính *
        <input value={title} onChange={event => setTitle(event.target.value)} minLength={3} maxLength={180} required placeholder="Ví dụ: Kiểm tra, thay bóng đèn tại vị trí B" />
      </label>
      <div className="work-item-form-grid">
        <label>Lĩnh vực *
          <select value={category} onChange={event => setCategory(event.target.value)}>{categories.map(value => <option key={value}>{value}</option>)}</select>
        </label>
        <label>Mức độ ưu tiên
          <select value={priority} onChange={event => setPriority(event.target.value)}>{priorities.map(value => <option key={value}>{value}</option>)}</select>
        </label>
      </div>
      <label>Địa điểm cụ thể *
        <input value={location} onChange={event => setLocation(event.target.value)} minLength={3} maxLength={500} required placeholder="Ghi rõ đường, ngõ, số nhà hoặc vị trí dễ nhận biết" />
      </label>
      <label>Mô tả hiện trạng / yêu cầu xử lý *
        <textarea value={description} onChange={event => setDescription(event.target.value)} rows={4} minLength={15} maxLength={3000} required placeholder="Nêu tình trạng thực tế, việc cần làm, yêu cầu đầu ra và thông tin đã xác minh." />
      </label>
      <label>Hình ảnh, tài liệu minh họa
        <input type="file" accept="image/jpeg,image/png,image/webp,application/pdf" multiple onChange={event => {
          const files = Array.from(event.target.files ?? [])
          const existing = editingId ? (items.find(item => item.id === editingId)?.attachments?.length ?? 0) : 0
          if (files.length + existing > 5) { setMessage('Tối đa 5 tệp cho mỗi công việc.'); event.target.value = ''; setSelectedFiles([]); return }
          if (files.some(file => !['image/jpeg','image/png','image/webp','application/pdf'].includes(file.type) || file.size > 10 * 1024 * 1024)) {
            setMessage('Chỉ nhận JPG, PNG, WebP hoặc PDF; tối đa 10 MB mỗi tệp.'); event.target.value = ''; setSelectedFiles([]); return
          }
          setSelectedFiles(files); setMessage('')
        }} />
        <small>Tối đa 5 tệp, JPG/PNG/WebP/PDF, không quá 10 MB mỗi tệp.</small>
        {selectedFiles.length > 0 && <small>Đã chọn: {selectedFiles.map(file => file.name).join(', ')}</small>}
      </label>
      <div className="work-item-form-grid">
        <label>Người thực hiện / phụ trách
          <input value={assignee} onChange={event => setAssignee(event.target.value)} maxLength={160} placeholder="Nhập tên người hoặc đơn vị được giao" />
        </label>
        <label>Thời hạn hoàn thành
          <input type="date" value={dueDate} onChange={event => setDueDate(event.target.value)} />
        </label>
      </div>
      <label>Trạng thái công việc
        <select value={status} onChange={event => setStatus(event.target.value)}>{statuses.map(value => <option key={value}>{value}</option>)}</select>
      </label>
      <div className="work-item-form-actions"><button type="submit" className="primary" disabled={busy}>{busy ? 'Đang lưu…' : editingId ? 'Lưu thay đổi' : 'Tạo công việc'}</button><button type="button" className="outline" disabled={busy} onClick={() => { resetForm(); setFormOpen(false) }}>Hủy</button></div>
    </form>}
    {loading ? <p className="muted">Đang tải công việc…</p> : items.length === 0 ? <div className="work-items-empty">{standalone ? 'Chưa có công việc độc lập.' : 'Chưa có công việc nào liên kết với phản ánh này.'}</div> :
      <div className="work-items-list">{items.map(item => <article className="work-item-card" key={item.id}>
        <div className="work-item-card-head"><div><strong>{item.title}</strong><small>{item.work_code} · {item.category}</small></div><span className={'work-item-priority priority-' + item.priority}>{item.priority}</span></div>
        <p className="work-item-location">⌖ {item.location_text}</p>
        <p className="work-item-description">{item.description}</p>
        <div className="work-item-meta"><span>Phụ trách: {item.assignee || 'Chưa phân công'}</span><span>Hạn: {item.due_date ? new Date(item.due_date + 'T00:00:00').toLocaleDateString('vi-VN') : 'Chưa đặt'}</span></div>
        <div className="work-item-controls"><label>Trạng thái <select value={item.status} disabled={statusBusy === item.id} onChange={event => void changeStatus(item, event.target.value)}>{statuses.map(value => <option key={value}>{value}</option>)}</select></label><button type="button" className="outline" onClick={() => editItem(item)}>Chỉnh sửa</button><button type="button" className="outline" onClick={() => void toggleHistory(item)}>{expandedHistory === item.id ? 'Ẩn lịch sử' : 'Lịch sử'}</button><button type="button" className="outline" onClick={() => void loadFiles(item)}>{fileLinks[item.id] ? 'Ẩn tệp' : 'Tệp đính kèm (' + (item.attachments?.length ?? 0) + ')'}</button></div>
        {fileLinks[item.id] && <div className="work-item-file-links">{fileLinks[item.id].map(file => <a href={file.url} target="_blank" rel="noreferrer" key={file.url}>{file.name}</a>)}</div>}
        {expandedHistory === item.id && <ol className="work-item-history">{(activities[item.id] ?? []).map(activity => <li key={activity.id}><strong>{activity.summary}</strong><small>{new Date(activity.created_at).toLocaleString('vi-VN')} · {activity.actor_label || 'Hệ thống'}</small>{typeof activity.details.note === 'string' && <p>{activity.details.note}</p>}</li>)}</ol>}
      </article>)}</div>}
  </section>
}

export function ReportWorkItems({ reportId, reportCode }: { reportId: string; reportCode: string }) {
  const [open, setOpen] = useState(false)
  return <div className="work-items-tab">
    <button type="button" className="work-items-tab-trigger" aria-expanded={open} onClick={() => setOpen(value => !value)}>
      <span>Công việc liên quan</span><span className="work-items-tab-indicator">{open ? '−' : '+'}</span>
    </button>
    {open && <WorkItems reportId={reportId} reportCode={reportCode} />}
  </div>
}

export function StandaloneWorkItems() {
  return <WorkItems standalone />
}

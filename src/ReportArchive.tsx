import { useEffect, useState, type CSSProperties } from 'react'
import { supabase, type Report } from './lib'
import ReportImages from './ReportImages'

type Activity = {
  id: number
  event_type: string
  summary: string
  details: Record<string, unknown>
  actor_label: string | null
  created_at: string
}

// Calendar years, matching PostgreSQL's handling of leap-day anniversaries.
function retentionDeadline(archivedAt: string): Date {
  const date = new Date(archivedAt)
  const day = date.getUTCDate()
  const month = date.getUTCMonth()
  date.setUTCDate(1)
  date.setUTCFullYear(date.getUTCFullYear() + 10)
  const lastDay = new Date(Date.UTC(date.getUTCFullYear(), month + 1, 0)).getUTCDate()
  date.setUTCDate(Math.min(day, lastDay))
  return date
}

const panelStyle: CSSProperties = { marginTop: 12, padding: 12, border: '1px solid #dbe3e7', borderRadius: 12, background: '#f8fafb' }
const buttonStyle: React.CSSProperties = { border: '1px solid #9aabb5', borderRadius: 8, padding: '8px 12px', background: '#fff', cursor: 'pointer' }

function ActivityList({ reportId }: { reportId: string }) {
  const [items, setItems] = useState<Activity[]>([])
  const [note, setNote] = useState('')
  const [workflowItems, setWorkflowItems] = useState<Array<{id:number;assignee:string;implementer:string;collaborators:string;work_status:string;changed_at:string}>>([])
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)

  async function load() {
    if (!supabase) return
    const { data, error } = await supabase.from('report_activity')
      .select('id,event_type,summary,details,actor_label,created_at')
      .eq('report_id', reportId).order('created_at', { ascending: true }).limit(500)
    const { data: workflow, error: workflowError } = await supabase.from('report_workflow_history')
      .select('id,assignee,implementer,collaborators,work_status,changed_at')
      .eq('report_id', reportId).order('changed_at', { ascending: true }).limit(300)
    if (error || workflowError) setMessage('Chưa tải được đầy đủ lịch sử. Kiểm tra quyền quản trị hoặc migration.')
    else { setItems((data ?? []) as Activity[]); setWorkflowItems((workflow ?? []) as typeof workflowItems) }
  }
  useEffect(() => { void load() }, [reportId])

  const timeline = [
    ...items.map(item => ({ kind: 'activity' as const, timestamp: item.created_at, item })),
    ...workflowItems.map(item => ({ kind: 'workflow' as const, timestamp: item.changed_at, item }))
  ].sort((a, b) => new Date(a.timestamp).getTime() - new Date(b.timestamp).getTime())

  async function addNote() {
    if (!supabase || note.trim().length < 2 || busy) return
    setBusy(true); setMessage('')
    const { error } = await supabase.rpc('add_report_note', { p_report_id: reportId, p_note: note.trim() })
    if (error) setMessage('Chưa lưu được ghi chú. ' + error.message)
    else { setNote(''); setMessage('Đã lưu ghi chú vào lịch sử.'); await load() }
    setBusy(false)
  }

  return <div style={panelStyle}>
    <strong>Lịch sử xử lý</strong>
    {items.length === 0 && workflowItems.length === 0 ? <p className="muted">Chưa có sự kiện lịch sử.</p> : <ol style={{ paddingLeft: 20 }}>
      {timeline.map(entry => entry.kind === 'activity' ? <li key={'event-' + entry.item.id} style={{ margin: '10px 0' }}>
        <strong>{entry.item.summary}</strong>
        <div className="small-muted">{new Date(entry.item.created_at).toLocaleString('vi-VN')} · {entry.item.actor_label || 'Hệ thống'}</div>
        {typeof entry.item.details.note === 'string' && <p style={{ whiteSpace: 'pre-wrap' }}>{entry.item.details.note}</p>}
        {typeof entry.item.details.reason === 'string' && <p style={{ whiteSpace: 'pre-wrap' }}>Lý do: {entry.item.details.reason}</p>}
        {typeof entry.item.details.from === 'string' && typeof entry.item.details.to === 'string' && <p className="small-muted">{entry.item.details.from} → {entry.item.details.to}</p>}
        {entry.item.details.after !== undefined && entry.item.details.after !== null && typeof entry.item.details.after === 'object' && <p className="small-muted">Thông tin mới: {JSON.stringify(entry.item.details.after)}</p>}
      </li> : <li key={'workflow-' + entry.item.id} style={{ margin: '10px 0' }}><strong>Cập nhật phân công / tiến độ</strong><div className="small-muted">{new Date(entry.item.changed_at).toLocaleString('vi-VN')} · Quản trị viên</div><p>Người phụ trách: {entry.item.assignee || 'Chưa phân công'} · Người thực hiện: {entry.item.implementer || 'Chưa phân công'}</p><p>Tiến độ: {entry.item.work_status || 'Chưa cập nhật'}</p>{entry.item.collaborators && <p>Phối hợp: {entry.item.collaborators}</p>}</li>)}
    </ol>}
    <label style={{ display: 'block', marginTop: 10 }}>Ghi chú cập nhật xử lý
      <textarea value={note} onChange={e => setNote(e.target.value)} rows={3} maxLength={2000} placeholder="Ghi lại kết quả xác minh, trao đổi hoặc công việc đã thực hiện…" style={{ width: '100%', marginTop: 6 }} />
    </label>
    <button type="button" style={buttonStyle} disabled={busy || note.trim().length < 2} onClick={() => void addNote()}>{busy ? 'Đang lưu…' : 'Lưu ghi chú vào lịch sử'}</button>
    {message && <p role="status" className="small-muted">{message}</p>}
  </div>
}

export function ReportHistory({ reportId }: { reportId: string }) {
  return <ActivityList reportId={reportId} />
}

export function ArchiveReportButton({ report, onArchived }: { report: Report; onArchived: () => void }) {
  const [busy, setBusy] = useState(false)
  async function archive() {
    if (!supabase || busy) return
    const reason = window.prompt('Ghi lý do đưa phản ánh ' + report.report_code + ' vào lưu trữ:')
    if (!reason || reason.trim().length < 3) return
    if (!window.confirm('Chỉ lưu trữ hồ sơ đã hoàn thành. Xác nhận đưa ' + report.report_code + ' khỏi Hộp thư phản ánh?')) return
    setBusy(true)
    const { error } = await supabase.rpc('archive_report', { p_report_id: report.id, p_reason: reason.trim() })
    setBusy(false)
    if (error) window.alert('Không lưu trữ được: ' + error.message)
    else { window.alert('Đã chuyển hồ sơ vào Lưu trữ phản ánh.'); onArchived() }
  }
  if (report.status !== 'resolved') return null
  return <button type="button" style={buttonStyle} disabled={busy} onClick={() => void archive()}>{busy ? 'Đang lưu trữ…' : 'Đưa vào lưu trữ'}</button>
}

type ArchivedReport = Report & { archived_at: string; archived_by: string | null; archive_reason: string | null }

export default function ReportArchivePanel({ onChanged }: { onChanged: () => void }) {
  const [items, setItems] = useState<ArchivedReport[]>([])
  const [assignments, setAssignments] = useState<Record<string, { assignee: string; collaborators: string; work_status: string }>>({})
  const [selected, setSelected] = useState<string | null>(null)
  const [message, setMessage] = useState('')
  const [busyId, setBusyId] = useState<string | null>(null)

  async function load() {
    if (!supabase) return
    const { data, error } = await supabase.from('reports')
      .select('id,report_code,category,description,location_text,contact,status,created_at,updated_at,archived_at,archived_by,archive_reason')
      .not('archived_at', 'is', null).order('archived_at', { ascending: false }).limit(500)
    if (error) setMessage('Không tải được kho lưu trữ: ' + error.message)
    else {
      const archived = (data ?? []) as ArchivedReport[]
      setItems(archived); setMessage('')
      if (archived.length) {
        const { data: workflow } = await supabase.from('report_workflow').select('report_id,assignee,collaborators,work_status').in('report_id', archived.map(item => item.id))
        setAssignments(Object.fromEntries((workflow ?? []).map(item => [item.report_id, item])))
      } else setAssignments({})
    }
  }
  useEffect(() => { void load() }, [])

  async function restore(report: ArchivedReport) {
    if (!supabase || busyId) return
    const reason = window.prompt('Vì sao cần phục hồi hồ sơ ' + report.report_code + '?')
    if (!reason || reason.trim().length < 3) return
    if (!window.confirm('Phục hồi hồ sơ này về Hộp thư phản ánh để tiếp tục xử lý?')) return
    setBusyId(report.id)
    const { error } = await supabase.rpc('restore_report', { p_report_id: report.id, p_reason: reason.trim() })
    setBusyId(null)
    if (error) setMessage('Không phục hồi được: ' + error.message)
    else { setMessage('Đã phục hồi hồ sơ, giữ nguyên mã và lịch sử.'); await load(); onChanged() }
  }

  async function removeImages(reportCode: string) {
    if (!supabase) throw new Error('Chưa kết nối máy chủ')
    const { data: folders, error } = await supabase.storage.from('report-images').list(reportCode, { limit: 1000 })
    if (error) throw error
    const paths: string[] = []
    for (const item of folders ?? []) {
      if (item.id) paths.push(reportCode + '/' + item.name)
      else {
        const { data: files, error: nestedError } = await supabase.storage.from('report-images').list(reportCode + '/' + item.name, { limit: 1000 })
        if (nestedError) throw nestedError
        for (const file of files ?? []) if (file.id) paths.push(reportCode + '/' + item.name + '/' + file.name)
      }
    }
    for (let i = 0; i < paths.length; i += 100) {
      const { error: removeError } = await supabase.storage.from('report-images').remove(paths.slice(i, i + 100))
      if (removeError) throw removeError
    }
  }

  async function permanentlyDelete(report: ArchivedReport) {
    if (!supabase || busyId) return
    const retentionReached = Date.now() >= retentionDeadline(report.archived_at).getTime()
    if (!retentionReached) {
      setMessage('Chưa đủ 10 năm kể từ ngày lưu trữ. Hệ thống sẽ khóa thao tác xóa.')
      return
    }
    const { data: userData, error: userError } = await supabase.auth.getUser()
    if (userError || !userData.user) { setMessage('Không xác minh được người thực hiện.'); return }
    if (report.archived_by && report.archived_by === userData.user.id) { setMessage('Người đã đưa hồ sơ vào lưu trữ không được tự duyệt xóa. Cần một quản trị viên khác.'); return }
    const reason = window.prompt('Nhập lý do xóa vĩnh viễn (ít nhất 10 ký tự):')
    if (!reason || reason.trim().length < 10) return
    const phrase = window.prompt('Để xác nhận, nhập chính xác: XOA VINH VIEN ' + report.report_code)
    if (phrase !== 'XOA VINH VIEN ' + report.report_code) return
    if (!window.confirm('CẢNH BÁO: Xóa vĩnh viễn hồ sơ và ảnh đính kèm. Cần một quản trị viên khác với người đã lưu trữ hồ sơ thực hiện. Tiếp tục?')) return
    setBusyId(report.id); setMessage('Đang xóa tệp đính kèm và xác nhận điều kiện…')
    try {
      await removeImages(report.report_code)
      const { error } = await supabase.rpc('permanently_delete_report', {
        p_report_id: report.id, p_reason: reason.trim(), p_confirmation: phrase
      })
      if (error) throw error
      setMessage('Đã xóa hồ sơ. Nhật ký kiểm toán được giữ lại, không xóa cùng hồ sơ.')
      await load(); onChanged()
    } catch (error) {
      setMessage('Không hoàn tất xóa: ' + (error instanceof Error ? error.message : 'Lỗi không xác định') + '. Hồ sơ vẫn còn trong kho; nếu tệp đã được xóa một phần, cần kiểm tra lại ảnh đính kèm.')
    } finally { setBusyId(null) }
  }

  return <section className="panel dashboard">
    <div className="dash-head"><div><p className="eyebrow">HỒ SƠ ĐÃ HOÀN THÀNH</p><h2>Lưu trữ phản ánh</h2><p className="muted">Lưu tối thiểu 10 năm kể từ ngày lưu trữ. Nhật ký kiểm toán được giữ riêng kể cả khi hồ sơ bị xóa vĩnh viễn.</p></div>
      <button type="button" style={buttonStyle} onClick={() => void load()}>Làm mới</button>
    </div>
    {message && <p className="alert" role="status">{message}</p>}
    {items.length === 0 ? <div className="empty">Chưa có phản ánh được lưu trữ.</div> : <div className="report-list">
      {items.map(report => <article className="report-card" key={report.id}>
        <div className="report-top"><strong>{report.category}</strong><span>Lưu trữ: {new Date(report.archived_at).toLocaleString('vi-VN')}</span></div>
        <div className="report-code">{report.report_code}</div>
        <p className="report-location">⌖ {report.location_text}</p><p style={{ whiteSpace: 'pre-wrap' }}>{report.description}</p>
        <ReportImages reportCode={report.report_code} />
        <p className="small-muted">Người phụ trách: {assignments[report.id]?.assignee || 'Chưa phân công'} · Phối hợp: {assignments[report.id]?.collaborators || 'Không ghi nhận'} · Tình trạng công việc: {assignments[report.id]?.work_status || 'Chưa cập nhật'}</p>
        {report.contact && <p className="contact">Liên hệ: {report.contact}</p>}
        <p className="small-muted">Lý do lưu trữ: {report.archive_reason || '—'} · Thời hạn xóa sớm nhất: {retentionDeadline(report.archived_at).toLocaleDateString('vi-VN')}</p>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          <button type="button" style={buttonStyle} disabled={busyId !== null} onClick={() => void restore(report)}>{busyId === report.id ? 'Đang xử lý…' : 'Phục hồi về Hộp thư'}</button>
          <button type="button" style={buttonStyle} disabled={busyId !== null} onClick={() => void permanentlyDelete(report)}>Xóa vĩnh viễn</button>
          <button type="button" style={buttonStyle} onClick={() => setSelected(selected === report.id ? null : report.id)}>{selected === report.id ? 'Ẩn lịch sử' : 'Xem toàn bộ lịch sử'}</button>
        </div>
        {selected === report.id && <ActivityList reportId={report.id} />}
      </article>)}
    </div>}
  </section>
}

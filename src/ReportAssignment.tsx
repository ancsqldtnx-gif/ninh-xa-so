import { useEffect, useState, type FormEvent } from 'react'
import { supabase } from './lib'

export type WorkflowAssignment = {
  report_id: string
  assignee: string
  collaborators: string
  work_status: string
  updated_at: string
}

type Member = { user_id: string; label: string }
type Props = {
  reportId: string
  value?: WorkflowAssignment
  available: boolean
  onSaved: (value: WorkflowAssignment) => void
}

const workStatuses = ['Chưa xử lý', 'Đang xử lý', 'Chờ phối hợp', 'Đã hoàn thành']

export default function ReportAssignment({ reportId, value, available, onSaved }: Props) {
  const [assignee, setAssignee] = useState(value?.assignee ?? '')
  const [collaborators, setCollaborators] = useState(value?.collaborators ?? '')
  const [workStatus, setWorkStatus] = useState(value?.work_status || 'Chưa xử lý')
  const [members, setMembers] = useState<Member[]>([])
  const [memberError, setMemberError] = useState(false)
  const [saving, setSaving] = useState(false)
  const [message, setMessage] = useState('')
  useEffect(() => {
    setAssignee(value?.assignee ?? '')
    setCollaborators(value?.collaborators ?? '')
    setWorkStatus(value?.work_status || 'Chưa xử lý')
  }, [value])
  useEffect(() => {
    if (!supabase || !available) return
    let active = true
    void Promise.resolve(supabase.rpc('list_workflow_assignees')).then(({ data, error }) => {
      if (!active) return
      setMemberError(Boolean(error))
      setMembers(error ? [] : (data ?? []) as Member[])
    }).catch(() => { if (active) setMemberError(true) })
    return () => { active = false }
  }, [available])

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !available || saving) return
    setSaving(true)
    setMessage('')
    try {
      const { data, error } = await supabase.from('report_workflow').upsert({
        report_id: reportId, assignee: assignee.trim(),
        collaborators: collaborators.trim(), work_status: workStatus
      }, { onConflict: 'report_id' }).select('report_id,assignee,collaborators,work_status,updated_at').single()
      if (error || !data) throw new Error('Không lưu được')
      onSaved(data as WorkflowAssignment)
      setAssignee(data.assignee)
      setCollaborators(data.collaborators)
      setWorkStatus(data.work_status)
      setMessage('Đã lưu phân công và đồng bộ trạng thái tra cứu.')
    } catch {
      setMessage('Chưa lưu được. Kiểm tra kết nối và quyền quản trị, sau đó làm mới để xác nhận.')
    } finally { setSaving(false) }
  }

  return <form onSubmit={save} style={{ display: 'grid', gap: 10, marginTop: 14, paddingTop: 12, borderTop: '1px solid #dbe3e7' }}>
    <strong>Phân công &amp; tình trạng công việc</strong>
    {!available && <p className="muted">Chưa kết nối được dữ liệu phân công. Cần áp dụng migration hoặc kiểm tra quyền truy cập.</p>}
    <label>Người phụ trách chính
      <select value={assignee} onChange={e => setAssignee(e.target.value)} disabled={!available || saving || memberError}>
        <option value="">Chưa phân công</option>
        {assignee && !members.some(m => m.label === assignee) && <option value={assignee}>{assignee} (đã lưu)</option>}
        {members.map(m => <option key={m.user_id} value={m.label}>{m.label}</option>)}
      </select>
    </label>
    {memberError && <small className="muted">Chưa tải được danh sách Ban quản trị.</small>}
    <label>Người / đơn vị phối hợp (nếu có)
      <input value={collaborators} maxLength={500} onChange={e => setCollaborators(e.target.value)} placeholder="Nhập người hoặc đơn vị phối hợp" disabled={!available || saving} />
    </label>
    <label>Tình trạng công việc
      <select value={workStatus} onChange={e => setWorkStatus(e.target.value)} disabled={!available || saving}>
        {!workStatuses.includes(workStatus) && <option value={workStatus}>{workStatus} (đã lưu)</option>}
        {workStatuses.map(s => <option key={s} value={s}>{s}</option>)}
      </select>
    </label>
    <small className="muted">Trạng thái tra cứu của người dân tự động đồng bộ; thông tin phân công chỉ dùng nội bộ.</small>
    <button className="outline" type="submit" disabled={!available || saving}>{saving ? 'Đang lưu…' : 'Lưu phân công'}</button>
    {message && <p role="status" className="muted">{message}</p>}
  </form>
}

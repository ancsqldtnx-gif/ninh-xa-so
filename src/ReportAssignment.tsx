import { useEffect, useState, type FormEvent } from 'react'
import { supabase } from './lib'

export type WorkflowAssignment = {
  report_id: string
  assignee: string
  collaborators: string
  work_status: string
  updated_at: string
}

type Props = {
  reportId: string
  value?: WorkflowAssignment
  available: boolean
  onSaved: (value: WorkflowAssignment) => void
}

export default function ReportAssignment({ reportId, value, available, onSaved }: Props) {
  const [assignee, setAssignee] = useState(value?.assignee ?? '')
  const [collaborators, setCollaborators] = useState(value?.collaborators ?? '')
  const [workStatus, setWorkStatus] = useState(value?.work_status ?? '')
  const [saving, setSaving] = useState(false)
  const [message, setMessage] = useState('')
  useEffect(() => {
    setAssignee(value?.assignee ?? '')
    setCollaborators(value?.collaborators ?? '')
    setWorkStatus(value?.work_status ?? '')
  }, [value])

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !available || saving) return
    setSaving(true)
    setMessage('')
    try {
      const { data, error } = await supabase.from('report_workflow').upsert({
        report_id: reportId,
        assignee: assignee.trim(),
        collaborators: collaborators.trim(),
        work_status: workStatus.trim()
      }, { onConflict: 'report_id' }).select('report_id,assignee,collaborators,work_status,updated_at').single()
      if (error || !data) throw new Error('Không lưu được')
      onSaved(data as WorkflowAssignment)
      setAssignee(data.assignee)
      setCollaborators(data.collaborators)
      setWorkStatus(data.work_status)
      setMessage('Đã lưu phân công và tình trạng công việc.')
    } catch {
      setMessage('Chưa lưu được. Kiểm tra kết nối và quyền quản trị, sau đó làm mới để xác nhận.')
    } finally {
      setSaving(false)
    }
  }

  return <form onSubmit={save} style={{ display: 'grid', gap: 10, marginTop: 14, paddingTop: 12, borderTop: '1px solid #dbe3e7' }}>
    <strong>Phân công &amp; tình trạng công việc</strong>
    {!available && <p className="muted">Chưa kết nối được dữ liệu phân công. Cần áp dụng migration hoặc kiểm tra quyền truy cập.</p>}
    <label>Người phụ trách chính
      <input value={assignee} maxLength={160} onChange={e => setAssignee(e.target.value)} placeholder="Nhập tên người phụ trách" disabled={!available || saving} />
    </label>
    <label>Người / đơn vị phối hợp (nếu có)
      <input value={collaborators} maxLength={500} onChange={e => setCollaborators(e.target.value)} placeholder="Nhập người hoặc đơn vị phối hợp" disabled={!available || saving} />
    </label>
    <label>Tình trạng công việc
      <input value={workStatus} maxLength={160} onChange={e => setWorkStatus(e.target.value)} placeholder="Ví dụ: Đang xác minh, chờ phối hợp..." disabled={!available || saving} />
    </label>
    <small className="muted">Nội dung nội bộ, không thay đổi trạng thái tra cứu công khai của phản ánh.</small>
    <button className="outline" type="submit" disabled={!available || saving}>{saving ? 'Đang lưu…' : 'Lưu phân công'}</button>
    {message && <p role="status" className="muted">{message}</p>}
  </form>
}

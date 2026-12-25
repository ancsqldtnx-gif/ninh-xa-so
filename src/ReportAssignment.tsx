import { useEffect, useState, type FormEvent } from 'react'
import { supabase } from './lib'

export type WorkflowAssignment = {
  report_id: string
  assignee: string
  implementer: string
  collaborators: string
  work_status: string
  updated_at: string
}

type Member = { user_id: string; label: string }
type Props = { reportId: string; value?: WorkflowAssignment; available: boolean; onSaved: (value: WorkflowAssignment) => void }

export default function ReportAssignment({ reportId, value, available, onSaved }: Props) {
  const [assignee, setAssignee] = useState(value?.assignee ?? '')
  const [implementer, setImplementer] = useState(value?.implementer ?? '')
  const [members, setMembers] = useState<Member[]>([])
  const [memberError, setMemberError] = useState(false)
  const [saving, setSaving] = useState(false)
  const [message, setMessage] = useState('')
  useEffect(() => { setAssignee(value?.assignee ?? ''); setImplementer(value?.implementer ?? '') }, [value])
  useEffect(() => {
    if (!supabase || !available) return
    let active = true
    void Promise.resolve(supabase.rpc('list_workflow_assignees')).then(({ data, error }) => {
      if (!active) return
      setMemberError(Boolean(error)); setMembers(error ? [] : (data ?? []) as Member[])
    }).catch(() => { if (active) setMemberError(true) })
    return () => { active = false }
  }, [available])

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !available || saving) return
    setSaving(true); setMessage('')
    try {
      const { data, error } = await supabase.from('report_workflow').upsert({
        report_id: reportId, assignee: assignee.trim(), implementer: implementer.trim(),
        collaborators: value?.collaborators ?? '', work_status: value?.work_status ?? ''
      }, { onConflict: 'report_id' }).select('report_id,assignee,implementer,collaborators,work_status,updated_at').single()
      if (error || !data) throw new Error('Không lưu được')
      onSaved(data as WorkflowAssignment); setAssignee(data.assignee); setImplementer(data.implementer)
      setMessage('Đã lưu người phụ trách và người thực hiện.')
    } catch { setMessage('Chưa lưu được. Kiểm tra kết nối, migration và quyền quản trị, sau đó làm mới để xác nhận.') }
    finally { setSaving(false) }
  }

  return <form className="report-assignment-form" onSubmit={save}>
    <strong>Phân công nhân sự</strong>
    {!available && <p className="muted">Chưa kết nối được dữ liệu phân công. Cần áp dụng migration hoặc kiểm tra quyền truy cập.</p>}
    <label>Người phụ trách chính
      <select value={assignee} onChange={e => setAssignee(e.target.value)} disabled={!available || saving || memberError}>
        <option value="">Chưa phân công</option>
        {assignee && !members.some(m => m.label === assignee) && <option value={assignee}>{assignee} (đã lưu)</option>}
        {members.map(m => <option key={m.user_id} value={m.label}>{m.label}</option>)}
      </select>
    </label>
    {memberError && <small className="muted">Chưa tải được danh sách Ban quản trị; kiểm tra quyền truy cập.</small>}
    <label>Người trực tiếp thực hiện
      <select value={implementer} onChange={e => setImplementer(e.target.value)} disabled={!available || saving || memberError}><option value="">Chưa phân công</option>{implementer && !members.some(m => m.label === implementer) && <option value={implementer}>{implementer} (đã lưu)</option>}{members.map(m => <option key={m.user_id} value={m.label}>{m.label}</option>)}</select>
    </label>
    <button className="outline" type="submit" disabled={!available || saving}>{saving ? 'Đang lưu…' : 'Lưu phân công'}</button>
    {message && <p role="status" className="muted">{message}</p>}
  </form>
}

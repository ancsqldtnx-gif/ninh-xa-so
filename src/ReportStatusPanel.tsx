import { useEffect, useState, type FormEvent } from 'react'
import { statusLabels, supabase, type Report, type ReportStatus } from './lib'
import type { WorkflowAssignment } from './ReportAssignment'

const workflowStatuses = ['Chưa xử lý', 'Đang xử lý', 'Chờ phối hợp', 'Đã hoàn thành']

export default function ReportStatusPanel({ report, value, available, onSaved, onTransfer, transferring }: {
  report: Report; value?: WorkflowAssignment; available: boolean; onSaved: (value: WorkflowAssignment) => void
  onTransfer: () => void; transferring: boolean
}) {
  const [workStatus, setWorkStatus] = useState(value?.work_status || 'Chưa xử lý')
  const [collaborators, setCollaborators] = useState(value?.collaborators || '')
  const [saving, setSaving] = useState(false)
  const [message, setMessage] = useState('')
  useEffect(() => { setWorkStatus(value?.work_status || 'Chưa xử lý'); setCollaborators(value?.collaborators || '') }, [value])

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !available || saving) return
    setSaving(true); setMessage('')
    try {
      const { data, error } = await supabase.from('report_workflow').upsert({
        report_id: report.id, assignee: value?.assignee ?? '', implementer: value?.implementer ?? '',
        collaborators: collaborators.trim(), work_status: workStatus
      }, { onConflict: 'report_id' }).select('report_id,assignee,implementer,collaborators,work_status,updated_at').single()
      if (error || !data) throw new Error('Không lưu được')
      onSaved(data as WorkflowAssignment); setMessage('Đã cập nhật trạng thái và thông tin phối hợp.')
    } catch { setMessage('Chưa lưu được. Kiểm tra kết nối, migration và quyền quản trị.') }
    finally { setSaving(false) }
  }

  return <div className="report-status-panel">
    <div className="report-current-status"><span>Trạng thái phản ánh hiện tại</span><strong>{statusLabels[report.status as ReportStatus] ?? report.status}</strong>{report.transfer_agency && <small>Cơ quan tiếp nhận: {report.transfer_agency}</small>}</div>
    <form className="report-status-form" onSubmit={save}>
      <label>Tiến độ xử lý
        <select value={workStatus} onChange={e => setWorkStatus(e.target.value)} disabled={!available || saving}>
          {workflowStatuses.map(status => <option key={status}>{status}</option>)}
        </select>
      </label>
      <label>Người / đơn vị phối hợp
        <textarea value={collaborators} onChange={e => setCollaborators(e.target.value)} rows={3} maxLength={500} placeholder="Ghi người, bộ phận hoặc đơn vị phối hợp và nội dung cần phối hợp…" disabled={!available || saving} />
      </label>
      <small className="muted">Cập nhật tiến độ sẽ đồng bộ trạng thái phản ánh dùng cho chức năng tra cứu của người dân. Mỗi lần thay đổi được ghi nhận trong lịch sử.</small>
      <button className="outline" type="submit" disabled={!available || saving}>{saving ? 'Đang lưu…' : 'Lưu trạng thái và phối hợp'}</button>
      {message && <p role="status" className="muted">{message}</p>}
    </form>
    {report.status !== 'transferred' && report.status !== 'resolved' && <div className="report-transfer-action">
      <strong>Chuyển cơ quan có thẩm quyền</strong><p className="small-muted">Ghi nhận cơ quan tiếp nhận và chuyển trạng thái phản ánh. Thao tác được lưu vào lịch sử.</p>
      <button type="button" className="outline" disabled={transferring} onClick={onTransfer}>{transferring ? 'Đang cập nhật…' : 'Chuyển cơ quan có thẩm quyền'}</button>
    </div>}
  </div>
}

import { useState, type FormEvent } from 'react'
import { supabase, statusLabels, type ReportStatus } from './lib'
import { hashLookupSecret } from './media'

type LookupRow = { report_code: string; status: ReportStatus; updated_at: string; event_title: string|null; event_detail: string|null; event_created_at: string|null }

export default function ReportLookup() {
  const [code, setCode] = useState('')
  const [secret, setSecret] = useState('')
  const [result, setResult] = useState<LookupRow[] | null>(null)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')

  async function lookup(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (!supabase) return
    setBusy(true)
    setMessage('')
    setResult(null)
    try {
      const secretHash = await hashLookupSecret(secret.trim())
      const { data, error } = await supabase.rpc('lookup_report_timeline', {
        p_report_code: code.trim().toUpperCase(),
        p_secret_hash: secretHash
      })
      if (error) throw error
      const rows = Array.isArray(data) ? data as LookupRow[] : data ? [data as LookupRow] : []
      if (!rows.length) setMessage('Không tìm thấy thông tin phù hợp. Kiểm tra lại mã tiếp nhận và mã bí mật.')
      else setResult(rows)
    } catch {
      setMessage('Chưa tra cứu được. Có thể chức năng chưa được kích hoạt trên máy chủ hoặc thông tin chưa chính xác.')
    } finally {
      setBusy(false)
    }
  }

  return <section className="panel lookup-panel">
    <p className="eyebrow">TRA CỨU RIÊNG TƯ</p>
    <h2>Kiểm tra trạng thái phản ánh</h2>
    <p className="muted">Nhập mã tiếp nhận và mã bí mật đã được cấp khi gửi. Không chia sẻ mã bí mật cho người khác.</p>
    <form onSubmit={lookup}>
      <label>Mã tiếp nhận</label>
      <input value={code} onChange={e => setCode(e.target.value)} required maxLength={32} placeholder="Ví dụ: NXS-..." autoCapitalize="characters" />
      <label>Mã bí mật tra cứu</label>
      <input type="password" value={secret} onChange={e => setSecret(e.target.value)} required maxLength={80} autoComplete="off" placeholder="Mã bí mật đã lưu sau khi gửi" />
      <button className="primary" disabled={busy || !isConfiguredForLookup()}>{busy ? 'Đang tra cứu…' : 'Tra cứu trạng thái'}</button>
    </form>
    {message && <p className="alert" role="status">{message}</p>}
    {result && result[0] && <div className="lookup-result" aria-live="polite">
      <strong>{result[0].report_code}</strong>
      <p>Trạng thái hiện tại: <b>{statusLabels[result[0].status] ?? result[0].status}</b></p>
      <p className="small-muted">Cập nhật gần nhất: {new Date(result[0].updated_at).toLocaleString('vi-VN')}</p>
      <p className="small-muted">Chỉ hiển thị các mốc được TDP công khai cho người gửi. Ghi chú nội bộ, thông tin cá nhân và tài liệu nghiệp vụ không được cung cấp tại đây.</p>
      <div className="citizen-timeline"><h3>Tiến trình xử lý được công khai</h3>
        {result.filter(row=>row.event_title&&row.event_created_at).map((row,index)=><div key={row.event_created_at+'-'+index}><span className="citizen-timeline-dot"/><strong>{row.event_title}</strong><small>{new Date(row.event_created_at!).toLocaleString('vi-VN')}</small>{row.event_detail&&<p>{row.event_detail}</p>}</div>)}
        {!result.some(row=>row.event_title)&&<p className="small-muted">Chưa có mốc cập nhật công khai. Hồ sơ vẫn được lưu theo trạng thái hiển thị ở trên.</p>}
      </div>
    </div>}
  </section>
}

function isConfiguredForLookup() {
  return Boolean(supabase)
}

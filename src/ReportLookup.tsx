import { useState, type FormEvent } from 'react'
import { supabase, statusLabels, type ReportStatus } from './lib'
import { hashLookupSecret } from './media'

type LookupRow = { report_code: string; status: ReportStatus; updated_at: string }

export default function ReportLookup() {
  const [code, setCode] = useState('')
  const [secret, setSecret] = useState('')
  const [result, setResult] = useState<LookupRow | null>(null)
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
      const { data, error } = await supabase.rpc('lookup_report_status', {
        p_report_code: code.trim().toUpperCase(),
        p_secret_hash: secretHash
      })
      if (error) throw error
      const row = Array.isArray(data) ? data[0] : data
      if (!row) setMessage('Không tìm thấy thông tin phù hợp. Kiểm tra lại mã tiếp nhận và mã bí mật.')
      else setResult(row as LookupRow)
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
      <input value={code} onChange={e => setCode(e.target.value)} required maxLength={32} aria-describedby="lookup-code-help" autoCapitalize="characters" />
      <p className="field-help" id="lookup-code-help">Ví dụ: NXS-...</p>
      <label>Mã bí mật tra cứu</label>
      <input type="password" value={secret} onChange={e => setSecret(e.target.value)} required maxLength={80} autoComplete="off" aria-describedby="lookup-secret-help" />
      <p className="field-help" id="lookup-secret-help">Mã bí mật đã lưu sau khi gửi</p>
      <button className="primary" disabled={busy || !isConfiguredForLookup()}>{busy ? 'Đang tra cứu…' : 'Tra cứu trạng thái'}</button>
    </form>
    {message && <p className="alert" role="status">{message}</p>}
    {result && <div className="lookup-result" aria-live="polite">
      <strong>{result.report_code}</strong>
      <p>Trạng thái: <b>{statusLabels[result.status] ?? result.status}</b></p>
      <p className="small-muted">Cập nhật gần nhất: {new Date(result.updated_at).toLocaleString('vi-VN')}</p>
      <p className="small-muted">Kết quả này chỉ phản ánh trạng thái ghi nhận trên hệ thống, không phải kết luận xác minh.</p>
    </div>}
  </section>
}

function isConfiguredForLookup() {
  return Boolean(supabase)
}

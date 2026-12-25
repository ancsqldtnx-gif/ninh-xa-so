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
    if (!supabase) {
      setMessage('Chức năng tra cứu chưa kết nối được với hệ thống. Vui lòng thử lại sau.')
      return
    }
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
    <h2>Tra cứu phản ánh</h2>
    <p className="muted">Nhập mã tiếp nhận và mã bí mật đã được cấp khi gửi. Không chia sẻ mã bí mật cho người khác.</p>
    {!supabase && <p className="alert" role="status">Chức năng tra cứu chưa kết nối được với hệ thống. Vui lòng thử lại sau.</p>}
    <form onSubmit={lookup}>
      <div className="lookup-field">
      <label htmlFor="lookup-code">Mã tiếp nhận</label>
      <input id="lookup-code" value={code} onChange={e => setCode(e.target.value)} required maxLength={32} aria-describedby="lookup-code-help" autoCapitalize="characters" />
      <p className="field-help" id="lookup-code-help">Nhập mã NXS-… được cấp sau khi gửi phản ánh.</p>
      </div>
      <div className="lookup-field">
      <label htmlFor="lookup-secret">Mã bí mật tra cứu</label>
      <input id="lookup-secret" type="password" value={secret} onChange={e => setSecret(e.target.value)} required maxLength={80} autoComplete="off" aria-describedby="lookup-secret-help" />
      <p className="field-help" id="lookup-secret-help">Nhập mã bí mật đã lưu cùng mã tiếp nhận.</p>
      </div>
      <button className="primary" disabled={busy || !isConfiguredForLookup()}>{busy ? 'Đang tra cứu…' : 'Tra cứu trạng thái'}</button>
    </form>
    {message && <p className="alert" role="status">{message}</p>}
    {result && <div className="lookup-result" aria-live="polite">
      <p className="eyebrow">KẾT QUẢ TRA CỨU</p>
      <p>Mã tiếp nhận: <strong>{result.report_code}</strong></p>
      <p>Trạng thái: <b>{statusLabels[result.status] ?? 'Chưa có thông tin trạng thái'}</b></p>
      <p className="small-muted">Cập nhật gần nhất: {new Date(result.updated_at).toLocaleString('vi-VN')}</p>
      <p className="small-muted">Chỉ hiển thị mã tiếp nhận, trạng thái và thời điểm cập nhật. Thông tin nội bộ và thông tin cá nhân không hiển thị.</p>
    </div>}
  </section>
}

function isConfiguredForLookup() {
  return Boolean(supabase)
}

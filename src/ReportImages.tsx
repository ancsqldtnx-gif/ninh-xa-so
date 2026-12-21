import { useState } from 'react'
import { supabase } from './lib'

export default function ReportImages({ reportCode }: { reportCode: string }) {
  const [urls, setUrls] = useState<string[]>([])
  const [loaded, setLoaded] = useState(false)
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)

  async function loadImages() {
    if (!supabase) return
    setBusy(true)
    setMessage('')
    const { data, error } = await supabase.storage.from('report-images').list(reportCode, { limit: 5 })
    if (error) {
      setMessage('Không tải được ảnh. Có thể Storage chưa được cấu hình.')
      setBusy(false)
      return
    }
    const paths = (data ?? []).filter(item => item.name && !item.name.startsWith('.')).map(item => reportCode + '/' + item.name)
    if (paths.length === 0) {
      setUrls([])
      setLoaded(true)
      setMessage('Không có ảnh đính kèm.')
      setBusy(false)
      return
    }
    const { data: signed, error: signedError } = await supabase.storage.from('report-images').createSignedUrls(paths, 300)
    if (signedError) setMessage('Không tạo được liên kết xem ảnh.')
    else setUrls((signed ?? []).flatMap(item => item.signedUrl ? [item.signedUrl] : []))
    setLoaded(true)
    setBusy(false)
  }

  return <div className="report-images">
    <button className="outline" onClick={() => void loadImages()} disabled={busy}>{busy ? 'Đang tải ảnh…' : loaded ? 'Tải lại ảnh' : 'Xem ảnh đính kèm'}</button>
    {message && <span className="small-muted">{message}</span>}
    {urls.length > 0 && <div className="report-image-grid">{urls.map((url, index) => <a href={url} target="_blank" rel="noreferrer" key={url}><img src={url} alt={'Ảnh đính kèm ' + (index + 1)}/></a>)}</div>}
  </div>
}

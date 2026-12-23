import { useState } from 'react'
import { supabase } from './lib'

type ReportImage = { path: string; url: string }

export default function ReportImages({ reportCode }: { reportCode: string }) {
  const [images, setImages] = useState<ReportImage[]>([])
  const [loaded, setLoaded] = useState(false)
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)

  async function loadImages() {
    if (!supabase || busy) return
    setBusy(true)
    setMessage('')
    try {
      const { data: folders, error } = await supabase.storage.from('report-images').list(reportCode, { limit: 5 })
      if (error) throw error
      const paths: string[] = []
      for (const folder of folders ?? []) {
        if (folder.id !== null) continue
        const { data: files, error: listError } = await supabase.storage.from('report-images').list(reportCode + '/' + folder.name, { limit: 5 })
        if (listError) throw listError
        for (const file of files ?? []) {
          if (file.id) paths.push(reportCode + '/' + folder.name + '/' + file.name)
        }
      }
      if (paths.length === 0) {
        setImages([])
        setLoaded(true)
        setMessage('Không có ảnh đính kèm.')
        return
      }
      const { data: signed, error: signedError } = await supabase.storage.from('report-images').createSignedUrls(paths, 300)
      if (signedError) throw signedError
      setImages((signed ?? []).flatMap((item, index) => item.signedUrl ? [{ path: paths[index], url: item.signedUrl }] : []))
      setLoaded(true)
    } catch {
      setMessage('Không tải được ảnh. Kiểm tra kết nối và quyền quản trị Storage.')
    } finally {
      setBusy(false)
    }
  }

  async function removeImage(path: string) {
    if (!supabase || busy || !window.confirm('Xóa vĩnh viễn ảnh đính kèm này?')) return
    setBusy(true)
    setMessage('')
    try {
      const { error } = await supabase.storage.from('report-images').remove([path])
      if (error) throw error
      setImages(current => current.filter(image => image.path !== path))
      setMessage('Đã xóa ảnh đính kèm.')
    } catch {
      setMessage('Không xóa được ảnh. Kiểm tra kết nối và quyền quản trị.')
    } finally {
      setBusy(false)
    }
  }

  return <div className="report-images">
    <button className="outline" onClick={() => void loadImages()} disabled={busy}>{busy ? 'Đang tải ảnh…' : loaded ? 'Tải lại ảnh' : 'Xem ảnh đính kèm'}</button>
    {message && <span className="small-muted">{message}</span>}
    {images.length > 0 && <div className="report-image-grid">{images.map((image, index) => <div className="report-image-item" key={image.path}>
      <a href={image.url} target="_blank" rel="noreferrer"><img src={image.url} alt={'Ảnh đính kèm ' + (index + 1)}/></a>
      <button className="danger-outline" onClick={() => void removeImage(image.path)}>Xóa ảnh</button>
    </div>)}</div>}
  </div>
}

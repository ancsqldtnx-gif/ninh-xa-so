import { useEffect, useState, type FormEvent } from 'react'
import { supabase } from './lib'

type Announcement = {
  id: string
  category: string
  title: string
  content: string
  is_published: boolean
  created_at: string
  published_at: string | null
}

export default function Announcements({ showAdminTools = false }: { showAdminTools?: boolean }) {
  const [items, setItems] = useState<Announcement[]>([])
  const [isAdmin, setIsAdmin] = useState(false)
  const [title, setTitle] = useState('')
  const [category, setCategory] = useState('Thông báo')
  const [content, setContent] = useState('')
  const [publishNow, setPublishNow] = useState(false)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')

  async function checkAdmin(userId?: string) {
    if (!supabase || !userId) { setIsAdmin(false); return }
    const { data } = await supabase.from('admin_members').select('user_id').eq('user_id', userId).maybeSingle()
    setIsAdmin(Boolean(data))
  }

  async function load() {
    if (!supabase) return
    const { data, error } = await supabase.from('public_announcements')
      .select('id,category,title,content,is_published,created_at,published_at')
      .order('created_at', { ascending: false }).limit(50)
    if (error) setMessage('Bảng tin chưa được kích hoạt hoặc hiện không tải được.')
    else setItems((data ?? []) as Announcement[])
  }

  useEffect(() => {
    if (!supabase) return
    supabase.auth.getUser().then(({ data }) => { void checkAdmin(data.user?.id); void load() })
    const { data: listener } = supabase.auth.onAuthStateChange((_event, session) => {
      // Defer database calls until after the auth callback returns to avoid locking the auth client.
      Promise.resolve().then(async () => {
        await checkAdmin(session?.user.id)
        await load()
      })
    })
    return () => listener.subscription.unsubscribe()
  }, [])

  async function createAnnouncement(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (!supabase || !isAdmin) return
    setBusy(true)
    setMessage('')
    const { data: userData } = await supabase.auth.getUser()
    const { error } = await supabase.from('public_announcements').insert({
      category, title: title.trim(), content: content.trim(),
      is_published: publishNow,
      published_at: publishNow ? new Date().toISOString() : null,
      created_by: userData.user?.id ?? null
    })
    setBusy(false)
    if (error) setMessage('Không lưu được thông báo. Kiểm tra quyền quản trị hoặc cấu hình cơ sở dữ liệu.')
    else {
      setTitle(''); setContent(''); setPublishNow(false)
      setMessage(publishNow ? 'Đã đăng thông báo công khai.' : 'Đã lưu bản nháp, chưa hiển thị cho người dân.')
      await load()
    }
  }

  async function togglePublish(item: Announcement) {
    if (!supabase || !isAdmin) return
    const next = !item.is_published
    const { error } = await supabase.from('public_announcements').update({
      is_published: next,
      published_at: next ? new Date().toISOString() : null
    }).eq('id', item.id)
    if (error) setMessage('Không đổi được trạng thái đăng.')
    else await load()
  }

  async function remove(item: Announcement) {
    if (!supabase || !isAdmin || !window.confirm('Xóa thông báo này?')) return
    const { error } = await supabase.from('public_announcements').delete().eq('id', item.id)
    if (error) setMessage('Không xóa được thông báo.')
    else { setMessage('Đã xóa thông báo.'); await load() }
  }

  return <section className="announcements-section">
    <div className="panel announcements-panel">
      <p className="eyebrow">TIN TỨC · THÔNG BÁO</p>
      <h2>Bảng tin TDP Ninh Xá</h2>
      {items.length === 0 ? <div className="empty">Chưa có thông báo được duyệt đăng.</div> :
        <div className="announcement-list">{items.map(item => <article className="announcement-card" key={item.id}>
          <div className="announcement-meta"><span>{item.category}</span><time>{new Date(item.published_at ?? item.created_at).toLocaleDateString('vi-VN')}</time></div>
          <h3>{item.title}</h3>
          <p>{item.content}</p>
          {showAdminTools && isAdmin && <div className="announcement-actions">
            <button className="outline" onClick={() => void togglePublish(item)}>{item.is_published ? 'Gỡ khỏi bảng tin' : 'Duyệt và đăng'}</button>
            <button className="outline danger-outline" onClick={() => void remove(item)}>Xóa</button>
          </div>}
        </article>)}</div>}
    </div>
    {showAdminTools && isAdmin && <div className="panel announcement-editor">
      <p className="eyebrow">QUẢN TRỊ BẢNG TIN</p>
      <h2>Soạn thông báo</h2>
      <form onSubmit={createAnnouncement}>
        <label>Nhóm thông báo</label>
        <select value={category} onChange={e => setCategory(e.target.value)}>
          <option>Thông báo</option><option>An ninh, trật tự</option><option>Đô thị, môi trường</option><option>Lịch sinh hoạt</option>
        </select>
        <label>Tiêu đề</label><input value={title} onChange={e => setTitle(e.target.value)} required minLength={3} maxLength={180}/>
        <label>Nội dung đã rà soát, không chứa dữ liệu cá nhân hoặc cáo buộc chưa kiểm chứng</label>
        <textarea value={content} onChange={e => setContent(e.target.value)} required minLength={3} maxLength={5000} rows={5}/>
        <label className="publish-check"><input type="checkbox" checked={publishNow} onChange={e => setPublishNow(e.target.checked)}/> Đăng công khai ngay sau khi lưu</label>
        <button className="primary" disabled={busy}>{busy ? 'Đang lưu…' : publishNow ? 'Lưu và đăng' : 'Lưu bản nháp'}</button>
      </form>
      {message && <p className="alert" role="status">{message}</p>}
    </div>}
  </section>
}

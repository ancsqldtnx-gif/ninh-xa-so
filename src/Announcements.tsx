import { useEffect, useState, type FormEvent } from 'react'
import { supabase } from './lib'
import DescriptionTextarea from './DescriptionTextarea'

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
  const [openedId, setOpenedId] = useState<string | null>(null)
  const [loading, setLoading] = useState(true)
  const [isAdmin, setIsAdmin] = useState(false)
  const [title, setTitle] = useState('')
  const [category, setCategory] = useState('Thông báo')
  const [content, setContent] = useState('')
  const [editingId, setEditingId] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')

  async function checkAdmin(userId?: string) {
    if (!supabase || !userId) { setIsAdmin(false); return }
    try {
      const { data, error } = await supabase.from('admin_members').select('user_id').eq('user_id', userId).maybeSingle()
      setIsAdmin(!error && Boolean(data))
    } catch {
      setIsAdmin(false)
      setMessage('Không xác minh được quyền quản trị bảng tin.')
    }
  }

  async function load() {
    if (!supabase) { setLoading(false); return }
    setLoading(true)
    try {
      let query = supabase.from('public_announcements')
        .select('id,category,title,content,is_published,created_at,published_at')
      if (!showAdminTools) query = query.eq('is_published', true)
      const { data, error } = await query
        .order('published_at', { ascending: false, nullsFirst: false }).order('created_at', { ascending: false }).limit(50)
      if (error) throw error
      setItems((data ?? []) as Announcement[])
    } catch {
      setMessage('Bảng tin chưa được kích hoạt hoặc hiện không tải được.')
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    if (!supabase) return
    let cancelled = false
    if (!showAdminTools) {
      void load()
      return () => { cancelled = true }
    }
    void (async () => {
      try {
        const { data, error } = await supabase.auth.getUser()
        if (error) throw error
        if (cancelled) return
        await checkAdmin(data.user?.id)
        await load()
      } catch {
        if (!cancelled) setMessage('Không xác minh được phiên đăng nhập để quản trị bảng tin.')
      }
    })()
    const { data: listener } = supabase.auth.onAuthStateChange((_event, session) => {
      Promise.resolve().then(async () => {
        if (cancelled) return
        await checkAdmin(session?.user.id)
        await load()
      }).catch(() => {
        if (!cancelled) setMessage('Không cập nhật được quyền hoặc dữ liệu bảng tin.')
      })
    })
    return () => { cancelled = true; listener.subscription.unsubscribe() }
  }, [showAdminTools])

  function startEdit(item: Announcement) {
    setEditingId(item.id)
    setTitle(item.title)
    setCategory(item.category)
    setContent(item.content)
    setMessage('Đang sửa nội dung. Khi lưu, thông báo sẽ trở về bản nháp và phải duyệt lại.')
  }

  function resetEditor() {
    setEditingId(null)
    setTitle('')
    setCategory('Thông báo')
    setContent('')
  }

  async function createAnnouncement(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (!supabase || !isAdmin || busy) return
    const safeTitle = title.trim()
    const safeContent = content.trim()
    if (safeTitle.length < 3 || safeTitle.length > 180 || safeContent.length < 3 || safeContent.length > 5000) {
      setMessage('Tiêu đề phải từ 3–180 ký tự; nội dung từ 3–5.000 ký tự.')
      return
    }
    setBusy(true)
    setMessage('')
    try {
      if (editingId) {
        const { error } = await supabase.from('public_announcements').update({
          category, title: safeTitle, content: safeContent,
          is_published: false, published_at: null
        }).eq('id', editingId)
        if (error) throw error
      } else {
        const { data: userData, error: userError } = await supabase.auth.getUser()
        if (userError) throw userError
        const { error } = await supabase.from('public_announcements').insert({
          category, title: safeTitle, content: safeContent,
          is_published: false, published_at: null,
          created_by: userData.user?.id ?? null
        })
        if (error) throw error
      }
      const wasEditing = Boolean(editingId)
      resetEditor()
      setMessage(wasEditing ? 'Đã lưu thành bản nháp; cần duyệt và đăng lại.' : 'Đã lưu bản nháp, chưa hiển thị cho người dân.')
      await load()
    } catch {
      setMessage('Không lưu được thông báo. Kiểm tra kết nối và quyền quản trị.')
    } finally {
      setBusy(false)
    }
  }

  async function togglePublish(item: Announcement) {
    if (!supabase || !isAdmin || busy) return
    const next = !item.is_published
    if (next && !window.confirm('Xác nhận đã đọc lại nội dung, bỏ dữ liệu cá nhân/khuôn mặt/địa chỉ riêng tư và không đăng cáo buộc chưa được kiểm chứng?')) return
    setBusy(true)
    try {
      const { error } = await supabase.from('public_announcements').update({
        is_published: next,
        published_at: next ? new Date().toISOString() : null
      }).eq('id', item.id)
      if (error) throw error
      setMessage(next ? 'Đã duyệt và đăng thông báo.' : 'Đã gỡ thông báo khỏi bảng tin.')
      await load()
    } catch {
      setMessage('Không đổi được trạng thái đăng. Kiểm tra kết nối và quyền quản trị.')
    } finally {
      setBusy(false)
    }
  }

  async function remove(item: Announcement) {
    if (!supabase || !isAdmin || busy || !window.confirm('Xóa thông báo này?')) return
    setBusy(true)
    try {
      const { error } = await supabase.from('public_announcements').delete().eq('id', item.id)
      if (error) throw error
      setMessage('Đã xóa thông báo.')
      await load()
    } catch {
      setMessage('Không xóa được thông báo. Kiểm tra kết nối và quyền quản trị.')
    } finally {
      setBusy(false)
    }
  }

  const visibleItems = showAdminTools && isAdmin ? items : items.filter(item => item.is_published)

  return <section className="announcements-section">
    <div className="panel announcements-panel">
      <p className="eyebrow">TIN TỨC · THÔNG BÁO</p>
      <h2>Bảng tin Ninh Xá Số</h2>
      {loading ? <p className="muted" role="status">Đang tải bảng tin…</p> : visibleItems.length === 0 ? <div className="empty">{message || 'Chưa có thông báo được duyệt đăng.'}</div> :
        <div className="announcement-list">{visibleItems.map(item => <article className="announcement-card" key={item.id}>
          <div className="announcement-meta"><span>{item.category}</span><time>{new Date(item.published_at ?? item.created_at).toLocaleDateString('vi-VN')}</time></div>
          <h3>{item.title}</h3>
          {showAdminTools && isAdmin ? <p style={{ whiteSpace: 'pre-wrap' }}>{item.content}</p> : <>
            <button type="button" className="outline" aria-expanded={openedId === item.id} aria-controls={'announcement-' + item.id} onClick={() => setOpenedId(current => current === item.id ? null : item.id)}>{openedId === item.id ? 'Thu gọn tin' : 'Xem nội dung'}</button>
            {openedId === item.id && <div id={'announcement-' + item.id} className="announcement-content" style={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}><p>{item.content}</p></div>}
          </>}
          {showAdminTools && isAdmin && <div className="announcement-actions">
            <button className="outline" onClick={() => startEdit(item)}>Sửa nội dung</button>
            <button className="outline" onClick={() => void togglePublish(item)}>{item.is_published ? 'Gỡ khỏi bảng tin' : 'Duyệt và đăng'}</button>
            <button className="outline danger-outline" onClick={() => void remove(item)}>Xóa</button>
          </div>}
        </article>)}</div>}
      {message && !showAdminTools && <p className="alert" role="status">{message}</p>}
    </div>
    {showAdminTools && isAdmin && <div className="panel announcement-editor">
      <p className="eyebrow">QUẢN TRỊ BẢNG TIN</p>
      <h2>{editingId ? 'Sửa bản nháp' : 'Soạn thông báo'}</h2>
      <form onSubmit={createAnnouncement}>
        <label>Nhóm thông báo</label>
        <select value={category} onChange={e => setCategory(e.target.value)}>
          <option>Thông báo</option><option>An ninh, trật tự</option><option>Đô thị, môi trường</option><option>Lịch sinh hoạt</option>
        </select>
        <label>Tiêu đề</label><input value={title} onChange={e => setTitle(e.target.value)} required minLength={3} maxLength={180}/>
        <label className="field-help">Nội dung đã rà soát, không chứa dữ liệu cá nhân hoặc cáo buộc chưa kiểm chứng</label>
        <DescriptionTextarea value={content} onChange={e => setContent(e.target.value)} required minLength={3} maxLength={5000} rows={5}/>
        <p className="field-help">Bản lưu là bản nháp; cần duyệt trước khi đăng công khai.</p>
        <div className="editor-actions">
          <button className="primary" disabled={busy}>{busy ? 'Đang lưu…' : editingId ? 'Lưu bản nháp' : 'Tạo bản nháp'}</button>
          {editingId && <button type="button" className="outline" onClick={resetEditor}>Hủy sửa</button>}
        </div>
      </form>
      {message && <p className="alert" role="status">{message}</p>}
    </div>}
  </section>
}

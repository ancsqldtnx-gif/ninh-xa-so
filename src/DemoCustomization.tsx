import { useState } from 'react'

type Item = { id: string; name: string; visible: boolean }
type Group = 'home' | 'emergency' | 'categories'
const initial: Record<Group, Item[]> = {
  home: [
    { id: 'home-1', name: 'Gửi phản ánh', visible: true },
    { id: 'home-2', name: 'Bảng tin', visible: true },
    { id: 'home-3', name: 'Trường hợp khẩn cấp', visible: true }
  ],
  emergency: [
    { id: 'emergency-1', name: 'Phòng cháy, chữa cháy', visible: true },
    { id: 'emergency-2', name: 'Cấp cứu y tế', visible: true },
    { id: 'emergency-3', name: 'An ninh, trật tự', visible: true }
  ],
  categories: [
    { id: 'category-1', name: 'Vệ sinh môi trường', visible: true },
    { id: 'category-2', name: 'Hạ tầng', visible: true },
    { id: 'category-3', name: 'Khác', visible: true }
  ]
}
const labels: Record<Group, string> = { home: 'Trang chủ', emergency: 'Trường hợp khẩn cấp', categories: 'Danh mục phản ánh' }
const fresh = () => Object.fromEntries(Object.entries(initial).map(([k, v]) => [k, v.map(x => ({ ...x }))])) as Record<Group, Item[]>

export default function DemoCustomization() {
  const [group, setGroup] = useState<Group>('home')
  const [draft, setDraft] = useState(fresh)
  const [published, setPublished] = useState(fresh)
  const [previous, setPrevious] = useState<Partial<Record<Group, Item[]>>>({})
  const [message, setMessage] = useState('')
  const [newName, setNewName] = useState('')
  const [nextId, setNextId] = useState(1)
  const items = draft[group]
  function change(next: Item[]) {
    setDraft(old => ({ ...old, [group]: next }))
    setMessage('Đã chỉnh bản nháp; chưa áp dụng vào bản công bố thử.')
  }
  function move(index: number, delta: number) {
    const next = [...items]
    const target = index + delta
    if (target < 0 || target >= next.length) return
    ;[next[index], next[target]] = [next[target], next[index]]
    change(next)
  }
  function publish() {
    setPrevious(old => ({ ...old, [group]: published[group].map(x => ({ ...x })) }))
    setPublished({ ...published, [group]: items.map(x => ({ ...x })) })
    setMessage('Đã công bố thử trong bộ nhớ của demo.')
  }
  function restore() {
    const prior = previous[group]
    if (!prior) return
    setPublished({ ...published, [group]: prior.map(x => ({ ...x })) })
    setDraft(old => ({ ...old, [group]: prior.map(x => ({ ...x })) }))
    setPrevious(old => ({ ...old, [group]: undefined }))
    setMessage('Đã khôi phục nhóm đang chọn về bản công bố trước.')
  }
  return <div className="demo-content">
    <p><strong>Tùy biến hệ thống — mô phỏng</strong></p>
    <p>Chỉ thử trên dữ liệu giả. Không thay đổi ứng dụng thật hoặc hồ sơ đang xử lý.</p>
    <label>Khu vực <select value={group} onChange={e => { setGroup(e.target.value as Group); setNewName(''); setMessage('') }}>
      {(Object.keys(labels) as Group[]).map(k => <option key={k} value={k}>{labels[k]}</option>)}
    </select></label>
    {items.map((item, index) => <article className="demo-news" key={item.id}>
      <label>Tên hiển thị <input value={item.name} maxLength={100} onChange={e => change(items.map(x => x.id === item.id ? { ...x, name: e.target.value } : x))} /></label>
      <div className="demo-inline-actions">
        <button type="button" disabled={index === 0} onClick={() => move(index, -1)}>Đưa lên</button>
        <button type="button" disabled={index === items.length - 1} onClick={() => move(index, 1)}>Đưa xuống</button>
        <button type="button" onClick={() => change(items.map(x => x.id === item.id ? { ...x, visible: !x.visible } : x))}>{item.visible ? 'Ẩn thử' : 'Hiện lại'}</button>
      </div>
      <small>{item.visible ? 'Đang hiển thị trong bản nháp' : 'Đang ẩn trong bản nháp'}</small>
    </article>)}
    {group !== 'home' && <form className="demo-create-news" onSubmit={e => {
      e.preventDefault()
      if (!newName.trim()) return
      change([...items, { id: 'new-' + nextId, name: newName.trim(), visible: true }])
      setNextId(nextId + 1); setNewName('')
    }}><label>Tên mục mới <input value={newName} onChange={e => setNewName(e.target.value)} required maxLength={100} /></label><button type="submit">Thêm mục giả</button></form>}
    <div className="demo-inline-actions">
      <button type="button" disabled={items.some(x => !x.name.trim())} onClick={publish}>Công bố thử nhóm này</button>
      <button type="button" className="secondary" disabled={!previous[group]} onClick={restore}>Khôi phục bản trước</button>
      <button type="button" className="secondary" onClick={() => { setDraft(old => ({ ...old, [group]: published[group].map(x => ({ ...x })) })); setMessage('Đã hủy nháp của nhóm này.') }}>Hủy nháp nhóm</button>
    </div>
    {message && <p role="status">{message}</p>}
    <div className="demo-public-news"><strong>Xem trước bản công bố thử: {labels[group]}</strong>
      {published[group].filter(x => x.visible).map(x => <p key={x.id}>{x.name}</p>)}
      {!published[group].some(x => x.visible) && <p>Không có mục hiển thị.</p>}
    </div>
  </div>
}

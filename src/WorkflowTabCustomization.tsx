import { useEffect, useState, type ReactElement } from 'react'

export type TabItem = { id: string; label: string; protected?: boolean }
type Preferences = { labels: Record<string, string>; hidden: string[]; order: Record<string, string[]> }
const empty = (): Preferences => ({ labels: {}, hidden: [], order: {} })

export function useTabPreferences(account: string) {
  const key = 'ninh-xa-admin-tabs-v1:' + account
  const [prefs, setPrefs] = useState<Preferences>(() => {
    try {
      const raw = localStorage.getItem(key)
      if (!raw) return empty()
      const p = JSON.parse(raw)
      return { labels: p.labels ?? {}, hidden: Array.isArray(p.hidden) ? p.hidden : [], order: p.order ?? {} }
    } catch { return empty() }
  })
  const [editor, setEditor] = useState<{ group: string; item?: string } | null>(null)
  const [draft, setDraft] = useState('')
  const [saveError, setSaveError] = useState(false)
  useEffect(() => {
    try { localStorage.setItem(key, JSON.stringify(prefs)); setSaveError(false) }
    catch { setSaveError(true) }
  }, [key, prefs])
  function ordered(group: string, items: TabItem[]) {
    const ids = prefs.order[group] ?? []
    return [...items].sort((a, b) => {
      const ai = ids.indexOf(a.id), bi = ids.indexOf(b.id)
      return (ai < 0 ? ids.length + items.indexOf(a) : ai) - (bi < 0 ? ids.length + items.indexOf(b) : bi)
    })
  }
  function open(group: string, item?: TabItem) {
    setDraft(item ? (prefs.labels[item.id] ?? item.label) : '')
    setEditor({ group, item: item?.id })
  }
  function move(group: string, items: TabItem[], id: string, delta: number) {
    const ids = ordered(group, items).map(x => x.id)
    const i = ids.indexOf(id), j = i + delta
    if (i < 0 || j < 0 || j >= ids.length) return
    ;[ids[i], ids[j]] = [ids[j], ids[i]]
    setPrefs(p => ({ ...p, order: { ...p.order, [group]: ids } }))
  }
  function rename(item: TabItem) {
    const value = draft.trim()
    if (!value) return
    setPrefs(p => ({ ...p, labels: { ...p.labels, [item.id]: value } }))
  }
  function hide(item: TabItem, hidden: boolean) {
    if (item.protected) return
    setPrefs(p => ({ ...p, hidden: hidden ? [...new Set([...p.hidden, item.id])] : p.hidden.filter(id => id !== item.id) }))
  }
  function reset(item: TabItem) {
    setPrefs(p => { const labels = { ...p.labels }; delete labels[item.id]; return { ...p, labels } })
    setDraft(item.label)
  }
  return { prefs, editor, setEditor, draft, setDraft, ordered, open, move, rename, hide, reset, saveError }
}
type Controller = ReturnType<typeof useTabPreferences>

export function EditableTabNav({ group, items, controller: c, children, className }: {
  group: string; items: TabItem[]; controller: Controller; children: ReactElement[]; className: string
}) {
  return <nav className={className} role="tablist" aria-label={group}>
    {c.ordered(group, items).filter(item => !c.prefs.hidden.includes(item.id)).map(item => {
      const button = children[items.findIndex(x => x.id === item.id)]
      return <div className="workflow-tab-wrap" key={item.id}>
        <div className="workflow-tab-label">{button && <TabLabel element={button} label={c.prefs.labels[item.id] ?? item.label} />}</div>
        <button type="button" className="workflow-tab-more" aria-label={'Tùy chỉnh ' + (c.prefs.labels[item.id] ?? item.label)} onClick={() => c.open(group, item)}>⋮</button>
      </div>
    })}
  </nav>
}
import { cloneElement } from 'react'
function TabLabel({ element, label }: { element: ReactElement; label: string }) {
  const original = element.props as { children?: import('react').ReactNode }
  const parts = Array.isArray(original.children) ? original.children : [original.children]
  const updated = parts.map(part => typeof part === 'string' ? label : (
    typeof part === 'object' && part !== null && 'type' in part && part.type === 'span'
      ? cloneElement(part as ReactElement<{ children?: import('react').ReactNode }>, {}, label) : part
  ))
  return cloneElement(element, {}, ...updated)
}

export function TabEditor({ groups, controller: c }: { groups: Record<string, TabItem[]>; controller: Controller }) {
  if (!c.editor) return null
  const { group, item: id } = c.editor
  const items = c.ordered(group, groups[group] ?? [])
  const selected = items.find(x => x.id === id)
  return <div className="workflow-tab-overlay" onClick={() => c.setEditor(null)}>
    <section className="workflow-tab-dialog" role="dialog" aria-modal="true" aria-label="Tùy chỉnh tab" onClick={e => e.stopPropagation()}>
      <header><strong>Tùy chỉnh tab</strong><button type="button" onClick={() => c.setEditor(null)}>Đóng</button></header>
      <p>{group}</p>
      {selected && <div className="workflow-tab-edit">
        <label>Tên hiển thị<input value={c.draft} maxLength={60} onChange={e => c.setDraft(e.target.value)} /></label>
        <div><button type="button" disabled={!c.draft.trim()} onClick={() => c.rename(selected)}>Lưu tên</button> <button type="button" onClick={() => c.reset(selected)}>Tên mặc định</button></div>
      </div>}
      <p>Sắp xếp và quản lý hiển thị</p>
      <div className="workflow-tab-list">{items.map((item, i) => <div key={item.id}>
        <span>{c.prefs.labels[item.id] ?? item.label}{c.prefs.hidden.includes(item.id) ? ' (đã ẩn)' : ''}</span>
        <button type="button" disabled={i === 0} onClick={() => c.move(group, items, item.id, -1)} aria-label="Di chuyển lên">↑</button>
        <button type="button" disabled={i === items.length - 1} onClick={() => c.move(group, items, item.id, 1)} aria-label="Di chuyển xuống">↓</button>
        {item.protected ? <small>Tab cốt lõi</small> : <button type="button" onClick={() => c.hide(item, !c.prefs.hidden.includes(item.id))}>{c.prefs.hidden.includes(item.id) ? 'Khôi phục' : 'Ẩn'}</button>}
      </div>)}</div>
      <small>Tab hệ thống không bị xóa vĩnh viễn. Tùy chỉnh lưu trên trình duyệt này.</small>
      {c.saveError && <p>Không lưu được trên trình duyệt. Thay đổi có thể mất khi tải lại.</p>}
    </section>
  </div>
}

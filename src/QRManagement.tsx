import { useEffect, useMemo, useState, type FormEvent } from 'react'
import * as QRCode from 'qrcode'
import { supabase } from './lib'

type AnnouncementOption = { id: string; title: string; category: string; is_published: boolean }
type QrRow = {
  id: string; code: string; label: string; category: string; target_type: 'announcement' | 'url'
  announcement_id: string | null; target_url: string | null; status: 'draft' | 'active' | 'paused' | 'revoked'
  scan_count: number; last_scanned_at: string | null; created_at: string; updated_at: string
}
const categoryOptions = ['Thông báo','Cảnh báo','Tuyên truyền','Sự kiện','Dịch vụ công','Địa điểm','Tra cứu phản ánh','Khác']
const statusText: Record<QrRow['status'], string> = { draft:'Bản nháp', active:'Đang hoạt động', paused:'Tạm khóa', revoked:'Đã thu hồi' }

export default function QRManagement() {
  const [authorized,setAuthorized]=useState(false)
  const [checking,setChecking]=useState(true)
  const [rows,setRows]=useState<QrRow[]>([])
  const [announcements,setAnnouncements]=useState<AnnouncementOption[]>([])
  const [loading,setLoading]=useState(false)
  const [dataReady,setDataReady]=useState(false)
  const [busy,setBusy]=useState(false)
  const [message,setMessage]=useState('')
  const [label,setLabel]=useState('')
  const [category,setCategory]=useState(categoryOptions[0])
  const [targetType,setTargetType]=useState<'announcement'|'url'>('announcement')
  const [announcementId,setAnnouncementId]=useState('')
  const [targetUrl,setTargetUrl]=useState('')
  const [editingId,setEditingId]=useState<string|null>(null)
  const [selectedId,setSelectedId]=useState<string|null>(null)
  const [qrImage,setQrImage]=useState('')
  const [audit,setAudit]=useState<Array<{id:number;action:string;actor_id:string|null;created_at:string;details:Record<string,unknown>}>>([])
  const selected=useMemo(()=>rows.find(row=>row.id===selectedId)||null,[rows,selectedId])

  async function verifyAndLoad() {
    if (!supabase) { setChecking(false); setMessage('Chưa cấu hình kết nối dữ liệu.'); return }
    setChecking(true)
    try {
      const {data:userData,error:userError}=await supabase.auth.getUser()
      if(userError) throw userError
      const userId=userData.user?.id
      if(!userId){setAuthorized(false);return}
      const {data:member,error}=await supabase.from('admin_members').select('user_id').eq('user_id',userId).maybeSingle()
      if(member && !error){setAuthorized(true);await Promise.all([loadRows(),loadAnnouncements()])}
      else setAuthorized(false)
    } catch { setAuthorized(false);setMessage('Không xác minh được quyền quản trị QR.'); }
    finally {setChecking(false)}
  }

  async function loadRows() {
    if(!supabase)return
    setLoading(true)
    try {
      const {data,error}=await supabase.from('qr_codes').select('id,code,label,category,target_type,announcement_id,target_url,status,scan_count,last_scanned_at,created_at,updated_at').order('created_at',{ascending:false}).limit(200)
      if(error)throw error
      setRows((data||[]) as QrRow[])
      setDataReady(true)
    } catch {setDataReady(false);setMessage('Cơ sở dữ liệu QR chưa được kích hoạt hoặc tài khoản chưa có quyền. Chức năng ghi dữ liệu đang khóa an toàn.')}
    finally {setLoading(false)}
  }

  async function loadAnnouncements() {
    if(!supabase)return
    const {data,error}=await supabase.from('public_announcements').select('id,title,category,is_published').eq('is_published',true).order('published_at',{ascending:false}).limit(100)
    if(error)throw error
    setAnnouncements((data||[]) as AnnouncementOption[])
  }

  useEffect(()=>{void verifyAndLoad()},[])
  useEffect(()=>{if(!supabase||!selectedId){setAudit([]);return}void supabase.from('qr_audit_logs').select('id,action,actor_id,created_at,details').eq('qr_code_id',selectedId).order('created_at',{ascending:false}).limit(12).then(({data,error})=>{if(!error)setAudit((data||[]) as typeof audit)})},[selectedId,rows])

  function resetForm() {
    setEditingId(null);setLabel('');setCategory(categoryOptions[0]);setTargetType('announcement');setAnnouncementId('');setTargetUrl('')
  }

  function editRow(row:QrRow) {
    setEditingId(row.id);setLabel(row.label);setCategory(row.category);setTargetType(row.target_type);setAnnouncementId(row.announcement_id||'');setTargetUrl(row.target_url||'');setMessage('Đổi đích liên kết sẽ đưa mã về bản nháp để kiểm tra và kích hoạt lại.')
  }

  async function save(event:FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if(!supabase||!authorized||!dataReady||busy)return
    const safeLabel=label.trim()
    if(safeLabel.length<2||safeLabel.length>120){setMessage('Tên mã QR phải từ 2 đến 120 ký tự.');return}
    if(targetType==='announcement'&&!announcementId){setMessage('Hãy chọn một bài viết đã được duyệt đăng trên Bảng tin.');return}
    if(targetType==='url'){
      try{const url=new URL(targetUrl.trim());if(url.protocol!=='https:')throw new Error('https-required')}catch{setMessage('Liên kết ngoài phải là địa chỉ HTTPS hợp lệ.');return}
    }
    setBusy(true);setMessage('')
    try{
      const payload={label:safeLabel,category,target_type:targetType,announcement_id:targetType==='announcement'?announcementId:null,target_url:targetType==='url'?targetUrl.trim():null}
      if(editingId){
        const {error}=await supabase.from('qr_codes').update(payload).eq('id',editingId)
        if(error)throw error
        setMessage('Đã cập nhật cấu hình. Mã được đưa về bản nháp nếu đích nội dung thay đổi.')
      }else{
        const {error}=await supabase.from('qr_codes').insert(payload)
        if(error)throw error
        setMessage('Đã tạo mã QR ở trạng thái bản nháp. Kiểm tra rồi mới kích hoạt.')
      }
      resetForm();await loadRows()
    }catch{setMessage('Không lưu được mã QR. Kiểm tra quyền quản trị và cấu hình dữ liệu.')}
    finally{setBusy(false)}
  }

  async function changeStatus(row:QrRow,next:QrRow['status']) {
    if(!supabase||!authorized||busy)return
    if(next==='active'&&row.target_type==='announcement'&&!announcements.some(item=>item.id===row.announcement_id)){setMessage('Bài viết đích chưa được công khai hoặc đã bị gỡ. Không thể kích hoạt QR.');return}
    const prompts:Record<string,string>={active:'Kích hoạt mã QR này?',paused:'Tạm khóa mã QR này?',revoked:'Thu hồi mã QR này? Mã đã thu hồi không thể kích hoạt lại.'}
    if(!window.confirm(prompts[next]||'Xác nhận thay đổi trạng thái?'))return
    setBusy(true);setMessage('')
    try{
      const {error}=await supabase.from('qr_codes').update({status:next}).eq('id',row.id)
      if(error)throw error
      setMessage('Đã cập nhật trạng thái: '+statusText[next]+'.')
      await loadRows()
    }catch{setMessage('Không cập nhật được trạng thái mã QR.')}
    finally{setBusy(false)}
  }

  async function prepareQr(row:QrRow) {
    const link=new URL('/?qr='+encodeURIComponent(row.code),window.location.origin).toString()
    try{
      const image=await QRCode.toDataURL(link,{width:720,margin:2,errorCorrectionLevel:'Q',type:'image/png'})
      setSelectedId(row.id);setQrImage(image)
    }catch{setMessage('Không tạo được ảnh QR.')}
  }

  function downloadQr() {
    if(!selected||!qrImage)return
    const anchor=document.createElement('a');anchor.href=qrImage;anchor.download='QR-Ninh-Xa-'+selected.code.slice(0,8)+'.png';anchor.click()
  }

  function printQr() {
    if(!selected||!qrImage)return
    const popup=window.open('','_blank')
    if(!popup){setMessage('Trình duyệt đã chặn cửa sổ in. Hãy cho phép cửa sổ bật lên rồi thử lại.');return}
    const safeTitle=selected.label.replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]||char))
    popup.document.write('<!doctype html><html lang="vi"><head><meta charset="utf-8"><title>QR Ninh Xá</title><style>body{font-family:Arial,sans-serif;text-align:center;padding:24px}img{width:320px;height:320px}h1{font-size:24px}</style></head><body><h1>'+safeTitle+'</h1><img src="'+qrImage+'" alt="Mã QR Ninh Xá"><p>Quét mã để mở nội dung trên Ninh Xá Số</p><script>window.onload=()=>window.print()</script></body></html>')
    popup.document.close()
  }

  if(checking)return <section className="panel qr-admin-panel"><p>Đang xác minh quyền quản trị…</p></section>
  if(!authorized)return <section className="panel qr-admin-panel"><h3>Quản lý QR Ninh Xá</h3><p className="muted">Chỉ tài khoản quản trị được cấp quyền mới sử dụng chức năng này.</p>{message&&<p className="alert">{message}</p>}</section>

  return <section className="panel qr-admin-panel">
    <div className="qr-admin-heading"><div><p className="eyebrow">QUẢN TRỊ HỆ THỐNG</p><h2>Quản lý QR Ninh Xá</h2><p className="muted">Tạo mã dẫn tới bài viết Bảng tin hoặc liên kết HTTPS. Nội dung vẫn được quản lý tại nguồn, không nhân bản thành bản tin thứ hai.</p></div><button type="button" className="outline" onClick={()=>void loadRows()}>Làm mới</button></div>
    <div className="qr-admin-metrics"><article><span>Tổng mã QR</span><strong>{rows.length}</strong></article><article><span>Đang hoạt động</span><strong>{rows.filter(row=>row.status==='active').length}</strong></article><article><span>Lượt mở nội dung</span><strong>{rows.reduce((sum,row)=>sum+Number(row.scan_count||0),0)}</strong></article></div>
    <form className="qr-admin-form" onSubmit={save}>
      <h3>{editingId?'Cập nhật mã QR':'Tạo mã QR mới'}</h3>
      <label>Tên mã QR<input value={label} onChange={e=>setLabel(e.target.value)} required minLength={2} maxLength={120} placeholder="Ví dụ: Cảnh báo phòng cháy tại nhà văn hóa"/></label>
      <div className="qr-admin-form-grid"><label>Nhóm nội dung<select value={category} onChange={e=>setCategory(e.target.value)}>{categoryOptions.map(item=><option key={item}>{item}</option>)}</select></label><label>Loại liên kết<select value={targetType} onChange={e=>setTargetType(e.target.value as 'announcement'|'url')}><option value="announcement">Bài viết Bảng tin</option><option value="url">Trang web HTTPS</option></select></label></div>
      {targetType==='announcement'?<label>Bài viết đã duyệt đăng<select value={announcementId} onChange={e=>setAnnouncementId(e.target.value)} required><option value="">-- Chọn bài viết --</option>{announcements.map(item=><option key={item.id} value={item.id}>[{item.category}] {item.title}</option>)}</select><small>Chỉ hiển thị bài viết đang công khai trên Bảng tin.</small></label>:<label>Đường dẫn HTTPS<input type="url" value={targetUrl} onChange={e=>setTargetUrl(e.target.value)} placeholder="https://…" required/></label>}
      <div className="qr-admin-actions"><button type="submit" className="primary" disabled={busy||!dataReady}>{busy?'Đang lưu…':editingId?'Lưu thay đổi':'Tạo mã QR'}</button>{editingId&&<button type="button" className="outline" onClick={resetForm}>Hủy sửa</button>}</div>
    </form>
    {message&&<p className="alert" role="status">{message}</p>}
    <div className="qr-admin-list-heading"><h3>Danh sách mã QR</h3><span>{loading?'Đang tải…':rows.length+' mã'}</span></div>
    {rows.length===0&&!loading?<div className="empty">Chưa có mã QR nào. Hãy tạo mã đầu tiên.</div>:<div className="qr-admin-list">{rows.map(row=><article className="qr-admin-row" key={row.id}>
      <div className="qr-admin-row-main"><div><strong>{row.label}</strong><span>{row.category} · {statusText[row.status]}</span><small>{row.target_type==='announcement'?'Liên kết bài viết Bảng tin':'Liên kết HTTPS'} · {Number(row.scan_count||0)} lượt mở</small></div><button type="button" className="outline" onClick={()=>void prepareQr(row)}>Xem mã</button></div>
      <div className="qr-admin-row-actions"><button type="button" className="outline" onClick={()=>editRow(row)} disabled={row.status==='revoked'}>Sửa</button>{row.status==='draft'||row.status==='paused'?<button type="button" className="outline" onClick={()=>void changeStatus(row,'active')} disabled={busy||!dataReady}>Kích hoạt</button>:row.status==='active'?<button type="button" className="outline" onClick={()=>void changeStatus(row,'paused')} disabled={busy||!dataReady}>Tạm khóa</button>:null}{row.status!=='revoked'&&<button type="button" className="outline danger-outline" onClick={()=>void changeStatus(row,'revoked')} disabled={busy||!dataReady}>Thu hồi</button>}</div>
    </article>)}</div>}
    {selected&&qrImage&&<div className="qr-admin-preview"><div><h3>{selected.label}</h3><p className="muted">Mã chỉ mở được nội dung khi ở trạng thái Đang hoạt động.</p><img src={qrImage} alt={'Mã QR '+selected.label}/></div><div className="qr-admin-actions"><button type="button" className="primary" onClick={downloadQr}>Tải ảnh PNG</button><button type="button" className="outline" onClick={printQr}>In mã QR</button><button type="button" className="outline" onClick={()=>{setSelectedId(null);setQrImage('')}}>Đóng</button></div><div className="qr-audit-history"><h4>Lịch sử thao tác gần đây</h4>{audit.length===0?<p className="muted">Chưa có nhật ký.</p>:audit.map(item=><div key={item.id}><strong>{({created:'Tạo mã',updated:'Cập nhật',activated:'Kích hoạt',paused:'Tạm khóa',revoked:'Thu hồi'} as Record<string,string>)[item.action]||item.action}</strong><time>{new Date(item.created_at).toLocaleString('vi-VN')}</time></div>)}</div></div>}
  </section>
}

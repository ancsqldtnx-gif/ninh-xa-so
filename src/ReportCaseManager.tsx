import { useEffect, useMemo, useState, type FormEvent } from 'react'
import ReportImages from './ReportImages'
import { supabase } from './lib'

type CaseStatus = 'received'|'verifying'|'assigned'|'processing'|'transferred'|'awaiting_authority'|'result_received'|'review_pending'|'completed'|'paused'|'out_of_scope'|'insufficient_info'|'resolved'
type CaseRow = { id:string; report_code:string; category:string; description:string; location_text:string; contact:string|null; status:CaseStatus; created_at:string; updated_at:string }
type Staff = { id:string; display_name:string; role_key:string; is_active:boolean }
type Assignment = { id:string; report_id:string; staff_id:string; due_at:string|null; note:string; is_current:boolean; staff?:Staff }
type Transfer = { id:string; report_id:string; agency_name:string; sent_at:string; reference_number:string|null; response_due_at:string|null; response_summary:string|null; transfer_status:string }
type EventRow = { id:string; report_id:string; title:string; detail:string; created_at:string; event_type:string; from_status:string|null; to_status:string|null }
const labels:Record<CaseStatus,string> = {
  received:'Mới tiếp nhận',verifying:'Đang xác minh',assigned:'Đã phân công',processing:'Đang xử lý tại TDP',
  transferred:'Đã chuyển cơ quan',awaiting_authority:'Chờ cơ quan phản hồi',result_received:'Đã nhận kết quả',
  review_pending:'Chờ lãnh đạo duyệt',completed:'Hoàn tất theo dõi',paused:'Tạm dừng',
  out_of_scope:'Không thuộc phạm vi',insufficient_info:'Thiếu thông tin',resolved:'Đã xử lý (cũ)'
}
const statusOptions:CaseStatus[]=['received','verifying','assigned','processing','review_pending','paused','out_of_scope','insufficient_info']
const roleLabels:Record<string,string>={intake:'Tiếp nhận',leader:'Lãnh đạo TDP',assignee:'Người xử lý',coordinator:'Phối hợp',reviewer:'Kiểm tra kết quả'}

export default function ReportCaseManager({role='leader'}:{role?:string}){
  const isLeader=role==='leader'
  const canTransfer=isLeader||role==='coordinator'
  const canReview=isLeader||role==='reviewer'
  const canAssign=isLeader
  const canUpdateStatus=isLeader||role==='intake'||role==='coordinator'||role==='assignee'
  const [cases,setCases]=useState<CaseRow[]>([])
  const [staff,setStaff]=useState<Staff[]>([])
  const [assignments,setAssignments]=useState<Assignment[]>([])
  const [transfers,setTransfers]=useState<Transfer[]>([])
  const [events,setEvents]=useState<EventRow[]>([])
  const [selected,setSelected]=useState('')
  const [tab,setTab]=useState<'cases'|'staff'|'overdue'>('cases')
  const [filter,setFilter]=useState('all')
  const [busy,setBusy]=useState(false)
  const [message,setMessage]=useState('')
  const [staffName,setStaffName]=useState('')
  const [staffRole,setStaffRole]=useState('assignee')
  const [staffUserId,setStaffUserId]=useState('')
  const [eventVisibility,setEventVisibility]=useState<'internal'|'citizen'>('internal')
  const [assignee,setAssignee]=useState('')
  const [dueAt,setDueAt]=useState('')
  const [assignmentNote,setAssignmentNote]=useState('')
  const [agency,setAgency]=useState('')
  const [reference,setReference]=useState('')
  const [responseDue,setResponseDue]=useState('')
  const [eventTitle,setEventTitle]=useState('')
  const [eventDetail,setEventDetail]=useState('')
  const [reviewNote,setReviewNote]=useState('')
  const [responseSummary,setResponseSummary]=useState('')
  const [currentUser,setCurrentUser]=useState('')

  const activeAssignments=useMemo(()=>assignments.filter(a=>a.is_current),[assignments])
  const selectedCase=cases.find(c=>c.id===selected)
  const selectedAssignment=activeAssignments.find(a=>a.report_id===selected)
  const selectedTransfers=transfers.filter(t=>t.report_id===selected)
  const selectedEvents=events.filter(e=>e.report_id===selected)
  const visible=cases.filter(c=>filter==='all'||c.status===filter)
  const overdueAssignments=activeAssignments.filter(a=>a.due_at&&new Date(a.due_at).getTime()<Date.now())
  const overdueTransfers=transfers.filter(t=>t.transfer_status!=='responded'&&t.response_due_at&&new Date(t.response_due_at).getTime()<Date.now())
  const overdue=overdueAssignments.length+overdueTransfers.length

  async function load(){
    if(!supabase)return
    setBusy(true);setMessage('')
    try{
      const [c,s,a,t,e,u]=await Promise.all([
        supabase.from('reports').select('id,report_code,category,description,location_text,contact,status,created_at,updated_at').order('created_at',{ascending:false}).limit(300),
        supabase.from('report_staff').select('id,display_name,role_key,is_active').order('display_name'),
        supabase.from('report_assignments').select('id,report_id,staff_id,due_at,note,is_current'),
        supabase.from('report_transfers').select('id,report_id,agency_name,sent_at,reference_number,response_due_at,response_summary,transfer_status').order('sent_at',{ascending:false}),
        supabase.from('report_events').select('id,report_id,title,detail,created_at,event_type,from_status,to_status').order('created_at',{ascending:false}).limit(1000),
        supabase.auth.getUser()
      ])
      for(const x of [c,s,a,t,e])if(x.error)throw x.error
      setCases((c.data??[]) as CaseRow[]);setStaff((s.data??[]) as Staff[]);setAssignments((a.data??[]) as Assignment[])
      setTransfers((t.data??[]) as Transfer[]);setEvents((e.data??[]) as EventRow[]);setCurrentUser(u.data.user?.id??'')
      setSelected(old=>old&&c.data?.some((r:any)=>r.id===old)?old:(c.data?.[0]?.id??''))
    }catch(err){setMessage('Không tải được dữ liệu nghiệp vụ. Kiểm tra migration thử nghiệm và quyền truy cập. '+(err instanceof Error?err.message:''))}
    finally{setBusy(false)}
  }
  useEffect(()=>{void load()},[])

  async function transition(report:CaseRow,status:CaseStatus,title:string,detail=''){
    if(!supabase)return
    const {error}=await supabase.rpc('transition_report_case',{p_report_id:report.id,p_new_status:status,p_title:title,p_detail:detail})
    if(error)throw error
  }
  async function addStaff(e:FormEvent){
    e.preventDefault();if(!supabase||!staffName.trim())return
    setBusy(true);setMessage('')
    try{const {error}=await supabase.from('report_staff').insert({display_name:staffName.trim(),role_key:staffRole,user_id:staffUserId.trim()||null,created_by:currentUser||null});if(error)throw error
      setStaffName('');setStaffUserId('');setMessage('Đã thêm/liên kết đầu mối nhân sự.');await load()
    }catch(err){setMessage('Không thêm được nhân sự: '+(err instanceof Error?err.message:''))}finally{setBusy(false)}
  }
  async function assignCase(e:FormEvent){
    e.preventDefault();if(!supabase||!selectedCase||!assignee)return
    setBusy(true);setMessage('')
    try{
      const {error}=await supabase.rpc('assign_report_case',{p_report_id:selectedCase.id,p_staff_id:assignee,p_due_at:dueAt?new Date(dueAt).toISOString():null,p_note:assignmentNote})
      if(error)throw error
      setMessage('Đã cập nhật phân công và ghi nhật ký.');setAssignmentNote('');await load()
    }catch(err){setMessage('Phân công chưa hoàn tất: '+(err instanceof Error?err.message:''))}finally{setBusy(false)}
  }
  async function addTransfer(e:FormEvent){
    e.preventDefault();if(!supabase||!selectedCase||!agency.trim())return
    setBusy(true);setMessage('')
    try{
      const {error}=await supabase.rpc('record_report_transfer',{p_report_id:selectedCase.id,p_agency_name:agency.trim(),p_reference_number:reference.trim()||null,p_response_due_at:responseDue?new Date(responseDue).toISOString():null})
      if(error)throw error
      setAgency('');setReference('');setResponseDue('');setMessage('Đã ghi nhận việc chuyển cơ quan. Hồ sơ vẫn tiếp tục được theo dõi tại TDP.');await load()
    }catch(err){setMessage('Chưa ghi nhận được việc chuyển: '+(err instanceof Error?err.message:''))}finally{setBusy(false)}
  }
  async function recordResponse(transferId:string){
    if(!supabase||responseSummary.trim().length<3)return
    setBusy(true);setMessage('')
    try{
      const {error}=await supabase.rpc('record_authority_response',{p_transfer_id:transferId,p_response_summary:responseSummary.trim()})
      if(error)throw error
      setResponseSummary('');setMessage('Đã ghi nhận phản hồi của cơ quan.');await load()
    }catch(err){setMessage('Chưa ghi nhận được phản hồi: '+(err instanceof Error?err.message:''))}finally{setBusy(false)}
  }
  async function changeStatus(status:CaseStatus){
    if(!supabase||!selectedCase)return
    setBusy(true);setMessage('')
    try{await transition(selectedCase,status,'Cập nhật trạng thái hồ sơ','Cập nhật bởi quản trị viên.');setMessage('Đã cập nhật trạng thái.');await load()}
    catch(err){setMessage('Không thể chuyển trạng thái: '+(err instanceof Error?err.message:'Kiểm tra điều kiện chuyển trạng thái.'))}
    finally{setBusy(false)}
  }
  async function addEvent(e:FormEvent){
    e.preventDefault();if(!supabase||!selectedCase||!eventTitle.trim())return
    setBusy(true);setMessage('')
    try{const {error}=await supabase.from('report_events').insert({report_id:selectedCase.id,event_type:'note_added',title:eventTitle.trim(),detail:eventDetail.trim(),visibility:role==='assignee'?'internal':eventVisibility,actor_id:currentUser});if(error)throw error
      setEventTitle('');setEventDetail('');setEventVisibility('internal');setMessage('Đã thêm nhật ký xử lý.');await load()
    }catch(err){setMessage('Không ghi được nhật ký: '+(err instanceof Error?err.message:''))}finally{setBusy(false)}
  }
  async function review(outcome:'approve_close'|'request_more'|'reject_close'|'reopen'){
    if(!supabase||!selectedCase||reviewNote.trim().length<3)return
    setBusy(true);setMessage('')
    try{
      const {error}=await supabase.rpc('review_report_case',{p_report_id:selectedCase.id,p_outcome:outcome,p_note:reviewNote.trim()})
      if(error)throw error
      setReviewNote('');setMessage(outcome==='approve_close'?'Đã duyệt hoàn tất theo dõi.':'Đã ghi nhận ý kiến duyệt và chuyển hồ sơ về xử lý tiếp.');await load()
    }catch(err){setMessage('Thao tác duyệt chưa hoàn tất: '+(err instanceof Error?err.message:''))}finally{setBusy(false)}
  }

  return <div className="panel case-manager">
    <div className="dash-head"><div><p className="eyebrow">ĐIỀU HÀNH NGHIỆP VỤ</p><h2>Quản lý tiếp nhận và xử lý phản ánh</h2><p className="muted">Quản lý hồ sơ, giao việc, chuyển cơ quan và kiểm tra kết quả.</p></div><button className="outline" onClick={()=>void load()} disabled={busy}>{busy?'Đang tải…':'Làm mới'}</button></div>
    {message&&<p className="alert" role="status">{message}</p>}
    <div className="case-kpis">
      <div><strong>{cases.length}</strong><span>Tổng hồ sơ</span></div>
      <div><strong>{cases.filter(c=>!['completed','resolved','out_of_scope'].includes(c.status)).length}</strong><span>Đang theo dõi</span></div>
      <div><strong>{cases.filter(c=>['transferred','awaiting_authority'].includes(c.status)).length}</strong><span>Đang chờ cơ quan</span></div>
      <div><strong>{overdue}</strong><span>Việc đến hạn / quá hạn</span></div>
    </div>
    <nav className="tabs section-tabs" role="tablist" aria-label="Phân hệ quản lý hồ sơ">
      <button role="tab" aria-selected={tab==='cases'} className={tab==='cases'?'active':''} onClick={()=>setTab('cases')}>Hồ sơ và tiến độ</button>
      {isLeader&&<button role="tab" aria-selected={tab==='staff'} className={tab==='staff'?'active':''} onClick={()=>setTab('staff')}>Nhân sự và vai trò</button>}
      <button role="tab" aria-selected={tab==='overdue'} className={tab==='overdue'?'active':''} onClick={()=>setTab('overdue')}>Cần chú ý ({overdue})</button>
    </nav>
    {tab==='staff'?<div className="case-staff-panel">
      <h3>Danh sách người tham gia xử lý</h3><p className="small-muted">Tạo đầu mối và liên kết với tài khoản đã được mời vào Supabase Auth. Chỉ lãnh đạo TDP được quản lý danh sách nhân sự và phân quyền nghiệp vụ.</p>
      <form className="case-inline-form" onSubmit={addStaff}><input value={staffName} onChange={e=>setStaffName(e.target.value)} placeholder="Họ tên cán bộ" required maxLength={100}/><select value={staffRole} onChange={e=>setStaffRole(e.target.value)}>{Object.entries(roleLabels).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select><input value={staffUserId} onChange={e=>setStaffUserId(e.target.value)} placeholder="UUID tài khoản Auth đã mời (tuỳ chọn)" aria-label="UUID tài khoản đăng nhập"/><button className="primary" disabled={busy}>Thêm / liên kết</button></form>
      <div className="case-staff-list">{staff.map(s=><div key={s.id}><strong>{s.display_name}</strong><span>{roleLabels[s.role_key]??s.role_key}</span><small>{s.is_active?'Đang hoạt động':'Ngừng hoạt động'}</small></div>)}{staff.length===0&&<p className="empty">Chưa có đầu mối. Hãy thêm nhân sự giả lập để thử phân công.</p>}</div>
    </div>:tab==='overdue'?<div className="case-overdue-list">{overdueAssignments.map(a=>{const c=cases.find(x=>x.id===a.report_id);const s=staff.find(x=>x.id===a.staff_id);return <button key={a.id} className="case-overdue-item" onClick={()=>{setSelected(a.report_id);setTab('cases')}}><strong>{c?.report_code??'Hồ sơ'}</strong><span>Quá hạn phân công · {s?.display_name??'Chưa rõ người phụ trách'}</span><small>Hạn: {a.due_at?new Date(a.due_at).toLocaleString('vi-VN'):''}</small></button>})}{overdueTransfers.map(t=>{const c=cases.find(x=>x.id===t.report_id);return <button key={t.id} className="case-overdue-item" onClick={()=>{setSelected(t.report_id);setTab('cases')}}><strong>{c?.report_code??'Hồ sơ'}</strong><span>Quá hạn phản hồi cơ quan · {t.agency_name}</span><small>Hạn: {t.response_due_at?new Date(t.response_due_at).toLocaleString('vi-VN'):''}</small></button>})}{overdue===0&&<p className="empty">Chưa có phân công hoặc phản hồi cơ quan quá hạn.</p>}</div>:<div className="case-workspace">
      <div className="case-list-column"><div className="dash-tools"><select value={filter} onChange={e=>setFilter(e.target.value)}><option value="all">Tất cả trạng thái</option>{Object.entries(labels).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></div>
        <div className="case-list">{visible.map(c=><button key={c.id} className={'case-list-item '+(selected===c.id?'active':'')} onClick={()=>setSelected(c.id)}><strong>{c.report_code}</strong><span>{c.category}</span><small>{labels[c.status]??c.status} · {new Date(c.created_at).toLocaleDateString('vi-VN')}</small></button>)}{visible.length===0&&<p className="empty">Không có hồ sơ phù hợp.</p>}</div>
      </div>
      <div className="case-detail-column">{selectedCase?<><div className="case-detail-head"><div><p className="eyebrow">{selectedCase.report_code}</p><h3>{selectedCase.category}</h3><span>{new Date(selectedCase.created_at).toLocaleString('vi-VN')}</span></div><span className="case-status-chip">{labels[selectedCase.status]??selectedCase.status}</span></div>
        <p><b>Địa điểm:</b> {selectedCase.location_text}</p><p className="case-description">{selectedCase.description}</p>{selectedCase.contact&&<p><b>Liên hệ:</b> {selectedCase.contact}</p>}<ReportImages reportCode={selectedCase.report_code}/>
        {canUpdateStatus&&<section className="case-action-block"><h4>Trạng thái nghiệp vụ</h4><div className="case-inline-form"><select value={selectedCase.status} onChange={e=>void changeStatus(e.target.value as CaseStatus)} disabled={busy||['completed','resolved'].includes(selectedCase.status)}>{statusOptions.map(s=><option value={s} key={s}>{labels[s]}</option>)}</select><span className="small-muted">Đóng hồ sơ phải qua duyệt lãnh đạo.</span></div></section>}
        {canAssign&&<section className="case-action-block"><h4>Phân công người phụ trách</h4><p className="small-muted">{selectedAssignment?'Hiện tại: '+(staff.find(s=>s.id===selectedAssignment.staff_id)?.display_name??'Không xác định'):'Chưa phân công'}</p><form className="case-form-grid" onSubmit={assignCase}><select value={assignee} onChange={e=>setAssignee(e.target.value)} required><option value="">Chọn người phụ trách</option>{staff.filter(s=>s.is_active).map(s=><option key={s.id} value={s.id}>{s.display_name} – {roleLabels[s.role_key]}</option>)}</select><input type="datetime-local" value={dueAt} onChange={e=>setDueAt(e.target.value)} aria-label="Hạn xử lý nội bộ"/><input className="wide" value={assignmentNote} onChange={e=>setAssignmentNote(e.target.value)} placeholder="Yêu cầu công việc / ghi chú" maxLength={1000}/><button className="primary" disabled={busy||!staff.some(s=>s.id===assignee&&s.is_active)}>Lưu phân công</button></form></section>}
        {canTransfer&&<section className="case-action-block"><h4>Chuyển cơ quan có thẩm quyền</h4><form className="case-form-grid" onSubmit={addTransfer}><input className="wide" value={agency} onChange={e=>setAgency(e.target.value)} placeholder="Tên cơ quan/đơn vị tiếp nhận" required maxLength={180}/><input value={reference} onChange={e=>setReference(e.target.value)} placeholder="Số văn bản / mã chuyển (nếu có)" maxLength={120}/><input type="datetime-local" value={responseDue} onChange={e=>setResponseDue(e.target.value)} aria-label="Hạn đề nghị phản hồi"/><button className="primary" disabled={busy}>Ghi nhận chuyển gửi</button></form>
          {selectedTransfers.map(t=><div className="case-transfer-row" key={t.id}><strong>{t.agency_name}</strong><span>Đã chuyển: {new Date(t.sent_at).toLocaleString('vi-VN')}</span>{t.reference_number&&<small>Tham chiếu: {t.reference_number}</small>}<small>Trạng thái: {t.transfer_status==='responded'?'Đã phản hồi':'Đang chờ phản hồi'}</small>{t.response_summary&&<p>{t.response_summary}</p>}{t.transfer_status!=='responded'&&<div className="case-response-form"><textarea value={responseSummary} onChange={e=>setResponseSummary(e.target.value)} rows={2} placeholder="Ghi nhận nội dung phản hồi của cơ quan"/><button className="outline" disabled={busy||responseSummary.trim().length<3} onClick={()=>void recordResponse(t.id)}>Ghi nhận phản hồi</button></div>}</div>)}
        </section>}
        <section className="case-action-block"><h4>Nhật ký xử lý</h4><form className="case-form-grid" onSubmit={addEvent}><input className="wide" value={eventTitle} onChange={e=>setEventTitle(e.target.value)} placeholder="Tiêu đề cập nhật" required maxLength={180}/><textarea className="wide" value={eventDetail} onChange={e=>setEventDetail(e.target.value)} placeholder="Nội dung, kết quả xác minh, tài liệu đã kiểm tra…" rows={2}/>{role!=='assignee'&&<select value={eventVisibility} onChange={e=>setEventVisibility(e.target.value as 'internal'|'citizen')} aria-label="Phạm vi hiển thị nhật ký"><option value="internal">Chỉ nội bộ TDP</option><option value="citizen">Cho người gửi phản ánh xem</option></select>}<button className="outline" disabled={busy}>Thêm nhật ký</button></form>
          <div className="case-timeline">{selectedEvents.map(ev=><div key={ev.id}><span className="case-timeline-dot"/><strong>{ev.title}</strong><small>{new Date(ev.created_at).toLocaleString('vi-VN')}</small>{ev.detail&&<p>{ev.detail}</p>}{ev.from_status&&<small>{labels[ev.from_status as CaseStatus]??ev.from_status} → {labels[ev.to_status as CaseStatus]??ev.to_status}</small>}</div>)}{selectedEvents.length===0&&<p className="small-muted">Chưa có nhật ký.</p>}</div>
        </section>
        {canReview&&<section className="case-action-block"><h4>Kiểm tra và duyệt kết quả</h4><p className="small-muted">Chỉ duyệt đóng sau khi đã có kết quả hoặc hồ sơ đang ở bước chờ lãnh đạo kiểm tra.</p><textarea value={reviewNote} onChange={e=>setReviewNote(e.target.value)} rows={2} placeholder="Căn cứ, bằng chứng, kết quả kiểm tra (bắt buộc)"/><div className="case-review-actions"><button className="primary" disabled={busy||reviewNote.trim().length<3||!['review_pending','result_received'].includes(selectedCase.status)} onClick={()=>void review('approve_close')}>Duyệt hoàn tất theo dõi</button><button className="outline" disabled={busy||reviewNote.trim().length<3} onClick={()=>void review('request_more')}>Yêu cầu bổ sung</button><button className="outline" disabled={busy||reviewNote.trim().length<3} onClick={()=>void review('reopen')}>Mở lại hồ sơ</button></div></section>}
      </>:<p className="empty">Chọn một hồ sơ để xem chi tiết.</p>}</div>
    </div>}
  </div>
}

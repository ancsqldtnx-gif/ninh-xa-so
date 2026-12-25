import { useEffect, useRef, useState, type FormEvent } from 'react'
import { BrowserMultiFormatReader } from '@zxing/browser'
import { supabase } from './lib'

type ResolvedQr = { target_type:'announcement'|'url'; category:string|null; title:string; content:string|null; target_url:string|null; published_at:string|null }
function safeDestination(value:string){try{const url=new URL(value,window.location.origin);if(url.protocol!=='https:'&&url.origin!==window.location.origin)return null;if(url.protocol!=='https:'&&url.protocol!=='http:')return null;return url}catch{return null}}

export default function QRHub({onOpenBoard,initialCode=''}:{onOpenBoard:()=>void;initialCode?:string}){
 const videoRef=useRef<HTMLVideoElement>(null)
 const readerRef=useRef<BrowserMultiFormatReader|null>(null)
 const controlsRef=useRef<{stop:()=>void}|null>(null)
 const [scanning,setScanning]=useState(false),[message,setMessage]=useState(''),[result,setResult]=useState(''),[manualValue,setManualValue]=useState(''),[busy,setBusy]=useState(false),[resolved,setResolved]=useState<ResolvedQr|null>(null),[resolving,setResolving]=useState(false),[qrLookupAttempted,setQrLookupAttempted]=useState(false)
 function stopCamera(){controlsRef.current?.stop();controlsRef.current=null;readerRef.current?.reset();setScanning(false)}
 useEffect(()=>()=>{controlsRef.current?.stop();readerRef.current?.reset()},[])
 async function resolveCode(code:string){
  setQrLookupAttempted(true)
  if(!supabase||!/^[a-f0-9]{32}$/i.test(code)){setResolved(null);setMessage('Mã QR Ninh Xá không hợp lệ hoặc hệ thống chưa kết nối.');return}
  setResolving(true);setMessage('')
  try{const {data,error}=await supabase.rpc('resolve_public_qr',{p_code:code.toLowerCase()});if(error)throw error;const row=Array.isArray(data)?data[0]:data;if(!row){setResolved(null);setMessage('Mã QR không còn hoạt động, nội dung chưa được công khai hoặc đã bị thu hồi.')}else{setResolved(row as ResolvedQr);setResult('');setMessage('Đã xác minh mã QR Ninh Xá.')}}
  catch{setResolved(null);setMessage('Chưa tải được nội dung QR. Hãy kiểm tra kết nối rồi thử lại.')}finally{setResolving(false)}
 }
 useEffect(()=>{if(initialCode)void resolveCode(initialCode)},[initialCode])
 async function startCamera(){
  if(!navigator.mediaDevices?.getUserMedia){setMessage('Thiết bị hoặc trình duyệt chưa cấp quyền camera. Hãy dùng camera hệ thống hoặc chọn ảnh mã QR.');return}
  try{setMessage('');setResult('');setResolved(null);setScanning(true);await new Promise<void>(resolve=>window.requestAnimationFrame(()=>resolve()));if(!videoRef.current)throw new Error('video-not-ready')
   const reader=new BrowserMultiFormatReader();readerRef.current=reader
   const controls=await reader.decodeFromConstraints({video:{facingMode:{ideal:'environment'}},audio:false},videoRef.current,(decoded,error,activeControls)=>{
    if(decoded){setResult(decoded.getText());setMessage('Đã nhận diện mã. Hãy kiểm tra nội dung và địa chỉ trước khi mở.');activeControls.stop();controlsRef.current=null;reader.reset();setScanning(false)}
    else if(error&&error.name!=='NotFoundException')setMessage('Chưa đọc được mã QR. Hãy giữ mã trong khung hình và đủ ánh sáng.')
   });controlsRef.current=controls
  }catch{stopCamera();setMessage('Không mở được camera. Hãy cấp quyền camera, dùng camera hệ thống hoặc chọn ảnh QR.')}
 }
 async function readImage(file?:File){
  if(!file)return;setBusy(true);setMessage('')
  try{const reader=new BrowserMultiFormatReader();readerRef.current=reader;const url=URL.createObjectURL(file);try{const decoded=await reader.decodeFromImageUrl(url);setResult(decoded.getText());setResolved(null);setMessage('Đã đọc mã QR từ ảnh. Hãy kiểm tra nội dung trước khi mở.')}finally{URL.revokeObjectURL(url);reader.reset();readerRef.current=null}}
  catch{setMessage('Không tìm thấy mã QR hợp lệ trong ảnh đã chọn.')}finally{setBusy(false)}
 }
 function submitManual(event:FormEvent<HTMLFormElement>){event.preventDefault();const value=manualValue.trim();if(!value)return;setResult(value);setResolved(null);setMessage('Đã nhận nội dung. Hãy kiểm tra trước khi mở.')}
 async function openScannedResult(){const destination=safeDestination(result);if(!destination){setMessage('Nội dung này không phải đường dẫn web an toàn. Hệ thống không tự thực thi mã lệnh.');return}const code=destination.searchParams.get('qr');if(destination.origin===window.location.origin&&code){await resolveCode(code);return}window.open(destination.href,'_blank','noopener,noreferrer')}
 const destination=result?safeDestination(result):null
 const resolvedDestination=resolved?.target_url?safeDestination(resolved.target_url):null
 return <section className="qr-hub">
  <div className="panel qr-intro-panel"><p className="eyebrow">KẾT NỐI THÔNG TIN · TIỆN ÍCH CỘNG ĐỒNG</p><h2>QR Ninh Xá</h2><p>Quét mã QR tại bảng tin, giấy mời hoặc địa điểm công cộng để mở đúng thông tin và tiện ích của Tổ dân phố.</p><div className="qr-privacy-note"><strong>An toàn khi quét mã</strong><span>Hệ thống chỉ mở liên kết sau khi anh/chị kiểm tra. Không tự động gọi điện, tải tệp hoặc thực thi nội dung lạ.</span></div></div>
  {(initialCode||resolved||resolving||qrLookupAttempted)&&<div className="panel qr-public-result" aria-live="polite"><p className="eyebrow">NỘI DUNG QR NINH XÁ</p>{resolving?<p className="muted">Đang xác minh mã QR…</p>:resolved?<><div className="announcement-meta"><span>{resolved.category||'Thông tin cộng đồng'}</span>{resolved.published_at&&<time>{new Date(resolved.published_at).toLocaleDateString('vi-VN')}</time>}</div><h2>{resolved.title}</h2>{resolved.content&&<div className="announcement-content" style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}><p>{resolved.content}</p></div>}{resolved.target_url&&<div className="qr-external-destination"><p>Địa chỉ đích: <strong>{resolvedDestination?.host||'Liên kết không hợp lệ'}</strong></p><button type="button" className="primary" disabled={!resolvedDestination} onClick={()=>{if(resolvedDestination)window.open(resolvedDestination.href,'_blank','noopener,noreferrer')}}>Mở trang liên kết</button></div>}</>:<p className="alert">{message||'Không tìm thấy nội dung QR.'}</p>}</div>}
  <div className="panel qr-scanner-panel"><div className="qr-section-heading"><div><p className="eyebrow">QUÉT MÃ</p><h3>Quét mã QR bằng camera</h3></div><span className="qr-status-dot">{scanning?'Đang quét':'Sẵn sàng'}</span></div><div className={'qr-camera-frame'+(scanning?' is-scanning':'')}>{scanning?<video ref={videoRef} muted playsInline aria-label="Hình ảnh camera quét mã QR"/>:<div className="qr-camera-placeholder"><span aria-hidden="true">▦</span><strong>Khung quét mã QR</strong><small>Đưa mã QR vào giữa khung hình</small></div>}{scanning&&<span className="qr-scan-line"/>}</div><div className="qr-actions">{!scanning?<button type="button" className="primary" onClick={()=>void startCamera()}>Mở camera quét mã</button>:<button type="button" className="outline" onClick={stopCamera}>Dừng quét</button>}<label className="outline qr-file-button">Chọn ảnh có mã QR<input type="file" accept="image/*" disabled={busy} onChange={event=>{void readImage(event.target.files?.[0]);event.currentTarget.value=''}}/></label></div>{message&&!initialCode&&<p className="alert" role="status">{message}</p>}</div>
  <div className="panel qr-manual-panel"><p className="eyebrow">PHƯƠNG ÁN DỰ PHÒNG</p><h3>Nhập nội dung hoặc đường dẫn QR</h3><form onSubmit={submitManual}><label htmlFor="qr-manual-value">Nội dung mã QR</label><input id="qr-manual-value" value={manualValue} onChange={event=>setManualValue(event.target.value)} placeholder="Dán đường dẫn hoặc nội dung mã QR" maxLength={2000}/><button type="submit" className="outline" disabled={!manualValue.trim()}>Kiểm tra nội dung</button></form></div>
  {result&&<div className="panel qr-result-panel" aria-live="polite"><p className="eyebrow">KẾT QUẢ NHẬN DIỆN</p><h3>Nội dung mã QR</h3><p className="qr-result-value">{result}</p>{destination?<div className="qr-result-actions"><button type="button" className="primary" onClick={()=>void openScannedResult()}>Kiểm tra và mở nội dung</button><button type="button" className="outline" onClick={()=>{setResult('');setMessage('')}}>Xóa kết quả</button></div>:<p className="field-help">Mã này không chứa đường dẫn web an toàn có thể mở trực tiếp. Không tự động thực thi nội dung.</p>}</div>}
  <div className="panel qr-shortcuts"><p className="eyebrow">TRUY CẬP NHANH</p><h3>Nội dung trên Ninh Xá Số</h3><button type="button" className="outline" onClick={onOpenBoard}>Mở Bảng tin Ninh Xá Số</button><p className="field-help">Bảng tin tiếp tục là nơi phát hành thông báo và bài tuyên truyền. QR chỉ là phương tiện dẫn đến nội dung, không tạo bản tin trùng lặp.</p></div>
 </section>
}

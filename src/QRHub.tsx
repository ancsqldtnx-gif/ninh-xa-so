import { useEffect, useRef, useState, type FormEvent } from 'react'
import { BrowserMultiFormatReader } from '@zxing/browser'
import { supabase } from './lib'
import './qr-hub.css'

type ResolvedQr = { target_type:'announcement'|'url'; category:string|null; title:string; content:string|null; target_url:string|null; published_at:string|null }
function safeDestination(value:string){try{const url=new URL(value,window.location.origin);if(url.protocol!=='https:'&&url.origin!==window.location.origin)return null;if(url.protocol!=='https:'&&url.protocol!=='http:')return null;return url}catch{return null}}

export default function QRHub({onOpenBoard,initialCode=''}:{onOpenBoard:()=>void;initialCode?:string}){
 const videoRef=useRef<HTMLVideoElement>(null)
 const controlsRef=useRef<{stop:()=>void}|null>(null)
 const [scanning,setScanning]=useState(false),[message,setMessage]=useState(''),[result,setResult]=useState(''),[manualValue,setManualValue]=useState(''),[busy,setBusy]=useState(false),[resolved,setResolved]=useState<ResolvedQr|null>(null),[resolving,setResolving]=useState(false),[qrLookupAttempted,setQrLookupAttempted]=useState(false)
 function stopCamera(){controlsRef.current?.stop();controlsRef.current=null;setScanning(false)}
 useEffect(()=>()=>{controlsRef.current?.stop()},[])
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
   const reader=new BrowserMultiFormatReader()
   const controls=await reader.decodeFromConstraints({video:{facingMode:{ideal:'environment'}},audio:false},videoRef.current,(decoded,error,activeControls)=>{
    if(decoded){setResult(decoded.getText());setMessage('Đã nhận diện mã. Hãy kiểm tra nội dung và địa chỉ trước khi mở.');activeControls.stop();controlsRef.current=null;setScanning(false)}
    else if(error&&error.name!=='NotFoundException')setMessage('Chưa đọc được mã QR. Hãy giữ mã trong khung hình và đủ ánh sáng.')
   });controlsRef.current=controls
  }catch{stopCamera();setMessage('Không mở được camera. Hãy cấp quyền camera, dùng camera hệ thống hoặc chọn ảnh QR.')}
 }
 async function readImage(file?:File){
  if(!file)return;setBusy(true);setMessage('')
  try{const reader=new BrowserMultiFormatReader();const url=URL.createObjectURL(file);try{const decoded=await reader.decodeFromImageUrl(url);setResult(decoded.getText());setResolved(null);setMessage('Đã đọc mã QR từ ảnh. Hãy kiểm tra nội dung trước khi mở.')}finally{URL.revokeObjectURL(url)}}
  catch{setMessage('Không tìm thấy mã QR hợp lệ trong ảnh đã chọn.')}finally{setBusy(false)}
 }
 function submitManual(event:FormEvent<HTMLFormElement>){event.preventDefault();const value=manualValue.trim();if(!value)return;setResult(value);setResolved(null);setMessage('Đã nhận nội dung. Hãy kiểm tra trước khi mở.')}
 async function openScannedResult(){const destination=safeDestination(result);if(!destination){setMessage('Nội dung này không phải đường dẫn web an toàn. Hệ thống không tự thực thi mã lệnh.');return}const code=destination.searchParams.get('qr');if(destination.origin===window.location.origin&&code){await resolveCode(code);return}window.open(destination.href,'_blank','noopener,noreferrer')}
 const destination=result?safeDestination(result):null
 const resolvedDestination=resolved?.target_url?safeDestination(resolved.target_url):null
 return <section className="qr-hub">
  {!initialCode&&!resolved&&!result&&!qrLookupAttempted&&<section className="qr-landing">
   <div className="qr-landing-hero">
    <div className="qr-landing-copy">
     <span className="qr-kicker"><span className="qr-kicker-dot"/> TIỆN ÍCH CỘNG ĐỒNG SỐ</span>
     <div className="qr-brand-lockup"><span className="qr-brand-icon"><svg viewBox="0 0 48 48" aria-hidden="true"><path d="M5 5h14v14H5zM29 5h14v14H29zM5 29h14v14H5zM29 29h5v5h-5zM38 29h5v5h-5zM29 38h5v5h-5zM38 38h5v5h-5zM23 5v8h-4M5 23h8v-4M23 29h-4v-4M29 23h8v-4"/></svg></span><span><strong>QR NINH XÁ SỐ</strong><small>Kết nối thông tin · Mở lối tiện ích</small></span></div>
     <h2>Chạm một lần,<br/><em>kết nối muôn điều.</em></h2>
     <p>Quét mã QR trực tiếp bằng camera hoặc chọn ảnh mã QR đã lưu trên điện thoại để nhanh chóng truy cập thông tin, thông báo, giấy mời và các tiện ích số của Tổ dân phố Ninh Xá. Mã QR có thể được chia sẻ qua nhóm Zalo, tin nhắn, mạng xã hội, in trên giấy mời, niêm yết tại bảng tin hoặc đặt tại các địa điểm công cộng. Chỉ với vài thao tác đơn giản, người dân có thể tiếp cận thông tin thuận tiện, nhanh chóng và mọi lúc, mọi nơi.</p>
     <div className="qr-landing-actions">
      <button type="button" className="qr-primary-action" onClick={()=>void startCamera()}><span className="qr-action-icon">⌗</span><span><strong>Quét mã bằng camera</strong><small>Mở camera và căn mã vào khung</small></span><b>→</b></button>
      <label className="qr-upload-action"><span className="qr-action-icon">▧</span><span><strong>Chọn ảnh QR từ điện thoại</strong><small>Dùng ảnh tải từ Zalo, tin nhắn hoặc thư viện</small></span><b>＋</b><input type="file" accept="image/*" disabled={busy} onChange={event=>{void readImage(event.target.files?.[0]);event.currentTarget.value=''}}/></label>
     </div>
     <div className="qr-trust-line"><span>✓</span> Kiểm tra liên kết trước khi truy cập</div>
    </div>
    <div className="qr-visual-stage" aria-hidden="true">
     <div className="qr-orbit qr-orbit-one"/><div className="qr-orbit qr-orbit-two"/>
     <div className="qr-float-chip qr-float-top"><span>●</span> KẾT NỐI SỐ</div>
     <div className="qr-visual-card">
      <div className="qr-visual-card-top"><span>NX</span><i/><i/><i/></div>
      <div className="qr-visual-code"><span/><span/><span/><span/><span/><span/><span/><span/><span/></div>
      <div className="qr-visual-scan"><span/></div>
      <div className="qr-visual-card-bottom"><strong>NINH XÁ SỐ</strong><small>SCAN · CONNECT · DISCOVER</small></div>
     </div>
     <div className="qr-float-chip qr-float-bottom"><span>✓</span> THÔNG TIN XÁC THỰC</div>
     <div className="qr-visual-glow"/>
    </div>
   </div>
   <div className="qr-howto">
    <div className="qr-howto-heading"><span className="qr-kicker">BẮT ĐẦU THẬT DỄ DÀNG</span><h3>Mã QR ở đâu, Ninh Xá Số ở đó</h3><p>Không cần mã QR phải ở trước mặt. Anh/chị có thể mở mã từ ảnh đã nhận trên điện thoại.</p></div>
    <div className="qr-howto-grid">
     <article><span className="qr-howto-symbol">▣</span><strong>Nhóm Zalo xóm</strong><small>Mở ảnh QR được chia sẻ trong nhóm hoặc tải ảnh về máy.</small></article>
     <article><span className="qr-howto-symbol">▤</span><strong>Giấy mời, thông báo</strong><small>Quét mã in trên giấy hoặc chọn ảnh chụp, ảnh lưu trong máy.</small></article>
     <article><span className="qr-howto-symbol">⌖</span><strong>Bảng tin, địa điểm công cộng</strong><small>Dùng camera điện thoại quét mã được niêm yết tại địa điểm.</small></article>
     <article><span className="qr-howto-symbol">↗</span><strong>Tin nhắn, mạng xã hội</strong><small>Chọn ảnh QR nhận được qua tin nhắn hoặc nền tảng mạng xã hội.</small></article>
    </div>
   </div>
   <div className="qr-landing-footer"><div><strong>Thông tin đúng nguồn · Truy cập thuận tiện</strong><small>Bảng tin vẫn là nơi phát hành thông báo chính thức. QR là cầu nối đến nội dung và tiện ích.</small></div><button type="button" className="qr-board-link" onClick={onOpenBoard}>Khám phá Bảng tin <span>→</span></button></div>
  </section>}
  {(scanning||initialCode||resolved||resolving||qrLookupAttempted)&&<div className="panel qr-public-result" aria-live="polite"><p className="eyebrow">NỘI DUNG QR NINH XÁ SỐ</p>{resolving?<p className="muted">Đang xác minh mã QR…</p>:resolved?<><div className="announcement-meta"><span>{resolved.category||'Thông tin cộng đồng'}</span>{resolved.published_at&&<time>{new Date(resolved.published_at).toLocaleDateString('vi-VN')}</time>}</div><h2>{resolved.title}</h2>{resolved.content&&<div className="announcement-content" style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}><p>{resolved.content}</p></div>}{resolved.target_url&&<div className="qr-external-destination"><p>Địa chỉ đích: <strong>{resolvedDestination?.host||'Liên kết không hợp lệ'}</strong></p><button type="button" className="primary" disabled={!resolvedDestination} onClick={()=>{if(resolvedDestination)window.open(resolvedDestination.href,'_blank','noopener,noreferrer')}}>Mở trang liên kết</button></div>}</>:<p className="alert">{message||'Không tìm thấy nội dung QR.'}</p>}</div>}
  {(scanning||result)&&<div className="panel qr-scanner-panel"><div className="qr-section-heading"><div><p className="eyebrow">TRÌNH QUÉT THÔNG MINH</p><h3>{scanning?'Đưa mã QR vào khung hình':'Kết quả nhận diện mã'}</h3></div><span className="qr-status-dot">{scanning?'Đang quét':'Đã nhận diện'}</span></div><div className={'qr-camera-frame'+(scanning?' is-scanning':'')}>{scanning?<video ref={videoRef} muted playsInline aria-label="Hình ảnh camera quét mã QR"/>:<div className="qr-camera-placeholder"><span aria-hidden="true">⌗</span><strong>Đã nhận diện mã QR</strong><small>Kiểm tra nội dung ở phần bên dưới</small></div>}{scanning&&<><span className="qr-scan-corner top-left"/><span className="qr-scan-corner top-right"/><span className="qr-scan-corner bottom-left"/><span className="qr-scan-corner bottom-right"/><span className="qr-scan-line"/></>}</div><div className="qr-actions">{scanning?<button type="button" className="outline" onClick={stopCamera}>Dừng quét</button>:<button type="button" className="primary" onClick={()=>{setResult('');void startCamera()}}>Quét mã khác</button>}<label className="outline qr-file-button">Chọn ảnh QR<input type="file" accept="image/*" disabled={busy} onChange={event=>{void readImage(event.target.files?.[0]);event.currentTarget.value=''}}/></label></div>{message&&!initialCode&&<p className="alert" role="status">{message}</p>}</div>}
  <div className="panel qr-manual-panel"><details><summary>Không thể quét? Nhập nội dung mã QR thủ công</summary><form onSubmit={submitManual}><label htmlFor="qr-manual-value">Nội dung mã QR</label><input id="qr-manual-value" value={manualValue} onChange={event=>setManualValue(event.target.value)} placeholder="Dán đường dẫn hoặc nội dung mã QR" maxLength={2000}/><button type="submit" className="outline" disabled={!manualValue.trim()}>Kiểm tra nội dung</button></form></details></div>
  {result&&<div className="panel qr-result-panel" aria-live="polite"><p className="eyebrow">KẾT QUẢ NHẬN DIỆN</p><h3>Nội dung mã QR</h3><p className="qr-result-value">{result}</p>{destination?<div className="qr-result-actions"><button type="button" className="primary" onClick={()=>void openScannedResult()}>Kiểm tra và mở nội dung</button><button type="button" className="outline" onClick={()=>{setResult('');setMessage('')}}>Xóa kết quả</button></div>:<p className="field-help">Mã này không chứa đường dẫn web an toàn có thể mở trực tiếp. Không tự động thực thi nội dung.</p>}</div>}
  <div className="panel qr-shortcuts"><p className="eyebrow">TRUY CẬP NHANH</p><h3>Nội dung trên Ninh Xá Số</h3><button type="button" className="outline" onClick={onOpenBoard}>Mở Bảng tin Ninh Xá Số</button><p className="field-help">Bảng tin tiếp tục là nơi phát hành thông báo và bài tuyên truyền. QR chỉ là phương tiện dẫn đến nội dung, không tạo bản tin trùng lặp.</p></div>
 </section>
}

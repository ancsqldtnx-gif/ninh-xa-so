import { useEffect, useRef, useState } from 'react'
import { BrowserMultiFormatReader } from '@zxing/browser'
import { supabase } from './lib'
import './qr-hub.css'

type QrIconName = 'scan'|'image'|'users'|'file'|'pin'|'message'
function QrIcon({name}:{name:QrIconName}){
 const common={fill:'none',stroke:'currentColor',strokeWidth:1.8,strokeLinecap:'round' as const,strokeLinejoin:'round' as const}
 return <svg className="qr-icon-svg" viewBox="0 0 24 24" aria-hidden="true" focusable="false" {...common}>
  {name==='scan'&&<><path d="M8 3H5a2 2 0 0 0-2 2v3M16 3h3a2 2 0 0 1 2 2v3M21 16v3a2 2 0 0 1-2 2h-3M3 16v3a2 2 0 0 0 2 2h3"/><path d="M7 7h10v10H7zM3 12h18"/></>}
  {name==='image'&&<><rect x="3" y="4" width="18" height="16" rx="2.5"/><circle cx="8.5" cy="9" r="1.5"/><path d="m4 17 5-5 3 3 2-2 6 5"/></>}
  {name==='users'&&<><path d="M16 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2"/><circle cx="10" cy="7" r="4"/><path d="M20 21v-2a4 4 0 0 0-3-3.87M16 3.13a4 4 0 0 1 0 7.75"/></>}
  {name==='file'&&<><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><path d="M14 2v6h6M8 13h8M8 17h8"/></>}
  {name==='pin'&&<><path d="M20 10c0 5-8 12-8 12S4 15 4 10a8 8 0 1 1 16 0Z"/><circle cx="12" cy="10" r="2.5"/></>}
  {name==='message'&&<><path d="M21 11.5a8.4 8.4 0 0 1-.9 3.8 8.5 8.5 0 0 1-7.6 4.7 8.4 8.4 0 0 1-3.8-.9L3 21l1.9-5.7a8.4 8.4 0 0 1-.9-3.8 8.5 8.5 0 0 1 4.7-7.6 8.4 8.4 0 0 1 3.8-.9h.5a8.5 8.5 0 0 1 8 8z"/></>}
 </svg>
}

type ResolvedQr = { target_type:'announcement'|'url'; category:string|null; title:string; content:string|null; target_url:string|null; published_at:string|null }
function safeDestination(value:string){try{const url=new URL(value,window.location.origin);if(url.protocol!=='https:'&&url.origin!==window.location.origin)return null;if(url.protocol!=='https:'&&url.protocol!=='http:')return null;return url}catch{return null}}

export default function QRHub({onOpenBoard,initialCode=''}:{onOpenBoard:()=>void;initialCode?:string}){
 const videoRef=useRef<HTMLVideoElement>(null)
 const imageInputRef=useRef<HTMLInputElement>(null)
 const controlsRef=useRef<{stop:()=>void}|null>(null)
 const cameraStreamRef=useRef<MediaStream|null>(null)
 const resultPendingRef=useRef(false)
 const [cameraCycle,setCameraCycle]=useState(0)
 const [scanning,setScanning]=useState(false),[cameraAttempted,setCameraAttempted]=useState(false),[message,setMessage]=useState(''),[result,setResult]=useState(''),[busy,setBusy]=useState(false),[resolved,setResolved]=useState<ResolvedQr|null>(null),[resolving,setResolving]=useState(false),[qrLookupAttempted,setQrLookupAttempted]=useState(false),[cameraDiagnostics,setCameraDiagnostics]=useState<string[]>([])
 function stopCamera(){controlsRef.current?.stop();controlsRef.current=null;cameraStreamRef.current?.getTracks().forEach(track=>track.stop());cameraStreamRef.current=null;if(videoRef.current)videoRef.current.srcObject=null;setScanning(false)}
 useEffect(()=>()=>{controlsRef.current?.stop();controlsRef.current=null;cameraStreamRef.current?.getTracks().forEach(track=>track.stop());cameraStreamRef.current=null},[])
 async function resolveCode(code:string){
  setQrLookupAttempted(true)
  if(!supabase||!/^[a-f0-9]{32}$/i.test(code)){setResolved(null);setMessage('Mã QR Ninh Xá không hợp lệ hoặc hệ thống chưa kết nối.');return}
  setResolving(true);setMessage('')
  try{const {data,error}=await supabase.rpc('resolve_public_qr',{p_code:code.toLowerCase()});if(error)throw error;const row=Array.isArray(data)?data[0]:data;if(!row){setResolved(null);setMessage('Mã QR không còn hoạt động, nội dung chưa được công khai hoặc đã bị thu hồi.')}else{setResolved(row as ResolvedQr);setResult('');setMessage('Đã xác minh mã QR Ninh Xá.')}} 
  catch{setResolved(null);setMessage('Chưa tải được nội dung QR. Hãy kiểm tra kết nối rồi thử lại.')}finally{setResolving(false)}
 }
 useEffect(()=>{if(initialCode)void resolveCode(initialCode)},[initialCode])
 function handleDecodedText(text:string){
  setResult(text);setResolved(null);setQrLookupAttempted(false)
  const destination=safeDestination(text)
  const code=destination?.origin===window.location.origin?destination.searchParams.get('qr'):null
  if(code){
   setCameraDiagnostics(previous=>[...previous.slice(-17),new Date().toLocaleTimeString('vi-VN')+' — Đã đọc mã QR Ninh Xá; đang tự động mở nội dung.'])
   stopCamera()
   void resolveCode(code)
   return
  }
  setMessage('Đã nhận diện mã. Hãy kiểm tra nội dung và địa chỉ trước khi mở.')
 }
 async function startCamera(){
  if(scanning)return
  resultPendingRef.current=false
  setCameraAttempted(true);setCameraDiagnostics([`${new Date().toLocaleTimeString('vi-VN')} — Đã nhận thao tác mở camera; đang khởi chạy bộ kiểm tra.`]);setMessage('');setResult('');setResolved(null)
  if(!window.isSecureContext){setScanning(false);setMessage('Camera chỉ hoạt động trên kết nối an toàn HTTPS. Hãy mở ứng dụng bằng địa chỉ HTTPS.');return}
  if(!navigator.mediaDevices?.getUserMedia){setScanning(false);setMessage('Trình duyệt này không hỗ trợ mở camera. Hãy dùng Chrome hoặc Safari mới nhất, hoặc chọn ảnh mã QR.');return}
  setScanning(true)
 }
 useEffect(()=>{
  if(!scanning)return
  let cancelled=false
  let acquisitionExpired=false
  let localControls:{stop:()=>void}|null=null
  let localStream:MediaStream|null=null
  const eventCleanups:Array<()=>void>=[]
  const diagnostic=(value:string)=>setCameraDiagnostics(previous=>[...previous.slice(-17),`${new Date().toLocaleTimeString('vi-VN')} — ${value}`])
  const addVideoEvent=(video:HTMLVideoElement,eventName:string)=>{
   const handler=()=>diagnostic(`Video event: ${eventName} (readyState=${video.readyState}, ${video.videoWidth}×${video.videoHeight})`)
   video.addEventListener(eventName,handler)
   eventCleanups.push(()=>video.removeEventListener(eventName,handler))
  }
  const reader=new BrowserMultiFormatReader()
  const start=async()=>{
   try{
    diagnostic('Bắt đầu khởi tạo camera.')
    diagnostic(`Secure context=${window.isSecureContext}; getUserMedia=${typeof navigator.mediaDevices?.getUserMedia}; visibility=${document.visibilityState}.`)
    const video=videoRef.current
    if(!video)throw new Error('video-not-mounted')
    ;['loadedmetadata','loadeddata','canplay','playing','stalled','suspend','error','emptied'].forEach(name=>addVideoEvent(video,name))
    diagnostic('Đã tìm thấy phần tử video; đang yêu cầu quyền và luồng camera.')
    const mediaRequest=navigator.mediaDevices.getUserMedia({audio:false,video:{facingMode:{ideal:'environment'}}})
    let acquisitionTimer=0
    const acquisitionTimeout=new Promise<MediaStream>((_,reject)=>{
     acquisitionTimer=window.setTimeout(()=>{acquisitionExpired=true;reject(new Error('getUserMedia-timeout-12000ms'))},12000)
    })
    mediaRequest.then(stream=>{
     if(cancelled||acquisitionExpired)stream.getTracks().forEach(track=>track.stop())
    }).catch(()=>{})
    try{localStream=await Promise.race([mediaRequest,acquisitionTimeout])}finally{window.clearTimeout(acquisitionTimer)}
    diagnostic('getUserMedia đã trả về MediaStream.')
    if(cancelled){localStream.getTracks().forEach(track=>track.stop());return}
    cameraStreamRef.current=localStream
    diagnostic(`Stream active=${localStream.active}; số track=${localStream.getVideoTracks().length}.`)
    localStream.getVideoTracks().forEach((track,index)=>{
     diagnostic(`Track ${index+1}: readyState=${track.readyState}; muted=${track.muted}; enabled=${track.enabled}; settings=${JSON.stringify(track.getSettings?.()||{})}.`)
     ;['mute','unmute','ended'].forEach(name=>{
      const handler=()=>diagnostic(`Track ${index+1} event: ${name}; readyState=${track.readyState}; muted=${track.muted}.`)
      track.addEventListener(name,handler)
      eventCleanups.push(()=>track.removeEventListener(name,handler))
     })
    })
    video.srcObject=localStream
    video.muted=true
    video.defaultMuted=true
    video.playsInline=true
    video.autoplay=true
    video.setAttribute('playsinline','')
    video.setAttribute('webkit-playsinline','')
    video.setAttribute('autoplay','')
    video.setAttribute('muted','')
    diagnostic('Đã gắn MediaStream vào video; bắt đầu video.play().')
    let playTimer=0
    const playTimeout=new Promise<void>((_,reject)=>{playTimer=window.setTimeout(()=>reject(new Error('video-play-timeout-8000ms')),8000)})
    try{await Promise.race([video.play(),playTimeout]);diagnostic('video.play() đã hoàn tất thành công.')}
    finally{window.clearTimeout(playTimer)}
    // Wait for decoded frame and independently report if the video element remains empty.
    const waitForVideoFrame=()=>new Promise<void>((resolve,reject)=>{
     let settled=false
     const finish=(error?:Error)=>{
      if(settled)return
      settled=true
      window.clearTimeout(timeout)
      video.removeEventListener('loadedmetadata',check)
      video.removeEventListener('loadeddata',check)
      video.removeEventListener('canplay',check)
      video.removeEventListener('playing',check)
      if(error)reject(error);else resolve()
     }
     const check=()=>{
      if(video.videoWidth>0&&video.videoHeight>0&&video.readyState>=2)finish()
     }
     const timeout=window.setTimeout(()=>finish(new Error(`camera-video-frame-timeout-10000ms (readyState=${video.readyState}, ${video.videoWidth}×${video.videoHeight})`)),10000)
     video.addEventListener('loadedmetadata',check)
     video.addEventListener('loadeddata',check)
     video.addEventListener('canplay',check)
     video.addEventListener('playing',check)
     check()
    })
    await waitForVideoFrame()
    diagnostic(`Đã nhận được khung hình video: ${video.videoWidth}×${video.videoHeight}; readyState=${video.readyState}.`)
    if(cancelled){localStream.getTracks().forEach(track=>track.stop());return}
    diagnostic('Bắt đầu bộ giải mã QR.')
    // Decode frames without transferring ownership of the camera stream to the decoder.
    const canvas=document.createElement('canvas')
    const context=canvas.getContext('2d',{willReadFrequently:true})
    if(!context)throw new Error('canvas-unavailable')
    let timer=0
    let decodingStopped=false
    const stopDecoding=()=>{decodingStopped=true;window.clearTimeout(timer)}
    localControls={stop:stopDecoding}
    controlsRef.current=localControls
    const scanFrame=()=>{
     if(cancelled||decodingStopped)return
     if(!resultPendingRef.current&&video.readyState>=2&&video.videoWidth>0&&video.videoHeight>0){
      try{
       if(canvas.width!==video.videoWidth||canvas.height!==video.videoHeight){canvas.width=video.videoWidth;canvas.height=video.videoHeight}
       context.drawImage(video,0,0,canvas.width,canvas.height)
       const decoded=reader.decodeFromCanvas(canvas)
       resultPendingRef.current=true
       diagnostic('Đã giải mã QR thành công.')
       handleDecodedText(decoded.getText())
      }catch(error){
       if(!(error instanceof Error)||!['NotFoundException','ChecksumException','FormatException'].includes(error.name)){
        // A frame may be unavailable while the video is resuming; keep scanning.
       }
      }
     }
     timer=window.setTimeout(scanFrame,150)
    }
    scanFrame()
    diagnostic('Bộ giải mã QR đã sẵn sàng.')
   }catch(error){
    if(cancelled)return
    const detail=error instanceof Error?`${error.name}: ${error.message}`:String(error)
    diagnostic(`THẤT BẠI: ${detail}`)
    if(localStream){
     localStream.getTracks().forEach(track=>track.stop())
     diagnostic('Đã dừng các track camera sau lỗi.')
    }
    cameraStreamRef.current=null
    if(videoRef.current)videoRef.current.srcObject=null
    setScanning(false)
    const name=error instanceof Error?error.name:''
    if(name==='NotAllowedError'||name==='PermissionDeniedError')setMessage('iOS hoặc trình duyệt đã từ chối quyền camera. Xem chi tiết kiểm tra bên dưới.')
    else if(name==='NotFoundError'||name==='DevicesNotFoundError')setMessage('Không tìm thấy camera trên thiết bị này. Xem chi tiết kiểm tra bên dưới.')
    else if(name==='NotReadableError'||name==='TrackStartError')setMessage('iOS không thể khởi động camera hoặc camera đang bận. Xem chi tiết kiểm tra bên dưới.')
    else if(name==='OverconstrainedError')setMessage('Yêu cầu camera không tương thích với thiết bị. Xem chi tiết kiểm tra bên dưới.')
    else setMessage('Quá trình khởi tạo camera bị gián đoạn hoặc video không phát được. Chi tiết kiểm tra đã được ghi lại bên dưới.')
   }
  }
  void start()
  return ()=>{
   cancelled=true
   eventCleanups.forEach(cleanup=>cleanup())
   localControls?.stop()
   if(controlsRef.current===localControls)controlsRef.current=null
   localStream?.getTracks().forEach(track=>track.stop())
   if(cameraStreamRef.current===localStream)cameraStreamRef.current=null
   if(videoRef.current)videoRef.current.srcObject=null
  }
 },[scanning,cameraCycle])
 function resumeScanning(){
  setResolved(null);setQrLookupAttempted(false);setResult('');setMessage('');resultPendingRef.current=false
  const stream=cameraStreamRef.current
  const video=videoRef.current
  if(scanning&&stream?.active&&stream.getVideoTracks().some(track=>track.readyState==='live')&&video?.srcObject===stream)return
  if(scanning){setCameraCycle(cycle=>cycle+1);return}
  void startCamera()
 }
 async function readImage(file?:File){
  if(!file)return;setBusy(true);setMessage('')
  try{const reader=new BrowserMultiFormatReader();const url=URL.createObjectURL(file);try{const decoded=await reader.decodeFromImageUrl(url);handleDecodedText(decoded.getText())}finally{URL.revokeObjectURL(url)}}
  catch{setMessage('Không tìm thấy mã QR hợp lệ trong ảnh đã chọn.')}finally{setBusy(false)}
 }
 async function openScannedResult(){const destination=safeDestination(result);if(!destination){setMessage('Nội dung này không phải đường dẫn web an toàn. Hệ thống không tự thực thi mã lệnh.');return}const code=destination.searchParams.get('qr');if(destination.origin===window.location.origin&&code){await resolveCode(code);return}window.open(destination.href,'_blank','noopener,noreferrer')}
 const destination=result?safeDestination(result):null
 const resolvedDestination=resolved?.target_url?safeDestination(resolved.target_url):null
 return <section className="qr-hub">
  {!initialCode&&(scanning||(!resolved&&!result&&!qrLookupAttempted))&&<section className="qr-landing">
   <div className="qr-landing-hero">
    <div className="qr-landing-copy">
     <span className="qr-kicker"><span className="qr-kicker-dot"/> TIỆN ÍCH CỘNG ĐỒNG SỐ</span>
     <div className="qr-brand-lockup"><span className="qr-brand-icon"><img src="/images/ninh-xa-logo.JPG" alt="" /></span><span><strong>QR NINH XÁ SỐ</strong><small>Kết nối thông tin · Mở lối tiện ích</small></span></div>
     <h2 className="qr-slogan"><span className="qr-slogan-line qr-slogan-one">Từ một điểm chạm</span><span className="qr-slogan-line qr-slogan-two">Đến muôn vàn kết nối</span><span className="qr-slogan-line qr-slogan-three">Cùng Ninh Xá vươn xa</span></h2>
     <p>Quét mã QR trực tiếp bằng camera hoặc chọn ảnh mã QR đã lưu trên điện thoại để nhanh chóng truy cập thông tin, thông báo, giấy mời và các tiện ích số của Tổ dân phố Ninh Xá. Mã QR có thể được chia sẻ qua nhóm Zalo, tin nhắn, mạng xã hội, in trên giấy mời, niêm yết tại bảng tin hoặc đặt tại các địa điểm công cộng. Chỉ với vài thao tác đơn giản, người dân có thể tiếp cận thông tin thuận tiện, nhanh chóng và mọi lúc, mọi nơi.</p>
     <div className="qr-landing-actions">
      <button type="button" className="qr-primary-action qr-camera-launch" onClick={()=>void startCamera()}><span className="qr-action-icon"><QrIcon name="scan"/></span><span className="qr-launch-copy"><small className="qr-launch-eyebrow">TRUY CẬP NHANH · QUÉT TRỰC TIẾP</small><strong>Quét mã QR bằng camera</strong><small className="qr-launch-description">Nhận diện nhanh · Kết nối tiện ích số Ninh Xá</small></span><span className="qr-launch-live"><i/> SẴN SÀNG</span><b className="qr-launch-arrow" aria-hidden="true">→</b></button>
      {(scanning||cameraAttempted)&&<div className="panel qr-scanner-panel qr-scanner-inline"><div className="qr-section-heading"><div><p className="eyebrow">TRÌNH QUÉT THÔNG MINH</p><h3>{scanning?'Đưa mã QR vào khung hình':result?'Kết quả nhận diện mã':'Camera chưa sẵn sàng'}</h3><span className="qr-status-dot">{scanning?'Đang quét':result?'Đã nhận diện':'Cần kiểm tra quyền camera'}</span></div><button type="button" className="qr-scanner-back" onClick={()=>{stopCamera();setCameraAttempted(false);setMessage('');setCameraDiagnostics([])}} aria-label="Quay lại màn hình QR"><span aria-hidden="true">←</span> Quay lại</button></div><div className={'qr-camera-frame'+(scanning?' is-scanning':'')}>{scanning?<><video ref={videoRef} muted playsInline autoPlay aria-label="Hình ảnh camera quét mã QR"/><div className="qr-camera-topline"><span className="qr-camera-live"><i/> CAMERA TRỰC TIẾP</span><span className="qr-camera-mode">QUÉT QR</span></div><div className="qr-camera-focus" aria-hidden="true"><span className="qr-scan-corner top-left"/><span className="qr-scan-corner top-right"/><span className="qr-scan-corner bottom-left"/><span className="qr-scan-corner bottom-right"/><span className="qr-scan-line"/></div><div className="qr-camera-hint"><span className="qr-camera-hint-icon"><QrIcon name="scan"/></span><span><strong>Căn mã QR vào vùng quét</strong><small>Giữ điện thoại ổn định để nhận diện nhanh</small></span></div></>:<div className="qr-camera-placeholder"><span aria-hidden="true"><QrIcon name="scan"/></span><strong>{result?'Đã nhận diện mã QR':'Chưa mở được camera'}</strong><small>{result?'Kiểm tra nội dung ở phần bên dưới':'Xem thông báo bên dưới và thử mở camera lại'}</small></div>}</div><div className="qr-camera-picker-overlay"><button type="button" className="qr-camera-image-picker" disabled={busy} onClick={()=>imageInputRef.current?.click()} aria-label="Chọn ảnh mã QR từ thư viện"><span className="qr-camera-hint-icon"><QrIcon name="image"/></span><span><strong>Chọn ảnh mã QR</strong><small>Nhấn để mở thư viện và chọn ảnh chứa mã QR đã lưu.</small></span></button><input ref={imageInputRef} className="qr-native-image-input" type="file" accept="image/*" aria-label="Chọn ảnh chứa mã QR" onChange={event=>{const file=event.currentTarget.files?.[0];event.currentTarget.value='';void readImage(file)}}/></div><div className="qr-actions">{scanning?<button type="button" className="outline" onClick={stopCamera}>Dừng quét</button>:<button type="button" className="primary" onClick={()=>{setResult('');void startCamera()}}>{result?'Quét mã khác':'Thử mở camera lại'}</button>}</div>{message&&!initialCode&&<p className="alert" role="status">{message}</p>}<details className="qr-camera-diagnostics" open={cameraDiagnostics.length===0}><summary>Chi tiết kiểm tra camera ({cameraDiagnostics.length})</summary>{cameraDiagnostics.length>0?<ol>{cameraDiagnostics.map((item,index)=><li key={index}>{item}</li>)}</ol>:<p>Đã mở giao diện quét nhưng chưa nhận được nhật ký từ tiến trình camera.</p>}</details></div>}

     </div>
     <div className="qr-trust-line"><span>✓</span> Kiểm tra liên kết trước khi truy cập</div>
    </div>
    <div className="qr-visual-stage qr-circuit-stage" aria-hidden="true">
     <div className="qr-clean-visual">
      <div className="qr-clean-orbit qr-clean-orbit-one"/>
      <div className="qr-clean-orbit qr-clean-orbit-two"/>
      <div className="qr-clean-card">
       <div className="qr-clean-brand">
        <span className="qr-clean-emblem">
         <svg viewBox="0 0 32 32" aria-hidden="true">
          <path d="M16 3.5 27 9.7v12.6L16 28.5 5 22.3V9.7z" fill="none" stroke="currentColor" strokeWidth="1.8"/>
          <path d="m5.5 10 10.5 6 10.5-6M16 16v12" fill="none" stroke="currentColor" strokeWidth="1.8"/>
          <circle cx="16" cy="16" r="2.5" fill="currentColor"/>
         </svg>
        </span>
        <span><strong>NINH XÁ SỐ</strong><small>KẾT NỐI CỘNG ĐỒNG</small></span>
        <i/>
       </div>
       <svg className="qr-circuit-qr" viewBox="0 0 220 220">
        <rect x="8" y="8" width="204" height="204" rx="20" fill="#fff"/>
        <g fill="none" stroke="#244b9a" strokeWidth="12" strokeLinejoin="round">
         <rect x="27" y="27" width="54" height="54" rx="7"/><rect x="139" y="27" width="54" height="54" rx="7"/><rect x="27" y="139" width="54" height="54" rx="7"/>
        </g>
        <g fill="#244b9a">
         <rect x="43" y="43" width="22" height="22" rx="2"/><rect x="155" y="43" width="22" height="22" rx="2"/><rect x="43" y="155" width="22" height="22" rx="2"/>
         <rect x="100" y="28" width="13" height="13" rx="2"/><rect x="100" y="49" width="13" height="13" rx="2"/><rect x="100" y="70" width="13" height="13" rx="2"/>
         <rect x="28" y="100" width="13" height="13" rx="2"/><rect x="49" y="100" width="13" height="13" rx="2"/><rect x="70" y="100" width="13" height="13" rx="2"/>
         <rect x="101" y="105" width="17" height="17" rx="3"/><rect x="133" y="101" width="17" height="17" rx="3"/><rect x="165" y="101" width="17" height="17" rx="3"/>
         <rect x="101" y="137" width="17" height="17" rx="3"/><rect x="133" y="137" width="17" height="17" rx="3"/><rect x="165" y="137" width="17" height="17" rx="3"/>
         <rect x="101" y="169" width="17" height="17" rx="3"/><rect x="133" y="169" width="17" height="17" rx="3"/><rect x="165" y="169" width="17" height="17" rx="3"/>
        </g>
        <circle cx="110" cy="110" r="17" fill="#fff" stroke="#168f91" strokeWidth="3"/>
        <g fill="none" stroke="#168f91" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round">
         <path d="M110 104 102 109v7l8 4 8-4v-7zM110 104v16M102 109l8 5 8-5"/>
        </g>
       </svg>
       <div className="qr-clean-caption"><strong>MỘT ĐIỂM CHẠM</strong><span/> <small>VẠN KẾT NỐI</small></div>
      </div>
      <span className="qr-planet-orbit qr-planet-orbit-a"><i className="qr-planet qr-planet-a"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-b"><i className="qr-planet qr-planet-b"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-c"><i className="qr-planet qr-planet-c"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-d"><i className="qr-planet qr-planet-d"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-e"><i className="qr-planet qr-planet-e"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-f"><i className="qr-planet qr-planet-f"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-g"><i className="qr-planet qr-planet-g"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-h"><i className="qr-planet qr-planet-h"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-i"><i className="qr-planet qr-planet-i"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-j"><i className="qr-planet qr-planet-j"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-k"><i className="qr-planet qr-planet-k"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-l"><i className="qr-planet qr-planet-l"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-m"><i className="qr-planet qr-planet-m"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-n"><i className="qr-planet qr-planet-n"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-o"><i className="qr-planet qr-planet-o"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-p"><i className="qr-planet qr-planet-p"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-q"><i className="qr-planet qr-planet-q"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-r"><i className="qr-planet qr-planet-r"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-s"><i className="qr-planet qr-planet-s"/></span>
      <span className="qr-planet-orbit qr-planet-orbit-t"><i className="qr-planet qr-planet-t"/></span>
     </div>
    </div>
   </div>
   <div className="qr-howto">
    <div className="qr-howto-heading"><span className="qr-kicker">BẮT ĐẦU THẬT DỄ DÀNG</span><h3>Mã QR ở đâu, Ninh Xá Số ở đó</h3><p>Không cần mã QR phải ở trước mặt. Anh/chị có thể mở mã từ ảnh đã nhận trên điện thoại.</p></div>
    <div className="qr-howto-grid">
     <article><span className="qr-howto-symbol"><QrIcon name="users"/></span><strong>Nhóm Zalo xóm</strong><small>Mở ảnh QR được chia sẻ trong nhóm hoặc tải ảnh về máy.</small></article>
     <article><span className="qr-howto-symbol"><QrIcon name="file"/></span><strong>Giấy mời, thông báo</strong><small>Quét mã in trên giấy hoặc chọn ảnh chụp, ảnh lưu trong máy.</small></article>
     <article><span className="qr-howto-symbol"><QrIcon name="pin"/></span><strong>Bảng tin, địa điểm công cộng</strong><small>Dùng camera điện thoại quét mã được niêm yết tại địa điểm.</small></article>
     <article><span className="qr-howto-symbol"><QrIcon name="message"/></span><strong>Tin nhắn, mạng xã hội</strong><small>Chọn ảnh QR nhận được qua tin nhắn hoặc nền tảng mạng xã hội.</small></article>
    </div>
   </div>
   <div className="qr-landing-footer"><div><strong>Thông tin đúng nguồn · Truy cập thuận tiện</strong><p>Bảng tin Ninh Xá Số là nơi phát hành thông báo và bài tuyên truyền chính thức. QR là cầu nối giúp người dân tiếp cận nhanh nội dung và tiện ích, không tạo thêm bản tin riêng.</p><button type="button" className="outline qr-board-link" onClick={onOpenBoard}>Mở Bảng tin Ninh Xá Số</button></div></div>
  </section>}
  {(initialCode||resolved||resolving||qrLookupAttempted)&&<div className="panel qr-public-result" aria-live="polite"><p className="eyebrow">NỘI DUNG QR NINH XÁ SỐ</p>{resolving?<p className="muted">Đang xác minh mã QR…</p>:resolved?<><div className="announcement-meta"><span>{resolved.category||'Thông tin cộng đồng'}</span>{resolved.published_at&&<time>{new Date(resolved.published_at).toLocaleDateString('vi-VN')}</time>}</div><h2>{resolved.title}</h2>{resolved.content&&<div className="announcement-content" style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}><p>{resolved.content}</p></div>}{resolved.target_url&&<div className="qr-external-destination"><p>Địa chỉ đích: <strong>{resolvedDestination?.host||'Liên kết không hợp lệ'}</strong></p><button type="button" className="primary" disabled={!resolvedDestination} onClick={()=>{if(resolvedDestination)window.open(resolvedDestination.href,'_blank','noopener,noreferrer')}}>Mở trang liên kết</button></div>}</>:<p className="alert">{message||'Không tìm thấy nội dung QR.'}</p>}{scanning&&!initialCode&&<button type="button" className="outline" onClick={resumeScanning}>Quay lại quét</button>}</div>}
  {result&&<div className="panel qr-result-panel" aria-live="polite"><p className="eyebrow">KẾT QUẢ NHẬN DIỆN</p><h3>Nội dung mã QR</h3><p className="qr-result-value">{result}</p>{destination?<div className="qr-result-actions"><button type="button" className="primary" onClick={()=>void openScannedResult()}>Kiểm tra và mở nội dung</button><button type="button" className="outline" onClick={resumeScanning}>Quay lại quét</button></div>:<p className="field-help">Mã này không chứa đường dẫn web an toàn có thể mở trực tiếp. Không tự động thực thi nội dung.</p>}{!destination&&<button type="button" className="outline" onClick={resumeScanning}>Quay lại quét</button>}</div>}
 </section>
}

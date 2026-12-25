import { useEffect, useRef, useState } from 'react'

type DetectorResult = { rawValue?: string }
type DetectorLike = {
  detect: (source: HTMLVideoElement | ImageBitmap) => Promise<DetectorResult[]>
}
type DetectorConstructor = new (options?: { formats?: string[] }) => DetectorLike

function getDetectorConstructor() {
  return (window as Window & { BarcodeDetector?: DetectorConstructor }).BarcodeDetector
}

function safeDestination(value: string) {
  try {
    const url = new URL(value)
    if (url.protocol !== 'https:' && url.origin !== window.location.origin) return null
    if (url.protocol !== 'https:' && url.protocol !== 'http:') return null
    return url
  } catch {
    return null
  }
}

export default function QRHub({ onOpenBoard }: { onOpenBoard: () => void }) {
  const videoRef = useRef<HTMLVideoElement>(null)
  const streamRef = useRef<MediaStream | null>(null)
  const [scanning, setScanning] = useState(false)
  const [message, setMessage] = useState('')
  const [result, setResult] = useState('')
  const [manualValue, setManualValue] = useState('')
  const [busy, setBusy] = useState(false)

  function stopCamera() {
    streamRef.current?.getTracks().forEach(track => track.stop())
    streamRef.current = null
    setScanning(false)
  }

  useEffect(() => () => {
    streamRef.current?.getTracks().forEach(track => track.stop())
  }, [])

  async function startCamera() {
    const Detector = getDetectorConstructor()
    if (!Detector) {
      setMessage('Trình duyệt này chưa hỗ trợ quét QR trực tiếp. Anh/chị có thể dùng camera điện thoại để quét, hoặc nhập nội dung/đường dẫn QR bên dưới.')
      return
    }
    if (!navigator.mediaDevices?.getUserMedia) {
      setMessage('Thiết bị hoặc trình duyệt chưa cấp quyền sử dụng camera. Hãy kiểm tra quyền camera hoặc nhập nội dung QR thủ công.')
      return
    }
    try {
      setMessage('')
      setResult('')
      const stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: { ideal: 'environment' } }, audio: false })
      streamRef.current = stream
      setScanning(true)
      await new Promise<void>(resolve => window.requestAnimationFrame(() => resolve()))
      if (!videoRef.current) throw new Error('video-not-ready')
      videoRef.current.srcObject = stream
      await videoRef.current.play()
      const detector = new Detector({ formats: ['qr_code'] })
      const scan = async () => {
        if (!streamRef.current || !videoRef.current) return
        try {
          const codes = await detector.detect(videoRef.current)
          const value = codes.find(code => code.rawValue)?.rawValue
          if (value) {
            setResult(value)
            setMessage('Đã nhận diện mã QR. Hãy kiểm tra nội dung trước khi mở.')
            stopCamera()
            return
          }
        } catch {
          setMessage('Chưa đọc được mã QR. Hãy giữ mã trong khung hình và đủ ánh sáng.')
        }
        if (streamRef.current) window.setTimeout(() => { void scan() }, 220)
      }
      window.setTimeout(() => { void scan() }, 220)
    } catch {
      stopCamera()
      setMessage('Không mở được camera. Hãy cấp quyền camera cho trình duyệt hoặc sử dụng cách nhập thủ công.')
    }
  }

  async function readImage(file?: File) {
    if (!file) return
    const Detector = getDetectorConstructor()
    if (!Detector) {
      setMessage('Trình duyệt chưa hỗ trợ giải mã QR từ ảnh. Anh/chị hãy dùng camera quét hoặc nhập nội dung QR thủ công.')
      return
    }
    setBusy(true)
    setMessage('')
    try {
      const bitmap = await createImageBitmap(file)
      try {
        const codes = await new Detector({ formats: ['qr_code'] }).detect(bitmap)
        const value = codes.find(code => code.rawValue)?.rawValue
        if (!value) throw new Error('no-qr')
        setResult(value)
        setMessage('Đã đọc mã QR từ ảnh. Hãy kiểm tra nội dung trước khi mở.')
      } finally {
        bitmap.close()
      }
    } catch {
      setMessage('Không tìm thấy mã QR hợp lệ trong ảnh đã chọn.')
    } finally {
      setBusy(false)
    }
  }

  function submitManual(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const value = manualValue.trim()
    if (!value) return
    setResult(value)
    setMessage('Đã nhận nội dung. Hãy kiểm tra trước khi mở.')
  }

  const destination = safeDestination(result)

  return <section className="qr-hub">
    <div className="panel qr-intro-panel">
      <p className="eyebrow">KẾT NỐI THÔNG TIN · TIỆN ÍCH CỘNG ĐỒNG</p>
      <h2>QR Ninh Xá</h2>
      <p>Quét mã QR tại bảng tin, giấy mời hoặc địa điểm công cộng để mở đúng thông tin và tiện ích của Tổ dân phố.</p>
      <div className="qr-privacy-note"><strong>An toàn khi quét mã</strong><span>Kiểm tra nội dung và địa chỉ trước khi mở. Không nhập mã bí mật tra cứu hoặc thông tin cá nhân vào trang không rõ nguồn gốc.</span></div>
    </div>

    <div className="panel qr-scanner-panel">
      <div className="qr-section-heading"><div><p className="eyebrow">QUÉT MÃ</p><h3>Quét mã QR bằng camera</h3></div><span className="qr-status-dot">Sẵn sàng</span></div>
      <div className={'qr-camera-frame' + (scanning ? ' is-scanning' : '')}>
        {scanning ? <video ref={videoRef} muted playsInline aria-label="Hình ảnh camera quét mã QR" /> : <div className="qr-camera-placeholder"><span aria-hidden="true">▦</span><strong>Khung quét mã QR</strong><small>Đưa mã QR vào giữa khung hình</small></div>}
        {scanning && <span className="qr-scan-line" />}
      </div>
      <div className="qr-actions">
        {!scanning ? <button type="button" className="primary" onClick={() => void startCamera()}>Mở camera quét mã</button> : <button type="button" className="outline" onClick={stopCamera}>Dừng quét</button>}
        <label className="outline qr-file-button">Chọn ảnh có mã QR<input type="file" accept="image/*" onChange={event => { void readImage(event.target.files?.[0]); event.currentTarget.value = '' }} /></label>
      </div>
      {message && <p className="alert" role="status">{message}</p>}
    </div>

    <div className="panel qr-manual-panel">
      <p className="eyebrow">PHƯƠNG ÁN DỰ PHÒNG</p>
      <h3>Nhập nội dung hoặc đường dẫn QR</h3>
      <form onSubmit={submitManual}>
        <label htmlFor="qr-manual-value">Nội dung mã QR</label>
        <input id="qr-manual-value" value={manualValue} onChange={event => setManualValue(event.target.value)} placeholder="Dán đường dẫn hoặc nội dung mã QR" maxLength={2000} />
        <button type="submit" className="outline" disabled={!manualValue.trim()}>Kiểm tra nội dung</button>
      </form>
    </div>

    {result && <div className="panel qr-result-panel" aria-live="polite">
      <p className="eyebrow">KẾT QUẢ NHẬN DIỆN</p>
      <h3>Nội dung mã QR</h3>
      <p className="qr-result-value">{result}</p>
      {destination ? <div className="qr-result-actions">
        <a className="primary qr-open-link" href={destination.href} target="_blank" rel="noopener noreferrer">Mở liên kết đã kiểm tra</a>
        <button type="button" className="outline" onClick={() => { setResult(''); setMessage(''); setManualValue('') }}>Xóa kết quả</button>
      </div> : <p className="field-help">Mã này không chứa đường dẫn web an toàn có thể mở trực tiếp. Không tự động thực thi nội dung.</p>}
    </div>}

    <div className="panel qr-shortcuts">
      <p className="eyebrow">TRUY CẬP NHANH</p>
      <h3>Nội dung trên Ninh Xá Số</h3>
      <button type="button" className="outline" onClick={onOpenBoard}>Mở Bảng tin Ninh Xá Số</button>
      <p className="field-help">Bảng tin tiếp tục là nơi phát hành thông báo và bài tuyên truyền. QR chỉ là phương tiện dẫn đến nội dung, không tạo bản tin trùng lặp.</p>
    </div>
  </section>
}

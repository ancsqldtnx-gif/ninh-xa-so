import { useEffect, useState, type FormEvent } from 'react'
import { useRegisterSW } from 'virtual:pwa-register/react'
import ReportLookup from './ReportLookup'
import DescriptionTextarea from './DescriptionTextarea'
import Announcements from './Announcements'
import ReportImages from './ReportImages'
import ContactHub from './ContactHub'
import WorkflowAdminPreview from './WorkflowAdminPreview'
import ReportAssignment, { type WorkflowAssignment } from './ReportAssignment'
import ReportStatusPanel from './ReportStatusPanel'
import ReportArchivePanel, { ArchiveReportButton, ReportHistory } from './ReportArchive'
import { ReportWorkItems, StandaloneWorkItems } from './WorkItems'
import DemoWorkbench from './DemoWorkbench'
import QRHub from './QRHub'
import QRManagement from './QRManagement'
import { compressReportImage, createLookupSecret, hashLookupSecret } from './media'
import { isConfigured, supabase, makeReportCode, statusLabels, type Report, type ReportStatus } from './lib'

function SelectedPhotoPreview({ file }: { file: File }) {
  const [url, setUrl] = useState('')
  useEffect(() => {
    const objectUrl = URL.createObjectURL(file)
    setUrl(objectUrl)
    return () => URL.revokeObjectURL(objectUrl)
  }, [file])
  return <figure className="selected-photo">{url && <img src={url} alt={'Ảnh đã chọn: ' + file.name} />}<figcaption>{file.name}</figcaption></figure>
}

const categories = ['An ninh, trật tự', 'Phòng cháy, chữa cháy', 'Vệ sinh môi trường', 'Trật tự đô thị', 'Giao thông', 'Đường, điện, thoát nước', 'Khác']
const statuses: ReportStatus[] = ['received', 'verifying', 'processing', 'resolved', 'transferred']
const labelForReportPanel = (key: 'detail' | 'assignment' | 'status' | 'history' | 'work') => ({ detail: 'Chi tiết phản ánh', assignment: 'Phân công', status: 'Trạng thái phản ánh', history: 'Lịch sử', work: 'Công việc liên quan' })[key]
type InstallPromptEvent = Event & { prompt: () => Promise<void>; userChoice: Promise<{ outcome: 'accepted' | 'dismissed' }> }

export default function App() {
  const [tab, setTab] = useState<'public' | 'admin'>('public')
  const [publicSection, setPublicSection] = useState<'submit' | 'lookup' | 'news' | 'board' | 'qr'>('submit')
  const [qrInitialCode, setQrInitialCode] = useState('')
  useEffect(() => {
    const code = new URLSearchParams(window.location.search).get('qr')
    if (code) { setQrInitialCode(code); setTab('public'); setPublicSection('qr') }
  }, [])
  const [sentCode, setSentCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [notice, setNotice] = useState('')
  const [sessionEmail, setSessionEmail] = useState('')
  const [isAdmin, setIsAdmin] = useState(false)
  const [adminCheckComplete, setAdminCheckComplete] = useState(false)
  const [adminCheckFailed, setAdminCheckFailed] = useState(false)
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [reports, setReports] = useState<Report[]>([])
  const [showArchive, setShowArchive] = useState(false)
  const [showStandaloneWork, setShowStandaloneWork] = useState(false)
  const [assignments, setAssignments] = useState<Record<string, WorkflowAssignment>>({})
  const [assignmentAvailable, setAssignmentAvailable] = useState(false)
  const [filter, setFilter] = useState('all')
  const [reportSearch, setReportSearch] = useState('')
  const [showReportFilters, setShowReportFilters] = useState(false)
  const [reportPeriod, setReportPeriod] = useState<'all' | 'today' | '7' | '30'>('all')
  const [reportCategory, setReportCategory] = useState('all')
  const [reportPanels, setReportPanels] = useState<Record<string, 'detail' | 'assignment' | 'status' | 'history' | 'work' | undefined>>({})
  const [sentSecret, setSentSecret] = useState('')
  const [selectedImages, setSelectedImages] = useState<File[]>([])
  const [copyNotice, setCopyNotice] = useState('')
  const [uploadNotice, setUploadNotice] = useState('')
  const [hasUnsavedInput, setHasUnsavedInput] = useState(false)
  const [installPrompt, setInstallPrompt] = useState<InstallPromptEvent | null>(null)
  const [isInstalled, setIsInstalled] = useState(false)
  const [installHelp, setInstallHelp] = useState('')
  const [showInstallGuide, setShowInstallGuide] = useState(false)
  const [installPlatform, setInstallPlatform] = useState<'ios' | 'android'>('ios')
  const [updateMessage, setUpdateMessage] = useState('Đang kiểm tra phiên bản mới…')
  const [checkingUpdate, setCheckingUpdate] = useState(false)
  const [updateAvailable, setUpdateAvailable] = useState(false)
  const [swRegistration, setSwRegistration] = useState<ServiceWorkerRegistration | null>(null)
  const { needRefresh } = useRegisterSW({
    immediate: true,
    onNeedRefresh() {
      setUpdateAvailable(true)
      setUpdateMessage('Đã có phiên bản mới. Nhấn "cập nhật ứng dụng" để sử dụng.')
    },
    onRegisteredSW(_swUrl, registration) {
      if (!registration) return
      setSwRegistration(registration)
      if (registration.waiting) {
        setUpdateAvailable(true)
        setUpdateMessage('Đã có phiên bản mới. Nhấn "cập nhật ứng dụng" để sử dụng.')
      }
    }
  })

  useEffect(() => {
    if (needRefresh[0]) {
      setUpdateAvailable(true)
      setUpdateMessage('Đã có phiên bản mới. Nhấn "cập nhật ứng dụng" để sử dụng.')
    }
  }, [needRefresh])

  // Resolve the active registration even if the PWA hook callback arrives late.
  useEffect(() => {
    if (!('serviceWorker' in navigator)) {
      setUpdateMessage('Trình duyệt này chưa hỗ trợ cập nhật ứng dụng tự động.')
      return
    }
    let active = true
    void navigator.serviceWorker.ready.then(registration => {
      if (active) setSwRegistration(registration)
    }).catch(() => {
      if (active) setUpdateMessage('Chưa kết nối được bộ cập nhật. Hãy kiểm tra mạng.')
    })
    return () => { active = false }
  }, [])

  // Detect a waiting version automatically on launch, foreground, reconnect and periodically.
  useEffect(() => {
    if (!swRegistration) return
    let active = true
    const announceWaitingVersion = () => {
      if (!active) return
      if (swRegistration.waiting) {
        setUpdateAvailable(true)
        setUpdateMessage('Đã có phiên bản mới. Nhấn "cập nhật ứng dụng" để sử dụng.')
      } else if (swRegistration.installing) {
        setUpdateMessage('Đang tải phiên bản mới…')
      } else {
        setUpdateAvailable(false)
        setUpdateMessage('Ứng dụng đang sử dụng phiên bản mới nhất.')
      }
    }
    const watchInstallingWorker = () => {
      const worker = swRegistration.installing
      if (!worker) return
      announceWaitingVersion()
      worker.addEventListener('statechange', announceWaitingVersion)
    }
    const checkForUpdate = () => {
      if (!active || document.visibilityState !== 'visible' || !navigator.onLine) return
      announceWaitingVersion()
      void swRegistration.update().then(() => {
        if (!active) return
        announceWaitingVersion()
        watchInstallingWorker()
      }).catch(() => {
        if (active && !swRegistration.waiting) {
          setUpdateMessage('Chưa kiểm tra được phiên bản mới. Sẽ tự thử lại khi có kết nối.')
        }
      })
    }
    swRegistration.addEventListener('updatefound', watchInstallingWorker)
    watchInstallingWorker()
    announceWaitingVersion()
    checkForUpdate()
    window.addEventListener('focus', checkForUpdate)
    window.addEventListener('online', checkForUpdate)
    document.addEventListener('visibilitychange', checkForUpdate)
    const interval = window.setInterval(checkForUpdate, 5 * 60 * 1000)
    return () => {
      active = false
      window.clearInterval(interval)
      swRegistration.removeEventListener('updatefound', watchInstallingWorker)
      window.removeEventListener('focus', checkForUpdate)
      window.removeEventListener('online', checkForUpdate)
      document.removeEventListener('visibilitychange', checkForUpdate)
    }
  }, [swRegistration])

  useEffect(() => {
    const standalone = window.matchMedia('(display-mode: standalone)').matches || (navigator as Navigator & { standalone?: boolean }).standalone === true
    setIsInstalled(standalone)
    const onBeforeInstall = (event: Event) => {
      event.preventDefault()
      setInstallPrompt(event as InstallPromptEvent)
    }
    const onInstalled = () => { setIsInstalled(true); setInstallPrompt(null); setInstallHelp(''); setShowInstallGuide(false) }
    window.addEventListener('beforeinstallprompt', onBeforeInstall)
    window.addEventListener('appinstalled', onInstalled)
    return () => {
      window.removeEventListener('beforeinstallprompt', onBeforeInstall)
      window.removeEventListener('appinstalled', onInstalled)
    }
  }, [])

  async function handleInstall() {
    if (isInstalled) { setInstallHelp('Ứng dụng đã được cài trên thiết bị này.'); setShowInstallGuide(false); return }
    const isIOS = /iphone|ipad|ipod/i.test(navigator.userAgent)
    setInstallPlatform(isIOS ? 'ios' : 'android')
    setInstallHelp('Chọn loại thiết bị để xem hướng dẫn cài đặt.')
    setShowInstallGuide(true)
  }


  async function handleNativeInstall() {
    if (!installPrompt) {
      setInstallHelp('Chrome chưa cung cấp nút cài đặt tự động trên thiết bị này. Anh/chị làm theo các bước trong hướng dẫn Android phía trên.')
      return
    }
    try {
      await installPrompt.prompt()
      const choice = await installPrompt.userChoice
      setInstallPrompt(null)
      setInstallHelp(choice.outcome === 'accepted' ? 'Đã xác nhận cài đặt. Hãy tìm biểu tượng NINH XÁ SỐ trên màn hình chính.' : 'Anh/chị chưa xác nhận cài đặt. Có thể thử lại bằng menu Chrome.')
      setShowInstallGuide(choice.outcome !== 'accepted')
    } catch {
      setInstallPrompt(null)
      setInstallHelp('Chrome chưa thể mở hộp thoại cài đặt. Hãy dùng menu ⋮ → Cài đặt ứng dụng hoặc Thêm vào màn hình chính.')
    }
  }

  useEffect(() => {
    if (!supabase) return
    void supabase.auth.getSession().then(({ data, error }) => {
      if (error) throw error
      setSessionEmail(data.session?.user.email ?? '')
    }).catch(() => setNotice('Chưa kiểm tra được phiên đăng nhập. Hãy tải lại trang khi kết nối ổn định.'))
    const { data: listener } = supabase.auth.onAuthStateChange((_event, session) => {
      setSessionEmail(session?.user.email ?? '')
    })
    return () => listener.subscription.unsubscribe()
  }, [])

  async function submitReport(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (!supabase || busy) return
    const formElement = e.currentTarget
    const form = new FormData(formElement)
    const description = String(form.get('description') || '').trim()
    const location = String(form.get('location') || '').trim()
    const contact = String(form.get('contact') || '').trim()
    const filesToUpload = [...selectedImages]

    if (description.length < 15 || description.length > 3000 || location.length < 3 || location.length > 500 || contact.length > 120) {
      setNotice('Nội dung phải từ 15–3.000 ký tự, vị trí từ 3–500 ký tự và liên hệ không quá 120 ký tự.')
      return
    }
    if (filesToUpload.length > 5) {
      setNotice('Chỉ được đính kèm tối đa 5 ảnh cho mỗi phản ánh.')
      return
    }
    if (filesToUpload.some(file => !['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif'].includes(file.type) || file.size > 15 * 1024 * 1024)) {
      setNotice('Ảnh phải thuộc định dạng JPG, PNG, WebP hoặc HEIC/HEIF được trình duyệt hỗ trợ và không vượt quá 15 MB mỗi ảnh.')
      return
    }

    setBusy(true)
    setNotice('')
    setUploadNotice('')
    setCopyNotice('')

    let code: string
    let secret: string
    let secretHash: string
    try {
      code = makeReportCode()
      secret = createLookupSecret()
      secretHash = await hashLookupSecret(secret)
      const { error } = await supabase.from('reports').insert({
        report_code: code,
        lookup_secret_hash: secretHash,
        category: String(form.get('category')),
        description,
        location_text: location,
        contact: contact || null
      })
      if (error) throw error
    } catch {
      setBusy(false)
      setNotice('Chưa gửi được phản ánh. Kiểm tra kết nối hoặc cấu hình cơ sở dữ liệu rồi thử lại.')
      return
    }

    // The report is now stored. Reveal both codes before attempting optional photo uploads.
    setSentCode(code)
    setSentSecret(secret)
    formElement.reset()
    setSelectedImages([])
    setHasUnsavedInput(false)

    let failedImages = 0
    for (const file of filesToUpload) {
      try {
        const compressed = await compressReportImage(file)
        const path = code + '/' + secretHash + '/' + crypto.randomUUID() + '.jpg'
        const { error: imageError } = await supabase.storage.from('report-images').upload(path, compressed, {
          contentType: 'image/jpeg',
          cacheControl: '3600',
          upsert: false
        })
        if (imageError) failedImages += 1
      } catch {
        failedImages += 1
      }
    }

    setBusy(false)
    if (failedImages > 0) setUploadNotice('Phản ánh đã được gửi, nhưng ' + failedImages + ' ảnh chưa tải lên được. Anh/chị hãy lưu mã tiếp nhận và báo lại TDP khi cần bổ sung ảnh.')
    else if (filesToUpload.length > 0) setUploadNotice('Đã tải lên ' + filesToUpload.length + ' ảnh. Ảnh được lưu riêng tư và chỉ quản trị viên được phân quyền xem.')
  }

  function handleReportFormChange(e: FormEvent<HTMLFormElement>) {
    const values = new FormData(e.currentTarget)
    const fileInput = e.currentTarget.querySelector('input[type="file"]') as HTMLInputElement | null
    setHasUnsavedInput(Boolean(
      String(values.get('location') || '').trim() ||
      String(values.get('description') || '').trim() ||
      String(values.get('contact') || '').trim() ||
      String(values.get('category') || categories[0]) !== categories[0] ||
      (fileInput?.files?.length ?? 0) > 0
    ))
  }

  async function handleAppUpdate() {
    if (checkingUpdate) return
    if (sentCode && sentSecret) {
      setInstallHelp('Vừa gửi phản ánh. Hãy lưu cả mã tiếp nhận và mã bí mật; sau đó nhấn “Gửi phản ánh khác” rồi mới cập nhật ứng dụng để không mất mã tra cứu.')
      return
    }
    // Protect only an unfinished public report; admin forms must not block updates.
    const reportForm = document.querySelector<HTMLFormElement>('.report-submit-form')
    const hasFormDraft = reportForm ? (() => {
      const textFields = Array.from(reportForm.querySelectorAll<HTMLInputElement | HTMLTextAreaElement>('input:not([type="file"]):not([type="checkbox"]):not([type="radio"]), textarea'))
      const hasText = textFields.some(field => field.value.trim().length > 0)
      const hasFiles = Array.from(reportForm.querySelectorAll<HTMLInputElement>('input[type="file"]')).some(field => Boolean(field.files?.length))
      return hasText || hasFiles
    })() : false
    if (hasUnsavedInput || hasFormDraft || busy) {
      setUpdateMessage('Đang có nội dung phản ánh chưa gửi. Hãy lưu nội dung trước khi cập nhật.')
      return
    }
    if (!('serviceWorker' in navigator)) {
      setUpdateMessage('Thiết bị chưa hỗ trợ Service Worker nên không thể cập nhật tự động.')
      return
    }

    setCheckingUpdate(true)
    setUpdateMessage('Đang kiểm tra phiên bản mới trên máy chủ…')
    try {
      let registration = swRegistration ?? await navigator.serviceWorker.getRegistration('/')
      if (!registration) registration = await navigator.serviceWorker.ready
      if (!registration) {
        setUpdateMessage('Chưa tìm thấy bộ cập nhật của ứng dụng. Hãy mở lại bằng Safari rồi thử lại.')
        return
      }
      setSwRegistration(registration)

      // Ask the browser to fetch the worker script now, not just inspect React state.
      await registration.update()

      let waitingWorker = registration.waiting
      let installingWorker = registration.installing

      // Some browsers publish updatefound just after update() resolves.
      // Give the registration a short window to expose the new installing worker.
      for (let attempt = 0; attempt < 20 && !waitingWorker && !installingWorker; attempt += 1) {
        await new Promise(resolve => window.setTimeout(resolve, 250))
        waitingWorker = registration.waiting
        installingWorker = registration.installing
      }

      if (!waitingWorker && installingWorker) {
        setUpdateMessage('Đã tìm thấy bản mới. Đang tải và xác minh gói cập nhật…')
        await new Promise<void>((resolve, reject) => {
          let settled = false
          const finish = (error?: Error) => {
            if (settled) return
            settled = true
            window.clearTimeout(timeout)
            installingWorker.removeEventListener('statechange', onStateChange)
            if (error) reject(error)
            else resolve()
          }
          const onStateChange = () => {
            if (registration.waiting || installingWorker.state === 'installed') finish()
            else if (installingWorker.state === 'redundant') finish(new Error('update-redundant'))
          }
          const timeout = window.setTimeout(() => finish(new Error('update-timeout')), 45000)
          installingWorker.addEventListener('statechange', onStateChange)
          onStateChange()
        })
      }

      // Safari/iOS can publish registration.waiting just after the install event.
      for (let attempt = 0; attempt < 20 && !registration.waiting; attempt += 1) {
        await new Promise(resolve => window.setTimeout(resolve, 250))
      }
      waitingWorker = registration.waiting

      if (!waitingWorker) {
        setUpdateAvailable(false)
        setUpdateMessage('Ứng dụng đã ở phiên bản mới nhất. Lần kiểm tra: ' + new Date().toLocaleTimeString('vi-VN'))
        return
      }

      setUpdateAvailable(true)
      setUpdateMessage('Bản mới đã tải xong. Đang kích hoạt phiên bản mới…')

      // Send SKIP_WAITING to the exact worker found on this registration.
      // Do not depend on a second registration reference held inside the PWA hook.
      await new Promise<void>((resolve, reject) => {
        let settled = false
        const finish = (error?: Error) => {
          if (settled) return
          settled = true
          window.clearTimeout(timeout)
          waitingWorker.removeEventListener('statechange', onWorkerStateChange)
          navigator.serviceWorker.removeEventListener('controllerchange', onControllerChange)
          if (error) reject(error)
          else resolve()
        }
        const onWorkerStateChange = () => {
          // Activation is sufficient; controllerchange is not guaranteed when
          // the active worker does not claim existing clients.
          if (waitingWorker.state === 'activated') finish()
          else if (waitingWorker.state === 'redundant') finish(new Error('update-activation-failed'))
        }
        const onControllerChange = () => onWorkerStateChange()
        const timeout = window.setTimeout(() => finish(new Error('update-activation-timeout')), 30000)
        waitingWorker.addEventListener('statechange', onWorkerStateChange)
        navigator.serviceWorker.addEventListener('controllerchange', onControllerChange)

        try {
          waitingWorker.postMessage({ type: 'SKIP_WAITING' })
          onWorkerStateChange()
        } catch {
          finish(new Error('update-activation-failed'))
        }
      })

      setUpdateMessage('Đã kích hoạt phiên bản mới. Đang mở lại ứng dụng…')
      window.location.reload()
    } catch (error) {
      const reason = error instanceof Error ? error.message : ''
      const message = reason === 'update-timeout'
        ? 'Máy chủ đã phản hồi nhưng gói mới chưa tải xong. Hãy giữ ứng dụng mở, kiểm tra mạng rồi thử lại.'
        : reason === 'update-activation-timeout'
          ? 'Bản mới đã tải nhưng chưa kích hoạt được. Hãy kiểm tra kết nối mạng rồi nhấn cập nhật lại.'
          : 'Chưa kiểm tra/cập nhật được phiên bản. Hãy kiểm tra kết nối mạng rồi thử lại.'
      setUpdateMessage(message)
    } finally {
      setCheckingUpdate(false)
    }
  }
  async function copyValue(value: string, label: string) {
    try {
      await navigator.clipboard.writeText(value)
      setCopyNotice(label + ' đã được sao chép.')
    } catch {
      setCopyNotice('Không thể tự sao chép trên trình duyệt này. Anh/chị hãy nhấn giữ mã để chọn và sao chép.')
    }
  }

  async function login(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (!supabase || busy) return
    setBusy(true)
    setNotice('')
    try {
      const { error } = await supabase.auth.signInWithPassword({ email, password })
      if (error) setNotice('Đăng nhập không thành công. Kiểm tra tài khoản và mật khẩu.')
    } catch {
      setNotice('Không kết nối được máy chủ đăng nhập. Hãy kiểm tra mạng rồi thử lại.')
    } finally {
      setBusy(false)
    }
  }

  const [transferringId, setTransferringId] = useState<string | null>(null)

  async function markTransferred(report: Report) {
    if (!supabase || !isAdmin || transferringId) return
    const agency = window.prompt('Nhập tên cơ quan chức năng tiếp nhận hồ sơ:')
    if (!agency || agency.trim().length < 2 || agency.trim().length > 250) return
    if (!window.confirm('Xác nhận phản ánh ' + report.report_code + ' đã được chuyển đến ' + agency.trim() + '?')) return
    setTransferringId(report.id)
    try {
      const { data, error } = await supabase.from('reports')
        .update({ status: 'transferred', transfer_agency: agency.trim() })
        .eq('id', report.id)
        .select('id,status,updated_at')
        .single()
      if (error || !data || data.status !== 'transferred') throw new Error('Update failed')
      setReports(current => current.map(item => item.id === report.id ? { ...item, status: 'transferred', transfer_agency: agency.trim(), updated_at: data.updated_at } : item))
      setNotice('Đã cập nhật trạng thái: ' + report.report_code)
    } catch {
      setNotice('Không cập nhật được trạng thái. Vui lòng kiểm tra kết nối và quyền quản trị, sau đó làm mới để xác nhận.')
    } finally {
      setTransferringId(null)
    }
  }

  async function loadReports() {
    if (!supabase) return
    setAssignmentAvailable(false)
    try {
      const { data, error } = await supabase.from('reports')
        .select('id,report_code,category,description,location_text,contact,status,created_at,updated_at,transfer_agency')
        .is('archived_at', null).order('created_at', { ascending: false }).limit(200)
      if (error) throw error
      setReports((data ?? []) as Report[])
      setNotice('')
      const { data: workflow, error: workflowError } = await supabase.from('report_workflow')
        .select('report_id,assignee,implementer,collaborators,work_status,updated_at')
      if (workflowError) {
        setAssignments({})
        setAssignmentAvailable(false)
      } else {
        setAssignments(Object.fromEntries((workflow ?? []).map(item => [item.report_id, item as WorkflowAssignment])))
        setAssignmentAvailable(true)
      }
    } catch {
      setNotice('Không tải được danh sách. Kiểm tra kết nối và quyền quản trị.')
    }
  }

  useEffect(() => {
    let cancelled = false
    async function verifyAdmin() {
      setAdminCheckComplete(false)
      setAdminCheckFailed(false)
      setIsAdmin(false)
      if (!sessionEmail || !supabase) {
        setAdminCheckComplete(true)
        return
      }
      try {
        const { data: userData, error: userError } = await supabase.auth.getUser()
        if (userError || !userData.user) {
          if (!cancelled) {
            setAdminCheckFailed(Boolean(userError))
            setAdminCheckComplete(true)
          }
          return
        }
        const { data, error } = await supabase.from('admin_members')
          .select('user_id')
          .eq('user_id', userData.user.id)
          .maybeSingle()
        if (!cancelled) {
          setIsAdmin(!error && Boolean(data))
          setAdminCheckFailed(Boolean(error))
          setAdminCheckComplete(true)
        }
      } catch {
        if (!cancelled) {
          setAdminCheckFailed(true)
          setAdminCheckComplete(true)
        }
      }
    }
    void verifyAdmin()
    return () => { cancelled = true }
  }, [sessionEmail])

  useEffect(() => {
    if (isAdmin && tab === 'admin') void loadReports()
  }, [isAdmin, tab])

  async function logout() {
    try {
      const { error } = await supabase?.auth.signOut() ?? { error: null }
      if (error) throw error
      setReports([])
      setShowArchive(false)
      setShowStandaloneWork(false)
      setAssignments({})
      setAssignmentAvailable(false)
      setIsAdmin(false)
      setSessionEmail('')
      setNotice('')
    } catch {
      setNotice('Chưa đăng xuất được do lỗi kết nối. Hãy thử lại.')
    }
  }

  const normalizedSearch = reportSearch.trim().toLocaleLowerCase('vi-VN').normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/đ/g, 'd')
  const visibleReports = reports.filter(r => {
    const matchesStatus = filter === 'all' || r.status === filter
    if (!matchesStatus || (reportCategory !== 'all' && r.category !== reportCategory)) return false
    if (reportPeriod !== 'all') {
      const start = new Date()
      if (reportPeriod === 'today') start.setHours(0, 0, 0, 0)
      else start.setTime(start.getTime() - Number(reportPeriod) * 86400000)
      if (new Date(r.created_at).getTime() < start.getTime()) return false
    }
    if (!normalizedSearch) return true
    const searchable = [r.report_code, r.category, r.location_text, r.description, r.contact, r.transfer_agency]
      .filter(Boolean).join(' ').toLocaleLowerCase('vi-VN').normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/đ/g, 'd')
    return searchable.includes(normalizedSearch)
  })
  return <div className="app-shell" onClickCapture={event => {
    const target = event.target
    if (!(target instanceof Element) || !target.closest('.tabs button, [role="tab"]')) return
    const scrollY = window.scrollY
    window.requestAnimationFrame(() => window.scrollTo(0, scrollY))
  }}>
    <header className="topbar">
      <div className="brand"><span className="brand-mark-frame"><img className="brand-mark" src="/images/ninh-xa-logo.JPG" alt="" /></span><div className="brand-copy"><strong>NINH XÁ SỐ</strong><span className="brand-tagline"><span>CỔNG THÔNG TIN AN NINH</span><span>ĐÔ THỊ CỘNG ĐỒNG</span></span></div></div>
      <div className="top-actions"><DemoWorkbench /><button className="install-hint" onClick={() => void handleInstall()}>{isInstalled ? 'Đã cài đặt' : 'Cài ra màn hình'}</button><div className="update-control"><button className="update-hint" onClick={handleAppUpdate} disabled={busy || checkingUpdate}>CẬP NHẬT ỨNG DỤNG</button><p className={updateAvailable ? 'update-inline-status is-available' : 'update-inline-status'} role="status" aria-live="polite">{updateMessage || 'Đang kiểm tra phiên bản mới…'}</p></div></div>
    </header>
    {installHelp && <div className={showInstallGuide ? 'install-guide-backdrop' : 'install-help-message-wrap'}>
      <div className="alert install-help" role={showInstallGuide ? 'dialog' : 'status'} aria-modal={showInstallGuide ? true : undefined} aria-label={showInstallGuide ? 'Hướng dẫn cài đặt ứng dụng' : undefined}>
        {installHelp}
        {showInstallGuide && <><nav className="tabs install-platform-tabs" aria-label="Chọn thiết bị"><button type="button" role="tab" aria-selected={installPlatform === 'ios'} className={installPlatform === 'ios' ? 'active' : ''} onClick={() => setInstallPlatform('ios')}>iPhone / iPad</button><button type="button" role="tab" aria-selected={installPlatform === 'android'} className={installPlatform === 'android' ? 'active' : ''} onClick={() => setInstallPlatform('android')}>Android</button></nav>
          {installPlatform === 'ios' ? <div className="install-instructions"><strong>Hướng dẫn cài trên iPhone / iPad</strong><ol><li>Mở trang này bằng trình duyệt <b>Safari</b>.</li><li>Nhấn nút <b>Chia sẻ</b> (hình vuông có mũi tên hướng lên).</li><li>Cuộn xuống, chọn <b>Thêm vào MH chính</b> (Add to Home Screen).</li><li>Nhấn <b>Thêm</b> ở góc trên để hoàn tất.</li></ol><p>Nếu đang mở từ Zalo, Facebook hoặc ứng dụng khác, hãy chọn mở trang bằng Safari trước. Apple không cho website tự bật bảng “Thêm vào MH chính”, nên cần thao tác thủ công một lần.</p></div> : <div className="install-instructions"><strong>Hướng dẫn cài trên Android</strong>{installPrompt && <button type="button" className="update-now-button" onClick={() => void handleNativeInstall()}>Cài đặt ngay</button>}<ol><li>Mở trang này bằng <b>Google Chrome</b>.</li><li>Nhấn dấu <b>⋮</b> ở góc trên bên phải.</li><li>Chọn <b>Cài đặt ứng dụng</b> (Install app). Nếu không có mục này, chọn <b>Thêm vào màn hình chính</b> (Add to Home screen).</li><li>Nhấn <b>Cài đặt</b> hoặc <b>Thêm</b> để xác nhận.</li><li>Quay về màn hình chính, tìm biểu tượng <b>NINH XÁ SỐ</b> để mở như ứng dụng.</li></ol><p>Nếu Chrome hiện nút hoặc biểu ngữ “Cài đặt”, có thể nhấn trực tiếp vào đó. Tên mục có thể khác đôi chút tùy hãng điện thoại và phiên bản Android.</p></div>}</>}
        <button className="dismiss-help" onClick={() => {setInstallHelp('');setShowInstallGuide(false)}} aria-label="Đóng hướng dẫn">Đóng</button>
      </div>
    </div>}
    <main>
      <section className="hero hero-slogan hero-slogan-clean" aria-labelledby="ninh-xa-slogan">
        <span className="nx-watermark-glow" aria-hidden="true">NX</span>
        <span className="nx-orbit" aria-hidden="true" />
        <div className="hero-copy slogan-copy">
          <p className="eyebrow"><span className="slogan-eyebrow-dot" /> HỆ SINH THÁI CỘNG ĐỒNG SỐ</p>
          <h1 id="ninh-xa-slogan"><span className="slogan-line">Một nền tảng</span><span className="slogan-line">Triệu kết nối</span><em className="slogan-line">Vạn niềm tin</em></h1>
          <div className="slogan-message">
            <p className="slogan-section-label">THÔNG ĐIỆP THƯƠNG HIỆU</p>
            <p className="slogan-intro">Một nền tảng kết nối mọi người<br />Triệu sẻ chia lan tỏa<br />Vạn niềm tin cùng kiến tạo tương lai</p>
          </div>
          <div className="hero-values slogan-pillars" aria-label="Ba giá trị hoạt động">
            <p className="slogan-section-label">BA GIÁ TRỊ HOẠT ĐỘNG</p>
            <div className="slogan-values-list">
              <div className="hero-value"><strong>Kết nối mọi người</strong></div>
              <div className="hero-value"><strong>Lan tỏa giá trị cộng đồng</strong></div>
              <div className="hero-value"><strong>Kiến tạo tương lai số</strong></div>
            </div>
          </div>
        </div>
        <div className="slogan-circuit-art" aria-hidden="true">
          <svg className="slogan-pcb-diagram" viewBox="0 0 520 360" fill="none" role="presentation">
            <g className="pcb-traces">
              <path d="M260 180H170V92H104M260 180H350V92H416M260 180H170V268H104M260 180H350V268H416"/>
              <path d="M170 92H142V56H78M350 92H378V56H442M170 268H142V304H78M350 268H378V304H442"/>
              <path d="M260 92V42M260 268V318"/>
            </g>
            <g className="pcb-endpoints">
              <circle cx="78" cy="56" r="6"/><circle cx="442" cy="56" r="6"/>
              <circle cx="78" cy="304" r="6"/><circle cx="442" cy="304" r="6"/>
              <circle cx="260" cy="42" r="5"/><circle cx="260" cy="318" r="5"/>
            </g>
            <g className="pcb-node pcb-node-data">
              <rect x="24" y="20" width="108" height="72" rx="15"/>
              <path d="M64 42h28v28H64zM70 48h16v16H70zM58 48h6m28 0h6M58 56h6m28 0h6M58 64h6m28 0h6"/>
              <text x="78" y="108">DỮ LIỆU</text>
            </g>
            <g className="pcb-node pcb-node-network">
              <rect x="388" y="20" width="108" height="72" rx="15"/>
              <circle cx="442" cy="42" r="5"/><circle cx="426" cy="68" r="5"/><circle cx="458" cy="68" r="5"/>
              <path d="M439 47l-10 16m16-16 10 16m-29 5h28"/>
              <text x="442" y="108">KẾT NỐI</text>
            </g>
            <g className="pcb-node pcb-node-community">
              <rect x="24" y="268" width="108" height="72" rx="15"/>
              <circle cx="78" cy="289" r="7"/><circle cx="59" cy="302" r="5"/><circle cx="97" cy="302" r="5"/>
              <path d="M65 320c1-9 6-13 13-13s12 4 13 13M48 322c1-7 5-10 11-10m30 0c6 0 10 3 11 10"/>
              <text x="78" y="356">CỘNG ĐỒNG</text>
            </g>
            <g className="pcb-node pcb-node-digital">
              <rect x="388" y="268" width="108" height="72" rx="15"/>
              <path d="M418 308h48M424 300l-6 8 6 8m36-16 6 8-6 8M442 290v36"/>
              <text x="442" y="356">SỐ HÓA</text>
            </g>
            <g className="pcb-core">
              <circle cx="260" cy="180" r="82"/>
              <circle cx="260" cy="180" r="68"/>
              <rect x="212" y="132" width="96" height="96" rx="23"/>
              <path d="M238 158h44v44h-44zM248 168h24v24h-24zM232 168h6m44 0h6M232 180h6m44 0h6M232 192h6m44 0h6M248 152v-6m12 6v-6m12 6v-6m-24 56v-6m12 6v-6m12 6v-6"/>
              <text x="260" y="250">NINH XÁ SỐ</text>
            </g>
          </svg>
        </div>
      </section>

      <nav className="tabs portal-switch" aria-label="Chọn khu vực">
        <button type="button" className={tab === 'public' ? 'active' : ''} onClick={() => {setTab('public');setNotice('')}}>Người dân</button>
        <button type="button" className={tab === 'admin' ? 'active' : ''} onClick={() => {setTab('admin');setNotice('')}}>Quản lý</button>
      </nav>

      {!isConfigured && <div className="alert warning">Ứng dụng chưa kết nối cơ sở dữ liệu. Hãy làm theo README để cấu hình Supabase trước khi nhận phản ánh thật.</div>}
      {notice && <div className="alert">{notice}</div>}

      {tab === 'public' ? <><nav className="tabs section-tabs" aria-label="Mục dành cho người dân" role="tablist">
        <button role="tab" aria-selected={publicSection === 'submit'} className={publicSection === 'submit' ? 'active' : ''} onClick={() => setPublicSection('submit')}>
          <svg className="section-tab-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 20h9"/><path d="M16.5 3.5a2.12 2.12 0 0 1 3 3L9 17l-4 1 1-4Z"/><path d="M14 6l4 4"/></svg>
          <span>Gửi phản ánh</span>
        </button>
        <button role="tab" aria-selected={publicSection === 'lookup'} className={publicSection === 'lookup' ? 'active' : ''} onClick={() => { if (hasUnsavedInput && !window.confirm('Biểu mẫu đang có nội dung chưa gửi. Chuyển mục có thể làm mất nội dung. Anh/chị vẫn muốn chuyển?')) return; setPublicSection('lookup') }}>
          <svg className="section-tab-icon" viewBox="0 0 24 24" aria-hidden="true"><circle cx="10.8" cy="10.8" r="6.8"/><path d="m16 16 4.5 4.5M8 10.8h5.6M10.8 8v5.6"/></svg>
          <span>Tra cứu</span>
        </button>
        <button role="tab" aria-selected={publicSection === 'news'} className={publicSection === 'news' ? 'active' : ''} onClick={() => { if (hasUnsavedInput && !window.confirm('Biểu mẫu đang có nội dung chưa gửi. Chuyển mục có thể làm mất nội dung. Anh/chị vẫn muốn chuyển?')) return; setPublicSection('news') }}>
          <svg className="section-tab-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M4 5.5h16v13H4z"/><path d="M8 9h8M8 12.5h8M8 16h5"/></svg>
          <span>Bảng tin</span>
        </button>
        <button role="tab" aria-selected={publicSection === 'board'} className={publicSection === 'board' ? 'active' : ''} onClick={() => { if (hasUnsavedInput && !window.confirm('Biểu mẫu đang có nội dung chưa gửi. Chuyển mục có thể làm mất nội dung. Anh/chị vẫn muốn chuyển?')) return; setPublicSection('board') }}>
          <svg className="section-tab-icon" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="8" r="3"/><path d="M6 20v-2a6 6 0 0 1 12 0v2M4 9a3 3 0 0 0 0 6M20 9a3 3 0 0 1 0 6"/></svg>
          <span>Ban quản trị</span>
        </button>
        <button role="tab" aria-selected={publicSection === 'qr'} className={publicSection === 'qr' ? 'active' : ''} onClick={() => { if (hasUnsavedInput && !window.confirm('Biểu mẫu đang có nội dung chưa gửi. Chuyển mục có thể làm mất nội dung. Anh/chị vẫn muốn chuyển?')) return; setPublicSection('qr') }}>
          <svg className="section-tab-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h3v3h-3zM19 14h2v2h-2zM19 19h2v2h-2zM14 19h3v2h-3z"/></svg>
          <span>QR Ninh Xá Số</span>
        </button>
      </nav>{publicSection === 'submit' ? <section className="content-grid">
        <ContactHub />
        <div className="panel form-panel">
          {sentCode ? <div className="success-state"><div className="check">✓</div><p className="eyebrow">ĐÃ GHI NHẬN YÊU CẦU</p><h2>Gửi phản ánh thành công</h2><p>Mã tiếp nhận của anh/chị:</p><div className="code-box">{sentCode}</div>
            <button className="outline copy-button" onClick={() => void copyValue(sentCode, 'Mã tiếp nhận')}>Sao chép mã tiếp nhận</button>
            <p>Mã bí mật tra cứu (chỉ hiển thị lần này):</p><div className="code-box secret-code">{sentSecret}</div>
            <button className="outline copy-button" onClick={() => void copyValue(sentSecret, 'Mã bí mật')}>Sao chép mã bí mật</button>
            <button className="primary copy-combined" onClick={() => void copyValue('Mã tiếp nhận: ' + sentCode + '\nMã bí mật: ' + sentSecret, 'Hai mã')}>Sao chép cả hai mã</button>
            {copyNotice && <p className="alert" role="status">{copyNotice}</p>}
            {uploadNotice && <p className="alert" role="status">{uploadNotice}</p>}
            <p className="small-muted">Hãy lưu cả hai mã ở nơi an toàn. Mất mã bí mật thì không thể tra cứu trực tuyến. Đây chưa phải xác nhận kết luận hoặc thời hạn giải quyết.</p>
            <p className="small-muted" role="status">{busy ? 'Đang tải ảnh đính kèm lên hệ thống…' : ''}</p>
            <button className="primary" disabled={busy} onClick={() => {
              if (!window.confirm('Anh đã lưu cả mã tiếp nhận và mã bí mật chưa? Mã bí mật chỉ hiển thị một lần.')) return
              setSentCode('');setSentSecret('');setUploadNotice('');setCopyNotice('')
            }}>Gửi phản ánh khác</button></div> :
          <form className="report-submit-form" onSubmit={submitReport} onChange={handleReportFormChange}>
            <div className="form-heading"><h2>Gửi thông tin phản ánh</h2><span>* Thông tin bắt buộc</span></div>
            <p className="field-help report-intro">Điền thông tin sự việc để Ban quản trị tiếp nhận và phối hợp xử lý.</p>
            <label>Lĩnh vực phản ánh *</label><select name="category" required>{categories.map(c => <option key={c}>{c}</option>)}</select>
            <label>Địa điểm cụ thể *</label><input name="location" placeholder="Ví dụ: ngõ…, đường…, gần…" required minLength={3} maxLength={500} aria-describedby="location-help" /><p className="field-help" id="location-help">Ghi rõ tên đường, ngõ, số nhà hoặc vị trí dễ nhận biết...</p>
            <label>Nội dung sự việc *</label><DescriptionTextarea name="description" required minLength={15} maxLength={3000} rows={5} aria-describedby="description-help" /><p className="field-help" id="description-help">Nêu thời gian, diễn biến, tình trạng hiện tại và thông tin liên quan. Trình bày đúng sự việc đã biết; phân biệt rõ điều trực tiếp chứng kiến với thông tin nghe lại.</p>
            <label>Hình ảnh, tài liệu minh họa</label><p className="field-help">Không bắt buộc · Tối đa 5 ảnh</p>
            <input type="file" name="images" accept="image/jpeg,image/png,image/webp,image/heic,image/heif" multiple onChange={e => {
              const files = Array.from(e.target.files ?? [])
              if (files.length > 5) { setNotice('Chỉ được chọn tối đa 5 ảnh.'); e.target.value = ''; setSelectedImages([]); return }
              setSelectedImages(files); setNotice('')
            }} />
            <p className="field-help">JPG, PNG, WebP hoặc HEIC/HEIF (nếu thiết bị hỗ trợ), tối đa 15 MB/ảnh. Ảnh được nén và chỉ quản trị viên có quyền mới xem được.</p>
            {selectedImages.length > 0 && <div className="selected-photos" aria-label="Ảnh đã chọn">{selectedImages.map((file, i) => <SelectedPhotoPreview key={i + file.name} file={file} />)}</div>}
            <label>Thông tin liên hệ để trao đổi</label><p className="field-help">Không bắt buộc</p><input name="contact" placeholder="Nhập số điện thoại hoặc cách liên hệ" maxLength={120} aria-describedby="contact-help" /><p className="field-help" id="contact-help">Số điện thoại hoặc phương thức liên hệ thuận tiện</p>
            <p className="consent">Khi gửi phản ánh, anh/chị xác nhận nội dung cung cấp là trung thực theo hiểu biết của mình và đồng ý để người được phân quyền tiếp nhận, sử dụng thông tin cho mục đích rà soát, xác minh và phối hợp xử lý theo thẩm quyền.</p>
            <button className="primary full" disabled={!isConfigured || busy}>{busy ? 'Đang gửi…' : 'Gửi phản ánh'}</button>
          </form>}
        </div>
      </section> : publicSection === 'lookup' ? <ReportLookup /> : publicSection === 'qr' ? <QRHub onOpenBoard={() => setPublicSection('news')} initialCode={qrInitialCode} /> : publicSection === 'board' ? <section className="panel"><h2>Ban quản trị An ninh cơ sở và Quản lý đô thị – Tổ dân phố Ninh Xá</h2><p className="muted">Chưa có thông tin thành viên được công bố.</p></section> : <Announcements />}</> : <section className="admin-area">
        {!sessionEmail ? <div className="panel login-panel"><p className="eyebrow">KHU VỰC NỘI BỘ</p><h2>Đăng nhập quản trị</h2><p className="muted">Chỉ tài khoản đã được cấp quyền mới xem được phản ánh.</p><form onSubmit={login}><label>Email quản trị</label><input type="email" value={email} onChange={e=>setEmail(e.target.value)} required/><label>Mật khẩu</label><input type="password" value={password} onChange={e=>setPassword(e.target.value)} required/><button className="primary full" disabled={!isConfigured || busy}>{busy ? 'Đang đăng nhập…' : 'Đăng nhập'}</button></form></div> :
        !adminCheckComplete ? <div className="panel login-panel"><h2>Đang kiểm tra quyền truy cập…</h2><p className="muted">Hệ thống đang xác nhận tài khoản được phân quyền.</p></div> :
        adminCheckFailed ? <div className="panel login-panel"><h2>Chưa xác minh được quyền</h2><p className="muted">Máy chủ chưa trả lời được yêu cầu kiểm tra quyền quản trị. Không hiển thị dữ liệu. Hãy tải lại trang khi kết nối ổn định.</p><button className="outline" onClick={() => window.location.reload()}>Thử lại</button></div> :
        !isAdmin ? <div className="panel login-panel"><h2>Tài khoản chưa được cấp quyền</h2><p className="muted">Đăng nhập thành công nhưng tài khoản này không thuộc danh sách quản trị viên được TDP phê duyệt. Không có dữ liệu phản ánh nào được hiển thị.</p><button className="outline" onClick={logout}>Đăng xuất</button></div> :
        <WorkflowAdminPreview
          sessionEmail={sessionEmail}
          reports={reports}
          onLogout={logout}
          announcementsNode={<Announcements showAdminTools />}
          contactsNode={<ContactHub mode="admin" />}
          qrManagementNode={<QRManagement />}
          coordinationNode={<section className="panel dashboard">
            <div className="dash-head"><div><p className="eyebrow">ĐIỀU PHỐI NGHIỆP VỤ</p><h2>Điều phối xử lý</h2><p className="muted">Phân công và giao công việc theo từng phản ánh.</p></div><button type="button" className="outline" onClick={() => void loadReports()}>Làm mới</button></div>
            {!assignmentAvailable && <p className="muted" role="status">Chưa kết nối được dữ liệu phân công. Kiểm tra cơ sở dữ liệu và quyền truy cập.</p>}
            {reports.length === 0 ? <div className="empty">Chưa có phản ánh trong danh sách đang tải.</div> : <div className="report-list">{reports.map(r => <article className="report-card" key={r.id}>
              <div className="report-top"><strong>{r.category}</strong><span>{new Date(r.created_at).toLocaleString('vi-VN')}</span></div>
              <div className="report-summary-line"><span className="report-code">{r.report_code}</span><span className="status-value">{statusLabels[r.status]}</span></div>
              <p className="report-location">⌖ {r.location_text}</p>
              <p className="small-muted">Phụ trách: {assignments[r.id]?.assignee || 'Chưa phân công'} · Thực hiện: {assignments[r.id]?.implementer || 'Chưa phân công'}</p>
              <div className="tabs report-operation-tabs">
                {([['assignment','Phân công'],['work','Công việc liên quan']] as const).map(([key,label]) => <button key={key} type="button" aria-expanded={reportPanels[r.id] === key} className={reportPanels[r.id] === key ? 'active' : ''} onClick={() => setReportPanels(current => { const next = { ...current }; if (next[r.id] === key) delete next[r.id]; else next[r.id] = key; return next })}>{label}</button>)}
              </div>
              {reportPanels[r.id] === 'assignment' && <section className="report-operation-panel"><ReportAssignment reportId={r.id} value={assignments[r.id]} available={assignmentAvailable} onSaved={value => { setAssignments(current => ({ ...current, [value.report_id]: value })); void loadReports() }} /></section>}
              {reportPanels[r.id] === 'work' && <section className="report-operation-panel"><ReportWorkItems reportId={r.id} reportCode={r.report_code} /></section>}
            </article>)}</div>}
          </section>}
        >
          <div className="panel dashboard intake-workspace"><div className="dash-head"><div><p className="eyebrow">BẢNG ĐIỀU HÀNH</p><h2>{showArchive ? 'Lưu trữ phản ánh' : showStandaloneWork ? 'Công việc độc lập' : 'Tiếp nhận phản ánh'}</h2></div><div style={{display:'flex',gap:8,flexWrap:'wrap',justifyContent:'flex-end'}}>{!showArchive && !showStandaloneWork && <button type="button" className="outline" onClick={() => {setShowStandaloneWork(true);setShowArchive(false)}}>Công việc độc lập</button>}{showStandaloneWork && <button type="button" className="outline" onClick={() => setShowStandaloneWork(false)}>← Hộp thư phản ánh</button>}<button type="button" className="outline" onClick={() => {setShowArchive(value => !value);setShowStandaloneWork(false)}}>{showArchive ? '← Hộp thư phản ánh' : 'Lưu trữ phản ánh'}</button></div></div>
            {!showArchive && !showStandaloneWork && <div className="intake-metrics" aria-label="Lọc phản ánh theo trạng thái">
              {(['all', ...statuses] as const).map(status => {
                const label = status === 'all' ? 'Tất cả' : statusLabels[status]
                const count = status === 'all' ? reports.length : reports.filter(r => r.status === status).length
                const paths: Record<string, string> = {
                  all: 'M3 7l9-4 9 4-9 4-9-4zm0 5l9 4 9-4M3 17l9 4 9-4',
                  received: 'M3 5h18v14H3z M3 13h5l2 3h4l2-3h5',
                  verifying: 'M16 16l5 5 M18 10a8 8 0 1 1-16 0 8 8 0 0 1 16 0',
                  processing: 'M8 5h13v16H3V5h5 M8 3h8v4H8z M7 12h10 M7 16h7',
                  resolved: 'M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0 M7 12l3 3 7-7',
                  transferred: 'M7 17L19 5 M9 5h10v10'
                }
                return <button type="button" key={status} aria-pressed={filter === status} className={'overview-metric intake-metric-' + status + (filter === status ? ' selected' : '')} onClick={() => setFilter(status)}>
                  <svg className="intake-metric-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={paths[status]} /></svg>
                  <strong>{count}</strong><span>{label}</span>
                </button>
              })}
            </div>}
            {showArchive ? <ReportArchivePanel onChanged={() => void loadReports()} /> : showStandaloneWork ? <StandaloneWorkItems /> : <>
              <div className="report-search-tools intake-search-tools">
                <div className="report-search-bar report-search-inline">
                  <label className="report-search-field"><span>Tìm kiếm phản ánh</span><input type="search" value={reportSearch} onChange={e=>setReportSearch(e.target.value)} placeholder="Nhập mã, địa điểm, nội dung…" aria-label="Tìm kiếm phản ánh" /></label>
                  <button type="button" className="outline report-refresh-button" onClick={() => void loadReports()}>Làm mới</button>
                  <button type="button" className="outline" onClick={()=>{setReportSearch('');setFilter('all');setReportPeriod('all');setReportCategory('all')}}>Đặt lại</button>
                </div>
                <p className="report-search-hint">Nhập mã, địa điểm hoặc nội dung để tìm kiếm phản ánh.</p>
              </div>
              {visibleReports.length === 0 ? <div className="empty">{reports.length === 0 ? 'Chưa có phản ánh trong danh sách này.' : 'Không tìm thấy phản ánh phù hợp. Hãy thử từ khóa khác hoặc đặt lại bộ lọc.'}</div> : <div className="report-list">{visibleReports.map(r=><article className="report-card" key={r.id}>
                <div className="report-top"><strong>{r.category}</strong><span>{new Date(r.created_at).toLocaleString('vi-VN')}</span></div>
                <div className="report-summary-line"><span className="report-code">{r.report_code}</span><span className="status-value">{statusLabels[r.status]}</span></div>
                <p className="intake-location">⌖ {r.location_text}</p>
                <p className="intake-description">{r.description}</p>
                <nav className="tabs report-operation-tabs" aria-label={'Các thao tác phản ánh ' + r.report_code}>
                  {([
                    ['detail','Chi tiết'],['assignment','Phân công'],['status','Trạng thái phản ánh'],['history','Lịch sử'],['work','Tạo công việc liên quan']
                  ] as const).map(([key,label]) => <button key={key} type="button" aria-expanded={reportPanels[r.id] === key} className={reportPanels[r.id] === key ? 'active' : ''} onClick={() => setReportPanels(current => { const next = { ...current }; if (next[r.id] === key) delete next[r.id]; else next[r.id] = key; return next })}>{label}</button>)}
                </nav>
                {reportPanels[r.id] && <section className="report-operation-panel" aria-label={labelForReportPanel(reportPanels[r.id]!)}>
                  {reportPanels[r.id] === 'detail' && <>{r.contact && <p className="contact">Liên hệ người gửi: {r.contact}</p>}<ReportImages reportCode={r.report_code} /></>}
                  {reportPanels[r.id] === 'assignment' && <ReportAssignment reportId={r.id} value={assignments[r.id]} available={assignmentAvailable} onSaved={value => { setAssignments(current => ({ ...current, [value.report_id]: value })); void loadReports() }} />}
                  {reportPanels[r.id] === 'status' && <ReportStatusPanel report={r} onSaved={updated => { setReports(current => current.map(item => item.id === updated.id ? updated : item)); setNotice('Đã cập nhật trạng thái phản ánh ' + r.report_code + '.') }} />}
                  {reportPanels[r.id] === 'history' && <ReportHistory reportId={r.id} />}
                  {reportPanels[r.id] === 'work' && <ReportWorkItems reportId={r.id} reportCode={r.report_code} />}
                </section>}
                <div className="report-card-footer"><ArchiveReportButton report={r} onArchived={() => void loadReports()} /></div>
              </article>)}</div>}
            </>}
          </div>
        </WorkflowAdminPreview>}
      </section>}
    </main>
    <footer><span>NINH XÁ SỐ · BẢN THỬ NGHIỆM 0.1</span><span>Tiếp nhận và phối hợp xử lý đúng thẩm quyền</span></footer>
  </div>
}

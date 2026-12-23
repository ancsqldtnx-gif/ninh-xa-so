import { createClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL as string | undefined
const key = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined

export const isConfigured = Boolean(url && key && !url.includes('YOUR-PROJECT') && !key.includes('YOUR_'))
export const supabase = isConfigured ? createClient(url!, key!) : null

export type ReportStatus = 'received' | 'verifying' | 'assigned' | 'processing' | 'resolved' | 'transferred' | 'awaiting_authority' | 'result_received' | 'review_pending' | 'completed' | 'paused' | 'out_of_scope' | 'insufficient_info'
export type Report = {
  id: string
  report_code: string
  category: string
  description: string
  location_text: string
  contact: string | null
  status: ReportStatus
  created_at: string
  updated_at: string
}

export const statusLabels: Record<ReportStatus, string> = {
  received: 'Đã tiếp nhận',
  verifying: 'Đang xác minh',
  assigned: 'Đã phân công',
  processing: 'Đang xử lý tại TDP',
  resolved: 'Đã xử lý (trạng thái cũ)',
  transferred: 'Đã chuyển cơ quan có thẩm quyền',
  awaiting_authority: 'Chờ cơ quan phản hồi',
  result_received: 'Đã nhận kết quả',
  review_pending: 'Chờ lãnh đạo duyệt',
  completed: 'Hoàn tất theo dõi',
  paused: 'Tạm dừng',
  out_of_scope: 'Không thuộc phạm vi',
  insufficient_info: 'Thiếu thông tin'
}

export function makeReportCode() {
  const bytes = crypto.getRandomValues(new Uint8Array(5))
  return 'NXS-' + Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('').toUpperCase()
}

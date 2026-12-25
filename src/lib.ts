import { createClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL as string | undefined
const key = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined

export const isConfigured = Boolean(url && key && !url.includes('YOUR-PROJECT') && !key.includes('YOUR_'))
export const supabase = isConfigured ? createClient(url!, key!) : null

export type ReportStatus = 'received' | 'verifying' | 'processing' | 'resolved' | 'transferred'
export type Report = {
  id: string
  report_code: string
  category: string
  description: string
  location_text: string
  contact: string | null
  transfer_agency?: string | null
  status: ReportStatus
  created_at: string
  updated_at: string
}

export const statusLabels: Record<ReportStatus, string> = {
  received: 'Đã tiếp nhận',
  verifying: 'Đang xác minh',
  processing: 'Đang xử lý',
  resolved: 'Đã hoàn thành',
  transferred: 'Đã chuyển cơ quan có thẩm quyền'
}

export function makeReportCode() {
  const bytes = crypto.getRandomValues(new Uint8Array(5))
  return 'NXS-' + Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('').toUpperCase()
}

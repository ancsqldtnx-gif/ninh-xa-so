export function createLookupSecret(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(24))
  let binary = ''
  bytes.forEach((byte) => { binary += String.fromCharCode(byte) })
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '')
}

export async function hashLookupSecret(secret: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(secret))
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('')
}

export async function compressReportImage(file: File): Promise<Blob> {
  if (!['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif'].includes(file.type)) {
    throw new Error('Chỉ nhận ảnh JPG, PNG hoặc WebP.')
  }
  if (file.size > 15 * 1024 * 1024) {
    throw new Error('Mỗi ảnh gốc không được vượt quá 15 MB.')
  }

  const bitmap = await createImageBitmap(file)
  const maxEdge = 1800
  const scale = Math.min(1, maxEdge / Math.max(bitmap.width, bitmap.height))
  const canvas = document.createElement('canvas')
  canvas.width = Math.max(1, Math.round(bitmap.width * scale))
  canvas.height = Math.max(1, Math.round(bitmap.height * scale))
  const context = canvas.getContext('2d')
  if (!context) {
    bitmap.close()
    throw new Error('Thiết bị không xử lý được ảnh này.')
  }
  context.drawImage(bitmap, 0, 0, canvas.width, canvas.height)
  bitmap.close()

  const blob = await new Promise<Blob>((resolve, reject) => {
    canvas.toBlob((result) => {
      if (result) resolve(result)
      else reject(new Error('Không thể nén ảnh.'))
    }, 'image/jpeg', 0.82)
  })
  if (blob.size > 5 * 1024 * 1024) {
    throw new Error('Ảnh sau nén vẫn lớn hơn 5 MB. Anh/chị hãy chọn ảnh khác.')
  }
  return blob
}

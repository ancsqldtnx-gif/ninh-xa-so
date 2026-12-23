import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import { VitePWA } from 'vite-plugin-pwa'

const versionedAssetUrls = {
  name: 'versioned-asset-urls',
  transformIndexHtml: {
    order: 'post' as const,
    handler(html: string) {
      // Avoid a stale edge-cached SPA fallback being reused for a hashed JS/CSS URL.
      const buildId = Date.now().toString(36)
      return html.replace(
        /((?:src|href)=["']\/assets\/[^"']+\.(?:js|css))(["'])/g,
        `$1?v=${buildId}$2`,
      )
    },
  },
}

export default defineConfig({
  plugins: [
    react(),
    VitePWA({
      registerType: 'prompt',
      includeAssets: ['favicon.svg'],
      manifest: {
        name: 'NINH XÁ SỐ',
        short_name: 'Ninh Xá Số',
        description: 'Cổng thông tin An ninh - Đô thị - Cộng đồng TDP Ninh Xá',
        theme_color: '#2563eb',
        background_color: '#f7f8fc',
        display: 'standalone',
        scope: '/',
        start_url: '/',
        icons: [
          { src: '/pwa-192.svg', sizes: '192x192', type: 'image/svg+xml', purpose: 'any' },
          { src: '/pwa-512.svg', sizes: '512x512', type: 'image/svg+xml', purpose: 'any' }
        ]
      }
    }),
    versionedAssetUrls,
  ],
})

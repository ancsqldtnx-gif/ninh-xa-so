import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import { VitePWA } from 'vite-plugin-pwa'

export default defineConfig({
  plugins: [
    react(),
    VitePWA({
      registerType: 'prompt',
      includeAssets: ['images/ninh-xa-logo.JPG', 'images/ninh-xa-icon.svg', 'images/ninh-xa-icon-180.png', 'images/ninh-xa-icon-192.png', 'images/ninh-xa-icon-512.png'],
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
          { src: '/images/ninh-xa-icon-192.png', sizes: '192x192', type: 'image/png', purpose: 'any' },
          { src: '/images/ninh-xa-icon-512.png', sizes: '512x512', type: 'image/png', purpose: 'any' }
        ]
      }
    }),
  ],
})

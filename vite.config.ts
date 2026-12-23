import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import { VitePWA } from 'vite-plugin-pwa'

export default defineConfig({
  plugins: [
    react(),
    VitePWA({
      registerType: 'prompt',
      includeAssets: ['images/ninh-xa-logo.JPG'],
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
          { src: '/images/ninh-xa-icon.svg', sizes: 'any', type: 'image/svg+xml', purpose: 'any' },
          { src: '/images/ninh-xa-logo.JPG', sizes: '2048x2048', type: 'image/jpeg', purpose: 'any' }
        ]
      }
    }),
  ],
})

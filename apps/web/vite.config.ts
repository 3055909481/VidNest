import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// 构建版本注入：VITE_APP_VERSION 由 CI 传入 tag（如 v1.26.21），本地 dev 为 dev。
// 构建产物附带 /version.json，供已打开的 Web 页面探测「服务端已更新」后提示刷新。
const appVersion = process.env.VITE_APP_VERSION || 'dev'
const buildId = process.env.VITE_BUILD_ID || (appVersion !== 'dev' ? appVersion : `dev-${Date.now()}`)

export default defineConfig({
  define: {
    __VN_BUILD_ID__: JSON.stringify(buildId),
    __VN_VERSION__: JSON.stringify(appVersion),
  },
  plugins: [
    react(),
    {
      name: 'vidnest-version-json',
      generateBundle() {
        this.emitFile({
          type: 'asset',
          fileName: 'version.json',
          source: JSON.stringify({ version: appVersion, build_id: buildId, built_at: new Date().toISOString() }) + '\n',
        })
      },
    },
  ],
  server: {
    proxy: {
      '/api': 'http://127.0.0.1:18080',
    },
  },
})

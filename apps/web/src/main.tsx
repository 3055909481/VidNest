import React from 'react'
import ReactDOM from 'react-dom/client'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import App from './App'
import './style.css'
import './vidhub.css'
import './apple.css'
import './player.css'
import './addflow.css'
import './desktop.css'

// 平台标记：Windows/Tauri 客户端一律桌面布局，避免系统缩放让 CSS 媒体查询阈值漂移；
// 普通浏览器按视口宽度区分。CSS 只按此标记切换，不再依赖多个 @media 覆盖块。
const markPlatform = () => {
  const isTauri = '__TAURI_INTERNALS__' in window
  document.documentElement.dataset.platform = (isTauri || window.innerWidth >= 900) ? 'desktop' : 'mobile'
}
markPlatform()
window.addEventListener('resize', markPlatform)

const queryClient = new QueryClient({
  defaultOptions: { queries: { retry: 1, staleTime: 5000 } },
})

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <QueryClientProvider client={queryClient}>
      <App />
    </QueryClientProvider>
  </React.StrictMode>,
)

import React from 'react'
import ReactDOM from 'react-dom/client'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import App from './App'
import PairPage from './PairPage'
import './style.css'
import './vidhub.css'
import './apple.css'
import './player.css'
import './addflow.css'
import './desktop.css'
import './pair.css'

// 平台标记：Windows/Tauri 客户端常规窗口保持桌面布局，窄分屏（<760px）自动适配移动布局；
// 普通浏览器按 900px 视口宽度区分，resize 时防抖避免频繁抖动重排。
const markPlatform = () => {
  const isTauri = '__TAURI_INTERNALS__' in window
  const w = document.documentElement.clientWidth || window.innerWidth
  const next = (isTauri ? w >= 760 : w >= 900) ? 'desktop' : 'mobile'
  if (document.documentElement.dataset.platform !== next) {
    document.documentElement.dataset.platform = next
  }
}
markPlatform()
let resizeTimer: number | null = null
window.addEventListener('resize', () => {
  if (resizeTimer !== null) window.clearTimeout(resizeTimer)
  resizeTimer = window.setTimeout(() => { resizeTimer = null; markPlatform() }, 120)
})

const queryClient = new QueryClient({
  defaultOptions: { queries: { retry: 1, staleTime: 5000 } },
})

// 手机扫码确认页：/pair?code=XXXX-XXXX（由服务端 SPA 回退托管，独立于主界面）
const isPairPage = /^\/pair\/?$/.test(location.pathname)

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <QueryClientProvider client={queryClient}>
      {isPairPage ? <PairPage /> : <App />}
    </QueryClientProvider>
  </React.StrictMode>,
)

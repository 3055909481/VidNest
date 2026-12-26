import React from 'react'
import ReactDOM from 'react-dom/client'
import App from './App'
import LaunchSplash from './LaunchSplash'
import PairPage from './PairPage'
import { syncPlatformDataset } from './hooks/useLayoutMode'
import './style.css'
import './vidhub.css'
import './apple.css'
import './player.css'
import './addflow.css'
import './desktop.css'
import './pair.css'

// 首帧挂载前同步 data-platform，避免首屏闪烁
syncPlatformDataset()

// 手机扫码确认页：/pair?code=XXXX-XXXX（由服务端 SPA 回退托管，独立于主界面）
const isPairPage = /^\/pair\/?$/.test(location.pathname)

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    {isPairPage ? <PairPage /> : <LaunchSplash><App /></LaunchSplash>}
  </React.StrictMode>,
)

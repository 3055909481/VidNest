// Web（Docker 内嵌前端）在线更新探测：轮询同源 /version.json，发现新构建后提示点击刷新。
// 不自动 reload（避免打断播放），不引入 Service Worker（哈希资源 + assets immutable 已足够）。
import { BUILD_ID, fetchWebVersion, type WebVersionInfo } from './update'

const DISMISS_KEY = 'vidnest-update-dismissed'
const CHECK_INTERVAL_MS = 30 * 60 * 1000

/** 用户暂不更新：本次会话不再提示同一构建 */
export function dismissWebUpdate(buildId: string): void {
  try { sessionStorage.setItem(DISMISS_KEY, buildId) } catch { /* 隐私模式 */ }
}

/**
 * 启动探测；发现 build_id 与当前不一致时回调一次。
 * 仅在普通浏览器环境运行（Windows Tauri 客户端走应用内更新，不探测服务端页面版本）。
 */
export function startWebUpdateWatch(onUpdate: (info: WebVersionInfo) => void): () => void {
  if (typeof window === 'undefined' || typeof document === 'undefined') return () => {}
  if ('__TAURI_INTERNALS__' in window) return () => {}
  let stopped = false
  let notified = ''
  const check = async () => {
    if (stopped || document.visibilityState === 'hidden') return
    try {
      const info = await fetchWebVersion()
      const remote = String(info.build_id || info.version || '').trim()
      if (!remote || remote === BUILD_ID || remote === notified) return
      let dismissed = ''
      try { dismissed = sessionStorage.getItem(DISMISS_KEY) || '' } catch { /* 忽略 */ }
      if (dismissed === remote) return
      notified = remote
      onUpdate(info)
    } catch { /* 离线 / 旧服务端无 version.json：忽略 */ }
  }
  const onVisible = () => { if (document.visibilityState === 'visible') void check() }
  const timer = window.setInterval(() => void check(), CHECK_INTERVAL_MS)
  // 首屏/播放稳定后再探测一次，避免抢启动网络
  const initial = window.setTimeout(() => void check(), 12000)
  document.addEventListener('visibilitychange', onVisible)
  window.addEventListener('focus', onVisible)
  return () => {
    stopped = true
    window.clearInterval(timer)
    window.clearTimeout(initial)
    document.removeEventListener('visibilitychange', onVisible)
    window.removeEventListener('focus', onVisible)
  }
}

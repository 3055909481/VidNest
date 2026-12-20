// 服务端地址配置：Windows/Tauri 客户端默认连本机 8080，Docker 部署在别的机器时可改。
// 纯函数模块，便于 Node 直接单测（不依赖 window / import.meta）。
export const SERVER_URL_KEY = 'vidnest-server-url'
export const DEFAULT_TAURI_URL = 'http://127.0.0.1:8080'

/** 规范化：补 http://、去掉尾斜杠、拒绝非法输入 */
export function normalizeServerUrl(raw: string): string {
  const v = (raw || '').trim().replace(/\/+$/, '')
  if (!v) return ''
  if (/^[a-z][a-z0-9+.-]*:\/*$/i.test(v)) return '' // 只有协议、没有主机
  // 明确写了非 http(s) 协议的地址（ftp://、file:// 等）直接拒绝，避免被当成主机名
  if (/^[a-z][a-z0-9+.-]*:\/\//i.test(v) && !/^https?:\/\//i.test(v)) return ''
  const withScheme = /^https?:\/\//i.test(v) ? v : 'http://' + v
  try {
    const u = new URL(withScheme)
    if (u.protocol !== 'http:' && u.protocol !== 'https:') return ''
    return `${u.protocol}//${u.host}${u.pathname.replace(/\/+$/, '')}`
  } catch {
    return ''
  }
}

function storage(): Storage | null {
  try { return typeof localStorage === 'undefined' ? null : localStorage } catch { return null }
}

export function configuredServerUrl(): string {
  const s = storage()
  return s ? normalizeServerUrl(s.getItem(SERVER_URL_KEY) || '') : ''
}

export function saveServerUrl(raw: string): string {
  const s = storage()
  const v = normalizeServerUrl(raw)
  if (!s) return v
  if (v) s.setItem(SERVER_URL_KEY, v)
  else s.removeItem(SERVER_URL_KEY)
  return v
}

/** 优先级：用户配置 > 构建期 VITE_API_ORIGIN > Tauri 默认本机 > 同源（Web 由服务端内置托管） */
export function resolveApiOrigin(envOrigin: string, isTauri: boolean, configured: string): string {
  return configured || normalizeServerUrl(envOrigin) || (isTauri ? DEFAULT_TAURI_URL : '')
}

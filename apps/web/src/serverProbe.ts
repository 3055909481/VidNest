// 影视服务器地址探测与导入诊断（纯函数 + localStorage 持久化，方便在 UI 上直接展示/复制原因）
import type { MediaServer } from './config'

/** 与 storageCatalog.joinHostPort 等价（独立实现，便于 Node 环境直接跑单测） */
function joinHostPort(host: string, port: string | number, scheme: 'http' | 'https', path?: string): string {
  const h = (host || '').trim().replace(/^https?:\/\//i, '').replace(/\/+$/, '')
  const p = String(port || '').trim()
  const suffix = path ? '/' + path.replace(/^\/+|\/+$/g, '') : ''
  return `${scheme}://${h}${p ? ':' + p : ''}${suffix}`
}

export interface ServerCandidate {
  scheme: 'http' | 'https'
  port: number
  path: string
  url: string
  /** 优先尝试原配置，其余为常见部署变体 */
  primary: boolean
}

export interface DiagEntry {
  at: number
  level: 'info' | 'ok' | 'error'
  step: string
  detail: string
  ms?: number
}

export const DIAG_KEY = 'vidnest-server-diag'
const MAX_DIAG = 80

/** 清洗历史配置里可能残留的 "https://host:8920/emby" 之类的整串 host */
export function cleanHost(raw: string): string {
  let h = (raw || '').trim()
  h = h.replace(/^https?:\/\//i, '')
  h = h.split('/')[0]
  h = h.replace(/:\d+$/, '')
  return h.trim()
}

/**
 * 生成候选地址：原配置优先，随后按 Emby/Jellyfin/Plex 常见部署组合补齐。
 * 修复「旧版本把 https 站点存成 http:8096」这类历史配置，不用用户手动改端口。
 */
export function serverBaseCandidates(ms: MediaServer): ServerCandidate[] {
  const host = cleanHost(ms.host)
  if (!host) return []
  const path = (ms.path || '').replace(/^\/+|\/+$/g, '')
  const make = (scheme: 'http' | 'https', port: number, p = path): ServerCandidate => ({
    scheme, port, path: p,
    url: joinHostPort(host, port, scheme, p),
    primary: false,
  })
  const list: ServerCandidate[] = []
  const push = (c: ServerCandidate, primary = false) => {
    if (!list.some((x) => x.url === c.url)) list.push({ ...c, primary: primary || c.primary })
  }
  const origPort = Number(ms.port) || 0
  const origScheme: 'http' | 'https' = ms.scheme === 'https' ? 'https' : 'http'
  const isDomain = host.includes('.') && !/^\d{1,3}(\.\d{1,3}){3}$/.test(host) && !host.endsWith('.local') && host !== 'localhost'
  // 仅填裸域名且保持默认 http:8096 时，优先尝试 https:443（公网 Emby 反代最常见），减少探测等待
  if (isDomain && origScheme === 'http' && origPort === 8096 && !path) {
    push(make('https', 443), true)
    push(make(origScheme, origPort))
  } else if (origPort) {
    push(make(origScheme, origPort), true)
  }
  // 域名型站点最常见：https 默认 443；内网常见：http 8096 / https 8920
  push(make('https', 443))
  push(make('http', 8096))
  push(make('https', 8920))
  push(make('http', 80))
  if (ms.kind === 'plex') push(make('http', 32400))
  // 反代可能带子路径（如 /emby），也可能是根路径；两种都试
  if (path) {
    push(make(origScheme, origPort || 443, ''))
    push(make('https', 443, ''))
  } else if (ms.kind === 'emby' || ms.kind === 'other') {
    push(make('https', 443, 'emby'))
    push(make('http', 8096, 'emby'))
  }
  return list
}

export function candidateConfig(c: ServerCandidate): Partial<MediaServer> {
  return { scheme: c.scheme, port: c.port, path: c.path }
}

/** 是否为「服务器存在但拒绝/需要鉴权」，用于区分网络不通与配置错误 */
export function serviceReachable(status: number): boolean {
  return status > 0 && status < 500
}

export function readDiag(): DiagEntry[] {
  try {
    const raw = localStorage.getItem(DIAG_KEY)
    if (!raw) return []
    const v = JSON.parse(raw)
    return Array.isArray(v) ? v as DiagEntry[] : []
  } catch { return [] }
}

export function appendDiag(entries: DiagEntry[]): DiagEntry[] {
  const all = [...readDiag(), ...entries].slice(-MAX_DIAG)
  try { localStorage.setItem(DIAG_KEY, JSON.stringify(all)) } catch { /* 隐私模式下忽略 */ }
  return all
}

export function clearDiag(): void {
  try { localStorage.removeItem(DIAG_KEY) } catch { /* 忽略 */ }
}

/** 有界并发：多板块同时刷新，任一板块完成即可先上屏 */
export async function mapLimit<T, R>(
  items: T[], limit: number, fn: (item: T, index: number) => Promise<R>,
): Promise<R[]> {
  const out = new Array<R>(items.length)
  let cursor = 0
  const workers = Array.from({ length: Math.max(1, Math.min(limit, items.length)) }, async () => {
    for (;;) {
      const i = cursor++
      if (i >= items.length) return
      out[i] = await fn(items[i], i)
    }
  })
  await Promise.all(workers)
  return out
}

export interface SyncMeta { at: number; count: number; base: string }
export const SYNC_KEY = 'vidnest-server-sync'
/** 后台静默刷新的新鲜度窗口（6 小时）；启动时有缓存就直接显示，不再全量重扫 */
export const SYNC_TTL = 6 * 60 * 60 * 1000

export function readSyncMeta(): Record<string, SyncMeta> {
  try { return JSON.parse(localStorage.getItem(SYNC_KEY) || '{}') as Record<string, SyncMeta> }
  catch { return {} }
}

export function writeSyncMeta(id: string, meta: SyncMeta): void {
  try {
    const all = readSyncMeta()
    all[id] = meta
    localStorage.setItem(SYNC_KEY, JSON.stringify(all))
  } catch { /* 配额满时不影响导入 */ }
}

export function syncIsFresh(id: string, ttl = SYNC_TTL): boolean {
  const m = readSyncMeta()[id]
  return !!m && Date.now() - m.at < ttl
}

export function formatDiag(entries: DiagEntry[]): string {
  return entries.map((e) => {
    const t = new Date(e.at).toLocaleTimeString('zh-CN', { hour12: false })
    const cost = e.ms === undefined ? '' : ` (${e.ms}ms)`
    return `[${t}] ${e.level.toUpperCase()} ${e.step}: ${e.detail}${cost}`
  }).join('\n')
}

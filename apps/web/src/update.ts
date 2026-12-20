// 应用内检查更新：展示当前版本、查询 GitHub Release、打开发布页。
// 仓库为私有时 API 会返回 404，此时明确提示并让用户直接打开发布页。

export const APP_VERSION: string =
  ((import.meta as unknown as { env?: Record<string, string> }).env?.VITE_APP_VERSION as string | undefined) || 'dev'

export const REPO = '3055909481/VidNest'
export const RELEASES_URL = `https://github.com/${REPO}/releases`
export const RELEASES_API = `https://api.github.com/repos/${REPO}/releases/latest`

export interface ReleaseInfo {
  tag: string
  url: string
  name: string
  notes: string
  publishedAt: string
}

/** 语义化版本比较：忽略 v 前缀与预发布后缀差异，返回 -1 / 0 / 1 */
export function compareSemver(a: string, b: string): number {
  const parse = (v: string) => String(v || '').trim().replace(/^v/i, '').split(/[-+]/)[0]
    .split('.').map((x) => Number.parseInt(x, 10) || 0)
  const pa = parse(a), pb = parse(b)
  const len = Math.max(pa.length, pb.length)
  for (let i = 0; i < len; i++) {
    const x = pa[i] ?? 0, y = pb[i] ?? 0
    if (x !== y) return x > y ? 1 : -1
  }
  return 0
}

export function isNewerVersion(current: string, latest: string): boolean {
  // 开发版（无版本号）不提示升级
  if (!current || current === 'dev' || !/^v?\d/.test(current)) return false
  return compareSemver(latest, current) > 0
}

/** 查询最新 Release；超时/未找到都会抛出可直接展示的中文原因 */
export async function fetchLatestRelease(timeoutMs = 8000): Promise<ReleaseInfo> {
  const ctrl = new AbortController()
  const timer = setTimeout(() => ctrl.abort(), timeoutMs)
  try {
    const res = await fetch(RELEASES_API, {
      signal: ctrl.signal,
      headers: { Accept: 'application/vnd.github+json' },
    })
    if (res.status === 404) throw new Error('仓库为私有或尚未发布 Release，请直接打开发布页查看')
    if (!res.ok) throw new Error(`检查更新失败：HTTP ${res.status}`)
    const d = await res.json() as { tag_name?: string; html_url?: string; name?: string; body?: string; published_at?: string }
    if (!d.tag_name) throw new Error('发布数据不完整')
    return {
      tag: d.tag_name,
      url: d.html_url || RELEASES_URL,
      name: d.name || d.tag_name,
      notes: (d.body || '').slice(0, 1200),
      publishedAt: d.published_at || '',
    }
  } catch (e) {
    if (/AbortError/i.test(String(e))) throw new Error('检查更新超时，请检查网络或稍后重试')
    throw e
  } finally {
    clearTimeout(timer)
  }
}

/** 在系统浏览器打开外链：Windows 客户端走 Tauri 原生命令，Web 端新标签打开 */
export async function openExternal(url: string): Promise<boolean> {
  if (!/^https?:\/\//i.test(url)) return false
  const tauri = typeof window !== 'undefined'
    ? (window as unknown as { __TAURI_INTERNALS__?: { invoke?: (cmd: string, args?: Record<string, unknown>) => Promise<unknown> } }).__TAURI_INTERNALS__
    : undefined
  if (tauri?.invoke) {
    try { await tauri.invoke('open_url', { url }); return true } catch { /* 回落 window.open */ }
  }
  try {
    const w = window.open(url, '_blank', 'noopener,noreferrer')
    return !!w || true
  } catch { return false }
}

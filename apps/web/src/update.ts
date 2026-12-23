// 应用内检查更新：展示当前版本、查询 GitHub Release、打开发布页。
// 主仓库 3055909481/VidNest 已设为公开，客户端匿名即可读取其 releases/latest
// 与 Releases 页面（此前私有时期曾改用 VidNest-Releases 镜像仓库，现已不需要）。

export const APP_VERSION: string =
  ((import.meta as unknown as { env?: Record<string, string> }).env?.VITE_APP_VERSION as string | undefined) || 'dev'

export const REPO = '3055909481/VidNest'
export const RELEASES_URL = `https://github.com/${REPO}/releases`
export const RELEASES_API = `https://api.github.com/repos/${REPO}/releases/latest`
export const RELEASES_LIST_API = `https://api.github.com/repos/${REPO}/releases?per_page=5`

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

type GhRelease = {
  tag_name?: string; html_url?: string; name?: string; body?: string; published_at?: string
  draft?: boolean; prerelease?: boolean
}

function pickRelease(d: GhRelease): ReleaseInfo {
  if (!d || !d.tag_name) throw new Error('发布数据不完整')
  return {
    tag: d.tag_name,
    url: d.html_url || RELEASES_URL,
    name: d.name || d.tag_name,
    notes: (d.body || '').slice(0, 1200),
    publishedAt: d.published_at || '',
  }
}

/** 查询最新 Release；超时/未找到都会抛出可直接展示的中文原因 */
export async function fetchLatestRelease(timeoutMs = 8000): Promise<ReleaseInfo> {
  const ctrl = new AbortController()
  const timer = setTimeout(() => ctrl.abort(), timeoutMs)
  const get = (url: string) => fetch(url, { signal: ctrl.signal, headers: { Accept: 'application/vnd.github+json' } })
  try {
    const res = await get(RELEASES_API)
    if (res.ok) return pickRelease(await res.json() as GhRelease)
    // /releases/latest 只认被标记为 latest 的正式发布；404 时回退到列表取最新一个正式版
    if (res.status === 404) {
      const list = await get(RELEASES_LIST_API)
      if (list.ok) {
        const arr = await list.json() as GhRelease[]
        const first = (Array.isArray(arr) ? arr : []).find((x) => x && x.tag_name && !x.draft && !x.prerelease)
        if (first) return pickRelease(first)
      }
      throw new Error('尚未检测到可用版本，请直接打开发布页查看')
    }
    throw new Error(`检查更新失败：HTTP ${res.status}`)
  } catch (e) {
    if (/AbortError/i.test(String(e))) throw new Error('检查更新超时，请检查网络或稍后重试')
    if (/Failed to fetch|NetworkError|Load failed/i.test(String(e))) throw new Error('无法连接更新服务器，请检查网络')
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

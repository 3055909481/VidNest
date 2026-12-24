// 应用内检查更新：展示当前版本、查询 GitHub Release、打开发布页。
// 主仓库 3055909481/VidNest 已设为公开，客户端匿名即可读取其 releases/latest
// 与 Releases 页面（此前私有时期曾改用 VidNest-Releases 镜像仓库，现已不需要）。

const env = (import.meta as unknown as { env?: Record<string, string> }).env || {}
declare const __VN_BUILD_ID__: string | undefined
declare const __VN_VERSION__: string | undefined

export const APP_VERSION: string = env.VITE_APP_VERSION || (typeof __VN_VERSION__ !== 'undefined' ? __VN_VERSION__ : '') || 'dev'
export const BUILD_ID: string = (typeof __VN_BUILD_ID__ !== 'undefined' ? __VN_BUILD_ID__ : '') || APP_VERSION

export const REPO = '3055909481/VidNest'
export const RELEASES_URL = `https://github.com/${REPO}/releases`
export const RELEASES_API = `https://api.github.com/repos/${REPO}/releases/latest`
export const RELEASES_LIST_API = `https://api.github.com/repos/${REPO}/releases?per_page=5`

/** 统一更新清单：由 release 工作流生成并作为 Release 资产发布；releases/latest 会自动跳过 prerelease */
export const UPDATE_MANIFEST_URL =
  env.VITE_UPDATE_MANIFEST_URL || `https://github.com/${REPO}/releases/latest/download/update-manifest.json`
/** 可选镜像（CDN）清单地址：逗号分隔的构建期变量，主源失败时依次回退 */
export const UPDATE_MANIFEST_MIRRORS: string[] = (env.VITE_UPDATE_MANIFEST_MIRROR || '')
  .split(',').map((x) => x.trim()).filter((x) => /^https:\/\//i.test(x))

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

// ---------------- Windows 应用内更新（Tauri updater：minisign 验签 + NSIS 被动安装） ----------------

export interface DesktopUpdate {
  version: string
  currentVersion: string
  notes: string
  date?: string
}

export interface UpdateProgress {
  phase: 'started' | 'downloading' | 'installing' | 'finished'
  downloaded: number
  total: number
  percent: number
}

interface UpdaterHandle {
  version: string
  currentVersion?: string
  body?: string
  date?: string
  downloadAndInstall: (cb?: (event: unknown) => void) => Promise<void>
}
let desktopHandle: UpdaterHandle | null = null

/** 运行时是否为 Tauri 桌面客户端（浏览器返回 false） */
export function isDesktopApp(): boolean {
  return typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window
}

/** 当前版本是否适合检查更新：开发版 / 占位版本 0.1.0 不提示，避免开发构建被正式版覆盖 */
function canCheckDesktop(): boolean {
  if (!isDesktopApp()) return false
  if (!APP_VERSION || APP_VERSION === 'dev' || APP_VERSION === '0.1.0') return false
  return /^v?\d/.test(APP_VERSION)
}

/**
 * 检查 Windows 应用内更新（Tauri updater，读取 latest.json + minisign 验签）。
 * 无更新返回 null；网络/清单异常抛出中文错误。返回的句柄由 installDesktopUpdate 使用。
 */
export async function checkDesktopUpdate(): Promise<DesktopUpdate | null> {
  if (!canCheckDesktop()) return null
  try {
    const mod = await import('@tauri-apps/plugin-updater')
    const update = (await mod.check({ timeout: 15000 })) as UpdaterHandle | null
    if (!update) { desktopHandle = null; return null }
    desktopHandle = update
    return {
      version: String(update.version || ''),
      currentVersion: String(update.currentVersion || APP_VERSION),
      notes: String(update.body || ''),
      date: update.date ? String(update.date) : undefined,
    }
  } catch (e) {
    desktopHandle = null
    const msg = String(e)
    if (/release|no update|404|not found|valid release json/i.test(msg)) {
      throw new Error('暂时没有可用的更新包（发布尚未生成签名更新，或当前网络无法访问更新地址）')
    }
    if (/timeout|timed out|error sending request|dns|connect/i.test(msg)) {
      throw new Error('检查更新失败：无法连接更新服务器，请检查网络')
    }
    throw new Error(`检查更新失败：${msg.replace(/^Error:\s*/i, '').slice(0, 140)}`)
  }
}

/** 下载并安装已检查到的 Windows 更新：Tauri 验签 → 下载 → NSIS 被动安装（完成后自动退出并由安装钩子重启） */
export async function installDesktopUpdate(onProgress?: (p: UpdateProgress) => void): Promise<void> {
  const update = desktopHandle
  if (!update) throw new Error('请先检查更新')
  let total = 0
  let downloaded = 0
  try {
    await update.downloadAndInstall((event) => {
      const ev = event as { event?: string; data?: { contentLength?: number; chunkLength?: number } }
      if (ev?.event === 'Started') {
        total = Number(ev.data?.contentLength || 0)
        onProgress?.({ phase: 'started', downloaded: 0, total, percent: 0 })
      } else if (ev?.event === 'Progress') {
        downloaded += Number(ev.data?.chunkLength || 0)
        onProgress?.({
          phase: 'downloading', downloaded, total,
          percent: total > 0 ? Math.min(100, Math.round((downloaded / total) * 100)) : 0,
        })
      } else if (ev?.event === 'Finished') {
        onProgress?.({ phase: 'installing', downloaded, total, percent: 100 })
      }
    })
    onProgress?.({ phase: 'finished', downloaded, total, percent: 100 })
    desktopHandle = null
  } catch (e) {
    const msg = String(e).replace(/^Error:\s*/i, '')
    throw new Error(`安装更新失败：${msg.slice(0, 140)}`)
  }
}

// ---------------- 统一更新清单（多端：Windows / Android / TV / Web / Docker） ----------------

export interface UpdateAsset {
  /** nsis / apk / 等 */
  kind?: string
  url?: string
  /** 备用下载地址（例如 CDN 失败回退 GitHub 直链） */
  mirrors?: string[]
  size?: number
  sha256?: string
  signature?: string
  /** Windows：Tauri updater 使用的更新包 / 签名 / 镜像（与手动安装包可不同） */
  updater_url?: string
  updater_mirrors?: string[]
  updater_sha256?: string
  package?: string
  version_code?: number
  signer_sha256?: string
  build_id?: string
  image?: string
  tag?: string
  digest?: string
}

export interface UpdateManifest {
  schema: number
  tag: string
  version: string
  channel?: string
  notes?: string
  notes_url?: string
  published_at?: string
  min_supported_version?: string
  partial?: boolean
  rollout?: { percent?: number; salt?: string }
  platforms: Record<string, UpdateAsset>
}

/** 解析并校验清单（纯函数，便于单测）：缺 tag / version / platforms 抛中文错误 */
export function parseUpdateManifest(raw: unknown): UpdateManifest {
  if (!raw || typeof raw !== 'object') throw new Error('更新清单格式无效')
  const d = raw as Partial<UpdateManifest>
  if (typeof d.tag !== 'string' || !d.tag.trim()) throw new Error('更新清单缺少版本标签')
  if (typeof d.version !== 'string' || !d.version.trim()) throw new Error('更新清单缺少版本号')
  if (!d.platforms || typeof d.platforms !== 'object' || Array.isArray(d.platforms)) throw new Error('更新清单缺少平台信息')
  return {
    schema: typeof d.schema === 'number' ? d.schema : 1,
    tag: d.tag.trim(),
    version: d.version.trim(),
    channel: typeof d.channel === 'string' ? d.channel : 'stable',
    notes: typeof d.notes === 'string' ? d.notes : '',
    notes_url: typeof d.notes_url === 'string' ? d.notes_url : '',
    published_at: typeof d.published_at === 'string' ? d.published_at : '',
    min_supported_version: typeof d.min_supported_version === 'string' ? d.min_supported_version : '',
    partial: d.partial === true,
    rollout: d.rollout && typeof d.rollout === 'object' ? d.rollout : undefined,
    platforms: d.platforms as Record<string, UpdateAsset>,
  }
}

/** 当前清单适用平台键：Windows 客户端取 windows-x86_64；普通浏览器取 web */
export function currentPlatformKey(): string {
  const tauri = typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window
  return tauri ? 'windows-x86_64' : 'web'
}

/** 是否为强制更新（当前版本低于清单最低支持版本） */
export function isMandatoryUpdate(m: UpdateManifest, current = APP_VERSION): boolean {
  return !!m.min_supported_version && isNewerVersion(current, m.min_supported_version)
}

/** 拉取统一更新清单：按主源 → 镜像顺序回退；非 2xx / 超时给出中文原因 */
export async function fetchUpdateManifest(timeoutMs = 8000, endpoints: string[] = [UPDATE_MANIFEST_URL, ...UPDATE_MANIFEST_MIRRORS]): Promise<UpdateManifest> {
  let lastErr: unknown = null
  for (const url of endpoints) {
    if (!/^https?:\/\//i.test(url)) continue
    const ctrl = new AbortController()
    const timer = setTimeout(() => ctrl.abort(), timeoutMs)
    try {
      const res = await fetch(url, { signal: ctrl.signal, cache: 'no-store', headers: { Accept: 'application/json' } })
      if (!res.ok) { lastErr = new Error(`HTTP ${res.status}`); continue }
      return parseUpdateManifest(await res.json())
    } catch (e) {
      lastErr = e
    } finally {
      clearTimeout(timer)
    }
  }
  const msg = String(lastErr || '')
  if (/AbortError/i.test(msg)) throw new Error('检查更新超时，请检查网络或稍后重试')
  if (/Failed to fetch|NetworkError|Load failed|HTTP 404/i.test(msg)) throw new Error('暂时无法获取更新信息，请检查网络或稍后重试')
  throw new Error(lastErr instanceof Error ? lastErr.message : '检查更新失败')
}

/** 资产候选下载顺序：优先清单地址，失败依次尝试 mirrors（CDN ↔ GitHub 回退） */
export function assetDownloadUrls(asset: UpdateAsset): string[] {
  const all = [asset.url || '', ...(asset.mirrors || [])].map((x) => x.trim()).filter((x) => /^https?:\/\//i.test(x))
  return [...new Set(all)]
}

export interface WebVersionInfo { version?: string; build_id?: string; built_at?: string }

/** 读取当前部署的 Web 构建版本（同源 /version.json，禁止缓存） */
export async function fetchWebVersion(timeoutMs = 6000): Promise<WebVersionInfo> {
  const ctrl = new AbortController()
  const timer = setTimeout(() => ctrl.abort(), timeoutMs)
  try {
    const res = await fetch('/version.json', { signal: ctrl.signal, cache: 'no-store' })
    if (!res.ok) throw new Error(`HTTP ${res.status}`)
    const j = await res.json() as WebVersionInfo
    return j && typeof j === 'object' ? j : {}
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

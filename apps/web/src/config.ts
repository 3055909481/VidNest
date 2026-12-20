// 客户端配置层：本地优先 + 登录后的跨设备配置同步（服务端只做认证与配置同步）
import { api, deviceId, hasToken } from './api'
import { CLOUD_PROVIDERS } from './storageCatalog'

export type SourceKind = 'local' | 'webdav' | 'alist' | 'smb' | 'emby' | 'jellyfin' | 'cloud'

export interface FileSource {
  id: string
  name: string
  kind: SourceKind
  enabled: boolean
  sync_enabled: boolean
  folders: string[]
  config: Record<string, string | number | boolean>
  createdAt: number
}

export interface MediaServer {
  id: string
  name: string
  kind: 'emby' | 'jellyfin' | 'plex' | 'fnos' | 'ugnas' | 'zspace' | 'kinoflow' | 'custom' | 'other'
  host: string
  port: number
  scheme: 'http' | 'https'
  username?: string
  password?: string
  /** API 密钥 / X-Plex-Token：免账号密码登录，Plex 必填 */
  token?: string
  auth_mode?: 'password' | 'token'
  path?: string
  sync_enabled: boolean
  /** 是否在首页媒体库展示该服务器导入的影片（对应 VidHub 的「选择/停用服务器」） */
  enabled?: boolean
  privacy?: boolean
  lines?: string[]
  currentLine?: string
  addedAt: number
  /** 「自定义适配器」类型的接口映射（P2）；与其他字段一样随账号同步 */
  adapter?: import('./customAdapter').CustomAdapterSpec
}

export interface MediaChapter { start: number; name: string }
export interface SubtitleTrack {
  index: number
  label: string
  lang?: string
  external?: boolean
}

export interface LibraryItem {
  id: string
  sourceId: string
  path: string
  name: string
  size: number
  kind: 'movie' | 'episode' | 'other'
  title: string
  year?: number
  season?: number
  episode?: number
  showId?: string
  tmdbId?: number
  poster?: string
  backdrop?: string
  overview?: string
  rating?: number
  genres?: string[]
  cast?: string[]
  addedAt: number
  /** 影视服务器提供的章节（秒）与外挂字幕轨 */
  chapters?: MediaChapter[]
  subtitles?: SubtitleTrack[]
  mediaSourceId?: string
}

export interface SectionPref {
  id: string
  label: string
  visible: boolean
  order: number
}

export interface Preferences {
  tmdbApiKey: string
  sections: SectionPref[]
  theme: 'auto' | 'light' | 'dark'
  autoSkipIntro: boolean
  rate: number
  backgroundStyle: 'landscape' | 'portrait'
  /** 通用 / 播放设置（可选字段，旧配置自动回落默认值） */
  showHero?: boolean
  hideSpoiler?: boolean
  showRatingBadge?: boolean
  showMoreRatings?: boolean
  seekSeconds?: number
}

export const DEFAULT_SECTIONS: SectionPref[] = [
  { id: 'recent', label: '最近添加', visible: true, order: 0 },
  { id: 'movies', label: '电影', visible: true, order: 1 },
  { id: 'shows', label: '电视剧', visible: true, order: 2 },
  { id: 'unwatched', label: '未观看', visible: true, order: 3 },
  { id: 'animation', label: '动画', visible: false, order: 4 },
  { id: 'documentary', label: '纪录片', visible: false, order: 5 },
  { id: 'variety', label: '综艺', visible: false, order: 6 },
]

export const DEFAULT_PREFERENCES: Preferences = {
  tmdbApiKey: '',
  sections: DEFAULT_SECTIONS,
  theme: 'dark',
  autoSkipIntro: true,
  rate: 1,
  backgroundStyle: 'landscape',
}

export interface ClientConfig {
  file_sources: FileSource[]
  media_servers: MediaServer[]
  library_index: LibraryItem[]
  preferences: Preferences
  playback: Record<string, { positionMs: number; durationMs: number; played: boolean; favorite: boolean }>
  versions: Record<string, number>
}

const STORAGE_KEY = 'vidnest-client-config'

export function emptyConfig(): ClientConfig {
  return {
    file_sources: [], media_servers: [], library_index: [],
    preferences: { ...DEFAULT_PREFERENCES, sections: DEFAULT_SECTIONS.map((s) => ({ ...s })) },
    playback: {}, versions: {},
  }
}

export function loadConfig(): ClientConfig {
  try {
    const raw = localStorage.getItem(STORAGE_KEY)
    if (!raw) return emptyConfig()
    const parsed = JSON.parse(raw) as Partial<ClientConfig>
    const base = emptyConfig()
    return {
      file_sources: parsed.file_sources ?? base.file_sources,
      media_servers: parsed.media_servers ?? base.media_servers,
      library_index: parsed.library_index ?? base.library_index,
      preferences: { ...base.preferences, ...parsed.preferences },
      playback: parsed.playback ?? base.playback,
      versions: parsed.versions ?? base.versions,
    }
  } catch {
    return emptyConfig()
  }
}

export interface SaveResult { ok: boolean; truncated: boolean; bytes: number; reason?: string }

/** 大型媒体库（含海报/简介）很容易撑爆 WebView 的 localStorage 配额 */
const MAX_INDEX_ITEMS = 4000
const MAX_OVERVIEW = 320

export function compactIndex(items: LibraryItem[]): LibraryItem[] {
  return items.slice(0, MAX_INDEX_ITEMS).map((x) => ({
    ...x,
    overview: (x.overview || '').slice(0, MAX_OVERVIEW) || undefined,
    cast: undefined,
    genres: undefined,
  }))
}

/** 存储用量（用于设置页诊断；按 UTF-16 估算） */
export function storageStats(): { total: number; items: { key: string; bytes: number }[] } {
  const items: { key: string; bytes: number }[] = []
  try {
    for (let i = 0; i < localStorage.length; i++) {
      const key = localStorage.key(i)
      if (!key) continue
      items.push({ key, bytes: (localStorage.getItem(key) || '').length * 2 + key.length * 2 })
    }
  } catch { /* 隐私模式 */ }
  items.sort((a, b) => b.bytes - a.bytes)
  return { total: items.reduce((n, x) => n + x.bytes, 0), items }
}

/**
 * 分级降级写入：原始 → 裁剪索引 → 更激进裁剪 → 只留源/偏好。
 * 绝不抛错：写不进去也要让内存态的媒体库正常可用（配额满不是功能失败）。
 */
export function saveConfig(cfg: ClientConfig): SaveResult {
  const light = compactIndex(cfg.library_index)
  const variants: ClientConfig[] = [
    cfg,
    { ...cfg, library_index: light },
    { ...cfg, library_index: light.slice(0, 800) },
    { ...cfg, library_index: [] },
  ]
  let reason = ''
  for (let i = 0; i < variants.length; i++) {
    try {
      const raw = JSON.stringify(variants[i])
      localStorage.setItem(STORAGE_KEY, raw)
      if (i > 0) {
        try {
          window.dispatchEvent(new CustomEvent('vidnest:storage-trim', {
            detail: { reason: reason || '本地存储空间不足，已自动精简媒体库缓存', level: i },
          }))
        } catch { /* 忽略 */ }
      }
      return { ok: true, truncated: i > 0, bytes: raw.length * 2 }
    } catch (e) { reason = String(e) }
  }
  return { ok: false, truncated: true, bytes: 0, reason }
}

/** 清理可重建的缓存（媒体库索引、诊断日志、搜索历史），保留源/服务器/偏好/播放进度 */
export function clearLocalCache(): void {
  try {
    const raw = localStorage.getItem(STORAGE_KEY)
    if (raw) {
      const cfg = JSON.parse(raw) as ClientConfig
      localStorage.setItem(STORAGE_KEY, JSON.stringify({ ...cfg, library_index: [] }))
    }
  } catch { /* 忽略 */ }
  for (const k of ['vidnest-server-diag', 'vidnest-search-history']) {
    try { localStorage.removeItem(k) } catch { /* 忽略 */ }
  }
}

// 同步开关：不同步的源/服务器只留在本机，不进入云端配置
export function syncPayload(cfg: ClientConfig, key: string): Record<string, unknown> {
  switch (key) {
    case 'file_sources':
      return { items: cfg.file_sources.filter((s) => s.sync_enabled) }
    case 'media_servers':
      // 自托管服务端按用户隔离；同步开关开启时凭据一并同步，其他设备才能直连同一服务器
      return { items: cfg.media_servers.filter((s) => s.sync_enabled) }
    case 'library_index':
      return { items: compactIndex(cfg.library_index) }
    case 'preferences':
      return { ...cfg.preferences }
    case 'playback':
      return { items: cfg.playback }
    default:
      return {}
  }
}

// 云端配置覆盖本地（同账号其他设备），保留本地私有项
export async function pullConfig(): Promise<ClientConfig> {
  const cfg = loadConfig()
  if (!hasToken()) return cfg
  try {
    const res = await api.configs()
    for (const row of res.items) {
      const items = row.payload?.items as unknown[] | undefined
      switch (row.key) {
        case 'file_sources': {
          const remote = (items ?? []) as FileSource[]
          cfg.file_sources = [...cfg.file_sources.filter((s) => !s.sync_enabled), ...remote]
          break
        }
        case 'media_servers': {
          const remote = (items ?? []) as MediaServer[]
          cfg.media_servers = [...cfg.media_servers.filter((s) => !s.sync_enabled), ...remote]
          break
        }
        case 'library_index': {
          // 本地优先：云端为空（或旧账号无索引）时不能清掉本机已导入的影片
          const merged = new Map<string, LibraryItem>()
          for (const x of cfg.library_index) merged.set(x.id, x)
          for (const x of (items ?? []) as LibraryItem[]) merged.set(x.id, x)
          cfg.library_index = [...merged.values()]
          break
        }
        case 'preferences':
          cfg.preferences = { ...cfg.preferences, ...(row.payload as Partial<Preferences>) }
          break
        case 'playback':
          cfg.playback = (row.payload?.items ?? cfg.playback) as ClientConfig['playback']
          break
      }
      cfg.versions[row.key] = row.version
    }
    saveConfig(cfg)
  } catch { /* 离线时保留本地配置 */ }
  return cfg
}

// 本地变更后推送到云端（乐观锁；冲突时拉取最新并重试一次）
export async function pushConfig(key: string, source?: ClientConfig): Promise<void> {
  if (!hasToken()) return
  // 落盘被降级/失败时仍以内存中的完整配置为准，避免把裁剪后的旧数据推到云端
  const cfg = source ?? loadConfig()
  const version = cfg.versions[key] ?? 0
  try {
    const row = await api.putConfig(key, {
      payload: syncPayload(cfg, key), version, sync_enabled: true, device_id: deviceId(),
    })
    cfg.versions[key] = row.version
    saveConfig(cfg)
  } catch (e) {
    if (String(e).includes('409')) {
      await pullConfig()
      const fresh = loadConfig()
      try {
        const row = await api.putConfig(key, {
          payload: syncPayload(fresh, key), version: fresh.versions[key] ?? 0,
          sync_enabled: true, device_id: deviceId(),
        })
        fresh.versions[key] = row.version
        saveConfig(fresh)
      } catch { /* 放弃，下次变更再同步 */ }
    }
  }
}

export function sourceLabel(s: FileSource): string {
  const labels: Record<SourceKind, string> = {
    local: '本地目录', webdav: 'WebDAV / AList', alist: 'AList 网盘', smb: 'SMB / NAS',
    emby: 'Emby', jellyfin: 'Jellyfin', cloud: '网盘直连',
  }
  if (s.kind === 'cloud') {
    const p = CLOUD_PROVIDERS.find((x) => x.value === String(s.config?.provider || ''))
    return p ? `网盘直连 · ${p.label}` : '网盘直连'
  }
  return labels[s.kind] ?? s.kind
}

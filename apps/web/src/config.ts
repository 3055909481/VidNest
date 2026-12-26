// 客户端配置层：本地优先 + 登录后的跨设备配置同步（服务端只做认证与配置同步）
import { api, deviceId, hasToken } from './api.ts'
import { CLOUD_PROVIDERS } from './storageCatalog.ts'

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
  /** 服务器最近一次返回的真实名称（Emby ServerName / Plex friendlyName，可含 emoji / 特殊字符）；用于自动名与旧缓存名更新 */
  serverName?: string
  /** 自定义服务器图标地址（Emby 图标库 / 自定义 URL；空则使用默认品牌图标） */
  icon?: string
  kind: 'emby' | 'jellyfin' | 'plex' | 'fnos' | 'ugnas' | 'zspace' | 'kinoflow' | 'custom' | 'other'
  host: string
  port: number
  scheme: 'http' | 'https'
  username?: string
  password?: string
  /** API 密钥 / X-Plex-Token：免账号密码登录，Plex 必填 */
  token?: string
  /** Emby/Jellyfin 登录后返回的用户 ID，用于 /Users/{userId}/Views 与 /Users/{userId}/Items */
  userId?: string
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

export interface CastMember {
  id?: string
  name: string
  role?: string
  image?: string
}

export interface MediaInfo {
  width?: number
  height?: number
  resolution?: string
  videoCodec?: string
  videoRange?: string
  bitDepth?: number
  audioCodec?: string
  audioChannels?: string
  bitrate?: number
  container?: string
  durationMs?: number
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
  /** 剧集归属剧名（剧集 item.title 有的来源存剧集名、有的存集名，统一用该字段对齐） */
  seriesTitle?: string
  /** 单集标题（如「脑子有病」）与单集 16:9 缩略图 */
  episodeTitle?: string
  thumb?: string
  showId?: string
  tmdbId?: number
  poster?: string
  backdrop?: string
  overview?: string
  rating?: number
  genres?: string[]
  /** 所属媒体库（Emby/Jellyfin 视图 / Plex 分区）名称与顺序，用于首页分类行（一库一行） */
  libraryName?: string
  libraryOrder?: number
  /** 服务器标签（Emby Tags / Plex Label），多库不足时作为分类行补充 */
  tags?: string[]
  cast?: string[]
  castMembers?: CastMember[]
  mediaInfo?: MediaInfo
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
  theme: 'auto' | 'light' | 'dark' | 'cuvee'
  autoSkipIntro: boolean
  rate: number
  backgroundStyle: 'auto' | 'landscape' | 'portrait'
  /** 通用 / 播放设置（可选字段，旧配置自动回落默认值） */
  showHero?: boolean
  hideSpoiler?: boolean
  showRatingBadge?: boolean
  showMoreRatings?: boolean
  seekSeconds?: number
  /** 播放内核偏好：auto 在 Windows 优先 mpv；html5 强制浏览器内核 */
  playerEngine?: 'auto' | 'html5'
  /** 首页来源过滤：''/未设置=全部来源，'files'=文件源，'server:<id>'=指定影视服务器（不改写服务器 enabled 开关） */
  sourceFilter?: string
  /** 左右镜像布局：导航/动作靠右、时钟品牌靠左 */
  mirrorLayout?: boolean
  /** 影视服务器页开关：详细/简洁卡片模式（默认详细）、隐藏观看时间、隐藏隐私服务器 */
  srvViewDetail?: boolean
  srvHideWatchTime?: boolean
  srvHidePrivacy?: boolean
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
  backgroundStyle: 'auto',
  mirrorLayout: false,
}

/** 封面图是否为横版（16:9）：跟随主题时 Cuvee 默认横版、经典默认竖版；显式选择横/竖版则以选择为准 */export function isLandscapePoster(theme: Preferences['theme'], style?: Preferences['backgroundStyle']): boolean {
  if (style === 'portrait') return false
  if (style === 'landscape') return true
  return theme === 'cuvee'
}

export interface ClientConfig {
  file_sources: FileSource[]
  media_servers: MediaServer[]
  library_index: LibraryItem[]
  preferences: Preferences
  playback: Record<string, { positionMs: number; durationMs: number; played: boolean; favorite: boolean; updatedAt?: number }>
  versions: Record<string, number>
}

const STORAGE_KEY = 'vidnest-client-config'
/** 媒体库缓存结构版本：升级后旧缓存缺 libraryName / backdrop / mediaInfo 时自动后台重读一次（成功才记版本） */
export const LIB_META_SCHEMA = 4
export const META_SCHEMA_KEY = 'vidnest-meta-schema'
/**
 * 媒体库索引分片存储：主配置保持小巧（源 / 服务器 / 偏好 / 进度），
 * 索引按片写入独立的 localStorage 键，避免整库序列化一次撑爆 WebView 的配额。
 */
const LIBRARY_PREFIX = 'vidnest-library-'
/** 单个分片的目标大小（字符数）；单片写失败不会连带影响其他分片与主配置 */
const CHUNK_CHARS = 60_000

export function emptyConfig(): ClientConfig {
  return {
    file_sources: [], media_servers: [], library_index: [],
    preferences: { ...DEFAULT_PREFERENCES, sections: DEFAULT_SECTIONS.map((s) => ({ ...s })) },
    playback: {}, versions: {},
  }
}

function libraryChunkKeys(): string[] {
  const keys: string[] = []
  try {
    for (let i = 0; i < localStorage.length; i++) {
      const k = localStorage.key(i)
      if (k && k.startsWith(LIBRARY_PREFIX)) keys.push(k)
    }
  } catch { /* 隐私模式 */ }
  return keys.sort((a, b) => Number(a.slice(LIBRARY_PREFIX.length)) - Number(b.slice(LIBRARY_PREFIX.length)))
}

function readLibraryChunks(): LibraryItem[] {
  const out: LibraryItem[] = []
  for (const k of libraryChunkKeys()) {
    try {
      const arr = JSON.parse(localStorage.getItem(k) || '[]') as LibraryItem[]
      if (Array.isArray(arr)) out.push(...arr)
    } catch { /* 跳过损坏分片 */ }
  }
  return out
}

function removeLibraryChunks(): void {
  try {
    for (const k of libraryChunkKeys()) localStorage.removeItem(k)
  } catch { /* 忽略 */ }
}

export function loadConfig(): ClientConfig {
  try {
    const raw = localStorage.getItem(STORAGE_KEY)
    if (!raw) {
      const chunks = readLibraryChunks()
      if (!chunks.length) return emptyConfig()
      return { ...emptyConfig(), library_index: chunks }
    }
    const parsed = JSON.parse(raw) as Partial<ClientConfig>
    const base = emptyConfig()
    const chunked = readLibraryChunks()
    return {
      file_sources: parsed.file_sources ?? base.file_sources,
      media_servers: parsed.media_servers ?? base.media_servers,
      // 新格式走分片；没有分片时兼容旧版本内嵌在主配置里的索引
      library_index: chunked.length ? chunked : (parsed.library_index ?? base.library_index),
      preferences: { ...base.preferences, ...parsed.preferences },
      playback: parsed.playback ?? base.playback,
      versions: parsed.versions ?? base.versions,
    }
  } catch {
    return emptyConfig()
  }
}

export interface SaveResult { ok: boolean; truncated: boolean; bytes: number; reason?: string; libraryStored?: number; libraryTotal?: number }

/** 大型媒体库（含海报/简介）很容易撑爆 WebView 的 localStorage 配额 */
const MAX_INDEX_ITEMS = 4000
const MAX_OVERVIEW = 320

export function compactIndex(items: LibraryItem[]): LibraryItem[] {
  // 仅裁剪体积大的简介与演员表；genres / tags / libraryName / backdrop 是首页分类与轮播的关键字段，必须保留
  return items.slice(0, MAX_INDEX_ITEMS).map((x) => ({
    ...x,
    overview: (x.overview || '').slice(0, MAX_OVERVIEW) || undefined,
    cast: undefined,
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

function chunkJson(items: LibraryItem[]): string[] {
  const chunks: string[] = []
  let cur: LibraryItem[] = []
  let curLen = 2
  for (const x of items) {
    const len = JSON.stringify(x).length + 1
    if (cur.length && curLen + len > CHUNK_CHARS) {
      chunks.push(JSON.stringify(cur))
      cur = []
      curLen = 2
    }
    cur.push(x)
    curLen += len
  }
  if (cur.length) chunks.push(JSON.stringify(cur))
  return chunks
}

interface LibraryWrite { ok: boolean; stored: number; bytes: number; trimmed: boolean; reason: string }

/** localStorage 首屏快照用瘦身版：不含字幕轨与章节大数组（这些由 IndexedDB 全量缓存与在线拉取提供），避免分片 JSON 过大 */
function snapshotCompactIndex(items: LibraryItem[]): LibraryItem[] {
  return items.slice(0, MAX_INDEX_ITEMS).map((x) => ({
    ...x,
    overview: (x.overview || '').slice(0, 200) || undefined,
    cast: undefined,
    subtitles: undefined,
    chapters: undefined,
  }))
}

/** 分片写入媒体库索引；配额不足时逐级减半重试，绝不抛错 */
function writeLibrary(items: LibraryItem[]): LibraryWrite {
  const light = snapshotCompactIndex(items)
  let keep = light.length
  let reason = ''
  for (let attempt = 0; attempt < 7; attempt++) {
    const chunks = chunkJson(light.slice(0, keep))
    removeLibraryChunks()
    if (!chunks.length) {
      return { ok: true, stored: 0, bytes: 0, trimmed: items.length > 0, reason }
    }
    try {
      let bytes = 0
      for (let i = 0; i < chunks.length; i++) {
        localStorage.setItem(LIBRARY_PREFIX + i, chunks[i])
        bytes += chunks[i].length * 2
      }
      return { ok: true, stored: keep, bytes, trimmed: keep < items.length, reason }
    } catch (e) {
      reason = String(e)
      removeLibraryChunks()
      keep = keep > 1 ? Math.floor(keep / 2) : 0
    }
  }
  return { ok: false, stored: 0, bytes: 0, trimmed: true, reason }
}

function emitTrim(level: number, message: string, raw: string): void {
  try {
    window.dispatchEvent(new CustomEvent('vidnest:storage-trim', { detail: { level, message, raw } }))
  } catch { /* 非浏览器环境或隐私模式 */ }
}

/**
 * 分级降级写入：主配置（不含媒体库）→ 再丢播放进度。
 * 媒体库走独立分片，配额不足时自动减半重试。绝不抛错：
 * 写不进去也要让内存态的媒体库正常可用（配额满不是功能失败）。
 * 提示事件只带友好中文文案，原始异常放 raw 字段供诊断，不直接弹给用户。
 */
export function saveConfig(cfg: ClientConfig, dirtyKeys?: string[]): SaveResult {
  const total = cfg.library_index.length
  const libraryDirty = !dirtyKeys || dirtyKeys.includes('library_index')
  const fullCache = idbCacheAvailable()
  if (libraryDirty) {
    scheduleLibraryCache(cfg.library_index)
  }
  // 旧版本主配置内嵌了完整索引，会挤占配额；先只清掉主键里的索引释放空间（保留源/服务器/偏好）
  try {
    const raw = localStorage.getItem(STORAGE_KEY)
    if (raw && raw.length > 200_000) {
      const cur = JSON.parse(raw) as Partial<ClientConfig>
      if (Array.isArray(cur.library_index) && cur.library_index.length) {
        localStorage.setItem(STORAGE_KEY, JSON.stringify({ ...cur, library_index: [] }))
      }
    }
  } catch { /* 释放失败则交给后面的分级写入兜底 */ }
  // 仅当媒体库本身变更时才更新分片；播放进度/偏好等高频更新跳过整库序列化与重写
  const lib = !libraryDirty
    ? { ok: true, stored: total, bytes: 0, trimmed: false, reason: '' }
    : fullCache
      ? scheduleLocalSnapshot(cfg.library_index)
      : writeLibrary(cfg.library_index)
  const base: ClientConfig = { ...cfg, library_index: [] }
  const variants: ClientConfig[] = [base, { ...base, playback: {} }]
  let reason = lib.reason
  for (let i = 0; i < variants.length; i++) {
    try {
      const raw = JSON.stringify(variants[i])
      localStorage.setItem(STORAGE_KEY, raw)
      const truncated = !lib.ok || lib.trimmed || i > 0
      // 有 IndexedDB 全量缓存时，localStorage 分片只是首屏快照，精简不影响数据完整性，不再打扰用户
      if (truncated && !fullCache) {
        emitTrim(1 + i, '媒体库较大，本地缓存已自动精简（不影响观看，可随时重新读取）', lib.reason || reason)
      }
      return {
        ok: true, truncated, bytes: raw.length * 2 + lib.bytes,
        reason: lib.ok ? undefined : lib.reason,
        libraryStored: lib.stored, libraryTotal: total,
      }
    } catch (e) { reason = String(e) }
  }
  return { ok: false, truncated: true, bytes: 0, reason, libraryStored: lib.stored, libraryTotal: total }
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
  removeLibraryChunks()
  for (const k of ['vidnest-server-diag', 'vidnest-search-history', META_SCHEMA_KEY]) {
    try { localStorage.removeItem(k) } catch { /* 忽略 */ }
  }
  void clearLibraryCache()
}

// ============================================================================
// IndexedDB 完整媒体库缓存：突破 localStorage 5MB / 4000 条上限，所有条目完整保存
// （含 genres / tags / libraryName / backdrop），启动时在首屏渲染前读回，避免只显示少量分类。
// 不支持 IndexedDB 的环境（单元测试 / 极旧 WebView）自动退回 localStorage 分片。
// ============================================================================
const CACHE_DB = 'vidnest-cache'
const CACHE_STORE = 'kv'
const CACHE_LIB_KEY = 'library'

export function idbCacheAvailable(): boolean {
  return typeof indexedDB !== 'undefined'
}

let cacheDbPromise: Promise<IDBDatabase | null> | null = null
function openCacheDb(): Promise<IDBDatabase | null> {
  if (!idbCacheAvailable()) return Promise.resolve(null)
  if (cacheDbPromise) return cacheDbPromise
  cacheDbPromise = new Promise<IDBDatabase | null>((resolve) => {
    let settled = false
    const done = (db: IDBDatabase | null) => { if (!settled) { settled = true; resolve(db) } }
    try {
      const req = indexedDB.open(CACHE_DB, 1)
      req.onupgradeneeded = () => {
        try { if (!req.result.objectStoreNames.contains(CACHE_STORE)) req.result.createObjectStore(CACHE_STORE) } catch { /* 忽略 */ }
      }
      req.onsuccess = () => {
        const db = req.result
        // 其它标签页/进程升级或关闭数据库时释放连接，下次重新打开
        db.onversionchange = () => { try { db.close() } catch { /* 忽略 */ }; cacheDbPromise = null }
        done(db)
      }
      req.onerror = () => done(null)
      req.onblocked = () => done(null)
      setTimeout(() => done(null), 2500)
    } catch {
      done(null)
    }
  })
  return cacheDbPromise
}

function idbGetLibrary(db: IDBDatabase): Promise<LibraryItem[] | null> {
  return new Promise((resolve) => {
    try {
      const req = db.transaction(CACHE_STORE, 'readonly').objectStore(CACHE_STORE).get(CACHE_LIB_KEY)
      req.onsuccess = () => {
        const v = req.result
        if (v && Array.isArray(v.items)) resolve(v.items as LibraryItem[])
        else resolve(Array.isArray(v) ? v as LibraryItem[] : null)
      }
      req.onerror = () => resolve(null)
    } catch { resolve(null) }
  })
}

/** 启动时读取完整媒体库缓存；弹窗/加载最多等 timeoutMs，超时返回 null 不阻塞启动 */
export async function loadLibraryCache(timeoutMs = 1500): Promise<LibraryItem[] | null> {
  if (!idbCacheAvailable()) return null
  const reader = (async () => {
    const db = await openCacheDb()
    if (!db) return null
    return idbGetLibrary(db)
  })()
  return Promise.race([
    reader.catch(() => null),
    new Promise<null>((resolve) => setTimeout(() => resolve(null), timeoutMs)),
  ])
}

/** 保存完整媒体库到 IDB（不截断条数、不丢 genres 等分类字段） */
export async function saveLibraryCache(items: LibraryItem[]): Promise<boolean> {
  const db = await openCacheDb()
  if (!db) return false
  return new Promise<boolean>((resolve) => {
    try {
      const tx = db.transaction(CACHE_STORE, 'readwrite')
      tx.objectStore(CACHE_STORE).put({ at: Date.now(), items }, CACHE_LIB_KEY)
      tx.oncomplete = () => resolve(true)
      tx.onerror = () => resolve(false)
      tx.onabort = () => resolve(false)
    } catch { resolve(false) }
  })
}

export async function clearLibraryCache(): Promise<void> {
  try {
    const db = await openCacheDb()
    if (!db) return
    await new Promise<void>((resolve) => {
      try {
        const tx = db.transaction(CACHE_STORE, 'readwrite')
        tx.objectStore(CACHE_STORE).delete(CACHE_LIB_KEY)
        tx.oncomplete = () => resolve()
        tx.onerror = () => resolve()
        tx.onabort = () => resolve()
      } catch { resolve() }
    })
  } catch { /* 忽略 */ }
}

let pendingLibrary: LibraryItem[] | null = null
let pendingTimer: ReturnType<typeof setTimeout> | null = null
let lastLibraryFp = ''
let pendingLocalItems: LibraryItem[] | null = null
let pendingLocalTimer: ReturnType<typeof setTimeout> | null = null
let lastLocalWrittenFp = ''

function scheduleLocalSnapshot(items: LibraryItem[]): LibraryWrite {
  const fp = libraryFingerprint(items)
  if (fp === lastLocalWrittenFp && !pendingLocalItems && !pendingLocalTimer) {
    return { ok: true, stored: items.length, bytes: 0, trimmed: false, reason: '' }
  }
  pendingLocalItems = items
  if (pendingLocalTimer) clearTimeout(pendingLocalTimer)
  pendingLocalTimer = setTimeout(() => { flushLocalSnapshot() }, 600)
  return { ok: true, stored: items.length, bytes: 0, trimmed: false, reason: '' }
}

/** 同步把待写的 localStorage 首屏快照写出（pagehide 等同步生命周期事件中调用） */
export function flushLocalSnapshot(): void {
  if (pendingLocalTimer) { clearTimeout(pendingLocalTimer); pendingLocalTimer = null }
  const items = pendingLocalItems
  pendingLocalItems = null
  if (!items) return
  lastLocalWrittenFp = libraryFingerprint(items)
  writeLibrary(items)
}

/** 内容指纹：只有媒体库本身变化才写 IDB，避免播放进度等无关配置更新导致反复整库写入 */
function libraryFingerprint(items: LibraryItem[]): string {
  let h = 2166136261 >>> 0
  const mix = (v: string): void => {
    for (let i = 0; i < v.length; i++) h = Math.imul(h ^ v.charCodeAt(i), 16777619) >>> 0
    h = Math.imul(h ^ 31, 16777619) >>> 0
  }
  mix(String(items.length))
  for (const it of items) {
    mix(it.id)
    mix(it.sourceId)
    mix(it.title || '')
    mix(it.libraryName || '')
    mix(String(it.libraryOrder ?? ''))
    const p = it.poster || ''
    const b = it.backdrop || ''
    mix(`${p.length}:${p.slice(-12)}|${b.length}:${b.slice(-12)}`)
    mix((it.genres || []).join(','))
    mix((it.tags || []).join(','))
    mix(String(it.addedAt || ''))
  }
  return `${items.length}:${h}`
}
function scheduleLibraryCache(items: LibraryItem[]): void {
  if (!idbCacheAvailable()) return
  const fp = libraryFingerprint(items)
  if (fp === lastLibraryFp && !pendingLibrary && !pendingTimer) return
  lastLibraryFp = fp
  pendingLibrary = items
  if (pendingTimer) clearTimeout(pendingTimer)
  pendingTimer = setTimeout(() => { void flushLibraryCache() }, 80)
}

/** 立即落盘待写入的完整缓存（页面隐藏/关闭前调用，避免防抖窗口内丢最新数据） */
export async function flushLibraryCache(): Promise<void> {
  if (pendingTimer) { clearTimeout(pendingTimer); pendingTimer = null }
  const items = pendingLibrary
  pendingLibrary = null
  if (!items) return
  await saveLibraryCache(items)
}

if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
  try {
    window.addEventListener('pagehide', () => { flushLocalSnapshot(); void flushLibraryCache() })
    document.addEventListener('visibilitychange', () => {
      if (document.visibilityState === 'hidden') { flushLocalSnapshot(); void flushLibraryCache() }
    })
  } catch { /* 忽略 */ }
}

/** 合并两批索引：同 id 取信息更完整的一条（有 backdrop / libraryName / genres 优先），不丢任一侧条目 */
export function pickRicherItem(a: LibraryItem | undefined, b: LibraryItem | undefined): LibraryItem | undefined {
  if (!a) return b
  if (!b) return a
  const score = (x: LibraryItem): number =>
    (x.backdrop ? 8 : 0) + (x.libraryName ? 4 : 0) + ((x.genres?.length || 0) > 0 ? 2 : 0) + (x.overview ? 1 : 0)
  const sa = score(a), sb = score(b)
  if (sa !== sb) return sb > sa ? b : a
  return (b.addedAt || 0) >= (a.addedAt || 0) ? b : a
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

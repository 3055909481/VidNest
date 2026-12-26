// 影视服务器 → 统一媒体库：登录后读取服务器自带媒体库，转成 LibraryItem 汇入主页海报墙。
// 对齐 VidHub / 网易爆米花：服务器页只负责添加/配置/选择，观看一律从主页媒体库进入。
import type { LibraryItem, MediaServer } from './config'
import { fetchServerName, getEmbyUserId, probeServer, serverFolders, serverItems, serverLogin, type VideoFile } from './connectors'
import { candidateConfig, cleanHost, mapLimit, readSyncMeta } from './serverProbe'
import { protocolLabel } from './serverProtocol'
import { makeItem, parseName, type MetaResult } from './scraper'

export const serverSourceId = (ms: MediaServer): string => `server:${ms.id}`
export const isServerItem = (it: LibraryItem): boolean => it.sourceId.startsWith('server:')
export const serverIdOf = (it: LibraryItem): string => it.sourceId.slice('server:'.length)

export type ImportStep = (step: string) => void

/** 板块并发上限：多板块一起刷新，但不过度冲击 NAS / 影视服务器 */
export const FOLDER_CONCURRENCY = 4

function serverMeta(v: VideoFile): MetaResult | null {
  const genres = (v.genres ?? []).map((g) => g.trim()).filter(Boolean)
  if (!v.title && !v.poster && !v.rating && !v.overview && !v.year && !genres.length) return null
  return {
    tmdbId: 0, // 0 为假值，makeItem 会回落到文件名里的 [tmdbid=]
    title: v.title || v.name,
    year: v.year, poster: v.poster, backdrop: v.backdrop || v.poster,
    overview: v.overview, rating: v.rating, genres, cast: [],
  }
}

/** 从服务器元数据生成 LibraryItem（无 TMDB Key 也能有海报/评分/简介） */
export function serverItemToLibraryItem(ms: MediaServer, v: VideoFile): LibraryItem {
  const parsed = parseName(v.name)
  // 服务器自带类型 / 剧集归属 / 季集号优先于文件名解析结果
  const metaParsed = v.kind
    ? {
        ...parsed,
        kind: v.kind,
        title: v.title || parsed.title,
        season: v.season ?? parsed.season,
        episode: v.episode ?? parsed.episode,
      }
    : parsed
  const item = makeItem(serverSourceId(ms), v, metaParsed, serverMeta(v))
  if (v.kind === 'episode') {
    const showKey = (v.showId || v.title || '').trim()
    if (showKey) item.showId = `${serverSourceId(ms)}:${showKey}`
  }
  if (v.kind && v.episode != null) item.episode = v.episode
  if (v.kind === 'episode' && v.season != null) item.season = v.season
  if (v.seriesTitle) item.seriesTitle = v.seriesTitle
  if (v.episodeTitle) item.episodeTitle = v.episodeTitle
  if (v.thumb) item.thumb = v.thumb
  if (v.libraryName) { item.libraryName = v.libraryName; item.libraryOrder = v.libraryOrder ?? 0 }
  if (v.tags?.length) item.tags = v.tags
  if (v.chapters?.length) item.chapters = v.chapters
  if (v.subtitles?.length) item.subtitles = v.subtitles
  if (v.mediaSourceId) item.mediaSourceId = v.mediaSourceId
  if (v.mediaInfo) item.mediaInfo = v.mediaInfo
  return item
}

export interface ServerImportResult {
  token: string
  userId?: string
  folders: number
  items: LibraryItem[]
  /** 探测到的地址与原配置不同时，回写这些字段（scheme/port/path） */
  fixed?: Partial<MediaServer>
  base: string
  errors: string[]
  /** 探测识别出的协议描述（如 Jellyfin 10.9.1 / 兼容模式），用于界面提示 */
  protocolInfo?: string
}

export interface ImportReady {
  token: string
  userId?: string
  base: string
  fixed?: Partial<MediaServer>
  folders: number
  /** 服务器真实名称（Emby ServerName / Plex friendlyName），未填写名称时用于自动命名 */
  serverName?: string
}

export interface ImportBatch {
  items: LibraryItem[]
  folder: string
  index: number
  total: number
}

export interface ImportPageProgress {
  folder: string
  index: number
  total: number
  loaded: number
  folderTotal?: number
}

export interface ImportEvents {
  onStep?: ImportStep
  /** 登录完成、板块列表已知：立即回写地址/令牌，后续批次失败也不丢配置 */
  onReady?: (info: ImportReady) => void
  /** 单个大媒体库分页拉取中的实时进度，避免大剧集库刷新期间界面长时间静止 */
  onProgress?: (p: ImportPageProgress) => void
  /** 每完成一个板块就回调，界面边刷边显示 */
  onBatch?: (batch: ImportBatch) => void
}

/** 探测地址 → 登录 → 并发读各板块 → 每批增量上屏 → 汇总 */
export async function importServerLibrary(ms: MediaServer, events: ImportEvents = {}): Promise<ServerImportResult> {
  const step = events.onStep || (() => {})
  step('探测服务器地址（自动修正协议 / 端口 / 反代路径）')
  const probe = await probeServer(ms, readSyncMeta()[ms.id]?.base)
  const fixed = candidateConfig(probe.candidate)
  const active: MediaServer = { ...ms, ...fixed, host: cleanHost(ms.host) }
  step(`服务器可达：${probe.candidate.url}`)

  step('登录影视服务器')
  const token = await serverLogin(active)
  const serverName = await fetchServerName(active, token).catch(() => '')
  step('列出服务器媒体库')
  let folders = await serverFolders(active, token)
  // 精简 Emby（如 Cuvee 公益服）可能连 /Users/{id}/Views 都没有：
  // 退回不按库过滤的全量 /Items 导入，避免「共 0 个媒体库」直接导入空库
  if (!folders.length && probe.protocol !== 'plex' && probe.protocol !== 'custom') {
    folders = [{ id: '', name: serverName || '媒体库' }]
  }
  const userId = getEmbyUserId(token, active) || undefined
  const patch = probe.candidate.primary ? undefined : { ...fixed, host: cleanHost(ms.host) }
  events.onReady?.({ token, userId, base: probe.candidate.url, fixed: patch, folders: folders.length, serverName })
  const protocolInfo = probe.protocol === 'custom'
    ? '自定义适配器'
    : probe.protocol
      ? `${probe.product || protocolLabel(probe.protocol)}${probe.version ? ' ' + probe.version : ''}${probe.compat ? '（兼容模式）' : ''}`
      : undefined
  step(`共 ${folders.length} 个媒体库，${Math.min(FOLDER_CONCURRENCY, folders.length)} 路并发读取`)

  const byPath = new Map<string, VideoFile>()
  const errors: string[] = []
  await mapLimit(folders, FOLDER_CONCURRENCY, async (f, i) => {
    try {
      const list = await serverItems(active, token, f.id, (p) => {
        events.onProgress?.({ folder: f.name, index: i, total: folders.length, loaded: p.loaded, folderTotal: p.total })
      })
      // 记录条目所属媒体库（Emby 视图 / Plex 分区）：首页据此按库名展示分类行（对齐 VidHub）
      for (const v of list) {
        if (!v.libraryName) { v.libraryName = f.name; v.libraryOrder = i }
      }
      const fresh = list.filter((v) => !byPath.has(v.path))
      for (const v of fresh) byPath.set(v.path, v)
      step(`已读取 ${f.name}（${fresh.length} 部）`)
      events.onBatch?.({
        items: fresh.map((v) => serverItemToLibraryItem(active, v)),
        folder: f.name, index: i, total: folders.length,
      })
    } catch (e) {
      errors.push(`${f.name}：${String(e)}`) // 单个媒体库失败不影响其它媒体库
    }
  })
  // 全部失败时不能静默返回空：把真实原因抛给界面显示
  if (folders.length && !byPath.size && errors.length) throw new Error(`所有媒体库读取失败：${errors[0]}`)
  step(`完成：导入 ${byPath.size} 部影片`)
  return {
    token, userId, folders: folders.length, base: probe.candidate.url, errors, protocolInfo,
    items: [...byPath.values()].map((v) => serverItemToLibraryItem(active, v)),
    ...(patch ? { fixed: patch } : {}),
  }
}

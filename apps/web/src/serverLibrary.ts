// 影视服务器 → 统一媒体库：登录后读取服务器自带媒体库，转成 LibraryItem 汇入主页海报墙。
// 对齐 VidHub / 网易爆米花：服务器页只负责添加/配置/选择，观看一律从主页媒体库进入。
import type { LibraryItem, MediaServer } from './config'
import { probeServer, serverFolders, serverItems, serverLogin, type VideoFile } from './connectors'
import { candidateConfig, cleanHost } from './serverProbe'
import { makeItem, parseName, type MetaResult } from './scraper'

export const serverSourceId = (ms: MediaServer): string => `server:${ms.id}`
export const isServerItem = (it: LibraryItem): boolean => it.sourceId.startsWith('server:')
export const serverIdOf = (it: LibraryItem): string => it.sourceId.slice('server:'.length)

export type ImportStep = (step: string) => void

function serverMeta(v: VideoFile): MetaResult | null {
  if (!v.title && !v.poster && !v.rating && !v.overview && !v.year) return null
  return {
    tmdbId: 0, // 0 为假值，makeItem 会回落到文件名里的 [tmdbid=]
    title: v.title || v.name,
    year: v.year, poster: v.poster, backdrop: v.poster,
    overview: v.overview, rating: v.rating, genres: [], cast: [],
  }
}

/** 从服务器元数据生成 LibraryItem（无 TMDB Key 也能有海报/评分/简介） */
export function serverItemToLibraryItem(ms: MediaServer, v: VideoFile): LibraryItem {
  const parsed = parseName(v.name)
  // 服务器自带 Type 的剧集信息优先（Emby Episode / Plex episode）
  return makeItem(serverSourceId(ms), v, parsed, serverMeta(v))
}

export interface ServerImportResult {
  token: string
  folders: number
  items: LibraryItem[]
  /** 探测到的地址与原配置不同时，回写这些字段（scheme/port/path） */
  fixed?: Partial<MediaServer>
  base: string
}

/** 探测地址 → 登录 → 列出媒体库 → 拉取条目 → 生成海报墙条目 */
export async function importServerLibrary(ms: MediaServer, onStep?: ImportStep): Promise<ServerImportResult> {
  const step = onStep || (() => {})
  step('探测服务器地址（自动修正协议 / 端口 / 反代路径）')
  const probe = await probeServer(ms)
  const fixed = candidateConfig(probe.candidate)
  const active: MediaServer = { ...ms, ...fixed, host: cleanHost(ms.host) }
  step(`服务器可达：${probe.candidate.url}`)

  step('登录影视服务器')
  const token = await serverLogin(active)
  step('列出服务器媒体库')
  const folders = await serverFolders(active, token)
  step(`共 ${folders.length} 个媒体库，开始读取条目`)
  const byPath = new Map<string, VideoFile>()
  const errors: string[] = []
  for (let i = 0; i < folders.length; i++) {
    const f = folders[i]
    step(`读取媒体库 ${i + 1}/${folders.length}：${f.name}`)
    try {
      const list = await serverItems(active, token, f.id)
      for (const v of list) if (!byPath.has(v.path)) byPath.set(v.path, v)
    } catch (e) {
      errors.push(String(e)) // 单个媒体库失败不影响其它媒体库
    }
  }
  // 全部失败时不能静默返回空：把真实原因抛给界面显示
  if (folders.length && !byPath.size && errors.length) throw new Error(`所有媒体库读取失败：${errors[0]}`)
  step(`完成：导入 ${byPath.size} 部影片`)
  return {
    token, folders: folders.length, base: probe.candidate.url,
    items: [...byPath.values()].map((v) => serverItemToLibraryItem(active, v)),
    ...(probe.candidate.primary ? {} : { fixed: { ...fixed, host: cleanHost(ms.host) } }),
  }
}

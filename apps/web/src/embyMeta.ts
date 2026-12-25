// Emby / Jellyfin 元数据映射：章节、字幕轨与字幕 URL（纯函数，便于单测）。
import type { MediaChapter, SubtitleTrack } from './config'

export interface EmbyItem {
  Id: string; Name: string; Path?: string; ProductionYear?: number
  CommunityRating?: number; Overview?: string
  /** 条目类型：Movie / Episode / Series */
  Type?: string
  /** Episode 所属剧集（Series）与单集序号 */
  SeriesId?: string; SeriesName?: string; SeriesPrimaryImageTag?: string
  ParentIndexNumber?: number; IndexNumber?: number
  /** 服务器返回的类型标签（中文库为「动画/纪录片」，英文库为 Animation/Documentary） */
  Genres?: string[]
  GenreItems?: { Name?: string }[]
  /** 服务器标签（Emby Tags，默认随条目返回） */
  Tags?: string[]
  /** 竖版主海报标记（无 Primary 项说明服务器没有该条目的海报，直接拼 Images/Primary 会 404） */
  ImageTags?: Record<string, string>
  /** 宽屏背景图（Backdrop）标记与剧集父级背景归属 */
  BackdropImageTags?: string[]
  ParentBackdropItemId?: string
  ParentBackdropImageTags?: string[]
  Chapters?: { StartPositionTicks?: number; Name?: string }[]
  MediaSources?: {
    Id?: string; Size?: number
    Chapters?: { StartPositionTicks?: number; Name?: string }[]
    MediaStreams?: EmbyStream[]
  }[]
  MediaStreams?: EmbyStream[]
}
export interface EmbyStream {
  Type?: string; Index?: number; Language?: string; DisplayTitle?: string; IsExternal?: boolean
}

/** 分类标签：优先 Genres 字符串数组，缺失时用 GenreItems[].Name 兜底；去空去重 */
export function embyGenres(x: Pick<EmbyItem, 'Genres' | 'GenreItems'>): string[] {
  const raw = x.Genres?.length
    ? x.Genres
    : (x.GenreItems ?? []).map((g) => g?.Name || '')
  const seen = new Set<string>()
  const out: string[] = []
  for (const g of raw) {
    const name = (g || '').trim()
    if (name && !seen.has(name)) { seen.add(name); out.push(name) }
  }
  return out
}

/** 标签归一化：Trim、去空、去重（Emby Tags / Plex Label 共用） */
export function normalizeTags(list: unknown): string[] {
  if (!Array.isArray(list)) return []
  const seen = new Set<string>()
  const out: string[] = []
  for (const raw of list) {
    const name = (typeof raw === 'string' ? raw : String((raw as { tag?: string } | null)?.tag || '')).trim()
    if (name && !seen.has(name)) { seen.add(name); out.push(name) }
  }
  return out
}

/** 章节：StartPositionTicks 单位 100ns，换算为秒；优先 MediaSources[0].Chapters，其次顶层 */
export function embyChapters(x: Pick<EmbyItem, 'Chapters' | 'MediaSources'>): MediaChapter[] {
  const raw = (x.MediaSources?.[0]?.Chapters?.length ? x.MediaSources[0].Chapters : x.Chapters) || []
  return raw
    .map((c) => ({ start: Math.max(0, (c.StartPositionTicks || 0) / 10_000_000), name: (c.Name || '').trim() || '章节' }))
    .filter((c) => Number.isFinite(c.start))
    .sort((a, b) => a.start - b.start)
}

/** 外挂字幕轨：MediaStreams 中 Type=Subtitle 且含数字 Index */
export function embySubtitles(x: Pick<EmbyItem, 'MediaSources' | 'MediaStreams'>): SubtitleTrack[] {
  const streams = x.MediaSources?.[0]?.MediaStreams || x.MediaStreams || []
  return streams
    .filter((s): s is EmbyStream & { Index: number } => s.Type === 'Subtitle' && typeof s.Index === 'number')
    .map((s) => ({
      index: s.Index,
      label: (s.DisplayTitle || s.Language || `字幕 ${s.Index}`).trim(),
      lang: s.Language,
      external: !!s.IsExternal,
    }))
}

/** 解码 XML / HTML 实体（含十进制与十六进制数字实体，可还原 emoji 如 &#x1F3E0;） */
export function decodeXmlEntities(raw: string): string {
  if (!raw || !raw.includes('&')) return raw || ''
  return raw
    .replace(/&#x([0-9a-f]{1,6});/gi, (m, h: string) => {
      const v = parseInt(h, 16)
      return Number.isFinite(v) && v <= 0x10ffff ? String.fromCodePoint(v) : m
    })
    .replace(/&#(\d{1,7});/g, (m, d: string) => {
      const v = Number(d)
      return Number.isFinite(v) && v <= 0x10ffff ? String.fromCodePoint(v) : m
    })
    .replace(/&quot;/g, '"').replace(/&apos;/g, "'")
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&')
}

/**
 * 选择服务器展示名：带鉴权的 /System/Info 是 Dashboard 的「友好名称」（可含 emoji / 特殊字符）；
 * 部分 Emby 版本/反代的 /System/Info/Public 会回落主机名（如 这只猫emby），因此 Info 优先、Public 兜底。
 */
export function pickServerName(
  publicName: string | undefined | null,
  infoName: string | undefined | null,
  configName?: string | undefined | null,
): string {
  // Dashboard「友好服务器名称」真正持久化在 /System/Configuration.ServerName（可能含 emoji）；
  // /System/Info 是派生视图，部分版本/反代只回落到主机名（如 这只猫emby）；Public 最后兜底。
  const cfg = decodeXmlEntities(String(configName || '')).trim()
  if (cfg) return cfg
  const info = decodeXmlEntities(String(infoName || '')).trim()
  if (info) return info
  return decodeXmlEntities(String(publicName || '')).trim()
}

/** Emby 字幕转码为 VTT 的接口地址 */
export function embySubtitleUrl(base: string, itemId: string, index: number, mediaSourceId: string | undefined, token: string): string {
  const sid = mediaSourceId || itemId
  return `${base.replace(/\/$/, '')}/Videos/${encodeURIComponent(itemId)}/${encodeURIComponent(sid)}/Subtitles/${index}/Stream.vtt?api_key=${encodeURIComponent(token)}`
}

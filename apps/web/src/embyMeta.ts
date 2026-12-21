// Emby / Jellyfin 元数据映射：章节、字幕轨与字幕 URL（纯函数，便于单测）。
import type { MediaChapter, SubtitleTrack } from './config'

export interface EmbyItem {
  Id: string; Name: string; Path?: string; ProductionYear?: number
  CommunityRating?: number; Overview?: string
  /** 服务器返回的类型标签（中文库为「动画/纪录片」，英文库为 Animation/Documentary） */
  Genres?: string[]
  GenreItems?: { Name?: string }[]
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

/** Emby 字幕转码为 VTT 的接口地址 */
export function embySubtitleUrl(base: string, itemId: string, index: number, mediaSourceId: string | undefined, token: string): string {
  const sid = mediaSourceId || itemId
  return `${base.replace(/\/$/, '')}/Videos/${encodeURIComponent(itemId)}/${encodeURIComponent(sid)}/Subtitles/${index}/Stream.vtt?api_key=${encodeURIComponent(token)}`
}

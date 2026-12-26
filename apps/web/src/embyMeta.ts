// Emby / Jellyfin 元数据映射：章节、字幕轨、媒体规格、演职人员与字幕 URL（纯函数，便于单测）。
import type { CastMember, MediaChapter, MediaInfo, SubtitleTrack } from './config'

export interface EmbyPerson {
  Id?: string
  Name?: string
  Role?: string
  Type?: string
  PrimaryImageTag?: string
}

export interface EmbyItem {
  Id: string; Name: string; Path?: string; ProductionYear?: number
  CommunityRating?: number; Overview?: string
  /** 条目类型：Movie / Episode / Series */
  Type?: string
  /** Episode 所属剧集（Series）与单集序号 */
  SeriesId?: string; SeriesName?: string; SeriesPrimaryImageTag?: string
  ParentIndexNumber?: number; IndexNumber?: number
  RunTimeTicks?: number
  /** 服务器返回的类型标签（中文库为「动画/纪录片」，英文库为 Animation/Documentary） */
  Genres?: string[]
  GenreItems?: { Name?: string }[]
  /** 服务器标签（Emby Tags，默认随条目返回） */
  Tags?: string[]
  /** 演职人员（按需详情接口返回） */
  People?: EmbyPerson[]
  /** 竖版主海报标记（无 Primary 项说明服务器没有该条目的海报，直接拼 Images/Primary 会 404） */
  ImageTags?: Record<string, string>
  /** 宽屏背景图（Backdrop）标记与剧集父级背景归属 */
  BackdropImageTags?: string[]
  ParentBackdropItemId?: string
  ParentBackdropImageTags?: string[]
  Chapters?: { StartPositionTicks?: number; Name?: string }[]
  MediaSources?: {
    Id?: string; Size?: number; Bitrate?: number; Container?: string; RunTimeTicks?: number
    Chapters?: { StartPositionTicks?: number; Name?: string }[]
    MediaStreams?: EmbyStream[]
  }[]
  MediaStreams?: EmbyStream[]
}
export interface EmbyStream {
  Type?: string; Index?: number; Language?: string; DisplayTitle?: string; Title?: string; IsExternal?: boolean; IsDefault?: boolean
  Codec?: string; Profile?: string; Width?: number; Height?: number
  VideoRange?: string; VideoRangeType?: string; BitDepth?: number
  Channels?: number; ChannelLayout?: string; BitRate?: number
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

function normVideoCodec(raw?: string): string | undefined {
  const s = (raw || '').trim().toLowerCase()
  if (!s) return undefined
  if (s === 'hevc' || s === 'h265' || s === 'h.265' || s === 'x265') return 'HEVC'
  if (s === 'h264' || s === 'h.264' || s === 'avc' || s === 'x264') return 'H.264'
  if (s === 'av1') return 'AV1'
  if (s === 'vp9') return 'VP9'
  if (s === 'mpeg4') return 'MPEG-4'
  if (s === 'mpeg2video') return 'MPEG-2'
  return s.toUpperCase()
}

function normVideoRange(v: EmbyStream): string | undefined {
  const combined = `${v.VideoRangeType || ''} ${v.VideoRange || ''} ${v.DisplayTitle || ''} ${v.Title || ''}`.toLowerCase()
  if (/dovi|dolby\s*vision|\bdv\b/.test(combined)) return 'Dolby Vision'
  if (/hdr10\+|hdr10plus/.test(combined)) return 'HDR10+'
  if (/hdr10/.test(combined)) return 'HDR10'
  if (/\bhlg\b/.test(combined)) return 'HLG'
  if (/\bhdr\b/.test(combined)) return 'HDR'
  return undefined
}

function normAudioCodec(a: EmbyStream): string | undefined {
  const combined = `${a.DisplayTitle || ''} ${a.Title || ''} ${a.Profile || ''} ${a.Codec || ''}`.toLowerCase()
  if (/atmos/.test(combined)) return 'Dolby Atmos'
  if (/dts[:\s-]*x/.test(combined)) return 'DTS:X'
  if (/truehd/.test(combined)) return 'TrueHD'
  if (/dts[-\s]?hd|dtshd/.test(combined)) return 'DTS-HD MA'
  if (/\bdts\b/.test(combined)) return 'DTS'
  if (/eac3|ec-3|ddp|dd\+|dolby\s*digital\s*\+|dolby\s*digital\s*plus/.test(combined)) return 'DD+'
  if (/\bac3\b|dolby\s*digital/.test(combined)) return 'AC3'
  if (/flac/.test(combined)) return 'FLAC'
  if (/opus/.test(combined)) return 'Opus'
  if (/aac/.test(combined)) return 'AAC'
  if (/pcm|lpcm/.test(combined)) return 'PCM'
  if (/mp3/.test(combined)) return 'MP3'
  const c = (a.Codec || '').trim().toUpperCase()
  return c || undefined
}

function normAudioChannels(a: EmbyStream): string | undefined {
  const layout = (a.ChannelLayout || '').trim()
  if (/^\d+\.\d+$/.test(layout)) return layout
  const ch = a.Channels
  if (!ch || ch <= 0) return undefined
  if (ch >= 8) return '7.1'
  if (ch >= 6) return '5.1'
  if (ch === 2) return '2.0'
  if (ch === 1) return '1.0'
  return `${ch}ch`
}

function resolutionFromDims(width?: number, height?: number): string | undefined {
  const w = width || 0
  const h = height || 0
  if (!w && !h) return undefined
  if (h >= 4000 || w >= 7000) return '8K'
  if (h >= 1800 || w >= 3500) return '4K'
  if (h >= 1000 || w >= 1800) return '1080p'
  if (h >= 680 || w >= 1200) return '720p'
  if (h >= 400 || w >= 640) return '480p'
  return `${h || w}p`
}

/** 提取 Emby/Jellyfin 音视频流规格（清晰度/HDR/杜比视界/杜比全景声/编码/声道/码率/封装） */
export function embyMediaInfo(x: Pick<EmbyItem, 'MediaSources' | 'MediaStreams' | 'RunTimeTicks'>): MediaInfo | undefined {
  const ms0 = x.MediaSources?.[0]
  const streams = ms0?.MediaStreams || x.MediaStreams || []
  const video = streams.find((s) => s.Type === 'Video')
  const audios = streams.filter((s) => s.Type === 'Audio')
  const audio = audios.find((s) => s.IsDefault) || audios[0]
  const ticks = ms0?.RunTimeTicks || x.RunTimeTicks
  const info: MediaInfo = {}
  if (video) {
    if (video.Width) info.width = video.Width
    if (video.Height) info.height = video.Height
    const res = resolutionFromDims(video.Width, video.Height)
    if (res) info.resolution = res
    const vc = normVideoCodec(video.Codec)
    if (vc) info.videoCodec = vc
    const vr = normVideoRange(video)
    if (vr) info.videoRange = vr
    if (video.BitDepth && video.BitDepth >= 10) info.bitDepth = video.BitDepth
  }
  if (audio) {
    const ac = normAudioCodec(audio)
    if (ac) info.audioCodec = ac
    const ach = normAudioChannels(audio)
    if (ach) info.audioChannels = ach
  }
  const br = ms0?.Bitrate || video?.BitRate
  if (br && br > 0) info.bitrate = br
  const cont = (ms0?.Container || '').trim().split(',')[0]?.toUpperCase()
  if (cont) info.container = cont
  if (ticks && ticks > 0) info.durationMs = Math.round(ticks / 10_000)
  return Object.keys(info).length ? info : undefined
}

/** 映射 Emby People 为结构化演职人员（带头像 URL 与角色名） */
export function embyCastMembers(people: EmbyPerson[] | undefined, baseUrl: string, token: string): CastMember[] {
  if (!Array.isArray(people) || !people.length) return []
  const cleanBase = baseUrl.replace(/\/$/, '')
  const seen = new Set<string>()
  const out: CastMember[] = []
  for (const p of people) {
    const name = (p?.Name || '').trim()
    if (!name || seen.has(name)) continue
    seen.add(name)
    const role = (p.Role || (p.Type === 'Director' ? '导演' : p.Type === 'Writer' ? '编剧' : '')).trim() || undefined
    const image = p.Id && p.PrimaryImageTag
      ? `${cleanBase}/Items/${encodeURIComponent(p.Id)}/Images/Primary?tag=${encodeURIComponent(p.PrimaryImageTag)}&maxWidth=480&quality=90&api_key=${encodeURIComponent(token)}`
      : undefined
    out.push({ ...(p.Id ? { id: p.Id } : {}), name, ...(role ? { role } : {}), ...(image ? { image } : {}) })
    if (out.length >= 20) break
  }
  return out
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

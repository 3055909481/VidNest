// 剧集/选集纯逻辑工具：详情页剧集卡片、区间分段（1-10 / 11-16）、播放器播放列表与上下集切换共用。
import type { LibraryItem } from './config'

export function seriesTitleOf(it: LibraryItem): string {
  return (it.seriesTitle || it.title || '').trim()
}

/** 从文件名提取可读的集名（去掉扩展名、S01E01 标记、分辨率/编码等压制后缀） */
const QUALITY_WORD_RE = /^(2160p|1080p|720p|480p|4k|8k|web[- ]?dl|webrip|bluray|bdrip|hdtv|x264|x265|h\.?264|h\.?265|hevc|avc|aac|ac3|eac3|truehd|atmos|flac|10bit|hdr10?|dv|mp4|mkv)$/i

function cleanNameFromFile(name: string, series: string, epNo: number): string {
  const base = name.replace(/\.[a-z0-9]{2,4}$/i, '')
    .replace(/web[\s._-]*dl|web[\s._-]*rip|blu[\s._-]*ray/gi, ' ')
    .replace(/\[[^\]]*\]|【[^】]*】/g, ' ')
  const tagMatch = /(?:s\d{1,2}\s*e\d{1,3}|\bep\.?\s*\d{1,3}\b|\b\d{1,2}x\d{1,3}\b)/i.exec(base)
  if (tagMatch) {
    const after = base.slice(tagMatch.index + tagMatch[0].length)
      .split(/[._\-\s—·]+/)
      .map((t) => t.trim())
      .filter((t) => t && !QUALITY_WORD_RE.test(t) && !/^\d+$/.test(t))
    const joined = after.join(' ').trim()
    if (joined && joined !== series && !series.includes(joined)) return joined
  }
  const toks = base.split(/[._\-\s—·]+/).map((t) => t.trim()).filter(Boolean)
  const nonSeries = toks.filter((t) => !QUALITY_WORD_RE.test(t) && !/^\d+$/.test(t) && !/^s\d{1,2}e\d{1,3}$/i.test(t) && !/^ep\.?\d+$/i.test(t) && t !== series && !series.includes(t))
  const pick = nonSeries[nonSeries.length - 1] || ''
  if (!pick || pick === series || series.includes(pick) || /^\d+$/.test(pick)) return `第 ${epNo} 集`
  return pick
}

export function episodeTitleOf(ep: LibraryItem): string {
  const n = episodeNoOf(ep)
  const series = seriesTitleOf(ep)
  const raw = (ep.episodeTitle || '').trim()
  if (raw && raw !== series) return raw
  const cleaned = cleanNameFromFile(ep.name || '', series, n)
  return cleaned
}

const NOISE_NUMS = new Set([108, 720, 480, 216, 264, 265])

/** 从文件名提取可靠季集号：S01E02 / 1x02 / 第2集（无需带「季」字）/ EP02 / E02 / 分隔独立数字（排除分辨率编码数字） */
function fileSeasonEp(name: string): { s?: number; e?: number } {
  const base = (name || '').replace(/\.[^.]+$/, '')
  const se = base.match(/[Ss](\d{1,3})\s*[Ee](\d{1,4})/) || base.match(/\b(\d{1,2})[xX](\d{1,3})\b/)
  if (se) return { s: Number(se[1]), e: Number(se[2]) }
  const cn = base.match(/第\s*(\d{1,4})\s*集/)
  if (cn) return { e: Number(cn[1]) }
  const epTag = base.match(/(?:^|[\s._\-\[\(])[Ee][Pp]?\.?\s*(\d{1,4})(?![\dA-Za-z])/i)
  if (epTag) return { e: Number(epTag[1]) }
  // 分隔的独立数字段（如「仙逆 - 05.mkv」或「05.mkv」），排除 1080p 片段、年份与编码数字
  const clean = base.replace(/(19|20)\d{2}/g, ' ')
  const m = clean.match(/(?:^|[\s._\-])(\d{1,3})(?=$|[\s._\-])/)
  if (m) {
    const n = Number(m[1])
    if (n > 0 && !NOISE_NUMS.has(n)) return { e: n }
  }
  return {}
}

const isServerSource = (ep: LibraryItem): boolean => ep.sourceId.startsWith('server:')

/** 季标签：第 0 季显示为「特别篇」，其余为「第 N 季」 */
export function seasonLabel(season: number): string {
  return season === 0 ? '特别篇' : `第 ${season} 季`
}

/** 展示/排序用可靠集号：影视服务器官方元数据优先（避免文件名含数字如 2024 - 01 误覆盖）；文件源则优先文件名明确集号 */
export function episodeDisplayNo(ep: LibraryItem): number | undefined {
  if (isServerSource(ep) && Number.isInteger(ep.episode) && (ep.episode as number) > 0) {
    return ep.episode
  }
  const f = fileSeasonEp(ep.name).e
  if (f != null && f > 0) return f
  if (Number.isInteger(ep.episode) && (ep.episode as number) > 0) return ep.episode
  return undefined
}

/** 展示/分组用季号：影视服务器官方季号优先（支持第 0 季特别篇）；缺失时回退文件名标准季号，兜底 1 */
export function episodeSeasonOf(ep: LibraryItem): number {
  if (isServerSource(ep) && Number.isInteger(ep.season) && (ep.season as number) >= 0) {
    return ep.season as number
  }
  const f = fileSeasonEp(ep.name).s
  if (f != null && f >= 0) return f
  return Number.isInteger(ep.season) && (ep.season as number) >= 0 ? (ep.season as number) : 1
}

/** 展示/提示用集号：可靠集号优先，其次元数据 episode，兜底 1（误判为 movie 的集不再全显示第 1 集） */
export function episodeNoOf(ep: LibraryItem): number {
  const n = episodeDisplayNo(ep)
  if (n != null) return n
  return Number.isInteger(ep.episode) && (ep.episode as number) > 0 ? (ep.episode as number) : 1
}

/** 文件名去掉集号标记与压制参数后的剧名前缀（用于跨 showId/跨 title 补齐同一批剧集） */
function fileTitleKey(name: string): string {
  const base = (name || '').replace(/\.[^.]+$/, '')
  // 集号标记必须位于分隔符/开头，避免把 "Deep 9" 里的 "ep 9" 误当集号截断
  const cut = base.split(/(?:^|[\s._\-\[\(])[Ss]\d{1,3}\s*[Ee]\d{1,4}|第\s*\d{1,4}\s*集|(?:^|[\s._\-\[\(])[Ee][Pp]?\.?\s*\d{1,4}/i)[0] || base
  const key = cut
    .replace(/(2160|1080|720|480)p|\b(4k|8k)\b|web[- ]?dl|bluray|hdtv|x26[45]|h\.?26[45]|hevc/gi, ' ')
    .replace(/(19|20)\d{2}/g, ' ')
  return normSeriesKey(key)
}

/** 详情页剧集卡片标题：有可靠集号显示「1. 脑子有病」，没有集号直接显示名字、不强行编号 */
export function episodeCaption(ep: LibraryItem, _fallbackIndex = 0): string {
  const num = episodeDisplayNo(ep)
  const title = episodeTitleOf(ep)
  return num != null ? `${num}. ${title}` : title
}

/** 播放器播放列表项：第一序列 第1季 第1集 - 脑子有病 */
export function playlistItemLabel(ep: LibraryItem): string {
  const s = episodeSeasonOf(ep)
  const sText = s === 0 ? '特别篇' : `第${s}季`
  return `${seriesTitleOf(ep)} ${sText} 第${episodeNoOf(ep)}集 - ${episodeTitleOf(ep)}`
}

/** 播放器顶栏/底栏标题：第一序列 第1季 第1集 */
export function playerTitleLabel(ep: LibraryItem): string {
  const s = episodeSeasonOf(ep)
  const sText = s === 0 ? '特别篇' : `第${s}季`
  return `${seriesTitleOf(ep)} ${sText} 第${episodeNoOf(ep)}集`
}

function normSeriesKey(t: string): string {
  return t.replace(/[\s_\-·.()[\]【】()（）]/g, '').toLowerCase()
}

/** 同剧候选：同来源且双方均有服务器 showId 时以 showId 为准（避免同名动漫与真人剧混并）；否则回退规范化剧名或文件名剧名前缀 */
export function isSameSeries(i: LibraryItem, current: LibraryItem): boolean {
  if (current.kind !== 'episode' && !current.showId && i.kind !== 'episode') return false
  if (current.showId && i.showId) {
    if (i.showId === current.showId) return true
    if (current.sourceId === i.sourceId) return false
  }
  const ck = normSeriesKey(seriesTitleOf(current))
  if (ck && normSeriesKey(seriesTitleOf(i)) === ck) return true
  const cf = fileTitleKey(current.name)
  return cf !== '' && fileTitleKey(i.name) === cf
}

/** 季号排序权重：正片第 1, 2, ... 季排在前面，第 0 季（特别篇）排在最后 */
function seasonSortWeight(s: number): number {
  return s === 0 ? 1_000_000 : s
}

/**
 * 收集整部剧的选集列表（详情页与播放器共用）：
 * - 数据源须为全量片库；同 showId / 同剧名 / 同文件名剧名前缀均归入，不漏掉跨来源或误判 kind 的集；
 * - 只按 id 去重，保留多版本供详情页「版本与资源」切换；
 * - 排序：正片季优先、特别篇（第0季）置后；同季内按可靠集号升序，无集号保持原序。
 */
export function collectSeriesEpisodes(items: LibraryItem[], current: LibraryItem): LibraryItem[] {
  if (current.kind !== 'episode' && !current.showId) return []
  const byId = new Map<string, { it: LibraryItem; idx: number; s: number; no?: number }>()
  let seq = 0
  for (const it of items) {
    if (!isSameSeries(it, current)) continue
    const s = episodeSeasonOf(it)
    const no = episodeDisplayNo(it)
    const entry = { it, idx: seq++, s, no }
    if (!byId.has(it.id)) byId.set(it.id, entry)
  }
  if (!byId.size) byId.set(current.id, { it: current, idx: seq++, s: episodeSeasonOf(current), no: episodeDisplayNo(current) })
  return [...byId.values()]
    .sort((a, b) => {
      if (a.s !== b.s) return seasonSortWeight(a.s) - seasonSortWeight(b.s)
      // 可比键（不可解析集号 = +∞ 排在已编号集之后），保证比较器满足严格弱序、不依赖引擎排序实现
      const an = a.no ?? Number.POSITIVE_INFINITY
      const bn = b.no ?? Number.POSITIVE_INFINITY
      if (an !== bn) return an - bn
      return a.idx - b.idx
    })
    .map((e) => e.it)
}

export function seasonListOf(episodes: LibraryItem[]): number[] {
  return [...new Set(episodes.map(episodeSeasonOf))].sort((a, b) => seasonSortWeight(a) - seasonSortWeight(b))
}

export function episodesInSeason(episodes: LibraryItem[], season: number): LibraryItem[] {
  return episodes
    .filter((e) => episodeSeasonOf(e) === season)
    .sort((a, b) => (episodeDisplayNo(a) ?? Number.MAX_SAFE_INTEGER) - (episodeDisplayNo(b) ?? Number.MAX_SAFE_INTEGER))
}

/** 同一季内合并多版本同集（如 4K + 1080p）：展示时每集只出一张卡，优先保留当前选中项或更高分辨率/更大体积的版本 */
export function dedupSeasonEpisodes(seasonEps: LibraryItem[], preferredId?: string): LibraryItem[] {
  const rank = (it: LibraryItem): number => {
    const h = it.mediaInfo?.height || 0
    return h * 1e12 + (it.size || 0)
  }
  const byEp = new Map<number, number>()
  const out: LibraryItem[] = []
  for (const ep of seasonEps) {
    const no = episodeDisplayNo(ep)
    if (no == null || no <= 0) {
      out.push(ep)
      continue
    }
    const prevIdx = byEp.get(no)
    if (prevIdx === undefined) {
      byEp.set(no, out.length)
      out.push(ep)
    } else {
      const prev = out[prevIdx]
      if (ep.id === preferredId || (prev.id !== preferredId && rank(ep) > rank(prev))) {
        out[prevIdx] = ep
      }
    }
  }
  return out
}

export interface EpisodeRange {
  key: string
  label: string
  items: LibraryItem[]
}

/** 按每 10 集切分区间胶囊（对齐 VidHub 详情页 1-10 / 11-16 分段切换） */
export function chunkEpisodeRanges(seasonEps: LibraryItem[], size = 10): EpisodeRange[] {
  const out: EpisodeRange[] = []
  for (let i = 0; i < seasonEps.length; i += size) {
    const chunk = seasonEps.slice(i, i + size)
    const firstNo = episodeDisplayNo(chunk[0])
    const lastNo = episodeDisplayNo(chunk[chunk.length - 1])
    const first = firstNo ?? (i + 1)
    const last = lastNo ?? (i + chunk.length)
    const label = firstNo != null && lastNo != null && lastNo > firstNo ? `${first}-${last}` : `${i + 1}-${i + chunk.length}`
    out.push({ key: `${i}-${label}`, label, items: chunk })
  }
  return out
}

/** 跨季相邻集（不循环首尾；到最后一集返回 undefined 由调用方提示） */
export function adjacentEpisode(items: LibraryItem[], currentId: string, dir: 1 | -1): LibraryItem | undefined {
  const cur = items.find((i) => i.id === currentId)
  if (!cur) return undefined
  const all = collectSeriesEpisodes(items, cur)
  const idx = all.findIndex((e) => e.id === currentId)
  if (idx < 0) return undefined
  return all[idx + dir]
}

export interface MediaBadge {
  label: string
  kind: 'res' | 'hdr' | 'audio' | 'codec' | 'meta'
}

/** VidHub 风格媒体规格徽章列表：优先真实 MediaStreams 元数据，缺失时回退文件名正则（支持 4K/HDR/杜比视界/杜比全景声/声道/编码） */
export function mediaBadgesOf(item: LibraryItem): MediaBadge[] {
  const mi = item.mediaInfo
  const n = `${item.name || ''} ${item.path || ''}`
  const badges: MediaBadge[] = []
  const res = mi?.resolution
    || (/(4320p|8k)/i.test(n) ? '8K' : /(2160p|4k|uhd)/i.test(n) ? '4K' : /1080p/i.test(n) ? '1080p' : /720p/i.test(n) ? '720p' : '')
  if (res) badges.push({ label: res, kind: 'res' })

  const hdr = mi?.videoRange
    || (/(dolby[\s._-]*vision|\bdovi\b|\bdv\b)/i.test(n) ? 'Dolby Vision'
      : /hdr10\+|hdr10plus/i.test(n) ? 'HDR10+'
      : /hdr10/i.test(n) ? 'HDR10'
      : /\bhlg\b/i.test(n) ? 'HLG'
      : /\bhdr\b/i.test(n) ? 'HDR' : '')
  if (hdr && hdr !== 'SDR') badges.push({ label: hdr, kind: 'hdr' })

  const audio = mi?.audioCodec
    || (/atmos/i.test(n) ? 'Dolby Atmos'
      : /dts[:._-]*x/i.test(n) ? 'DTS:X'
      : /truehd/i.test(n) ? 'TrueHD'
      : /dts[\s._-]*hd/i.test(n) ? 'DTS-HD MA'
      : /\bdts\b/i.test(n) ? 'DTS'
      : /(eac3|ddp|dd\+)/i.test(n) ? 'DD+'
      : /\bac3\b/i.test(n) ? 'AC3'
      : /\bflac\b/i.test(n) ? 'FLAC' : '')
  if (audio) badges.push({ label: audio, kind: 'audio' })

  const ch = mi?.audioChannels
    || (/\b7\.1\b/.test(n) ? '7.1' : /\b5\.1\b/.test(n) ? '5.1' : '')
  if (ch) badges.push({ label: ch, kind: 'meta' })

  const codec = mi?.videoCodec
    || (/(h\.?265|x265|hevc)/i.test(n) ? 'HEVC' : /(h\.?264|x264|avc)/i.test(n) ? 'H.264' : /\bav1\b/i.test(n) ? 'AV1' : '')
  if (codec) badges.push({ label: codec, kind: 'codec' })

  if (mi?.bitDepth && mi.bitDepth >= 10) badges.push({ label: `${mi.bitDepth}bit`, kind: 'meta' })
  else if (/10bit/i.test(n)) badges.push({ label: '10bit', kind: 'meta' })

  return badges
}

/** 提取画质摘要（优先真实 MediaStreams 元数据，回退文件名），与 VidHub 详情信息胶囊一致 */
export function qualityTagOf(item: LibraryItem): { short: string; full: string } {
  const mi = item.mediaInfo
  const badges = mediaBadgesOf(item)
  const res = badges.find((b) => b.kind === 'res')?.label || ''
  const hdr = badges.find((b) => b.kind === 'hdr')?.label || ''
  const rawCodec = badges.find((b) => b.kind === 'codec')?.label || ''
  const codec = rawCodec === 'HEVC' ? 'H.265' : rawCodec
  const extM = (item.name || item.path || '').match(/\.([a-z0-9]{2,4})$/i)
  const container = mi?.container || (extM ? extM[1].toUpperCase() : '')
  const short = [res, hdr, codec].filter(Boolean).join(' ')
  const full = [short, container].filter(Boolean).join(' · ')
  return { short, full }
}

function relatedGroupKey(it: LibraryItem): string {
  if (it.kind === 'episode' || it.showId) {
    if (it.showId) return `show:${it.showId}`
    const tk = normSeriesKey(seriesTitleOf(it))
    return tk ? `series:${tk}` : `id:${it.id}`
  }
  if (it.tmdbId) return `tmdb:${it.tmdbId}`
  const tk = normSeriesKey(it.title || it.name)
  return tk ? `movie:${tk}` : `id:${it.id}`
}

/** 相关影片推荐：按剧集/影片去重（避免同一部剧的多集占满整行）、排除当前剧全部集，并优先匹配同类型与同媒体库 */
export function relatedItemsOf(items: LibraryItem[], current: LibraryItem, limit = 12): LibraryItem[] {
  const curKey = relatedGroupKey(current)
  const curGenres = new Set((current.genres ?? []).map((g) => g.trim()).filter(Boolean))
  const curLib = (current.libraryName || '').trim()
  const seen = new Set<string>([curKey])
  const scored: { it: LibraryItem; score: number; idx: number }[] = []
  for (let idx = 0; idx < items.length; idx++) {
    const it = items[idx]
    if (it.id === current.id || it.kind !== current.kind) continue
    const key = relatedGroupKey(it)
    if (seen.has(key)) continue
    seen.add(key)
    let score = 0
    if (it.sourceId === current.sourceId) score += 1
    if (curLib && (it.libraryName || '').trim() === curLib) score += 2
    if (curGenres.size && it.genres?.length) {
      for (const g of it.genres) if (curGenres.has(g.trim())) score += 3
    }
    if (it.poster) score += 1
    scored.push({ it, score, idx })
  }
  scored.sort((a, b) => (b.score !== a.score ? b.score - a.score : a.idx - b.idx))
  return scored.slice(0, limit).map((x) => x.it)
}

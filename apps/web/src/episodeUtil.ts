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
  const n = ep.episode ?? 1
  const series = seriesTitleOf(ep)
  const raw = (ep.episodeTitle || '').trim()
  if (raw && raw !== series) return raw
  const cleaned = cleanNameFromFile(ep.name || '', series, n)
  return cleaned
}

/** 从文件名提取标准季集号（S01E02 / 1x02 / 第2集 / EP02） */
function fileSeasonEp(name: string): { s?: number; e?: number } {
  const base = (name || '').replace(/\.[^.]+$/, '')
  const se = base.match(/[Ss](\d{1,2})\s*[Ee](\d{1,4})/) || base.match(/\b(\d{1,2})[xX](\d{1,3})\b/)
  if (se) return { s: Number(se[1]), e: Number(se[2]) }
  const cn = base.match(/第\s*(\d{1,4})\s*集/) || base.match(/[Ee][Pp]\.?\s*(\d{1,4})(?!\d)/)
  if (cn) return { e: Number(cn[1]) }
  return {}
}

/** 展示/排序用可靠集号：优先文件名标准集号，其次正整数 episode 字段；解析不出则 undefined 由位置序号兜底 */
export function episodeDisplayNo(ep: LibraryItem): number | undefined {
  const f = fileSeasonEp(ep.name).e
  if (f != null && f > 0) return f
  if (Number.isInteger(ep.episode) && (ep.episode as number) > 0) return ep.episode
  return undefined
}

/** 详情页剧集卡片标题：有可靠集号显示「1. 脑子有病」，没有集号直接显示名字、不强行编号 */
export function episodeCaption(ep: LibraryItem, _fallbackIndex = 0): string {
  const num = episodeDisplayNo(ep)
  const title = episodeTitleOf(ep)
  return num != null ? `${num}. ${title}` : title
}

/** 播放器播放列表项：第一序列 第1季 第1集 - 脑子有病 */
export function playlistItemLabel(ep: LibraryItem): string {
  return `${seriesTitleOf(ep)} 第${ep.season ?? 1}季 第${ep.episode ?? 1}集 - ${episodeTitleOf(ep)}`
}

/** 播放器顶栏/底栏标题：第一序列 第1季 第1集 */
export function playerTitleLabel(ep: LibraryItem): string {
  return `${seriesTitleOf(ep)} 第${ep.season ?? 1}季 第${ep.episode ?? 1}集`
}

function normSeriesKey(t: string): string {
  return t.replace(/[\s_\-·.()[\]【】()（）]/g, '').toLowerCase()
}

/** 同剧候选：同 showId，或规范化剧名一致（覆盖跨服务器/文件源 showId 前缀不同或缺失的同部剧集） */
function isSameSeries(i: LibraryItem, current: LibraryItem): boolean {
  const isEp = i.kind === 'episode' || i.episode != null || !!i.showId
  if (!isEp) return false
  if (current.showId && i.showId && i.showId === current.showId) return true
  const ck = normSeriesKey(seriesTitleOf(current))
  return ck !== '' && normSeriesKey(seriesTitleOf(i)) === ck
}

/**
 * 收集整部剧的选集列表（详情页与播放器共用）：
 * - 数据源须为全量片库；同 showId 或同规范化剧名均归入，避免跨来源漏集；
 * - 只按 id 去重，绝不按 season:episode 合并删除不同条目（防止 episode 缺失/误解析导致上百集被合并只剩几集）；
 * - 排序：优先文件名标准季集号，其次有效 episode 字段；无可靠集号的保持原顺序稳定排后。
 */
export function collectSeriesEpisodes(items: LibraryItem[], current: LibraryItem): LibraryItem[] {
  if (current.kind !== 'episode' && !current.showId) return []
  const byId = new Map<string, { it: LibraryItem; idx: number; s: number; no: number; rank: number }>()
  let seq = 0
  const push = (it: LibraryItem, origIdx: number) => {
    const f = fileSeasonEp(it.name)
    const s = it.season ?? f.s ?? 1
    const no = episodeDisplayNo(it)
    const rank = f.e != null ? 3 : (it.episode != null ? 2 : 0)
    const entry = { it, idx: origIdx, s, no: no ?? Number.MAX_SAFE_INTEGER, rank }
    const prev = byId.get(it.id)
    if (!prev || rank > prev.rank) byId.set(it.id, entry)
  }
  items.forEach((it) => { if (isSameSeries(it, current)) push(it, seq++) })
  if (!byId.size) push(current, seq++)
  return [...byId.values()]
    .sort((a, b) => {
      if (a.s !== b.s) return a.s - b.s
      // 都有可靠集号时按集号排；一方无可靠集号保持原始相对顺序
      if (a.rank > 0 && b.rank > 0 && a.no !== b.no) return a.no - b.no
      return a.idx - b.idx
    })
    .map((e) => e.it)
}

export function seasonListOf(episodes: LibraryItem[]): number[] {
  return [...new Set(episodes.map((e) => e.season ?? 1))].sort((a, b) => a - b)
}

export function episodesInSeason(episodes: LibraryItem[], season: number): LibraryItem[] {
  return episodes.filter((e) => (e.season ?? 1) === season).sort((a, b) => (a.episode ?? 0) - (b.episode ?? 0))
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

/** 从文件名提取画质标签（如 4K H.264 · MP4），与 VidHub 详情信息胶囊一致 */
export function qualityTagOf(item: LibraryItem): { short: string; full: string } {
  const n = item.name || item.path || ''
  const res = /(2160p|4k|uhd)/i.test(n) ? '4K' : /1080p/i.test(n) ? '1080p' : /720p/i.test(n) ? '720p' : ''
  const codec = /(h\.?265|x265|hevc)/i.test(n) ? 'H.265' : /(h\.?264|x264|avc)/i.test(n) ? 'H.264' : /av1/i.test(n) ? 'AV1' : ''
  const extM = n.match(/\.([a-z0-9]{2,4})$/i)
  const ext = extM ? extM[1].toUpperCase() : ''
  const short = [res, codec].filter(Boolean).join(' ')
  const full = [short, ext].filter(Boolean).join(' · ')
  return { short, full }
}

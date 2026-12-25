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

/** 详情页剧集卡片标题：1. 脑子有病（与 VidHub 编号+剧名格式一致） */
export function episodeCaption(ep: LibraryItem, fallbackIndex?: number): string {
  const num = ep.episode ?? ((fallbackIndex ?? 0) + 1)
  return `${num}. ${episodeTitleOf(ep)}`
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

/** 同剧候选：同 showId，或 showId 缺失但剧名规范化一致的剧集（覆盖文件源导入未带 showId 的集）；不同 showId 的平台剧不混并 */
function isSameSeries(i: LibraryItem, current: LibraryItem): boolean {
  const isEp = i.kind === 'episode' || !!i.episode || !!i.showId
  if (!isEp) return false
  if (current.showId && i.showId) return i.showId === current.showId
  const ck = normSeriesKey(seriesTitleOf(current))
  return ck !== '' && normSeriesKey(seriesTitleOf(i)) === ck
}

export function collectSeriesEpisodes(items: LibraryItem[], current: LibraryItem): LibraryItem[] {
  if (current.kind !== 'episode' && !current.showId) return []
  const score = (i: LibraryItem): number => {
    let s = 0
    if (i.id === current.id) s += 1000 // 当前集优先，确保「当前」高亮落在正在浏览的这一集上
    if (i.sourceId === current.sourceId) s += 40
    if (i.episodeTitle) s += 8
    if (i.thumb) s += 4
    s += Number(i.rating || 0)
    return s
  }
  const byKey = new Map<string, LibraryItem>()
  for (const i of items) {
    if (!isSameSeries(i, current)) continue
    const key = `${i.season ?? 1}:${i.episode ?? 0}`
    const prev = byKey.get(key)
    if (!prev || score(i) > score(prev)) byKey.set(key, i)
  }
  if (!byKey.size && current.id) byKey.set(`${current.season ?? 1}:${current.episode ?? 0}`, current)
  return [...byKey.values()]
    .sort((a, b) => (a.season ?? 1) - (b.season ?? 1) || (a.episode ?? 0) - (b.episode ?? 0) || a.title.localeCompare(b.title))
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
    const first = chunk[0]?.episode ?? (i + 1)
    const last = chunk[chunk.length - 1]?.episode ?? (i + chunk.length)
    out.push({ key: `${first}-${last}`, label: `${first}-${last}`, items: chunk })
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

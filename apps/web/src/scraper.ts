// 客户端刮削：按文件名识别电影/剧集，并从 TMDB 取海报、简介、评分（对齐 VidHub/爆米花命名规则）
import type { LibraryItem } from './config'
import type { VideoFile } from './connectors'

export interface ParsedName {
  title: string
  year?: number
  season?: number
  episode?: number
  kind: 'movie' | 'episode'
  tmdbId?: number
}

const noise = /\b(1080p|2160p|720p|480p|4k|8k|hdr|hdr10|dv|dolby|bluray|blu-ray|bdrip|web-?dl|webrip|hdtv|remux|x264|x265|h264|h265|hevc|aac|ac3|dts|truehd|atmos|10bit|60fps|amzn|nf|dsnp|hmax|repack|proper|extended|collection|iso|strm)\b/gi

export function parseName(name: string): ParsedName {
  let base = name.replace(/\.[^.]+$/, '')
  const tmdb = base.match(/\{?\[?tmdb(?:id)?[-=](\d+)\]?\}?/i)
  const tmdbId = tmdb ? Number(tmdb[1]) : undefined
  base = base.replace(/\{?\[?tmdb(?:id)?[-=]\d+\]?\}?/gi, ' ')

  let season: number | undefined
  let episode: number | undefined
  const se = base.match(/[Ss](\d{1,2})[Ee](\d{1,3})/) || base.match(/(\d{1,2})[xX](\d{1,3})/) ||
    base.match(/(?:第)?(\d{1,2})季(?:第)?(\d{1,3})集/)
  if (se) {
    season = Number(se[1]); episode = Number(se[2])
  } else {
    const abs = base.match(/[\[\s.-](\d{2,3})[\]\s.-]/)
    if (abs) episode = Number(abs[1])
  }

  const yearMatch = base.match(/(?:^|[^\d])((?:19|20)\d{2})(?:[^\d]|$)/)
  const year = yearMatch ? Number(yearMatch[1]) : undefined

  let title = base
    .replace(noise, ' ')
    .replace(/\[[^\]]*\]/g, ' ')
    .replace(/\([^)]*\)/g, ' ')
    .replace(/[._]+/g, ' ')
  if (se) title = title.split(/[Ss]\d{1,2}[Ee]\d{1,3}/)[0]
  if (episode !== undefined && !season) title = title.replace(/\s\d{2,3}(\s|$)/, ' ')
  if (year) title = title.replace(new RegExp(`\\b${year}\\b`, 'g'), ' ')
  title = title.replace(/[-–—]+/g, ' ').replace(/\s+/g, ' ').trim()
  if (!title) title = base.replace(/[._]+/g, ' ').trim() || name

  return { title, year, season, episode, kind: episode !== undefined ? 'episode' : 'movie', tmdbId }
}

export interface MetaResult {
  tmdbId: number
  title: string
  year?: number
  poster?: string
  backdrop?: string
  overview?: string
  rating?: number
  genres?: string[]
  cast?: string[]
}

const TMDB = 'https://api.themoviedb.org/3'
const IMG = 'https://image.tmdb.org/t/p'

export async function tmdbSearch(parsed: ParsedName, apiKey: string): Promise<MetaResult | null> {
  if (!apiKey) return null
  const kind = parsed.kind === 'episode' ? 'tv' : 'movie'
  const params = new URLSearchParams({ api_key: apiKey, query: parsed.title })
  if (parsed.year) params.set(kind === 'tv' ? 'first_air_date_year' : 'year', String(parsed.year))
  try {
    const res = await fetch(`${TMDB}/search/${kind}?${params.toString()}`, {
      headers: { Accept: 'application/json' },
    })
    if (!res.ok) return null
    const data = await res.json()
    const hit = data.results?.[0]
    if (!hit) return null
    return {
      tmdbId: hit.id,
      title: hit.title || hit.name || parsed.title,
      year: Number((hit.release_date || hit.first_air_date || '').slice(0, 4)) || parsed.year,
      poster: hit.poster_path ? `${IMG}/w780${hit.poster_path}` : undefined,
      backdrop: hit.backdrop_path ? `${IMG}/original${hit.backdrop_path}` : undefined,
      overview: hit.overview,
      rating: hit.vote_average,
      genres: [],
    }
  } catch {
    return null
  }
}

export async function tmdbCredits(id: number, kind: 'movie' | 'tv', apiKey: string): Promise<{ cast: string[]; genres: string[] }> {
  if (!apiKey) return { cast: [], genres: [] }
  try {
    const res = await fetch(`${TMDB}/${kind}/${id}?api_key=${encodeURIComponent(apiKey)}`)
    if (!res.ok) return { cast: [], genres: [] }
    const d = await res.json()
    return {
      cast: (d.credits?.cast ?? []).slice(0, 8).map((c: { name: string }) => c.name),
      genres: (d.genres ?? []).map((g: { name: string }) => g.name),
    }
  } catch { return { cast: [], genres: [] } }
}

export function makeItem(sourceId: string, v: VideoFile, parsed: ParsedName, meta: MetaResult | null): LibraryItem {
  const showId = parsed.kind === 'episode' ? `${sourceId}:${parsed.title}` : undefined
  return {
    id: `${sourceId}:${v.path}`,
    sourceId,
    path: v.path,
    name: v.name,
    size: v.size,
    kind: parsed.kind,
    title: meta?.title || parsed.title,
    year: meta?.year || parsed.year,
    season: parsed.season ?? (parsed.kind === 'episode' ? 1 : undefined),
    episode: parsed.episode,
    showId,
    tmdbId: meta?.tmdbId || parsed.tmdbId,
    poster: meta?.poster,
    backdrop: meta?.backdrop,
    overview: meta?.overview,
    rating: meta?.rating,
    genres: meta?.genres,
    cast: meta?.cast,
    addedAt: Date.now(),
  }
}

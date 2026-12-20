// 发现页数据层：借鉴 LinPlayer「聚合视图」与 NipaPlay「番剧管理」，
// 全部基于本地已入库条目与观看记录，不依赖外部榜单 API，也不虚构内容。
import type { LibraryItem } from './config'

export type PlaybackMap = Record<string, { positionMs: number; durationMs: number; played: boolean; favorite: boolean }>

export interface DiscoverData {
  pick: LibraryItem | null
  topRated: LibraryItem[]
  recent: LibraryItem[]
  favorites: LibraryItem[]
  history: LibraryItem[]
  continueWatching: LibraryItem[]
  genres: { label: string; items: LibraryItem[] }[]
  counts: { total: number; watched: number; favorites: number }
}

const byAdded = (a: LibraryItem, b: LibraryItem) => (b.addedAt || 0) - (a.addedAt || 0)
const byRating = (a: LibraryItem, b: LibraryItem) => (b.rating || 0) - (a.rating || 0) || byAdded(a, b)

/** 当天稳定的推荐（同一天多次进入不会跳变） */
function dailyPick(items: LibraryItem[], now: number): LibraryItem | null {
  const pool = items.filter((x) => x.rating || x.poster || x.backdrop)
  const source = pool.length ? pool : items
  if (!source.length) return null
  const day = Math.floor(now / 86400000)
  let h = day
  for (const ch of String(source.length)) h = (h * 31 + ch.charCodeAt(0)) >>> 0
  return source[h % source.length]
}

export function buildDiscover(items: LibraryItem[], playback: PlaybackMap = {}, now = Date.now()): DiscoverData {
  const uniq = [...new Map(items.map((i) => [i.id, i])).values()]
  const favorites = uniq.filter((i) => playback[i.id]?.favorite).sort(byAdded)
  const withPos = uniq.filter((i) => (playback[i.id]?.positionMs || 0) > 0)
  const history = [...withPos].sort((a, b) => (b.addedAt || 0) - (a.addedAt || 0))
  const continueWatching = withPos
    .filter((i) => {
      const p = playback[i.id]
      return p.durationMs > 0 && p.positionMs / p.durationMs < 0.95
    })
    .sort((a, b) => (playback[b.id]?.positionMs || 0) - (playback[a.id]?.positionMs || 0))

  const genreMap = new Map<string, LibraryItem[]>()
  for (const it of uniq) {
    for (const g of it.genres?.length ? it.genres : [it.kind === 'episode' ? '剧集' : '电影']) {
      const list = genreMap.get(g) || []
      list.push(it)
      genreMap.set(g, list)
    }
  }
  const genres = [...genreMap.entries()]
    .map(([label, list]) => ({ label, items: list.sort(byRating).slice(0, 12) }))
    .sort((a, b) => b.items.length - a.items.length)
    .slice(0, 6)

  return {
    pick: dailyPick(uniq, now),
    topRated: [...uniq].filter((i) => i.rating).sort(byRating).slice(0, 12),
    recent: [...uniq].sort(byAdded).slice(0, 12),
    favorites: favorites.slice(0, 12),
    history: history.slice(0, 12),
    continueWatching: continueWatching.slice(0, 12),
    genres,
    counts: {
      total: uniq.length,
      watched: uniq.filter((i) => playback[i.id]?.played).length,
      favorites: favorites.length,
    },
  }
}

export type DiscoverTab = '推荐' | '高分' | '收藏' | '观看历史'
export const DISCOVER_TABS: DiscoverTab[] = ['推荐', '高分', '收藏', '观看历史']

export function tabItems(data: DiscoverData, tab: DiscoverTab): LibraryItem[] {
  switch (tab) {
    case '高分': return data.topRated
    case '收藏': return data.favorites
    case '观看历史': return data.history
    default: return data.recent
  }
}

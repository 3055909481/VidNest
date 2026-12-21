// 首页选片与分类聚合：按服务器/网盘条目的真实 genres 生成分类行（对齐 VidHub / Emby 分类视图）；
// 剧集按剧（showId / 剧名）去重，一部剧在分类行与全量页只出现一张卡；无任何 genres 时回退「电影 / 电视剧」。
import type { LibraryItem } from './config'

export interface GenreRow { name: string; items: LibraryItem[] }

/** 条目的主分类：取第一个非空 genres；无分类时回落到 电影 / 剧集 */
export function primaryGenre(it: LibraryItem): string {
  const g = (it.genres ?? []).map((x) => (typeof x === 'string' ? x.trim() : '')).find(Boolean)
  return g || (it.kind === 'episode' ? '剧集' : '电影')
}

const kindKey = (it: LibraryItem): string => (it.kind === 'episode' ? 'episode' : 'movie')

const byQuality = (a: LibraryItem, b: LibraryItem): number =>
  (Number(!!b.poster) - Number(!!a.poster))
  || ((b.rating || 0) - (a.rating || 0))
  || (b.addedAt || 0) - (a.addedAt || 0)

/** 浏览用去重键：同一部剧（多个 Episode）合并为一张卡；电影按自身 id */
export function browseKeyOf(it: LibraryItem): string {
  if (it.kind === 'episode') {
    const show = (it.showId || '').trim()
    if (show) return `show:${show}`
    const t = (it.title || '').trim()
    if (t) return `show:${t}`
  }
  return `item:${it.id}`
}

function prefer(a: LibraryItem, b: LibraryItem): boolean {
  const pa = a.poster ? 1 : 0, pb = b.poster ? 1 : 0
  if (pa !== pb) return pa > pb
  const ra = a.rating || 0, rb = b.rating || 0
  if (ra !== rb) return ra > rb
  if (a.kind === 'episode' && b.kind === 'episode') {
    const sa = (a.season ?? 1) * 1000 + (a.episode ?? 0)
    const sb = (b.season ?? 1) * 1000 + (b.episode ?? 0)
    if (sa !== sb) return sa < sb
  }
  return (a.addedAt || 0) > (b.addedAt || 0)
}

/** 浏览列表去重（剧集一剧一卡）并按质量排序 */
export function dedupeBrowseItems(items: LibraryItem[], limit?: number): LibraryItem[] {
  const map = new Map<string, LibraryItem>()
  for (const it of items) {
    const k = browseKeyOf(it)
    const cur = map.get(k)
    if (!cur || prefer(it, cur)) map.set(k, it)
  }
  const out = [...map.values()].sort(byQuality)
  return limit != null && out.length > limit ? out.slice(0, limit) : out
}

const PRIORITY_GENRE = /电影|电视剧|剧集|动画|动漫|纪录|纪实|综艺|少儿|儿童|体育|演唱|短剧|学习|演出|戏曲|教育/
const genreRank = (name: string): number => (/电影|电视剧|剧集/.test(name) ? 0 : (PRIORITY_GENRE.test(name) ? 1 : 2))

/** 分类行：按条目真实 genres 聚合，剧集一剧一卡；无任何 genres 时回退 电影 / 电视剧 */
export function buildGenreRows(items: LibraryItem[], maxRows = 16): GenreRow[] {
  if (!items.length) return []
  const reps = new Map<string, LibraryItem>()
  const genresByKey = new Map<string, Set<string>>()
  for (const it of items) {
    const k = browseKeyOf(it)
    const cur = reps.get(k)
    if (!cur || prefer(it, cur)) reps.set(k, it)
    let set = genresByKey.get(k)
    if (!set) { set = new Set(); genresByKey.set(k, set) }
    for (const g of it.genres || []) {
      const n = (typeof g === 'string' ? g : '').trim()
      if (n) set.add(n)
    }
  }
  const hasGenre = [...genresByKey.values()].some((s) => s.size > 0)
  if (!hasGenre) {
    const movies = dedupeBrowseItems(items.filter((i) => i.kind !== 'episode'))
    const shows = dedupeBrowseItems(items.filter((i) => i.kind === 'episode'))
    const rows: GenreRow[] = []
    if (movies.length) rows.push({ name: '电影', items: movies })
    if (shows.length) rows.push({ name: '电视剧', items: shows })
    return rows
  }
  const byGenre = new Map<string, LibraryItem[]>()
  for (const [k, set] of genresByKey) {
    const it = reps.get(k)!
    for (const g of set) {
      const arr = byGenre.get(g)
      if (arr) arr.push(it)
      else byGenre.set(g, [it])
    }
  }
  const rows: GenreRow[] = [...byGenre.entries()]
    .map(([name, list]) => ({ name, items: list.sort(byQuality) }))
  rows.sort((a, b) => {
    const ra = genreRank(a.name), rb = genreRank(b.name)
    if (ra !== rb) return ra - rb
    return b.items.length - a.items.length || a.name.localeCompare(b.name, 'zh-CN')
  })
  return maxRows > 0 && rows.length > maxRows ? rows.slice(0, maxRows) : rows
}

/** Hero 轮播候选：按「前两个分类 + 类型」分组，每组先取评分最高的；不足再按质量补足（剧集已去重） */
export function pickHeroes(items: LibraryItem[], limit = 5): LibraryItem[] {
  if (!limit || !items.length) return []
  const unique = dedupeBrowseItems(items)
  const withArt = unique.filter((i) => i.poster || i.backdrop)
  const src = withArt.length ? withArt : unique
  const byKey = new Map<string, LibraryItem>()
  for (const it of src) {
    const gs = (it.genres ?? []).map((g) => (typeof g === 'string' ? g.trim() : '')).filter(Boolean)
    const key = `${gs.slice(0, 2).join('·') || '未分类'}|${kindKey(it)}`
    const cur = byKey.get(key)
    if (!cur || (it.rating || 0) > (cur.rating || 0)) byKey.set(key, it)
  }
  const picked = [...byKey.values()].sort(byQuality).slice(0, limit)
  if (picked.length < limit) {
    const seen = new Set(picked.map((i) => i.id))
    for (const it of [...src].sort(byQuality)) {
      if (picked.length >= limit) break
      if (seen.has(it.id)) continue
      picked.push(it)
      seen.add(it.id)
    }
  }
  return picked
}

/** 首页行：按「主分类 + 类型」分组，组间轮转取片；大分类优先轮转，组内按质量排序（剧集已去重） */
export function homeRowItems(items: LibraryItem[], limit = 14): LibraryItem[] {
  if (!limit || !items.length) return []
  const unique = dedupeBrowseItems(items)
  const groups = new Map<string, LibraryItem[]>()
  for (const it of unique) {
    const key = `${primaryGenre(it)}|${kindKey(it)}`
    const arr = groups.get(key)
    if (arr) arr.push(it)
    else groups.set(key, [it])
  }
  for (const arr of groups.values()) arr.sort(byQuality)
  const lists = [...groups.entries()]
    .sort((a, b) => b[1].length - a[1].length || a[0].localeCompare(b[0]))
    .map((x) => x[1])
  const out: LibraryItem[] = []
  for (let round = 0; out.length < limit; round++) {
    let progressed = false
    for (const arr of lists) {
      const it = arr[round]
      if (!it) continue
      out.push(it)
      progressed = true
      if (out.length >= limit) break
    }
    if (!progressed) break
  }
  return out
}

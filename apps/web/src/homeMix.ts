// 首页分类行与选片：
// 1. 优先按「媒体库」分行（Emby/Jellyfin 的 Views/媒体库、Plex 的 libraries，即 VidHub 首页的 动画电影 / 华语电影 / 国产剧 等）；
// 2. 只有一个/没有媒体库时，用服务器标签（Emby Tags / Plex Label，过滤画质/字幕等技术标签）分行；
// 3. 仍不足时回退到条目自带的真实 genres 聚合，最后才回退「电影 / 电视剧」。
// 剧集按剧（showId / 剧名）去重，一部剧在分类行与全量页只出现一张卡。
import type { LibraryItem } from './config'

export type CategorySource = 'library' | 'tag' | 'genre'
export interface GenreRow { name: string; items: LibraryItem[]; source: CategorySource }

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

/** 技术性标签（画质 / 字幕 / 音轨等），不作为首页分类行 */
const TECHNICAL_TAG = /^(4k|8k|2160[pi]?|1080[pi]?|720[pi]?|480[pi]?|hdr|hdr10\+?|dv|dolby(\s?vision)?|atmos|dts(-hd)?|truehd|hevc|avc|x264|x265|h\.?264|h\.?265|remux|bluray|blu-?ray|web-?dl|webrip|hdtv|中字|双语|中英|国粤|双音轨|原盘|高清|超清|蓝光|杜比|特效字幕|内封|外挂|国配|台配|粤语|国语|英语|日语|韩语|合集)$/i

/** 按真实 genres 聚合（原分类行逻辑，作为媒体库/标签不足时的兜底） */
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
    if (movies.length) rows.push({ name: '电影', items: movies, source: 'genre' })
    if (shows.length) rows.push({ name: '电视剧', items: shows, source: 'genre' })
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
    .map(([name, list]) => ({ name, items: list.sort(byQuality), source: 'genre' as const }))
  rows.sort((a, b) => {
    const ra = genreRank(a.name), rb = genreRank(b.name)
    if (ra !== rb) return ra - rb
    return b.items.length - a.items.length || a.name.localeCompare(b.name, 'zh-CN')
  })
  return maxRows > 0 && rows.length > maxRows ? rows.slice(0, maxRows) : rows
}

/** 按服务器标签聚合（至少 2 个条目的标签才算一类，过滤画质/字幕等技术标签） */
function buildTagRows(items: LibraryItem[], maxRows: number): GenreRow[] {
  const byTag = new Map<string, Map<string, LibraryItem>>()
  for (const it of items) {
    const key = browseKeyOf(it)
    for (const raw of it.tags || []) {
      const tag = (typeof raw === 'string' ? raw : '').trim()
      if (!tag || TECHNICAL_TAG.test(tag)) continue
      let m = byTag.get(tag)
      if (!m) { m = new Map(); byTag.set(tag, m) }
      const cur = m.get(key)
      if (!cur || prefer(it, cur)) m.set(key, it)
    }
  }
  return [...byTag.entries()]
    .filter(([, m]) => m.size >= 2)
    .map(([name, m]) => ({ name, items: [...m.values()].sort(byQuality), source: 'tag' as const }))
    .sort((a, b) => b.items.length - a.items.length || a.name.localeCompare(b.name, 'zh-CN'))
    .slice(0, maxRows)
}

/**
 * 首页分类行（对齐 VidHub）：
 * - 媒体库 ≥ 2 个（如 动画电影 / 华语电影 / 外语电影 / 国产剧 / 欧美剧）：一库一行，按库顺序；
 * - 否则标签 ≥ 2 类：按标签分行；
 * - 否则回退真实 genres（动画 / 纪录片 / 剧情…），最后「电影 / 电视剧」。
 * 返回的 items 为该分类全量（已去重、按质量排序），展示层自行截断。
 */
export function buildCategoryRows(items: LibraryItem[], maxRows = 24): GenreRow[] {
  if (!items.length) return []
  const libs = new Map<string, { order: number; items: Map<string, LibraryItem> }>()
  for (const it of items) {
    const lib = (it.libraryName || '').trim()
    if (!lib) continue
    let row = libs.get(lib)
    if (!row) { row = { order: Number.POSITIVE_INFINITY, items: new Map() }; libs.set(lib, row) }
    const ord = typeof it.libraryOrder === 'number' ? it.libraryOrder : Number.POSITIVE_INFINITY
    if (ord < row.order) row.order = ord
    const key = browseKeyOf(it)
    const cur = row.items.get(key)
    if (!cur || prefer(it, cur)) row.items.set(key, it)
  }
  if (libs.size >= 2) {
    // 媒体库（库文件夹名）与影片类型 genres 并存：库分类在前作入口，类型分类紧随其后，不再因存在多个库就吞掉丰富的类型分类
    const libRows = [...libs.entries()].map(([name, r]) => ({
      name, source: 'library' as const, order: r.order, items: [...r.items.values()].sort(byQuality),
    }))
    libRows.sort((a, b) => (a.order - b.order) || (b.items.length - a.items.length) || a.name.localeCompare(b.name, 'zh-CN'))
    const libNames = new Set(libRows.map((r) => r.name))
    const gRows = buildGenreRows(items, maxRows).filter((r) => !libNames.has(r.name))
    const libPart = libRows.slice(0, Math.min(libRows.length, 12)).map(({ name, source, items }) => ({ name, source, items }))
    const genrePart = gRows.slice(0, maxRows)
    return [...libPart, ...genrePart]
  }
  const tagRows = buildTagRows(items, maxRows)
  if (tagRows.length >= 2) return tagRows
  return buildGenreRows(items, maxRows)
}

/** 首页顶部「媒体库 / 分类」磁贴行：只使用一级媒体库（library）或精选标签（tag），绝不混入剧情/动作/喜剧等 genres 二级类型 */
export function buildCategoryTiles(rows: GenreRow[], limit = 18): GenreRow[] {
  return rows.filter((r) => r.source === 'library' || r.source === 'tag').slice(0, Math.max(0, limit))
}

/** 分类全量页取数：按分类来源（媒体库 / 标签 / genres）筛选并去重 */
export function categoryBrowseItems(items: LibraryItem[], name: string, source: CategorySource = 'genre'): LibraryItem[] {
  const target = (name || '').trim()
  if (!target) return []
  if (source === 'library') {
    return dedupeBrowseItems(items.filter((i) => (i.libraryName || '').trim() === target))
  }
  if (source === 'tag') {
    return dedupeBrowseItems(items.filter((i) => (i.tags || []).some((t) => (typeof t === 'string' ? t : '').trim() === target)))
  }
  return dedupeBrowseItems(items.filter((i) => (i.genres || []).some((g) => (typeof g === 'string' ? g : '').trim() === target)))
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

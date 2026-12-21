// 首页选片：让 Hero 与「我的媒体」跨分类/类型轮转，避免单一分类（例如整库动画）占据全部首屏位置。
import type { LibraryItem } from './config'

/** 条目的主分类：取第一个非空 genres；无分类时回落到 电影 / 剧集 */
export function primaryGenre(it: LibraryItem): string {
  const g = (it.genres ?? []).map((x) => (typeof x === 'string' ? x.trim() : '')).find(Boolean)
  return g || (it.kind === 'episode' ? '剧集' : '电影')
}

const kindKey = (it: LibraryItem): string => (it.kind === 'episode' ? 'episode' : 'movie')

const byQuality = (a: LibraryItem, b: LibraryItem): number =>
  (Number(!!b.poster) - Number(!!a.poster))
  || ((b.rating || 0) - (a.rating || 0))
  || ((b.addedAt || 0) - (a.addedAt || 0))

/** Hero 轮播候选：按「前两个分类 + 类型」分组，每组先取评分最高的；不足再按质量补足 */
export function pickHeroes(items: LibraryItem[], limit = 5): LibraryItem[] {
  if (!limit || !items.length) return []
  const withArt = items.filter((i) => i.poster || i.backdrop)
  const src = withArt.length ? withArt : items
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

/** 首页行：按「主分类 + 类型」分组，组间轮转取片；大分类优先轮转，组内按质量排序 */
export function homeRowItems(items: LibraryItem[], limit = 14): LibraryItem[] {
  if (!limit || !items.length) return []
  const groups = new Map<string, LibraryItem[]>()
  for (const it of items) {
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

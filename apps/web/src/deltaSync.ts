// 增量同步纯逻辑：库指纹读写、服务器条目内容级 diff（复用未变引用）、文件源未变文件免重复刮削
import type { LibraryItem } from './config'

/** 决定海报/详情展示内容的指纹：未变化则复用本地旧对象（保留 addedAt、引用与海报 URL，避免重排重载） */
export function itemContentKey(it: LibraryItem): string {
  const gs = [...(it.genres || [])].sort().join(',')
  const ts = [...(it.tags || [])].sort().join(',')
  const mi = it.mediaInfo
  const miKey = mi
    ? [mi.resolution || '', mi.videoCodec || '', mi.videoRange || '', mi.audioCodec || '', mi.audioChannels || '', mi.bitrate || '', mi.container || ''].join('/')
    : ''
  return [
    it.title || '', it.seriesTitle || '', it.episodeTitle || '',
    it.season ?? '', it.episode ?? '', it.year ?? '', it.rating ?? '',
    it.poster || '', it.backdrop || '', it.thumb || '', (it.overview || '').slice(0, 300),
    // path/name/kind/mediaSourceId 影响播放地址，必须纳入内容指纹，否则文件改名/换源后仍复用旧对象播错地址
    it.path || '', it.name || '', it.kind || '', it.mediaSourceId || '',
    it.size || 0, it.libraryName || '', it.libraryOrder ?? '', gs, ts, miKey,
  ].join('|')
}

export interface DeltaStats { added: number; updated: number; removed: number; reused: number }

/**
 * 服务器条目增量合并：
 * - 仅处理 sourceId 所属条目，其他来源原样保留；
 * - 同 id 且内容未变 → 复用旧对象引用（保留原 addedAt）；内容变化 → 更新但保留旧 addedAt 与已按需加载的演职人员；
 * - 仅当 complete === true（服务器全量拉取完整无失败）时才移除本次未返回的旧条目，部分失败绝不误删。
 */
export function mergeServerItemsDelta(
  existingAll: LibraryItem[],
  freshServer: LibraryItem[],
  sourceId: string,
  complete: boolean,
): { items: LibraryItem[]; stats: DeltaStats } {
  const others: LibraryItem[] = []
  const oldMap = new Map<string, LibraryItem>()
  for (const it of existingAll) {
    if (it.sourceId === sourceId) { if (!oldMap.has(it.id)) oldMap.set(it.id, it) }
    else others.push(it)
  }
  const stats: DeltaStats = { added: 0, updated: 0, removed: 0, reused: 0 }
  const seen = new Set<string>()
  const mergedFresh: LibraryItem[] = []
  for (const fresh of freshServer) {
    if (seen.has(fresh.id)) continue
    seen.add(fresh.id)
    const prev = oldMap.get(fresh.id)
    if (!prev) {
      stats.added++
      mergedFresh.push({ ...fresh, addedAt: fresh.addedAt || Date.now() })
    } else if (itemContentKey(prev) === itemContentKey(fresh)) {
      stats.reused++
      mergedFresh.push(prev)
    } else {
      stats.updated++
      mergedFresh.push({
        ...fresh,
        addedAt: prev.addedAt || fresh.addedAt || Date.now(),
        ...(fresh.castMembers?.length ? {} : (prev.castMembers?.length ? { castMembers: prev.castMembers } : {})),
        ...(fresh.cast?.length ? {} : (prev.cast?.length ? { cast: prev.cast } : {})),
      })
    }
  }
  const leftovers: LibraryItem[] = []
  if (!complete) {
    for (const [id, oldIt] of oldMap) {
      if (!seen.has(id)) leftovers.push(oldIt)
    }
  } else {
    stats.removed = oldMap.size - [...seen].filter(id => oldMap.has(id)).length
  }
  return { items: [...others, ...mergedFresh, ...leftovers], stats }
}

/** 文件源按 path + size 分类：大小未变的已存在文件直接复用本地已刮削条目，只有新文件/大小变化文件需要重新刮削 */
export function partitionFilesDelta(
  existingForSource: LibraryItem[],
  videos: Array<{ path: string; name: string; size: number }>,
): { orderedKeys: string[]; reuseByPath: Map<string, LibraryItem>; toScrape: Array<{ path: string; name: string; size: number }>; removed: number } {
  const oldByPath = new Map<string, LibraryItem>()
  for (const it of existingForSource) if (!oldByPath.has(it.path)) oldByPath.set(it.path, it)
  const reuseByPath = new Map<string, LibraryItem>()
  const toScrape: Array<{ path: string; name: string; size: number }> = []
  const orderedKeys: string[] = []
  // 空结果保护：NAS/WebDAV 暂时不可达或目录挂载异常返回空列表时，保留本地已有条目（全量复用引用），绝不整源清空
  if (videos.length === 0) {
    for (const [p, prev] of oldByPath) {
      orderedKeys.push(p)
      reuseByPath.set(p, prev)
    }
    return { orderedKeys, reuseByPath, toScrape, removed: 0 }
  }
  const seenPaths = new Set<string>()
  for (const v of videos) {
    if (seenPaths.has(v.path)) continue
    seenPaths.add(v.path)
    orderedKeys.push(v.path)
    const prev = oldByPath.get(v.path)
    const sizeSame = !v.size || !prev?.size || prev.size === v.size
    if (prev && sizeSame) reuseByPath.set(v.path, prev)
    else toScrape.push(v)
  }
  const removed = videos.length === 0 ? 0 : existingForSource.filter(it => !seenPaths.has(it.path)).length
  return { orderedKeys, reuseByPath, toScrape, removed }
}

/** 按 orderedKeys 把「复用条目 + 新刮削条目」还原成与文件列表一致的稳定顺序（引用不变触发零无效重渲染） */
export function assembleFileItems(orderedKeys: string[], reuseByPath: Map<string, LibraryItem>, scraped: LibraryItem[]): LibraryItem[] {
  const scrapedByPath = new Map<string, LibraryItem>()
  for (const it of scraped) if (!scrapedByPath.has(it.path)) scrapedByPath.set(it.path, it)
  const out: LibraryItem[] = []
  for (const k of orderedKeys) {
    const r = reuseByPath.get(k) || scrapedByPath.get(k)
    if (r) out.push(r)
  }
  return out
}

// ---------- 服务器库指纹持久化（localStorage 极小占用） ----------

const FP_KEY = 'vidnest-server-fp'

export function readServerFp(id: string): string | null {
  try {
    if (typeof localStorage === 'undefined') return null
    const all = JSON.parse(localStorage.getItem(FP_KEY) || '{}') as Record<string, string>
    return typeof all[id] === 'string' ? all[id] : null
  } catch { return null }
}

export function writeServerFp(id: string, fp: string | null | undefined): void {
  if (!fp) return
  try {
    if (typeof localStorage === 'undefined') return
    const all = JSON.parse(localStorage.getItem(FP_KEY) || '{}') as Record<string, string>
    all[id] = fp
    localStorage.setItem(FP_KEY, JSON.stringify(all))
  } catch { /* 忽略配额异常 */ }
}

/** 删除已移除服务器的库指纹，防止 localStorage 残留无效键 */
export function deleteServerFp(ids: string | string[]): void {
  const list = Array.isArray(ids) ? ids : [ids]
  if (!list.length) return
  try {
    if (typeof localStorage === 'undefined') return
    const all = JSON.parse(localStorage.getItem(FP_KEY) || '{}') as Record<string, string>
    let changed = false
    for (const id of list) {
      if (id in all) { delete all[id]; changed = true }
    }
    if (changed) localStorage.setItem(FP_KEY, JSON.stringify(all))
  } catch { /* 忽略 */ }
}

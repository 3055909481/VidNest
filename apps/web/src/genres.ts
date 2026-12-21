// 分类筛选规则（纯函数）：首页「动画 / 纪录片 / 综艺」按条目 genres 匹配，
// 同时兼容 Emby/Jellyfin 中文标签与 Plex/TMDB 英文标签（大小写不敏感）。

export const GENRE_SECTION_RULES: Record<string, RegExp> = {
  animation: /动画|动漫|Animation|Anime/i,
  documentary: /纪录|纪实|Documentary/i,
  variety: /综艺|Reality|Variety/i,
}

export type GenreSectionId = keyof typeof GENRE_SECTION_RULES

/** 条目的 genres 是否命中指定分类（无 genres 一律不命中，不做误判） */
export function matchesGenreSection(genres: string[] | undefined, id: string): boolean {
  const rule = GENRE_SECTION_RULES[id]
  if (!rule || !genres?.length) return false
  return genres.some((g) => typeof g === 'string' && rule.test(g))
}

/** 归一化分类标签：去空白、去重、保留原始名称 */
export function normalizeGenres(list: unknown): string[] {
  if (!Array.isArray(list)) return []
  const seen = new Set<string>()
  const out: string[] = []
  for (const raw of list) {
    if (typeof raw !== 'string') continue
    const name = raw.trim()
    if (!name || seen.has(name)) continue
    seen.add(name)
    out.push(name)
  }
  return out
}

// Emby 服务器图标库：兼容 Fileball / Senplayer / QuanX 图标包 JSON。
// 内置三套图标源（离歌优先、白糖、Gikerwan），每次启动自动拉取合并并按名称/URL 去重（重复项以离歌为准）。
// 默认经 ghfast.top 加速；读取失败会自动回退 raw.githubusercontent.com 直连。
export interface IconPackEntry { name: string; url: string }
export interface IconPackInfo { name: string; description?: string; icons: IconPackEntry[] }
export interface IconSource { name: string; url: string }

const GHFAST = 'https://ghfast.top/'
const RAW = 'https://raw.githubusercontent.com/'
const LEGACY_COLLECTION_MARKER = 'RebornQ/Emby-icon-collection'

/** 内置图标源（按优先级排序：离歌 > 白糖 > Gikerwan，合并去重时重复项以离歌为准） */
export const DEFAULT_ICON_SOURCES: IconSource[] = [
  {
    name: '离歌 · Emby 图标库 (@ligeicon)',
    url: GHFAST + 'https://raw.githubusercontent.com/lige47/QuanX-icon-rule/refs/heads/main/lige-emby-icon.json',
  },
  {
    name: '白糖 · 圆形图标库 (@baiitang)',
    url: GHFAST + 'https://raw.githubusercontent.com/baiitang/Sakura/main/Fileball/Yuan/tubiao.json',
  },
  {
    name: 'Gikerwan · 图标合集 (@Gikerwan)',
    url: GHFAST + 'https://raw.githubusercontent.com/ginibond/ginibond/main/Icons/collection/tubiao.json',
  },
]

const SOURCES_KEY = 'vidnest-icon-sources'
const MERGED_CACHE_KEY = 'vidnest-merged-icons-v1'

let mergedMemoryCache: IconPackInfo | null = null

function sanitizeSources(raw: unknown): IconSource[] {
  if (!Array.isArray(raw)) return []
  const out: IconSource[] = []
  const seen = new Set<string>()
  for (const x of raw) {
    if (!x || typeof x !== 'object') continue
    const o = x as Record<string, unknown>
    const url = typeof o.url === 'string' ? o.url.trim() : ''
    if (!/^https?:\/\//i.test(url) || seen.has(url)) continue
    seen.add(url)
    out.push({ name: (typeof o.name === 'string' && o.name.trim()) || `图标源 ${out.length + 1}`, url })
  }
  return out
}

function canonicalIconUrl(url: string): string {
  const u = (url || '').trim()
  return u.startsWith(GHFAST + RAW) ? u.slice(GHFAST.length) : u
}

/** 读取用户配置的图标源列表（localStorage）；若检测到旧版 RebornQ 预设则自动迁移到新版三套内置源（保留用户自定义源） */
export function loadIconSources(): IconSource[] {
  try {
    const saved = sanitizeSources(JSON.parse(localStorage.getItem(SOURCES_KEY) || 'null'))
    if (saved.length) {
      const hasLegacy = saved.some((s) => s.url.includes(LEGACY_COLLECTION_MARKER))
      if (!hasLegacy) return saved
      const custom = saved.filter((s) => !s.url.includes(LEGACY_COLLECTION_MARKER))
      const defaultCanon = new Set(DEFAULT_ICON_SOURCES.map((s) => canonicalIconUrl(s.url)))
      const migrated = [
        ...DEFAULT_ICON_SOURCES.map((x) => ({ ...x })),
        ...custom.filter((s) => !defaultCanon.has(canonicalIconUrl(s.url))),
      ]
      saveIconSources(migrated)
      return migrated
    }
  } catch { /* 忽略损坏配置 */ }
  return DEFAULT_ICON_SOURCES.map((x) => ({ ...x }))
}

export function saveIconSources(list: IconSource[]): void {
  try {
    const clean = sanitizeSources(list)
    if (clean.length) localStorage.setItem(SOURCES_KEY, JSON.stringify(clean))
    else localStorage.removeItem(SOURCES_KEY)
  } catch { /* 存储受限 */ }
}

export function resetIconSources(): IconSource[] {
  try { localStorage.removeItem(SOURCES_KEY) } catch { /* 忽略 */ }
  return DEFAULT_ICON_SOURCES.map((x) => ({ ...x }))
}

/** ghfast 代理 ↔ raw 直连互转；其他地址返回空串（无备用地址） */
export function alternateIconUrl(url: string): string {
  const u = (url || '').trim()
  if (u.startsWith(GHFAST + RAW)) return u.slice(GHFAST.length)
  if (u.startsWith(RAW)) return GHFAST + u
  return ''
}

/** 归一化图标/服务器名称用于去重与自动匹配（去扩展名、空白、符号、emoji 等，保留中英文与数字） */
export function normalizeIconKey(raw: string): string {
  return (raw || '')
    .trim()
    .replace(/\.(png|jpe?g|webp|gif|svg|ico)$/i, '')
    .replace(/^emby\s*[·•:\-|/]+\s*/i, '')
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, '')
}

/** 解析图标包 JSON：支持 {name, icons:[{name,url}]}、[{name,url}] 及 { 名称: URL } 映射 */
export function parseIconPack(text: string, fallbackName = '图标库'): IconPackInfo {
  let data: unknown
  try { data = JSON.parse(text) } catch { throw new Error('图标源不是有效的 JSON') }
  const out: IconPackEntry[] = []
  const seen = new Set<string>()
  const push = (name: unknown, url: unknown) => {
    const u = typeof url === 'string' ? url.trim() : ''
    if (!/^https?:\/\//i.test(u) || seen.has(u)) return
    seen.add(u)
    const n = typeof name === 'string' && name.trim() ? name.trim() : `图标 ${out.length + 1}`
    out.push({ name: n, url: u })
  }
  if (Array.isArray(data)) {
    for (const e of data) {
      if (!e || typeof e !== 'object') continue
      const o = e as Record<string, unknown>
      push(o.name ?? o.title ?? o.label, o.url ?? o.icon ?? o.link)
    }
  } else if (data && typeof data === 'object') {
    const o = data as Record<string, unknown>
    const arr = o.icons ?? o.items ?? o.data
    if (Array.isArray(arr)) {
      for (const e of arr) {
        if (e && typeof e === 'object') {
          const x = e as Record<string, unknown>
          push(x.name ?? x.title ?? x.label, x.url ?? x.icon ?? x.link)
        } else if (typeof e === 'string') push(undefined, e)
      }
    } else if (!arr) {
      for (const [k, v] of Object.entries(o)) if (typeof v === 'string') push(k, v)
    }
  }
  if (!out.length) throw new Error('图标源里没有可用图标（需要 name / url 列表）')
  const obj = data && typeof data === 'object' && !Array.isArray(data) ? (data as Record<string, unknown>) : null
  return {
    name: typeof obj?.name === 'string' && obj.name.trim() ? obj.name.trim() : fallbackName,
    description: typeof obj?.description === 'string' ? obj.description : undefined,
    icons: out,
  }
}

/**
 * 合并多个图标包并按归一化名称与 URL 去重：
 * 按传入顺序保留首次出现的图标，因此将「离歌」排在首位即可保证重复项以离歌为准。
 */
export function mergeIconPacks(packs: IconPackInfo[], mergedName = '合并图标库（离歌优先）'): IconPackInfo {
  const icons: IconPackEntry[] = []
  const seenNames = new Set<string>()
  const seenUrls = new Set<string>()
  for (const pack of packs) {
    for (const entry of pack.icons) {
      const url = (entry.url || '').trim()
      if (!/^https?:\/\//i.test(url)) continue
      const canonUrl = canonicalIconUrl(url).toLowerCase()
      if (seenUrls.has(canonUrl)) continue
      const nameKey = normalizeIconKey(entry.name)
      if (nameKey && seenNames.has(nameKey)) continue
      seenUrls.add(canonUrl)
      if (nameKey) seenNames.add(nameKey)
      icons.push({ name: entry.name.trim(), url })
    }
  }
  return {
    name: mergedName,
    description: '已自动合并去重 · 重复项以离歌为准',
    icons,
  }
}

async function defaultIconLoader(url: string): Promise<string> {
  const { fetchRemoteText } = await import('./connectors')
  return fetchRemoteText(url)
}

/** 加载单个图标源：先请求给定地址，失败时在 ghfast 代理 / raw 直连间切换重试 */
export async function loadIconPack(
  sourceUrl: string,
  loader: (url: string) => Promise<string> = defaultIconLoader,
): Promise<IconPackInfo> {
  const url = (sourceUrl || '').trim()
  if (!/^https?:\/\//i.test(url)) throw new Error('图标源需要 http(s) 地址')
  const alt = alternateIconUrl(url)
  const candidates = alt ? [url, alt] : [url]
  const errors: string[] = []
  for (const u of candidates) {
    try {
      return parseIconPack(await loader(u), '图标库')
    } catch (e) {
      errors.push(`${u.startsWith(GHFAST) ? '加速代理' : '直连'}加载失败：${String((e as Error)?.message || e).slice(0, 80)}`)
    }
  }
  throw new Error(errors.join('；') || '加载图标源失败')
}

/** 读取本机缓存的合并去重图标列表（启动首屏 / 离线时立即可用） */
export function loadCachedMergedIcons(): IconPackEntry[] {
  if (mergedMemoryCache?.icons.length) return mergedMemoryCache.icons
  try {
    const raw = JSON.parse(localStorage.getItem(MERGED_CACHE_KEY) || 'null') as { icons?: unknown } | null
    if (raw && Array.isArray(raw.icons)) {
      const icons: IconPackEntry[] = []
      for (const e of raw.icons) {
        if (!e || typeof e !== 'object') continue
        const o = e as Record<string, unknown>
        const name = typeof o.name === 'string' ? o.name.trim() : ''
        const url = typeof o.url === 'string' ? o.url.trim() : ''
        if (name && /^https?:\/\//i.test(url)) icons.push({ name, url })
      }
      if (icons.length) {
        mergedMemoryCache = { name: '合并图标库（离歌优先）', description: '已自动合并去重 · 重复项以离歌为准', icons }
        return icons
      }
    }
  } catch { /* 忽略缓存损坏 */ }
  return []
}

function saveMergedCache(pack: IconPackInfo): void {
  mergedMemoryCache = pack
  try {
    localStorage.setItem(MERGED_CACHE_KEY, JSON.stringify({ updatedAt: Date.now(), icons: pack.icons }))
  } catch { /* 存储受限 */ }
}

/** 并行拉取全部图标源并按源顺序合并去重（离歌排在首位，重复项自动以离歌为准） */
export async function refreshMergedIconPack(
  sources: IconSource[] = loadIconSources(),
  loader: (url: string) => Promise<string> = defaultIconLoader,
): Promise<IconPackInfo> {
  const results = await Promise.allSettled(sources.map((s) => loadIconPack(s.url, loader)))
  const loaded: IconPackInfo[] = []
  for (const r of results) {
    if (r.status === 'fulfilled' && r.value.icons.length) loaded.push(r.value)
  }
  if (!loaded.length) {
    const cached = loadCachedMergedIcons()
    if (cached.length) {
      return { name: '合并图标库（离歌优先）', description: '当前使用本地缓存', icons: cached }
    }
    throw new Error('所有图标源均加载失败，请检查网络或稍后重试')
  }
  const merged = mergeIconPacks(loaded)
  saveMergedCache(merged)
  return merged
}

const GENERIC_SERVER_KEYS = new Set([
  'emby', 'jellyfin', 'plex', 'server', 'media', 'nas', 'fnos', 'feiniu',
  'http', 'https', 'www', 'com', 'net', 'org', 'cn', 'tv', 'me', 'cc', 'io', 'top', 'xyz', 'vip', 'app', 'live',
  'home', 'local', 'localhost', 'my', 'test', 'demo', 'video', 'movie', 'film', 'cloud',
])

function isMeaningfulKey(key: string): boolean {
  if (!key || GENERIC_SERVER_KEYS.has(key)) return false
  if (/^\d+$/.test(key)) return false
  const hasCjk = /[\u4e00-\u9fff]/.test(key)
  return hasCjk ? key.length >= 2 : key.length >= 2
}

function extractCandidateKeys(candidates: Array<string | undefined | null>): string[] {
  const keys: string[] = []
  const pushKey = (k: string) => {
    if (isMeaningfulKey(k) && !keys.includes(k)) keys.push(k)
  }
  for (const raw of candidates) {
    const s = (raw || '').trim()
    if (!s) continue
    // 域名场景：优先提取主干标签（如 emby.misakaf.org -> misakaf）
    if (/^[a-z0-9.-]+\.[a-z]{2,}$/i.test(s) && !/^\d+\.\d+\.\d+\.\d+$/.test(s)) {
      const parts = s.toLowerCase().split('.').filter((p) => p && !GENERIC_SERVER_KEYS.has(p))
      for (const p of parts) pushKey(normalizeIconKey(p))
    }
    const full = normalizeIconKey(s)
    pushKey(full)
    // 去掉常见的 "emby" 词缀再试一次（如 "终点站Emby" -> "终点站"）
    if (full.includes('emby') && full.length > 4) {
      pushKey(full.replace(/emby/g, ''))
    }
  }
  return keys
}

/**
 * 根据 Emby 服务器名称/别名/域名在已合并图标库中自动匹配最合适的图标：
 * 1. 精确归一化匹配优先
 * 2. 服务器名称包含图标名（取最长的图标名，避免误命中短词）
 * 3. 图标名包含服务器名称（取最短最贴合的图标名）
 */
export function matchServerIcon(
  candidates: Array<string | undefined | null>,
  icons: IconPackEntry[] = loadCachedMergedIcons(),
): string | undefined {
  if (!icons.length) return undefined
  const candKeys = extractCandidateKeys(candidates)
  if (!candKeys.length) return undefined

  const indexed = icons
    .map((entry) => ({ entry, key: normalizeIconKey(entry.name) }))
    .filter((x) => isMeaningfulKey(x.key))

  // 1. 精确匹配
  for (const ck of candKeys) {
    const exact = indexed.find((x) => x.key === ck)
    if (exact) return exact.entry.url
  }

  // 2. 服务器名包含图标名（优先最长图标名）
  let bestContained: { url: string; len: number } | null = null
  for (const ck of candKeys) {
    for (const item of indexed) {
      if (item.key.length < 2) continue
      if (ck.includes(item.key)) {
        if (!bestContained || item.key.length > bestContained.len) {
          bestContained = { url: item.entry.url, len: item.key.length }
        }
      }
    }
  }
  if (bestContained) return bestContained.url

  // 3. 图标名包含服务器名（优先最接近长度）
  let bestReverse: { url: string; len: number } | null = null
  for (const ck of candKeys) {
    if (ck.length < 2) continue
    for (const item of indexed) {
      if (item.key.includes(ck)) {
        if (!bestReverse || item.key.length < bestReverse.len) {
          bestReverse = { url: item.entry.url, len: item.key.length }
        }
      }
    }
  }
  return bestReverse?.url
}

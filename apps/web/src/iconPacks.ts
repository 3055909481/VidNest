// Emby 服务器图标库：兼容 Fileball / Senplayer 图标包 JSON（参考 RebornQ/Emby-icon-collection）。
// 默认图标源经 ghfast.top 加速；读取失败会自动回退 raw.githubusercontent.com 直连。
export interface IconPackEntry { name: string; url: string }
export interface IconPackInfo { name: string; description?: string; icons: IconPackEntry[] }
export interface IconSource { name: string; url: string }

const GHFAST = 'https://ghfast.top/'
const RAW = 'https://raw.githubusercontent.com/'
const PACK_RAW_BASE = 'https://raw.githubusercontent.com/RebornQ/Emby-icon-collection/refs/heads/main/'
const PACK_PROXY_BASE = GHFAST + PACK_RAW_BASE

export const DEFAULT_ICON_SOURCES: IconSource[] = [
  { name: '白糖 · 方形图标库', url: PACK_PROXY_BASE + 'baiitang/Sakura/Fileball/Fang/tubiao.json' },
  { name: '白糖 · 圆形图标库', url: PACK_PROXY_BASE + 'baiitang/Sakura/Fileball/Yuan/tubiao.json' },
  { name: 'Softlyx · 方形图标库', url: PACK_PROXY_BASE + 'Softlyx/Fileball/FANG/tubiao.json' },
  { name: 'Softlyx · 圆形图标库', url: PACK_PROXY_BASE + 'Softlyx/Fileball/YUAN/tubiao.json' },
  { name: 'Gikerwan 图标库', url: PACK_PROXY_BASE + 'ginibond/ginibond/Icons/emby/tubiao.json' },
  { name: '离歌 Emby 图标库', url: PACK_PROXY_BASE + 'lige47/QuanX-icon-rule/lige-emby-icon.json' },
]

const SOURCES_KEY = 'vidnest-icon-sources'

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

/** 读取用户配置的图标源列表（localStorage），无配置时用默认 Emby-icon-collection 预设 */
export function loadIconSources(): IconSource[] {
  try {
    const saved = sanitizeSources(JSON.parse(localStorage.getItem(SOURCES_KEY) || 'null'))
    if (saved.length) return saved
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

async function defaultIconLoader(url: string): Promise<string> {
  const { fetchRemoteText } = await import('./connectors')
  return fetchRemoteText(url)
}

/** 加载图标源：先请求给定地址，失败时在 ghfast 代理 / raw 直连间切换重试 */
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

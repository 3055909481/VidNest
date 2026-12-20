// P2 声明式自定义适配器：用 JSON 描述 HTTP 接口与字段映射，接入小众 / 私有媒体服务器。
// 只做模板渲染与字段提取，不执行任意脚本（避免 XSS 与云端同步带来的代码执行风险）。纯函数可测。
import type { MediaServer } from './config'
import type { VideoFile } from './connectors'

export type HttpMethod = 'GET' | 'POST'

export interface CustomAdapterSpec {
  name?: string
  login?: {
    path: string
    method?: HttpMethod
    body?: string
    contentType?: 'application/json' | 'application/x-www-form-urlencoded'
    tokenPath?: string
    tokenHeader?: string
    tokenPrefix?: string
  }
  libraries: {
    path: string
    listPath: string
    idPath?: string
    namePath?: string
  }
  items: {
    path: string
    listPath: string
    idPath?: string
    namePath?: string
    titlePath?: string
    yearPath?: string
    ratingPath?: string
    overviewPath?: string
    posterPath?: string
  }
  stream: { urlTemplate: string }
  image?: { urlTemplate?: string; header?: string }
  headers?: Record<string, string>
}

export interface BuiltRequest { url: string; method: HttpMethod; headers: Record<string, string>; body?: string }

const DEFAULT_TOKEN_PATHS = ['AccessToken', 'access_token', 'token', 'data.token', 'data.accessToken']

/** 渲染 {{key}} 模板；{{key|url}} 会做 URL 编码；未知变量原样保留 */
export function renderTemplate(tpl: string, vars: Record<string, string>): string {
  return String(tpl || '').replace(/\{\{\s*([\w.]+)\s*(?:\|\s*url\s*)?\}\}/g, (m, key: string) => {
    const encoded = /^\{\{\s*[\w.]+\s*\|\s*url\s*\}\}$/.test(m)
    if (!(key in vars)) return m
    return encoded ? encodeURIComponent(vars[key]) : vars[key]
  })
}

/** 点号 / 方括号路径取值：a.b[0].c */
export function getPath(obj: unknown, path: string | undefined): unknown {
  if (!path) return undefined
  const parts = path.replace(/\[(\d+)\]/g, '.$1').split('.').filter(Boolean)
  let cur: unknown = obj
  for (const p of parts) {
    if (cur === null || cur === undefined) return undefined
    if (Array.isArray(cur)) cur = cur[Number(p)]
    else if (typeof cur === 'object') cur = (cur as Record<string, unknown>)[p]
    else return undefined
  }
  return cur
}

function asArray(v: unknown): unknown[] {
  return Array.isArray(v) ? v : []
}

function str(v: unknown): string {
  return v === null || v === undefined ? '' : String(v)
}

/** 校验适配器配置；返回 null 表示通过 */
export function validateCustomAdapter(spec: unknown): string | null {
  if (!spec || typeof spec !== 'object') return '适配器配置必须是 JSON 对象'
  const s = spec as Partial<CustomAdapterSpec>
  if (s.login && !str(s.login.path).trim()) return '接口配置 login.path 不能为空'
  if (!s.libraries || typeof s.libraries !== 'object') return '缺少 libraries 配置'
  if (!str(s.libraries.path).trim()) return 'libraries.path 不能为空'
  if (!str(s.libraries.listPath).trim()) return 'libraries.listPath 不能为空'
  if (!s.items || typeof s.items !== 'object') return '缺少 items 配置'
  if (!str(s.items.path).trim()) return 'items.path 不能为空'
  if (!str(s.items.listPath).trim()) return 'items.listPath 不能为空'
  if (!s.stream || !str(s.stream.urlTemplate).trim()) return '缺少 stream.urlTemplate'
  if (!/^https?:\/\//i.test(renderTemplate(s.stream.urlTemplate, { base: 'http://x' }))) {
    return 'stream.urlTemplate 必须以 http(s):// 或 {{base}} 开头'
  }
  for (const [k, v] of Object.entries(s.headers || {})) {
    if (!k.trim() || typeof v !== 'string') return 'headers 必须是键值均为字符串的对象'
  }
  return null
}

function authHeaders(spec: CustomAdapterSpec, token: string, extra: Record<string, string> = {}): Record<string, string> {
  const headers: Record<string, string> = { Accept: 'application/json', ...(spec.headers || {}), ...extra }
  if (token) {
    const name = (spec.login?.tokenHeader || 'Authorization').trim() || 'Authorization'
    const prefix = spec.login?.tokenPrefix ?? (name.toLowerCase() === 'authorization' ? 'Bearer ' : '')
    headers[name] = `${prefix}${token}`
  }
  return headers
}

function ensureUrl(base: string, path: string): string {
  if (/^https?:\/\//i.test(path)) return path
  return base.replace(/\/$/, '') + (path.startsWith('/') ? path : '/' + path)
}

/** 构造登录请求 */
export function buildCustomLoginRequest(
  spec: CustomAdapterSpec, base: string, username: string, password: string,
): BuiltRequest | null {
  if (!spec.login?.path) return null
  const method = spec.login.method || 'POST'
  const vars = { username, password }
  const path = renderTemplate(spec.login.path, vars)
  const type = spec.login.contentType || 'application/json'
  const bodyTpl = spec.login.body ?? '{"username":"{{username}}","password":"{{password}}"}'
  // 表单体不能直接放入 JSON 编码后的凭据，按原始值替换后整体编码
  const body = type === 'application/x-www-form-urlencoded'
    ? renderTemplate(bodyTpl, { username: encodeURIComponent(username), password: encodeURIComponent(password) })
    : renderTemplate(bodyTpl, { username: JSON.stringify(username).slice(1, -1), password: JSON.stringify(password).slice(1, -1) })
  const headers = authHeaders(spec, '', { 'Content-Type': type })
  return { url: ensureUrl(base, path), method, headers, body: method === 'GET' ? undefined : body }
}

/** 从登录响应提取令牌 */
export function extractCustomToken(spec: CustomAdapterSpec, json: unknown): string {
  const paths = (spec.login?.tokenPath ? [spec.login.tokenPath] : DEFAULT_TOKEN_PATHS)
  for (const p of paths) {
    const v = getPath(json, p)
    if (v !== undefined && v !== null && String(v).trim()) return String(v)
  }
  return ''
}

export function buildCustomLibrariesRequest(spec: CustomAdapterSpec, base: string, token: string): BuiltRequest {
  return { url: ensureUrl(base, renderTemplate(spec.libraries.path, { token })), method: 'GET', headers: authHeaders(spec, token) }
}

export function buildCustomItemsRequest(
  spec: CustomAdapterSpec, base: string, token: string, libraryId: string,
): BuiltRequest {
  // 原值传入，是否 URL 编码由模板里的 |url 修饰符决定（避免双重编码）
  const path = renderTemplate(spec.items.path, { token, libraryId })
  return { url: ensureUrl(base, path), method: 'GET', headers: authHeaders(spec, token) }
}

/** 解析库列表 */
export function parseCustomLibraries(spec: CustomAdapterSpec, json: unknown): { id: string; name: string }[] {
  const list = asArray(getPath(json, spec.libraries.listPath))
  const idPath = spec.libraries.idPath || 'Id'
  const namePath = spec.libraries.namePath || 'Name'
  const out: { id: string; name: string }[] = []
  for (const x of list) {
    const id = str(getPath(x, idPath) ?? getPath(x, 'id') ?? getPath(x, 'Id'))
    const name = str(getPath(x, namePath) ?? getPath(x, 'name') ?? getPath(x, 'Name') ?? getPath(x, 'title'))
    if (id) out.push({ id, name: name || id })
  }
  return out
}

/** 解析条目；海报优先使用条目字段，其次 image.urlTemplate，缺失则留空 */
export function parseCustomItems(spec: CustomAdapterSpec, json: unknown, base: string, token: string): VideoFile[] {
  const list = asArray(getPath(json, spec.items.listPath))
  const g = (x: unknown, p: string | undefined, fallback: string) => str(getPath(x, p) ?? getPath(x, fallback) ?? getPath(x, fallback.charAt(0).toUpperCase() + fallback.slice(1)))
  const out: VideoFile[] = []
  for (const x of list) {
    const id = g(x, spec.items.idPath || 'id', 'id')
    if (!id) continue
    const name = g(x, spec.items.namePath || 'name', 'name') || g(x, spec.items.titlePath, 'title') || id
    const title = g(x, spec.items.titlePath, 'title') || name
    const yearRaw = g(x, spec.items.yearPath, 'year')
    const year = Number(yearRaw) || undefined
    const ratingRaw = g(x, spec.items.ratingPath, 'rating')
    const rating = Number(ratingRaw) || undefined
    const overview = g(x, spec.items.overviewPath, 'overview') || undefined
    let poster = g(x, spec.items.posterPath, 'poster')
    if (poster && !/^https?:\/\//i.test(poster)) poster = ensureUrl(base, poster)
    if (!poster && spec.image?.urlTemplate) {
      poster = renderTemplate(spec.image.urlTemplate, { base: base.replace(/\/$/, ''), token, itemId: id })
    }
    out.push({ path: id, name, size: 0, title, year, rating, overview, poster: poster || undefined })
  }
  return out
}

export function buildCustomStreamUrl(spec: CustomAdapterSpec, base: string, token: string, itemId: string, mediaSourceId = ''): string {
  return renderTemplate(spec.stream.urlTemplate, {
    base: base.replace(/\/$/, ''), token, itemId, mediaSourceId: mediaSourceId || itemId,
  })
}

/** 是否为自定义适配器服务器 */
export function isCustomAdapter(ms: Pick<MediaServer, 'kind' | 'adapter'>): boolean {
  return ms.kind === 'custom' && !!ms.adapter
}

/** 内置示例配置（UI 一键填入，也作为字段说明） */
export const CUSTOM_ADAPTER_TEMPLATE: CustomAdapterSpec = {
  name: '自定义服务器',
  login: {
    path: '/api/login',
    method: 'POST',
    body: '{"username":"{{username}}","password":"{{password}}"}',
    contentType: 'application/json',
    tokenPath: 'data.token',
    tokenHeader: 'Authorization',
    tokenPrefix: 'Bearer ',
  },
  libraries: { path: '/api/libraries', listPath: 'data.items', idPath: 'id', namePath: 'name' },
  items: {
    path: '/api/libraries/{{libraryId}}/items',
    listPath: 'data.items',
    idPath: 'id', namePath: 'name', titlePath: 'title', yearPath: 'year',
    ratingPath: 'rating', overviewPath: 'overview', posterPath: 'poster',
  },
  stream: { urlTemplate: '{{base}}/api/items/{{itemId|url}}/stream?token={{token|url}}' },
  image: { urlTemplate: '{{base}}/api/items/{{itemId|url}}/poster?token={{token|url}}' },
  headers: {},
}

// 客户端直连层：WebDAV、AList/OpenList、Emby、Jellyfin、Plex。
// 浏览器受 CORS 与「<video> 不能自定义头」限制时，自动经同源「连接桥」转发目录/登录请求；
// 播放优先使用上游直链（AList raw_url / Emby api_key / Plex token），只有需要 Basic 认证的
// WebDAV 才用短时签名令牌走桥。桌面端/移动端使用原生网络栈，完全不经过桥。
import { api, absUrl } from './api'
import { identityHeaders, embyAuthorization, embyAuthHeader } from './identity'
import { normalizeUrl, joinHostPort } from './storageCatalog'
import { isNative, nativeInvoke, convertFileSrc, type NativeEntry } from './native'
import {
  serverBaseCandidates, serviceReachable, mapLimit, candidateConfig, type ServerCandidate, type DiagEntry,
} from './serverProbe'
import type { CastMember, FileSource, MediaChapter, MediaInfo, MediaServer, SubtitleTrack } from './config'
import { decodeXmlEntities, embyCastMembers, embyChapters, embyGenres, embyMediaInfo, embySubtitles, embySubtitleUrl, normalizeTags, pickServerName, type EmbyItem } from './embyMeta'
import {
  detectProtocol, parseRetryAfter, cooldownRemaining, rateLimitMessage, privateProtocolHint,
  probePaths, protocolLabel, type ServerProtocol,
} from './serverProtocol'
import {
  buildCustomLoginRequest, extractCustomToken, buildCustomLibrariesRequest, buildCustomItemsRequest,
  parseCustomLibraries, parseCustomItems, buildCustomStreamUrl, isCustomAdapter, type CustomAdapterSpec,
} from './customAdapter'

export interface DirEntry { path: string; name: string; isDir: boolean; size?: number }
export interface VideoFile {
  path: string; name: string; size: number
  poster?: string; title?: string; year?: number; rating?: number; overview?: string
  /** 影视服务器自带的类型与剧集归属（Emby Episode / Plex episode） */
  kind?: 'movie' | 'episode'
  showId?: string; season?: number; episode?: number
  /** 剧集剧名、单集标题与单集 16:9 缩略图（详情页剧集卡片 / 播放器播放列表用） */
  seriesTitle?: string; episodeTitle?: string; thumb?: string
  /** 所属媒体库（Emby/Jellyfin 视图 / Plex 分区）名称与顺序 */
  libraryName?: string; libraryOrder?: number
  /** 影视服务器自带的分类标签（用于首页分类行） */
  genres?: string[]
  /** 服务器标签（Emby Tags / Plex Label） */
  tags?: string[]
  /** 宽屏背景图 URL（Hero / 详情头图；优先 2560 高清，无背图时回退高清竖版海报） */
  backdrop?: string
  chapters?: MediaChapter[]
  subtitles?: SubtitleTrack[]
  mediaSourceId?: string
  mediaInfo?: MediaInfo
}
export interface ServerMediaFolder { id: string; name: string }

const VIDEO_EXT = /\.(mp4|mkv|avi|mov|m4v|ts|webm|flv|wmv|rmvb|iso|m2ts|strm)$/i
const EMBY_AUTH = embyAuthorization()

export type BridgeMode = 'auto' | 'direct' | 'bridge'
let mode: BridgeMode = 'auto'
export function setBridgeMode(m: BridgeMode) { mode = m }
export function getBridgeMode(): BridgeMode { return mode }

interface Call { url: string; method: 'GET' | 'POST' | 'PROPFIND'; headers?: Record<string, string>; body?: string; timeoutMs?: number }
interface Reply { status: number; headers: Record<string, string>; body: string; json: () => any }

function cfgStr(s: FileSource, k: string): string {
  const v = s.config?.[k]
  return typeof v === 'string' ? v : v === undefined || v === null ? '' : String(v)
}

function utf8Base64(s: string): string {
  const bytes = new TextEncoder().encode(s)
  let bin = ''
  for (const b of bytes) bin += String.fromCharCode(b)
  return btoa(bin)
}

function base64Utf8(s: string): string {
  const bin = atob(s)
  const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0))
  return new TextDecoder().decode(bytes)
}

function reply(status: number, headers: Record<string, string>, body: string): Reply {
  return { status, headers, body, json: () => JSON.parse(body) }
}

function isNetworkFailure(e: unknown): boolean {
  // CORS / 预检失败在浏览器里表现为 TypeError: Failed to fetch
  return e instanceof TypeError || /Failed to fetch|NetworkError|Load failed|超时/i.test(String(e))
}

/** 所有对外请求都带硬超时：错误端口/不可达域名会无限挂起，导致「读取没反应」 */
const DIRECT_TIMEOUT = 9000
const BRIDGE_TIMEOUT = 9000
const PROBE_TIMEOUT = 5000

async function withTimeout<T>(p: Promise<T>, ms: number, label: string): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined
  try {
    return await Promise.race([
      p,
      new Promise<T>((_, reject) => {
        timer = setTimeout(() => reject(new Error(`${label}超时（${ms / 1000} 秒）`)), ms)
      }),
    ])
  } finally {
    if (timer) clearTimeout(timer)
  }
}

/** 诊断日志只记录 origin + 路径，不带 query/令牌/密码 */
function shortUrl(raw: string): string {
  try { const u = new URL(raw); return u.origin + u.pathname } catch { return raw.slice(0, 120) }
}

export type DiagSink = (e: Omit<DiagEntry, 'at'>) => void
let diagSink: DiagSink | null = null
export function setDiagSink(fn: DiagSink | null) { diagSink = fn }
function diag(level: DiagEntry['level'], step: string, detail: string, ms?: number) {
  diagSink?.({ level, step, detail: String(detail).slice(0, 400), ms })
}

async function direct(c: Call, timeout = DIRECT_TIMEOUT): Promise<Reply> {
  // Windows 客户端用 Tauri 原生 HTTP 通道直连 NAS/网盘/影视服务器：
  // 绕过 WebView 的 CORS，也不需要本机跑服务端连接桥。
  const started = Date.now()
  const doFetch: typeof fetch = isNative
    ? ((await import('@tauri-apps/plugin-http')).fetch as typeof fetch)
    : fetch
  const res = await withTimeout((async () => {
    const r = await doFetch(c.url, { method: c.method, headers: c.headers, body: c.body })
    const headers: Record<string, string> = {}
    r.headers.forEach((v, k) => { headers[k] = v })
    return reply(r.status, headers, await r.text())
  })(), timeout, `直连 ${shortUrl(c.url)} `)
  diag('ok', '直连', `${c.method} ${shortUrl(c.url)} → HTTP ${res.status}`, Date.now() - started)
  return res
}

async function viaBridge(c: Call, timeout = BRIDGE_TIMEOUT): Promise<Reply> {
  const started = Date.now()
  const r = await withTimeout(api.bridgeHttp({
    url: c.url, method: c.method, headers: c.headers,
    body: c.body ? utf8Base64(c.body) : undefined,
  }), timeout, '连接桥')
  diag('ok', '连接桥', `${c.method} ${shortUrl(c.url)} → HTTP ${r.status}`, Date.now() - started)
  return reply(r.status, r.headers, base64Utf8(r.body_base64 || ''))
}

async function call(c: Call): Promise<Reply> {
  const headers = { ...identityHeaders(), ...c.headers }
  const req = { ...c, headers }
  if (mode === 'direct') return direct(req, req.timeoutMs)
  if (mode === 'bridge') return viaBridge(req, req.timeoutMs)
  try {
    return await direct(req, req.timeoutMs)
  } catch (e) {
    diag('error', '直连失败', `${shortUrl(c.url)}：${String(e)}`)
    // 直连失败（CORS / 原生通道权限 / 网络）：尝试同源连接桥，并把两者原因一起抛出便于排查
    if (isNetworkFailure(e) || isNative) {
      try { return await viaBridge(req) }
      catch (bridgeErr) {
        diag('error', '连接桥失败', `${shortUrl(c.url)}：${String(bridgeErr)}`)
        throw new Error(`${String(e)}；连接桥也不可用：${String(bridgeErr)}`)
      }
    }
    throw e
  }
}

export interface ProbeResult {
  candidate: ServerCandidate; status: number; body: string
  protocol?: ServerProtocol; product?: string; version?: string; compat?: boolean
}

/**
 * 逐个候选地址探测免鉴权端点，识别协议（Emby / Jellyfin / Plex / 兼容模式）并回报修正参数。
 * 私有品牌（飞牛 / 绿联 / 极空间 / KinoFlow）会按顺序尝试兼容路径，失败时给出对应操作引导。
 */
export async function probeServer(ms: MediaServer, verifiedBase?: string): Promise<ProbeResult> {
  const candidates = serverBaseCandidates(ms)
  if (!candidates.length) throw new Error('服务器地址为空，请到「影视服务器」页编辑配置')
  if (isCustomAdapter(ms)) {
    const c = candidates.find((x) => x.primary) || candidates[0]
    diag('info', '地址探测', `自定义适配器：跳过协议探测，使用 ${c.url}`)
    return { candidate: c, status: 200, body: '', protocol: 'custom' }
  }
  const paths = probePaths(ms.kind)
  const headers = { ...identityHeaders(), ...serverHeaders(ms, ms.token || '') }
  const errors: string[] = []
  const strong: ProbeResult[] = []
  const weak: ProbeResult[] = []
  const viaLabel = mode === 'bridge' ? '（连接桥）' : ''

  const tryOne = async (c: ServerCandidate, path: string): Promise<Reply | null> => {
    const req: Call = { url: c.url + path, method: 'GET', headers }
    try {
      return mode === 'bridge' ? await viaBridge(req, PROBE_TIMEOUT) : await direct(req, PROBE_TIMEOUT)
    } catch (e) {
      errors.push(`${c.url}${path} → ${String(e)}`)
      diag('error', '地址探测', `${c.url}${path}：${String(e)}`)
      return null
    }
  }

  const inspect = (c: ServerCandidate, path: string, r: Reply, cost: number): ProbeResult | null => {
    const info = detectProtocol(ms.kind, r.body, r.status)
    if (info) {
      const result: ProbeResult = {
        candidate: c, status: r.status, body: r.body,
        protocol: info.protocol, product: info.product, version: info.version, compat: info.compat,
      }
      diag('ok', '地址探测', `${c.url}${path} 已识别 ${info.product}${info.version ? ' ' + info.version : ''}${info.compat ? '（兼容模式）' : ''}`, cost)
      return result
    }
    if (serviceReachable(r.status)) {
      weak.push({ candidate: c, status: r.status, body: r.body })
      diag('info', '地址探测', `${c.url}${path} 返回 HTTP ${r.status}${viaLabel}，未识别到协议标识`, cost)
    } else {
      errors.push(`${c.url}${path} → HTTP ${r.status}`)
      diag('error', '地址探测', `${c.url}${path} → HTTP ${r.status}${viaLabel}`, cost)
    }
    return null
  }

  // 已验证地址快路径：命中即跳过其余候选
  if (verifiedBase) {
    const known = candidates.find((c) => c.url === verifiedBase)
    if (known) {
      for (const path of paths) {
        const started = Date.now()
        const r = await tryOne(known, path)
        if (!r) continue
        const hit = inspect(known, path, r, Date.now() - started)
        if (hit) { diag('ok', '地址探测', `命中已验证地址 ${known.url}`); return hit }
      }
    }
  }

  // 候选地址并发（每个候选内按路径顺序尝试）
  await mapLimit(candidates, 4, async (c) => {
    if (verifiedBase && c.url === verifiedBase) return
    for (const path of paths) {
      const started = Date.now()
      diag('info', '地址探测', `尝试 ${shortUrl(c.url + path)}`)
      const r = await tryOne(c, path)
      if (!r) continue
      const hit = inspect(c, path, r, Date.now() - started)
      if (hit) { strong.push(hit); break }
    }
  })

  // CORS：直连全失败时对第一个候选试一次桥
  if (!strong.length && !weak.length && mode === 'auto') {
    const c = candidates[0]
    for (const path of paths) {
      try {
        const r = await viaBridge({ url: c.url + path, method: 'GET', headers }, PROBE_TIMEOUT)
        const hit = inspect(c, path, r, 0)
        if (hit) return hit
        if (serviceReachable(r.status)) break
      } catch (bridgeErr) { diag('info', '连接桥', `不可用：${String(bridgeErr)}`) }
    }
  }
  const rank = (x: ProbeResult) => candidates.findIndex((c) => c.url === x.candidate.url)
  strong.sort((a, b) => rank(a) - rank(b))
  weak.sort((a, b) => candidates.findIndex((c) => c.url === a.candidate.url) - candidates.findIndex((c) => c.url === b.candidate.url))
  if (strong.length) return strong[0]
  if (weak.length) {
    diag('ok', '地址探测', `未识别到协议标识，采用可响应的 ${weak[0].candidate.url}（HTTP ${weak[0].status}）`)
    return weak[0]
  }
  throw new Error(`所有候选地址均不可达：\n${errors.join('\n')}\n提示：${privateProtocolHint(ms.kind)}`)
}

function checked(r: Reply, what: string): Reply {
  if (r.status < 200 || r.status >= 300) {
    const hint = r.status === 401 || r.status === 403
      ? '（账号密码 / 令牌不对，或目标服务未开放该接口的访问权限）'
      : r.status === 404
        ? (what.includes('影视服务器') || what.includes('自定义适配器')
          ? '（该服务没有这个接口：可能不是标准 Emby/Jellyfin/Plex，或地址/反代路径填错）'
          : '（地址或路径不对，检查是否漏了 /dav 等路径）')
        : ''
    throw new Error(`${what} 失败：HTTP ${r.status}${hint}${r.body ? ' · ' + r.body.slice(0, 160) : ''}`)
  }
  return r
}

/** 逐段编码，且避免对已编码路径二次编码 */
function encodePathSegments(p: string): string {
  return '/' + String(p || '').replace(/^\/+|\/+$/g, '').split('/').map((seg) => {
    let d = seg
    try { d = decodeURIComponent(seg) } catch { /* 原样保留 */ }
    return encodeURIComponent(d)
  }).join('/')
}

function joinURL(base: string, p: string): string {
  return base.replace(/\/$/, '') + (p && p !== '/' ? encodePathSegments(p) : '/')
}

function basicAuth(s: FileSource): Record<string, string> {
  const user = cfgStr(s, 'username')
  const pass = cfgStr(s, 'password')
  return user ? { Authorization: 'Basic ' + utf8Base64(`${user}:${pass}`) } : {}
}

function sourceBase(s: FileSource): string {
  const raw = cfgStr(s, 'url')
  if (!raw) throw new Error('缺少服务器地址')
  return normalizeUrl(raw)
}

// ---------- WebDAV ----------

const PROPFIND_BODY = '<?xml version="1.0" encoding="utf-8"?>' +
  '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:displayname/></d:prop></d:propfind>'

function firstNS(node: Element | Document, local: string): Element | null {
  const byNS = node.getElementsByTagNameNS('*', local)
  if (byNS.length) return byNS[0]
  const plain = node.getElementsByTagName(local)
  return plain.length ? plain[0] : null
}

function parseWebDAV(xml: string, base: string, dir: string): DirEntry[] {
  const doc = new DOMParser().parseFromString(xml, 'application/xml')
  if (doc.getElementsByTagName('parsererror').length) throw new Error('WebDAV 返回的 XML 无法解析')
  const responses = Array.from(doc.getElementsByTagNameNS('*', 'response'))
  const list = responses.length ? responses : Array.from(doc.getElementsByTagName('response'))
  const basePath = new URL(base).pathname.replace(/\/$/, '')
  const current = String(dir || '').replace(/^\/+|\/+$/g, '')
  const out: DirEntry[] = []
  for (const node of list) {
    const href = firstNS(node, 'href')?.textContent?.trim() || ''
    if (!href) continue
    let p = ''
    try {
      p = new URL(href, base).pathname
    } catch { p = href }
    if (basePath && (p === basePath || p.startsWith(basePath + '/'))) p = p.slice(basePath.length)
    try { p = decodeURIComponent(p) } catch { /* 保留原样 */ }
    p = p.replace(/^\/+/, '').replace(/\/+$/, '')
    if (!p || p === current) continue
    const rt = firstNS(node, 'resourcetype')
    const isDir = !!(rt && (rt.getElementsByTagNameNS('*', 'collection').length || rt.getElementsByTagName('collection').length))
    const size = Number(firstNS(node, 'getcontentlength')?.textContent || 0)
    out.push({ path: p, name: p.split('/').pop() || p, isDir, size })
  }
  return out
}

async function webdavList(s: FileSource, dir: string): Promise<DirEntry[]> {
  const base = sourceBase(s)
  const r = checked(await call({
    url: joinURL(base, dir || '/'), method: 'PROPFIND',
    headers: { ...basicAuth(s), Depth: '1', 'Content-Type': 'application/xml; charset=utf-8' },
    body: PROPFIND_BODY,
  }), 'WebDAV 列目录')
  // 207 Multi-Status 是正常响应
  if (r.status !== 207 && (r.status < 200 || r.status >= 300)) throw new Error(`WebDAV 列目录失败：HTTP ${r.status}`)
  return parseWebDAV(r.body, base, dir)
}

// ---------- AList / OpenList ----------

const alistTokens = new Map<string, string>()

async function alistToken(s: FileSource): Promise<string> {
  const fixed = cfgStr(s, 'token')
  if (fixed) return fixed
  const cached = alistTokens.get(s.id)
  if (cached) return cached
  const user = cfgStr(s, 'username')
  const pass = cfgStr(s, 'password')
  if (!user) throw new Error('请填写 AList 令牌，或填写管理员账号密码用于自动登录')
  const r = checked(await call({
    url: sourceBase(s) + '/api/auth/login', method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ username: user, password: pass }),
  }), 'AList 登录')
  const data = r.json()
  if (data.code !== 200 || !data.data?.token) throw new Error(data.message || 'AList 未返回令牌')
  alistTokens.set(s.id, data.data.token as string)
  return data.data.token as string
}

function alistPath(dir: string): string {
  const p = String(dir || '/').replace(/^\/+|\/+$/g, '')
  return p ? '/' + p : '/'
}

async function alistList(s: FileSource, dir: string): Promise<DirEntry[]> {
  const token = await alistToken(s)
  const path = alistPath(dir)
  const r = checked(await call({
    url: sourceBase(s) + '/api/fs/list', method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: token },
    body: JSON.stringify({ path, page: 1, per_page: 0, refresh: false }),
  }), 'AList 列目录')
  const data = r.json()
  if (data.code !== 200) throw new Error(data.message || 'AList 返回错误（令牌或路径不正确？）')
  const content = data.data?.content ?? []
  return content.map((f: { name: string; is_dir: boolean; size: number }) => ({
    path: (path === '/' ? '' : path) + '/' + f.name,
    name: f.name, isDir: f.is_dir, size: f.size,
  }))
}

async function alistRawUrl(s: FileSource, path: string): Promise<string> {
  const token = await alistToken(s)
  const r = checked(await call({
    url: sourceBase(s) + '/api/fs/get', method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: token },
    body: JSON.stringify({ path: alistPath(path), password: '' }),
  }), 'AList 获取直链')
  const data = r.json()
  if (data.code !== 200) throw new Error(data.message || 'AList 未返回文件信息')
  const raw = data.data?.raw_url as string | undefined
  if (!raw) throw new Error('AList 未返回直链（驱动不支持直链时可改用 WebDAV / AList 入口）')
  return /^https?:\/\//i.test(raw) ? raw : new URL(raw, sourceBase(s)).toString()
}

// ---------- 原生通道（Windows 客户端：本地目录 / SMB UNC） ----------

const smbReady = new Set<string>()

export function isNativeSource(s: FileSource): boolean {
  return isNative && (s.kind === 'local' || s.kind === 'smb')
}

/** 原生源的根：local 为配置的绝对路径，smb 为 \\host\share + 共享内起始目录 */
function nativeRoot(s: FileSource): string {
  if (s.kind === 'local') return (cfgStr(s, 'path') || '/').replace(/[/\\]+$/, '') || '/'
  const host = cfgStr(s, 'host').replace(/^smb:\/\//i, '').replace(/[/\\]/g, '')
  const share = cfgStr(s, 'share').replace(/^[/\\]+|[/\\]+$/g, '')
  const sub = (cfgStr(s, 'path') || '/').replace(/^[/\\]+/, '').replace(/\//g, '\\').replace(/\\+$/, '')
  return `\\\\${host}\\${share}` + (sub ? '\\' + sub : '')
}

/** 相对路径 → 原生完整路径（browseDir/listVideos 中的 path 始终是相对起始目录的） */
export function nativeFullPath(s: FileSource, rel: string): string {
  const root = nativeRoot(s)
  const p = String(rel || '').replace(/^\/+/, '')
  if (!p || p === '/') return root
  if (s.kind === 'smb') return root + '\\' + p.replace(/\//g, '\\')
  return root + (root.endsWith('/') || root.endsWith('\\') ? '' : '/') + p
}

async function ensureNative(s: FileSource): Promise<void> {
  if (s.kind !== 'smb' || smbReady.has(s.id)) return
  const unc = await nativeInvoke<string>('connect_smb', {
    host: cfgStr(s, 'host'), share: cfgStr(s, 'share'),
    username: cfgStr(s, 'username'), password: cfgStr(s, 'password'), domain: cfgStr(s, 'domain'),
  })
  if (!unc) throw new Error('SMB 连接未返回共享路径')
  smbReady.add(s.id)
}

async function nativeList(s: FileSource, dir: string): Promise<DirEntry[]> {
  await ensureNative(s)
  const full = nativeFullPath(s, dir)
  const entries = await nativeInvoke<NativeEntry[]>('list_native_dir', { path: full })
  const base = String(dir || '').replace(/^\/+|\/+$/g, '')
  return (entries || []).map((e) => ({
    path: base ? base + '/' + e.name : e.name,
    name: e.name, isDir: e.is_dir, size: e.size,
  }))
}

// ---------- 文件源对外接口 ----------

const NATIVE_ONLY = '该来源是原生协议，浏览器无法直连。请用 Windows 客户端或 Android / Android TV 客户端添加；Web 端可改用「WebDAV / AList」或「AList 网盘」入口连接同一份文件。'

export function supportsBrowse(s: FileSource): boolean {
  return s.kind === 'webdav' || s.kind === 'alist' || isNativeSource(s)
}

export function defaultFolders(s: FileSource): string[] {
  if (isNativeSource(s)) return ['/']
  return [cfgStr(s, 'path') || '/']
}

export async function browseDir(s: FileSource, dir: string): Promise<DirEntry[]> {
  if (s.kind === 'webdav') return webdavList(s, dir)
  if (s.kind === 'alist') return alistList(s, dir)
  if (isNativeSource(s)) return nativeList(s, dir)
  throw new Error(NATIVE_ONLY)
}

export async function testConnection(s: FileSource): Promise<{ entries: number; via: string }> {
  if (!supportsBrowse(s)) throw new Error(NATIVE_ONLY)
  const root = isNativeSource(s) ? '/' : cfgStr(s, 'path') || '/'
  const entries = await browseDir(s, root)
  return { entries: entries.length, via: isNativeSource(s) ? 'native' : mode }
}

export async function listVideos(s: FileSource, folders: string[]): Promise<VideoFile[]> {
  if (!supportsBrowse(s)) throw new Error(NATIVE_ONLY)
  const out: VideoFile[] = []
  const seen = new Set<string>()
  let firstError = ''
  for (const folder of folders.length ? folders : ['/']) {
    const queue = [folder]
    let visited = 0
    while (queue.length && out.length < 5000 && visited < 500) {
      const dir = queue.shift() as string
      visited++
      let entries: DirEntry[]
      try {
        entries = await browseDir(s, dir)
      } catch (e) {
        if (!firstError) firstError = String(e)
        continue
      }
      for (const e of entries) {
        if (e.isDir) { if (!seen.has(e.path)) { seen.add(e.path); queue.push(e.path) } }
        else if (VIDEO_EXT.test(e.name) && !out.some((x) => x.path === e.path)) {
          out.push({ path: e.path, name: e.name, size: e.size ?? 0 })
        }
      }
    }
  }
  if (!out.length && firstError) throw new Error(`扫描未找到影片，首个目录错误：${firstError}`)
  return out
}

export async function playUrl(s: FileSource, path: string): Promise<string> {
  if (isNativeSource(s)) return convertFileSrc(nativeFullPath(s, path))
  if (s.kind === 'alist') return alistRawUrl(s, path)
  if (s.kind === 'webdav') {
    const url = joinURL(sourceBase(s), path)
    const auth = basicAuth(s)
    if (!auth.Authorization) return url // 匿名 WebDAV 可直连
    // <video> 不能携带 Authorization 头，用短时自包含令牌走同源 Range 转发
    try {
      const signed = await api.bridgeSign({ url, headers: auth })
      return absUrl(signed.path)
    } catch {
      throw new Error('浏览器无法携带 WebDAV 认证头，且同源连接桥不可用；请用 Windows 客户端播放，或开启 WebDAV 匿名只读访问')
    }
  }
  throw new Error(NATIVE_ONLY)
}

// ---------- 影视服务器（Emby / Jellyfin / Plex） ----------

export function serverBase(ms: MediaServer): string {
  return joinHostPort(ms.host, ms.port, ms.scheme || 'http', ms.path)
}

function isPlex(ms: MediaServer): boolean { return ms.kind === 'plex' }

export function serverHeaders(ms: MediaServer, token = ''): Record<string, string> {
  if (isPlex(ms)) {
    return {
      ...identityHeaders(), Accept: 'application/json',
      'X-Plex-Token': token || ms.token || '',
      'X-Plex-Client-Identifier': 'VidHub-Web',
      'X-Plex-Product': 'VidHub', 'X-Plex-Version': '1.0.0', 'X-Plex-Device': 'VidHub',
    }
  }
  if (isCustomAdapter(ms)) {
    return { ...identityHeaders(), Accept: 'application/json', ...(ms.adapter?.headers || {}) }
  }
  const t = token || ms.token || ''
  return {
    ...identityHeaders(), 'X-Emby-Authorization': EMBY_AUTH, 'X-Emby-Token': t,
    // Jellyfin 10.9+ 需要完整 MediaBrowser 授权头（含 Client / Device / DeviceId / Version）；
    // 同时保留 X-Emby-Token 兼容旧版 Emby。
    ...(t ? { Authorization: embyAuthHeader(t) } : {}),
    Accept: 'application/json',
  }
}

// ---------------- 分页并发信号量：多台服务器同时同步时既不挤爆单机、也不让全局请求失控 ----------------
export const GLOBAL_PAGE_CONCURRENCY = 6 // 全应用同时最多 6 个 /Items 分页请求在飞
export const SERVER_PAGE_CONCURRENCY = 4 // 每台服务器内部最多同时 4 个分页请求

class Semaphore {
  private count: number
  private queue: Array<() => void> = []
  constructor(n: number) { this.count = n }
  acquire(): Promise<() => void> {
    return new Promise((resolve) => {
      const give = () => {
        let released = false
        resolve(() => {
          if (released) return
          released = true
          this.count++
          const next = this.queue.shift()
          if (next) next()
        })
      }
      if (this.count > 0) { this.count--; give() }
      else this.queue.push(() => { this.count--; give() })
    })
  }
}

const globalPageSemaphore = new Semaphore(GLOBAL_PAGE_CONCURRENCY)
const serverPageSemaphores = new Map<string, Semaphore>()
function serverPageSemaphore(ms: MediaServer): Semaphore {
  const key = `${ms.id}|${serverBase(ms)}`
  let sem = serverPageSemaphores.get(key)
  if (!sem) { sem = new Semaphore(SERVER_PAGE_CONCURRENCY); serverPageSemaphores.set(key, sem) }
  return sem
}

/** 固定顺序先取全局信号量再取单台信号量（无死锁），统一释放 */
async function withPagePermits<T>(ms: MediaServer, fn: () => Promise<T>): Promise<T> {
  const releaseGlobal = await globalPageSemaphore.acquire()
  let releaseServer: (() => void) | undefined
  try {
    releaseServer = await serverPageSemaphore(ms).acquire()
    return await fn()
  } finally {
    releaseServer?.()
    releaseGlobal()
  }
}

// 限流冷却：按服务器记录 429 后的冷却截止时间，期间直接提示剩余秒数，避免继续打服务器触发风控
const cooldowns = new Map<string, number>()
const cooldownKey = (ms: MediaServer) => `${ms.id}|${serverBase(ms)}`
function assertNotCooling(ms: MediaServer) {
  const left = cooldownRemaining(cooldowns.get(cooldownKey(ms)) || 0)
  if (left > 0) throw new Error(rateLimitMessage(ms.kind, left))
}
function retryAfterOf(r: Reply): string | undefined {
  return r.headers['retry-after'] ?? r.headers['Retry-After'] ?? r.headers['x-ratelimit-reset'] ?? r.headers['X-RateLimit-Reset']
}

async function serverCall(ms: MediaServer, path: string, token = '', init?: { method?: 'GET' | 'POST'; body?: string; timeoutMs?: number }): Promise<Reply> {
  assertNotCooling(ms)
  const method = init?.method || 'GET'
  const headers = { ...serverHeaders(ms, token), ...(init?.body ? { 'Content-Type': 'application/json' } : {}) }
  const r = await call({ url: serverBase(ms) + path, method, headers, body: init?.body, timeoutMs: init?.timeoutMs })
  // 仅真正的 429（请求过多）写入全服务器冷却；公益服偶发 503/网关过载不拉黑整台服务器，交由单页退避重试处理
  if (r.status === 429) {
    const until = parseRetryAfter(retryAfterOf(r))
    cooldowns.set(cooldownKey(ms), until)
    const left = cooldownRemaining(until)
    diag('error', '限流冷却', `${shortUrl(serverBase(ms) + path)} → HTTP 429，冷却 ${left} 秒`)
    throw new Error(rateLimitMessage(ms.kind, left))
  }
  return checked(r, '影视服务器请求')
}

/**
 * 读取外部文本（图标库 JSON 等）：复用「直连（Tauri 原生 / fetch）→ 同源连接桥」通道，自动绕过浏览器 CORS。
 */
export async function fetchRemoteText(url: string): Promise<string> {
  const r = await call({ url, method: 'GET', headers: { Accept: 'application/json,text/plain,*/*' } })
  if (r.status < 200 || r.status >= 300) throw new Error(`请求失败：HTTP ${r.status}`)
  return r.body || ''
}

/** 登录成功后按令牌记住用户 Id：精简 Emby（如 Cuvee 公益服）必须走 /Users/{userId}/Views 与 /Users/{userId}/Items */
const embyUserByToken = new Map<string, string>()

function rememberEmbyUser(token: unknown, data: unknown): void {
  const t = String(token || '').trim()
  const id = String((data as { User?: { Id?: string } } | null)?.User?.Id || '').trim()
  if (t && id) embyUserByToken.set(t, id)
}

export function getEmbyUserId(token: string, ms?: MediaServer): string {
  return (embyUserByToken.get(token) || ms?.userId || '').trim()
}

async function resolveEmbyUserId(ms: MediaServer, token: string): Promise<string> {
  const cached = getEmbyUserId(token, ms)
  if (cached) return cached
  try {
    const me = await serverCall(ms, '/Users/Me', token)
    const id = String(me.json()?.Id || '').trim()
    if (id) { embyUserByToken.set(token, id); return id }
  } catch { /* Emby 标准接口无 /Users/Me 时继续回退 */ }
  if (ms.username && ms.password) {
    try {
      const fresh = await freshEmbyLogin(ms)
      const id = embyUserByToken.get(fresh) || ''
      if (id) { embyUserByToken.set(token, id); return id }
    } catch { /* 忽略重登失败 */ }
  }
  return ''
}

async function embyToken(ms: MediaServer): Promise<string> {
  if (ms.token) return ms.token
  if (ms.auth_mode === 'token') throw new Error('请选择 API 密钥 / 令牌并填写')
  if (!ms.username || !ms.password) throw new Error(ms.kind === 'emby' ? '请填写 Emby 用户名与密码' : '请填写 Jellyfin 用户名与密码，或改用 API 密钥')
  const r = await serverCall(ms, '/Users/AuthenticateByName', '', {
    method: 'POST', body: JSON.stringify({ Username: ms.username, Pw: ms.password }),
  })
  const data = r.json()
  const t = data.AccessToken || data.access_token
  if (!t) throw new Error('服务器未返回访问令牌')
  rememberEmbyUser(t, data)
  return t as string
}

export async function serverLogin(ms: MediaServer): Promise<string> {
  if (isCustomAdapter(ms)) {
    const spec = ms.adapter as CustomAdapterSpec
    const base = serverBase(ms)
    if (spec.login?.path) {
      const req = buildCustomLoginRequest(spec, base, ms.username || '', ms.password || '')
      if (!req) throw new Error('自定义适配器缺少 login 配置')
      assertNotCooling(ms)
      const r = await call({ url: req.url, method: req.method, headers: req.headers, body: req.body })
      if (r.status === 429) throw new Error(rateLimitMessage(ms.kind, cooldownRemaining(parseRetryAfter(retryAfterOf(r)))))
      if (r.status < 200 || r.status >= 300) {
        throw new Error(`自定义适配器登录失败：HTTP ${r.status}${r.body ? ' · ' + r.body.slice(0, 120) : ''}`)
      }
      let json: unknown = null
      try { json = r.json() } catch { /* 非 JSON 响应 */ }
      const token = extractCustomToken(spec, json)
      if (!token) throw new Error('自定义适配器登录成功但未找到令牌字段，请检查 login.tokenPath')
      diag('ok', '自定义适配器', `登录成功：${shortUrl(req.url)}`)
      return token
    }
    if (!ms.token) throw new Error('自定义适配器未配置 login，请填写「API 密钥 / 令牌」')
    return ms.token
  }
  if (isPlex(ms)) {
    if (!ms.token) throw new Error('Plex 必须填写 X-Plex-Token（在 plex.tv/web 打开影片的「查看 XML」，URL 里 X-Plex-Token= 即为令牌）')
    // 用 /identity 验证令牌与连通性
    await serverCall(ms, '/identity', ms.token)
    return ms.token
  }
  const token = await embyToken(ms)
  await serverCall(ms, '/System/Info', token)
  return token
}

export async function serverTest(ms: MediaServer): Promise<{
  token: string
  folders: number
  protocolInfo: string
  detected: { scheme: 'http' | 'https'; port: number; path: string; url: string }
}> {
  const probe = await probeServer(ms)
  const active: MediaServer = { ...ms, ...candidateConfig(probe.candidate) }
  const token = await serverLogin(active)
  const folders = await serverFolders(active, token)
  const protocolInfo = probe.protocol === 'custom'
    ? '自定义适配器'
    : probe.protocol
      ? `${probe.product || protocolLabel(probe.protocol)}${probe.version ? ' ' + probe.version : ''}${probe.compat ? '（兼容模式）' : ''}`
      : '未识别协议'
  return {
    token,
    folders: folders.length,
    protocolInfo,
    detected: {
      scheme: probe.candidate.scheme,
      port: probe.candidate.port,
      path: probe.candidate.path,
      url: probe.candidate.url,
    },
  }
}

export interface ServerNameProbe {
  /** 最终采用的展示名（Configuration.ServerName > Info.ServerName > Public.ServerName） */
  name: string
  /** 本次探测有效 / 新登录得到的令牌；调用方应写回配置，供后续请求复用 */
  token: string
  publicName: string
  infoName: string
  configName: string
  /** 令牌来源：existing=沿用配置；login=自动用账号密码重新登录；none=无令牌；failed=登录失败 */
  auth: 'existing' | 'login' | 'none' | 'failed'
  /** 各接口失败原因（诊断用，不含令牌） */
  errors: string[]
}

async function freshEmbyLogin(ms: MediaServer): Promise<string> {
  const username = (ms.username || '').trim()
  const password = ms.password || ''
  if (!username && !password) return ''
  const r = await serverCall(ms, '/Users/AuthenticateByName', '', {
    method: 'POST', body: JSON.stringify({ Username: username, Pw: password }),
  })
  const j = r.json()
  const tok = String(j?.AccessToken || j?.access_token || '').trim()
  rememberEmbyUser(tok, j)
  return tok
}

/**
 * 读取服务器真实名称（含各来源原始值与令牌状态，便于诊断）：
 * - Emby/Jellyfin：/System/Info/Public → 带令牌 /System/Info → 管理员 /System/Configuration；
 *   令牌为空 / 失效（401）而配置了账号密码时自动重新登录后重读，避免只拿到 Public 的主机名（如「这只猫emby」）。
 * - Plex：/identity 的 friendlyName。
 */
export async function probeServerName(ms: MediaServer, token = ''): Promise<ServerNameProbe> {
  const out: ServerNameProbe = {
    name: '', token: (token || ms.token || '').trim(), publicName: '', infoName: '', configName: '',
    auth: (token || ms.token || '').trim() ? 'existing' : 'none', errors: [],
  }
  if (isCustomAdapter(ms)) return out
  try {
    if (isPlex(ms)) {
      if (!out.token) { out.auth = 'none'; return out }
      const j = (await serverCall(ms, '/identity', out.token)).json()
      out.name = decodeXmlEntities(String(j?.MediaContainer?.friendlyName || j?.MediaContainer?.machineIdentifier || '')).trim()
      return out
    }

    // 1) 免鉴权 Public（部分版本/反代会返回主机名）
    try {
      const j = (await serverCall(ms, '/System/Info/Public', '')).json()
      out.publicName = String(j?.ServerName || '').trim()
    } catch (e) { out.errors.push(`Public: ${String(e).slice(0, 120)}`) }

    const readWithToken = async (tk: string): Promise<void> => {
      // 每次重读前清空旧结果，避免用过期令牌留下的空值覆盖
      out.infoName = ''
      out.configName = ''
      try {
        const j = (await serverCall(ms, '/System/Info', tk)).json()
        out.infoName = String(j?.ServerName || j?.FriendlyName || '').trim()
      } catch (e) { out.errors.push(`Info: ${String(e).slice(0, 120)}`) }
      if (tk) {
        try {
          const j = (await serverCall(ms, '/System/Configuration', tk)).json()
          if (j && typeof j === 'object' && typeof j.ServerName === 'string') out.configName = j.ServerName.trim()
        } catch (e) { out.errors.push(`Config: ${String(e).slice(0, 120)}`) }
      }
    }

    if (out.token) await readWithToken(out.token)
    // 2) 令牌缺失 / 失效 / 读不到任何带鉴权名称：用账号密码重新登录后再读一次
    const gotAuthName = !!(out.configName || out.infoName)
    if (!gotAuthName && (ms.username || ms.password)) {
      try {
        const fresh = await freshEmbyLogin(ms)
        if (fresh) {
          out.token = fresh
          out.auth = 'login'
          out.errors.length = 0
          // 重读 Public 也刷新一次（登录后可能返回更完整名称）
          try {
            const j = (await serverCall(ms, '/System/Info/Public', '')).json()
            const n = String(j?.ServerName || '').trim()
            if (n) out.publicName = n
          } catch { /* 保留旧 Public */ }
          await readWithToken(fresh)
        } else if (!out.token) {
          out.auth = 'failed'
        }
      } catch (e) {
        out.auth = 'failed'
        out.errors.push(`Login: ${String(e).slice(0, 120)}`)
      }
    }
    out.name = pickServerName(out.publicName, out.infoName, out.configName)
    return out
  } catch (e) {
    out.errors.push(String(e).slice(0, 120))
    return out
  }
}

/** 读取服务器真实名称（Emby/Jellyfin 优先 Configuration/Info，兜底 Public；Plex 用 identity）；失败返回 '' */
export async function fetchServerName(ms: MediaServer, token = ''): Promise<string> {
  try { return (await probeServerName(ms, token)).name } catch { return '' }
}

export async function serverFolders(ms: MediaServer, token: string): Promise<ServerMediaFolder[]> {
  if (isCustomAdapter(ms)) {
    const spec = ms.adapter as CustomAdapterSpec
    const req = buildCustomLibrariesRequest(spec, serverBase(ms), token)
    assertNotCooling(ms)
    const r = await call({ url: req.url, method: req.method, headers: req.headers })
    return parseCustomLibraries(spec, checked(r, '自定义适配器库列表请求').json())
  }
  if (isPlex(ms)) {
    const r = await serverCall(ms, '/library/sections', token)
    const dirs = r.json().MediaContainer?.Directory ?? []
    return dirs.map((x: { key: string; title: string }) => ({ id: String(x.key), name: x.title }))
  }
  // 媒体库列表：优先用户实际可见的 /UserViews（与 VidHub 展示的媒体库一致，过滤播放列表），再回退 /Users/{uid}/Views 与 /Library/MediaFolders
  type ViewItem = { Id?: string; id?: string; Name?: string; name?: string; CollectionType?: string }
  const toFolders = (r: Reply): ServerMediaFolder[] => {
    const list = (r.json()?.Items ?? []) as ViewItem[]
    return list
      .filter((x) => String(x.CollectionType || '').toLowerCase() !== 'playlists')
      .map((x) => ({ id: String(x.Id || x.id || ''), name: x.Name || x.name || '' }))
      .filter((x) => x.id)
  }
  const tryFolders = async (path: string, tk = token): Promise<ServerMediaFolder[]> => {
    try { return toFolders(await serverCall(ms, path, tk)) } catch { return [] }
  }
  // 登录响应或持久化配置里的 User.Id 优先；缺失时自动补全
  const uid = await resolveEmbyUserId(ms, token)
  let folders: ServerMediaFolder[] = []
  if (uid) folders = await tryFolders(`/Users/${encodeURIComponent(uid)}/Views`)
  if (!folders.length && uid) folders = await tryFolders(`/UserViews?userId=${encodeURIComponent(uid)}`)
  if (!folders.length) folders = await tryFolders('/UserViews')
  if (!folders.length && !uid) folders = await tryFolders('/Users/Me/Views')
  if (!folders.length) folders = await tryFolders('/Library/MediaFolders')
  return folders
}

/** 读取 Emby 字幕轨并转为 WebVTT 文本（服务端负责格式转换；经直连/桥通道绕过 CORS） */
export async function fetchServerSubtitle(
  ms: MediaServer, token: string, itemId: string, index: number, mediaSourceId?: string,
): Promise<string> {
  if (isCustomAdapter(ms)) throw new Error('自定义适配器暂不支持服务器字幕，请加载本地字幕')
  const r = await call({ url: embySubtitleUrl(serverBase(ms), itemId, index, mediaSourceId, token), method: 'GET', headers: serverHeaders(ms, token) })
  if (r.status < 200 || r.status >= 300) throw new Error(`字幕读取失败：HTTP ${r.status}`)
  const body = r.body || ''
  if (!body.trim()) throw new Error('服务器返回了空字幕')
  return body.startsWith('WEBVTT') ? body : `WEBVTT\n\n${body}`
}

export async function serverItems(
  ms: MediaServer,
  token: string,
  folderId?: string,
  onProgress?: (p: { loaded: number; total?: number }) => void,
): Promise<VideoFile[]> {
  if (isCustomAdapter(ms)) {
    if (!folderId) return []
    const spec = ms.adapter as CustomAdapterSpec
    const req = buildCustomItemsRequest(spec, serverBase(ms), token, folderId)
    assertNotCooling(ms)
    const r = await call({ url: req.url, method: req.method, headers: req.headers })
    return parseCustomItems(spec, checked(r, '自定义适配器条目请求').json(), serverBase(ms), token)
  }
  if (isPlex(ms)) {
    if (!folderId) return []
    const r = await serverCall(ms, `/library/sections/${encodeURIComponent(folderId)}/all`, token)
    const list = r.json().MediaContainer?.Metadata ?? []
    return list.flatMap((x: {
      title?: string; year?: number; rating?: number; summary?: string; thumb?: string; art?: string
      type?: string; grandparentThumb?: string; grandparentArt?: string; grandparentRatingKey?: string; grandparentTitle?: string
      parentIndex?: number; index?: number
      Genre?: { tag?: string }[]
      Label?: { tag?: string }[]
      Media?: { Part?: { key?: string; size?: number; file?: string }[] }[]
    }): VideoFile[] => {
      const part = x.Media?.[0]?.Part?.[0]
      if (!part?.key) return []
      const genres = (x.Genre ?? []).map((g) => (g?.tag || '').trim()).filter((g, i, arr) => !!g && arr.indexOf(g) === i)
      const isEp = x.type === 'episode'
      const posterPath = isEp && x.grandparentThumb ? x.grandparentThumb : x.thumb
      const artPath = (isEp && x.grandparentArt) ? x.grandparentArt : (x.art || '')
      return [{
        path: part.key, name: x.title || part.key.split('/').pop() || '', size: part.size ?? 0,
        title: x.title, year: x.year, rating: x.rating, overview: x.summary, genres,
        tags: normalizeTags(x.Label),
        poster: posterPath ? `${serverBase(ms)}${posterPath}?X-Plex-Token=${encodeURIComponent(token)}` : '',
        backdrop: artPath ? `${serverBase(ms)}${artPath}?X-Plex-Token=${encodeURIComponent(token)}` : '',
        seriesTitle: isEp && x.grandparentTitle ? x.grandparentTitle : undefined,
        episodeTitle: isEp ? (x.title || undefined) : undefined,
        thumb: isEp && x.thumb ? `${serverBase(ms)}${x.thumb}?X-Plex-Token=${encodeURIComponent(token)}` : undefined,
        kind: isEp ? 'episode' : 'movie',
        showId: isEp ? (x.grandparentRatingKey || x.grandparentTitle || undefined) : undefined,
        season: isEp ? (x.parentIndex ?? 1) : undefined,
        episode: isEp ? (x.index ?? undefined) : undefined,
      }]
    })
  }
  // 优先走标准 Emby / Cuvee 用户作用域路径 /Users/{userId}/Items，并采用 Movie,Series 按部拉取（对齐 VidHub / Cuvee）；
  // 若服务端不认 /Users/{uid}/Items（404/405）则自动回退 /Items；若 Movie,Series 返回空则回退 Movie,Episode。
  const uid = await resolveEmbyUserId(ms, token)
  let itemsPath = uid ? `/Users/${encodeURIComponent(uid)}/Items` : '/Items'
  const sleepMs = (ms: number) => new Promise((r) => setTimeout(r, ms))
  const fetchPage = async (q: URLSearchParams): Promise<{ Items?: EmbyItem[]; TotalRecordCount?: number }> => {
    let lastErr: unknown
    for (let attempt = 1; attempt <= 3; attempt++) {
      try {
        const r = await withPagePermits(ms, () => serverCall(ms, itemsPath + '?' + q.toString(), token, { timeoutMs: 30_000 }))
        return r.json() as { Items?: EmbyItem[]; TotalRecordCount?: number }
      } catch (e) {
        lastErr = e
        const msg = String(e)
        if (itemsPath !== '/Items' && /HTTP\s+40[45]\b/i.test(msg)) {
          itemsPath = '/Items'
          continue
        }
        // 429 限流/冷却或鉴权 401/403 错误立即抛出、绝不重试
        if (/429|限流|冷却|过于频繁/.test(msg) || /HTTP\s+40[13]|HTTP\s+40[13]\b/i.test(msg)) throw e
        if (attempt < 3) await sleepMs(attempt === 1 ? 1000 : 2200)
      }
    }
    throw lastErr
  }
  const PAGE_SIZE = 500
  const fetchAllByTypes = async (includeTypes: string, fields: string): Promise<EmbyItem[]> => {
    const collected: EmbyItem[] = []
    const seenIds = new Set<string>()
    const addUnique = (list: EmbyItem[]): EmbyItem[] => {
      const fresh: EmbyItem[] = []
      for (const it of list) {
        const key = it.Id ? String(it.Id) : ''
        if (key && seenIds.has(key)) continue
        if (key) seenIds.add(key)
        fresh.push(it)
      }
      collected.push(...fresh)
      return fresh
    }
    const makeQuery = (start: number) => {
      const q = new URLSearchParams({
        Recursive: 'true', IncludeItemTypes: includeTypes, EnableTotalRecordCount: 'true',
        Fields: fields, Limit: String(PAGE_SIZE), StartIndex: String(start),
      })
      if (folderId) q.set('ParentId', folderId)
      return q
    }
    const firstData = await fetchPage(makeQuery(0))
    const firstItems = firstData.Items ?? []
    addUnique(firstItems)
    const rawTotal = typeof firstData.TotalRecordCount === 'number' ? firstData.TotalRecordCount : undefined
    const totalCount = rawTotal !== undefined && rawTotal > 0 ? rawTotal : undefined
    onProgress?.({ loaded: collected.length, total: totalCount })
    if (!firstItems.length) return collected

    // 部分 Emby 反代/公益服会把单页 Limit 截断为 100/200，步长必须以服务端实际单页返回数为准，不能硬按 500 跳页
    const effectiveStep = Math.max(1, Math.min(PAGE_SIZE, firstItems.length))
    // 若服务端返回真实总数且大于首屏：按实际步长并发拉齐
    if (totalCount !== undefined && totalCount > firstItems.length) {
      const offsets: number[] = []
      const maxTotal = Math.min(totalCount, effectiveStep * 2000)
      for (let s = firstItems.length; s < maxTotal; s += effectiveStep) offsets.push(s)
      let loaded = firstItems.length
      const pages = new Array<EmbyItem[]>(offsets.length)
      await mapLimit(offsets, 2, async (start, idx) => {
        try {
          const data = await fetchPage(makeQuery(start))
          const list = data.Items ?? []
          pages[idx] = list
          loaded += list.length
          onProgress?.({ loaded, total: totalCount })
        } catch (e) {
          // 429 限流/鉴权错误停止整轮，其余单页异常保留已拉取的分页
          if (/429|限流|冷却|过于频繁|HTTP\s+40[13]\b/i.test(String(e))) throw e
          pages[idx] = []
        }
      })
      for (const p of pages) if (p?.length) addUnique(p)
      return collected
    }

    // 服务端未返回 TotalRecordCount（或返回 0），或把 TotalRecordCount 写死为整百/整五十的页上限（如 100）：
    // 主动试探下一页，有新条目则继续顺序翻页，直到空页、不足一页或全部重复（防服务端忽略 StartIndex 死循环）
    const looksCapped = totalCount === undefined || (totalCount === firstItems.length && firstItems.length >= 50 && firstItems.length % 50 === 0 && firstItems.length < PAGE_SIZE)
    if (looksCapped) {
      for (let page = 1, start = firstItems.length; page < 2000; page++) {
        let data: { Items?: EmbyItem[]; TotalRecordCount?: number }
        try {
          data = await fetchPage(makeQuery(start))
        } catch (e) {
          if (/429|限流|冷却|过于频繁|HTTP\s+40[13]\b/i.test(String(e))) throw e
          break
        }
        const pageItems = data.Items ?? []
        if (!pageItems.length) break
        const fresh = addUnique(pageItems)
        const nextTotal = typeof data.TotalRecordCount === 'number' && data.TotalRecordCount > collected.length ? data.TotalRecordCount : undefined
        onProgress?.({ loaded: collected.length, total: nextTotal })
        if (!fresh.length) break
        start += pageItems.length
        if (nextTotal !== undefined && start >= nextTotal) break
        if (pageItems.length < effectiveStep) break
      }
    }
    return collected
  }

  // 优先按 Movie,Series 拉取（大幅提速且兼容 Cuvee / 公益服反代）；若返回为空再回退 Movie,Episode
  let rawItems = await fetchAllByTypes('Movie,Series', 'Path,MediaSources,Overview,Genres,Tags,Chapters,ImageTags,ProductionYear')
  if (!rawItems.length) {
    rawItems = await fetchAllByTypes('Movie,Episode', 'Path,MediaSources,Overview,Genres,Tags,Chapters,ImageTags')
  }
  // Emby 的 Episode 往往不自带 Genres：仅当回退拉取了 Episode 时补读 Series 分类
  const needSeries = rawItems.some((x) => x.Type === 'Episode' && !embyGenres(x).length)
  const seriesGenres = new Map<string, string[]>()
  if (needSeries) {
    try {
      for (let page = 0, start = 0; page < 500; page++) {
        const q = new URLSearchParams({
          Recursive: 'true', IncludeItemTypes: 'Series', Fields: 'Genres',
          Limit: '300', StartIndex: String(start),
        })
        if (folderId) q.set('ParentId', folderId)
        const data = await fetchPage(q)
        const list = data.Items ?? []
        for (const s of list) {
          const gs = embyGenres(s)
          if (s.Id && gs.length) seriesGenres.set(s.Id, gs)
        }
        if (!list.length) break
        start += list.length
        if (typeof data.TotalRecordCount === 'number' ? start >= data.TotalRecordCount : list.length < 300) break
      }
    } catch { /* 分类补全失败不影响剧集导入 */ }
  }
  // 保留 Movie / Series / Episode，过滤合集 BoxSet / 文件夹 Folder / 播放列表等非影视条目
  const mediaOnlyItems = rawItems.filter((x) => !x.Type || x.Type === 'Movie' || x.Type === 'Series' || x.Type === 'Episode')
  return mediaOnlyItems.map((x) => mapEmbyItemToVideoFile(ms, token, x, seriesGenres))
}

function mapEmbyItemToVideoFile(
  ms: MediaServer,
  token: string,
  x: EmbyItem,
  seriesGenres?: Map<string, string[]>,
): VideoFile {
  const isSeries = x.Type === 'Series'
  const isEp = x.Type === 'Episode'
  const isShow = isSeries || isEp
  const seriesId = isSeries ? x.Id : (x.SeriesId || '')
  const seriesName = isSeries ? (x.Name || '') : (x.SeriesName || '')
  const inherited = isEp && seriesId && seriesGenres ? (seriesGenres.get(seriesId) ?? []) : []
  const genres = [...new Set([...embyGenres(x), ...inherited])]
  const posterId = isEp && seriesId ? seriesId : x.Id
  const tag = isEp && seriesId && x.SeriesPrimaryImageTag
    ? `&tag=${encodeURIComponent(x.SeriesPrimaryImageTag)}`
    : (x.ImageTags?.Primary ? `&tag=${encodeURIComponent(x.ImageTags.Primary)}` : '')
  const ownBd = Array.isArray(x.BackdropImageTags) && x.BackdropImageTags.length > 0
  const parentBd = Array.isArray(x.ParentBackdropImageTags) && x.ParentBackdropImageTags.length > 0
  const backdropId = ownBd ? x.Id : (parentBd ? (x.ParentBackdropItemId || seriesId) : '')
  const backdropTag = ownBd ? x.BackdropImageTags![0] : (parentBd ? x.ParentBackdropImageTags![0] : '')
  const bdTagParam = backdropTag ? `&tag=${encodeURIComponent(backdropTag)}` : ''
  const baseUrl = serverBase(ms)
  const backdrop = backdropId
    ? `${baseUrl}/Items/${encodeURIComponent(backdropId)}/Images/Backdrop/0?api_key=${encodeURIComponent(token)}${bdTagParam}`
    : `${baseUrl}/Items/${encodeURIComponent(posterId)}/Images/Primary?api_key=${encodeURIComponent(token)}&maxWidth=2560&quality=95${tag}`
  const explicitNoPoster = !!x.ImageTags && !x.ImageTags.Primary && !(isEp && x.SeriesPrimaryImageTag)
  const primaryPoster = `${baseUrl}/Items/${encodeURIComponent(posterId)}/Images/Primary?api_key=${encodeURIComponent(token)}&maxWidth=900&quality=92${tag}`
  return {
    // Series 占位条目标记为 series:<id>，进入详情页或播放时按需拉取真实单集
    path: isSeries ? `series:${x.Id}` : x.Id,
    name: isSeries ? (x.Name || x.Id) : ((x.Path || x.Name || '').split(/[/\\]/).pop() || x.Name),
    size: x.MediaSources?.[0]?.Size ?? 0,
    title: isShow && seriesName ? seriesName : x.Name,
    year: x.ProductionYear, rating: x.CommunityRating, overview: x.Overview,
    genres,
    tags: normalizeTags(x.Tags),
    backdrop,
    poster: explicitNoPoster ? backdrop : primaryPoster,
    chapters: embyChapters(x),
    subtitles: embySubtitles(x),
    mediaSourceId: x.MediaSources?.[0]?.Id,
    mediaInfo: embyMediaInfo(x),
    kind: isShow ? 'episode' : 'movie',
    seriesTitle: isShow ? (seriesName || undefined) : undefined,
    episodeTitle: isEp ? (x.Name || undefined) : undefined,
    thumb: isEp ? `${baseUrl}/Items/${encodeURIComponent(x.Id)}/Images/Primary?api_key=${encodeURIComponent(token)}&maxWidth=960&quality=92` : undefined,
    showId: isShow ? (seriesId || seriesName || undefined) : undefined,
    season: isEp ? (x.ParentIndexNumber ?? 1) : (isSeries ? 1 : undefined),
    episode: isEp ? (x.IndexNumber ?? undefined) : (isSeries ? 0 : undefined),
  }
}

/** 打开剧集详情或直接播放 Series 占位条目时，按需拉取该剧全部分集（兼容标准 Emby / Jellyfin / Cuvee 公益服） */
export async function fetchServerSeriesEpisodes(
  ms: MediaServer,
  token: string,
  seriesId: string,
): Promise<VideoFile[]> {
  const cleanId = seriesId.replace(/^series:/, '').trim()
  if (!cleanId || !token || isPlex(ms) || isCustomAdapter(ms)) return []
  const uid = await resolveEmbyUserId(ms, token)
  const candidates: string[] = []
  const qShows = new URLSearchParams({ Fields: 'Path,MediaSources,Overview,Genres,Tags,Chapters,ImageTags' })
  if (uid) qShows.set('UserId', uid)
  candidates.push(`/Shows/${encodeURIComponent(cleanId)}/Episodes?${qShows.toString()}`)
  const qItems = new URLSearchParams({
    ParentId: cleanId, Recursive: 'true', IncludeItemTypes: 'Episode', Fields: 'Path,MediaSources,Overview,Genres,Tags,Chapters,ImageTags', Limit: '500',
  })
  if (uid) candidates.push(`/Users/${encodeURIComponent(uid)}/Items?${qItems.toString()}`)
  candidates.push(`/Items?${qItems.toString()}`)
  for (const path of candidates) {
    try {
      const r = await serverCall(ms, path, token, { timeoutMs: 25_000 })
      const list = (r.json()?.Items ?? []) as EmbyItem[]
      const eps = list.filter((x) => x && x.Id && (!x.Type || x.Type === 'Episode'))
      if (eps.length) {
        return eps.map((x) => mapEmbyItemToVideoFile(ms, token, { ...x, Type: 'Episode', SeriesId: x.SeriesId || cleanId }))
      }
    } catch { /* 尝试下一个兼容接口 */ }
  }
  return []
}

export interface ServerItemDetail {
  castMembers?: CastMember[]
  mediaInfo?: MediaInfo
  size?: number
  overview?: string
}

const serverDetailCache = new Map<string, ServerItemDetail>()

/** 打开详情页时按需拉取 Emby/Jellyfin 单条目演职人员（People）与完整媒体流规格；剧集无单集演员时回退拉取所属 Series 的 People */
export async function fetchServerItemDetail(
  ms: MediaServer,
  token: string,
  itemId: string,
  seriesId?: string,
): Promise<ServerItemDetail | null> {
  if (!itemId || !token || isPlex(ms) || isCustomAdapter(ms)) return null
  const cacheKey = `${ms.id}:${itemId}`
  const cached = serverDetailCache.get(cacheKey)
  if (cached) return cached
  try {
    const uid = await resolveEmbyUserId(ms, token)
    const base = serverBase(ms)
    const realId = itemId.replace(/^series:/, '')
    const fetchOne = async (id: string): Promise<EmbyItem | null> => {
      const q = 'Fields=People,MediaSources,Overview'
      try {
        const path = uid
          ? `/Users/${encodeURIComponent(uid)}/Items/${encodeURIComponent(id)}?${q}`
          : `/Items?Ids=${encodeURIComponent(id)}&${q}`
        const r = await serverCall(ms, path, token, { timeoutMs: 12_000 })
        const j = r.json()
        if (Array.isArray(j?.Items)) return (j.Items[0] as EmbyItem) || null
        return j?.Id ? (j as EmbyItem) : null
      } catch {
        const r = await serverCall(ms, `/Items?Ids=${encodeURIComponent(id)}&${q}`, token, { timeoutMs: 12_000 })
        const j = r.json()
        return (Array.isArray(j?.Items) ? j.Items[0] : null) as EmbyItem | null
      }
    }
    const raw = await fetchOne(realId)
    if (!raw) return null
    let castMembers = embyCastMembers(raw.People, base, token)
    const sid = seriesId || raw.SeriesId || ''
    if (!castMembers.length && sid && sid !== itemId) {
      const parent = await fetchOne(sid).catch(() => null)
      if (parent?.People?.length) castMembers = embyCastMembers(parent.People, base, token)
    }
    const detail: ServerItemDetail = {
      ...(castMembers.length ? { castMembers } : {}),
      ...(embyMediaInfo(raw) ? { mediaInfo: embyMediaInfo(raw) } : {}),
      ...(raw.MediaSources?.[0]?.Size ? { size: raw.MediaSources[0].Size } : {}),
      ...(raw.Overview ? { overview: raw.Overview } : {}),
    }
    serverDetailCache.set(cacheKey, detail)
    return detail
  } catch {
    return null
  }
}

export interface ServerPersonWorks {
  overview?: string
  works: VideoFile[]
}

const serverPersonWorksCache = new Map<string, ServerPersonWorks>()

/** 查询 Emby/Jellyfin 演员简介与该演员参演的全部电影/剧集（与 Cuvee 演员作品页一致） */
export async function fetchServerPersonWorks(
  ms: MediaServer,
  token: string,
  personName: string,
  personId?: string,
): Promise<ServerPersonWorks | null> {
  const cleanName = (personName || '').trim()
  const cleanId = (personId || '').trim()
  if ((!cleanName && !cleanId) || !token || isPlex(ms) || isCustomAdapter(ms)) return null
  const cacheKey = `${ms.id}:${cleanId || cleanName.toLowerCase()}`
  const cached = serverPersonWorksCache.get(cacheKey)
  if (cached) return cached
  try {
    const uid = await resolveEmbyUserId(ms, token)
    const fetchBio = async (): Promise<string | undefined> => {
      const bioUrls: string[] = []
      if (cleanId) {
        if (uid) bioUrls.push(`/Users/${encodeURIComponent(uid)}/Items/${encodeURIComponent(cleanId)}?Fields=Overview`)
        bioUrls.push(`/Items?Ids=${encodeURIComponent(cleanId)}&Fields=Overview`)
      }
      if (cleanName) {
        bioUrls.push(`/Persons/${encodeURIComponent(cleanName)}?Fields=Overview${uid ? `&UserId=${encodeURIComponent(uid)}` : ''}`)
      }
      for (const path of bioUrls) {
        try {
          const r = await serverCall(ms, path, token, { timeoutMs: 10_000 })
          const j = r.json()
          const ov = (Array.isArray(j?.Items) ? j.Items[0]?.Overview : j?.Overview) as string | undefined
          if (ov && ov.trim()) return ov.trim()
        } catch { /* 尝试下一个接口 */ }
      }
      return undefined
    }
    const fetchWorksBy = async (params: Record<string, string>): Promise<EmbyItem[]> => {
      const qs = new URLSearchParams({
        Recursive: 'true',
        IncludeItemTypes: 'Movie,Series',
        Fields: 'Overview,Genres,Tags,ImageTags,BackdropImageTags,ProductionYear,CommunityRating',
        SortBy: 'PremiereDate,ProductionYear,SortName',
        SortOrder: 'Descending',
        Limit: '120',
        ...params,
      })
      const candidates = uid
        ? [`/Users/${encodeURIComponent(uid)}/Items?${qs.toString()}`, `/Items?${qs.toString()}`]
        : [`/Items?${qs.toString()}`]
      for (const path of candidates) {
        try {
          const r = await serverCall(ms, path, token, { timeoutMs: 15_000 })
          const list = (r.json()?.Items ?? []) as EmbyItem[]
          const filtered = list.filter((x) => x && x.Id && (x.Type === 'Movie' || x.Type === 'Series'))
          if (filtered.length) return filtered
        } catch { /* 尝试下一个兼容接口 */ }
      }
      return []
    }
    const [overview, byId] = await Promise.all([
      fetchBio(),
      cleanId ? fetchWorksBy({ PersonIds: cleanId }) : Promise.resolve([] as EmbyItem[]),
    ])
    const rawWorks = byId.length ? byId : (cleanName ? await fetchWorksBy({ Person: cleanName }) : [])
    const works = rawWorks.map((x) => mapEmbyItemToVideoFile(ms, token, x))
    const result: ServerPersonWorks = { ...(overview ? { overview } : {}), works }
    serverPersonWorksCache.set(cacheKey, result)
    return result
  } catch {
    return null
  }
}

export function serverPlayUrl(ms: MediaServer, token: string, itemId: string): string {
  if (isCustomAdapter(ms)) return buildCustomStreamUrl(ms.adapter as CustomAdapterSpec, serverBase(ms), token, itemId)
  if (isPlex(ms)) return `${serverBase(ms)}${itemId.startsWith('/') ? '' : '/'}${itemId}?X-Plex-Token=${encodeURIComponent(token)}`
  return `${serverBase(ms)}/Videos/${encodeURIComponent(itemId)}/stream?Static=true&api_key=${encodeURIComponent(token)}`
}

export const CORS_NOTE = '浏览器直连第三方服务可能被 CORS 拦截；遇到连接失败会自动切换同源连接桥（仅转发目录/登录请求，不存放媒体）。原生协议请用 Windows / Android / Android TV 客户端。'

/**
 * 轻量库变更指纹（不拉全量列表，只发 1~2 个几 KB 请求）：
 * - Emby/Jellyfin：拉取 IncludeItemTypes=Movie,Episode 的总数 TotalRecordCount + 最新 DateCreated + 最新 DateLastSaved；
 * - Plex：各分区的 (key, updatedAt) 摘要；
 * - 自定义适配器或不支持时返回 null（上层回退原缓存/手动刷新逻辑，绝不误判跳过）。
 */
export async function probeServerFingerprint(ms: MediaServer, token?: string): Promise<string | null> {
  try {
    if (isCustomAdapter(ms)) return null
    if (isPlex(ms)) {
      const tk = token || ms.token || ''
      const r = await serverCall(ms, '/library/sections', tk)
      const dirs = (r.json()?.MediaContainer?.Directory ?? []) as Array<{ key?: string; updatedAt?: number; title?: string }>
      return `plex|${dirs.map(d => `${d.key}:${d.updatedAt || 0}`).sort().join(',')}`
    }
    const tk = token || ms.token || (await serverLogin(ms))
    const q1 = new URLSearchParams({ Recursive: 'true', IncludeItemTypes: 'Movie,Episode', Limit: '1', SortBy: 'DateCreated', SortOrder: 'Descending' })
    const r1 = await serverCall(ms, '/Items?' + q1.toString(), tk)
    const j1 = r1.json() as { TotalRecordCount?: number; Items?: Array<{ DateCreated?: string }> }
    const total = typeof j1.TotalRecordCount === 'number' ? j1.TotalRecordCount : (j1.Items || []).length
    const newestCreated = j1.Items?.[0]?.DateCreated || ''
    let newestSaved = ''
    try {
      const q2 = new URLSearchParams({ Recursive: 'true', IncludeItemTypes: 'Movie,Episode', Limit: '1', SortBy: 'DateLastSaved', SortOrder: 'Descending' })
      const r2 = await serverCall(ms, '/Items?' + q2.toString(), tk)
      const j2 = r2.json() as { Items?: Array<{ DateLastSaved?: string }> }
      newestSaved = j2.Items?.[0]?.DateLastSaved || ''
    } catch { /* 部分精简服务器不支持 DateLastSaved 排序，用总数与最新添加时间已足够 */ }
    return `v1|${total}|${newestCreated}|${newestSaved}`
  } catch {
    return null
  }
}

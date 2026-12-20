// 客户端直连层：WebDAV、AList/OpenList、Emby、Jellyfin、Plex。
// 浏览器受 CORS 与「<video> 不能自定义头」限制时，自动经同源「连接桥」转发目录/登录请求；
// 播放优先使用上游直链（AList raw_url / Emby api_key / Plex token），只有需要 Basic 认证的
// WebDAV 才用短时签名令牌走桥。桌面端/移动端使用原生网络栈，完全不经过桥。
import { api, absUrl } from './api'
import { identityHeaders, embyAuthorization } from './identity'
import { normalizeUrl, joinHostPort } from './storageCatalog'
import { isNative, nativeInvoke, convertFileSrc, type NativeEntry } from './native'
import {
  serverBaseCandidates, serviceReachable, mapLimit, type ServerCandidate, type DiagEntry,
} from './serverProbe'
import type { FileSource, MediaChapter, MediaServer, SubtitleTrack } from './config'
import { embyChapters, embySubtitles, embySubtitleUrl, type EmbyItem } from './embyMeta'

export interface DirEntry { path: string; name: string; isDir: boolean; size?: number }
export interface VideoFile {
  path: string; name: string; size: number
  poster?: string; title?: string; year?: number; rating?: number; overview?: string
  chapters?: MediaChapter[]
  subtitles?: SubtitleTrack[]
  mediaSourceId?: string
}
export interface ServerMediaFolder { id: string; name: string }

const VIDEO_EXT = /\.(mp4|mkv|avi|mov|m4v|ts|webm|flv|wmv|rmvb|iso|m2ts|strm)$/i
const EMBY_AUTH = embyAuthorization()

export type BridgeMode = 'auto' | 'direct' | 'bridge'
let mode: BridgeMode = 'auto'
export function setBridgeMode(m: BridgeMode) { mode = m }
export function getBridgeMode(): BridgeMode { return mode }

interface Call { url: string; method: 'GET' | 'POST' | 'PROPFIND'; headers?: Record<string, string>; body?: string }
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
  if (mode === 'direct') return direct(req)
  if (mode === 'bridge') return viaBridge(req)
  try {
    return await direct(req)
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

export interface ProbeResult { candidate: ServerCandidate; status: number; body: string }

/**
 * 逐个候选地址探测免鉴权端点，找到真正可达的地址并回报修正参数。
 * 解决历史配置把 https 站点存成 http:8096 / 端口或反代路径不对导致的「读取没反应」。
 */
export async function probeServer(ms: MediaServer, verifiedBase?: string): Promise<ProbeResult> {
  const candidates = serverBaseCandidates(ms)
  if (!candidates.length) throw new Error('服务器地址为空，请到「影视服务器」页编辑配置')
  const path = ms.kind === 'plex' ? '/identity' : '/System/Info/Public'
  const headers = { ...identityHeaders(), ...serverHeaders(ms, ms.token || '') }
  const errors: string[] = []
  const strong: ProbeResult[] = []
  const weak: ProbeResult[] = []
  const viaLabel = mode === 'bridge' ? '（连接桥）' : ''

  // 上次已验证可用的地址优先直连命中，跳过全部候选探测（常规刷新只发 1 个请求）
  if (verifiedBase) {
    const known = candidates.find((c) => c.url === verifiedBase)
    if (known) {
      const req: Call = { url: known.url + path, method: 'GET', headers }
      try {
        const r = mode === 'bridge'
          ? await viaBridge(req, PROBE_TIMEOUT)
          : await direct(req, PROBE_TIMEOUT)
        if (r.status === 200 && /ServerName|LocalAddress|MediaContainer|Version|Id"/i.test(r.body)) {
          diag('ok', '地址探测', `命中已验证地址 ${known.url}`)
          return { candidate: known, status: r.status, body: r.body }
        }
        diag('info', '地址探测', `已验证地址 ${known.url} 返回 HTTP ${r.status}，改走候选探测`)
      } catch (e) { diag('info', '地址探测', `已验证地址 ${known.url} 不可用：${String(e)}，改走候选探测`) }
    }
  }

  // 候选地址并发探测（有界并发 4）：不再逐个等超时，整体最多一个超时周期
  await mapLimit(candidates, 4, async (c) => {
    const started = Date.now()
    const req: Call = { url: c.url + path, method: 'GET', headers }
    diag('info', '地址探测', `尝试 ${shortUrl(req.url)}`)
    try {
      const r = mode === 'bridge'
        ? await viaBridge(req, PROBE_TIMEOUT)
        : await direct(req, PROBE_TIMEOUT)
      const result: ProbeResult = { candidate: c, status: r.status, body: r.body }
      const identified = r.status === 200 && /ServerName|LocalAddress|MediaContainer|Version|Id"/i.test(r.body)
      if (identified) {
        strong.push(result)
        diag('ok', '地址探测', `${c.url} 可用${viaLabel}（HTTP ${r.status}，已识别服务器）`, Date.now() - started)
      } else if (serviceReachable(r.status)) {
        weak.push(result)
        diag('info', '地址探测', `${c.url} 返回 HTTP ${r.status}${viaLabel}`, Date.now() - started)
      } else {
        errors.push(`${c.url} → HTTP ${r.status}`)
        diag('error', '地址探测', `${c.url} → HTTP ${r.status}${viaLabel}`, Date.now() - started)
      }
    } catch (e) {
      errors.push(`${c.url} → ${String(e)}`)
      diag('error', '地址探测', `${c.url}：${String(e)}`, Date.now() - started)
    }
  })

  // 浏览器 CORS 场景：直连全失败时只对原配置试一次连接桥
  if (!strong.length && !weak.length && mode === 'auto') {
    const c = candidates[0]
    try {
      const r = await viaBridge({ url: c.url + path, method: 'GET', headers }, PROBE_TIMEOUT)
      if (serviceReachable(r.status)) {
        diag('ok', '地址探测', `${c.url} 经连接桥可用（HTTP ${r.status}）`)
        return { candidate: c, status: r.status, body: r.body }
      }
    } catch (bridgeErr) { diag('info', '连接桥', `不可用：${String(bridgeErr)}`) }
  }
  // 原配置优先，其次按候选顺序；强匹配（识别到服务器标识）优先于弱匹配
  const rank = (x: ProbeResult) => candidates.findIndex((c) => c.url === x.candidate.url)
  strong.sort((a, b) => rank(a) - rank(b))
  weak.sort((a, b) => rank(a) - rank(b))
  if (strong.length) return strong[0]
  if (weak.length) {
    diag('ok', '地址探测', `未找到强匹配，采用可响应的 ${weak[0].candidate.url}（HTTP ${weak[0].status}）`)
    return weak[0]
  }
  throw new Error(`所有候选地址均不可达：\n${errors.join('\n')}`)
}

function checked(r: Reply, what: string): Reply {
  if (r.status < 200 || r.status >= 300) {
    const hint = r.status === 401 || r.status === 403
      ? '（账号密码 / 令牌不对，或目标服务未开放该接口的访问权限）'
      : r.status === 404 ? '（地址或路径不对，检查是否漏了 /dav 等路径）' : ''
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
function nativeFullPath(s: FileSource, rel: string): string {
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
  const t = token || ms.token || ''
  return {
    ...identityHeaders(), 'X-Emby-Authorization': EMBY_AUTH, 'X-Emby-Token': t,
    ...(t ? { Authorization: `MediaBrowser Token="${t}"` } : {}),
    Accept: 'application/json',
  }
}

async function serverCall(ms: MediaServer, path: string, token = '', init?: { method?: 'GET' | 'POST'; body?: string }): Promise<Reply> {
  const method = init?.method || 'GET'
  const headers = { ...serverHeaders(ms, token), ...(init?.body ? { 'Content-Type': 'application/json' } : {}) }
  return checked(await call({ url: serverBase(ms) + path, method, headers, body: init?.body }), '影视服务器请求')
}

async function embyToken(ms: MediaServer): Promise<string> {
  if (ms.token) return ms.token
  if (ms.auth_mode === 'token') throw new Error('请选择 API 密钥 / 令牌并填写')
  if (!ms.username || !ms.password) throw new Error('请填写 Emby/Jellyfin 用户名与密码，或改用 API 密钥')
  const r = await serverCall(ms, '/Users/AuthenticateByName', '', {
    method: 'POST', body: JSON.stringify({ Username: ms.username, Pw: ms.password }),
  })
  const data = r.json()
  const t = data.AccessToken || data.access_token
  if (!t) throw new Error('服务器未返回访问令牌')
  return t as string
}

export async function serverLogin(ms: MediaServer): Promise<string> {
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

export async function serverTest(ms: MediaServer): Promise<{ token: string; folders: number }> {
  const token = await serverLogin(ms)
  const folders = await serverFolders(ms, token)
  return { token, folders: folders.length }
}

export async function serverFolders(ms: MediaServer, token: string): Promise<ServerMediaFolder[]> {
  if (isPlex(ms)) {
    const r = await serverCall(ms, '/library/sections', token)
    const dirs = r.json().MediaContainer?.Directory ?? []
    return dirs.map((x: { key: string; title: string }) => ({ id: String(x.key), name: x.title }))
  }
  // 普通用户令牌读取 /Library/MediaFolders 会 403，回退到 /UserViews
  let r: Reply
  try { r = await serverCall(ms, '/Library/MediaFolders', token) }
  catch { r = await serverCall(ms, '/UserViews', token) }
  let items = r.json().Items ?? []
  // 普通用户 /Library/MediaFolders 可能返回 200 但 Items 为空：再试用户视图
  if (!items.length) {
    try { r = await serverCall(ms, '/UserViews', token); items = r.json().Items ?? [] }
    catch { /* 保留空结果，由上层提示 */ }
  }
  return items.map((x: { Id?: string; id?: string; Name?: string; name?: string }) => ({
    id: String(x.Id || x.id || ''), name: x.Name || x.name || '',
  }))
}

/** 读取 Emby 字幕轨并转为 WebVTT 文本（服务端负责格式转换；经直连/桥通道绕过 CORS） */
export async function fetchServerSubtitle(
  ms: MediaServer, token: string, itemId: string, index: number, mediaSourceId?: string,
): Promise<string> {
  const r = await call({ url: embySubtitleUrl(serverBase(ms), itemId, index, mediaSourceId, token), method: 'GET', headers: serverHeaders(ms, token) })
  if (r.status < 200 || r.status >= 300) throw new Error(`字幕读取失败：HTTP ${r.status}`)
  const body = r.body || ''
  if (!body.trim()) throw new Error('服务器返回了空字幕')
  return body.startsWith('WEBVTT') ? body : `WEBVTT\n\n${body}`
}

export async function serverItems(ms: MediaServer, token: string, folderId?: string): Promise<VideoFile[]> {
  if (isPlex(ms)) {
    if (!folderId) return []
    const r = await serverCall(ms, `/library/sections/${encodeURIComponent(folderId)}/all`, token)
    const list = r.json().MediaContainer?.Metadata ?? []
    return list.flatMap((x: {
      title?: string; year?: number; rating?: number; summary?: string; thumb?: string
      Media?: { Part?: { key?: string; size?: number }[] }[]
    }) => {
      const part = x.Media?.[0]?.Part?.[0]
      if (!part?.key) return []
      return [{
        path: part.key, name: x.title || part.key.split('/').pop() || '', size: part.size ?? 0,
        title: x.title, year: x.year, rating: x.rating, overview: x.summary,
        poster: x.thumb ? `${serverBase(ms)}${x.thumb}?X-Plex-Token=${encodeURIComponent(token)}` : '',
      }]
    })
  }
  const q = new URLSearchParams({
    Recursive: 'true', IncludeItemTypes: 'Movie,Episode',
    Fields: 'Path,MediaSources,Overview,Genres,Chapters', Limit: '500',
  })
  if (folderId) q.set('ParentId', folderId)
  const r = await serverCall(ms, '/Items?' + q.toString(), token)
  const items = r.json().Items ?? []
  return items.map((x: EmbyItem) => ({
    path: x.Id, name: (x.Path || x.Name || '').split(/[/\\]/).pop() || x.Name,
    size: x.MediaSources?.[0]?.Size ?? 0,
    title: x.Name, year: x.ProductionYear, rating: x.CommunityRating, overview: x.Overview,
    poster: `${serverBase(ms)}/Items/${encodeURIComponent(x.Id)}/Images/Primary?api_key=${encodeURIComponent(token)}&maxHeight=440`,
    chapters: embyChapters(x),
    subtitles: embySubtitles(x),
    mediaSourceId: x.MediaSources?.[0]?.Id,
  }))
}

export function serverPlayUrl(ms: MediaServer, token: string, itemId: string): string {
  if (isPlex(ms)) return `${serverBase(ms)}${itemId.startsWith('/') ? '' : '/'}${itemId}?X-Plex-Token=${encodeURIComponent(token)}`
  return `${serverBase(ms)}/Videos/${encodeURIComponent(itemId)}/stream?Static=true&api_key=${encodeURIComponent(token)}`
}

export const CORS_NOTE = '浏览器直连第三方服务可能被 CORS 拦截；遇到连接失败会自动切换同源连接桥（仅转发目录/登录请求，不存放媒体）。原生协议请用 Windows / Android / Android TV 客户端。'

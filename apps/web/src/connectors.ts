// 客户端直连层：浏览器可直连 WebDAV / AList / Emby / Jellyfin；
// SMB/本地目录由桌面(Tauri)或移动端(Flutter)原生实现，Web 端提示切换客户端。
import { identityHeaders } from './identity'
import type { FileSource, MediaServer } from './config'

export interface DirEntry {
  path: string
  name: string
  isDir: boolean
  size?: number
}

export interface VideoFile {
  path: string
  name: string
  size: number
}

const VIDEO_EXT = /\.(mp4|mkv|avi|mov|m4v|ts|webm|flv|wmv|rmvb|iso|m2ts|strm)$/i

function joinURL(base: string, p: string): string {
  const left = base.replace(/\/$/, '')
  const right = '/' + String(p || '').replace(/^\/+/, '').split('/').map(encodeURIComponent).join('/')
  return left + right
}

function cfgStr(s: FileSource, k: string): string {
  const v = s.config?.[k]
  return typeof v === 'string' ? v : v === undefined || v === null ? '' : String(v)
}

function sourceBase(s: FileSource): string {
  const raw = cfgStr(s, 'url') || cfgStr(s, 'host')
  if (!raw) throw new Error('缺少服务器地址')
  if (/^https?:\/\//.test(raw)) return raw.replace(/\/$/, '')
  const scheme = cfgStr(s, 'scheme') || 'http'
  const port = cfgStr(s, 'port')
  return `${scheme}://${raw}${port ? ':' + port : ''}`
}

function authHeaders(s: FileSource): Record<string, string> {
  const h: Record<string, string> = { ...identityHeaders() }
  const token = cfgStr(s, 'token')
  const user = cfgStr(s, 'username')
  const pass = cfgStr(s, 'password')
  if (token) h['Authorization'] = token
  else if (user) h['Authorization'] = 'Basic ' + btoa(`${user}:${pass}`)
  return h
}

async function checked(res: Response, what: string): Promise<Response> {
  if (!res.ok) throw new Error(`${what} 失败：HTTP ${res.status}`)
  return res
}

// ---------- WebDAV ----------

async function webdavPropfind(s: FileSource, dir: string): Promise<DirEntry[]> {
  const base = sourceBase(s)
  const res = await checked(await fetch(joinURL(base, dir || '/'), {
    method: 'PROPFIND', headers: { ...authHeaders(s), Depth: '1' },
  }), 'WebDAV 列目录')
  const xml = await res.text()
  const doc = new DOMParser().parseFromString(xml, 'application/xml')
  const basePath = new URL(base).pathname.replace(/\/$/, '')
  const out: DirEntry[] = []
  doc.querySelectorAll('response').forEach((node) => {
    const href = node.querySelector('href')?.textContent?.trim() || ''
    let p = decodeURIComponent(href)
    if (/^https?:\/\//.test(p)) p = new URL(p).pathname
    if (basePath && p.startsWith(basePath)) p = p.slice(basePath.length)
    p = p.replace(/^\/+/, '').replace(/\/$/, '')
    if (!p || p === dir.replace(/^\/+|\/+$/g, '')) return
    const isDir = !!node.querySelector('resourcetype collection')
    const size = Number(node.querySelector('getcontentlength')?.textContent || 0)
    out.push({ path: p, name: p.split('/').pop() || p, isDir, size })
  })
  return out
}

async function webdavVideos(s: FileSource, folder: string, cap = 2000): Promise<VideoFile[]> {
  const out: VideoFile[] = []
  const queue = [folder]
  while (queue.length && out.length < cap) {
    const dir = queue.shift() as string
    let entries: DirEntry[]
    try { entries = await webdavPropfind(s, dir) } catch { continue }
    for (const e of entries) {
      if (e.isDir) queue.push(e.path)
      else if (VIDEO_EXT.test(e.name)) out.push({ path: e.path, name: e.name, size: e.size ?? 0 })
    }
  }
  return out
}

// ---------- AList ----------

async function alistList(s: FileSource, dir: string): Promise<DirEntry[]> {
  const base = sourceBase(s)
  const path = '/' + String(dir || '/').replace(/^\/+|\/+$/g, '')
  const res = await checked(await fetch(base + '/api/fs/list', {
    method: 'POST',
    headers: { ...authHeaders(s), 'Content-Type': 'application/json' },
    body: JSON.stringify({ path, page: 1, per_page: 0, refresh: false }),
  }), 'AList 列目录')
  const data = await res.json()
  if (data.code !== 200) throw new Error(data.message || 'AList 返回错误')
  const content = data.data?.content ?? []
  return content.map((f: { name: string; is_dir: boolean; size: number }) => ({
    path: (path === '/' ? '' : path) + '/' + f.name,
    name: f.name, isDir: f.is_dir, size: f.size,
  }))
}

async function alistVideos(s: FileSource, folder: string, cap = 2000): Promise<VideoFile[]> {
  const out: VideoFile[] = []
  const queue = [folder]
  while (queue.length && out.length < cap) {
    const dir = queue.shift() as string
    let entries: DirEntry[]
    try { entries = await alistList(s, dir) } catch { continue }
    for (const e of entries) {
      if (e.isDir) queue.push(e.path)
      else if (VIDEO_EXT.test(e.name)) out.push({ path: e.path, name: e.name, size: e.size ?? 0 })
    }
  }
  return out
}

// ---------- 对外接口 ----------

export async function browseDir(s: FileSource, dir: string): Promise<DirEntry[]> {
  if (s.kind === 'webdav') return webdavPropfind(s, dir)
  if (s.kind === 'alist') return alistList(s, dir)
  if (s.kind === 'smb' || s.kind === 'local' || s.kind === 'cloud') {
    throw new Error('该来源需在桌面端 / 移动端连接（浏览器不支持本地或 SMB 直连）')
  }
  throw new Error(`暂不支持 ${s.kind} 的目录浏览`)
}

export async function listVideos(s: FileSource, folders: string[]): Promise<VideoFile[]> {
  const all: VideoFile[] = []
  for (const f of folders) {
    let part: VideoFile[] = []
    if (s.kind === 'webdav') part = await webdavVideos(s, f)
    else if (s.kind === 'alist') part = await alistVideos(s, f)
    else throw new Error('该来源需在桌面端 / 移动端扫描')
    for (const v of part) if (!all.some((x) => x.path === v.path)) all.push(v)
  }
  return all
}

export async function playUrl(s: FileSource, path: string): Promise<string> {
  if (s.kind === 'webdav') return joinURL(sourceBase(s), path)
  if (s.kind === 'alist') {
    const res = await checked(await fetch(sourceBase(s) + '/api/fs/get', {
      method: 'POST', headers: { ...authHeaders(s), 'Content-Type': 'application/json' },
      body: JSON.stringify({ path: '/' + String(path).replace(/^\/+/, ''), password: '' }),
    }), 'AList 获取直链')
    const data = await res.json()
    if (data.code !== 200 || !data.data?.raw_url) throw new Error(data.message || '未获取到直链')
    return data.data.raw_url as string
  }
  throw new Error('该来源没有可用的浏览器直连地址')
}

// ---------- 影视服务器（Emby / Jellyfin） ----------

export function serverBase(ms: MediaServer): string {
  const path = ms.path ? '/' + ms.path.replace(/^\/+|\/+$/g, '') : ''
  return `${ms.scheme}://${ms.host}:${ms.port}${path}`
}

export function serverHeaders(ms: MediaServer): Record<string, string> {
  const h: Record<string, string> = {
    ...identityHeaders(),
    'X-Emby-Authorization': `MediaBrowser Client="VidHub", Device="VidHub", Version="1.0.0"`,
  }
  const token = ms.password || ms.username || ''
  if (token) h['X-Emby-Token'] = ms.username && ms.password ? '' : token
  return h
}

// 通过用户名/密码登录拿访问令牌（Emby / Jellyfin 通用）
export async function serverLogin(ms: MediaServer): Promise<string> {
  const res = await checked(await fetch(serverBase(ms) + '/Users/AuthenticateByName', {
    method: 'POST',
    headers: { ...identityHeaders(), 'Content-Type': 'application/json', 'X-Emby-Authorization': 'MediaBrowser Client="VidHub", Device="VidHub", Version="1.0.0"' },
    body: JSON.stringify({ Username: ms.username, Pw: ms.password }),
  }), '影视服务器登录')
  const data = await res.json()
  const token = data.AccessToken || data.access_token
  if (!token) throw new Error('服务器未返回访问令牌')
  return token as string
}

export interface ServerMediaFolder { id: string; name: string; movieCount?: number; seriesCount?: number }

export async function serverFolders(ms: MediaServer, token?: string): Promise<ServerMediaFolder[]> {
  const h = { ...identityHeaders(), 'X-Emby-Token': token || '', 'X-Emby-Authorization': 'MediaBrowser Client="VidHub", Device="VidHub", Version="1.0.0"' }
  const res = await checked(await fetch(serverBase(ms) + '/Library/MediaFolders', { headers: h }), '读取媒体库')
  const data = await res.json()
  const items = data.Items ?? data.items ?? []
  return items.map((x: { Id?: string; id?: string; Name?: string; name?: string }) => ({ id: x.Id || x.id || '', name: x.Name || x.name || '' }))
}

export async function serverItems(ms: MediaServer, token: string, folderId?: string): Promise<VideoFile[]> {
  const q = new URLSearchParams({ Recursive: 'true', IncludeItemTypes: 'Movie,Episode', Fields: 'Path,MediaSources', Limit: '500' })
  if (folderId) q.set('ParentId', folderId)
  const res = await checked(await fetch(serverBase(ms) + '/Items?' + q.toString(), {
    headers: { ...identityHeaders(), 'X-Emby-Token': token, 'X-Emby-Authorization': 'MediaBrowser Client="VidHub", Device="VidHub", Version="1.0.0"' },
  }), '读取影视服务器条目')
  const data = await res.json()
  const items = data.Items ?? []
  return items.map((x: { Id: string; Name: string; Path?: string; MediaSources?: { Size?: number }[] }) => ({
    path: x.Id, name: (x.Path || x.Name || '').split('/').pop() || x.Name,
    size: x.MediaSources?.[0]?.Size ?? 0,
  }))
}

export function serverPlayUrl(ms: MediaServer, token: string, itemId: string): string {
  return `${serverBase(ms)}/Videos/${encodeURIComponent(itemId)}/stream?Static=true&api_key=${encodeURIComponent(token)}`
}

// 浏览器直连第三方服务需要对方允许 CORS；桌面/移动客户端用原生网络栈不受限
export const CORS_NOTE = '浏览器直连需要目标服务允许跨域(CORS)；如遇跨域限制，请使用桌面端或移动端。'

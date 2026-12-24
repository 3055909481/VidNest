import type { ListResponse, MediaItem, MissingEpisode, SeasonGroup, ShowGroup, Source, TaskStatus } from './types'

import {
  configuredServerUrl, saveServerUrl, normalizeServerUrl, resolveApiOrigin, DEFAULT_TAURI_URL,
} from './serverUrl.ts'

// Tauri 桌面壳中页面 origin 不是服务端地址，默认指向本机 8080；可在登录页「服务器设置」里改
const isTauri = typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window

/** 动态读取，用户改地址后立即生效（无需刷新） */
export function apiOrigin(): string {
  return resolveApiOrigin(
    (import.meta.env.VITE_API_ORIGIN as string | undefined) || '',
    isTauri, configuredServerUrl(),
  )
}
export { saveServerUrl, normalizeServerUrl, DEFAULT_TAURI_URL }
export function currentServerDisplay(): string { return apiOrigin() || location.origin }
const baseUrl = (): string => `${apiOrigin()}/api`

// 服务端返回的资源相对路径（字幕/截图/转码分片）在桌面壳中需补全 origin
export function absUrl(u: string): string {
  if (!u) return u
  if (/^https?:\/\//.test(u)) return u
  return `${apiOrigin()}${u.startsWith('/') ? '' : '/'}${u}`
}

/** 连通性探测：登录页「测试连接」用，失败原因可直接展示给用户 */
export async function testServer(raw: string): Promise<{ ok: boolean; url: string; detail: string }> {
  const url = normalizeServerUrl(raw) || apiOrigin() || location.origin
  const ctrl = new AbortController()
  const timer = setTimeout(() => ctrl.abort(), 6000)
  try {
    const res = await fetch(`${url}/api/health`, { signal: ctrl.signal })
    const data = await res.json().catch(() => ({})) as { service?: string }
    if (res.ok && data.service === 'vidnest') return { ok: true, url, detail: '服务端已就绪' }
    return { ok: false, url, detail: `HTTP ${res.status}：${url} 不是 VidRidge 服务端` }
  } catch (e) {
    return { ok: false, url, detail: /AbortError/i.test(String(e)) ? '连接超时（6 秒）' : '无法连接（容器未启动 / 地址端口不对 / 被防火墙拦截）' }
  } finally {
    clearTimeout(timer)
  }
}

const TOKEN_KEY = 'vidnest_tokens'

export interface StoredTokens {
  access: string
  refresh: string
}

export function getTokens(): StoredTokens | null {
  try {
    const raw = localStorage.getItem(TOKEN_KEY)
    if (!raw) return null
    const t = JSON.parse(raw)
    if (!t?.access) return null
    return t as StoredTokens
  } catch {
    return null
  }
}

export function saveTokens(t: StoredTokens | null) {
  if (!t) localStorage.removeItem(TOKEN_KEY)
  else localStorage.setItem(TOKEN_KEY, JSON.stringify(t))
}

export function hasToken(): boolean {
  return getTokens() !== null
}

// 浏览器设备 ID（登录时作为 device_id 上报，便于按设备吊销会话）
export function deviceId(): string {
  const k = 'vidnest-device-id'
  let id = localStorage.getItem(k)
  if (!id) {
    id = 'web-' + Math.random().toString(36).slice(2) + '-' + Math.random().toString(36).slice(2)
    localStorage.setItem(k, id)
  }
  return id
}

// 给媒体元素/播放器 URL 追加短时媒体令牌 mt（媒体端点不再接受长效 access token）
export function withMt(url: string, mt?: string): string {
  const u = absUrl(url)
  if (!mt) return u
  return u + (u.includes('?') ? '&' : '?') + 'mt=' + encodeURIComponent(mt)
}

export type MediaScope = 'direct' | 'hls' | 'subtitle' | 'screenshot' | 'trickplay' | 'download'

// 换取短时媒体令牌（scope + item 绑定）
export async function fetchMediaToken(itemId: string, scope: MediaScope): Promise<string> {
  const r = await request<{ token: string; expires_in: number }>('/media/token', {
    method: 'POST',
    body: JSON.stringify({ item_id: itemId, scope }),
  })
  return r.token
}

let refreshPromise: Promise<boolean> | null = null

async function tryRefresh(): Promise<boolean> {
  const tokens = getTokens()
  if (!tokens?.refresh) return false
  if (!refreshPromise) {
    refreshPromise = (async () => {
      try {
        const res = await fetch(`${baseUrl()}/auth/refresh`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ refresh_token: tokens.refresh }),
        })
        if (!res.ok) {
          saveTokens(null)
          return false
        }
        const data = await res.json()
        saveTokens({ access: data.access_token, refresh: data.refresh_token })
        return true
      } catch {
        return false
      } finally {
        refreshPromise = null
      }
    })()
  }
  return refreshPromise
}

async function request<T>(path: string, init?: RequestInit, retried = false): Promise<T> {
  const headers = new Headers(init?.headers)
  if (init?.body && !headers.has('Content-Type')) headers.set('Content-Type', 'application/json')
  const tokens = getTokens()
  if (tokens?.access) headers.set('Authorization', `Bearer ${tokens.access}`)
  const res = await fetch(`${baseUrl()}${path}`, { ...init, headers })
  if (res.status === 401 && !retried && !path.startsWith('/auth/')) {
    if (await tryRefresh()) return request<T>(path, init, true)
    saveTokens(null)
    window.dispatchEvent(new Event('vidnest:logout'))
  }
  if (!res.ok) throw new Error(`${res.status} ${await res.text()}`)
  return res.json() as Promise<T>
}

async function get<T>(path: string): Promise<T> {
  return request<T>(path)
}

async function post<T>(path: string, body?: unknown): Promise<T> {
  return request<T>(path, {
    method: 'POST',
    body: body === undefined ? undefined : JSON.stringify(body),
  })
}

async function put<T>(path: string, body?: unknown): Promise<T> {
  return request<T>(path, {
    method: 'PUT',
    body: body === undefined ? undefined : JSON.stringify(body),
  })
}

async function del<T>(path: string): Promise<T> {
  return request<T>(path, { method: 'DELETE' })
}

export interface TokenResponse {
  access_token: string
  refresh_token: string
  token_type: string
  expires_in: number
  user: { id: string; username: string; role: string }
}

export interface DeviceCodeInfo {
  user_code: string
  device_name: string
  platform: string
  status: string
  expires_in: number
  created_at?: string
}

export interface SyncChange {
  seq: number
  entity: string
  entity_id: string
  op: string
  payload: Record<string, unknown>
  device_id: string
  created_at: string
}

export interface BridgeResponse {
  status: number
  headers: Record<string, string>
  body_base64: string
}

export const api = {
  health: () => get<{ status: string; service: string }>('/health'),
  // ---- 浏览器连接桥（同源按需转发，桌面/移动端不走这里）----
  bridgeHttp: (body: { url: string; method: string; headers?: Record<string, string>; body?: string }) =>
    post<BridgeResponse>('/bridge/http', body),
  bridgeSign: (body: { url: string; headers?: Record<string, string> }) =>
    post<{ path: string; expires_in: number }>('/bridge/sign', body),
  // ---- auth ----
  register: (username: string, password: string, devId?: string) =>
    post<TokenResponse>('/auth/register', { username, password, device_id: devId ?? '' }),
  login: (username: string, password: string, devId?: string) =>
    post<TokenResponse>('/auth/login', { username, password, device_id: devId ?? '' }),
  logout: (all = false) => post<{ ok: boolean }>('/auth/logout' + (all ? '?all=true' : ''), {}),
  me: () => get<{ id: string; username: string; role: string }>('/auth/me'),
  // ---- 电视扫码配对（手机确认页用）----
  inspectDeviceCode: (userCode: string) =>
    get<DeviceCodeInfo>(`/auth/device/inspect?user_code=${encodeURIComponent(userCode)}`),
  approveDeviceCode: (userCode: string, deny = false) =>
    post<{ approved: boolean; device_name?: string; platform?: string; username?: string }>('/auth/device/approve', {
      user_code: userCode,
      deny,
    }),
  mediaToken: fetchMediaToken,
  // ---- sync ----
  syncPull: (since: number) => get<{ changes: SyncChange[]; cursor: number; has_more: boolean }>(`/sync/pull?since=${since}`),
  syncPush: (deviceId: string, ops: Array<{
    op_id: string; entity: string; entity_id: string; op: string; payload: Record<string, unknown>
  }>) => post<{ applied: string[]; conflicts: unknown[]; errors: unknown[]; last_seq: number }>('/sync/push', { device_id: deviceId, ops }),
  registerDevice: (id: string, name: string, platform: string) =>
    post<{ id: string; name: string; platform: string }>('/sync/devices', { id, name, platform }),
  devices: () => get<ListResponse<{ id: string; name: string; platform: string }>>('/sync/devices'),
  deleteDevice: (id: string) => del<{ deleted: boolean }>('/sync/devices/' + encodeURIComponent(id)),
  sources: () => get<ListResponse<Source>>('/sources'),
  createSource: (body: { kind: string; name: string; config: Record<string, unknown> }) =>
    post<Source>('/sources', body),
  updateSource: (id: string, body: { name?: string; config?: Record<string, unknown>; enabled?: boolean }) =>
    put<Source>(`/sources/${id}`, body),
  deleteSource: (id: string) => del<{ deleted: boolean }>(`/sources/${id}`),
  testSource: (kind: string, config: Record<string, unknown>) =>
    post<{ ok: boolean; entries?: number; error?: string }>('/sources/test', { kind, config }),
  scan: (id: string) => post<{ added: number; updated: number; skipped: number; marked_offline?: number }>(`/sources/${id}/scan`),
  movies: (q = '') => get<ListResponse<MediaItem>>(`/library/movies?q=${encodeURIComponent(q)}`),
  shows: () => get<ListResponse<ShowGroup>>('/library/shows'),
  seasons: (showId: string) => get<ListResponse<SeasonGroup>>(`/library/shows/${showId}/seasons`),
  episodes: (showId: string, season: number) =>
    get<ListResponse<MediaItem>>(`/library/shows/${showId}/seasons/${season}/episodes`),
  missingEpisodes: (showId: string) => get<ListResponse<MissingEpisode>>(`/library/shows/${showId}/missing`),
  tasks: () => get<ListResponse<TaskStatus>>('/tasks'),
  runTask: (name: string) => post<{ accepted: boolean; task: string }>(`/tasks/${encodeURIComponent(name)}/run`),
  search: (q: string) => get<ListResponse<MediaItem>>(`/search?q=${encodeURIComponent(q)}`),
  // ---- 跨设备配置同步（瘦同步中枢）----
  configs: () => get<ListResponse<UserConfig>>('/config'),
  getConfig: (key: string) => get<UserConfig>(`/config/${encodeURIComponent(key)}`),
  putConfig: (key: string, body: { payload: Record<string, unknown>; version?: number; sync_enabled?: boolean; device_id?: string }) =>
    put<UserConfig>(`/config/${encodeURIComponent(key)}`, body),
  deleteConfig: (key: string) => del<{ deleted: boolean }>(`/config/${encodeURIComponent(key)}`),
  probe: (id: string) => get<ProbeResult>(`/stream/${id}/probe`),
  state: (id: string) => get<PlaybackState>(`/playback/${id}/state`),
  saveState: (id: string, body: Partial<PlaybackState> & { device_id?: string }) =>
    put<PlaybackState>(`/playback/${id}/state`, body),
  continueWatching: () => get<ListResponse<ContinueItem>>('/playback/continue'),
  nextEpisode: (id: string) => get<MediaItem>(`/library/items/${id}/next`),
  subtitles: (id: string) => get<{ items: SubtitleEntry[]; total: number }>(`/stream/${id}/subtitles`),
  chapters: (id: string) => get<ChaptersResponse>(`/stream/${id}/chapters`),
  transcode: (id: string, opts?: TranscodeOptions) =>
    post<TranscodeTask>(`/stream/${id}/transcode`, opts ?? {}),
  transcodeStatus: (id: string) => get<TranscodeTask>(`/stream/${id}/transcode`),
  screenshotUrl: (id: string, tSec: number) => absUrl(`/api/stream/${id}/screenshot?t=${tSec}`),
  stopTranscode: (id: string) => post<{ stopped: boolean }>(`/stream/${id}/transcode/stop`),
  // ---- 在线字幕（OpenSubtitles）----
  searchSubtitles: (id: string, query = '', languages?: string[]) =>
    post<{ items: OnlineSubtitleResult[]; total: number }>(`/stream/${id}/subtitles/search`, { query, languages }),
  // ---- Trickplay 拖动预览雪碧图 ----
  startTrickplay: (id: string, opts?: TrickplayOptions & { force?: boolean }) =>
    post<TrickplayTask>(`/stream/${id}/trickplay`, opts ?? {}),
  trickplayStatus: (id: string) => get<TrickplayTask>(`/stream/${id}/trickplay`),
  // ---- 离线下载 ----
  createDownload: (itemId: string) => post<DownloadTask>('/downloads', { item_id: itemId }),
  downloads: () => get<ListResponse<DownloadTask>>('/downloads'),
  downloadStatus: (id: string) => get<DownloadTask>(`/downloads/${encodeURIComponent(id)}`),
  deleteDownload: (id: string) => del<{ deleted: boolean }>(`/downloads/${encodeURIComponent(id)}`),
}

export interface OnlineSubtitleResult {
  file_id: number
  language: string
  release?: string
  file_name?: string
  download_count: number
  hearing_impaired: boolean
  title?: string
  url: string
}

export interface TrickplayOptions {
  interval?: number
  width?: number
  cols?: number
  rows?: number
}

export interface TrickplayMeta {
  interval: number
  width: number
  height: number
  cols: number
  rows: number
  tile_count: number
  files: string[]
  generated_at: string
}

export interface TrickplayTask {
  item_id: string
  status: 'running' | 'done' | 'failed'
  error?: string
  meta?: TrickplayMeta
  base_url?: string
}

export interface DownloadTask {
  id: string
  item_id: string
  file_name: string
  status: 'running' | 'done' | 'failed' | 'canceled'
  bytes_total: number
  bytes_done: number
  error?: string
  started_at: string
  finished_at?: string
}

export interface SubtitleEntry {
  source: 'sidecar' | 'embedded' | 'online'
  name?: string
  index?: number
  format: string
  language?: string
  title?: string
  url: string
}

export interface SkipRange {
  start: number
  end: number
  kind: 'intro' | 'outro'
}

export interface ChaptersResponse {
  chapters: Chapter[]
  skip_ranges: SkipRange[]
  duration: number
}

export interface TranscodeOptions {
  audio_index?: number
  hdr_to_sdr?: boolean
  max_height?: number
}

export interface TranscodeTask {
  id: string
  item_id: string
  status: 'running' | 'done' | 'failed'
  hls_url?: string
  playlist?: string
  error?: string
}

export interface PlaybackState {
  item_id: string
  position_ms: number
  duration_ms: number
  played: boolean
  favorite: boolean
  version: number
  progress: number
  updated_at?: string
}

export interface ContinueItem extends PlaybackState {
  title: string
  path: string
  kind: string
}

export interface StreamInfo {
  index: number
  codec_name: string
  codec_type: 'video' | 'audio' | 'subtitle'
  width: number
  height: number
  language: string
  title?: string
  channels?: number
  pix_fmt?: string
  color_transfer?: string
}

export interface Chapter {
  start_time: number
  end_time: number
  title: string
}

export interface ProbeResult {
  duration: number
  container: string
  streams: StreamInfo[]
  has_video: boolean
  directplay: boolean
  hdr: boolean
  chapters?: Chapter[]
}

export interface UserConfig {
  key: string
  payload: Record<string, unknown>
  version: number
  sync_enabled: boolean
  device_id: string
  updated_at: string
}

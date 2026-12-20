import type { ListResponse, MediaItem, ShowGroup, Source } from './types'

// Tauri 桌面壳中页面 origin 为 tauri://localhost，API 需指向本机服务端
const isTauri = typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window
export const API_ORIGIN: string =
  (import.meta.env.VITE_API_ORIGIN as string | undefined) ||
  (isTauri ? 'http://127.0.0.1:8080' : '')
const BASE = `${API_ORIGIN}/api`

// 服务端返回的资源相对路径（字幕/截图/转码分片）在桌面壳中需补全 origin
export function absUrl(u: string): string {
  if (!u) return u
  if (/^https?:\/\//.test(u)) return u
  return `${API_ORIGIN}${u.startsWith('/') ? '' : '/'}${u}`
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

export function getAccessToken(): string {
  return getTokens()?.access ?? ''
}

// 给媒体元素 URL 追加 access token（<video>/<track>/<img> 不能带 Authorization 头）
export function withMediaToken(url: string): string {
  const tok = getAccessToken()
  const u = absUrl(url)
  if (!tok) return u
  return u + (u.includes('?') ? '&' : '?') + 'token=' + encodeURIComponent(tok)
}

let refreshPromise: Promise<boolean> | null = null

async function tryRefresh(): Promise<boolean> {
  const tokens = getTokens()
  if (!tokens?.refresh) return false
  if (!refreshPromise) {
    refreshPromise = (async () => {
      try {
        const res = await fetch(`${BASE}/auth/refresh`, {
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
  const res = await fetch(`${BASE}${path}`, { ...init, headers })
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

export interface TokenResponse {
  access_token: string
  refresh_token: string
  token_type: string
  expires_in: number
  user: { id: string; username: string; role: string }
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

export const api = {
  health: () => get<{ status: string; service: string }>('/health'),
  // ---- auth ----
  register: (username: string, password: string) =>
    post<TokenResponse>('/auth/register', { username, password }),
  login: (username: string, password: string) =>
    post<TokenResponse>('/auth/login', { username, password }),
  me: () => get<{ id: string; username: string; role: string }>('/auth/me'),
  // ---- sync ----
  syncPull: (since: number) => get<{ changes: SyncChange[]; cursor: number; has_more: boolean }>(`/sync/pull?since=${since}`),
  syncPush: (deviceId: string, ops: Array<{
    op_id: string; entity: string; entity_id: string; op: string; payload: Record<string, unknown>
  }>) => post<{ applied: string[]; conflicts: unknown[]; errors: unknown[]; last_seq: number }>('/sync/push', { device_id: deviceId, ops }),
  registerDevice: (id: string, name: string, platform: string) =>
    post<{ id: string; name: string; platform: string }>('/sync/devices', { id, name, platform }),
  devices: () => get<ListResponse<{ id: string; name: string; platform: string }>>('/sync/devices'),
  sources: () => get<ListResponse<Source>>('/sources'),
  createSource: (body: { kind: string; name: string; config: { root: string } }) =>
    post<Source>('/sources', body),
  scan: (id: string) => post<{ added: number; updated: number; skipped: number }>(`/sources/${id}/scan`),
  movies: (q = '') => get<ListResponse<MediaItem>>(`/library/movies?q=${encodeURIComponent(q)}`),
  shows: () => get<ListResponse<ShowGroup>>('/library/shows'),
  search: (q: string) => get<ListResponse<MediaItem>>(`/search?q=${encodeURIComponent(q)}`),
  probe: (id: string) => get<ProbeResult>(`/stream/${id}/probe`),
  state: (id: string) => get<PlaybackState>(`/playback/${id}/state`),
  saveState: (id: string, body: Partial<PlaybackState> & { device_id?: string }) =>
    fetch(`${BASE}/playback/${id}/state`, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    }).then((r) => { if (!r.ok) throw new Error(`${r.status}`); return r.json() as Promise<PlaybackState> }),
  continueWatching: () => get<ListResponse<ContinueItem>>('/playback/continue'),
  nextEpisode: (id: string) => get<MediaItem>(`/library/items/${id}/next`),
  subtitles: (id: string) => get<{ items: SubtitleEntry[]; total: number }>(`/stream/${id}/subtitles`),
  chapters: (id: string) => get<ChaptersResponse>(`/stream/${id}/chapters`),
  transcode: (id: string, opts?: TranscodeOptions) =>
    post<TranscodeTask>(`/stream/${id}/transcode`, opts ?? {}),
  transcodeStatus: (id: string) => get<TranscodeTask>(`/stream/${id}/transcode`),
  screenshotUrl: (id: string, tSec: number) => withMediaToken(`/api/stream/${id}/screenshot?t=${tSec}`),
}

export interface SubtitleEntry {
  source: 'sidecar' | 'embedded'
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

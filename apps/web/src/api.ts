import type { ListResponse, MediaItem, ShowGroup, Source } from './types'

const BASE = '/api'

async function get<T>(path: string): Promise<T> {
  const res = await fetch(`${BASE}${path}`)
  if (!res.ok) throw new Error(`${res.status} ${await res.text()}`)
  return res.json()
}

async function post<T>(path: string, body?: unknown): Promise<T> {
  const res = await fetch(`${BASE}${path}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  if (!res.ok) throw new Error(`${res.status} ${await res.text()}`)
  return res.json()
}

export const api = {
  health: () => get<{ status: string; service: string }>('/health'),
  sources: () => get<ListResponse<Source>>('/sources'),
  createSource: (body: { kind: string; name: string; config: { root: string } }) =>
    post<Source>('/sources', body),
  scan: (id: string) => post<{ added: number; updated: number; skipped: number }>(`/sources/${id}/scan`),
  movies: (q = '') => get<ListResponse<MediaItem>>(`/library/movies?q=${encodeURIComponent(q)}`),
  shows: () => get<ListResponse<ShowGroup>>('/library/shows'),
  search: (q: string) => get<ListResponse<MediaItem>>(`/search?q=${encodeURIComponent(q)}`),
  probe: (id: string) => get<{ directplay: boolean; duration: number; streams: unknown[] }>(`/stream/${id}/probe`),
  state: (id: string) => get<PlaybackState>(`/playback/${id}/state`),
  saveState: (id: string, body: Partial<PlaybackState> & { device_id?: string }) =>
    fetch(`${BASE}/playback/${id}/state`, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    }).then((r) => { if (!r.ok) throw new Error(`${r.status}`); return r.json() as Promise<PlaybackState> }),
  continueWatching: () => get<ListResponse<ContinueItem>>('/playback/continue'),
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

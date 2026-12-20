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
}

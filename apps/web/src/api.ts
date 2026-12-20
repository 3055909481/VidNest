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
  screenshotUrl: (id: string, tSec: number) => `/api/stream/${id}/screenshot?t=${tSec}`,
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

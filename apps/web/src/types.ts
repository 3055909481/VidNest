export interface MediaItem {
  id: string
  source_id: string
  kind: 'movie' | 'episode'
  path: string
  size: number
  title: string
  original_title: string
  year: number | null
  season: number | null
  episode: number | null
  show_id: string | null
  tmdb_id: string
  metadata: Record<string, unknown>
  available: boolean
}

export interface ShowGroup {
  show_id: string
  title: string
  episode_count: number
}

export interface Source {
  id: string
  kind: string
  name: string
  config: Record<string, unknown>
  enabled: boolean
  last_scan_at: string | null
}

export interface ListResponse<T> {
  items: T[]
  total: number
}

export interface SeasonGroup {
  season: number
  episode_count: number
}

export interface MissingEpisode {
  season: number
  episode: number
}

export interface TaskStatus {
  name: string
  interval_seconds: number
  running: boolean
  last_run?: string
  last_duration_ms: number
  last_error?: string
  last_summary?: string
}

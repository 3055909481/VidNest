import { useEffect, useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import { api } from './api'
import type { MediaItem, ShowGroup } from './types'

interface Props {
  show: ShowGroup
  onBack: () => void
  onPlay: (item: MediaItem) => void
}

export default function ShowDetail({ show, onBack, onPlay }: Props) {
  const seasons = useQuery({
    queryKey: ['seasons', show.show_id],
    queryFn: () => api.seasons(show.show_id),
  })
  const [season, setSeason] = useState<number | null>(null)
  useEffect(() => {
    if (season === null && seasons.data?.items.length) {
      setSeason(seasons.data.items[0].season)
    }
  }, [seasons.data, season])

  const episodes = useQuery({
    queryKey: ['episodes', show.show_id, season],
    queryFn: () => api.episodes(show.show_id, season as number),
    enabled: season !== null,
  })
  const missing = useQuery({
    queryKey: ['missing', show.show_id],
    queryFn: () => api.missingEpisodes(show.show_id),
  })

  return (
    <div className="show-detail">
      <div className="detail-header">
        <button onClick={onBack}>← 返回剧集</button>
        <h2>{show.title}</h2>
        <span className="hint">{show.episode_count} 集</span>
      </div>

      {seasons.isLoading && <div className="empty">加载季列表…</div>}
      {seasons.isError && <div className="empty">加载季列表失败：{String(seasons.error)}</div>}
      {seasons.data && seasons.data.items.length === 0 && <div className="empty">暂无季信息</div>}

      {seasons.data && seasons.data.items.length > 0 && (
        <>
          <div className="season-tabs">
            {seasons.data.items.map((s) => (
              <button
                key={s.season}
                className={season === s.season ? 'chip active' : 'chip'}
                onClick={() => setSeason(s.season)}
              >
                第 {s.season} 季（{s.episode_count} 集）
              </button>
            ))}
          </div>
          {episodes.isLoading && <div className="empty">加载剧集…</div>}
          {episodes.data && (
            <div className="episode-grid">
              {episodes.data.items.map((ep) => (
                <button key={ep.id} className="episode-card" onClick={() => onPlay(ep)} title={ep.path}>
                  <span className="ep-badge">
                    S{String(ep.season ?? 0).padStart(2, '0')}E{String(ep.episode ?? 0).padStart(2, '0')}
                  </span>
                  <span className="ep-title">{ep.title}</span>
                  <span className="hint">{ep.year ?? '—'}</span>
                </button>
              ))}
            </div>
          )}
          {missing.data && missing.data.items.length > 0 && (
            <div className="hint missing-line">
              缺失集：
              {missing.data.items.map((m) => ` S${m.season}E${m.episode}`).join(',')}
            </div>
          )}
        </>
      )}
    </div>
  )
}

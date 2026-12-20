import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { api } from './api'
import type { MediaItem } from './types'
import Player from './Player'

function Poster({ item, onClick }: { item: MediaItem; onClick: () => void }) {
  return (
    <div className="card" title={item.path} onClick={onClick} style={{ cursor: 'pointer' }}>
      <div className="poster">
        <span className="badge">{item.kind === 'movie' ? '电影' : `S${item.season ?? 0}E${item.episode ?? 0}`}</span>
        <span className="poster-title">{item.title}</span>
      </div>
      <div className="card-meta">
        <span>{item.year ?? '—'}</span>
        <span className="path">{item.path.split('/').pop()}</span>
      </div>
    </div>
  )
}

export default function App() {
  const qc = useQueryClient()
  const [tab, setTab] = useState<'movies' | 'shows' | 'sources'>('movies')
  const [search, setSearch] = useState('')
  const [playing, setPlaying] = useState<MediaItem | null>(null)

  const health = useQuery({ queryKey: ['health'], queryFn: api.health })
  const movies = useQuery({ queryKey: ['movies', search], queryFn: () => api.movies(search), enabled: tab === 'movies' })
  const shows = useQuery({ queryKey: ['shows'], queryFn: api.shows, enabled: tab === 'shows' })
  const sources = useQuery({ queryKey: ['sources'], queryFn: api.sources, enabled: tab === 'sources' })

  const [root, setRoot] = useState('')
  const createSrc = useMutation({
    mutationFn: () => api.createSource({ kind: 'local', name: '本地媒体', config: { root } }),
    onSuccess: () => { setRoot(''); qc.invalidateQueries({ queryKey: ['sources'] }) },
  })
  const scanSrc = useMutation({
    mutationFn: (id: string) => api.scan(id),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['movies'] }); qc.invalidateQueries({ queryKey: ['shows'] }) },
  })

  const items = tab === 'movies' ? (search ? undefined : movies.data?.items) : undefined
  const searchResults = useQuery({
    queryKey: ['search', search],
    queryFn: () => api.search(search),
    enabled: tab === 'movies' && search.trim().length > 0,
  })
  const display = tab === 'movies' && search ? searchResults.data?.items : items

  return (
    <div className="app">
      <header>
        <div className="brand">VidNest <span className="ver">P0</span></div>
        <nav>
          <button className={tab === 'movies' ? 'active' : ''} onClick={() => setTab('movies')}>电影</button>
          <button className={tab === 'shows' ? 'active' : ''} onClick={() => setTab('shows')}>剧集</button>
          <button className={tab === 'sources' ? 'active' : ''} onClick={() => setTab('sources')}>媒体源</button>
        </nav>
        <div className="status">
          {health.data?.status === 'ok' ? <span className="dot ok" /> : <span className="dot bad" />}
          {health.data?.service ?? 'connecting'}
        </div>
      </header>

      {tab === 'movies' && (
        <>
          <div className="toolbar">
            <input
              placeholder="搜索标题或路径…"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
            <span className="count">{display?.length ?? 0} 部</span>
          </div>
          <div className="grid">
            {display?.map((it) => <Poster key={it.id} item={it} onClick={() => setPlaying(it)} />)}
            {display?.length === 0 && <div className="empty">暂无影片，去「媒体源」添加目录并扫描</div>}
          </div>
        </>
      )}

      {tab === 'shows' && (
        <div className="grid">
          {shows.data?.items.map((s) => (
            <div className="card" key={s.show_id}>
              <div className="poster"><span className="poster-title">{s.title}</span></div>
              <div className="card-meta"><span>{s.episode_count} 集</span></div>
            </div>
          ))}
          {shows.data?.items.length === 0 && <div className="empty">暂无剧集</div>}
        </div>
      )}

      {tab === 'sources' && (
        <div className="sources">
          <div className="add-source">
            <input placeholder="本地目录绝对路径" value={root} onChange={(e) => setRoot(e.target.value)} />
            <button onClick={() => createSrc.mutate()} disabled={!root || createSrc.isPending}>添加</button>
          </div>
          {sources.data?.items.map((s) => (
            <div className="source-row" key={s.id}>
              <div>
                <strong>{s.name}</strong> <span className="kind">{s.kind}</span>
                <div className="path">{s.config.root}</div>
              </div>
              <button onClick={() => scanSrc.mutate(s.id)} disabled={scanSrc.isPending}>
                {scanSrc.isPending ? '扫描中…' : '扫描'}
              </button>
            </div>
          ))}
          {scanSrc.data && <div className="scan-result">扫描完成：新增 {scanSrc.data.added} / 更新 {scanSrc.data.updated} / 跳过 {scanSrc.data.skipped}</div>}
        </div>
      )}

      {playing && <Player
        item={playing}
        onNext={(next) => { setPlaying(next); qc.invalidateQueries({ queryKey: ['continue'] }) }}
        onClose={() => { setPlaying(null); qc.invalidateQueries({ queryKey: ['movies'] }) }}
      />}
    </div>
  )
}

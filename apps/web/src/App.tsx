import { useCallback, useEffect, useState } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { api, API_ORIGIN, absUrl, deviceId, getTokens, hasToken, saveTokens, type ContinueItem } from './api'
import type { MediaItem, ShowGroup } from './types'
import Player from './Player'
import Login from './Login'
import Sources from './Sources'
import ShowDetail from './ShowDetail'

interface AuthUser {
  id: string
  username: string
  role: string
}

function Poster({ item, onClick }: { item: MediaItem; onClick: () => void }) {
  const rawLocal = item.metadata?.poster_local
  const rawPoster = item.metadata?.poster_url
  const local = typeof rawLocal === 'string' ? absUrl(rawLocal) : ''
  const remote = typeof rawPoster === 'string' ? rawPoster : ''
  // 优先本地缓存图片（/api/images/…），失败回退 TMDB 外链
  const [poster, setPoster] = useState(local || remote)
  useEffect(() => { setPoster(local || remote) }, [local, remote])
  return (
    <div className="card" title={item.path} onClick={onClick} style={{ cursor: 'pointer' }}>
      <div className="poster">
        {poster && (
          <img
            className="poster-img"
            src={poster}
            alt=""
            loading="lazy"
            onError={() => { if (remote && poster !== remote) setPoster(remote) }}
          />
        )}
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

// ContinueItem 转为 Player 需要的 MediaItem 形状
function continueToItem(c: ContinueItem): MediaItem {
  return {
    id: c.item_id,
    source_id: '',
    kind: c.kind === 'episode' ? 'episode' : 'movie',
    path: c.path,
    size: 0,
    title: c.title,
    original_title: '',
    year: null,
    season: null,
    episode: null,
    show_id: null,
    tmdb_id: '',
    metadata: {},
    available: true,
  }
}

export default function App() {
  const qc = useQueryClient()
  const [user, setUser] = useState<AuthUser | null>(null)
  const [checking, setChecking] = useState(true)
  const [tab, setTab] = useState<'movies' | 'shows' | 'sources'>('movies')
  const [search, setSearch] = useState('')
  const [playing, setPlaying] = useState<MediaItem | null>(null)
  const [selectedShow, setSelectedShow] = useState<ShowGroup | null>(null)
  const [wsLive, setWsLive] = useState(false)

  // 启动时用已存 token 校验登录态
  useEffect(() => {
    let cancelled = false
    ;(async () => {
      if (!hasToken()) {
        setChecking(false)
        return
      }
      try {
        const me = await api.me()
        if (!cancelled) setUser(me)
      } catch {
        saveTokens(null)
      } finally {
        if (!cancelled) setChecking(false)
      }
    })()
    const onLogout = () => { setUser(null); setPlaying(null); setSelectedShow(null) }
    window.addEventListener('vidnest:logout', onLogout)
    return () => {
      cancelled = true
      window.removeEventListener('vidnest:logout', onLogout)
    }
  }, [])

  // 登录后：注册设备 + 建立 WS 同步通道
  useEffect(() => {
    if (!user) {
      setWsLive(false)
      return
    }
    let ws: WebSocket | null = null
    let closed = false
    let reconnectTimer: number | null = null

    api.registerDevice(deviceId(), 'Web', 'web').catch(() => {})

    const connect = async () => {
      if (closed) return
      // access token 15 分钟过期；WS 握手无法处理刷新，重连前先走一次 HTTP 触发 401 自动刷新
      try {
        await api.me()
      } catch {
        /* 刷新失败时 request() 已触发 vidnest:logout */
      }
      const tokens = getTokens()
      if (!tokens?.access || closed) return
      const origin = API_ORIGIN || location.origin
      const wsUrl = origin.replace(/^http/, 'ws') + '/ws/sync?token=' + encodeURIComponent(tokens.access)
      ws = new WebSocket(wsUrl)
      ws.onopen = () => setWsLive(true)
      ws.onmessage = (ev) => {
        try {
          const msg = JSON.parse(ev.data)
          if (msg.type === 'change') {
            qc.invalidateQueries({ queryKey: ['state'] })
            qc.invalidateQueries({ queryKey: ['continue'] })
          }
        } catch { /* ignore */ }
      }
      ws.onclose = () => {
        setWsLive(false)
        if (!closed) reconnectTimer = window.setTimeout(connect, 3000)
      }
      ws.onerror = () => ws?.close()
    }
    connect()

    return () => {
      closed = true
      if (reconnectTimer !== null) clearTimeout(reconnectTimer)
      ws?.close()
    }
  }, [user, qc])

  const logout = useCallback(() => {
    // 通知服务端吊销当前会话与 access token，再清本地状态
    void api.logout().catch(() => {})
    saveTokens(null)
    setUser(null)
    setPlaying(null)
    setSelectedShow(null)
    qc.clear()
  }, [qc])

  const health = useQuery({ queryKey: ['health'], queryFn: api.health })
  const movies = useQuery({ queryKey: ['movies', search], queryFn: () => api.movies(search), enabled: !!user && tab === 'movies' })
  const shows = useQuery({ queryKey: ['shows'], queryFn: api.shows, enabled: !!user && tab === 'shows' })
  const continueQuery = useQuery({
    queryKey: ['continue'],
    queryFn: api.continueWatching,
    enabled: !!user && tab === 'movies' && search.trim().length === 0,
  })
  const searchResults = useQuery({
    queryKey: ['search', search],
    queryFn: () => api.search(search),
    enabled: !!user && tab === 'movies' && search.trim().length > 0,
  })
  const items = tab === 'movies' ? (search ? undefined : movies.data?.items) : undefined
  const display = tab === 'movies' && search ? searchResults.data?.items : items

  if (checking) {
    return <div className="login-wrap"><div className="login-card"><div className="brand">VidNest</div><div className="login-sub">连接中…</div></div></div>
  }
  if (!user) {
    return <Login onAuthed={(u) => setUser(u)} />
  }

  const closePlayer = () => {
    setPlaying(null)
    qc.invalidateQueries({ queryKey: ['movies'] })
    qc.invalidateQueries({ queryKey: ['continue'] })
    qc.invalidateQueries({ queryKey: ['shows'] })
  }

  return (
    <div className="app">
      <header>
        <div className="brand">VidNest</div>
        <nav>
          <button className={tab === 'movies' ? 'active' : ''} onClick={() => setTab('movies')}>电影</button>
          <button className={tab === 'shows' ? 'active' : ''} onClick={() => setTab('shows')}>剧集</button>
          <button className={tab === 'sources' ? 'active' : ''} onClick={() => setTab('sources')}>媒体源</button>
        </nav>
        <div className="status">
          <span className={wsLive ? 'dot ok' : 'dot bad'} title={wsLive ? '实时同步已连接' : '实时同步断开'} />
          <span className="user-chip">{user.username}{user.role === 'admin' ? ' · 管理员' : ''}</span>
          <button className="logout-btn" onClick={logout}>退出</button>
          {health.data?.status === 'ok' ? <span className="dot ok" /> : <span className="dot bad" />}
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

          {!search && continueQuery.data && continueQuery.data.items.length > 0 && (
            <section className="continue-section">
              <h3>继续观看</h3>
              <div className="continue-row">
                {continueQuery.data.items.map((c) => (
                  <button key={c.item_id} className="continue-card" onClick={() => setPlaying(continueToItem(c))} title={c.path}>
                    <div className="continue-title">{c.title}</div>
                    <div className="progress"><span style={{ width: `${Math.round(Math.min(1, c.progress) * 100)}%` }} /></div>
                    <div className="hint">
                      {Math.round(Math.min(1, c.progress) * 100)}% · {c.kind === 'episode' ? '剧集' : '电影'}
                    </div>
                  </button>
                ))}
              </div>
            </section>
          )}

          <div className="grid">
            {display?.map((it) => <Poster key={it.id} item={it} onClick={() => setPlaying(it)} />)}
            {display?.length === 0 && <div className="empty">暂无影片，去「媒体源」添加目录并扫描</div>}
          </div>
        </>
      )}

      {tab === 'shows' && (
        selectedShow ? (
          <ShowDetail show={selectedShow} onBack={() => setSelectedShow(null)} onPlay={(ep) => setPlaying(ep)} />
        ) : (
          <div className="grid">
            {shows.data?.items.map((s) => (
              <div className="card" key={s.show_id} onClick={() => setSelectedShow(s)} style={{ cursor: 'pointer' }}>
                <div className="poster"><span className="poster-title">{s.title}</span></div>
                <div className="card-meta"><span>{s.episode_count} 集</span></div>
              </div>
            ))}
            {shows.data?.items.length === 0 && <div className="empty">暂无剧集</div>}
          </div>
        )
      )}

      {tab === 'sources' && <Sources />}

      {playing && <Player
        item={playing}
        onNext={(next) => { setPlaying(next); qc.invalidateQueries({ queryKey: ['continue'] }) }}
        onClose={closePlayer}
      />}
    </div>
  )
}

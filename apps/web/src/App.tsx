import { useCallback, useEffect, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { api, API_ORIGIN, getTokens, hasToken, saveTokens } from './api'
import type { MediaItem } from './types'
import Player from './Player'
import Login from './Login'

interface AuthUser {
  id: string
  username: string
  role: string
}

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

function deviceId(): string {
  const k = 'vidnest-device-id'
  let id = localStorage.getItem(k)
  if (!id) {
    id = 'web-' + Math.random().toString(36).slice(2) + '-' + Math.random().toString(36).slice(2)
    localStorage.setItem(k, id)
  }
  return id
}

export default function App() {
  const qc = useQueryClient()
  const [user, setUser] = useState<AuthUser | null>(null)
  const [checking, setChecking] = useState(true)
  const [tab, setTab] = useState<'movies' | 'shows' | 'sources'>('movies')
  const [search, setSearch] = useState('')
  const [playing, setPlaying] = useState<MediaItem | null>(null)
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
    const onLogout = () => { setUser(null); setPlaying(null) }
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
    saveTokens(null)
    setUser(null)
    setPlaying(null)
    qc.clear()
  }, [qc])

  const health = useQuery({ queryKey: ['health'], queryFn: api.health })
  const movies = useQuery({ queryKey: ['movies', search], queryFn: () => api.movies(search), enabled: !!user && tab === 'movies' })
  const shows = useQuery({ queryKey: ['shows'], queryFn: api.shows, enabled: !!user && tab === 'shows' })
  const sources = useQuery({ queryKey: ['sources'], queryFn: api.sources, enabled: !!user && tab === 'sources' })

  const [root, setRoot] = useState('')
  const createSrc = useMutation({
    mutationFn: () => api.createSource({ kind: 'local', name: '本地媒体', config: { root } }),
    onSuccess: () => { setRoot(''); qc.invalidateQueries({ queryKey: ['sources'] }) },
  })
  const scanSrc = useMutation({
    mutationFn: (id: string) => api.scan(id),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ['movies'] }); qc.invalidateQueries({ queryKey: ['shows'] }) },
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

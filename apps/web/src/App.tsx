import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { api, API_ORIGIN, deviceId, getTokens, hasToken, saveTokens } from './api'
import {
  loadConfig, saveConfig, pullConfig, pushConfig, emptyConfig, sourceLabel,
  type ClientConfig, type FileSource, type LibraryItem, type MediaServer, type SourceKind,
} from './config'
import {
  browseDir, listVideos, playUrl, serverBase, serverLogin, serverFolders, serverItems, serverPlayUrl,
  CORS_NOTE, type DirEntry, type ServerMediaFolder,
} from './connectors'
import { makeItem, parseName, tmdbSearch } from './scraper'
import Login from './Login'

type Tab = 'home' | 'sources' | 'servers' | 'settings'
type AuthUser = { id: string; username: string; role: string }
type PlayerState = { url: string; title: string; itemId: string }
type ServerBrowse = { ms: MediaServer; token: string; folders: ServerMediaFolder[] }

const PALETTE = ['#3b82f6', '#8b5cf6', '#ec4899', '#14b8a6', '#f59e0b', '#6366f1']
const SEARCH_HISTORY_KEY = 'vidnest-search-history'

function fmtSize(n: number): string {
  if (!n) return '—'
  if (n > 1 << 30) return (n / (1 << 30)).toFixed(1) + ' GB'
  return (n / (1 << 20)).toFixed(0) + ' MB'
}

function posterOf(it: LibraryItem): string {
  return it.backdrop || it.poster || ''
}

export default function App() {
  const [user, setUser] = useState<AuthUser | null>(null)
  const [checking, setChecking] = useState(true)
  const [cfg, setCfg] = useState<ClientConfig>(() => loadConfig())
  const [tab, setTab] = useState<Tab>('home')
  const [heroIndex, setHeroIndex] = useState(0)
  const [detail, setDetail] = useState<LibraryItem | null>(null)
  const [player, setPlayer] = useState<PlayerState | null>(null)
  const [wizard, setWizard] = useState(false)
  const [section, setSection] = useState<string | null>(null)
  const [searchOpen, setSearchOpen] = useState(false)
  const [search, setSearch] = useState('')
  const [history, setHistory] = useState<string[]>(() => {
    try { return JSON.parse(localStorage.getItem(SEARCH_HISTORY_KEY) || '[]') } catch { return [] }
  })
  const [toast, setToast] = useState('')
  const [excludedServers, setExcludedServers] = useState<string[]>([])
  const [serverBrowse, setServerBrowse] = useState<ServerBrowse | null>(null)
  const toastTimer = useRef<number | null>(null)

  const notify = useCallback((msg: string) => {
    setToast(msg)
    if (toastTimer.current !== null) clearTimeout(toastTimer.current)
    toastTimer.current = window.setTimeout(() => setToast(''), 3500)
  }, [])

  const update = useCallback((mutate: (draft: ClientConfig) => void, keys: string[]) => {
    // 先落盘再推送：pushConfig 从 localStorage 读取，避免 React 状态异步导致同步旧配置
    const next: ClientConfig = JSON.parse(JSON.stringify(loadConfig())) as ClientConfig
    mutate(next)
    saveConfig(next)
    setCfg(next)
    for (const k of keys) void pushConfig(k)
  }, [])

  useEffect(() => {
    let alive = true
    ;(async () => {
      if (hasToken()) {
        try {
          const me = await api.me()
          if (alive) setUser(me)
          const remote = await pullConfig()
          if (alive) setCfg(remote)
        } catch { saveTokens(null) }
      }
      if (alive) setChecking(false)
    })()
    return () => { alive = false }
  }, [])

  // WS：同账号其他设备配置变更时自动拉取
  useEffect(() => {
    if (!user) return
    let ws: WebSocket | null = null
    let closed = false
    const connect = () => {
      const tokens = getTokens()
      if (!tokens?.access || closed) return
      const origin = API_ORIGIN || location.origin
      ws = new WebSocket(`${origin.replace(/^http/, 'ws')}/ws/sync?token=${encodeURIComponent(tokens.access)}`)
      ws.onmessage = (ev) => {
        try {
          const msg = JSON.parse(ev.data)
          if (msg.type === 'change' && msg.entity === 'config') void pullConfig().then(setCfg)
        } catch { /* ignore */ }
      }
      ws.onclose = () => { if (!closed) window.setTimeout(connect, 3000) }
    }
    connect()
    return () => { closed = true; ws?.close() }
  }, [user])

  const heroes = useMemo(() => cfg.library_index.filter((i) => posterOf(i)).slice(0, 5), [cfg.library_index])
  const hero = heroes[heroIndex % Math.max(1, heroes.length)]
  useEffect(() => {
    const root = document.documentElement
    root.dataset.theme = cfg.preferences.theme === 'auto' ? 'dark' : cfg.preferences.theme
    const idx = heroes.length ? heroIndex % heroes.length : 0
    root.style.setProperty('--accent', PALETTE[idx % PALETTE.length])
  }, [cfg.preferences.theme, heroIndex, heroes.length])
  useEffect(() => {
    if (heroes.length < 2) return
    const t = window.setInterval(() => setHeroIndex((i) => (i + 1) % heroes.length), 7000)
    return () => clearInterval(t)
  }, [heroes.length])

  const logout = useCallback(() => {
    void api.logout().catch(() => {})
    saveTokens(null)
    setUser(null)
    setDetail(null)
    setPlayer(null)
  }, [])

  if (checking) return <div className="center-note">加载中…</div>
  if (!user) return <Login onAuthed={(u) => { setUser(u); void pullConfig().then(setCfg) }} />

  const items = cfg.library_index
  const sections = [...cfg.preferences.sections].sort((a, b) => a.order - b.order)
  const playback = cfg.playback

  const sectionItems = (id: string): LibraryItem[] => {
    switch (id) {
      case 'recent': return [...items].sort((a, b) => b.addedAt - a.addedAt)
      case 'movies': return items.filter((i) => i.kind === 'movie')
      case 'shows': return items.filter((i) => i.kind === 'episode')
      case 'unwatched': return items.filter((i) => !playback[i.id]?.played)
      case 'animation': return items.filter((i) => i.genres?.some((g) => /动画|Animation/i.test(g)))
      case 'documentary': return items.filter((i) => i.genres?.some((g) => /纪录|Documentary/i.test(g)))
      case 'variety': return items.filter((i) => i.genres?.some((g) => /综艺|Reality/i.test(g)))
      default: return items
    }
  }

  const openDetail = (it: LibraryItem) => { setDetail(it); setSection(null); setSearchOpen(false) }

  const startPlay = async (it: LibraryItem) => {
    const src = cfg.file_sources.find((s) => s.id === it.sourceId)
    if (!src) { notify('找不到该影片对应的文件源'); return }
    try {
      setPlayer({ url: await playUrl(src, it.path), title: it.title, itemId: it.id })
    } catch (e) { notify(`无法播放：${String(e)}`) }
  }

  const doSearch = (q: string) => {
    setSearch(q)
    if (q.trim() && !history.includes(q.trim())) {
      const next = [q.trim(), ...history].slice(0, 10)
      setHistory(next)
      localStorage.setItem(SEARCH_HISTORY_KEY, JSON.stringify(next))
    }
  }

  const switchTab = (t: Tab) => { setTab(t); setSection(null); setSearchOpen(false) }

  return (
    <div className="app-shell">
      {hero && <div className="ambient" style={{ backgroundImage: `url(${posterOf(hero)})` }} />}
      <header className="topbar">
        <div className="brand" onClick={() => switchTab('home')}>VidNest</div>
        <div className="top-search" onClick={() => setSearchOpen(true)}>
          <span className="ico">⌕</span><span>{search || '搜索影片、剧集'}</span>
        </div>
        <div className="top-actions">
          <button className="ghost" onClick={() => setSearchOpen(true)}>搜索</button>
          <button className="ghost" onClick={() => setWizard(true)}>＋ 添加媒体库</button>
          <span className="avatar" title={user.username}>{user.username.slice(0, 1).toUpperCase()}</span>
        </div>
      </header>

      <main className="content">
        {searchOpen ? (
          <SearchPage query={search} onQuery={doSearch} items={items} history={history}
            servers={cfg.media_servers} excluded={excludedServers}
            onToggleServer={(id) => setExcludedServers((p) => p.includes(id) ? p.filter((x) => x !== id) : [...p, id])}
            onOpen={openDetail} onClose={() => setSearchOpen(false)} />
        ) : section ? (
          <SectionGrid label={sections.find((s) => s.id === section)?.label || '全部影片'}
            items={sectionItems(section)} onBack={() => setSection(null)} onOpen={openDetail} playback={playback} />
        ) : tab === 'home' ? (
          <HomePage heroes={heroes} hero={hero} heroIndex={heroIndex} setHeroIndex={setHeroIndex}
            sections={sections} sectionItems={sectionItems} onSection={setSection}
            onOpen={openDetail} onPlay={startPlay} onAdd={() => setWizard(true)}
            playback={playback} backgroundStyle={cfg.preferences.backgroundStyle} />
        ) : tab === 'sources' ? (
          <SourcesPage sources={cfg.file_sources} items={items} onAdd={() => setWizard(true)}
            onRescan={async (s) => {
              notify(`正在扫描「${s.name}」…`)
              try {
                const videos = await listVideos(s, s.folders)
                const fresh = await scrapeFiles(cfg, s, videos)
                update((d) => { d.library_index = [...d.library_index.filter((x) => x.sourceId !== s.id), ...fresh] }, ['library_index'])
                notify(`扫描完成，共 ${fresh.length} 部影片`)
              } catch (e) { notify(`扫描失败：${String(e)}`) }
            }}
            onRename={(s) => {
              const n = window.prompt('重命名文件源', s.name)
              if (n) update((d) => { const x = d.file_sources.find((y) => y.id === s.id); if (x) x.name = n }, ['file_sources'])
            }}
            onToggle={(s) => update((d) => { const x = d.file_sources.find((y) => y.id === s.id); if (x) x.enabled = !x.enabled }, ['file_sources'])}
            onToggleSync={(s) => update((d) => { const x = d.file_sources.find((y) => y.id === s.id); if (x) x.sync_enabled = !x.sync_enabled }, ['file_sources'])}
            onDelete={(s) => update((d) => {
              d.file_sources = d.file_sources.filter((x) => x.id !== s.id)
              d.library_index = d.library_index.filter((x) => x.sourceId !== s.id)
            }, ['file_sources', 'library_index'])} />
        ) : tab === 'servers' ? (
          <ServersPage servers={cfg.media_servers} excluded={excludedServers} browse={serverBrowse} notify={notify}
            onAdd={(draft) => {
              const ms: MediaServer = { ...draft, id: `ms-${Date.now()}`, addedAt: Date.now() }
              update((d) => { d.media_servers = [...d.media_servers, ms] }, ['media_servers'])
              notify('影视服务器已添加')
            }}
            onToggleSync={(id) => update((d) => { const x = d.media_servers.find((y) => y.id === id); if (x) x.sync_enabled = !x.sync_enabled }, ['media_servers'])}
            onDelete={(id) => update((d) => { d.media_servers = d.media_servers.filter((x) => x.id !== id) }, ['media_servers'])}
            onEnter={async (ms) => {
              try {
                const token = await serverLogin(ms)
                setServerBrowse({ ms, token, folders: await serverFolders(ms, token) })
              } catch (e) { notify(`连接失败：${String(e)}`) }
            }}
            onCloseBrowse={() => setServerBrowse(null)}
            onFolder={async (f) => {
              if (!serverBrowse) return
              try {
                const vids = await serverItems(serverBrowse.ms, serverBrowse.token, f.id)
                notify(`「${f.name}」共 ${vids.length} 个条目（元数据由影视服务器提供）`)
                const first = vids[0]
                if (first) setPlayer({ url: serverPlayUrl(serverBrowse.ms, serverBrowse.token, first.path), title: first.name, itemId: first.path })
              } catch (e) { notify(`读取失败：${String(e)}`) }
            }} />
        ) : (
          <SettingsPage cfg={cfg} user={user} update={update} notify={notify} logout={logout}
            excluded={excludedServers}
            onToggleServer={(id) => setExcludedServers((p) => p.includes(id) ? p.filter((x) => x !== id) : [...p, id])}
            onReset={() => update((d) => { Object.assign(d, emptyConfig()) }, ['file_sources', 'media_servers', 'library_index', 'preferences'])} />
        )}
      </main>

      <nav className="tabbar">
        {([
          ['home', '媒体库', '▣'], ['sources', '文件源', '▤'],
          ['servers', '影视服务器', '▥'], ['settings', '设置', '⚙'],
        ] as [Tab, string, string][]).map(([id, label, icon]) => (
          <button key={id} className={tab === id ? 'tab active' : 'tab'} onClick={() => switchTab(id)}>
            <span className="tab-icon">{icon}</span><span>{label}</span>
          </button>
        ))}
      </nav>

      {detail && (
        <DetailView item={detail} items={items} playback={playback} onClose={() => setDetail(null)}
          onPlay={() => void startPlay(detail)} onOpen={setDetail}
          onFavorite={() => update((d) => {
            const cur = d.playback[detail.id] || { positionMs: 0, durationMs: 0, played: false, favorite: false }
            d.playback[detail.id] = { ...cur, favorite: !cur.favorite }
          }, ['playback'])} />
      )}
      {player && (
        <PlayerView state={player} rate={cfg.preferences.rate} onClose={() => setPlayer(null)}
          onProgress={(pos, dur) => update((d) => {
            const cur = d.playback[player.itemId] || { positionMs: 0, durationMs: 0, played: false, favorite: false }
            d.playback[player.itemId] = { ...cur, positionMs: pos, durationMs: dur, played: dur > 0 && pos / dur > 0.95 ? true : cur.played }
          }, ['playback'])} />
      )}
      {wizard && <AddWizard cfg={cfg} onClose={() => setWizard(false)} onDone={(s, newItems) => {
        update((d) => {
          if (!d.file_sources.some((x) => x.id === s.id)) d.file_sources = [...d.file_sources, s]
          d.library_index = [...d.library_index.filter((x) => x.sourceId !== s.id), ...newItems]
        }, ['file_sources', 'library_index'])
        setWizard(false)
        setTab('home')
        notify(`已导入 ${newItems.length} 部影片`)
      }} />}
      {toast && <div className="toast">{toast}</div>}
    </div>
  )
}

async function scrapeFiles(cfg: ClientConfig, s: FileSource, videos: Awaited<ReturnType<typeof listVideos>>): Promise<LibraryItem[]> {
  const key = cfg.preferences.tmdbApiKey
  const out: LibraryItem[] = []
  for (let i = 0; i < videos.length; i++) {
    const parsed = parseName(videos[i].name)
    const meta = key && i < 60 ? await tmdbSearch(parsed, key) : null
    out.push(makeItem(s.id, videos[i], parsed, meta))
  }
  return out
}

// ---------- 首页 ----------

function HomePage(props: {
  heroes: LibraryItem[]; hero?: LibraryItem; heroIndex: number; setHeroIndex: (n: number) => void
  sections: { id: string; label: string; visible: boolean; order: number }[]
  sectionItems: (id: string) => LibraryItem[]
  onSection: (id: string) => void; onOpen: (i: LibraryItem) => void; onPlay: (i: LibraryItem) => void
  onAdd: () => void; playback: ClientConfig['playback']; backgroundStyle: 'landscape' | 'portrait'
}) {
  const { heroes, hero, sections, sectionItems, onSection, onOpen, onPlay, onAdd, heroIndex, setHeroIndex, playback, backgroundStyle } = props
  if (!heroes.length) {
    return (
      <div className="empty-hero">
        <div className="empty-logo">▶</div>
        <h1>打造你的私人影视库</h1>
        <p>连接 NAS、网盘或影视服务器，自动识别影片并生成海报墙</p>
        <button className="primary" onClick={onAdd}>添加媒体库</button>
        <div className="empty-hint">{CORS_NOTE}</div>
      </div>
    )
  }
  return (
    <div className="home">
      {hero && (
        <section className="hero">
          <div className="hero-bg" style={{ backgroundImage: `url(${posterOf(hero)})` }} />
          <div className="hero-info">
            <div className="hero-kicker">{backgroundStyle === 'landscape' ? '精选影片' : '为你推荐'}</div>
            <h1>{hero.title}{hero.year ? ` (${hero.year})` : ''}</h1>
            <div className="hero-meta">
              {hero.rating ? <span>★ {hero.rating.toFixed(1)}</span> : null}
              {hero.year ? <span>{hero.year}</span> : null}
              <span className="pill">{hero.kind === 'episode' ? '电视剧' : '电影'}</span>
            </div>
            <p className="hero-overview">{hero.overview || '暂无剧情简介，点击海报查看详情。'}</p>
            <div className="hero-actions">
              <button className="primary" onClick={() => onPlay(hero)}>▶ 立即播放</button>
              <button className="ghost" onClick={() => onOpen(hero)}>查看详情</button>
            </div>
          </div>
          <div className="hero-dots">
            {heroes.map((h, i) => (
              <button key={h.id} className={i === heroIndex % heroes.length ? 'dot active' : 'dot'} onClick={() => setHeroIndex(i)} aria-label={`第${i + 1}张`} />
            ))}
          </div>
        </section>
      )}
      {sections.filter((s) => s.visible).map((sec) => {
        const list = sectionItems(sec.id).slice(0, 14)
        if (!list.length) return null
        return (
          <section className="row" key={sec.id}>
            <div className="row-head"><h2>{sec.label}</h2><button className="link" onClick={() => onSection(sec.id)}>查看全部 ›</button></div>
            <div className="row-scroll">
              {list.map((it) => (
                <button className="poster-card" key={it.id} onClick={() => onOpen(it)}>
                  <div className="poster-box">
                    {posterOf(it) ? <img src={posterOf(it)} alt={it.title} loading="lazy" /> : <div className="poster-fallback">{it.title.slice(0, 2)}</div>}
                    {playback[it.id]?.positionMs ? <span className="progress"><i style={{ width: `${Math.min(95, playback[it.id].positionMs / Math.max(1, playback[it.id].durationMs) * 100)}%` }} /></span> : null}
                  </div>
                  <div className="poster-title">{it.title}</div>
                  <div className="poster-sub">{it.year || (it.kind === 'episode' ? `S${it.season ?? 1}E${it.episode ?? 1}` : '')}</div>
                </button>
              ))}
            </div>
          </section>
        )
      })}
    </div>
  )
}

// ---------- 分区全量 ----------

function SectionGrid(props: {
  label: string; items: LibraryItem[]; onBack: () => void
  onOpen: (i: LibraryItem) => void; playback: ClientConfig['playback']
}) {
  const { label, items, onBack, onOpen, playback } = props
  return (
    <div className="page">
      <div className="page-head"><button className="link" onClick={onBack}>‹ 返回</button><h1>{label}</h1><span className="count">{items.length} 部</span></div>
      <div className="grid">
        {items.map((it) => (
          <button className="poster-card" key={it.id} onClick={() => onOpen(it)}>
            <div className="poster-box">
              {posterOf(it) ? <img src={posterOf(it)} alt={it.title} loading="lazy" /> : <div className="poster-fallback">{it.title.slice(0, 2)}</div>}
              {playback[it.id]?.played ? <span className="badge-played">已看</span> : null}
            </div>
            <div className="poster-title">{it.title}</div><div className="poster-sub">{it.year || ''}</div>
          </button>
        ))}
      </div>
      {!items.length && <div className="center-note">这个分类还没有影片</div>}
    </div>
  )
}

// ---------- 搜索 ----------

function SearchPage(props: {
  query: string; onQuery: (q: string) => void; items: LibraryItem[]; history: string[]
  servers: MediaServer[]; excluded: string[]; onToggleServer: (id: string) => void
  onOpen: (i: LibraryItem) => void; onClose: () => void
}) {
  const { query, onQuery, items, history, servers, excluded, onToggleServer, onOpen, onClose } = props
  const results = query.trim()
    ? items.filter((i) => (i.title + ' ' + i.name + ' ' + (i.overview || '')).toLowerCase().includes(query.trim().toLowerCase()))
    : []
  return (
    <div className="page">
      <div className="page-head search-head">
        <div className="top-search wide"><span className="ico">⌕</span>
          <input autoFocus value={query} onChange={(e) => onQuery(e.target.value)} placeholder="搜索影片、剧集" /></div>
        <button className="ghost" onClick={onClose}>取消</button>
      </div>
      {!query.trim() ? (
        <>
          {history.length > 0 && <div className="block"><h3>搜索历史</h3><div className="chips">
            {history.map((h) => <button className="chip" key={h} onClick={() => onQuery(h)}>{h}</button>)}
          </div></div>}
          <div className="block"><h3>推荐观看</h3><div className="row-scroll">
            {items.slice(0, 8).map((it) => (
              <button className="poster-card small" key={it.id} onClick={() => onOpen(it)}>
                <div className="poster-box">{posterOf(it) ? <img src={posterOf(it)} alt="" /> : <div className="poster-fallback">{it.title.slice(0, 2)}</div>}</div>
                <div className="poster-title">{it.title}</div>
              </button>
            ))}
          </div></div>
          {servers.length > 0 && <div className="block"><h3>聚合搜索的影视服务器</h3>
            {servers.map((s) => (
              <label className="switch-line" key={s.id}><span>{s.name} · {s.host}</span>
                <input type="checkbox" checked={!excluded.includes(s.id)} onChange={() => onToggleServer(s.id)} /></label>
            ))}
          </div>}
        </>
      ) : (
        <><div className="count">找到 {results.length} 个结果</div>
          <div className="grid">{results.map((it) => (
            <button className="poster-card" key={it.id} onClick={() => onOpen(it)}>
              <div className="poster-box">{posterOf(it) ? <img src={posterOf(it)} alt="" /> : <div className="poster-fallback">{it.title.slice(0, 2)}</div>}</div>
              <div className="poster-title">{it.title}</div><div className="poster-sub">{it.year || ''}</div>
            </button>
          ))}</div>
        </>
      )}
    </div>
  )
}

// ---------- 详情页 ----------

function DetailView(props: {
  item: LibraryItem; items: LibraryItem[]; playback: ClientConfig['playback']
  onClose: () => void; onPlay: () => void; onOpen: (i: LibraryItem) => void; onFavorite: () => void
}) {
  const { item, items, playback, onClose, onPlay, onOpen, onFavorite } = props
  const [fullOverview, setFullOverview] = useState(false)
  const episodes = item.showId ? items.filter((i) => i.showId === item.showId).sort((a, b) => (a.season ?? 0) - (b.season ?? 0) || (a.episode ?? 0) - (b.episode ?? 0)) : []
  const seasons = [...new Set(episodes.map((e) => e.season ?? 1))]
  const [season, setSeason] = useState(item.season ?? seasons[0] ?? 1)
  const fav = playback[item.id]?.favorite
  return (
    <div className="overlay detail-overlay">
      <div className="detail-bg" style={{ backgroundImage: `url(${posterOf(item)})` }} />
      <button className="close-x" onClick={onClose}>✕</button>
      <div className="detail-body">
        <div className="detail-poster">
          {posterOf(item) ? <img src={posterOf(item)} alt={item.title} /> : <div className="poster-fallback large">{item.title.slice(0, 2)}</div>}
        </div>
        <div className="detail-info">
          <div className="hero-kicker">{item.kind === 'episode' ? '电视剧' : '电影'}</div>
          <h1>{item.title}{item.year ? ` (${item.year})` : ''}</h1>
          <div className="hero-meta">
            {item.rating ? <span>★ {item.rating.toFixed(1)}</span> : null}
            {item.year ? <span>{item.year}</span> : null}
            {item.genres?.map((g) => <span className="pill" key={g}>{g}</span>)}
          </div>
          <div className="detail-actions">
            <button className="primary" onClick={onPlay}>▶ 播放</button>
            <button className="ghost" onClick={onFavorite}>{fav ? '★ 已收藏' : '☆ 收藏'}</button>
          </div>
          {item.overview && <div className="overview" onClick={() => setFullOverview(true)}>
            <h3>剧情简介</h3><p>{item.overview.slice(0, 220)}{item.overview.length > 220 ? '… 点击查看完整内容' : ''}</p>
          </div>}
          {item.cast && item.cast.length > 0 && <div className="cast"><h3>演职人员</h3><p>{item.cast.join(' · ')}</p></div>}
          <div className="file-info"><h3>文件信息</h3>
            <div>名称：{item.name}</div><div>路径：{item.path}</div><div>大小：{fmtSize(item.size)}</div>
          </div>
          {episodes.length > 1 && <div className="episodes">
            <h3>剧集快速选择</h3>
            <div className="chips">{seasons.map((s) => <button key={s} className={s === season ? 'chip active' : 'chip'} onClick={() => setSeason(s)}>第 {s} 季</button>)}</div>
            <div className="ep-grid">{episodes.filter((e) => (e.season ?? 1) === season).map((e) => (
              <button className={e.id === item.id ? 'ep active' : 'ep'} key={e.id} onClick={() => { onOpen(e); setSeason(e.season ?? 1) }}>
                E{String(e.episode ?? 1).padStart(2, '0')}<span>{e.title}</span>
              </button>
            ))}</div>
          </div>}
        </div>
      </div>
      {fullOverview && <div className="modal" onClick={() => setFullOverview(false)}><div className="modal-card"><h3>剧情简介</h3><p>{item.overview}</p></div></div>}
    </div>
  )
}

// ---------- 文件源 ----------

function SourcesPage(props: {
  sources: FileSource[]; items: LibraryItem[]; onAdd: () => void
  onRescan: (s: FileSource) => void; onRename: (s: FileSource) => void
  onToggle: (s: FileSource) => void; onToggleSync: (s: FileSource) => void; onDelete: (s: FileSource) => void
}) {
  const { sources, items, onAdd, onRescan, onRename, onToggle, onToggleSync, onDelete } = props
  const [menu, setMenu] = useState<string | null>(null)
  return (
    <div className="page">
      <div className="page-head"><h1>文件源</h1><button className="primary" onClick={onAdd}>＋ 添加存储</button></div>
      {!sources.length ? (
        <div className="empty-hero small"><div className="empty-logo">▤</div><h2>文件源为空</h2>
          <p>立即添加文件源，开始整理你的影片</p><button className="primary" onClick={onAdd}>添加</button></div>
      ) : (
        <div className="source-grid">
          {sources.map((s) => {
            const count = items.filter((i) => i.sourceId === s.id).length
            return (
              <div className={s.enabled ? 'source-card' : 'source-card disabled'} key={s.id} onContextMenu={(e) => { e.preventDefault(); setMenu(s.id) }}>
                <div className="folder-icon">▤</div>
                <div className="source-main"><strong>{s.name}</strong><span>{sourceLabel(s)} · {count} 部影片</span></div>
                <div className="source-tags">
                  {!s.enabled && <span className="tag">已禁用</span>}
                  {!s.sync_enabled && <span className="tag">仅本机</span>}
                </div>
                <button className="more" onClick={() => setMenu(menu === s.id ? null : s.id)}>···</button>
                {menu === s.id && <div className="menu">
                  <button onClick={() => { onRescan(s); setMenu(null) }}>重新扫描文件</button>
                  <button onClick={() => { onRename(s); setMenu(null) }}>重命名</button>
                  <button onClick={() => { onToggle(s); setMenu(null) }}>{s.enabled ? '禁用' : '启用'}</button>
                  <button onClick={() => { onToggleSync(s); setMenu(null) }}>云端同步：{s.sync_enabled ? '开' : '关'}</button>
                  <button className="danger" onClick={() => { if (confirm(`删除「${s.name}」及相关影片？`)) onDelete(s); setMenu(null) }}>删除文件源</button>
                </div>}
              </div>
            )
          })}
        </div>
      )}
    </div>
  )
}

// ---------- 影视服务器 ----------

function ServersPage(props: {
  servers: MediaServer[]; excluded: string[]; browse: ServerBrowse | null
  onAdd: (draft: Omit<MediaServer, 'id' | 'addedAt'>) => void
  onToggleSync: (id: string) => void; onDelete: (id: string) => void
  onEnter: (ms: MediaServer) => void; onCloseBrowse: () => void
  onFolder: (f: ServerMediaFolder) => void; notify: (s: string) => void
}) {
  const { servers, excluded, browse, onAdd, onToggleSync, onDelete, onEnter, onCloseBrowse, onFolder, notify } = props
  const [adding, setAdding] = useState(false)
  const [form, setForm] = useState({ name: '', kind: 'emby', host: '', port: '8096', scheme: 'https', username: '', password: '' })
  return (
    <div className="page">
      <div className="page-head"><h1>影视服务器</h1><button className="primary" onClick={() => setAdding(true)}>＋ 添加</button></div>
      {adding && <form className="form-card" onSubmit={(e) => {
        e.preventDefault()
        onAdd({ name: form.name || form.host, kind: form.kind as MediaServer['kind'], host: form.host,
          port: Number(form.port) || 8096, scheme: form.scheme as 'http' | 'https',
          username: form.username, password: form.password, sync_enabled: true })
        setAdding(false)
      }}>
        <h3>添加影视服务器</h3>
        <div className="form-grid">
          <label>类型<select value={form.kind} onChange={(e) => setForm({ ...form, kind: e.target.value })}>
            <option value="emby">Emby</option><option value="jellyfin">Jellyfin</option>
            <option value="plex">Plex</option><option value="fnos">飞牛影视</option>
            <option value="ugnas">绿联云影视</option><option value="zspace">极空间影视</option>
          </select></label>
          <label>名称<input value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} placeholder="自动获取" /></label>
          <label>服务器地址<input required value={form.host} onChange={(e) => setForm({ ...form, host: e.target.value })} placeholder="192.168.1.10" /></label>
          <label>端口<input value={form.port} onChange={(e) => setForm({ ...form, port: e.target.value })} /></label>
          <label>协议<select value={form.scheme} onChange={(e) => setForm({ ...form, scheme: e.target.value })}><option value="http">HTTP</option><option value="https">HTTPS</option></select></label>
          <label>用户名<input value={form.username} onChange={(e) => setForm({ ...form, username: e.target.value })} /></label>
          <label>密码<input type="password" value={form.password} onChange={(e) => setForm({ ...form, password: e.target.value })} /></label>
        </div>
        <div className="form-actions"><button className="primary" type="submit">添加</button><button type="button" onClick={() => setAdding(false)}>取消</button></div>
        <div className="hint">身份统一使用 VidHub 客户端标识，避免共享库风控；{CORS_NOTE}</div>
      </form>}
      {!servers.length && !adding && <div className="center-note">还没有影视服务器，点击右上角添加</div>}
      <div className="server-list">
        {servers.map((s) => (
          <div className="server-card" key={s.id}>
            <div className="server-icon">▥</div>
            <div className="server-main">
              <strong>{s.name}{excluded.includes(s.id) ? ' · 已排除聚合搜索' : ''}</strong>
              <span>{s.kind.toUpperCase()} · {serverBase(s)}</span>
              <div className="server-meta"><span>电影 / 剧集：由服务器提供</span><span>线路：{s.currentLine || '默认'}</span>{s.privacy && <span>隐私已开启</span>}</div>
            </div>
            <div className="server-actions">
              <button onClick={() => onEnter(s)}>进入服务器</button>
              <button onClick={() => onToggleSync(s.id)}>同步 {s.sync_enabled ? '开' : '关'}</button>
              <button className="danger" onClick={() => onDelete(s.id)}>删除</button>
            </div>
          </div>
        ))}
      </div>
      {browse && <div className="block"><h3>{browse.ms.name} · 自定义媒体库</h3>
        <div className="chips">{browse.folders.map((f) => <button key={f.id} className="chip" onClick={() => onFolder(f)}>{f.name}</button>)}</div>
        <button className="link" onClick={() => { onCloseBrowse(); notify('已退出服务器浏览') }}>关闭</button>
      </div>}
    </div>
  )
}

// ---------- 设置 ----------

function SettingsPage(props: {
  cfg: ClientConfig; user: AuthUser
  update: (mutate: (d: ClientConfig) => void, keys: string[]) => void
  notify: (s: string) => void; logout: () => void; excluded: string[]
  onToggleServer: (id: string) => void; onReset: () => void
}) {
  const { cfg, user, update, notify, logout, excluded, onToggleServer, onReset } = props
  const p = cfg.preferences
  return (
    <div className="page settings">
      <div className="page-head"><h1>设置</h1><span className="count">{user.username} · {user.role}</span></div>
      <div className="block"><h3>账号与同步</h3>
        <div className="setting-line"><span>登录同一账号后，文件源、影视服务器、媒体库与播放进度自动跨设备同步</span><span className="pill">已启用</span></div>
        <div className="setting-line"><span>设备 ID</span><code>{deviceId()}</code></div>
        <div className="form-actions"><button onClick={async () => { await pullConfig(); notify('已从云端拉取最新配置') }}>立即同步</button><button className="danger" onClick={logout}>退出登录</button></div>
      </div>
      <div className="block"><h3>影片识别</h3>
        <label className="setting-line">TMDB API Key<input type="password" value={p.tmdbApiKey}
          onChange={(e) => update((d) => { d.preferences.tmdbApiKey = e.target.value }, ['preferences'])} placeholder="留空则只按文件名整理，不抓取海报" /></label>
        <div className="hint">刮削唯一依据是文件名：电影「片名.年份」、剧集「剧名.S01E01」；支持 [tmdbid=27205] 优先识别。</div>
      </div>
      <div className="block"><h3>外观与播放</h3>
        <label className="setting-line">主题<select value={p.theme} onChange={(e) => update((d) => { d.preferences.theme = e.target.value as typeof d.preferences.theme }, ['preferences'])}>
          <option value="dark">深色</option><option value="light">浅色</option><option value="auto">跟随系统</option></select></label>
        <label className="setting-line">首页背景海报<select value={p.backgroundStyle} onChange={(e) => update((d) => { d.preferences.backgroundStyle = e.target.value as typeof d.preferences.backgroundStyle }, ['preferences'])}>
          <option value="landscape">横图</option><option value="portrait">竖图</option></select></label>
        <label className="setting-line">默认倍速<select value={p.rate} onChange={(e) => update((d) => { d.preferences.rate = Number(e.target.value) }, ['preferences'])}>
          {[0.75, 1, 1.25, 1.5, 2].map((r) => <option key={r} value={r}>{r}x</option>)}</select></label>
        <label className="switch-line"><span>自动跳过片头片尾</span><input type="checkbox" checked={p.autoSkipIntro}
          onChange={(e) => update((d) => { d.preferences.autoSkipIntro = e.target.checked }, ['preferences'])} /></label>
      </div>
      <div className="block"><h3>编辑媒体库（显示 / 隐藏 / 排序）</h3>
        {[...p.sections].sort((a, b) => a.order - b.order).map((s, i, arr) => (
          <div className="setting-line" key={s.id}>
            <span>{s.label}</span>
            <div className="inline-actions">
              <button disabled={i === 0} onClick={() => update((d) => {
                const list = d.preferences.sections; const a = list.find((x) => x.id === s.id); const b = list.find((x) => x.id === arr[i - 1].id)
                if (a && b) { const t = a.order; a.order = b.order; b.order = t }
              }, ['preferences'])}>↑</button>
              <button disabled={i === arr.length - 1} onClick={() => update((d) => {
                const list = d.preferences.sections; const a = list.find((x) => x.id === s.id); const b = list.find((x) => x.id === arr[i + 1].id)
                if (a && b) { const t = a.order; a.order = b.order; b.order = t }
              }, ['preferences'])}>↓</button>
              <input type="checkbox" checked={s.visible} onChange={() => update((d) => {
                const x = d.preferences.sections.find((y) => y.id === s.id); if (x) x.visible = !x.visible
              }, ['preferences'])} />
            </div>
          </div>
        ))}
      </div>
      <div className="block"><h3>云端同步开关（哪些内容允许同步由你决定）</h3>
        {cfg.file_sources.map((s) => <label className="switch-line" key={s.id}><span>文件源 · {s.name}</span>
          <input type="checkbox" checked={s.sync_enabled} onChange={() => update((d) => { const x = d.file_sources.find((y) => y.id === s.id); if (x) x.sync_enabled = !x.sync_enabled }, ['file_sources'])} /></label>)}
        {cfg.media_servers.map((s) => <label className="switch-line" key={s.id}><span>影视服务器 · {s.name}</span>
          <input type="checkbox" checked={s.sync_enabled} onChange={() => update((d) => { const x = d.media_servers.find((y) => y.id === s.id); if (x) x.sync_enabled = !x.sync_enabled }, ['media_servers'])} /></label>)}
        {cfg.media_servers.map((s) => <label className="switch-line" key={'agg-' + s.id}><span>聚合搜索包含 · {s.name}</span>
          <input type="checkbox" checked={!excluded.includes(s.id)} onChange={() => onToggleServer(s.id)} /></label>)}
        {!cfg.file_sources.length && !cfg.media_servers.length && <div className="hint">还没有可配置的来源</div>}
      </div>
      <div className="block"><h3>高级</h3>
        <div className="hint">服务端只负责认证与跨设备配置同步；媒体连接均由客户端直连 NAS / 网盘 / 影视服务器。{CORS_NOTE}</div>
        <div className="hint">服务端辅助模式（扫描/刮削/HLS 转码等旧能力）仍保留在 API 中，可按需接入桌面端。</div>
        <div className="form-actions"><button className="danger" onClick={() => { if (confirm('清空本机配置？')) onReset() }}>清空本机配置</button></div>
      </div>
    </div>
  )
}

// ---------- 添加媒体库向导 ----------

const KIND_GROUPS: { group: string; kinds: { kind: SourceKind; label: string }[] }[] = [
  { group: '本地存储', kinds: [{ kind: 'local', label: '添加本地目录（桌面/移动端）' }] },
  { group: '网络存储', kinds: [{ kind: 'smb', label: '添加 SMB / NAS' }, { kind: 'webdav', label: '添加 WebDAV / AList' }] },
  { group: '云盘存储', kinds: [{ kind: 'alist', label: '添加 AList 网盘' }, { kind: 'cloud', label: '网盘直连（授权，桌面/移动端）' }] },
]

const KIND_FIELDS: Partial<Record<SourceKind, { key: string; label: string; placeholder?: string; type?: string }[]>> = {
  webdav: [
    { key: 'url', label: '服务器地址', placeholder: 'http://192.168.1.10:5244/dav' },
    { key: 'username', label: '用户名' }, { key: 'password', label: '密码', type: 'password' },
    { key: 'path', label: '起始路径', placeholder: '/' },
  ],
  alist: [
    { key: 'url', label: 'AList 地址', placeholder: 'http://192.168.1.10:5244' },
    { key: 'token', label: 'Token', type: 'password' },
    { key: 'path', label: '起始路径', placeholder: '/' },
  ],
  smb: [
    { key: 'host', label: '服务器地址' }, { key: 'port', label: '端口', placeholder: '445' },
    { key: 'username', label: '用户名' }, { key: 'password', label: '密码', type: 'password' },
  ],
  local: [{ key: 'path', label: '目录路径', placeholder: '/media/movies' }],
}

function AddWizard(props: {
  cfg: ClientConfig; onClose: () => void
  onDone: (s: FileSource, items: LibraryItem[]) => void
}) {
  const { cfg, onClose, onDone } = props
  const [step, setStep] = useState<0 | 1 | 2 | 3>(0)
  const [kind, setKind] = useState<SourceKind>('webdav')
  const [name, setName] = useState('')
  const [values, setValues] = useState<Record<string, string>>({})
  const [dirs, setDirs] = useState<DirEntry[]>([])
  const [selected, setSelected] = useState<string[]>([])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const config = (): FileSource => ({
    id: `src-${Date.now()}`,
    name: name.trim() || `${kind} 媒体库`,
    kind, enabled: true, sync_enabled: true,
    folders: selected.length ? selected : [values.path || '/'],
    config: Object.fromEntries(Object.entries(values).filter(([, v]) => v !== '')) as FileSource['config'],
    createdAt: Date.now(),
  })

  const test = async () => {
    setBusy(true); setError('')
    try {
      const entries = await browseDir(config(), values.path || '/')
      setDirs(entries.filter((e) => e.isDir))
      setStep(2)
    } catch (e) { setError(`连接失败：${String(e)}`) }
    finally { setBusy(false) }
  }

  const finish = async () => {
    setBusy(true); setError('')
    const s = config()
    try {
      const videos = await listVideos(s, s.folders)
      const fresh: LibraryItem[] = []
      const key = cfg.preferences.tmdbApiKey
      for (let i = 0; i < videos.length; i++) {
        const parsed = parseName(videos[i].name)
        const meta = key && i < 60 ? await tmdbSearch(parsed, key) : null
        fresh.push(makeItem(s.id, videos[i], parsed, meta))
      }
      onDone(s, fresh)
    } catch (e) { setError(`扫描失败：${String(e)}`) }
    finally { setBusy(false) }
  }

  return (
    <div className="overlay wizard-overlay">
      <div className="wizard">
        <div className="wizard-head"><h2>{['添加存储', '填写连接信息', '选择影片文件夹', '完成'][step]}</h2>
          <button className="close-x" onClick={onClose}>✕</button></div>
        {step === 0 && <div className="wizard-body">
          {KIND_GROUPS.map((g) => <div className="block" key={g.group}><h3>{g.group}</h3>
            <div className="kind-list">{g.kinds.map((k) => (
              <button className="kind-row" key={k.kind} onClick={() => { setKind(k.kind); setStep(1) }}>
                <span className="folder-icon small">▤</span>{k.label}<span>›</span>
              </button>
            ))}</div>
          </div>)}
          <div className="hint">影视服务器（Emby/Jellyfin/Plex）请在「影视服务器」页添加。</div>
        </div>}
        {step === 1 && <div className="wizard-body">
          <div className="form-grid">
            <label>名称<input value={name} onChange={(e) => setName(e.target.value)} placeholder="我的影视库" /></label>
            {(KIND_FIELDS[kind] || []).map((f) => (
              <label key={f.key}>{f.label}<input type={f.type || 'text'} placeholder={f.placeholder}
                value={values[f.key] || ''} onChange={(e) => setValues({ ...values, [f.key]: e.target.value })} /></label>
            ))}
          </div>
          {error && <div className="form-error">{error}</div>}
          <div className="form-actions"><button onClick={() => setStep(0)}>上一步</button>
            <button className="primary" disabled={busy} onClick={() => void test()}>{busy ? '连接中…' : '测试并浏览'}</button></div>
          <div className="hint">{CORS_NOTE}</div>
        </div>}
        {step === 2 && <div className="wizard-body">
          <div className="folder-tree">
            {dirs.length ? dirs.map((d) => (
              <label className="switch-line" key={d.path}><span>▤ {d.name}<small> {d.path}</small></span>
                <input type="checkbox" checked={selected.includes(d.path)}
                  onChange={(e) => setSelected(e.target.checked ? [...selected, d.path] : selected.filter((x) => x !== d.path))} /></label>
            )) : <div className="hint">没有子文件夹，将直接导入所选起始目录</div>}
          </div>
          <div className="form-actions"><button onClick={() => setStep(1)}>上一步</button>
            <button className="primary" onClick={() => setStep(3)}>下一步（已选 {selected.length} 个文件夹）</button></div>
        </div>}
        {step === 3 && <div className="wizard-body">
          <label>文件源名称<input value={name} onChange={(e) => setName(e.target.value)} placeholder="我的影视库" /></label>
          <div className="hint">完成后自动扫描所选文件夹下的所有视频，按文件名识别电影/剧集并生成海报墙。</div>
          {error && <div className="form-error">{error}</div>}
          <div className="form-actions"><button onClick={() => setStep(2)}>上一步</button>
            <button className="primary" disabled={busy} onClick={() => void finish()}>{busy ? '扫描刮削中…' : '完成'}</button></div>
        </div>}
      </div>
    </div>
  )
}

// ---------- 沉浸式播放器 ----------

function PlayerView(props: {
  state: PlayerState; rate: number; onClose: () => void
  onProgress: (pos: number, dur: number) => void
}) {
  const { state, rate, onClose, onProgress } = props
  const ref = useRef<HTMLVideoElement>(null)
  useEffect(() => {
    const v = ref.current
    if (!v) return
    v.playbackRate = rate
    let last = 0
    const tick = () => {
      const now = Date.now()
      if (now - last > 5000 && v.duration) {
        last = now
        onProgress(Math.floor(v.currentTime * 1000), Math.floor(v.duration * 1000))
      }
    }
    v.addEventListener('timeupdate', tick)
    return () => v.removeEventListener('timeupdate', tick)
  }, [rate, onProgress])
  return (
    <div className="overlay player-overlay">
      <div className="player-top"><span>{state.title}</span><button className="close-x" onClick={onClose}>✕</button></div>
      <video ref={ref} className="player-video" src={state.url} controls autoPlay playsInline />
      <div className="player-bottom">直接连接来源播放 · 进度自动跨设备同步</div>
    </div>
  )
}

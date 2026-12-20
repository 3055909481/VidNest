import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from 'react'
import {
  api, apiOrigin, currentServerDisplay, deviceId, getTokens, hasToken, saveServerUrl, saveTokens, testServer,
} from './api'
import {
  loadConfig, saveConfig, pullConfig, pushConfig, emptyConfig, sourceLabel,
  type ClientConfig, type FileSource, type LibraryItem, type MediaServer,
} from './config'
import {
  listVideos, playUrl, serverBase, serverLogin, serverPlayUrl, serverTest, CORS_NOTE,
} from './connectors'
import { makeItem, parseName, tmdbSearch } from './scraper'
import { importServerLibrary, isServerItem, serverIdOf, serverSourceId } from './serverLibrary'
import { SERVER_FIELDS, SERVER_SPECS, parseServerAddress, serverSpecOf } from './storageCatalog'
import { FieldForm, HelpPanel } from './StorageForm'
import AddStorageWizard from './AddStorageWizard'
import Login from './Login'

type Tab = 'home' | 'sources' | 'servers' | 'settings'
type AuthUser = { id: string; username: string; role: string }
type PlayerState = { url: string; title: string; itemId: string }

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
  const [loginOpen, setLoginOpen] = useState(false)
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
    })()
    return () => { alive = false }
  }, [])

  // 会话失效时只清登录态，不拦主界面（未登录仍是完整可用的本地模式）
  useEffect(() => {
    const onLogout = () => setUser(null)
    window.addEventListener('vidnest:logout', onLogout)
    return () => window.removeEventListener('vidnest:logout', onLogout)
  }, [])

  // WS：同账号其他设备配置变更时自动拉取
  useEffect(() => {
    if (!user) return
    let ws: WebSocket | null = null
    let closed = false
    const connect = () => {
      const tokens = getTokens()
      if (!tokens?.access || closed) return
      const origin = apiOrigin() || location.origin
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

  // 统一媒体库：文件源与影视服务器条目都在这里，停用的服务器只隐藏其影片
  const items = useMemo(() => cfg.library_index.filter((it) => {
    if (!isServerItem(it)) return true
    const ms = cfg.media_servers.find((m) => m.id === serverIdOf(it))
    return !ms || ms.enabled !== false
  }), [cfg.library_index, cfg.media_servers])
  const heroes = useMemo(() => items.filter((i) => posterOf(i)).slice(0, 5), [items])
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
    try {
      if (isServerItem(it)) {
        const ms = cfg.media_servers.find((m) => m.id === serverIdOf(it))
        if (!ms) { notify('找不到该影片对应的影视服务器'); return }
        const token = ms.token || await serverLogin(ms)
        setPlayer({ url: serverPlayUrl(ms, token, it.path), title: it.title, itemId: it.id })
        return
      }
      const src = cfg.file_sources.find((s) => s.id === it.sourceId)
      if (!src) { notify('找不到该影片对应的文件源'); return }
      setPlayer({ url: await playUrl(src, it.path), title: it.title, itemId: it.id })
    } catch (e) { notify(`无法播放：${String(e)}`) }
  }

  // 服务器媒体库导入主页海报墙：添加/编辑/刷新服务器后都会自动执行
  const refreshServer = async (ms: MediaServer) => {
    notify(`正在读取「${ms.name}」的媒体库…`)
    try {
      const r = await importServerLibrary(ms)
      update((d) => {
        const x = d.media_servers.find((m) => m.id === ms.id)
        if (x) { x.token = r.token; if (x.enabled === undefined) x.enabled = true }
        d.library_index = [...d.library_index.filter((i) => i.sourceId !== serverSourceId(ms)), ...r.items]
      }, ['media_servers', 'library_index'])
      notify(`已从 ${r.folders} 个媒体库导入 ${r.items.length} 部影片，返回首页即可观看`)
      switchTab('home')
    } catch (e) { notify(`读取失败：${String(e)}`) }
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
          {user
            ? <span className="avatar" title={`${user.username} · 已登录`}>{user.username.slice(0, 1).toUpperCase()}</span>
            : <button className="ghost" onClick={() => setLoginOpen(true)} title="可选：登录后跨设备同步">登录 / 同步</button>}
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
          <ServersPage servers={cfg.media_servers} items={cfg.library_index}
            excluded={excludedServers}
            onSave={(draft, id) => {
              const old = id ? cfg.media_servers.find((m) => m.id === id) : undefined
              const ms: MediaServer = old
                ? { ...old, ...draft, enabled: old.enabled !== false }
                : { ...draft, id: `ms-${Date.now()}`, addedAt: Date.now(), enabled: true }
              update((d) => {
                if (old) d.media_servers = d.media_servers.map((m) => m.id === old.id ? ms : m)
                else d.media_servers = [...d.media_servers, ms]
              }, ['media_servers'])
              notify(old ? '服务器配置已更新' : '影视服务器已添加')
              void refreshServer(ms)
            }}
            onRefresh={(ms) => void refreshServer(ms)}
            onToggleEnabled={(id) => update((d) => {
              const x = d.media_servers.find((m) => m.id === id)
              if (x) x.enabled = x.enabled === false
            }, ['media_servers'])}
            onToggleSync={(id) => update((d) => { const x = d.media_servers.find((m) => m.id === id); if (x) x.sync_enabled = !x.sync_enabled }, ['media_servers'])}
            onToggleAggregate={(id) => setExcludedServers((p) => p.includes(id) ? p.filter((x) => x !== id) : [...p, id])}
            onDelete={(id) => update((d) => {
              d.media_servers = d.media_servers.filter((x) => x.id !== id)
              d.library_index = d.library_index.filter((x) => x.sourceId !== `server:${id}`)
            }, ['media_servers', 'library_index'])} />
        ) : (
          <SettingsPage cfg={cfg} user={user} update={update} notify={notify} logout={logout}
            onLogin={() => setLoginOpen(true)} excluded={excludedServers}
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
      {wizard && <AddStorageWizard cfg={cfg} onClose={() => setWizard(false)}
        onGoServers={() => { setWizard(false); switchTab('servers') }}
        onDone={(s, newItems) => {
          update((d) => {
            if (!d.file_sources.some((x) => x.id === s.id)) d.file_sources = [...d.file_sources, s]
            d.library_index = [...d.library_index.filter((x) => x.sourceId !== s.id), ...newItems]
          }, ['file_sources', 'library_index'])
          setWizard(false)
          setTab('sources')
          notify(s.kind === 'webdav' || s.kind === 'alist'
            ? `已导入 ${newItems.length} 部影片`
            : '配置已保存，请在 Windows / Android / Android TV 客户端中完成连接与扫描')
        }} />}
      {loginOpen && <Login onClose={() => setLoginOpen(false)}
        onAuthed={(u) => {
          setUser(u); setLoginOpen(false)
          void pullConfig().then(setCfg)
          notify(`已登录 ${u.username}，跨设备同步已开启`)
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

// ---------- 影视服务器（只做添加 / 展示 / 配置 / 选择，影片汇入首页媒体库） ----------

function ServersPage(props: {
  servers: MediaServer[]; items: LibraryItem[]; excluded: string[]
  onSave: (draft: Omit<MediaServer, 'id' | 'addedAt'>, id?: string) => void
  onRefresh: (ms: MediaServer) => void
  onToggleEnabled: (id: string) => void; onToggleSync: (id: string) => void
  onToggleAggregate: (id: string) => void; onDelete: (id: string) => void
}) {
  const { servers, items, excluded, onSave, onRefresh, onToggleEnabled, onToggleSync, onToggleAggregate, onDelete } = props
  const [adding, setAdding] = useState(false)
  const [editingId, setEditingId] = useState<string | null>(null)
  const [kind, setKind] = useState<MediaServer['kind']>('emby')
  const [form, setForm] = useState<Record<string, string>>({ port: '8096', scheme: 'http' })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [ok, setOk] = useState('')
  const spec = serverSpecOf(kind)

  const draft = (): Omit<MediaServer, 'id' | 'addedAt'> => {
    const parsed = parseServerAddress(form.host)
    return {
      name: (form.name || '').trim() || `${spec.label} · ${parsed?.host || form.host || ''}`,
      kind, host: parsed?.host || (form.host || '').trim().replace(/^https?:\/\//i, '').replace(/:\d+$/, '').replace(/\/+$/, ''),
      port: Number(form.port) || (parsed ? Number(parsed.port) : 0) || Number(spec.defaultPort),
      scheme: (form.scheme === 'https' ? 'https' : 'http'),
      path: form.path || parsed?.path || '', username: form.username || '', password: form.password || '',
      token: form.token || '', auth_mode: form.token ? 'token' : 'password', sync_enabled: true,
    }
  }

  // 粘贴 https://xxx.li / http://ip:8096/emby 时自动拆协议、端口与反代路径
  const onFormChange = (v: Record<string, string>) => {
    setError(''); setOk('')
    if (v.host !== form.host) {
      const p = parseServerAddress(v.host)
      if (p) {
        setForm({ ...v, host: p.host, scheme: p.scheme, port: p.port, path: p.path || v.path || '' })
        setOk(`已识别：${p.scheme}://${p.host}:${p.port}${p.path}`)
        return
      }
    }
    setForm(v)
  }

  const chooseKind = (k: MediaServer['kind']) => {
    const next = serverSpecOf(k)
    setKind(k)
    setForm((p) => ({ ...p, port: next.defaultPort, scheme: next.defaultScheme }))
    setError(''); setOk('')
  }

  const openAdd = () => {
    setEditingId(null); setKind('emby')
    setForm({ port: serverSpecOf('emby').defaultPort, scheme: 'http' })
    setError(''); setOk(''); setAdding(true)
  }

  const openEdit = (ms: MediaServer) => {
    setEditingId(ms.id); setKind(ms.kind)
    setForm({
      name: ms.name, host: ms.host, port: String(ms.port), scheme: ms.scheme,
      path: ms.path || '', username: ms.username || '', password: ms.password || '', token: ms.token || '',
    })
    setError(''); setOk(''); setAdding(true)
  }

  const submit = (e: FormEvent) => {
    e.preventDefault()
    if (!form.host) { setError('请填写服务器地址'); return }
    onSave(draft(), editingId || undefined)
    setAdding(false); setError(''); setOk('')
  }

  const test = async () => {
    setBusy(true); setError(''); setOk('')
    try {
      const r = await serverTest({ ...draft(), id: 'test', addedAt: Date.now() })
      setOk(`连接成功：识别到 ${r.folders} 个媒体库（VidHub 身份）`)
    } catch (e) { setError(`连接失败：${String(e)}`) }
    finally { setBusy(false) }
  }

  return (
    <div className="page">
      <div className="page-head"><h1>影视服务器</h1>
        <button className="primary" onClick={openAdd}>＋ 添加服务器</button></div>
      <div className="hint">这里只用于添加、配置与选择服务器；添加后会自动把服务器里的影片导入首页媒体库，从主页海报墙观看（与 NAS / 网盘文件源一致）。</div>
      {adding && <form className="form-card" onSubmit={submit}>
        <h3>{editingId ? '编辑影视服务器' : '添加影视服务器'}</h3>
        <div className="server-kind-tabs">
          {SERVER_SPECS.map((s) => <button type="button" key={s.kind}
            className={kind === s.kind ? 'chip active' : 'chip'} onClick={() => chooseKind(s.kind)}>{s.label}</button>)}
        </div>
        <div className="hint">当前类型：{spec.summary}</div>
        <FieldForm fields={SERVER_FIELDS} values={form} onChange={onFormChange} />
        <HelpPanel title={spec.label} help={spec.help} doc={spec.doc} />
        <div className="form-note">身份统一使用 VidHub 客户端标识，避免共享库按陌生软件风控；{CORS_NOTE}</div>
        {error && <div className="form-error">{error}</div>}
        {ok && <div className="form-ok">{ok}</div>}
        <div className="form-actions">
          <button className="primary" type="submit">{editingId ? '保存并刷新' : '添加并导入'}</button>
          <button type="button" disabled={busy} onClick={() => void test()}>{busy ? '测试中…' : '测试连接'}</button>
          <button type="button" onClick={() => setAdding(false)}>取消</button>
        </div>
      </form>}
      {!servers.length && !adding && <div className="center-note">还没有影视服务器，点击右上角添加</div>}
      <div className="server-list">
        {servers.map((s) => {
          const count = items.filter((i) => i.sourceId === `server:${s.id}`).length
          const enabled = s.enabled !== false
          return (
            <div className={enabled ? 'server-card' : 'server-card disabled'} key={s.id}>
              <div className="server-icon big">▥</div>
              <div className="server-main">
                <strong>{s.name}</strong>
                <span>{serverSpecOf(s.kind).label} · {serverBase(s)}</span>
                <div className="server-meta">
                  <span>已导入 {count} 部影片</span>
                  <span>首页显示：{enabled ? '开' : '关'}</span>
                  <span>聚合搜索：{excluded.includes(s.id) ? '已排除' : '包含'}</span>
                  <span>线路：{s.currentLine || '默认'}</span>
                  {s.privacy && <span>隐私已开启</span>}
                </div>
              </div>
              <div className="server-actions">
                <button className="primary" onClick={() => onRefresh(s)}>刷新媒体库</button>
                <button onClick={() => openEdit(s)}>编辑配置</button>
                <button onClick={() => onToggleEnabled(s.id)}>{enabled ? '从首页隐藏' : '在首页显示'}</button>
                <button onClick={() => onToggleSync(s.id)}>同步 {s.sync_enabled ? '开' : '关'}</button>
                <button onClick={() => onToggleAggregate(s.id)}>聚合搜索 {excluded.includes(s.id) ? '关' : '开'}</button>
                <button className="danger" onClick={() => {
                  if (confirm(`删除「${s.name}」及其导入的 ${count} 部影片？`)) onDelete(s.id)
                }}>删除</button>
              </div>
            </div>
          )
        })}
      </div>
    </div>
  )
}

// ---------- 设置 ----------

function SettingsPage(props: {
  cfg: ClientConfig; user: AuthUser | null
  update: (mutate: (d: ClientConfig) => void, keys: string[]) => void
  notify: (s: string) => void; logout: () => void; onLogin: () => void; excluded: string[]
  onToggleServer: (id: string) => void; onReset: () => void
}) {
  const { cfg, user, update, notify, logout, onLogin, excluded, onToggleServer, onReset } = props
  const p = cfg.preferences
  const [serverInput, setServerInput] = useState(() => currentServerDisplay())
  const [serverNote, setServerNote] = useState('')
  const [testing, setTesting] = useState(false)
  const doTestServer = async () => {
    setTesting(true); setServerNote('')
    const r = await testServer(serverInput)
    if (r.ok) { saveServerUrl(r.url); setServerInput(r.url) }
    setServerNote((r.ok ? '✓ ' : '✕ ') + r.detail + ' · ' + r.url)
    setTesting(false)
  }
  return (
    <div className="page settings">
      <div className="page-head"><h1>设置</h1><span className="count">{user ? `${user.username} · ${user.role}` : '未登录 · 仅本机'}</span></div>
      <div className="block"><h3>账号与同步（可选）</h3>
        <div className="setting-line"><span>{user
          ? '已登录：文件源、影视服务器、媒体库与播放进度自动跨设备同步'
          : '无需登录即可完整使用本地媒体库；登录后才会启用跨设备配置同步'}</span>
          <span className="pill">{user ? '已启用' : '仅本机'}</span></div>
        <div className="setting-line"><span>设备 ID</span><code>{deviceId()}</code></div>
        <div className="form-actions">
          {user ? <>
            <button onClick={async () => { await pullConfig(); notify('已从云端拉取最新配置') }}>立即同步</button>
            <button className="danger" onClick={() => { logout(); notify('已退出登录，配置仅保留在本机') }}>退出登录</button>
          </> : <button className="primary" onClick={onLogin}>登录 / 注册以开启跨设备同步</button>}
        </div>
      </div>
      <div className="block"><h3>服务端地址（可选，仅用于连接桥与登录）</h3>
        <div className="setting-line"><span>当前：<code>{currentServerDisplay()}</code></span></div>
        <div className="setting-line">
          <input value={serverInput} onChange={(e) => { setServerInput(e.target.value); setServerNote('') }}
            placeholder="http://192.168.1.10:8080" spellCheck={false} />
          <div className="inline-actions">
            <button disabled={testing} onClick={() => void doTestServer()}>{testing ? '测试中…' : '测试连接'}</button>
            <button onClick={() => { saveServerUrl(serverInput); notify('服务端地址已保存') }}>保存</button>
            <button onClick={() => { saveServerUrl(''); setServerInput(currentServerDisplay()); setServerNote('') }}>恢复默认</button>
          </div>
        </div>
        {serverNote && <div className={serverNote.startsWith('✓') ? 'server-ok' : 'form-error'}>{serverNote}</div>}
        <div className="hint">浏览器直接打开服务端页面时无需修改（同源）；Windows 客户端默认连本机 `http://127.0.0.1:8080`，Docker 部署在别的机器时填宿主机 IP。服务端只用于认证、跨设备配置同步与浏览器连接桥，媒体仍由客户端直连。</div>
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

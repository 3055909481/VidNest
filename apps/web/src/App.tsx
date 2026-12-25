import { memo, useCallback, useEffect, useMemo, useRef, useState, type PointerEvent as ReactPointerEvent } from 'react'
import {
  api, apiOrigin, currentServerDisplay, deviceId, getTokens, hasToken, saveServerUrl, saveTokens, testServer,
} from './api'
import {
  loadConfig, saveConfig, pullConfig, pushConfig, emptyConfig, clearLocalCache, storageStats,
  loadLibraryCache, pickRicherItem, LIB_META_SCHEMA, META_SCHEMA_KEY,
  type ClientConfig, type FileSource, type LibraryItem, type MediaServer,
} from './config'
import {
  listVideos, playUrl, serverLogin, serverPlayUrl, setDiagSink,
  fetchServerSubtitle, probeServerName, isNativeSource, nativeFullPath, CORS_NOTE, probeServerFingerprint,
} from './connectors'
import {
  mergeServerItemsDelta, partitionFilesDelta, assembleFileItems, readServerFp, writeServerFp,
} from './deltaSync'
import { enqueueDownload } from './downloads'
import { makeItem, parseName, tmdbSearch } from './scraper'
import { importServerLibrary, isServerItem, serverIdOf } from './serverLibrary'
import { appendDiag, clearDiag, formatDiag, mapLimit, readDiag, syncIsFresh, writeSyncMeta, type DiagEntry } from './serverProbe'
import { applyServerName, serverDisplayName, serverNameApplied } from './storageCatalog'
import { matchesGenreSection } from './genres'
import BrandLogo from './BrandLogo'
import { buildCategoryRows, buildCategoryTiles, categoryBrowseItems, dedupeBrowseItems, homeRowItems, pickHeroes } from './homeMix'
import { upgradeBackdropUrl } from './imageUrl'
import { PosterImg, CardCoverImg, cardBackdropOf } from './PosterImg'
import {
  chunkEpisodeRanges, collectSeriesEpisodes, episodeCaption, episodeNoOf, episodeSeasonOf,
  episodesInSeason, playlistItemLabel, qualityTagOf, seasonListOf, seriesTitleOf,
} from './episodeUtil'
import { applyAmbient, buildPalette, extractAmbient, mixPalette, paletteFromHex, peekAmbient, type AmbientPalette } from './ambientColor'
import AddStorageWizard from './AddStorageWizard'
import Login from './Login'
import SettingsSubPage from './SettingsSubPage'
import DiscoverPage from './DiscoverPage'
import PopupMenu, { type MenuItem } from './PopupMenu'
import ServersPage from './ServersPage'
import PlayerView, { type PlayerState } from './PlayerView'
import {
  IconDiscover, IconFolder, IconHome, IconMore,
  IconSearch, IconServer, IconSettings, IconUser,
} from './uiIcons'
import {
  APP_VERSION, RELEASES_URL, checkDesktopUpdate, fetchUpdateManifest, installDesktopUpdate, isNewerVersion, openExternal,
  type DesktopUpdate, type WebVersionInfo,
} from './update'
import { dismissWebUpdate, startWebUpdateWatch } from './webUpdate'
import { convertFileSrc, isNative, nativeInvoke, type NativeEntry } from './native'
import { fmtClock } from './playerControl'

type Tab = 'home' | 'discover' | 'sources' | 'servers' | 'settings'
type AuthUser = { id: string; username: string; role: string }
type ImportPhase = 'idle' | 'loading' | 'ok' | 'error'
interface ImportState { phase: ImportPhase; step: string; text: string; startedAt?: number }

const PALETTE = ['#3b82f6', '#8b5cf6', '#ec4899', '#14b8a6', '#f59e0b', '#6366f1']
const SEARCH_HISTORY_KEY = 'vidnest-search-history'

function fmtSize(n: number): string {
  if (!n) return '—'
  if (n > 1 << 30) return (n / (1 << 30)).toFixed(1) + ' GB'
  return (n / (1 << 20)).toFixed(0) + ' MB'
}

function backdropOf(it: LibraryItem): string {
  // 宽屏背景图优先（Hero 轮播 / 继续观看 16:9 / 详情头图），TMDB 升 original 原图
  return upgradeBackdropUrl(it.backdrop || it.poster)
}

/** 每个服务器成功完成「含媒体库归属 / 高清背图」的完整导入后记录的结构版本；失败不写入，下次启动自动重试 */
function readMetaSchema(): Record<string, number> {
  try {
    const v = JSON.parse(localStorage.getItem(META_SCHEMA_KEY) || '{}') as Record<string, number>
    return v && typeof v === 'object' ? v : {}
  } catch { return {} }
}
function markMetaSchema(id: string): void {
  try {
    const m = readMetaSchema()
    m[id] = LIB_META_SCHEMA
    localStorage.setItem(META_SCHEMA_KEY, JSON.stringify(m))
  } catch { /* 忽略 */ }
}
/** 缓存是否缺少新版分类 / Hero 所需字段（旧缓存条目没有 libraryName，或缺宽屏 backdrop） */
function metaIncomplete(items: LibraryItem[], msId: string): boolean {
  return items.some((it) => it.sourceId === `server:${msId}`
    && (!it.libraryName || (!!it.poster && !it.backdrop)))
}

export default function App() {
  const [user, setUser] = useState<AuthUser | null>(null)
  const [loginOpen, setLoginOpen] = useState(false)
  const [cfg, setCfg] = useState<ClientConfig>(() => loadConfig())
  const [tab, setTab] = useState<Tab>(() => {
    const h = location.hash.replace(/^#/, '')
    return h === 'discover' || h === 'sources' || h === 'servers' || h === 'settings' ? h as Tab : 'home'
  })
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
  const [menu, setMenu] = useState<'account' | 'sync' | 'more' | 'sources' | 'servers' | null>(null)
  const [addSignal, setAddSignal] = useState(0)
  const [addKind, setAddKind] = useState<MediaServer['kind'] | null>(null)
  const toastTimer = useRef<number | null>(null)
  const [linkOpen, setLinkOpen] = useState(false)
  const [linkInput, setLinkInput] = useState('')
  const [localOpen, setLocalOpen] = useState(false)
  const [localDir, setLocalDir] = useState('')
  const [localInput, setLocalInput] = useState('')
  const [localEntries, setLocalEntries] = useState<NativeEntry[]>([])
  const [localBusy, setLocalBusy] = useState(false)
  const [localErr, setLocalErr] = useState('')
  const autoImported = useRef<Set<string>>(new Set())
  const nameFetched = useRef<Map<string, string>>(new Map())
  const homeKickAt = useRef(0)
  const [cacheBooted, setCacheBooted] = useState(false)
  // 导入计数器：支持 3 台服务器并行刷新时准确记录仍在运行的导入数（某台先完成不会把计数提前清零）
  const importing = useRef(0)
  const cfgRef = useRef(cfg)
  const [serverError, setServerError] = useState('')
  const [importState, setImportState] = useState<ImportState>({ phase: 'idle', step: '', text: '' })
  const [diag, setDiag] = useState<DiagEntry[]>(() => readDiag())
  const [scrolled, setScrolled] = useState(false)
  const [topHidden, setTopHidden] = useState(false)
  const topbarRef = useRef<HTMLElement | null>(null)
  // 桌面设置页：Esc 或再次点击「设置」返回最近访问的主标签；TV 式顶栏时钟
  const lastMainTabRef = useRef<Tab>(tab === 'settings' ? 'home' : tab)
  const [clockText, setClockText] = useState(() => {
    const n = new Date()
    return `${String(n.getHours()).padStart(2, '0')}:${String(n.getMinutes()).padStart(2, '0')}`
  })
  useEffect(() => {
    const tick = () => { const n = new Date(); setClockText(`${String(n.getHours()).padStart(2, '0')}:${String(n.getMinutes()).padStart(2, '0')}`) }
    const timer = window.setInterval(tick, 20000)
    return () => window.clearInterval(timer)
  }, [])
  const [webUpdate, setWebUpdate] = useState<WebVersionInfo | null>(null)
  const [desktopUpdate, setDesktopUpdate] = useState<DesktopUpdate | null>(null)
  const [desktopBusy, setDesktopBusy] = useState(false)
  const [desktopProgress, setDesktopProgress] = useState('')

  const notify = useCallback((msg: string) => {
    setToast(msg)
    if (toastTimer.current !== null) clearTimeout(toastTimer.current)
    toastTimer.current = window.setTimeout(() => setToast(''), 3500)
  }, [])

  const update = useCallback((mutate: (draft: ClientConfig) => void, keys: string[]) => {
    // 内存态是唯一事实来源。只做结构化浅拷贝，绝不用 JSON.stringify/parse 深克隆整个 2 万+ 媒体库
    // （深克隆每次会产生数十 MB 字符串与全新对象树，播放进度/批次刷新时触发 GC 风暴导致巨卡与 Out of Memory）。
    const cur = cfgRef.current
    const touchLib = !keys.length || keys.includes('library_index')
    const next: ClientConfig = {
      ...cur,
      library_index: touchLib ? [...cur.library_index] : cur.library_index,
      media_servers: cur.media_servers.map((m) => ({ ...m })),
      file_sources: cur.file_sources.map((s) => ({ ...s, config: s.config ? { ...s.config } : s.config })),
      preferences: { ...cur.preferences, sections: (cur.preferences.sections || []).map((x) => ({ ...x })) },
      playback: { ...cur.playback },
      versions: { ...cur.versions },
    }
    mutate(next)
    cfgRef.current = next
    setCfg(next)
    const saved = saveConfig(next, keys)
    if (!saved.ok) notify('本地存储空间不足，配置仅保留在本次会话中；可在设置里清理缓存')
    for (const k of keys) void pushConfig(k, next)
  }, [notify])

  useEffect(() => { cfgRef.current = cfg }, [cfg])

  // 桌面鼠标端不启用 Dock 涟漪放大（UI 评审 P1-1：避免相邻目标位移与文字缩放发虚）

  // 顶栏收起时主动释放内部残留焦点，避免隐藏按钮持有焦点或键盘误触（保留鼠标焦点消失修复）
  useEffect(() => {
    if (!(topHidden && tab === 'home' && !searchOpen && !menu)) return
    const active = document.activeElement as HTMLElement | null
    if (active && topbarRef.current?.contains(active)) active.blur()
  }, [topHidden, tab, searchOpen, menu])

  // 首页顶栏：rAF 节流 + 累计位移去抖阈值（下滚累计 >56px 且离开顶部 180px 才收起；仅回到顶部 90px 内或鼠标贴顶边才唤回，
  // 与 Android TV 保持一致：中途上滚浏览海报时不弹出顶栏遮挡内容）
  // 避免微颤/惯性滚动时频繁翻转 state 导致整棵 App 与全库分类行重复重渲染
  useEffect(() => {
    let ticking = false
    const hiddenRef = { current: false }
    let accum = 0
    let lastY = window.scrollY || 0
    const apply = () => {
      ticking = false
      const y = window.scrollY || document.documentElement.scrollTop || 0
      setScrolled((prev) => (prev !== (y > 16) ? (y > 16) : prev))
      if (tab !== 'home') {
        // hiddenRef 在 effect 重跑时初始化为 false，不能据此判断 state；直接函数式复位避免切离首页后顶栏卡在隐藏态
        hiddenRef.current = false
        setTopHidden((prev) => (prev ? false : prev))
        lastY = y; accum = 0; return
      }
      const dy = y - lastY
      lastY = y
      if (dy === 0) return
      accum = (accum !== 0 && Math.sign(accum) === Math.sign(dy)) ? accum + dy : dy
      if (!hiddenRef.current && y > 180 && accum > 56) { hiddenRef.current = true; accum = 0; setTopHidden(true) }
      else if (hiddenRef.current && y <= 90) { hiddenRef.current = false; accum = 0; setTopHidden(false) }
    }
    let rafId = 0
    const onScroll = () => {
      if (!ticking) { ticking = true; rafId = window.requestAnimationFrame(apply) }
    }
    onScroll()
    const onMouseMove = (e: MouseEvent) => {
      if (tab === 'home' && e.clientY <= 8 && hiddenRef.current) { hiddenRef.current = false; accum = 0; setTopHidden(false) }
    }
    window.addEventListener('scroll', onScroll, { passive: true })
    window.addEventListener('mousemove', onMouseMove, { passive: true })
    return () => {
      window.removeEventListener('scroll', onScroll)
      window.removeEventListener('mousemove', onMouseMove)
      if (rafId) window.cancelAnimationFrame(rafId)
    }
  }, [tab])


  /** 云端/落盘降级后的配置不能覆盖内存里已导入的完整媒体库 */
  const applyRemote = useCallback((remote: ClientConfig) => {
    // 同一条目取信息更完整的一份（旧云端配置不能把本地已补全的 libraryName / backdrop 覆盖掉）
    const byId = new Map<string, LibraryItem>()
    for (const x of remote.library_index) byId.set(x.id, x)
    for (const x of cfgRef.current.library_index) byId.set(x.id, pickRicherItem(byId.get(x.id), x)!)
    const merged: ClientConfig = { ...remote, library_index: [...byId.values()] }
    cfgRef.current = merged
    setCfg(merged)
  }, [])

  // 启动时优先从 IndexedDB 读回完整媒体库缓存（localStorage 分片满了会被精简 / 只保留前 4000 条，
  // 导致大媒体库启动后只剩部分分类）；读到完整缓存后再首屏渲染，避免先闪一下残缺分类。
  useEffect(() => {
    let alive = true
    let finished = false
    const finish = () => { if (alive && !finished) { finished = true; setCacheBooted(true) } }
    const timer = window.setTimeout(finish, 1500)
    void loadLibraryCache(1300).then((full) => {
      if (!alive) return
      if (full && full.length) {
        const cur = cfgRef.current
        const byId = new Map<string, LibraryItem>()
        for (const x of full) byId.set(x.id, x)
        for (const x of cur.library_index) byId.set(x.id, pickRicherItem(byId.get(x.id), x)!)
        const merged = [...byId.values()]
        if (merged.length > cur.library_index.length || merged.some((x, i) => x !== cur.library_index[i])) {
          const next: ClientConfig = { ...cur, library_index: merged }
          cfgRef.current = next
          setCfg(next)
        }
      }
    }).catch(() => { /* 忽略：回退 localStorage 缓存 */ }).finally(() => {
      window.clearTimeout(timer)
      finish()
    })
    return () => { alive = false; window.clearTimeout(timer) }
  }, [])

  useEffect(() => {
    setDiagSink((e) => setDiag(appendDiag([{ ...e, at: Date.now() }])))
    return () => setDiagSink(null)
  }, [])

  // 存储精简提示同一分钟内只弹一次，避免每次保存配置都重复打扰
  const lastTrimAt = useRef(0)
  useEffect(() => {
    const onTrim = (e: Event) => {
      const d = (e as CustomEvent<{ message?: string }>).detail
      const now = Date.now()
      if (now - lastTrimAt.current < 60_000) return
      lastTrimAt.current = now
      notify(d?.message || '媒体库较大，本地缓存已自动精简（不影响观看）')
    }
    window.addEventListener('vidnest:storage-trim', onTrim)
    return () => window.removeEventListener('vidnest:storage-trim', onTrim)
  }, [notify])

  useEffect(() => {
    let alive = true
    ;(async () => {
      if (hasToken()) {
        try {
          const me = await api.me()
          if (alive) setUser(me)
          const remote = await pullConfig()
          if (alive) applyRemote(remote)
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
          if (msg.type === 'change' && msg.entity === 'config') void pullConfig().then(applyRemote)
        } catch { /* ignore */ }
      }
      ws.onclose = () => { if (!closed) window.setTimeout(connect, 3000) }
    }
    connect()
    return () => { closed = true; ws?.close() }
  }, [user])

  // 统一媒体库：文件源与影视服务器条目都在这里，停用的服务器只隐藏其影片；
  // 来源过滤 preferences.sourceFilter 为单选视图过滤（文件源 / 某台影视服务器 / 全部来源），不改动服务器 enabled 开关。
  const sourceFilter = cfg.preferences.sourceFilter || ''
  const items = useMemo(() => cfg.library_index.filter((it) => {
    if (sourceFilter === 'files') return !isServerItem(it)
    if (sourceFilter.startsWith('server:')) return isServerItem(it) && it.sourceId === sourceFilter
    if (!isServerItem(it)) return true
    const ms = cfg.media_servers.find((m) => m.id === serverIdOf(it))
    return !ms || ms.enabled !== false
  }), [cfg.library_index, cfg.media_servers, sourceFilter])
  const [homeFav, setHomeFav] = useState(false)
  const homeItems = useMemo(() => homeFav ? items.filter((it) => cfg.playback[it.id]?.favorite) : items, [items, homeFav, cfg.playback])
  const heroes = useMemo(() => pickHeroes(homeItems, 5), [homeItems])
  const hero = heroes[heroIndex % Math.max(1, heroes.length)]
  useEffect(() => {
    const root = document.documentElement
    const theme = cfg.preferences.theme === 'auto' ? 'dark' : cfg.preferences.theme
    root.dataset.theme = theme
    root.dataset.mirror = cfg.preferences.mirrorLayout ? '1' : '0'
    const light = theme === 'light'
    let active = true

    const applyFallback = () => {
      if (!active) return
      const idx = heroes.length ? heroIndex % heroes.length : 0
      // 取色失败兜底：固定色板（与海报无关的保底配色）
      const pal = paletteFromHex(PALETTE[idx % PALETTE.length])
      applyAmbient(root, buildPalette(pal, light))
    }

    const url = hero ? backdropOf(hero) : ''
    // 已缓存：立即切换，由 CSS transition 平滑过渡到新色调
    const cached = peekAmbient(url)
    if (cached) {
      applyAmbient(root, buildPalette(cached, light))
      return
    }
    // 未缓存：保持当前色调直到取色完成，避免先闪固定色板造成跳色
    void extractAmbient(url).then((src) => {
      if (!active) return
      if (src) applyAmbient(root, buildPalette(src, light))
      else applyFallback()
    })
    return () => { active = false }
  }, [cfg.preferences.theme, heroIndex, heroes.length, hero])
  // 后台预热全部轮播海报的主色 + 预加载下一张海报，切换时不闪黑、颜色即时可用
  useEffect(() => {
    const id = window.setTimeout(() => {
      for (const h of heroes) {
        const u = backdropOf(h)
        if (u) {
          void extractAmbient(u)
          const pre = new Image()
          pre.decoding = 'async'
          pre.src = u
        }
      }
    }, 600)
    return () => clearTimeout(id)
  }, [heroes])

  const logout = useCallback(() => {
    void api.logout().catch(() => {})
    saveTokens(null)
    setUser(null)
    setDetail(null)
    setPlayer(null)
  }, [])

  const sections = useMemo(() => [...cfg.preferences.sections].sort((a, b) => a.order - b.order), [cfg.preferences.sections])
  const playback = cfg.playback

  const sectionItems = useCallback((id: string): LibraryItem[] => {
    if (id.startsWith('cat:')) {
      const rest = id.slice(4)
      const cut = rest.indexOf(':')
      const source = (cut > 0 ? rest.slice(0, cut) : 'genre') as 'library' | 'tag' | 'genre'
      const name = cut > 0 ? rest.slice(cut + 1) : rest
      return categoryBrowseItems(homeItems, name, source)
    }
    if (id.startsWith('genre:')) {
      const name = id.slice('genre:'.length)
      return dedupeBrowseItems(homeItems.filter((i) => (i.genres || []).some((g) => typeof g === 'string' && g.trim() === name)))
    }
    switch (id) {
      case 'recent': return [...homeItems].sort((a, b) => b.addedAt - a.addedAt)
      case 'movies': return dedupeBrowseItems(homeItems.filter((i) => i.kind === 'movie'))
      case 'shows': return dedupeBrowseItems(homeItems.filter((i) => i.kind === 'episode'))
      case 'unwatched': return homeItems.filter((i) => !playback[i.id]?.played)
      case 'animation':
      case 'documentary':
      case 'variety':
        return homeItems.filter((i) => matchesGenreSection(i.genres, id))
      default: return homeItems
    }
  }, [homeItems, playback])

  const openDetail = (it: LibraryItem) => { setDetail(it); setSection(null); setSearchOpen(false) }

  const playFromDetailRef = useRef(false)
  const closePlayer = () => {
    const cur = player
    // 无论是否从「继续观看」直接进入播放器，退出播放都先回到当前播放内容的详情页
    if (cur?.itemId) {
      const it = cfg.library_index.find((x) => x.id === cur.itemId)
      if (it) setDetail(it)
    }
    setPlayer(null)
    playFromDetailRef.current = false
  }

  const startPlay = async (it: LibraryItem) => {
    playFromDetailRef.current = playFromDetailRef.current || !!detail
    // 读 cfgRef 最新快照：HomePage memo 比较忽略事件回调引用，闭包里的 cfg 可能是旧值（如文件源密码刚更新）
    const curCfg = cfgRef.current
    const pb = curCfg.playback[it.id]
    const startMs = pb && !pb.played && pb.positionMs > 10_000 && !(pb.durationMs > 0 && pb.positionMs >= pb.durationMs * 0.95)
      ? Math.floor(pb.positionMs) : undefined
    try {
      if (isServerItem(it)) {
        const ms = curCfg.media_servers.find((m) => m.id === serverIdOf(it))
        if (!ms) { notify('找不到该影片对应的影视服务器'); return }
        const token = ms.token || await serverLogin(ms)
        setPlayer({ url: serverPlayUrl(ms, token, it.path), title: it.title, itemId: it.id, startMs })
        return
      }
      const src = curCfg.file_sources.find((s) => s.id === it.sourceId)
      if (!src) { notify('找不到该影片对应的文件源'); return }
      if (isNativeSource(src)) {
        const full = nativeFullPath(src, it.path)
        setPlayer({ url: convertFileSrc(full), title: it.title, itemId: it.id, filePath: full, startMs })
      } else {
        setPlayer({ url: await playUrl(src, it.path), title: it.title, itemId: it.id, startMs })
      }
    } catch (e) { notify(`无法播放：${String(e)}`) }
  }

  // 资源页「重新扫描文件」：只针对已添加的文件源（NAS / WebDAV / AList）；影视服务器不在这里重复扫描
  // 文件源增量扫描：已存在且 size 未变的文件直接复用本地已刮削元数据（不重复请求 TMDB、不刷新 addedAt），
  // 只对新增或大小变化的文件跑刮削，并安全移除已消失路径
  const runSourceDelta = async (s: FileSource) => {
    const videos = await listVideos(s, s.folders)
    const existing = cfgRef.current.library_index.filter((it) => it.sourceId === s.id)
    const part = partitionFilesDelta(existing, videos)
    const scraped = part.toScrape.length ? await scrapeFiles(cfgRef.current, s, part.toScrape) : []
    const merged = assembleFileItems(part.orderedKeys, part.reuseByPath, scraped)
    update((d) => {
      d.library_index = [...d.library_index.filter((x) => x.sourceId !== s.id), ...merged]
    }, ['library_index'])
    return { total: merged.length, reused: part.reuseByPath.size, added: part.toScrape.length, removed: part.removed, empty: videos.length === 0 }
  }

  const rescanAll = async () => {
    const sources = cfgRef.current.file_sources
    if (!sources.length) {
      const total = cfgRef.current.library_index.length
      notify(`未添加文件源可扫描；媒体库现有 ${total} 部影片（来自影视服务器，可点「刷新在线影视数据」重新读取）`)
      return
    }
    notify(`正在增量扫描 ${sources.length} 个文件源…`)
    let total = 0, added = 0, reused = 0
    for (const s of sources) {
      try {
        const r = await runSourceDelta(s)
        total += r.total; added += r.added; reused += r.reused
      } catch { /* 单个源失败不影响其它源 */ }
    }
    notify(`文件源增量扫描完成：新增/更新 ${added} 部 · 复用缓存 ${reused} 部 · 本批共 ${total} 部；媒体库共 ${cfgRef.current.library_index.length} 部`)
  }

  // 刷新状态可视化：按来源 key（server:<id> / source:<id> / all）跟踪 加载中/已完成/失败，顶栏与卡片同步展示
  const [refreshMap, setRefreshMap] = useState<Record<string, SourceRefreshItem>>({})
  const refreshTimers = useRef<Record<string, number>>({})
  const setRefreshSt = (key: string, val: SourceRefreshItem | null) => {
    if (refreshTimers.current[key]) { window.clearTimeout(refreshTimers.current[key]); delete refreshTimers.current[key] }
    setRefreshMap((prev) => {
      const next = { ...prev }
      if (val) next[key] = val; else delete next[key]
      return next
    })
    if (val && val.status !== 'loading') {
      const ttl = val.status === 'done' ? 5000 : 8000
      refreshTimers.current[key] = window.setTimeout(() => {
        setRefreshMap((prev) => { const next = { ...prev }; delete next[key]; return next })
        delete refreshTimers.current[key]
      }, ttl)
    }
  }

  // 顶栏「刷新首页」按钮：限流并行刷新所有启用的服务器，实时更新全局进度与每张服务器卡片的进度
  const refreshingAllRef = useRef(false)
  const refreshingServersRef = useRef<Set<string>>(new Set())
  const refreshAllTracked = async () => {
    const list = cfgRef.current.media_servers.filter((m) => m.enabled !== false)
    if (!list.length) { notify("还没有启用的影视服务器"); return }
    if (refreshingAllRef.current) { notify("正在刷新中，请稍候…"); return }
    if (importing.current) { notify("正在读取中，请稍候…"); return }
    refreshingAllRef.current = true
    let okCount = 0
    try {
      setRefreshSt('all', { status: 'loading', progress: 0, text: "全部来源刷新中：0/" + list.length + " 个服务器", updatedAt: Date.now() })
      let doneCount = 0
      const results = await mapLimit(list, 3, async (ms) => {
        const r = await refreshServer(ms, { force: true, silent: true, keepTab: true, quiet: true })
        doneCount += 1
        setRefreshSt('all', { status: 'loading', progress: Math.round((doneCount / list.length) * 100), text: "全部来源刷新中：" + doneCount + "/" + list.length + " 个服务器", updatedAt: Date.now() })
        return r
      })
      okCount = results.filter((r) => r.ok).length
      setRefreshSt('all', { status: okCount ? "done" : "error", progress: 100, text: okCount ? ("全部刷新完成（" + okCount + "/" + list.length + " 个服务器）") : "刷新失败", updatedAt: Date.now() })
      notify("刷新完成：" + okCount + "/" + list.length + " 个服务器")
    } catch (e) {
      setRefreshSt('all', { status: 'error', progress: 100, text: "刷新失败：" + String(e).slice(0, 50), updatedAt: Date.now() })
      notify("刷新失败：" + String(e).slice(0, 120))
    } finally {
      refreshingAllRef.current = false
    }
  }

  // 资源页「刷新在线影视数据」：强制重读全部启用服务器的媒体库（重新拉取分类/海报/章节，不受 6 小时缓存限制）
  const refreshAllServers = async () => {
    const list = cfgRef.current.media_servers.filter((m) => m.enabled !== false)
    if (!list.length) { notify('还没有启用的影视服务器，请先到「服务器」页添加'); return }
    if (importing.current) { notify('正在读取中，请稍候…'); return }
    notify(`正在刷新 ${list.length} 个影视服务器媒体库（最多 3 台并行，单台与全局并发已限流保护）…`)
    const results = await mapLimit(list, 3, (ms) => refreshServer(ms, { force: true, silent: true, keepTab: true, quiet: true }))
    const failed = results.filter((r) => !r.ok).length
    const cur = cfgRef.current.library_index
    const tagged = cur.filter((i) => (i.genres?.length ?? 0) > 0).length
    const kinds = new Set<string>()
    for (const it of cur) for (const g of it.genres ?? []) kinds.add(g)
    const tagText = tagged ? ` · ${tagged} 部含分类标签（${kinds.size} 类）` : ' · 服务器未返回分类标签'
    notify(`已刷新 ${list.length - failed}/${list.length} 个服务器 · 共 ${cur.length} 部影片${tagText}${failed ? '（有失败，详见诊断）' : ''}`)
  }

  // 服务器媒体库导入：并行读板块、每批立即上屏；有缓存时启动直接展示，过期才后台静默刷新
  const refreshServer = async (ms: MediaServer, opts: { force?: boolean; silent?: boolean; keepTab?: boolean; quiet?: boolean; trackCard?: boolean } = {}): Promise<{ ok: boolean; count: number }> => {
    if (refreshingServersRef.current.has(ms.id)) {
      if (!opts.silent) notify('该服务器正在刷新中，请稍候…')
      return { ok: false, count: 0 }
    }
    if (importing.current && !opts.force) {
      if (!opts.silent) notify('正在读取中，请稍候…')
      return { ok: false, count: 0 }
    }
    refreshingServersRef.current.add(ms.id)
    importing.current += 1
    // 导入前快照：结束时增量 diff 必须与导入前的旧对象比较，才能复用未变旧引用并保留原 addedAt
    const preImportItems = cfgRef.current.library_index
    const silent = !!opts.silent
    const trackCard = opts.trackCard !== false
    const rKey = `server:${ms.id}`
    let received = 0
    let totalFolders = 0
    let doneFolders = 0
    if (trackCard) {
      setRefreshSt(rKey, { status: 'loading', progress: 0, text: '正在连接服务器，准备刷新…', updatedAt: Date.now() })
    }
    if (!silent) {
      setImportState({ phase: 'loading', step: '准备连接', text: '', startedAt: Date.now() })
      setServerError('')
      setDiag(appendDiag([{ at: Date.now(), level: 'info', step: '开始读取', detail: `${serverDisplayName(ms)}（${ms.scheme}://${ms.host}:${ms.port}${ms.path || ''}）` }]))
    }
    const mergeBatch = (homeItems: LibraryItem[]) => {
      update((d) => {
        const byId = new Map(d.library_index.map((i) => [i.id, i]))
        for (const it of homeItems) byId.set(it.id, it)
        d.library_index = [...byId.values()]
      }, []) // 批次不推云端，结束后统一推一次
    }
    try {
      const r = await importServerLibrary(ms, {
        onStep: (step) => {
          if (silent) return
          setImportState((p) => ({ ...p, phase: 'loading', step }))
          setDiag(appendDiag([{ at: Date.now(), level: 'info', step: '导入进度', detail: step }]))
        },
        onReady: (info) => {
          update((d) => {
            const x = d.media_servers.find((m) => m.id === ms.id)
            if (x) {
              x.token = info.token
              if (x.enabled === undefined) x.enabled = true
              if (info.fixed) Object.assign(x, info.fixed)
              // 记录服务器真实名称（含 emoji / 特殊字符）：未命名 / 旧自动名 / 旧缓存名 / 仅表情大小写差异 → 更新 name
              if (info.serverName) applyServerName(x, info.serverName)
            }
          }, ['media_servers'])
          if (trackCard) {
            totalFolders = Math.max(1, info.folders || 1)
            setRefreshSt(rKey, { status: 'loading', progress: 5, text: "刷新中 5% · 0/" + totalFolders + " 个媒体库", updatedAt: Date.now() })
          }
          if (info.fixed) setDiag(appendDiag([{ at: Date.now(), level: 'ok', step: '地址修正', detail: info.base }]))
        },
        onBatch: (b) => {
          doneFolders += 1
          if (b.items.length) {
            received += b.items.length
            mergeBatch(b.items)
          }
          if (trackCard) {
            // info.folders 可能为 0（未返回统计），取 onBatch 携带的真实总数，避免分母恒为 1 让进度虚高
            const denom = Math.max(totalFolders, b.total || 0, 1)
            const pct = Math.min(96, Math.max(5, Math.round((doneFolders / denom) * 100)))
            const txt = `刷新中 ${pct}% · ${doneFolders}/${denom} 个媒体库 · 已读 ${received} 部`
            setRefreshSt(rKey, { status: 'loading', progress: pct, text: txt, updatedAt: Date.now() })
          }
          if (!silent) {
            setImportState((p) => ({ ...p, phase: 'loading', step: `已显示 ${received} 部 · ${b.folder}` }))
          }
        },
      })
      // 只有全部媒体库完整拉取成功才记录同步时间与库指纹：部分库失败若提前写入，会让后续启动/切源误判为已最新而不再补拉缺失库
      if (!r.errors.length) {
        writeSyncMeta(ms.id, { at: Date.now(), count: r.items.length, base: r.base })
        // 记录轻量库指纹，供后续切换来源时判断是否有变化（有变化才拉取，无变化直接跳过）
        void probeServerFingerprint(ms, r.token || ms.token).then((fp) => { if (fp) writeServerFp(ms.id, fp) })
      }
      // 增量合并：未变化条目复用原引用（保留原 addedAt 与海报 URL 不重闪），完整拉取成功才安全移除已删除项
      let deltaInfo = ''
      if (r.items.length) {
        const complete = !r.errors.length
        // 用普通对象快照 preImportItems 在 React updater 外只算一次（避免在 immer draft 上逐属性拼接指纹，2 万条开销翻倍）
        const mergedOut = mergeServerItemsDelta(preImportItems, r.items, `server:${ms.id}`, complete)
        const st = mergedOut.stats
        deltaInfo = `（新增 ${st.added} · 更新 ${st.updated} · 复用 ${st.reused}${complete && st.removed ? ` · 移除 ${st.removed}` : ''}）`
        update((d) => {
          // 只替换本服务器来源条目，保留其它服务器（尤其是 3 台并行时刚完成或刚写入批次）的最新条目，互不覆盖回滚
          const thisServer = mergedOut.items.filter((x) => x.sourceId === `server:${ms.id}`)
          const others = d.library_index.filter((x) => x.sourceId !== `server:${ms.id}`)
          d.library_index = [...others, ...thisServer]
        }, [])
      }
      // 仅在所有媒体库都完整拉取成功时才标记库归属元数据完整：部分库超时失败时下次启动自动补拉找回缺失库
      if (r.items.length && !r.errors.length) markMetaSchema(ms.id)
      void pushConfig('library_index', cfgRef.current)
      const proto = r.protocolInfo ? `；已识别 ${r.protocolInfo}` : ''
      const text = r.items.length
        ? `已从 ${r.folders} 个媒体库导入 ${r.items.length} 部影片${proto}${r.fixed ? `；地址已自动修正为 ${r.base}` : ''}${r.errors.length ? `（${r.errors.length} 个媒体库读取失败）` : ''}`
        : `服务器返回 ${r.folders} 个媒体库、0 个可导入条目${proto}；请检查账号权限，或到「影视服务器」页编辑配置`
      if (trackCard) {
        const doneTxt = r.items.length ? `已刷新完成 · 共 ${r.items.length} 部影片` : '未读取到影片'
        setRefreshSt(rKey, { status: r.items.length ? 'done' : 'error', progress: 100, text: doneTxt, updatedAt: Date.now() })
      }
      if (!silent) {
        setImportState({ phase: r.items.length ? 'ok' : 'error', step: '完成', text })
        setServerError(r.items.length ? '' : text)
        notify(r.items.length ? `已同步 ${r.items.length} 部影片${deltaInfo}${r.protocolInfo ? `（${r.protocolInfo}）` : ''}` : '未读取到影片，首页已显示诊断信息')
        if (!opts.keepTab) switchTab('home')
      } else if (r.items.length && received && !opts.quiet) {
        notify(`后台已更新 ${received} 部影片`)
      }
      setDiag(appendDiag([{ at: Date.now(), level: r.items.length ? 'ok' : 'error', step: silent ? '后台刷新' : '导入结果', detail: text }]))
      return { ok: r.items.length > 0, count: r.items.length }
    } catch (e) {
      const text = String(e)
      if (trackCard) {
        setRefreshSt(rKey, { status: 'error', progress: 100, text: '刷新失败：' + text.slice(0, 50), updatedAt: Date.now() })
      }
      if (!silent) {
        setServerError(text)
        setImportState({ phase: 'error', step: '失败', text })
        notify(`读取失败：${text.slice(0, 120)}`)
      }
      setDiag(appendDiag([{ at: Date.now(), level: 'error', step: silent ? '后台刷新失败' : '导入失败', detail: text }]))
      return { ok: false, count: 0 }
    } finally {
      refreshingServersRef.current.delete(ms.id)
      importing.current = Math.max(0, importing.current - 1)
    }
  }

  // 启动时轻量同步服务器真实名称：Public → 带令牌 Info → 管理员 Configuration；
  // 令牌缺失/失效时自动用账号密码重新登录；不重读媒体库、不阻塞界面
  useEffect(() => {
    if (!cacheBooted) return
    for (const ms of cfg.media_servers) {
      if (ms.enabled === false) continue
      const fetched = nameFetched.current.get(ms.id)
      if (fetched && serverNameApplied(ms, fetched)) continue
      void (async () => {
        try {
          const res = await probeServerName(ms, ms.token || '')
          const latest = (res.name || '').trim()
          setDiag(appendDiag([{
            at: Date.now(), level: latest ? 'info' : 'error', step: '服务器名称',
            detail: `Public=${res.publicName || '—'} / Info=${res.infoName || '—'} / Config=${res.configName || '—'} / 令牌=${res.auth} → 采用「${latest || '—'}」${res.errors.length ? `；${res.errors.slice(-2).join(' | ')}` : ''}`,
          }]))
          if (!latest && !res.token) return
          nameFetched.current.set(ms.id, latest)
          const cur = cfgRef.current.media_servers.find((m) => m.id === ms.id)
          if (!cur) return
          const probe = { ...cur }
          const nameChanged = latest ? applyServerName(probe, latest) : false
          const tokenChanged = !!res.token && res.token !== (cur.token || '')
          if (!nameChanged && !tokenChanged) return
          update((d) => {
            const x = d.media_servers.find((m) => m.id === ms.id)
            if (!x) return
            if (res.token) x.token = res.token
            if (latest) applyServerName(x, latest)
          }, ['media_servers'])
        } catch { /* 离线或接口受限：保留现有名称 */ }
      })()
    }
  }, [cfg.media_servers, update, cacheBooted])

  // 启动时：完整缓存直接上屏；无缓存 / 过期 / 旧结构缓存（缺 libraryName·backdrop）才在首屏后依次静默刷新。
  // 结构版本只在完整成功后才写入，刷新失败下次启动会自动重试（不再被“已迁移”标记永久卡住）。
  useEffect(() => {
    if (!cacheBooted) return
    const pending: MediaServer[] = []
    for (const ms of cfg.media_servers) {
      if (ms.enabled === false || autoImported.current.has(ms.id)) continue
      autoImported.current.add(ms.id)
      const cached = cfg.library_index.some((i) => i.sourceId === `server:${ms.id}`)
      const schemaOk = (readMetaSchema()[ms.id] || 0) >= LIB_META_SCHEMA
      const stale = !syncIsFresh(ms.id)
      if (!cached || stale || !schemaOk || metaIncomplete(cfg.library_index, ms.id)) pending.push(ms)
    }
    if (!pending.length) return
    const timer = window.setTimeout(() => {
      void (async () => {
        for (const ms of pending) {
          if (cfgRef.current.media_servers.find((m) => m.id === ms.id)?.enabled === false) continue
          await refreshServer(ms, { silent: true, force: true, quiet: true })
        }
      })()
    }, 300)
    return () => window.clearTimeout(timer)
  }, [cacheBooted, cfg.media_servers, cfg.library_index])

  const selectedServer = sourceFilter.startsWith('server:')
    ? cfg.media_servers.find((m) => `server:${m.id}` === sourceFilter)
    : undefined
  const activeLibrary = selectedServer
  const activeName = sourceFilter === 'files' ? '文件源' : selectedServer ? serverDisplayName(selectedServer) : '全部来源'
  // 文件源刷新汇总：任一文件源扫描中显示 loading，否则显示最近一次完成/失败（来源胶囊与菜单副文案共用）
  const fileSourcesSt: SourceRefreshItem | undefined = (() => {
    const entries = Object.entries(refreshMap).filter(([k]) => k.startsWith('source:'))
    const loading = entries.filter(([, v]) => v.status === 'loading')
    if (loading.length) {
      return { status: 'loading', text: `正在扫描文件源（${loading.length} 项进行中）…`, updatedAt: Date.now() }
    }
    return entries.find(([, v]) => v.status !== 'loading')?.[1]
  })()
  // 顶栏来源胶囊状态：优先当前选中来源本身，其次全局刷新，或全部来源视图下任意进行中的单源刷新
  const activeSourceSt = (() => {
    const cur = sourceFilter.startsWith('server:')
      ? refreshMap[sourceFilter]
      : sourceFilter === 'files' ? fileSourcesSt : undefined
    // 全局刷新 loading 时优先展示全局进度（除非当前选中来源自身也在 loading）
    if (refreshMap.all?.status === 'loading' && cur?.status !== 'loading') return refreshMap.all
    if (cur) return cur
    if (refreshMap.all) return refreshMap.all
    if (!sourceFilter) {
      // 全部来源视图下显示进行中的圆环进度或刚完成的绿勾/失败标记（源名不变）
      const l = Object.values(refreshMap).find((v) => v.status === 'loading')
      if (l) return l
      const doneRecent = Object.values(refreshMap).filter((v) => v.status !== 'loading').sort((a, b) => b.updatedAt - a.updatedAt)[0]
      if (doneRecent) return doneRecent
    }
    return null
  })()

  // 轻量库变更检查：切换来源时不再无条件全量刷新——本地无缓存则拉取；有缓存则只发 1~2 个轻量请求比对指纹，
  // 指纹未变直接跳过（零全量加载）；指纹变了（或首次建立指纹基线）才后台增量拉取，复用未变条目引用
  const fpCheckAtRef = useRef<Record<string, number>>({})
  const fpCheckingRef = useRef<Set<string>>(new Set())
  const checkSourceChanges = (ms: MediaServer) => {
    if (importing.current > 0) return // 已有导入在跑，切源直接浏览本地缓存，不并发抢锁也不误报失败
    const sid = `server:${ms.id}`
    const hasCached = cfgRef.current.library_index.some((it) => it.sourceId === sid)
    if (!hasCached) {
      // 本地还没有这台服务器的缓存，后台静默拉取一次
      void refreshServer(ms, { silent: true, keepTab: true, quiet: true })
      return
    }
    const now = Date.now()
    if (fpCheckingRef.current.has(ms.id) || (fpCheckAtRef.current[ms.id] && now - fpCheckAtRef.current[ms.id] < 60_000)) return
    fpCheckAtRef.current[ms.id] = now
    fpCheckingRef.current.add(ms.id)
    void (async () => {
      try {
        const fp = await probeServerFingerprint(ms, ms.token || undefined)
        if (!fp) return // 不支持指纹探测（自定义适配器/网络暂不可达）时不误触发全量刷新，保持现有缓存秒切
        const prevFp = readServerFp(ms.id)
        if (prevFp && prevFp === fp) {
          setDiag(appendDiag([{ at: Date.now(), level: 'ok', step: '增量检查', detail: `${serverDisplayName(ms)}：库指纹未变化，跳过全量刷新` }]))
          return
        }
        // 首次或指纹变化：做一次增量拉取合并（未变条目复用引用不闪图）；指纹只在拉取成功后落盘，失败保留旧基线供下次重试
        const rKey = `server:${ms.id}`
        setRefreshSt(rKey, { status: 'loading', text: prevFp ? '检测到库更新，正在增量同步…' : '正在建立媒体库索引…', updatedAt: Date.now() })
        const r = await refreshServer(ms, { silent: true, keepTab: true, quiet: true })
        if (r.ok) {
          writeServerFp(ms.id, fp)
          setRefreshSt(rKey, { status: 'done', progress: 100, text: prevFp ? `已同步最新变更 · 共 ${r.count} 部` : `索引已就绪 · 共 ${r.count} 部`, updatedAt: Date.now() })
        } else {
          setRefreshSt(rKey, { status: 'error', text: '增量同步失败（可在服务器页手动刷新）', updatedAt: Date.now() })
        }
      } catch { /* 探测异常不影响本地缓存浏览 */ } finally {
        fpCheckingRef.current.delete(ms.id)
      }
    })()
  }

  const selectSource = (key: string) => {
    update((d) => { d.preferences.sourceFilter = key }, ['preferences'])
    switchTab('home')
    if (key.startsWith('server:')) {
      const ms = cfg.media_servers.find((m) => `server:${m.id}` === key)
      if (ms) checkSourceChanges(ms)
    }
  }

  const selectServer = (ms: MediaServer) => selectSource(`server:${ms.id}`)

  // 本机视频浏览：Windows 客户端经 Tauri 原生命令列目录，asset 协议直接播放
  const SEP = String.fromCharCode(92)
  const VIDEO_RE = /\.(mp4|m4v|webm|mov|mkv|avi|ts|m2ts|flv|wmv)$/i
  const loadLocalDir = async (dir: string) => {
    const d = dir.trim()
    if (!d) { setLocalErr(`请输入目录路径，例如 D:${SEP}Movies 或 \\\\192.168.1.10${SEP}media`); return }
    setLocalBusy(true); setLocalErr('')
    try {
      const entries = await nativeInvoke<NativeEntry[]>('list_native_dir', { path: d })
      entries.sort((a, b) => (a.is_dir === b.is_dir ? a.name.localeCompare(b.name) : a.is_dir ? -1 : 1))
      setLocalDir(d); setLocalInput(d); setLocalEntries(entries)
    } catch (e) {
      setLocalErr(String(e).replace(/^Error:/, '').trim()); setLocalEntries([])
    }
    setLocalBusy(false)
  }
  const parentDir = (d: string) => {
    const x = d.replace(/[\\/]+$/, '')
    const i = Math.max(x.lastIndexOf('\\'), x.lastIndexOf('/'))
    if (i < 0) return d
    const parent = x.slice(0, i)
    if (/^[A-Za-z]:$/.test(parent)) return parent + '\\'
    return parent || d
  }

  const doSearch = (q: string) => {
    setSearch(q)
    if (q.trim() && !history.includes(q.trim())) {
      const next = [q.trim(), ...history].slice(0, 10)
      setHistory(next)
      try { localStorage.setItem(SEARCH_HISTORY_KEY, JSON.stringify(next)) } catch { /* 配额满时忽略历史 */ }
    }
  }

  // 切回「媒体库」首页时，如缓存仍不完整 / 过期则立即后台补拉一次（无需用户再手动点刷新）
  const ensureHomeData = () => {
    if (Date.now() - homeKickAt.current < 12_000 || importing.current) return
    const cur = cfgRef.current
    const target = cur.media_servers.find((m) => {
      if (m.enabled === false) return false
      const cached = cur.library_index.some((i) => i.sourceId === `server:${m.id}`)
      return !cached || !syncIsFresh(m.id)
        || (readMetaSchema()[m.id] || 0) < LIB_META_SCHEMA
        || metaIncomplete(cur.library_index, m.id)
    })
    if (!target) return
    homeKickAt.current = Date.now()
    window.setTimeout(() => { void refreshServer(target, { silent: true, force: true, quiet: true }) }, 120)
  }
  const switchTab = (t: Tab, opts?: { replace?: boolean }) => {
    if (t !== 'settings') lastMainTabRef.current = t
    setTab(t); setSection(null); setSearchOpen(false)
    if (t === 'home') ensureHomeData()
    const nextUrl = t === 'home' ? location.pathname + location.search : '#' + t
    try {
      if (opts?.replace) window.history.replaceState({ tab: t }, '', nextUrl)
      else window.history.pushState({ tab: t }, '', nextUrl)
    } catch { /* 忽略 */ }
  }
  // 复刻 VidHub 的「···」/长按菜单，菜单项映射到真实动作
  const menuItems = (): MenuItem[] => {
    const pulled = () => { void pullConfig().then(applyRemote); notify('已获取云端数据') }
    switch (menu) {
      case 'account': {
        // 单选来源过滤（文件源 + 各影视服务器 + 全部来源）；选中项绿底高亮不打勾；刷新详细文案显示在对应来源菜单项副行
        const subOf = (st?: SourceRefreshItem) => st ? { subLabel: st.text, subTone: st.status } : {}
        return [
          { label: '文件源', highlight: sourceFilter === 'files', onClick: () => selectSource('files'), ...subOf(fileSourcesSt) },
          ...cfg.media_servers.filter((s) => !(cfg.preferences.srvHidePrivacy && s.privacy)).map((s) => ({
            label: serverDisplayName(s), highlight: sourceFilter === `server:${s.id}`,
            onClick: () => selectSource(`server:${s.id}`), ...subOf(refreshMap[`server:${s.id}`]),
          })),
          { label: '全部来源', highlight: !sourceFilter, onClick: () => selectSource(''), ...subOf(refreshMap.all) },
        ]
      }
      case 'sync':
        // 移动端设置页的「账号与同步」图标专用菜单（不与来源切换混用）
        return [
          { label: '获取云端数据', icon: '☁', onClick: pulled },
          { label: '刷新在线影视数据', icon: '↻', onClick: () => { void refreshAllServers() } },
          { label: '管理影视服务器', icon: '☰', onClick: () => switchTab('servers') },
        ]
      case 'more':
        return [
          { label: '首页', checked: !homeFav, onClick: () => { setHomeFav(false); switchTab('home') } },
          { label: '收藏', icon: '☆', checked: homeFav, onClick: () => { setHomeFav(true); switchTab('home') } },
          { label: '获取云端数据', icon: '☁', onClick: pulled },
          { label: '添加/修改文件源', icon: '＋', onClick: () => setWizard(true) },
          { label: '添加影视服务器', icon: '＋', onClick: () => { setAddKind(null); setAddSignal((n) => n + 1); switchTab('servers') } },
        ]
      case 'sources':
        return [
          { label: '获取云端文件源', icon: '☁', onClick: pulled },
          { label: '添加/修改文件源', icon: '＋', onClick: () => setWizard(true) },
          { label: '打开视频链接', icon: '＋', onClick: () => { setLinkInput(''); setLinkOpen(true) } },
          { label: '打开本地视频', icon: '▤', onClick: () => { setLocalErr(''); setLocalOpen(true) } },
          { label: '', sep: true },
          { label: '按名称排序', icon: '☰', onClick: () => {
            update((d) => { d.file_sources.sort((a, b) => a.name.localeCompare(b.name)) }, ['file_sources'])
            notify('已按名称排序')
          } },
          { label: '按类型排序', icon: '☰', onClick: () => {
            update((d) => { d.file_sources.sort((a, b) => a.kind.localeCompare(b.kind)) }, ['file_sources'])
            notify('已按类型排序')
          } },
        ]
      case 'servers':
        return [
          { label: '按名称排序', icon: '☰', onClick: () => {
            update((d) => { d.media_servers.sort((a, b) => a.name.localeCompare(b.name)) }, ['media_servers'])
          } },
          { label: '获取云端影视服务器', icon: '☁', onClick: pulled },
          { label: '刷新详情数据', icon: '↻', onClick: () => { cfg.media_servers.forEach((ms) => void refreshServer(ms)) } },
        ]
      default: return []
    }
  }


  // 全局快捷键：Ctrl/⌘+K 或 / 搜索；Esc 逐层关闭浮层（播放器打开时由 PlayerView 接管）
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null
      const typing = !!t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA' || t.isContentEditable)
      if (player || typing) return
      const mod = e.ctrlKey || e.metaKey
      if (mod && e.key.toLowerCase() === 'k') { e.preventDefault(); setSearchOpen(true); return }
      if (e.key === '/' && !mod && !searchOpen) { e.preventDefault(); setSearchOpen(true); return }
      if (e.key === 'Escape') {
        if (searchOpen) setSearchOpen(false)
        else if (localOpen) setLocalOpen(false)
        else if (linkOpen) setLinkOpen(false)
        else if (loginOpen) setLoginOpen(false)
        else if (wizard) setWizard(false)
        else if (detail) setDetail(null)
        else if (menu) setMenu(null)
        else if (section) setSection(null)
        else if (tab === 'settings') switchTab(lastMainTabRef.current)
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [player, searchOpen, localOpen, linkOpen, loginOpen, wizard, detail, menu, section, tab])

  // 浏览器返回键（popstate）：优先逐层关闭当前浮层，其次按 hash 恢复对应标签页
  useEffect(() => {
    const onPop = () => {
      if (player) { setPlayer(null); return }
      if (localOpen) { setLocalOpen(false); return }
      if (linkOpen) { setLinkOpen(false); return }
      if (loginOpen) { setLoginOpen(false); return }
      if (wizard) { setWizard(false); return }
      if (detail) { setDetail(null); return }
      if (searchOpen) { setSearchOpen(false); return }
      if (menu) { setMenu(null); return }
      if (section) { setSection(null); return }
      const h = location.hash.replace(/^#/, '')
      const target: Tab = (h === 'discover' || h === 'sources' || h === 'servers' || h === 'settings') ? h : 'home'
      setTab(target)
      if (target !== 'settings') lastMainTabRef.current = target
    }
    window.addEventListener('popstate', onPop)
    return () => window.removeEventListener('popstate', onPop)
  }, [player, localOpen, linkOpen, loginOpen, wizard, detail, searchOpen, menu, section])


  // Web 端检测服务端新前端构建：提示刷新，不打断播放
  useEffect(() => startWebUpdateWatch((info) => setWebUpdate(info)), [])

  // Windows 客户端启动后后台检查应用内更新（15 秒后，首屏/播放稳定后再联网）
  useEffect(() => {
    if (!isNative || !cacheBooted) return
    let alive = true
    const timer = window.setTimeout(() => {
      void checkDesktopUpdate().then((u) => { if (alive && u) setDesktopUpdate(u) }).catch(() => { /* 静默失败，设置页可手动检查 */ })
    }, 15000)
    return () => { alive = false; window.clearTimeout(timer) }
  }, [cacheBooted])

  const runDesktopInstall = async () => {
    if (desktopBusy) return
    setDesktopBusy(true)
    setDesktopProgress('准备下载更新包…')
    try {
      await installDesktopUpdate((p) => {
        if (p.phase === 'downloading') setDesktopProgress(p.total > 0 ? `正在下载 ${p.percent}%` : '正在下载更新包…')
        else if (p.phase === 'installing' || p.phase === 'finished') setDesktopProgress('正在安装更新，应用将自动重启…')
      })
      setDesktopProgress('正在安装更新，应用将自动重启…')
    } catch (e) {
      setDesktopBusy(false)
      setDesktopProgress('')
      notify(String(e).replace(/^Error:\s*/, '').slice(0, 120))
    }
  }

  if (!cacheBooted) {
    return (
      <div className="app-shell boot-splash" aria-busy="true" aria-label="正在加载媒体库缓存">
        <div className="boot-splash-logo">V</div>
      </div>
    )
  }

  return (
    <div className={`app-shell app-tab-${tab}`}>
      {hero && <div className="ambient" style={{ backgroundImage: `url(${backdropOf(hero)})` }} />}
      <header ref={topbarRef} className={topHidden && tab === 'home' && !searchOpen && !menu ? 'topbar is-top-hidden' : 'topbar'}
        data-tab={tab} data-scrolled={scrolled ? '1' : '0'}
        onFocusCapture={() => { if (topHidden) setTopHidden(false) }}>
        {tab === 'home' ? (
          <>
            <button className="vh-account" onClick={() => setMenu('account')}>
              <span className="vh-avatar lib">{activeLibrary
                ? <BrandLogo brand={activeLibrary.kind} src={activeLibrary.icon} className="vh-avatar-logo" />
                : <IconFolder size={15} />}</span>
              <span>{activeName}</span>
            </button>
            <span className="vh-spacer" />
            {/* 对齐 VidHub Android 原版首页顶部：左侧来源胶囊 + 右侧仅「搜索」「···」两个圆钮（设置走底部 Tab，切换来源走胶囊，不加冗余按钮） */}
            <button className="vh-circle vh-search-circle" onClick={() => setSearchOpen(true)} aria-label="搜索"><IconSearch size={18} /></button>
            <button className="vh-circle" onClick={() => setMenu('more')} aria-label="更多"><IconMore size={19} /></button>
          </>
        ) : tab === 'discover' ? (
          <>
            <span className="vh-logo">V</span>
            <span className="vh-title">发现</span>
            <span className="vh-spacer" />
            <button className="vh-circle vh-search-circle" onClick={() => setSearchOpen(true)} aria-label="搜索"><IconSearch size={18} /></button>
          </>
        ) : tab === 'sources' ? (
          <>
            <button className="vh-top-link" onClick={() => notify('使用教程：文件源 → 添加/修改文件源 → 添加存储')}>使用教程</button>
            <span className="vh-title">文件源</span>
            <span className="vh-spacer" />
            <button className="vh-circle" onClick={() => setMenu('sources')} aria-label="文件源菜单"><IconMore size={19} /></button>
          </>
        ) : tab === 'servers' ? (
          <>
            <span className="vh-title">影视服务器</span>
            <span className="vh-spacer" />
            <button className="vh-circle" onClick={() => setMenu('servers')} aria-label="服务器菜单"><IconMore size={19} /></button>
          </>
        ) : (
          <>
            <span className="vh-logo">V</span>
            <span className="vh-title">设置</span>
            <span className="vh-spacer" />
            <button className="vh-circle" onClick={() => setMenu('sync')} aria-label="账号与同步"><IconUser size={18} /></button>
          </>
        )}
        {/* VidHub Android TV 式顶栏：行1 设置|来源 + 搜索/刷新/媒体管理/云端/加源/加服；行2 主导航；首页第3行 首页/收藏 */}
        <div className="tv-top-row">
          <div className="tv-quickbar">
            <button type="button" className={tab === 'settings' ? 'tv-qbtn tv-settings-btn active' : 'tv-qbtn tv-settings-btn'}
              title={tab === 'settings' ? '返回媒体库（Esc）' : '打开设置'}
              onClick={() => (tab === 'settings' ? switchTab(lastMainTabRef.current) : switchTab('settings'))}>
              <IconSettings size={18} /><span>设置</span>
            </button>
            <span className="tv-vdiv" aria-hidden="true" />
            <button type="button" className={`tv-source${activeSourceSt ? ` is-refresh-${activeSourceSt.status}` : ''}`} title={activeSourceSt ? `${activeSourceSt.text}（点击切换来源）` : '切换媒体库 / 来源'} aria-haspopup="menu" aria-expanded={menu === 'account'}
              onClick={() => setMenu(menu === 'account' ? null : 'account')}>
              <span className="tv-swap" aria-hidden="true">⇅</span>
              <span className="tv-source-name">{activeName}</span>
              {activeSourceSt?.status === 'loading' ? (
                <RingProgress value={activeSourceSt.progress} />
              ) : activeSourceSt?.status === 'done' ? (
                <span className="tv-refresh-badge is-done" aria-hidden="true">✓</span>
              ) : activeSourceSt?.status === 'error' ? (
                <span className="tv-refresh-badge is-error" aria-hidden="true">!</span>
              ) : null}
              <span className="tv-caret">▾</span>
            </button>
            <div className="tv-actions" role="toolbar" aria-label="快捷操作">
              <button type="button" className={searchOpen ? 'tv-icon active' : 'tv-icon'} title="搜索（Ctrl+K）" aria-label="搜索" onClick={() => setSearchOpen(true)}><IconSearch size={19} /><span className="tv-icon-label" aria-hidden="true">搜索</span></button>
              <button type="button" className={`tv-icon tv-icon-refresh${refreshMap.all?.status === 'loading' ? ' is-refreshing' : ''}`} title="刷新全部影视库与首页" aria-label="刷新首页" onClick={() => { void refreshAllTracked() }}><span className="tv-glyph" aria-hidden="true">{refreshMap.all?.status === 'done' ? '✓' : '↻'}</span><span className="tv-icon-label" aria-hidden="true">刷新</span></button>
              <button type="button" className="tv-icon" title="媒体管理" aria-label="媒体管理" onClick={() => switchTab('sources')}>
                <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M12 20h9" /><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z" /></svg><span className="tv-icon-label" aria-hidden="true">媒体管理</span>
              </button>
              <button type="button" className="tv-icon" title="获取云端数据" aria-label="获取云端数据" onClick={() => { void pullConfig().then(applyRemote); notify('已获取云端数据') }}>
                <svg width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M17.5 18.5H7a4 4 0 1 1 .5-7.97A5.5 5.5 0 0 1 18 9.5a4.2 4.2 0 0 1-.5 9Z" /><path d="M12 12v6M9.5 15.5 12 18l2.5-2.5" /></svg><span className="tv-icon-label" aria-hidden="true">云端同步</span>
              </button>
              <button type="button" className="tv-icon" title="添加 / 修改文件源" aria-label="添加文件源" onClick={() => setWizard(true)}>
                <svg width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M3 7.5A1.5 1.5 0 0 1 4.5 6h4l2 2h9A1.5 1.5 0 0 1 21 9.5v8A1.5 1.5 0 0 1 19.5 19h-15A1.5 1.5 0 0 1 3 17.5z" /><path d="M12 11v5M9.5 13.5h5" /></svg><span className="tv-icon-label" aria-hidden="true">文件源</span>
              </button>
              <button type="button" className="tv-icon" title="添加影视服务器" aria-label="添加影视服务器" onClick={() => { setAddKind(null); setAddSignal((n) => n + 1); switchTab('servers') }}>
                <svg width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><rect x="3" y="4" width="14" height="6" rx="1.5" /><rect x="3" y="13" width="14" height="6" rx="1.5" /><path d="M20 10v6M17 13h6M6.5 7h.01M6.5 16h.01" /></svg><span className="tv-icon-label" aria-hidden="true">服务器</span>
              </button>
            </div>
          </div>
          <div className="tv-right-group">
            <span className="tv-clock" aria-label="当前时间">{clockText}</span>
            <button type="button" className="tv-brand-mark" title="返回媒体库首页" onClick={() => switchTab('home')}>
              <img className="tv-logo-icon" src="/brand-play.png" alt="" aria-hidden="true" draggable={false} />
              <span className="tv-brand-col">
                <span className="tv-brand-tag">个人媒体中心</span>
                <span className="tv-brand">VidRidge</span>
              </span>
            </button>
          </div>
        </div>
        <div className="tv-navrow">
          <nav className="tv-tabs" aria-label="主导航">
            {([['home', '媒体库'], ['discover', '发现'], ['sources', '文件源'], ['servers', '影视服务器']] as [Tab, string][]).map(([id, label]) => (
              <button key={id} type="button" className={tab === id ? 'tv-tab active' : 'tv-tab'} onClick={() => switchTab(id)}>{label}</button>
            ))}
          </nav>
        </div>
        {tab === 'home' && !searchOpen && !section && (
          <div className="tv-subtabs" role="tablist" aria-label="媒体库视图">
            <button type="button" role="tab" aria-selected={!homeFav} className={!homeFav ? 'tv-subtab active' : 'tv-subtab'} onClick={() => setHomeFav(false)}>首页</button>
            <button type="button" role="tab" aria-selected={homeFav} className={homeFav ? 'tv-subtab active' : 'tv-subtab'} onClick={() => setHomeFav(true)}>收藏</button>
          </div>
        )}
      </header>
      <nav className="tabbar" aria-label="主导航">
        <div className="side-brand" aria-hidden="true">
          <span className="side-mark">V</span>
          <span className="side-brand-text">VidRidge</span>
        </div>
        {([
          ['home', '媒体库', IconHome], ['discover', '发现', IconDiscover], ['sources', '文件源', IconFolder],
          ['servers', '服务器', IconServer], ['settings', '设置', IconSettings],
        ] as [Tab, string, typeof IconHome][]).map(([id, label, Icon]) => (
          <button key={id} className={tab === id ? 'tab active' : 'tab'} title={label} aria-label={label} data-label={label} onClick={() => switchTab(id)}>
            <span className="tab-icon"><Icon size={19} /></span><span>{label}</span>
          </button>
        ))}
        <div className="vh-sidebar-servers">
          <div className="vh-side-title">影视库</div>
          {cfg.media_servers.map((ms) => {
            const n = cfg.library_index.filter((i) => i.sourceId === `server:${ms.id}`).length
            return (
              <button key={ms.id} className={`vh-side-server ${sourceFilter === `server:${ms.id}` ? 'active' : ''}`}
                onClick={() => selectServer(ms)}>
                <span className="vh-side-icon">{ms.kind === 'plex' ? 'P' : ms.kind === 'jellyfin' ? 'J' : '▶'}</span>
                <span className="vh-side-name">{serverDisplayName(ms)}<small>{n} 部影片</small></span>
              </button>
            )
          })}
          {!cfg.media_servers.length && <div className="vh-side-empty">还没有影视库，去「影视服务器」页添加</div>}
          <div className="vh-side-cache">缓存已启用 · 6 小时内启动直接显示</div>
        </div>
      </nav>

      <main className={`content tab-${tab}${tab === 'home' && !searchOpen && !section ? ' is-fullbleed' : ''}`}>
        {searchOpen ? (
          <SearchPage query={search} onQuery={doSearch} items={items} history={history}
            servers={cfg.media_servers} excluded={excludedServers}
            onToggleServer={(id) => setExcludedServers((p) => p.includes(id) ? p.filter((x) => x !== id) : [...p, id])}
            onOpen={openDetail} onClose={() => setSearchOpen(false)} />
        ) : section ? (
          <SectionGrid label={sectionTitle(section, sections)}
            items={sectionItems(section)} onBack={() => setSection(null)} onOpen={openDetail} playback={playback} />
        ) : tab === 'discover' ? (
          <DiscoverPage items={items} playback={playback} onOpen={openDetail} onPlay={startPlay}
            onSearch={() => setSearchOpen(true)} onAdd={() => setWizard(true)} />
        ) : tab === 'home' ? (
          <HomePage heroes={heroes} hero={hero} heroIndex={heroIndex} setHeroIndex={setHeroIndex}
            sections={sections} sectionItems={sectionItems} onSection={setSection}
            onOpen={openDetail} onPlay={startPlay} onAdd={() => setWizard(true)}
            playback={playback} backgroundStyle={cfg.preferences.backgroundStyle}
            servers={cfg.media_servers} serverError={serverError} importState={importState} diag={diag}
            onCopyDiag={() => {
              const text = formatDiag(diag)
              if (navigator.clipboard?.writeText) void navigator.clipboard.writeText(text).then(() => notify('诊断信息已复制')).catch(() => notify(text.slice(-800)))
              else notify(text.slice(-800))
            }}
            onClearCache={() => {
              update((d) => { d.library_index = [] }, ['library_index'])
              clearLocalCache(); clearDiag(); setDiag([])
              setServerError(''); setImportState({ phase: 'idle', step: '', text: '' })
              autoImported.current.clear()
              notify('本地缓存已清理，点「刷新服务器媒体库」重新读取')
            }}
            onRefreshServers={() => cfg.media_servers.forEach((ms) => void refreshServer(ms, { force: true }))} />
        ) : tab === 'sources' ? (
          <SourcesPage sources={cfg.file_sources} items={items} refreshMap={refreshMap} onAdd={() => setWizard(true)}
            onRescan={async (s) => {
              const key = `source:${s.id}`
              if (refreshMap[key]?.status === 'loading') { notify('该文件源正在扫描中，请稍候…'); return }
              setRefreshSt(key, { status: 'loading', text: '正在增量扫描…', updatedAt: Date.now() })
              notify(`正在增量扫描「${s.name}」…`)
              try {
                const r = await runSourceDelta(s)
                const msg = r.empty ? `未扫描到文件，已保留本地缓存（${r.total} 部）` : r.added === 0 ? `已是最新 · 复用 ${r.reused} 部缓存` : `已扫描完成 · 新增/更新 ${r.added} 部（复用 ${r.reused} 部）`
                setRefreshSt(key, { status: 'done', text: msg, updatedAt: Date.now() })
                notify(`${s.name}：${msg}`)
              } catch (e) {
                setRefreshSt(key, { status: 'error', text: '✕ 扫描失败', updatedAt: Date.now() })
                notify(`扫描失败：${String(e)}`)
              }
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
            addSignal={addSignal} addKind={addKind}
            onGoSources={() => { switchTab('sources'); setWizard(true) }}
            onMoveTop={(id) => update((d) => {
              const t = d.media_servers.find((m) => m.id === id)
              if (t) d.media_servers = [t, ...d.media_servers.filter((m) => m.id !== id)]
            }, ['media_servers'])}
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
            onRefresh={(ms) => void refreshServer(ms, { force: true, keepTab: true })}
            refreshMap={refreshMap}
            onRefreshKeep={(ms) => void refreshServer(ms, { force: true, keepTab: true })}
            onToggleEnabled={(id) => update((d) => {
              const x = d.media_servers.find((m) => m.id === id)
              if (x) x.enabled = x.enabled === false
            }, ['media_servers'])}
            onToggleSync={(id) => update((d) => { const x = d.media_servers.find((m) => m.id === id); if (x) x.sync_enabled = !x.sync_enabled }, ['media_servers'])}
            onToggleAggregate={(id) => setExcludedServers((p) => p.includes(id) ? p.filter((x) => x !== id) : [...p, id])}
            prefs={cfg.preferences}
            playback={playback}
            sourceFilter={sourceFilter}
            onUpdatePrefs={(patch) => update((d) => { Object.assign(d.preferences, patch) }, ['preferences'])}
            onSetActiveSource={(id) => selectSource(`server:${id}`)}
            onTogglePrivacy={(ids, val) => update((d) => {
              d.media_servers = d.media_servers.map((m) => ids.includes(m.id) ? { ...m, privacy: val } : m)
            }, ['media_servers'])}
            onDeleteMany={(ids) => update((d) => {
              d.media_servers = d.media_servers.filter((x) => !ids.includes(x.id))
              d.library_index = d.library_index.filter((x) => !(x.sourceId.startsWith('server:') && ids.includes(serverIdOf(x))))
            }, ['media_servers', 'library_index'])}
            onReorderServers={(fromIdx, toIdx) => update((d) => {
              if (fromIdx < 0 || toIdx < 0 || fromIdx >= d.media_servers.length || toIdx >= d.media_servers.length) return
              const arr = [...d.media_servers]
              const [moved] = arr.splice(fromIdx, 1)
              arr.splice(toIdx, 0, moved)
              d.media_servers = arr
            }, ['media_servers'])}
            onFetchCloud={() => { void pullConfig().then(applyRemote); notify('正在从云端获取影视服务器配置…') }}
            onRefreshAll={() => { void refreshAllServers() }}
            onDelete={(id) => update((d) => {
              d.media_servers = d.media_servers.filter((x) => x.id !== id)
              d.library_index = d.library_index.filter((x) => x.sourceId !== `server:${id}`)
            }, ['media_servers', 'library_index'])} />
        ) : (
          <SettingsPage cfg={cfg} user={user} update={update} notify={notify} logout={logout}
            onLogin={() => setLoginOpen(true)} excluded={excludedServers}
            onToggleServer={(id) => setExcludedServers((p) => p.includes(id) ? p.filter((x) => x !== id) : [...p, id])}
            onPull={() => { void pullConfig().then(applyRemote); notify('已从云端拉取最新配置') }}
            onPushAll={() => {
              for (const k of ['file_sources', 'media_servers', 'library_index', 'preferences', 'playback']) void pushConfig(k)
              notify('已将本机配置推送到云端')
            }}
            onRescanAll={() => void rescanAll()}
            onRefreshServers={() => void refreshAllServers()}
            onReset={() => update((d) => { Object.assign(d, emptyConfig()) }, ['file_sources', 'media_servers', 'library_index', 'preferences'])} />
        )}
      </main>


      {detail && (
        <DetailView item={detail} items={cfg.library_index} playback={playback} onClose={() => setDetail(null)}
          onPlay={() => { playFromDetailRef.current = true; void startPlay(detail) }}
          onPlayItem={(it) => { playFromDetailRef.current = true; setDetail(it); void startPlay(it) }} onOpen={setDetail}
          notify={notify}
          onMark={(played) => update((d) => {
            const cur = d.playback[detail.id] || { positionMs: 0, durationMs: 0, played: false, favorite: false }
            d.playback[detail.id] = { ...cur, played }
          }, ['playback'])}
          onFavorite={() => update((d) => {
            const cur = d.playback[detail.id] || { positionMs: 0, durationMs: 0, played: false, favorite: false }
            d.playback[detail.id] = { ...cur, favorite: !cur.favorite }
          }, ['playback'])} />
      )}
      {player && (
        <PlayerView state={player} rate={cfg.preferences.rate} onClose={closePlayer}
          items={cfg.library_index} notify={notify} autoSkipIntro={cfg.preferences.autoSkipIntro}
          preferEngine={cfg.preferences.playerEngine === 'html5' ? 'html5' : 'auto'}
          onSwitch={(it) => { void startPlay(it); if (playFromDetailRef.current || detail) setDetail(it) }}
          onDownload={() => { enqueueDownload({ itemId: player.itemId, title: player.title, url: player.url }); notify('已加入下载队列，可在 设置 → 下载 查看') }}
          onServerSubtitle={async (item, index) => {
            const ms = cfg.media_servers.find((m) => m.id === serverIdOf(item))
            if (!ms) throw new Error('找不到该影片对应的影视服务器')
            if (!ms.token) throw new Error('服务器尚未登录，请先到「影视服务器」页刷新一次')
            return fetchServerSubtitle(ms, ms.token, item.path, index, item.mediaSourceId)
          }}
          onProgress={(pos, dur) => update((d) => {
            const cur = d.playback[player.itemId] || { positionMs: 0, durationMs: 0, played: false, favorite: false }
            d.playback[player.itemId] = { ...cur, positionMs: pos, durationMs: dur, played: dur > 0 && pos / dur > 0.95 ? true : cur.played, updatedAt: Date.now() }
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
          void pullConfig().then(applyRemote)
          notify(`已登录 ${u.username}，跨设备同步已开启`)
        }} />}
      {linkOpen && <div className="vh-dialog-mask" onClick={() => setLinkOpen(false)}>
        <form className="vh-dialog" onClick={(e) => e.stopPropagation()} onSubmit={(e) => {
          e.preventDefault()
          const u = linkInput.trim()
          if (!/^https?:\/\//i.test(u)) { notify('请输入 http:// 或 https:// 开头的视频直链'); return }
          const name = decodeURIComponent(u.split('/').pop()?.split('?')[0] || '') || '视频链接'
          setLinkOpen(false); setLinkInput('')
          setPlayer({ url: u, title: name, itemId: u })
        }}>
          <h3>打开视频链接</h3>
          <p>支持 http/https 直链（mp4 / m3u8 / webm 等）；需要特殊鉴权的上游链接可能无法在浏览器中播放。</p>
          <input autoFocus value={linkInput} onChange={(e) => setLinkInput(e.target.value)}
            placeholder="https://example.com/movie.mp4" aria-label="视频链接" />
          <div className="vh-dialog-actions">
            <button type="button" onClick={() => setLinkOpen(false)}>取消</button>
            <button className="primary" type="submit">播放</button>
          </div>
        </form>
      </div>}
      {localOpen && <div className="vh-dialog-mask" onClick={() => setLocalOpen(false)}>
        <div className="vh-dialog vh-dialog-wide" onClick={(e) => e.stopPropagation()}>
          <h3>打开本地视频</h3>
          {!isNative
            ? <p>本机文件夹 / SMB 共享需要 Windows 客户端直读（Tauri 原生通道）；Web 端请用「打开视频链接」或添加 WebDAV / AList 源。</p>
            : <>
              <p>输入或粘贴本机目录（如 <code>D:{SEP}Movies</code>）或 SMB 共享路径（如 <code>\\192.168.1.10\media</code>）。</p>
              <form className="vh-local-form" onSubmit={(e) => { e.preventDefault(); void loadLocalDir(localInput) }}>
                <input value={localInput} onChange={(e) => setLocalInput(e.target.value)} placeholder={`D:${SEP}Movies`} spellCheck={false} />
                <button className="primary" type="submit" disabled={localBusy}>{localBusy ? '读取中…' : '打开'}</button>
                {localDir && <button type="button" onClick={() => void loadLocalDir(parentDir(localDir))}>上一级</button>}
              </form>
              {localErr && <div className="form-error">{localErr}</div>}
              {localDir && <div className="vh-local-path">当前目录：<code>{localDir}</code> · {localEntries.length} 项</div>}
              <div className="vh-local-list">
                {localEntries.map((en) => {
                  if (en.is_dir) return (
                    <button className="vh-local-row" key={en.path} onClick={() => void loadLocalDir(en.path)}>
                      <span className="vh-local-ico">▸</span><span className="vh-local-name">{en.name}</span><span className="vh-local-meta">文件夹</span>
                    </button>
                  )
                  if (!VIDEO_RE.test(en.name)) return null
                  return (
                    <button className="vh-local-row" key={en.path} onClick={() => {
                      setLocalOpen(false)
                      setPlayer({ url: convertFileSrc(en.path), title: en.name.replace(/\.[^.]+$/, ''), itemId: en.path, filePath: en.path })
                    }}>
                      <span className="vh-local-ico">▶</span><span className="vh-local-name">{en.name}</span>
                      <span className="vh-local-meta">{fmtSize(en.size)}</span>
                    </button>
                  )
                })}
                {localDir && !localBusy && !localEntries.some((e) => e.is_dir || VIDEO_RE.test(e.name)) && !localErr
                  && <div className="form-note">该目录没有可播放的视频文件（支持 mp4 / mkv / webm / mov / avi / ts 等）。</div>}
              </div>
            </>}
          <div className="vh-dialog-actions"><button type="button" onClick={() => setLocalOpen(false)}>关闭</button></div>
        </div>
      </div>}
      {menu && <PopupMenu items={menuItems()} side={menu === 'account' ? (cfg.preferences.mirrorLayout ? 'right' : 'left') : 'right'} onClose={() => setMenu(null)} />}
      {desktopUpdate && !player && (
        <div className="vn-update-banner" role="status">
          <span className="vn-update-dot" aria-hidden="true" />
          <span>{desktopProgress || `发现新版本 v${desktopUpdate.version}（当前 ${desktopUpdate.currentVersion}）`}</span>
          <button type="button" className="vn-update-refresh" disabled={desktopBusy} onClick={() => void runDesktopInstall()}>
            {desktopBusy ? '更新中…' : '立即更新'}
          </button>
          {!desktopBusy && <button type="button" className="vn-update-dismiss" onClick={() => setDesktopUpdate(null)}>稍后</button>}
        </div>
      )}
      {webUpdate && !player && (
        <div className="vn-update-banner" role="status">
          <span className="vn-update-dot" aria-hidden="true" />
          <span>发现新版本 {webUpdate.version || webUpdate.build_id}，刷新页面即可使用</span>
          <button type="button" className="vn-update-refresh" onClick={() => location.reload()}>立即刷新</button>
          <button type="button" className="vn-update-dismiss" aria-label="稍后" onClick={() => {
            dismissWebUpdate(String(webUpdate.build_id || webUpdate.version || ''))
            setWebUpdate(null)
          }}>稍后</button>
        </div>
      )}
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

function sectionTitle(section: string | null, sections: { id: string; label: string }[]): string {
  if (!section) return '全部影片'
  const builtin = sections.find((s) => s.id === section)
  if (builtin) return builtin.label
  if (section.startsWith('cat:')) {
    const rest = section.slice(4)
    const cut = rest.indexOf(':')
    return cut > 0 ? rest.slice(cut + 1) : rest
  }
  if (section.startsWith('genre:')) return section.slice('genre:'.length)
  return '全部影片'
}

// 横排左右移按钮：滚轮横滚回退后，桌面端靠悬停箭头翻页（触控滑动不受影响）
function ScrollRow({ className = 'row-scroll', children }: { className?: string; children: React.ReactNode }) {
  const ref = useRef<HTMLDivElement | null>(null)
  const [canLeft, setCanLeft] = useState(false)
  const [canRight, setCanRight] = useState(false)
  const update = useCallback(() => {
    const el = ref.current
    if (!el) return
    setCanLeft(el.scrollLeft > 4)
    setCanRight(el.scrollLeft < el.scrollWidth - el.clientWidth - 4)
  }, [])
  useEffect(() => {
    update()
    window.addEventListener('resize', update)
    return () => window.removeEventListener('resize', update)
  }, [update, children])
  const page = (dir: number) => {
    const el = ref.current
    if (el) el.scrollBy({ left: dir * el.clientWidth * 0.8, behavior: 'smooth' })
  }
  return (
    <div className="vh-row-wrap">
      <div className={className} ref={ref} onScroll={update}>{children}</div>
      {canLeft && <button type="button" className="vh-row-arrow prev" aria-label="向左滚动" onClick={() => page(-1)}>‹</button>}
      {canRight && <button type="button" className="vh-row-arrow next" aria-label="向右滚动" onClick={() => page(1)}>›</button>}
    </div>
  )
}

// 自定义 memo 比较：忽略每次 render 新创建的回调函数引用，只对数据 props 比较引用，避免内联回调击穿 memo
function homePropsEqual(prev: Record<string, unknown>, next: Record<string, unknown>): boolean {
  for (const k of Object.keys(next)) {
    if (typeof next[k] === 'function') {
      // sectionItems 闭包捕获 homeItems：它是 useCallback 且引用稳定，必须纳入比较，否则忽略它会让分类行停留在旧库
      if (k === 'sectionItems' && !Object.is(prev[k], next[k])) return false
      continue
    }
    if (!Object.is(prev[k], next[k])) return false
  }
  for (const k of Object.keys(prev)) if (typeof prev[k] !== 'function' && !(k in next)) return false
  return true
}

const HomePage = memo(function HomePage(props: {
  heroes: LibraryItem[]; hero?: LibraryItem; heroIndex: number; setHeroIndex: (n: number) => void
  sections: { id: string; label: string; visible: boolean; order: number }[]
  sectionItems: (id: string) => LibraryItem[]
  onSection: (id: string) => void; onOpen: (i: LibraryItem) => void; onPlay: (i: LibraryItem) => void
  onAdd: () => void; playback: ClientConfig['playback']; backgroundStyle: 'landscape' | 'portrait'
  servers?: MediaServer[]; onRefreshServers?: () => void; serverError?: string
  importState?: ImportState; diag?: DiagEntry[]; onCopyDiag?: () => void; onClearCache?: () => void
}) {
  const { heroes, hero, sections, sectionItems, onSection, onOpen, onPlay, onAdd, heroIndex, setHeroIndex,
    playback, backgroundStyle, servers = [], onRefreshServers, serverError, importState, diag = [], onCopyDiag, onClearCache } = props
  // 全库重计算全部 memo 化：轮播切图、悬停暂停、顶栏状态变化不再对两万条库反复 sort / dedupe / 分桶
  const all = useMemo(() => sectionItems('recent'), [sectionItems])
  const { resume, categoryRows, categoryTiles, visibleExtraRows } = useMemo(() => {
    const cont = [...all].filter((i) => playback[i.id]?.positionMs).sort((a, b) =>
      (playback[b.id]?.positionMs || 0) - (playback[a.id]?.positionMs || 0)).slice(0, 8)
    const vis = sections.filter((s) => s.visible)
    const cats = buildCategoryRows(all)
    const tiles = buildCategoryTiles(cats)
    const gNames = new Set(cats.map((r) => r.name))
    const extra: Array<{ sec: { id: string; label: string }; list: LibraryItem[] }> = []
    for (const sec of vis) {
      if (sec.id === 'recent' || sec.id === 'movies' || sec.id === 'shows' || gNames.has(sec.label)) continue
      const list = homeRowItems(sectionItems(sec.id), 14)
      if (list.length) extra.push({ sec, list })
    }
    return { continuing: cont, resume: cont.length ? cont : all.slice(0, 4), categoryRows: cats, categoryTiles: tiles, genreNames: gNames, visibleExtraRows: extra }
  }, [all, playback, sections, sectionItems])
  // 交叉溶解只挂载「当前张 + 上一张」，淡入结束后卸载上一张（常驻仅 1 张大图，切换瞬间最多 2 张）
  const [heroPair, setHeroPair] = useState<[number, number | null]>([heroIndex, null])
  useEffect(() => {
    setHeroPair((prev) => (prev[0] === heroIndex ? prev : [heroIndex, prev[0]]))
    const t = window.setTimeout(() => setHeroPair((prev) => [prev[0], null]), 950)
    return () => window.clearTimeout(t)
  }, [heroIndex])

  // Netflix 式自动轮播：悬停暂停，7 秒切换；单张或手动切换后重新计时
  const [heroPaused, setHeroPaused] = useState(false)
  useEffect(() => {
    if (heroes.length < 2 || heroPaused) return
    const timer = window.setInterval(() => setHeroIndex((heroIndex + 1) % heroes.length), 7000)
    return () => window.clearInterval(timer)
  }, [heroes.length, heroIndex, heroPaused, setHeroIndex])


  // 拖拽/滑动轮播：底色按位移比例在相邻两张海报主色之间连续插值（类似 Pager 偏移驱动）
  const heroRef = useRef<HTMLElement | null>(null)
  // 视口恒等铺满：用 CSS 变量抵消任何父容器水平偏移并把背景宽精确设为 innerWidth 像素值（不随滚动重算，零延迟）
  // 注意：Hero 条件渲染（{hero && <section ref={heroRef}>），首次导入媒体库前 hero 为 null；
  // 依赖必须包含 hero 是否存在，否则首次挂载后 Hero 才出现时变量不会写入，退回 0px/100vw 仍会露右缘。
  useEffect(() => {
    const el = heroRef.current
    if (!el) return
    const sync = () => {
      const node = heroRef.current
      if (!node) return
      const r = node.getBoundingClientRect()
      const w = document.documentElement.clientWidth || window.innerWidth
      node.style.setProperty('--vh-hero-left', `${(-r.left).toFixed(2)}px`)
      node.style.setProperty('--vh-hero-vw', `${Math.ceil(w).toFixed(2)}px`)
    }
    sync()
    const t1 = window.setTimeout(sync, 60)
    const t2 = window.setTimeout(sync, 300)
    window.addEventListener('resize', sync)
    const ro = typeof ResizeObserver !== 'undefined' ? new ResizeObserver(sync) : null
    // 父容器（.home）宽度变化同样影响 Hero 偏移，仅观察 documentElement 会漏掉布局宽度变化
    ro?.observe(document.documentElement)
    if (el.parentElement) ro?.observe(el.parentElement)
    ro?.observe(el)
    return () => {
      window.clearTimeout(t1)
      window.clearTimeout(t2)
      window.removeEventListener('resize', sync)
      ro?.disconnect()
    }
  }, [!!hero])
  const heroDrag = useRef<{ id: number; startX: number; dx: number; dir: number; moved: boolean } | null>(null)
  const skipHeroClick = useRef(false)
  const [dragDir, setDragDir] = useState(0)

  const paletteAt = (idx: number): AmbientPalette => {
    const len = heroes.length || 1
    const i = ((idx % len) + len) % len
    const light = document.documentElement.dataset.theme === 'light'
    const url = heroes[i] ? backdropOf(heroes[i]) : ''
    const src = peekAmbient(url)
    return buildPalette(src ?? paletteFromHex(PALETTE[i % PALETTE.length]), light)
  }

  const finishHeroDrag = (commit: boolean) => {
    const d = heroDrag.current
    heroDrag.current = null
    const el = heroRef.current
    el?.removeAttribute('data-dragging')
    el?.style.removeProperty('--vh-drag')
    const root = document.documentElement
    root.removeAttribute('data-amb-drag')
    setDragDir(0)
    setHeroPaused(false)
    if (!d) return
    if (d.moved) {
      skipHeroClick.current = true
      window.setTimeout(() => { skipHeroClick.current = false }, 360)
    }
    if (commit && d.moved && heroes.length > 1) {
      // 提交切换：新海报的主色由 App 的 effect 写入，CSS 会从拖拽中间色平滑过渡到目标色
      const len = heroes.length
      setHeroIndex((((heroIndex + d.dir) % len) + len) % len)
    } else {
      // 回弹：底色从中间色平滑回到当前海报
      applyAmbient(root, paletteAt(heroIndex))
    }
  }

  const onHeroPointerDown = (e: ReactPointerEvent<HTMLElement>) => {
    if (heroes.length < 2 || e.button !== 0) return
    if ((e.target as Element | null)?.closest('button')) return
    heroDrag.current = { id: e.pointerId, startX: e.clientX, dx: 0, dir: 0, moved: false }
    try { e.currentTarget.setPointerCapture(e.pointerId) } catch { /* noop */ }
    setHeroPaused(true)
  }

  const onHeroPointerMove = (e: ReactPointerEvent<HTMLElement>) => {
    const d = heroDrag.current
    if (!d || d.id !== e.pointerId) return
    const dx = e.clientX - d.startX
    d.dx = dx
    if (!d.moved) {
      if (Math.abs(dx) <= 6) return
      d.moved = true
    }
    const dir = dx < 0 ? 1 : -1
    if (dir !== d.dir) {
      d.dir = dir
      setDragDir(dir)
    }
    const w = e.currentTarget.clientWidth || 1200
    const t = Math.min(1, Math.abs(dx) / w)
    e.currentTarget.setAttribute('data-dragging', '1')
    e.currentTarget.style.setProperty('--vh-drag', `${dx}px`)
    const root = document.documentElement
    root.setAttribute('data-amb-drag', '1')
    applyAmbient(root, mixPalette(paletteAt(heroIndex), paletteAt(heroIndex + dir), t))
  }

  const onHeroPointerUp = (e: ReactPointerEvent<HTMLElement>) => {
    const d = heroDrag.current
    if (!d || d.id !== e.pointerId) return
    try { e.currentTarget.releasePointerCapture(e.pointerId) } catch { /* noop */ }
    const w = e.currentTarget.clientWidth || 1200
    const commit = Math.abs(d.dx) > Math.min(140, w * 0.16)
    finishHeroDrag(commit)
  }

  const onHeroPointerCancel = (e: ReactPointerEvent<HTMLElement>) => {
    const d = heroDrag.current
    if (!d || d.id !== e.pointerId) return
    finishHeroDrag(false)
  }

  // 说明：已移除滚动视差 --vh-parallax 位移——背景与遮罩层必须刚性对齐，
  // 否则滚动时背景单独下移越出 Hero 边界，在「继续观看」行背后产生错位横带。

  const poster = (it: LibraryItem) => (
    <button className="poster-card" key={it.id} onClick={() => onOpen(it)}>
      <div className="poster-box">
        <PosterImg it={it} />
        {it.rating ? <span className="poster-rating"><i className="pr-star">★ </i>{Number(it.rating).toFixed(1)}</span> : null}
      </div>
      <div className="poster-title">{it.title}</div>
      <div className="poster-sub">{it.year || (it.kind === 'episode' ? `S${episodeSeasonOf(it)}E${episodeNoOf(it)}` : '')}</div>
    </button>
  )

  if (!all.length) {
    return (
      <div className="empty-hero">
        <div className="empty-logo">
          <svg width="30" height="30" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M8 5.2v13.6L19 12z" /></svg>
        </div>
        <h1>欢迎使用VidRidge</h1>
        <p>连接你的媒体服务器、网盘或 NAS 文件夹，自动整理成私人海报墙。<br />无需登录即可使用，登录后配置会在各设备间同步。</p>
        <button className="primary empty-cta" onClick={onAdd}>＋ 前往添加媒体源</button>
        {servers.length > 0 && <div className="empty-hint vh-import-status">
          {importState?.phase === 'loading'
            ? <div className="vh-import-running"><span className="vh-spinner" /> 正在读取：{importState.step}（每步最多 9 秒，请稍候）</div>
            : <div>已配置 {servers.length} 个影视服务器。{importState?.phase === 'ok' ? importState.text : '尚未导入影片。'}</div>}
          {serverError && <div className="form-error" style={{ margin: '8px 0' }}>最近一次读取失败：{serverError}</div>}
          <div className="vh-import-actions">
            <button className="link" onClick={onRefreshServers}>刷新服务器媒体库</button>
            {diag.length > 0 && <button className="link" onClick={onCopyDiag}>复制诊断信息</button>}
            <button className="link" onClick={onClearCache}>清理本地缓存</button>
          </div>
          <div className="vh-import-usage">本地存储占用约 {Math.round(storageStats().total / 1024)} KB（配额满会导致读取结果无法保存）</div>
          {diag.length > 0 && <details className="vh-diag"><summary>查看连接诊断（{diag.length} 条）</summary>
            <pre>{formatDiag(diag.slice(-30))}</pre></details>}
        </div>}
        <div className="empty-hint">{CORS_NOTE}</div>
      </div>
    )
  }

  return (
    <div className="home">
      {hero && <section ref={heroRef} className="vh-hero"
        onClick={() => { if (skipHeroClick.current) { skipHeroClick.current = false; return } onOpen(hero) }}
        role="button" tabIndex={0} aria-label={`查看《${hero.title}》详情`}
        onKeyDown={(e) => { if (e.target === e.currentTarget && (e.key === 'Enter' || e.key === ' ')) { e.preventDefault(); onOpen(hero) } }}
        onMouseEnter={() => setHeroPaused(true)} onMouseLeave={() => { if (!heroDrag.current) setHeroPaused(false) }}
        onPointerDown={onHeroPointerDown} onPointerMove={onHeroPointerMove}
        onPointerUp={onHeroPointerUp} onPointerCancel={onHeroPointerCancel}
        data-dragging={dragDir !== 0 ? '1' : '0'}>
        {dragDir !== 0 && (() => {
          const len = heroes.length || 1
          const ti = (((heroIndex + dragDir) % len) + len) % len
          const th = heroes[ti]
          return th ? <div className="vh-hero-bg vh-hero-bg-next" data-dir={dragDir} style={{ backgroundImage: `url(${backdropOf(th)})` }} /> : null
        })()}
        {[heroPair[1], heroPair[0]].filter((v): v is number => v !== null).map((i) => {
          const h = heroes[((i % heroes.length) + heroes.length) % heroes.length]
          if (!h) return null
          return (
            <div key={`${h.id}-${i}`} aria-hidden="true"
              className={i === (((heroIndex % heroes.length) + heroes.length) % heroes.length) ? 'vh-hero-bg vh-hero-item is-active' : 'vh-hero-bg vh-hero-item'}
              style={{ backgroundImage: `url(${backdropOf(h)})` }} />
          )
        })}
        <div className="vh-hero-shade" aria-hidden="true" />
        {heroes.length > 1 && <>
          <button type="button" className="vh-hero-arrow prev" aria-label="上一张"
            onClick={(e) => { e.stopPropagation(); setHeroIndex((heroIndex - 1 + heroes.length) % heroes.length) }}>‹</button>
          <button type="button" className="vh-hero-arrow next" aria-label="下一张"
            onClick={(e) => { e.stopPropagation(); setHeroIndex((heroIndex + 1) % heroes.length) }}>›</button>
        </>}
        <div key={`info-${hero.id}`} className="vh-hero-info">
          <div className="vh-hero-kicker">{heroes.length > 1 ? '本周热门 · 精选推荐' : '精选推荐'}</div>
          <h1 className="vh-hero-title">{hero.title}</h1>
          <div className="vh-hero-meta">
            {hero.rating ? <span>★ {Number(hero.rating).toFixed(1)}</span> : null}
            {hero.year ? <span>{hero.year}</span> : null}
            <span>{hero.kind === 'episode' ? '电视剧' : '电影'}</span>
            {hero.genres?.slice(0, 2).map((g) => <span className="pill" key={g}>{g}</span>)}
          </div>
          <p className="vh-hero-overview">{hero.overview || '点击海报查看详情与播放。'}</p>
        </div>
        {heroes.length > 1 && <div className="hero-dots">
          {heroes.map((h, i) => (
            <button key={h.id} className={i === heroIndex % heroes.length ? 'dot active' : 'dot'}
              onClick={(e) => { e.stopPropagation(); setHeroIndex(i) }} aria-label={`第${i + 1}张`} />
          ))}
        </div>}
      </section>}

      {resume.length > 0 && <section className="vh-row">
        <div className="vh-row-head"><h2>继续观看</h2><button className="link" onClick={() => onSection('recent')}>查看全部 ›</button></div>
        <ScrollRow>
          {resume.map((it) => {
            const p = playback[it.id]
            const pos = p?.positionMs || 0, dur = p?.durationMs || 0
            const left = dur > pos ? `剩余 ${fmtClock(dur - pos)}` : (it.year ? String(it.year) : it.name)
            const sub = it.kind === 'episode' ? `S${episodeSeasonOf(it)} E${episodeNoOf(it)} · ${left}` : left
            return (
              <button className="vh-continue" key={it.id} onClick={() => onPlay(it)}>
                <div className="vh-continue-box" style={{ backgroundImage: `url(${cardBackdropOf(it)})` }}>
                  <span className="vh-play-badge">▶</span>
                  {pos > 0 && dur > 0 && <span className="vh-time">{fmtClock(pos)} / {fmtClock(dur)}</span>}
                  <div className="vh-continue-bar"><i style={{ width: `${Math.min(95, dur ? pos / dur * 100 : 0)}%` }} /></div>
                </div>
                <div className="vh-continue-info"><strong>{it.title}</strong><small>{sub}</small></div>
              </button>
            )
          })}
        </ScrollRow>
      </section>}


      {categoryTiles.length >= 2 && (
        <section className="vh-row vh-cat-section">
          <div className="vh-row-head">
            <h2>{categoryTiles.some((r) => r.source === 'library') ? '媒体库' : '分类'}</h2>
            <span className="vh-row-note">点击分类卡片，快速查看该分类的全部影片</span>
          </div>
          <ScrollRow className="vh-cat-tiles">
            {categoryTiles.map((row) => {
              const cover = row.items.find((i) => cardBackdropOf(i)) || row.items[0]
              return (
                <button type="button" className="vh-cat-tile" key={`tile-${row.source}-${row.name}`}
                  title={`${row.name} · ${row.items.length} 部`}
                  onClick={() => onSection(`cat:${row.source}:${row.name}`)}>
                  <span className="vh-cat-cover">
                    {cover ? <CardCoverImg it={cover} /> : null}
                    <span className="vh-cat-label"><strong>{row.name}</strong><small>{row.items.length} 部</small></span>
                  </span>
                </button>
              )
            })}
          </ScrollRow>
        </section>
      )}

      {categoryRows.map((row) => (
        <section className="vh-row" key={`cat-${row.source}-${row.name}`}>
          <div className="vh-row-head"><h2>{row.name}</h2><button className="link" onClick={() => onSection(`cat:${row.source}:${row.name}`)}>查看全部 ›</button></div>
          <ScrollRow>{row.items.slice(0, 14).map(poster)}</ScrollRow>
        </section>
      ))}

      {visibleExtraRows.map(({ sec, list }) => (
        <section className="vh-row" key={sec.id}>
          <div className="vh-row-head"><h2>{sec.label}</h2><button className="link" onClick={() => onSection(sec.id)}>查看全部 ›</button></div>
          <ScrollRow>{list.map(poster)}</ScrollRow>
        </section>
      ))}
      <div className="hint" style={{ padding: '10px 16px' }}>{backgroundStyle === 'portrait' ? '竖图优先' : '横图优先'} · 海报与元数据由刮削/影视服务器提供</div>
    </div>
  )
}, homePropsEqual)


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
              <PosterImg it={it} />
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
                <div className="poster-box"><PosterImg it={it} /></div>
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
              <div className="poster-box"><PosterImg it={it} /></div>
              <div className="poster-title">{it.title}</div><div className="poster-sub">{it.year || ''}</div>
            </button>
          ))}</div>
        </>
      )}
    </div>
  )
}

// ---------- 详情页 ----------

/** 单集 16:9 缩略图：thumb → backdrop → poster 逐级回退，全失败显示 VidHub 式深灰占位块 */
function EpisodeThumb({ ep }: { ep: LibraryItem }) {
  const srcs = useMemo(() => {
    const list = [ep.thumb, ep.backdrop, ep.poster].map((s) => (s || '').trim()).filter(Boolean)
    return [...new Set(list)]
  }, [ep.thumb, ep.backdrop, ep.poster])
  const [idx, setIdx] = useState(0)
  useEffect(() => { setIdx(0) }, [ep.id])
  if (idx >= srcs.length) return <span className="vd-ep-noimg" aria-hidden="true">▶</span>
  return <img src={srcs[idx]} alt="" loading="lazy" onError={() => setIdx((i) => i + 1)} />
}

function DetailView(props: {
  item: LibraryItem; items: LibraryItem[]; playback: ClientConfig['playback']
  onClose: () => void; onPlay: () => void; onPlayItem: (it: LibraryItem) => void
  onOpen: (i: LibraryItem) => void; onFavorite: () => void
  onMark?: (played: boolean) => void; notify?: (s: string) => void
}) {
  const { item, items, playback, onClose, onPlayItem, onOpen, onFavorite, onMark, notify } = props
  const [fullOverview, setFullOverview] = useState(false)
  const [more, setMore] = useState(false)
  const [seasonMenuOpen, setSeasonMenuOpen] = useState(false)
  const [allEpsOpen, setAllEpsOpen] = useState(false)
  const epTrackRef = useRef<HTMLDivElement | null>(null)

  const episodes = useMemo(() => collectSeriesEpisodes(items, item), [items, item])
  const seasons = useMemo(() => seasonListOf(episodes), [episodes])
  const [season, setSeason] = useState(item.season ?? seasons[0] ?? 1)
  const [rangeIdx, setRangeIdx] = useState(0)

  // 切换剧集/详情目标时同步季与所在 10 集分段，确保当前集始终可见
  useEffect(() => {
    const s = item.season ?? seasons[0] ?? 1
    setSeason(s)
    const se = episodesInSeason(episodes, s)
    const pos = se.findIndex((e) => e.id === item.id)
    setRangeIdx(pos >= 0 ? Math.floor(pos / 10) : 0)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [item.id])

  const seasonEps = useMemo(() => episodesInSeason(episodes, season), [episodes, season])
  const ranges = useMemo(() => chunkEpisodeRanges(seasonEps, 10), [seasonEps])
  const curRangeIdx = Math.min(rangeIdx, Math.max(0, ranges.length - 1))
  const shownEps = ranges.length > 1 ? (ranges[curRangeIdx]?.items || seasonEps) : seasonEps

  // 弹层内 Esc 优先只关闭剧集网格或季菜单，不连带关掉整个详情页（捕获阶段拦截全局 Esc）
  useEffect(() => {
    if (!allEpsOpen && !seasonMenuOpen) return
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== 'Escape') return
      e.stopPropagation()
      e.preventDefault()
      if (allEpsOpen) setAllEpsOpen(false)
      else if (seasonMenuOpen) setSeasonMenuOpen(false)
    }
    window.addEventListener('keydown', onKey, true)
    return () => window.removeEventListener('keydown', onKey, true)
  }, [allEpsOpen, seasonMenuOpen])

  const fav = playback[item.id]?.favorite
  const played = playback[item.id]?.played
  const pbCur = playback[item.id]
  const resumeSec = pbCur && !pbCur.played && pbCur.positionMs > 15_000
    ? Math.floor(pbCur.positionMs / 1000) : 0
  // 版本变体只针对同一部影片/同一集（不能按 series title 把整季剧集都列成「版本」）
  const variants = items.filter((i) => i.id === item.id || (
    i.kind === item.kind && i.title === item.title
    && (i.season ?? 0) === (item.season ?? 0) && (i.episode ?? 0) === (item.episode ?? 0)
  ))
  const related = items.filter((i) => i.id !== item.id && i.kind === item.kind).slice(0, 12)
  const note = (s: string) => notify?.(s)
  const q = qualityTagOf(item)
  const titleText = seriesTitleOf(item)
  const epTag = item.kind === 'episode' ? `「${titleText}·第${episodeSeasonOf(item)}季·第${episodeNoOf(item)}集」` : ''
  const overview = (item.overview || '').replace(/^「[^」]+·第\s*\d+\s*季·第\s*\d+\s*集」\s*/, '')
  const genres = (item.genres || []).slice(0, 4)

  const scrollEpTrack = (dir: -1 | 1) => {
    const el = epTrackRef.current
    if (el) el.scrollBy({ left: dir * Math.max(260, el.clientWidth * 0.8), behavior: 'smooth' })
  }

  const renderEpCard = (ep: LibraryItem, idx: number, inGrid = false) => {
    const isCur = ep.id === item.id
    const p = playback[ep.id]
    const pct = p && p.durationMs > 0 ? Math.min(100, Math.max(0, (p.positionMs / p.durationMs) * 100)) : 0
    return (
      <button type="button" key={ep.id}
        className={`vd-ep-card${isCur ? ' active' : ''}${inGrid ? ' in-grid' : ''}`}
        title={`${playlistItemLabel(ep)}（点击播放）`}
        onClick={() => {
          setAllEpsOpen(false)
          setSeason(ep.season ?? 1)
          onOpen(ep)
          onPlayItem(ep)
        }}>
        <div className="vd-ep-thumb">
          <EpisodeThumb ep={ep} />
          {isCur && <span className="vd-ep-playing">当前</span>}
          {!isCur && p?.played && <span className="vd-ep-played-mark">✓</span>}
          {pct > 1 && pct < 97 && <span className="vd-ep-prog"><i style={{ width: `${pct}%` }} /></span>}
          {ep.rating ? <em className="vd-ep-rating">{Number(ep.rating).toFixed(1)}</em> : null}
        </div>
        <div className="vd-ep-cap">{episodeCaption(ep, idx)}</div>
      </button>
    )
  }

  return (
    <div className="overlay detail-overlay vh-detail vd-root">
      <div className="vh-detail-scroll vd-scroll">
        <div className="vh-detail-hero vd-hero">
          <div className="vh-detail-bg vd-bg" style={{ backgroundImage: `url(${backdropOf(item)})` }} />
          <div className="vd-scrim" aria-hidden="true" />
          <div className="vh-detail-top vd-top">
            <button type="button" className="vd-top-btn" onClick={onClose} aria-label="返回" title="返回 (Esc)">‹</button>
            <span className="vh-spacer" />
            <button type="button" className="vd-top-btn" onClick={() => setMore(true)} aria-label="更多" title="更多">···</button>
          </div>
          <div className="vd-hero-grid">
            <div className="vd-left">
              <h1>{titleText}</h1>
              <button type="button" className="vh-play-big vd-play-pill" onClick={() => onPlayItem(item)}>
                <span className="vd-play-tri">▶</span>
                <span>{resumeSec > 0 ? `继续播放 ${fmtClock(resumeSec * 1000)}` : '播放'}</span>
              </button>
              <div className="vd-sub-pills">
                <button type="button" onClick={onFavorite} className={fav ? 'fav-on' : ''} title={fav ? '取消收藏' : '收藏'} aria-label="收藏">
                  {fav ? '♥' : '♡'}
                </button>
                <button type="button" onClick={() => onMark?.(!played)} className={played ? 'fav-on' : ''} title={played ? '标记为未观看' : '标记为已观看'} aria-label="标记观看状态">
                  {played ? '⚑' : '⚐'}
                </button>
              </div>
              {q.full && <div className="vd-quality-pill">{q.full}</div>}
            </div>
            <div className="vd-right">
              <div className="vh-detail-meta vd-meta-line">
                {item.rating ? <span className="vd-rating">★ {Number(item.rating).toFixed(1)}</span> : null}
                {item.year ? <span>{item.year}</span> : null}
                {genres.length > 0 && <span className="vd-genres">{genres.join(',')}</span>}
              </div>
              <div className="vd-meta-sub">
                {episodes.length > 0 ? `共${Math.max(1, seasons.length)}季` : item.kind === 'episode' ? '单集' : '电影'}
                {` · ${fmtSize(item.size)}`}{q.short ? ` · ${q.short}` : ''}
              </div>
              {overview && (
                <p className="vd-overview" onClick={() => setFullOverview(true)} title="点击展开完整简介">
                  {epTag}{overview.length > 160 ? `${overview.slice(0, 160)}…` : overview}
                </p>
              )}
            </div>
          </div>
        </div>

        <div className="vh-detail-body vd-body">
          {episodes.length > 0 && (
            <section className="vd-ep-section" aria-label="剧集列表">
              <div className="vd-ep-head">
                <div className="vd-season-wrap">
                  <button type="button" className="vd-season-btn" aria-haspopup="menu" aria-expanded={seasonMenuOpen}
                    onClick={() => setSeasonMenuOpen((v) => !v)}>
                    <span>第 {season} 季</span><span className="vd-season-caret">▾</span>
                  </button>
                  <span className="vd-ep-count">共 {seasonEps.length} 集</span>
                  {seasonMenuOpen && <>
                    <div className="vd-menu-catch" onClick={() => setSeasonMenuOpen(false)} />
                    <div className="vd-season-menu" role="menu" aria-label="选择季">
                      {seasons.map((s) => (
                        <button type="button" role="menuitemradio" aria-checked={s === season} key={s}
                          className={s === season ? 'vd-season-opt active' : 'vd-season-opt'}
                          onClick={() => { setSeason(s); setRangeIdx(0); setSeasonMenuOpen(false); epTrackRef.current?.scrollTo({ left: 0 }) }}>
                          <span>第 {s} 季</span>{s === season ? <span className="vd-opt-check">✓</span> : null}
                        </button>
                      ))}
                    </div>
                  </>}
                </div>
                <div className="vd-ep-nav">
                  <button type="button" className="vd-arrow" aria-label="上一屏剧集" title="向左翻" onClick={() => scrollEpTrack(-1)}>‹</button>
                  <button type="button" className="vd-arrow" aria-label="下一屏剧集" title="向右翻" onClick={() => scrollEpTrack(1)}>›</button>
                  <button type="button" className="vd-all-link" onClick={() => setAllEpsOpen(true)}>查看全部</button>
                </div>
              </div>
              <div ref={epTrackRef} className="vd-ep-track">
                {shownEps.map((ep) => renderEpCard(ep, Math.max(0, seasonEps.indexOf(ep))))}
              </div>
              {ranges.length > 1 && (
                <div className="vd-ep-ranges" role="tablist" aria-label="集数分段">
                  {ranges.map((r, i) => (
                    <button type="button" role="tab" aria-selected={i === curRangeIdx} key={r.key}
                      className={i === curRangeIdx ? 'vd-range active' : 'vd-range'}
                      onClick={() => { setRangeIdx(i); epTrackRef.current?.scrollTo({ left: 0, behavior: 'smooth' }) }}>
                      {r.label}
                    </button>
                  ))}
                </div>
              )}
            </section>
          )}

          {variants.length > 1 && <>
            <h3>版本与资源</h3>
            <div className="chips vd-variant-chips">
              {variants.map((v) => (
                <button type="button" className={v.id === item.id ? 'chip active' : 'chip'} key={v.id} onClick={() => onOpen(v)}>{v.name}</button>
              ))}
            </div>
          </>}

          {item.cast && item.cast.length > 0 && <>
            <h3>演职人员</h3>
            <div className="row-scroll vd-cast-row" style={{ padding: 0 }}>
              {item.cast.map((c) => <div className="vh-cast" key={c}>
                <div className="vh-cast-avatar">{c.slice(0, 1)}</div><span>{c}</span>
              </div>)}
            </div>
          </>}
          {related.length > 0 && <>
            <h3>相关影片</h3>
            <div className="row-scroll vd-related-row" style={{ padding: 0 }}>
              {related.map((it) => (
                <button type="button" className="poster-card" key={it.id} onClick={() => onOpen(it)}>
                  <div className="poster-box">
                    <PosterImg it={it} />
                  </div>
                  <div className="poster-title">{it.title}</div>
                </button>
              ))}
            </div>
          </>}
          <details className="vd-file-details">
            <summary>文件信息</summary>
            <div className="vh-file-info"><div>名称：{item.name}</div><div>路径：{item.path}</div><div>大小：{fmtSize(item.size)}</div></div>
          </details>
        </div>
      </div>

      {allEpsOpen && (
        <div className="vd-all-modal" role="dialog" aria-modal="true" aria-label={`${titleText} 剧集列表`}>
          <div className="vd-all-head">
            <button type="button" className="vd-top-btn" onClick={() => setAllEpsOpen(false)} aria-label="返回剧集列表">‹</button>
            <h2>{titleText} 第 {season} 季</h2>
            <button type="button" className="vd-top-btn vd-all-close" onClick={() => setAllEpsOpen(false)} aria-label="关闭">✕</button>
          </div>
          {seasons.length > 1 && (
            <div className="vd-all-seasons">
              {seasons.map((s) => (
                <button type="button" key={s} className={s === season ? 'vd-all-season active' : 'vd-all-season'}
                  onClick={() => setSeason(s)}>第 {s} 季</button>
              ))}
            </div>
          )}
          <div className="vd-all-grid">
            {seasonEps.map((ep, i) => renderEpCard(ep, i, true))}
          </div>
        </div>
      )}
      {fullOverview && <div className="modal" onClick={() => setFullOverview(false)}><div className="modal-card"><h3>剧情简介</h3><p>{item.overview}</p></div></div>}
      {more && <PopupMenu onClose={() => setMore(false)} items={[
        { label: '下载', icon: '↓', onClick: () => note('离线下载请使用 Windows / Android 客户端') },
        { label: '标记为已观看', icon: '⚑', onClick: () => onMark?.(true) },
        { label: '标记为未观看', icon: '⚐', onClick: () => onMark?.(false) },
      ]} />}
    </div>
  )
}

// ---------- 文件源 ----------

type SourceRefreshItem = { status: 'loading' | 'done' | 'error'; text: string; updatedAt: number; progress?: number }

/** 来源名旁的小型环形进度条：连接初期为旋转弧环，拿到媒体库总数后显示真实百分比弧与中心数字 */
function RingProgress({ value }: { value?: number }) {
  const size = 20
  const r = 7
  const c = 2 * Math.PI * r
  const indeterminate = value == null
  const pct = Math.max(0, Math.min(100, value ?? 0))
  const offset = c * (1 - pct / 100)
  return (
    <svg className={`tv-ring-progress${indeterminate ? ' is-indeterminate' : ''}`} width={size} height={size} viewBox="0 0 20 20" aria-hidden="true">
      <circle className="ring-track" cx="10" cy="10" r={r} fill="none" strokeWidth="2.2" />
      <circle className="ring-fill" cx="10" cy="10" r={r} fill="none" strokeWidth="2.2" strokeLinecap="round"
        strokeDasharray={indeterminate ? `${c * 0.68} ${c * 0.32}` : `${c}`}
        strokeDashoffset={indeterminate ? 0 : offset}
        transform="rotate(-90 10 10)" />
      {!indeterminate && (
        <text x="10" y="10.6" textAnchor="middle" dominantBaseline="central" fontSize={pct >= 100 ? '9' : (pct >= 10 ? '7.5' : '8.5')} fontWeight="700" className="ring-num">
          {pct >= 100 ? '✓' : Math.round(pct)}
        </text>
      )}
    </svg>
  )
}

function SourcesPage(props: {
  sources: FileSource[]; items: LibraryItem[]; onAdd: () => void
  refreshMap?: Record<string, SourceRefreshItem>
  onRescan: (s: FileSource) => void; onRename: (s: FileSource) => void
  onToggle: (s: FileSource) => void; onToggleSync: (s: FileSource) => void; onDelete: (s: FileSource) => void
}) {
  const { sources, items, refreshMap = {}, onAdd, onRescan, onRename, onToggle, onToggleSync, onDelete } = props
  const [rowMenu, setRowMenu] = useState<FileSource | null>(null)
  const rows = sources.flatMap((s) => {
    const folders = s.folders.length ? s.folders : ['/']
    return folders.map((f) => ({ s, folder: f, name: f === '/' ? s.name : (f.split('/').filter(Boolean).pop() || s.name) }))
  })
  const opts: MenuItem[] = rowMenu ? [
    { label: '重新扫描文件', icon: '↻', onClick: () => onRescan(rowMenu) },
    { label: '重命名', icon: '✎', onClick: () => onRename(rowMenu) },
    { label: rowMenu.enabled ? '禁用' : '启用', icon: '◉', onClick: () => onToggle(rowMenu) },
    { label: `云端同步：${rowMenu.sync_enabled ? '开' : '关'}`, icon: '☁', onClick: () => onToggleSync(rowMenu) },
    { label: '删除文件源', icon: '🗑', danger: true, onClick: () => {
      if (confirm(`删除「${rowMenu.name}」及相关影片？`)) onDelete(rowMenu)
    } },
  ] : []
  return (
    <div className="page sources-page">
      <div className="d-page-head">
        <div className="d-page-titles">
          <h1>文件源</h1>
          <p>添加网盘、WebDAV、AList 或 NAS 文件夹，自动扫描并整理成首页海报墙。</p>
        </div>
        <div className="d-page-actions">
          <button className="d-btn primary" onClick={onAdd}>＋ 添加存储</button>
        </div>
      </div>
      {!sources.length ? (
        <div className="empty-hero small"><div className="empty-logo">▣</div><h2>文件源为空</h2>
          <p>立即添加文件源，开始整理你的影片</p><button className="primary" onClick={onAdd}>添加存储</button></div>
      ) : (
        <>
          <div className="vh-group-title">文件夹</div>
          <div className="vh-group">
            {rows.map(({ s, folder, name }, i) => {
              const count = items.filter((x) => x.sourceId === s.id).length
              const st = refreshMap[`source:${s.id}`]
              return (
                <button className={`vh-row-item${st ? ` is-refresh-${st.status}` : ''}`} key={`${s.id}-${folder}-${i}`}
                  onContextMenu={(e) => { e.preventDefault(); setRowMenu(s) }}
                  onClick={() => { if (st?.status !== 'loading') onRescan(s) }}>
                  <BrandLogo brand={s.kind === 'cloud' ? String(s.config?.provider || 'other') : s.kind} className="vh-icon" />
                  <span style={{ flex: 1 }}>{name}<span className="sub">{s.name} · {count} 部影片</span></span>
                  {st ? (
                    <span className={`fs-status-text st-${st.status}`}>
                      {st.status === 'loading' && <i className="inline-spinner" aria-hidden="true" />}{st.text}
                    </span>
                  ) : null}
                  <span className="chev" onClick={(e) => { e.stopPropagation(); setRowMenu(s) }}>···</span>
                </button>
              )
            })}
          </div>
          <div className="form-actions d-bottom-add"><button className="primary" onClick={onAdd}>＋ 添加存储</button></div>
          <div className="hint">点击文件夹可重新扫描；右侧「···」或长按可重命名、禁用、同步、删除。</div>
        </>
      )}
      {rowMenu && <PopupMenu items={opts} onClose={() => setRowMenu(null)} />}
    </div>
  )
}

// ---------- 设置 ----------

function SettingsPage(props: {
  cfg: ClientConfig; user: AuthUser | null
  update: (mutate: (d: ClientConfig) => void, keys: string[]) => void
  notify: (s: string) => void; logout: () => void; onLogin: () => void; excluded: string[]
  onToggleServer: (id: string) => void; onReset: () => void
  onPull: () => void; onPushAll: () => void; onRescanAll: () => void; onRefreshServers: () => void
}) {
  const { cfg, user, update, notify, logout, onLogin, excluded, onToggleServer, onReset, onPull, onPushAll, onRescanAll, onRefreshServers } = props
  const p = cfg.preferences
  const [serverInput, setServerInput] = useState(() => currentServerDisplay())
  const [serverNote, setServerNote] = useState('')
  const [testing, setTesting] = useState(false)
  const [subPage, setSubPage] = useState<string | null>(null)
  const [advOpen, setAdvOpen] = useState(() => window.innerWidth >= 900)
  const [updating, setUpdating] = useState(false)
  const [updateNote, setUpdateNote] = useState('')
  const [desktopUpdate, setDesktopUpdate] = useState<DesktopUpdate | null>(null)
  const [installing, setInstalling] = useState(false)
  const [installProgress, setInstallProgress] = useState('')
  const [tmdbInput, setTmdbInput] = useState(() => p.tmdbApiKey || '')
  const tmdbTimer = useRef<number | null>(null)
  useEffect(() => { setTmdbInput(p.tmdbApiKey || '') }, [p.tmdbApiKey])
  useEffect(() => () => { if (tmdbTimer.current !== null) window.clearTimeout(tmdbTimer.current) }, [])
  const onTmdbChange = (val: string) => {
    setTmdbInput(val)
    if (tmdbTimer.current !== null) window.clearTimeout(tmdbTimer.current)
    tmdbTimer.current = window.setTimeout(() => {
      tmdbTimer.current = null
      update((d) => { d.preferences.tmdbApiKey = val.trim() }, ['preferences'])
    }, 500)
  }
  const say = (s: string) => () => notify(s)
  const shareApp = () => {
    const url = location.origin
    if (navigator.clipboard?.writeText) {
      void navigator.clipboard.writeText(url).then(() => notify(`已复制访问地址：${url}`)).catch(() => notify(`分享地址：${url}`))
    } else {
      notify(`分享地址：${url}`)
    }
  }
  const nowLabel = APP_VERSION === 'dev' ? '开发版' : APP_VERSION
  const checkUpdate = async () => {
    setUpdating(true); setUpdateNote('')
    try {
      if (isNative) {
        // Windows：走 Tauri updater（latest.json + minisign）；未配置签名 / 开发版时返回 null
        const u = await checkDesktopUpdate()
        setDesktopUpdate(u)
        if (u) {
          const note = u.notes ? `：${u.notes.replace(/\s+/g, ' ').slice(0, 120)}` : ''
          setUpdateNote(`发现新版本 v${u.version}（当前 ${u.currentVersion}）${note}`)
          notify(`发现新版本 v${u.version}`)
        } else {
          setUpdateNote(APP_VERSION === 'dev' || APP_VERSION === '0.1.0'
            ? '开发版不检查更新；正式安装包会自动检查并可一键更新'
            : `已是最新（当前 ${nowLabel}）`)
        }
      } else {
        const r = await fetchUpdateManifest()
        if (isNewerVersion(APP_VERSION, r.tag)) {
          const note = r.notes ? `：${r.notes.replace(/\s+/g, ' ').slice(0, 100)}` : ''
          setUpdateNote(`发现新版本 ${r.tag}（当前 ${nowLabel}）${note}。Web 端请刷新页面；Docker 部署请先在宿主机更新服务端镜像。`)
          notify(`发现新版本 ${r.tag}`)
        } else {
          setUpdateNote(`已是最新：${r.tag}（当前 ${nowLabel}）`)
        }
      }
    } catch (e) {
      setDesktopUpdate(null)
      setUpdateNote(String(e).replace(/^Error:/, '').trim())
    }
    setUpdating(false)
  }
  const doInstallDesktopUpdate = async () => {
    if (!desktopUpdate || installing) return
    setInstalling(true); setInstallProgress('准备下载更新包…'); setUpdateNote('')
    try {
      await installDesktopUpdate((p) => {
        if (p.phase === 'downloading') setInstallProgress(p.total > 0 ? `正在下载 ${p.percent}%` : '正在下载更新包…')
        else if (p.phase === 'installing' || p.phase === 'finished') setInstallProgress('正在安装更新，应用将自动重启…')
      })
      setInstallProgress('正在安装更新，应用将自动重启…')
    } catch (e) {
      setInstalling(false); setInstallProgress('')
      setUpdateNote(String(e).replace(/^Error:/, '').trim())
    }
  }
  const doTestServer = async () => {
    setTesting(true); setServerNote('')
    const r = await testServer(serverInput)
    if (r.ok) { saveServerUrl(r.url); setServerInput(r.url) }
    setServerNote((r.ok ? '✓ ' : '✕ ') + r.detail + ' · ' + r.url)
    setTesting(false)
  }
  const row = (label: string, icon: string, onClick?: () => void, tail = '›') => (
    <button className="vh-row-item" key={label} onClick={onClick || (() => setSubPage(label))}>
      <span className="vh-icon" style={{ background: '#3a3a3c' }}>{icon}</span><span>{label}</span><span className="chev">{tail}</span>
    </button>
  )
  return (
    <div className="page settings-page">
      <div className="d-page-head">
        <div className="d-page-titles">
          <h1>设置</h1>
          <p>账号与跨设备同步、播放与外观偏好，以及媒体库和缓存管理。</p>
        </div>
      </div>
      <div className="settings-grid">
        <div className="settings-col">
      <button type="button" className="vh-pro" style={{ width: '100%', textAlign: 'left', border: 'none' }}
        onClick={() => { document.querySelector('.vh-about')?.scrollIntoView({ behavior: 'smooth', block: 'center' }) }}>
        <h2>VidRidge <span className="pro-tag">Pro</span></h2><small>当前 {nowLabel} ›</small>
      </button>
      {isNative && <>
        <div className="vh-toggle-row" style={{ marginBottom: 8 }}>
          <span>2.0 播放核心（mpv 硬解）</span>
          <button type="button" role="switch" aria-checked={p.playerEngine !== 'html5'}
            className={`vh-switch ${p.playerEngine !== 'html5' ? 'on' : ''}`}
            onClick={() => {
              const next = p.playerEngine === 'html5' ? 'auto' : 'html5'
              update((d) => { d.preferences.playerEngine = next }, ['preferences'])
              notify(next === 'auto' ? '已启用 2.0 播放核心（mpv 硬解）' : '已切换为 HTML5 浏览器播放内核')
            }} />
        </div>
        <div className="hint" style={{ margin: '0 4px 18px' }}>更强的解码能力，支持 MKV、HEVC、杜比视界等原生硬解</div>
      </>}

      <div className="vh-group">
        {row('通用', '⚙')}{row('资源', '▤')}{row('下载', '↓')}{row('同步', '↻')}
      </div>
      <div className="vh-group">
        {row('播放', '▶')}{row('播放器界面', '▣')}{row('截图和录屏', '▧')}{row('字幕和音轨', '☰')}
      </div>
      <div className="vh-group">
        {row('隐私与安全', '◉')}{row('更多VidRidge产品', '···')}{row('使用教程', '▤', say('教程：添加存储 → 选文件夹 → 自动入库 → 首页海报墙'))}
        {row('分享给朋友', '↥', shareApp)}{row('检查更新', '↑', () => { void checkUpdate() }, updating ? '…' : '›')}
        {row('未成年人模式', '❀')}{row('关于', 'ⓘ', () => { document.querySelector('.vh-about')?.scrollIntoView({ behavior: 'smooth', block: 'center' }) })}
        <button className="vh-row-item" onClick={user
          ? () => { logout(); notify('已退出登录，配置仅保留在本机') }
          : onLogin}>
          <span className="vh-icon" style={{ background: '#3a3a3c' }}>⏻</span>
          <span>{user ? '退出登录' : '登录 / 注册（可选，用于跨设备同步）'}</span><span className="chev">›</span>
        </button>
      </div>

        </div>
        <div className="settings-col">
      <div className="block vh-about">
        <h3>关于与更新</h3>
        <div className="setting-line"><span>当前版本</span><code>{APP_VERSION === 'dev' ? '开发版' : APP_VERSION}</code></div>
        <div className="setting-line"><span>更新方式</span><span>{isNative ? '应用内下载、验签并安装（启动后自动检查）' : '网页版发布新版本后自动提示刷新'}</span></div>
        <div className="form-actions">
          <button onClick={checkUpdate} disabled={updating || installing}>{updating ? '检查中…' : '检查更新'}</button>
          {desktopUpdate && <button className="primary" onClick={() => void doInstallDesktopUpdate()} disabled={installing}>{installing ? '更新中…' : `立即更新 v${desktopUpdate.version}`}</button>}
          <button onClick={() => void openExternal(RELEASES_URL)}>打开发布页</button>
        </div>
        {installProgress && <div className="form-note">{installProgress}</div>}
        {updateNote && <div className="form-note">{updateNote}</div>}
      </div>

      <details className="help-panel" open={advOpen} onToggle={(e) => setAdvOpen((e.currentTarget as HTMLDetailsElement).open)}>
        <summary>高级设置（本机配置 / 外观 / 同步开关）</summary>
        <div className="block" style={{ marginTop: 12 }}>
          <h3>账号与同步</h3>
          <div className="setting-line"><span>{user ? '已登录：跨设备同步已启用' : '未登录：仅本机使用'}</span><span className="pill">{user ? '已启用' : '仅本机'}</span></div>
          <div className="setting-line"><span>设备 ID</span><code>{deviceId()}</code></div>
          <div className="form-actions">
            {user ? <button onClick={onPull}>立即同步</button> : <button onClick={onLogin}>登录 / 注册</button>}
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
        </div>
        <div className="block"><h3>影片识别</h3>
          <label className="setting-line">TMDB API Key<input type="password" value={tmdbInput}
            onChange={(e) => onTmdbChange(e.target.value)} placeholder="留空则只按文件名整理" /></label>
        </div>
        <div className="block"><h3>外观与播放</h3>
          <label className="setting-line">主题<select value={p.theme} onChange={(e) => update((d) => { d.preferences.theme = e.target.value as typeof d.preferences.theme }, ['preferences'])}>
            <option value="dark">深色</option><option value="light">浅色</option><option value="auto">跟随系统</option></select></label>
          <label className="setting-line">默认倍速<select value={p.rate} onChange={(e) => update((d) => { d.preferences.rate = Number(e.target.value) }, ['preferences'])}>
            {[0.75, 1, 1.25, 1.5, 2].map((r) => <option key={r} value={r}>{r}x</option>)}</select></label>
          <label className="switch-line"><span>左右镜像布局（导航靠右、标题右下）</span><input type="checkbox" checked={!!p.mirrorLayout}
            onChange={(e) => update((d) => { d.preferences.mirrorLayout = e.target.checked }, ['preferences'])} /></label>
          <label className="switch-line"><span>自动跳过片头片尾</span><input type="checkbox" checked={p.autoSkipIntro}
            onChange={(e) => update((d) => { d.preferences.autoSkipIntro = e.target.checked }, ['preferences'])} /></label>
          <label className="setting-line">播放内核（Windows）<select value={p.playerEngine === 'html5' ? 'html5' : 'auto'}
            onChange={(e) => update((d) => { d.preferences.playerEngine = e.target.value === 'html5' ? 'html5' : 'auto' }, ['preferences'])}>
            <option value="auto">自动（优先 mpv 原生硬解）</option>
            <option value="html5">HTML5 浏览器内核</option>
          </select></label>
        </div>
        <div className="block"><h3>编辑媒体库（显示 / 隐藏 / 排序）</h3>
          {[...p.sections].sort((a, b) => a.order - b.order).map((s, i, arr) => (
            <div className="setting-line" key={s.id}><span>{s.label}</span><div className="inline-actions">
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
            </div></div>
          ))}
        </div>
        <div className="block"><h3>云端同步开关</h3>
          {cfg.file_sources.map((s) => <label className="switch-line" key={s.id}><span>文件源 · {s.name}</span>
            <input type="checkbox" checked={s.sync_enabled} onChange={() => update((d) => { const x = d.file_sources.find((y) => y.id === s.id); if (x) x.sync_enabled = !x.sync_enabled }, ['file_sources'])} /></label>)}
          {cfg.media_servers.map((s) => <label className="switch-line" key={s.id}><span>影视服务器 · {serverDisplayName(s)}</span>
            <input type="checkbox" checked={s.sync_enabled} onChange={() => update((d) => { const x = d.media_servers.find((y) => y.id === s.id); if (x) x.sync_enabled = !x.sync_enabled }, ['media_servers'])} /></label>)}
          {cfg.media_servers.map((s) => <label className="switch-line" key={'agg-' + s.id}><span>聚合搜索包含 · {serverDisplayName(s)}</span>
            <input type="checkbox" checked={!excluded.includes(s.id)} onChange={() => onToggleServer(s.id)} /></label>)}
          {!cfg.file_sources.length && !cfg.media_servers.length && <div className="hint">还没有可配置的来源</div>}
        </div>
        <div className="block"><h3>高级</h3>
          <div className="hint">服务端只负责认证与跨设备配置同步；媒体连接均由客户端直连。{CORS_NOTE}</div>
          <div className="form-actions"><button className="danger" onClick={() => { if (confirm('清空本机配置？')) onReset() }}>清空本机配置</button></div>
        </div>
      </details>
        </div>
      </div>
      {subPage && <SettingsSubPage name={subPage} onClose={() => setSubPage(null)} cfg={cfg}
        update={update} notify={notify} onPull={onPull} onPushAll={onPushAll} onRescanAll={onRescanAll} onRefreshServers={onRefreshServers} />}
    </div>
  )
}

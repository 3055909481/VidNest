import { useCallback, useEffect, useMemo, useRef, useState, type CSSProperties, type FormEvent, type TouchEvent as RTouchEvent } from 'react'
import {
  api, apiOrigin, currentServerDisplay, deviceId, getTokens, hasToken, saveServerUrl, saveTokens, testServer,
} from './api'
import {
  loadConfig, saveConfig, pullConfig, pushConfig, emptyConfig, clearLocalCache, storageStats,
  type ClientConfig, type FileSource, type LibraryItem, type MediaServer,
} from './config'
import {
  listVideos, playUrl, serverBase, serverLogin, serverPlayUrl, serverTest, setDiagSink,
  fetchServerSubtitle, CORS_NOTE,
} from './connectors'
import { enqueueDownload } from './downloads'
import { gestureModeFor, seekDeltaFor, volumeForDrag, brightnessForDrag } from './gesture'
import { makeItem, parseName, tmdbSearch } from './scraper'
import { importServerLibrary, isServerItem, serverIdOf } from './serverLibrary'
import { appendDiag, clearDiag, formatDiag, readDiag, syncIsFresh, writeSyncMeta, type DiagEntry } from './serverProbe'
import { SERVER_SPECS, parseServerAddress, serverDisplayName, serverSpecOf } from './storageCatalog'
import AddStorageWizard from './AddStorageWizard'
import Login from './Login'
import SettingsSubPage from './SettingsSubPage'
import DiscoverPage from './DiscoverPage'
import { matchShortcut, shortcutGroups, type ShortcutAction } from './shortcuts'
import { activeDanmaku, danmakuDensity, filterDanmaku, parseBlockWords, parseDanmaku, type DanmakuItem } from './danmaku'
import { assToVtt, looksLikeAss } from './ass'
import { APP_VERSION, RELEASES_URL, fetchLatestRelease, isNewerVersion, openExternal } from './update'
import { CUSTOM_ADAPTER_TEMPLATE, validateCustomAdapter } from './customAdapter'
import { convertFileSrc, isNative, nativeInvoke, type NativeEntry } from './native'

type Tab = 'home' | 'discover' | 'sources' | 'servers' | 'settings'
type AuthUser = { id: string; username: string; role: string }
type PlayerState = { url: string; title: string; itemId: string }
type ImportPhase = 'idle' | 'loading' | 'ok' | 'error'
interface ImportState { phase: ImportPhase; step: string; text: string; startedAt?: number }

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

export interface MenuItem {
  label: string; icon?: string; onClick?: () => void; danger?: boolean; checked?: boolean; sep?: boolean; keepOpen?: boolean
}

/** iOS 风格深色弹出菜单（对齐 VidHub 的「···」与长按菜单） */
function PopupMenu(props: { items: MenuItem[]; side?: 'left' | 'right' | 'center'; onClose: () => void }) {
  const { items, side = 'right', onClose } = props
  return (
    <div className="vh-menu-mask" onClick={onClose}>
      <div className={`vh-menu ${side === 'right' ? '' : side}`} onClick={(e) => e.stopPropagation()}>
        {items.map((it, i) => it.sep
          ? <div className="vh-menu-sep" key={`sep-${i}`} />
          : <button className={it.danger ? 'vh-menu-item danger' : 'vh-menu-item'} key={it.label + i}
              onClick={() => { it.onClick?.(); if (!it.keepOpen) onClose() }}>
              <span>{it.label}</span>
              <span className="mi">{it.checked ? '✓' : it.icon || ''}</span>
            </button>)}
      </div>
    </div>
  )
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
  const [menu, setMenu] = useState<'account' | 'more' | 'serverTypes' | 'sources' | 'servers' | null>(null)
  const [addSignal, setAddSignal] = useState(0)
  const [addKind, setAddKind] = useState<MediaServer['kind']>('emby')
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
  const importing = useRef(false)
  const cfgRef = useRef(cfg)
  const [serverError, setServerError] = useState('')
  const [importState, setImportState] = useState<ImportState>({ phase: 'idle', step: '', text: '' })
  const [diag, setDiag] = useState<DiagEntry[]>(() => readDiag())
  const [sidebarCollapsed, setSidebarCollapsed] = useState(() => {
    try { return localStorage.getItem('vidnest-sidebar-collapsed') === '1' } catch { return false }
  })

  const notify = useCallback((msg: string) => {
    setToast(msg)
    if (toastTimer.current !== null) clearTimeout(toastTimer.current)
    toastTimer.current = window.setTimeout(() => setToast(''), 3500)
  }, [])

  const update = useCallback((mutate: (draft: ClientConfig) => void, keys: string[]) => {
    // 内存态是唯一事实来源：localStorage 配额满/写失败时界面依然完整可用
    const next: ClientConfig = JSON.parse(JSON.stringify(cfgRef.current)) as ClientConfig
    mutate(next)
    cfgRef.current = next
    setCfg(next)
    const saved = saveConfig(next)
    if (!saved.ok) notify('本地存储空间不足，配置仅保留在本次会话中；可在设置里清理缓存')
    for (const k of keys) void pushConfig(k, next)
  }, [notify])

  useEffect(() => { cfgRef.current = cfg }, [cfg])

  useEffect(() => {
    document.documentElement.dataset.sidebar = sidebarCollapsed ? 'collapsed' : 'expanded'
    try { localStorage.setItem('vidnest-sidebar-collapsed', sidebarCollapsed ? '1' : '0') } catch { /* 忽略 */ }
  }, [sidebarCollapsed])

  /** 云端/落盘降级后的配置不能覆盖内存里已导入的完整媒体库 */
  const applyRemote = useCallback((remote: ClientConfig) => {
    const byId = new Map<string, LibraryItem>()
    for (const x of cfgRef.current.library_index) byId.set(x.id, x)
    for (const x of remote.library_index) byId.set(x.id, x)
    const merged: ClientConfig = { ...remote, library_index: [...byId.values()] }
    cfgRef.current = merged
    setCfg(merged)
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

  // 资源页「重新扫描文件」：对齐 VidHub 的 Rescan Files
  const rescanAll = async () => {
    notify('正在重新扫描全部文件源…')
    let total = 0
    for (const s of cfg.file_sources) {
      try {
        const videos = await listVideos(s, s.folders)
        const fresh = await scrapeFiles(cfg, s, videos)
        update((d) => { d.library_index = [...d.library_index.filter((x) => x.sourceId !== s.id), ...fresh] }, ['library_index'])
        total += fresh.length
      } catch { /* 单个源失败不影响其它源 */ }
    }
    notify(`扫描完成，媒体库共 ${total} 部影片`)
  }

  // 服务器媒体库导入：并行读板块、每批立即上屏；有缓存时启动直接展示，过期才后台静默刷新
  const refreshServer = async (ms: MediaServer, opts: { force?: boolean; silent?: boolean } = {}) => {
    if (importing.current) {
      if (!opts.force) { if (!opts.silent) notify('正在读取中，请稍候…'); return }
    }
    importing.current = true
    const silent = !!opts.silent
    let received = 0
    if (!silent) {
      setImportState({ phase: 'loading', step: '准备连接', text: '', startedAt: Date.now() })
      setServerError('')
      setDiag(appendDiag([{ at: Date.now(), level: 'info', step: '开始读取', detail: `${serverDisplayName(ms)}（${ms.scheme}://${ms.host}:${ms.port}${ms.path || ''}）` }]))
    }
    const mergeBatch = (items: LibraryItem[]) => {
      update((d) => {
        const byId = new Map(d.library_index.map((i) => [i.id, i]))
        for (const it of items) byId.set(it.id, it)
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
            }
          }, ['media_servers'])
          if (info.fixed) setDiag(appendDiag([{ at: Date.now(), level: 'ok', step: '地址修正', detail: info.base }]))
        },
        onBatch: (b) => {
          if (!b.items.length) return
          received += b.items.length
          mergeBatch(b.items)
          if (!silent) setImportState((p) => ({ ...p, phase: 'loading', step: `已显示 ${received} 部 · ${b.folder}` }))
        },
      })
      writeSyncMeta(ms.id, { at: Date.now(), count: r.items.length, base: r.base })
      void pushConfig('library_index', cfgRef.current)
      const proto = r.protocolInfo ? `；已识别 ${r.protocolInfo}` : ''
      const text = r.items.length
        ? `已从 ${r.folders} 个媒体库导入 ${r.items.length} 部影片${proto}${r.fixed ? `；地址已自动修正为 ${r.base}` : ''}${r.errors.length ? `（${r.errors.length} 个媒体库读取失败）` : ''}`
        : `服务器返回 ${r.folders} 个媒体库、0 个可导入条目${proto}；请检查账号权限，或到「影视服务器」页编辑配置`
      if (!silent) {
        setImportState({ phase: r.items.length ? 'ok' : 'error', step: '完成', text })
        setServerError(r.items.length ? '' : text)
        notify(r.items.length ? `已导入 ${r.items.length} 部影片${r.protocolInfo ? `（${r.protocolInfo}）` : ''}` : '未读取到影片，首页已显示诊断信息')
        switchTab('home')
      } else if (r.items.length && received) {
        notify(`后台已更新 ${received} 部影片`)
      }
      setDiag(appendDiag([{ at: Date.now(), level: r.items.length ? 'ok' : 'error', step: silent ? '后台刷新' : '导入结果', detail: text }]))
    } catch (e) {
      const text = String(e)
      if (!silent) {
        setServerError(text)
        setImportState({ phase: 'error', step: '失败', text })
        notify(`读取失败：${text.slice(0, 120)}`)
      }
      setDiag(appendDiag([{ at: Date.now(), level: 'error', step: silent ? '后台刷新失败' : '导入失败', detail: text }]))
    } finally {
      importing.current = false
    }
  }

  // 启动时：无缓存立即读取；有新鲜缓存直接用；缓存过期只做后台静默刷新，不阻塞界面
  useEffect(() => {
    if (importState.phase === 'loading') return
    for (const ms of cfg.media_servers) {
      if (ms.enabled === false || autoImported.current.has(ms.id)) continue
      autoImported.current.add(ms.id)
      const cached = cfg.library_index.some((i) => i.sourceId === `server:${ms.id}`)
      if (!cached) void refreshServer(ms)
      else if (!syncIsFresh(ms.id)) void refreshServer(ms, { silent: true })
      break
    }
  }, [cfg.media_servers, cfg.library_index])

  const activeLibrary = cfg.media_servers.find((m) => m.enabled !== false)
  const activeName = activeLibrary ? serverDisplayName(activeLibrary) : '我的媒体库'

  const selectServer = (ms: MediaServer) => {
    update((d) => { d.media_servers.forEach((m) => { m.enabled = m.id === ms.id }) }, ['media_servers'])
    switchTab('home')
    void refreshServer(ms)
  }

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

  const switchTab = (t: Tab) => {
    setTab(t); setSection(null); setSearchOpen(false)
    try { window.history.replaceState(null, '', t === 'home' ? location.pathname + location.search : '#' + t) } catch { /* 忽略 */ }
  }
  // 复刻 VidHub 的「···」/长按菜单，菜单项映射到真实动作
  const menuItems = (): MenuItem[] => {
    const say = (s: string) => () => notify(s)
    const pulled = () => { void pullConfig().then(applyRemote); notify('已获取云端数据') }
    switch (menu) {
      case 'account':
        return [
          { label: '刷新首页', icon: '↻', onClick: pulled },
          { label: '媒体管理', icon: '☰', onClick: () => switchTab('settings') },
          { label: '文件源', icon: '▣', onClick: () => switchTab('sources') },
          { label: '', sep: true },
          ...cfg.media_servers.map((s) => ({
            label: serverDisplayName(s), checked: s.enabled !== false,
            onClick: () => selectServer(s),
          })),
          { label: '我的媒体库', checked: !cfg.media_servers.some((m) => m.enabled !== false),
            onClick: () => { update((d) => { d.media_servers.forEach((m) => { m.enabled = true }) }, ['media_servers']); switchTab('home') } },
        ]
      case 'more':
        return [
          { label: '首页', checked: true, onClick: () => switchTab('home') },
          { label: '收藏', icon: '☆', onClick: say('收藏：在影片详情页点「☆ 收藏」') },
          { label: '获取云端数据', icon: '☁', onClick: pulled },
          { label: '添加/修改文件源', icon: '＋', onClick: () => setWizard(true) },
          { label: '添加影视服务器', icon: '›', onClick: () => setMenu('serverTypes'), keepOpen: true },
        ]
      case 'serverTypes':
        return ([
          ['emby', 'Emby'], ['jellyfin', 'Jellyfin'], ['plex', 'Plex'],
          ['fnos', '飞牛私有云'], ['zspace', '极空间影视'], ['ugnas', '绿联云影视'], ['other', 'KinoFlow'],
        ] as [MediaServer['kind'], string][]).map(([k, label]) => ({
          label, onClick: () => {
            setAddKind(k); setAddSignal((n) => n + 1)
            switchTab('servers')
          },
        }))
      case 'sources':
        return [
          { label: '获取云端文件源', icon: '☁', onClick: pulled },
          { label: '添加/修改文件源', icon: '＋', onClick: () => setWizard(true) },
          { label: '打开视频链接', icon: '＋', onClick: () => { setLinkInput(''); setLinkOpen(true) } },
          { label: '打开本地视频', icon: '▤', onClick: () => { setLocalErr(''); setLocalOpen(true) } },
          { label: '编辑', icon: '✎', onClick: () => { switchTab('sources'); notify('长按/右键文件源卡片可重命名、禁用、删除') } },
          { label: '', sep: true },
          { label: '排序', icon: '☰' },
          { label: '添加日期', checked: true },
          { label: '修改日期', onClick: say('暂支持按添加日期排序') },
          { label: '名称', onClick: () => {
            update((d) => { d.file_sources.sort((a, b) => a.name.localeCompare(b.name)) }, ['file_sources'])
            notify('已按名称排序')
          } },
          { label: '类型', onClick: () => {
            update((d) => { d.file_sources.sort((a, b) => a.kind.localeCompare(b.kind)) }, ['file_sources'])
            notify('已按类型排序')
          } },
          { label: '状态', onClick: () => {
            update((d) => { d.file_sources.sort((a, b) => Number(b.enabled) - Number(a.enabled)) }, ['file_sources'])
          } },
          { label: '', sep: true },
          { label: '图标', icon: '▦' },
          { label: '列表', checked: true, icon: '☰' },
        ]
      case 'servers':
        return [
          { label: '编辑', icon: '✎', onClick: say('在服务器卡片上点「编辑配置」') },
          { label: '排序', icon: '☰', onClick: () => {
            update((d) => { d.media_servers.sort((a, b) => a.name.localeCompare(b.name)) }, ['media_servers'])
          } },
          { label: '获取云端影视服务器', icon: '☁', onClick: pulled },
          { label: '刷新详情数据', icon: '↻', onClick: () => { cfg.media_servers.forEach((ms) => void refreshServer(ms)) } },
          { label: '显示 - 简洁', icon: '▤', onClick: say('当前为简洁网格显示') },
          { label: '隐藏观看时间', icon: '◷', onClick: say('观看时间显示设置暂未开放') },
          { label: '隐藏隐私服务器', icon: '◉', onClick: say('隐私服务器标记在卡片菜单中设置') },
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
        else if (linkOpen) setLinkOpen(false)
        else if (loginOpen) setLoginOpen(false)
        else if (detail) setDetail(null)
        else if (menu) setMenu(null)
        else if (section) setSection(null)
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [player, searchOpen, linkOpen, loginOpen, detail, menu, section])


  return (
    <div className="app-shell">
      {hero && <div className="ambient" style={{ backgroundImage: `url(${posterOf(hero)})` }} />}
      <header className="topbar">
        {tab === 'home' ? (
          <>
            <button className="vh-account" onClick={() => setMenu('account')}>
              <span className="vh-avatar lib">{activeLibrary
                ? (activeLibrary.kind === 'plex' ? 'P' : activeLibrary.kind === 'jellyfin' ? 'J' : '▶')
                : '▣'}</span>
              <span>{activeName}</span>
            </button>
            <button className="vh-desktop-search" onClick={() => setSearchOpen(true)}>⌕ 搜索</button>
            <span className="vh-spacer" />
            <button className="vh-circle" onClick={() => setSearchOpen(true)} aria-label="搜索"><svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4"/></svg></button>
            <button className="vh-circle" onClick={() => setMenu('more')}>···</button>
          </>
        ) : tab === 'discover' ? (
          <>
            <span className="vh-logo">V</span>
            <span className="vh-title">发现</span>
            <span className="vh-spacer" />
            <button className="vh-circle" onClick={() => setSearchOpen(true)} aria-label="搜索">⌕</button>
          </>
        ) : tab === 'sources' ? (
          <>
            <button className="vh-top-link" onClick={() => notify('使用教程：文件源 → 添加/修改文件源 → 添加存储')}>使用教程</button>
            <span className="vh-title">文件源</span>
            <span className="vh-spacer" />
            <button className="vh-circle" onClick={() => setMenu('sources')}>···</button>
          </>
        ) : tab === 'servers' ? (
          <>
            <button className="vh-top-btn" onClick={() => setMenu('serverTypes')}>＋</button>
            <span className="vh-title">影视服务器</span>
            <span className="vh-spacer" />
            <button className="vh-circle" onClick={() => setMenu('servers')}>···</button>
          </>
        ) : (
          <>
            <span className="vh-logo">V</span>
            <span className="vh-title">设置</span>
            <span className="vh-spacer" />
            <button className="vh-circle" onClick={() => notify('扫码登录：请用 Windows / Android 客户端扫码')}>▦</button>
          </>
        )}
      </header>
      <nav className="tabbar">
        {([
          ['home', '媒体库', '▶'], ['discover', '发现', '✦'], ['sources', '文件源', '▣'],
          ['servers', '服务器', '⬡'], ['settings', '设置', '⚙'],
        ] as [Tab, string, string][]).map(([id, label, icon]) => (
          <button key={id} className={tab === id ? 'tab active' : 'tab'} onClick={() => switchTab(id)}>
            <span className="tab-icon">{icon}</span><span>{label}</span>
          </button>
        ))}
        <div className="vh-sidebar-servers">
          <div className="vh-side-title">影视库</div>
          {cfg.media_servers.map((ms) => {
            const n = cfg.library_index.filter((i) => i.sourceId === `server:${ms.id}`).length
            return (
              <button key={ms.id} className={`vh-side-server ${ms.enabled !== false ? 'active' : ''}`}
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
      <button className="vh-side-toggle" title={sidebarCollapsed ? '展开侧边栏' : '收起侧边栏'}
        onClick={() => setSidebarCollapsed((v) => !v)}>{sidebarCollapsed ? '›' : '‹'}</button>

      <main className="content">
        {searchOpen ? (
          <SearchPage query={search} onQuery={doSearch} items={items} history={history}
            servers={cfg.media_servers} excluded={excludedServers}
            onToggleServer={(id) => setExcludedServers((p) => p.includes(id) ? p.filter((x) => x !== id) : [...p, id])}
            onOpen={openDetail} onClose={() => setSearchOpen(false)} />
        ) : section ? (
          <SectionGrid label={sections.find((s) => s.id === section)?.label || '全部影片'}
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
            excluded={excludedServers} addSignal={addSignal} addKind={addKind}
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
            onPull={() => { void pullConfig().then(applyRemote); notify('已从云端拉取最新配置') }}
            onPushAll={() => {
              for (const k of ['file_sources', 'media_servers', 'library_index', 'preferences', 'playback']) void pushConfig(k)
              notify('已将本机配置推送到云端')
            }}
            onRescanAll={() => void rescanAll()}
            onReset={() => update((d) => { Object.assign(d, emptyConfig()) }, ['file_sources', 'media_servers', 'library_index', 'preferences'])} />
        )}
      </main>


      {detail && (
        <DetailView item={detail} items={items} playback={playback} onClose={() => setDetail(null)}
          onPlay={() => void startPlay(detail)} onOpen={setDetail}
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
        <PlayerView state={player} rate={cfg.preferences.rate} onClose={() => setPlayer(null)}
          items={items} notify={notify} autoSkipIntro={cfg.preferences.autoSkipIntro}
          onSwitch={(it) => { void startPlay(it); setDetail(null) }}
          onDownload={() => { enqueueDownload({ itemId: player.itemId, title: player.title, url: player.url }); notify('已加入下载队列，可在 设置 → 下载 查看') }}
          onServerSubtitle={async (item, index) => {
            const ms = cfg.media_servers.find((m) => m.id === serverIdOf(item))
            if (!ms) throw new Error('找不到该影片对应的影视服务器')
            if (!ms.token) throw new Error('服务器尚未登录，请先到「影视服务器」页刷新一次')
            return fetchServerSubtitle(ms, ms.token, item.path, index, item.mediaSourceId)
          }}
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
                      setPlayer({ url: convertFileSrc(en.path), title: en.name.replace(/\.[^.]+$/, ''), itemId: en.path })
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
      {menu && <PopupMenu items={menuItems()} side={menu === 'account' ? 'left' : 'right'} onClose={() => setMenu(null)} />}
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
  servers?: MediaServer[]; onRefreshServers?: () => void; serverError?: string
  importState?: ImportState; diag?: DiagEntry[]; onCopyDiag?: () => void; onClearCache?: () => void
}) {
  const { heroes, hero, sections, sectionItems, onSection, onOpen, onPlay, onAdd, heroIndex, setHeroIndex,
    playback, backgroundStyle, servers = [], onRefreshServers, serverError, importState, diag = [], onCopyDiag, onClearCache } = props
  const all = sectionItems('recent')
  const continuing = [...all].filter((i) => playback[i.id]?.positionMs).sort((a, b) =>
    (playback[b.id]?.positionMs || 0) - (playback[a.id]?.positionMs || 0)).slice(0, 8)
  const resume = continuing.length ? continuing : all.slice(0, 4)
  const visible = sections.filter((s) => s.visible)

  const poster = (it: LibraryItem) => (
    <button className="poster-card" key={it.id} onClick={() => onOpen(it)}>
      <div className="poster-box">
        {posterOf(it) ? <img src={posterOf(it)} alt={it.title} loading="lazy" /> : <div className="poster-fallback">{it.title.slice(0, 2)}</div>}
        {it.rating ? <span className="poster-rating">★ {Number(it.rating).toFixed(1)}</span> : null}
      </div>
      <div className="poster-title">{it.title}</div>
      <div className="poster-sub">{it.year || (it.kind === 'episode' ? `S${it.season ?? 1}E${it.episode ?? 1}` : '')}</div>
    </button>
  )

  if (!all.length) {
    return (
      <div className="empty-hero">
        <div className="empty-logo">▶</div>
        <h1>打造你的私人影视库</h1>
        <p>连接 NAS、网盘或影视服务器，自动识别影片并生成海报墙</p>
        <button className="primary" onClick={onAdd}>添加存储</button>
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
      {hero && <section className="vh-hero" onClick={() => onOpen(hero)}>
        <div className="vh-hero-bg" style={{ backgroundImage: `url(${posterOf(hero)})` }} />
        <div className="vh-hero-info">
          <h1 className="vh-hero-title">{hero.title}</h1>
          <div className="vh-hero-meta">
            {hero.rating ? <span>★ {Number(hero.rating).toFixed(1)}</span> : null}
            {hero.year ? <span>{hero.year}</span> : null}
            <span>{hero.kind === 'episode' ? '电视剧' : '电影'}</span>
            {hero.genres?.[0] && <span className="pill">{hero.genres[0]}</span>}
          </div>
          <p className="vh-hero-overview">{hero.overview || '点击海报查看详情与播放。'}</p>
        </div>
        <div className="hero-dots">
          {heroes.map((h, i) => (
            <button key={h.id} className={i === heroIndex % heroes.length ? 'dot active' : 'dot'}
              onClick={() => setHeroIndex(i)} aria-label={`第${i + 1}张`} />
          ))}
        </div>
      </section>}

      {resume.length > 0 && <section className="vh-row">
        <div className="vh-row-head"><h2>继续观看</h2><button className="link" onClick={() => onSection('recent')}>查看全部 ›</button></div>
        <div className="row-scroll">
          {resume.map((it) => {
            const p = playback[it.id]
            const pos = p?.positionMs || 0, dur = p?.durationMs || 0
            const fmt = (ms: number) => `${String(Math.floor(ms / 60000)).padStart(2, '0')}:${String(Math.floor(ms / 1000) % 60).padStart(2, '0')}`
            return (
              <button className="vh-continue" key={it.id} onClick={() => onPlay(it)}>
                <div className="vh-continue-box" style={{ backgroundImage: `url(${posterOf(it)})` }}>
                  <span className="vh-play-badge">▶</span>
                  {pos > 0 && <span className="vh-time">{fmt(pos)} / {fmt(dur)}</span>}
                  <div className="vh-continue-bar"><i style={{ width: `${Math.min(95, dur ? pos / dur * 100 : 0)}%` }} /></div>
                </div>
                <div className="vh-continue-info"><strong>{it.title}</strong><small>{it.year || it.name}</small></div>
              </button>
            )
          })}
        </div>
      </section>}

      <div className="vh-quick-row">
        {([
          ['recent', '最近添加', '✦'], ['movies', '电影', '▶'],
          ['shows', '电视剧', '▤'], ['unwatched', '未观看', '◷'],
          ['animation', '动画', '✿'], ['documentary', '纪录片', '◉'],
        ] as [string, string, string][]).map(([id, label, icon]) => (
          <button className="vh-quick" key={id} onClick={() => onSection(id)}>
            <span className="vh-quick-icon">{icon}</span><span>{label}</span>
          </button>
        ))}
      </div>

      <section className="vh-row">
        <div className="vh-row-head"><h2>我的媒体</h2><button className="link" onClick={() => onSection('recent')}>查看全部 ›</button></div>
        <div className="row-scroll">{all.slice(0, 14).map(poster)}</div>
      </section>

      {visible.map((sec) => {
        const list = sectionItems(sec.id).slice(0, 14)
        if (!list.length || sec.id === 'recent') return null
        return (
          <section className="vh-row" key={sec.id}>
            <div className="vh-row-head"><h2>{sec.label}</h2><button className="link" onClick={() => onSection(sec.id)}>查看全部 ›</button></div>
            <div className="row-scroll">{list.map(poster)}</div>
          </section>
        )
      })}
      <div className="hint" style={{ padding: '10px 16px' }}>{backgroundStyle === 'portrait' ? '竖图优先' : '横图优先'} · 海报与元数据由刮削/影视服务器提供</div>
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
  onMark?: (played: boolean) => void; notify?: (s: string) => void
}) {
  const { item, items, playback, onClose, onPlay, onOpen, onFavorite, onMark, notify } = props
  const [fullOverview, setFullOverview] = useState(false)
  const [more, setMore] = useState(false)
  const episodes = item.showId ? items.filter((i) => i.showId === item.showId).sort((a, b) => (a.season ?? 0) - (b.season ?? 0) || (a.episode ?? 0) - (b.episode ?? 0)) : []
  const seasons = [...new Set(episodes.map((e) => e.season ?? 1))]
  const [season, setSeason] = useState(item.season ?? seasons[0] ?? 1)
  const fav = playback[item.id]?.favorite
  const played = playback[item.id]?.played
  const variants = items.filter((i) => i.title === item.title)
  const related = items.filter((i) => i.id !== item.id && i.kind === item.kind).slice(0, 12)
  const note = (s: string) => notify?.(s)
  return (
    <div className="overlay detail-overlay vh-detail">
      <div className="vh-detail-bg" style={{ backgroundImage: `url(${posterOf(item)})` }} />
      <div className="vh-detail-scroll">
        <div className="vh-detail-hero">
          <div className="vh-detail-top">
            <button onClick={onClose}>‹</button>
            <span className="vh-spacer" />
            <button onClick={() => setMore(true)}>···</button>
          </div>
          <h1>{item.title}</h1>
          <div className="vh-detail-meta">
            {item.rating ? <span>★ {Number(item.rating).toFixed(1)}</span> : null}
            {item.year ? <span>{item.year}</span> : null}
            {(item.genres || []).slice(0, 4).map((g) => <span key={g}>{g}</span>)}
          </div>
          <div className="vh-detail-sub">{fmtSize(item.size)} · {item.name}</div>
          <button className="vh-play-big" onClick={onPlay}>▶ 播放</button>
          <div className="vh-detail-icons">
            <button onClick={onFavorite} title="收藏">{fav ? '♥' : '♡'}</button>
            <button onClick={() => onMark?.(!played)} title="标记观看状态">{played ? '⚑' : '⚐'}</button>
          </div>
        </div>
        <div className="vh-detail-body">
          {item.overview && <div className="vh-overview" onClick={() => setFullOverview(true)}>
            {item.overview.slice(0, 220)}{item.overview.length > 220 ? '… 点击查看完整内容' : ''}
          </div>}
          <div className="vh-scores">
            {item.rating ? <span className="vh-score">TMDB <b>{Number(item.rating).toFixed(1)}</b></span> : null}
            {item.year ? <span className="vh-score">年份 <b>{item.year}</b></span> : null}
            <span className="vh-score">类型 <b>{item.kind === 'episode' ? '电视剧' : '电影'}</b></span>
            <span className="vh-score">大小 <b>{fmtSize(item.size)}</b></span>
          </div>
          <h3>资源</h3>
          <div className="chips">
            <button className="chip active" onClick={onPlay}>{item.name}</button>
            {variants.filter((v) => v.id !== item.id).map((v) => (
              <button className="chip" key={v.id} onClick={() => onOpen(v)}>{v.name}</button>
            ))}
          </div>
          {item.cast && item.cast.length > 0 && <>
            <h3>演职人员</h3>
            <div className="row-scroll" style={{ padding: 0 }}>
              {item.cast.map((c) => <div className="vh-cast" key={c}>
                <div className="vh-cast-avatar">{c.slice(0, 1)}</div><span>{c}</span>
              </div>)}
            </div>
          </>}
          {related.length > 0 && <>
            <h3>相关影片</h3>
            <div className="row-scroll" style={{ padding: 0 }}>
              {related.map((it) => (
                <button className="poster-card" key={it.id} onClick={() => onOpen(it)}>
                  <div className="poster-box">
                    {posterOf(it) ? <img src={posterOf(it)} alt={it.title} loading="lazy" /> : <div className="poster-fallback">{it.title.slice(0, 2)}</div>}
                  </div>
                  <div className="poster-title">{it.title}</div>
                </button>
              ))}
            </div>
          </>}
          <h3>文件信息</h3>
          <div className="vh-file-info"><div>名称：{item.name}</div><div>路径：{item.path}</div><div>大小：{fmtSize(item.size)}</div></div>
          {episodes.length > 1 && <>
            <h3>剧集快速选择</h3>
            <div className="chips">{seasons.map((s) => <button key={s} className={s === season ? 'chip active' : 'chip'} onClick={() => setSeason(s)}>第 {s} 季</button>)}</div>
            <div className="ep-grid">{episodes.filter((e) => (e.season ?? 1) === season).map((e) => (
              <button className={e.id === item.id ? 'ep active' : 'ep'} key={e.id} onClick={() => { onOpen(e); setSeason(e.season ?? 1) }}>
                E{String(e.episode ?? 1).padStart(2, '0')}<span>{e.title}</span>
              </button>
            ))}</div>
          </>}
        </div>
      </div>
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

function SourcesPage(props: {
  sources: FileSource[]; items: LibraryItem[]; onAdd: () => void
  onRescan: (s: FileSource) => void; onRename: (s: FileSource) => void
  onToggle: (s: FileSource) => void; onToggleSync: (s: FileSource) => void; onDelete: (s: FileSource) => void
}) {
  const { sources, items, onAdd, onRescan, onRename, onToggle, onToggleSync, onDelete } = props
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
    <div className="page">
      {!sources.length ? (
        <div className="empty-hero small"><div className="empty-logo">▣</div><h2>文件源为空</h2>
          <p>立即添加文件源，开始整理你的影片</p><button className="primary" onClick={onAdd}>添加存储</button></div>
      ) : (
        <>
          <div className="vh-group-title">文件夹</div>
          <div className="vh-group">
            {rows.map(({ s, folder, name }, i) => {
              const count = items.filter((x) => x.sourceId === s.id).length
              return (
                <button className="vh-row-item" key={`${s.id}-${folder}-${i}`}
                  onContextMenu={(e) => { e.preventDefault(); setRowMenu(s) }}
                  onClick={() => onRescan(s)}>
                  <span className="vh-icon folder">▤</span>
                  <span style={{ flex: 1 }}>{name}<span className="sub">{s.name} · {count} 部影片</span></span>
                  <span className="chev" onClick={(e) => { e.stopPropagation(); setRowMenu(s) }}>···</span>
                </button>
              )
            })}
          </div>
          <div className="form-actions"><button className="primary" onClick={onAdd}>＋ 添加存储</button></div>
          <div className="hint">点击文件夹可重新扫描；右侧「···」或长按可重命名、禁用、同步、删除。</div>
        </>
      )}
      {rowMenu && <PopupMenu items={opts} onClose={() => setRowMenu(null)} />}
    </div>
  )
}

// ---------- 影视服务器（只做添加 / 展示 / 配置 / 选择，影片汇入首页媒体库） ----------

function ServersPage(props: {
  servers: MediaServer[]; items: LibraryItem[]; excluded: string[]
  addSignal: number; addKind: MediaServer['kind']
  onSave: (draft: Omit<MediaServer, 'id' | 'addedAt'>, id?: string) => void
  onRefresh: (ms: MediaServer) => void
  onToggleEnabled: (id: string) => void; onToggleSync: (id: string) => void
  onToggleAggregate: (id: string) => void; onDelete: (id: string) => void; onMoveTop: (id: string) => void
}) {
  const { servers, items, addSignal, addKind, onSave, onRefresh, onToggleEnabled, onToggleSync, onToggleAggregate, onDelete, onMoveTop } = props
  const [formOpen, setFormOpen] = useState(false)
  const [editingId, setEditingId] = useState<string | null>(null)
  const [kind, setKind] = useState<MediaServer['kind']>('emby')
  const [form, setForm] = useState<Record<string, string>>({ port: '8096', scheme: 'http' })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [ok, setOk] = useState('')
  const [cardMenu, setCardMenu] = useState<MediaServer | null>(null)
  const spec = serverSpecOf(kind)

  useEffect(() => {
    if (addSignal > 0) {
      const sp = serverSpecOf(addKind)
      setKind(addKind); setEditingId(null)
      setForm({ port: sp.defaultPort, scheme: sp.defaultScheme })
      setError(''); setOk(''); setFormOpen(true)
    }
  }, [addSignal]) // eslint-disable-line react-hooks/exhaustive-deps

  const draft = (): Omit<MediaServer, 'id' | 'addedAt'> => {
    const parsed = parseServerAddress(form.host)
    return {
      name: (form.name || '').trim() || `${spec.label} · ${parsed?.host || form.host || ''}`,
      kind, host: parsed?.host || (form.host || '').trim().replace(/^https?:\/\//i, '').replace(/:\d+$/, '').replace(/\/+$/, ''),
      port: Number(form.port) || (parsed ? Number(parsed.port) : 0) || Number(spec.defaultPort),
      scheme: (form.scheme === 'https' ? 'https' : 'http'),
      path: form.path || parsed?.path || '', username: form.username || '', password: form.password || '',
      token: form.token || '', auth_mode: form.token ? 'token' : 'password', sync_enabled: form.sync !== 'false',
      ...(kind === 'custom' && form.adapter ? (() => {
        try { return { adapter: JSON.parse(form.adapter) } } catch { return {} }
      })() : {}),
    }
  }

  // 粘贴 https://xxx.li / http://ip:8096/emby 时自动拆协议、端口与反代路径
  const onHostChange = (v: string) => {
    setError(''); setOk('')
    const p = parseServerAddress(v)
    if (p) {
      setForm((f) => ({ ...f, host: p.host, scheme: p.scheme, port: p.port, path: p.path || f.path || '' }))
      setOk(`已识别：${p.scheme}://${p.host}:${p.port}${p.path}`)
    } else setForm((f) => ({ ...f, host: v }))
  }

  const openEdit = (ms: MediaServer) => {
    setEditingId(ms.id); setKind(ms.kind)
    setForm({
      name: serverDisplayName(ms), host: ms.host, port: String(ms.port), scheme: ms.scheme,
      path: ms.path || '', username: ms.username || '', password: ms.password || '',
      token: ms.token || '', sync: ms.sync_enabled === false ? 'false' : 'true',
      adapter: ms.adapter ? JSON.stringify(ms.adapter, null, 2) : '',
    })
    setError(''); setOk(''); setFormOpen(true)
  }

  const submit = (e: FormEvent) => {
    e.preventDefault()
    if (!form.host) { setError('请填写服务器地址'); return }
    if (kind === 'custom') {
      let parsedSpec: unknown
      try { parsedSpec = JSON.parse(form.adapter || '') } catch (err) { setError(`适配器 JSON 解析失败：${String(err)}`); return }
      const bad = validateCustomAdapter(parsedSpec)
      if (bad) { setError(`适配器配置有误：${bad}`); return }
    }
    onSave(draft(), editingId || undefined)
    setFormOpen(false); setError(''); setOk('')
  }

  const test = async () => {
    setBusy(true); setError(''); setOk('')
    try {
      const r = await serverTest({ ...draft(), id: 'test', addedAt: Date.now() })
      setOk(`连接成功：识别到 ${r.folders} 个媒体库 · ${r.protocolInfo}`)
    } catch (e) { setError(`连接失败：${String(e)}`) }
    finally { setBusy(false) }
  }

  const field = (key: string, label: string, placeholder = '', type = 'text') => (
    <label className="vh-field" key={key}>
      <span>{label}</span>
      <input type={type} value={form[key] || ''} placeholder={placeholder} spellCheck={false}
        onChange={(e) => {
          if (key === 'host') onHostChange(e.target.value)
          else { setForm((f) => ({ ...f, [key]: e.target.value })); setError(''); setOk('') }
        }} />
    </label>
  )

  const cardOpts: MenuItem[] = cardMenu ? [
    { label: '移至顶部', icon: '↑', onClick: () => onMoveTop(cardMenu.id) },
    { label: '编辑', icon: '✎', onClick: () => openEdit(cardMenu) },
    { label: '刷新详情数据', icon: '↻', onClick: () => onRefresh(cardMenu) },
    { label: cardMenu.enabled === false ? '在首页显示' : '从首页隐藏', icon: '◉', onClick: () => onToggleEnabled(cardMenu.id) },
    { label: `云端同步：${cardMenu.sync_enabled ? '开' : '关'}`, icon: '☁', onClick: () => onToggleSync(cardMenu.id) },
    { label: '聚合搜索', icon: '⌕', onClick: () => onToggleAggregate(cardMenu.id) },
    { label: '删除', icon: '🗑', danger: true, onClick: () => {
      if (confirm(`删除「${serverDisplayName(cardMenu)}」？`)) onDelete(cardMenu.id)
    } },
  ] : []

  return (
    <div className="page">
      {formOpen ? (
        <form className="vh-form" onSubmit={submit}>
          <div className="page-head">
            <button type="button" className="vh-top-btn" onClick={() => setFormOpen(false)}>‹</button>
            <span className="vh-form-title">{editingId ? '编辑' : '添加'} {spec.label}</span>
            <span className="vh-spacer" />
            <button className="vh-top-btn" type="submit">{editingId ? '保存' : '添加'}</button>
          </div>
          <div className="server-kind-tabs">
            {SERVER_SPECS.map((s) => <button type="button" key={s.kind}
              className={kind === s.kind ? 'chip active' : 'chip'}
              onClick={() => { setKind(s.kind); setForm((f) => ({ ...f, port: s.defaultPort, scheme: s.defaultScheme, adapter: s.kind === 'custom' ? (f.adapter || JSON.stringify(CUSTOM_ADAPTER_TEMPLATE, null, 2)) : f.adapter })) }}>{s.label}</button>)}
          </div>
          {field('name', '名称', '选填(自动获取)')}
          <div className="vh-toggle-row"><span>是否允许云端同步</span>
            <button type="button" className={`vh-switch ${form.sync === 'false' ? '' : 'on'}`}
              onClick={() => setForm((f) => ({ ...f, sync: f.sync === 'false' ? 'true' : 'false' }))} /></div>
          <div className="vh-toggle-row"><span>HTTPS</span>
            <button type="button" className={`vh-switch ${form.scheme === 'https' ? 'on' : ''}`}
              onClick={() => setForm((f) => ({ ...f, scheme: f.scheme === 'https' ? 'http' : 'https' }))} /></div>
          {field('host', '服务器地址', '必填(127.0.0.1/sample)')}
          {field('path', '路径', '选填(/path)')}
          {field('port', '端口号', '8096')}
          {field('username', '用户名', '必填')}
          {field('password', '密码', '选填', 'password')}
          {field('token', 'API 密钥 / X-Plex-Token', '选填，免账号密码登录', 'password')}
          {kind === 'custom' && (
            <label className="vh-field" key="adapter">
              <span>适配器配置（JSON）</span>
              <textarea className="vh-adapter-json" rows={14} value={form.adapter || ''} spellCheck={false}
                placeholder="点击上方「自定义适配器」可载入示例模板"
                onChange={(e) => { setForm((f) => ({ ...f, adapter: e.target.value })); setError(''); setOk('') }} />
              <small className="field-help">{'变量：{{username}} {{password}} {{token}} {{libraryId}} {{itemId}} {{base}}，加 |url 做 URL 编码；声明式 HTTP 映射，不执行脚本。'}</small>
            </label>
          )}
          <div className="hint">可直接粘贴 https://emby.example.com 或 http://ip:8096/emby 自动识别协议与端口；{spec.help}</div>
          <div className="form-actions">
            <button className="primary" type="submit">{editingId ? '保存并刷新' : '添加'}</button>
            <button type="button" disabled={busy} onClick={() => void test()}>{busy ? '测试中…' : '测试连接'}</button>
            <button type="button" onClick={() => setFormOpen(false)}>取消</button>
          </div>
          {error && <div className="form-error">{error}</div>}
          {ok && <div className="form-ok">{ok}</div>}
          <div className="hint" style={{ marginTop: 12 }}>{CORS_NOTE}</div>
        </form>
      ) : (
        <>
          {!servers.length && <div className="center-note">还没有影视服务器，点左上角 ＋ 添加</div>}
          <div className="vh-server-grid">
            {servers.map((s) => {
              const own = items.filter((i) => i.sourceId === `server:${s.id}`)
              const movies = own.filter((i) => i.kind === 'movie').length
              const shows = own.filter((i) => i.kind === 'episode').length
              const watched = false
              return (
                <button className={`vh-server-card ${s.kind === 'emby' || s.kind === 'jellyfin' ? '' : 'plain'} ${s.enabled === false ? 'disabled' : ''}`}
                  key={s.id} onClick={() => onRefresh(s)} onContextMenu={(e) => { e.preventDefault(); setCardMenu(s) }}>
                  <div className="vh-sicon">▶</div>
                  <h3>{serverDisplayName(s)}</h3>
                  <div className="url">{serverBase(s)}</div>
                  <div className="nums">电影: {movies.toLocaleString()} 剧集: {shows.toLocaleString()}</div>
                  <div className="foot"><span>{serverSpecOf(s.kind).label}</span>
                    <span>{watched ? '已观看' : '未观看'}{s.enabled !== false && <i className="dot-live" />}</span></div>
                </button>
              )
            })}
          </div>
          <div className="form-actions" style={{ marginTop: 16 }}>
            <button className="primary" onClick={() => { setEditingId(null); setKind('emby'); setForm({ port: '8096', scheme: 'http' }); setFormOpen(true) }}>＋ 添加服务器</button>
          </div>
          <div className="hint">点击卡片刷新并回到首页媒体库；长按 / 右键卡片可编辑、线路、置顶、隐藏或删除。</div>
        </>
      )}
      {cardMenu && <PopupMenu items={cardOpts} side="center" onClose={() => setCardMenu(null)} />}
    </div>
  )

}

// ---------- 设置 ----------

function SettingsPage(props: {
  cfg: ClientConfig; user: AuthUser | null
  update: (mutate: (d: ClientConfig) => void, keys: string[]) => void
  notify: (s: string) => void; logout: () => void; onLogin: () => void; excluded: string[]
  onToggleServer: (id: string) => void; onReset: () => void
  onPull: () => void; onPushAll: () => void; onRescanAll: () => void
}) {
  const { cfg, user, update, notify, logout, onLogin, excluded, onToggleServer, onReset, onPull, onPushAll, onRescanAll } = props
  const p = cfg.preferences
  const [serverInput, setServerInput] = useState(() => currentServerDisplay())
  const [serverNote, setServerNote] = useState('')
  const [testing, setTesting] = useState(false)
  const [subPage, setSubPage] = useState<string | null>(null)
  const [updating, setUpdating] = useState(false)
  const [updateNote, setUpdateNote] = useState('')
  const say = (s: string) => () => notify(s)
  const checkUpdate = async () => {
    setUpdating(true); setUpdateNote('')
    try {
      const r = await fetchLatestRelease()
      if (isNewerVersion(APP_VERSION, r.tag)) {
        setUpdateNote(`发现新版本 ${r.tag}（当前 ${APP_VERSION}），点「打开发布页」下载安装包。`)
        notify(`发现新版本 ${r.tag}`)
      } else {
        setUpdateNote(`已是最新：${r.tag}（当前 ${APP_VERSION === 'dev' ? '开发版' : APP_VERSION}）`)
      }
    } catch (e) {
      setUpdateNote(String(e).replace(/^Error:/, '').trim())
    }
    setUpdating(false)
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
    <div className="page">
      <div className="vh-pro"><h2>VidNest <span className="pro-tag">Pro</span></h2><small>查看详情 ›</small></div>
      <div className="vh-toggle-row" style={{ marginBottom: 8 }}>
        <span>2.0 播放核心</span>
        <button className="vh-switch on" onClick={say('已启用 2.0 播放核心')} />
      </div>
      <div className="hint" style={{ margin: '0 4px 18px' }}>更强的解码能力，支持 ISO、杜比视界…（由客户端播放器实现）</div>

      <div className="vh-group">
        {row('通用', '⚙')}{row('资源', '▤')}{row('下载', '↓')}{row('同步', '↻')}
      </div>
      <div className="vh-group">
        {row('播放', '▶')}{row('播放器界面', '▣')}{row('截图和录屏', '▧')}{row('字幕和音轨', '☰')}
      </div>
      <div className="vh-group">
        {row('隐私与安全', '◉')}{row('更多 VidNest 产品', '···')}{row('使用教程', '▤', say('教程：添加存储 → 选文件夹 → 自动入库 → 首页海报墙'))}
        {row('分享给朋友', '↥', say(`分享：${location.origin}`))}{row('检查更新', '↑', () => { void checkUpdate() }, updating ? '…' : '›')}
        {row('未成年人模式', '❀')}{row('关于', 'ⓘ', () => { document.querySelector('.vh-about')?.scrollIntoView({ behavior: 'smooth', block: 'center' }) })}
        <button className="vh-row-item" onClick={user
          ? () => { logout(); notify('已退出登录，配置仅保留在本机') }
          : onLogin}>
          <span className="vh-icon" style={{ background: '#3a3a3c' }}>⏻</span>
          <span>{user ? '退出登录' : '登录 / 注册（可选，用于跨设备同步）'}</span><span className="chev">›</span>
        </button>
      </div>

      <div className="block vh-about">
        <h3>关于与更新</h3>
        <div className="setting-line"><span>当前版本</span><code>{APP_VERSION === 'dev' ? '开发版' : APP_VERSION}</code></div>
        <div className="setting-line"><span>更新方式</span><span>从 GitHub Releases 下载新版安装包</span></div>
        <div className="form-actions">
          <button onClick={checkUpdate} disabled={updating}>{updating ? '检查中…' : '检查更新'}</button>
          <button onClick={() => void openExternal(RELEASES_URL)}>打开发布页</button>
        </div>
        {updateNote && <div className="form-note">{updateNote}</div>}
      </div>

      <details className="help-panel">
        <summary>高级设置（本机配置 / 同步开关）</summary>
        <div className="block" style={{ marginTop: 12 }}>
          <h3>账号与同步</h3>
          <div className="setting-line"><span>{user ? '已登录：跨设备同步已启用' : '未登录：仅本机使用'}</span><span className="pill">{user ? '已启用' : '仅本机'}</span></div>
          <div className="setting-line"><span>设备 ID</span><code>{deviceId()}</code></div>
          <div className="form-actions">
            {user ? <button onClick={async () => { await pullConfig(); notify('已从云端拉取最新配置') }}>立即同步</button> : <button onClick={onLogin}>登录 / 注册</button>}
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
          <label className="setting-line">TMDB API Key<input type="password" value={p.tmdbApiKey}
            onChange={(e) => update((d) => { d.preferences.tmdbApiKey = e.target.value }, ['preferences'])} placeholder="留空则只按文件名整理" /></label>
        </div>
        <div className="block"><h3>外观与播放</h3>
          <label className="setting-line">主题<select value={p.theme} onChange={(e) => update((d) => { d.preferences.theme = e.target.value as typeof d.preferences.theme }, ['preferences'])}>
            <option value="dark">深色</option><option value="light">浅色</option><option value="auto">跟随系统</option></select></label>
          <label className="setting-line">默认倍速<select value={p.rate} onChange={(e) => update((d) => { d.preferences.rate = Number(e.target.value) }, ['preferences'])}>
            {[0.75, 1, 1.25, 1.5, 2].map((r) => <option key={r} value={r}>{r}x</option>)}</select></label>
          <label className="switch-line"><span>自动跳过片头片尾</span><input type="checkbox" checked={p.autoSkipIntro}
            onChange={(e) => update((d) => { d.preferences.autoSkipIntro = e.target.checked }, ['preferences'])} /></label>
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
      {subPage && <SettingsSubPage name={subPage} onClose={() => setSubPage(null)} cfg={cfg}
        update={update} notify={notify} onPull={onPull} onPushAll={onPushAll} onRescanAll={onRescanAll} />}
    </div>
  )
}

// ---------- 沉浸式播放器 ----------

function fmtClock(ms: number): string {
  const s = Math.max(0, Math.floor(ms / 1000))
  const h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), sec = s % 60
  return h > 0 ? `${h}:${String(m).padStart(2, '0')}:${String(sec).padStart(2, '0')}` : `${String(m).padStart(2, '0')}:${String(sec).padStart(2, '0')}`
}

function PlayerView(props: {
  state: PlayerState; rate: number; onClose: () => void
  onProgress: (pos: number, dur: number) => void
  items?: LibraryItem[]; onSwitch?: (it: LibraryItem) => void
  notify?: (s: string) => void; autoSkipIntro?: boolean
  onDownload?: () => void
  onServerSubtitle?: (item: LibraryItem, index: number) => Promise<string>
}) {
  const { state, rate, onClose, onProgress, items = [], onSwitch, notify, autoSkipIntro, onDownload, onServerSubtitle } = props
  const currentItem = items.find((i) => i.id === state.itemId)
  const ref = useRef<HTMLVideoElement>(null)
  const subInput = useRef<HTMLInputElement>(null)
  const hideTimer = useRef<number | null>(null)
  const lastReport = useRef(0)
  const [playing, setPlaying] = useState(true)
  const [pos, setPos] = useState(0)
  const [dur, setDur] = useState(0)
  const [speed, setSpeed] = useState(rate || 1)
  const [controls, setControls] = useState(true)
  const [locked, setLocked] = useState(false)
  const [popup, setPopup] = useState<'subtitle' | 'quality' | 'speed' | 'chapters' | 'more' | null>(null)
  const [panel, setPanel] = useState<'video' | 'audio' | 'subtitle' | 'danmaku' | null>(null)
  const [aspect, setAspect] = useState<'默认' | '拉伸' | '填充' | '16:9' | '4:3'>('默认')
  const [autoSkip, setAutoSkip] = useState(!!autoSkipIntro)
  const [introSec, setIntroSec] = useState(0)
  const [subLabel, setSubLabel] = useState('')
  const [subUrl, setSubUrl] = useState('')
  const [subDelay, setSubDelay] = useState(0)
  const [audioDelay, setAudioDelay] = useState(0)
  const [subStyle, setSubStyle] = useState({ color: '#ffffff', border: '#000000', width: 4, size: 1, position: 1 })
  const [subEnabled, setSubEnabled] = useState(true)
  const [danmaku, setDanmaku] = useState<DanmakuItem[]>([])
  const [dmOn, setDmOn] = useState(true)
  const [dmNow, setDmNow] = useState(0)
  const [dmOpacity, setDmOpacity] = useState(0.85)
  const [dmFontSize, setDmFontSize] = useState(24)
  const [dmSpeed, setDmSpeed] = useState(12)
  const [dmBlock, setDmBlock] = useState('')
  const dmInput = useRef<HTMLInputElement>(null)

  const note = (s: string) => notify?.(s)
  const touch = () => {
    setControls(true)
    if (hideTimer.current !== null) clearTimeout(hideTimer.current)
    if (!popup && !panel) hideTimer.current = window.setTimeout(() => setControls(false), 4200)
  }
  useEffect(() => { touch(); return () => { if (hideTimer.current !== null) clearTimeout(hideTimer.current) } }, []) // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    const v = ref.current
    if (v) v.playbackRate = speed
  }, [speed])

  const onTime = () => {
    const v = ref.current
    if (!v) return
    const ms = v.currentTime * 1000
    setPos(ms)
    if (autoSkip && introSec > 0 && v.currentTime < introSec - 0.3) { v.currentTime = introSec; return }
    const now = Date.now()
    if (now - lastReport.current > 5000 && v.duration) {
      lastReport.current = now
      onProgress(ms, v.duration * 1000)
    }
  }

  const seek = (ms: number) => {
    const v = ref.current
    if (v && v.duration) { v.currentTime = ms / 1000; setPos(ms) }
  }
  const skip = (sec: number) => { const v = ref.current; if (v) v.currentTime = Math.max(0, Math.min(v.duration || 0, v.currentTime + sec)) }
  const toggle = () => {
    const v = ref.current
    if (!v) return
    if (v.paused) { void v.play(); setPlaying(true) } else { v.pause(); setPlaying(false) }
  }

  const screenshot = () => {
    const v = ref.current
    if (!v) return
    try {
      const c = document.createElement('canvas')
      c.width = v.videoWidth; c.height = v.videoHeight
      c.getContext('2d')?.drawImage(v, 0, 0, c.width, c.height)
      const a = document.createElement('a')
      a.href = c.toDataURL('image/png')
      a.download = `${state.title || 'screenshot'}-${fmtClock(pos).replace(/:/g, '-')}.png`
      a.click()
      note('截图已保存')
    } catch { note('截图失败：该视频源不允许跨域读取画面，请用客户端截图功能') }
  }

  const pip = async () => {
    const v = ref.current
    if (!v) return
    try {
      if (document.pictureInPictureElement) await document.exitPictureInPicture()
      else await v.requestPictureInPicture()
    } catch { note('当前浏览器不支持画中画') }
  }

  const srtToVtt = (text: string): string => {
    const body = text.replace(/\r/g, '').replace(/(\d{2}:\d{2}:\d{2}),(\d{3})/g, '$1.$2')
    return body.startsWith('WEBVTT') ? body : 'WEBVTT\n\n' + body
  }

  const loadSubtitle = async (f: File) => {
    const text = await f.text()
    let body: string
    const isAss = looksLikeAss(text)
    if (isAss) {
      const vtt = assToVtt(text)
      if (!vtt) { note('ASS 字幕解析失败：没有可用的 Dialogue 行'); return }
      body = vtt
    } else {
      body = srtToVtt(text)
    }
    if (subUrl) URL.revokeObjectURL(subUrl)
    const url = URL.createObjectURL(new Blob([body], { type: 'text/vtt' }))
    setSubUrl(url); setSubLabel(f.name); setSubEnabled(true); setPopup(null)
    note(isAss ? `已加载 ASS 字幕（已转为 VTT 基础样式）：${f.name}` : `已加载字幕：${f.name}`)
  }

  const loadServerSub = async (index: number, label: string) => {
    if (!currentItem || !onServerSubtitle) { note('服务器字幕需要影视服务器条目'); return }
    try {
      const vtt = await onServerSubtitle(currentItem, index)
      if (subUrl) URL.revokeObjectURL(subUrl)
      const url = URL.createObjectURL(new Blob([vtt], { type: 'text/vtt' }))
      setSubUrl(url); setSubLabel(label); setSubEnabled(true); setPopup(null)
      note(`已加载服务器字幕：${label}`)
    } catch (e) { note(`字幕加载失败：${String(e).replace(/^Error:/, '').trim()}`) }
  }

  const loadDanmaku = async (f: File) => {
    try {
      const text = await f.text()
      const list = parseDanmaku(f.name, text).sort((a, b) => a.time - b.time)
      if (!list.length) { note('没有解析到弹幕：支持 B 站 XML 与通用 JSON'); return }
      setDanmaku(list); setDmOn(true); setPopup(null); setPanel('danmaku')
      note(`已加载 ${list.length} 条弹幕（约 ${danmakuDensity(list)} 条/分钟）`)
    } catch (e) { note(`弹幕解析失败：${String(e)}`) }
  }
  const dmFiltered = useMemo(() => filterDanmaku(danmaku, parseBlockWords(dmBlock)), [danmaku, dmBlock])
  useEffect(() => {
    if (!dmOn || !dmFiltered.length) return
    const t = window.setInterval(() => setDmNow(ref.current?.currentTime || 0), 120)
    return () => window.clearInterval(t)
  }, [dmOn, dmFiltered.length])
  const dmLineH = Math.round(dmFontSize * 1.5)
  const dmLanes = Math.max(4, Math.min(14, Math.floor((typeof window !== 'undefined' ? window.innerHeight * 0.5 : 400) / dmLineH)))
  const dmActive = dmOn && dmFiltered.length
    ? activeDanmaku(dmFiltered, dmNow, { scrollDuration: dmSpeed, fixedDuration: 4.5, laneCount: dmLanes })
    : []

  const shiftCues = (delta: number) => {
    const v = ref.current
    const track = v?.textTracks?.[0]
    if (!track?.cues) { note('没有可调整的字幕'); return }
    for (const cue of Array.from(track.cues) as VTTCue[]) { cue.startTime += delta; cue.endTime += delta }
    setSubDelay((d) => Math.round((d + delta) * 10) / 10)
  }

  const variants = items.filter((i) => i.title === state.title || i.id === state.itemId)
  const aspectStyle: CSSProperties = aspect === '填充' ? { objectFit: 'cover' }
    : aspect === '拉伸' ? { objectFit: 'fill' }
      : aspect === '16:9' ? { objectFit: 'contain', aspectRatio: '16/9' }
        : aspect === '4:3' ? { objectFit: 'contain', aspectRatio: '4/3' }
          : { objectFit: 'contain' }

  useEffect(() => {
    const style = document.createElement('style')
    style.textContent = `.vh-player video::cue { color: ${subStyle.color}; font-size: ${subStyle.size}em; text-shadow: 0 0 ${subStyle.width}px ${subStyle.border}, 0 0 ${subStyle.width}px ${subStyle.border}; }`
    document.head.appendChild(style)
    return () => { document.head.removeChild(style) }
  }, [subStyle])

  const openPopup = (p: typeof popup) => { setPopup(popup === p ? null : p); setPanel(null); touch() }
  const [helpOpen, setHelpOpen] = useState(false)
  const [bright, setBright] = useState(1)
  const [hud, setHud] = useState('')
  const hudTimer = useRef<number | null>(null)
  const touchRef = useRef<{
    x: number; y: number; vol: number; bright: number; side: 'left' | 'right'
    dx: number; dy: number; mode: 'none' | 'seek' | 'vol' | 'bright'; lastTap: number; lastX: number
  } | null>(null)
  const showHud = (text: string) => {
    setHud(text)
    if (hudTimer.current !== null) clearTimeout(hudTimer.current)
    hudTimer.current = window.setTimeout(() => setHud(''), 1200)
  }
  const onTouchStart = (e: RTouchEvent) => {
    if (e.touches.length !== 1) return
    const t = e.touches[0]
    const v = ref.current
    const now = Date.now()
    const prev = touchRef.current
    const side: 'left' | 'right' = t.clientX < window.innerWidth / 2 ? 'left' : 'right'
    if (prev && now - prev.lastTap < 300 && Math.abs(t.clientX - prev.lastX) < 80) {
      const delta = side === 'left' ? -10 : 10
      skip(delta)
      showHud(delta < 0 ? '« 后退 10 秒' : '前进 10 秒 »')
      touchRef.current = { ...prev, lastTap: 0, mode: 'none', x: t.clientX, y: t.clientY, dx: 0, dy: 0 }
      return
    }
    touchRef.current = {
      x: t.clientX, y: t.clientY, vol: v?.volume ?? 1, bright, side,
      dx: 0, dy: 0, mode: 'none', lastTap: now, lastX: t.clientX,
    }
  }
  const onTouchMove = (e: RTouchEvent) => {
    const s = touchRef.current
    if (!s) return
    const t = e.touches[0]
    const dx = t.clientX - s.x, dy = t.clientY - s.y
    if (s.mode === 'none') {
      const m = gestureModeFor(dx, dy, s.side)
      if (m === 'none') return
      s.mode = m
    }
    const span = Math.max(240, typeof window !== 'undefined' ? window.innerHeight * 0.7 : 480)
    const width = typeof window !== 'undefined' ? window.innerWidth : 640
    if (s.mode === 'vol') {
      const v = ref.current
      if (!v) return
      const next = volumeForDrag(s.vol, dy, span)
      v.muted = false; v.volume = next
      showHud(`音量 ${Math.round(next * 100)}%`)
    } else if (s.mode === 'bright') {
      const next = brightnessForDrag(s.bright, dy, span)
      setBright(next); showHud(`亮度 ${Math.round(next * 100)}%`)
    } else if (s.mode === 'seek') {
      s.dx = dx
      const delta = seekDeltaFor(dx, width)
      showHud(`${delta >= 0 ? '+' : ''}${Math.round(delta)} 秒`)
    }
  }
  const onTouchEnd = () => {
    const s = touchRef.current
    touchRef.current = null
    if (s && s.mode === 'seek') {
      const delta = seekDeltaFor(s.dx, typeof window !== 'undefined' ? window.innerWidth : 640)
      if (Math.abs(delta) > 3) skip(delta)
    }
  }
  const toggleFullscreen = () => {
    if (document.fullscreenElement) void document.exitFullscreen()
    else {
      const req = document.documentElement.requestFullscreen?.()
      if (req && typeof req.catch === 'function') req.catch(() => note('当前环境不支持全屏'))
    }
  }
  const switchVariant = (step: number) => {
    if (variants.length < 2) { note('当前没有其它版本'); return }
    const i = Math.max(0, variants.findIndex((v) => v.id === state.itemId))
    const next = variants[(i + step + variants.length) % variants.length]
    if (next) { onSwitch?.(next); note(`切换到 ${next.name}`) }
  }
  const changeSpeed = (delta: number) => {
    setSpeed((sp) => {
      const n = Math.min(4, Math.max(0.25, Math.round((sp + delta) * 100) / 100))
      note(`倍速 ${n.toFixed(2)}x`)
      return n
    })
  }
  const setVol = (delta: number) => {
    const v = ref.current
    if (!v) return
    v.muted = false
    v.volume = Math.min(1, Math.max(0, Math.round((v.volume + delta) * 100) / 100))
    note(`音量 ${Math.round(v.volume * 100)}%`)
  }

  // 播放页键盘操控（Windows 习惯）与 Android/TV 媒体键；输入框聚焦时不接管
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null
      if (t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA' || t.isContentEditable)) return
      const act: ShortcutAction | null = matchShortcut(e)
      if (!act) return
      e.preventDefault()
      const v = ref.current
      switch (act) {
        case 'toggle': toggle(); break
        case 'seekBack': skip(-10); break
        case 'seekForward': skip(10); break
        case 'seekBigBack': skip(-60); break
        case 'seekBigForward': skip(60); break
        case 'volumeUp': setVol(0.1); break
        case 'volumeDown': setVol(-0.1); break
        case 'mute': if (v) { v.muted = !v.muted; note(v.muted ? '已静音' : '取消静音') } break
        case 'fullscreen': toggleFullscreen(); break
        case 'speedUp': changeSpeed(0.25); break
        case 'speedDown': changeSpeed(-0.25); break
        case 'screenshot': screenshot(); break
        case 'subtitleBack': shiftCues(-0.5); break
        case 'subtitleForward': shiftCues(0.5); break
        case 'next': switchVariant(1); break
        case 'prev': switchVariant(-1); break
        case 'pip': void pip(); break
        case 'danmaku': setDmOn((v) => { note(v ? '弹幕已关闭' : '弹幕已开启'); return !v }); break
        case 'help': setHelpOpen((h) => !h); break
        case 'close':
          if (helpOpen) setHelpOpen(false)
          else if (popup) setPopup(null)
          else if (panel) setPanel(null)
          else if (locked) setLocked(false)
          else onClose()
          break
        default: break
      }
      touch()
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [helpOpen, popup, panel, locked, variants, state.itemId]) // eslint-disable-line react-hooks/exhaustive-deps
  const openPanel = (p: typeof panel) => { setPanel(panel === p ? null : p); setPopup(null); touch() }

  return (
    <div className="overlay player-overlay vh-player" onMouseMove={touch} onClick={touch}
      onTouchStart={onTouchStart} onTouchMove={onTouchMove} onTouchEnd={onTouchEnd}>
      <video ref={ref} className="vh-video" src={state.url} autoPlay playsInline
        style={{ ...aspectStyle, filter: bright !== 1 ? `brightness(${bright})` : undefined }}
        onLoadedMetadata={(e) => setDur(e.currentTarget.duration * 1000)}
        onTimeUpdate={onTime} onPlay={() => setPlaying(true)} onPause={() => setPlaying(false)}
        onClick={(e) => { e.stopPropagation(); setControls(!controls) }}>
        {subUrl && <track kind="subtitles" src={subUrl} label={subLabel} srcLang="zh" default={subEnabled} />}
      </video>

      {hud && <div className="vh-gesture-hud">{hud}</div>}

      {dmOn && dmActive.length > 0 && <div className="vh-dm-layer" aria-hidden="true">
        {dmActive.map((d) => d.item.mode === 'scroll'
          ? <div key={d.key} className="vh-dm-item vh-dm-scroll"
              style={{ top: d.lane * dmLineH + 8, fontSize: dmFontSize, color: d.item.color,
                opacity: dmOpacity, animationDuration: `${dmSpeed}s` }}>{d.item.text}</div>
          : <div key={d.key} className="vh-dm-item vh-dm-fixed"
              style={d.item.mode === 'top'
                ? { top: d.lane * dmLineH + 8, fontSize: dmFontSize, color: d.item.color, opacity: dmOpacity }
                : { bottom: d.lane * dmLineH + 96, fontSize: dmFontSize, color: d.item.color, opacity: dmOpacity }}>{d.item.text}</div>)}
      </div>}

      {helpOpen && <div className="vh-shortcuts" onClick={(e) => { e.stopPropagation(); setHelpOpen(false) }}>
        <div className="vh-shortcuts-card" onClick={(e) => e.stopPropagation()}>
          <h3>快捷键</h3>
          <p>Windows 键盘与 Android / Android TV 遥控器媒体键均可使用 · 按 ? 或 Esc 关闭</p>
          <div className="vh-shortcuts-grid">
            {shortcutGroups().map((g) => (
              <div className="vh-shortcuts-group" key={g.group}>
                <h4>{g.group}</h4>
                {g.items.map((sc) => (
                  <div className="vh-shortcuts-line" key={sc.action}><span>{sc.label}</span><kbd>{sc.keys.join(' / ')}</kbd></div>
                ))}
              </div>
            ))}
          </div>
          <button className="vh-shortcuts-close" onClick={() => setHelpOpen(false)}>关闭</button>
        </div>
      </div>}

      {controls && !locked && <div className="vh-player-ui" onClick={(e) => e.stopPropagation()}>
        <div className="vh-player-top">
          <button onClick={onClose}>←</button>
          <strong>{state.title}</strong>
          <span className="vh-player-net">直连播放</span>
          <button onClick={() => note('投屏需 Windows / Android / Android TV 客户端')}>▣</button>
          <button onClick={() => openPopup('more')}>···</button>
        </div>
        <div className="vh-player-side left">
          <button title="锁定控件" onClick={() => setLocked(true)}>🔒</button>
          <button title="字幕设置" className="on" onClick={() => openPanel('subtitle')}>字</button>
        </div>
        <div className="vh-player-side right">
          <button title="截图" onClick={screenshot}>▧</button>
          <button title="画中画" onClick={() => void pip()}>▢</button>
        </div>
        <div className="vh-player-bottom">
          <div className="vh-progress-row">
            <span>{fmtClock(pos)}</span>
            <input type="range" min={0} max={Math.max(1, dur)} value={pos} onChange={(e) => seek(Number(e.target.value))} />
            <span>{fmtClock(dur)}</span>
          </div>
          <div className="vh-controls-row">
            <button onClick={() => openPopup('subtitle')} title="字幕">▤</button>
            <button onClick={() => openPopup('quality')} title="资源/画质">{variants.length > 1 ? `${variants.length} 个资源` : '原画'}</button>
            <div className="vh-center-controls">
              <button onClick={() => skip(-10)}>⏮</button>
              <button className="play" onClick={toggle}>{playing ? '⏸' : '▶'}</button>
              <button onClick={() => skip(10)}>⏭</button>
            </div>
            <button onClick={() => openPopup('speed')}>{speed.toFixed(1)}x</button>
            <button className={subEnabled ? 'on' : ''} onClick={() => {
              const v = ref.current
              if (v?.textTracks?.[0]) { v.textTracks[0].mode = subEnabled ? 'hidden' : 'showing'; setSubEnabled(!subEnabled) }
              else openPanel('subtitle')
            }}>▭</button>
            <button onClick={() => openPanel('video')}>▣</button>
          </div>
        </div>
      </div>}
      {locked && <button className="vh-unlock" onClick={(e) => { e.stopPropagation(); setLocked(false) }}>🔒 点击解锁</button>}

      {popup && <div className="vh-player-popup" onClick={(e) => e.stopPropagation()}>
        {popup === 'subtitle' && <>
          <div className="vh-popup-head">字幕 / 音轨</div>
          {subLabel ? <button className="vh-popup-item checked" onClick={() => { setSubEnabled(!subEnabled); setPopup(null) }}>✓ {subLabel}</button>
            : <div className="vh-popup-empty">当前没有外挂字幕</div>}
          <div className="sep" />
          {currentItem?.subtitles?.length
            ? currentItem.subtitles.map((tr) => (
              <button className="vh-popup-item" key={tr.index} onClick={() => void loadServerSub(tr.index, tr.label)}>
                ☁ {tr.label}{tr.external ? '（外挂）' : ''}
              </button>
            ))
            : <div className="vh-popup-empty">服务器未提供字幕轨</div>}
          <div className="sep" />
          <button className="vh-popup-item" onClick={() => note('在线字幕搜索需配置 OpenSubtitles，并在客户端中使用')}>搜索在线字幕…</button>
          <button className="vh-popup-item" onClick={() => subInput.current?.click()}>加载本地字幕（SRT / VTT / ASS）…</button>
        </>}
        {popup === 'quality' && <>
          <div className="vh-popup-head">资源</div>
          {variants.length ? variants.map((v) => (
            <button className="vh-popup-item" key={v.id} onClick={() => { onSwitch?.(v); setPopup(null) }}>
              {v.id === state.itemId ? '✓ ' : ''}{v.name}
            </button>
          )) : <div className="vh-popup-empty">未找到其它版本</div>}
        </>}
        {popup === 'speed' && <>
          <div className="vh-popup-head">倍速</div>
          {[0.5, 0.75, 1, 1.25, 1.5, 2, 3].map((r) => (
            <button className={`vh-popup-item ${r === speed ? 'checked' : ''}`} key={r}
              onClick={() => { setSpeed(r); setPopup(null) }}>{r === speed ? '✓ ' : ''}{r.toFixed(1)}x</button>
          ))}
        </>}
        {popup === 'chapters' && <>
          <div className="vh-popup-head">章节</div>
          {currentItem?.chapters?.length
            ? currentItem.chapters.map((c, idx) => (
              <button className="vh-popup-item" key={idx} onClick={() => { seek(c.start * 1000); setPopup(null); note(`跳转到 ${c.name}`) }}>
                {fmtClock(c.start * 1000)} · {c.name}
              </button>
            ))
            : <div className="vh-popup-empty">当前视频没有章节数据（需影视服务器提供章节信息）</div>}
        </>}
        {popup === 'more' && <>
          <button className="vh-popup-item" onClick={() => openPopup('chapters')}>章节 / 跳过片头</button>
          <button className="vh-popup-item" onClick={() => openPanel('audio')}>音频设置</button>
          <button className="vh-popup-item" onClick={() => openPanel('subtitle')}>字幕设置</button>
          <button className="vh-popup-item" onClick={() => openPanel('danmaku')}>弹幕设置（D）</button>
          <button className="vh-popup-item" onClick={() => { setPopup(null); onDownload?.() }}>下载当前影片</button>
          <button className="vh-popup-item" onClick={() => { setPopup(null); setHelpOpen(true) }}>快捷键提示（?）</button>
        </>}
      </div>}
      <input ref={subInput} type="file" accept=".srt,.vtt,.ass,.ssa" hidden
        onChange={(e) => { const f = e.target.files?.[0]; if (f) void loadSubtitle(f); e.target.value = '' }} />
      <input ref={dmInput} type="file" accept=".xml,.json" hidden
        onChange={(e) => { const f = e.target.files?.[0]; if (f) void loadDanmaku(f); e.target.value = '' }} />

      {panel && <div className="vh-player-panel" onClick={(e) => e.stopPropagation()}>
        <div className="vh-panel-tabs">
          {(['video', 'audio', 'subtitle', 'danmaku'] as const).map((p) => (
            <button key={p} className={panel === p ? 'on' : ''} onClick={() => setPanel(p)}>
              {p === 'video' ? '视频' : p === 'audio' ? '音频' : p === 'subtitle' ? '字幕' : '弹幕'}
            </button>
          ))}
          <button className="vh-panel-close" onClick={() => setPanel(null)}>✕</button>
        </div>
        {panel === 'video' && <div className="vh-panel-body">
          <div className="vh-panel-label">屏幕宽高比</div>
          <div className="vh-panel-chips">
            {(['默认', '拉伸', '填充', '16:9', '4:3'] as const).map((a) => (
              <button className={aspect === a ? 'on' : ''} key={a} onClick={() => setAspect(a)}>{a}</button>
            ))}
          </div>
          <div className="vh-panel-line"><span>自动跳过片头片尾</span>
            <button className={`vh-switch ${autoSkip ? 'on' : ''}`} onClick={() => setAutoSkip(!autoSkip)} /></div>
          <div className="vh-panel-label">自定义片头秒数</div>
          <div className="vh-stepper"><span>{introSec}</span><button onClick={() => setIntroSec(Math.max(0, introSec - 5))}>−</button>
            <button onClick={() => setIntroSec(introSec + 5)}>＋</button>
            <button className="wide" onClick={() => setIntroSec(Math.floor((ref.current?.currentTime || 0)))}>使用当前时间</button></div>
          <div className="vh-panel-hint">片头秒数仅对本次播放生效；开启后进入片头区间会自动跳到该时间点。</div>
        </div>}
        {panel === 'audio' && <div className="vh-panel-body">
          <div className="vh-panel-label">音轨</div>
          <div className="vh-panel-value">由浏览器解码，内封音轨切换需原生客户端</div>
          <div className="vh-panel-label">音频延迟</div>
          <div className="vh-stepper"><span>{audioDelay.toFixed(1)}</span>
            <button onClick={() => setAudioDelay((d) => Math.round((d - 0.1) * 10) / 10)}>−</button>
            <button onClick={() => setAudioDelay((d) => Math.round((d + 0.1) * 10) / 10)}>＋</button></div>
          <div className="vh-panel-hint">浏览器无法对音轨单独延时，数值仅供记录。</div>
        </div>}
        {panel === 'danmaku' && <div className="vh-panel-body">
          <div className="vh-panel-line"><span>显示弹幕（{dmFiltered.length} 条）</span>
            <button className={`vh-switch ${dmOn ? 'on' : ''}`} onClick={() => setDmOn(!dmOn)} /></div>
          <div className="vh-panel-label">本地弹幕文件</div>
          <button className="vh-panel-green" onClick={() => dmInput.current?.click()}>
            {danmaku.length ? `已加载 ${danmaku.length} 条 · 更换文件` : '选择 .xml / .json 弹幕文件…'}
          </button>
          <div className="vh-panel-hint">支持 B 站弹幕 XML 与通用 JSON（[{'{'} time, text, mode, color {'}'}]）；在线弹幕源（弹弹play 等）需原生客户端。</div>
          <div className="vh-panel-line"><span>字号 {dmFontSize}px</span>
            <input type="range" min={14} max={40} step={1} value={dmFontSize} onChange={(e) => setDmFontSize(Number(e.target.value))} /></div>
          <div className="vh-panel-line"><span>透明度 {Math.round(dmOpacity * 100)}%</span>
            <input type="range" min={0.2} max={1} step={0.05} value={dmOpacity} onChange={(e) => setDmOpacity(Number(e.target.value))} /></div>
          <div className="vh-panel-line"><span>滚动时长 {dmSpeed}s</span>
            <input type="range" min={6} max={20} step={1} value={dmSpeed} onChange={(e) => setDmSpeed(Number(e.target.value))} /></div>
          <div className="vh-panel-label">屏蔽词（逗号或空格分隔）</div>
          <input className="vh-dm-block" value={dmBlock} onChange={(e) => setDmBlock(e.target.value)} placeholder="例如：剧透 广告 233" />
          {danmaku.length > 0 && <div className="form-actions"><button onClick={() => { setDanmaku([]); setDmBlock('') }}>清除弹幕</button></div>}
        </div>}
        {panel === 'subtitle' && <div className="vh-panel-body">
          <div className="vh-panel-label">主字幕</div>
          <button className="vh-panel-green" onClick={() => subInput.current?.click()}>{subLabel || '加载本地字幕…'}</button>
          <div className="vh-panel-label">字幕延时</div>
          <div className="vh-stepper"><span>{subDelay.toFixed(1)}</span>
            <button onClick={() => shiftCues(-0.1)}>−</button><button onClick={() => shiftCues(0.1)}>＋</button></div>
          <div className="vh-panel-label">字幕样式</div>
          <div className="vh-panel-line"><span>字体颜色</span><input type="color" value={subStyle.color}
            onChange={(e) => setSubStyle({ ...subStyle, color: e.target.value })} /></div>
          <div className="vh-panel-line"><span>边框颜色</span><input type="color" value={subStyle.border}
            onChange={(e) => setSubStyle({ ...subStyle, border: e.target.value })} /></div>
          <div className="vh-panel-line"><span>边框宽度 {subStyle.width.toFixed(1)}</span>
            <input type="range" min={0} max={10} step={0.5} value={subStyle.width}
              onChange={(e) => setSubStyle({ ...subStyle, width: Number(e.target.value) })} />
            <button onClick={() => setSubStyle({ ...subStyle, width: 4 })}>重置</button></div>
          <div className="vh-panel-line"><span>字幕尺寸 {subStyle.size.toFixed(1)}</span>
            <input type="range" min={0.5} max={2} step={0.1} value={subStyle.size}
              onChange={(e) => setSubStyle({ ...subStyle, size: Number(e.target.value) })} />
            <button onClick={() => setSubStyle({ ...subStyle, size: 1 })}>重置</button></div>
          <div className="vh-panel-line"><span>字幕位置 {subStyle.position.toFixed(1)}</span>
            <input type="range" min={0} max={2} step={0.1} value={subStyle.position}
              onChange={(e) => setSubStyle({ ...subStyle, position: Number(e.target.value) })} /></div>
        </div>}
      </div>}
    </div>
  )
}

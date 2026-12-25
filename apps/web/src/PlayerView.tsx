// 沉浸式播放器：Apple / VidHub 风自绘控制层（HTML5 内核；逻辑与 UI 分离，便于后续接入 libmpv / media_kit）
import {
  useEffect, useMemo, useRef, useState,
  type MouseEvent as RMouseEvent, type PointerEvent as RPointerEvent, type TouchEvent as RTouchEvent,
} from 'react'
import type { LibraryItem } from './config'
import { gestureModeFor, seekDeltaFor, volumeForDrag, brightnessForDrag } from './gesture'
import { matchShortcut, shortcutGroups, type ShortcutAction } from './shortcuts'
import { activeDanmaku, danmakuDensity, filterDanmaku, parseBlockWords, parseDanmaku, type DanmakuItem } from './danmaku'
import { assToVtt, looksLikeAss } from './ass'
import {
  clamp, dblTapZone, fmtClock, formatRate, ratioFromClientX, stepRate, stepVolume,
} from './playerControl'
import {
  IconPlay, IconPause, IconBack10, IconForward10, IconNext, IconVolumeHigh, IconVolumeMute,
  IconFullscreen, IconExitFullscreen, IconPip, IconCamera, IconMore, IconCc, IconDanmaku,
  IconLock, IconChevronLeft,
} from './playerIcons'
import { createPlayerEngine } from './mpvEngine'
import type { EngineKind, EnginePreference, EngineTrack, PlayerEngine } from './playerEngine'
import {
  adjacentEpisode, collectSeriesEpisodes, episodeNoOf, episodeSeasonOf, episodeTitleOf, playlistItemLabel, playerTitleLabel,
} from './episodeUtil'
import { useLayoutMode } from './hooks/useLayoutMode'

export type PlayerState = {
  url: string
  title: string
  itemId: string
  /** 断点续播起始毫秒（未看完的历史进度） */
  startMs?: number
  /** 本机文件 / SMB 路径（Windows mpv 内核可直接读取） */
  filePath?: string
  headers?: Record<string, string>
}

interface Props {
  state: PlayerState
  rate: number
  onClose: () => void
  onProgress: (posMs: number, durMs: number) => void
  items?: LibraryItem[]
  onSwitch?: (item: LibraryItem) => void
  notify?: (msg: string) => void
  autoSkipIntro?: boolean
  onDownload?: () => void
  onServerSubtitle?: (item: LibraryItem, index: number) => Promise<string>
  /** 播放内核偏好：auto（Windows 优先 mpv）/ html5 */
  preferEngine?: EnginePreference
}

export default function PlayerView(props: Props) {
  const { state, rate, onClose, onProgress, items = [], onSwitch, notify, autoSkipIntro, onDownload, onServerSubtitle, preferEngine } = props
  const startMs = state.startMs ?? 0
  const currentItem = items.find((i) => i.id === state.itemId)
  const ref = useRef<HTMLVideoElement>(null)
  const rootRef = useRef<HTMLDivElement>(null)
  const barRef = useRef<HTMLDivElement>(null)
  const subInput = useRef<HTMLInputElement>(null)
  const dmInput = useRef<HTMLInputElement>(null)
  const hideTimer = useRef<number | null>(null)
  const hudTimer = useRef<number | null>(null)
  const clickTimer = useRef<number | null>(null)
  const lastClickAt = useRef(0)
  const lastReport = useRef(0)

  const [playing, setPlaying] = useState(true)
  const [pos, setPos] = useState(0)
  const [dur, setDur] = useState(0)
  const [buffered, setBuffered] = useState(0)
  const [speed, setSpeed] = useState(rate || 1)
  const [controls, setControls] = useState(true)
  const [locked, setLocked] = useState(false)
  const [popup, setPopup] = useState<'quality' | 'speed' | 'chapters' | 'more' | null>(null)
  const [popupSide, setPopupSide] = useState<'left' | 'right'>('right')
  const [popupPos, setPopupPos] = useState<{ left?: number; right?: number }>({ right: 24 })
  const [panel, setPanel] = useState<'playlist' | 'video' | 'audio' | 'subtitle' | 'danmaku' | null>(null)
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
  const [helpOpen, setHelpOpen] = useState(false)
  const [bright, setBright] = useState(1)
  const [hud, setHud] = useState('')
  const [volume, setVolume] = useState(1)
  const [muted, setMuted] = useState(false)
  const [volOpen, setVolOpen] = useState(false)
  const [isFs, setIsFs] = useState(false)
  const layout = useLayoutMode()
  const [dragMs, setDragMs] = useState<number | null>(null)
  const [hoverMs, setHoverMs] = useState<number | null>(null)

  const [engineKind, setEngineKind] = useState<EngineKind | null>(null)
  const [mpvShown, setMpvShown] = useState(false)
  const [audioTracks, setAudioTracks] = useState<EngineTrack[]>([])
  const [subTracks, setSubTracks] = useState<EngineTrack[]>([])

  const engineRef = useRef<PlayerEngine | null>(null)
  const durRef = useRef(0)
  const pendingSeekMsRef = useRef(0)
  const volRef = useRef(volume)
  const mutedRef = useRef(muted)
  const subUrlRef = useRef('')
  const autoSkipRef = useRef(autoSkip); autoSkipRef.current = autoSkip
  const introSecRef = useRef(introSec); introSecRef.current = introSec
  const onProgressRef = useRef(onProgress); onProgressRef.current = onProgress
  const notifyRef = useRef(notify); notifyRef.current = notify
  const onSwitchRef = useRef(onSwitch); onSwitchRef.current = onSwitch

  const dragMsRef = useRef<number | null>(null)
  const popupRef = useRef(popup); popupRef.current = popup
  const panelRef = useRef(panel); panelRef.current = panel
  const playingRef = useRef(playing); playingRef.current = playing
  const lockedRef = useRef(locked); lockedRef.current = locked
  const helpRef = useRef(helpOpen); helpRef.current = helpOpen

  const note = (s: string) => notify?.(s)

  // ---------- 播放内核：Windows 优先 mpv，其余 HTML5；事件统一进状态 ----------
  useEffect(() => {
    let cancelled = false
    let engine: PlayerEngine | null = null
    let unsub: (() => void) | null = null
    setEngineKind(null)
    setMpvShown(false)
    setAudioTracks([])
    setSubTracks([])
    setSubLabel('')
    setSubDelay(0)
    setAudioDelay(0)
    setSubEnabled(true)
    if (subUrlRef.current) {
      URL.revokeObjectURL(subUrlRef.current)
      subUrlRef.current = ''
      setSubUrl('')
    }
    ;(async () => {
      try {
        engine = await createPlayerEngine({ url: state.url, filePath: state.filePath, prefer: preferEngine })
      } catch (e) {
        if (!cancelled) note(`播放器初始化失败：${String(e).replace(/^Error:\s*/, '').trim()}`)
        return
      }
      if (cancelled) { engine.dispose(); return }
      engineRef.current = engine
      setEngineKind(engine.kind)
      if (engine.capabilities.needsVideoElement) engine.attach?.(ref.current)
      unsub = engine.subscribe((ev) => {
        if (cancelled) return
        if (ev.type === 'status') {
          const st = ev.status
          if (st.durationMs !== undefined) {
            durRef.current = st.durationMs
            setDur(st.durationMs)
            if (st.durationMs > 0 && pendingSeekMsRef.current > 0) {
              const target = Math.min(pendingSeekMsRef.current, Math.max(0, st.durationMs - 1000))
              pendingSeekMsRef.current = 0
              if (target > 0) engine?.seek(target)
            }
          }
          if (st.positionMs !== undefined) {
            const ms = st.positionMs
            setPos(ms)
            const intro = introSecRef.current
            if (autoSkipRef.current && intro > 0 && ms < intro * 1000 - 300) {
              engine?.seek(intro * 1000)
            } else {
              const now = Date.now()
              if (now - lastReport.current > 5000 && (st.durationMs ?? durRef.current) > 0) {
                lastReport.current = now
                onProgressRef.current(ms, st.durationMs ?? durRef.current)
              }
            }
          }
          if (st.bufferedRatio !== undefined) setBuffered(st.bufferedRatio)
          if (st.volume !== undefined) { volRef.current = st.volume; setVolume(st.volume) }
          if (st.muted !== undefined) { mutedRef.current = st.muted; setMuted(st.muted) }
          if (st.paused !== undefined) setPlaying(!st.paused)
        } else if (ev.type === 'tracks') {
          setAudioTracks(ev.audio)
          setSubTracks(ev.subtitle)
        } else if (ev.type === 'play') {
          setPlaying(true)
        } else if (ev.type === 'pause') {
          setPlaying(false)
        } else if (ev.type === 'ended') {
          setPlaying(false)
          // 剧集播完自动连播下一集（VidHub 行为；跨季连续）
          const nx = nextEpRef.current
          if (nx && onSwitchRef.current) {
            notifyRef.current?.(`连播下一集：第${episodeSeasonOf(nx)}季 第${episodeNoOf(nx)}集`)
            onSwitchRef.current(nx)
          }
        } else if (ev.type === 'error') {
          setPlaying(false)
          note(ev.message)
        }
      })
      pendingSeekMsRef.current = startMs > 0 ? startMs : 0
      try {
        await engine.load({
          url: state.url, filePath: state.filePath, headers: state.headers, title: state.title,
          rate: rate || 1, volume: volRef.current,
        })
        if (!cancelled && engine.kind === 'mpv') setMpvShown(true)
        if (!cancelled && pendingSeekMsRef.current > 0) {
          // 优先由 status.durationMs>0 驱动精确续播；兜底定时器处理元数据先于 load 返回的场景
          window.setTimeout(() => {
            if (!cancelled && pendingSeekMsRef.current > 0) {
              const target = pendingSeekMsRef.current
              pendingSeekMsRef.current = 0
              engineRef.current?.seek(target)
            }
          }, 400)
        }
      } catch (e) {
        if (!cancelled) note(String(e).replace(/^Error:\s*/, '').trim())
      }
    })()
    return () => {
      cancelled = true
      unsub?.()
      engine?.dispose()
      if (engineRef.current === engine) engineRef.current = null
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [state.url, state.filePath, state.itemId, preferEngine])

  // 透明窗口：mpv 模式下让 WebView 透明，露出位于其下方的 mpv 画面层
  useEffect(() => {
    const root = document.documentElement
    if (engineKind === 'mpv' && mpvShown) root.dataset.player = 'mpv'
    else delete root.dataset.player
    return () => {
      if (root.dataset.player === 'mpv') delete root.dataset.player
    }
  }, [engineKind, mpvShown])

  useEffect(() => {
    subUrlRef.current = subUrl
  }, [subUrl])

  const touch = () => {
    setControls(true)
    if (hideTimer.current !== null) clearTimeout(hideTimer.current)
    if (popupRef.current || panelRef.current || !playingRef.current || lockedRef.current || helpRef.current || dragMsRef.current !== null) return
    hideTimer.current = window.setTimeout(() => setControls(false), 3500)
  }

  useEffect(() => {
    touch()
    return () => { if (hideTimer.current !== null) clearTimeout(hideTimer.current) }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [playing, popup, panel, locked, helpOpen])

  useEffect(() => {
    engineRef.current?.setRate(speed)
  }, [speed, engineKind])

  useEffect(() => {
    engineRef.current?.setAspect(aspect)
  }, [aspect, engineKind])

  useEffect(() => {
    engineRef.current?.setBrightness(bright)
  }, [bright, engineKind])

  useEffect(() => {
    const onFs = () => setIsFs(!!document.fullscreenElement)
    document.addEventListener('fullscreenchange', onFs)
    return () => document.removeEventListener('fullscreenchange', onFs)
  }, [])

  useEffect(() => () => {
    if (clickTimer.current !== null) clearTimeout(clickTimer.current)
    if (hudTimer.current !== null) clearTimeout(hudTimer.current)
    if (subUrlRef.current) URL.revokeObjectURL(subUrlRef.current)
    delete document.documentElement.dataset.player
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const showHud = (text: string) => {
    setHud(text)
    if (hudTimer.current !== null) clearTimeout(hudTimer.current)
    hudTimer.current = window.setTimeout(() => setHud(''), 1300)
  }

  const seek = (ms: number) => {
    const eng = engineRef.current
    if (!eng) return
    eng.seek(ms)
    const durMs = durRef.current
    const next = durMs > 0 ? clamp(ms, 0, durMs) : Math.max(0, ms)
    setPos(next)
  }
  const skip = (sec: number) => {
    engineRef.current?.seekBy(sec * 1000)
  }
  const toggle = () => {
    const eng = engineRef.current
    if (!eng) return
    if (playingRef.current) { eng.pause(); setPlaying(false) } else { eng.play(); setPlaying(true) }
  }

  const screenshot = async () => {
    const eng = engineRef.current
    if (!eng) return
    try {
      const saved = await eng.screenshot()
      note(typeof saved === 'string' && saved ? `截图已保存：${saved}` : '截图已保存')
    } catch (e) {
      note(String(e).replace(/^Error:\s*/, '').trim() || '截图失败')
    }
  }

  const pip = async () => {
    const eng = engineRef.current
    if (!eng?.togglePip) { note('当前内核不支持画中画'); return }
    try {
      await eng.togglePip()
    } catch (e) {
      note(String(e).replace(/^Error:\s*/, '').trim() || '当前浏览器不支持画中画')
    }
  }

  const srtToVtt = (text: string): string => {
    const body = text.replace(/\r/g, '').replace(/(\d{2}:\d{2}:\d{2}),(\d{3})/g, '$1.$2')
    return body.startsWith('WEBVTT') ? body : 'WEBVTT\n\n' + body
  }

  /** 把 VTT 文本交给当前内核：HTML5 走 <track>，mpv 写临时文件后 sub-add */
  const applySubtitle = async (vtt: string, label: string) => {
    const eng = engineRef.current
    if (!eng) return
    if (subUrlRef.current) {
      URL.revokeObjectURL(subUrlRef.current)
      subUrlRef.current = ''
      setSubUrl('')
    }
    setSubLabel(label)
    setSubEnabled(true)
    if (eng.kind === 'html5') {
      const url = URL.createObjectURL(new Blob([vtt], { type: 'text/vtt' }))
      subUrlRef.current = url
      setSubUrl(url)
      eng.addSubtitleUrl(url, label)
    } else {
      await eng.addSubtitleText(vtt, label)
    }
    setPopup(null)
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
    try {
      await applySubtitle(body, f.name)
      note(isAss ? `已加载 ASS 字幕（已转为 VTT 基础样式）：${f.name}` : `已加载字幕：${f.name}`)
    } catch (e) { note(`字幕加载失败：${String(e).replace(/^Error:\s*/, '').trim()}`) }
  }

  const loadServerSub = async (index: number, label: string) => {
    if (!currentItem || !onServerSubtitle) { note('服务器字幕需要影视服务器条目'); return }
    try {
      const vtt = await onServerSubtitle(currentItem, index)
      await applySubtitle(vtt, label)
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
    const t = window.setInterval(() => setDmNow((engineRef.current?.currentTime() || 0) / 1000), 120)
    return () => window.clearInterval(t)
  }, [dmOn, dmFiltered.length])
  const dmLineH = Math.round(dmFontSize * 1.5)
  const dmLanes = Math.max(4, Math.min(14, Math.floor((typeof window !== 'undefined' ? window.innerHeight * 0.5 : 400) / dmLineH)))
  const dmActive = dmOn && dmFiltered.length
    ? activeDanmaku(dmFiltered, dmNow, { scrollDuration: dmSpeed, fixedDuration: 4.5, laneCount: dmLanes })
    : []

  const shiftCues = (delta: number) => {
    const eng = engineRef.current
    if (!eng) return
    try {
      eng.shiftSubtitle(delta)
      setSubDelay((d) => Math.round((d + delta) * 10) / 10)
    } catch { note('没有可调整的字幕') }
  }

  const variants = items.filter((i) => i.title === state.title || i.id === state.itemId)
  const seriesEps = currentItem ? collectSeriesEpisodes(items, currentItem) : []
  const nextEp = adjacentEpisode(items, state.itemId, 1)
  const prevEp = adjacentEpisode(items, state.itemId, -1)
  const nextEpRef = useRef(nextEp); nextEpRef.current = nextEp
  const playlistRef = useRef<HTMLDivElement | null>(null)

  useEffect(() => {
    const style = document.createElement('style')
    style.textContent = `.vp-root video::cue { color: ${subStyle.color}; font-size: ${subStyle.size}em; text-shadow: 0 0 ${subStyle.width}px ${subStyle.border}, 0 0 ${subStyle.width}px ${subStyle.border}; }`
    document.head.appendChild(style)
    return () => { document.head.removeChild(style) }
  }, [subStyle])

  const openPopup = (p: typeof popup, side: 'left' | 'right' = 'right', anchor?: HTMLElement | null) => {
    if (popup === p) { setPopup(null) }
    else {
      setPopup(p)
      setPopupSide(side)
      if (anchor) {
        const r = anchor.getBoundingClientRect()
        setPopupPos(side === 'right'
          ? { right: Math.max(16, Math.round(window.innerWidth - r.right)) }
          : { left: Math.max(16, Math.round(r.left)) })
      }
    }
    setPanel(null)
    touch()
  }
  const openPanel = (p: typeof panel) => { setPanel(panel === p ? null : p); setPopup(null); touch() }

  // ---------- 触屏手势：双击快进 / 左右滑进度 / 左音量 / 右亮度 ----------
  const touchRef = useRef<{
    x: number; y: number; vol: number; bright: number; side: 'left' | 'right'
    dx: number; dy: number; mode: 'none' | 'seek' | 'vol' | 'bright'; lastTap: number; lastX: number
  } | null>(null)
  const onTouchStart = (e: RTouchEvent) => {
    if (e.touches.length !== 1) return
    const t = e.touches[0]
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
      x: t.clientX, y: t.clientY, vol: volRef.current, bright, side,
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
      const eng = engineRef.current
      if (!eng) return
      const next = volumeForDrag(s.vol, dy, span)
      eng.setMuted(false); eng.setVolume(next)
      volRef.current = next; mutedRef.current = false
      setMuted(false); setVolume(next)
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
    touch()
  }

  // ---------- 桌面点击：单击显隐控件，双击两侧快退/快进 10 秒、中间切换播放 ----------
  const onRootClick = (e: RMouseEvent) => {
    const target = e.target as HTMLElement | null
    if (target?.closest('button, input, select, textarea, label, .vh-player-popup, .vh-player-panel, .vp-progress, .vh-shortcuts, .vh-unlock, .vp-top, .vp-bottom')) return
    if (locked) return
    if (helpOpen) { setHelpOpen(false); return }
    if (popup) { setPopup(null); return }
    if (panel) { setPanel(null); return }
    const now = Date.now()
    const root = rootRef.current
    if (now - lastClickAt.current < 300 && root) {
      if (clickTimer.current !== null) { clearTimeout(clickTimer.current); clickTimer.current = null }
      lastClickAt.current = 0
      const rect = root.getBoundingClientRect()
      const zone = dblTapZone(e.clientX, rect.left, rect.width)
      if (zone === 'back') { skip(-10); showHud('« 后退 10 秒') }
      else if (zone === 'forward') { skip(10); showHud('前进 10 秒 »') }
      else toggle()
      return
    }
    lastClickAt.current = now
    clickTimer.current = window.setTimeout(() => {
      clickTimer.current = null
      setControls((c) => !c)
    }, 240)
  }

  // ---------- 进度条拖动 ----------
  const barMsFromX = (clientX: number): number => {
    const el = barRef.current
    if (!el || !dur) return 0
    const rect = el.getBoundingClientRect()
    return ratioFromClientX(clientX, rect.left, rect.width) * dur
  }
  const onBarDown = (e: RPointerEvent) => {
    e.stopPropagation()
    e.currentTarget.setPointerCapture?.(e.pointerId)
    const ms = barMsFromX(e.clientX)
    dragMsRef.current = ms
    setDragMs(ms)
    setControls(true)
  }
  const onBarMove = (e: RPointerEvent) => {
    if (!dur) return
    const ms = barMsFromX(e.clientX)
    setHoverMs(ms)
    if (dragMsRef.current !== null) { dragMsRef.current = ms; setDragMs(ms) }
  }
  const onBarUp = (e: RPointerEvent) => {
    if (dragMsRef.current === null) return
    e.stopPropagation()
    const ms = barMsFromX(e.clientX)
    dragMsRef.current = null
    setDragMs(null)
    seek(ms)
    touch()
  }
  const onBarLeave = () => { if (dragMsRef.current === null) setHoverMs(null) }

  const toggleFullscreen = () => {
    const eng = engineRef.current
    if (eng?.capabilities.nativeFullscreen) {
      const next = !isFs
      Promise.resolve(eng.setNativeFullscreen(next)).then(() => setIsFs(next)).catch(() => note('全屏切换失败'))
      return
    }
    const root = rootRef.current
    if (document.fullscreenElement) { void document.exitFullscreen(); return }
    if (root?.requestFullscreen) {
      const req = root.requestFullscreen()
      if (req && typeof req.catch === 'function') req.catch(() => note('当前环境不支持全屏'))
    } else note('当前环境不支持全屏')
  }
  const switchVariant = (step: number) => {
    if (variants.length < 2) { note('当前没有其它版本'); return }
    const i = Math.max(0, variants.findIndex((v) => v.id === state.itemId))
    const next = variants[(i + step + variants.length) % variants.length]
    if (next) { onSwitch?.(next); note(`切换到 ${next.name}`) }
  }

  const switchEpisode = (ep: LibraryItem) => {
    if (ep.id === state.itemId) { note('正在播放本集'); return }
    if (!onSwitch) { note('当前环境不支持切换剧集'); return }
    onSwitch(ep)
    note(`播放：第${episodeSeasonOf(ep)}季 第${episodeNoOf(ep)}集`)
  }

  // 打开播放列表时自动滚动到当前正在播放的一集
  useEffect(() => {
    if (panel !== 'playlist') return
    const t = window.setTimeout(() => {
      playlistRef.current?.querySelector('.vp-ep-item.current')?.scrollIntoView({ block: 'center' })
    }, 60)
    return () => clearTimeout(t)
  }, [panel])
  const applySpeed = (r: number) => {
    setSpeed(r)
    engineRef.current?.setRate(r)
  }
  const changeSpeed = (delta: number) => {
    const n = stepRate(speed, delta)
    applySpeed(n)
    note(`倍速 ${formatRate(n)}`)
  }
  const setVol = (delta: number) => {
    const eng = engineRef.current
    if (!eng) return
    const next = stepVolume(volRef.current, delta)
    eng.setMuted(false)
    eng.setVolume(next)
    volRef.current = next
    mutedRef.current = false
    setMuted(false)
    setVolume(next)
    note(`音量 ${Math.round(next * 100)}%`)
  }
  const toggleMute = () => {
    const eng = engineRef.current
    if (!eng) return
    const next = !mutedRef.current
    eng.setMuted(next)
    mutedRef.current = next
    setMuted(next)
    note(next ? '已静音' : '取消静音')
  }
  const onVolumeInput = (val: number) => {
    const eng = engineRef.current
    if (!eng) return
    eng.setMuted(false)
    eng.setVolume(val)
    if (mutedRef.current) { mutedRef.current = false; setMuted(false) }
    volRef.current = val
    setVolume(val)
  }

  // 播放页键盘操控（Windows 习惯）与 Android/TV 媒体键；输入框聚焦时不接管
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null
      if (t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA' || t.isContentEditable)) return
      const act: ShortcutAction | null = matchShortcut(e)
      if (!act) return
      e.preventDefault()
      switch (act) {
        case 'toggle': toggle(); break
        case 'seekBack': skip(-10); break
        case 'seekForward': skip(10); break
        case 'seekBigBack': skip(-60); break
        case 'seekBigForward': skip(60); break
        case 'volumeUp': setVol(0.1); break
        case 'volumeDown': setVol(-0.1); break
        case 'mute': {
          const next = !mutedRef.current
          engineRef.current?.setMuted(next)
          mutedRef.current = next; setMuted(next)
          note(next ? '已静音' : '取消静音')
          break
        }
        case 'fullscreen': toggleFullscreen(); break
        case 'speedUp': changeSpeed(0.25); break
        case 'speedDown': changeSpeed(-0.25); break
        case 'screenshot': screenshot(); break
        case 'subtitleBack': shiftCues(-0.5); break
        case 'subtitleForward': shiftCues(0.5); break
        case 'next': if (nextEp) switchEpisode(nextEp); else switchVariant(1); break
        case 'prev': if (prevEp) switchEpisode(prevEp); else switchVariant(-1); break
        case 'pip': void pip(); break
        case 'danmaku': setDmOn((x) => { note(x ? '弹幕已关闭' : '弹幕已开启'); return !x }); break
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
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [helpOpen, popup, panel, locked, variants, state.itemId, nextEp, prevEp])

  const fmtPos = dragMs ?? hoverMs ?? pos
  const shownMs = dragMs ?? pos
  const shownPct = dur > 0 ? clamp(shownMs / dur * 100, 0, 100) : 0
  const tipPct = dur > 0 && (hoverMs !== null || dragMs !== null) ? clamp(fmtPos / dur * 100, 0, 100) : null
  const chapterMarks = currentItem?.chapters?.length
    ? currentItem.chapters.filter((c) => c.start > 0 && dur > 0 && c.start * 1000 < dur).map((c) => clamp(c.start * 1000 / dur * 100, 0, 100))
    : []
  const subReady = subEnabled && (!!subLabel || subTracks.some((t) => t.selected))

  return (
    <div ref={rootRef} className={`vp-root ${controls ? 'ui-on' : 'ui-off'} ${locked ? 'is-locked' : ''} ${panel ? 'drawer-open' : ''} ${engineKind === 'mpv' && mpvShown ? 'is-mpv' : ''}`}
      onMouseMove={touch} onClick={onRootClick}
      onTouchStart={onTouchStart} onTouchMove={onTouchMove} onTouchEnd={onTouchEnd}>
      <video ref={ref} className={`vp-video ${engineKind === 'mpv' ? 'vp-video-off' : ''}`} playsInline />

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

      {hud && <div className="vp-hud">{hud}</div>}

      {!playing && !locked && !popup && !panel && !helpOpen && (
        <button className="vp-center-play" onClick={(e) => { e.stopPropagation(); toggle() }} aria-label="播放">
          <IconPlay size={34} />
        </button>
      )}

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

      {!locked && <div className="vp-top">
        <button className="vp-btn vp-glass" onClick={(e) => { e.stopPropagation(); onClose() }} aria-label="返回" title="返回 (Esc)">
          <IconChevronLeft size={24} />
        </button>
        <div className="vp-title">
          <strong>{currentItem && seriesEps.length > 0 ? playerTitleLabel(currentItem) : state.title}</strong>
          <span>
            {currentItem && seriesEps.length > 0
              ? episodeTitleOf(currentItem)
              : (variants.length > 1 ? `共 ${variants.length} 个资源` : '原画')}
            {isFs ? ' · 全屏' : ''}{engineKind === 'mpv' ? ' · mpv 原生内核' : ''}
          </span>
        </div>
        <div className="vp-top-right">
          <button className="vp-btn vp-glass" onClick={(e) => { e.stopPropagation(); void screenshot() }} aria-label="截图" title="截图 (S)"><IconCamera size={19} /></button>
          {engineKind !== 'mpv' && <button className="vp-btn vp-glass" onClick={(e) => { e.stopPropagation(); void pip() }} aria-label="画中画" title="画中画 (P)"><IconPip size={19} /></button>}
          <button className="vp-btn vp-glass" onClick={(e) => { e.stopPropagation(); openPopup('more', 'right', e.currentTarget) }} aria-label="更多" title="更多">
            <IconMore size={20} />
          </button>
        </div>
      </div>}

      {!locked && <div className="vp-bottom">
        <div ref={barRef} className={`vp-progress ${dragMs !== null ? 'drag' : ''}`}
          role="slider" aria-label="播放进度" aria-valuemin={0} aria-valuemax={Math.round(dur / 1000)} aria-valuenow={Math.round(shownMs / 1000)}
          onPointerDown={onBarDown} onPointerMove={onBarMove} onPointerUp={onBarUp} onPointerCancel={onBarUp}
          onPointerLeave={onBarLeave} onClick={(e) => e.stopPropagation()}>
          <div className="vp-progress-track">
            <div className="vp-progress-buffer" style={{ width: `${clamp(buffered * 100, 0, 100)}%` }} />
            <div className="vp-progress-played" style={{ width: `${shownPct}%` }} />
            {chapterMarks.map((m, i) => <span key={i} className="vp-progress-chapter" style={{ left: `${m}%` }} />)}
            <div className="vp-progress-thumb" style={{ left: `${shownPct}%` }} />
          </div>
          {tipPct !== null && <div className="vp-progress-tip" style={{ left: `${tipPct}%` }}>{fmtClock(fmtPos)}</div>}
        </div>
        <div className="vp-row">
          {/* 左侧顺序：⏮ 上一集 → ↺10 → ⏯ 播放/暂停 → +10 → ⏭ 下一集 → 当前/总时长 */}
          <div className="vp-group vp-transport">
            {seriesEps.length > 1 && (
              <button type="button" className={`vp-btn vp-prev-ep ${prevEp ? '' : 'is-dim'}`} aria-label="上一集" title={prevEp ? '上一集 (P)' : '已经是第一集'}
                onClick={(e) => { e.stopPropagation(); if (prevEp) switchEpisode(prevEp); else note('已经是第一集') }}>
                <span className="vp-flip-x"><IconNext size={20} /></span>
              </button>
            )}
            <button className="vp-btn vp-skip-btn" onClick={(e) => { e.stopPropagation(); skip(-10) }} aria-label="后退 10 秒" title="后退 10 秒 (←)">
              <IconBack10 size={22} />
            </button>
            <button className="vp-btn vp-btn-play" onClick={(e) => { e.stopPropagation(); toggle() }}
              aria-label={playing ? '暂停' : '播放'} title={playing ? '暂停 (Space)' : '播放 (Space)'}>
              {playing ? <IconPause size={26} /> : <IconPlay size={26} />}
            </button>
            <button className="vp-btn vp-skip-btn" onClick={(e) => { e.stopPropagation(); skip(10) }} aria-label="前进 10 秒" title="前进 10 秒 (→)">
              <IconForward10 size={22} />
            </button>
            {seriesEps.length > 1 && (
              <button type="button" className={`vp-btn vp-next-ep ${nextEp ? '' : 'is-dim'}`} aria-label="下一集" title={nextEp ? '下一集 (N)' : '已经是最后一集'}
                onClick={(e) => { e.stopPropagation(); if (nextEp) switchEpisode(nextEp); else note('已经是最后一集') }}>
                <IconNext size={20} />
              </button>
            )}
            {variants.length > 1 && seriesEps.length <= 1 && (
              <button className="vp-btn vp-btn-next" onClick={(e) => { e.stopPropagation(); switchVariant(1) }} aria-label="下一个资源" title="下一个资源">
                <IconNext size={20} />
              </button>
            )}
            <span className="vp-time">{fmtClock(shownMs)}<em>/</em>{fmtClock(dur)}</span>
          </div>
          {/* 右侧顺序：桌面条件渲染文字胶囊，移动端条件渲染紧凑图标组，避免双套 DOM 常驻 */}
          <div className="vp-group vp-group-right">
            {layout === 'desktop' ? (
              <>
                <button type="button" className={`vp-pill vp-dsk ${popup === 'speed' ? 'on' : ''}`} title="倍速 ( [ / ] )"
                  onClick={(e) => { e.stopPropagation(); openPopup('speed', 'right', e.currentTarget) }}>
                  {formatRate(speed)}
                </button>
                <button type="button" className={`vp-pill vp-dsk ${panel === 'video' ? 'on' : ''}`}
                  onClick={(e) => { e.stopPropagation(); openPanel('video') }}>视频</button>
                <button type="button" className={`vp-pill vp-dsk ${panel === 'audio' ? 'on' : ''}`}
                  onClick={(e) => { e.stopPropagation(); openPanel('audio') }}>音频</button>
                <button type="button" className={`vp-pill vp-dsk ${panel === 'subtitle' ? 'on' : ''}`}
                  onClick={(e) => { e.stopPropagation(); openPanel('subtitle') }}>字幕</button>
                <button type="button" className={`vp-pill vp-dsk vp-dm-pill ${panel === 'danmaku' ? 'on' : ''}`}
                  onClick={(e) => { e.stopPropagation(); openPanel('danmaku') }}>弹幕</button>
                {seriesEps.length > 1 && (
                  <button type="button" className={`vp-pill vp-dsk vp-playlist-pill ${panel === 'playlist' ? 'on' : ''}`}
                    title="播放列表 / 选集" onClick={(e) => { e.stopPropagation(); openPanel('playlist') }}>
                    选集
                  </button>
                )}
              </>
            ) : (
              <div className="vp-mob-tools">
                {seriesEps.length > 1 && (
                  <button type="button" className={`vp-btn vp-mob-ep ${panel === 'playlist' ? 'on' : ''}`}
                    onClick={(e) => { e.stopPropagation(); openPanel('playlist') }} aria-label="播放列表" title="播放列表（选集）">
                    <svg width="21" height="21" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true"><path d="M4 6h16M4 12h10M4 18h10" /><path d="M17 15l4 3-4 3z" fill="currentColor" stroke="none" /></svg>
                  </button>
                )}
                <button className={`vp-btn vp-mob ${subReady ? 'on' : ''}`} onClick={(e) => { e.stopPropagation(); openPanel('subtitle') }}
                  aria-label="字幕" title="字幕"><IconCc size={22} /></button>
                <button className="vp-chip vp-mob" onClick={(e) => { e.stopPropagation(); openPopup('speed') }} title="倍速 ( [ / ] )">
                  {formatRate(speed)}
                </button>
                <button className={`vp-btn vp-mob ${dmOn && danmaku.length ? 'on' : ''}`} onClick={(e) => { e.stopPropagation(); openPanel('danmaku') }}
                  aria-label="弹幕" title="弹幕 (D)"><IconDanmaku size={22} /></button>
              </div>
            )}
            {layout === 'desktop' && (
              <div className="vp-vol" data-open={volOpen ? '1' : '0'} onMouseLeave={() => setVolOpen(false)}>
                <button className="vp-btn"
                  onPointerDown={(e) => { if (e.pointerType === 'touch') { e.stopPropagation(); setVolOpen((v) => !v) } }}
                  onClick={(e) => { e.stopPropagation(); if ((e.nativeEvent as PointerEvent).pointerType === 'touch') return; toggleMute() }}
                  aria-label={muted ? '取消静音' : '静音'} aria-expanded={volOpen} title="音量 (M)">
                  {muted || volume === 0 ? <IconVolumeMute size={21} /> : <IconVolumeHigh size={21} />}
                </button>
                <div className="vp-vol-pop">
                  <input className="vp-vol-range" type="range" min={0} max={1} step={0.05}
                    value={muted ? 0 : volume} aria-label="音量滑条"
                    onChange={(e) => onVolumeInput(Number(e.target.value))} onClick={(e) => e.stopPropagation()} />
                </div>
              </div>
            )}
            {layout === 'desktop' && (
              <button type="button" className="vp-btn vp-dsk-more vp-dsk-only" onClick={(e) => { e.stopPropagation(); openPopup('more', 'right', e.currentTarget) }}
                aria-label="更多播放设置" title="更多（章节 / 版本 / 下载 / 快捷键）">
                <IconMore size={21} />
              </button>
            )}
            <button className="vp-btn vp-fullscreen-btn" onClick={(e) => { e.stopPropagation(); toggleFullscreen() }}
              aria-label={isFs ? '退出全屏' : '全屏'} title={isFs ? '退出全屏 (F)' : '全屏 (F)'}>
              {isFs ? <IconExitFullscreen size={21} /> : <IconFullscreen size={21} />}
            </button>
          </div>
        </div>
      </div>}

      {locked && <button className="vh-unlock" onClick={(e) => { e.stopPropagation(); setLocked(false) }}>
        <IconLock size={16} /> 点击解锁
      </button>}

      {popup && (
        <div className={`vh-player-popup vp-popup ${popupSide === 'left' ? 'vp-pop-left' : 'vp-pop-right'}`}
          style={popupSide === 'left' ? { left: popupPos.left ?? 24, right: 'auto' } : { right: popupPos.right ?? 24, left: 'auto' }}
          onClick={(e) => e.stopPropagation()}>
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
              onClick={() => { applySpeed(r); setPopup(null) }}>{r === speed ? '✓ ' : ''}{formatRate(r)}</button>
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
          <div className="vh-popup-head">更多</div>
          <button className="vh-popup-item" onClick={() => openPopup('chapters', popupSide)}>章节 / 跳过片头</button>
          {variants.length > 1 && <button className="vh-popup-item" onClick={() => switchVariant(1)}>切换资源版本（共 {variants.length} 个）</button>}
          <button className="vh-popup-item" onClick={() => openPanel('video')}>视频设置（比例 / 片头）</button>
          <button className="vh-popup-item" onClick={() => openPanel('audio')}>音频设置</button>
          <button className="vh-popup-item" onClick={() => openPanel('subtitle')}>字幕设置</button>
          <button className="vh-popup-item" onClick={() => openPanel('danmaku')}>弹幕设置（D）</button>
          <button className="vh-popup-item" onClick={() => { setPopup(null); setLocked(true) }}>锁定控制层</button>
          <button className="vh-popup-item" onClick={() => { setPopup(null); onDownload?.() }}>下载当前影片</button>
          <button className="vh-popup-item" onClick={() => { setPopup(null); setHelpOpen(true) }}>快捷键提示（?）</button>
        </>}
        </div>
      )}
      <input ref={subInput} type="file" accept=".srt,.vtt,.ass,.ssa" hidden
        onChange={(e) => { const f = e.target.files?.[0]; if (f) void loadSubtitle(f); e.target.value = '' }} />
      <input ref={dmInput} type="file" accept=".xml,.json" hidden
        onChange={(e) => { const f = e.target.files?.[0]; if (f) void loadDanmaku(f); e.target.value = '' }} />

      {panel && <div className="vh-player-panel vp-panel vp-drawer" onClick={(e) => e.stopPropagation()}>
        <div className="vh-panel-tabs vp-drawer-head">
          <div className="vp-drawer-top">
            <span className="vp-drawer-title">
              {panel === 'playlist' ? '播放列表' : panel === 'video' ? '视频' : panel === 'audio' ? '音频' : panel === 'subtitle' ? '字幕' : '弹幕'}
            </span>
            <button type="button" className="vh-panel-close vp-drawer-close" onClick={() => setPanel(null)} aria-label="关闭面板">✕</button>
          </div>
          <div className="vp-drawer-tabs">
            {seriesEps.length > 1 && <button type="button" className={panel === 'playlist' ? 'on' : ''} onClick={() => setPanel('playlist')}>播放列表</button>}
            {(['video', 'audio', 'subtitle', 'danmaku'] as const).map((p) => (
              <button key={p} type="button" className={panel === p ? 'on' : ''} onClick={() => setPanel(p)}>
                {p === 'video' ? '视频' : p === 'audio' ? '音频' : p === 'subtitle' ? '字幕' : '弹幕'}
              </button>
            ))}
          </div>
        </div>
        {panel === 'playlist' && <div ref={playlistRef} className="vp-playlist-body">
          {seriesEps.length > 0 ? seriesEps.map((ep) => {
            const cur = ep.id === state.itemId
            return (
              <button key={ep.id} type="button" className={`vp-ep-item ${cur ? 'current' : ''}`}
                title={playlistItemLabel(ep)}
                onClick={() => { switchEpisode(ep); setPanel(null) }}>
                <span className="vp-ep-item-text">{playlistItemLabel(ep)}</span>
                {cur && <span className="vp-ep-item-check" aria-hidden="true">✓</span>}
              </button>
            )
          }) : <div className="vh-panel-value">当前不是剧集或暂无可切换剧集</div>}
        </div>}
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
            <button className="wide" onClick={() => setIntroSec(Math.floor((engineRef.current?.currentTime() || 0) / 1000))}>使用当前时间</button></div>
          <div className="vh-panel-hint">片头秒数仅对本次播放生效；开启后进入片头区间会自动跳到该时间点。</div>
        </div>}
        {panel === 'audio' && <div className="vh-panel-body">
          <div className="vh-panel-label">选择音轨</div>
          {audioTracks.length > 0
            ? <div className="vp-track-list">
              {audioTracks.map((t) => (
                <button key={t.id} className={`vp-track ${t.selected ? 'on' : ''}`}
                  onClick={() => { engineRef.current?.selectAudio(t.id); note(`切换到 ${t.label}`) }}>
                  <span>{t.label}{t.codec ? <small> · {t.codec}{t.lang ? ` (${t.lang})` : ''}</small> : null}</span>
                  {t.selected && <span className="vp-ep-item-check">✓</span>}
                </button>
              ))}
            </div>
            : <div className="vh-panel-value">{engineKind === 'mpv' ? '正在读取音轨，或该视频没有其它音轨' : '由浏览器解码；Windows 客户端启用 mpv 内核后可切换内封音轨'}</div>}
          <div className="vh-panel-label">音频延迟</div>
          <div className="vh-stepper"><span>{audioDelay.toFixed(1)}</span>
            <button onClick={() => setAudioDelay((d) => Math.round((d - 0.1) * 10) / 10)}>−</button>
            <button onClick={() => setAudioDelay((d) => Math.round((d + 0.1) * 10) / 10)}>＋</button></div>
          <div className="vh-panel-hint">{engineKind === 'mpv' ? '音轨延迟当前为记录值；字幕延迟可直接生效。' : '浏览器无法对音轨单独延时，数值仅供记录。'}</div>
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
          <div className="vh-panel-label">选择字幕</div>
          <div className="vp-track-list">
            <button type="button" className={`vp-track ${!subEnabled || (!subLabel && !subTracks.some((t) => t.selected)) ? 'on' : ''}`}
              onClick={() => { engineRef.current?.selectSubtitle(0); engineRef.current?.setSubtitleEnabled(false); setSubEnabled(false) }}>
              <span>禁用</span>{!subEnabled || (!subLabel && !subTracks.some((t) => t.selected)) ? <span className="vp-ep-item-check">✓</span> : null}
            </button>
            {subLabel && (
              <button type="button" className={`vp-track ${subEnabled ? 'on' : ''}`}
                onClick={() => { const next = !subEnabled; setSubEnabled(next); engineRef.current?.setSubtitleEnabled(next) }}>
                <span>{subLabel}</span>{subEnabled ? <span className="vp-ep-item-check">✓</span> : null}
              </button>
            )}
            {subTracks.map((t) => {
              const on = t.selected && subEnabled
              return (
                <button type="button" className={`vp-track ${on ? 'on' : ''}`} key={t.id}
                  onClick={() => {
                    const eng = engineRef.current
                    if (on) { eng?.selectSubtitle(0); eng?.setSubtitleEnabled(false); setSubEnabled(false) }
                    else { eng?.selectSubtitle(t.id); eng?.setSubtitleEnabled(true); setSubEnabled(true) }
                  }}>
                  <span>{t.label}{t.external ? '（外挂）' : ''}</span>{on ? <span className="vp-ep-item-check">✓</span> : null}
                </button>
              )
            })}
            {currentItem?.subtitles?.map((tr) => (
              <button type="button" className="vp-track" key={tr.index} onClick={() => void loadServerSub(tr.index, tr.label)}>
                <span>☁ {tr.label}{tr.external ? '（外挂）' : ''}</span>
              </button>
            ))}
          </div>
          <div className="vh-panel-label">加载本地字幕</div>
          <button className="vp-track vp-load-local" onClick={() => subInput.current?.click()}>
            <span>{subLabel ? `更换本地字幕（当前 ${subLabel}）` : '加载本地字幕（SRT / VTT / ASS）…'}</span>
          </button>
          <div className="vh-panel-label">字幕延时 {subDelay.toFixed(1)}s</div>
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

import { useEffect, useMemo, useRef, useState } from 'react'
import type { CastMember, ClientConfig, LibraryItem, MediaServer } from './config'
import { fetchServerItemDetail, fetchServerPersonWorks, fetchServerSeriesEpisodes } from './connectors'
import { upgradeBackdropUrl } from './imageUrl'
import { PosterImg } from './PosterImg'
import PopupMenu from './PopupMenu'
import { fmtClock } from './playerControl'
import { isServerItem, serverIdOf, serverItemToLibraryItem } from './serverLibrary'
import {
  chunkEpisodeRanges, collectSeriesEpisodes, dedupSeasonEpisodes, episodeCaption, episodeNoOf, episodeSeasonOf,
  episodesInSeason, isSameSeries, mediaBadgesOf, playlistItemLabel, qualityTagOf, relatedItemsOf, seasonLabel, seasonListOf, seriesTitleOf,
} from './episodeUtil'

function fmtSize(n: number): string {
  if (!n) return '—'
  if (n > 1 << 30) return (n / (1 << 30)).toFixed(1) + ' GB'
  return (n / (1 << 20)).toFixed(0) + ' MB'
}

function fmtBitrate(bps?: number): string {
  if (!bps || bps <= 0) return ''
  if (bps >= 1_000_000) return `${(bps / 1_000_000).toFixed(1)} Mbps`
  return `${Math.round(bps / 1000)} kbps`
}

function fmtDurationShort(ms?: number): string {
  if (!ms || ms <= 0) return ''
  const mins = Math.max(1, Math.round(ms / 60_000))
  if (mins < 60) return `${mins}m`
  const h = Math.floor(mins / 60)
  const m = mins % 60
  return m > 0 ? `${h}h ${m}m` : `${h}h`
}


/** 单集 16:9 缩略图：thumb → backdrop → poster 逐级回退，全失败显示 VidHub 式深灰占位块 */
export function EpisodeThumb({ ep }: { ep: LibraryItem }) {
  const srcs = useMemo(() => {
    const list = [ep.thumb, ep.backdrop, ep.poster].map((s) => (s || '').trim()).filter(Boolean)
    return [...new Set(list)]
  }, [ep.thumb, ep.backdrop, ep.poster])
  const [idx, setIdx] = useState(0)
  useEffect(() => { setIdx(0) }, [ep.id])
  if (idx >= srcs.length) return <span className="vd-ep-noimg" aria-hidden="true">▶</span>
  return <img src={srcs[idx]} alt="" loading="lazy" onError={() => setIdx((i) => i + 1)} />
}

function CastAvatar({ member, silhouette = false }: { member: CastMember; silhouette?: boolean }) {
  const [failed, setFailed] = useState(false)
  useEffect(() => { setFailed(false) }, [member.image])
  if (member.image && !failed) {
    return (
      <div className="vh-cast-avatar vd-cast-photo">
        <img src={member.image} alt={member.name} loading="lazy" onError={() => setFailed(true)} />
      </div>
    )
  }
  if (silhouette) {
    return (
      <div className="vh-cast-avatar cvd-avatar-empty" aria-hidden="true">
        <svg viewBox="0 0 24 24" width="52%" height="52%" fill="currentColor">
          <circle cx="12" cy="8.5" r="4" />
          <path d="M4.5 20c.8-3.8 3.8-6 7.5-6s6.7 2.2 7.5 6" />
        </svg>
      </div>
    )
  }
  return <div className="vh-cast-avatar">{member.name.slice(0, 1)}</div>
}

export default function DetailView(props: {
  item: LibraryItem; items: LibraryItem[]; playback: ClientConfig['playback']
  servers?: MediaServer[]
  onEnrichItem?: (id: string, patch: Partial<LibraryItem>) => void
  onSeriesEpisodesLoaded?: (placeholderId: string, episodes: LibraryItem[]) => void
  onClose: () => void; onPlay: () => void; onPlayItem: (it: LibraryItem) => void
  onOpen: (i: LibraryItem) => void; onFavorite: () => void
  onMark?: (played: boolean) => void; notify?: (s: string) => void
}) {
  const { item, items, playback, servers, onEnrichItem, onSeriesEpisodesLoaded, onClose, onPlayItem, onOpen, onFavorite, onMark, notify } = props
  const isCuvee = typeof document !== 'undefined' && document.documentElement.dataset.theme === 'cuvee'
  const [fullOverview, setFullOverview] = useState(false)
  const [more, setMore] = useState(false)
  const [seasonMenuOpen, setSeasonMenuOpen] = useState(false)
  const [allEpsOpen, setAllEpsOpen] = useState(false)
  const [versionOpen, setVersionOpen] = useState(false)
  const [mediaInfoOpen, setMediaInfoOpen] = useState(false)
  const [mediaTab, setMediaTab] = useState<'video' | 'audio' | 'sub'>('video')
  const [activeActor, setActiveActor] = useState<CastMember | null>(null)
  const [actorBio, setActorBio] = useState('')
  const [actorRemoteWorks, setActorRemoteWorks] = useState<LibraryItem[]>([])
  const [actorLoading, setActorLoading] = useState(false)
  const [previewEp, setPreviewEp] = useState<LibraryItem | null>(null)
  const [cuveePage, setCuveePage] = useState<0 | 1>(0)
  const [cuveeTip, setCuveeTip] = useState<{ icon: string; text: string; anchor: 'fav' | 'watched' } | null>(null)
  const [enriched, setEnriched] = useState<Partial<LibraryItem> | null>(null)
  const [fetchedEps, setFetchedEps] = useState<LibraryItem[]>([])
  const [epsLoading, setEpsLoading] = useState(false)
  const epTrackRef = useRef<HTMLDivElement | null>(null)
  const cvdScrollRef = useRef<HTMLDivElement | null>(null)
  const snapLockRef = useRef(0)
  const tipTimerRef = useRef<number | undefined>(undefined)
  const showCuveeTip = (text: string, icon = '♡', anchor: 'fav' | 'watched' = 'fav') => {
    setCuveeTip({ icon, text, anchor })
    if (tipTimerRef.current) window.clearTimeout(tipTimerRef.current)
    tipTimerRef.current = window.setTimeout(() => setCuveeTip(null), 1800)
  }
  const snapCuveePage = (next: 0 | 1) => {
    const now = Date.now()
    if (now - snapLockRef.current < 380) return
    snapLockRef.current = now
    setCuveePage(next)
    if (next === 0 && cvdScrollRef.current) cvdScrollRef.current.scrollTop = 0
  }
  useEffect(() => () => { if (tipTimerRef.current) window.clearTimeout(tipTimerRef.current) }, [])
  useEffect(() => {
    setPreviewEp(null)
    setCuveePage(0)
    if (cvdScrollRef.current) cvdScrollRef.current.scrollTop = 0
    setVersionOpen(false)
    setMediaInfoOpen(false)
    setActiveActor(null)
    setMore(false)
  }, [item.id])

  const liveItem = useMemo<LibraryItem>(() => (enriched ? { ...item, ...enriched } : item), [item, enriched])

  // 打开 Emby/Jellyfin 影片详情时按需拉取演员信息（含头像与角色）及完整音视频流规格
  useEffect(() => {
    setEnriched(null)
    if (!isServerItem(item) || !servers?.length) return
    const needCast = !(item.castMembers && item.castMembers.length > 0)
    const needSpec = !item.mediaInfo || !item.size
    if (!needCast && !needSpec) return
    const sid = serverIdOf(item)
    const ms = servers.find((m) => m.id === sid)
    if (!ms?.token) return
    let cancelled = false
    const rawSeriesId = item.showId?.startsWith(`${item.sourceId}:`)
      ? item.showId.slice(item.sourceId.length + 1)
      : undefined
    void fetchServerItemDetail(ms, ms.token, item.path, rawSeriesId).then((res) => {
      if (cancelled || !res) return
      const patch: Partial<LibraryItem> = {}
      if (res.castMembers?.length) {
        patch.castMembers = res.castMembers
        patch.cast = res.castMembers.map((c) => c.name)
      }
      if (res.mediaInfo) patch.mediaInfo = res.mediaInfo
      if (res.size && res.size > 0 && !item.size) patch.size = res.size
      if (res.overview && !item.overview) patch.overview = res.overview
      if (Object.keys(patch).length) {
        setEnriched(patch)
        onEnrichItem?.(item.id, patch)
      }
    })
    return () => { cancelled = true }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [item.id])

  const isSeriesPlaceholder = liveItem.path.startsWith('series:')
  // Movie,Series 模式下，剧集在首页以 series:<id> 占位展示；打开详情页时按需拉取全部分集
  useEffect(() => {
    setFetchedEps([])
    setEpsLoading(false)
    if (!isServerItem(item) || !item.path.startsWith('series:') || !servers?.length) return
    const sid = serverIdOf(item)
    const ms = servers.find((m) => m.id === sid)
    if (!ms?.token) return
    const rawSeriesId = item.path.slice('series:'.length)
    if (!rawSeriesId) return
    let cancelled = false
    setEpsLoading(true)
    void fetchServerSeriesEpisodes(ms, ms.token, rawSeriesId)
      .then((list) => {
        if (cancelled) return
        const converted = list.map((v) => {
          if (!v.libraryName && item.libraryName) {
            v.libraryName = item.libraryName
            v.libraryOrder = item.libraryOrder
          }
          return serverItemToLibraryItem(ms, v)
        })
        setFetchedEps(converted)
        if (converted.length) onSeriesEpisodesLoaded?.(item.id, converted)
      })
      .catch(() => { /* 拉取失败保留当前状态 */ })
      .finally(() => { if (!cancelled) setEpsLoading(false) })
    return () => { cancelled = true }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [item.id])

  const episodes = useMemo(() => {
    const base = collectSeriesEpisodes(items, liveItem).filter((e) => !e.path.startsWith('series:'))
    if (base.length) return base
    return fetchedEps
  }, [items, liveItem, fetchedEps])
  const seasons = useMemo(() => seasonListOf(episodes), [episodes])
  const [season, setSeason] = useState(episodeSeasonOf(liveItem))
  const [rangeIdx, setRangeIdx] = useState(0)

  // 切换剧集/详情目标时同步季与所在 10 集分段，确保当前集始终可见
  useEffect(() => {
    const s = episodes.length > 0 ? episodeSeasonOf(item) : (item.season ?? seasons[0] ?? 1)
    setSeason(s)
    const se = dedupSeasonEpisodes(episodesInSeason(episodes, s), item.id)
    const pos = se.findIndex((e) => e.id === item.id)
    setRangeIdx(pos >= 0 ? Math.floor(pos / 10) : 0)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [item.id])

  const rawSeasonEps = useMemo(() => episodesInSeason(episodes, season), [episodes, season])
  const seasonEps = useMemo(() => dedupSeasonEpisodes(rawSeasonEps, liveItem.id), [rawSeasonEps, liveItem.id])
  const ranges = useMemo(() => chunkEpisodeRanges(seasonEps, 10), [seasonEps])
  const curRangeIdx = Math.min(rangeIdx, Math.max(0, ranges.length - 1))
  const shownEps = ranges.length > 1 ? (ranges[curRangeIdx]?.items || seasonEps) : seasonEps

  // 弹层内 Esc 优先只关闭二级浮层，不连带关掉整个详情页（捕获阶段拦截全局 Esc）
  useEffect(() => {
    if (!allEpsOpen && !seasonMenuOpen && !fullOverview && !versionOpen && !mediaInfoOpen && !activeActor && !more) return
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== 'Escape') return
      e.stopPropagation()
      e.preventDefault()
      if (fullOverview) setFullOverview(false)
      else if (versionOpen) setVersionOpen(false)
      else if (mediaInfoOpen) setMediaInfoOpen(false)
      else if (activeActor) setActiveActor(null)
      else if (more) setMore(false)
      else if (allEpsOpen) setAllEpsOpen(false)
      else if (seasonMenuOpen) setSeasonMenuOpen(false)
    }
    window.addEventListener('keydown', onKey, true)
    return () => window.removeEventListener('keydown', onKey, true)
  }, [allEpsOpen, seasonMenuOpen, fullOverview, versionOpen, mediaInfoOpen, activeActor, more])

  const fav = playback[liveItem.id]?.favorite
  const played = playback[liveItem.id]?.played
  const pbCur = playback[liveItem.id]
  const resumeSec = pbCur && !pbCur.played && pbCur.positionMs > 15_000
    ? Math.floor(pbCur.positionMs / 1000) : 0
  // 版本变体只针对同一部影片/同一集（支持同季同集多分辨率版本切换；同源不同 showId 的同名剧不混并）
  const curSeason = episodeSeasonOf(liveItem)
  const curEpNo = episodeNoOf(liveItem)
  const variants = useMemo(() => items.filter((i) => i.id === liveItem.id || (
    i.kind === liveItem.kind
    && (liveItem.kind === 'episode'
      ? (isSameSeries(i, liveItem) && episodeSeasonOf(i) === curSeason && episodeNoOf(i) === curEpNo)
      : seriesTitleOf(i) === seriesTitleOf(liveItem))
  )), [items, liveItem, curSeason, curEpNo])
  const related = useMemo(() => relatedItemsOf(items, liveItem, 12), [items, liveItem])
  const note = (s: string) => notify?.(s)
  const q = qualityTagOf(liveItem)
  const specBadges = useMemo(() => mediaBadgesOf(liveItem), [liveItem])
  const titleText = seriesTitleOf(liveItem)
  const epTag = liveItem.kind === 'episode' && !isSeriesPlaceholder
    ? `「${titleText}·${seasonLabel(episodeSeasonOf(liveItem))}·第${episodeNoOf(liveItem)}集」`
    : ''
  const overview = (liveItem.overview || '').replace(/^「[^」]+·第\s*\d+\s*季·第\s*\d+\s*集」\s*/, '')
  const genres = (liveItem.genres || []).slice(0, 4)
  const castMembers: CastMember[] = useMemo(() => {
    if (liveItem.castMembers?.length) return liveItem.castMembers
    return (liveItem.cast || []).map((name) => ({ name }))
  }, [liveItem.castMembers, liveItem.cast])

  const scrollEpTrack = (dir: -1 | 1) => {
    const el = epTrackRef.current
    if (el) el.scrollBy({ left: dir * Math.max(260, el.clientWidth * 0.8), behavior: 'smooth' })
  }

  const renderEpCard = (ep: LibraryItem, idx: number, inGrid = false) => {
    const isCur = ep.id === liveItem.id
    const p = playback[ep.id]
    const pct = p && p.durationMs > 0 ? Math.min(100, Math.max(0, (p.positionMs / p.durationMs) * 100)) : 0
    return (
      <button type="button" key={ep.id}
        className={`vd-ep-card${isCur ? ' active' : ''}${inGrid ? ' in-grid' : ''}`}
        title={`${playlistItemLabel(ep)}（点击播放）`}
        onClick={() => {
          setAllEpsOpen(false)
          setSeason(episodeSeasonOf(ep))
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

  const mi = liveItem.mediaInfo
  const bitrateText = fmtBitrate(mi?.bitrate)
  const defaultEp = useMemo<LibraryItem | null>(() => {
    if (!isSeriesPlaceholder && liveItem.kind === 'episode') return liveItem
    if (!episodes.length) return null
    let latest: LibraryItem | null = null
    let latestAt = 0
    for (const ep of episodes) {
      const p = playback[ep.id]
      if (p?.updatedAt && p.updatedAt > latestAt) {
        latestAt = p.updatedAt
        latest = ep
      }
    }
    if (latest) return latest
    return seasonEps.find((ep) => !playback[ep.id]?.played) || seasonEps[0] || episodes[0]
  }, [isSeriesPlaceholder, liveItem, episodes, seasonEps, playback])

  const seriesItem = useMemo(() => (
    liveItem.kind === 'episode'
      ? items.find((it) => isSameSeries(it, liveItem) && it.path.startsWith('series:'))
      : undefined
  ), [items, liveItem])
  const displayItem = previewEp || defaultEp || liveItem
  const displayMi = displayItem.mediaInfo || liveItem.mediaInfo
  const displayBitrate = fmtBitrate(displayMi?.bitrate)
  const displayDuration = fmtDurationShort(displayMi?.durationMs || playback[displayItem.id]?.durationMs || liveItem.mediaInfo?.durationMs)
  const displayYear = seriesItem?.year || displayItem.year || liveItem.year
  const displayYearDur = [displayYear ? String(displayYear) : '', displayDuration].filter(Boolean).join(' • ')
  const displayRating = seriesItem?.rating || liveItem.rating || displayItem.rating
  const displayGenres = (displayItem.genres?.length ? displayItem.genres : genres).slice(0, 4)
  const displayBadges = useMemo(() => {
    const b = mediaBadgesOf(displayItem)
    return b.length ? b : specBadges
  }, [displayItem, specBadges])
  const displayTitle = displayItem.kind === 'episode' && !displayItem.path.startsWith('series:')
    ? `${titleText} • S${episodeSeasonOf(displayItem)}:E${episodeNoOf(displayItem)}`
    : titleText
  const displayOverview = (displayItem.overview || overview || '').replace(/^「[^」]+·第\s*\d+\s*季·第\s*\d+\s*集」\s*/, '')
  const displaySubtitles = displayItem.subtitles?.length ? displayItem.subtitles : liveItem.subtitles
  // 点击演员时从 Emby/Jellyfin 实时拉取演员简介与该演员参演的全部电影/剧集（不局限于已打开过的本地缓存）
  useEffect(() => {
    setActorBio('')
    setActorRemoteWorks([])
    setActorLoading(false)
    if (!activeActor || !isServerItem(liveItem) || !servers?.length) return
    const sid = serverIdOf(liveItem)
    const ms = servers.find((m) => m.id === sid)
    if (!ms?.token) return
    let cancelled = false
    setActorLoading(true)
    void fetchServerPersonWorks(ms, ms.token, activeActor.name, activeActor.id)
      .then((res) => {
        if (cancelled || !res) return
        if (res.overview) setActorBio(res.overview)
        if (res.works.length) {
          setActorRemoteWorks(res.works.map((v) => serverItemToLibraryItem(ms, v)))
        }
      })
      .catch(() => { /* 失败时回退本地匹配 */ })
      .finally(() => { if (!cancelled) setActorLoading(false) })
    return () => { cancelled = true }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeActor?.id, activeActor?.name, liveItem.sourceId])

  const actorWorks = useMemo(() => {
    if (!activeActor) return { movies: [] as LibraryItem[], shows: [] as LibraryItem[] }
    const target = activeActor.name.trim().toLowerCase()
    const localMatched = items.filter((it) =>
      (it.cast || []).some((n) => n.trim().toLowerCase() === target)
      || (it.castMembers || []).some((c) => c.name.trim().toLowerCase() === target),
    )
    const localById = new Map(items.map((it) => [it.id, it]))
    const merged = [
      ...actorRemoteWorks.map((w) => localById.get(w.id) || w),
      ...localMatched,
    ]
    const seenMovie = new Set<string>()
    const seenShow = new Set<string>()
    const movies: LibraryItem[] = []
    const shows: LibraryItem[] = []
    for (const it of merged) {
      if (it.kind === 'movie') {
        const k = `${it.title.trim().toLowerCase()}|${it.year || ''}`
        if (seenMovie.has(k)) continue
        seenMovie.add(k)
        movies.push(it)
      } else {
        const k = seriesTitleOf(it).trim().toLowerCase()
        if (seenShow.has(k)) continue
        seenShow.add(k)
        shows.push(it)
      }
    }
    movies.sort((a, b) => (b.year || 0) - (a.year || 0))
    shows.sort((a, b) => (b.year || 0) - (a.year || 0))
    return { movies, shows }
  }, [activeActor, items, actorRemoteWorks])

  const heroBackdropUrl = useMemo(() => {
    const own = (liveItem.backdrop || '').trim()
    if (own && (!own.includes('/Images/Primary') || !isSameSeries)) return upgradeBackdropUrl(own)
    const seriesBd = items.find((it) => isSameSeries(it, liveItem) && it.backdrop && it.backdrop.includes('/Images/Backdrop'))?.backdrop
    return upgradeBackdropUrl(seriesBd || own || liveItem.poster)
  }, [liveItem, items])

  // Cuvee 详情页支持键盘上下键整页切换首屏 / 第二页
  useEffect(() => {
    if (!isCuvee) return
    if (fullOverview || versionOpen || mediaInfoOpen || activeActor || allEpsOpen || more) return
    const onKey = (e: KeyboardEvent) => {
      if ((e.key === 'ArrowDown' || e.key === 'PageDown') && cuveePage === 0) {
        e.preventDefault()
        snapCuveePage(1)
      } else if ((e.key === 'ArrowUp' || e.key === 'PageUp') && cuveePage === 1 && (cvdScrollRef.current?.scrollTop ?? 0) <= 2) {
        e.preventDefault()
        snapCuveePage(0)
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [isCuvee, cuveePage, fullOverview, versionOpen, mediaInfoOpen, activeActor, allEpsOpen, more])

  if (isCuvee) {
    const primaryPlayTarget = displayItem.path.startsWith('series:') && episodes.length ? episodes[0] : displayItem
    const pbPlay = playback[primaryPlayTarget.id]
    const playResumeSec = pbPlay && !pbPlay.played && pbPlay.positionMs > 15_000
      ? Math.floor(pbPlay.positionMs / 1000) : 0
    const versionSummary = [displayMi?.resolution || qualityTagOf(displayItem).short || q.short, displayBitrate, displayMi?.videoCodec, displayMi?.videoRange, displayMi?.audioCodec].filter(Boolean).join(' · ')
    const isShowItem = episodes.length > 0 || liveItem.kind === 'episode'
    const hasModalOpen = fullOverview || versionOpen || mediaInfoOpen || !!activeActor || allEpsOpen || more
    const handleCuveeWheel = (e: React.WheelEvent<HTMLDivElement>) => {
      if (hasModalOpen) return
      if (Math.abs(e.deltaX) > Math.abs(e.deltaY)) return
      if (cuveePage === 0 && e.deltaY > 8) {
        e.preventDefault()
        snapCuveePage(1)
      } else if (cuveePage === 1 && e.deltaY < -8 && (cvdScrollRef.current?.scrollTop ?? 0) <= 2) {
        e.preventDefault()
        snapCuveePage(0)
      }
    }
    const hasBlurModal = fullOverview || versionOpen
    return (
      <div className={`overlay detail-overlay vh-detail vd-root cvd-root${cuveePage === 1 ? ' is-scrolled is-page2' : ''}${hasBlurModal ? ' is-modal-blur' : ''}`} onWheel={handleCuveeWheel}>
        {heroBackdropUrl && (
          <img className="cvd-backdrop" src={heroBackdropUrl} alt="" decoding="async" />
        )}
        <div className="cvd-backdrop-scrim" aria-hidden="true" />
        <header className="cvd-topbar" data-tauri-drag-region>
          <button type="button" className="cvd-back-btn" onClick={onClose} aria-label="返回" title="返回 (Esc)">
            <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><polyline points="15 18 9 12 15 6" /></svg>
          </button>
          <span className="cvd-top-title">{titleText}</span>
          <span className="cvd-top-spacer" />
        </header>

        <div ref={cvdScrollRef} className="cvd-scroll">
          <div className="cvd-sheet">
            <div className="cvd-hero-bar">
              <div className="cvd-info">
                <h1 className="cvd-title">{displayTitle}</h1>
                <div className="cvd-meta">
                  {displayRating ? <span className="cvd-rating">★ {Number(displayRating).toFixed(1)}</span> : null}
                  {displayYearDur && <span>{displayYearDur}</span>}
                  {displayGenres.length > 0 && <span className="cvd-genres">{displayGenres.join(', ')}</span>}
                  {displayBadges.slice(0, 4).map((b) => (
                    <span key={`${b.kind}-${b.label}`} className="cvd-badge">{b.label}</span>
                  ))}
                </div>
                <p
                  className={`cvd-overview${displayOverview ? '' : ' is-empty'}`}
                  onClick={displayOverview ? () => setFullOverview(true) : undefined}
                  title={displayOverview ? '点击查看完整简介' : undefined}
                >
                  {displayOverview}
                </p>
              </div>

              <div className="cvd-actions">
                <div className="cvd-icon-row">
                  <div className="cvd-icon-slot">
                    {cuveeTip?.anchor === 'fav' && (
                      <div className="cvd-tip-pill">
                        <span className="cvd-tip-icon">{cuveeTip.icon}</span>
                        <span>{cuveeTip.text}</span>
                      </div>
                    )}
                    <button type="button" className={`cvd-circle-btn${fav ? ' active' : ''}`} title={fav ? '从收藏中移除' : '加入收藏'} aria-label="收藏"
                      onClick={() => { onFavorite(); showCuveeTip(fav ? '已从收藏中移除' : '已加入收藏', fav ? '♡' : '♥', 'fav') }}>
                      <svg viewBox="0 0 24 24" width="14" height="14" fill={fav ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                        <path d="M20.8 4.6a5.5 5.5 0 0 0-7.8 0L12 5.7l-1-1.1a5.5 5.5 0 0 0-7.8 7.8l1 1.1L12 21.3l7.8-7.8 1-1.1a5.5 5.5 0 0 0 0-7.8z" />
                      </svg>
                    </button>
                  </div>
                  <div className="cvd-icon-slot">
                    {cuveeTip?.anchor === 'watched' && (
                      <div className="cvd-tip-pill">
                        <span className="cvd-tip-icon">{cuveeTip.icon}</span>
                        <span>{cuveeTip.text}</span>
                      </div>
                    )}
                    <button type="button" className={`cvd-circle-btn${played ? ' active' : ''}`} title={played ? '标记为未观看' : '标记为已观看'} aria-label="已观看"
                      onClick={() => { onMark?.(!played); showCuveeTip(played ? '已标记为未观看' : '已标记为已观看', played ? '◌' : '✓', 'watched') }}>
                      <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.85" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                        <path d="M2 12s3.6-6.5 10-6.5S22 12 22 12s-3.6 6.5-10 6.5S2 12 2 12z" />
                        <circle cx="12" cy="12" r="3" />
                      </svg>
                    </button>
                  </div>
                  <button type="button" className="cvd-circle-btn" title="选择版本" aria-label="选择版本"
                    onClick={() => setVersionOpen(true)}>
                    <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" strokeWidth="1.85" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <rect x="4" y="4" width="11" height="11" rx="2.5" />
                      <path d="M9 19h8.5A2.5 2.5 0 0 0 20 16.5V9" />
                    </svg>
                  </button>
                  <div className="cvd-more-wrap">
                    <button type="button" className={`cvd-circle-btn${more ? ' active' : ''}`} title="更多" aria-label="更多"
                      onClick={() => setMore((v) => !v)}>
                      <svg viewBox="0 0 24 24" width="15" height="15" fill="currentColor" aria-hidden="true">
                        <circle cx="6" cy="12" r="1.5" /><circle cx="12" cy="12" r="1.5" /><circle cx="18" cy="12" r="1.5" />
                      </svg>
                    </button>
                    {more && <>
                      <div className="vd-menu-catch" onClick={() => setMore(false)} />
                      <div className="cvd-more-menu" role="menu">
                        <button type="button" onClick={() => { setMore(false); onFavorite(); showCuveeTip(fav ? '已从收藏中移除' : '已加入收藏', fav ? '♡' : '♥', 'fav') }}>
                          <span>{fav ? '♥' : '♡'}</span><span>{fav ? '取消收藏' : (isShowItem ? '收藏本剧' : '收藏本片')}</span>
                        </button>
                        <button type="button" onClick={() => { setMore(false); onMark?.(!played); showCuveeTip(played ? '已标记为未观看' : '已标记为已观看', played ? '◌' : '✓', 'watched') }}>
                          <span>👁</span><span>{played ? (isShowItem ? '将本剧标记为未观看' : '标记为未观看') : (isShowItem ? '将本剧标记为已观看' : '标记为已观看')}</span>
                        </button>
                        <button type="button" onClick={() => { setMore(false); setMediaTab('video'); setMediaInfoOpen(true) }}>
                          <span>ⓘ</span><span>查看媒体信息</span>
                        </button>
                        {episodes.length > 0 && (
                          <button type="button" onClick={() => { setMore(false); setAllEpsOpen(true) }}>
                            <span>▦</span><span>全部剧集</span>
                          </button>
                        )}
                      </div>
                    </>}
                  </div>
                </div>
                <button type="button" className="cvd-play-pill" onClick={() => onPlayItem(primaryPlayTarget)}>
                  <svg className="cvd-play-tri" viewBox="0 0 24 24" width="16" height="16" fill="currentColor" aria-hidden="true"><path d="M7 4.8v14.4c0 .8.9 1.3 1.6.9l11.2-7.2c.6-.4.6-1.4 0-1.8L8.6 3.9C7.9 3.5 7 4 7 4.8z" /></svg>
                  {epsLoading && isSeriesPlaceholder ? <span>加载剧集中…</span> : (playResumeSec > 0 ? <span>继续播放 {fmtClock(playResumeSec * 1000)}</span> : null)}
                </button>
              </div>
            </div>

            <div className="cvd-content">
            {episodes.length > 0 && (
              <section className="cvd-section">
                {seasons.length > 0 && (
                  <div className="cvd-seasons-block">
                    <h3 className="cvd-sec-title">共{seasons.length}季</h3>
                    <div className="cvd-season-pills">
                      {seasons.map((s) => (
                        <button type="button" key={s} className={`cvd-season-pill${s === season ? ' active' : ''}`}
                          onClick={() => {
                            setSeason(s)
                            setRangeIdx(0)
                            const nextSeasonEps = dedupSeasonEpisodes(episodesInSeason(episodes, s), liveItem.id)
                            setPreviewEp(nextSeasonEps[0] || null)
                            epTrackRef.current?.scrollTo({ left: 0 })
                          }}>
                          {s}
                        </button>
                      ))}
                    </div>
                  </div>
                )}
                <div className="cvd-sec-head">
                  <h3 className="cvd-sec-title">共{seasonEps.length}集</h3>
                  <button type="button" className="cvd-sec-more" onClick={() => setAllEpsOpen(true)}>全部</button>
                </div>
                <div className="cvd-ep-wrap">
                  <button type="button" className="cvd-track-arrow prev" onClick={() => scrollEpTrack(-1)} aria-label="上一页剧集">‹</button>
                  <div ref={epTrackRef} className="cvd-ep-track">
                    {seasonEps.map((ep, idx) => {
                      const isCur = ep.id === displayItem.id
                      const p = playback[ep.id]
                      const pct = p && p.durationMs > 0 ? Math.min(100, Math.max(0, (p.positionMs / p.durationMs) * 100)) : 0
                      return (
                        <button type="button" key={ep.id}
                          className={`cvd-ep-card${isCur ? ' active' : ''}`}
                          onMouseEnter={() => setPreviewEp(ep)}
                          onFocus={() => setPreviewEp(ep)}
                          onClick={() => { setPreviewEp(ep); setSeason(episodeSeasonOf(ep)); onOpen(ep); onPlayItem(ep) }}>
                          <div className="cvd-ep-thumb">
                            <EpisodeThumb ep={ep} />
                            {p?.played && <span className="vd-ep-played-mark">✓</span>}
                            {pct > 1 && pct < 97 && <span className="vd-ep-prog"><i style={{ width: `${pct}%` }} /></span>}
                          </div>
                          <div className="cvd-ep-cap">{episodeCaption(ep, idx)}</div>
                        </button>
                      )
                    })}
                  </div>
                  <button type="button" className="cvd-track-arrow next" onClick={() => scrollEpTrack(1)} aria-label="下一页剧集">›</button>
                </div>
              </section>
            )}

            {castMembers.length > 0 && (
              <section className="cvd-section">
                <div className="cvd-sec-head">
                  <h3 className="cvd-sec-title">演员<span className="cvd-count-pill">{castMembers.length}</span></h3>
                </div>
                <div className="cvd-cast-track">
                  {castMembers.map((c) => (
                    <button type="button" className="cvd-cast-card" key={`${c.name}-${c.role || ''}`} onClick={() => setActiveActor(c)}>
                      <CastAvatar member={c} silhouette />
                      <span className="cvd-cast-name" title={c.name}>{c.name}</span>
                      {c.role && <small className="cvd-cast-role" title={c.role}>{c.role}</small>}
                    </button>
                  ))}
                </div>
              </section>
            )}

            {related.length > 0 && (
              <section className="cvd-section">
                <div className="cvd-sec-head">
                  <h3 className="cvd-sec-title">同类推荐<span className="cvd-count-pill">{related.length}</span></h3>
                </div>
                <div className="cvd-related-track">
                  {related.map((it) => (
                    <button type="button" className="cvd-rel-card" key={it.id} onClick={() => onOpen(it)}>
                      <div className="cvd-rel-poster"><PosterImg it={it} landscape={false} /></div>
                      <div className="cvd-rel-title">{it.title}</div>
                      {it.year ? <div className="cvd-rel-year">{it.year}</div> : null}
                    </button>
                  ))}
                </div>
              </section>
            )}
            </div>
          </div>
        </div>

        {fullOverview && (
          <div className="cvd-blur-modal" role="dialog" aria-modal="true" onClick={() => setFullOverview(false)}>
            <button type="button" className="cvd-modal-close" onClick={() => setFullOverview(false)} aria-label="关闭">✕</button>
            <div className="cvd-overview-box" onClick={(e) => e.stopPropagation()}>
              <h2>{displayTitle}</h2>
              <p>{displayOverview}</p>
            </div>
          </div>
        )}

        {versionOpen && (
          <div className="cvd-blur-modal" role="dialog" aria-modal="true" onClick={() => setVersionOpen(false)}>
            <button type="button" className="cvd-modal-close" onClick={() => setVersionOpen(false)} aria-label="关闭">✕</button>
            <div className="cvd-version-box" onClick={(e) => e.stopPropagation()}>
              <h2>选择版本</h2>
              <div className="cvd-version-list">
                {variants.map((v) => {
                  const vmi = v.mediaInfo
                  const vq = qualityTagOf(v).short
                  const vBr = fmtBitrate(vmi?.bitrate)
                  const vRes = vmi?.resolution || vq || '默认版本'
                  const headLeft = vBr ? `${vRes} / ${vBr}` : vRes
                  const headRight = [vmi?.videoCodec, vmi?.videoRange, vmi?.audioCodec].filter(Boolean).join(' · ')
                  const mainLine = headRight ? `${headLeft}, ${headRight}` : headLeft
                  const vBadges = [vmi?.resolution || vq, vmi?.videoRange, vmi?.audioCodec, vmi?.container?.toUpperCase()].filter(Boolean) as string[]
                  const vSize = fmtSize(v.size)
                  const subMeta = [vSize !== '—' ? vSize : '', vBr].filter(Boolean).join(' · ')
                  const active = v.id === liveItem.id
                  return (
                    <button type="button" key={v.id} className={`cvd-version-item${active ? ' active' : ''}`}
                      onClick={() => { setVersionOpen(false); if (!active) onOpen(v) }}>
                      <div className="cvd-version-text">
                        <strong>{mainLine}</strong>
                        <div className="cvd-version-sub">
                          {vBadges.slice(0, 4).map((b) => <span key={b} className="cvd-version-badge">{b}</span>)}
                          {subMeta && <small>{subMeta}</small>}
                        </div>
                      </div>
                      {active && <span className="cvd-version-check">✓</span>}
                    </button>
                  )
                })}
              </div>
            </div>
          </div>
        )}

        {mediaInfoOpen && (
          <div className="cvd-mediainfo-page" role="dialog" aria-modal="true">
            <header className="cvd-topbar" data-tauri-drag-region>
              <button type="button" className="cvd-back-btn" onClick={() => setMediaInfoOpen(false)} aria-label="返回">
                <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><polyline points="15 18 9 12 15 6" /></svg>
              </button>
              <span className="cvd-top-title">媒体信息</span>
              <span className="cvd-top-spacer" />
            </header>
            <div className="cvd-mi-grid">
              <div className="cvd-mi-left">
                <div className="cvd-mi-poster"><PosterImg it={displayItem} landscape={false} /></div>
                <div className="cvd-mi-cap">{versionSummary || displayItem.name}</div>
                <div className="cvd-mi-sub">{fmtSize(displayItem.size || liveItem.size)}{displayMi?.container ? ` · ${displayMi.container.toUpperCase()}` : ''}</div>
              </div>
              <div className="cvd-mi-right">
                <div className="cvd-mi-tabs">
                  <button type="button" className={mediaTab === 'video' ? 'active' : ''} onClick={() => setMediaTab('video')}>视频</button>
                  <button type="button" className={mediaTab === 'audio' ? 'active' : ''} onClick={() => setMediaTab('audio')}>音轨</button>
                  <button type="button" className={mediaTab === 'sub' ? 'active' : ''} onClick={() => setMediaTab('sub')}>字幕</button>
                </div>
                {mediaTab === 'video' && (
                  <div className="cvd-mi-table">
                    <div><span>容器</span><strong>{displayMi?.container || '—'}</strong></div>
                    <div><span>编码</span><strong>{displayMi?.videoCodec || '—'}</strong></div>
                    <div><span>分辨率</span><strong>{displayMi?.width && displayMi?.height ? `${displayMi.width} × ${displayMi.height}` : (displayMi?.resolution || '—')}</strong></div>
                    <div><span>动态范围</span><strong>{displayMi?.videoRange || 'SDR'}</strong></div>
                    <div><span>色深</span><strong>{displayMi?.bitDepth ? `${displayMi.bitDepth} bit` : '—'}</strong></div>
                    <div><span>码率</span><strong>{displayBitrate || '—'}</strong></div>
                    <div><span>时长</span><strong>{displayDuration || '—'}</strong></div>
                    <div><span>文件大小</span><strong>{fmtSize(displayItem.size || liveItem.size)}</strong></div>
                    <div><span>文件名</span><strong>{displayItem.name}</strong></div>
                  </div>
                )}
                {mediaTab === 'audio' && (
                  <div className="cvd-mi-table">
                    <div><span>音频编码</span><strong>{displayMi?.audioCodec || '—'}</strong></div>
                    <div><span>声道布局</span><strong>{displayMi?.audioChannels || '—'}</strong></div>
                    <div><span>总码率</span><strong>{displayBitrate || '—'}</strong></div>
                  </div>
                )}
                {mediaTab === 'sub' && (
                  displaySubtitles?.length ? (
                    <div className="cvd-mi-table">
                      {displaySubtitles.map((s) => (
                        <div key={s.index}><span>轨 #{s.index}</span><strong>{s.label || s.lang || '字幕'}{s.external ? ' (外挂)' : ''}</strong></div>
                      ))}
                    </div>
                  ) : <div className="cvd-mi-empty">没有外挂/内封字幕信息</div>
                )}
              </div>
            </div>
          </div>
        )}

        {activeActor && (
          <div className="cvd-actor-page" role="dialog" aria-modal="true">
            <div className="cvd-actor-body">
              <div className="cvd-actor-head">
                <button type="button" className="cvd-back-btn cvd-actor-back" onClick={() => setActiveActor(null)} aria-label="返回">
                  <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><polyline points="15 18 9 12 15 6" /></svg>
                </button>
                <CastAvatar member={activeActor} silhouette />
                <div className="cvd-actor-meta">
                  <h2>{activeActor.name}</h2>
                  <p>{actorBio || (activeActor.role ? `饰 ${activeActor.role}` : '')}</p>
                </div>
              </div>
              {actorLoading && actorWorks.movies.length === 0 && actorWorks.shows.length <= 1 && (
                <div className="cvd-mi-empty">正在加载演员关联作品…</div>
              )}
              {actorWorks.movies.length > 0 && (
                <section className="cvd-section">
                  <div className="cvd-sec-head"><h3 className="cvd-sec-title">电影<span className="cvd-count-pill">{actorWorks.movies.length}</span></h3></div>
                  <div className="cvd-related-track">
                    {actorWorks.movies.map((m) => (
                      <button type="button" className="cvd-rel-card" key={m.id} onClick={() => { setActiveActor(null); onOpen(m) }}>
                        <div className="cvd-rel-poster"><PosterImg it={m} landscape={false} /></div>
                        <div className="cvd-rel-title">{m.title}</div>
                        {m.year ? <div className="cvd-rel-year">{m.year}</div> : null}
                      </button>
                    ))}
                  </div>
                </section>
              )}
              {actorWorks.shows.length > 0 && (
                <section className="cvd-section">
                  <div className="cvd-sec-head"><h3 className="cvd-sec-title">剧集<span className="cvd-count-pill">{actorWorks.shows.length}</span></h3></div>
                  <div className="cvd-related-track">
                    {actorWorks.shows.map((s) => (
                      <button type="button" className="cvd-rel-card" key={s.id} onClick={() => { setActiveActor(null); onOpen(s) }}>
                        <div className="cvd-rel-poster"><PosterImg it={s} landscape={false} /></div>
                        <div className="cvd-rel-title">{seriesTitleOf(s)}</div>
                        {s.year ? <div className="cvd-rel-year">{s.year}</div> : null}
                      </button>
                    ))}
                  </div>
                </section>
              )}
            </div>
          </div>
        )}

        {allEpsOpen && (
          <div className="vd-all-modal" role="dialog" aria-modal="true" aria-label={`${titleText} 剧集列表`}>
            <div className="vd-all-head">
              <button type="button" className="vd-top-btn" onClick={() => setAllEpsOpen(false)} aria-label="返回剧集列表">‹</button>
              <h2>{titleText} {seasonLabel(season)}</h2>
              <button type="button" className="vd-top-btn vd-all-close" onClick={() => setAllEpsOpen(false)} aria-label="关闭">✕</button>
            </div>
            {seasons.length > 1 && (
              <div className="vd-all-seasons">
                {seasons.map((s) => (
                  <button type="button" key={s} className={s === season ? 'vd-all-season active' : 'vd-all-season'}
                    onClick={() => setSeason(s)}>{seasonLabel(s)}</button>
                ))}
              </div>
            )}
            <div className="vd-all-grid">
              {seasonEps.map((ep, i) => renderEpCard(ep, i, true))}
            </div>
          </div>
        )}
      </div>
    )
  }

  return (
    <div className="overlay detail-overlay vh-detail vd-root">
      <div className="vh-detail-scroll vd-scroll">
        <div className="vh-detail-hero vd-hero">
          <div className="vh-detail-bg vd-bg" style={{ backgroundImage: `url(${heroBackdropUrl})` }} />
          <div className="vd-scrim" aria-hidden="true" />
          <div className="vh-detail-top vd-top">
            <button type="button" className="vd-top-btn" onClick={onClose} aria-label="返回" title="返回 (Esc)">‹</button>
            <span className="vh-spacer" />
            <button type="button" className="vd-top-btn" onClick={() => setMore(true)} aria-label="更多" title="更多">···</button>
          </div>
          <div className="vd-hero-grid">
            <div className="vd-left">
              <h1>{titleText}</h1>
              <button type="button" className="vh-play-big vd-play-pill" onClick={() => onPlayItem(isSeriesPlaceholder && episodes.length ? episodes[0] : liveItem)}>
                <span className="vd-play-tri">▶</span>
                <span>{epsLoading && isSeriesPlaceholder ? '加载剧集中…' : (resumeSec > 0 ? `继续播放 ${fmtClock(resumeSec * 1000)}` : '播放')}</span>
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
                {liveItem.rating ? <span className="vd-rating">★ {Number(liveItem.rating).toFixed(1)}</span> : null}
                {liveItem.year ? <span>{liveItem.year}</span> : null}
                {genres.length > 0 && <span className="vd-genres">{genres.join(',')}</span>}
              </div>
              <div className="vd-meta-sub">
                {episodes.length > 0 ? `共${Math.max(1, seasons.length)}季` : isSeriesPlaceholder ? (epsLoading ? '剧集加载中…' : '剧集') : liveItem.kind === 'episode' ? '单集' : '电影'}
                {` · ${fmtSize(liveItem.size)}`}
                {bitrateText ? ` · ${bitrateText}` : ''}
                {!specBadges.length && q.short ? ` · ${q.short}` : ''}
              </div>
              {specBadges.length > 0 && (
                <div className="vd-spec-badges" aria-label="媒体规格">
                  {specBadges.map((b) => (
                    <span key={`${b.kind}-${b.label}`} className={`vd-spec-badge is-${b.kind}`}>{b.label}</span>
                  ))}
                </div>
              )}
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
                    <span>{seasonLabel(season)}</span><span className="vd-season-caret">▾</span>
                  </button>
                  <span className="vd-ep-count">共 {seasonEps.length} 集</span>
                  {seasonMenuOpen && <>
                    <div className="vd-menu-catch" onClick={() => setSeasonMenuOpen(false)} />
                    <div className="vd-season-menu" role="menu" aria-label="选择季">
                      {seasons.map((s) => (
                        <button type="button" role="menuitemradio" aria-checked={s === season} key={s}
                          className={s === season ? 'vd-season-opt active' : 'vd-season-opt'}
                          onClick={() => { setSeason(s); setRangeIdx(0); setSeasonMenuOpen(false); epTrackRef.current?.scrollTo({ left: 0 }) }}>
                          <span>{seasonLabel(s)}</span>{s === season ? <span className="vd-opt-check">✓</span> : null}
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
              {variants.map((v) => {
                const vq = qualityTagOf(v).short
                const vLabel = [vq, fmtSize(v.size) !== '—' ? fmtSize(v.size) : '', v.name].filter(Boolean).join(' · ')
                return (
                  <button type="button" className={v.id === liveItem.id ? 'chip active' : 'chip'} key={v.id} onClick={() => onOpen(v)}>
                    {vLabel}
                  </button>
                )
              })}
            </div>
          </>}

          {castMembers.length > 0 && <>
            <h3>演职人员</h3>
            <div className="row-scroll vd-cast-row" style={{ padding: 0 }}>
              {castMembers.map((c) => (
                <div className="vh-cast vd-cast-card" key={`${c.name}-${c.role || ''}`}>
                  <CastAvatar member={c} />
                  <span className="vd-cast-name" title={c.name}>{c.name}</span>
                  {c.role && <small className="vd-cast-role" title={c.role}>{c.role}</small>}
                </div>
              ))}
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
            <div className="vh-file-info">
              <div>名称：{liveItem.name}</div>
              <div>路径：{liveItem.path}</div>
              <div>大小：{fmtSize(liveItem.size)}</div>
              {mi?.width && mi?.height ? <div>分辨率：{mi.width} × {mi.height}{mi.resolution ? `（${mi.resolution}）` : ''}</div> : null}
              {(mi?.videoCodec || mi?.videoRange || mi?.bitDepth) ? (
                <div>视频：{[mi.videoCodec, mi.videoRange, mi.bitDepth ? `${mi.bitDepth}bit` : ''].filter(Boolean).join(' · ')}</div>
              ) : null}
              {(mi?.audioCodec || mi?.audioChannels) ? (
                <div>音频：{[mi.audioCodec, mi.audioChannels].filter(Boolean).join(' · ')}</div>
              ) : null}
              {bitrateText ? <div>码率：{bitrateText}</div> : null}
              {mi?.container ? <div>封装：{mi.container}</div> : null}
            </div>
          </details>
        </div>
      </div>

      {allEpsOpen && (
        <div className="vd-all-modal" role="dialog" aria-modal="true" aria-label={`${titleText} 剧集列表`}>
          <div className="vd-all-head">
            <button type="button" className="vd-top-btn" onClick={() => setAllEpsOpen(false)} aria-label="返回剧集列表">‹</button>
            <h2>{titleText} {seasonLabel(season)}</h2>
            <button type="button" className="vd-top-btn vd-all-close" onClick={() => setAllEpsOpen(false)} aria-label="关闭">✕</button>
          </div>
          {seasons.length > 1 && (
            <div className="vd-all-seasons">
              {seasons.map((s) => (
                <button type="button" key={s} className={s === season ? 'vd-all-season active' : 'vd-all-season'}
                  onClick={() => setSeason(s)}>{seasonLabel(s)}</button>
              ))}
            </div>
          )}
          <div className="vd-all-grid">
            {seasonEps.map((ep, i) => renderEpCard(ep, i, true))}
          </div>
        </div>
      )}
      {fullOverview && <div className="modal" onClick={() => setFullOverview(false)}><div className="modal-card"><h3>剧情简介</h3><p>{liveItem.overview}</p></div></div>}
      {more && <PopupMenu onClose={() => setMore(false)} items={[
        { label: '下载', icon: '↓', onClick: () => note('离线下载请使用 Windows / Android 客户端') },
        { label: '标记为已观看', icon: '⚑', onClick: () => onMark?.(true) },
        { label: '标记为未观看', icon: '⚐', onClick: () => onMark?.(false) },
      ]} />}
    </div>
  )
}

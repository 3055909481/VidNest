import { useEffect, useMemo, useRef, useState } from 'react'
import type { CastMember, ClientConfig, LibraryItem, MediaServer } from './config'
import { fetchServerItemDetail, fetchServerSeriesEpisodes } from './connectors'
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

function backdropOf(it: LibraryItem): string {
  return upgradeBackdropUrl(it.backdrop || it.poster)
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

function CastAvatar({ member }: { member: CastMember }) {
  const [failed, setFailed] = useState(false)
  useEffect(() => { setFailed(false) }, [member.image])
  if (member.image && !failed) {
    return (
      <div className="vh-cast-avatar vd-cast-photo">
        <img src={member.image} alt={member.name} loading="lazy" onError={() => setFailed(true)} />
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
  const [fullOverview, setFullOverview] = useState(false)
  const [more, setMore] = useState(false)
  const [seasonMenuOpen, setSeasonMenuOpen] = useState(false)
  const [allEpsOpen, setAllEpsOpen] = useState(false)
  const [enriched, setEnriched] = useState<Partial<LibraryItem> | null>(null)
  const [fetchedEps, setFetchedEps] = useState<LibraryItem[]>([])
  const [epsLoading, setEpsLoading] = useState(false)
  const epTrackRef = useRef<HTMLDivElement | null>(null)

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

  return (
    <div className="overlay detail-overlay vh-detail vd-root">
      <div className="vh-detail-scroll vd-scroll">
        <div className="vh-detail-hero vd-hero">
          <div className="vh-detail-bg vd-bg" style={{ backgroundImage: `url(${backdropOf(liveItem)})` }} />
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

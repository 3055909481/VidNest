import { useEffect, useMemo, useRef, useState } from 'react'
import type { ClientConfig, LibraryItem } from './config'
import { upgradeBackdropUrl } from './imageUrl'
import { PosterImg } from './PosterImg'
import PopupMenu from './PopupMenu'
import { fmtClock } from './playerControl'
import {
  chunkEpisodeRanges, collectSeriesEpisodes, episodeCaption, episodeNoOf, episodeSeasonOf,
  episodesInSeason, playlistItemLabel, qualityTagOf, seasonListOf, seriesTitleOf,
} from './episodeUtil'

function fmtSize(n: number): string {
  if (!n) return '—'
  if (n > 1 << 30) return (n / (1 << 30)).toFixed(1) + ' GB'
  return (n / (1 << 20)).toFixed(0) + ' MB'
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

export default function DetailView(props: {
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

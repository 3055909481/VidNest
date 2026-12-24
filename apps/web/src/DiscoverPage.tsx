// 发现页：借鉴 LinPlayer「发现页/聚合视图」与 NipaPlay「番剧管理」，
// 全部基于本地媒体库与观看记录，不依赖外部榜单 API。
import { useMemo, useState } from 'react'
import type { LibraryItem } from './config'
import { buildDiscover, DISCOVER_TABS, tabItems, type DiscoverTab, type PlaybackMap } from './discover'
import { upgradeBackdropUrl, upgradePosterUrl } from './imageUrl'

interface Props {
  items: LibraryItem[]
  playback: PlaybackMap
  onOpen: (it: LibraryItem) => void
  onPlay: (it: LibraryItem) => void
  onSearch: () => void
  onAdd: () => void
}

function posterOf(it: LibraryItem): string {
  return it.backdrop ? upgradeBackdropUrl(it.backdrop) : upgradePosterUrl(it.poster)
}

export default function DiscoverPage({ items, playback, onOpen, onPlay, onSearch, onAdd }: Props) {
  const [tab, setTab] = useState<DiscoverTab>('推荐')
  const data = useMemo(() => buildDiscover(items, playback), [items, playback])
  const list = tabItems(data, tab)
  const pick = data.pick

  const card = (it: LibraryItem) => (
    <button className="poster-card" key={it.id} onClick={() => onOpen(it)}>
      <div className="poster-box">
        {posterOf(it) ? <img src={posterOf(it)} alt={it.title} loading="lazy" /> : <div className="poster-fallback">{it.title.slice(0, 2)}</div>}
        {it.rating ? <span className="poster-rating">★ {Number(it.rating).toFixed(1)}</span> : null}
      </div>
      <div className="poster-title">{it.title}</div>
      <div className="poster-sub">{it.year || (it.kind === 'episode' ? '剧集' : '')}</div>
    </button>
  )

  return (
    <div className="vh-discover">
      <div className="vh-discover-head">
        <h2>发现</h2>
        <div className="vh-segmented" role="tablist">
          {DISCOVER_TABS.map((t) => (
            <button key={t} role="tab" aria-selected={tab === t} className={tab === t ? 'on' : ''} onClick={() => setTab(t)}>{t}</button>
          ))}
        </div>
        <button className="vh-circle" onClick={onSearch} aria-label="搜索">⌕</button>
      </div>

      {tab === '推荐' && (
        <>
          {pick ? (
            <section className="vh-discover-hero" style={{ backgroundImage: `url(${posterOf(pick)})` }}>
              <div>
                <span className="vh-discover-kicker">今日推荐</span>
                <h1>{pick.title}</h1>
                <p>{pick.overview || '来自你的媒体库，点击查看详情与播放。'}</p>
                <div className="vh-discover-stats">
                  <div className="vh-discover-stat"><b>{data.counts.total}</b><small>媒体库影片</small></div>
                  <div className="vh-discover-stat"><b>{data.counts.watched}</b><small>已观看</small></div>
                  <div className="vh-discover-stat"><b>{data.counts.favorites}</b><small>收藏</small></div>
                </div>
                <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
                  <button className="primary" onClick={() => onPlay(pick)}>▶ 立即播放</button>
                  <button className="ghost" onClick={() => onOpen(pick)}>查看详情</button>
                </div>
              </div>
            </section>
          ) : (
            <div className="empty-hint">
              <div>媒体库还没有影片，添加存储或影视服务器后，这里会自动生成推荐。</div>
              <button className="link" onClick={onAdd}>添加存储</button>
            </div>
          )}

          {data.continueWatching.length > 0 && (
            <section className="vh-discover-section">
              <h3>继续观看</h3>
              <div className="row-scroll" style={{ paddingLeft: 0, paddingRight: 0 }}>
                {data.continueWatching.slice(0, 8).map((it) => {
                  const p = playback[it.id]
                  const pct = p && p.durationMs ? Math.min(95, p.positionMs / p.durationMs * 100) : 0
                  return (
                    <button className="vh-continue" key={it.id} onClick={() => onPlay(it)}>
                      <div className="vh-continue-box" style={{ backgroundImage: `url(${posterOf(it)})` }}>
                        <span className="vh-play-badge">▶</span>
                        <div className="vh-continue-bar"><i style={{ width: `${pct}%` }} /></div>
                      </div>
                      <div className="vh-continue-info"><strong>{it.title}</strong><small>{it.year || it.name}</small></div>
                    </button>
                  )
                })}
              </div>
            </section>
          )}

          {data.recent.length > 0 && (
            <section className="vh-discover-section">
              <h3>最近添加</h3>
              <div className="grid">{data.recent.slice(0, 12).map(card)}</div>
            </section>
          )}

          {data.genres.map((g) => (
            <section className="vh-discover-section" key={g.label}>
              <h3>{g.label}</h3>
              <div className="row-scroll" style={{ paddingLeft: 0, paddingRight: 0 }}>{g.items.map(card)}</div>
            </section>
          ))}
        </>
      )}

      {tab !== '推荐' && (
        list.length ? <div className="grid">{list.map(card)}</div> : (
          <div className="empty-hint">
            {tab === '收藏' ? '还没有收藏：在详情页点「收藏」后这里会显示。'
              : tab === '观看历史' ? '还没有观看记录：播放影片后这里会显示。'
                : '媒体库没有带评分的影片，影视服务器的元数据会补充评分。'}
          </div>
        )
      )}
    </div>
  )
}

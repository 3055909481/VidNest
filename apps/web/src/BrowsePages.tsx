import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react'
import { type ClientConfig, type LibraryItem, type MediaServer } from './config'
import { PosterImg } from './PosterImg'

export function sectionTitle(section: string | null, sections: { id: string; label: string }[]): string {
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
export function ScrollRow({ className = 'row-scroll', children }: { className?: string; children: ReactNode }) {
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

// ---------- 分区全量 ----------

export function SectionGrid(props: {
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

export function SearchPage(props: {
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

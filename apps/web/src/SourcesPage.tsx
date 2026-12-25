import { useState } from 'react'
import type { FileSource, LibraryItem } from './config'
import BrandLogo from './BrandLogo'
import PopupMenu, { type MenuItem } from './PopupMenu'

export type SourceRefreshItem = { status: 'loading' | 'done' | 'error'; text: string; updatedAt: number; progress?: number }

export default function SourcesPage(props: {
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

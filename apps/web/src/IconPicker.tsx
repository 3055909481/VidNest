// 服务器图标选择器：从可配置的 Emby 图标库（Emby-icon-collection / Fileball 图标包 JSON）搜索选择，
// 或直接粘贴自定义图标地址；支持增删图标源并持久化到本机。
import { useEffect, useMemo, useRef, useState } from 'react'
import type { ServerKind } from './storageCatalog'
import { BrandLogoView } from './BrandLogo'
import {
  alternateIconUrl, loadIconPack, loadIconSources, resetIconSources, saveIconSources,
  type IconPackEntry, type IconPackInfo, type IconSource,
} from './iconPacks'

/** 单个图标缩略图：ghfast 图标失败时自动换 raw 直连重试，选中时回传实际可用地址 */
function IconChoice({ entry, active, onPick }: { entry: IconPackEntry; active: boolean; onPick: (url: string) => void }) {
  const alt = useMemo(() => alternateIconUrl(entry.url), [entry.url])
  const [src, setSrc] = useState(entry.url)
  const [failed, setFailed] = useState(false)
  const triedRef = useRef(false)
  return (
    <button
      type="button"
      className={`icon-cell ${active ? 'active' : ''}`}
      title={`${entry.name}\n${entry.url}`}
      onClick={() => onPick(src)}
    >
      <span className="icon-cell-img">
        {failed
          ? <span className="icon-cell-broken">!</span>
          : <img src={src} alt="" loading="lazy" draggable={false}
              onError={() => {
                if (alt && !triedRef.current) { triedRef.current = true; setSrc(alt) }
                else setFailed(true)
              }} />}
      </span>
      <span className="icon-cell-name">{entry.name}</span>
    </button>
  )
}

export default function IconPicker({ value, kind, onPick, onClose }: {
  value: string
  kind: ServerKind
  onPick: (url: string) => void
  onClose: () => void
}) {
  const [sources, setSources] = useState<IconSource[]>(() => loadIconSources())
  const [active, setActive] = useState(0)
  const [pack, setPack] = useState<IconPackInfo | null>(null)
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState('')
  const [query, setQuery] = useState('')
  const [custom, setCustom] = useState(value || '')
  const [adding, setAdding] = useState(false)
  const [newName, setNewName] = useState('')
  const [newUrl, setNewUrl] = useState('')
  const [reloadKey, setReloadKey] = useState(0)

  const current = sources[Math.min(active, Math.max(0, sources.length - 1))]

  useEffect(() => {
    let alive = true
    if (!current) { setPack(null); return }
    setLoading(true); setError(''); setPack(null)
    loadIconPack(current.url)
      .then((p) => { if (alive) setPack(p) })
      .catch((e) => { if (alive) setError(String((e as Error)?.message || e)) })
      .finally(() => { if (alive) setLoading(false) })
    return () => { alive = false }
  }, [current?.url, reloadKey])

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') onClose() }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [onClose])

  const icons = useMemo(() => {
    const list = pack?.icons || []
    const q = query.trim().toLowerCase()
    return q ? list.filter((i) => i.name.toLowerCase().includes(q) || i.url.toLowerCase().includes(q)) : list
  }, [pack, query])

  const updateSources = (list: IconSource[], nextActive = active) => {
    setSources(list)
    saveIconSources(list)
    setActive(Math.max(0, Math.min(nextActive, list.length - 1)))
  }

  const addSource = () => {
    const url = newUrl.trim()
    if (!/^https?:\/\//i.test(url)) { setError('图标源地址需为 http(s) URL（Fileball / Emby 图标包 JSON）'); return }
    const name = newName.trim() || `自定义图标源 ${sources.length + 1}`
    const list = [...sources.filter((s) => s.url !== url), { name, url }]
    updateSources(list, list.length - 1)
    setNewName(''); setNewUrl(''); setAdding(false); setError('')
  }

  const removeSource = () => {
    if (!current || sources.length <= 1) return
    const list = sources.filter((_, i) => i !== active)
    updateSources(list, Math.min(active, list.length - 1))
  }

  const applyCustom = () => {
    const url = custom.trim()
    if (!/^(https?:\/\/|data:image\/)/i.test(url)) { setError('请填写图片地址（http/https 或 data:image）'); return }
    onPick(url)
    onClose()
  }

  return (
    <div className="icon-picker-mask"
      onMouseDown={(e) => { if (e.target === e.currentTarget) onClose() }}
      onKeyDown={(e) => { if (e.key === 'Enter' && (e.target as HTMLElement | null)?.tagName === 'INPUT') e.preventDefault() }}>
      <div className="icon-picker vh-subpage" role="dialog" aria-modal="true" aria-label="选择服务器图标">
        <header className="icon-picker-head">
          <div>
            <h3>选择服务器图标</h3>
            <small>图标来源可配置：选择 Emby 图标库，或粘贴自定义图片地址</small>
          </div>
          <button type="button" className="icon-picker-x" onClick={onClose} aria-label="关闭">✕</button>
        </header>

        <div className="icon-picker-current">
          <BrandLogoView brand={kind} src={value} size={44} />
          <div className="icon-picker-cur-info">
            <strong>{value ? '当前自定义图标' : '当前使用默认品牌图标'}</strong>
            <small title={value}>{value || '从下方图标库选择，或使用自定义地址'}</small>
          </div>
          {value && <button type="button" className="icon-mini-btn" onClick={() => onPick('')}>恢复默认</button>}
        </div>

        <div className="icon-source-bar">
          <label className="icon-source-label">图标来源</label>
          <select className="icon-source-select" value={active} onChange={(e) => setActive(Number(e.target.value))}>
            {sources.map((s, i) => <option key={s.url} value={i}>{s.name}</option>)}
          </select>
          <button type="button" className="icon-mini-btn" onClick={() => setAdding((v) => !v)}>{adding ? '取消' : '＋ 添加来源'}</button>
          <button type="button" className="icon-mini-btn" onClick={() => setReloadKey((k) => k + 1)} disabled={loading}>{loading ? '加载中…' : '重新加载'}</button>
          <button type="button" className="icon-mini-btn" title="恢复 Emby-icon-collection 默认图标源"
            onClick={() => { const def = resetIconSources(); setSources(def); setActive(0); setReloadKey((k) => k + 1) }}>重置默认</button>
          {sources.length > 1 && <button type="button" className="icon-mini-btn danger" onClick={removeSource}>删除当前源</button>}
        </div>

        {adding && (
          <div className="icon-source-add">
            <input className="srv-input" placeholder="来源名称（选填，如 我的图标库）" value={newName} onChange={(e) => setNewName(e.target.value)} />
            <input className="srv-input" placeholder="图标包 JSON 地址（https://.../tubiao.json）" value={newUrl} spellCheck={false}
              onChange={(e) => setNewUrl(e.target.value)} />
            <button type="button" className="primary icon-mini-btn" onClick={addSource}>保存并使用</button>
          </div>
        )}

        <div className="icon-picker-search">
          <input className="srv-input" placeholder="搜索图标名（如 Emby、Netflix、猫…）" value={query} onChange={(e) => setQuery(e.target.value)} />
          {pack && <span className="icon-pack-meta">{pack.name} · {pack.icons.length} 个图标{query.trim() ? ` · 匹配 ${icons.length}` : ''}</span>}
        </div>

        {error && <div className="form-error icon-picker-err">{error}</div>}

        <div className="icon-pack-scroll">
          {loading && <div className="icon-pack-state">正在加载图标库…</div>}
          {!loading && !error && icons.length === 0 && <div className="icon-pack-state">没有匹配「{query.trim()}」的图标</div>}
          {!loading && !error && icons.length > 0 && (
            <div className="icon-pack-grid">
              {icons.slice(0, 300).map((entry) => (
                <IconChoice key={entry.url} entry={entry} active={entry.url === value}
                  onPick={(url) => { onPick(url); onClose() }} />
              ))}
            </div>
          )}
        </div>

        <div className="icon-custom-row">
          <input className="srv-input" placeholder="或粘贴自定义图标地址：https://.../icon.png" value={custom} spellCheck={false}
            onChange={(e) => setCustom(e.target.value)} />
          <button type="button" className="primary icon-mini-btn" onClick={applyCustom}>使用该地址</button>
        </div>
      </div>
    </div>
  )
}

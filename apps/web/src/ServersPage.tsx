// 影视服务器页：查看 / 添加 / 编辑（与「添加存储」一致的两步流程：选类型 → 精简表单）
import { useEffect, useState, type FormEvent } from 'react'
import type { LibraryItem, MediaServer } from './config'
import {
  serverDisplayName, serverSpecOf, parseServerAddress, type ServerKind,
} from './storageCatalog'
import { CORS_NOTE, serverBase, serverTest } from './connectors'
import {
  applySchemeChange, authChoiceOf, connectionPreview, initialServerForm, serverFormDraft, serverFormFrom,
  validateServerForm, type ServerFormValues,
} from './serverForm'
import PopupMenu, { type MenuItem } from './PopupMenu'
import { IconChevronLeft, IconClose } from './uiIcons'
import BrandLogo from './BrandLogo'
import IconPicker from './IconPicker'

const PICK_GROUPS: { title: string; kinds: ServerKind[] }[] = [
  { title: '主流媒体服务器', kinds: ['emby', 'jellyfin', 'plex'] },
  { title: 'NAS 影视中心', kinds: ['fnos', 'ugnas', 'zspace', 'kinoflow', 'other'] },
  { title: '高级', kinds: ['custom'] },
]

function BrandTile({ kind, large, icon }: { kind: ServerKind; large?: boolean; icon?: string }) {
  return <BrandLogo brand={kind} src={icon} size={large ? 46 : 34} className={`vh-icon srv-brand ${large ? 'lg' : ''}`} />
}

export default function ServersPage(props: {
  servers: MediaServer[]; items: LibraryItem[]
  addSignal: number; addKind: MediaServer['kind'] | null
  onGoSources?: () => void
  onSave: (draft: Omit<MediaServer, 'id' | 'addedAt'>, id?: string) => void
  onRefresh: (ms: MediaServer) => void
  refreshMap?: Record<string, { status: 'loading' | 'done' | 'error'; text: string; updatedAt: number }>
  onRefreshKeep?: (ms: MediaServer) => void
  onToggleEnabled: (id: string) => void; onToggleSync: (id: string) => void
  onToggleAggregate: (id: string) => void; onDelete: (id: string) => void; onMoveTop: (id: string) => void
}) {
  const { servers, items, addSignal, addKind, onGoSources, onSave, onRefresh, refreshMap = {}, onRefreshKeep, onToggleEnabled, onToggleSync, onToggleAggregate, onDelete, onMoveTop } = props
  const [view, setView] = useState<'list' | 'pick' | 'form'>('list')
  const [editingId, setEditingId] = useState<string | null>(null)
  const [kind, setKind] = useState<ServerKind>('emby')
  const [form, setForm] = useState<ServerFormValues>(() => initialServerForm(serverSpecOf('emby')))
  const [advOpen, setAdvOpen] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [ok, setOk] = useState('')
  const [cardMenu, setCardMenu] = useState<MediaServer | null>(null)
  const [icon, setIcon] = useState('')
  const [iconPickOpen, setIconPickOpen] = useState(false)

  const spec = serverSpecOf(kind)
  const auth = authChoiceOf(spec, form)
  const preview = connectionPreview(kind, form)

  const startForm = (k: ServerKind, existing?: MediaServer) => {
    const sp = serverSpecOf(k)
    setKind(k)
    setEditingId(existing?.id ?? null)
    setIcon(existing?.icon || '')
    setIconPickOpen(false)
    if (existing) {
      setForm(serverFormFrom(existing))
      setAdvOpen(k === 'custom' || !!existing.path || existing.scheme !== sp.defaultScheme || String(existing.port) !== sp.defaultPort)
    } else {
      setForm(initialServerForm(sp))
      setAdvOpen(k === 'custom')
    }
    setError(''); setOk('')
    setView('form')
  }

  useEffect(() => {
    if (addSignal > 0) {
      if (addKind) startForm(addKind)
      else { setEditingId(null); setView('pick') }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [addSignal])

  // 地址输入：保留用户原始文本（不中途改写，逐字输入/粘贴都不会错位）；
  // 仅当完整 URL（含协议 / 端口 / 路径）解析成功时，联动更新协议、端口与反代路径。
  const onHostChange = (v: string) => {
    setError(''); setOk('')
    setForm((f) => {
      const next = { ...f, host: v }
      const p = parseServerAddress(v)
      if (p && p.host) return { ...next, scheme: p.scheme, port: p.port, path: p.path || f.path || '' }
      return next
    })
  }

  const set = (key: string, value: string) => {
    setForm((f) => ({ ...f, [key]: value }))
    setError(''); setOk('')
  }

  const submit = (e: FormEvent) => {
    e.preventDefault()
    const bad = validateServerForm(kind, form)
    if (bad) { setError(bad); return }
    onSave({ ...serverFormDraft(kind, form), icon: icon.trim() || undefined }, editingId || undefined)
    setView('list'); setError(''); setOk('')
  }

  const test = async () => {
    const bad = validateServerForm(kind, form)
    if (bad) { setError(bad); return }
    setBusy(true); setError(''); setOk('')
    try {
      const r = await serverTest({ ...serverFormDraft(kind, form), id: 'test', addedAt: Date.now() })
      setOk(`连接成功：识别到 ${r.folders} 个媒体库 · ${r.protocolInfo}`)
    } catch (e) { setError(`连接失败：${String(e)}`) }
    finally { setBusy(false) }
  }

  const closeFlow = () => { setView('list'); setError(''); setOk('') }

  const cardOpts: MenuItem[] = cardMenu ? [
    { label: '移至顶部', icon: '↑', onClick: () => onMoveTop(cardMenu.id) },
    { label: '编辑', icon: '✎', onClick: () => { const target = cardMenu; setCardMenu(null); startForm(target.kind, target) } },
    { label: '刷新详情数据', icon: '↻', onClick: () => onRefresh(cardMenu) },
    { label: cardMenu.enabled === false ? '在首页显示' : '从首页隐藏', icon: '◉', onClick: () => onToggleEnabled(cardMenu.id) },
    { label: `云端同步：${cardMenu.sync_enabled ? '开' : '关'}`, icon: '☁', onClick: () => onToggleSync(cardMenu.id) },
    { label: '聚合搜索', icon: '⌕', onClick: () => onToggleAggregate(cardMenu.id) },
    { label: '删除', icon: '🗑', danger: true, onClick: () => {
      if (confirm(`删除「${serverDisplayName(cardMenu)}」？`)) onDelete(cardMenu.id)
    } },
  ] : []

  // ---------- 第二步：精简配置表单 ----------
  if (view === 'form') {
    return (
      <div className="srv-flow-mask" data-flow="form">
        <form className="srv-flow-card srv-form" onSubmit={submit} role="dialog" aria-modal="true"
          aria-label={`${editingId ? '编辑' : '添加'} ${spec.label}`}>
          <header className="flow-head">
            <button type="button" className="flow-back" aria-label="返回"
              onClick={() => { setView(editingId ? 'list' : 'pick'); setError(''); setOk('') }}>
              <IconChevronLeft />
            </button>
            <div className="flow-titles">
              <h2>{editingId ? '编辑' : '添加'} {spec.label}</h2>
              <small>第 2 步 / 共 2 步 · 服务器地址与登录方式</small>
            </div>
            <button type="button" className="flow-x" onClick={closeFlow} aria-label="关闭"><IconClose /></button>
          </header>

          <div className="srv-flow-body">
            <div className="srv-intro">
              <BrandTile kind={kind} large />
              <div>
                <strong>{spec.label}</strong>
                <span>{spec.summary}</span>
              </div>
            </div>

            <section className="srv-card">
              <label className="srv-label" htmlFor="srv-host">服务器地址</label>
              <input id="srv-host" className="srv-input" value={form.host || ''} autoFocus={!editingId} spellCheck={false}
                autoCapitalize="none" autoCorrect="off" inputMode="url"
                placeholder="粘贴 http(s):// 地址，或填 IP / 域名" onChange={(e) => onHostChange(e.target.value)} />
              <div className="srv-addr-line">
                {preview ? <>将连接 <code>{preview}</code></> : '支持直接粘贴完整地址，自动识别协议、端口与路径'}
              </div>
            </section>

            <section className="srv-card">
              <div className="srv-card-title">登录</div>
              {spec.authMode === 'either' && (
                <div className="vh-segmented srv-seg" role="tablist" aria-label="登录方式">
                  <button type="button" role="tab" aria-selected={auth === 'password'} className={auth === 'password' ? 'on' : ''} onClick={() => set('auth', 'password')}>账号密码</button>
                  <button type="button" role="tab" aria-selected={auth === 'token'} className={auth === 'token' ? 'on' : ''} onClick={() => set('auth', 'token')}>API 密钥</button>
                </div>
              )}
              {auth === 'token' ? (
                <>
                  <label className="srv-label" htmlFor="srv-token">{kind === 'plex' ? 'X-Plex-Token' : 'API 密钥'}</label>
                  <input id="srv-token" className="srv-input" type="password" value={form.token || ''} spellCheck={false}
                    placeholder={kind === 'plex' ? '粘贴 Plex 账号的 X-Plex-Token' : '粘贴后台生成的 API 密钥（免账号密码）'}
                    onChange={(e) => set('token', e.target.value)} />
                  <div className="srv-help">{kind === 'plex'
                    ? 'Plex 使用 X-Plex-Token：登录 plex.tv/web 打开任意影片「查看 XML」，URL 里的 X-Plex-Token= 即为令牌。'
                    : 'Emby / Jellyfin 后台 → 高级 → API 密钥，生成后直接粘贴；比账号密码更稳定，不受两步验证影响。'}</div>
                </>
              ) : (
                <div className="srv-two">
                  <label className="srv-field">
                    <span className="srv-label">用户名</span>
                    <input className="srv-input" value={form.username || ''} spellCheck={false} autoCapitalize="none" autoComplete="username"
                      placeholder={kind === 'plex' ? 'Plex 用户名' : `${spec.label} 用户名`} onChange={(e) => set('username', e.target.value)} />
                  </label>
                  <label className="srv-field">
                    <span className="srv-label">密码</span>
                    <input className="srv-input" type="password" value={form.password || ''} autoComplete="current-password"
                      placeholder="选填 / 用户密码" onChange={(e) => set('password', e.target.value)} />
                  </label>
                </div>
              )}
            </section>

            <section className="srv-card srv-icon-card">
              <div className="srv-card-title">服务器图标</div>
              <div className="srv-icon-pick">
                <BrandTile kind={kind} large icon={icon} />
                <div className="srv-icon-pick-info">
                  <strong>{icon ? '已选择自定义图标' : '默认品牌图标'}</strong>
                  <small title={icon}>{icon || '可从 Emby 图标库（Emby-icon-collection / Fileball）选择，或填写自定义图标地址'}</small>
                </div>
                <div className="srv-icon-pick-actions">
                  <button type="button" className="icon-mini-btn" onClick={() => setIconPickOpen(true)}>{icon ? '更换图标' : '选择图标'}</button>
                  {icon && <button type="button" className="icon-mini-btn" onClick={() => setIcon('')}>恢复默认</button>}
                </div>
              </div>
            </section>

            <details className="help-panel srv-guide">
              <summary>怎么获取地址与登录凭据？</summary>
              <p>{spec.help}</p>
              {spec.doc && <div className="hint">获取入口：{spec.doc}</div>}
            </details>

            <details className="srv-adv" open={advOpen} onToggle={(e) => setAdvOpen((e.currentTarget as HTMLDetailsElement).open)}>
              <summary>高级设置<span>端口 · 协议 · 反代路径 · 名称 · 同步</span></summary>
              <div className="srv-adv-body">
                <div className="srv-two">
                  <label className="srv-field">
                    <span className="srv-label">端口</span>
                    <input className="srv-input" type="number" inputMode="numeric" value={form.port || ''}
                      placeholder={spec.defaultPort} onChange={(e) => set('port', e.target.value)} />
                  </label>
                  <div className="srv-field">
                    <span className="srv-label">协议</span>
                    <div className="vh-segmented srv-seg">
                      <button type="button" className={form.scheme !== 'https' ? 'on' : ''}
                        onClick={() => { setError(''); setOk(''); setForm((f) => applySchemeChange(f, 'http')) }}>HTTP</button>
                      <button type="button" className={form.scheme === 'https' ? 'on' : ''}
                        onClick={() => { setError(''); setOk(''); setForm((f) => applySchemeChange(f, 'https')) }}>HTTPS</button>
                    </div>
                  </div>
                </div>
                <label className="srv-field">
                  <span className="srv-label">反代路径（选填）</span>
                  <input className="srv-input" value={form.path || ''} spellCheck={false} placeholder="/emby（直连留空）"
                    onChange={(e) => set('path', e.target.value)} />
                </label>
                <label className="srv-field">
                  <span className="srv-label">名称（选填）</span>
                  <input className="srv-input" value={form.name || ''} placeholder="留空自动使用服务器名称（可填：客厅 Emby）"
                    onChange={(e) => set('name', e.target.value)} />
                </label>
                <div className="vh-toggle-row srv-toggle">
                  <span>允许云端同步<small>开启后登录同账号的设备会自动带上这台服务器</small></span>
                  <button type="button" aria-pressed={form.sync !== 'false'} className={`vh-switch ${form.sync === 'false' ? '' : 'on'}`}
                    onClick={() => set('sync', form.sync === 'false' ? 'true' : 'false')} />
                </div>
                {kind === 'custom' && (
                  <label className="srv-field">
                    <span className="srv-label">适配器配置（JSON）</span>
                    <textarea className="vh-adapter-json" rows={12} value={form.adapter || ''} spellCheck={false}
                      placeholder="声明式 HTTP 映射：login / libraries / items / stream / image"
                      onChange={(e) => set('adapter', e.target.value)} />
                    <small className="field-help">变量：{'{{username}} {{password}} {{token}} {{libraryId}} {{itemId}} {{base}}'}，加 |url 做 URL 编码；不执行脚本。</small>
                  </label>
                )}
              </div>
            </details>

            {error && <div className="form-error srv-msg">{error}</div>}
            {ok && <div className="form-ok srv-msg">{ok}</div>}
            <div className="srv-actions">
              <button className="primary srv-save" type="submit">{editingId ? '保存并刷新' : '保存并读取媒体库'}</button>
              <button className="srv-test" type="button" disabled={busy} onClick={() => void test()}>{busy ? '测试中…' : '测试连接'}</button>
            </div>
            <div className="hint srv-footnote">{CORS_NOTE}</div>
          </div>
          {iconPickOpen && (
            <IconPicker value={icon} kind={kind} onPick={setIcon} onClose={() => setIconPickOpen(false)} />
          )}
        </form>
      </div>
    )
  }

  // ---------- 第一步：类型选择（与添加存储一致的醒目列表） ----------
  if (view === 'pick') {
    return (
      <div className="srv-flow-mask" data-flow="pick">
        <div className="srv-flow-card" role="dialog" aria-modal="true" aria-label="添加影视服务器">
          <header className="flow-head">
            <button type="button" className="flow-back" onClick={() => setView('list')} aria-label="返回"><IconChevronLeft /></button>
            <div className="flow-titles">
              <h2>添加影视服务器</h2>
              <small>第 1 步 / 共 2 步 · 选择服务器类型</small>
            </div>
            <button type="button" className="flow-x" onClick={() => setView('list')} aria-label="关闭"><IconClose /></button>
          </header>
          <div className="srv-flow-body flow-kinds">
            <p className="srv-lead">选择服务器类型，下一步只需填地址和登录信息；保存后自动读取媒体库并汇入首页海报墙。</p>
            {PICK_GROUPS.map((g) => (
              <section className="kind-group" key={g.title}>
                <h3>{g.title}</h3>
                {g.kinds.map((k) => {
                  const sp = serverSpecOf(k)
                  return (
                    <button type="button" className="kind-row" key={k} onClick={() => startForm(k)}>
                      <BrandTile kind={k} />
                      <span className="kind-text"><strong>{sp.label}</strong><small>{sp.summary}</small></span>
                      <span className="chev">›</span>
                    </button>
                  )
                })}
              </section>
            ))}
            <div className="srv-alt">
              <span>不想用影视服务器？</span>
              <button className="link inline" onClick={onGoSources}>改用网盘 / NAS 文件夹 →</button>
            </div>
            <div className="hint srv-footnote">{CORS_NOTE}</div>
          </div>
        </div>
      </div>
    )
  }

  // ---------- 服务器列表 ----------
  return (
    <div className="page srv-page">
      <div className="d-page-head">
        <div className="d-page-titles">
          <h1>影视服务器</h1>
          <p>连接 Emby、Jellyfin、Plex 或 NAS 影视中心，保存后自动读取媒体库并汇入首页海报墙。</p>
        </div>
        {servers.length > 0 && (
          <div className="d-page-actions">
            <button className="d-btn primary" onClick={() => setView('pick')}>＋ 添加服务器</button>
          </div>
        )}
      </div>

      {!servers.length ? (
        <div className="srv-empty">
          <div className="srv-empty-icon"><BrandTile kind="emby" large /></div>
          <h2>添加你的影视服务器</h2>
          <p>支持 Emby、Jellyfin、Plex，以及飞牛 / 绿联 / 极空间等 NAS 影视中心。<br />添加后影片会自动汇入首页海报墙。</p>
          <button className="primary srv-empty-btn" onClick={() => setView('pick')}>＋ 添加服务器</button>
          <button className="link inline" onClick={onGoSources}>或添加网盘 / NAS 文件源 →</button>
        </div>
      ) : (
        <>
          <div className="vh-server-grid">
            {servers.map((s) => {
              const own = items.filter((i) => i.sourceId === `server:${s.id}`)
              const movies = own.filter((i) => i.kind === 'movie').length
              const shows = own.filter((i) => i.kind === 'episode').length
              const st = refreshMap[`server:${s.id}`]
              return (
                <button className={`vh-server-card ${s.kind === 'emby' || s.kind === 'jellyfin' ? '' : 'plain'} ${s.enabled === false ? 'disabled' : ''}${st ? ` is-refresh-${st.status}` : ''}`}
                  key={s.id} onClick={() => { if (st?.status !== 'loading') onRefresh(s) }} onContextMenu={(e) => { e.preventDefault(); setCardMenu(s) }}>
                  <span className={`srv-refresh-btn${st?.status === 'loading' ? ' spinning' : ''}`} role="button" tabIndex={0}
                    title="就地刷新该服务器（留在当前页查看进度）" aria-label={`刷新 ${serverDisplayName(s)}`}
                    onClick={(e) => { e.stopPropagation(); if (st?.status !== 'loading') { if (onRefreshKeep) onRefreshKeep(s); else onRefresh(s) } }}
                    onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.stopPropagation(); e.preventDefault(); if (st?.status !== 'loading') (onRefreshKeep || onRefresh)(s) } }}>
                    ↻
                  </span>
                  <div className="vh-sicon srv-card-icon"><BrandTile kind={s.kind} icon={s.icon} /></div>
                  <h3>{serverDisplayName(s)}</h3>
                  <div className="url">{serverBase(s)}</div>
                  <div className="nums">电影: {movies.toLocaleString()} 剧集: {shows.toLocaleString()}</div>
                  {st ? (
                    <div className={`srv-refresh-status st-${st.status}`} role="status">
                      {st.status === 'loading' && <i className="inline-spinner" aria-hidden="true" />}{st.text}
                    </div>
                  ) : null}
                  <div className="foot"><span>{serverSpecOf(s.kind).label}</span>
                    <span>{s.enabled === false ? '已隐藏' : '已启用'}{s.enabled !== false && <i className="dot-live" />}</span></div>
                </button>
              )
            })}
          </div>
          <div className="form-actions srv-list-actions">
            <button className="primary" onClick={() => setView('pick')}>＋ 添加服务器</button>
          </div>
          <div className="hint">点击卡片刷新并回到首页媒体库；长按 / 右键卡片可编辑、置顶、隐藏或删除。</div>
        </>
      )}
      {cardMenu && <PopupMenu items={cardOpts} side="center" onClose={() => setCardMenu(null)} />}
    </div>
  )
}

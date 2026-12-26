// 影视服务器页：查看 / 添加 / 编辑（与「添加存储」一致的两步流程：选类型 → 精简表单）
import { useEffect, useState, type FormEvent } from 'react'
import type { LibraryItem, MediaServer, Preferences } from './config'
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
import { browseKeyOf } from './homeMix'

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
  refreshMap?: Record<string, { status: 'loading' | 'done' | 'error'; progress?: number; text: string; updatedAt: number }>
  onRefreshKeep?: (ms: MediaServer) => void
  onToggleEnabled: (id: string) => void; onToggleSync: (id: string) => void
  onToggleAggregate: (id: string) => void; onDelete: (id: string) => void; onMoveTop: (id: string) => void
  prefs?: Preferences
  playback?: Record<string, { positionMs: number; durationMs: number; played: boolean; favorite: boolean; updatedAt?: number }>
  sourceFilter?: string
  onUpdatePrefs?: (patch: Partial<Preferences>) => void
  onSetActiveSource?: (id: string) => void
  onTogglePrivacy?: (ids: string[], val: boolean) => void
  onDeleteMany?: (ids: string[]) => void
  onReorderServers?: (fromIdx: number, toIdx: number) => void
  onFetchCloud?: () => void
  onRefreshAll?: () => void
}) {
  const { servers, items, addSignal, addKind, onGoSources, onSave, onRefresh, refreshMap = {}, onRefreshKeep, onToggleEnabled, onToggleSync, onToggleAggregate, onDelete, onMoveTop,
    prefs: prefsProp, playback = {}, sourceFilter = '', onUpdatePrefs, onSetActiveSource, onTogglePrivacy, onDeleteMany, onReorderServers, onFetchCloud, onRefreshAll } = props
  const prefs: Partial<Preferences> = prefsProp || {}
  const [pageMenuOpen, setPageMenuOpen] = useState(false)
  const [editMode, setEditMode] = useState(false)
  const [selectedIds, setSelectedIds] = useState<string[]>([])
  const [sortOpen, setSortOpen] = useState(false)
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
  const [showPwd, setShowPwd] = useState(false)

  const spec = serverSpecOf(kind)
  const auth = authChoiceOf(spec, form)
  const preview = connectionPreview(kind, form)

  const startForm = (k: ServerKind, existing?: MediaServer) => {
    const sp = serverSpecOf(k)
    setKind(k)
    setEditingId(existing?.id ?? null)
    setIcon(existing?.icon || '')
    setIconPickOpen(false)
    setShowPwd(false)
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
      if (r.detected) {
        setForm((f) => ({ ...f, scheme: r.detected.scheme, port: String(r.detected.port), path: r.detected.path }))
      }
      setOk(`连接成功（${r.detected.url}）：识别到 ${r.folders} 个媒体库 · ${r.protocolInfo}`)
    } catch (e) { setError(`连接失败：${String(e)}`) }
    finally { setBusy(false) }
  }

  const closeFlow = () => { setView('list'); setError(''); setOk(''); setShowPwd(false) }

  const cardOpts: MenuItem[] = cardMenu ? [
    ...(onSetActiveSource ? [{ label: sourceFilter === `server:${cardMenu.id}` ? '当前启用的服务器' : '设为当前启用服务器', icon: '●', onClick: () => onSetActiveSource(cardMenu.id) }] : []),
    { label: '移至顶部', icon: '↑', onClick: () => onMoveTop(cardMenu.id) },
    { label: '编辑', icon: '✎', onClick: () => { const target = cardMenu; setCardMenu(null); startForm(target.kind, target) } },
    { label: '刷新详情数据', icon: '↻', onClick: () => onRefresh(cardMenu) },
    { label: cardMenu.enabled === false ? '在首页显示' : '从首页隐藏', icon: '◉', onClick: () => onToggleEnabled(cardMenu.id) },
    { label: `云端同步：${cardMenu.sync_enabled ? '开' : '关'}`, icon: '☁', onClick: () => onToggleSync(cardMenu.id) },
    ...(onTogglePrivacy ? [{ label: cardMenu.privacy ? '取消隐私服务器标记' : '标记为隐私服务器', icon: '🙈', onClick: () => onTogglePrivacy([cardMenu.id], !cardMenu.privacy) }] : []),
    { label: '聚合搜索', icon: '⌕', onClick: () => onToggleAggregate(cardMenu.id) },
    { label: '删除', icon: '🗑', danger: true, onClick: () => {
      if (confirm(`删除「${serverDisplayName(cardMenu)}」？`)) onDelete(cardMenu.id)
    } },
  ] : []

  // 右上角「···」菜单：对齐 VidHub 影视服务器菜单（编辑 / 排序 / 获取云端影视服务器 / 刷新详情数据 / 显示模式 / 隐藏观看时间 / 隐藏隐私服务器）
  const detailMode = prefs.srvViewDetail !== false
  const pageOpts: MenuItem[] = [
    { label: editMode ? '退出编辑' : '编辑', icon: '✎', onClick: () => { setEditMode((v) => !v); setSelectedIds([]) } },
    { label: '排序', icon: '≡', onClick: () => setSortOpen(true) },
    { label: '获取云端影视服务器', icon: '☁', onClick: () => onFetchCloud?.() },
    { label: '刷新详情数据', icon: '↻', onClick: () => onRefreshAll?.() },
    { label: `显示 - ${detailMode ? '详细' : '简洁'}`, icon: '▤', onClick: () => onUpdatePrefs?.({ srvViewDetail: !detailMode }) },
    { label: '隐藏观看时间', toggle: !!prefs.srvHideWatchTime, onClick: () => onUpdatePrefs?.({ srvHideWatchTime: !prefs.srvHideWatchTime }) },
    { label: '隐藏隐私服务器', toggle: !!prefs.srvHidePrivacy, onClick: () => onUpdatePrefs?.({ srvHidePrivacy: !prefs.srvHidePrivacy }) },
  ]

  // 三类分类：当前启用（全页唯一）优先，其次隐私服务器，其余为「其他」
  const visibleServers = servers.filter((s) => !(prefs.srvHidePrivacy && s.privacy))
  const activeId = (() => {
    const matched = visibleServers.find((s) => s.enabled !== false && sourceFilter === `server:${s.id}`)
    if (matched) return matched.id
    const firstEnabled = visibleServers.find((s) => s.enabled !== false)
    // 没有任何启用服务器时不存在「当前启用」卡片（避免把已隐藏/停用服务器高亮成 active）
    return firstEnabled ? firstEnabled.id : ''
  })()

  const watchLabelFor = (serverId: string): string => {
    const pIds = new Set(items.filter((it) => it.sourceId === `server:${serverId}`).map((it) => it.id))
    let latest = 0
    for (const id of pIds) {
      const pb = playback[id]
      if (!pb || (!pb.positionMs && !pb.played)) continue
      const t = pb.updatedAt || 0
      if (t > latest) latest = t
    }
    if (!latest) return '未观看'
    const diffMin = Math.floor((Date.now() - latest) / 60_000)
    if (diffMin < 1) return '刚刚看过'
    if (diffMin < 60) return `${diffMin}分钟前`
    const diffH = Math.floor(diffMin / 60)
    if (diffH < 24) return `${diffH}小时前`
    const diffD = Math.floor(diffH / 24)
    return `${diffD}天前`
  }

  const toggleSelect = (id: string) => setSelectedIds((prev) => prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id])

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
                    : 'Jellyfin 后台 → 高级 → API 密钥，生成后直接粘贴；比账号密码更稳定，不受两步验证影响。'}</div>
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
                    <div className="srv-pwd-wrap">
                      <input className="srv-input" type={showPwd ? 'text' : 'password'} value={form.password || ''} autoComplete="current-password"
                        placeholder="选填 / 用户密码" onChange={(e) => set('password', e.target.value)} />
                      <button type="button" className="srv-pwd-eye" aria-label={showPwd ? '隐藏密码' : '显示密码'} title={showPwd ? '隐藏密码' : '显示密码'}
                        onClick={() => setShowPwd((v) => !v)}>
                        {showPwd ? (
                          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                            <path d="M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94" />
                            <path d="M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19" />
                            <path d="M14.12 14.12a3 3 0 1 1-4.24-4.24" />
                            <line x1="1" y1="1" x2="23" y2="23" />
                          </svg>
                        ) : (
                          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                            <path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z" />
                            <circle cx="12" cy="12" r="3" />
                          </svg>
                        )}
                      </button>
                    </div>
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
        <div className="d-page-actions srv-head-actions">
          {editMode ? (
            <>
              <button className="d-btn" onClick={() => setSelectedIds(selectedIds.length === visibleServers.length ? [] : visibleServers.map((s) => s.id))}>
                {selectedIds.length === visibleServers.length && visibleServers.length > 0 ? '取消全选' : '全选'}
              </button>
              <button className="d-btn primary" onClick={() => { setEditMode(false); setSelectedIds([]) }}>完成</button>
            </>
          ) : (
            <>
              {servers.length > 0 && <button className="d-btn primary" onClick={() => setView('pick')}>＋ 添加服务器</button>}
              <button type="button" className="srv-more-btn" aria-label="影视服务器更多选项" title="更多" onClick={() => setPageMenuOpen(true)}>···</button>
            </>
          )}
        </div>
      </div>
      {pageMenuOpen && <PopupMenu items={pageOpts} side="right" onClose={() => setPageMenuOpen(false)} />}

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
            {visibleServers.map((s) => {
              const own = items.filter((i) => i.sourceId === `server:${s.id}`)
              const movies = new Set(own.filter((i) => i.kind === 'movie').map(browseKeyOf)).size
              const shows = new Set(own.filter((i) => i.kind === 'episode').map(browseKeyOf)).size
              const st = refreshMap[`server:${s.id}`]
              const cat = s.id === activeId ? 'active' : (s.privacy ? 'privacy' : 'other')
              const selected = selectedIds.includes(s.id)
              return (
                <button className={`vh-server-card cat-${cat} ${s.enabled === false ? 'disabled' : ''}${st ? ` is-refresh-${st.status}` : ''}${selected ? ' is-selected' : ''}`}
                  key={s.id}
                  onClick={() => {
                    if (editMode) { toggleSelect(s.id); return }
                    if (st?.status !== 'loading') onRefresh(s)
                  }}
                  onContextMenu={(e) => { e.preventDefault(); setCardMenu(s) }}>
                  {editMode ? (
                    <span className={`srv-check-circle${selected ? ' on' : ''}`} aria-hidden="true">{selected ? '✓' : ''}</span>
                  ) : (
                    <span className={`srv-refresh-btn${st?.status === 'loading' ? ' spinning' : ''}`} role="button" tabIndex={0}
                      title="就地刷新该服务器（留在当前页查看进度）" aria-label={`刷新 ${serverDisplayName(s)}`}
                      onClick={(e) => { e.stopPropagation(); if (st?.status !== 'loading') { if (onRefreshKeep) onRefreshKeep(s); else onRefresh(s) } }}
                      onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.stopPropagation(); e.preventDefault(); if (st?.status !== 'loading') (onRefreshKeep || onRefresh)(s) } }}>
                      ↻
                    </span>
                  )}
                  <div className="vh-sicon srv-card-icon"><BrandTile kind={s.kind} icon={s.icon} /></div>
                  <h3>{serverDisplayName(s)}</h3>
                  {detailMode ? <div className="url">{serverBase(s)}</div> : null}
                  {detailMode ? <div className="nums">电影: {movies.toLocaleString()} 剧集: {shows.toLocaleString()}</div> : null}
                  {st ? (
                    <div className="srv-refresh-wrap" role="status">
                      <div className={`srv-refresh-status st-${st.status}`}>
                        {st.status === 'loading' && <i className="inline-spinner" aria-hidden="true" />}<span>{st.text}</span>
                      </div>
                      {st.status === 'loading' ? (
                        <div className="srv-refresh-bar" aria-hidden="true">
                          <div className={`srv-refresh-fill${st.progress == null ? ' is-indet' : ''}`} style={{ width: `${Math.max(6, Math.min(100, st.progress ?? 28))}%` }} />
                        </div>
                      ) : null}
                    </div>
                  ) : null}
                  <div className="foot">
                    <span className="srv-type-left">
                      <span className="srv-type-time">{serverSpecOf(s.kind).label}{!prefs.srvHideWatchTime ? ` · ${watchLabelFor(s.id)}` : ''}</span>
                      {s.enabled === false ? <span className="srv-home-hidden-tag">首页隐藏</span> : null}
                    </span>

                    <span className="srv-corner-mark">
                      {cat === 'active'
                        ? <><span className="srv-active-label">已启用</span><i className="dot-live" title="当前启用" /></>
                        : cat === 'privacy' ? <span className="srv-privacy-tag">隐私</span> : null}
                    </span>
                  </div>
                </button>
              )
            })}
          </div>
          {editMode ? (
            <div className="srv-batch-bar">
              <span className="srv-batch-count">已选择 {selectedIds.length} 项</span>
              <button className="d-btn" disabled={!selectedIds.length} onClick={() => onTogglePrivacy?.(selectedIds, true)}>设为隐私</button>
              <button className="d-btn" disabled={!selectedIds.length} onClick={() => onTogglePrivacy?.(selectedIds, false)}>取消隐私</button>
              <button className="d-btn danger" disabled={!selectedIds.length} onClick={() => {
                if (confirm(`确定删除选中的 ${selectedIds.length} 台服务器及其导入的影片记录？`)) {
                  onDeleteMany ? onDeleteMany(selectedIds) : selectedIds.forEach(onDelete)
                  setSelectedIds([])
                }
              }}>删除</button>
            </div>
          ) : null}
          <div className="form-actions srv-list-actions">
            <button className="primary" onClick={() => setView('pick')}>＋ 添加服务器</button>
          </div>
          <div className="hint">点击卡片刷新并回到首页媒体库；右上角 ↻ 就地刷新；右键卡片可设为当前启用、标记隐私或编辑；右上角 ··· 打开显示与隐藏开关。</div>
        </>
      )}
      {cardMenu && <PopupMenu items={cardOpts} side="center" onClose={() => setCardMenu(null)} />}
      {sortOpen && (
        <div className="srv-sort-mask" onClick={() => setSortOpen(false)}>
          <div className="srv-sort-panel" onClick={(e) => e.stopPropagation()} role="dialog" aria-label="服务器排序">
            <div className="srv-sort-head"><strong>服务器排序</strong><button className="d-btn primary" onClick={() => setSortOpen(false)}>完成</button></div>
            <div className="srv-sort-list">
              {servers.map((s, idx) => (
                <div className="srv-sort-row" key={s.id}>
                  <span className="srv-sort-name">{serverDisplayName(s)}<small>{s.privacy ? ' · 隐私' : ''}</small></span>
                  <div className="srv-sort-btns">
                    <button className="d-btn" disabled={idx === 0} onClick={() => onReorderServers?.(idx, idx - 1)}>↑ 上移</button>
                    <button className="d-btn" disabled={idx === servers.length - 1} onClick={() => onReorderServers?.(idx, idx + 1)}>↓ 下移</button>
                  </div>
                </div>
              ))}
            </div>
          </div>
        </div>
      )}
    </div>
  )
}

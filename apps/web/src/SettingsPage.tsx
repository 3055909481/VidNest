import { useEffect, useRef, useState } from 'react'
import { currentServerDisplay, deviceId, saveServerUrl, testServer } from './api'
import type { ClientConfig } from './config'
import { CORS_NOTE } from './connectors'
import { serverDisplayName } from './storageCatalog'
import SettingsSubPage from './SettingsSubPage'
import {
  APP_VERSION, RELEASES_URL, checkDesktopUpdate, fetchUpdateManifest, installDesktopUpdate, isNewerVersion, openExternal,
  type DesktopUpdate,
} from './update'
import { isNative } from './native'

export type AuthUser = { id: string; username: string; role: string }

export default function SettingsPage(props: {
  cfg: ClientConfig; user: AuthUser | null
  subPage: string | null; onSubPage: (s: string | null) => void
  update: (mutate: (d: ClientConfig) => void, keys: string[]) => void
  notify: (s: string) => void; logout: () => void; onLogin: () => void; excluded: string[]
  onToggleServer: (id: string) => void; onReset: () => void
  onPull: () => void; onPushAll: () => void; onRescanAll: () => void; onRefreshServers: () => void
}) {
  const { cfg, user, subPage, onSubPage: setSubPage, update, notify, logout, onLogin, excluded, onToggleServer, onReset, onPull, onPushAll, onRescanAll, onRefreshServers } = props
  const p = cfg.preferences
  const [serverInput, setServerInput] = useState(() => currentServerDisplay())
  const [serverNote, setServerNote] = useState('')
  const [testing, setTesting] = useState(false)
  const [advOpen, setAdvOpen] = useState(() => window.innerWidth >= 900)
  const [updating, setUpdating] = useState(false)
  const [updateNote, setUpdateNote] = useState('')
  const [desktopUpdate, setDesktopUpdate] = useState<DesktopUpdate | null>(null)
  const [installing, setInstalling] = useState(false)
  const [installProgress, setInstallProgress] = useState('')
  const [tmdbInput, setTmdbInput] = useState(() => p.tmdbApiKey || '')
  const tmdbTimer = useRef<number | null>(null)
  useEffect(() => { setTmdbInput(p.tmdbApiKey || '') }, [p.tmdbApiKey])
  useEffect(() => () => { if (tmdbTimer.current !== null) window.clearTimeout(tmdbTimer.current) }, [])
  const onTmdbChange = (val: string) => {
    setTmdbInput(val)
    if (tmdbTimer.current !== null) window.clearTimeout(tmdbTimer.current)
    tmdbTimer.current = window.setTimeout(() => {
      tmdbTimer.current = null
      update((d) => { d.preferences.tmdbApiKey = val.trim() }, ['preferences'])
    }, 500)
  }
  const say = (s: string) => () => notify(s)
  const shareApp = () => {
    const url = location.origin
    if (navigator.clipboard?.writeText) {
      void navigator.clipboard.writeText(url).then(() => notify(`已复制访问地址：${url}`)).catch(() => notify(`分享地址：${url}`))
    } else {
      notify(`分享地址：${url}`)
    }
  }
  const nowLabel = APP_VERSION === 'dev' ? '开发版' : APP_VERSION
  const checkUpdate = async () => {
    setUpdating(true); setUpdateNote('')
    try {
      if (isNative) {
        const u = await checkDesktopUpdate()
        setDesktopUpdate(u)
        if (u) {
          const note = u.notes ? `：${u.notes.replace(/\s+/g, ' ').slice(0, 120)}` : ''
          setUpdateNote(`发现新版本 v${u.version}（当前 ${u.currentVersion}）${note}`)
          notify(`发现新版本 v${u.version}`)
        } else {
          setUpdateNote(APP_VERSION === 'dev' || APP_VERSION === '0.1.0'
            ? '开发版不检查更新；正式安装包会自动检查并可一键更新'
            : `已是最新（当前 ${nowLabel}）`)
        }
      } else {
        const r = await fetchUpdateManifest()
        if (isNewerVersion(APP_VERSION, r.tag)) {
          const note = r.notes ? `：${r.notes.replace(/\s+/g, ' ').slice(0, 100)}` : ''
          setUpdateNote(`发现新版本 ${r.tag}（当前 ${nowLabel}）${note}。Web 端请刷新页面；Docker 部署请先在宿主机更新服务端镜像。`)
          notify(`发现新版本 ${r.tag}`)
        } else {
          setUpdateNote(`已是最新：${r.tag}（当前 ${nowLabel}）`)
        }
      }
    } catch (e) {
      setDesktopUpdate(null)
      setUpdateNote(String(e).replace(/^Error:/, '').trim())
    }
    setUpdating(false)
  }
  const doInstallDesktopUpdate = async () => {
    if (!desktopUpdate || installing) return
    setInstalling(true); setInstallProgress('准备下载更新包…'); setUpdateNote('')
    try {
      await installDesktopUpdate((p) => {
        if (p.phase === 'downloading') setInstallProgress(p.total > 0 ? `正在下载 ${p.percent}%` : '正在下载更新包…')
        else if (p.phase === 'installing' || p.phase === 'finished') setInstallProgress('正在安装更新，应用将自动重启…')
      })
      setInstallProgress('正在安装更新，应用将自动重启…')
    } catch (e) {
      setInstalling(false); setInstallProgress('')
      setUpdateNote(String(e).replace(/^Error:/, '').trim())
    }
  }
  const doTestServer = async () => {
    setTesting(true); setServerNote('')
    const r = await testServer(serverInput)
    if (r.ok) { saveServerUrl(r.url); setServerInput(r.url) }
    setServerNote((r.ok ? '✓ ' : '✕ ') + r.detail + ' · ' + r.url)
    setTesting(false)
  }
  const row = (label: string, icon: string, onClick?: () => void, tail = '›') => (
    <button className="vh-row-item" key={label} onClick={onClick || (() => setSubPage(label))}>
      <span className="vh-icon" style={{ background: '#3a3a3c' }}>{icon}</span><span>{label}</span><span className="chev">{tail}</span>
    </button>
  )
  return (
    <div className="page settings-page">
      <div className="d-page-head">
        <div className="d-page-titles">
          <h1>设置</h1>
          <p>账号与跨设备同步、播放与外观偏好，以及媒体库和缓存管理。</p>
        </div>
      </div>
      <div className="settings-grid">
        <div className="settings-col">
      <button type="button" className="vh-pro" style={{ width: '100%', textAlign: 'left', border: 'none' }}
        onClick={() => { document.querySelector('.vh-about')?.scrollIntoView({ behavior: 'smooth', block: 'center' }) }}>
        <h2>VidRidge <span className="pro-tag">Pro</span></h2><small>当前 {nowLabel} ›</small>
      </button>
      {isNative && <>
        <div className="vh-toggle-row" style={{ marginBottom: 8 }}>
          <span>2.0 播放核心（mpv 硬解）</span>
          <button type="button" role="switch" aria-checked={p.playerEngine !== 'html5'}
            className={`vh-switch ${p.playerEngine !== 'html5' ? 'on' : ''}`}
            onClick={() => {
              const next = p.playerEngine === 'html5' ? 'auto' : 'html5'
              update((d) => { d.preferences.playerEngine = next }, ['preferences'])
              notify(next === 'auto' ? '已启用 2.0 播放核心（mpv 硬解）' : '已切换为 HTML5 浏览器播放内核')
            }} />
        </div>
        <div className="hint" style={{ margin: '0 4px 18px' }}>更强的解码能力，支持 MKV、HEVC、杜比视界等原生硬解</div>
      </>}

      <div className="vh-group">
        {row('通用', '⚙')}{row('资源', '▤')}{row('下载', '↓')}{row('同步', '↻')}
      </div>
      <div className="vh-group">
        {row('播放', '▶')}{row('播放器界面', '▣')}{row('截图和录屏', '▧')}{row('字幕和音轨', '☰')}
      </div>
      <div className="vh-group">
        {row('隐私与安全', '◉')}{row('更多VidRidge产品', '···')}{row('使用教程', '▤', say('教程：添加存储 → 选文件夹 → 自动入库 → 首页海报墙'))}
        {row('分享给朋友', '↥', shareApp)}{row('检查更新', '↑', () => { void checkUpdate() }, updating ? '…' : '›')}
        {row('未成年人模式', '❀')}{row('关于', 'ⓘ', () => { document.querySelector('.vh-about')?.scrollIntoView({ behavior: 'smooth', block: 'center' }) })}
        <button className="vh-row-item" onClick={user
          ? () => { logout(); notify('已退出登录，配置仅保留在本机') }
          : onLogin}>
          <span className="vh-icon" style={{ background: '#3a3a3c' }}>⏻</span>
          <span>{user ? '退出登录' : '登录 / 注册（可选，用于跨设备同步）'}</span><span className="chev">›</span>
        </button>
      </div>

        </div>
        <div className="settings-col">
      <div className="block vh-about">
        <h3>关于与更新</h3>
        <div className="setting-line"><span>当前版本</span><code>{APP_VERSION === 'dev' ? '开发版' : APP_VERSION}</code></div>
        <div className="setting-line"><span>更新方式</span><span>{isNative ? '应用内下载、验签并安装（启动后自动检查）' : '网页版发布新版本后自动提示刷新'}</span></div>
        <div className="form-actions">
          <button onClick={checkUpdate} disabled={updating || installing}>{updating ? '检查中…' : '检查更新'}</button>
          {desktopUpdate && <button className="primary" onClick={() => void doInstallDesktopUpdate()} disabled={installing}>{installing ? '更新中…' : `立即更新 v${desktopUpdate.version}`}</button>}
          <button onClick={() => void openExternal(RELEASES_URL)}>打开发布页</button>
        </div>
        {installProgress && <div className="form-note">{installProgress}</div>}
        {updateNote && <div className="form-note">{updateNote}</div>}
      </div>

      <details className="help-panel" open={advOpen} onToggle={(e) => setAdvOpen((e.currentTarget as HTMLDetailsElement).open)}>
        <summary>高级设置（本机配置 / 外观 / 同步开关）</summary>
        <div className="block" style={{ marginTop: 12 }}>
          <h3>账号与同步</h3>
          <div className="setting-line"><span>{user ? '已登录：跨设备同步已启用' : '未登录：仅本机使用'}</span><span className="pill">{user ? '已启用' : '仅本机'}</span></div>
          <div className="setting-line"><span>设备 ID</span><code>{deviceId()}</code></div>
          <div className="form-actions">
            {user ? <button onClick={onPull}>立即同步</button> : <button onClick={onLogin}>登录 / 注册</button>}
          </div>
        </div>
        <div className="block"><h3>服务端地址（可选，仅用于连接桥与登录）</h3>
          <div className="setting-line"><span>当前：<code>{currentServerDisplay()}</code></span></div>
          <div className="setting-line">
            <input value={serverInput} onChange={(e) => { setServerInput(e.target.value); setServerNote('') }}
              placeholder="http://192.168.1.10:8080" spellCheck={false} />
            <div className="inline-actions">
              <button disabled={testing} onClick={() => void doTestServer()}>{testing ? '测试中…' : '测试连接'}</button>
              <button onClick={() => { saveServerUrl(serverInput); notify('服务端地址已保存') }}>保存</button>
              <button onClick={() => { saveServerUrl(''); setServerInput(currentServerDisplay()); setServerNote('') }}>恢复默认</button>
            </div>
          </div>
          {serverNote && <div className={serverNote.startsWith('✓') ? 'server-ok' : 'form-error'}>{serverNote}</div>}
        </div>
        <div className="block"><h3>影片识别</h3>
          <label className="setting-line">TMDB API Key<input type="password" value={tmdbInput}
            onChange={(e) => onTmdbChange(e.target.value)} placeholder="留空则只按文件名整理" /></label>
        </div>
        <div className="block"><h3>外观与播放</h3>
          <label className="setting-line">主题<select value={p.theme} onChange={(e) => update((d) => { d.preferences.theme = e.target.value as typeof d.preferences.theme }, ['preferences'])}>
            <option value="dark">深色（经典）</option><option value="cuvee">Cuvee 灵动</option><option value="light">浅色</option><option value="auto">跟随系统</option></select></label>
          <label className="setting-line">封面图样式<select value={p.backgroundStyle || 'auto'} onChange={(e) => update((d) => { d.preferences.backgroundStyle = e.target.value as typeof d.preferences.backgroundStyle }, ['preferences'])}>
            <option value="auto">跟随主题（Cuvee 横版 / 经典竖版）</option><option value="landscape">横版（16:9）</option><option value="portrait">竖版（2:3）</option></select></label>
          <label className="setting-line">默认倍速<select value={p.rate} onChange={(e) => update((d) => { d.preferences.rate = Number(e.target.value) }, ['preferences'])}>
            {[0.75, 1, 1.25, 1.5, 2].map((r) => <option key={r} value={r}>{r}x</option>)}</select></label>
          <label className="switch-line"><span>左右镜像布局（导航靠右、标题右下）</span><input type="checkbox" checked={!!p.mirrorLayout}
            onChange={(e) => update((d) => { d.preferences.mirrorLayout = e.target.checked }, ['preferences'])} /></label>
          <label className="switch-line"><span>自动跳过片头片尾</span><input type="checkbox" checked={p.autoSkipIntro}
            onChange={(e) => update((d) => { d.preferences.autoSkipIntro = e.target.checked }, ['preferences'])} /></label>
          <label className="setting-line">播放内核（Windows）<select value={p.playerEngine === 'html5' ? 'html5' : 'auto'}
            onChange={(e) => update((d) => { d.preferences.playerEngine = e.target.value === 'html5' ? 'html5' : 'auto' }, ['preferences'])}>
            <option value="auto">自动（优先 mpv 原生硬解）</option>
            <option value="html5">HTML5 浏览器内核</option>
          </select></label>
        </div>
        <div className="block"><h3>编辑媒体库（显示 / 隐藏 / 排序）</h3>
          {[...p.sections].sort((a, b) => a.order - b.order).map((s, i, arr) => (
            <div className="setting-line" key={s.id}><span>{s.label}</span><div className="inline-actions">
              <button disabled={i === 0} onClick={() => update((d) => {
                const list = d.preferences.sections; const a = list.find((x) => x.id === s.id); const b = list.find((x) => x.id === arr[i - 1].id)
                if (a && b) { const t = a.order; a.order = b.order; b.order = t }
              }, ['preferences'])}>↑</button>
              <button disabled={i === arr.length - 1} onClick={() => update((d) => {
                const list = d.preferences.sections; const a = list.find((x) => x.id === s.id); const b = list.find((x) => x.id === arr[i + 1].id)
                if (a && b) { const t = a.order; a.order = b.order; b.order = t }
              }, ['preferences'])}>↓</button>
              <input type="checkbox" checked={s.visible} onChange={() => update((d) => {
                const x = d.preferences.sections.find((y) => y.id === s.id); if (x) x.visible = !x.visible
              }, ['preferences'])} />
            </div></div>
          ))}
        </div>
        <div className="block"><h3>云端同步开关</h3>
          {cfg.file_sources.map((s) => <label className="switch-line" key={s.id}><span>文件源 · {s.name}</span>
            <input type="checkbox" checked={s.sync_enabled} onChange={() => update((d) => { const x = d.file_sources.find((y) => y.id === s.id); if (x) x.sync_enabled = !x.sync_enabled }, ['file_sources'])} /></label>)}
          {cfg.media_servers.map((s) => <label className="switch-line" key={s.id}><span>影视服务器 · {serverDisplayName(s)}</span>
            <input type="checkbox" checked={s.sync_enabled} onChange={() => update((d) => { const x = d.media_servers.find((y) => y.id === s.id); if (x) x.sync_enabled = !x.sync_enabled }, ['media_servers'])} /></label>)}
          {cfg.media_servers.map((s) => <label className="switch-line" key={'agg-' + s.id}><span>聚合搜索包含 · {serverDisplayName(s)}</span>
            <input type="checkbox" checked={!excluded.includes(s.id)} onChange={() => onToggleServer(s.id)} /></label>)}
          {!cfg.file_sources.length && !cfg.media_servers.length && <div className="hint">还没有可配置的来源</div>}
        </div>
        <div className="block"><h3>高级</h3>
          <div className="hint">服务端只负责认证与跨设备配置同步；媒体连接均由客户端直连。{CORS_NOTE}</div>
          <div className="form-actions"><button className="danger" onClick={() => { if (confirm('清空本机配置？')) onReset() }}>清空本机配置</button></div>
        </div>
      </details>
        </div>
      </div>
      {subPage && <SettingsSubPage name={subPage} onClose={() => setSubPage(null)} cfg={cfg}
        update={update} notify={notify} onPull={onPull} onPushAll={onPushAll} onRescanAll={onRescanAll} onRefreshServers={onRefreshServers} />}
    </div>
  )
}

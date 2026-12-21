import { useState } from 'react'
import type { ClientConfig, FileSource, LibraryItem, SourceKind } from './config'
import {
  KIND_GROUPS, KIND_SPECS, CLOUD_PROVIDERS, defaultsOf, specOf, validateFields,
} from './storageCatalog'
import { FieldForm, HelpPanel } from './StorageForm'
import {
  browseDir, listVideos, testConnection, supportsBrowse, defaultFolders, isNativeSource, CORS_NOTE, type DirEntry,
} from './connectors'
import { makeItem, parseName, tmdbSearch } from './scraper'
import { IconChevronLeft, IconClose } from './uiIcons'

const BRANDS: Record<string, { text: string; color: string }> = {
  aliyun: { text: '云', color: '#6b5bd6' }, baidu: { text: '百', color: '#2b6ef2' },
  quark: { text: 'Q', color: '#1d9bf0' }, '115': { text: '5', color: '#3b5bdb' },
  tianyi: { text: '天', color: '#0e8fd6' }, '123pan': { text: '123', color: '#3b6ef5' },
  pikpak: { text: 'P', color: '#12aa8c' }, onedrive: { text: '☁', color: '#0364b8' },
  google_drive: { text: '△', color: '#e0a026' }, dropbox: { text: '◆', color: '#0061ff' },
  china_mobile: { text: '移', color: '#1a86d0' }, guangya: { text: '光', color: '#f08c1a' },
  alist: { text: 'A', color: '#12aa8c' }, other: { text: '☁', color: '#5a5a5e' },
}

function BrandIcon(props: { brand: string }) {
  const b = BRANDS[props.brand] || BRANDS.other
  return <span className="vh-icon" style={{ background: b.color, color: '#fff' }}>{b.text}</span>
}

export default function AddStorageWizard(props: {
  cfg: ClientConfig
  onClose: () => void
  onDone: (s: FileSource, items: LibraryItem[]) => void
  onGoServers: () => void
}) {
  const { cfg, onClose, onDone, onGoServers } = props
  const [step, setStep] = useState<0 | 1 | 2 | 3>(0)
  const [kind, setKind] = useState<SourceKind>('webdav')
  const [values, setValues] = useState<Record<string, string>>({})
  const [currentDir, setCurrentDir] = useState('')
  const [dirs, setDirs] = useState<DirEntry[]>([])
  const [selected, setSelected] = useState<string[]>([])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [ok, setOk] = useState('')
  const spec = specOf(kind)!
  const providerLabel = CLOUD_PROVIDERS.find((p) => p.value === values.provider)?.label
  const title = step === 0 ? '添加存储' : step === 1 ? `添加 ${providerLabel || spec.label.replace('添加', '')}`
    : step === 2 ? '选择文件夹' : '完成'

  const pick = (k: SourceKind, provider?: string) => {
    const sp = specOf(k)!
    const base = defaultsOf(sp)
    const v: Record<string, string> = { ...base, sync: 'true' }
    if (provider) { v.provider = provider; v.name = `我的${CLOUD_PROVIDERS.find((p) => p.value === provider)?.label || '网盘'}` }
    setKind(k); setValues(v)
    setCurrentDir(''); setDirs([]); setSelected([]); setError(''); setOk(''); setStep(1)
  }

  const makeSource = (): FileSource => {
    const config: Record<string, string> = {}
    for (const [k, v] of Object.entries(values)) if (!['name', 'sync'].includes(k) && v !== '') config[k] = v
    const s: FileSource = {
      id: `src-${Date.now()}`,
      name: (values.name || '').trim() || spec.label.replace(/^添加/, '') || '媒体库',
      kind, enabled: true, sync_enabled: values.sync !== 'false',
      folders: [], config, createdAt: Date.now(),
    }
    s.folders = selected.length ? selected : defaultFolders(s)
    return s
  }

  const test = async () => {
    const bad = validateFields(spec, values)
    if (bad) { setError(bad); return }
    setBusy(true); setError(''); setOk('')
    const s = makeSource()
    try {
      if (!supportsBrowse(s)) {
        setOk(`已登记「${spec.label}」。该协议由 Windows / Android / Android TV 客户端原生连接，Web 端只保存配置，不扫描。`)
        setStep(3)
        return
      }
      const r = await testConnection(s)
      setOk(`连接成功：起始目录共 ${r.entries} 个条目（${
        r.via === 'native' ? 'Windows 客户端原生直连'
          : r.via === 'bridge' ? '同源连接桥'
            : r.via === 'direct' ? '浏览器直连' : '自动通道'}）`)
      setCurrentDir(values.path || '/')
      const entries = await browseDir(s, values.path || '/')
      setDirs(entries.filter((e) => e.isDir))
      setStep(2)
    } catch (e) { setError(`连接失败：${String(e)}`) }
    finally { setBusy(false) }
  }

  const browse = async (dir: string) => {
    setBusy(true); setError('')
    try {
      const entries = await browseDir(makeSource(), dir)
      setCurrentDir(dir)
      setDirs(entries.filter((e) => e.isDir))
    } catch (e) { setError(`浏览失败：${String(e)}`) }
    finally { setBusy(false) }
  }

  const finish = async () => {
    setBusy(true); setError('')
    const s = makeSource()
    if (!supportsBrowse(s)) { onDone(s, []); return }
    try {
      const videos = await listVideos(s, s.folders)
      const fresh: LibraryItem[] = []
      const key = cfg.preferences.tmdbApiKey
      for (let i = 0; i < videos.length; i++) {
        const parsed = parseName(videos[i].name)
        const meta = key && i < 60 ? await tmdbSearch(parsed, key) : null
        fresh.push(makeItem(s.id, videos[i], parsed, meta))
      }
      onDone(s, fresh)
    } catch (e) { setError(`扫描失败：${String(e)}`) }
    finally { setBusy(false) }
  }

  return (
    <div className="overlay wizard-overlay">
      <div className="wizard" data-step={step} role="dialog" aria-modal="true" aria-label={title}>
        <header className="wizard-head flow-head">
          <button type="button" className="flow-back" onClick={step === 0 ? onClose : () => setStep((step - 1) as 0 | 1 | 2 | 3)}
            aria-label={step === 0 ? '关闭' : '返回'}>
            <IconChevronLeft />
          </button>
          <div className="flow-titles">
            <h2>{title}</h2>
            <small>{step === 0 ? '第 1 步 / 共 3 步 · 选择存储类型'
              : step === 1 ? '第 2 步 / 共 3 步 · 连接信息与登录'
                : step === 2 ? '第 3 步 / 共 3 步 · 选择要扫描的文件夹' : '第 3 步 / 共 3 步 · 确认并完成'}</small>
          </div>
          {step === 0 || step === 2
            ? <button type="button" className="flow-x" onClick={onClose} aria-label="关闭"><IconClose /></button>
            : <button type="button" className="flow-act" disabled={busy} onClick={() => void (step === 3 ? finish() : test())}>
              {busy ? '处理中…' : step === 3 ? '完成' : '下一步'}
            </button>}
        </header>
        {step === 0 && <div className="wizard-body flow-kinds">
          {KIND_GROUPS.map((group) => (
            <section className="kind-group" key={group}>
              <h3>{group}</h3>
              {group === '云盘存储' ? (
                <>
                  <button className="kind-row" onClick={() => pick('alist')}>
                    <BrandIcon brand="alist" /><span className="kind-text"><strong>AList / OpenList 网盘</strong><small>已挂载的网盘统一入口，填地址与令牌即可</small></span><span className="chev">›</span>
                  </button>
                  {CLOUD_PROVIDERS.map((p) => (
                    <button className="kind-row" key={p.value} onClick={() => pick('cloud', p.value)}>
                      <BrandIcon brand={p.value} /><span className="kind-text"><strong>{p.label}</strong></span><span className="chev">›</span>
                    </button>
                  ))}
                </>
              ) : (
                <>
                  {KIND_SPECS.filter((s) => s.group === group).map((s) => (
                    <button className="kind-row" key={s.kind} onClick={() => pick(s.kind)}>
                      <span className="folder-icon small">▤</span>
                      <span className="kind-text"><strong>{s.kind === 'smb' ? 'SMB / NAS' : s.kind === 'webdav' ? 'WebDAV / AList' : '本地目录'}</strong><small>{s.summary}</small></span>
                      <span className="chev">›</span>
                    </button>
                  ))}
                </>
              )}
            </section>
          ))}
          <div className="hint">影视服务器（Emby / Jellyfin / Plex）请在
            <button className="link inline" onClick={onGoServers}>「影视服务器」页</button>添加。</div>
        </div>}

        {step === 1 && <div className="wizard-body vh-form flow-form">
          <div className="vh-toggle-row"><span>是否允许云端同步</span>
            <button type="button" className={`vh-switch ${values.sync === 'false' ? '' : 'on'}`}
              onClick={() => setValues({ ...values, sync: values.sync === 'false' ? 'true' : 'false' })} />
          </div>
          <FieldForm fields={spec.fields} values={values} onChange={(v) => { setValues(v); setError(''); setOk('') }} columns={1} />
          {kind === 'cloud' && values.auth_method === 'alist' && <div className="form-ok">
            推荐直接<button className="link inline" onClick={() => pick('alist')}>改用「AList 网盘」</button>
            ：在 AList 里挂载网盘（同样是扫码授权，不用手填 Cookie），这里填 AList 地址即可浏览与播放。
          </div>}
          <HelpPanel title={spec.label} help={spec.help} doc={spec.doc} />
          <div className="form-note">{isNativeSource(makeSource())
            ? 'Windows 客户端原生直连：可直接测试连接、浏览目录并扫描本地/共享文件夹。'
            : kind === 'cloud'
              ? '默认由客户端扫码 / 账号授权，不需要手填 Cookie；Web 端建议用 AList 挂载后连接。'
              : CORS_NOTE}</div>
          {error && <div className="form-error">{error}</div>}
          {ok && <div className="form-ok">{ok}</div>}
          <div className="form-actions">
            <button className="primary" disabled={busy} onClick={() => void test()}>{busy ? '连接中…' : '测试连接 / 下一步'}</button>
            <button onClick={() => setStep(0)}>返回</button>
          </div>
        </div>}

        {step === 2 && <div className="wizard-body flow-browse">
          <div className="folder-path">
            <span>当前目录：<code>{currentDir || '/'}</code></span>
            <div className="inline-actions">
              <input value={currentDir} onChange={(e) => setCurrentDir(e.target.value)} placeholder="/Movies" />
              <button onClick={() => void browse(currentDir || '/')}>浏览</button>
              {currentDir && currentDir !== '/' && <button onClick={() => void browse(currentDir.replace(/\/[^/]*$/, '') || '/')}>上一级</button>}
            </div>
          </div>
          <div className="vh-group">
            {dirs.length ? dirs.map((d) => (
              <div className="vh-row-item" key={d.path}>
                <span className="vh-icon folder">▤</span>
                <span style={{ flex: 1 }} onClick={() => void browse(d.path)}>{d.name}<span className="sub">{d.path}</span></span>
                <input type="checkbox" checked={selected.includes(d.path)}
                  onChange={(e) => setSelected(e.target.checked ? [...selected, d.path] : selected.filter((x) => x !== d.path))} />
              </div>
            )) : <div className="vh-row-item"><span>没有子文件夹，将扫描当前目录本身</span></div>}
          </div>
          {error && <div className="form-error">{error}</div>}
          <div className="form-actions"><button className="primary" onClick={() => setStep(3)}>下一步（已选 {selected.length} 个文件夹）</button></div>
        </div>}

        {step === 3 && <div className="wizard-body flow-confirm">
          <div className="vh-group"><div className="vh-row-item">
            <span className="vh-icon folder">▤</span>
            <span>{makeSource().name}<span className="sub">{spec.label} · {supportsBrowse(makeSource()) ? `${selected.length || 1} 个文件夹` : '客户端原生连接'}</span></span>
          </div></div>
          <div className="form-note">{supportsBrowse(makeSource())
            ? '完成后扫描所选文件夹里的视频，按文件名识别电影/剧集并生成海报墙；配置可选云端同步到其他设备。'
            : '完成后只保存连接配置（可跨设备同步）。请在 Windows / Android / Android TV 客户端里完成授权与媒体扫描。'}</div>
          {error && <div className="form-error">{error}</div>}
          <div className="form-actions">
            <button className="primary" disabled={busy} onClick={() => void finish()}>{busy ? '扫描刮削中…' : '完成'}</button>
            <button onClick={() => setStep(supportsBrowse(makeSource()) ? 2 : 1)}>返回</button>
          </div>
        </div>}
      </div>
    </div>
  )
}

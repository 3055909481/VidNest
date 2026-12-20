import { useState } from 'react'
import type { ClientConfig, FileSource, LibraryItem, SourceKind } from './config'
import {
  KIND_GROUPS, KIND_SPECS, defaultsOf, specOf, validateFields,
} from './storageCatalog'
import { FieldForm, HelpPanel } from './StorageForm'
import {
  browseDir, listVideos, testConnection, supportsBrowse, defaultFolders, isNativeSource, CORS_NOTE, type DirEntry,
} from './connectors'
import { makeItem, parseName, tmdbSearch } from './scraper'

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

  const pick = (k: SourceKind) => {
    setKind(k)
    setValues(defaultsOf(specOf(k)!))
    setCurrentDir('')
    setDirs([])
    setSelected([])
    setError('')
    setOk('')
    setStep(1)
  }

  const makeSource = (): FileSource => {
    const config: Record<string, string> = {}
    for (const [k, v] of Object.entries(values)) if (k !== 'name' && v !== '') config[k] = v
    const s: FileSource = {
      id: `src-${Date.now()}`,
      name: (values.name || '').trim() || spec.label.replace(/^添加/, '') || '媒体库',
      kind, enabled: true, sync_enabled: true,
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

  const titles = ['添加存储', `连接信息 · ${spec.label}`, '选择影片文件夹', '完成']

  return (
    <div className="overlay wizard-overlay">
      <div className="wizard">
        <div className="wizard-head">
          <div><h2>{titles[step]}</h2>{step > 0 && <div className="wizard-sub">{spec.summary}</div>}</div>
          <button className="close-x" onClick={onClose}>✕</button>
        </div>
        {step === 0 && <div className="wizard-body">
          {KIND_GROUPS.map((group) => (
            <section className="kind-group" key={group}>
              <h3>{group}</h3>
              {KIND_SPECS.filter((s) => s.group === group).map((s) => (
                <button className="kind-row" key={s.kind} onClick={() => pick(s.kind)}>
                  <span className="folder-icon small">▤</span>
                  <span className="kind-text"><strong>{s.label}</strong><small>{s.summary}</small></span>
                  {s.platform === 'native' && <span className="tag">客户端</span>}
                  <span className="chev">›</span>
                </button>
              ))}
            </section>
          ))}
          <div className="hint">影视服务器（Emby / Jellyfin / Plex）请在
            <button className="link inline" onClick={onGoServers}>「影视服务器」页</button>添加。</div>
        </div>}

        {step === 1 && <div className="wizard-body">
          <FieldForm fields={spec.fields} values={values} onChange={(v) => { setValues(v); setError(''); setOk('') }} />
          <HelpPanel title={spec.label} help={spec.help} doc={spec.doc} />
          {kind === 'cloud' && values.auth_method === 'alist' && <div className="form-ok">
            推荐直接<button className="link inline" onClick={() => pick('alist')}>改用「AList 网盘」</button>
            ：在 AList 里挂载网盘（同样是扫码授权，不用手填 Cookie），这里填 AList 地址即可浏览与播放。
          </div>}
          <div className="form-note">{isNativeSource(makeSource())
            ? 'Windows 客户端原生直连：可直接测试连接、浏览目录并扫描本地/共享文件夹。'
            : spec.platform === 'native'
              ? '此协议需客户端原生授权连接；Web 端可先登记配置，之后在客户端里完成授权与扫描。'
              : CORS_NOTE}</div>
          {error && <div className="form-error">{error}</div>}
          {ok && <div className="form-ok">{ok}</div>}
          <div className="form-actions">
            <button onClick={() => setStep(0)}>上一步</button>
            <button className="primary" disabled={busy} onClick={() => void test()}>{busy ? '连接中…' : '测试连接 / 下一步'}</button>
          </div>
        </div>}

        {step === 2 && <div className="wizard-body">
          <div className="folder-path">
            <span>当前目录：<code>{currentDir || '/'}</code></span>
            <div className="inline-actions">
              <input value={currentDir} onChange={(e) => setCurrentDir(e.target.value)} placeholder="/Movies" />
              <button onClick={() => void browse(currentDir || '/')}>浏览</button>
              {currentDir && currentDir !== '/' && <button onClick={() => void browse(currentDir.replace(/\/[^/]*$/, '') || '/')}>上一级</button>}
            </div>
          </div>
          <div className="folder-tree">
            {dirs.length ? dirs.map((d) => (
              <div className="switch-line" key={d.path}>
                <span className="dir-open" onClick={() => void browse(d.path)}>▤ {d.name}<small> {d.path}</small></span>
                <input type="checkbox" checked={selected.includes(d.path)}
                  onChange={(e) => setSelected(e.target.checked ? [...selected, d.path] : selected.filter((x) => x !== d.path))} />
              </div>
            )) : <div className="hint">没有子文件夹，将扫描当前目录本身</div>}
          </div>
          {error && <div className="form-error">{error}</div>}
          <div className="hint">点击文件夹名可进入子目录；勾选后会把该目录下所有视频导入媒体库。</div>
          <div className="form-actions">
            <button onClick={() => setStep(1)}>上一步</button>
            <button className="primary" onClick={() => setStep(3)}>下一步（已选 {selected.length} 个文件夹）</button>
          </div>
        </div>}

        {step === 3 && <div className="wizard-body">
          <div className="recap">
            <strong>{makeSource().name}</strong>
            <span>{spec.label} · {supportsBrowse(makeSource()) ? `${selected.length || 1} 个文件夹` : '客户端原生连接'}</span>
          </div>
          <div className="form-note">{supportsBrowse(makeSource())
            ? '完成后扫描所选文件夹里的视频，按文件名识别电影/剧集并生成海报墙；配置可选云端同步到其他设备。'
            : '完成后只保存连接配置（可跨设备同步）。请在 Windows / Android / Android TV 客户端里完成授权与媒体扫描。'}</div>
          {error && <div className="form-error">{error}</div>}
          <div className="form-actions">
            <button onClick={() => setStep(supportsBrowse(makeSource()) ? 2 : 1)}>上一步</button>
            <button className="primary" disabled={busy} onClick={() => void finish()}>{busy ? '扫描刮削中…' : '完成'}</button>
          </div>
        </div>}
      </div>
    </div>
  )
}

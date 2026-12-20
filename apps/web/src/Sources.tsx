import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { api } from './api'
import type { Source } from './types'

type Kind = 'local' | 'webdav' | 'smb' | 'alist' | 'emby' | 'jellyfin'

interface Field {
  key: string
  label: string
  placeholder?: string
  type?: string
}

const KINDS: Kind[] = ['local', 'webdav', 'smb', 'alist', 'emby', 'jellyfin']
const KIND_LABELS: Record<Kind, string> = {
  local: '本地目录',
  webdav: 'WebDAV',
  smb: 'SMB / CIFS',
  alist: 'AList 网盘',
  emby: 'Emby（VidHub 身份）',
  jellyfin: 'Jellyfin（VidHub 身份）',
}

const FIELDS: Record<Kind, Field[]> = {
  local: [{ key: 'root', label: '媒体根目录（绝对路径）', placeholder: '/media/movies' }],
  webdav: [
    { key: 'url', label: 'WebDAV 地址', placeholder: 'https://nas.example.com/dav' },
    { key: 'username', label: '用户名' },
    { key: 'password', label: '密码', type: 'password' },
    { key: 'root', label: '起始目录（可选）', placeholder: '/' },
  ],
  smb: [
    { key: 'host', label: '主机', placeholder: '192.168.1.10' },
    { key: 'port', label: '端口（可选）', placeholder: '445' },
    { key: 'share', label: '共享名', placeholder: 'media' },
    { key: 'domain', label: '域（可选）' },
    { key: 'username', label: '用户名' },
    { key: 'password', label: '密码', type: 'password' },
    { key: 'root', label: '起始目录（可选）', placeholder: '/' },
  ],
  alist: [
    { key: 'url', label: 'AList 地址', placeholder: 'http://nas:5244' },
    { key: 'username', label: '用户名' },
    { key: 'password', label: '密码', type: 'password' },
    { key: 'token', label: 'Token（可选，直接配置可跳过登录）' },
    { key: 'mode', label: '播放模式 proxy / auto / redirect', placeholder: 'proxy' },
    { key: 'root', label: '起始目录（可选）', placeholder: '/' },
  ],
  // 出站身份由服务端统一伪装为 VidHub（避免 Emby 库风控封号），此处只需连接凭据
  emby: [
    { key: 'url', label: 'Emby 地址', placeholder: 'http://emby.example.com:8096' },
    { key: 'api_key', label: 'API Key', type: 'password' },
    { key: 'user_id', label: '用户 ID（可选）' },
  ],
  jellyfin: [
    { key: 'url', label: 'Jellyfin 地址', placeholder: 'http://jellyfin.example.com:8096' },
    { key: 'api_key', label: 'API Key', type: 'password' },
    { key: 'user_id', label: '用户 ID（可选）' },
  ],
}

function emptyValues(kind: Kind): Record<string, string> {
  const v: Record<string, string> = {}
  for (const f of FIELDS[kind]) v[f.key] = ''
  return v
}

export default function Sources() {
  const qc = useQueryClient()
  const [kind, setKind] = useState<Kind>('local')
  const [name, setName] = useState('')
  const [values, setValues] = useState<Record<string, string>>(emptyValues('local'))
  const [editingId, setEditingId] = useState<string | null>(null)
  const [msg, setMsg] = useState('')
  const [testMsg, setTestMsg] = useState('')

  const sources = useQuery({ queryKey: ['sources'], queryFn: api.sources })
  const tasks = useQuery({ queryKey: ['tasks'], queryFn: api.tasks, retry: false })

  const switchKind = (k: Kind) => {
    setKind(k)
    setValues(emptyValues(k))
    setTestMsg('')
  }

  const buildConfig = (): Record<string, unknown> => {
    const cfg: Record<string, unknown> = {}
    for (const f of FIELDS[kind]) {
      const v = (values[f.key] ?? '').trim()
      if (v === '') continue
      if (f.key === 'port') {
        cfg[f.key] = Number(v)
        continue
      }
      cfg[f.key] = v
    }
    return cfg
  }

  const resetForm = () => {
    setEditingId(null)
    setName('')
    setKind('local')
    setValues(emptyValues('local'))
    setTestMsg('')
  }

  const save = useMutation({
    mutationFn: async () => {
      const config = buildConfig()
      if (editingId) return api.updateSource(editingId, { name: name.trim(), config })
      return api.createSource({ kind, name: name.trim(), config })
    },
    onSuccess: () => {
      setMsg(editingId ? '媒体源已更新' : '媒体源已添加')
      resetForm()
      qc.invalidateQueries({ queryKey: ['sources'] })
    },
    onError: (e) => setMsg('保存失败：' + String(e)),
  })

  const remove = useMutation({
    mutationFn: (id: string) => api.deleteSource(id),
    onSuccess: () => {
      setMsg('媒体源已删除（关联条目与播放进度已清理）')
      qc.invalidateQueries({ queryKey: ['sources'] })
      qc.invalidateQueries({ queryKey: ['movies'] })
      qc.invalidateQueries({ queryKey: ['shows'] })
      qc.invalidateQueries({ queryKey: ['continue'] })
    },
    onError: (e) => setMsg('删除失败：' + String(e)),
  })

  const scan = useMutation({
    mutationFn: (id: string) => api.scan(id),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['movies'] })
      qc.invalidateQueries({ queryKey: ['shows'] })
    },
    onError: (e) => setMsg('扫描失败：' + String(e)),
  })

  const test = useMutation({
    mutationFn: () => api.testSource(kind, buildConfig()),
    onSuccess: (r) => setTestMsg(r.ok ? `连接成功，发现 ${r.entries ?? 0} 个视频` : `连接失败：${r.error ?? '未知错误'}`),
    onError: (e) => setTestMsg('连接失败：' + String(e)),
  })

  const runTask = useMutation({
    mutationFn: (n: string) => api.runTask(n),
    onSuccess: () => {
      setMsg('任务已触发，稍后刷新查看状态')
      window.setTimeout(() => qc.invalidateQueries({ queryKey: ['tasks'] }), 800)
    },
    onError: (e) => setMsg('触发失败：' + String(e)),
  })

  const startEdit = (s: Source) => {
    const k = (KINDS as string[]).includes(s.kind) ? (s.kind as Kind) : 'local'
    setEditingId(s.id)
    setKind(k)
    setName(s.name)
    const v = emptyValues(k)
    for (const f of FIELDS[k]) {
      const raw = s.config[f.key]
      if (raw !== undefined && raw !== null) v[f.key] = String(raw)
    }
    setValues(v)
    setTestMsg('')
  }

  return (
    <div className="sources">
      <div className="source-form">
        <div className="form-row">
          {KINDS.map((k) => (
            <button
              key={k}
              className={kind === k ? 'chip active' : 'chip'}
              onClick={() => switchKind(k)}
              disabled={!!editingId && kind !== k}
            >
              {KIND_LABELS[k]}
            </button>
          ))}
          <input placeholder="媒体源名称" value={name} onChange={(e) => setName(e.target.value)} />
        </div>
        <div className="form-grid">
          {FIELDS[kind].map((f) => (
            <input
              key={f.key}
              type={f.type ?? 'text'}
              placeholder={f.label}
              value={values[f.key] ?? ''}
              onChange={(e) => setValues({ ...values, [f.key]: e.target.value })}
            />
          ))}
        </div>
        <div className="form-actions">
          <button className="primary" onClick={() => save.mutate()} disabled={!name.trim() || save.isPending}>
            {editingId ? '保存修改' : '添加媒体源'}
          </button>
          <button onClick={() => test.mutate()} disabled={test.isPending}>测试连接</button>
          {editingId && <button onClick={resetForm}>取消编辑</button>}
          {testMsg && <span className="hint">{testMsg}</span>}
        </div>
        {editingId && <div className="hint">编辑时密码/Token 显示为 *** 表示保留原值，不修改即可。</div>}
      </div>
      {msg && <div className="scan-result">{msg}</div>}

      {sources.data?.items.map((s) => (
        <div className="source-row" key={s.id}>
          <div>
            <strong>{s.name}</strong> <span className="kind">{s.kind}</span>{' '}
            {!s.enabled && <span className="kind">已禁用</span>}
            <div className="path">{String(s.config.url ?? s.config.root ?? s.config.host ?? '')}</div>
            {s.last_scan_at && <div className="hint">上次扫描：{s.last_scan_at}</div>}
          </div>
          <div className="row-actions">
            <button onClick={() => scan.mutate(s.id)} disabled={scan.isPending}>
              {scan.isPending ? '扫描中…' : '扫描'}
            </button>
            <button onClick={() => startEdit(s)}>编辑</button>
            <button
              onClick={() => {
                if (window.confirm(`删除媒体源「${s.name}」？其条目与播放进度将一并清理`)) remove.mutate(s.id)
              }}
            >
              删除
            </button>
          </div>
        </div>
      ))}
      {sources.isError && <div className="empty">加载媒体源失败：{String(sources.error)}</div>}
      {scan.data && (
        <div className="scan-result">
          扫描完成：新增 {scan.data.added} / 更新 {scan.data.updated} / 跳过 {scan.data.skipped}
        </div>
      )}

      {tasks.data && tasks.data.items.length > 0 && (
        <div className="tasks-box">
          <h3>后台任务</h3>
          <table className="tasks-table">
            <thead>
              <tr><th>任务</th><th>间隔</th><th>上次运行</th><th>结果</th><th></th></tr>
            </thead>
            <tbody>
              {tasks.data.items.map((t) => (
                <tr key={t.name}>
                  <td>{t.name}</td>
                  <td>{t.interval_seconds > 0 ? `${Math.max(1, Math.round(t.interval_seconds / 60))} 分钟` : '仅手动'}</td>
                  <td>{t.last_run ? new Date(t.last_run).toLocaleString() : '—'}</td>
                  <td>{t.running ? '运行中…' : t.last_error ? `失败：${t.last_error}` : (t.last_summary ?? '—')}</td>
                  <td>
                    <button onClick={() => runTask.mutate(t.name)} disabled={t.running}>运行</button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  )
}

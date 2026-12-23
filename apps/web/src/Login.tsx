import { useState, type FormEvent } from 'react'
import {
  api, currentServerDisplay, deviceId, normalizeServerUrl, saveServerUrl, saveTokens, testServer,
} from './api'

interface Props {
  onAuthed: (user: { id: string; username: string; role: string }) => void
  onClose: () => void
}

export default function Login({ onAuthed, onClose }: Props) {
  const [mode, setMode] = useState<'login' | 'register'>('login')
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [showServer, setShowServer] = useState(false)
  const [initialServer] = useState(() => currentServerDisplay())
  const [serverInput, setServerInput] = useState(() => currentServerDisplay())
  const [serverNote, setServerNote] = useState('')
  const [testing, setTesting] = useState(false)

  const submit = async (e: FormEvent) => {
    e.preventDefault()
    setBusy(true)
    setError('')
    if (serverInput.trim() && normalizeServerUrl(serverInput) !== normalizeServerUrl(initialServer)) saveServerUrl(serverInput)
    try {
      const res = mode === 'login'
        ? await api.login(username.trim(), password, deviceId())
        : await api.register(username.trim(), password, deviceId())
      saveTokens({ access: res.access_token, refresh: res.refresh_token })
      onAuthed(res.user)
    } catch (err) {
      const msg = String(err)
      if (msg.includes('401')) setError('用户名或密码错误')
      else if (msg.includes('409')) setError('用户名已被占用')
      else if (msg.includes('400')) setError('用户名 3-32 位、密码至少 6 位')
      else if (/Failed to fetch|NetworkError|Load failed|TypeError/i.test(msg)) {
        setShowServer(true)
        setError(`无法连接服务端 ${currentServerDisplay()}，请在下方「服务器设置」填 Docker 服务端地址（默认端口 8080），并确认容器已启动。`)
      } else setError('请求失败：' + msg.slice(0, 120))
    } finally {
      setBusy(false)
    }
  }

  const doTest = async () => {
    setTesting(true)
    setServerNote('')
    const r = await testServer(serverInput)
    if (r.ok) {
      saveServerUrl(r.url)
      setServerInput(r.url)
      setServerNote(`✓ 连接成功：${r.url}`)
    } else {
      setServerNote(`✕ ${r.detail}（${r.url}）`)
    }
    setTesting(false)
  }

  return (
    <div className="overlay login-overlay" onClick={onClose}>
      <form className="login-card" onSubmit={submit} onClick={(e) => e.stopPropagation()}>
        <button type="button" className="close-x login-close" onClick={onClose}>✕</button>
        <div className="brand">VidRidge</div>
        <div className="login-sub">{mode === 'login' ? '登录以开启跨设备同步（可选）' : '创建账号（首个用户为管理员）'}</div>
        <input
          placeholder="用户名"
          value={username}
          onChange={(e) => setUsername(e.target.value)}
          autoComplete="username"
        />
        <input
          type="password"
          placeholder="密码"
          value={password}
          onChange={(e) => setPassword(e.target.value)}
          autoComplete={mode === 'login' ? 'current-password' : 'new-password'}
        />
        {error && <div className="login-error">{error}</div>}
        <button type="submit" disabled={busy || !username || !password}>
          {busy ? '请稍候…' : mode === 'login' ? '登录' : '注册并登录'}
        </button>
        <button type="button" className="link-btn" onClick={() => { setMode(mode === 'login' ? 'register' : 'login'); setError('') }}>
          {mode === 'login' ? '没有账号？去注册' : '已有账号？去登录'}
        </button>
        <button type="button" className="link-btn small" onClick={() => setShowServer(!showServer)}>
          服务器设置 · {currentServerDisplay()}
        </button>
        {showServer && <div className="server-settings">
          <label>服务端地址（Docker 部署填宿主机 IP + 端口）</label>
          <input value={serverInput} onChange={(e) => { setServerInput(e.target.value); setServerNote('') }}
            placeholder="http://192.168.1.10:8080" spellCheck={false} />
          <div className="server-actions">
            <button type="button" disabled={testing} onClick={() => void doTest()}>{testing ? '测试中…' : '测试连接'}</button>
            <button type="button" onClick={() => { saveServerUrl(''); setServerInput(currentServerDisplay()); setServerNote('已恢复默认地址') }}>恢复默认</button>
          </div>
          {serverNote && <div className={serverNote.startsWith('✓') ? 'server-ok' : 'login-error'}>{serverNote}</div>}
          <small>服务端只需 Docker：`cd deploy && docker compose up -d`；浏览器直接访问服务端地址时留空即可（同源）。</small>
        </div>}
      </form>
    </div>
  )
}

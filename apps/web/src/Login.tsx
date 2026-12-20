import { useState } from 'react'
import { api, deviceId, saveTokens } from './api'

interface Props {
  onAuthed: (user: { id: string; username: string; role: string }) => void
}

export default function Login({ onAuthed }: Props) {
  const [mode, setMode] = useState<'login' | 'register'>('login')
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const submit = async (e: React.FormEvent) => {
    e.preventDefault()
    setBusy(true)
    setError('')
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
      else setError('请求失败：' + msg.slice(0, 120))
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="login-wrap">
      <form className="login-card" onSubmit={submit}>
        <div className="brand">VidNest</div>
        <div className="login-sub">{mode === 'login' ? '登录你的媒体中心' : '创建账号（首个用户为管理员）'}</div>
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
      </form>
    </div>
  )
}

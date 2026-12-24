import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react'
import { api, deviceId, hasToken, saveTokens } from './api'

const CODE_RE = /^[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}$/
const PLATFORM_LABELS: Record<string, string> = {
  'android-tv': 'Android TV',
  android: 'Android',
  ios: 'iOS',
  windows: 'Windows',
  macos: 'macOS',
  linux: 'Linux',
  web: '网页',
}

/** 规范化为 XXXX-XXXX：大写、去分隔符、最多 8 位 */
function normalizePairCode(raw: string): string {
  const chars = raw.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 8)
  return chars.length > 4 ? `${chars.slice(0, 4)}-${chars.slice(4)}` : chars
}

function platformLabel(p: string): string {
  return PLATFORM_LABELS[p.toLowerCase()] || p || '未知设备'
}

function friendlyError(err: unknown): string {
  const msg = String(err)
  if (msg.includes('404')) return '配对码无效或已过期，请在电视上重新生成后再试。'
  if (msg.includes('429')) return '尝试次数过多，请稍后再试。'
  if (msg.includes('401')) return '用户名或密码错误。'
  if (msg.includes('409')) return '用户名已被占用，请换一个。'
  if (msg.includes('403')) return '服务端已关闭注册，请使用已有账号登录。'
  if (/Failed to fetch|NetworkError|Load failed/i.test(msg)) return '无法连接 VidNest 服务端，请确认手机与电视在同一网络。'
  return '请求失败，请稍后重试。'
}

type Stage = 'code' | 'login' | 'loading' | 'confirm' | 'done' | 'denied' | 'invalid'

interface PairInfo {
  user_code: string
  device_name: string
  platform: string
  expires_in: number
}

export default function PairPage() {
  const initial = normalizePairCode(new URLSearchParams(location.search).get('code') || '')
  const [stage, setStage] = useState<Stage>('code')
  const [codeInput, setCodeInput] = useState(initial)
  const [pendingCode, setPendingCode] = useState('')
  const [info, setInfo] = useState<PairInfo | null>(null)
  const [remaining, setRemaining] = useState(0)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [authMode, setAuthMode] = useState<'login' | 'register'>('login')
  const [authUser, setAuthUser] = useState('')
  const [doneDevice, setDoneDevice] = useState('')
  const startedRef = useRef(false)

  const loadInspect = useCallback(async (code: string) => {
    setStage('loading')
    setError('')
    try {
      const data = await api.inspectDeviceCode(code)
      setInfo(data)
      setRemaining(Math.max(0, data.expires_in))
      setStage('confirm')
    } catch (e) {
      setError(friendlyError(e))
      setStage('invalid')
    }
  }, [])

  const resolveCode = useCallback(async (raw: string) => {
    const code = normalizePairCode(raw)
    setCodeInput(code)
    if (!CODE_RE.test(code)) {
      setError('请输入电视上显示的 8 位配对码（不含 0、1、I、O）。')
      return
    }
    setError('')
    setPendingCode(code)
    setBusy(true)
    try {
      if (!hasToken()) {
        setStage('login')
        return
      }
      try {
        const me = await api.me()
        setAuthUser(me.username)
      } catch {
        setStage('login')
        return
      }
      await loadInspect(code)
    } finally {
      setBusy(false)
    }
  }, [loadInspect])

  // 首次打开带 code 的链接时自动进入确认流程
  useEffect(() => {
    if (startedRef.current) return
    startedRef.current = true
    if (CODE_RE.test(normalizePairCode(initial))) void resolveCode(initial)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  // 确认页倒计时，过期后立即提示重新生成
  useEffect(() => {
    if (stage !== 'confirm') return
    const t = window.setInterval(() => {
      setRemaining((v) => {
        if (v <= 1) {
          window.clearInterval(t)
          setError('配对码已过期，请在电视上重新生成二维码。')
          setStage('invalid')
          return 0
        }
        return v - 1
      })
    }, 1000)
    return () => window.clearInterval(t)
  }, [stage])

  const submitCode = (e: FormEvent) => {
    e.preventDefault()
    void resolveCode(codeInput)
  }

  const submitAuth = async (e: FormEvent) => {
    e.preventDefault()
    const user = username.trim()
    if (!user || !password) {
      setError('请填写用户名与密码。')
      return
    }
    setBusy(true)
    setError('')
    try {
      const res = authMode === 'login'
        ? await api.login(user, password, deviceId())
        : await api.register(user, password, deviceId())
      saveTokens({ access: res.access_token, refresh: res.refresh_token })
      setAuthUser(res.user.username)
      await loadInspect(pendingCode)
    } catch (err) {
      setError(friendlyError(err))
    } finally {
      setBusy(false)
    }
  }

  const approve = async (deny: boolean) => {
    setBusy(true)
    setError('')
    try {
      const r = await api.approveDeviceCode(pendingCode, deny)
      if (deny) {
        setStage('denied')
      } else {
        setDoneDevice(r.device_name || info?.device_name || '电视')
        setStage('done')
      }
    } catch (err) {
      setError(friendlyError(err))
      setStage('invalid')
    } finally {
      setBusy(false)
    }
  }

  const reset = () => {
    setStage('code')
    setInfo(null)
    setError('')
    setRemaining(0)
    setCodeInput('')
    setPendingCode('')
  }

  const mmss = `${String(Math.floor(remaining / 60)).padStart(2, '0')}:${String(remaining % 60).padStart(2, '0')}`

  return (
    <div className="pair-page">
      <div className="pair-card">
        <div className="pair-brand">
          <span className="pair-brand-mark">V</span>
          <span className="pair-brand-text">VidRidge</span>
          <span className="pair-brand-tag">跨设备配对</span>
        </div>

        {stage === 'code' && (
          <>
            <h1 className="pair-title">输入电视上的配对码</h1>
            <p className="pair-desc">在电视/大屏打开 VidNest，选择「扫码配对」；用手机相机扫描电视上的二维码会自动打开本页，也可以手动输入电视上显示的 8 位短码。</p>
            <form onSubmit={submitCode} className="pair-form">
              <label className="pair-label" htmlFor="pair-code">配对码</label>
              <input
                id="pair-code"
                className="pair-input pair-code-input"
                value={codeInput}
                onChange={(e) => { setCodeInput(normalizePairCode(e.target.value)); setError('') }}
                placeholder="ABCD-EFGH"
                autoComplete="off"
                autoCapitalize="characters"
                spellCheck={false}
                maxLength={9}
              />
              {error && <div className="pair-error">{error}</div>}
              <button type="submit" className="pair-primary" disabled={busy || !codeInput}>
                {busy ? '检查中…' : '继续'}
              </button>
            </form>
            <p className="pair-foot">不登录也能使用本地功能；登录仅用于把账号、影视服务器与播放记录同步到电视。</p>
          </>
        )}

        {stage === 'login' && (
          <>
            <h1 className="pair-title">{authMode === 'login' ? '登录以确认配对' : '注册并确认配对'}</h1>
            <p className="pair-desc">
              配对码 <strong className="pair-code-inline">{pendingCode}</strong>。在手机上完成登录后即可授权电视，之后电视会自动同步你的配置。
            </p>
            <div className="pair-tabs" role="tablist">
              <button type="button" role="tab" aria-selected={authMode === 'login'} className={authMode === 'login' ? 'pair-tab active' : 'pair-tab'} onClick={() => { setAuthMode('login'); setError('') }}>登录</button>
              <button type="button" role="tab" aria-selected={authMode === 'register'} className={authMode === 'register' ? 'pair-tab active' : 'pair-tab'} onClick={() => { setAuthMode('register'); setError('') }}>注册新账号</button>
            </div>
            <form onSubmit={submitAuth} className="pair-form">
              <label className="pair-label" htmlFor="pair-user">用户名</label>
              <input id="pair-user" className="pair-input" value={username} onChange={(e) => { setUsername(e.target.value); setError('') }}
                placeholder="账号用户名" autoComplete="username" autoCapitalize="none" spellCheck={false} />
              <label className="pair-label" htmlFor="pair-pass">密码</label>
              <input id="pair-pass" className="pair-input" type="password" value={password} onChange={(e) => { setPassword(e.target.value); setError('') }}
                placeholder="至少 6 位" autoComplete={authMode === 'login' ? 'current-password' : 'new-password'} />
              {error && <div className="pair-error">{error}</div>}
              <button type="submit" className="pair-primary" disabled={busy || !username.trim() || !password}>
                {busy ? '请稍候…' : authMode === 'login' ? '登录并继续' : '注册并继续'}
              </button>
            </form>
            <button type="button" className="pair-link" onClick={reset}>返回重新输入配对码</button>
          </>
        )}

        {stage === 'loading' && (
          <div className="pair-center">
            <div className="pair-spinner" aria-hidden="true" />
            <p className="pair-desc">正在读取配对信息…</p>
          </div>
        )}

        {stage === 'confirm' && info && (
          <>
            <h1 className="pair-title">允许这台设备登录？</h1>
            <div className="pair-device">
              <div className="pair-device-icon" aria-hidden="true">▣</div>
              <div className="pair-device-main">
                <div className="pair-device-name">{info.device_name}</div>
                <div className="pair-device-sub">{platformLabel(info.platform)} · 配对码 {pendingCode}</div>
              </div>
            </div>
            <div className="pair-meta">
              <div><span>当前账号</span><strong>{authUser}</strong></div>
              <div><span>配对码有效期</span><strong className={remaining <= 30 ? 'pair-warn' : ''}>{mmss}</strong></div>
            </div>
            <p className="pair-note">确认后，这台电视会获得你的登录状态，并自动同步影视服务器、文件源、首页偏好和播放记录。请确认这是你正在操作的电视。</p>
            {error && <div className="pair-error">{error}</div>}
            <div className="pair-actions">
              <button type="button" className="pair-ghost" disabled={busy} onClick={() => void approve(true)}>拒绝</button>
              <button type="button" className="pair-primary" disabled={busy} onClick={() => void approve(false)}>
                {busy ? '授权中…' : '确认登录'}
              </button>
            </div>
            <button type="button" className="pair-link" onClick={reset}>不是这台电视？重新输入配对码</button>
          </>
        )}

        {stage === 'done' && (
          <div className="pair-center">
            <div className="pair-result-ok" aria-hidden="true">✓</div>
            <h1 className="pair-title">已授权「{doneDevice}」</h1>
            <p className="pair-desc">电视会自动登录并同步你的配置与播放记录，现在可以关闭此页面。</p>
          </div>
        )}

        {stage === 'denied' && (
          <div className="pair-center">
            <div className="pair-result-deny" aria-hidden="true">✕</div>
            <h1 className="pair-title">已拒绝配对</h1>
            <p className="pair-desc">电视没有获得登录授权，可以关闭此页面。</p>
          </div>
        )}

        {stage === 'invalid' && (
          <div className="pair-center">
            <div className="pair-result-deny" aria-hidden="true">!</div>
            <h1 className="pair-title">配对未完成</h1>
            <p className="pair-desc">{error || '配对码无效或已过期，请在电视上重新生成。'}</p>
            <button type="button" className="pair-primary" onClick={reset}>重新输入配对码</button>
          </div>
        )}
      </div>
    </div>
  )
}

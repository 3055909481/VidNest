import { useEffect, useState, type ReactNode } from 'react'

/**
 * 全平台统一灵动启动动画（与 Android / Android TV 端时长、曲线和编排完全一致）：
 * 首帧渲染稳定 80ms 后播放 780ms 入场（弹性微旋 Logo + 扩散脉冲光环 + 字标上浮），
 * 待入场结束且 App 缓存就绪（vidridge:ready）后驻留 180ms，再执行 500ms 主界面右→左滑入覆盖并卸载。
 */
export default function LaunchSplash({ children }: { children: ReactNode }) {
  const [phase, setPhase] = useState<'init' | 'intro' | 'reveal' | 'done'>('init')

  useEffect(() => {
    let raf1 = 0
    let raf2 = 0
    let tStart = 0
    let tIntroEnd = 0
    let tFallback = 0
    let tHold = 0
    let tDone = 0
    let introDone = false
    let appReady = false
    let revealStarted = false

    const tryReveal = () => {
      if (revealStarted || !introDone || !appReady) return
      revealStarted = true
      tHold = window.setTimeout(() => {
        setPhase('reveal')
        tDone = window.setTimeout(() => setPhase('done'), 520)
      }, 180)
    }

    const onReady = () => {
      appReady = true
      tryReveal()
    }
    window.addEventListener('vidridge:ready', onReady)
    tFallback = window.setTimeout(onReady, 1400)

    raf1 = window.requestAnimationFrame(() => {
      raf2 = window.requestAnimationFrame(() => {
        tStart = window.setTimeout(() => {
          setPhase('intro')
          tIntroEnd = window.setTimeout(() => {
            introDone = true
            tryReveal()
          }, 780)
        }, 80)
      })
    })

    return () => {
      window.removeEventListener('vidridge:ready', onReady)
      window.cancelAnimationFrame(raf1)
      window.cancelAnimationFrame(raf2)
      window.clearTimeout(tStart)
      window.clearTimeout(tIntroEnd)
      window.clearTimeout(tFallback)
      window.clearTimeout(tHold)
      window.clearTimeout(tDone)
    }
  }, [])

  if (phase === 'done') return <>{children}</>

  return (
    <div className="vid-launch-root" data-phase={phase}>
      <div className="vid-launch-backdrop" aria-hidden="true">
        <div className="vid-launch-stage">
          <div className="vid-launch-icon-box">
            <div className="vid-launch-ring" />
            <div className="vid-launch-logo-wrap">
              <img className="vid-launch-logo" src="/brand-play.png" alt="VidRidge" />
            </div>
          </div>
          <div className="vid-launch-wordmark">
            <div className="vid-launch-title">VidRidge</div>
            <div className="vid-launch-sub">个人媒体中心</div>
          </div>
        </div>
      </div>
      <div className="vid-launch-page">{children}</div>
    </div>
  )
}

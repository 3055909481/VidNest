import { useEffect, useState, type ReactNode } from 'react'

/**
 * 全平台统一启动动画（与 Android / Android TV 端时长与曲线完全一致）：
 * 首帧绘制完成后执行 520ms Logo 弹性浮现，驻留 120ms，再执行 480ms 主界面右→左滑入覆盖，Logo 同步微缩淡出并卸载。
 */
export default function LaunchSplash({ children }: { children: ReactNode }) {
  const [phase, setPhase] = useState<'init' | 'intro' | 'reveal' | 'done'>('init')

  useEffect(() => {
    let raf1 = 0
    let raf2 = 0
    let tReveal = 0
    let tDone = 0
    raf1 = window.requestAnimationFrame(() => {
      raf2 = window.requestAnimationFrame(() => {
        setPhase('intro')
        tReveal = window.setTimeout(() => setPhase('reveal'), 640)
        tDone = window.setTimeout(() => setPhase('done'), 1140)
      })
    })
    return () => {
      window.cancelAnimationFrame(raf1)
      window.cancelAnimationFrame(raf2)
      window.clearTimeout(tReveal)
      window.clearTimeout(tDone)
    }
  }, [])

  if (phase === 'done') return <>{children}</>

  return (
    <div className="vid-launch-root" data-phase={phase}>
      <div className="vid-launch-backdrop" aria-hidden="true">
        <div className="vid-launch-logo-wrap">
          <img className="vid-launch-logo" src="/brand-play.png" alt="VidRidge" />
        </div>
      </div>
      <div className="vid-launch-page">{children}</div>
    </div>
  )
}

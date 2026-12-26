import { useEffect, useState, type ReactNode } from 'react'

/**
 * 全平台统一启动动画（对齐 Android / Android TV 端）：
 * 纯黑画布居中弹性浮现品牌播放图标，随后主界面从右侧平滑滑入覆盖，Logo 同步轻缩淡出并卸载。
 */
export default function LaunchSplash({ children }: { children: ReactNode }) {
  const [phase, setPhase] = useState<'intro' | 'reveal' | 'done'>('intro')

  useEffect(() => {
    const tReveal = window.setTimeout(() => setPhase('reveal'), 360)
    const tDone = window.setTimeout(() => setPhase('done'), 800)
    return () => {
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

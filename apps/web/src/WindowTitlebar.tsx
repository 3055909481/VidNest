import { useEffect, useState } from 'react'
import { isNative } from './native'

/**
 * Windows 桌面端（Tauri）无边框一体化窗口控制条：
 * - 仅在原生桌面壳（isNative）下挂载；浏览器 / 移动端不渲染。
 * - 顶部 14px 透明拖拽条 + 右上角极简浮层控制键（最小化 / 最大化还原 / 关闭），与 Cuvee Windows 视觉一致。
 */
export default function WindowTitlebar({ hidden = false }: { hidden?: boolean }) {
  const [maximized, setMaximized] = useState(false)

  useEffect(() => {
    if (!isNative) return
    document.documentElement.dataset.native = '1'
    let unlisten: (() => void) | undefined
    void import('@tauri-apps/api/window').then(async ({ getCurrentWindow }) => {
      const win = getCurrentWindow()
      try {
        setMaximized(await win.isMaximized())
        unlisten = await win.onResized(async () => {
          try { setMaximized(await win.isMaximized()) } catch { /* 忽略 */ }
        })
      } catch { /* 忽略 */ }
    })
    return () => { unlisten?.() }
  }, [])

  if (!isNative || hidden) return null

  const withWin = (fn: (w: Awaited<ReturnType<typeof import('@tauri-apps/api/window')['getCurrentWindow']>>) => Promise<void>) => {
    void import('@tauri-apps/api/window').then(({ getCurrentWindow }) => fn(getCurrentWindow())).catch(() => { /* 忽略 */ })
  }

  return (
    <>
      <div className="win-drag-strip" data-tauri-drag-region aria-hidden="true" />
      <div className="win-controls" role="group" aria-label="窗口控制">
        <button type="button" className="win-ctrl-btn" title="最小化" aria-label="最小化"
          onClick={() => withWin((w) => w.minimize())}>
          <svg width="10" height="10" viewBox="0 0 10 10" fill="none" stroke="currentColor" strokeWidth="1.15" aria-hidden="true">
            <line x1="1" y1="5" x2="9" y2="5" />
          </svg>
        </button>
        <button type="button" className="win-ctrl-btn" title={maximized ? '还原' : '最大化'} aria-label={maximized ? '还原窗口' : '最大化窗口'}
          onClick={() => withWin(async (w) => { await w.toggleMaximize(); setMaximized(await w.isMaximized()) })}>
          {maximized ? (
            <svg width="10" height="10" viewBox="0 0 10 10" fill="none" stroke="currentColor" strokeWidth="1.1" aria-hidden="true">
              <rect x="1.5" y="3" width="5.5" height="5.5" rx="0.6" />
              <path d="M3 3V1.8c0-.2.1-.3.3-.3h5c.2 0 .2.1.2.3v5c0 .2-.1.3-.3.3H7" />
            </svg>
          ) : (
            <svg width="10" height="10" viewBox="0 0 10 10" fill="none" stroke="currentColor" strokeWidth="1.1" aria-hidden="true">
              <rect x="1.5" y="1.5" width="7" height="7" rx="0.8" />
            </svg>
          )}
        </button>
        <button type="button" className="win-ctrl-btn win-ctrl-close" title="关闭" aria-label="关闭窗口"
          onClick={() => withWin((w) => w.close())}>
          <svg width="10" height="10" viewBox="0 0 10 10" fill="none" stroke="currentColor" strokeWidth="1.15" strokeLinecap="round" aria-hidden="true">
            <line x1="1.5" y1="1.5" x2="8.5" y2="8.5" />
            <line x1="8.5" y1="1.5" x2="1.5" y2="8.5" />
          </svg>
        </button>
      </div>
    </>
  )
}

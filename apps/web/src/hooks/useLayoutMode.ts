import { useEffect, useState } from 'react'

export type LayoutMode = 'desktop' | 'mobile'

/**
 * 计算当前布局模式：
 * - Windows / Tauri 客户端常规窗口保持桌面布局，窄分屏（<760px）自动适配移动布局；
 * - 普通浏览器按 900px 视口宽度区分。
 */
export function resolveLayoutMode(): LayoutMode {
  if (typeof window === 'undefined') return 'desktop'
  const isTauri = '__TAURI_INTERNALS__' in window
  const w = document.documentElement.clientWidth || window.innerWidth
  return (isTauri ? w >= 760 : w >= 900) ? 'desktop' : 'mobile'
}

/** 同步 <html data-platform="..."> 属性并返回当前布局模式 */
export function syncPlatformDataset(): LayoutMode {
  const next = resolveLayoutMode()
  if (typeof document !== 'undefined' && document.documentElement.dataset.platform !== next) {
    document.documentElement.dataset.platform = next
  }
  return next
}

/**
 * 响应式布局模式 Hook（带 120ms resize 防抖），
 * 供 React 层按条件渲染桌面顶栏或移动端顶栏/底栏，避免同时挂载两套导航 DOM。
 */
export function useLayoutMode(): LayoutMode {
  const [mode, setMode] = useState<LayoutMode>(() => syncPlatformDataset())
  useEffect(() => {
    let timer: number | null = null
    const onResize = () => {
      if (timer !== null) window.clearTimeout(timer)
      timer = window.setTimeout(() => {
        timer = null
        setMode(syncPlatformDataset())
      }, 120)
    }
    setMode(syncPlatformDataset())
    window.addEventListener('resize', onResize)
    return () => {
      if (timer !== null) window.clearTimeout(timer)
      window.removeEventListener('resize', onResize)
    }
  }, [])
  return mode
}

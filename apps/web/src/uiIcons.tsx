// 桌面/流程通用内联 SVG 图标（比 Unicode 字符在各平台渲染更一致）
import type { CSSProperties } from 'react'

interface IconProps { size?: number; className?: string; style?: CSSProperties }

function svgProps(size: number, className?: string) {
  return {
    width: size, height: size, viewBox: '0 0 24 24', fill: 'none',
    stroke: 'currentColor', strokeWidth: 1.9, strokeLinecap: 'round' as const,
    strokeLinejoin: 'round' as const, className, 'aria-hidden': true,
  }
}

export function IconChevronLeft({ size = 20, className, style }: IconProps) {
  return <svg {...svgProps(size, className)} style={style}><path d="M14.5 5.5 8 12l6.5 6.5" /></svg>
}

export function IconClose({ size = 18, className, style }: IconProps) {
  return <svg {...svgProps(size, className)} style={style}><path d="M6 6l12 12M18 6 6 18" /></svg>
}

/** 侧栏折叠/展开图标（左侧带分栏的窗口） */
export function IconPanelLeft({ size = 17, className, style }: IconProps) {
  return (
    <svg {...svgProps(size, className)} style={style}>
      <rect x="3" y="4" width="18" height="16" rx="3" />
      <path d="M9 4v16" />
    </svg>
  )
}

/* ---------- 顶部悬浮导航 / 顶栏动作图标（线性 1.8，圆角端点） ---------- */
const line = (size: number, className?: string) => ({ ...svgProps(size, className), strokeWidth: 1.8 })

export function IconHome({ size = 19, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <path d="M3.8 10.6 12 4l8.2 6.6" />
      <path d="M5.8 9.4v9.1a1.4 1.4 0 0 0 1.4 1.4h9.6a1.4 1.4 0 0 0 1.4-1.4V9.4" />
      <path d="M9.6 20v-5.6h4.8V20" />
    </svg>
  )
}

export function IconDiscover({ size = 19, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <circle cx="12" cy="12" r="8.6" />
      <path d="m15.4 8.6-1.9 4.9-4.9 1.9 1.9-4.9z" />
    </svg>
  )
}

export function IconFolder({ size = 19, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <path d="M3.5 7.6a2 2 0 0 1 2-2h3.7l2 2.4h7.3a2 2 0 0 1 2 2v7.4a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z" />
    </svg>
  )
}

export function IconServer({ size = 19, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <rect x="3.5" y="4" width="17" height="6.4" rx="2" />
      <rect x="3.5" y="13.6" width="17" height="6.4" rx="2" />
      <path d="M7.4 7.2h.01M7.4 16.8h.01" strokeWidth="2.4" />
    </svg>
  )
}

export function IconSettings({ size = 19, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <circle cx="12" cy="12" r="3" />
      <path d="M19.4 15a1.7 1.7 0 0 0 .34 1.87l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.7 1.7 0 0 0-1.87-.34 1.7 1.7 0 0 0-1 1.55V21a2 2 0 1 1-4 0v-.09a1.7 1.7 0 0 0-1.11-1.55 1.7 1.7 0 0 0-1.87.34l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06A1.7 1.7 0 0 0 4.6 15a1.7 1.7 0 0 0-1.55-1H3a2 2 0 1 1 0-4h.09A1.7 1.7 0 0 0 4.6 9a1.7 1.7 0 0 0-.34-1.87l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06A1.7 1.7 0 0 0 9 4.6a1.7 1.7 0 0 0 1-1.55V3a2 2 0 1 1 4 0v.09a1.7 1.7 0 0 0 1 1.55 1.7 1.7 0 0 0 1.87-.34l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06A1.7 1.7 0 0 0 19.4 9c.14.6.7 1 1.55 1H21a2 2 0 1 1 0 4h-.09a1.7 1.7 0 0 0-1.51 1z" />
    </svg>
  )
}

export function IconSearch({ size = 18, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <circle cx="11" cy="11" r="6.8" />
      <path d="m16.2 16.2 4 4" />
    </svg>
  )
}

export function IconMore({ size = 19, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <circle cx="5.5" cy="12" r="1.15" fill="currentColor" stroke="none" />
      <circle cx="12" cy="12" r="1.15" fill="currentColor" stroke="none" />
      <circle cx="18.5" cy="12" r="1.15" fill="currentColor" stroke="none" />
    </svg>
  )
}

export function IconUser({ size = 18, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <circle cx="12" cy="8.2" r="3.8" />
      <path d="M4.6 20a7.4 7.4 0 0 1 14.8 0" />
    </svg>
  )
}

export function IconChevronDown({ size = 14, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <path d="m6.5 9.5 5.5 5.5 5.5-5.5" />
    </svg>
  )
}

/* ---------- 快捷筛选分类图标（统一线性风格，替代字符符号） ---------- */
export function IconSparkle({ size = 16, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <path d="M12 3.6l1.8 4.9 4.9 1.8-4.9 1.8L12 17l-1.8-4.9L5.3 10.3l4.9-1.8z" />
      <path d="M18.6 16.2l.6 1.6 1.6.6-1.6.6-.6 1.6-.6-1.6-1.6-.6 1.6-.6z" />
    </svg>
  )
}

export function IconFilm({ size = 16, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <rect x="3.4" y="4.6" width="17.2" height="14.8" rx="2.4" />
      <path d="M8 4.6v14.8M16 4.6v14.8M3.4 9.4H8M16 9.4h4.6M3.4 14.6H8M16 14.6h4.6" />
    </svg>
  )
}

export function IconTvShows({ size = 16, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <rect x="3" y="4.6" width="18" height="12.6" rx="2.2" />
      <path d="M8.6 20.4h6.8M10 8.6l4.2 2.4-4.2 2.4z" />
    </svg>
  )
}

export function IconClock({ size = 16, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <circle cx="12" cy="12" r="8.4" />
      <path d="M12 7.4V12l3 1.8" />
    </svg>
  )
}

export function IconAnimation({ size = 16, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <circle cx="12" cy="12" r="8.4" />
      <path d="M12 7.2l1.3 3.5 3.5 1.3-3.5 1.3L12 16.8l-1.3-3.5L7.2 12l3.5-1.3z" />
    </svg>
  )
}

export function IconDocumentary({ size = 16, className, style }: IconProps) {
  return (
    <svg {...line(size, className)} style={style}>
      <path d="M6.4 3.8h7.2l4.2 4.2v12.2H6.4z" />
      <path d="M13.4 3.8V8h4.4M9.2 12.4h5.6M9.2 15.6h3.8" />
    </svg>
  )
}

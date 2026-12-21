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

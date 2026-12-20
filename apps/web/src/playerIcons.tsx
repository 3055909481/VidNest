// 播放器控制层图标：内联 SVG（currentColor），不依赖图标字体与外部资源
import type { ReactNode } from 'react'

interface IconProps { size?: number; className?: string }

function Svg({ size = 22, className, children, filled = true }: IconProps & { children: ReactNode; filled?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" className={className} aria-hidden="true"
      focusable="false" fill={filled ? 'currentColor' : 'none'} stroke={filled ? 'none' : 'currentColor'}
      strokeWidth={filled ? undefined : 1.8} strokeLinecap="round" strokeLinejoin="round">
      {children}
    </svg>
  )
}

export const IconPlay = ({ size, className }: IconProps) => (
  <Svg size={size} className={className}><path d="M8 5.2v13.6a.8.8 0 0 0 1.2.7l10.4-6.8a.8.8 0 0 0 0-1.4L9.2 4.5A.8.8 0 0 0 8 5.2z" /></Svg>
)

export const IconPause = ({ size, className }: IconProps) => (
  <Svg size={size} className={className}><rect x="6.6" y="5" width="3.8" height="14" rx="1.1" /><rect x="13.6" y="5" width="3.8" height="14" rx="1.1" /></Svg>
)

/** 后退 10 秒（弧形箭头 + 10） */
export const IconBack10 = ({ size, className }: IconProps) => (
  <svg width={size} height={size} viewBox="0 0 24 24" className={className} aria-hidden="true" fill="none">
    <path d="M11.6 5.2a7 7 0 1 1-6.4 4.4" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" />
    <path d="M4.6 3.6v5.2h5.2" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
    <text x="12" y="15.7" textAnchor="middle" fontSize="8.2" fontWeight="700" fill="currentColor" fontFamily="inherit">10</text>
  </svg>
)

/** 前进 10 秒（镜像弧线与箭头） */
export const IconForward10 = ({ size, className }: IconProps) => (
  <svg width={size} height={size} viewBox="0 0 24 24" className={className} aria-hidden="true" fill="none">
    <path d="M12.4 5.2a7 7 0 1 0 6.4 4.4" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" />
    <path d="M19.4 3.6v5.2h-5.2" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
    <text x="12" y="15.7" textAnchor="middle" fontSize="8.2" fontWeight="700" fill="currentColor" fontFamily="inherit">10</text>
  </svg>
)

export const IconNext = ({ size, className }: IconProps) => (
  <Svg size={size} className={className}><path d="M6 5.8v12.4a.7.7 0 0 0 1.1.6l8.4-6.2a.7.7 0 0 0 0-1.2L7.1 5.2A.7.7 0 0 0 6 5.8z" /><rect x="16.6" y="5.4" width="2.2" height="13.2" rx="1" /></Svg>
)

export const IconVolumeHigh = ({ size, className }: IconProps) => (
  <Svg size={size} className={className}><path d="M4 9.3h3.1L11.4 6v12l-4.3-3.3H4a.7.7 0 0 1-.7-.7v-4a.7.7 0 0 1 .7-.7z" /><path d="M14.4 9.2a4 4 0 0 1 0 5.6M16.9 6.6a7.6 7.6 0 0 1 0 10.8" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" /></Svg>
)

export const IconVolumeMute = ({ size, className }: IconProps) => (
  <Svg size={size} className={className}><path d="M4 9.3h3.1L11.4 6v12l-4.3-3.3H4a.7.7 0 0 1-.7-.7v-4a.7.7 0 0 1 .7-.7z" /><path d="M15 9.5l4.6 5M19.6 9.5L15 14.5" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" /></Svg>
)

export const IconFullscreen = ({ size, className }: IconProps) => (
  <Svg size={size} className={className} filled={false}><path d="M4.5 9.2V4.5h4.7M19.5 9.2V4.5h-4.7M4.5 14.8v4.7h4.7M19.5 14.8v4.7h-4.7" strokeWidth="2" /></Svg>
)

export const IconExitFullscreen = ({ size, className }: IconProps) => (
  <Svg size={size} className={className} filled={false}><path d="M9.2 4.5v4.7H4.5M14.8 4.5v4.7h4.7M9.2 19.5v-4.7H4.5M14.8 19.5v-4.7h4.7" strokeWidth="2" /></Svg>
)

export const IconPip = ({ size, className }: IconProps) => (
  <Svg size={size} className={className} filled={false}><rect x="3" y="5" width="18" height="14" rx="2.6" /><rect x="12" y="11" width="7" height="5.2" rx="1.2" fill="currentColor" stroke="none" /></Svg>
)

export const IconCamera = ({ size, className }: IconProps) => (
  <Svg size={size} className={className} filled={false}><path d="M4 8.2A2.2 2.2 0 0 1 6.2 6h1.9l1.2-1.8h5.4L15.9 6h1.9A2.2 2.2 0 0 1 20 8.2v9.6a2.2 2.2 0 0 1-2.2 2.2H6.2A2.2 2.2 0 0 1 4 17.8z" /><circle cx="12" cy="12.8" r="3.1" /></Svg>
)

export const IconMore = ({ size, className }: IconProps) => (
  <Svg size={size} className={className}><circle cx="5.5" cy="12" r="1.7" /><circle cx="12" cy="12" r="1.7" /><circle cx="18.5" cy="12" r="1.7" /></Svg>
)

export const IconCc = ({ size, className }: IconProps) => (
  <Svg size={size} className={className}><rect x="2.8" y="5.2" width="18.4" height="13.6" rx="3.2" fill="none" stroke="currentColor" strokeWidth="1.7" /><text x="12" y="15.4" textAnchor="middle" fontSize="8" fontWeight="700" fill="currentColor" fontFamily="inherit">CC</text></Svg>
)

export const IconAudio = ({ size, className }: IconProps) => (
  <Svg size={size} className={className} filled={false}><path d="M4 9.5v5M8 6.5v11M12 8.5v7M16 4.5v15M20 9v6" strokeWidth="2" /></Svg>
)

export const IconDanmaku = ({ size, className }: IconProps) => (
  <Svg size={size} className={className} filled={false}><rect x="3" y="5" width="18" height="14" rx="3.4" /><path d="M7 9.6h7.5M7 13.6h5M16.2 9.6h.9M16.2 13.6h.9" strokeWidth="1.8" /></Svg>
)

export const IconLock = ({ size, className }: IconProps) => (
  <Svg size={size} className={className}><rect x="5.7" y="10.3" width="12.6" height="9.4" rx="2.4" /><path d="M8.4 10.3V8.1a3.6 3.6 0 0 1 7.2 0v2.2" fill="none" stroke="currentColor" strokeWidth="1.8" /></Svg>
)

export const IconChevronLeft = ({ size, className }: IconProps) => (
  <Svg size={size} className={className} filled={false}><path d="M14.5 5.2L7.6 12l6.9 6.8" strokeWidth="2.2" /></Svg>
)

export const IconClose = ({ size, className }: IconProps) => (
  <Svg size={size} className={className} filled={false}><path d="M6.2 6.2l11.6 11.6M17.8 6.2L6.2 17.8" strokeWidth="2" /></Svg>
)

export const IconCheck = ({ size, className }: IconProps) => (
  <Svg size={size} className={className} filled={false}><path d="M5 12.6l4.3 4.3L19 7.2" strokeWidth="2.2" /></Svg>
)

export const IconChapters = ({ size, className }: IconProps) => (
  <Svg size={size} className={className} filled={false}><path d="M4.5 7h15M4.5 12h15M4.5 17h9.5" strokeWidth="1.9" /></Svg>
)

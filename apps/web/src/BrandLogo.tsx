// 品牌图标：优先使用 /public/brands 下的官方真实应用图标（App Store 官方 512px 图标 / 官网图标，
// 由 .work/fetch_brands.py 从 Apple iTunes Search API 与 simple-icons 拉取并本地化，无运行时外网依赖）；
// 非品牌类目（自定义适配器、协议、通用云/本地）沿用内联 SVG 图形作为兜底。
import { useState, type CSSProperties, type ReactNode } from 'react'

interface BrandMeta { label: string; glyph: ReactNode }
const SANS = "system-ui, -apple-system, 'Segoe UI', 'PingFang SC', 'Microsoft YaHei', sans-serif"

const JF = (
  <defs>
    <linearGradient id="vl-jf" x1="12" y1="10" x2="36" y2="36" gradientUnits="userSpaceOnUse">
      <stop offset="0" stopColor="#00c2e8" /><stop offset=".55" stopColor="#4f7cff" /><stop offset="1" stopColor="#a855f7" />
    </linearGradient>
  </defs>
)
const ALI = (
  <defs>
    <linearGradient id="vl-ali" x1="13" y1="12" x2="35" y2="36" gradientUnits="userSpaceOnUse">
      <stop offset="0" stopColor="#7d8bff" /><stop offset="1" stopColor="#4956ff" />
    </linearGradient>
  </defs>
)
const QK = (
  <defs>
    <linearGradient id="vl-qk" x1="12" y1="12" x2="36" y2="36" gradientUnits="userSpaceOnUse">
      <stop offset="0" stopColor="#3a8bff" /><stop offset="1" stopColor="#7a5cff" />
    </linearGradient>
  </defs>
)

const CLOUD_SHAPE = 'M15.6 32.4h17.2a5.7 5.7 0 0 0 .8-11.3 8.7 8.7 0 0 0-16.4-1.9 6.7 6.7 0 0 0-1.6 13.2z'

const BRANDS: Record<string, BrandMeta> = {
  // ================= 影视服务器 =================
  emby: {
    label: 'Emby',
    glyph: <>
      <rect x="12" y="12" width="24" height="24" rx="6.4" fill="#52b54b" transform="rotate(45 24 24)" />
      <path d="M19.4 16.8v14.4L31 24z" fill="#fff" />
    </>,
  },
  jellyfin: {
    label: 'Jellyfin',
    glyph: <>{JF}<path fillRule="evenodd" clipRule="evenodd" fill="url(#vl-jf)"
      d="M24 8.2 9.4 34h29.2zM24 19.4l-6.8 11.6h13.6z" /></>,
  },
  plex: {
    label: 'Plex',
    glyph: <>
      <rect x="11" y="11" width="26" height="26" rx="7.4" fill="#1f2328" />
      <path d="M19.4 14.4 26.8 24l-7.4 9.6h4.6L31.4 24l-7.4-9.6z" fill="#e5a00d" />
      <path d="M14.7 14.4 22.1 24l-7.4 9.6h3.6L25.7 24l-7.4-9.6z" fill="#e5a00d" />
    </>,
  },
  fnos: {
    label: '飞牛影视',
    glyph: <>
      <circle cx="24" cy="24" r="15" fill="#2f7cff" />
      <path d="M15.2 16.6c3.2.8 5.7 2.3 7.6 4.6l1.2-1.2 1.2 1.2c1.9-2.3 4.4-3.8 7.6-4.6-1.1 4.6-3.9 8.2-7.5 10.6l1.4 1.8-2.7 5-1.2-3.3-1.2 3.3-2.7-5 1.4-1.8c-3.6-2.4-6.4-6-7.5-10.6z" fill="#fff" />
    </>,
  },
  ugnas: {
    label: '绿联云影视',
    glyph: <>
      <circle cx="24" cy="24" r="15" fill="#2b3038" />
      <rect x="15" y="15.4" width="18" height="7" rx="2.2" fill="#fff" />
      <rect x="15" y="25.6" width="18" height="7" rx="2.2" fill="#fff" />
      <circle cx="18.2" cy="18.9" r="1.25" fill="#2b3038" />
      <circle cx="18.2" cy="29.1" r="1.25" fill="#2b3038" />
      <path d="M22.6 18.9h6.6M22.6 29.1h6.6" stroke="#2b3038" strokeWidth="1.5" strokeLinecap="round" />
    </>,
  },
  zspace: {
    label: '极空间影视',
    glyph: <>
      <circle cx="24" cy="24" r="15" fill="#4356ff" />
      <path d="M16.2 15.2h15.6v4.5l-9.2 8.7h9.2v4.4H16.2v-4.5l9.2-8.7h-9.2z" fill="#fff" />
    </>,
  },
  kinoflow: {
    label: 'KinoFlow',
    glyph: <>
      <rect x="11" y="11" width="26" height="26" rx="8" fill="#e64980" />
      <path d="M18.2 14.6h3.4v6l4.8-6h4.2l-5.5 6.9 5.8 8.9h-4.4l-3.8-5.7-1.1 1.2v4.5h-3.4z" fill="#fff" />
    </>,
  },
  custom: {
    label: '自定义适配器',
    glyph: <>
      <rect x="11" y="11" width="26" height="26" rx="8" fill="#0ea5a0" />
      <path d="M20.2 18.2 15 24l5.2 5.8M27.8 18.2 33 24l-5.2 5.8M25.2 16.4l-2.4 15.2" stroke="#fff" strokeWidth="2.4" fill="none" strokeLinecap="round" strokeLinejoin="round" />
    </>,
  },
  other: {
    label: '其他服务器',
    glyph: <>
      <circle cx="24" cy="24" r="15" fill="#6b7280" />
      <circle cx="24" cy="24" r="7.4" stroke="#fff" strokeWidth="2.2" fill="none" />
      <path d="M22 20.4v7.2l6-3.6z" fill="#fff" />
    </>,
  },

  // ================= 网盘 =================
  aliyun: {
    label: '阿里云盘',
    glyph: <>
      {ALI}
      <circle cx="24" cy="24" r="10.4" fill="none" stroke="url(#vl-ali)" strokeWidth="4.8" />
      <circle cx="24" cy="24" r="3.8" fill="#5b6cff" />
      <circle cx="33.4" cy="33.2" r="3.3" fill="#fff" />
    </>,
  },
  baidu: {
    label: '百度网盘',
    glyph: <>
      <g fill="#fff" stroke="#2b7fff" strokeWidth="3.4">
        <circle cx="20.2" cy="20.4" r="6.4" />
        <circle cx="27.8" cy="20.4" r="6.4" />
        <circle cx="24" cy="27.8" r="6.4" />
      </g>
      <circle cx="24" cy="24" r="3.1" fill="#ff4d4f" />
    </>,
  },
  quark: {
    label: '夸克网盘',
    glyph: <>
      {QK}
      <circle cx="23" cy="23" r="10" fill="none" stroke="url(#vl-qk)" strokeWidth="4.6" />
      <path d="M30.2 30.2 35 35" stroke="url(#vl-qk)" strokeWidth="4.6" strokeLinecap="round" />
    </>,
  },
  '115': {
    label: '115 网盘',
    glyph: <text x="24" y="35" textAnchor="middle" fontSize="27" fontWeight="800" fill="#1769f0" fontFamily={SANS}>5</text>,
  },
  tianyi: {
    label: '天翼云盘',
    glyph: <>
      <path d={CLOUD_SHAPE} fill="#20a0ff" />
      <circle cx="31.6" cy="28.8" r="2.9" fill="#ff4d6a" />
    </>,
  },
  china_mobile: {
    label: '移动云盘',
    glyph: <>
      <path d="M31.4 18.8A10.8 10.8 0 1 0 34 26.6" fill="none" stroke="#1f8bff" strokeWidth="4.6" strokeLinecap="round" />
      <circle cx="30.4" cy="29.6" r="3.2" fill="#22c36b" />
    </>,
  },
  unicom: {
    label: '联通云盘',
    glyph: <>
      <g fill="none" stroke="#ff7a00" strokeWidth="3.4">
        <circle cx="19.8" cy="24" r="6.6" />
        <circle cx="28.2" cy="24" r="6.6" />
      </g>
      <circle cx="24" cy="24" r="3" fill="#ff7a00" />
    </>,
  },
  guangya: {
    label: '光鸭云盘',
    glyph: <>
      <rect x="11" y="11" width="26" height="26" rx="8" fill="#ff8a1a" />
      <path d="M32.6 21.4c-1.2-3.3-4.1-5.5-7.7-5.5-4.6 0-8.2 3.4-8.2 7.5 0 3.9 3 6.8 6.7 6.8 2.8 0 5.1-1.5 6.4-3.8" fill="none" stroke="#fff" strokeWidth="3.2" strokeLinecap="round" />
      <path d="M28.8 24.4 31.4 29l2.8-4.6z" fill="#fff" />
    </>,
  },
  '123pan': {
    label: '123 云盘',
    glyph: <>
      <rect x="11" y="11" width="26" height="26" rx="8" fill="#2f6bff" />
      <text x="24" y="29.6" textAnchor="middle" fontSize="12.4" fontWeight="800" fill="#fff" fontFamily={SANS}>123</text>
    </>,
  },
  pikpak: {
    label: 'PikPak',
    glyph: <>
      <rect x="11" y="11" width="26" height="26" rx="8" fill="#12aa8c" />
      <path d="M17.6 15h7.4a6.2 6.2 0 0 1 0 12.4h-3.4V33h-4z" fill="#fff" />
      <path d="M21.6 19.2h3a2.2 2.2 0 0 1 0 4.4h-3z" fill="#12aa8c" />
    </>,
  },
  onedrive: {
    label: 'OneDrive',
    glyph: <>
      <path d={CLOUD_SHAPE} fill="#1a86ff" />
      <path d="M15.6 32.4h17.2a5.6 5.6 0 0 0 2.8-.9h-21a6 6 0 0 0 1 .9z" fill="#0f6cbd" opacity=".45" />
    </>,
  },
  google_drive: {
    label: 'Google Drive',
    glyph: <>
      <path d="M24 8 9.5 34 17.4 27 24 15.2z" fill="#00ac47" />
      <path d="M24 8 38.5 34 30.6 27 24 15.2z" fill="#ffba00" />
      <path d="M9.5 34h29l-7.9-7H17.4z" fill="#2684fc" />
    </>,
  },
  dropbox: {
    label: 'Dropbox',
    glyph: <>
      <g fill="#0061ff">
        <path d="M16.4 12.4 23.8 17.2 16.4 22 9 17.2z" />
        <path d="M31.6 12.4 39 17.2 31.6 22 24.2 17.2z" />
        <path d="M16.4 23.2 23.8 28 16.4 32.8 9 28z" />
        <path d="M31.6 23.2 39 28 31.6 32.8 24.2 28z" />
      </g>
      <path d="M24 29.2 30.2 33 24 36.8 17.8 33z" fill="#7fb3ff" />
    </>,
  },
  cloud: {
    label: '其他云服务',
    glyph: <path d={CLOUD_SHAPE} fill="#4a9df7" />,
  },

  // ================= 协议 / 本地 / NAS =================
  local: {
    label: '本地目录',
    glyph: <>
      <rect x="10" y="12.4" width="28" height="23.2" rx="5" fill="#3b8ef5" />
      <rect x="10" y="12.4" width="28" height="12.4" rx="5" fill="#6fb2ff" />
      <rect x="14" y="17" width="20" height="3.4" rx="1.7" fill="#fff" opacity=".86" />
      <circle cx="32.2" cy="30.4" r="1.7" fill="#d8fbe8" />
    </>,
  },
  alist: {
    label: 'AList / OpenList',
    glyph: <>
      <text x="22.4" y="33.4" textAnchor="middle" fontSize="24" fontWeight="800" fill="#12aa8c" fontFamily={SANS}>A</text>
      <path d="M32.2 15h4.2M32.2 19.8h4.2" stroke="#12aa8c" strokeWidth="2.4" strokeLinecap="round" />
    </>,
  },
  webdav: {
    label: 'WebDAV',
    glyph: <>
      <circle cx="24" cy="24" r="20" fill="none" stroke="#1a8cff" strokeWidth="2.6" />
      <text x="24" y="27.8" textAnchor="middle" fontSize="10.2" fontWeight="800" fill="#1a8cff" fontFamily={SANS}>DAV</text>
    </>,
  },
  smb: {
    label: 'SMB / NAS',
    glyph: <>
      <circle cx="24" cy="24" r="20" fill="none" stroke="#1a8cff" strokeWidth="2.6" />
      <text x="24" y="27.6" textAnchor="middle" fontSize="9.4" fontWeight="800" fill="#1a8cff" fontFamily={SANS}>SMB</text>
    </>,
  },
  synology: {
    label: '群晖 NAS',
    glyph: <>
      <rect x="8.6" y="12.6" width="30.8" height="22.8" rx="6" fill="#f1f5f9" stroke="#d3dbe4" strokeWidth="1" />
      <text x="24" y="26.6" textAnchor="middle" fontSize="6.4" fontWeight="700" fill="#1f2a37" fontFamily={SANS}>Synology</text>
    </>,
  },
}

/** 拥有真实官方图标的品牌 key（对应 public/brands/<key>.png） */
const REAL_ICONS = new Set([
  'emby', 'jellyfin', 'plex', 'fnos', 'ugnas', 'zspace',
  'aliyun', 'baidu', 'quark', '115', 'tianyi', 'china_mobile', 'unicom', 'guangya', '123pan', 'pikpak',
  'onedrive', 'google_drive', 'dropbox', 'synology', 'alist',
])

export function brandLabel(brand: string): string {
  return (BRANDS[brand] || BRANDS.other).label
}

export function BrandLogoView({ brand, className, size = 24, style, src }: {
  brand: string; className?: string; size?: number; style?: CSSProperties
  /** 自定义服务器图标地址（优先于品牌图标；加载失败自动回退默认图标） */
  src?: string
}) {
  const key = BRANDS[brand] ? brand : 'other'
  const b = BRANDS[key]
  const [failedKey, setFailedKey] = useState<string | null>(null)
  const [failedSrc, setFailedSrc] = useState<string | null>(null)
  const cls = className ? `brand-logo ${className}` : 'brand-logo'
  const custom = (src || '').trim()

  if (custom && failedSrc !== custom) {
    return (
      <span
        className={cls}
        role="img"
        aria-label={b.label}
        style={{ ['--bl-size' as string]: `${size}px`, ...style }}
      >
        <img src={custom} alt="" draggable={false} referrerPolicy="no-referrer" onError={() => setFailedSrc(custom)} />
      </span>
    )
  }

  if (REAL_ICONS.has(key) && failedKey !== key) {
    return (
      <span
        className={cls}
        role="img"
        aria-label={b.label}
        style={{ ['--bl-size' as string]: `${size}px`, ...style }}
      >
        <img
          src={`/brands/${key}.png`}
          alt=""
          draggable={false}
          onError={() => setFailedKey(key)}
        />
      </span>
    )
  }

  return (
    <svg
      className={cls}
      width={size} height={size} viewBox="0 0 48 48" role="img" aria-label={b.label} style={style}
    >
      <circle cx="24" cy="24" r="24" fill="#ffffff" />
      {b.glyph}
    </svg>
  )
}

export default BrandLogoView

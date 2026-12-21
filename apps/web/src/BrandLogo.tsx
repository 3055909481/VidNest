// 品牌图标（内联 SVG，不依赖外网/CDN）：网盘、NAS、影视服务器与协议各自的辨识图形。
// 统一 24×24 圆角底 + 品牌色 + 白色/对比色图形，尺寸可由外部 className 或 size 控制。
import type { CSSProperties, ReactNode } from 'react'

interface BrandMeta { label: string; bg: string; glyph: ReactNode }

const B: Record<string, BrandMeta> = {
  // ---------- 影视服务器 ----------
  emby: {
    label: 'Emby', bg: '#52b54b',
    glyph: <><path d="M8.2 6.8h8.1v2.6h-5v2h4.2v2.5h-4.2v2.4h5.1v2.6H8.2z" fill="#fff" /><path d="M18 11.2c1.9 1.1 1.9 2.5 0 3.6z" fill="#d9f2d7" /></>,
  },
  jellyfin: {
    label: 'Jellyfin', bg: '#00a4dc',
    glyph: <><circle cx="12" cy="12" r="6.4" fill="#fff" /><path d="M10.3 8.8v6.4l5.2-3.2z" fill="#00a4dc" /></>,
  },
  plex: {
    label: 'Plex', bg: '#1f2328',
    glyph: <><path d="M9.2 5.2 14.4 12l-5.2 6.8h3.5L18 12l-5.3-6.8z" fill="#e5a00d" /><path d="M5.9 5.2 11.1 12l-5.2 6.8h2.7L13.8 12 8.6 5.2z" fill="#f4c04e" /></>,
  },
  fnos: {
    label: '飞牛影视', bg: '#2c6ef2',
    glyph: <><path d="M12 5.2c2.8 2.3 4.9 4.6 4.9 7.3a4.9 4.9 0 0 1-9.8 0c0-2.7 2.1-5 4.9-7.3z" fill="#fff" /><path d="M10.4 11v4.6l4.2-2.3z" fill="#2c6ef2" /></>,
  },
  ugnas: {
    label: '绿联云影视', bg: '#2f7cf6',
    glyph: <><path d="M7.6 6.4v5.4a4.4 4.4 0 0 0 8.8 0V6.4" stroke="#fff" strokeWidth="2.6" fill="none" strokeLinecap="round" /><path d="M12 16.8v1.6" stroke="#fff" strokeWidth="2.4" strokeLinecap="round" /></>,
  },
  zspace: {
    label: '极空间影视', bg: '#7c5cff',
    glyph: <><path d="M8 6.8h8v2.2l-4.6 5.8H16v2.4H8v-2.2l4.6-5.8H8z" fill="#fff" /></>,
  },
  kinoflow: {
    label: 'KinoFlow', bg: '#e64980',
    glyph: <><path d="M7.6 6.6h2.7v4.3l3.5-4.3h3.2l-4 4.8 4.2 6h-3.3l-2.7-4-1 1.1v2.9H7.6z" fill="#fff" /></>,
  },
  custom: {
    label: '自定义适配器', bg: '#0ea5a0',
    glyph: <><path d="M9.6 8.2 6 12l3.6 3.8M14.4 8.2 18 12l-3.6 3.8M13.1 6.6l-2.2 10.8" stroke="#fff" strokeWidth="2" fill="none" strokeLinecap="round" strokeLinejoin="round" /></>,
  },
  other: {
    label: '其他服务器', bg: '#6b7280',
    glyph: <><circle cx="12" cy="12" r="6.2" stroke="#fff" strokeWidth="1.8" fill="none" /><path d="M10.4 9v6l4.8-3z" fill="#fff" /></>,
  },

  // ---------- 网盘 ----------
  aliyun: {
    label: '阿里云盘', bg: '#4b6bff',
    glyph: <><path d="M8.4 16.6h7.5a2.75 2.75 0 0 0 .4-5.47 4.3 4.3 0 0 0-8.15-.92 3.3 3.3 0 0 0 .25 6.39z" fill="#fff" /><path d="M10.6 10.6v4.2l3.8-2.1z" fill="#4b6bff" /></>,
  },
  baidu: {
    label: '百度网盘', bg: '#2b6ef2',
    glyph: <><circle cx="12" cy="14.4" r="3.5" fill="#fff" /><circle cx="7.6" cy="11.4" r="1.75" fill="#fff" /><circle cx="10.4" cy="8.6" r="1.75" fill="#fff" /><circle cx="13.8" cy="8.6" r="1.75" fill="#fff" /><circle cx="16.5" cy="11.4" r="1.75" fill="#fff" /></>,
  },
  quark: {
    label: '夸克网盘', bg: '#1f6bff',
    glyph: <><circle cx="11.4" cy="11.4" r="5.2" fill="none" stroke="#fff" strokeWidth="2.6" /><path d="m15.4 15.4 3.4 3.4" stroke="#fff" strokeWidth="2.6" strokeLinecap="round" /></>,
  },
  '115': {
    label: '115 网盘', bg: '#3b5bdb',
    glyph: <text x="12" y="15.6" textAnchor="middle" fontSize="8.6" fontWeight="800" fill="#fff" fontFamily="system-ui, -apple-system, Segoe UI, sans-serif">115</text>,
  },
  tianyi: {
    label: '天翼云盘', bg: '#0e8fd6',
    glyph: <><path d="M5.4 12.6 19 6.4l-4.3 11.6-3.2-4.5-3.9 1.8z" fill="#fff" /><path d="m11.5 13.5 3.2-5.1-6 3.4z" fill="#bfe6fb" /></>,
  },
  china_mobile: {
    label: '移动云盘', bg: '#1a86d0',
    glyph: <><path d="M6.6 15.6V9.2l3 4 2.4-4 2.4 4 3-4v6.4" stroke="#fff" strokeWidth="2" fill="none" strokeLinecap="round" strokeLinejoin="round" /><circle cx="12" cy="18.2" r="1.2" fill="#8fe3c8" /></>,
  },
  guangya: {
    label: '光鸭云盘', bg: '#f08c1a',
    glyph: <><path d="M12 5.2 13.9 10l5.1.4-3.9 3.3 1.2 5-4.3-2.7-4.3 2.7 1.2-5L5 10.4l5.1-.4z" fill="#fff" /></>,
  },
  '123pan': {
    label: '123 云盘', bg: '#3b6ef5',
    glyph: <text x="12" y="15.4" textAnchor="middle" fontSize="8" fontWeight="800" fill="#fff" fontFamily="system-ui, -apple-system, Segoe UI, sans-serif">123</text>,
  },
  pikpak: {
    label: 'PikPak', bg: '#12aa8c',
    glyph: <><path d="M8 6.6h4.4a3.6 3.6 0 0 1 0 7.2h-1.8v3.6H8z" fill="#fff" /><path d="M10.6 9.2h1.6a1.2 1.2 0 0 1 0 2.4h-1.6z" fill="#12aa8c" /></>,
  },
  onedrive: {
    label: 'OneDrive', bg: '#0b6bd6',
    glyph: <><path d="M7.4 17.2h8.9a3.05 3.05 0 0 0 .3-6.08 4.65 4.65 0 0 0-8.95-.88 3.45 3.45 0 0 0-.25 6.96z" fill="#fff" /></>,
  },
  google_drive: {
    label: 'Google Drive', bg: '#ffffff',
    glyph: <><path d="M12 4.5 4 18.3h4.9L12 10.4z" fill="#00ac47" /><path d="M12 4.5 20 18.3h-4.9L12 10.4z" fill="#ffba00" /><path d="M5.1 18.3h13.8L16.7 15H7.3z" fill="#2684fc" /></>,
  },
  dropbox: {
    label: 'Dropbox', bg: '#0061ff',
    glyph: <><path d="M8.3 6.4 12 8.8 8.3 11.2 4.6 8.8z" fill="#fff" /><path d="M15.7 6.4 19.4 8.8 15.7 11.2 12 8.8z" fill="#fff" /><path d="M8.3 11.8 12 14.2 8.3 16.6 4.6 14.2z" fill="#fff" /><path d="M15.7 11.8 19.4 14.2 15.7 16.6 12 14.2z" fill="#fff" /><path d="M12 14.8 15.2 16.8 12 18.8 8.8 16.8z" fill="#cfe0ff" /></>,
  },

  // ---------- 协议 / 存储 ----------
  alist: {
    label: 'AList', bg: '#12aa8c',
    glyph: <><text x="11.6" y="15.8" textAnchor="middle" fontSize="12" fontWeight="800" fill="#fff" fontFamily="system-ui, -apple-system, Segoe UI, sans-serif">A</text><path d="M16.6 7.6h1.6M16.6 10h1.6" stroke="#c7f5ec" strokeWidth="1.4" strokeLinecap="round" /></>,
  },
  webdav: {
    label: 'WebDAV', bg: '#0ea5a4',
    glyph: <><circle cx="12" cy="12" r="6.3" fill="none" stroke="#fff" strokeWidth="1.8" /><ellipse cx="12" cy="12" rx="2.8" ry="6.3" fill="none" stroke="#fff" strokeWidth="1.6" /><path d="M5.9 12h12.2M7.4 8.6h9.2M7.4 15.4h9.2" stroke="#fff" strokeWidth="1.5" /></>,
  },
  smb: {
    label: 'SMB / NAS', bg: '#2563eb',
    glyph: <><rect x="5" y="5.6" width="14" height="5.4" rx="1.7" fill="#fff" /><rect x="5" y="13" width="14" height="5.4" rx="1.7" fill="#fff" /><circle cx="8" cy="8.3" r="1" fill="#2563eb" /><circle cx="8" cy="15.7" r="1" fill="#2563eb" /><path d="M11.2 8.3h5M11.2 15.7h5" stroke="#2563eb" strokeWidth="1.3" strokeLinecap="round" /></>,
  },
  local: {
    label: '本地目录', bg: '#0a84ff',
    glyph: <><path d="M4.6 8.1a2 2 0 0 1 2-2h3.2l1.8 2.2h5.6a2 2 0 0 1 2 2v6.5a2 2 0 0 1-2 2H6.6a2 2 0 0 1-2-2z" fill="#fff" /></>,
  },
  cloud: {
    label: '网盘', bg: '#5a5a5e',
    glyph: <><path d="M7.4 17.2h8.9a3.05 3.05 0 0 0 .3-6.08 4.65 4.65 0 0 0-8.95-.88 3.45 3.45 0 0 0-.25 6.96z" fill="#fff" /></>,
  },
}

export function brandLabel(brand: string): string {
  return (B[brand] || B.other).label
}

export default function BrandLogo({ brand, className, size = 24, style }: {
  brand: string; className?: string; size?: number; style?: CSSProperties
}) {
  const b = B[brand] || B.other
  return (
    <svg
      className={className ? `brand-logo ${className}` : 'brand-logo'}
      width={size} height={size} viewBox="0 0 24 24" role="img" aria-label={b.label} style={style}
    >
      <rect x="0.5" y="0.5" width="23" height="23" rx="5.6" fill={b.bg} />
      {b.glyph}
    </svg>
  )
}

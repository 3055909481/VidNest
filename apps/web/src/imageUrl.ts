// 图片清晰度统一升级：在显示层把 TMDB 缩略档与媒体服务器低清限制升级为最高清原图。
// 背景横幅（Hero / 详情头图）：TMDB 用 original；Emby/Jellyfin 去掉 maxWidth/maxHeight/quality 等重编码参数，直出服务器原图。
// 竖版海报卡片：TMDB 用 w780；服务器 Primary 用 maxWidth=780 quality=90（约 780px 宽，约为卡片 ~200px 显示宽度的 3~4 倍）。
// 对已写入 localStorage / 媒体库缓存的存量低清链接（w500、w780、maxHeight=440）同样立即生效，无需重新刮削。

const TMDB_SIZE_RE = /^(https:\/\/image\.tmdb\.org\/t\/p\/)(?:original|[wh]\d+)(\/[^?\s#]+)([?#].*)?$/i

function upgradeServerPrimary(url: string, maxWidth: number): string {
  try {
    const u = new URL(url)
    u.searchParams.delete('maxHeight')
    u.searchParams.set('maxWidth', String(maxWidth))
    u.searchParams.set('quality', '90')
    return u.toString()
  } catch {
    return url
  }
}

export function upgradePosterUrl(url: string | undefined | null): string {
  const u = (url || '').trim()
  if (!u) return ''
  const tm = u.match(TMDB_SIZE_RE)
  if (tm) return `${tm[1]}w780${tm[2]}${tm[3] || ''}`
  if (/^https?:\/\//i.test(u) && u.includes('/Images/Primary')) return upgradeServerPrimary(u, 780)
  return u
}

/** Emby / Jellyfin 横幅原图直出：去掉 maxWidth / maxHeight / quality 等重编码参数，服务器直接返回未压缩原始图片 */
export function rawServerBackdropUrl(url: string): string {
  try {
    const u = new URL(url)
    u.searchParams.delete('maxWidth')
    u.searchParams.delete('maxHeight')
    u.searchParams.delete('width')
    u.searchParams.delete('height')
    u.searchParams.delete('quality')
    return u.toString()
  } catch {
    return url
  }
}

/** 小尺寸宽图卡片（分类磁贴 / 继续观看卡）专用：限制最大 960px，避免原图 4K 解码成数十 MB 位图撑爆渲染进程内存 */
export function upgradeCardBackdropUrl(url: string | undefined | null): string {
  const u = (url || '').trim()
  if (!u) return ''
  const tm = u.match(TMDB_SIZE_RE)
  if (tm) return `${tm[1]}w780${tm[2]}${tm[3] || ''}`
  if (/^https?:\/\//i.test(u) && (u.includes('/Images/Backdrop') || u.includes('/Images/Primary'))) {
    try {
      const x = new URL(u)
      x.searchParams.delete('maxHeight')
      x.searchParams.set('maxWidth', '960')
      x.searchParams.set('quality', '85')
      return x.toString()
    } catch { return u }
  }
  return u
}

/** 首页海量横版海报卡片（显示宽 ~220px）专用：限制最大 480px，内存占用仅为 960px 的 1/4，防止 WebView2 解码数百张横图时崩溃 */
export function upgradeLandscapePosterUrl(url: string | undefined | null): string {
  const u = (url || '').trim()
  if (!u) return ''
  const tm = u.match(TMDB_SIZE_RE)
  if (tm) return `${tm[1]}w500${tm[2]}${tm[3] || ''}`
  if (/^https?:\/\//i.test(u) && (u.includes('/Images/Backdrop') || u.includes('/Images/Primary') || u.includes('/Images/Thumb'))) {
    try {
      const x = new URL(u)
      x.searchParams.delete('maxHeight')
      x.searchParams.set('maxWidth', '480')
      x.searchParams.set('quality', '80')
      return x.toString()
    } catch { return u }
  }
  return u
}

export function upgradeBackdropUrl(url: string | undefined | null): string {
  const u = (url || '').trim()
  if (!u) return ''
  const tm = u.match(TMDB_SIZE_RE)
  if (tm) return `${tm[1]}original${tm[2]}${tm[3] || ''}`
  if (/^https?:\/\//i.test(u) && u.includes('/Images/Backdrop')) return rawServerBackdropUrl(u)
  if (/^https?:\/\//i.test(u) && u.includes('/Images/Primary')) return rawServerBackdropUrl(u)
  return u
}

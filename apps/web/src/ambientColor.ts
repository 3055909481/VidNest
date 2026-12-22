/**
 * 环境色（Ambient Color）提取
 * ------------------------------------------------------------------
 * 从当前轮播海报中用 canvas 提取主色调，规整成一组 CSS 变量，
 * 让整个界面（背景光晕 / 强调色 / 品牌色 / 导航高亮）随轮播色调和谐变化，
 * 与 TV 端「模糊海报铺底」思路一致，但桌面端额外让强调色跟随，观感更统一。
 *
 * 设计要点：
 * - 取色在 48x27 的缩略图上完成，开销极小；结果按 URL 缓存。
 * - 跳过近黑 / 近白 / 低饱和像素，按色相分桶取加权众数，避免被背景色带偏。
 * - 图片跨域失败（无 CORS）或纯灰海报时回退到固定色板，绝不抛错影响渲染。
 */

export interface AmbientSource {
  h: number                 // 色相 0-360
  s: number                 // 饱和度 0-1
  l: number                 // 亮度 0-1
  rgb: [number, number, number]
}

export interface AmbientPalette {
  rgb: string               // "r, g, b"，供 rgba(var(--amb-rgb), a)
  accent: string            // 强调色 #rrggbb
  accentBright: string      // 更亮的强调色
  accentSoft: string        // 低透明强调色（导航高亮底）
  glow: string              // 环境光晕色（低透明）
  bg: string                // 页面的深色/浅色环境底色（海报主色的极低亮度版）
}

const cache = new Map<string, AmbientSource | null>()

/** 同步读取已缓存结果：undefined=未取过，null=取色失败 */
export function peekAmbient(url: string): AmbientSource | null | undefined {
  if (!url) return undefined
  return cache.has(url) ? cache.get(url)! : undefined
}

const clamp = (v: number, lo: number, hi: number): number => Math.max(lo, Math.min(hi, v))

/** RGB(0-255) → HSL，h 为 0-360，s/l 为 0-1 */
function rgbToHsl(r: number, g: number, b: number): [number, number, number] {
  r /= 255; g /= 255; b /= 255
  const mx = Math.max(r, g, b)
  const mn = Math.min(r, g, b)
  const d = mx - mn
  let h = 0
  let s = 0
  const l = (mx + mn) / 2
  if (d !== 0) {
    s = d / (1 - Math.abs(2 * l - 1))
    if (mx === r) h = ((g - b) / d) % 6
    else if (mx === g) h = (b - r) / d + 2
    else h = (r - g) / d + 4
    h *= 60
    if (h < 0) h += 360
  }
  return [h, s, l]
}

/** HSL → #rrggbb */
function hslToHex(h: number, s: number, l: number): string {
  h = ((h % 360) + 360) % 360
  const c = (1 - Math.abs(2 * l - 1)) * s
  const x = c * (1 - Math.abs(((h / 60) % 2) - 1))
  const m = l - c / 2
  let r = 0, g = 0, b = 0
  if (h < 60) { r = c; g = x }
  else if (h < 120) { r = x; g = c }
  else if (h < 180) { g = c; b = x }
  else if (h < 240) { g = x; b = c }
  else if (h < 300) { r = x; b = c }
  else { r = c; b = x }
  const to = (v: number) => Math.round(clamp(v + m, 0, 1) * 255).toString(16).padStart(2, '0')
  return `#${to(r)}${to(g)}${to(b)}`
}

/** sRGB(0-255) → OKLCH（L 0-1, C, H 角度） */
function rgbToOklch(r: number, g: number, b: number): [number, number, number] {
  const lin = (v: number) => {
    const c = v / 255
    return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4)
  }
  const lr = lin(r), lg = lin(g), lb = lin(b)
  const l = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb
  const m = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb
  const s = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb
  const l_ = Math.cbrt(l), m_ = Math.cbrt(m), s_ = Math.cbrt(s)
  const L = 0.2104542553 * l_ + 0.793617785 * m_ - 0.0040720468 * s_
  const a = 1.9779984951 * l_ - 2.428592205 * m_ + 0.4505937099 * s_
  const bb = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.808675766 * s_
  const C = Math.sqrt(a * a + bb * bb)
  let H = (Math.atan2(bb, a) * 180) / Math.PI
  if (H < 0) H += 360
  return [L, C, H]
}

/** OKLCH → sRGB(0-255)，越界通道按需钳制 */
function oklchToRgb(L: number, C: number, H: number): [number, number, number] {
  const hr = (H * Math.PI) / 180
  const a = C * Math.cos(hr)
  const b = C * Math.sin(hr)
  const l_ = L + 0.3963377774 * a + 0.2158037573 * b
  const m_ = L - 0.1055613458 * a - 0.0638541728 * b
  const s_ = L - 0.0894841775 * a - 1.291485548 * b
  const l = l_ * l_ * l_
  const m = m_ * m_ * m_
  const s = s_ * s_ * s_
  const lr = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
  const lg = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
  const lb = -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s
  const gam = (v: number) => {
    const c = v <= 0.0031308 ? 12.92 * v : 1.055 * Math.pow(Math.max(v, 0), 1 / 2.4) - 0.055
    return Math.round(clamp(c, 0, 1) * 255)
  }
  return [gam(lr), gam(lg), gam(lb)]
}

function oklchToHex(L: number, C: number, H: number): string {
  const [r, g, b] = oklchToRgb(L, C, H)
  return `#${[r, g, b].map((v) => v.toString(16).padStart(2, '0')).join('')}`
}

/** 把 #rrggbb 兜底色转成 AmbientSource */
export function paletteFromHex(hex: string): AmbientSource {
  const m = /^#?([\da-f]{6})$/i.exec(hex.trim())
  if (!m) return { h: 180, s: 0.5, l: 0.4, rgb: [16, 185, 176] }
  const n = parseInt(m[1], 16)
  const r = (n >> 16) & 255, g = (n >> 8) & 255, b = n & 255
  const [h, s, l] = rgbToHsl(r, g, b)
  return { h, s, l, rgb: [r, g, b] }
}

/**
 * 从图片 URL 提取主色调（带缓存 / 失败返回 null）。
 * 图片需支持跨域（TMDB CDN 返回 Access-Control-Allow-Origin: *）。
 */
export async function extractAmbient(url: string): Promise<AmbientSource | null> {
  if (!url) return null
  if (cache.has(url)) return cache.get(url)!

  let result: AmbientSource | null = null
  try {
    // 加载图片：图片可能已被 CSS background-image 以 no-cors 方式缓存，
    // crossOrigin=anonymous 复用该缓存会触发 CORS 校验失败 —— 失败时用带查询参数的 URL 重试强制重新拉取
    const loadImage = (src: string): Promise<HTMLImageElement> =>
      new Promise((resolve, reject) => {
        const img = new Image()
        img.crossOrigin = 'anonymous'
        img.decoding = 'async'
        img.onload = () => resolve(img)
        img.onerror = () => reject(new Error('image load failed'))
        img.src = src
      })
    let img: HTMLImageElement
    try {
      img = await loadImage(url)
    } catch {
      const sep = url.includes('?') ? '&' : '?'
      img = await loadImage(`${url}${sep}amb=1`)
    }

    // 约 128px 宽的缩略图取样：足够稳定，又几乎不耗性能（与 Palette 库的做法一致）
    const W = 128, H = 72
    const canvas = document.createElement('canvas')
    canvas.width = W
    canvas.height = H
    const ctx = canvas.getContext('2d', { willReadFrequently: true })
    if (!ctx) throw new Error('no 2d context')
    ctx.drawImage(img, 0, 0, W, H)
    const data = ctx.getImageData(0, 0, W, H).data

    // 12 个色相桶，按「饱和度 × 亮度适中度 × 下半部权重」加权，取权重最高的桶。
    // 海报下半部决定底部渐隐衔接处的色调，因此纵向加权（底部权重约为顶部 4~5 倍）。
    const buckets = new Array<number>(12).fill(0)
    const bucketRGB = new Array<[number, number, number]>(12).fill([0, 0, 0])
    const pxCount = W * H
    for (let idx = 0; idx < pxCount; idx++) {
      const i = idx * 4
      const r = data[i], g = data[i + 1], b = data[i + 2], a = data[i + 3]
      if (a < 200) continue
      const [h, s, l] = rgbToHsl(r, g, b)
      if (l < 0.14 || l > 0.9 || s < 0.16) continue
      const bi = Math.min(11, Math.floor(h / 30))
      // 亮度适中（0.3~0.65）权重最高，过暗过亮都降权；饱和度越高权重越高
      const brightWeight = 1 - Math.abs(l - 0.48) * 1.4
      const y = Math.floor(idx / W)
      const vw = 0.25 + 1.9 * Math.pow(y / (H - 1), 1.5)
      const w = Math.max(0.05, brightWeight) * (0.4 + s) * vw
      buckets[bi] += w
      bucketRGB[bi][0] += r * w
      bucketRGB[bi][1] += g * w
      bucketRGB[bi][2] += b * w
    }

    let bi = -1, best = 0
    for (let i = 0; i < 12; i++) {
      if (buckets[i] > best) { best = buckets[i]; bi = i }
    }
    // 有效像素太少（近乎纯色 / 纯灰海报）→ 视为取色失败
    if (bi >= 0 && best > 0.5) {
      const sum = bucketRGB[bi]
      const r = Math.round(sum[0] / buckets[bi])
      const g = Math.round(sum[1] / buckets[bi])
      const b = Math.round(sum[2] / buckets[bi])
      const [h, s, l] = rgbToHsl(r, g, b)
      result = { h, s, l, rgb: [r, g, b] }
    }
  } catch {
    result = null
  }

  cache.set(url, result)
  return result
}

/**
 * 按主题把 AmbientSource 规整成一组实际可用的 CSS 变量值。
 * 暗色主题强调色提亮到适合在深色背景显示；浅色主题则压暗保证对比度。
 */
export function buildPalette(src: AmbientSource, light: boolean): AmbientPalette {
  const s = clamp(src.s, 0.42, 0.74)
  const h = src.h
  const [r, g, b] = src.rgb
  const rgb = `${r}, ${g}, ${b}`
  // 页面底色：转到 OKLCH 后只保留色相，明度与彩度钳制（对应 spec: base = oklch(clamp(L*0.62, .24, .30), min(C*.55, .05), H)）
  // 桌面端面积大，压得比手机端更暗一些才有影院感；《奥本海默》落到约 #38251c
  const [okL, okC, okH] = rgbToOklch(r, g, b)
  const bg = light
    ? oklchToHex(0.955, Math.min(okC * 0.25, 0.025), okH)
    : oklchToHex(clamp(okL * 0.60, 0.24, 0.29), Math.min(okC * 0.42, 0.04), okH)
  // 环境光晕色：中等明度、更低彩度，仅以低透明度用于内容区径向光
  const [gr, gg, gb] = oklchToRgb(0.48, Math.min(okC, 0.10), okH)
  return {
    rgb,
    accent: hslToHex(h, s, light ? 0.40 : 0.63),
    accentBright: hslToHex(h, s, light ? 0.33 : 0.72),
    accentSoft: `rgba(${rgb}, ${light ? 0.13 : 0.20})`,
    glow: `rgba(${gr}, ${gg}, ${gb}, ${light ? 0.10 : 0.16})`,
    bg,
  }
}

/** 解析 #rgb/#rrggbb/rgb()/rgba() 为 [r,g,b,a] */
function parseColor(str: string): [number, number, number, number] {
  const s = str.trim()
  if (s.startsWith('#')) {
    let hex = s.slice(1)
    if (hex.length === 3) hex = hex.split('').map((c) => c + c).join('')
    const n = parseInt(hex, 16)
    if (!Number.isNaN(n) && hex.length >= 6) {
      return [(n >> 16) & 255, (n >> 8) & 255, n & 255, 1]
    }
    return [0, 0, 0, 1]
  }
  const m = /^rgba?\(([^)]+)\)$/i.exec(s)
  if (m) {
    const p = m[1].split(',').map((v) => parseFloat(v))
    return [p[0] || 0, p[1] || 0, p[2] || 0, p.length > 3 ? p[3] : 1]
  }
  return [0, 0, 0, 1]
}

function formatColor(c: [number, number, number, number]): string {
  const r = Math.round(c[0]), g = Math.round(c[1]), b = Math.round(c[2])
  return c[3] >= 0.999 ? `rgb(${r}, ${g}, ${b})` : `rgba(${r}, ${g}, ${b}, ${c[3].toFixed(3)})`
}

function mixColor(a: string, b: string, t: number): string {
  const A = parseColor(a)
  const B = parseColor(b)
  return formatColor([
    A[0] + (B[0] - A[0]) * t,
    A[1] + (B[1] - A[1]) * t,
    A[2] + (B[2] - A[2]) * t,
    A[3] + (B[3] - A[3]) * t,
  ])
}

/**
 * 按进度 t(0-1) 在两个调色板之间逐通道插值。
 * 轮播滑动时用连续的位移比例驱动，底色 / 渐变终点 / 强调色同步连续变化，无跳变。
 */
export function mixPalette(a: AmbientPalette, b: AmbientPalette, t: number): AmbientPalette {
  const tt = clamp(t, 0, 1)
  const ar = a.rgb.split(',').map((v) => parseFloat(v.trim()))
  const br = b.rgb.split(',').map((v) => parseFloat(v.trim()))
  const rgb = ar.map((v, i) => Math.round(v + ((br[i] ?? v) - v) * tt)).join(', ')
  return {
    rgb,
    accent: mixColor(a.accent, b.accent, tt),
    accentBright: mixColor(a.accentBright, b.accentBright, tt),
    accentSoft: mixColor(a.accentSoft, b.accentSoft, tt),
    glow: mixColor(a.glow, b.glow, tt),
    bg: mixColor(a.bg, b.bg, tt),
  }
}

/** 把一组调色板写入 :root 的 CSS 变量 */
export function applyAmbient(root: HTMLElement, p: AmbientPalette): void {
  const set = (name: string, value: string) => root.style.setProperty(name, value)
  set('--amb-rgb', p.rgb)
  set('--amb-accent', p.accent)
  set('--amb-accent-bright', p.accentBright)
  set('--amb-accent-soft', p.accentSoft)
  set('--amb-glow', p.glow)
  // 只写 --amb-*；--accent / --d-teal 系列在 CSS 中派生，借助 @property 过渡实现平滑换色
  set('--amb-bg', p.bg)
}

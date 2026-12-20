// 本地弹幕解析与轨道计算：支持 B 站 XML 与通用 JSON。纯函数，便于单测。
// 在线弹幕源（弹弹play 等）需要原生客户端/代理，这里只处理用户自行提供的弹幕文件。
export type DanmakuMode = 'scroll' | 'top' | 'bottom'

export interface DanmakuItem {
  /** 出现时间（秒） */
  time: number
  mode: DanmakuMode
  /** #rrggbb */
  color: string
  text: string
}

function toHexColor(raw: string | number | undefined): string {
  if (typeof raw === 'number') return '#' + (raw & 0xffffff).toString(16).padStart(6, '0')
  const s = String(raw ?? '').trim()
  if (/^#[0-9a-f]{6}$/i.test(s)) return s.toLowerCase()
  if (/^#[0-9a-f]{3}$/i.test(s)) return ('#' + s.slice(1).split('').map((c) => c + c).join('')).toLowerCase()
  if (/^\d+$/.test(s)) return '#' + (Number(s) & 0xffffff).toString(16).padStart(6, '0')
  return '#ffffff'
}

function modeOf(v: unknown): DanmakuMode {
  const s = String(v ?? '').toLowerCase()
  if (s === 'top') return 'top'
  if (s === 'bottom') return 'bottom'
  const n = Number(v)
  if (n === 4) return 'bottom'
  if (n === 5 || n === 6) return 'top'
  return 'scroll'
}

function decodeEntities(s: string): string {
  return s
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'").replace(/&amp;/g, '&')
}

/** B 站弹幕 XML：<d p="时间,模式,颜色,用户,时间戳,池,用户哈希,弹幕ID">文本</d> */
export function parseBiliXML(xml: string): DanmakuItem[] {
  const out: DanmakuItem[] = []
  const re = /<d\b[^>]*\bp="([^"]+)"[^>]*>([\s\S]*?)<\/d>/g
  let m: RegExpExecArray | null
  while ((m = re.exec(xml))) {
    const parts = m[1].split(',')
    const time = Number(parts[0])
    if (!Number.isFinite(time) || time < 0) continue
    const text = decodeEntities(m[2]).trim()
    if (!text) continue
    out.push({ time, mode: modeOf(parts[1]), color: toHexColor(parts[2]), text })
  }
  return out
}

/** 通用 JSON：支持 [{time,text,mode,color}]、{comments:[...]}、{danmaku:[...]}；时间可为秒或毫秒 */
export function parseDanmakuJSON(raw: string): DanmakuItem[] {
  const data = JSON.parse(raw) as unknown
  const arr: unknown[] = Array.isArray(data)
    ? data
    : (data && typeof data === 'object'
      ? ((data as Record<string, unknown[]>).comments || (data as Record<string, unknown[]>).danmaku || [])
      : [])
  const out: DanmakuItem[] = []
  for (const x of arr) {
    if (!x || typeof x !== 'object') continue
    const o = x as Record<string, unknown>
    let t = Number(o.time ?? o.start ?? o.t ?? o.st)
    if (!Number.isFinite(t) || t < 0) continue
    if (t > 3600) t = t / 1000 // 毫秒（超过 1 小时的数值按毫秒处理）
    const text = String(o.text ?? o.content ?? o.m ?? '').trim()
    if (!text) continue
    out.push({
      time: t,
      mode: modeOf(o.mode ?? o.type ?? o.position),
      color: toHexColor(o.color as string | number | undefined),
      text,
    })
  }
  return out
}

/** 按文件名/内容特征选择解析器 */
export function parseDanmaku(filename: string, content: string): DanmakuItem[] {
  const lower = filename.toLowerCase()
  const trimmed = content.trimStart()
  if (lower.endsWith('.json') || trimmed.startsWith('[') || trimmed.startsWith('{')) {
    try { return parseDanmakuJSON(content) } catch { /* 回落到 XML */ }
  }
  return parseBiliXML(content)
}

/** 屏蔽词：逗号/空格/换行分隔；命中任一关键词即过滤 */
export function parseBlockWords(input: string): string[] {
  return String(input || '').split(/[\s,，、;；|]+/).map((w) => w.trim()).filter(Boolean)
}

export function filterDanmaku(items: DanmakuItem[], blockWords: string[] = []): DanmakuItem[] {
  if (!blockWords.length) return items
  const words = blockWords.map((w) => w.toLowerCase())
  return items.filter((it) => {
    const t = it.text.toLowerCase()
    return !words.some((w) => t.includes(w))
  })
}

export interface RenderOptions {
  /** 屏幕停留时长（秒）：滚动弹幕穿过屏幕的时间，顶部/底部固定显示 */
  scrollDuration: number
  fixedDuration: number
  laneCount: number
}

export interface ActiveDanmaku {
  item: DanmakuItem
  lane: number
  /** 0..1 的屏幕内进度（用于测试与调试） */
  progress: number
  key: string
}

/** 稳定轨道：同一条弹幕每次计算都落在同一轨道，避免每帧跳行 */
export function laneOf(index: number, item: DanmakuItem, laneCount: number): number {
  const lanes = Math.max(1, laneCount)
  const seed = index * 31 + Math.floor(item.time * 7) + item.text.length * 13
  return Math.abs(seed) % lanes
}

/** 计算某一时刻需要渲染的弹幕（纯函数，播放器定时调用） */
export function activeDanmaku(items: DanmakuItem[], now: number, opts: RenderOptions): ActiveDanmaku[] {
  const lanes = Math.max(1, opts.laneCount)
  const out: ActiveDanmaku[] = []
  for (let i = 0; i < items.length; i++) {
    const it = items[i]
    const dur = it.mode === 'scroll' ? opts.scrollDuration : opts.fixedDuration
    const age = now - it.time
    if (age < 0 || age > dur) continue
    out.push({
      item: it,
      lane: laneOf(i, it, lanes),
      progress: Math.min(1, age / dur),
      key: `${i}-${it.time}`,
    })
  }
  return out
}

/** 弹幕密度：每 60 秒条数（用于面板展示） */
export function danmakuDensity(items: DanmakuItem[]): number {
  if (!items.length) return 0
  const maxT = items[items.length - 1]?.time || 0
  return Math.round(items.length / Math.max(1, maxT / 60))
}

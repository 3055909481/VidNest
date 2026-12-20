// ASS/SSA → WebVTT 基础转换：浏览器 <track> 不支持 ASS 特效，
// 这里保留时间轴、文本、换行与粗略位置（顶部/底部仍可对齐），去掉绘制与动画标签。
// 纯函数，便于单测。

function pad(n: number, w = 2): string { return String(n).padStart(w, '0') }

/** ASS 时间 h:mm:ss.cc → VTT 时间 hh:mm:ss.mmm */
export function assTimeToVtt(t: string): string | null {
  const m = /^\s*(\d+):(\d{1,2}):(\d{1,2})(?:[.:](\d{1,3}))?\s*$/.exec(t)
  if (!m) return null
  const h = Number(m[1]), mi = Number(m[2]), s = Number(m[3])
  let ms = 0
  if (m[4]) ms = Number(m[4].padEnd(3, '0').slice(0, 3))
  return `${pad(h)}:${pad(mi)}:${pad(s)}.${pad(ms, 3)}`
}

/** 清理单行 ASS 文本：保留 \N 换行，去掉 {\...} 标签与 \h 等控制符 */
export function cleanAssText(raw: string): string {
  return raw
    .replace(/\{[^}]*\}/g, '')
    .replace(/\\N/g, '\n')
    .replace(/\\n/g, '\n')
    .replace(/\\h/g, ' ')
    .replace(/\\[A-Za-z0-9()\\]+/g, '')
    .trim()
}

/** 提取对齐：\an1..9 或旧式 \a6 等；返回 top/bottom/middle 与是否居中 */
function alignmentOf(tags: string): 'top' | 'bottom' | 'middle' {
  const an = /\\an(\d)/.exec(tags)
  if (an) {
    const n = Number(an[1])
    if (n >= 7) return 'top'
    if (n >= 4) return 'middle'
    return 'bottom'
  }
  const a = /\\a(\d+)/.exec(tags)
  if (a) {
    const n = Number(a[1])
    if (n >= 9) return 'top'
    if (n >= 5) return 'middle'
    return 'bottom'
  }
  return 'bottom'
}

export interface AssToVttOptions {
  /** 是否输出顶部对齐的 cue 设置（默认 true） */
  keepAlignment?: boolean
}

/** 将 ASS/SSA 事件转换为 WebVTT；解析失败返回 null（调用方回落原样/SRT 转换） */
export function assToVtt(ass: string, opts: AssToVttOptions = {}): string | null {
  const keepAlignment = opts.keepAlignment !== false
  const lines = ass.replace(/\r/g, '').split('\n')
  let inEvents = false
  let format: string[] = []
  const cues: string[] = []
  for (const raw of lines) {
    const line = raw.trim()
    if (/^\[.*\]$/.test(line)) { inEvents = /^\[events\]$/i.test(line); format = []; continue }
    if (!inEvents) continue
    if (/^format\s*:/i.test(line)) {
      format = line.slice(line.indexOf(':') + 1).split(',').map((s) => s.trim().toLowerCase())
      continue
    }
    if (!/^dialogue\s*:/i.test(line)) continue
    const cols = format.length ? format : ['layer', 'start', 'end', 'style', 'name', 'marginl', 'marginr', 'marginv', 'effect', 'text']
    const body = line.slice(line.indexOf(':') + 1)
    // 文本字段可能包含逗号，按前 N-1 个逗号切分
    const parts: string[] = []
    let rest = body
    for (let i = 0; i < cols.length - 1; i++) {
      const idx = rest.indexOf(',')
      if (idx < 0) break
      parts.push(rest.slice(0, idx))
      rest = rest.slice(idx + 1)
    }
    parts.push(rest)
    const rec: Record<string, string> = {}
    cols.forEach((c, i) => { rec[c] = (parts[i] ?? '').trim() })
    const start = assTimeToVtt(rec.start || '')
    const end = assTimeToVtt(rec.end || '')
    if (!start || !end || start >= end) continue
    const rawText = rec.text || ''
    const tags = (rawText.match(/\{[^}]*\}/g) || []).join('')
    const text = cleanAssText(rawText)
    if (!text) continue
    let settings = ''
    if (keepAlignment) {
      const align = alignmentOf(tags)
      if (align === 'top') settings = ' line:5% align:center'
      else if (align === 'middle') settings = ' line:50% align:center'
    }
    cues.push(`${cues.length + 1}\n${start} --> ${end}${settings}\n${text}\n`)
  }
  if (!cues.length) return null
  return 'WEBVTT\n\n' + cues.join('\n')
}

/** 是否为 ASS/SSA 内容 */
export function looksLikeAss(text: string): boolean {
  return /\[Script Info\]/i.test(text) || /\[Events\]/i.test(text) || /^\s*Dialogue\s*:/im.test(text)
}

// 播放器控制层纯函数：进度/时间/音量计算，便于单测（UI 在 PlayerView.tsx）
export function clamp(value: number, min: number, max: number): number {
  if (!Number.isFinite(value)) return min
  return Math.min(max, Math.max(min, value))
}

/** 毫秒 → m:ss 或 h:mm:ss */
export function fmtClock(ms: number): string {
  const total = Math.max(0, Math.floor((Number.isFinite(ms) ? ms : 0) / 1000))
  const h = Math.floor(total / 3600)
  const m = Math.floor((total % 3600) / 60)
  const s = total % 60
  return h > 0
    ? `${h}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`
    : `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`
}

/** 指针在进度条上的横向位置 → 0..1 比例（起点与宽度来自 getBoundingClientRect） */
export function ratioFromClientX(clientX: number, left: number, width: number): number {
  if (!Number.isFinite(width) || width <= 0) return 0
  return clamp((clientX - left) / width, 0, 1)
}

/** 音量步进（0..1），用于方向键 / 按钮调节 */
export function stepVolume(volume: number, delta: number): number {
  return Math.round(clamp(volume + delta, 0, 1) * 100) / 100
}

/** 倍速步进：0.25..4，保留两位小数 */
export function stepRate(rate: number, delta: number): number {
  return clamp(Math.round((rate + delta) * 100) / 100, 0.25, 4)
}

/** 双击/触摸位置判定：左侧后退、右侧前进，中间返回 null（由调用方切换播放/控件） */
export function dblTapZone(clientX: number, left: number, width: number, edge = 0.3): 'back' | 'forward' | null {
  if (!Number.isFinite(width) || width <= 0) return null
  const r = (clientX - left) / width
  if (r < edge) return 'back'
  if (r > 1 - edge) return 'forward'
  return null
}

/** 已缓冲比例（取最后一个 buffered 区间终点） */
export function bufferedRatio(buffered: TimeRanges | null | undefined, duration: number): number {
  if (!buffered || !Number.isFinite(duration) || duration <= 0 || buffered.length === 0) return 0
  return clamp(buffered.end(buffered.length - 1) / duration, 0, 1)
}

/** 倍速显示：1 → 1.0x、1.25 → 1.25x */
export function formatRate(rate: number): string {
  return `${Number.isInteger(rate) ? rate.toFixed(1) : String(rate)}x`
}

// 移动端播放手势计算（左半屏上下滑音量、右半屏上下滑亮度、横滑快进/快退）。纯函数，便于单测。
export type GestureMode = 'none' | 'seek' | 'vol' | 'bright'

/** 根据位移与触摸起点所在半屏判定手势类型；位移不足阈值时返回 none */
export function gestureModeFor(dx: number, dy: number, side: 'left' | 'right', threshold = 20): GestureMode {
  if (Math.hypot(dx, dy) < threshold) return 'none'
  if (Math.abs(dx) > Math.abs(dy)) return 'seek'
  return side === 'left' ? 'vol' : 'bright'
}

/** 横滑 屏幕宽度 对应 180 秒快进/快退，屏幕越窄至少按 320px 计算 */
export function seekDeltaFor(dx: number, width: number): number {
  return (dx / Math.max(320, width || 0)) * 180
}

/** 左半屏上滑增大音量（0..1） */
export function volumeForDrag(start: number, dy: number, span: number): number {
  return Math.min(1, Math.max(0, start - dy / Math.max(240, span || 0)))
}

/** 右半屏上滑增大亮度（0.4..1.6） */
export function brightnessForDrag(start: number, dy: number, span: number): number {
  return Math.min(1.6, Math.max(0.4, start - dy / Math.max(240, span || 0)))
}

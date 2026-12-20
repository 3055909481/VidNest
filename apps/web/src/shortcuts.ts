// 播放页键盘/遥控器按键映射：Windows 键盘习惯 + Android/TV 媒体键兼容。
// 纯函数，便于单测；动作由 PlayerView 接到真实的 video 操作上。
export type ShortcutAction =
  | 'toggle' | 'seekBack' | 'seekForward' | 'seekBigBack' | 'seekBigForward'
  | 'volumeUp' | 'volumeDown' | 'mute' | 'fullscreen' | 'speedUp' | 'speedDown'
  | 'screenshot' | 'subtitleBack' | 'subtitleForward' | 'next' | 'prev'
  | 'pip' | 'help' | 'close' | 'search' | 'danmaku'

export interface ShortcutDef {
  action: ShortcutAction
  keys: string[]
  label: string
  group: '播放控制' | '进度与音量' | '画面与字幕' | '导航'
}

export const SHORTCUTS: ShortcutDef[] = [
  { action: 'toggle', keys: ['Space', 'K', 'MediaPlayPause'], label: '播放 / 暂停', group: '播放控制' },
  { action: 'next', keys: ['N', 'MediaTrackNext'], label: '下一个 / 下一集', group: '播放控制' },
  { action: 'prev', keys: ['B', 'MediaTrackPrevious'], label: '上一个', group: '播放控制' },
  { action: 'speedDown', keys: ['['], label: '降低倍速', group: '播放控制' },
  { action: 'speedUp', keys: [']'], label: '提高倍速', group: '播放控制' },
  { action: 'seekBack', keys: ['←', 'J'], label: '后退 10 秒', group: '进度与音量' },
  { action: 'seekForward', keys: ['→', 'L'], label: '前进 10 秒', group: '进度与音量' },
  { action: 'seekBigBack', keys: ['Shift + ←'], label: '后退 60 秒', group: '进度与音量' },
  { action: 'seekBigForward', keys: ['Shift + →'], label: '前进 60 秒', group: '进度与音量' },
  { action: 'volumeUp', keys: ['↑'], label: '音量 +', group: '进度与音量' },
  { action: 'volumeDown', keys: ['↓'], label: '音量 -', group: '进度与音量' },
  { action: 'mute', keys: ['M'], label: '静音', group: '进度与音量' },
  { action: 'danmaku', keys: ['D'], label: '开 / 关弹幕', group: '画面与字幕' },
  { action: 'fullscreen', keys: ['F', 'Alt + Enter'], label: '全屏', group: '画面与字幕' },
  { action: 'pip', keys: ['P'], label: '画中画', group: '画面与字幕' },
  { action: 'screenshot', keys: ['S'], label: '截图', group: '画面与字幕' },
  { action: 'subtitleBack', keys: [','], label: '字幕提前 0.5 秒', group: '画面与字幕' },
  { action: 'subtitleForward', keys: ['.'], label: '字幕延后 0.5 秒', group: '画面与字幕' },
  { action: 'search', keys: ['Ctrl/⌘ + K', '/'], label: '搜索', group: '导航' },
  { action: 'help', keys: ['?', 'H'], label: '快捷键提示', group: '导航' },
  { action: 'close', keys: ['Esc', 'Backspace'], label: '关闭 / 返回', group: '导航' },
]

export interface KeyLike {
  key: string
  code?: string
  ctrlKey?: boolean
  metaKey?: boolean
  shiftKey?: boolean
  altKey?: boolean
}

const norm = (s: string) => s.length === 1 ? s.toUpperCase() : s

/** 把一次按键事件解析成动作；返回 null 表示不接管（输入框内也不接管） */
export function matchShortcut(e: KeyLike): ShortcutAction | null {
  const k = e.key
  const code = e.code || ''
  const mod = !!(e.ctrlKey || e.metaKey)
  if (mod && (norm(k) === 'K')) return 'search'
  if (e.altKey && k === 'Enter') return 'fullscreen'
  if (k === '?' || (k === '/' && e.shiftKey) || (mod === false && norm(k) === 'H')) return 'help'
  if (k === '/' && !mod) return 'search'
  if (k === 'Escape' || k === 'Backspace' || code === 'Escape' || k === 'BrowserBack') return 'close'
  if (k === ' ' || k === 'Spacebar' || code === 'Space' || norm(k) === 'K' || code === 'MediaPlayPause') return 'toggle'
  if (code === 'MediaTrackNext' || norm(k) === 'N') return 'next'
  if (code === 'MediaTrackPrevious' || norm(k) === 'B') return 'prev'
  if (e.shiftKey && (k === 'ArrowLeft' || code === 'ArrowLeft')) return 'seekBigBack'
  if (e.shiftKey && (k === 'ArrowRight' || code === 'ArrowRight')) return 'seekBigForward'
  if (k === 'ArrowLeft' || code === 'ArrowLeft' || norm(k) === 'J' || code === 'MediaRewind') return 'seekBack'
  if (k === 'ArrowRight' || code === 'ArrowRight' || norm(k) === 'L' || code === 'MediaFastForward') return 'seekForward'
  if (k === 'ArrowUp' || code === 'ArrowUp') return 'volumeUp'
  if (k === 'ArrowDown' || code === 'ArrowDown') return 'volumeDown'
  if (norm(k) === 'M') return 'mute'
  if (norm(k) === 'F') return 'fullscreen'
  if (norm(k) === 'P') return 'pip'
  if (norm(k) === 'S') return 'screenshot'
  if (norm(k) === 'D') return 'danmaku'
  if (k === '[') return 'speedDown'
  if (k === ']') return 'speedUp'
  if (k === ',') return 'subtitleBack'
  if (k === '.') return 'subtitleForward'
  return null
}

export function shortcutGroups(): { group: ShortcutDef['group']; items: ShortcutDef[] }[] {
  const order: ShortcutDef['group'][] = ['播放控制', '进度与音量', '画面与字幕', '导航']
  return order.map((group) => ({ group, items: SHORTCUTS.filter((s) => s.group === group) }))
}

/** 是否需要阻止浏览器默认行为（空格/方向键会滚动页面） */
export function shouldPreventDefault(e: KeyLike): boolean {
  return matchShortcut(e) !== null
}

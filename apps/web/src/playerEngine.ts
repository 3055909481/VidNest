// 播放内核抽象层：UI（PlayerView）只依赖 PlayerEngine，不直接操作 <video> 或原生进程。
// 桌面 Windows 优先 mpv（原生硬解 / ASS / PGS / 多音轨），其余环境使用 HTML5 <video>。

export type EngineKind = 'html5' | 'mpv'
export type AspectMode = '默认' | '拉伸' | '填充' | '16:9' | '4:3'
export type EnginePreference = 'auto' | 'html5'

export interface EngineTrack {
  id: number
  label: string
  lang?: string
  codec?: string
  selected: boolean
  external?: boolean
}

export interface EngineStatus {
  positionMs: number
  durationMs: number
  bufferedRatio: number
  paused: boolean
  volume: number
  muted: boolean
  rate: number
}

export interface EngineCapabilities {
  /** 内封音轨 / 字幕轨枚举与切换 */
  embeddedTracks: boolean
  pip: boolean
  screenshot: boolean
  /** 全屏由原生窗口实现（mpv 画面层在 WebView 之下） */
  nativeFullscreen: boolean
  aspects: boolean
  localSubtitleFiles: boolean
  needsVideoElement: boolean
}

export interface EngineLoadRequest {
  url: string
  /** 本机文件 / SMB 路径：mpv 可直接读取，无需 asset 协议 */
  filePath?: string
  title?: string
  startMs?: number
  rate?: number
  volume?: number
  headers?: Record<string, string>
}

export type EngineEvent =
  | { type: 'status'; status: Partial<EngineStatus> }
  | { type: 'tracks'; audio: EngineTrack[]; subtitle: EngineTrack[] }
  | { type: 'play' }
  | { type: 'pause' }
  | { type: 'ended' }
  | { type: 'error'; message: string }

export type EngineListener = (ev: EngineEvent) => void

export interface PlayerEngine {
  readonly kind: EngineKind
  readonly capabilities: EngineCapabilities
  /** 仅 HTML5 内核：绑定页面里的 <video> 元素 */
  attach?(video: HTMLVideoElement | null): void
  load(req: EngineLoadRequest): Promise<void>
  play(): void
  pause(): void
  seek(ms: number): void
  seekBy(deltaMs: number): void
  setVolume(v: number): void
  setMuted(m: boolean): void
  setRate(r: number): void
  setAspect(aspect: AspectMode): void
  setBrightness(bright: number): void
  setNativeFullscreen(fs: boolean): Promise<void> | void
  selectAudio(id: number): void
  selectSubtitle(id: number): void
  setSubtitleEnabled(enabled: boolean): void
  shiftSubtitle(deltaSec: number): void
  addSubtitleText(text: string, label: string): Promise<void>
  addSubtitleUrl(url: string, label: string): void
  screenshot(): Promise<string | void>
  togglePip?(): Promise<void>
  currentTime(): number
  currentDuration(): number
  dispose(): void
  subscribe(listener: EngineListener): () => void
}

export interface EngineSelectInput {
  url: string
  filePath?: string
  isNative: boolean
  prefer?: EnginePreference
  mpvAvailable?: boolean
}

/** 只有 Windows 客户端（Tauri）+ 本机 mpv 可用时启用 mpv；blob: / asset: 地址不可交给 mpv */
export function canUseMpv(input: EngineSelectInput): boolean {
  if (!input.isNative) return false
  if (input.prefer === 'html5') return false
  if (!input.mpvAvailable) return false
  if (input.filePath) return true
  return /^https?:\/\//i.test(input.url || '')
}

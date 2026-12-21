// mpv JSON IPC 事件 → PlayerEngine 事件的纯映射（便于单元测试，不依赖 Tauri 运行时）
import type { EngineEvent, EngineStatus, EngineTrack } from './playerEngine'

export interface MpvTrackList {
  audio: EngineTrack[]
  subtitle: EngineTrack[]
}

export interface MpvProbeResult {
  available: boolean
  path?: string
  version?: string
  bundled?: boolean
}

function clamp01(n: number): number {
  return Math.max(0, Math.min(1, n))
}

/** mpv track-list 数组 → 引擎音轨/字幕轨 */
export function mapMpvTrackList(raw: unknown): MpvTrackList {
  const audio: EngineTrack[] = []
  const subtitle: EngineTrack[] = []
  const list = Array.isArray(raw) ? raw : []
  for (const entry of list) {
    if (!entry || typeof entry !== 'object') continue
    const t = entry as Record<string, unknown>
    const type = typeof t.type === 'string' ? t.type : ''
    if (type !== 'audio' && type !== 'sub') continue
    const id = Number(t.id)
    if (!Number.isFinite(id)) continue
    const langRaw = typeof t.lang === 'string' ? t.lang.trim() : ''
    const lang = langRaw && langRaw !== 'und' ? langRaw : undefined
    const title = typeof t.title === 'string' ? t.title.trim() : ''
    const codec = typeof t.codec === 'string' && t.codec ? t.codec : undefined
    const external = t.external === true || typeof t['external-filename'] === 'string'
    const isAudio = type === 'audio'
    const fallback = isAudio
      ? (lang ? `音轨 ${id} · ${lang}` : `音轨 ${id}`)
      : (lang ? `字幕 ${id} · ${lang}` : `字幕 ${id}`)
    const track: EngineTrack = {
      id,
      label: title || fallback,
      lang,
      codec,
      selected: t.selected === true,
      external,
    }
    if (isAudio) audio.push(track)
    else subtitle.push(track)
  }
  return { audio, subtitle }
}

const MPV_ERROR_TEXT: Record<string, string> = {
  'loading failed': '无法打开视频源（地址不可达、鉴权失效或格式不支持）',
  'unrecognized file format': '播放器无法识别该文件格式',
  'no video or audio streams selected': '该媒体没有可播放的音视频流',
  'failed to open': '无法打开媒体文件',
  'unknown error': '播放失败（未知错误）',
}

export function mpvErrorText(code: string): string {
  const key = (code || '').trim()
  if (!key) return '播放失败'
  return MPV_ERROR_TEXT[key] || `播放失败：${key}`
}

/**
 * mpv 事件归约器：消化 JSON IPC 消息，维护时间/时长/缓存时间，产出引擎事件。
 * 只处理 event（忽略命令响应）。
 */
export class MpvEventMapper {
  positionMs = 0
  durationMs = 0
  private cacheSec = 0

  reset(): void {
    this.positionMs = 0
    this.durationMs = 0
    this.cacheSec = 0
  }

  /** 当前估算缓冲比例（已播 + 缓存秒数） */
  bufferedRatio(): number {
    if (this.durationMs <= 0) return 0
    return clamp01((this.positionMs / 1000 + this.cacheSec) / (this.durationMs / 1000))
  }

  map(payload: unknown): EngineEvent[] {
    if (!payload || typeof payload !== 'object') return []
    const p = payload as Record<string, unknown>
    const ev = typeof p.event === 'string' ? p.event : ''
    if (!ev) return []

    if (ev === 'start-file') {
      this.reset()
      return [{ type: 'status', status: { positionMs: 0, durationMs: 0, bufferedRatio: 0 } }]
    }
    if (ev === 'file-loaded') {
      this.cacheSec = 0
      this.positionMs = 0
      return [{ type: 'status', status: { positionMs: 0, durationMs: this.durationMs, bufferedRatio: 0 } }]
    }
    if (ev === 'property-change') {
      return this.onProperty(typeof p.name === 'string' ? p.name : '', p.data)
    }
    if (ev === 'end-file') {
      const reason = typeof p.reason === 'string' ? p.reason : ''
      const error = typeof p.error === 'string' ? p.error : ''
      if (reason === 'error' || (error && error !== 'unknown')) {
        return [{ type: 'error', message: mpvErrorText(error || 'loading failed') }]
      }
      if (reason === 'eof') return [{ type: 'ended' }]
      return []
    }
    return []
  }

  private onProperty(name: string, data: unknown): EngineEvent[] {
    switch (name) {
      case 'time-pos': {
        if (typeof data !== 'number' || !Number.isFinite(data)) return []
        this.positionMs = Math.max(0, data * 1000)
        const status: Partial<EngineStatus> = { positionMs: this.positionMs, bufferedRatio: this.bufferedRatio() }
        return [{ type: 'status', status }]
      }
      case 'duration': {
        if (typeof data !== 'number' || !Number.isFinite(data) || data <= 0) return []
        this.durationMs = data * 1000
        return [{ type: 'status', status: { durationMs: this.durationMs, bufferedRatio: this.bufferedRatio() } }]
      }
      case 'demuxer-cache-time': {
        if (typeof data !== 'number' || !Number.isFinite(data)) return []
        this.cacheSec = Math.max(0, data)
        return [{ type: 'status', status: { bufferedRatio: this.bufferedRatio() } }]
      }
      case 'pause': {
        if (typeof data !== 'boolean') return []
        return [{ type: data ? 'pause' : 'play' }, { type: 'status', status: { paused: data } }]
      }
      case 'volume': {
        if (typeof data !== 'number' || !Number.isFinite(data)) return []
        return [{ type: 'status', status: { volume: clamp01(data / 100) } }]
      }
      case 'mute': {
        if (typeof data !== 'boolean') return []
        return [{ type: 'status', status: { muted: data } }]
      }
      case 'speed': {
        if (typeof data !== 'number' || !Number.isFinite(data) || data <= 0) return []
        return [{ type: 'status', status: { rate: data } }]
      }
      case 'track-list': {
        const mapped = mapMpvTrackList(data)
        return [{ type: 'tracks', audio: mapped.audio, subtitle: mapped.subtitle }]
      }
      default:
        return []
    }
  }
}

/** 供设置页显示的内核说明 */
export function engineLabel(kind: string | undefined): string {
  return kind === 'mpv' ? 'mpv 原生内核（硬解）' : kind === 'html5' ? 'HTML5 浏览器内核' : '自动（Windows 优先 mpv）'
}

// HTML5 <video> + hls.js 内核实现：浏览器 / Android WebView 兜底；所有交互经 PlayerEngine 暴露。
import { clamp, bufferedRatio } from './playerControl'
import type {
  AspectMode, EngineCapabilities, EngineEvent, EngineListener, EngineLoadRequest, PlayerEngine,
} from './playerEngine'

export class Html5Engine implements PlayerEngine {
  readonly kind = 'html5' as const
  readonly capabilities: EngineCapabilities = {
    embeddedTracks: false,
    pip: true,
    screenshot: true,
    nativeFullscreen: false,
    aspects: true,
    localSubtitleFiles: true,
    needsVideoElement: true,
  }

  private video: HTMLVideoElement | null = null
  private listeners = new Set<EngineListener>()
  private cleanups: Array<() => void> = []
  private trackEl: HTMLTrackElement | null = null
  private internalSubUrl: string | null = null
  private subEnabled = true
  private aspect: AspectMode = '默认'
  private brightness = 1
  private pendingStartMs = 0

  attach(video: HTMLVideoElement | null): void {
    this.detach()
    this.video = video
    if (!video) return
    const on = (type: string, fn: (e: Event) => void) => {
      video.addEventListener(type, fn)
      this.cleanups.push(() => video.removeEventListener(type, fn))
    }
    on('loadedmetadata', () => {
      if (this.pendingStartMs > 0 && Number.isFinite(video.duration)) {
        video.currentTime = clamp(this.pendingStartMs, 0, video.duration * 1000) / 1000
        this.pendingStartMs = 0
      }
      this.emit({ type: 'status', status: this.snapshotStatus() })
    })
    on('durationchange', () => this.emit({ type: 'status', status: { durationMs: this.durationMs() } }))
    on('timeupdate', () => {
      this.emit({
        type: 'status',
        status: {
          positionMs: video.currentTime * 1000,
          durationMs: this.durationMs(),
          bufferedRatio: bufferedRatio(video.buffered, video.duration),
        },
      })
    })
    on('progress', () => this.emit({ type: 'status', status: { bufferedRatio: bufferedRatio(video.buffered, video.duration) } }))
    on('play', () => this.emit({ type: 'play' }))
    on('pause', () => this.emit({ type: 'pause' }))
    on('ended', () => this.emit({ type: 'ended' }))
    on('volumechange', () => this.emit({ type: 'status', status: { volume: video.volume, muted: video.muted } }))
    on('ratechange', () => this.emit({ type: 'status', status: { rate: video.playbackRate } }))
    on('error', () => {
      const code = video.error?.code
      const msg = code === 4 ? '无法播放该视频（地址不可达或格式不受支持）'
        : code === 3 ? '视频解码失败（文件损坏或编码不受支持）'
          : code === 2 ? '网络错误，视频加载中断'
            : '播放失败'
      this.emit({ type: 'error', message: msg })
    })
    this.applyAspect(this.aspect)
    this.applyBrightness(this.brightness)
  }

  private detach(): void {
    for (const off of this.cleanups) off()
    this.cleanups = []
  }

  private emit(ev: EngineEvent): void {
    for (const fn of Array.from(this.listeners)) {
      try { fn(ev) } catch { /* 监听器异常不影响播放 */ }
    }
  }

  private snapshotStatus() {
    const v = this.video
    return {
      positionMs: v ? v.currentTime * 1000 : 0,
      durationMs: this.durationMs(),
      bufferedRatio: v ? bufferedRatio(v.buffered, v.duration) : 0,
      paused: v ? v.paused : true,
      volume: v ? v.volume : 1,
      muted: v ? v.muted : false,
      rate: v ? v.playbackRate : 1,
    }
  }

  private durationMs(): number {
    const d = this.video?.duration
    return d && Number.isFinite(d) && d > 0 ? d * 1000 : 0
  }

  async load(req: EngineLoadRequest): Promise<void> {
    const v = this.video
    if (!v) throw new Error('HTML5 播放器尚未挂载')
    this.clearTrack()
    this.pendingStartMs = req.startMs ?? 0
    v.src = req.url
    v.volume = clamp(req.volume ?? 1, 0, 1)
    v.muted = false
    v.playbackRate = req.rate ?? 1
    this.applyAspect(this.aspect)
    this.applyBrightness(this.brightness)
    v.load()
    try {
      await v.play()
    } catch (e) {
      const name = (e as { name?: string } | null)?.name
      // 自动播放被拦截或快速切集中断：保持暂停态，由中央播放键接管
      if (name !== 'AbortError') this.emit({ type: 'pause' })
    }
  }

  play(): void {
    const p = this.video?.play()
    if (p) void p.catch(() => { /* 事件已同步 paused 状态 */ })
  }

  pause(): void { this.video?.pause() }

  seek(ms: number): void {
    const v = this.video
    if (!v) return
    const dur = this.durationMs()
    const next = dur > 0 ? clamp(ms, 0, dur) : Math.max(0, ms)
    v.currentTime = next / 1000
    this.emit({ type: 'status', status: { positionMs: next } })
  }

  seekBy(deltaMs: number): void { this.seek(this.currentTime() + deltaMs) }

  setVolume(value: number): void {
    const v = this.video
    if (!v) return
    v.muted = false
    v.volume = clamp(value, 0, 1)
  }

  setMuted(muted: boolean): void {
    if (this.video) this.video.muted = muted
  }

  setRate(rate: number): void {
    if (this.video) this.video.playbackRate = rate
  }

  setAspect(aspect: AspectMode): void {
    this.aspect = aspect
    this.applyAspect(aspect)
  }

  private applyAspect(aspect: AspectMode): void {
    const v = this.video
    if (!v) return
    v.style.objectFit = aspect === '填充' ? 'cover' : aspect === '拉伸' ? 'fill' : 'contain'
    v.style.aspectRatio = aspect === '16:9' ? '16/9' : aspect === '4:3' ? '4/3' : ''
  }

  setBrightness(bright: number): void {
    this.brightness = bright
    this.applyBrightness(bright)
  }

  private applyBrightness(bright: number): void {
    if (this.video) this.video.style.filter = bright !== 1 ? `brightness(${bright})` : ''
  }

  setNativeFullscreen(_fs: boolean): void { /* HTML5 用 DOM fullscreen */ }

  selectAudio(_id: number): void { /* HTML5 不支持内封音轨切换 */ }

  selectSubtitle(_id: number): void { /* HTML5 仅支持外挂字幕轨 */ }

  setSubtitleEnabled(enabled: boolean): void {
    this.subEnabled = enabled
    const t = this.trackEl?.track
    if (t) t.mode = enabled ? 'showing' : 'disabled'
  }

  clearTrack(): void {
    if (this.trackEl) {
      this.trackEl.remove()
      this.trackEl = null
    }
    if (this.internalSubUrl) {
      URL.revokeObjectURL(this.internalSubUrl)
      this.internalSubUrl = null
    }
    this.subEnabled = true
  }

  addSubtitleUrl(url: string, label: string): void {
    const v = this.video
    if (!v) return
    if (this.trackEl) { this.trackEl.remove(); this.trackEl = null }
    const el = document.createElement('track')
    el.kind = 'subtitles'
    el.src = url
    el.label = label
    el.srclang = 'zh'
    el.default = true
    v.appendChild(el)
    if (el.track) el.track.mode = this.subEnabled ? 'showing' : 'disabled'
    this.trackEl = el
  }

  async addSubtitleText(text: string, label: string): Promise<void> {
    if (this.internalSubUrl) URL.revokeObjectURL(this.internalSubUrl)
    const url = URL.createObjectURL(new Blob([text], { type: 'text/vtt' }))
    this.internalSubUrl = url
    this.addSubtitleUrl(url, label)
  }

  shiftSubtitle(deltaSec: number): void {
    const cues = this.trackEl?.track?.cues
    if (!cues) throw new Error('没有可调整的字幕')
    for (const cue of Array.from(cues) as VTTCue[]) {
      cue.startTime = Math.max(0, cue.startTime + deltaSec)
      cue.endTime = Math.max(0, cue.endTime + deltaSec)
    }
  }

  async screenshot(): Promise<void> {
    const v = this.video
    if (!v) throw new Error('播放器尚未就绪')
    try {
      const c = document.createElement('canvas')
      c.width = v.videoWidth
      c.height = v.videoHeight
      c.getContext('2d')?.drawImage(v, 0, 0, c.width, c.height)
      const a = document.createElement('a')
      a.href = c.toDataURL('image/png')
      a.download = `vidnest-${Date.now()}.png`
      a.click()
    } catch {
      throw new Error('截图失败：该视频源不允许跨域读取画面，请用客户端截图功能')
    }
  }

  async togglePip(): Promise<void> {
    const v = this.video
    if (!v) throw new Error('播放器尚未就绪')
    try {
      if (document.pictureInPictureElement) await document.exitPictureInPicture()
      else await v.requestPictureInPicture()
    } catch {
      throw new Error('当前浏览器不支持画中画')
    }
  }

  currentTime(): number {
    return this.video ? this.video.currentTime * 1000 : 0
  }

  currentDuration(): number {
    return this.durationMs()
  }

  subscribe(listener: EngineListener): () => void {
    this.listeners.add(listener)
    return () => { this.listeners.delete(listener) }
  }

  dispose(): void {
    this.detach()
    const v = this.video
    if (v) {
      try { v.pause() } catch { /* 忽略 */ }
      this.clearTrack()
      v.removeAttribute('src')
      try { v.load() } catch { /* 忽略 */ }
      v.style.filter = ''
      v.style.aspectRatio = ''
      v.style.objectFit = ''
    }
    this.video = null
    this.listeners.clear()
  }
}

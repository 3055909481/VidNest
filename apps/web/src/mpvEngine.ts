// mpv 原生内核（Windows / Tauri）：Rust 侧托管 mpv 子进程 + 命名管道 JSON IPC，
// 视频窗口位于透明 WebView 之下，UI 仍由当前 PlayerView 提供。
import { listen, type UnlistenFn } from '@tauri-apps/api/event'
import { isNative, nativeInvoke } from './native'
import { Html5Engine } from './html5Engine'
import { MpvEventMapper, type MpvProbeResult } from './mpvProtocol'
import {
  canUseMpv, type AspectMode, type EngineCapabilities, type EngineEvent, type EngineListener,
  type EngineLoadRequest, type EnginePreference, type PlayerEngine,
} from './playerEngine'

let cachedProbe: MpvProbeResult | null = null

/** 探测 Windows 客户端可用的 mpv（安装包内置 / PATH / 环境变量）；结果缓存 */
export async function probeMpv(force = false): Promise<MpvProbeResult> {
  if (!isNative) return { available: false }
  if (cachedProbe && !force) return cachedProbe
  try {
    const r = await nativeInvoke<MpvProbeResult>('mpv_probe')
    cachedProbe = r ?? { available: false }
  } catch {
    cachedProbe = { available: false }
  }
  return cachedProbe
}

/** 工厂：Windows 客户端且 mpv 可用时用 mpv 内核，否则 HTML5 */
export async function createPlayerEngine(input: {
  url: string; filePath?: string; prefer?: EnginePreference
}): Promise<PlayerEngine> {
  const prefer = input.prefer === 'html5' ? 'html5' : 'auto'
  if (isNative && canUseMpv({
    url: input.url, filePath: input.filePath, isNative, prefer, mpvAvailable: true,
  })) {
    const probe = await probeMpv()
    if (probe.available) {
      try { return new MpvEngine(probe) } catch { /* 回退 HTML5 */ }
    }
  }
  return new Html5Engine()
}

export class MpvEngine implements PlayerEngine {
  readonly kind = 'mpv' as const
  readonly capabilities: EngineCapabilities = {
    embeddedTracks: true,
    pip: false,
    screenshot: true,
    nativeFullscreen: true,
    aspects: true,
    localSubtitleFiles: true,
    needsVideoElement: false,
  }

  readonly probe: MpvProbeResult
  private mapper = new MpvEventMapper()
  private listeners = new Set<EngineListener>()
  private unlisten: UnlistenFn | null = null
  private listening: Promise<void>
  private disposed = false
  private lastSubtitleId = 0
  private subtitleDelay = 0
  private aspect: AspectMode = '默认'
  private nativeFs = false

  constructor(probe: MpvProbeResult) {
    this.probe = probe
    this.listening = this.bindEvents()
  }

  private async bindEvents(): Promise<void> {
    try {
      const off = await listen<unknown>('mpv://event', (event) => this.onPayload(event.payload))
      if (this.disposed) { off(); return }
      this.unlisten = off
    } catch { /* 事件通道不可用时仍可发命令，但拿不到状态 */ }
  }

  private onPayload(payload: unknown): void {
    if (this.disposed) return
    for (const ev of this.mapper.map(payload)) this.emit(ev)
  }

  private emit(ev: EngineEvent): void {
    for (const fn of Array.from(this.listeners)) {
      try { fn(ev) } catch { /* 监听器异常不影响播放 */ }
    }
  }

  private cmd(args: unknown[]): void {
    void nativeInvoke('mpv_command', { args }).catch(() => { /* 命令失败由事件错误提示 */ })
  }

  private setProp(name: string, value: unknown): void {
    this.cmd(['set_property', name, value])
  }

  private async invokeOpen(req: EngineLoadRequest): Promise<void> {
    const headers = req.headers
      ? Object.entries(req.headers).map(([k, v]) => `${k}: ${v}`)
      : []
    await nativeInvoke('mpv_open', {
      opts: {
        url: req.filePath || req.url,
        title: req.title || '',
        startSec: (req.startMs || 0) / 1000,
        rate: req.rate ?? 1,
        volume: (req.volume ?? 1) * 100,
        headers,
      },
    })
  }

  async load(req: EngineLoadRequest): Promise<void> {
    await this.listening
    this.mapper.reset()
    this.subtitleDelay = 0
    this.lastSubtitleId = 0
    try {
      await this.invokeOpen(req)
    } catch (e) {
      const msg = String(e).replace(/^Error:\s*/, '').trim()
      this.emit({ type: 'error', message: msg || 'mpv 启动失败' })
      throw new Error(msg || 'mpv 启动失败')
    }
    this.applyAspect(this.aspect)
    this.setProp('pause', false)
  }

  play(): void { this.setProp('pause', false) }
  pause(): void { this.setProp('pause', true) }

  seek(ms: number): void {
    const sec = Math.max(0, ms / 1000)
    this.cmd(['seek', sec, 'absolute'])
  }

  seekBy(deltaMs: number): void {
    this.cmd(['seek', deltaMs / 1000, 'relative'])
  }

  setVolume(v: number): void {
    this.setProp('volume', Math.max(0, Math.min(1, v)) * 100)
  }

  setMuted(m: boolean): void { this.setProp('mute', m) }
  setRate(rate: number): void { this.setProp('speed', rate) }

  setAspect(aspect: AspectMode): void {
    this.aspect = aspect
    this.applyAspect(aspect)
  }

  private applyAspect(aspect: AspectMode): void {
    switch (aspect) {
      case '拉伸':
        this.setProp('keepaspect', true)
        this.setProp('panscan', 0)
        this.setProp('video-aspect-override', 0)
        break
      case '填充':
        this.setProp('video-aspect-override', -1)
        this.setProp('keepaspect', true)
        this.setProp('panscan', 1)
        break
      case '16:9':
        this.setProp('keepaspect', true)
        this.setProp('panscan', 0)
        this.setProp('video-aspect-override', '16:9')
        break
      case '4:3':
        this.setProp('keepaspect', true)
        this.setProp('panscan', 0)
        this.setProp('video-aspect-override', '4:3')
        break
      default:
        this.setProp('keepaspect', true)
        this.setProp('panscan', 0)
        this.setProp('video-aspect-override', -1)
    }
  }

  setBrightness(bright: number): void {
    this.setProp('brightness', Math.max(-100, Math.min(100, (bright - 1) * 100)))
  }

  async setNativeFullscreen(fs: boolean): Promise<void> {
    await nativeInvoke('set_native_fullscreen', { fullscreen: fs })
    this.nativeFs = fs
  }

  selectAudio(id: number): void { this.setProp('aid', id) }

  selectSubtitle(id: number): void {
    if (id > 0) this.lastSubtitleId = id
    this.setProp('sid', id === 0 ? 'no' : id)
  }

  setSubtitleEnabled(enabled: boolean): void {
    this.setProp('sid', enabled ? (this.lastSubtitleId > 0 ? this.lastSubtitleId : 'auto') : 'no')
  }

  shiftSubtitle(deltaSec: number): void {
    this.subtitleDelay = Math.round((this.subtitleDelay + deltaSec) * 100) / 100
    this.setProp('sub-delay', this.subtitleDelay)
  }

  async addSubtitleText(text: string, label: string): Promise<void> {
    await nativeInvoke('mpv_add_subtitle', { text, label })
  }

  addSubtitleUrl(_url: string, _label: string): void { /* mpv 使用 addSubtitleText */ }

  async screenshot(): Promise<string> {
    return await nativeInvoke<string>('mpv_screenshot')
  }

  currentTime(): number { return this.mapper.positionMs }
  currentDuration(): number { return this.mapper.durationMs }

  subscribe(listener: EngineListener): () => void {
    this.listeners.add(listener)
    return () => { this.listeners.delete(listener) }
  }

  dispose(): void {
    if (this.disposed) return
    this.disposed = true
    this.listeners.clear()
    void nativeInvoke('mpv_close').catch(() => { /* 忽略 */ })
    if (this.nativeFs) {
      this.nativeFs = false
      void nativeInvoke('set_native_fullscreen', { fullscreen: false }).catch(() => { /* 忽略 */ })
    }
    const off = this.unlisten
    this.unlisten = null
    if (off) off()
    else void this.listening.then(() => { /* bindEvents 中检测 disposed 会自动解绑 */ })
  }
}

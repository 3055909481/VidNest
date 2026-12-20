import { useEffect, useMemo, useRef, useState } from 'react'
import { api, absUrl, withMediaToken, type ChaptersResponse, type PlaybackState, type SkipRange, type SubtitleEntry } from './api'
import type { MediaItem } from './types'

interface Props {
  item: MediaItem
  onNext?: (next: MediaItem) => void
  onClose: () => void
}

const DEVICE_ID = 'web-' + (sessionStorage.getItem('vidnest-device') || (() => {
  const id = Math.random().toString(36).slice(2)
  sessionStorage.setItem('vidnest-device', id)
  return id
})())

function fmt(ms: number) {
  const s = Math.floor(ms / 1000)
  const m = Math.floor(s / 60)
  return `${m}:${String(s % 60).padStart(2, '0')}`
}

export default function Player({ item, onNext, onClose }: Props) {
  const videoRef = useRef<HTMLVideoElement>(null)
  const [state, setState] = useState<PlaybackState | null>(null)
  const [usingHLS, setUsingHLS] = useState(false)
  const [error, setError] = useState('')
  const [subtitles, setSubtitles] = useState<SubtitleEntry[]>([])
  const [subIndex, setSubIndex] = useState(-1)
  const [chapters, setChapters] = useState<ChaptersResponse | null>(null)
  const [skipAt, setSkipAt] = useState<SkipRange | null>(null)
  const [nextItem, setNextItem] = useState<MediaItem | null>(null)
  const [countdown, setCountdown] = useState<number | null>(null)
  const [hdrToSdr, setHdrToSdr] = useState(false)
  const [audioIndex, setAudioIndex] = useState(-1)
  const [audioTracks, setAudioTracks] = useState<number[]>([])

  const saveTimer = useRef<number | null>(null)
  const versionRef = useRef<number>(0)
  const resumeRef = useRef<number>(0)
  const hlsRef = useRef<import('hls.js').default | null>(null)

  const selectedSub = subIndex >= 0 ? subtitles[subIndex] : null

  // 初始化：读进度、字幕、章节、音轨信息
  useEffect(() => {
    let disposed = false
    ;(async () => {
      try {
        const saved = await api.state(item.id)
        if (disposed) return
        setState(saved)
        versionRef.current = saved.version || 0
        resumeRef.current = saved.position_ms || 0
      } catch { /* 忽略 */ }

      try {
        const subs = await api.subtitles(item.id)
        if (!disposed) setSubtitles(subs.items)
      } catch { /* 忽略 */ }

      try {
        const ch = await api.chapters(item.id)
        if (!disposed) setChapters(ch)
      } catch { /* 忽略 */ }

      try {
        const probe = await api.probe(item.id)
        if (!disposed) {
          const audio = probe.streams.filter((s) => s.codec_type === 'audio').length
          setAudioTracks(Array.from({ length: audio }, (_, i) => i))
          // HDR 片源转码时默认开启色调映射，避免直接转 libx264 发灰
          if (probe.hdr) setHdrToSdr(true)
        }
      } catch { /* 忽略 */ }
    })()
    return () => { disposed = true }
  }, [item.id])

  // 播放主流程
  useEffect(() => {
    let disposed = false
    const video = videoRef.current
    if (!video) return
    setError('')
    setUsingHLS(false)
    setSkipAt(null)
    setNextItem(null)
    setCountdown(null)

    const directUrl = withMediaToken(`/api/stream/${item.id}/direct`)

    const startHLS = async () => {
      try {
        await api.transcode(item.id, {
          audio_index: audioIndex,
          hdr_to_sdr: hdrToSdr,
        })
        // 轮询转码状态
        for (let i = 0; i < 600 && !disposed; i++) {
          const task = await api.transcodeStatus(item.id)
          if (task.status === 'done') break
          if (task.status === 'failed') {
            setError(`转码失败：${task.error ?? ''}`)
            return
          }
          await new Promise((r) => setTimeout(r, 1000))
        }
        if (disposed) return
        const { default: Hls } = await import('hls.js')
        if (disposed) return
        const url = absUrl(`/data/transcode/${item.id}/index.m3u8`)
        if (Hls.isSupported()) {
          setUsingHLS(true)
          hlsRef.current?.destroy()
          const hls = new Hls({ enableWorker: true })
          hlsRef.current = hls
          hls.loadSource(url)
          hls.attachMedia(video)
          hls.on(Hls.Events.ERROR, (_e, data) => {
            if (data.fatal) setError(`HLS 播放失败：${data.type}`)
          })
          video.play().catch(() => {})
        } else if (video.canPlayType('application/vnd.apple.mpegurl')) {
          video.src = url
          setUsingHLS(true)
          video.play().catch(() => {})
        } else {
          setError('浏览器不支持 HLS 播放')
        }
      } catch (e) {
        if (!disposed) setError(`转码失败：${String(e)}`)
      }
    }

    const onDirectError = () => {
      if (disposed) return
      startHLS()
    }
    video.addEventListener('error', onDirectError, { once: true })
    video.src = directUrl
    video.load()

    const onLoaded = () => {
      if (resumeRef.current > 0 && resumeRef.current < (video.duration || 0) * 1000 * 0.95) {
        video.currentTime = resumeRef.current / 1000
      }
      video.play().catch(() => {})
    }
    video.addEventListener('loadedmetadata', onLoaded, { once: true })

    return () => {
      disposed = true
      video.removeEventListener('error', onDirectError)
      video.removeEventListener('loadedmetadata', onLoaded)
      hlsRef.current?.destroy()
      hlsRef.current = null
    }
    // 切换字幕/音轨/HDR 时通过 key 或重新触发播放；此处仅依赖 item 与转码选项
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [item.id, audioIndex, hdrToSdr])

  const saveProgress = async (force = false) => {
    const video = videoRef.current
    if (!video || !Number.isFinite(video.duration)) return
    try {
      const next = await api.saveState(item.id, {
        position_ms: Math.floor(video.currentTime * 1000),
        duration_ms: Math.floor(video.duration * 1000),
        version: versionRef.current,
        device_id: DEVICE_ID,
      })
      versionRef.current = next.version || versionRef.current
      setState(next)
    } catch {
      if (!force) {
        try {
          const cur = await api.state(item.id)
          versionRef.current = cur.version || 0
          await saveProgress(true)
        } catch { /* 放弃 */ }
      }
    }
  }

  const onTimeUpdate = () => {
    const video = videoRef.current
    if (video && chapters?.skip_ranges?.length) {
      const t = video.currentTime
      const hit = chapters.skip_ranges.find((r) => t >= r.start && t < r.end)
      setSkipAt(hit ?? null)
    } else {
      setSkipAt(null)
    }
    if (saveTimer.current !== null) return
    saveTimer.current = window.setTimeout(() => {
      saveTimer.current = null
      saveProgress()
    }, 5000)
  }

  const onEnded = async () => {
    saveProgress()
    try {
      const next = await api.nextEpisode(item.id)
      if (next?.id) {
        setNextItem(next)
        setCountdown(5)
      }
    } catch { /* 没有下一集 */ }
  }

  // 下一集倒计时
  useEffect(() => {
    if (countdown === null || !nextItem) return
    if (countdown <= 0) {
      onNext?.(nextItem)
      setCountdown(null)
      return
    }
    const t = window.setTimeout(() => setCountdown((c) => (c === null ? null : c - 1)), 1000)
    return () => clearTimeout(t)
  }, [countdown, nextItem, onNext])

  useEffect(() => () => {
    if (saveTimer.current !== null) clearTimeout(saveTimer.current)
  }, [])

  const skipNow = () => {
    const video = videoRef.current
    if (video && skipAt) {
      video.currentTime = skipAt.end
      setSkipAt(null)
    }
  }

  const trackSrc = useMemo(() => (selectedSub ? withMediaToken(selectedSub.url) : undefined), [selectedSub])

  // 切换字幕后确保浏览器显示对应 textTrack
  useEffect(() => {
    const video = videoRef.current
    if (!video) return
    const tracks = video.textTracks
    for (let i = 0; i < tracks.length; i++) {
      tracks[i].mode = trackSrc ? 'showing' : 'disabled'
    }
  }, [trackSrc])

  const subLabel = (s: SubtitleEntry) =>
    s.source === 'sidecar'
      ? s.name ?? '外挂字幕'
      : `${s.language || '内封'}${s.title ? ' · ' + s.title : ''} #${s.index}`

  return (
    <div className="player-overlay">
      <div className="player-header">
        <span>{item.title} {item.year ? `(${item.year})` : ''} {usingHLS ? '· HLS' : '· 直连'}</span>
        <button onClick={onClose}>关闭</button>
      </div>
      <div className="player-stage">
        <video
          ref={videoRef}
          controls
          playsInline
          crossOrigin="anonymous"
          className="player-video"
          onTimeUpdate={onTimeUpdate}
          onPause={() => saveProgress()}
          onEnded={onEnded}
        >
          {trackSrc && (
            <track
              key={trackSrc}
              kind="subtitles"
              src={trackSrc}
              label={selectedSub ? subLabel(selectedSub) : ''}
              default
            />
          )}
        </video>
        {skipAt && (
          <button className="skip-btn" onClick={skipNow}>
            跳过{skipAt.kind === 'intro' ? '片头' : '片尾'} +{Math.ceil(skipAt.end - skipAt.start)}s
          </button>
        )}
      </div>
      <div className="player-footer">
        <span>{state ? `${fmt(state.position_ms)} / ${fmt(state.duration_ms)}` : '加载进度中…'}</span>
        <label className="player-select">
          字幕
          <select value={subIndex} onChange={(e) => setSubIndex(Number(e.target.value))}>
            <option value={-1}>关闭</option>
            {subtitles.map((s, i) => (
              <option key={`${s.source}-${s.name ?? s.index}`} value={i}>{subLabel(s)}</option>
            ))}
          </select>
        </label>
        {audioTracks.length > 1 && (
          <label className="player-select">
            音轨
            <select value={audioIndex} onChange={(e) => setAudioIndex(Number(e.target.value))}>
              <option value={-1}>默认</option>
              {audioTracks.map((a) => <option key={a} value={a}>音轨 {a + 1}</option>)}
            </select>
          </label>
        )}
        <label className="player-select">
          <input type="checkbox" checked={hdrToSdr} onChange={(e) => setHdrToSdr(e.target.checked)} />
          HDR→SDR
        </label>
        <button onClick={() => saveProgress()}>保存进度</button>
        <button onClick={() => {
          const v = videoRef.current
          if (v) window.open(api.screenshotUrl(item.id, Math.floor(v.currentTime)), '_blank')
        }}>截图</button>
        {countdown !== null && nextItem && (
          <button onClick={() => { onNext?.(nextItem); setCountdown(null) }}>
            {countdown}s 后播放下一集：{nextItem.title}
          </button>
        )}
        {error && <span className="player-error">{error}</span>}
      </div>
    </div>
  )
}

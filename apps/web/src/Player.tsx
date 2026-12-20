import { useEffect, useRef, useState } from 'react'
import { api, type PlaybackState } from './api'
import type { MediaItem } from './types'

interface Props {
  item: MediaItem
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

export default function Player({ item, onClose }: Props) {
  const videoRef = useRef<HTMLVideoElement>(null)
  const [state, setState] = useState<PlaybackState | null>(null)
  const [usingHLS, setUsingHLS] = useState(false)
  const [error, setError] = useState('')
  const saveTimer = useRef<number | null>(null)
  const versionRef = useRef<number>(0)
  const resumeRef = useRef<number>(0)

  useEffect(() => {
    let disposed = false
    let hls: import('hls.js').default | null = null

    ;(async () => {
      try {
        // 读取已保存进度
        const saved = await api.state(item.id)
        if (disposed) return
        setState(saved)
        versionRef.current = saved.version || 0
        resumeRef.current = saved.position_ms || 0
      } catch {
        // state 接口失败不影响播放
      }

      const video = videoRef.current
      if (!video || disposed) return

      const directUrl = `/api/stream/${item.id}/direct`

      // 优先直连；监听 error 时回退 HLS
      const onDirectError = async () => {
        if (disposed) return
        try {
          const probe = await api.probe(item.id)
          if (disposed) return
          if (probe.directplay) return // 直连失败且可直连，不重复
        } catch { /* ignore */ }
        const { default: Hls } = await import('hls.js')
        if (disposed) return
        if (Hls.isSupported()) {
          // 转码任务需先由 /api/stream/:id/transcode 触发（P2 接入播放器自动触发）
          setUsingHLS(true)
          hls = new Hls({ enableWorker: true })
          hls.loadSource(`/data/transcode/${item.id}/index.m3u8`)
          hls.attachMedia(video)
          hls.on(Hls.Events.ERROR, (_e, data) => {
            if (data.fatal) setError(`HLS 播放失败：${data.type}`)
          })
        } else if (video.canPlayType('application/vnd.apple.mpegurl')) {
          video.src = `/data/transcode/${item.id}/index.m3u8`
          setUsingHLS(true)
        }
      }
      video.addEventListener('error', onDirectError, { once: true })

      video.src = directUrl
      video.load()

      const onLoaded = () => {
        if (resumeRef.current > 0 && resumeRef.current < (video.duration || 0) * 1000 * 0.95) {
          video.currentTime = resumeRef.current / 1000
        }
        video.play().catch(() => { /* 自动播放被浏览器阻止，用户手动点 */ })
      }
      video.addEventListener('loadedmetadata', onLoaded, { once: true })

      return () => {
        video.removeEventListener('error', onDirectError)
        video.removeEventListener('loadedmetadata', onLoaded)
        hls?.destroy()
      }
    })()

    return () => { disposed = true }
  }, [item.id])

  const saveProgress = async (force = false) => {
    const video = videoRef.current
    if (!video || !Number.isFinite(video.duration)) return
    const position = Math.floor(video.currentTime * 1000)
    const duration = Math.floor(video.duration * 1000)
    try {
      const next = await api.saveState(item.id, {
        position_ms: position,
        duration_ms: duration,
        version: versionRef.current,
        device_id: DEVICE_ID,
      })
      versionRef.current = next.version || versionRef.current
      setState(next)
    } catch (e) {
      // 409 冲突时以服务端版本为准重试一次
      if (!force) {
        try {
          const cur = await api.state(item.id)
          versionRef.current = cur.version || 0
          await saveProgress(true)
        } catch { /* 放弃本次上报 */ }
      }
    }
  }

  const onTimeUpdate = () => {
    if (saveTimer.current !== null) return
    saveTimer.current = window.setTimeout(() => {
      saveTimer.current = null
      saveProgress()
    }, 5000)
  }

  useEffect(() => () => {
    if (saveTimer.current !== null) clearTimeout(saveTimer.current)
  }, [])

  return (
    <div className="player-overlay">
      <div className="player-header">
        <span>{item.title} {item.year ? `(${item.year})` : ''} {usingHLS ? '· HLS' : '· 直连'}</span>
        <button onClick={onClose}>关闭</button>
      </div>
      <video
        ref={videoRef}
        controls
        playsInline
        className="player-video"
        onTimeUpdate={onTimeUpdate}
        onPause={() => saveProgress()}
      />
      <div className="player-footer">
        <span>{state ? `${fmt(state.position_ms)} / ${fmt(state.duration_ms)}` : '加载进度中…'}</span>
        <button onClick={() => saveProgress()}>保存进度</button>
        {error && <span className="player-error">{error}</span>}
      </div>
    </div>
  )
}

// 统一海报图容错组件：Primary 海报 → 宽屏背景 → 干净渐变占位（绝不展示浏览器破图图标与 alt 文本）
import { useEffect, useMemo, useState } from 'react'
import type { LibraryItem } from './config'
import { upgradePosterUrl, upgradeCardBackdropUrl, upgradeLandscapePosterUrl } from './imageUrl'

function posterCandidates(it: LibraryItem, landscape: boolean): string[] {
  const list = landscape
    ? [upgradeLandscapePosterUrl(it.backdrop || it.poster), upgradePosterUrl(it.poster || '')]
    : [upgradePosterUrl(it.poster || it.backdrop), upgradeLandscapePosterUrl(it.backdrop), upgradePosterUrl(it.poster)]
  return [...new Set(list.filter(Boolean))]
}

export function PosterImg({ it, src, eager = false, landscape }: { it: LibraryItem; src?: string; eager?: boolean; landscape?: boolean }) {
  const isLand = landscape ?? (typeof document !== 'undefined' && document.documentElement.dataset.posterStyle === 'landscape')
  const key = `${it.id}|${isLand ? 'L' : 'P'}|${src || ''}|${it.poster || ''}|${it.backdrop || ''}`
  const srcs = useMemo(() => {
    if (src !== undefined) return [...new Set([src, (it.backdrop || '').trim()].filter(Boolean))]
    return posterCandidates(it, isLand)
  }, [key]) // eslint-disable-line react-hooks/exhaustive-deps
  const [idx, setIdx] = useState(0)
  useEffect(() => { setIdx(0) }, [srcs])
  if (!srcs.length || idx >= srcs.length) {
    return <div className="poster-fallback" role="img" aria-label={it.title}>{it.title.slice(0, 2)}</div>
  }
  return (
    <img
      src={srcs[idx]}
      alt=""
      loading={eager ? 'eager' : 'lazy'}
      decoding="async"
      onError={() => setIdx((i) => i + 1)}
    />
  )
}

/** 分类磁贴 / 继续观看横图：使用中等尺寸背景图（避免 4K 原图解码后占数十 MB 内存），失败回退海报或干净底色 */
export function cardBackdropOf(it: LibraryItem): string {
  return upgradeCardBackdropUrl(it.backdrop || it.poster)
}

export function CardCoverImg({ it, className }: { it: LibraryItem; className?: string }) {
  const key = `${it.id}|${it.poster || ''}|${it.backdrop || ''}`
  const srcs = useMemo(() => {
    const list = [cardBackdropOf(it), upgradePosterUrl(it.poster || '')].filter(Boolean)
    return [...new Set(list)]
  }, [key]) // eslint-disable-line react-hooks/exhaustive-deps
  const [idx, setIdx] = useState(0)
  useEffect(() => { setIdx(0) }, [srcs])
  if (!srcs.length || idx >= srcs.length) return null
  return (
    <img
      src={srcs[idx]}
      className={className}
      alt=""
      loading="lazy"
      decoding="async"
      onError={() => setIdx((i) => i + 1)}
    />
  )
}

/**
 * 媒体库磁贴动态封面（适配普通非 Cuvee 的 Emby 服务器）：
 * 静置时显示首张剧照；鼠标悬停 / 键盘聚焦时在库内多部影片横图间平滑淡入淡出 + 轻推拉（Ken Burns），
 * 呈现动图预览效果；移开后立刻复位至首图且零后台计时器开销。
 */
export function AnimatedCategoryCover({ items, active }: { items: LibraryItem[]; active: boolean }) {
  const frames = useMemo(() => {
    const seen = new Set<string>()
    const out: string[] = []
    for (const it of items) {
      const u = cardBackdropOf(it)
      if (!u || seen.has(u)) continue
      seen.add(u)
      out.push(u)
      if (out.length >= 6) break
    }
    return out
  }, [items])

  const [frameIdx, setFrameIdx] = useState(0)
  const [failed, setFailed] = useState<Set<string>>(() => new Set())

  const validFrames = useMemo(
    () => (failed.size ? frames.filter((u) => !failed.has(u)) : frames),
    [frames, failed],
  )

  useEffect(() => {
    if (!active || validFrames.length < 2) {
      setFrameIdx(0)
      return
    }
    // 悬停后 420ms 切到下一帧让动图反馈立刻可见，随后每 1500ms 轮播
    let intervalId: number | undefined
    const startId = window.setTimeout(() => {
      setFrameIdx((i) => (i + 1) % validFrames.length)
      intervalId = window.setInterval(() => {
        setFrameIdx((i) => (i + 1) % validFrames.length)
      }, 1500)
    }, 420)
    return () => {
      window.clearTimeout(startId)
      if (intervalId !== undefined) window.clearInterval(intervalId)
    }
  }, [active, validFrames.length])

  // 悬停时提前预加载下一帧，避免切换闪烁
  useEffect(() => {
    if (!active || validFrames.length < 2) return
    const nextUrl = validFrames[(frameIdx + 1) % validFrames.length]
    if (!nextUrl) return
    const pre = new Image()
    pre.decoding = 'async'
    pre.src = nextUrl
  }, [active, frameIdx, validFrames])

  if (!validFrames.length) return null
  const safeIdx = frameIdx % validFrames.length
  const visible = active && validFrames.length > 1 ? validFrames : [validFrames[0]]

  return (
    <>
      {visible.map((url, i) => {
        const isCurrent = active ? i === safeIdx : i === 0
        return (
          <img
            key={url}
            src={url}
            className={`vh-cat-layer${isCurrent ? ' is-active' : ''}${active && isCurrent ? ' is-motion' : ''}`}
            alt=""
            loading={i === 0 ? 'lazy' : 'eager'}
            decoding="async"
            onError={() => setFailed((prev) => {
              if (prev.has(url)) return prev
              const next = new Set(prev)
              next.add(url)
              return next
            })}
          />
        )
      })}
      {active && validFrames.length > 1 && (
        <span className="vh-cat-dots" aria-hidden="true">
          {validFrames.map((u, i) => (
            <i key={u} className={i === safeIdx ? 'is-on' : undefined} />
          ))}
        </span>
      )}
    </>
  )
}

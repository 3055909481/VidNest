// 统一海报图容错组件：Primary 海报 → 宽屏背景 → 干净渐变占位（绝不展示浏览器破图图标与 alt 文本）
import { useEffect, useMemo, useState } from 'react'
import type { LibraryItem } from './config'
import { upgradePosterUrl, upgradeCardBackdropUrl } from './imageUrl'

function posterCandidates(it: LibraryItem): string[] {
  const list = [upgradePosterUrl(it.poster || it.backdrop), (it.backdrop || '').trim(), upgradePosterUrl(it.poster)]
  return [...new Set(list.filter(Boolean))]
}

export function PosterImg({ it, src, eager = false }: { it: LibraryItem; src?: string; eager?: boolean }) {
  const key = `${it.id}|${src || ''}|${it.poster || ''}|${it.backdrop || ''}`
  const srcs = useMemo(() => {
    if (src !== undefined) return [...new Set([src, (it.backdrop || '').trim()].filter(Boolean))]
    return posterCandidates(it)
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

// 离线下载队列：浏览器/Windows 客户端用 fetch 流式读取并触发保存。
// 纯函数部分（命名/进度/调度/持久化校验）可单测；运行时管理器供下载面板与播放器共用。
export type DownloadStatus = 'queued' | 'downloading' | 'done' | 'error' | 'canceled'

export interface DownloadTask {
  id: string
  itemId: string
  title: string
  url: string
  poster?: string
  total: number
  received: number
  status: DownloadStatus
  error?: string
  addedAt: number
  finishedAt?: number
  fileName: string
}

export const DOWNLOAD_KEY = 'vidnest-downloads'
export const MAX_CONCURRENT = 2

const VIDEO_EXT_RE = /\.(mp4|mkv|webm|mov|m4v|avi|ts|flv|wmv)$/i

/** 生成安全的保存文件名（去掉 Windows 非法字符，必要时补 .mp4） */
export function sanitizeFilename(name: string, ext = '.mp4'): string {
  let base = String(name || '').replace(/[\\/:*?"<>|\u0000-\u001f]/g, ' ').replace(/\s+/g, ' ').trim()
  base = base.replace(/^[. ]+|[. ]+$/g, '')
  if (base.length > 120) base = base.slice(0, 120).trim()
  if (!base) base = 'video'
  if (!VIDEO_EXT_RE.test(base) && !/\.[a-z0-9]{2,4}$/i.test(base)) base += ext
  return base
}

export function formatBytes(n: number): string {
  const v = Number(n) || 0
  if (v < 1024) return `${v} B`
  if (v < 1024 * 1024) return `${(v / 1024).toFixed(1)} KB`
  if (v < 1024 * 1024 * 1024) return `${(v / 1024 / 1024).toFixed(1)} MB`
  return `${(v / 1024 / 1024 / 1024).toFixed(2)} GB`
}

/** 0..100；未知总大小时返回 null */
export function progressOf(t: Pick<DownloadTask, 'received' | 'total'>): number | null {
  if (!t.total || t.total <= 0) return null
  return Math.min(100, Math.max(0, Math.round((t.received / t.total) * 100)))
}

/** 从队列中挑出当前还能启动的任务数（不超过并发上限） */
export function slotsAvailable(tasks: Pick<DownloadTask, 'status'>[], max = MAX_CONCURRENT): number {
  const active = tasks.filter((t) => t.status === 'downloading').length
  return Math.max(0, max - active)
}

export function downloadsSummary(tasks: Pick<DownloadTask, 'status'>[]): {
  active: number; queued: number; done: number; failed: number
} {
  return {
    active: tasks.filter((t) => t.status === 'downloading').length,
    queued: tasks.filter((t) => t.status === 'queued').length,
    done: tasks.filter((t) => t.status === 'done').length,
    failed: tasks.filter((t) => t.status === 'error').length,
  }
}

/** 读取本地下载记录：校验字段；刷新后残留的 downloading / queued 视为已中断 */
export function parseStoredDownloads(raw: string | null): DownloadTask[] {
  if (!raw) return []
  try {
    const arr = JSON.parse(raw) as unknown
    if (!Array.isArray(arr)) return []
    const out: DownloadTask[] = []
    for (const x of arr) {
      if (!x || typeof x !== 'object') continue
      const o = x as Record<string, unknown>
      const id = String(o.id || '')
      const title = String(o.title || '')
      if (!id || !title) continue
      const status = String(o.status || 'error') as DownloadStatus
      const interrupted = status === 'downloading' || status === 'queued'
      out.push({
        id,
        itemId: String(o.itemId || ''),
        title,
        url: '', // 流地址可能含 api_key，不落盘；刷新后需重新下载
        poster: typeof o.poster === 'string' ? o.poster : undefined,
        total: Number(o.total) || 0,
        received: Number(o.received) || 0,
        status: interrupted ? 'error' : status,
        error: interrupted ? '上次下载被中断，请重新下载' : (typeof o.error === 'string' ? o.error : undefined),
        addedAt: Number(o.addedAt) || Date.now(),
        finishedAt: Number(o.finishedAt) || undefined,
        fileName: sanitizeFilename(String(o.fileName || title)),
      })
    }
    return out
  } catch { return [] }
}

/** 持久化前去掉流地址（可能含 api_key），只保留元数据 */
export function serializeDownloads(tasks: DownloadTask[]): string {
  return JSON.stringify(tasks.map((t) => ({ ...t, url: '' })))
}

// ---------- 运行时管理器 ----------

type Listener = (tasks: DownloadTask[]) => void
const listeners = new Set<Listener>()
const controllers = new Map<string, AbortController>()
let tasks: DownloadTask[] = []
let loaded = false

function storage(): Storage | null {
  try { return typeof localStorage !== 'undefined' ? localStorage : null } catch { return null }
}

function ensureLoaded() {
  if (loaded) return
  loaded = true
  tasks = parseStoredDownloads(storage()?.getItem(DOWNLOAD_KEY) ?? null)
}

function save() {
  try { storage()?.setItem(DOWNLOAD_KEY, serializeDownloads(tasks)) } catch { /* 配额满忽略 */ }
}

function emit() { save(); const snap = tasks.map((t) => ({ ...t })); listeners.forEach((fn) => fn(snap)) }

function browserSave(blob: Blob, fileName: string) {
  if (typeof document === 'undefined') return
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url; a.download = fileName; a.style.display = 'none'
  document.body.appendChild(a); a.click(); a.remove()
  setTimeout(() => URL.revokeObjectURL(url), 60_000)
}

async function startTask(id: string) {
  ensureLoaded()
  const t = tasks.find((x) => x.id === id)
  if (!t || t.status === 'downloading' || t.status === 'done') return
  if (!t.url) { t.status = 'error'; t.error = '缺少下载地址，请重新添加'; emit(); return }
  t.status = 'downloading'; t.error = undefined; t.received = 0; emit()
  const ctrl = new AbortController(); controllers.set(id, ctrl)
  try {
    const res = await fetch(t.url, { signal: ctrl.signal })
    if (!res.ok) throw new Error(`下载失败：HTTP ${res.status}`)
    const len = Number(res.headers.get('content-length'))
    if (Number.isFinite(len) && len > 0) t.total = len
    const chunks: BlobPart[] = []
    const reader = res.body?.getReader()
    if (reader) {
      let last = 0
      for (;;) {
        const { done, value } = await reader.read()
        if (done) break
        if (!value) continue
        chunks.push(value as BlobPart)
        t.received += value.byteLength
        const now = Date.now()
        if (now - last > 250) { last = now; emit() }
      }
    } else {
      const buf = await res.arrayBuffer()
      chunks.push(buf); t.received = buf.byteLength
    }
    const blob = new Blob(chunks, { type: res.headers.get('content-type') || 'application/octet-stream' })
    if (!t.total) t.total = blob.size
    t.received = blob.size
    browserSave(blob, t.fileName)
    t.status = 'done'; t.finishedAt = Date.now(); emit()
  } catch (e) {
    if (ctrl.signal.aborted) { t.status = 'canceled'; t.received = 0 }
    else { t.status = 'error'; t.error = String(e).replace(/^Error:\s*/, '') }
    emit()
  } finally {
    controllers.delete(id)
    pump()
  }
}

function pump() {
  ensureLoaded()
  let free = slotsAvailable(tasks, MAX_CONCURRENT)
  for (const t of tasks) {
    if (free <= 0) break
    if (t.status === 'queued') { free--; void startTask(t.id) }
  }
}

export function subscribeDownloads(fn: Listener): () => void {
  ensureLoaded()
  listeners.add(fn)
  fn(tasks.map((t) => ({ ...t })))
  return () => { listeners.delete(fn) }
}

export function getDownloads(): DownloadTask[] {
  ensureLoaded()
  return tasks.map((t) => ({ ...t }))
}

export function enqueueDownload(input: { itemId: string; title: string; url: string; poster?: string }): DownloadTask {
  ensureLoaded()
  const existing = tasks.find((t) => t.itemId === input.itemId && t.status !== 'done' && t.status !== 'canceled')
  if (existing && existing.url === input.url) return { ...existing }
  const task: DownloadTask = {
    id: `dl-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
    itemId: input.itemId,
    title: input.title || '未命名影片',
    url: input.url,
    poster: input.poster,
    total: 0, received: 0, status: 'queued',
    addedAt: Date.now(),
    fileName: sanitizeFilename(input.title || 'video'),
  }
  tasks = [task, ...tasks]
  emit()
  pump()
  return { ...task }
}

export function cancelDownload(id: string) {
  ensureLoaded()
  const ctrl = controllers.get(id)
  const t = tasks.find((x) => x.id === id)
  if (ctrl) ctrl.abort()
  else if (t && (t.status === 'queued' || t.status === 'error')) { t.status = 'canceled'; emit(); pump() }
}

export function retryDownload(id: string) {
  ensureLoaded()
  const t = tasks.find((x) => x.id === id)
  if (!t) return
  t.status = 'queued'; t.error = undefined; t.received = 0; emit()
  pump()
}

export function removeDownload(id: string) {
  ensureLoaded()
  const ctrl = controllers.get(id)
  if (ctrl) ctrl.abort()
  tasks = tasks.filter((x) => x.id !== id)
  emit()
}

export function clearFinishedDownloads() {
  ensureLoaded()
  tasks = tasks.filter((x) => x.status === 'downloading' || x.status === 'queued')
  emit()
}

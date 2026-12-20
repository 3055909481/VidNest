// 影视服务器协议识别、私有协议引导与限流冷却（纯函数，可单测）。

export type ServerProtocol =
  | 'emby' | 'jellyfin' | 'plex' | 'fnos' | 'ugnas' | 'zspace' | 'kinoflow' | 'custom' | 'unknown'

/** 私有协议族：可能通过兼容模式走 Emby/Jellyfin，也可能是独立协议 */
export const PRIVATE_KINDS: readonly string[] = ['fnos', 'ugnas', 'zspace', 'kinoflow']

export interface PublicServerInfo {
  protocol: ServerProtocol
  product: string
  version: string
  serverName: string
  /** 私有品牌通过 Emby/Jellyfin 兼容模式接入 */
  compat: boolean
}

/** 各类型的免鉴权探测路径（按优先级） */
export function probePaths(kind: string): string[] {
  if (kind === 'plex') return ['/identity']
  if (PRIVATE_KINDS.includes(kind)) return ['/System/Info/Public', '/emby/System/Info/Public', '/jellyfin/System/Info/Public']
  return ['/System/Info/Public']
}

/**
 * 解析探测响应：识别 Emby / Jellyfin / Plex，并标记私有品牌的兼容模式。
 * 无法识别时返回 null（调用方继续尝试下一个候选地址或给出私有协议引导）。
 */
export function detectProtocol(kind: string, body: string, status = 200): PublicServerInfo | null {
  if (status !== 200 || !body) return null
  const text = body.trim()
  if (!text) return null
  const compat = PRIVATE_KINDS.includes(kind)

  // Plex：XML <MediaContainer ... version="1.x">
  if (/<MediaContainer\b/i.test(text)) {
    const vm = /version="([^"]+)"/i.exec(text)
    const nm = /friendlyName="([^"]*)"/i.exec(text)
    return { protocol: 'plex', product: 'Plex Media Server', version: vm?.[1] || '', serverName: nm?.[1] || '', compat: false }
  }

  let data: Record<string, unknown> | null = null
  try {
    const parsed = JSON.parse(text) as unknown
    if (parsed && typeof parsed === 'object') data = parsed as Record<string, unknown>
  } catch { return null }
  if (!data) return null

  const productName = String(data.ProductName || data.productName || '')
  const serverName = String(data.ServerName || data.serverName || '')
  const version = String(data.Version || data.version || '')
  const hasIdentity = !!(serverName || version || data.Id || data.id)
  if (!hasIdentity && !productName) return null

  const isJellyfin = /jellyfin/i.test(productName) || /jellyfin/i.test(text) || kind === 'jellyfin'
  const protocol: ServerProtocol = isJellyfin ? 'jellyfin' : 'emby'
  const product = productName || (isJellyfin ? 'Jellyfin Server' : 'Emby Server')
  return { protocol, product, version, serverName, compat: compat && (protocol === 'emby' || protocol === 'jellyfin') }
}

export function protocolLabel(p: ServerProtocol | undefined): string {
  switch (p) {
    case 'emby': return 'Emby 协议'
    case 'jellyfin': return 'Jellyfin 协议'
    case 'plex': return 'Plex 协议'
    case 'fnos': return '飞牛私有协议'
    case 'ugnas': return '绿联私有协议'
    case 'zspace': return '极空间私有协议'
    case 'kinoflow': return 'KinoFlow 私有协议'
    case 'custom': return '自定义适配器'
    default: return '未识别协议'
  }
}

/** 探测失败时的私有协议引导（针对不同品牌给出具体操作路径） */
export function privateProtocolHint(kind: string): string {
  switch (kind) {
    case 'fnos':
      return '飞牛影视原生接口未公开：请在飞牛「影视」中启用 Jellyfin/Emby 兼容（或部署 Petrel 兼容层）后重试，或改用 WebDAV / SMB 挂载同一媒体目录。'
    case 'ugnas':
      return '绿联云影视：请到「影视中心 → 设置 → 媒体库管理 → 媒体服务器」打开开关（默认 HTTPS 9443，使用媒体库专用账号），确认地址端口后重试；若版本接口不兼容，请改用 WebDAV / SMB。'
    case 'zspace':
      return '极空间极影视为私有协议且未公开接口：请改用 SMB / WebDAV 挂载同一媒体目录，由客户端刮削生成海报墙；或在「自定义适配器」里配置接口映射。'
    case 'kinoflow':
      return 'KinoFlow 未返回 Emby/Jellyfin 标识：请确认已开启兼容接口，或在「自定义适配器」里配置接口映射，或改用 WebDAV / SMB。'
    default:
      return '该服务未返回 Emby / Jellyfin / Plex 标识，可能是私有协议：请改用 WebDAV / SMB / AList 挂载，或在「自定义适配器」里配置接口映射。'
  }
}

// ---------- 限流冷却（429 / 503） ----------

/** 解析 Retry-After（秒数或 HTTP 日期），返回冷却结束时间戳 */
export function parseRetryAfter(value: string | undefined | null, now = Date.now()): number {
  if (!value) return now + 10_000
  const v = String(value).trim()
  const sec = Number(v)
  if (Number.isFinite(sec) && sec >= 0) return now + Math.min(sec, 600) * 1000
  const t = Date.parse(v)
  if (Number.isFinite(t)) return Math.max(t, now + 1000)
  return now + 10_000
}

/** 剩余冷却秒数（向上取整，最小 0） */
export function cooldownRemaining(until: number, now = Date.now()): number {
  return Math.max(0, Math.ceil((until - now) / 1000))
}

export function rateLimitMessage(kind: string, seconds: number): string {
  const extra = kind === 'emby' || kind === 'jellyfin'
    ? '这通常是共享库对陌生客户端的风控，请降低刷新频率或稍后再试'
    : '请稍后再试'
  return `请求过于频繁（HTTP 429），已进入冷却，约 ${seconds} 秒后解除；${extra}`
}

/** 统一请求使用的协议族（自定义适配器优先，其次 Plex，其余按 Emby 族） */
export function protocolFamily(ms: { kind: string; adapter?: unknown }): 'custom' | 'plex' | 'emby' {
  if (ms.kind === 'custom' || ms.adapter) return 'custom'
  if (ms.kind === 'plex') return 'plex'
  return 'emby'
}

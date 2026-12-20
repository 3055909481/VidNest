// 对外直连请求统一使用 VidHub 客户端身份（浏览器禁止自定义 User-Agent，只能用 X-Application 与 Emby 授权头）
export const CLIENT_NAME = 'VidHub'
export const CLIENT_VERSION = '1.0.0'

export function identityHeaders(): Record<string, string> {
  return { 'X-Application': `${CLIENT_NAME}/${CLIENT_VERSION}` }
}

export const CLIENT_DEVICE_ID = 'VidHub-Web'

export function embyAuthorization(token?: string, deviceId = CLIENT_DEVICE_ID): string {
  // Jellyfin 10.9+ 要求 Authorization 带 Client/Device/DeviceId/Version，缺少 DeviceId 会被判为未授权
  const base = `MediaBrowser Client="${CLIENT_NAME}", Device="${CLIENT_NAME}", DeviceId="${deviceId}", Version="${CLIENT_VERSION}"`
  return token ? `${base}, Token="${token}"` : base
}

/** 携带令牌的完整 Emby/Jellyfin 授权头（同时兼容旧版只认 Token 的服务端） */
export function embyAuthHeader(token: string, deviceId = CLIENT_DEVICE_ID): string {
  return embyAuthorization(token, deviceId)
}

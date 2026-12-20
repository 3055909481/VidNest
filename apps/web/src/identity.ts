// 对外直连请求统一使用 VidHub 客户端身份（浏览器禁止自定义 User-Agent，只能用 X-Application 与 Emby 授权头）
export const CLIENT_NAME = 'VidHub'
export const CLIENT_VERSION = '1.0.0'

export function identityHeaders(): Record<string, string> {
  return { 'X-Application': `${CLIENT_NAME}/${CLIENT_VERSION}` }
}

export function embyAuthorization(token?: string): string {
  const base = `MediaBrowser Client="${CLIENT_NAME}", Device="${CLIENT_NAME}", Version="${CLIENT_VERSION}"`
  return token ? `${base}, Token="${token}"` : base
}

// Tauri（Windows 客户端）原生通道：浏览器沙箱做不到的本地目录 / SMB UNC 读取。
// 不引入 @tauri-apps/api 依赖，直接复用 Tauri 2 提供的 __TAURI_INTERNALS__.invoke。
interface TauriInternals {
  invoke: (cmd: string, args?: Record<string, unknown>) => Promise<unknown>
  convertFileSrc?: (path: string) => string
}

export interface NativeEntry { path: string; name: string; is_dir: boolean; size: number }

export const isNative = typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window

function internals(): TauriInternals | null {
  if (!isNative) return null
  return (window as unknown as { __TAURI_INTERNALS__: TauriInternals }).__TAURI_INTERNALS__
}

export async function nativeInvoke<T>(cmd: string, args: Record<string, unknown> = {}): Promise<T> {
  const t = internals()
  if (!t) throw new Error('该操作需要 Windows 客户端（Tauri 原生通道）')
  return (await t.invoke(cmd, args)) as T
}

/** 与 Tauri 2 convertFileSrc 等价：asset 协议 URL 可直接给 <video src> */
export function convertFileSrc(filePath: string): string {
  const t = internals()
  if (t?.convertFileSrc) return t.convertFileSrc(filePath)
  const enc = encodeURIComponent(filePath)
  return typeof navigator !== 'undefined' && /Windows/i.test(navigator.userAgent)
    ? `http://asset.localhost/${enc}`
    : `asset://localhost/${enc}`
}

// 影视服务器表单模型（纯函数）：草稿生成、登录方式、校验；与 UI 分离便于单测与后续复用
import type { MediaServer } from './config'
import { validateCustomAdapter } from './customAdapter.ts'
import { cleanServerName, parseServerAddress, serverSpecOf, type ServerKind, type ServerSpec } from './storageCatalog.ts'

export type ServerFormValues = Record<string, string>
export type ServerAuthChoice = 'password' | 'token'

/** 新建表单默认值：按服务器类型的认证方式决定登录区 */
export function initialServerForm(spec: ServerSpec): ServerFormValues {
  return {
    port: spec.defaultPort,
    scheme: spec.defaultScheme,
    auth: spec.authMode === 'token' ? 'token' : 'password',
    sync: 'true',
  }
}

/** 当前实际使用的登录方式（Plex 强制 token，飞牛/绿联/极空间强制密码） */
export function authChoiceOf(spec: ServerSpec, form: ServerFormValues): ServerAuthChoice {
  if (spec.authMode === 'token') return 'token'
  if (spec.authMode === 'password') return 'password'
  return form.auth === 'token' ? 'token' : 'password'
}

/** 编辑已有服务器时的表单回填 */
export function serverFormFrom(ms: MediaServer): ServerFormValues {
  const spec = serverSpecOf(ms.kind)
  const auth: ServerAuthChoice = spec.authMode === 'password'
    ? 'password'
    : spec.authMode === 'token'
      ? 'token'
      : (ms.token || (ms.auth_mode === 'token' && ms.token) ? 'token' : 'password')
  return {
    name: cleanServerName(ms.name),
    host: ms.host,
    port: String(ms.port),
    scheme: ms.scheme,
    path: ms.path || '',
    username: ms.username || '',
    password: ms.password || '',
    token: ms.token || '',
    sync: ms.sync_enabled === false ? 'false' : 'true',
    auth,
    adapter: ms.adapter ? JSON.stringify(ms.adapter, null, 2) : '',
  }
}

/** 表单 → 保存用的服务器草稿（登录方式之外的凭据自动置空，避免残留旧字段） */
export function serverFormDraft(kind: ServerKind, form: ServerFormValues): Omit<MediaServer, 'id' | 'addedAt'> {
  const spec = serverSpecOf(kind)
  const rawHost = (form.host || '').trim()
  const parsed = parseServerAddress(rawHost)
  const hasScheme = /^[a-z][a-z0-9+.-]*:\/\//i.test(rawHost)
  const hasPort = /:\d+(\/|$)/.test(rawHost.replace(/^[a-z][a-z0-9+.-]*:\/\//i, ''))
  const auth = authChoiceOf(spec, form)
  const token = auth === 'token' ? (form.token || '').trim() : ''
  const username = auth === 'password' ? (form.username || '').trim() : ''
  const password = auth === 'password' ? (form.password || '') : ''
  let adapter: MediaServer['adapter']
  if (kind === 'custom' && form.adapter) {
    try { adapter = JSON.parse(form.adapter) } catch { adapter = undefined }
  }
  return {
    name: cleanServerName(form.name),
    kind,
    host: parsed?.host || rawHost.replace(/^https?:\/\//i, '').replace(/:\d+$/, '').replace(/\/+$/, ''),
    port: (parsed && hasPort) ? Number(parsed.port) : (Number(form.port) || (parsed ? Number(parsed.port) : 0) || Number(spec.defaultPort)),
    scheme: parsed && hasScheme ? parsed.scheme : (form.scheme === 'https' ? 'https' : 'http'),
    path: form.path || parsed?.path || '',
    username, password, token,
    auth_mode: auth,
    sync_enabled: form.sync !== 'false',
    ...(adapter ? { adapter } : {}),
  }
}

/** 高级设置切 HTTP / HTTPS：host 去掉内嵌协议前缀，端口按协议默认值联动（自定义端口保持不动） */
export function applySchemeChange(form: ServerFormValues, scheme: 'http' | 'https'): ServerFormValues {
  const host = (form.host || '').trim().replace(/^[a-z][a-z0-9+.-]*:\/\//i, '')
  const curPort = (form.port || '').trim()
  const port = scheme === 'https'
    ? (curPort === '8096' ? '8920' : curPort === '80' ? '443' : curPort)
    : (curPort === '8920' ? '8096' : curPort === '443' ? '80' : curPort)
  return { ...form, host, scheme, port }
}

/** 校验：必填地址、登录凭据、端口范围、自定义适配器 JSON */
export function validateServerForm(kind: ServerKind, form: ServerFormValues): string | null {
  const spec = serverSpecOf(kind)
  const draft = serverFormDraft(kind, form)
  if (!draft.host) return '请填写服务器地址'
  const rawPort = (form.port || '').trim()
  if (rawPort && (!/^\d+$/.test(rawPort) || Number(rawPort) < 1 || Number(rawPort) > 65535)) {
    return '端口需为 1–65535 的数字'
  }
  const auth = authChoiceOf(spec, form)
  if (auth === 'token' && !draft.token) {
    return kind === 'plex' ? '请填写 X-Plex-Token' : '请填写 API 密钥 / 令牌'
  }
  if (kind === 'custom') {
    let parsedJson: unknown
    try { parsedJson = JSON.parse(form.adapter || '') } catch (e) { return `适配器 JSON 解析失败：${String(e)}` }
    const bad = validateCustomAdapter(parsedJson)
    if (bad) return `适配器配置有误：${bad}`
  }
  return null
}

/** 连接预览：用于表单地址栏下方显示「将连接 http://host:port/path」 */
export function connectionPreview(kind: ServerKind, form: ServerFormValues): string {
  const draft = serverFormDraft(kind, form)
  if (!draft.host) return ''
  const path = (draft.path || '').replace(/^\/+|\/+$/g, '')
  return `${draft.scheme}://${draft.host}${draft.port ? ':' + draft.port : ''}${path ? '/' + path : ''}`
}

// 存储/服务器类型目录：UI 表单、默认值、连接字段、填写帮助的唯一事实来源。
// 字段命名与 AList / OpenList / WebDAV / Emby / Jellyfin / Plex 官方文档保持一致。
import type { SourceKind } from './config'
import type { MediaServer } from './config'

export type FieldType = 'text' | 'password' | 'select' | 'number'
export type Platform = 'web' | 'native' | 'both'

export interface FieldOption { value: string; label: string }

export interface FieldSpec {
  key: string
  label: string
  type?: FieldType
  placeholder?: string
  help?: string
  required?: boolean
  default?: string
  options?: FieldOption[]
  /** 仅在另一字段取特定值时显示（如按网盘类型/授权方式切换凭据字段） */
  when?: { key: string; equals: string } | { key: string; equals: string }[]
}

export interface KindSpec {
  kind: SourceKind
  label: string
  group: '本地存储' | '网络存储' | '云盘存储' | '影视服务器'
  platform: Platform
  summary: string
  help: string
  fields: FieldSpec[]
  /** 是否支持列出目录/扫描文件（Web 端） */
  browse: boolean
  /** 官方配置文档或常见入口 */
  doc?: string
}

const nameField: FieldSpec = { key: 'name', label: '媒体库名称', placeholder: '我的电影', help: '仅用于本机显示，可随意填写' }

export const CLOUD_PROVIDERS: FieldOption[] = [
  { value: 'aliyun', label: '阿里云盘' },
  { value: 'baidu', label: '百度网盘' },
  { value: 'quark', label: '夸克网盘' },
  { value: '115', label: '115 网盘' },
  { value: 'tianyi', label: '天翼云盘' },
  { value: 'unicom', label: '联通云盘' },
  { value: 'china_mobile', label: '中国移动云盘' },
  { value: 'guangya', label: '光鸭云盘' },
  { value: '123pan', label: '123 云盘' },
  { value: 'pikpak', label: 'PikPak' },
  { value: 'onedrive', label: 'OneDrive' },
  { value: 'google_drive', label: 'Google Drive' },
  { value: 'dropbox', label: 'Dropbox' },
  { value: 'other', label: '其他网盘（AList 挂载）' },
]

export const CLOUD_CREDENTIAL_FIELDS: FieldSpec[] = [
  { key: 'refresh_token', label: 'Refresh Token（高级，可不填）', type: 'password', when: [{ key: 'provider', equals: 'aliyun' }, { key: 'auth_method', equals: 'manual' }],
    help: '阿里云盘：在 AList / OpenList 添加「阿里云盘 Open」驱动时获取，或由桌面/移动端扫码授权自动生成。不要用 Access Token（会过期）。', placeholder: '粘贴 32 位以上的 refresh_token' },
  { key: 'refresh_token', label: 'Refresh Token / 访问令牌', type: 'password', when: [{ key: 'provider', equals: 'baidu' }, { key: 'auth_method', equals: 'manual' }],
    help: '百度网盘：OAuth 授权后得到的 refresh_token；也可用 AList 的百度网盘驱动授权。', placeholder: '粘贴 refresh_token' },
  { key: 'cookie', label: 'Cookie（高级，可不填）', type: 'password', when: [{ key: 'provider', equals: 'quark' }, { key: 'auth_method', equals: 'manual' }],
    help: '夸克网盘：登录网页版后在开发者工具中复制完整 Cookie（含 __pus、__puus 等），AList 驱动同样使用此 Cookie。', placeholder: '粘贴完整 Cookie 字符串' },
  { key: 'cookie', label: 'Cookie（高级，可不填）', type: 'password', when: [{ key: 'provider', equals: '115' }, { key: 'auth_method', equals: 'manual' }],
    help: '115 网盘：登录 115.com 后复制 Cookie（含 UID / CID / SEID），或由客户端扫码授权。', placeholder: '粘贴完整 Cookie 字符串' },
  { key: 'cookie', label: 'Cookie / 授权信息（高级）', type: 'password', when: [{ key: 'provider', equals: 'tianyi' }, { key: 'auth_method', equals: 'manual' }],
    help: '天翼云盘：网页版登录后的 Cookie，或 AList 驱动中的账号密码授权结果。', placeholder: '粘贴 Cookie' },
  { key: 'username', label: '账号', when: [{ key: 'provider', equals: '123pan' }, { key: 'auth_method', equals: 'manual' }], help: '123 云盘账号（手机号/邮箱）' },
  { key: 'password', label: '密码', type: 'password', when: [{ key: 'provider', equals: '123pan' }, { key: 'auth_method', equals: 'manual' }], help: '123 云盘登录密码' },
  { key: 'username', label: '账号', when: [{ key: 'provider', equals: 'pikpak' }, { key: 'auth_method', equals: 'manual' }], help: 'PikPak 登录手机号/邮箱' },
  { key: 'password', label: '密码', type: 'password', when: [{ key: 'provider', equals: 'pikpak' }, { key: 'auth_method', equals: 'manual' }], help: 'PikPak 登录密码' },
  { key: 'client_id', label: 'Client ID', when: [{ key: 'provider', equals: 'onedrive' }, { key: 'auth_method', equals: 'manual' }], help: 'Azure 应用(客户端) ID；使用 AList 挂载时可留空' },
  { key: 'client_secret', label: 'Client Secret', type: 'password', when: [{ key: 'provider', equals: 'onedrive' }, { key: 'auth_method', equals: 'manual' }], help: 'Azure 应用机密' },
  { key: 'refresh_token', label: 'Refresh Token（高级，可不填）', type: 'password', when: [{ key: 'provider', equals: 'onedrive' }, { key: 'auth_method', equals: 'manual' }], help: 'OAuth 授权后获得的 refresh_token' },
  { key: 'client_id', label: 'Client ID', when: [{ key: 'provider', equals: 'google_drive' }, { key: 'auth_method', equals: 'manual' }], help: 'Google Cloud OAuth 客户端 ID' },
  { key: 'client_secret', label: 'Client Secret', type: 'password', when: [{ key: 'provider', equals: 'google_drive' }, { key: 'auth_method', equals: 'manual' }], help: 'Google Cloud OAuth 客户端机密' },
  { key: 'refresh_token', label: 'Refresh Token（高级，可不填）', type: 'password', when: [{ key: 'provider', equals: 'google_drive' }, { key: 'auth_method', equals: 'manual' }], help: 'Google OAuth refresh_token' },
  { key: 'refresh_token', label: 'Refresh Token（高级，可不填）', type: 'password', when: [{ key: 'provider', equals: 'dropbox' }, { key: 'auth_method', equals: 'manual' }], help: 'Dropbox OAuth refresh_token（App key/secret 在 AList 驱动中配置）' },
  { key: 'root', label: '网盘内起始目录', when: [{ key: 'provider', equals: 'other' }, { key: 'auth_method', equals: 'manual' }], placeholder: '/', help: '在 AList 中挂载后的路径' },
]

export const KIND_SPECS: KindSpec[] = [
  {
    kind: 'local', label: '添加本地目录（桌面/移动端）', group: '本地存储', platform: 'native',
    summary: '直接读取本机或外接硬盘上的文件夹',
    help: '只有桌面端 / 移动端能读取本机文件系统（浏览器被沙箱限制）。在客户端里选择影片所在文件夹，例如 /media/movies 或 D:\\Movies；一个文件夹可同时包含电影与剧集，客户端按文件名自动归类。',
    browse: false,
    fields: [nameField, { key: 'path', label: '目录路径', placeholder: '/media/movies 或 D:\\Movies', help: '绝对路径；可稍后在客户端的文件选择器中修改', required: true }],
  },
  {
    kind: 'smb', label: '添加 SMB / NAS', group: '网络存储', platform: 'native',
    summary: '群晖/威联通/极空间/飞牛/Windows 共享文件夹',
    help: '主流字段：服务器地址（NAS 的局域网 IP 或主机名）、端口（默认 445）、共享名（如 media / video）、账号、密码、域（可留空）。群晖需开启「文件服务 → SMB」；Windows 共享用计算机名\\用户名 登录，域填计算机名。SMB 协议浏览器不支持，请在桌面端 / 移动端连接；Web 端可先用 NAS 自带的 WebDAV 或 AList 服务。',
    browse: false,
    fields: [
      nameField,
      { key: 'host', label: '服务器地址', placeholder: '192.168.1.10 或 nas.local', required: true, help: 'NAS 的局域网 IP 或主机名，不要带 smb:// 前缀' },
      { key: 'port', label: '端口', type: 'number', default: '445', placeholder: '445' },
      { key: 'share', label: '共享名', placeholder: 'media', required: true, help: 'NAS 上共享文件夹的名称，不是完整路径' },
      { key: 'username', label: '用户名', placeholder: 'admin', help: 'NAS 的登录账号' },
      { key: 'password', label: '密码', type: 'password' },
      { key: 'domain', label: '域 / 工作组', placeholder: 'WORKGROUP（可留空）' },
      { key: 'path', label: '共享内起始目录', placeholder: '/', default: '/', help: '例如 /Movies，留空则从共享根目录开始' },
    ],
  },
  {
    kind: 'webdav', label: '添加 WebDAV / AList', group: '网络存储', platform: 'both',
    summary: '群晖 WebDAV、坚果云、AList/OpenList 的 /dav 服务',
    help: '服务器地址要写完整的 WebDAV 根地址（含端口与路径），例如群晖 http://192.168.1.10:5005、AList http://192.168.1.10:5244/dav、坚果云 https://dav.jianguoyun.com/dav/。账号密码是 WebDAV 的账号密码；坚果云需在「账户信息 → 安全选项 → 添加应用」生成应用密码，不能用登录密码。AList 的 /dav 默认用 AList 账号密码，也可在 AList 后台开启「WebDAV 匿名访问」。浏览器直连受 CORS 限制，会自动走同源连接桥（仅转发目录与登录请求，视频仍按直链播放）。',
    browse: true,
    doc: 'AList 后台 → 设置 → WebDAV；群晖 → 控制面板 → 文件服务 → WebDAV',
    fields: [
      nameField,
      { key: 'url', label: '服务器地址', placeholder: 'http://192.168.1.10:5244/dav', required: true,
        help: '完整 WebDAV 根地址，含 http(s)://、端口与 /dav 之类的路径；不要填 AList 的网页地址却漏掉 /dav' },
      { key: 'username', label: '用户名', placeholder: 'admin', help: '留空表示匿名访问（需服务端已允许）' },
      { key: 'password', label: '密码 / 应用密码', type: 'password', help: '坚果云请填应用密码；AList /dav 填账号密码或 AList 设置的 WebDAV 密码' },
      { key: 'path', label: '起始路径', default: '/', placeholder: '/', help: '相对于 WebDAV 根地址的路径，例如 /Movies' },
    ],
  },
  {
    kind: 'alist', label: '添加 AList 网盘', group: '云盘存储', platform: 'both',
    summary: 'AList / OpenList 已挂载的各类网盘统一入口',
    help: '先在 AList（或 OpenList）后台把阿里云盘、百度网盘、夸克、115、OneDrive 等挂载为「存储」，然后这里填 AList 的地址与 API 令牌。Token 获取：AList 后台 → 设置 → 其他 → 「令牌」；也可只填管理员账号密码由客户端自动登录换取 Token。地址不要带 /dav（那是 WebDAV 入口），例如 http://192.168.1.10:5244。播放使用 AList 返回的 raw_url 直链，不经过 VidNest 服务端。',
    browse: true,
    doc: 'AList 后台 → 管理 → 存储 → 添加；设置 → 其他 → 令牌',
    fields: [
      nameField,
      { key: 'url', label: 'AList 地址', placeholder: 'http://192.168.1.10:5244', required: true, help: 'AList 网页访问地址（含端口），不要以 /dav 结尾' },
      { key: 'token', label: 'AList 令牌', type: 'password', help: 'AList 后台「设置 → 其他 → 令牌」生成的长期令牌；留空则用下面的账号密码登录' },
      { key: 'username', label: '管理员账号', placeholder: 'admin', help: '未填 Token 时用于自动登录换取 Token' },
      { key: 'password', label: '管理员密码', type: 'password' },
      { key: 'path', label: '起始路径', default: '/', placeholder: '/', help: 'AList 虚拟路径，例如 /阿里云盘/电影' },
    ],
  },
  {
    kind: 'cloud', label: '添加网盘（扫码/账号授权）', group: '云盘存储', platform: 'native',
    summary: '阿里云盘/百度/夸克/115/OneDrive 等，无需手填 Cookie',
    help: '主流做法是授权登录，不需要用户自己找 Cookie：Windows / Android 客户端里选择网盘 → 扫码或输入网盘账号密码 → 授权完成即可浏览与播放。Web 端浏览器无法安全保存授权态，推荐「添加 AList 网盘」：先在 AList/OpenList 里挂载网盘（AList 里也是扫码/授权，不用手填 Cookie），再统一连接，效果等价且支持直链播放。只有需要迁移旧配置或特殊网盘时，才在「授权方式」里选「手动填写凭据（高级）」展开 Cookie / Refresh Token 等字段。',
    browse: false,
    fields: [
      nameField,
      { key: 'provider', label: '网盘类型', type: 'select', default: 'aliyun', options: CLOUD_PROVIDERS, required: true,
        help: '选择你的网盘；授权入口由客户端提供，凭据通常不需要手填。' },
      { key: 'auth_method', label: '授权方式', type: 'select', default: 'client', required: true,
        options: [
          { value: 'client', label: '客户端扫码 / 账号授权（推荐）' },
          { value: 'alist', label: '通过 AList / OpenList 挂载（Web 端推荐）' },
          { value: 'manual', label: '手动填写凭据（高级，通常无需）' },
        ], help: '默认不需要任何凭据，客户端里完成授权即可；手动填写 Cookie / Token 仅供高级场景。' },
      ...CLOUD_CREDENTIAL_FIELDS,
      { key: 'path', label: '网盘内起始目录', default: '/', placeholder: '/', help: '网盘内的媒体目录，例如 /电影' },
    ],
  },
]

export const KIND_GROUPS = ['本地存储', '网络存储', '云盘存储'] as const

export function specOf(kind: SourceKind): KindSpec | undefined {
  return KIND_SPECS.find((s) => s.kind === kind)
}

/** 按当前填写值过滤条件字段，并给出必填校验错误 */
export function visibleFields(spec: Pick<KindSpec, 'fields'>, values: Record<string, string>): FieldSpec[] {
  return spec.fields.filter((f) => {
    if (!f.when) return true
    const conds = Array.isArray(f.when) ? f.when : [f.when]
    return conds.every((c) => (values[c.key] || defaultsOfKey(c.key, spec.fields)) === c.equals)
  })
}

/** 条件字段依赖的选择项未填时使用其默认值 */
function defaultsOfKey(key: string, fields: FieldSpec[]): string {
  return fields.find((f) => f.key === key)?.default || ''
}

export function defaultsOf(spec: KindSpec): Record<string, string> {
  const out: Record<string, string> = {}
  for (const f of spec.fields) if (f.default) out[f.key] = f.default
  return out
}

export function validateFields(spec: KindSpec, values: Record<string, string>): string | null {
  const effective = { ...defaultsOf(spec), ...values }
  for (const f of visibleFields(spec, effective)) {
    if (f.required && !(effective[f.key] || '').trim()) return `请填写「${f.label}」`
  }
  if ((spec.kind === 'webdav' || spec.kind === 'alist') && effective.url) {
    if (!/^https?:\/\//i.test(effective.url)) return '服务器地址必须以 http:// 或 https:// 开头'
    try { new URL(effective.url) } catch { return '服务器地址格式不正确' }
  }
  if (spec.kind === 'smb' && (effective.host || '').includes('://')) return '服务器地址只需 IP 或主机名，不要带 smb:// 前缀'
  return null
}

// ---------- 影视服务器 ----------

export type ServerKind = MediaServer['kind']

export interface ServerSpec {
  kind: ServerKind
  label: string
  defaultPort: string
  defaultScheme: 'http' | 'https'
  summary: string
  help: string
  authMode: 'password' | 'token' | 'either'
  doc?: string
}

export const SERVER_SPECS: ServerSpec[] = [
  { kind: 'emby', label: 'Emby', defaultPort: '8096', defaultScheme: 'http', authMode: 'either',
    summary: 'Emby Server（局域网 8096 / HTTPS 8920）',
    help: '地址填 Emby Server 的 IP 或域名，端口默认 8096（HTTP），若开启 HTTPS 则 8920 并选 HTTPS；经反代有子路径时填「反代路径」。可用账号密码登录，也可直接填 Emby 后台「API 密钥」(X-Emby-Token)。客户端统一使用 VidHub 身份，避免共享库按陌生客户端风控封号。',
    doc: 'Emby 后台 → 高级 → API 密钥' },
  { kind: 'jellyfin', label: 'Jellyfin', defaultPort: '8096', defaultScheme: 'http', authMode: 'either',
    summary: 'Jellyfin Server（局域网 8096 / HTTPS 8920）',
    help: '端口默认 8096（HTTP），HTTPS 一般是 8920；账号密码为 Jellyfin 用户，或填后台「API 密钥」。反代子路径（如 /jellyfin）填在「反代路径」。已适配 Jellyfin 10.9+ 的 DeviceId 授权要求。',
    doc: 'Jellyfin 控制台 → 高级 → API 密钥' },
  { kind: 'plex', label: 'Plex', defaultPort: '32400', defaultScheme: 'http', authMode: 'token',
    summary: 'Plex Media Server（默认 32400）',
    help: 'Plex 使用 X-Plex-Token（不是账号密码）。获取方式：登录 plex.tv/web，打开任意影片的「查看 XML」或开发者工具，URL 里的 X-Plex-Token= 即为令牌；也可在 Plex 设置 → 常规 → 「获取令牌」。局域网直连填 http://<Plex IP>:32400；使用 plex.tv 远程地址时选 HTTPS。',
    doc: 'https://plex.tv/web → 媒体项 → 查看 XML，URL 中的 X-Plex-Token' },
  { kind: 'fnos', label: '飞牛影视', defaultPort: '8096', defaultScheme: 'http', authMode: 'password',
    summary: '飞牛 fnOS 影视（兼容模式优先，私有接口未公开）',
    help: '飞牛影视原生接口未公开，客户端会先探测 Jellyfin/Emby 兼容接口（例如在飞牛上部署 Petrel 兼容层后可用，端口按兼容服务填写）。若探测失败，请改用「添加存储 → WebDAV / SMB」挂载同一媒体目录，由客户端刮削生成海报墙；也可在「自定义适配器」里配置接口映射。' },
  { kind: 'ugnas', label: '绿联云影视', defaultPort: '9443', defaultScheme: 'https', authMode: 'password',
    summary: '绿联 UGOS 影视中心（媒体服务器开关，默认 HTTPS 9443）',
    help: '先在绿联 NAS：影视中心 → 设置 → 媒体库管理 → 打开「媒体服务器」，设置媒体库专用账号密码，页面会给出服务器地址与端口（默认 HTTPS 9443）。把地址、端口、专用账号填入即可；若该固件接口不兼容标准协议，请改用 WebDAV / SMB 或「自定义适配器」。' },
  { kind: 'zspace', label: '极空间影视', defaultPort: '8096', defaultScheme: 'http', authMode: 'password',
    summary: '极空间极影视（私有协议，未公开接口）',
    help: '极空间极影视为私有协议且未公开接口，客户端无法直接接入。推荐用「添加存储 → SMB / WebDAV」挂载极空间媒体目录，由客户端刮削生成海报墙；进阶用户可在「自定义适配器」中配置接口映射。' },
  { kind: 'kinoflow', label: 'KinoFlow', defaultPort: '8096', defaultScheme: 'http', authMode: 'either',
    summary: 'KinoFlow（需 Emby/Jellyfin 兼容接口）',
    help: 'KinoFlow 若提供 Emby/Jellyfin 兼容接口可直接填写地址与账号（或 API 密钥）；否则请使用 WebDAV / SMB 或「自定义适配器」。' },
  { kind: 'custom', label: '自定义适配器（高级）', defaultPort: '8096', defaultScheme: 'http', authMode: 'password',
    summary: '用 JSON 描述接口映射，接入私有/小众媒体服务器',
    help: '在下方填写适配器 JSON：描述登录接口、库列表、条目列表、播放地址与海报地址模板。模板变量：{{username}} {{password}} {{token}} {{libraryId}} {{itemId}} {{base}}（加 |url 做 URL 编码）。这是声明式 HTTP 映射，不执行脚本。' },
  { kind: 'other', label: '其他 / 兼容服务', defaultPort: '8096', defaultScheme: 'http', authMode: 'either',
    summary: '其他兼容 Emby API 的影视服务', help: '按服务端实际端口与协议填写；若探测不到 Emby/Jellyfin/Plex 标识，可改用 WebDAV / SMB 或「自定义适配器」。' },
]

/** 清理自动命名残留：去掉「名称 · https://...」或「名称 · host:port」尾巴、纯 URL 名称置空 */
export function cleanServerName(name: string | undefined | null): string {
  let out = (name || '').trim()
  if (!out) return ''
  if (/^https?:\/\//i.test(out)) return ''
  // 带协议尾巴：Emby · https://eb.zzm.li/xxx
  out = out.replace(/\s*[·\-–—|]\s*https?:\/\/\S+.*$/i, '').trim()
  // 旧版自动名无协议尾巴：Emby · eb.zzm.li:8096 或 客厅 Emby · nas.local
  out = out.replace(/\s*[·\-–—|]\s*(?:[a-z0-9-]+\.)+[a-z]{2,}(?::\d+)?(?:\/\S*)?$/i, '').trim()
  out = out.replace(/[·\-–—|]\s*$/, '').trim()
  return out
}

/**
 * 服务器名称归一化键：仅用于判断「旧缓存名 / 新服务器名是否只差 emoji、大小写、空白或分隔符」。
 * 例：这只猫emby ↔ 这只猫🐱Emby → 同一个键（应更新为新名字，而不是当作自定义名保留）。
 */
export function normalizeServerNameKey(name: string | undefined | null): string {
  return String(name || '').normalize('NFKC')
    // eslint-disable-next-line no-misleading-character-class
    .replace(/[\p{Extended_Pictographic}\uFE0F\u200D\u20E3]/gu, '')
    .replace(/[\s·\-–—|_/\\]+/g, '')
    .toLowerCase()
}

/** 旧名与服务器最新名是否只差表情 / 大小写 / 分隔符（视为同一个名字 → 更新为服务器最新写法） */
export function isStaleServerName(cur: string | undefined | null, latest: string | undefined | null): boolean {
  const a = String(cur || '').trim(), b = String(latest || '').trim()
  if (!a || !b || a === b) return false
  const ka = normalizeServerNameKey(a), kb = normalizeServerNameKey(b)
  return ka.length > 0 && ka === kb
}

/**
 * 把服务器最新名称写入配置：
 * - 始终记录 serverName（用于下次判断服务器是否改名）；
 * - 当前 name 为空 / 默认标签名 / 旧自动名 / 等于上一次的 serverName / 与最新名只差 emoji·大小写 → 更新 name；
 * - 用户真正的自定义名称保持不变。
 * 返回是否有变更。
 */
export function applyServerName(
  ms: { name: string; kind: MediaServer['kind']; serverName?: string },
  latest: string | undefined | null,
): boolean {
  const next = String(latest || '').trim()
  if (!next) return false
  const cur = (ms.name || '').trim()
  const prev = (ms.serverName || '').trim()
  const label = serverSpecOf(ms.kind).label
  const auto = !cur || cur === label || cleanServerName(cur) !== cur
    || (!!prev && cur === prev) || isStaleServerName(cur, next)
  let changed = false
  if (ms.serverName !== next) { ms.serverName = next; changed = true }
  if (auto && ms.name !== next) { ms.name = next; changed = true }
  return changed
}

/**
 * 服务器最新名称是否已经体现在配置里：
 * serverName 已记录为 latest，且再执行一次 applyServerName 也不会改动 name（自动名已更新 / 自定义名保持）。
 * 用于启动同步避免重复请求；云端拉取覆盖旧配置后会返回 false，从而再次同步修正。
 */
export function serverNameApplied(
  ms: { name: string; kind: MediaServer['kind']; serverName?: string },
  latest: string | undefined | null,
): boolean {
  const next = String(latest || '').trim()
  if (!next) return true
  if ((ms.serverName || '').trim() !== next) return false
  // probe 视为已记录最新 serverName，只判断 name 是否还需要按自动名规则更新
  const probe: { name: string; kind: MediaServer['kind']; serverName?: string } = { name: ms.name, kind: ms.kind, serverName: next }
  return !applyServerName(probe, next)
}

export function serverDisplayName(ms: Pick<MediaServer, 'name' | 'kind'> & { serverName?: string }): string {
  const clean = cleanServerName(ms.name)
  const srv = (ms.serverName || '').trim()
  const label = serverSpecOf(ms.kind).label
  if (srv && (!clean || clean === label || isStaleServerName(clean, srv))) return srv
  return clean || label
}

export function serverSpecOf(kind: ServerKind): ServerSpec {
  return SERVER_SPECS.find((s) => s.kind === kind) || SERVER_SPECS[SERVER_SPECS.length - 1]
}

export const SERVER_FIELDS: FieldSpec[] = [
  { key: 'name', label: '名称', placeholder: '自动获取服务器名称' },
  { key: 'host', label: '服务器地址', placeholder: '粘贴完整地址或填 IP / 域名', required: true,
    help: '可直接粘贴 https://emby.example.com 或 http://192.168.1.10:8096，会自动识别协议、端口与反代路径' },
  { key: 'port', label: '端口', type: 'number', default: '8096', help: 'Emby/Jellyfin 默认 8096（HTTPS 8920）；Plex 默认 32400' },
  { key: 'scheme', label: '协议', type: 'select', default: 'http', options: [{ value: 'http', label: 'HTTP' }, { value: 'https', label: 'HTTPS' }] },
  { key: 'path', label: '反代路径', placeholder: '/emby（可留空）', help: '仅当使用 Nginx 等反向代理的子路径时填写，例如 /emby；直连留空' },
  { key: 'username', label: '用户名', placeholder: 'Emby/Jellyfin 用户名' },
  { key: 'password', label: '密码', type: 'password' },
  { key: 'token', label: 'API 密钥 / X-Plex-Token', type: 'password', placeholder: '可直接用令牌登录，免账号密码', help: 'Plex 必填 X-Plex-Token；Emby/Jellyfin 可用后台生成的 API 密钥代替账号密码' },
]

export interface ParsedServerAddress {
  host: string; scheme: 'http' | 'https'; port: string; path: string
}

/**
 * 粘贴完整地址时自动拆解协议 / 主机 / 端口 / 反代路径（VidHub、爆米花的常见交互）。
 * 无端口时按协议默认端口（http 80 / https 443）；普通主机名返回 null 表示无需拆解。
 */
export function parseServerAddress(raw: string): ParsedServerAddress | null {
  const v = (raw || '').trim()
  if (!v) return null
  let text = v
  if (!/^[a-z][a-z0-9+.-]*:\/\//i.test(text)) {
    if (!/:\d+(\/|$)/.test(text) && !text.includes('/')) return null
    text = 'http://' + text
  }
  try {
    const u = new URL(text)
    if ((u.protocol !== 'http:' && u.protocol !== 'https:') || !u.hostname) return null
    const scheme: 'http' | 'https' = u.protocol === 'https:' ? 'https' : 'http'
    return {
      host: u.hostname, scheme,
      port: u.port || (scheme === 'https' ? '443' : '80'),
      path: u.pathname === '/' ? '' : u.pathname.replace(/\/+$/, ''),
    }
  } catch {
    return null
  }
}

export function normalizeUrl(raw: string, fallbackScheme = 'http'): string {
  const v = (raw || '').trim()
  if (!v) return ''
  if (/^https?:\/\//i.test(v)) return v.replace(/\/+$/, '')
  return `${fallbackScheme}://${v}`.replace(/\/+$/, '')
}

export function joinHostPort(host: string, port: string | number, scheme: 'http' | 'https', path?: string): string {
  const h = (host || '').trim().replace(/^https?:\/\//i, '').replace(/\/+$/, '')
  const p = String(port || '').trim()
  const suffix = path ? '/' + path.replace(/^\/+|\/+$/g, '') : ''
  return `${scheme}://${h}${p ? ':' + p : ''}${suffix}`
}

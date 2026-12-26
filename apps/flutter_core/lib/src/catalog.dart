// 存储与影视服务器类型目录：表单字段、默认值、品牌图标的单一事实来源（与 Web storageCatalog 对齐）
import 'models.dart';

enum FieldType { text, password, select, number }

class FieldOption {
  final String value;
  final String label;
  const FieldOption(this.value, this.label);
}

class FieldCond {
  final String key;
  final String equals;
  const FieldCond(this.key, this.equals);
}

class FieldSpec {
  final String key;
  final String label;
  final FieldType type;
  final String placeholder;
  final String help;
  final bool required;
  final String? defaultValue;
  final List<FieldOption> options;
  final List<FieldCond> when;
  const FieldSpec(
    this.key,
    this.label, {
    this.type = FieldType.text,
    this.placeholder = '',
    this.help = '',
    this.required = false,
    this.defaultValue,
    this.options = const [],
    this.when = const [],
  });
}

class KindSpec {
  final SourceKind kind;
  final String label;
  final String group;
  final String summary;
  final String help;
  final bool browse;
  final List<FieldSpec> fields;
  const KindSpec({
    required this.kind,
    required this.label,
    required this.group,
    required this.summary,
    required this.help,
    required this.fields,
    this.browse = false,
  });
}

const nameField = FieldSpec('name', '媒体库名称', placeholder: '我的电影', help: '仅用于本机显示，可随意填写');

const cloudProviders = <FieldOption>[
  FieldOption('aliyun', '阿里云盘'),
  FieldOption('baidu', '百度网盘'),
  FieldOption('quark', '夸克网盘'),
  FieldOption('115', '115 网盘'),
  FieldOption('tianyi', '天翼云盘'),
  FieldOption('unicom', '联通云盘'),
  FieldOption('china_mobile', '中国移动云盘'),
  FieldOption('guangya', '光鸭云盘'),
  FieldOption('123pan', '123 云盘'),
  FieldOption('pikpak', 'PikPak'),
  FieldOption('onedrive', 'OneDrive'),
  FieldOption('google_drive', 'Google Drive'),
  FieldOption('dropbox', 'Dropbox'),
  FieldOption('other', '其他网盘（AList 挂载）'),
];

class BrandInfo {
  final String text;
  final int color;
  const BrandInfo(this.text, this.color);
}

const cloudBrands = <String, BrandInfo>{
  'aliyun': BrandInfo('云', 0xFF6B5BD6),
  'baidu': BrandInfo('百', 0xFF2B6EF2),
  'quark': BrandInfo('Q', 0xFF1D9BF0),
  '115': BrandInfo('5', 0xFF3B5BDB),
  'tianyi': BrandInfo('天', 0xFF0E8FD6),
  'unicom': BrandInfo('联', 0xFFFF7A00),
  'china_mobile': BrandInfo('移', 0xFF1A86D0),
  'guangya': BrandInfo('光', 0xFFF08C1A),
  '123pan': BrandInfo('123', 0xFF3B6EF5),
  'pikpak': BrandInfo('P', 0xFF12AA8C),
  'onedrive': BrandInfo('☁', 0xFF0364B8),
  'google_drive': BrandInfo('△', 0xFFE0A026),
  'dropbox': BrandInfo('◆', 0xFF0061FF),
  'other': BrandInfo('☁', 0xFF5A5A5E),
  'alist': BrandInfo('A', 0xFF12AA8C),
};

const folderBrand = BrandInfo('▤', 0xFFF5C451);

final List<KindSpec> kindSpecs = [
  const KindSpec(
    kind: SourceKind.local,
    label: '本地目录',
    group: '本地存储',
    summary: '直接读取本机或外接硬盘上的文件夹',
    help: '读取本机存储中的影片文件夹（Android 会请求存储权限）。目前文件源扫描由服务端 / 桌面端完成，手机端保存配置用于跨设备同步。',
    fields: [
      nameField,
      FieldSpec('path', '目录路径', placeholder: '/storage/emulated/0/Movies', required: true, help: '设备上的绝对路径'),
    ],
  ),
  const KindSpec(
    kind: SourceKind.smb,
    label: 'SMB / NAS',
    group: '网络存储',
    summary: '群晖 / 威联通 / 极空间 / 飞牛 / Windows 共享文件夹',
    help: '填 NAS 的局域网 IP、共享名（如 media）和账号密码。SMB 需要原生协议支持，当前 Flutter 客户端先保存配置并参与跨设备同步；浏览与播放请配合 WebDAV / AList 使用。',
    fields: [
      nameField,
      FieldSpec('host', '服务器地址', placeholder: '192.168.1.10 或 nas.local', required: true),
      FieldSpec('port', '端口', type: FieldType.number, defaultValue: '445', placeholder: '445'),
      FieldSpec('share', '共享名', placeholder: 'media', required: true),
      FieldSpec('username', '用户名', placeholder: 'admin'),
      FieldSpec('password', '密码', type: FieldType.password),
      FieldSpec('domain', '域 / 工作组', placeholder: 'WORKGROUP（可留空）'),
      FieldSpec('path', '共享内起始目录', defaultValue: '/', placeholder: '/Movies'),
    ],
  ),
  const KindSpec(
    kind: SourceKind.webdav,
    label: 'WebDAV / AList',
    group: '网络存储',
    summary: '群晖 WebDAV、坚果云、AList / OpenList 的 /dav 服务',
    help: '填完整 WebDAV 根地址（含端口与路径），例如群晖 http://192.168.1.10:5005、AList http://192.168.1.10:5244/dav、坚果云 https://dav.jianguoyun.com/dav/。保存后 App 会扫描该目录下的视频文件。',
    browse: true,
    fields: [
      nameField,
      FieldSpec('url', '服务器地址', placeholder: 'http://192.168.1.10:5244/dav', required: true,
          help: '完整 WebDAV 根地址，含 http(s)://、端口与 /dav 之类的路径'),
      FieldSpec('username', '用户名', placeholder: 'admin', help: '留空表示匿名访问（需服务端允许）'),
      FieldSpec('password', '密码 / 应用密码', type: FieldType.password, help: '坚果云请填应用密码'),
      FieldSpec('path', '起始路径', defaultValue: '/', placeholder: '/Movies'),
    ],
  ),
  const KindSpec(
    kind: SourceKind.alist,
    label: 'AList / OpenList',
    group: '云盘存储',
    summary: '已挂载的各类网盘统一入口，填地址与令牌即可',
    help: '先在 AList / OpenList 后台把阿里云盘、百度网盘、夸克、115、OneDrive 等挂载为「存储」，然后填 AList 地址与 API 令牌（后台 → 设置 → 其他 → 令牌）。地址不要带 /dav。',
    browse: true,
    fields: [
      nameField,
      FieldSpec('url', 'AList 地址', placeholder: 'http://192.168.1.10:5244', required: true, help: 'AList 网页访问地址（含端口），不要以 /dav 结尾'),
      FieldSpec('token', 'AList 令牌', type: FieldType.password, help: 'AList 后台「设置 → 其他 → 令牌」；留空则用下面的管理员账号密码登录'),
      FieldSpec('username', '管理员账号', placeholder: 'admin'),
      FieldSpec('password', '管理员密码', type: FieldType.password),
      FieldSpec('path', '起始路径', defaultValue: '/', placeholder: '/'),
    ],
  ),
  const KindSpec(
    kind: SourceKind.cloud,
    label: '添加网盘',
    group: '云盘存储',
    summary: '阿里云盘 / 百度 / 夸克 / 115 / OneDrive 等，无需手填 Cookie',
    help: '手机端扫码 / 授权即可，默认无需填写凭据；高级场景可展开手动填写 Refresh Token / Cookie。建议优先通过 AList 挂载后在 App 里选择「AList / OpenList」。',
    fields: [
      nameField,
      FieldSpec('provider', '网盘类型', type: FieldType.select, defaultValue: 'aliyun', required: true, options: cloudProviders,
          help: '选择你的网盘；授权入口由客户端提供，凭据通常不需要手填'),
      FieldSpec('auth_method', '授权方式', type: FieldType.select, defaultValue: 'client', required: true, options: [
        FieldOption('client', '客户端扫码 / 账号授权（推荐）'),
        FieldOption('alist', '通过 AList / OpenList 挂载（推荐）'),
        FieldOption('manual', '手动填写凭据（高级，通常无需）'),
      ]),
      FieldSpec('refresh_token', 'Refresh Token（高级，可不填）', type: FieldType.password,
          placeholder: '粘贴 refresh_token / 访问令牌',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'aliyun'),
          ],
          help: '阿里云盘 / 百度网盘 OAuth 授权后得到的 refresh_token'),
      FieldSpec('refresh_token', 'Refresh Token（高级，可不填）', type: FieldType.password,
          placeholder: '粘贴 refresh_token',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'baidu'),
          ],
          help: '百度网盘 OAuth 授权后得到的 refresh_token'),
      FieldSpec('cookie', 'Cookie（高级，可不填）', type: FieldType.password,
          placeholder: '粘贴完整 Cookie',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'quark'),
          ],
          help: '夸克网盘：登录网页版后在开发者工具中复制完整 Cookie'),
      FieldSpec('cookie', 'Cookie（高级，可不填）', type: FieldType.password,
          placeholder: '粘贴完整 Cookie',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', '115'),
          ],
          help: '115 网盘：登录 115.com 后复制 Cookie（含 UID / CID / SEID）'),
      FieldSpec('cookie', 'Cookie / 授权信息（高级）', type: FieldType.password,
          placeholder: '粘贴 Cookie',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'tianyi'),
          ]),
      FieldSpec('cookie', 'Cookie / 授权信息（高级）', type: FieldType.password,
          placeholder: '粘贴 Cookie',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'china_mobile'),
          ]),
      FieldSpec('cookie', 'Cookie / 授权信息（高级）', type: FieldType.password,
          placeholder: '粘贴 Cookie',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'guangya'),
          ]),
      FieldSpec('username', '账号',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', '123pan'),
          ]),
      FieldSpec('password', '密码', type: FieldType.password,
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', '123pan'),
          ]),
      FieldSpec('username', '账号',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'pikpak'),
          ]),
      FieldSpec('password', '密码', type: FieldType.password,
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'pikpak'),
          ]),
      FieldSpec('client_id', 'Client ID',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'onedrive'),
          ]),
      FieldSpec('client_secret', 'Client Secret', type: FieldType.password,
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'onedrive'),
          ]),
      FieldSpec('refresh_token', 'Refresh Token（高级，可不填）', type: FieldType.password,
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'onedrive'),
          ]),
      FieldSpec('client_id', 'Client ID',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'google_drive'),
          ]),
      FieldSpec('client_secret', 'Client Secret', type: FieldType.password,
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'google_drive'),
          ]),
      FieldSpec('refresh_token', 'Refresh Token（高级，可不填）', type: FieldType.password,
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'google_drive'),
          ]),
      FieldSpec('refresh_token', 'Refresh Token（高级，可不填）', type: FieldType.password,
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'dropbox'),
          ]),
      FieldSpec('root', '网盘内起始目录',
          placeholder: '/',
          when: [
            FieldCond('auth_method', 'manual'),
            FieldCond('provider', 'other'),
          ]),
      FieldSpec('path', '网盘内起始目录', defaultValue: '/', placeholder: '/', help: '网盘内的媒体目录，例如 /电影'),
    ],
  ),
];

const kindGroups = ['本地存储', '网络存储', '云盘存储'];

KindSpec kindSpecOf(SourceKind kind) => kindSpecs.firstWhere((s) => s.kind == kind, orElse: () => kindSpecs.first);

// ---------- 影视服务器 ----------

enum ServerAuthMode { either, password, token }

class ServerSpec {
  final ServerKind kind;
  final String label;
  final String defaultPort;
  final String defaultScheme;
  final ServerAuthMode authMode;
  final String summary;
  final String help;
  final String brandText;
  final int brandColor;
  final String group;
  const ServerSpec({
    required this.kind,
    required this.label,
    required this.defaultPort,
    required this.defaultScheme,
    required this.authMode,
    required this.summary,
    required this.help,
    required this.brandText,
    required this.brandColor,
    this.group = '主流媒体服务器',
  });
}

const serverSpecs = <ServerSpec>[
  ServerSpec(
    kind: ServerKind.emby, label: 'Emby', defaultPort: '8096', defaultScheme: 'http',
    authMode: ServerAuthMode.password, brandText: 'E', brandColor: 0xFF52B54B,
    summary: 'Emby Server（支持仅填域名自动探测协议与端口）',
    help: '直接填 Emby 域名或 IP（可省略 http/https 与端口），测试连接或保存时会自动探测 HTTPS 443 / HTTP 8096 / HTTPS 8920 / HTTP 80 与 /emby 路径，直接输入用户名和密码登录即可。',
  ),
  ServerSpec(
    kind: ServerKind.jellyfin, label: 'Jellyfin', defaultPort: '8096', defaultScheme: 'http',
    authMode: ServerAuthMode.either, brandText: 'J', brandColor: 0xFF00A4DC,
    summary: 'Jellyfin Server（局域网 8096 / HTTPS 8920）',
    help: '端口默认 8096（HTTP），HTTPS 一般是 8920；账号密码为 Jellyfin 用户，或填后台「API 密钥」。反代子路径（如 /jellyfin）填在「反代路径」。已适配 Jellyfin 10.9+ 的 DeviceId 授权要求。',
  ),
  ServerSpec(
    kind: ServerKind.plex, label: 'Plex', defaultPort: '32400', defaultScheme: 'http',
    authMode: ServerAuthMode.token, brandText: 'P', brandColor: 0xFFE5A00D,
    summary: 'Plex Media Server（默认 32400）',
    help: 'Plex 使用 X-Plex-Token（不是账号密码）：登录 plex.tv/web 打开任意影片「查看 XML」，URL 里 X-Plex-Token= 即为令牌；局域网直连填 http://<Plex IP>:32400。',
  ),
  ServerSpec(
    kind: ServerKind.fnos, label: '飞牛影视', defaultPort: '8096', defaultScheme: 'http',
    authMode: ServerAuthMode.password, brandText: '飞', brandColor: 0xFFFF7A45, group: 'NAS 影视中心',
    summary: '飞牛 fnOS 影视（兼容模式优先，私有接口未公开）',
    help: '飞牛影视原生接口未公开，客户端会先探测 Jellyfin/Emby 兼容接口（例如在飞牛上部署 Petrel 兼容层后可用，端口按兼容服务填写）。若探测失败，请改用「添加存储 → WebDAV / AList」挂载同一媒体目录。',
  ),
  ServerSpec(
    kind: ServerKind.ugnas, label: '绿联云影视', defaultPort: '9443', defaultScheme: 'https',
    authMode: ServerAuthMode.password, brandText: '绿', brandColor: 0xFF2F7CF6, group: 'NAS 影视中心',
    summary: '绿联 UGOS 影视中心（媒体服务器开关，默认 HTTPS 9443）',
    help: '先在绿联 NAS：影视中心 → 设置 → 媒体库管理 → 打开「媒体服务器」，设置媒体库专用账号密码，页面会给出服务器地址与端口（默认 HTTPS 9443）。',
  ),
  ServerSpec(
    kind: ServerKind.zspace, label: '极空间影视', defaultPort: '8096', defaultScheme: 'http',
    authMode: ServerAuthMode.password, brandText: '极', brandColor: 0xFF7C5CFF, group: 'NAS 影视中心',
    summary: '极空间极影视（私有协议，未公开接口）',
    help: '极空间极影视为私有协议且未公开接口，客户端无法直接接入。推荐用「添加存储 → SMB / WebDAV」挂载极空间媒体目录；进阶用户可配置自定义适配器。',
  ),
  ServerSpec(
    kind: ServerKind.kinoflow, label: 'KinoFlow', defaultPort: '8096', defaultScheme: 'http',
    authMode: ServerAuthMode.either, brandText: 'K', brandColor: 0xFFE64980, group: 'NAS 影视中心',
    summary: 'KinoFlow（需 Emby/Jellyfin 兼容接口）',
    help: 'KinoFlow 若提供 Emby/Jellyfin 兼容接口可直接填写地址与账号（或 API 密钥）；否则请使用 WebDAV / AList。',
  ),
  ServerSpec(
    kind: ServerKind.other, label: '其他 / 兼容服务', defaultPort: '8096', defaultScheme: 'http',
    authMode: ServerAuthMode.either, brandText: '…', brandColor: 0xFF6B7280, group: 'NAS 影视中心',
    summary: '其他兼容 Emby API 的影视服务',
    help: '按服务端实际端口与协议填写；若探测不到 Emby/Jellyfin/Plex 标识，可改用 WebDAV 或 AList。',
  ),
  ServerSpec(
    kind: ServerKind.custom, label: '自定义适配器（高级）', defaultPort: '8096', defaultScheme: 'http',
    authMode: ServerAuthMode.password, brandText: '{}', brandColor: 0xFF0EA5A0, group: '高级',
    summary: '用 JSON 描述接口映射，接入私有/小众媒体服务器',
    help: '在下方填写适配器 JSON：描述登录接口、库列表、条目列表、播放地址与海报地址模板。变量：{{username}} {{password}} {{token}} {{libraryId}} {{itemId}} {{base}}，加 |url 做 URL 编码。这是声明式 HTTP 映射，不执行脚本。',
  ),
];

const serverPickGroups = <String, List<ServerKind>>{
  '主流媒体服务器': [ServerKind.emby, ServerKind.jellyfin, ServerKind.plex],
  'NAS 影视中心': [ServerKind.fnos, ServerKind.ugnas, ServerKind.zspace, ServerKind.kinoflow, ServerKind.other],
  '高级': [ServerKind.custom],
};

ServerSpec serverSpecOf(ServerKind kind) =>
    serverSpecs.firstWhere((s) => s.kind == kind, orElse: () => serverSpecs[1]);

/// 清理自动命名残留：去掉「名称 · https://...」或「名称 · host」尾巴、纯 URL 置空（与 Web cleanServerName 一致）。
/// 保留中文、emoji 与特殊字符，不按字节截断。
String cleanServerName(String name) {
  var out = name.trim();
  if (out.isEmpty) return '';
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(out)) return '';
  out = out.replaceFirst(RegExp(r'\s*[·\-–—|]\s*https?://\S+.*$', caseSensitive: false), '').trim();
  out = out.replaceFirst(
      RegExp(r'\s*[·\-–—|]\s*(?:[a-z0-9-]+\.)+[a-z]{2,}(?::\d+)?(?:/\S*)?$', caseSensitive: false), '').trim();
  out = out.replaceFirst(RegExp(r'[·\-–—|]\s*$'), '').trim();
  return out;
}

bool _isEmojiRune(int c) {
  return (c >= 0x1F000 && c <= 0x1FAFF) || (c >= 0x2600 && c <= 0x27BF) ||
      (c >= 0x2190 && c <= 0x21FF) || (c >= 0x2300 && c <= 0x23FF) ||
      (c >= 0x25A0 && c <= 0x25FF) || (c >= 0x2B00 && c <= 0x2BFF) ||
      c == 0xFE0F || c == 0x200D || c == 0x20E3 || (c >= 0xE0020 && c <= 0xE007F);
}

/// 服务器名称归一化键：仅用于判断旧缓存名与服务器最新名是否只差 emoji / 大小写 / 空白 / 分隔符。
/// 例：这只猫emby ↔ 这只猫🐱Emby → 相同键（应更新为服务器最新写法）。
String normalizeServerNameKey(String name) {
  final sb = StringBuffer();
  for (final r in name.trim().runes) {
    if (_isEmojiRune(r)) continue;
    final ch = String.fromCharCode(r).toLowerCase();
    if (RegExp(r'[\s·\-–—|_/\\]').hasMatch(ch)) continue;
    sb.write(ch);
  }
  return sb.toString();
}

/// 旧名与服务器最新名是否只差表情 / 大小写 / 分隔符
bool isStaleServerName(String cur, String latest) {
  final a = cur.trim(), b = latest.trim();
  if (a.isEmpty || b.isEmpty || a == b) return false;
  final ka = normalizeServerNameKey(a), kb = normalizeServerNameKey(b);
  return ka.isNotEmpty && ka == kb;
}

/// 服务器最新名称是否应覆盖当前 name：空名 / 默认标签 / 旧自动名 / 等于上一次 serverName / 仅表情大小写差异。
String resolveServerName({
  required String currentName,
  required ServerKind kind,
  String? previousServerName,
  required String latestServerName,
}) {
  final latest = latestServerName.trim();
  if (latest.isEmpty) return currentName;
  final cur = currentName.trim();
  final label = serverSpecOf(kind).label;
  final prev = (previousServerName ?? '').trim();
  final auto = cur.isEmpty || cur == label || cur.startsWith('$label · ') || cleanServerName(cur) != cur ||
      (prev.isNotEmpty && cur == prev) || isStaleServerName(cur, latest);
  return auto ? latest : currentName;
}

String serverDisplayName(MediaServer ms) {
  final clean = cleanServerName(ms.name);
  final srv = (ms.serverName ?? '').trim();
  final label = serverSpecOf(ms.kind).label;
  if (srv.isNotEmpty && (clean.isEmpty || clean == label || isStaleServerName(clean, srv))) return srv;
  return clean.isNotEmpty ? clean : label;
}

String serverBaseUrl(MediaServer ms) => joinHostPort(ms.host, ms.port, ms.scheme, ms.path);

/// 地址拼接（与 Web storageCatalog.joinHostPort 一致）
String joinHostPort(String host, Object port, String scheme, [String? path]) {
  final h = host.trim().replaceFirst(RegExp(r'^https?://', caseSensitive: false), '').replaceAll(RegExp(r'/+$'), '');
  final p = '$port'.trim();
  final suffix = (path == null || path.isEmpty) ? '' : '/' + path.replaceAll(RegExp(r'^/+|/+$'), '');
  return '$scheme://$h${p.isEmpty ? '' : ':$p'}$suffix';
}

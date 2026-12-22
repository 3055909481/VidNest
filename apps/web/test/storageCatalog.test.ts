import test from 'node:test'
import assert from 'node:assert/strict'
import {
  KIND_SPECS, KIND_GROUPS, CLOUD_PROVIDERS, SERVER_SPECS, SERVER_FIELDS,
  specOf, visibleFields, defaultsOf, validateFields, serverSpecOf, serverDisplayName, normalizeUrl, joinHostPort, parseServerAddress,
  applyServerName, isStaleServerName, normalizeServerNameKey, serverNameApplied,
} from '../src/storageCatalog.ts'

test('目录覆盖截图中的三个分组且 kind 唯一', () => {
  assert.deepEqual([...KIND_GROUPS], ['本地存储', '网络存储', '云盘存储'])
  const kinds = KIND_SPECS.map((s) => s.kind)
  assert.equal(new Set(kinds).size, kinds.length)
  for (const g of KIND_GROUPS) assert.ok(KIND_SPECS.some((s) => s.group === g), `missing ${g}`)
  assert.ok(KIND_SPECS.some((s) => s.kind === 'webdav'))
  assert.ok(KIND_SPECS.some((s) => s.kind === 'alist'))
  assert.ok(KIND_SPECS.some((s) => s.kind === 'smb'))
  assert.ok(KIND_SPECS.some((s) => s.kind === 'cloud'))
})

test('主流网盘与影视服务器都有配置入口', () => {
  for (const p of ['aliyun', 'baidu', 'quark', '115', 'onedrive', 'plex', 'google_drive']) {
    // 网盘 provider 在 cloud 字段中；服务器类型在 SERVER_SPECS 中
    assert.ok(CLOUD_PROVIDERS.some((x) => x.value === p) || SERVER_SPECS.some((x) => x.kind === p), `missing ${p}`)
  }
  for (const k of ['emby', 'jellyfin', 'plex'] as const) {
    assert.ok(SERVER_SPECS.some((s) => s.kind === k), `missing server ${k}`)
  }
  assert.ok(SERVER_FIELDS.some((f) => f.key === 'token'))
  assert.ok(SERVER_FIELDS.some((f) => f.key === 'path'))
})

test('每个必填字段都有示例或帮助，避免用户不知道怎么填', () => {
  for (const spec of KIND_SPECS) {
    assert.ok(spec.help.length > 20, `${spec.kind} 缺少配置说明`)
    for (const f of spec.fields.filter((x) => x.required)) {
      assert.ok(f.help || f.placeholder, `${spec.kind}.${f.key} 缺少填写提示`)
    }
  }
})

test('网盘默认不需手填 Cookie，只有手动模式才出现凭据字段', () => {
  const cloud = specOf('cloud')!
  const defaults = defaultsOf(cloud)
  assert.equal(defaults.auth_method, 'client')
  const friendly = visibleFields(cloud, { ...defaults, provider: 'quark' })
  assert.ok(!friendly.some((f) => f.key === 'cookie'))
  assert.ok(friendly.some((f) => f.key === 'auth_method'))
  // 手动模式 + 具体网盘 才显示对应凭据
  const quark = visibleFields(cloud, { ...defaults, provider: 'quark', auth_method: 'manual' })
  assert.ok(quark.some((f) => f.key === 'cookie'))
  assert.ok(!quark.some((f) => f.key === 'username'))
  const pikpak = visibleFields(cloud, { ...defaults, provider: 'pikpak', auth_method: 'manual' })
  assert.ok(pikpak.some((f) => f.key === 'username'))
  assert.ok(pikpak.some((f) => f.key === 'password'))
  assert.ok(!pikpak.some((f) => f.key === 'cookie'))
})

test('表单默认值与校验', () => {
  assert.equal(defaultsOf(specOf('alist')!).path, '/')
  assert.equal(defaultsOf(specOf('smb')!).port, '445')
  const webdav = specOf('webdav')!
  assert.match(validateFields(webdav, {}) || '', /服务器地址/)
  assert.match(validateFields(webdav, { url: '192.168.1.10:5244/dav' }) || '', /http/)
  assert.match(validateFields(webdav, { url: 'http://[bad' }) || '', /格式/)
  assert.equal(validateFields(webdav, { url: 'http://192.168.1.10:5244/dav' }), null)
  assert.match(validateFields(specOf('smb')!, { host: 'smb://nas', share: 'media' }) || '', /smb:\/\//)
  assert.equal(defaultsOf(specOf('cloud')!).auth_method, 'client')
  assert.equal(validateFields(specOf('cloud')!, {}), null)
})

test('影视服务器默认端口/协议符合主流配置', () => {
  assert.equal(serverSpecOf('emby').defaultPort, '8096')
  assert.equal(serverSpecOf('emby').defaultScheme, 'http')
  assert.equal(serverSpecOf('jellyfin').defaultPort, '8096')
  assert.equal(serverSpecOf('plex').defaultPort, '32400')
  assert.equal(serverSpecOf('plex').authMode, 'token')
  assert.equal(serverSpecOf('unknown' as never).kind, 'other')
})

test('URL 拼装', () => {
  assert.equal(normalizeUrl('http://192.168.1.10:5244/dav/'), 'http://192.168.1.10:5244/dav')
  assert.equal(normalizeUrl('dav.example.com'), 'http://dav.example.com')
  assert.equal(joinHostPort('192.168.1.10', 8096, 'http'), 'http://192.168.1.10:8096')
  assert.equal(joinHostPort('https://emby.example.com', '8920', 'https', '/emby'), 'https://emby.example.com:8920/emby')
})

test('粘贴完整服务器地址自动识别协议 / 端口 / 反代路径', () => {
  assert.equal(parseServerAddress('192.168.1.10'), null)
  assert.equal(parseServerAddress('emby.example.com'), null)
  assert.deepEqual(parseServerAddress('https://ekzom.li'), {
    host: 'ekzom.li', scheme: 'https', port: '443', path: '',
  })
  assert.deepEqual(parseServerAddress('http://192.168.1.10:8096'), {
    host: '192.168.1.10', scheme: 'http', port: '8096', path: '',
  })
  assert.deepEqual(parseServerAddress('https://emby.example.com:8920/emby/'), {
    host: 'emby.example.com', scheme: 'https', port: '8920', path: '/emby',
  })
  assert.deepEqual(parseServerAddress('192.168.1.10:8096/jellyfin'), {
    host: '192.168.1.10', scheme: 'http', port: '8096', path: '/jellyfin',
  })
  assert.equal(parseServerAddress('ftp://x'), null)
})

test('服务器显示名去掉历史自动生成的网址', () => {
  assert.equal(serverDisplayName({ name: 'Emby - https://eb.zzm.li', kind: 'emby' }), 'Emby')
  assert.equal(serverDisplayName({ name: 'Emby · https://ekzom.li', kind: 'emby' }), 'Emby')
  assert.equal(serverDisplayName({ name: '这只猫🐱Emby', kind: 'emby' }), '这只猫🐱Emby')
  assert.equal(serverDisplayName({ name: '', kind: 'plex' }), 'Plex')
  assert.equal(serverDisplayName({ name: 'Emby · eb.zzm.li:8096', kind: 'emby' }), 'Emby')
  assert.equal(serverDisplayName({ name: '客厅 Emby · nas.local', kind: 'emby' }), '客厅 Emby')
  assert.equal(serverDisplayName({ name: 'https://eb.zzm.li', kind: 'emby' }), 'Emby')
})

test('服务器名称：旧缓存名与最新名只差 emoji / 大小写时更新为服务器最新写法', () => {
  assert.equal(normalizeServerNameKey('这只猫🐱Emby'), '这只猫emby')
  assert.equal(isStaleServerName('这只猫emby', '这只猫🐱Emby'), true)
  assert.equal(isStaleServerName('客厅 Emby', '客厅 Emby'), false)
  assert.equal(isStaleServerName('我的影院', '客厅 Emby'), false)
  const ms: { name: string; kind: 'emby'; serverName?: string } = { name: '这只猫emby', kind: 'emby' }
  assert.equal(applyServerName(ms, '这只猫🐱Emby'), true)
  assert.equal(ms.name, '这只猫🐱Emby')
  assert.equal(ms.serverName, '这只猫🐱Emby')
})

test('applyServerName：自动名 / 上一版 serverName 会更新，自定义名保留但记录最新 serverName', () => {
  const auto: { name: string; kind: 'emby'; serverName?: string } = { name: 'Emby · https://eb.zzm.li', kind: 'emby' }
  assert.equal(applyServerName(auto, '客厅 Emby'), true)
  assert.equal(auto.name, '客厅 Emby')
  const custom: { name: string; kind: 'emby'; serverName?: string } = { name: '我的私人影院', kind: 'emby', serverName: '旧服务器名' }
  assert.equal(applyServerName(custom, '新服务器名'), true)
  assert.equal(custom.name, '我的私人影院')
  assert.equal(custom.serverName, '新服务器名')
  // 当前名等于上一版 serverName（服务器改名跟随）→ 更新
  const renamed: { name: string; kind: 'emby'; serverName?: string } = { name: '旧服务器名', kind: 'emby', serverName: '旧服务器名' }
  assert.equal(applyServerName(renamed, '新服务器名'), true)
  assert.equal(renamed.name, '新服务器名')
  assert.equal(applyServerName({ name: 'x', kind: 'emby' }, ''), false)
  assert.equal(applyServerName({ name: '同款', kind: 'emby', serverName: '同款' }, '同款'), false)
})

test('serverDisplayName：已保存的 serverName 可纠正旧缓存名 / 空名，自定义名仍优先', () => {
  assert.equal(serverDisplayName({ name: '这只猫emby', kind: 'emby', serverName: '这只猫🐱Emby' }), '这只猫🐱Emby')
  assert.equal(serverDisplayName({ name: '', kind: 'emby', serverName: '这只猫🐱Emby' }), '这只猫🐱Emby')
  assert.equal(serverDisplayName({ name: '我的影院', kind: 'emby', serverName: '这只猫🐱Emby' }), '我的影院')
})

test('serverNameApplied：云同步覆盖旧名 / 名称未生效时判定为 false，可触发重新同步', () => {
  // 未记录 serverName → 未生效
  assert.equal(serverNameApplied({ name: '我的影院', kind: 'emby' }, '客厅 Emby'), false)
  // 自定义名 + 已记录最新 serverName → 已生效（保持自定义名）
  const custom: { name: string; kind: 'emby'; serverName?: string } = { name: '我的影院', kind: 'emby' }
  applyServerName(custom, '客厅 Emby')
  assert.equal(custom.name, '我的影院')
  assert.equal(serverNameApplied(custom, '客厅 Emby'), true)
  // 自动名已更新为最新 → 已生效
  assert.equal(serverNameApplied({ name: '客厅 Emby', kind: 'emby', serverName: '客厅 Emby' }, '客厅 Emby'), true)
  // serverName 是最新但 name 还是旧缓存名（如被云同步覆盖）→ 未生效，需再次回填
  assert.equal(serverNameApplied({ name: '这只猫emby', kind: 'emby', serverName: '这只猫🐱Emby' }, '这只猫🐱Emby'), false)
  // 云端记录的是旧 serverName → 未生效
  assert.equal(serverNameApplied({ name: '客厅 Emby', kind: 'emby', serverName: '旧名字' }, '客厅 Emby'), false)
})

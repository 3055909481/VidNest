import test from 'node:test'
import assert from 'node:assert/strict'
import {
  detectProtocol, probePaths, protocolLabel, privateProtocolHint, parseRetryAfter,
  cooldownRemaining, rateLimitMessage, protocolFamily, PRIVATE_KINDS,
} from '../src/serverProtocol.ts'
import { embyAuthHeader, embyAuthorization } from '../src/identity.ts'

test('识别 Emby / Jellyfin 的免鉴权响应', () => {
  const jelly = detectProtocol('jellyfin', JSON.stringify({
    ServerName: 'Home', Version: '10.9.1', ProductName: 'Jellyfin Server', Id: 'abc',
  }))
  assert.equal(jelly?.protocol, 'jellyfin')
  assert.equal(jelly?.product, 'Jellyfin Server')
  assert.equal(jelly?.version, '10.9.1')
  assert.equal(jelly?.serverName, 'Home')
  assert.equal(jelly?.compat, false)

  const emby = detectProtocol('emby', JSON.stringify({ ServerName: 'NAS', Version: '4.8.0.0', Id: 'x' }))
  assert.equal(emby?.protocol, 'emby')
  assert.equal(emby?.product, 'Emby Server')
  assert.equal(emby?.compat, false)
})

test('私有品牌通过兼容接口接入时标记 compat', () => {
  const body = JSON.stringify({ ServerName: 'fnOS', Version: '10.9', ProductName: 'Jellyfin Server', Id: 'x' })
  const info = detectProtocol('fnos', body)
  assert.equal(info?.protocol, 'jellyfin')
  assert.equal(info?.compat, true)
  const ugnas = detectProtocol('ugnas', JSON.stringify({ ServerName: 'UGREEN', Version: '4.8', Id: 'x' }))
  assert.equal(ugnas?.protocol, 'emby')
  assert.equal(ugnas?.compat, true)
  assert.ok(PRIVATE_KINDS.includes('zspace'))
})

test('识别 Plex 的 XML 响应与无效输入', () => {
  const plex = detectProtocol('plex', '<MediaContainer size="0" friendlyName="MyPlex" version="1.40.0"></MediaContainer>')
  assert.equal(plex?.protocol, 'plex')
  assert.equal(plex?.version, '1.40.0')
  assert.equal(plex?.serverName, 'MyPlex')
  assert.equal(detectProtocol('emby', '', 200), null)
  assert.equal(detectProtocol('emby', 'not json', 200), null)
  assert.equal(detectProtocol('emby', JSON.stringify({ ServerName: 'X', Version: '1' }), 401), null)
  assert.equal(detectProtocol('emby', JSON.stringify({ hello: 'world' })), null)
})

test('探测路径与协议标签', () => {
  assert.deepEqual(probePaths('emby'), ['/System/Info/Public'])
  assert.deepEqual(probePaths('plex'), ['/identity'])
  assert.equal(probePaths('fnos').length, 3)
  assert.ok(probePaths('zip').length === 1)
  assert.equal(protocolLabel('jellyfin'), 'Jellyfin 协议')
  assert.equal(protocolLabel('custom'), '自定义适配器')
  assert.equal(protocolLabel(undefined), '未识别协议')
})

test('私有协议引导包含具体操作路径', () => {
  assert.match(privateProtocolHint('ugnas'), /媒体服务器/)
  assert.match(privateProtocolHint('ugnas'), /9443/)
  assert.match(privateProtocolHint('fnos'), /Jellyfin|兼容/)
  assert.match(privateProtocolHint('zspace'), /SMB|WebDAV/)
  assert.match(privateProtocolHint('kinoflow'), /自定义适配器/)
  assert.match(privateProtocolHint('other'), /自定义适配器/)
})

test('Retry-After 解析与冷却计算', () => {
  const now = 1_700_000_000_000
  assert.equal(parseRetryAfter('30', now), now + 30_000)
  assert.equal(parseRetryAfter('9999', now), now + 600_000) // 上限 10 分钟
  assert.equal(parseRetryAfter(undefined, now), now + 10_000)
  assert.equal(parseRetryAfter('garbage', now), now + 10_000)
  const date = new Date(now + 45_000).toUTCString()
  const parsed = parseRetryAfter(date, now)
  assert.ok(parsed >= now + 40_000 && parsed <= now + 50_000)
  assert.equal(cooldownRemaining(now + 12_001, now), 13)
  assert.equal(cooldownRemaining(now - 1, now), 0)
  assert.match(rateLimitMessage('emby', 25), /25 秒/)
  assert.match(rateLimitMessage('emby', 25), /风控/)
  assert.doesNotMatch(rateLimitMessage('other', 5), /风控/)
})

test('协议族分派：custom 优先，其次 Plex，其余 Emby 族', () => {
  assert.equal(protocolFamily({ kind: 'emby' }), 'emby')
  assert.equal(protocolFamily({ kind: 'fnos' }), 'emby')
  assert.equal(protocolFamily({ kind: 'plex' }), 'plex')
  assert.equal(protocolFamily({ kind: 'custom' }), 'custom')
  assert.equal(protocolFamily({ kind: 'other', adapter: {} }), 'custom')
})

test('Emby/Jellyfin 授权头带 Client/Device/DeviceId/Version/Token', () => {
  const h = embyAuthHeader('TOKEN123')
  assert.match(h, /^MediaBrowser Client="VidHub", Device="VidHub", DeviceId="VidHub-Web", Version="1\.0\.0", Token="TOKEN123"$/)
  assert.match(embyAuthorization(), /DeviceId="VidHub-Web"/)
  assert.ok(!embyAuthorization().includes('Token='))
})

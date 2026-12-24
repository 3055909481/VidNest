import test from 'node:test'
import assert from 'node:assert/strict'
import { compareSemver, isNewerVersion, APP_VERSION, RELEASES_URL, parseUpdateManifest, assetDownloadUrls, isMandatoryUpdate } from '../src/update.ts'

test('版本比较：忽略 v 前缀与预发布后缀', () => {
  assert.equal(compareSemver('v1.5.0', '1.5.0'), 0)
  assert.equal(compareSemver('1.6.0', '1.5.9'), 1)
  assert.equal(compareSemver('1.4.0', '1.5.0'), -1)
  assert.equal(compareSemver('1.5.0', '1.5'), 0)
  assert.equal(compareSemver('1.5.0-beta.1', '1.5.0'), 0)
  assert.equal(compareSemver('2.0', '1.99.99'), 1)
})

test('是否为新版本', () => {
  assert.equal(isNewerVersion('v1.5.0', 'v1.6.0'), true)
  assert.equal(isNewerVersion('v1.5.0', 'v1.5.0'), false)
  assert.equal(isNewerVersion('dev', 'v1.5.0'), false) // 开发版不提示升级
  assert.equal(isNewerVersion('v1.6.0', 'v1.5.0'), false)
})

test('常量可用', () => {
  assert.equal(typeof APP_VERSION, 'string')
  assert.ok(APP_VERSION.length > 0)
  assert.ok(RELEASES_URL.startsWith('https://github.com/'))
})

test('parseUpdateManifest：解析统一清单并校验必填字段', () => {
  const m = parseUpdateManifest({
    schema: 1,
    tag: 'v1.26.22',
    version: '1.26.22',
    notes: '更新说明',
    min_supported_version: '1.20.0',
    platforms: {
      'windows-x86_64': { kind: 'nsis', url: 'https://github.com/x/setup.exe', mirrors: ['https://cdn.example.com/setup.exe'], size: 100, sha256: 'aa' },
      web: { build_id: 'v1.26.22' },
    },
  })
  assert.equal(m.tag, 'v1.26.22')
  assert.equal(m.version, '1.26.22')
  assert.equal(m.notes, '更新说明')
  assert.equal(m.platforms['windows-x86_64'].size, 100)
  assert.equal(isMandatoryUpdate(m, '1.19.9'), true)
  assert.equal(isMandatoryUpdate(m, '1.20.0'), false)
  assert.equal(isMandatoryUpdate(m, '1.26.21'), false)
  assert.throws(() => parseUpdateManifest({ version: '1.0.0', platforms: {} }), /缺少版本标签/)
  assert.throws(() => parseUpdateManifest({ tag: 'v1.0.0' }), /缺少版本号/)
  assert.throws(() => parseUpdateManifest({ tag: 'v1.0.0', version: '1.0.0' }), /缺少平台信息/)
  assert.throws(() => parseUpdateManifest(null), /格式无效/)
})

test('assetDownloadUrls：CDN 主地址与 GitHub 镜像回退去重、过滤非 http', () => {
  const urls = assetDownloadUrls({
    url: 'https://cdn.example.com/v1.26.22/app.apk',
    mirrors: ['https://github.com/3055909481/VidNest/releases/download/v1.26.22/app.apk', 'https://cdn.example.com/v1.26.22/app.apk', 'ftp://bad', ''],
  })
  assert.deepEqual(urls, [
    'https://cdn.example.com/v1.26.22/app.apk',
    'https://github.com/3055909481/VidNest/releases/download/v1.26.22/app.apk',
  ])
  assert.deepEqual(assetDownloadUrls({ url: '' }), [])
})

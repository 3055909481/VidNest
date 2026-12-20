import test from 'node:test'
import assert from 'node:assert/strict'
import { compareSemver, isNewerVersion, APP_VERSION, RELEASES_URL } from '../src/update.ts'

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

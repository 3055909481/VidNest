import test from 'node:test'
import assert from 'node:assert/strict'
import {
  normalizeServerUrl, resolveApiOrigin, configuredServerUrl, saveServerUrl,
  SERVER_URL_KEY, DEFAULT_TAURI_URL,
} from '../src/serverUrl.ts'

test('服务端地址规范化', () => {
  assert.equal(normalizeServerUrl(''), '')
  assert.equal(normalizeServerUrl('192.168.1.10:8080'), 'http://192.168.1.10:8080')
  assert.equal(normalizeServerUrl('https://nas.example.com/'), 'https://nas.example.com')
  assert.equal(normalizeServerUrl('http://127.0.0.1:8080///'), 'http://127.0.0.1:8080')
  assert.equal(normalizeServerUrl('ftp://x'), '')
  assert.equal(normalizeServerUrl('file:///etc/passwd'), '')
  assert.equal(normalizeServerUrl('http://'), '')
  assert.equal(normalizeServerUrl('bad-url'), 'http://bad-url')
})

test('优先级：用户配置 > 构建期变量 > Tauri 默认 > 同源', () => {
  assert.equal(resolveApiOrigin('', true, 'http://192.168.1.10:8080'), 'http://192.168.1.10:8080')
  assert.equal(resolveApiOrigin('http://env:8080', true, ''), 'http://env:8080')
  assert.equal(resolveApiOrigin('', true, ''), DEFAULT_TAURI_URL)
  assert.equal(resolveApiOrigin('', false, ''), '')
  assert.equal(resolveApiOrigin('ftp://bad', false, ''), '')
})

test('本地存储读写', () => {
  const mem = new Map<string, string>()
  ;(globalThis as unknown as { localStorage: unknown }).localStorage = {
    getItem: (k: string) => mem.get(k) ?? null,
    setItem: (k: string, v: string) => { mem.set(k, v) },
    removeItem: (k: string) => { mem.delete(k) },
  }
  assert.equal(configuredServerUrl(), '')
  assert.equal(saveServerUrl('192.168.1.50:8080'), 'http://192.168.1.50:8080')
  assert.equal(configuredServerUrl(), 'http://192.168.1.50:8080')
  assert.equal(mem.get(SERVER_URL_KEY), 'http://192.168.1.50:8080')
  assert.equal(saveServerUrl(''), '')
  assert.equal(configuredServerUrl(), '')
})

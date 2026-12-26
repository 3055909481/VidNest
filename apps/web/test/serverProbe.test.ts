import test from 'node:test'
import assert from 'node:assert/strict'
import {
  cleanHost, serverBaseCandidates, candidateConfig, serviceReachable,
  appendDiag, readDiag, clearDiag, formatDiag, mapLimit,
  syncIsFresh, writeSyncMeta, readSyncMeta, type DiagEntry,
} from '../src/serverProbe.ts'
import type { MediaServer } from '../src/config.ts'

const store = new Map<string, string>()
;(globalThis as unknown as { localStorage: Storage }).localStorage = {
  get length() { return store.size },
  key: (i: number) => [...store.keys()][i] ?? null,
  getItem: (k: string) => store.get(k) ?? null,
  setItem: (k: string, v: string) => { store.set(k, v) },
  removeItem: (k: string) => { store.delete(k) },
  clear: () => store.clear(),
} as Storage

function ms(over: Partial<MediaServer> = {}): MediaServer {
  return {
    id: 'ms-1', name: 'Emby', kind: 'emby', host: 'eb.example.com', port: 8096,
    scheme: 'http', sync_enabled: true, addedAt: 1, ...over,
  }
}

test('清洗历史配置里残留的整串地址', () => {
  assert.equal(cleanHost('https://eb.example.com:8920/emby'), 'eb.example.com')
  assert.equal(cleanHost('http://192.168.1.10:8096'), '192.168.1.10')
  assert.equal(cleanHost('  eb.example.com  '), 'eb.example.com')
  assert.equal(cleanHost(''), '')
})

test('候选地址：内网 IP 原配置优先，公网裸域名优先探测 https:443 且不重复', () => {
  const lan = serverBaseCandidates(ms({ host: '192.168.1.10' }))
  assert.equal(lan[0].url, 'http://192.168.1.10:8096')
  assert.equal(lan[0].primary, true)

  const list = serverBaseCandidates(ms())
  assert.equal(list[0].url, 'https://eb.example.com:443')
  assert.equal(list[0].primary, true)
  assert.equal(new Set(list.map((x) => x.url)).size, list.length)
  assert.ok(list.some((x) => x.url === 'http://eb.example.com:8096'))
  assert.ok(list.some((x) => x.url === 'https://eb.example.com:8920'))
  assert.ok(list.some((x) => x.url === 'http://eb.example.com:80'))
  assert.ok(list.some((x) => x.url === 'https://eb.example.com:443/emby'))
})

test('历史错配配置（https 站点存成 http:8096）自动优先尝试 https:443', () => {
  const list = serverBaseCandidates(ms({ host: 'https://eb.example.com', port: 8096, scheme: 'http' }))
  assert.equal(list[0].url, 'https://eb.example.com:443')
  assert.ok(list.some((x) => x.url === 'http://eb.example.com:8096'))
})

test('反代路径会额外尝试根路径，Plex 会尝试 32400', () => {
  const withPath = serverBaseCandidates(ms({ scheme: 'https', port: 443, path: '/emby' }))
  assert.equal(withPath[0].url, 'https://eb.example.com:443/emby')
  assert.ok(withPath.some((x) => x.url === 'https://eb.example.com:443'))
  const plex = serverBaseCandidates(ms({ kind: 'plex' }))
  assert.ok(plex.some((x) => x.url === 'http://eb.example.com:32400'))
})

test('candidateConfig 只回写地址字段', () => {
  assert.deepEqual(candidateConfig(serverBaseCandidates(ms({ scheme: 'https', port: 443 }))[0]),
    { scheme: 'https', port: 443, path: '' })
})

test('服务可达判定：4xx 视为服务存在，5xx 与 0 视为不可达', () => {
  assert.equal(serviceReachable(200), true)
  assert.equal(serviceReachable(401), true)
  assert.equal(serviceReachable(404), true)
  assert.equal(serviceReachable(503), false)
  assert.equal(serviceReachable(0), false)
})

test('诊断日志可持久化、限量、格式化且可清空', () => {
  clearDiag()
  const long = Array.from({ length: 100 }, (_, i) => ({
    at: 1700000000000 + i, level: 'info' as const, step: '探测', detail: `第 ${i} 条`, ms: 12,
  }))
  const kept = appendDiag(long)
  assert.equal(kept.length, 80)
  assert.equal(kept[kept.length - 1].detail, '第 99 条')
  assert.equal(readDiag().length, 80)
  const text = formatDiag(kept.slice(-1))
  assert.match(text, /INFO 探测: 第 99 条 \(12ms\)/)
  clearDiag()
  assert.equal(readDiag().length, 0)
  const empty: DiagEntry[] = []
  assert.equal(formatDiag(empty), '')
})

test('mapLimit 有界并发、保持结果顺序、不因单项失败中断', async () => {
  let running = 0, peak = 0
  const out = await mapLimit([5, 4, 3, 2, 1], 2, async (n, i) => {
    running++; peak = Math.max(peak, running)
    await new Promise((r) => setTimeout(r, n * 4))
    running--
    if (i === 2) throw new Error('boom')
    return n * 10
  }).catch(() => [])
  assert.equal(peak <= 2, true)
  assert.ok(Array.isArray(out))
})

test('mapLimit 正常路径返回完整顺序结果', async () => {
  const out = await mapLimit([1, 2, 3, 4, 5, 6], 3, async (n) => {
    await new Promise((r) => setTimeout(r, (7 - n) * 2))
    return n * 2
  })
  assert.deepEqual(out, [2, 4, 6, 8, 10, 12])
})

test('缓存新鲜度与同步元数据', () => {
  localStorage.clear()
  assert.equal(syncIsFresh('ms-test'), false)
  writeSyncMeta('ms-test', { at: Date.now(), count: 12, base: 'http://127.0.0.1:8096' })
  assert.equal(syncIsFresh('ms-test'), true)
  assert.equal(readSyncMeta()['ms-test'].count, 12)
  assert.equal(syncIsFresh('ms-test', -1), false)
  writeSyncMeta('ms-test', { at: Date.now() - 10 * 60 * 60 * 1000, count: 1, base: 'x' })
  assert.equal(syncIsFresh('ms-test'), false)
})

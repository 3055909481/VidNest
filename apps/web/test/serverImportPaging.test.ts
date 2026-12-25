import { test } from 'node:test'
import assert from 'node:assert/strict'
import http from 'node:http'
import { build } from 'esbuild'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { pathToFileURL } from 'node:url'

// 通过 esbuild 把源码模块打成一个临时 bundle 后导入（解决源码内部无后缀 import 在 Node 原生 ESM 下不可解析的问题），
// 保证测试直接调用项目真实的 importServerLibrary / serverItems 源码逻辑
const cacheRoot = path.resolve('node_modules/.cache')
fs.mkdirSync(cacheRoot, { recursive: true })
const tmp = fs.mkdtempSync(path.join(cacheRoot, 'vn-paging-test-'))
const entryFile = path.join(tmp, 'entry.ts')
// entry.ts 位于 node_modules/.cache/<tmp>/，相对回溯三级到达 apps/web，再进 src
fs.writeFileSync(entryFile, `export { serverItems } from '../../../src/connectors.ts'; export { importServerLibrary } from '../../../src/serverLibrary.ts';`)
const outFile = path.join(tmp, 'bundle.mjs')
await build({ entryPoints: [entryFile], bundle: true, format: 'esm', platform: 'node', outfile: outFile, logLevel: 'silent', external: ['@tauri-apps/plugin-http'] })
const { serverItems, importServerLibrary } = await import(pathToFileURL(outFile).href)
import type { MediaServer } from '../src/config.ts'

function listen(srv: http.Server): Promise<number> {
  return new Promise((r) => srv.listen(0, '127.0.0.1', () => r((srv.address() as { port: number }).port)))
}
function close(srv: http.Server): Promise<void> {
  return new Promise((r) => srv.close(() => r()))
}

test('导入分页可靠性：503 不触发整台服务器冷却，第 2 页瞬时 503 自动重试后整库 440 条全部拉齐', async () => {
  let p2Calls = 0
  const limits: string[] = []
  const srv = http.createServer((req, res) => {
    const u = new URL(req.url || '/', 'http://localhost')
    res.setHeader('Content-Type', 'application/json')
    const send = (code: number, obj: unknown, headers: Record<string, string> = {}) => {
      for (const [k, v] of Object.entries(headers)) res.setHeader(k, v)
      res.statusCode = code
      res.end(JSON.stringify(obj))
    }
    if (u.pathname === '/System/Info/Public' || u.pathname === '/System/Info') return send(200, { ServerName: 'Mock', Version: '4.8' })
    if (u.pathname === '/Library/MediaFolders') {
      return send(200, { Items: [{ Id: 'A', Name: '电影库' }, { Id: 'B', Name: '剧集库' }] })
    }
    if (u.pathname === '/Items') {
      if (u.searchParams.get('IncludeItemTypes') === 'Series') return send(200, { Items: [], TotalRecordCount: 0 })
      const pid = u.searchParams.get('ParentId') || ''
      const limit = Number(u.searchParams.get('Limit') || 0)
      const start = Number(u.searchParams.get('StartIndex') || 0)
      limits.push(String(limit))
      const total = pid === 'A' ? 360 : pid === 'B' ? 80 : 0
      const sliceStart = Math.min(start, total)
      const count = Math.max(0, Math.min(limit, total - sliceStart))
      if (pid === 'A' && start === 150) {
        p2Calls++
        if (p2Calls === 1) return send(503, { error: 'gateway busy' }, { 'Retry-After': '30' })
      }
      const items = Array.from({ length: count }, (_, i) => ({
        Id: `${pid}-${sliceStart + i}`, Type: pid === 'A' ? 'Movie' : 'Episode', Name: `片${sliceStart + i}`,
        SeriesName: pid === 'A' ? undefined : '剧集名', SeriesId: pid === 'A' ? undefined : 'show-1',
        Path: `/m/${pid}-${sliceStart + i}.mp4`, Genres: ['动作'], IndexNumber: sliceStart + i + 1, ParentIndexNumber: 1,
      }))
      return send(200, { Items: items, TotalRecordCount: total })
    }
    send(200, {})
  })
  const port = await listen(srv)
  try {
    const ms: MediaServer = {
      id: 'srv-mock-paging', name: 'MockEmby', kind: 'emby', host: '127.0.0.1', port, scheme: 'http',
      token: 'tok-test', auth_mode: 'token', sync_enabled: true, addedAt: 1,
    }
    const r = await importServerLibrary(ms)
    assert.equal(r.errors.length, 0, '两个库都不应失败：' + r.errors.join(';'))
    assert.equal(r.items.length, 440, 'A 库 360 条 + B 库 80 条应全部拉齐（第 2 页 503 后重试恢复且不被冷却拦截）')
    assert.ok(p2Calls === 2, '第 2 页应请求 2 次（首次 503 + 重试成功）')
    assert.ok(limits.every((l) => Number(l) === 150 || Number(l) === 300), '分页大小应使用小页 150（Series 补全 300）')
    // 再次拉取 B 库应依然正常返回（证明 503 没有把服务器写入冷却黑名单）
    const again = await serverItems(ms, 'tok-test', 'B')
    assert.equal(again.length, 80)
  } finally {
    await close(srv)
  }
})

test('429 限流仍写入冷却并阻止冷却期内继续打服务器', async (t) => {
  t.after(() => { try { fs.rmSync(tmp, { recursive: true, force: true }) } catch {} })
  let calls = 0
  const srv = http.createServer((_req, res) => {
    calls++
    res.statusCode = 429
    res.setHeader('Content-Type', 'application/json')
    res.setHeader('Retry-After', '5')
    res.end('{"error":"too many"}')
  })
  const port = await listen(srv)
  try {
    const ms: MediaServer = {
      id: 'srv-mock-429', name: 'Mock429', kind: 'emby', host: '127.0.0.1', port, scheme: 'http',
      token: 'tok-429', sync_enabled: true, addedAt: 1,
    }
    await assert.rejects(() => serverItems(ms, 'tok-429', 'A'))
    const callsAfterFirst = calls
    await assert.rejects(() => serverItems(ms, 'tok-429', 'A'))
    assert.equal(calls, callsAfterFirst, '429 冷却期内不应再发出 HTTP 请求')
  } finally {
    await close(srv)
  }
})

test('serverItems 导入过滤：合集 BoxSet 非影视实体不计入电影列表', async (t) => {
  t.after(() => { try { fs.rmSync(tmp, { recursive: true, force: true }) } catch {} })
  const srv = http.createServer((_req, res) => {
    res.setHeader('Content-Type', 'application/json')
    res.end(JSON.stringify({ Items: [
      { Id: 'box1', Type: 'BoxSet', Name: '合集盒' },
      { Id: 'm1', Type: 'Movie', Name: '真电影' },
      { Id: 'm2', Type: 'Movie', Name: '真电影2' },
    ], TotalRecordCount: 3 }))
  })
  const port = await listen(srv)
  try {
    const ms: MediaServer = { id: 'srv-boxset-filter', name: 'B', kind: 'emby', host: '127.0.0.1', port, scheme: 'http', token: 'tok', sync_enabled: true, addedAt: 1 }
    const list = await serverItems(ms, 'tok', 'A')
    assert.equal(list.length, 2)
    assert.ok(list.every((v) => v.name !== '合集盒'))
  } finally { await close(srv) }
})

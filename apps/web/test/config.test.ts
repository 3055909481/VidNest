// 配置存储层单测：分片存储 + 配额降级，确保配额满时不再向用户抛原始 QuotaExceededError
import test from 'node:test'
import assert from 'node:assert/strict'
import type { LibraryItem } from '../src/config.ts'

const store = new Map<string, string>()
let quotaChars = 5_000_000
const events: Array<{ level?: number; message?: string; raw?: string }> = []

const used = () => {
  let n = 0
  for (const [k, v] of store) n += k.length + v.length
  return n
}

const memStorage = {
  get length() { return store.size },
  key: (i: number) => [...store.keys()][i] ?? null,
  getItem: (k: string) => store.get(k) ?? null,
  setItem: (k: string, v: string) => {
    const prev = store.get(k)?.length ?? 0
    if (used() - prev + k.length + v.length > quotaChars) {
      throw new Error(
        `QuotaExceededError: Failed to execute 'setItem' on 'Storage': Setting the value of '${k}' exceeded the quota.`,
      )
    }
    store.set(k, v)
  },
  removeItem: (k: string) => { store.delete(k) },
  clear: () => { store.clear() },
}
;(globalThis as unknown as { localStorage: unknown }).localStorage = memStorage
;(globalThis as unknown as { window: unknown }).window = {
  dispatchEvent: (e: { detail?: { level?: number; message?: string; raw?: string } }) => {
    if (e?.detail) events.push(e.detail)
    return true
  },
}

// window 需在 import api.ts（判断 isTauri）之前就绪，所以用动态导入
const { loadConfig, saveConfig, clearLocalCache, emptyConfig, compactIndex, storageStats, pickRicherItem } =
  await import('../src/config.ts')

const KEY = 'vidnest-client-config'
const PREFIX = 'vidnest-library-'

function makeItems(n: number, tag = 'x'): LibraryItem[] {
  return Array.from({ length: n }, (_, i) => ({
    id: `item-${tag}-${i}`,
    sourceId: 's1',
    path: `/media/${tag}/${i}.mkv`,
    name: `影片 ${i}`,
    size: 1000,
    kind: 'movie' as const,
    title: `影片标题 ${i}`,
    overview: '这是简介内容。'.repeat(12),
    poster: `http://nas.local:8096/Items/${i}/Images/Primary?tag=abcdef0123456789`,
    backdrop: `http://nas.local:8096/Items/${i}/Images/Backdrop?tag=abcdef0123456789`,
    cast: ['演员甲', '演员乙'],
    genres: ['动作', '科幻'],
    addedAt: i,
  }))
}

function reset(q = 5_000_000) {
  store.clear()
  events.length = 0
  quotaChars = q
}

test('主配置不内嵌媒体库，索引分片写入并可完整还原', () => {
  reset()
  const cfg = { ...emptyConfig(), library_index: makeItems(300) }
  cfg.file_sources = [{
    id: 'src1', name: 'NAS', kind: 'webdav', enabled: true, sync_enabled: true,
    folders: ['/Movies'], config: {}, createdAt: 1,
  }]
  const res = saveConfig(cfg)
  assert.equal(res.ok, true)
  assert.equal(res.truncated, false)
  assert.equal(res.libraryStored, 300)
  assert.equal(events.length, 0)

  const main = JSON.parse(store.get(KEY) || '{}')
  assert.deepEqual(main.library_index, [])
  assert.equal(main.file_sources.length, 1)

  const chunkKeys = [...store.keys()].filter((k) => k.startsWith(PREFIX))
  assert.ok(chunkKeys.length >= 2, '应拆成多个分片')

  const loaded = loadConfig()
  assert.equal(loaded.library_index.length, 300)
  assert.equal(loaded.library_index[299].id, 'item-x-299')
  assert.equal(loaded.library_index[0].cast, undefined, '分片仍使用裁剪后的索引')
  assert.equal(loaded.file_sources[0].name, 'NAS')

  const stats = storageStats()
  assert.ok(stats.total > 0)
  assert.ok(stats.items.some((x) => x.key.startsWith(PREFIX)))
})

test('旧版内嵌索引可读取，保存后平滑迁移为分片', () => {
  reset()
  const legacy = { ...emptyConfig(), library_index: makeItems(5, 'old') }
  store.set(KEY, JSON.stringify(legacy))

  const loaded = loadConfig()
  assert.equal(loaded.library_index.length, 5)
  assert.equal(loaded.library_index[0].id, 'item-old-0')

  const res = saveConfig({ ...loaded, library_index: makeItems(5, 'new') })
  assert.equal(res.ok, true)
  assert.deepEqual(JSON.parse(store.get(KEY) || '{}').library_index, [])
  assert.equal(loadConfig().library_index[0].id, 'item-new-0')
})

test('配额不足时逐级降级：不抛错、丢弃部分索引并给出中文提示', () => {
  reset(600_000)
  const cfg = { ...emptyConfig(), library_index: makeItems(1500, 'big') }
  let res: ReturnType<typeof saveConfig> | undefined
  assert.doesNotThrow(() => { res = saveConfig(cfg) })
  assert.ok(res)
  assert.equal(res.ok, true)
  assert.equal(res.truncated, true)
  assert.ok((res.libraryStored ?? 0) > 0 && (res.libraryStored ?? 0) < 1500)

  assert.ok(events.length >= 1, '降级时应派发一次提示事件')
  const ev = events[events.length - 1]
  assert.match(ev.message || '', /本地缓存已自动精简/)
  assert.ok(!/QuotaExceeded|setItem/.test(ev.message || ''), '提示文案不能直接暴露原始异常')
  assert.match(ev.raw || '', /QuotaExceeded/, '原始异常仅保留在 raw 供诊断')

  const loaded = loadConfig()
  assert.equal(loaded.library_index.length, res.libraryStored)
})

test('连主配置都写不进去时返回 ok:false 且绝不抛错', () => {
  reset(50)
  let res: ReturnType<typeof saveConfig> | undefined
  assert.doesNotThrow(() => { res = saveConfig({ ...emptyConfig(), library_index: makeItems(3) }) })
  assert.ok(res)
  assert.equal(res.ok, false)
  assert.equal(res.truncated, true)
  assert.ok(res.reason)
})

test('超过索引上限时截断并提示，不撑爆配额', () => {
  reset(20_000_000)
  const cfg = { ...emptyConfig(), library_index: makeItems(4500, 'huge') }
  const res = saveConfig(cfg)
  assert.equal(res.ok, true)
  assert.equal(res.truncated, true)
  assert.equal(res.libraryStored, 4000)
  assert.equal(loadConfig().library_index.length, 4000)
  assert.ok(events.some((e) => /本地缓存已自动精简/.test(e.message || '')))
})

test('清理缓存只移除可重建的媒体库分片与诊断，保留源和偏好', () => {
  reset()
  const cfg = { ...emptyConfig(), library_index: makeItems(50, 'clr') }
  cfg.preferences = { ...cfg.preferences, theme: 'light' }
  cfg.file_sources = [{
    id: 'src1', name: '本地', kind: 'local', enabled: true, sync_enabled: true,
    folders: ['D:/Movies'], config: {}, createdAt: 1,
  }]
  cfg.playback = { 'item-clr-0': { positionMs: 1000, durationMs: 2000, played: false, favorite: true } }
  assert.equal(saveConfig(cfg).ok, true)
  store.set('vidnest-server-diag', '[]')

  clearLocalCache()
  assert.equal([...store.keys()].filter((k) => k.startsWith(PREFIX)).length, 0)
  assert.equal(store.has('vidnest-server-diag'), false)

  const loaded = loadConfig()
  assert.equal(loaded.library_index.length, 0)
  assert.equal(loaded.file_sources[0].name, '本地')
  assert.equal(loaded.preferences.theme, 'light')
  assert.equal(loaded.playback['item-clr-0'].favorite, true)
})

test('旧版超大主配置占满配额时，先释放索引空间再写分片', () => {
  reset()
  const legacy = { ...emptyConfig(), library_index: makeItems(700, 'legacy') }
  const legacyRaw = JSON.stringify(legacy)
  store.set(KEY, legacyRaw) // 模拟旧版已写入的内嵌大索引
  quotaChars = Math.floor(legacyRaw.length * 1.05) // 仅剩极少空间，直接写新分片必失败

  const res = saveConfig({ ...emptyConfig(), library_index: makeItems(700, 'fresh') })
  assert.equal(res.ok, true)
  assert.equal(res.truncated, false)
  assert.equal(res.libraryStored, 700)
  assert.equal(loadConfig().library_index[0].id, 'item-fresh-0')
  assert.equal(events.length, 0)
})

test('compactIndex 精简体积但保留播放与分类所需字段（genres / tags / libraryName / backdrop）', () => {
  const items = makeItems(2).map((x, i) => ({
    ...x, libraryName: i === 0 ? '华语电影' : '动画电影', libraryOrder: i, tags: ['4K'], backdrop: 'http://nas.local/bd.jpg',
  }))
  const light = compactIndex(items)
  assert.equal(light[0].cast, undefined)
  assert.deepEqual(light[0].genres, ['动作', '科幻'], '重启后首页分类仍可回退 genres')
  assert.deepEqual(light[0].tags, ['4K'])
  assert.equal(light[0].libraryName, '华语电影')
  assert.equal(light[0].backdrop, 'http://nas.local/bd.jpg')
  assert.ok((light[0].overview || '').length <= 320)
  assert.equal(light[0].poster, items[0].poster)
  assert.equal(light[0].path, items[0].path)
})

test('pickRicherItem：同一条目合并时保留更完整的 libraryName / backdrop / genres', () => {
  const base = makeItems(1)[0]
  const old = { ...base, libraryName: undefined, backdrop: undefined, genres: undefined }
  const newer = { ...base, libraryName: '华语电影', backdrop: 'http://nas.local/backdrop.jpg', genres: ['剧情'] }
  assert.equal(pickRicherItem(undefined, newer)?.id, newer.id)
  assert.equal(pickRicherItem(old, undefined)?.id, base.id)
  assert.equal(pickRicherItem(old, newer)?.libraryName, '华语电影')
  assert.equal(pickRicherItem(newer, old)?.backdrop, 'http://nas.local/backdrop.jpg')
  assert.equal(pickRicherItem(newer, old)?.genres?.[0], '剧情')
  // 信息量相同时取 addedAt 更新的一份
  const t1 = { ...base, addedAt: 1 }
  const t2 = { ...base, addedAt: 9, overview: '更新' }
  assert.equal(pickRicherItem(t1, t2)?.addedAt, 9)
})

test('dirtyKeys 不含 library_index 时仅保存主配置，不重写媒体库分片', () => {
  reset()
  const cfg = { ...emptyConfig(), library_index: makeItems(50, 'skip') }
  saveConfig(cfg)
  const beforeChunk = store.get(PREFIX + '0')
  assert.ok(beforeChunk, '首次全量保存应写入媒体库分片')

  const next = {
    ...cfg,
    library_index: makeItems(50, 'mutated-should-not-write'),
    playback: { 'item-skip-0': { positionMs: 12000, durationMs: 60000, updatedAt: 100 } },
  }
  const res = saveConfig(next, ['playback'])
  assert.equal(res.ok, true)
  assert.equal(store.get(PREFIX + '0'), beforeChunk, '仅更新 playback 时不应重写媒体库分片')
  assert.equal(loadConfig().playback['item-skip-0']?.positionMs, 12000)
})

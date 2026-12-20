import test from 'node:test'
import assert from 'node:assert/strict'
import { buildDiscover, tabItems, DISCOVER_TABS } from '../src/discover.ts'
import type { LibraryItem } from '../src/config.ts'

function item(over: Partial<LibraryItem> & { id: string }): LibraryItem {
  return {
    sourceId: 'server:ms-1', path: `/m/${over.id}.mkv`, name: over.id, size: 1, kind: 'movie',
    title: over.id, addedAt: 1, ...over,
  }
}

const playback = {
  a: { positionMs: 300000, durationMs: 6000000, played: false, favorite: true },
  b: { positionMs: 100000, durationMs: 6000000, played: false, favorite: false },
  c: { positionMs: 5990000, durationMs: 6000000, played: true, favorite: false },
}

const items: LibraryItem[] = [
  item({ id: 'a', title: 'Alpha', rating: 8.5, addedAt: 100, genres: ['科幻'] }),
  item({ id: 'b', title: 'Beta', rating: 7.2, addedAt: 300, genres: ['科幻', '动作'] }),
  item({ id: 'c', title: 'Gamma', rating: 9.1, addedAt: 200, genres: ['剧情'], kind: 'episode' }),
  item({ id: 'd', title: 'Delta', addedAt: 400 }),
]

test('聚合：收藏 / 历史 / 继续观看 / 高分 / 最近', () => {
  const d = buildDiscover(items, playback, 1700000000000)
  assert.deepEqual(d.favorites.map((i) => i.id), ['a'])
  assert.deepEqual(d.history.map((i) => i.id), ['b', 'c', 'a']) // 有进度记录，按加入时间倒序
  // c 已观看 99.8% 不算继续观看
  assert.deepEqual(d.continueWatching.map((i) => i.id), ['a', 'b'])
  assert.deepEqual(d.topRated.map((i) => i.id), ['c', 'a', 'b'])
  assert.deepEqual(d.recent.map((i) => i.id), ['d', 'b', 'c', 'a'])
  assert.deepEqual(d.counts, { total: 4, watched: 1, favorites: 1 })
})

test('类型分组：按条目数排序并受上限约束', () => {
  const d = buildDiscover(items, playback, 1700000000000)
  const labels = d.genres.map((g) => g.label)
  assert.ok(labels.includes('科幻'))
  assert.ok(labels.includes('动作'))
  assert.ok(labels.includes('剧情')) // 自带类型优先
  assert.ok(labels.includes('电影')) // 无类型时按 kind 归类
  const sci = d.genres.find((g) => g.label === '科幻')!
  assert.deepEqual(sci.items.map((i) => i.id), ['a', 'b']) // 按评分降序
  assert.ok(d.genres.length <= 6)
})

test('今日推荐：同一天稳定，不同日期可变化', () => {
  const day1 = buildDiscover(items, playback, 1700000000000)
  const day1b = buildDiscover(items, playback, 1700000000000 + 3600_000)
  assert.equal(day1.pick?.id, day1b.pick?.id)
  assert.ok(day1.pick && items.some((i) => i.id === day1.pick!.id))
  const picks = new Set<string>()
  for (let k = 0; k < 30; k++) picks.add(buildDiscover(items, playback, 1700000000000 + k * 86400000).pick!.id)
  assert.ok(picks.size >= 2)
})

test('空媒体库不抛错', () => {
  const d = buildDiscover([], {}, 1700000000000)
  assert.equal(d.pick, null)
  assert.deepEqual(d.counts, { total: 0, watched: 0, favorites: 0 })
  assert.deepEqual(d.genres, [])
})

test('分段切换映射到对应列表', () => {
  const d = buildDiscover(items, playback, 1700000000000)
  assert.deepEqual(DISCOVER_TABS, ['推荐', '高分', '收藏', '观看历史'])
  assert.deepEqual(tabItems(d, '推荐').map((i) => i.id), d.recent.map((i) => i.id))
  assert.deepEqual(tabItems(d, '高分').map((i) => i.id), d.topRated.map((i) => i.id))
  assert.deepEqual(tabItems(d, '收藏').map((i) => i.id), ['a'])
  assert.deepEqual(tabItems(d, '观看历史').map((i) => i.id), d.history.map((i) => i.id))
})

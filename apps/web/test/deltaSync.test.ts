import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mergeServerItemsDelta, partitionFilesDelta, assembleFileItems, itemContentKey } from '../src/deltaSync.ts'
import type { LibraryItem } from '../src/config.ts'

function it(id: string, sourceId: string, extra: Partial<LibraryItem> = {}): LibraryItem {
  return { id, sourceId, path: id, name: id + '.mkv', size: 1000, kind: 'movie', title: id, poster: 'p/' + id, addedAt: 111, ...extra }
}

test('服务器增量合并：未变条目复用原引用并保留 addedAt，新增/更新/删除计数准确', () => {
  const old = [
    it('keep', 'server:a', { addedAt: 500, overview: '简介' }),
    it('changed', 'server:a', { addedAt: 600, overview: '旧简介' }),
    it('gone', 'server:a'),
    it('other1', 'server:b'),
  ]
  const fresh = [
    it('keep', 'server:a', { overview: '简介', addedAt: 999999 }), // 内容同但 addedAt 不同，应视为未变并复用引用
    it('changed', 'server:a', { overview: '新简介' }),
    it('new1', 'server:a'),
  ]
  const { items, stats } = mergeServerItemsDelta(old, fresh, 'server:a', true)
  assert.deepEqual(stats, { added: 1, updated: 1, removed: 1, reused: 1 })
  const keep = items.find(x => x.id === 'keep')!
  assert.equal(keep, old[0], '内容未变条目应复用原对象引用')
  assert.equal(keep.addedAt, 500, '未变条目 addedAt 不抖动')
  const ch = items.find(x => x.id === 'changed')!
  assert.equal(ch.overview, '新简介')
  assert.equal(ch.addedAt, 600, '更新条目保留原入库时间')
  assert.equal(items.find(x => x.id === 'gone'), undefined, '完整拉取下已删除条目应移除')
  assert.ok(items.some(x => x.id === 'other1'), '其他服务器条目不受影响')
})

test('服务器增量合并：部分失败（complete=false）时绝不误删未返回旧条目', () => {
  const old = [it('gone1', 'server:a'), it('keep', 'server:a')]
  const fresh = [it('keep', 'server:a')]
  const { items, stats } = mergeServerItemsDelta(old, fresh, 'server:a', false)
  assert.equal(stats.removed, 0)
  assert.ok(items.some(x => x.id === 'gone1'), '非完整拉取下未返回的旧条目必须保留')
})

test('文件源增量分类：path 与 size 未变的复用原条目免刮削，新增与大小变化文件进 toScrape，消失文件计数移除', () => {
  const e1 = it('p1', 'fs1', { size: 100 })
  const e2 = it('p2', 'fs1', { size: 200 })
  const e3 = it('p3', 'fs1', { size: 300 })
  const e5 = it('p5', 'fs1', { size: 500 })
  const videos = [
    { path: 'p2', name: 'p2.mkv', size: 200 }, // 未变 → 复用
    { path: 'p1', name: 'p1.mkv', size: 100 }, // 未变 → 复用
    { path: 'p4', name: 'p4.mkv', size: 400 }, // 新增 → 刮削
    { path: 'p5', name: 'p5.mkv', size: 999 }, // 大小变化 → 重刮
  ]
  const part = partitionFilesDelta([e1, e2, e3, e5], videos)
  assert.deepEqual(part.toScrape.map(v => v.path), ['p4', 'p5'])
  assert.equal(part.reuseByPath.size, 2)
  assert.equal(part.removed, 1) // p3 消失
  assert.equal(part.orderedKeys.length, 4)
  const assembled = assembleFileItems(part.orderedKeys, part.reuseByPath, [
    it('p4', 'fs1', { size: 400 }), it('p5', 'fs1', { size: 999 }),
  ])
  assert.equal(assembled.length, 4)
  assert.equal(assembled[0], e2) // 复用原引用
  assert.equal(assembled[1], e1)
  assert.equal(assembled[3].size, 999)
})

test('itemContentKey 对海报/简介变化敏感，对字段顺序不同 genres 不敏感', () => {
  const a = it('x', 's', { genres: ['喜剧', '动作'] })
  const b = it('x', 's', { genres: ['动作', '喜剧'] })
  assert.equal(itemContentKey(a), itemContentKey(b))
  assert.notEqual(itemContentKey(a), itemContentKey(it('x', 's', { poster: 'p/new.jpg' })))
})

test('审核：播放路径 path 变化必须视为内容变化（不复用旧 path 的对象），否则改名后播放旧地址', () => {
  const old = [it('e1', 'server:a', { path: 'old/file.mkv', name: 'file.mkv', addedAt: 100 })]
  const fresh = [it('e1', 'server:a', { path: 'new/file.mkv', name: 'file.mkv', addedAt: 999 })]
  const { items, stats } = mergeServerItemsDelta(old, fresh, 'server:a', true)
  assert.equal(stats.updated, 1)
  assert.equal(items[0].path, 'new/file.mkv')
  assert.equal(items[0].addedAt, 100)
})

test('审核：文件源扫描返回空列表时不误清空该源本地缓存，全部保留原对象引用', () => {
  const existing = [it('f1', 'fs1', { path: '/a/f1.mkv' }), it('f2', 'fs1', { path: '/a/f2.mkv' })]
  const part = partitionFilesDelta(existing, [])
  const merged = assembleFileItems(part.orderedKeys, part.reuseByPath, [])
  assert.equal(merged.length, 2)
  assert.equal(merged[0], existing[0])
  assert.equal(merged[1], existing[1])
  assert.equal(part.toScrape.length, 0)
  assert.equal(part.removed, 0)
})

import test from 'node:test'
import assert from 'node:assert/strict'
import { buildGenreRows, dedupeBrowseItems, homeRowItems, pickHeroes, primaryGenre } from '../src/homeMix.ts'
import type { LibraryItem } from '../src/config.ts'

function mk(id: string, genres: string[] | undefined, opts: Partial<LibraryItem> = {}): LibraryItem {
  return {
    id, sourceId: 'server:ms1', path: id, name: id + '.mkv', size: 0,
    kind: 'movie', title: id, genres, poster: 'p' + id, rating: 7, addedAt: 1, ...opts,
  }
}

test('primaryGenre：取第一个非空分类，无分类回落 电影/剧集', () => {
  assert.equal(primaryGenre(mk('a', ['动画', '奇幻'])), '动画')
  assert.equal(primaryGenre(mk('b', ['  ', '', '剧情'])), '剧情')
  assert.equal(primaryGenre(mk('c', undefined)), '电影')
  assert.equal(primaryGenre(mk('d', [], { kind: 'episode' })), '剧集')
})

test('homeRowItems：跨主分类轮转，动画库不会占满整行', () => {
  const items = [
    ...Array.from({ length: 10 }, (_, i) => mk('an' + i, ['动画'], { rating: 9 - i * 0.1 })),
    ...Array.from({ length: 10 }, (_, i) => mk('dr' + i, ['剧情'], { rating: 8 - i * 0.1 })),
    ...Array.from({ length: 4 }, (_, i) => mk('dc' + i, ['纪录片'], { rating: 7.5 })),
  ]
  const row = homeRowItems(items, 9)
  assert.equal(row.length, 9)
  // 动画 4 + 剧情 4 + 纪录片 1：每 3 个里都含三类，不再前 9 全是动画
  const genres = row.map((x) => primaryGenre(x))
  assert.equal(new Set(row.map((x) => x.id)).size, 9)
  assert.ok(genres.filter((g) => g === '动画').length <= 4)
  assert.ok(genres.filter((g) => g === '剧情').length <= 4)
  assert.ok(genres.includes('纪录片'))
  // 组内按评分降序
  const anim = row.filter((x) => primaryGenre(x) === '动画').map((x) => x.rating || 0)
  assert.deepEqual(anim, [...anim].sort((a, b) => b - a))
})

test('homeRowItems：单一分类/短列表/空列表边界，不重复不丢项', () => {
  const same = Array.from({ length: 6 }, (_, i) => mk('s' + i, ['动画'], { rating: i }))
  const row = homeRowItems(same, 20)
  assert.equal(row.length, 6)
  assert.deepEqual(row.map((x) => x.id), ['s5', 's4', 's3', 's2', 's1', 's0'])
  assert.deepEqual(homeRowItems([], 14), [])
  assert.deepEqual(homeRowItems(same, 0), [])
})

test('pickHeroes：优先每个「分类+类型」各出一部，再按评分补足', () => {
  const items = [
    mk('a1', ['动画', '奇幻'], { rating: 9.2 }),
    mk('a2', ['动画', '奇幻'], { rating: 8.1 }),
    mk('b1', ['剧情'], { rating: 8.8 }),
    mk('c1', ['纪录片'], { rating: 8.0 }),
    ...Array.from({ length: 5 }, (_, i) => mk('d' + i, ['喜剧'], { rating: 6 + i * 0.2 })),
  ]
  const heroes = pickHeroes(items, 5)
  assert.equal(heroes.length, 5)
  assert.equal(heroes[0].id, 'a1') // 最高分
  assert.deepEqual(new Set(heroes.map((h) => h.id)).size, 5)
  // 不同分类均被选入
  assert.ok(heroes.some((h) => h.id === 'b1'))
  assert.ok(heroes.some((h) => h.id === 'c1'))
  // 每类先各取 1 部（动画/剧情/纪录片/喜剧），剩余 1 个名额按评分补足（动画第二部）
  assert.deepEqual(new Set(heroes.map((h) => primaryGenre(h))), new Set(['动画', '剧情', '纪录片', '喜剧']))
  assert.ok(heroes.filter((h) => primaryGenre(h) === '动画').length <= 2)
})

test('pickHeroes：无海报回落全集、空列表安全', () => {
  const items = [mk('x', ['动画'], { poster: undefined }), mk('y', ['动画'], { poster: undefined, rating: 9 })]
  const heroes = pickHeroes(items, 2)
  assert.equal(heroes.length, 2)
  assert.equal(heroes[0].id, 'y')
  assert.deepEqual(pickHeroes([], 5), [])
})


test('dedupeBrowseItems：剧集按 showId 合并为一剧一卡，优先有海报/第一集', () => {
  const eps = [
    mk('e2', ['国产剧'], { kind: 'episode', showId: 'server:ms1:tv1', title: '庆余年', season: 1, episode: 2, rating: 8 }),
    mk('e1', ['国产剧'], { kind: 'episode', showId: 'server:ms1:tv1', title: '庆余年', season: 1, episode: 1, rating: 8 }),
    mk('e3', ['国产剧'], { kind: 'episode', showId: 'server:ms1:tv2', title: '繁花', season: 1, episode: 1, rating: 9, poster: undefined }),
    mk('m1', ['国产剧'], { kind: 'movie', rating: 6 }),
  ]
  const out = dedupeBrowseItems(eps)
  assert.equal(out.length, 3)
  assert.ok(out.some((x) => x.id === 'e1'))
  assert.ok(!out.some((x) => x.id === 'e2'))
  assert.ok(out.some((x) => x.id === 'e3'))
  assert.equal(dedupeBrowseItems(eps, 2).length, 2)
  assert.deepEqual(dedupeBrowseItems([]), [])
})

test('buildGenreRows：按真实 genres 聚合，剧集跨集合并分类，普通类型也识别', () => {
  const items = [
    mk('m1', ['华语电影', '剧情'], { rating: 8.5 }),
    mk('m2', ['外语电影', '科幻'], { rating: 9 }),
    mk('m3', ['华语电影', '剧情'], { rating: 7.5 }),
    mk('s1', undefined, { kind: 'episode', showId: 'server:ms1:tv1', title: '国产剧A', season: 1, episode: 1, rating: 8 }),
    mk('s2', ['国产剧'], { kind: 'episode', showId: 'server:ms1:tv1', title: '国产剧A', season: 1, episode: 2, rating: 8 }),
    mk('s3', ['国产剧'], { kind: 'episode', showId: 'server:ms1:tv1', title: '国产剧A', season: 1, episode: 3, rating: 8 }),
  ]
  const rows = buildGenreRows(items)
  const by = new Map(rows.map((r) => [r.name, r.items]))
  // 电影/剧大类优先靠前，组内按数量降序
  assert.equal(rows[0].name, '华语电影')
  assert.equal(by.get('华语电影')!.length, 2)
  assert.equal(by.get('国产剧')!.length, 1) // 同剧 3 集合并为一卡
  assert.equal(by.get('国产剧')![0].id, 's1')
  assert.equal(by.get('剧情')!.length, 2) // 普通类型同样生成分类行
  assert.equal(by.get('科幻')!.length, 1)
  // 大类（含 电影/剧）排在普通类型（剧情/科幻）之前
  const rank = (n: string) => rows.findIndex((r) => r.name === n)
  assert.ok(rank('华语电影') < rank('剧情'))
  assert.ok(rank('国产剧') < rank('科幻'))
  // 数量上限
  assert.equal(buildGenreRows(items, 2).length, 2)
})

test('buildGenreRows：无任何 genres 时回退 电影 / 电视剧，空列表安全', () => {
  const rows = buildGenreRows([
    mk('a', undefined),
    mk('b', undefined, { kind: 'episode', showId: 'server:ms1:s', title: '某剧', season: 1, episode: 1 }),
    mk('c', undefined, { kind: 'episode', showId: 'server:ms1:s', title: '某剧', season: 1, episode: 2 }),
  ])
  assert.deepEqual(rows.map((r) => r.name), ['电影', '电视剧'])
  assert.equal(rows[1].items.length, 1)
  assert.deepEqual(buildGenreRows([]), [])
})

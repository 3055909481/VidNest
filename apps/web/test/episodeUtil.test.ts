import { test } from 'node:test'
import assert from 'node:assert/strict'
import type { LibraryItem } from '../src/config.ts'
import {
  adjacentEpisode, chunkEpisodeRanges, collectSeriesEpisodes, episodeCaption, episodeNoOf, episodeSeasonOf,
  episodeTitleOf, episodeDisplayNo, episodesInSeason, playlistItemLabel, playerTitleLabel, qualityTagOf, relatedItemsOf,
  seasonListOf, seriesTitleOf,
} from '../src/episodeUtil.ts'

function ep(id: string, s: number, e: number, extra: Partial<LibraryItem> = {}): LibraryItem {
  return {
    id, sourceId: 'server:ms1', path: id, name: `${id}.mkv`, size: 1_500_000_000,
    kind: 'episode', title: '第一序列', showId: 'show:1', season: s, episode: e, addedAt: 1, ...extra,
  }
}

test('剧集标题解析：优先 episodeTitle，其次文件名 SxxExx 后段，兜底「第 N 集」', () => {
  assert.equal(episodeTitleOf(ep('e1', 1, 1, { episodeTitle: '脑子有病' })), '脑子有病')
  assert.equal(episodeTitleOf(ep('e2', 1, 2, { name: 'The.First.Order.S01E02.骗术.1080p.WEB-DL.mkv' })), '骗术')
  assert.equal(episodeTitleOf(ep('e3', 2, 3, { name: '第一序列 S02E03 1080p.mkv', title: '第一序列' })), '第 3 集')
  assert.equal(episodeTitleOf(ep('e4', 1, 4, { name: 'ep4.mp4' })), '第 4 集')
  assert.equal(seriesTitleOf(ep('e5', 1, 1, { seriesTitle: '剧集名', title: '单集名' })), '剧集名')
})

test('详情卡片、播放列表与播放器顶栏的文案格式对齐 VidHub', () => {
  const x = ep('a', 1, 1, { episodeTitle: '脑子有病' })
  assert.equal(episodeCaption(x), '1. 脑子有病')
  assert.equal(episodeCaption(ep('b', 1, 10, { episodeTitle: '鬼魅' })), '10. 鬼魅')
  assert.equal(playlistItemLabel(x), '第一序列 第1季 第1集 - 脑子有病')
  assert.equal(playerTitleLabel(x), '第一序列 第1季 第1集')
})

test('按季筛选、跨季排序与每 10 集分段标签（1-10 / 11-16）', () => {
  const items = [
    ...Array.from({ length: 16 }, (_, i) => ep(`s1e${i + 1}`, 1, i + 1)),
    ...Array.from({ length: 8 }, (_, i) => ep(`s2e${i + 1}`, 2, i + 1)),
  ].reverse()
  const all = collectSeriesEpisodes(items, items[0])
  assert.equal(all.length, 24)
  assert.equal(all[0].id, 's1e1')
  assert.deepEqual(seasonListOf(all), [1, 2])
  const s1 = episodesInSeason(all, 1)
  const ranges = chunkEpisodeRanges(s1, 10)
  assert.equal(ranges.length, 2)
  assert.equal(ranges[0].label, '1-10')
  assert.equal(ranges[1].label, '11-16')
  assert.equal(ranges[1].items.length, 6)
})

test('上下集切换支持跨季连续，且到最后一集不循环回首集', () => {
  const items = [ep('s1e1', 1, 1), ep('s1e2', 1, 2), ep('s2e1', 2, 1)]
  assert.equal(adjacentEpisode(items, 's1e2', 1)?.id, 's2e1')
  assert.equal(adjacentEpisode(items, 's2e1', -1)?.id, 's1e2')
  assert.equal(adjacentEpisode(items, 's1e1', -1), undefined)
  assert.equal(adjacentEpisode(items, 's2e1', 1), undefined)
})

test('画质标签从文件名提取 4K H.264 · MP4 风格文案', () => {
  assert.deepEqual(qualityTagOf(ep('q', 1, 1, { name: '第一序列.S01E01.2160p.4K.H264.MP4' })), { short: '4K H.264', full: '4K H.264 · MP4' })
  assert.deepEqual(qualityTagOf(ep('q2', 1, 2, { name: 'ep2.1080p.x265.mkv' })), { short: '1080p H.265', full: '1080p H.265 · MKV' })
})


test('剧集收集：跨来源不同 showId 与 episode 缺失的大批量剧集绝不丢集或合并错乱', () => {
  const items: LibraryItem[] = []
  // 模拟《仙逆》100 集：一部分在服务器 A（showId 前缀不同），一部分在服务器 B，且多数 episode 字段缺失只有官方集名
  for (let n = 1; n <= 100; n++) {
    const srcA = n % 2 === 1
    items.push({
      id: 'xj-' + n,
      sourceId: srcA ? 'server:msA' : 'server:msB',
      path: 'p' + n, name: '仙逆 第' + n + '集.mkv', size: 1e9,
      kind: 'episode', title: '仙逆', showId: srcA ? 'server:msA:serA' : 'server:msB:serB',
      season: 1, episode: n % 3 === 0 ? undefined : n, episodeTitle: '第' + n + '篇', addedAt: n,
    })
  }
  const cur = items[8]
  const all = collectSeriesEpisodes(items, cur)
  assert.equal(all.length, 100, '跨 showId 与 episode 缺失的 100 集必须全部收集到，一集不丢')
  assert.equal(new Set(all.map((e) => e.id)).size, 100, '所有剧集 id 唯一')
  // 文件名含「第N集」的标准集号排序应 1..100 依次排列
  const nums = all.map((e) => episodeDisplayNo(e))
  for (let i = 0; i < 100; i++) assert.equal(nums[i], i + 1)
})

test('剧集编号：有集号显示编号，无集号直接显示名字不强行编号', () => {
  const a = ep('noep', 1, 0, { episode: undefined, name: '仙逆 入门.mp4', episodeTitle: '入门' })
  assert.equal(episodeCaption(a, 4), '入门')
  const b = ep('withep', 1, 3, { episodeTitle: '拜师', name: 'XianNi.S01E03.mkv' })
  assert.equal(episodeCaption(b, 0), '3. 拜师')
})

test('剧集归集：被误判为 kind=movie 的「第N集」剧集也能按剧名全部收齐', () => {
  const items: LibraryItem[] = []
  for (let n = 1; n <= 80; n++) {
    // 模拟文件名「仙逆 第N集.mkv」被 parseName 误判为 movie 且 episode 为空
    items.push({ id: 'e-' + n, sourceId: 'nas1', path: 'p' + n, name: '仙逆 第' + n + '集.mkv', size: 1e9, kind: 'movie', title: '仙逆', addedAt: n })
  }
  const cur = { ...items[2], kind: 'episode', episode: 3, showId: 'nas1:仙逆' }
  const all = collectSeriesEpisodes(items, cur)
  assert.equal(all.length, 80, '误判为 movie 的 80 集应全部归入同一剧选集')
  assert.ok(episodeCaption(all[0], 0).startsWith('1.'), '首集应带集号 1')
})


test('剧集排序：有集号与无集号混排比较器保持严格弱序（无集号稳定排后）', () => {
  const items: LibraryItem[] = [
    ep('mix5', 1, 5, { name: '混排剧 - 05.mkv', title: '混排剧', episodeTitle: undefined }),
    ep('mixX', 1, 0, { name: '混排剧 - 特别篇.mkv', title: '混排剧', episode: undefined, episodeTitle: undefined }),
    ep('mix3', 1, 3, { name: '混排剧 - 03.mkv', title: '混排剧', episodeTitle: undefined }),
  ]
  const all = collectSeriesEpisodes(items, items[0])
  assert.deepEqual(all.map((x) => x.id), ['mix3', 'mix5', 'mixX'])
})

test('文件名集号兜底一致：无 episode 元数据的第 5 集标题/列表不显示第 1 集', () => {
  const x = ep('f5', 1, 0, { name: '仙逆 - 05.mkv', title: '仙逆', episode: undefined, episodeTitle: undefined })
  assert.equal(episodeNoOf(x), 5)
  assert.equal(episodeTitleOf(x), '第 5 集')
  assert.equal(episodeCaption(x), '5. 第 5 集')
  assert.equal(playlistItemLabel(x), '仙逆 第1季 第5集 - 第 5 集')
  assert.equal(playerTitleLabel(x), '仙逆 第1季 第5集')
})

test('归集安全：不同剧「Deep 9」「Deep 5」不因文件名里的 ep 片段误并为同一部剧', () => {
  const a = ep('d1', 1, 1, { name: 'Deep 9 - 01.mkv', title: 'Deep 9', showId: 'show:deep9', episode: 1, episodeTitle: undefined })
  const b = ep('d2', 1, 2, { name: 'Deep 5 - 01.mkv', title: 'Deep 5', showId: 'show:deep5', episode: 1, episodeTitle: undefined })
  assert.deepEqual(collectSeriesEpisodes([a, b], a).map((x) => x.id), ['d1'])
})

test('季分组优先文件名季号：缺少 season 元数据的 S02 仍归入第 2 季', () => {
  const items: LibraryItem[] = [
    ep('s1a', 1, 1, { name: '跨季剧.S01E01.mkv', title: '跨季剧', season: undefined, episode: undefined, episodeTitle: undefined }),
    ep('s1b', 1, 2, { name: '跨季剧.S01E02.mkv', title: '跨季剧', season: undefined, episode: undefined, episodeTitle: undefined }),
    ep('s2a', 2, 1, { name: '跨季剧.S02E01.mkv', title: '跨季剧', season: undefined, episode: undefined, episodeTitle: undefined }),
  ]
  const all = collectSeriesEpisodes(items, items[0])
  assert.equal(episodeSeasonOf(items[2]), 2)
  assert.deepEqual(seasonListOf(all), [1, 2])
  assert.deepEqual(episodesInSeason(all, 1).map((x) => x.id), ['s1a', 's1b'])
  assert.deepEqual(episodesInSeason(all, 2).map((x) => x.id), ['s2a'])
})

test('同名不同 showId 隔离：同服务器的动漫版与真人剧版《凡人修仙传》不混并在同一选集', () => {
  const anime1 = ep('fr-a1', 1, 1, { title: '凡人修仙传', seriesTitle: '凡人修仙传', showId: 'server:ms1:anime100', episodeTitle: '七玄门' })
  const anime2 = ep('fr-a2', 1, 2, { title: '凡人修仙传', seriesTitle: '凡人修仙传', showId: 'server:ms1:anime100', episodeTitle: '墨大夫' })
  const live1 = ep('fr-l1', 1, 1, { title: '凡人修仙传', seriesTitle: '凡人修仙传', showId: 'server:ms1:drama200', episodeTitle: '真人第1集' })
  const live2 = ep('fr-l2', 1, 2, { title: '凡人修仙传', seriesTitle: '凡人修仙传', showId: 'server:ms1:drama200', episodeTitle: '真人第2集' })
  assert.deepEqual(collectSeriesEpisodes([anime1, anime2, live1, live2], anime1).map((x) => x.id), ['fr-a1', 'fr-a2'])
  assert.deepEqual(collectSeriesEpisodes([anime1, anime2, live1, live2], live1).map((x) => x.id), ['fr-l1', 'fr-l2'])
})

test('相关影片按剧集去重且排除当前剧，优先推荐同类型/同库影片', () => {
  const cur = ep('cur-1', 1, 1, { title: '凡人修仙传', showId: 'server:ms1:cur', genres: ['动画', '奇幻'], libraryName: '国漫' })
  const cur2 = ep('cur-2', 1, 2, { title: '凡人修仙传', showId: 'server:ms1:cur', genres: ['动画', '奇幻'], libraryName: '国漫' })
  const dupShow = Array.from({ length: 12 }, (_, i) =>
    ep(`js-${i}`, 1, i + 1, { title: '绝世网红', showId: 'server:ms1:jswh', genres: ['剧情'], libraryName: '韩剧' }),
  )
  const matchShow = ep('xn-1', 1, 1, { title: '仙逆', showId: 'server:ms1:xn', genres: ['动画', '奇幻'], libraryName: '国漫', poster: 'p.jpg' })
  const rel = relatedItemsOf([cur, cur2, ...dupShow, matchShow], cur, 12)
  assert.equal(rel.length, 2, '同一部剧多集必须去重为 1 张，且排除当前剧所有集')
  assert.equal(rel[0].title, '仙逆', '同类型且同库的剧应排在首位')
  assert.equal(rel[1].title, '绝世网红')
})

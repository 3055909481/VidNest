import { test } from 'node:test'
import assert from 'node:assert/strict'
import type { LibraryItem } from '../src/config.ts'
import {
  adjacentEpisode, chunkEpisodeRanges, collectSeriesEpisodes, episodeCaption, episodeTitleOf,
  episodesInSeason, playlistItemLabel, playerTitleLabel, qualityTagOf, seasonListOf, seriesTitleOf,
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

test('剧集收集：全量库下补齐 showId 缺失的同剧集，并对同季同集多版本去重保留当前集', () => {
  const items = [
    ep('s2e1', 2, 1),
    ep('s2e3', 2, 3),
    ep('s2e2-noshowid', 2, 2, { showId: undefined, sourceId: 'nas-webdav', name: 'S02E02.第2集.mkv' }),
    ep('s2e2-dup-current', 2, 2, { id: 'cur-e2' }),
    ep('other-show-e4', 2, 4, { showId: 'other:999' }), // 另一平台不同 showId 不混入
  ]
  const cur = items.find((i) => i.id === 'cur-e2')!
  const all = collectSeriesEpisodes(items, cur)
  const s2 = episodesInSeason(all, 2)
  assert.deepEqual(s2.map((e) => e.episode), [1, 2, 3], '应补齐缺失 showId 的同剧集并按季内集号升序')
  assert.equal(s2.filter((e) => e.episode === 2).length, 1, '同季同集多版本不应重复出现两张卡')
  assert.equal(s2.find((e) => e.episode === 2)?.id, 'cur-e2', '同集多版本时优先保留当前正在浏览的这一集')
})

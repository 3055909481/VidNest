import test from 'node:test'
import assert from 'node:assert/strict'
import { matchesGenreSection, normalizeGenres } from '../src/genres.ts'
import { embyGenres } from '../src/embyMeta.ts'

test('分类筛选：中文与英文标签都能命中动画/纪录片/综艺', () => {
  assert.equal(matchesGenreSection(['动画', '奇幻'], 'animation'), true)
  assert.equal(matchesGenreSection(['Anime'], 'animation'), true)
  assert.equal(matchesGenreSection(['Animation'], 'animation'), true)
  assert.equal(matchesGenreSection(['纪录片'], 'documentary'), true)
  assert.equal(matchesGenreSection(['Documentary'], 'documentary'), true)
  assert.equal(matchesGenreSection(['Reality'], 'variety'), true)
  assert.equal(matchesGenreSection(['综艺'], 'variety'), true)
})

test('分类筛选：不误判（普通电影/剧集/空分类不落入任何专题）', () => {
  assert.equal(matchesGenreSection(['动作', '科幻'], 'animation'), false)
  assert.equal(matchesGenreSection(['Drama'], 'documentary'), false)
  assert.equal(matchesGenreSection([], 'animation'), false)
  assert.equal(matchesGenreSection(undefined, 'variety'), false)
  assert.equal(matchesGenreSection(['动画'], 'unknown-section'), false)
})

test('normalizeGenres：去空白、去重、过滤非字符串', () => {
  assert.deepEqual(normalizeGenres([' 动画 ', '动画', '', 3, '奇幻']), ['动画', '奇幻'])
  assert.deepEqual(normalizeGenres(undefined), [])
  assert.deepEqual(normalizeGenres('动画'), [])
})

test('embyGenres：优先 Genres，缺失时用 GenreItems 兜底并去重', () => {
  assert.deepEqual(embyGenres({ Genres: ['动画', '动画', ' 奇幻 '] }), ['动画', '奇幻'])
  assert.deepEqual(embyGenres({ GenreItems: [{ Name: '纪录片' }, { Name: '' }, { Name: '纪录片' }] }), ['纪录片'])
  assert.deepEqual(embyGenres({}), [])
})

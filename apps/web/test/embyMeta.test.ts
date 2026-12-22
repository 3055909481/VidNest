import test from 'node:test'
import assert from 'node:assert/strict'
import { decodeXmlEntities, embyChapters, embySubtitles, embySubtitleUrl, pickServerName } from '../src/embyMeta.ts'

test('章节：ticks 换算为秒、排序、空名回落', () => {
  const list = embyChapters({
    Chapters: [
      { StartPositionTicks: 600_000_000, Name: '片尾' }, // 60s
      { StartPositionTicks: 0, Name: '开场' },
      { StartPositionTicks: 150_000_000, Name: '   ' }, // 15s
    ],
  })
  assert.deepEqual(list, [
    { start: 0, name: '开场' },
    { start: 15, name: '章节' },
    { start: 60, name: '片尾' },
  ])
})

test('章节：MediaSources[0].Chapters 优先于顶层', () => {
  const list = embyChapters({
    Chapters: [{ StartPositionTicks: 0, Name: '顶层' }],
    MediaSources: [{ Chapters: [{ StartPositionTicks: 10_000_000, Name: '源内' }] }],
  })
  assert.deepEqual(list, [{ start: 1, name: '源内' }])
  assert.deepEqual(embyChapters({}), [])
})

test('字幕轨：只取 Subtitle 且有数字 Index，标签回落', () => {
  const streams = [
    { Type: 'Video', Index: 0 },
    { Type: 'Audio', Index: 1, DisplayTitle: '国语' },
    { Type: 'Subtitle', Index: 2, Language: 'chi', DisplayTitle: '简体中文', IsExternal: false },
    { Type: 'Subtitle', Index: 3, Language: 'eng' },
    { Type: 'Subtitle', Language: 'jpn' },
    { Type: 'Subtitle', Index: 5, IsExternal: true },
  ]
  const list = embySubtitles({ MediaSources: [{ MediaStreams: streams }] })
  assert.equal(list.length, 3) // 无数字 Index 的流被过滤
  assert.deepEqual(list[0], { index: 2, label: '简体中文', lang: 'chi', external: false })
  assert.equal(list[1].label, 'eng')
  assert.equal(list[2].label, '字幕 5')
  assert.equal(list[2].external, true)
  // 顶层 MediaStreams 回退
  assert.equal(embySubtitles({ MediaStreams: [{ Type: 'Subtitle', Index: 9 }] })[0].index, 9)
  assert.deepEqual(embySubtitles({}), [])
})

test('字幕 URL：编码、source 缺省、去尾斜杠', () => {
  const u = embySubtitleUrl('http://192.168.1.10:8096/', 'item 1', 2, undefined, 'tok/en')
  assert.equal(u, 'http://192.168.1.10:8096/Videos/item%201/item%201/Subtitles/2/Stream.vtt?api_key=tok%2Fen')
  const u2 = embySubtitleUrl('https://emby.example.com/emby', 'm1', 5, 'src1', 't')
  assert.equal(u2, 'https://emby.example.com/emby/Videos/m1/src1/Subtitles/5/Stream.vtt?api_key=t')
})


test('decodeXmlEntities：还原 emoji 数字实体与常见转义，普通文本与空值安全', () => {
  assert.equal(decodeXmlEntities('&#x1F3E0; 客厅 Emby'), '🏠 客厅 Emby')
  assert.equal(decodeXmlEntities('&#127968; 客厅 &amp; Emby &lt;4K&gt;'), '🏠 客厅 & Emby <4K>')
  assert.equal(decodeXmlEntities('客厅 Emby 🎬'), '客厅 Emby 🎬')
  assert.equal(decodeXmlEntities(''), '')
  assert.equal(decodeXmlEntities('&#x110000;bad'), '&#x110000;bad')
})

test('pickServerName：带鉴权 Info 的友好名称优先于 Public（Public 可能是主机名），空值兜底与实体解码', () => {
  // Public 返回主机名，Info 返回带 emoji 的友好名称 → 选 Info
  assert.equal(pickServerName('这只猫emby', '这只猫🐱Emby'), '这只猫🐱Emby')
  // Info 不可用 → 回退 Public
  assert.equal(pickServerName('这只猫emby', ''), '这只猫emby')
  assert.equal(pickServerName('', '客厅 Emby'), '客厅 Emby')
  // HTML 实体 / 前后空白
  assert.equal(pickServerName('host', ' &#x8FD9;只猫🐱Emby '), '这只猫🐱Emby')
  assert.equal(pickServerName('', ''), '')
  // 管理员读到的 /System/Configuration.ServerName 优先级最高
  assert.equal(pickServerName('host', 'host', '这只猫🐱Emby'), '这只猫🐱Emby')
  assert.equal(pickServerName('host', '这只猫🐱Emby', ''), '这只猫🐱Emby')
  assert.equal(pickServerName('host', '', '这只猫🐱Emby'), '这只猫🐱Emby')
})

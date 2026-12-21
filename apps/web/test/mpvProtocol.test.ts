import test from 'node:test'
import assert from 'node:assert/strict'
import { canUseMpv } from '../src/playerEngine.ts'
import { MpvEventMapper, mapMpvTrackList, mpvErrorText } from '../src/mpvProtocol.ts'

test('canUseMpv：仅 Windows 客户端 + mpv 可用时启用', () => {
  assert.equal(canUseMpv({ url: 'http://nas/video.mkv', isNative: true, mpvAvailable: true }), true)
  assert.equal(canUseMpv({ url: 'http://nas/video.mkv', isNative: true, mpvAvailable: false }), false)
  assert.equal(canUseMpv({ url: 'http://nas/video.mkv', isNative: false, mpvAvailable: true }), false)
  // 强制浏览器内核 / 非 http(s) 且无本地路径时回退
  assert.equal(canUseMpv({ url: 'http://nas/video.mkv', isNative: true, mpvAvailable: true, prefer: 'html5' }), false)
  assert.equal(canUseMpv({ url: 'blob:abc', isNative: true, mpvAvailable: true }), false)
  assert.equal(canUseMpv({ url: 'asset://localhost/x', isNative: true, mpvAvailable: true }), false)
  // 本机文件有真实路径，即使 url 是 asset 也交给 mpv
  assert.equal(canUseMpv({ url: 'asset://localhost/x', filePath: 'D:/Movies/a.mkv', isNative: true, mpvAvailable: true }), true)
})

test('mapMpvTrackList：音轨/字幕分组、标签回退与字段保留', () => {
  const raw = [
    { id: 1, type: 'video', selected: true },
    { id: 2, type: 'audio', title: '国语 DTS', lang: 'chi', codec: 'dts', selected: true },
    { id: 3, type: 'audio', lang: 'eng', codec: 'aac', selected: false },
    { id: 4, type: 'sub', lang: 'chi', codec: 'subrip', selected: true },
    { id: 5, type: 'sub', title: 'English SDH', lang: 'und', external: true, codec: 'ass' },
    { id: 'bad', type: 'sub' },
    null,
  ]
  const r = mapMpvTrackList(raw)
  assert.equal(r.audio.length, 2)
  assert.equal(r.audio[0].label, '国语 DTS')
  assert.equal(r.audio[0].selected, true)
  assert.equal(r.audio[0].codec, 'dts')
  assert.equal(r.audio[1].label, '音轨 3 · eng')
  assert.equal(r.audio[1].selected, false)
  assert.equal(r.subtitle.length, 2)
  assert.equal(r.subtitle[0].label, '字幕 4 · chi')
  assert.equal(r.subtitle[1].label, 'English SDH')
  assert.equal(r.subtitle[1].lang, undefined)
  assert.equal(r.subtitle[1].external, true)
  assert.deepEqual(mapMpvTrackList(null), { audio: [], subtitle: [] })
})

test('MpvEventMapper：属性事件 → 引擎状态与播放事件', () => {
  const m = new MpvEventMapper()
  assert.deepEqual(m.map({ event: 'property-change', name: 'duration', data: 100 }), [
    { type: 'status', status: { durationMs: 100000, bufferedRatio: 0 } },
  ])
  assert.deepEqual(m.map({ event: 'property-change', name: 'time-pos', data: 12.5 }), [
    { type: 'status', status: { positionMs: 12500, bufferedRatio: 0.125 } },
  ])
  assert.deepEqual(m.map({ event: 'property-change', name: 'demuxer-cache-time', data: 20 }), [
    { type: 'status', status: { bufferedRatio: 0.325 } },
  ])
  assert.deepEqual(m.map({ event: 'property-change', name: 'pause', data: true }), [
    { type: 'pause' }, { type: 'status', status: { paused: true } },
  ])
  assert.deepEqual(m.map({ event: 'property-change', name: 'pause', data: false }), [
    { type: 'play' }, { type: 'status', status: { paused: false } },
  ])
  assert.deepEqual(m.map({ event: 'property-change', name: 'volume', data: 80 }), [
    { type: 'status', status: { volume: 0.8 } },
  ])
  assert.deepEqual(m.map({ event: 'property-change', name: 'mute', data: true }), [
    { type: 'status', status: { muted: true } },
  ])
  assert.deepEqual(m.map({ event: 'property-change', name: 'speed', data: 1.5 }), [
    { type: 'status', status: { rate: 1.5 } },
  ])
  // 非数值 / 非事件消息忽略
  assert.deepEqual(m.map({ event: 'property-change', name: 'time-pos', data: null }), [])
  assert.deepEqual(m.map({ error: 'success', request_id: 1 }), [])
  assert.deepEqual(m.map(null), [])
})

test('MpvEventMapper：track-list 事件产出 tracks 并保持选中态', () => {
  const m = new MpvEventMapper()
  const events = m.map({
    event: 'property-change', name: 'track-list', data: [
      { id: 1, type: 'audio', title: '主音轨', selected: true, codec: 'eac3' },
      { id: 2, type: 'sub', title: '简体', selected: false },
    ],
  })
  assert.equal(events.length, 1)
  const ev = events[0]
  assert.equal(ev.type, 'tracks')
  if (ev.type === 'tracks') {
    assert.equal(ev.audio[0].label, '主音轨')
    assert.equal(ev.audio[0].selected, true)
    assert.equal(ev.subtitle[0].label, '简体')
  }
})

test('MpvEventMapper：end-file 映射 eof / 错误信息', () => {
  const m = new MpvEventMapper()
  assert.deepEqual(m.map({ event: 'end-file', reason: 'eof' }), [{ type: 'ended' }])
  const err = m.map({ event: 'end-file', reason: 'error', error: 'loading failed' })
  assert.equal(err.length, 1)
  assert.equal(err[0].type, 'error')
  if (err[0].type === 'error') assert.match(err[0].message, /无法打开视频源/)
  assert.deepEqual(m.map({ event: 'end-file', reason: 'stop' }), [])
  assert.match(mpvErrorText('unrecognized file format'), /无法识别/)
  assert.match(mpvErrorText(''), /播放失败/)
})

test('MpvEventMapper：start-file / file-loaded 重置进度与缓存', () => {
  const m = new MpvEventMapper()
  m.map({ event: 'property-change', name: 'duration', data: 60 })
  m.map({ event: 'property-change', name: 'time-pos', data: 30 })
  m.map({ event: 'property-change', name: 'demuxer-cache-time', data: 10 })
  assert.equal(m.bufferedRatio(), 0.6666666666666666)

  const started = m.map({ event: 'start-file' })
  assert.equal(m.positionMs, 0)
  assert.equal(m.durationMs, 0)
  assert.equal(m.bufferedRatio(), 0)
  assert.equal(started[0].type, 'status')

  m.map({ event: 'property-change', name: 'duration', data: 120 })
  const loaded = m.map({ event: 'file-loaded' })
  assert.equal(m.positionMs, 0)
  assert.equal(m.durationMs, 120000)
  const st = loaded[0]
  assert.equal(st.type, 'status')
  if (st.type === 'status') assert.equal(st.status.durationMs, 120000)
})

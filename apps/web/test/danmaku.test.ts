import test from 'node:test'
import assert from 'node:assert/strict'
import {
  parseBiliXML, parseDanmakuJSON, parseDanmaku, parseBlockWords, filterDanmaku,
  activeDanmaku, laneOf, danmakuDensity, type DanmakuItem,
} from '../src/danmaku.ts'

const XML = `<?xml version="1.0" encoding="UTF-8"?><i>
<d p="1.5,1,16777215,100,1700000000,0,abc,1">第一条弹幕</d>
<d p="2.0,5,16711680,100,1700000000,0,abc,2">顶部 &lt;红色&gt;</d>
<d p="3.0,4,255,100,1700000000,0,abc,3">底部弹幕</d>
<d p="bad,1,0,100,0,0,,4">坏数据</d>
<d p="4.0,1,0,100,0,0,,5"></d>
</i>`

test('B 站 XML 解析：时间、模式、颜色、实体', () => {
  const list = parseBiliXML(XML)
  assert.equal(list.length, 3)
  assert.deepEqual(list[0], { time: 1.5, mode: 'scroll', color: '#ffffff', text: '第一条弹幕' })
  assert.equal(list[1].mode, 'top')
  assert.equal(list[1].color, '#ff0000')
  assert.equal(list[1].text, '顶部 <红色>')
  assert.equal(list[2].mode, 'bottom')
  assert.equal(list[2].color, '#0000ff')
})

test('JSON：秒/毫秒、字段别名、comments 包裹', () => {
  const a = parseDanmakuJSON(JSON.stringify([
    { time: 1, text: 'a', mode: 1, color: 16777215 },
    { start: 720000, content: 'b', type: 'top', color: '#00ff00' },
    { t: 300.5, m: 'c' },
  ]))
  assert.equal(a.length, 3)
  assert.equal(a[1].time, 720) // 超过 1 小时的数值按毫秒换算
  assert.equal(a[1].mode, 'top')
  assert.equal(a[1].color, '#00ff00')
  assert.equal(a[2].time, 300.5)
  const wrapped = parseDanmakuJSON(JSON.stringify({ comments: [{ time: 5, text: 'x' }] }))
  assert.equal(wrapped.length, 1)
})

test('按文件名/内容自动识别；屏蔽词过滤', () => {
  assert.equal(parseDanmaku('a.xml', XML).length, 3)
  assert.equal(parseDanmaku('a.json', '[{"time":1,"text":"hi"}]').length, 1)
  assert.equal(parseDanmaku('a.txt', '[{"time":1,"text":"hi"}]').length, 1)
  assert.deepEqual(parseBlockWords('剧透,广告  233'), ['剧透', '广告', '233'])
  const list: DanmakuItem[] = [
    { time: 1, mode: 'scroll', color: '#fff', text: '前方剧透' },
    { time: 2, mode: 'scroll', color: '#fff', text: '正常内容' },
  ]
  assert.equal(filterDanmaku(list, ['剧透']).length, 1)
  assert.equal(filterDanmaku(list, []).length, 2)
})

test('时间窗与稳定轨道', () => {
  const items: DanmakuItem[] = [
    { time: 0, mode: 'scroll', color: '#fff', text: 'a' },
    { time: 2, mode: 'top', color: '#fff', text: 'b' },
    { time: 10, mode: 'scroll', color: '#fff', text: 'c' },
  ]
  const opts = { scrollDuration: 8, fixedDuration: 4, laneCount: 5 }
  const at3 = activeDanmaku(items, 3, opts).map((d) => d.item.text)
  assert.deepEqual(at3, ['a', 'b'])
  const at12 = activeDanmaku(items, 12, opts).map((d) => d.item.text)
  assert.deepEqual(at12, ['c'])
  const r1 = activeDanmaku(items, 3, opts)[0]
  const r2 = activeDanmaku(items, 3.5, opts)[0]
  assert.equal(r1.lane, r2.lane) // 同一条弹幕轨道稳定
  assert.ok(r1.progress >= 0 && r1.progress <= 1)
  assert.equal(laneOf(0, items[0], 5), laneOf(0, items[0], 5))
  assert.ok(laneOf(3, items[1], 5) < 5)
})

test('弹幕密度', () => {
  const list: DanmakuItem[] = Array.from({ length: 30 }, (_, i) => ({ time: i, mode: 'scroll', color: '#fff', text: 'x' }))
  assert.ok(danmakuDensity(list) > 0)
  assert.equal(danmakuDensity([]), 0)
})

import test from 'node:test'
import assert from 'node:assert/strict'
import { assTimeToVtt, cleanAssText, assToVtt, looksLikeAss } from '../src/ass.ts'

const SAMPLE = `[Script Info]
Title: Demo

[V4+ Styles]
Format: Name, Fontname
Style: Default,Arial

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.50,0:00:04.25,Default,,0,0,0,,{\\an8}顶部字幕
Dialogue: 0,0:00:05.00,0:00:07.00,Default,,0,0,0,,第一行\\N第二行{\\i1}斜体
Dialogue: 0,0:00:08.00,0:00:09.00,Default,,0,0,0,,逗号, 保留
Comment: 0,0:00:10.00,0:00:11.00,Default,,0,0,0,,注释忽略
`

test('ASS 时间转 VTT 时间', () => {
  assert.equal(assTimeToVtt('0:00:01.50'), '00:00:01.500')
  assert.equal(assTimeToVtt('1:02:03.04'), '01:02:03.040')
  assert.equal(assTimeToVtt('0:00:00.5'), '00:00:00.500')
  assert.equal(assTimeToVtt('12:34'), null)
})

test('清理 ASS 文本：去标签、换行、空格', () => {
  assert.equal(cleanAssText('{\\b1}加粗{\\b0} 文本'), '加粗 文本')
  assert.equal(cleanAssText('第一行\\N第二行'), '第一行\n第二行')
  assert.equal(cleanAssText('a\\hb'), 'a b')
})

test('ASS → VTT：时间、顶部对齐、逗号文本、忽略注释', () => {
  const vtt = assToVtt(SAMPLE)
  assert.ok(vtt)
  assert.ok(vtt!.startsWith('WEBVTT\n\n'))
  assert.match(vtt!, /00:00:01\.500 --> 00:00:04\.250 line:5% align:center\n顶部字幕/)
  assert.match(vtt!, /第一行\n第二行斜体/)
  assert.match(vtt!, /逗号, 保留/)
  assert.ok(!vtt!.includes('注释忽略'))
  assert.equal(vtt!.split('-->').length, 4) // 3 条有效 cue
})

test('无效输入与识别', () => {
  assert.equal(assToVtt('[Script Info]\nTitle: x'), null)
  assert.equal(looksLikeAss(SAMPLE), true)
  assert.equal(looksLikeAss('[Script Info]\n'), true)
  assert.equal(looksLikeAss('WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nhi'), false)
})

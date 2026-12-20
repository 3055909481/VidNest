// 播放器控制层纯函数单测
import test from 'node:test'
import assert from 'node:assert/strict'
import {
  clamp, fmtClock, ratioFromClientX, stepVolume, stepRate, dblTapZone, bufferedRatio, formatRate,
} from '../src/playerControl.ts'

test('时间格式化：分/时与时长为负/非法值', () => {
  assert.equal(fmtClock(0), '00:00')
  assert.equal(fmtClock(59_999), '00:59')
  assert.equal(fmtClock(65_000), '01:05')
  assert.equal(fmtClock(3_725_000), '1:02:05')
  assert.equal(fmtClock(-5), '00:00')
  assert.equal(fmtClock(Number.NaN), '00:00')
})

test('进度条指针比例：边界裁剪与无效宽度', () => {
  assert.equal(ratioFromClientX(150, 100, 100), 0.5)
  assert.equal(ratioFromClientX(50, 100, 100), 0)
  assert.equal(ratioFromClientX(260, 100, 100), 1)
  assert.equal(ratioFromClientX(150, 100, 0), 0)
  assert.equal(ratioFromClientX(150, 100, Number.NaN), 0)
})

test('音量步进与倍速步进', () => {
  assert.equal(stepVolume(0.5, 0.1), 0.6)
  assert.equal(stepVolume(0.95, 0.1), 1)
  assert.equal(stepVolume(0.05, -0.1), 0)
  assert.equal(stepVolume(Number.NaN, 0.1), 0)
  assert.equal(stepRate(1, 0.25), 1.25)
  assert.equal(stepRate(3.9, 0.25), 4)
  assert.equal(stepRate(0.3, -0.25), 0.25)
})

test('双击分区：左侧后退、右侧前进、中间不处理', () => {
  assert.equal(dblTapZone(110, 100, 100), 'back')
  assert.equal(dblTapZone(150, 100, 100), null)
  assert.equal(dblTapZone(190, 100, 100), 'forward')
  assert.equal(dblTapZone(0, 100, 0), null)
})

test('已缓冲比例取最后一个区间终点', () => {
  const fake = { length: 2, start: (i: number) => (i === 0 ? 0 : 40), end: (i: number) => (i === 0 ? 30 : 60) } as unknown as TimeRanges
  assert.equal(bufferedRatio(fake, 120), 0.5)
  assert.equal(bufferedRatio(fake, 0), 0)
  assert.equal(bufferedRatio(null, 120), 0)
  assert.equal(bufferedRatio({ length: 0 } as unknown as TimeRanges, 120), 0)
  const over = { length: 1, start: () => 0, end: () => 130 } as unknown as TimeRanges
  assert.equal(bufferedRatio(over, 120), 1)
})

test('clamp 与倍速显示', () => {
  assert.equal(clamp(5, 0, 1), 1)
  assert.equal(clamp(-5, 0, 1), 0)
  assert.equal(clamp(Number.NaN, 0, 1), 0)
  assert.equal(formatRate(1), '1.0x')
  assert.equal(formatRate(1.25), '1.25x')
  assert.equal(formatRate(0.5), '0.5x')
})

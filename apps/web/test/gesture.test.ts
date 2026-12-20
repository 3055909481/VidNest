import test from 'node:test'
import assert from 'node:assert/strict'
import { gestureModeFor, seekDeltaFor, volumeForDrag, brightnessForDrag } from '../src/gesture.ts'

test('手势判定：阈值内为 none，横向为 seek，纵向按半屏分音量/亮度', () => {
  assert.equal(gestureModeFor(5, 5, 'left'), 'none')
  assert.equal(gestureModeFor(60, 10, 'left'), 'seek')
  assert.equal(gestureModeFor(60, 10, 'right'), 'seek')
  assert.equal(gestureModeFor(10, -80, 'left'), 'vol')
  assert.equal(gestureModeFor(10, -80, 'right'), 'bright')
  assert.equal(gestureModeFor(-10, 80, 'left'), 'vol')
})

test('横滑快进/快退：按屏宽比例，最小按 320 计算', () => {
  assert.equal(seekDeltaFor(0, 800), 0)
  assert.equal(seekDeltaFor(400, 800), 90)
  assert.equal(seekDeltaFor(-400, 800), -90)
  assert.equal(seekDeltaFor(160, 200), 90) // 320 下限
  assert.equal(seekDeltaFor(160, 0), 90)
})

test('音量拖动：上滑增大，限幅 0..1', () => {
  assert.equal(volumeForDrag(0.5, 0, 700), 0.5)
  assert.ok(Math.abs(volumeForDrag(0.5, -350, 700) - 1) < 1e-9)
  assert.ok(Math.abs(volumeForDrag(0.5, -175, 700) - 0.75) < 1e-9)
  assert.equal(volumeForDrag(0.2, 500, 700), 0)
  assert.equal(volumeForDrag(0.9, -500, 700), 1)
  assert.equal(volumeForDrag(0.5, -100, 0), volumeForDrag(0.5, -100, 240)) // span 下限 240
})

test('亮度拖动：0.4..1.6 限幅', () => {
  assert.equal(brightnessForDrag(1, 0, 700), 1)
  assert.equal(brightnessForDrag(1, -700, 700), 1.6)
  assert.equal(brightnessForDrag(1, 700, 700), 0.4)
  assert.equal(brightnessForDrag(0.4, 100, 700), 0.4)
})

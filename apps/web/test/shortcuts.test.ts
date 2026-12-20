import test from 'node:test'
import assert from 'node:assert/strict'
import { SHORTCUTS, shortcutGroups, matchShortcut, shouldPreventDefault } from '../src/shortcuts.ts'

test('播放/暂停：空格、K、媒体播放键', () => {
  assert.equal(matchShortcut({ key: ' ' }), 'toggle')
  assert.equal(matchShortcut({ key: ' ', code: 'Space' }), 'toggle')
  assert.equal(matchShortcut({ key: 'k' }), 'toggle')
  assert.equal(matchShortcut({ key: 'k', ctrlKey: true }), 'search')
  assert.equal(matchShortcut({ key: 'MediaPlayPause', code: 'MediaPlayPause' }), 'toggle')
})

test('方向键：左右 seek、上下音量，Shift 时大步 seek', () => {
  assert.equal(matchShortcut({ key: 'ArrowLeft' }), 'seekBack')
  assert.equal(matchShortcut({ key: 'ArrowRight' }), 'seekForward')
  assert.equal(matchShortcut({ key: 'ArrowLeft', shiftKey: true }), 'seekBigBack')
  assert.equal(matchShortcut({ key: 'ArrowRight', shiftKey: true }), 'seekBigForward')
  assert.equal(matchShortcut({ key: 'ArrowUp' }), 'volumeUp')
  assert.equal(matchShortcut({ key: 'ArrowDown' }), 'volumeDown')
  assert.equal(matchShortcut({ key: 'j' }), 'seekBack')
  assert.equal(matchShortcut({ key: 'l' }), 'seekForward')
})

test('画面与字幕：F/P/S/倍速/字幕延时', () => {
  assert.equal(matchShortcut({ key: 'f' }), 'fullscreen')
  assert.equal(matchShortcut({ key: 'Enter', altKey: true }), 'fullscreen')
  assert.equal(matchShortcut({ key: 'p' }), 'pip')
  assert.equal(matchShortcut({ key: 's' }), 'screenshot')
  assert.equal(matchShortcut({ key: 'd' }), 'danmaku')
  assert.equal(matchShortcut({ key: '[' }), 'speedDown')
  assert.equal(matchShortcut({ key: ']' }), 'speedUp')
  assert.equal(matchShortcut({ key: ',' }), 'subtitleBack')
  assert.equal(matchShortcut({ key: '.' }), 'subtitleForward')
})

test('导航：搜索、帮助、关闭与返回', () => {
  assert.equal(matchShortcut({ key: '/' }), 'search')
  assert.equal(matchShortcut({ key: 'k', metaKey: true }), 'search')
  assert.equal(matchShortcut({ key: '?' }), 'help')
  assert.equal(matchShortcut({ key: 'h' }), 'help')
  assert.equal(matchShortcut({ key: 'H' }), 'help')
  assert.equal(matchShortcut({ key: 'Escape' }), 'close')
  assert.equal(matchShortcut({ key: 'Backspace' }), 'close')
})

test('未定义按键不接管', () => {
  assert.equal(matchShortcut({ key: 'q' }), null)
  assert.equal(matchShortcut({ key: 'Z', ctrlKey: true }), null)
  assert.equal(shouldPreventDefault({ key: ' ' }), true)
  assert.equal(shouldPreventDefault({ key: 'q' }), false)
})

test('快捷键清单完整且分组有序', () => {
  assert.ok(SHORTCUTS.length >= 20)
  for (const s of SHORTCUTS) assert.ok(s.keys.length > 0, `${s.action} 缺少按键`)
  const groups = shortcutGroups()
  assert.deepEqual(groups.map((g) => g.group), ['播放控制', '进度与音量', '画面与字幕', '导航'])
  assert.ok(groups.every((g) => g.items.length > 0))
  const actions = SHORTCUTS.map((s) => s.action)
  assert.equal(new Set(actions).size, actions.length)
})

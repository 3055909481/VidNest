import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const readSrc = (name: string) => readFileSync(new URL(`../src/${name}`, import.meta.url), 'utf8')

function luminance(hex: string): number {
  const n = parseInt(hex.replace('#', ''), 16)
  const ch = [(n >> 16) & 255, (n >> 8) & 255, n & 255].map((v) => {
    const c = v / 255
    return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4)
  })
  return 0.2126 * ch[0] + 0.7152 * ch[1] + 0.0722 * ch[2]
}

function contrastRatio(a: string, b: string): number {
  const [la, lb] = [luminance(a), luminance(b)].sort((x, y) => y - x)
  return (la + 0.05) / (lb + 0.05)
}

test('UI 红线：品牌主按钮配色满足 WCAG AA（对比度 ≥ 4.5:1）', () => {
  assert.ok(contrastRatio('#14c4ba', '#04201f') >= 4.5, '深色主按钮 #14c4ba/#04201f 应达标')
  assert.ok(contrastRatio('#0a8079', '#ffffff') >= 4.5, '浅色主按钮 #0a8079/#fff 应达标')
})

test('UI 红线：桌面端不启用 Dock 涟漪缩放与旧三行顶栏 140px 留白', () => {
  const d = readSrc('desktop.css')
  const app = readSrc('App.tsx')
  assert.equal(d.includes('scale(var(--dock'), false, 'desktop.css 不应残留 scale(var(--dock))')
  assert.equal(app.includes('--dock'), false, 'App.tsx 不应再写入 --dock 鼠标监听变量')
  assert.equal(d.includes('padding-top: 140px'), false, '不应残留旧三行顶栏的 140px 内容留白')
  assert.ok(d.includes('height: 64px'), '桌面单行顶栏应保持 64px 高度')
})

test('UI 红线：继续观看时间复用支持小时的 fmtClock，禁止裸除 60000', () => {
  const app = readSrc('App.tsx')
  assert.ok(app.includes('{fmtClock(pos)} / {fmtClock(dur)}'), '继续观看时间应使用 fmtClock')
  assert.equal(app.includes('Math.floor(ms / 60000)'), false, '不应残留不处理小时的内联分钟格式化')
})

test('UI 红线：移动端底部 Tab 字号不低于 10px（当前为 11px）', () => {
  const apple = readSrc('apple.css')
  assert.equal(/font-size:\s*9px/.test(apple), false, 'apple.css 不应残留 9px 移动 Tab 字号')
  assert.ok(apple.includes('font-size: 11px; gap: 3px; padding: 6px 0;'), '移动 Tab 应为 11px 字号')
})

test('UI 红线：移动端轮播圆点归零 relative 偏移，服务器卡 footer 不绝对定位', () => {
  const vh = readSrc('vidhub.css')
  const dotsRule = vh.match(/(^|\n)\.hero-dots \{[^}]+\}/)?.[0] || ''
  assert.ok(dotsRule.includes('right: auto') && dotsRule.includes('bottom: auto'), 'hero-dots 必须显式重置 right/bottom')
  const footRules = (vh.match(/\.vh-server-card \.foot \{[^}]+\}/g) || []).join('\n')
  assert.equal(footRules.includes('position: absolute'), false, 'vidhub.css 服务器卡 footer 不应绝对定位')
})

test('UI 红线：通用 .primary 不再被后置 CSS 刷成青底白字', () => {
  for (const name of ['vidhub.css', 'addflow.css', 'desktop.css', 'apple.css']) {
    const css = readSrc(name)
    const rules = (css.match(/[^{}]*\.primary\s*\{[^}]+\}/g) || []).map((r) => r.split('{')[1])
    for (const body of rules) {
      if (/color:\s*#fff\b|color:\s*#ffffff\b/i.test(body)) {
        assert.equal(/background:\s*var\(--(?:brand|vh-teal|d-teal)/.test(body), false, `${name} 的 .primary 出现品牌青底白字: ${body.trim()}`)
      }
    }
  }
})

test('UI 红线：首页零顶距仅限 is-fullbleed，搜索/分类页不显示首页分段控件', () => {
  const app = readSrc('App.tsx')
  const d = readSrc('desktop.css')
  assert.ok(app.includes("' is-fullbleed'"), 'App.tsx 应按 is-fullbleed 区分首页出血与搜索/分类页')
  assert.equal(/\.content\.tab-home\s*\{[^}]*padding-top:\s*0/.test(d), false, 'desktop.css 不得对裸 .content.tab-home 设置 padding-top: 0')
  assert.ok(app.includes("{tab === 'home' && !searchOpen && !section && ("), '顶栏「首页/收藏」分段控件仅在首页无搜索/分类时渲染')
})

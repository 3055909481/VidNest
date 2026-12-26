import test from 'node:test'
import assert from 'node:assert/strict'
import {
  DEFAULT_ICON_SOURCES, alternateIconUrl, loadIconPack, matchServerIcon, mergeIconPacks, parseIconPack, refreshMergedIconPack,
} from '../src/iconPacks.ts'

const PACK = JSON.stringify({
  name: 'Emby图标库(圆)@baiitang',
  description: '测试图标库',
  icons: [
    { name: 'Emby', url: 'https://example.com/emby.png' },
    { name: 'Emby', url: 'https://example.com/emby.png' },
    { name: 'Netflix', url: 'https://example.com/netflix.png' },
    { name: 'bad', url: 'not-a-url' },
  ],
})

test('DEFAULT_ICON_SOURCES：包含离歌（首位）、白糖、Gikerwan 三套图标库', () => {
  assert.equal(DEFAULT_ICON_SOURCES.length, 3)
  assert.ok(DEFAULT_ICON_SOURCES[0].url.includes('lige47/QuanX-icon-rule/refs/heads/main/lige-emby-icon.json'))
  assert.ok(DEFAULT_ICON_SOURCES[1].url.includes('baiitang/Sakura/main/Fileball/Yuan/tubiao.json'))
  assert.ok(DEFAULT_ICON_SOURCES[2].url.includes('ginibond/ginibond/main/Icons/collection/tubiao.json'))
})

test('parseIconPack：解析 Fileball 图标包（name/icons），去重并过滤无效 URL', () => {
  const pack = parseIconPack(PACK)
  assert.equal(pack.name, 'Emby图标库(圆)@baiitang')
  assert.equal(pack.description, '测试图标库')
  assert.deepEqual(pack.icons.map((i) => i.name), ['Emby', 'Netflix'])
  assert.equal(pack.icons[0].url, 'https://example.com/emby.png')
})

test('parseIconPack：兼容裸数组与 {名称: URL} 映射，空/非法内容抛错', () => {
  const arr = parseIconPack(JSON.stringify([{ title: 'A', icon: 'https://x.test/a.png' }, { name: 'B', url: 'https://x.test/b.png' }]))
  assert.deepEqual(arr.icons.map((i) => i.url), ['https://x.test/a.png', 'https://x.test/b.png'])
  const map = parseIconPack(JSON.stringify({ '猫猫': 'https://x.test/cat.png', '坏': 123 }))
  assert.deepEqual(map.icons, [{ name: '猫猫', url: 'https://x.test/cat.png' }])
  assert.throws(() => parseIconPack('{"icons":[]}'), /没有可用图标/)
  assert.throws(() => parseIconPack('{bad json'), /不是有效的 JSON/)
})

test('mergeIconPacks 与 refreshMergedIconPack：重复图标以离歌为准', async () => {
  const merged = mergeIconPacks([
    { name: '离歌', icons: [{ name: '终点站', url: 'https://lige.test/terminus.png' }, { name: 'MisakaF', url: 'https://lige.test/misakaf.png' }] },
    { name: '白糖', icons: [{ name: '终点站.png', url: 'https://baitang.test/terminus.png' }, { name: '白糖独有', url: 'https://baitang.test/only.png' }] },
    { name: 'Gikerwan', icons: [{ name: 'misakaf', url: 'https://gikerwan.test/misakaf.png' }, { name: 'Gikerwan独有', url: 'https://gikerwan.test/only.png' }] },
  ])
  assert.equal(merged.icons.length, 4)
  assert.equal(merged.icons.find((i) => i.name === '终点站')?.url, 'https://lige.test/terminus.png')
  assert.equal(merged.icons.find((i) => i.name === 'MisakaF')?.url, 'https://lige.test/misakaf.png')

  const live = await refreshMergedIconPack(DEFAULT_ICON_SOURCES, async (url) => {
    if (url.includes('lige-emby-icon.json')) {
      return JSON.stringify({ icons: [{ name: '终点站', url: 'https://lige.test/t.png' }] })
    }
    if (url.includes('baiitang')) {
      return JSON.stringify({ icons: [{ name: '终点站', url: 'https://baitang.test/t.png' }, { name: '飞跃彩虹', url: 'https://baitang.test/r.png' }] })
    }
    return JSON.stringify({ icons: [{ name: '起点站', url: 'https://gikerwan.test/s.png' }] })
  })
  assert.equal(live.icons.length, 3)
  assert.equal(live.icons[0].url, 'https://lige.test/t.png')
})

test('matchServerIcon：根据 Emby 服务器名精确/包含自动匹配图标，过滤通用词', () => {
  const icons = [
    { name: '终点站', url: 'https://lige.test/terminus.png' },
    { name: 'MisakaF', url: 'https://lige.test/misakaf.png' },
    { name: '飞跃彩虹', url: 'https://baitang.test/rainbow.png' },
  ]
  assert.equal(matchServerIcon(['终点站'], icons), 'https://lige.test/terminus.png')
  assert.equal(matchServerIcon(['🎬 终点站 Emby'], icons), 'https://lige.test/terminus.png')
  assert.equal(matchServerIcon(['Emby · emby.misakaf.org', 'emby.misakaf.org'], icons), 'https://lige.test/misakaf.png')
  assert.equal(matchServerIcon(['Emby', '192.168.1.10'], icons), undefined)
})

test('alternateIconUrl：ghfast 代理与 raw 直连互转', () => {
  const raw = 'https://raw.githubusercontent.com/lige47/QuanX-icon-rule/refs/heads/main/lige-emby-icon.json'
  assert.equal(alternateIconUrl('https://ghfast.top/' + raw), raw)
  assert.equal(alternateIconUrl(raw), 'https://ghfast.top/' + raw)
  assert.equal(alternateIconUrl('https://example.com/a.json'), '')
})

test('loadIconPack：代理失败自动回退 raw 直连', async () => {
  const raw = 'https://raw.githubusercontent.com/lige47/QuanX-icon-rule/refs/heads/main/lige-emby-icon.json'
  const calls: string[] = []
  const pack = await loadIconPack('https://ghfast.top/' + raw, async (u) => {
    calls.push(u)
    if (u.startsWith('https://ghfast.top/')) throw new Error('TLS 失败')
    return PACK
  })
  assert.deepEqual(calls, ['https://ghfast.top/' + raw, raw])
  assert.equal(pack.icons.length, 2)
  await assert.rejects(
    () => loadIconPack('https://example.com/x.json', async () => { throw new Error('404') }),
    /加载失败/,
  )
  await assert.rejects(() => loadIconPack('ftp://x'), /http\(s\)/)
})

import test from 'node:test'
import assert from 'node:assert/strict'
import { alternateIconUrl, loadIconPack, parseIconPack } from '../src/iconPacks.ts'

const PACK = JSON.stringify({
  name: 'Emby图标库(方)@baiitang',
  description: '测试图标库',
  icons: [
    { name: 'Emby', url: 'https://example.com/emby.png' },
    { name: 'Emby', url: 'https://example.com/emby.png' },
    { name: 'Netflix', url: 'https://example.com/netflix.png' },
    { name: 'bad', url: 'not-a-url' },
  ],
})

test('parseIconPack：解析 Fileball 图标包（name/icons），去重并过滤无效 URL', () => {
  const pack = parseIconPack(PACK)
  assert.equal(pack.name, 'Emby图标库(方)@baiitang')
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

test('alternateIconUrl：ghfast 代理与 raw 直连互转', () => {
  const raw = 'https://raw.githubusercontent.com/RebornQ/Emby-icon-collection/refs/heads/main/a/tubiao.json'
  assert.equal(alternateIconUrl('https://ghfast.top/' + raw), raw)
  assert.equal(alternateIconUrl(raw), 'https://ghfast.top/' + raw)
  assert.equal(alternateIconUrl('https://example.com/a.json'), '')
})

test('loadIconPack：代理失败自动回退 raw 直连', async () => {
  const raw = 'https://raw.githubusercontent.com/RebornQ/Emby-icon-collection/refs/heads/main/a/tubiao.json'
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

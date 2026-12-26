import { test } from 'node:test'
import assert from 'node:assert/strict'
import { upgradeBackdropUrl, upgradePosterUrl } from '../src/imageUrl.ts'

test('TMDB 横幅统一升级为 original 原图（兼容存量 w780/w1280 缓存）', () => {
  assert.equal(upgradeBackdropUrl('https://image.tmdb.org/t/p/w780/abc.jpg'), 'https://image.tmdb.org/t/p/original/abc.jpg')
  assert.equal(upgradeBackdropUrl('https://image.tmdb.org/t/p/w1280/xyz.jpg'), 'https://image.tmdb.org/t/p/original/xyz.jpg')
  assert.equal(upgradeBackdropUrl('https://image.tmdb.org/t/p/original/xyz.jpg'), 'https://image.tmdb.org/t/p/original/xyz.jpg')
})

test('TMDB 竖版海报升级为 w780 高清档', () => {
  assert.equal(upgradePosterUrl('https://image.tmdb.org/t/p/w500/p.jpg'), 'https://image.tmdb.org/t/p/w780/p.jpg')
  assert.equal(upgradePosterUrl('https://image.tmdb.org/t/p/w300/p.jpg'), 'https://image.tmdb.org/t/p/w780/p.jpg')
})

test('Emby/Jellyfin Primary 移除 maxHeight=440 小图限制并给高清宽度与质量', () => {
  const p = upgradePosterUrl('http://nas.local:8096/Items/123/Images/Primary?api_key=tok&maxHeight=440')
  const u = new URL(p)
  assert.equal(u.searchParams.get('maxHeight'), null)
  assert.equal(u.searchParams.get('maxWidth'), '900')
  assert.equal(u.searchParams.get('quality'), '92')
  assert.equal(u.searchParams.get('api_key'), 'tok')

  const b = new URL(upgradeBackdropUrl('http://nas.local:8096/Items/123/Images/Primary?api_key=tok&maxWidth=2560&quality=90'))
  assert.equal(b.searchParams.get('maxWidth'), null)
  assert.equal(b.searchParams.get('quality'), null)
  assert.equal(b.searchParams.get('api_key'), 'tok')
})

test('Plex 原图路径与空值保持原样安全返回', () => {
  assert.equal(upgradeBackdropUrl('http://plex:32400/library/metadata/1/art/2?X-Plex-Token=t'), 'http://plex:32400/library/metadata/1/art/2?X-Plex-Token=t')
  assert.equal(upgradePosterUrl(''), '')
  assert.equal(upgradeBackdropUrl(undefined), '')
})

test('Emby/Jellyfin Backdrop 横幅去掉 maxWidth/quality 重编码参数直接返回原图（含存量缓存）', () => {
  const b = new URL(upgradeBackdropUrl('http://nas.local:8096/Items/abc/Images/Backdrop?api_key=tok&maxWidth=3840&quality=90&tag=t1'))
  assert.equal(b.searchParams.get('maxWidth'), null)
  assert.equal(b.searchParams.get('maxHeight'), null)
  assert.equal(b.searchParams.get('quality'), null)
  assert.equal(b.searchParams.get('api_key'), 'tok')
  assert.equal(b.searchParams.get('tag'), 't1')
})

test('upgradeCardBackdropUrl：小卡片横图限制到 960px/w780，不直出原图避免解码内存爆炸', async () => {
  const { upgradeCardBackdropUrl } = await import('../src/imageUrl.ts')
  const tmdb = upgradeCardBackdropUrl('https://image.tmdb.org/t/p/original/abc.jpg')
  assert.equal(tmdb, 'https://image.tmdb.org/t/p/w1280/abc.jpg')
  const emby = upgradeCardBackdropUrl('https://emby.local:8096/Items/x/Images/Backdrop?api_key=tok&maxHeight=2160&quality=100')
  const u = new URL(emby)
  assert.equal(u.searchParams.get('maxWidth'), '1280')
  assert.equal(u.searchParams.get('quality'), '92')
  assert.equal(u.searchParams.get('maxHeight'), null)
  assert.equal(u.searchParams.get('api_key'), 'tok')
})

import test from 'node:test'
import assert from 'node:assert/strict'
import {
  sanitizeFilename, formatBytes, progressOf, slotsAvailable, downloadsSummary,
  parseStoredDownloads, serializeDownloads, MAX_CONCURRENT, type DownloadTask,
} from '../src/downloads.ts'

test('文件名清洗：非法字符、空白、空名、扩展名', () => {
  assert.equal(sanitizeFilename('A/B:C*D?"E<F>G|H'), 'A B C D E F G H.mp4')
  assert.equal(sanitizeFilename('  ..电影 名称..  '), '电影 名称.mp4')
  assert.equal(sanitizeFilename('movie.mkv'), 'movie.mkv')
  assert.equal(sanitizeFilename(''), 'video.mp4')
  assert.equal(sanitizeFilename('a'.repeat(200)).length <= 124, true)
  assert.ok(sanitizeFilename('a'.repeat(200)).endsWith('.mp4'))
})

test('容量格式化', () => {
  assert.equal(formatBytes(0), '0 B')
  assert.equal(formatBytes(1023), '1023 B')
  assert.equal(formatBytes(1024), '1.0 KB')
  assert.equal(formatBytes(5 * 1024 * 1024), '5.0 MB')
  assert.equal(formatBytes(2.5 * 1024 ** 3), '2.50 GB')
})

test('进度与并发调度', () => {
  assert.equal(progressOf({ received: 50, total: 200 }), 25)
  assert.equal(progressOf({ received: 300, total: 200 }), 100)
  assert.equal(progressOf({ received: 50, total: 0 }), null)
  const tasks: Pick<DownloadTask, 'status'>[] = [
    { status: 'downloading' }, { status: 'downloading' }, { status: 'queued' }, { status: 'done' }, { status: 'error' },
  ]
  assert.equal(slotsAvailable(tasks), 0)
  assert.equal(slotsAvailable([{ status: 'done' }, { status: 'queued' }]), MAX_CONCURRENT)
  assert.equal(slotsAvailable([{ status: 'downloading' }], 3), 2)
  assert.deepEqual(downloadsSummary(tasks), { active: 2, queued: 1, done: 1, failed: 1 })
})

test('读取本地下载记录：校验、去 URL、中断任务转为可重试错误', () => {
  assert.deepEqual(parseStoredDownloads(null), [])
  assert.deepEqual(parseStoredDownloads('not json'), [])
  assert.deepEqual(parseStoredDownloads('{"a":1}'), [])
  const raw = JSON.stringify([
    { id: 'dl-1', title: '进行中的影片', status: 'downloading', url: 'http://x/v.mp4?api_key=SECRET', total: 100, received: 50, addedAt: 10, fileName: '进行中的影片.mp4' },
    { id: 'dl-2', title: '排队影片', status: 'queued', url: 'http://x/q.mp4' },
    { id: 'dl-3', title: '完成影片', status: 'done', url: 'http://x/d.mp4', total: 2048, received: 2048, addedAt: 5 },
    { id: '', title: '缺 id' },
    { title: '缺 id' },
    null,
  ])
  const list = parseStoredDownloads(raw)
  assert.equal(list.length, 3)
  assert.equal(list[0].status, 'error')
  assert.match(list[0].error || '', /中断/)
  assert.equal(list[0].url, '') // URL 不落盘
  assert.equal(list[1].status, 'error')
  assert.equal(list[2].status, 'done')
  assert.equal(list[2].fileName, 'done.mp4'.replace('done', '完成影片'))
})

test('序列化不保存流地址（避免 api_key 进入 localStorage）', () => {
  const tasks: DownloadTask[] = [{
    id: 'dl-1', itemId: 'm1', title: '测试', url: 'http://host/Videos/1/stream?api_key=SECRET',
    total: 10, received: 0, status: 'done', addedAt: 1, fileName: '测试.mp4',
  }]
  const raw = serializeDownloads(tasks)
  assert.ok(!raw.includes('SECRET'))
  assert.ok(raw.includes('测试'))
  const parsed = JSON.parse(raw)
  assert.equal(parsed[0].url, '')
})

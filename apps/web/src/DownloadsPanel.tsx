// 下载管理面板：展示下载队列 / 已完成列表，支持取消、重试、删除、清除已完成。
import { useEffect, useState } from 'react'
import {
  subscribeDownloads, cancelDownload, retryDownload, removeDownload,
  progressOf, formatBytes, type DownloadTask,
} from './downloads'

export default function DownloadsPanel({ notify }: { notify?: (s: string) => void }) {
  const [tasks, setTasks] = useState<DownloadTask[]>([])
  const [tab, setTab] = useState<'正在下载' | '已下载'>('正在下载')
  useEffect(() => subscribeDownloads(setTasks), [])

  const active = tasks.filter((t) => t.status !== 'done')
  const done = tasks.filter((t) => t.status === 'done')
  const list = tab === '正在下载' ? active : done

  const statusText = (t: DownloadTask) => {
    if (t.status === 'done') return formatBytes(t.total || t.received)
    if (t.status === 'error') return `失败：${t.error || '未知错误'}`
    if (t.status === 'canceled') return '已取消'
    const pct = progressOf(t)
    const size = t.total ? `${formatBytes(t.received)} / ${formatBytes(t.total)}` : formatBytes(t.received)
    return t.status === 'queued' ? `排队中 · ${size}` : `下载中 ${pct === null ? '' : pct + '%'} · ${size}`
  }

  return (
    <div className="vh-downloads">
      <div className="vh-tabs">
        {(['正在下载', '已下载'] as const).map((t) => (
          <button key={t} className={tab === t ? 'on' : ''} onClick={() => setTab(t)}>
            {t}{t === '正在下载' && active.length ? ` (${active.length})` : ''}{t === '已下载' && done.length ? ` (${done.length})` : ''}
          </button>
        ))}
      </div>

      {!list.length && <div className="vh-empty-download">
        <div className="circle">▤</div><strong>{tab === '正在下载' ? '没有正在下载的任务' : '还没有下载完成的影片'}</strong>
        <div className="vh-subnote" style={{ marginTop: 12 }}>
          播放时在「···」菜单点「下载当前影片」即可离线保存（浏览器 / Windows 客户端直接保存到本机下载目录）
        </div>
      </div>}

      <div className="vh-dl-list">
        {list.map((t) => {
          const pct = progressOf(t)
          return (
            <div className="vh-dl-row" key={t.id}>
              <div className="vh-dl-poster" style={t.poster ? { backgroundImage: `url(${t.poster})` } : undefined}>{!t.poster && '▤'}</div>
              <div className="vh-dl-main">
                <strong>{t.title}</strong>
                <small className={t.status === 'error' ? 'err' : ''}>{statusText(t)}</small>
                <div className="vh-dl-bar"><i style={{ width: `${t.status === 'done' ? 100 : (pct ?? 8)}%` }} /></div>
                <div className="vh-dl-actions">
                  {(t.status === 'downloading' || t.status === 'queued') &&
                    <button onClick={() => { cancelDownload(t.id); notify?.('已取消下载') }}>取消</button>}
                  {(t.status === 'error' || t.status === 'canceled') &&
                    <button onClick={() => { retryDownload(t.id); notify?.('已重新加入下载队列') }}>重试</button>}
                  {t.status === 'done' && <span className="ok">已保存到本机</span>}
                  <button className="danger" onClick={() => removeDownload(t.id)}>删除</button>
                </div>
              </div>
            </div>
          )
        })}
      </div>
    </div>
  )
}

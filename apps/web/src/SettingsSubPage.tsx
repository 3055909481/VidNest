import { useEffect } from 'react'
import { createPortal } from 'react-dom'
import type { ClientConfig } from './config'
import DownloadsPanel from './DownloadsPanel'
import { clearFinishedDownloads } from './downloads'
import { IconChevronLeft } from './uiIcons'

type Update = (mutate: (d: ClientConfig) => void, keys: string[]) => void

interface SubRow {
  label: string
  value?: string
  toggle?: boolean
  onToggle?: () => void
  onClick?: () => void
  muted?: boolean
  greenCheck?: boolean
}
interface SubGroup { title?: string; rows: SubRow[]; note?: string }

function Row(props: { r: SubRow }) {
  const { r } = props
  return (
    <button className={r.muted ? 'vh-subrow muted' : 'vh-subrow'} onClick={r.onClick || r.onToggle}>
      <span>{r.label}</span>
      {r.value && <span className="val">{r.value}</span>}
      {r.toggle !== undefined && <span className={`vh-switch ${r.toggle ? 'on' : ''}`} />}
      {r.greenCheck !== undefined && <span className="val" style={{ fontSize: 17 }}>{r.greenCheck ? '☑' : '☐'}</span>}
      {r.onClick && !r.value && <span className="chev">›</span>}
    </button>
  )
}

export default function SettingsSubPage(props: {
  name: string; onClose: () => void; cfg: ClientConfig
  update: Update; notify: (s: string) => void
  onPull: () => void; onPushAll: () => void; onRescanAll: () => void; onRefreshServers?: () => void
}) {
  const { name, onClose, cfg, update, notify, onPull, onPushAll, onRescanAll, onRefreshServers } = props
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.preventDefault()
        e.stopPropagation()
        onClose()
      }
    }
    window.addEventListener('keydown', onKey, true)
    return () => window.removeEventListener('keydown', onKey, true)
  }, [onClose])
  const p = cfg.preferences
  const say = (s: string) => () => notify(s)
  const pref = (fn: (d: ClientConfig) => void) => () => update(fn, ['preferences'])
  const groups: SubGroup[] = []
  const items = cfg.library_index
  const lastUpdate = items.length ? new Date(items.reduce((m, i) => Math.max(m, i.addedAt || 0), 0)).toLocaleString('zh-CN') : '—'
  const taggedCount = items.reduce((n, i) => n + ((i.genres?.length ?? 0) > 0 ? 1 : 0), 0)
  const genreKindCount = new Set(items.flatMap((i) => i.genres ?? [])).size

  if (name === '通用') {
    groups.push({ rows: [
      { label: '封面图样式', value: p.backgroundStyle === 'portrait' ? '竖版（2:3）' : p.backgroundStyle === 'landscape' ? '横版（16:9）' : '跟随主题（Cuvee 横版）', onClick: pref((d) => { d.preferences.backgroundStyle = d.preferences.backgroundStyle === 'auto' ? 'landscape' : d.preferences.backgroundStyle === 'landscape' ? 'portrait' : 'auto' }) },
      { label: '显示轮播图', toggle: p.showHero !== false, onToggle: pref((d) => { d.preferences.showHero = d.preferences.showHero === false }) },
      { label: '隐藏剧透', toggle: p.hideSpoiler === true, onToggle: pref((d) => { d.preferences.hideSpoiler = !d.preferences.hideSpoiler }) },
      { label: '显示评分角标', toggle: p.showRatingBadge !== false, onToggle: pref((d) => { d.preferences.showRatingBadge = d.preferences.showRatingBadge === false }) },
      { label: '显示更多评分', toggle: p.showMoreRatings !== false, onToggle: pref((d) => { d.preferences.showMoreRatings = d.preferences.showMoreRatings === false }) },
      { label: '媒体排序方式', value: '添加日期 ↓', onClick: say('媒体库按添加日期排序') },
      { label: '文件排序方式', value: '添加日期 ↓', onClick: say('文件按添加日期排序') },
      { label: '外观', value: p.theme === 'auto' ? '自动' : p.theme === 'cuvee' ? 'Cuvee 灵动' : p.theme === 'dark' ? '深色' : '浅色', onClick: pref((d) => { d.preferences.theme = d.preferences.theme === 'dark' ? 'cuvee' : d.preferences.theme === 'cuvee' ? 'light' : d.preferences.theme === 'light' ? 'auto' : 'dark' }) },
      { label: '在线影视数据语言', value: '自动', onClick: say('在线影视数据语言跟随 TMDB 结果') },
    ] })
    groups.push({ title: '下载', rows: [
      { label: '允许使用蜂窝网络', toggle: false, onToggle: say('移动端网络策略需原生客户端设置') },
      { label: '并发数', value: '3', onClick: say('下载并发由客户端管理') },
      { label: '显示悬浮窗', toggle: true, onToggle: say('悬浮窗需原生客户端') },
      { label: '播放时暂停', toggle: false, onToggle: say('需原生客户端') },
    ] })
  } else if (name === '资源') {
    groups.push({ rows: [] })
    groups.push({ title: '文件源', rows: cfg.file_sources.flatMap((s) => (s.folders.length ? s.folders : ['/']).map((f) => ({
      label: f === '/' ? s.name : f.split('/').filter(Boolean).pop() || s.name,
      greenCheck: s.enabled,
      onClick: () => update((d) => {
        const x = d.file_sources.find((y) => y.id === s.id); if (x) x.enabled = !x.enabled
      }, ['file_sources']),
      value: undefined,
    }))) as SubRow[], note: '取消勾选会隐藏该文件源的影片' })
  } else if (name === '同步') {
    groups.push({ title: '同步 VidRidge 账号数据', rows: [
      { label: '以此设备数据覆盖账号云端', onClick: onPushAll },
      { label: '以此账号云端数据覆盖此设备', onClick: onPull },
    ], note: '同步的数据只包含存储、文件源和影视服务器。' })
    groups.push({ rows: [{ label: 'Trakt', value: '未连接', onClick: say('Trakt 连接暂未开放') }] })
  } else if (name === '播放') {
    groups.push({ rows: [
      { label: '快进间隔', value: `${p.seekSeconds || 10}秒`, onClick: pref((d) => { const n = [5, 10, 15, 30]; d.preferences.seekSeconds = n[(n.indexOf(d.preferences.seekSeconds || 10) + 1) % n.length] }) },
      { label: '快退间隔', value: `${p.seekSeconds || 10}秒`, onClick: pref((d) => { const n = [5, 10, 15, 30]; d.preferences.seekSeconds = n[(n.indexOf(d.preferences.seekSeconds || 10) + 1) % n.length] }) },
      { label: '长按倍速播放', value: '2倍', onClick: say('长按倍速需原生播放器') },
      { label: '继续播放', value: '继续播放', onClick: say('进度已自动跨设备同步') },
      { label: '连续播放', toggle: true, onToggle: say('连续播放需原生客户端') },
      { label: '播放列表循环播放', toggle: false, onToggle: say('需原生客户端') },
      { label: '自动跳过片头和片尾时间', toggle: p.autoSkipIntro, onToggle: pref((d) => { d.preferences.autoSkipIntro = !d.preferences.autoSkipIntro }) },
      { label: '播放超过 95% 后自动标记为已观看', toggle: true, onToggle: say('已默认启用，进度写入本机并同步') },
      { label: '始终记住播放速度', value: `${p.rate}x`, onClick: pref((d) => { const n = [0.75, 1, 1.25, 1.5, 2]; d.preferences.rate = n[(n.indexOf(d.preferences.rate) + 1) % n.length] }) },
      { label: '硬件加速', toggle: true, onToggle: say('浏览器解码由系统管理') },
      { label: '自动切换到画中画', toggle: false, onToggle: say('可在播放器中手动开启画中画') },
      { label: '触感反馈', toggle: true, onToggle: say('需原生客户端') },
      { label: '蜂窝网络播放提醒', toggle: true, onToggle: say('需原生客户端') },
    ] })
  } else if (name === '播放器界面') {
    groups.push({ rows: [
      { label: '自动隐藏播放控制面板', value: '5秒', onClick: say('播放器控件 4 秒无操作自动隐藏') },
      { label: '进度条右侧时间', value: '视频总时长', onClick: say('进度条右侧显示视频总时长') },
      { label: '双击屏幕两侧快进/快退', toggle: true, onToggle: say('双击快进需原生播放器') },
      { label: '默认横向显示', toggle: true, onToggle: say('横屏方向由设备/客户端控制') },
    ] })
  } else if (name === '字幕和音轨') {
    groups.push({ rows: [
      { label: '自动加载外挂字幕规则', value: '同目录…字幕', onClick: say('浏览器版可在播放器「加载本地字幕…」手动选择 SRT/VTT') },
      { label: '自动加载内置字幕', toggle: true, onToggle: say('内封字幕解析需原生客户端') },
      { label: '自动加载内置字幕语言', value: '简体中文', onClick: say('需原生客户端') },
      { label: '在线字幕搜索语言', value: '简体中文', onClick: say('在线字幕需 OpenSubtitles 配置') },
    ] })
    groups.push({ rows: [{ label: '默认音轨语言', value: '简体中文', onClick: say('内封音轨切换需原生客户端') }] })
  } else if (name === '隐私与安全') {
    groups.push({ rows: [
      { label: '用户密码', toggle: false, onToggle: say('应用锁需原生客户端') },
      { label: '使用生物识别', toggle: false, muted: true, onToggle: say('请先开启用户密码') },
      { label: '修改密码', onClick: say('账号密码请在服务端登录页修改') },
    ] })
    groups.push({ rows: [
      { label: '进入App时需要密码', toggle: false, onToggle: say('需原生客户端') },
      { label: '显示隐私目录时需要密码', toggle: false, onToggle: say('需原生客户端') },
      { label: '显示隐私服务器时需要密码', toggle: false, onToggle: say('需原生客户端') },
    ] })
  }

  return createPortal(
    <div className="vh-subpage-mask" onClick={onClose}>
    <div className="vh-subpage" role="dialog" aria-modal="true" aria-label={name} onClick={(e) => e.stopPropagation()}>
      <div className="vh-subhead">
        <button onClick={onClose} aria-label="返回"><IconChevronLeft size={19} /></button><h1>{name}</h1>
        {name === '下载' && <button className="right" onClick={() => { clearFinishedDownloads(); notify('已清除下载记录') }}>清除已完成</button>}
      </div>
      <div className="vh-subbody">
        {name === '未成年人模式' && <div style={{ textAlign: 'center', paddingTop: 40 }}>
          <div style={{ fontSize: 80, color: '#10b9b0' }}>◈</div>
          <h2 style={{ fontSize: 18, margin: '30px 0 24px' }}>未成年人模式未开启</h2>
          <div className="vh-subnote" style={{ textAlign: 'left' }}>
            <p>🔒 开启未成年人模式时，需设置独立密码。关闭未成年人模式时，必须输入同样的独立密码进行验证</p>
            <p>◷ 自动开启时间锁，每日使用时长不超过1小时，每日22:00至次日06:00期间无法使用</p>
            <p>▣ 无法进行付费购买VIP会员服务的操作</p>
          </div>
          <button className="vh-bigbtn" onClick={say('未成年人模式需原生客户端实现')}>开启未成年人模式</button>
        </div>}

        {name === '下载' && <DownloadsPanel notify={notify} />}

        {name === '资源' && <>
          <div className="vh-group" style={{ padding: 18 }}>
            <h3 style={{ textAlign: 'center', margin: '0 0 16px' }}>媒体库</h3>
            <div className="vh-stats">
              <div className="vh-stat"><b>{items.filter((i) => i.kind === 'movie').length}</b><small>电影</small></div>
              <div className="vh-stat"><b>{items.filter((i) => i.kind === 'episode').length}</b><small>电视剧</small></div>
              <div className="vh-stat"><b>{items.filter((i) => i.kind !== 'movie' && i.kind !== 'episode').length}</b><small>其他</small></div>
            </div>
            <div className="vh-subnote" style={{ textAlign: 'center', padding: '16px 0 6px' }}>
              总视频文件数：<span style={{ color: '#10b9b0' }}>{items.length}</span> · 分类标签：<span style={{ color: '#10b9b0' }}>{taggedCount}</span> 部（{genreKindCount} 类）<br />上次更新时间：{lastUpdate}
            </div>
            <button className="vh-subrow" style={{ padding: '14px 0' }} onClick={onRescanAll}><span className="val">重新扫描文件</span></button>
            <button className="vh-subrow" style={{ padding: '14px 0' }} onClick={() => (onRefreshServers ? onRefreshServers() : notify('没有可刷新的影视服务器'))}><span className="val">刷新在线影视数据</span></button>
            <button className="vh-subrow" style={{ padding: '14px 0' }} onClick={say('图片缓存由客户端/服务端辅助模式管理')}>
              <span>缓存图片和视频数据</span><span className="val">清除</span></button>
            <button className="vh-subrow" style={{ padding: '14px 0' }} onClick={say('字幕缓存需原生客户端')}>
              <span>缓存字幕文件 (0 B)</span><span className="val">清除</span></button>
          </div>
        </>}

        {groups.map((g, gi) => (
          <div key={gi}>
            {g.title && <div className="vh-subgroup-title">{g.title}</div>}
            {g.rows.length > 0 && <div className="vh-group">{g.rows.map((r, i) => <Row r={r} key={r.label + i} />)}</div>}
            {g.note && <div className="vh-subnote">{g.note}</div>}
          </div>
        ))}
      </div>
    </div>
    </div>,
    document.body,
  )
}

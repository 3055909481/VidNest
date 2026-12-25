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

test('UI 红线：品牌主按钮与绿胶囊配色满足 WCAG AA（对比度 ≥ 4.5:1）', () => {
  assert.ok(contrastRatio('#00b574', '#032016') >= 4.5, '深色主按钮 #00b574/#032016 应达标')
  assert.ok(contrastRatio('#008252', '#ffffff') >= 4.5, '浅色主按钮与绿胶囊 #008252/#fff 应达标')
  assert.ok(contrastRatio('#00c67b', '#0a0a0b') >= 4.5, '深色强调文字 #00c67b 在深底应达标')
})

test('UI 红线：桌面参考 VidHub TV 双行顶栏，不启用 Dock 涟漪，品牌色不被海报环境色劫持', () => {
  const d = readSrc('desktop.css')
  const app = readSrc('App.tsx')
  assert.equal(d.includes('scale(var(--dock'), false, 'desktop.css 不应残留 scale(var(--dock))')
  assert.equal(app.includes('--dock'), false, 'App.tsx 不应再写入 --dock 鼠标监听变量')
  assert.equal(d.includes('padding-top: 140px'), false, '不应残留旧三行顶栏的 140px 内容留白')
  assert.ok(d.includes('--top-h: 92px'), '桌面双行 TV 式顶栏应定义紧凑 92px 高度 Token')
  assert.ok(app.includes('className="tv-top-row"') && app.includes('className="tv-navrow"'), '顶栏应包含 TV 式双行结构')
  assert.ok(app.includes("['servers', '影视服务器']"), '桌面主导航应对齐 VidHub 命名「影视服务器」')
  assert.equal(/--d-teal:\s*var\(--amb-accent/.test(d), false, '--d-teal 不应再跟随海报动态色 --amb-accent 变化')
})

test('UI 红线：Windows 键鼠适配——设置可 Esc 返回，:focus-visible 与鼠标点击区分', () => {
  const d = readSrc('desktop.css')
  const app = readSrc('App.tsx')
  assert.ok(app.includes("else if (tab === 'settings') switchTab(lastMainTabRef.current)"), 'Esc 应从设置返回最近主标签')
  assert.ok(d.includes(':focus:not(:focus-visible)') && d.includes(':focus-visible'), 'desktop.css 应区分鼠标点击焦点与键盘 :focus-visible 焦点环')
  assert.ok(d.includes('.settings-page .vh-group .vh-row-item .vh-icon { display: none; }'), '桌面设置行应隐藏左侧彩色方块图标以对齐 VidHub')
  assert.ok(/(^|\n)\.tv-brand-group, \.tv-actions, \.tv-navrow, \.tv-top-row, \.tv-right-group, \.tv-subtabs \{ display: none; \}/m.test(d), '桌面顶栏行容器必须全局默认隐藏，仅在 desktop 平台显示')
})

test('UI 红线：Hero 轮播保持纯展示无播放/详情按钮，点击进入详情再播放（对齐 VidHub）', () => {
  const app = readSrc('App.tsx')
  assert.equal(app.includes('vh-hero-actions'), false, 'Hero 不应再放 vh-hero-actions 按钮组')
  assert.equal(app.includes('vh-hero-play'), false, 'Hero 内不应放 vh-hero-play 按钮')
  assert.ok(app.includes('onClick={() => { if (skipHeroClick.current) { skipHeroClick.current = false; return } onOpen(hero) }'), '点击 Hero 应直接进入详情 onOpen(hero)')
})

test('UI 红线：桌面轮播多图常驻叠放做真交叉溶解，通铺到顶且移动端只显示当前图', () => {
  const d = readSrc('desktop.css')
  const app = readSrc('App.tsx')
  assert.ok(app.includes('heroes.map((h, i) => ('), 'Hero 背景应按 heroes 全量挂载以保留旧图参与渐隐')
  assert.ok(app.includes("'vh-hero-bg vh-hero-item is-active'"), '当前轮播项应带 vh-hero-item is-active 类')
  assert.equal(app.includes('vh-hero-bg-soft'), false, '不应再渲染多余的 vh-hero-bg-soft 副本层')
  assert.ok(/(^|\n)\.vh-hero-item:not\(\.is-active\) \{ display: none; \}/m.test(d), '非桌面端必须裸规则隐藏非当前轮播图')
  const activeRule = d.match(/\.home > \.vh-hero \.vh-hero-bg\.vh-hero-item\.is-active \{[^}]+\}/)?.[0] || ''
  assert.ok(activeRule.includes('opacity: 1') && activeRule.includes('transition-duration: .72s'), '当前轮播图应有 .72s 透明度渐显过渡')
  const baseRule = d.match(/\.home > \.vh-hero \.vh-hero-bg\.vh-hero-item \{[^}]+\}/)?.[0] || ''
  assert.ok(baseRule.includes('display: block') && baseRule.includes('animation: none') && baseRule.includes('transition-delay: .8s'), '桌面非当前图应常驻底层延迟归零，关闭 vhHeroIn 闪烁动画')
  assert.ok(d.includes('.home > .vh-hero { isolation: isolate; margin-top: 0; border-radius: 0; }'), 'Hero 应建立层叠上下文并顶到视口顶边 0 圆角')
})

test('UI 红线：桌面主页顶栏按钮 hover 底色统一且带微动效与按压回弹', () => {
  const d = readSrc('desktop.css')
  assert.ok(d.includes('--tb-hover-bg: rgba(255, 255, 255, .13);') && d.includes('--tb-hover-bg: rgba(15, 23, 42, .08);'), '应定义深/浅主题统一的 --tb-hover-bg Token')
  assert.ok(d.includes(':is(.tv-qbtn, .tv-source, .tv-icon, .tv-tab, .tv-subtab):not(.active):not(:active):hover'), '非激活顶栏按钮应共享同一条 hover 规则')
  assert.ok(d.includes('.topbar .tv-brand-mark:not(:active):hover'), '品牌 Logo 按钮也应有统一 hover 反馈')
  assert.ok(d.includes('transform: translateY(-1.5px);'), 'hover 应有统一微抬升动效')
  assert.ok(d.includes('transform: translateY(0) scale(.95);'), '按压 :active 应有 scale(.95) 回弹')
  assert.ok(d.includes('.tv-source:hover .tv-caret { transform: rotate(180deg);'), '来源按钮 hover 应有箭头翻转微动效')
  assert.ok(d.includes('.tv-icon-refresh:hover .tv-glyph'), '刷新按钮 hover 应有旋转动效')
  assert.ok(d.includes('button:focus:not(:focus-visible)'), '统一 hover 后仍须保留鼠标焦点无粗框修复')
})

test('UI 红线：顶栏快捷图标在选中/悬浮/键盘聚焦时原位展开显示具体文字（对齐 VidHub）', () => {
  const d = readSrc('desktop.css')
  const app = readSrc('App.tsx')
  for (const label of ['搜索', '刷新', '媒体管理', '云端同步', '文件源', '服务器']) {
    assert.ok(app.includes(`className="tv-icon-label" aria-hidden="true">${label}</span>`), `图标缺少展开文字标签：${label}`)
  }
  assert.ok(d.includes('.topbar .tv-icon > span:not(.tv-glyph):not(.tv-icon-label)'), '桌面顶栏不得再把 .tv-icon-label 隐藏掉')
  assert.ok(d.includes('.topbar .tv-icon:is(:hover, .active, :focus-visible) > .tv-icon-label'), '悬浮/选中/键盘聚焦都应展开文字标签')
  assert.ok(d.includes('padding .28s cubic-bezier(.32, .72, 0, 1)'), '图标胶囊展开应同步过渡水平内边距')
})

test('UI 红线：主界面 Logo 使用应用图标中心播放图标素材，字标为正立粗体 + 上方副标', () => {
  const d = readSrc('desktop.css')
  const app = readSrc('App.tsx')
  assert.ok(app.includes('<img className="tv-logo-icon" src="/brand-play.png"'), '桌面顶栏 Logo 应引用中心播放图标 brand-play.png')
  const png = readFileSync(new URL('../public/brand-play.png', import.meta.url))
  assert.ok(png.length > 5000, 'brand-play.png 透明图标资源应存在且非空')
  assert.ok(app.includes('<span className="tv-brand-tag">个人媒体中心</span>'), '字标上方应有 VidHub 式副标行')
  const brandRule = d.match(/:root\[data-platform="desktop"\] \.topbar \.tv-brand \{[^}]+\}/)?.[0] || ''
  assert.ok(brandRule.includes('font-style: normal') && brandRule.includes('font-weight: 700'), 'VidRidge 字标应为正立粗体，不用旧斜体')
})

test('UI 红线：首页不再渲染冗余的 vh-quick-row 分类快捷胶囊条与写死的「我的媒体」混排行', () => {
  const app = readSrc('App.tsx')
  assert.equal(app.includes('vh-quick-row'), false, '首页不应再渲染 vh-quick-row 快捷胶囊条（与下方分类行入口重复）')
  assert.equal(app.includes('<h2>我的媒体</h2>'), false, '首页不应再渲染不受栏目配置控制且与分类行重复的写死「我的媒体」行')
})

test('UI 红线：桌面 Hero 背景不向下出血、无滚动视差错位、顶部少裁切且遮罩平滑收到底色', () => {
  const d = readSrc('desktop.css')
  const app = readSrc('App.tsx')
  assert.equal(app.includes("setProperty('--vh-parallax'"), false, '不应再设置 --vh-parallax 让背景层相对遮罩下移错位')
  assert.ok(d.includes('inset: 0 !important;'), 'Hero 背景与遮罩必须限定在 inset:0 内不向下出血')
  assert.ok(d.includes('background-position: center 10% !important;'), 'Hero 背景定位应上移保护人物头部，不用裁头严重的 28%/32%')
  assert.ok(d.includes('overflow: hidden !important; margin-top: 0 !important; border-radius: 0;'), 'Hero 容器应 overflow:hidden 裁住内部层')
  assert.ok(/margin-top: 12px !important;/.test(d), '首行应使用正间距 12px 不与 Hero 叠压')
})

test('UI 红线：海报与横幅清晰度走高清档（TMDB original/w780，Emby Primary 不再限 440 高）', () => {
  const scraper = readSrc('scraper.ts')
  const conn = readSrc('connectors.ts')
  const app = readSrc('App.tsx')
  const posterImg = readSrc('PosterImg.tsx')
  assert.ok(scraper.includes('${IMG}/original${hit.backdrop_path}'), 'TMDB 新抓横幅应直接写 original 原图')
  assert.ok(scraper.includes('${IMG}/w780${hit.poster_path}'), 'TMDB 新抓海报应为 w780')
  assert.equal(conn.includes('maxHeight=440'), false, '服务器竖版海报不应再用 maxHeight=440 低清参数')
  assert.ok(app.includes('upgradeBackdropUrl(') && (app.includes('upgradePosterUrl(') || posterImg.includes('upgradePosterUrl(')), '显示层 PosterImg/backdropOf 应对存量缓存做高清升级')
})

test('UI 红线：详情页剧集区置顶且含选季下拉、横版缩略图卡、10集分段与查看全部网格（对齐 VidHub）', () => {
  const det = readSrc('DetailView.tsx')
  const d = readSrc('desktop.css')
  const posEpSection = det.indexOf('vd-ep-section')
  const posCast = det.indexOf('演职人员')
  assert.ok(posEpSection > 0 && posCast > posEpSection, '剧集区应位于演职人员/相关影片之前（正文首块）')
  assert.ok(det.includes('vd-season-menu') && det.includes('vd-season-btn'), '应有第 X 季胶囊下拉选季')
  assert.ok(det.includes('EpisodeThumb') && det.includes('ep.thumb'), '剧集卡片应使用单集缩略图 thumb 并带回退链')
  assert.ok(det.includes('vd-ep-ranges') && det.includes('chunkEpisodeRanges'), '应有 1-10 / 11-16 分段切换')
  assert.ok(det.includes('vd-all-grid') && det.includes('查看全部'), '查看全部应打开全屏剧集网格')
  assert.ok(det.includes('vd-play-pill') && det.includes('继续播放'), '主按钮应为白胶囊并支持「继续播放 mm:ss」')
  assert.ok(d.includes('.vd-all-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr));'), '全览剧集网格应为 4 列')
  assert.equal(det.includes('剧集快速选择'), false, '旧的文字按钮 ep-grid 快速选择应已替换')
})

test('UI 红线：播放器底栏按用户习惯左右分区（左播放控制+时间，右设置工具，全屏最右）', () => {
  const pv = readSrc('PlayerView.tsx')
  const start = pv.indexOf('<div className="vp-row">')
  const end = pv.indexOf('{locked && <button', start)
  const row = pv.slice(start, end)
  assert.ok(start > 0 && end > start, '应找到播放器底栏行')
  const posTransport = row.indexOf('vp-transport')
  const posRight = row.indexOf('vp-group-right')
  assert.ok(posTransport > 0 && posRight > posTransport, '左侧播放控制组应位于右侧设置组之前')
  const left = row.slice(posTransport, posRight)
  const right = row.slice(posRight)
  const lPrev = left.indexOf('vp-prev-ep'), lBack = left.indexOf('后退 10 秒'), lPlay = left.indexOf('vp-btn-play')
  const lFwd = left.indexOf('前进 10 秒'), lNext = left.indexOf('vp-next-ep'), lTime = left.indexOf('className="vp-time"')
  assert.ok(lPrev > 0 && lBack > lPrev && lPlay > lBack && lFwd > lPlay && lNext > lFwd && lTime > lNext, '左侧顺序必须为：上一集→后退10s→播放→快进10s→下一集→时间')
  const iSpeed = right.indexOf('title="倍速'), iVid = right.indexOf('>视频<'), iAud = right.indexOf('>音频<'), iSub = right.indexOf('>字幕<')
  const iDm = right.indexOf('>弹幕<'), iPl = right.indexOf('vp-playlist-pill'), iVol = right.indexOf('className="vp-vol"')
  const iMore = right.indexOf('vp-dsk-more'), iFs = right.indexOf('vp-fullscreen-btn')
  assert.ok(iSpeed > 0 && iVid > iSpeed && iAud > iVid && iSub > iAud && iDm > iSub && iPl > iDm && iVol > iPl && iMore > iVol && iFs > iMore, '右侧顺序必须为：倍速(1.0x)→视频→音频→字幕→弹幕→选集→音量→更多(···)→全屏')
  assert.equal(pv.includes('vp-progress-times'), false, '不应保留多余的双端时间行，只显示一份当前/总时长')
})

test('UI 红线：播放器支持真正的下一集/播放列表选集抽屉与断点续播（对齐 VidHub 左滑抽屉）', () => {
  const pv = readSrc('PlayerView.tsx')
  const d = readSrc('desktop.css')
  assert.ok(pv.includes("openPanel('playlist')") && pv.includes('播放列表'), '播放器应有「播放列表」入口打开选集面板')
  assert.ok(pv.includes('aria-label="下一集"') && pv.includes('switchEpisode'), '播放器应有「下一集」按钮与剧集切换函数')
  assert.ok(pv.includes("if (nextEp) switchEpisode(nextEp); else switchVariant(1)"), '快捷键下一项应优先切下一集而不是同片换版本')
  assert.ok(pv.includes("onSwitchRef.current(nx)"), '剧集播完应自动连播下一集')
  assert.ok(pv.includes('pendingSeekMsRef.current = startMs') || pv.includes('engineRef.current?.seek(startMs)'), '断点续播应在内核加载/元数据就绪后 seek 到 startMs')
  assert.ok(pv.includes('vp-ep-item') && pv.includes('playlistItemLabel'), '播放列表项应展示 剧名 第X季 第Y集 - 集名')
  assert.ok(d.includes('.vh-player-panel.vp-drawer') && d.includes('right: 0; left: auto'), '桌面右侧按钮组打开的选集/设置抽屉应在右侧滑出（与按钮同侧）')
  assert.ok(d.includes('.vp-ep-item.current') && d.includes('background: #ffffff; color: #121417'), '当前播放项应为白底黑字并带勾选标识')
  assert.ok(pv.includes('openPopup(\'speed\', \'right\'') && pv.includes('vp-pop-left') && pv.includes('vp-pop-right'), '浮动弹窗应跟随触发按钮所在侧（右侧按钮弹右侧、左侧按钮弹左侧）')
  assert.ok(d.includes('.vh-player-popup.vp-pop-right') && d.includes('.vh-player-popup.vp-pop-left'), 'CSS 应同时提供弹窗左/右两侧定位规则')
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

test('UI 红线：左右布局开关收进设置页不放在主页顶栏，且 mirrorLayout 镜像 CSS 完整生效', () => {
  const app = readSrc('App.tsx')
  const settings = readSrc('SettingsPage.tsx')
  const d = readSrc('desktop.css')
  assert.equal(app.includes('tv-mirror-btn'), false, '主页顶栏不应再放低使用频率的左右布局切换按钮（对齐 VidHub 纯净时钟+Logo 右侧）')
  assert.ok(settings.includes('左右镜像布局（导航靠右、标题右下）'), '设置页外观与播放区块应有镜像布局开关')
  assert.ok(settings.includes('d.preferences.mirrorLayout = e.target.checked'), '设置页开关必须持久化 mirrorLayout')
  assert.ok(d.includes('[data-mirror="1"] .topbar { direction: rtl; }'), '镜像态应通过顶栏 direction:rtl 整组镜像（对齐项目 TV Directionality）')
  assert.equal(d.includes('[data-mirror="1"] .topbar .tv-top-row { flex-direction: row-reverse; }'), false, '镜像态不应只翻转 tv-top-row 导致两组错位')
  assert.ok(d.includes('[data-mirror="1"] .home > .vh-hero .vh-hero-shade { transform: scaleX(-1); }'), '镜像态应有 Hero 压暗翻转规则')
})

test('UI 红线：Windows 首页下滚隐藏顶栏并释放焦点，保留鼠标焦点消失修复', () => {
  const app = readSrc('App.tsx')
  const d = readSrc('desktop.css')
  assert.ok(app.includes("'topbar is-top-hidden'"), '桌面首页下滚应给顶栏加 is-top-hidden')
  assert.ok(app.includes('topbarRef.current?.contains(active)) active.blur()'), '顶栏隐藏时必须 blur 掉内部残留焦点')
  assert.ok(d.includes('.topbar.is-top-hidden { transform: translateY(-112%) !important; pointer-events: none; }'), 'is-top-hidden 应平滑移出屏幕并禁指针事件')
  assert.ok(d.includes('button:focus:not(:focus-visible)'), '鼠标点击不出粗焦点框的修复必须保留')
  assert.ok(d.includes(':root[data-platform="desktop"] .topbar[data-tab="home"][data-scrolled="1"]'), '首页顶栏 scrolled=1 也须命中统一透明渐变规则')
  assert.ok(d.includes('border-bottom: 0 !important; border-bottom-width: 0 !important;'), '首页顶栏各滚动状态都不得出现 1px 下边框细线')
  assert.ok(d.includes(':root[data-platform="desktop"][data-theme="light"] .topbar[data-tab="home"][data-scrolled="1"]'), '浅色主题首页下滚顶栏须保持浅色毛玻璃，不能被深色统一终态规则按特异度覆盖')
  assert.ok(app.includes('categoryTiles.map((row) =>'), '媒体库磁贴区必须渲染过滤后的 categoryTiles 而非混入 genres 的 categoryRows')
  assert.ok(!app.includes('categoryRows.slice(0, 18).map'), '磁贴区不得直接切 categoryRows 前 18 条导致剧情/动作类型混入')
})

test('UI 红线：Android/移动端首页顶部不堆冗余按钮，仅保留搜索与 ··· 圆钮', () => {
  const app = readSrc('App.tsx')
  assert.equal(app.includes('vh-top-action'), false, '移动端首页顶栏不应再放 vh-top-action 服务器/设置冗余圆钮')
})

test('UI 红线：来源胶囊菜单只列来源切换，不混入刷新首页/媒体管理/文件源动作', () => {
  const app = readSrc('App.tsx')
  const accStart = app.indexOf("case 'account':")
  const syncStart = app.indexOf("case 'sync':")
  const moreStart = app.indexOf("case 'more':", syncStart)
  assert.ok(accStart > 0 && syncStart > accStart && moreStart > syncStart, '应找到 account 与 sync 菜单分支')
  const accBlock = app.slice(accStart, syncStart)
  assert.ok(!accBlock.includes("label: '刷新首页'") && !accBlock.includes("label: '媒体管理'") && !accBlock.includes("switchTab('sources')") && !accBlock.includes('sep: true'), '来源胶囊菜单不应再混入刷新首页/媒体管理/跳转文件源页动作项')
  assert.ok(accBlock.includes("label: '文件源'") && /cfg\.media_servers\.(filter\([\s\S]*?\)\.)?map/.test(accBlock) && accBlock.includes("label: '全部来源'"), '来源菜单应为 文件源 + 所有影视服务器（支持按隐藏隐私开关过滤） + 全部来源')
  assert.ok(!accBlock.includes('checked:') && !accBlock.includes('我的媒体库') && accBlock.includes('highlight:'), '来源菜单应为单选高亮（highlight）而不打勾（checked），且不保留有歧义的「我的媒体库」按钮')
  assert.ok(app.includes('d.preferences.sourceFilter = key'), '切源应写入独立的 sourceFilter 过滤而不是篡改服务器 enabled 开关')
  assert.ok(app.includes("if (sourceFilter === 'files') return !isServerItem(it)"), '文件源过滤应只显示非影视服务器来源的条目')
  assert.ok(app.includes("onClick={() => setMenu('sync')} aria-label=\"账号与同步\""), '移动端设置页账号与同步按钮应走独立的 sync 菜单')
})

test('UI 红线：桌面 Hero 左右对称出血防竖条并向下延伸至媒体库标题上方', () => {
  const d = readSrc('desktop.css')
  assert.ok(d.includes('--hero-ext: clamp(290px, 33vh, 350px);'), '应定义 Hero 向下延伸量变量 --hero-ext')
  assert.ok(/bottom: calc\(-1 \* var\(--hero-ext\)\) !important;\s*left: -56px !important;\s*right: -56px !important;/.test(d), '背景层与遮罩层应共享同一左右出血与向下延伸值，防止两层错位')
  assert.ok(/overflow-x: clip !important;\s*overflow-y: visible !important;/.test(d), 'Hero 应水平 clip 垂直 visible，避免 overflow:hidden 裁掉向下延伸区')
  assert.ok(d.includes('var(--amb-bg, var(--d-bg)) 100%) !important;'), '延伸区底部遮罩应 100% 收束到环境底色，消除硬接缝')
})

test('UI 红线：详情页选集使用全量片库且海报背景层收在 Hero 内无下层露出', () => {
  const app = readSrc('App.tsx')
  const det = readSrc('DetailView.tsx')
  const d = readSrc('desktop.css')
  assert.ok(app.includes('<DetailView item={detail} items={cfg.library_index}'), '详情页选集数据源应为全量片库 cfg.library_index，不能被来源过滤切掉部分集')
  assert.ok(app.includes('items={cfg.library_index} notify={notify}'), '播放器播放列表 items 也应传全量片库避免选集断档')
  const heroIdx = det.indexOf('className="vh-detail-hero vd-hero"')
  const bgIdx = det.indexOf('className="vh-detail-bg vd-bg"')
  const bodyIdx = det.indexOf('vd-body')
  assert.ok(heroIdx > 0 && bgIdx > heroIdx && bgIdx < bodyIdx, '详情页背景图应挂载在 Hero 内部而非 fixed 全屏铺底')
  assert.ok(d.includes('--vd-surface') && d.includes('inset: 0 !important; width: 100%; height: 100%;'), '背景与遮罩应在 Hero 内同矩形收束')
})

test('UI 红线：详情页进入播放器后返回应先回到当前集详情页（切集不关闭底层详情）', () => {
  const app = readSrc('App.tsx')
  assert.ok(app.includes('onClose={closePlayer}'), '播放器返回按钮与 Esc 应走统一的 closePlayer 回调')
  assert.ok(app.includes('playFromDetailRef.current = true; setDetail(it)'), '详情页发起播放时应同步底层详情并标记返回详情来源')
  assert.ok(app.includes('if (playFromDetailRef.current || detail) setDetail(it)'), '播放器内切换剧集应同步底层详情而不是 setDetail(null)')
  const swIdx = app.indexOf('onSwitch={(it) =>')
  assert.ok(swIdx > 0 && !app.slice(swIdx, swIdx + 120).includes('setDetail(null)'), '播放器 onSwitch 不应再清空详情页')
})

test('UI 红线：Hero 背景与遮罩显式声明宽度避免固定 width 下 left 出血导致右缘露条', () => {
  const d = readSrc('desktop.css')
  assert.ok(/\.vh-hero-bg\.vh-hero-item,\s*:root\[data-platform="desktop"\] \.home > \.vh-hero \.vh-hero-shade \{\s*width: calc\(100% \+ 96px\) !important;\s*left: -48px !important;/.test(d), '背景与遮罩应同时显式设置 width: calc(100% + 96px) 与 left: -48px，确保覆盖 [-48, vw+48]')
  assert.ok(d.includes('font-size: 18.5px !important;') && d.includes('height: 34px !important;'), '右上角时钟应加大提亮，丝带 Logo 高度与双行字标块对齐')
})

test('UI 红线：来源下拉菜单选中项与其他按钮一致使用品牌绿高亮而非灰底', () => {
  const d = readSrc('desktop.css')
  assert.ok(/\.vh-menu-item\.selected,\s*\.vh-menu-item\.selected:hover \{[^}]*background: var\(--brand-pill, #008252\) !important;[^}]*color: #fff !important;/.test(d), '来源菜单选中项应为品牌绿底白字')
})

test('UI 红线：继续观看等直接进播放器后返回也先回详情页（不再要求 playFromDetailRef 条件）', () => {
  const app = readSrc('App.tsx')
  const s = app.indexOf('const closePlayer = () => {')
  const block = app.slice(s, s + 360)
  assert.ok(s > 0 && block.includes('setDetail(it)') && !block.includes('if (playFromDetailRef.current &&'), 'closePlayer 应无条件优先定位当前播放项详情页')
  assert.ok(app.includes('<DetailView item={detail} items={cfg.library_index}'), '详情页仍需使用全量片库')
})

test('UI 红线：服务器导入完整分页不截断 2000 条、Hero 贴满且桌面保持透明窗口承载 mpv', () => {
  const conn = readSrc('connectors.ts')
  const d = readSrc('desktop.css')
  const tauri = JSON.parse(readFileSync(new URL('../../desktop/src-tauri/tauri.conf.json', import.meta.url), 'utf8')) as { app: { windows: { transparent?: boolean }[] } }
  assert.equal(conn.includes('page < 4'), false, '导入分页不应再硬编码最多 4 页（2000 条）截断')
  assert.ok(conn.includes('data.TotalRecordCount') && conn.includes('Limit: String(PAGE_SIZE)'), '分页应按服务器 TotalRecordCount 完整拉取所有页')
  assert.equal(tauri.app.windows[0].transparent, true, 'Windows mpv 画面窗口位于主窗口正下方（透明 WebView 之下），主窗口必须保持 transparent:true，关闭会遮挡播放画面')
  assert.ok(/\.vh-hero \{\s*overflow: visible !important;/.test(d), 'Hero 不应再用 overflow-x: clip 裁切背景宽度')
  assert.ok(/bottom: calc\(-1 \* var\(--hero-ext\)\) !important;\s*left: 0 !important;\s*right: 0 !important;\s*width: auto !important;/.test(d), '背景与遮罩应以 left:0 right:0 width:auto 对称铺满并保留向下延伸')
  // Flutter 端（TV/手机）共享同根因：导入分页不得硬编码 3/4 页上限
  const dart = readFileSync(new URL('../../flutter_core/lib/src/server_gateway.dart', import.meta.url), 'utf8')
  assert.equal(/page < 3\b|page < 4\b/.test(dart), false, 'Flutter 导入分页不应硬编码 3/4 页上限')
  assert.ok(dart.includes("j['TotalRecordCount']"), 'Flutter 导入应按 TotalRecordCount 完整拉取所有页')
})

test('UI 红线：桌面隐藏原生滚动条轨道消除右缘槽位竖带，影视服务器与文件源具备三态刷新状态提示', () => {
  const d = readSrc('desktop.css')
  const app = readSrc('App.tsx')
  const srv = readSrc('ServersPage.tsx')
  const srcPage = readSrc('SourcesPage.tsx')
  assert.ok(d.includes('scrollbar-width: none !important;') && d.includes('width: 0 !important;'), '桌面应隐藏原生滚动条轨道槽避免右缘竖带')
  assert.ok(app.includes('const [refreshMap, setRefreshMap]'), '应有 refreshMap 跟踪刷新状态')
  assert.ok(app.includes('refreshAllTracked') && !app.includes('onClick={() => cfg.media_servers.forEach((ms) => void refreshServer(ms, { force: true }))}'), '顶栏刷新按钮应走串行防锁刷新而非并发撞锁')
  assert.ok(app.includes('className={`tv-source${activeSourceSt'), '顶栏来源胶囊应显示刷新中/完成状态')
  assert.ok(srv.includes('srv-refresh-status') && srv.includes('srv-refresh-btn'), '服务器卡片应展示刷新状态条与就地刷新按钮')
  assert.ok(srcPage.includes('fs-status-text'), '文件源行应展示扫描状态提示')
})

test('UI 红线：来源胶囊刷新时保留原源名并在右侧显示百分比环形进度条而非替换源名', () => {
  const app = readSrc('App.tsx')
  const d = readSrc('desktop.css')
  assert.ok(app.includes('function RingProgress(') && app.includes('<RingProgress value={activeSourceSt.progress} />'), '应有环形进度组件并挂到来源胶囊右侧')
  assert.ok(/<span className="tv-source-name">\{activeName\}<\/span>\s*\{activeSourceSt\?\.status === \x27loading\x27/.test(app), '刷新中应保留原源名 activeName，右侧追加环形进度条')
  assert.ok(d.includes('.tv-ring-progress .ring-fill') && d.includes('.tv-refresh-badge.is-done'), '应有环形进度弧与完成圆标样式')
})

test('UI 红线：来源下拉菜单对应来源项展示刷新详细副文案（PopupMenu 支持 subLabel）', () => {
  const pm = readSrc('PopupMenu.tsx')
  const app = readSrc('App.tsx')
  assert.ok(pm.includes('subLabel?: string') && pm.includes('mi-sub'), 'PopupMenu 应支持副文案 subLabel')
  assert.ok(app.includes('subOf(refreshMap[`server:${s.id}`])') && app.includes('...subOf(refreshMap.all)'), '来源菜单各服务器项与全部来源项应传入刷新详细副文案')
})

test('UI 红线：全部刷新与单卡刷新不并发覆盖 importing 锁，媒体库进度分母取真实总数，文件源状态同步到来源胶囊', () => {
  const app = readSrc('App.tsx')
  assert.ok(app.includes('if (importing.current) { notify("正在读取中，请稍候…"); return }'), '全部刷新入口应检查 importing 锁，避免 force 覆盖锁并发导入')
  assert.ok(/refreshingAllRef\.current = true[\s\S]{0,120}try\s*\{[\s\S]*finally\s*\{\s*refreshingAllRef\.current = false/.test(app), '全部刷新应以 try/finally 复位防重入标记')
  assert.ok(app.includes('if (importing.current) { notify(\'正在刷新中，请稍候…\'); return }'), '服务器卡片就地刷新应在有导入进行时拒绝并发')
  assert.ok(app.includes('const denom = Math.max(totalFolders, b.total || 0, 1)'), '媒体库进度分母应取 onBatch 真实总数')
  assert.ok(app.includes('const fileSourcesSt') && app.includes("sourceFilter === 'files' ? fileSourcesSt"), '文件源选中时来源胶囊应显示扫描状态')
})

test('UI 红线：Hero 背景与遮罩通过视口恒等变量 --vh-hero-left / --vh-hero-vw 精确铺满视口左右', () => {
  const app = readSrc('App.tsx')
  const d = readSrc('desktop.css')
  assert.ok(app.includes("node.style.setProperty('--vh-hero-left', `${(-r.left).toFixed(2)}px`)"), '应写入负 heroRect.left 抵消任何父级水平偏移')
  assert.ok(app.includes("node.style.setProperty('--vh-hero-vw', `${Math.ceil(w).toFixed(2)}px`)"), '应写入 innerWidth 像素值作为背景精确宽度')
  assert.ok(d.includes('left: var(--vh-hero-left, 0px) !important;') && d.includes('width: var(--vh-hero-vw, 100vw) !important;'), '背景与遮罩应使用恒等变量 left/width')
})

test('UI 红线：Hero 视口恒等变量在 Hero 首次由无到有时仍生效，且观察父容器尺寸变化', () => {
  const app = readSrc('App.tsx')
  const s = app.indexOf("node.style.setProperty('--vh-hero-left'")
  const block = app.slice(Math.max(0, s - 600), s + 1400)
  assert.ok(block.includes('}, [!!hero])'), '视口恒等 effect 必须依赖 hero 是否存在，避免首次导入后才渲染 Hero 时变量缺失')
  assert.ok(block.includes('el.parentElement) ro?.observe(el.parentElement)'), 'ResizeObserver 应同时观察父容器 .home 尺寸变化')
})

test('UI 红线：切换服务器来源走轻量库指纹变更检测而非无条件全量刷新，文件源走增量 diff 复用刮削', () => {
  const app = readSrc('App.tsx')
  const conn = readSrc('connectors.ts')
  const selIdx = app.indexOf('const selectSource = (key: string) => {')
  const selBlock = app.slice(selIdx, selIdx + 400)
  assert.ok(selIdx > 0 && selBlock.includes('checkSourceChanges(ms)'), 'selectSource 应调用轻量变更检查 checkSourceChanges')
  assert.ok(conn.includes('export async function probeServerFingerprint') && conn.includes("Limit: '1'"), '应提供 Limit=1 的轻量库指纹探测接口')
  assert.ok(app.includes('mergeServerItemsDelta(preImportItems, r.items') && app.includes('runSourceDelta(s)'), '服务器与文件源合并应走增量 diff 复用未变条目')
})

test('UI 红线：影视服务器三类卡片背景与右下角标识、···菜单开关（观看时间/隐私）与批量编辑排序功能齐备', () => {
  const srv = readSrc('ServersPage.tsx')
  const d = readSrc('desktop.css')
  const app = readSrc('App.tsx')
  assert.ok(srv.includes("cat = s.id === activeId ? 'active' : (s.privacy ? 'privacy' : 'other')"), '卡片应按当前启用/隐私/其他三类分类')
  assert.ok(srv.includes('title="当前启用"') && srv.includes('srv-privacy-tag">隐私</span>'), '当前启用右下角小绿点、隐私右下角隐私文字标签')
  assert.ok(srv.includes('cat-${cat}') && srv.includes('srv-privacy-tag">隐私</span> : null'), '其他类别右下角不显示标识')
  for (const label of ['获取云端影视服务器', '刷新详情数据', '隐藏观看时间', '隐藏隐私服务器']) {
    assert.ok(srv.includes(label), `右上角菜单应包含「${label}」`)
  }
  assert.ok(srv.includes('显示 - ${detailMode'), '菜单应支持显示详细/简洁切换')
  assert.ok(srv.includes('srv-batch-bar') && srv.includes('sortOpen'), '应支持批量编辑与服务器排序')
  assert.ok(app.includes('cfg.media_servers.filter((s) => !(cfg.preferences.srvHidePrivacy && s.privacy))'), '隐藏隐私服务器开启时来源菜单同步过滤隐私服务器')
})

test('UI 红线：首页滚动性能优化——滚动监听 rAF 节流去抖、HomePage memo 与计算缓存、背景仅挂当前与上一张、视口外行 content-visibility', () => {
  const app = readSrc('App.tsx')
  const d = readSrc('desktop.css')
  assert.ok(app.includes('window.requestAnimationFrame(apply)') && app.includes('accum > 56'), '滚动顶栏监听应 rAF 节流并带累计位移去抖阈值，防微颤反复重渲染')
  assert.ok(app.includes('const HomePage = memo(function HomePage(') && app.includes('}, homePropsEqual)'), 'HomePage 应以自定义数据比较 memo 包裹避免无关重渲染')
  assert.ok(app.includes('const [heroPair, setHeroPair]') && d.includes('content-visibility: auto;'), 'Hero 应只挂载当前与上一张背景且各行启用视口外懒渲染')
  assert.ok(d.includes(':root[data-platform="desktop"] .topbar {\n  backdrop-filter: none !important;') || /data-platform="desktop"\] \.topbar \{[\s\S]*?backdrop-filter: none !important;/.test(d), '顶栏应移除滚动时的实时毛玻璃模糊')
})

test('UI 红线：PR #29/#30/#31 审核修复——memo 不忽略 sectionItems、播放读最新配置、切离首页恢复顶栏、增量同步安全落盘', () => {
  const app = readSrc('App.tsx')
  const srv = readSrc('ServersPage.tsx')
  assert.ok(app.includes("if (k === 'sectionItems' && !Object.is(prev[k], next[k])) return false"), 'homePropsEqual 必须比较 sectionItems 引用，避免分类行闭包停留旧库')
  assert.ok(app.includes('const curCfg = cfgRef.current') && app.includes('curCfg.file_sources.find'), 'startPlay 应读 cfgRef 最新配置避免 memo 旧闭包')
  assert.ok(app.includes('setTopHidden((prev) => (prev ? false : prev))'), '切离首页时顶栏必须无条件恢复显示')
  assert.ok(app.includes("x.sourceId.startsWith('server:') && ids.includes(serverIdOf(x))"), '批量删除服务器不能误删文件源条目')
  assert.ok(/if \(r\.ok\) \{\s*writeServerFp\(ms\.id, fp\)/.test(app), '库指纹应在增量拉取成功后才写入')
  assert.ok(app.includes('const preImportItems = cfgRef.current.library_index') && app.includes('mergeServerItemsDelta(preImportItems, r.items'), '服务器增量合并应基于导入前快照对比')
  assert.ok(srv.includes('return firstEnabled ? firstEnabled.id : \'\''), '全部服务器停用时不得伪造「当前启用」高亮卡片')
})

test('UI 红线：三分类颜色对调（启用深墨绿/隐私深灰/其他蓝灰）且禁用态不透明度为 1 但保留已隐藏标识', () => {
  const d = readSrc('desktop.css')
  const srv = readSrc('ServersPage.tsx')
  const lastBlock = d.slice(d.lastIndexOf('.vh-server-card.cat-active {'))
  assert.ok(/\.vh-server-card\.cat-active \{\s*background: linear-gradient\(150deg, #1d3526 0%, #14261b 100%\) !important;/.test(lastBlock), '启用应为深墨绿背景')
  assert.ok(/\.vh-server-card\.cat-privacy \{\s*background: #25272b !important;/.test(lastBlock), '隐私应为深灰背景')
  assert.ok(/\.vh-server-card\.cat-other \{\s*background: linear-gradient\(150deg, #424f56 0%, #303b41 100%\) !important;/.test(lastBlock), '其他应为蓝灰背景')
  assert.ok(lastBlock.includes('opacity: 1 !important;'), '三分类卡片须固定 opacity:1 覆盖 disabled 半透明')
  assert.ok(srv.includes('srv-home-hidden-tag'), '底色统一后已隐藏卡片仍需显示「首页隐藏」标识')
})

test('UI 红线：PR #34 审核修复——保留 Chapters 章节字段、导入计数器支持多机并行、合并只替换当前服务器不互相回滚', () => {
  const app = readSrc('App.tsx')
  const conn = readSrc('connectors.ts')
  assert.ok(/Fields:\s*'[^']*\bChapters\b[^']*'/.test(conn), '分页 Fields 必须保留 Chapters（embyChapters 读取章节用于播放）')
  assert.ok(app.includes('const importing = useRef(0)') && app.includes('importing.current += 1') && app.includes('importing.current = Math.max(0, importing.current - 1)'), 'importing 应为计数器，并行多台刷新时不能提前归零')
  assert.ok(app.includes('x.sourceId !== `server:${ms.id}`') && app.includes('mergedOut.items.filter((x) => x.sourceId === `server:${ms.id}`)'), '服务器合并只替换自身来源条目，防止并行刷新互相回滚')
  assert.ok(app.includes('if (importing.current > 0) return // 已有导入在跑，切源直接浏览本地缓存，不并发抢锁也不误报失败'), '切源指纹检查在其他导入进行中应静默跳过')
})

test('UI 红线：当前启用右下角恢复「已启用 + 小绿点」，首页隐藏服务器额外显示「首页隐藏」小标签且背景逻辑不变', () => {
  const srv = readSrc('ServersPage.tsx')
  const d = readSrc('desktop.css')
  assert.ok(srv.includes('className="srv-active-label">已启用</span>') && srv.includes('className="dot-live"'), '启用卡片右下角应为「已启用」文字加小绿点')
  assert.ok(srv.includes("s.enabled === false ? <span className=\"srv-home-hidden-tag\">首页隐藏</span> : null"), 'enabled=false 卡片应显示首页隐藏小标签')
  assert.ok(d.includes('.srv-home-hidden-tag') && d.includes('.srv-active-label'), '应有对应小标签样式')
})

test('内存安全红线：update 禁止 JSON 深克隆全库、海报必须经 PosterImg 容错回退，禁止裸 img 破图图标', () => {
  const app = readSrc('App.tsx')
  assert.equal(app.includes('JSON.parse(JSON.stringify(cfgRef.current))'), false, 'update 不得对 2 万+ 媒体库做 JSON 全量深克隆（OOM/卡顿根因）')
  assert.ok(app.includes('import { PosterImg, CardCoverImg, cardBackdropOf }'), '海报应使用带 onError 回退链的 PosterImg')
  assert.equal(app.includes('<img src={posterOf(it)}'), false, '不得直接使用无 onError 容错的 posterOf 裸 img（失败显示破图图标+alt 文字）')
  assert.ok(app.includes('style={{ backgroundImage: `url(${cardBackdropOf(it)})` }}'), '继续观看小卡横图必须使用 960px 中等宽图而非原图')
})

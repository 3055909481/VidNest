// 影视服务器表单模型单测
import test from 'node:test'
import assert from 'node:assert/strict'
import {
  applySchemeChange, authChoiceOf, connectionPreview, initialServerForm, serverFormDraft, serverFormFrom, validateServerForm,
} from '../src/serverForm.ts'
import { serverSpecOf } from '../src/storageCatalog.ts'
import type { MediaServer } from '../src/config.ts'

const emby = serverSpecOf('emby')
const jellyfin = serverSpecOf('jellyfin')
const plex = serverSpecOf('plex')
const fnos = serverSpecOf('fnos')
const custom = serverSpecOf('custom')

test('初始表单按认证方式选择登录区', () => {
  assert.equal(initialServerForm(emby).auth, 'password')
  assert.equal(initialServerForm(emby).port, '8096')
  assert.equal(initialServerForm(plex).auth, 'token')
  assert.equal(initialServerForm(plex).port, '32400')
  assert.equal(initialServerForm(fnos).auth, 'password')
})

test('登录方式：强制类型覆盖表单值（Emby 仅用户名密码），either 跟随切换', () => {
  assert.equal(authChoiceOf(plex, { auth: 'password' }), 'token')
  assert.equal(authChoiceOf(fnos, { auth: 'token' }), 'password')
  assert.equal(authChoiceOf(emby, { auth: 'token' }), 'password')
  assert.equal(authChoiceOf(emby, {}), 'password')
  assert.equal(authChoiceOf(jellyfin, { auth: 'token' }), 'token')
  assert.equal(authChoiceOf(jellyfin, {}), 'password')
})

test('草稿：登录方式之外的凭据不残留', () => {
  const tokenDraft = serverFormDraft('jellyfin', {
    host: '192.168.1.10', port: '8096', scheme: 'http', auth: 'token', token: 'tk-1', username: 'old', password: 'old', sync: 'true',
  })
  assert.equal(tokenDraft.auth_mode, 'token')
  assert.equal(tokenDraft.token, 'tk-1')
  assert.equal(tokenDraft.username, '')
  assert.equal(tokenDraft.password, '')
  assert.equal(tokenDraft.host, '192.168.1.10')
  assert.equal(tokenDraft.port, 8096)
  assert.equal(tokenDraft.name, '') // 不再自动拼「Jellyfin · host」，留空由服务器真实名称回填
  // 旧版自动名（带 URL）保存时自动清理
  const legacy = serverFormDraft('emby', {
    host: 'https://eb.zzm.li', name: 'Emby · https://eb.zzm.li', username: 'u', password: 'p', scheme: 'https', port: '443',
  })
  assert.equal(legacy.name, 'Emby')

  const pwdDraft = serverFormDraft('emby', {
    host: 'emby.home', port: '8920', scheme: 'https', path: '/emby', auth: 'password', username: 'u', password: 'p', token: 'stale', name: '客厅', sync: 'false',
  })
  assert.equal(pwdDraft.auth_mode, 'password')
  assert.equal(pwdDraft.token, '')
  assert.equal(pwdDraft.username, 'u')
  assert.equal(pwdDraft.password, 'p')
  assert.equal(pwdDraft.scheme, 'https')
  assert.equal(pwdDraft.path, '/emby')
  assert.equal(pwdDraft.name, '客厅')
  assert.equal(pwdDraft.sync_enabled, false)
})

test('粘贴完整地址后草稿解析主机/端口/协议/路径', () => {
  const f = { ...initialServerForm(emby), host: 'https://emby.example.com:8443/emby/' }
  const d = serverFormDraft('emby', f)
  assert.equal(d.host, 'emby.example.com')
  assert.equal(d.port, 8443)
  assert.equal(d.scheme, 'https')
  assert.equal(d.path, '/emby')
  const f2 = { ...initialServerForm(emby), host: 'http://192.168.1.10:8096/' }
  const d2 = serverFormDraft('emby', f2)
  assert.equal(d2.host, '192.168.1.10')
  assert.equal(d2.port, 8096)
  assert.equal(d2.scheme, 'http')
})

test('校验：必填项、令牌模式、端口范围与自定义适配器', () => {
  assert.match(validateServerForm('emby', { ...initialServerForm(emby), host: '' }) || '', /服务器地址/)
  assert.equal(validateServerForm('emby', { ...initialServerForm(emby), host: '192.168.1.10' }), null)
  assert.match(validateServerForm('jellyfin', { ...initialServerForm(jellyfin), host: '1.2.3.4', auth: 'token', token: '' }) || '', /API 密钥/)
  assert.equal(validateServerForm('jellyfin', { ...initialServerForm(jellyfin), host: '1.2.3.4', auth: 'token', token: 'tk' }), null)
  assert.match(validateServerForm('plex', { ...initialServerForm(plex), host: '1.2.3.4' }) || '', /X-Plex-Token/)
  assert.equal(validateServerForm('plex', { ...initialServerForm(plex), host: '1.2.3.4', token: 'pt' }), null)
  assert.match(validateServerForm('emby', { ...initialServerForm(emby), host: '1.2.3.4', port: '70000' }) || '', /端口/)
  assert.match(validateServerForm('emby', { ...initialServerForm(emby), host: '1.2.3.4', port: 'abc' }) || '', /端口/)
  assert.match(validateServerForm('custom', { ...initialServerForm(custom), host: '1.2.3.4', adapter: '{bad' }) || '', /JSON 解析失败/)
  assert.match(validateServerForm('custom', { ...initialServerForm(custom), host: '1.2.3.4', adapter: '{}' }) || '', /适配器配置有误/)
})

test('编辑回填：已有数据可还原为表单并可再次生成草稿', () => {
  const ms: MediaServer = {
    id: 'ms-1', name: '客厅 Emby', kind: 'emby', host: '192.168.1.10', port: 8920, scheme: 'https',
    username: 'alice', password: 'secret', auth_mode: 'password', path: '/emby', sync_enabled: true, addedAt: 1,
  }
  const form = serverFormFrom(ms)
  assert.equal(form.auth, 'password')
  assert.equal(form.port, '8920')
  assert.equal(form.scheme, 'https')
  assert.equal(form.path, '/emby')
  const back = serverFormDraft('emby', form)
  assert.equal(back.host, '192.168.1.10')
  assert.equal(back.port, 8920)
  assert.equal(back.scheme, 'https')
  assert.equal(back.username, 'alice')
  assert.equal(back.password, 'secret')

  const plexMs: MediaServer = {
    id: 'ms-2', name: 'Plex', kind: 'plex', host: 'p.local', port: 32400, scheme: 'http',
    token: 'xpt', auth_mode: 'token', sync_enabled: false, addedAt: 1,
  }
  const pf = serverFormFrom(plexMs)
  assert.equal(pf.auth, 'token')
  assert.equal(pf.sync, 'false')
  const pd = serverFormDraft('plex', pf)
  assert.equal(pd.auth_mode, 'token')
  assert.equal(pd.token, 'xpt')
})

test('连接预览：地址/端口/路径组合，空地址返回空串', () => {
  assert.equal(connectionPreview('emby', { host: '', port: '8096', scheme: 'http' }), '')
  assert.equal(connectionPreview('emby', { host: '192.168.1.10', port: '8096', scheme: 'http' }), 'http://192.168.1.10:8096')
  assert.equal(connectionPreview('emby', { host: 'https://emby.example.com', port: '8920', scheme: 'https', path: '/emby' }), 'https://emby.example.com:8920/emby')
})


test('协议切换：HTTPS 生效、host 去协议前缀、默认端口联动，自定义端口不动', () => {
  const base = { ...initialServerForm(emby), host: 'eb.zzm.li', port: '8096', scheme: 'http' }
  const https = applySchemeChange(base, 'https')
  assert.equal(https.host, 'eb.zzm.li')
  assert.equal(https.scheme, 'https')
  assert.equal(https.port, '8920')
  const form = { ...https, auth: 'password', username: 'u', password: 'p' }
  assert.equal(connectionPreview('emby', form), 'https://eb.zzm.li:8920')
  const d = serverFormDraft('emby', form)
  assert.equal(d.scheme, 'https')
  assert.equal(d.port, 8920)
  // host 带协议前缀时切换会规范化并覆盖
  const http = applySchemeChange({ ...base, host: 'https://eb.zzm.li', port: '443', scheme: 'https' }, 'http')
  assert.equal(http.host, 'eb.zzm.li')
  assert.equal(http.scheme, 'http')
  assert.equal(http.port, '80')
  // 自定义端口不被改写
  assert.equal(applySchemeChange({ ...base, port: '8443' }, 'https').port, '8443')
})

test('纯域名地址 + 显式 HTTPS：草稿与预览都按 HTTPS 生效（不再被 http 覆盖）', () => {
  const form = { ...initialServerForm(emby), host: 'eb.zzm.li', scheme: 'https', port: '443', auth: 'token', token: 'tk' }
  const d = serverFormDraft('emby', form)
  assert.equal(d.host, 'eb.zzm.li')
  assert.equal(d.scheme, 'https')
  assert.equal(d.port, 443)
  assert.equal(connectionPreview('emby', form), 'https://eb.zzm.li:443')
})

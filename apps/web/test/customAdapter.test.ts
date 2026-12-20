import test from 'node:test'
import assert from 'node:assert/strict'
import {
  CUSTOM_ADAPTER_TEMPLATE, renderTemplate, getPath, validateCustomAdapter, buildCustomLoginRequest,
  extractCustomToken, buildCustomLibrariesRequest, buildCustomItemsRequest, parseCustomLibraries,
  parseCustomItems, buildCustomStreamUrl, isCustomAdapter, type CustomAdapterSpec,
} from '../src/customAdapter.ts'

test('模板渲染：普通变量、|url 编码、未知变量保留', () => {
  assert.equal(renderTemplate('{{base}}/items/{{itemId}}?t={{token}}', { base: 'http://h', itemId: 'a b', token: 'x' }), 'http://h/items/a b?t=x')
  assert.equal(renderTemplate('{{base}}/items/{{itemId|url}}', { base: 'http://h', itemId: 'a/b c' }), 'http://h/items/a%2Fb%20c')
  assert.equal(renderTemplate('{{unknown}}/x', { base: 'http://h' }), '{{unknown}}/x')
  assert.equal(renderTemplate('no vars', {}), 'no vars')
})

test('路径取值：点号与数组下标', () => {
  const obj = { data: { items: [{ id: 'a', meta: { year: 2020 } }, { id: 'b' }] } }
  assert.equal(getPath(obj, 'data.items[1].id'), 'b')
  assert.equal(getPath(obj, 'data.items[0].meta.year'), 2020)
  assert.equal(getPath(obj, 'data.missing.x'), undefined)
  assert.equal(getPath(obj, ''), undefined)
})

test('校验：模板合法、缺字段与非法模板被拒绝', () => {
  assert.equal(validateCustomAdapter(CUSTOM_ADAPTER_TEMPLATE), null)
  assert.match(validateCustomAdapter(null) || '', /JSON 对象/)
  assert.match(validateCustomAdapter({ ...CUSTOM_ADAPTER_TEMPLATE, libraries: undefined }) || '', /libraries/)
  assert.match(validateCustomAdapter({ ...CUSTOM_ADAPTER_TEMPLATE, items: { path: '', listPath: 'x' } }) || '', /items\.path/)
  assert.match(validateCustomAdapter({ ...CUSTOM_ADAPTER_TEMPLATE, stream: { urlTemplate: 'ftp://x/{{itemId}}' } }) || '', /urlTemplate/)
  assert.match(validateCustomAdapter({ ...CUSTOM_ADAPTER_TEMPLATE, headers: { 'X-A': 1 } }) || '', /headers/)
  assert.match(validateCustomAdapter({ ...CUSTOM_ADAPTER_TEMPLATE, login: { path: '' } }) || '', /login\.path/)
})

test('登录请求：JSON 转义、表单编码、GET 无 body', () => {
  const spec: CustomAdapterSpec = {
    login: { path: '/login', method: 'POST', body: '{"u":"{{username}}","p":"{{password}}"}', tokenPath: 'token' },
    libraries: { path: '/libs', listPath: 'libs' },
    items: { path: '/items/{{libraryId}}', listPath: 'items' },
    stream: { urlTemplate: '{{base}}/play/{{itemId}}' },
  }
  const req = buildCustomLoginRequest(spec, 'http://h:8080/', 'a"b', 'p\\w')!
  assert.equal(req.url, 'http://h:8080/login')
  assert.equal(req.method, 'POST')
  assert.equal(req.headers['Content-Type'], 'application/json')
  assert.equal(JSON.parse(req.body!).u, 'a"b') // 引号被 JSON 转义，未破坏结构
  assert.equal(JSON.parse(req.body!).p, 'p\\w')

  const form: CustomAdapterSpec = { ...spec, login: { path: '/login', contentType: 'application/x-www-form-urlencoded', body: 'u={{username}}&p={{password}}' } }
  const freq = buildCustomLoginRequest(form, 'http://h', 'a b&c', 'x/y')!
  assert.equal(freq.headers['Content-Type'], 'application/x-www-form-urlencoded')
  assert.equal(freq.body, 'u=a%20b%26c&p=x%2Fy')

  const get: CustomAdapterSpec = { ...spec, login: { path: '/login?u={{username}}', method: 'GET' } }
  const greq = buildCustomLoginRequest(get, 'http://h', 'u', 'p')!
  assert.equal(greq.method, 'GET')
  assert.equal(greq.body, undefined)
  assert.equal(greq.url, 'http://h/login?u=u')
  assert.equal(buildCustomLoginRequest({ ...spec, login: undefined }, 'http://h', 'u', 'p'), null)
})

test('令牌提取：tokenPath 优先，其次默认字段', () => {
  assert.equal(extractCustomToken(CUSTOM_ADAPTER_TEMPLATE, { data: { token: 'T' } }), 'T')
  assert.equal(extractCustomToken({ ...CUSTOM_ADAPTER_TEMPLATE, login: { path: '/x', tokenPath: 'a.b' } }, { a: { b: 'Z' } }), 'Z')
  assert.equal(extractCustomToken({ ...CUSTOM_ADAPTER_TEMPLATE, login: { path: '/x' } }, { AccessToken: 'A' }), 'A')
  assert.equal(extractCustomToken({ ...CUSTOM_ADAPTER_TEMPLATE, login: { path: '/x' } }, {}), '')
})

test('库与条目请求：模板编码与令牌头', () => {
  const spec: CustomAdapterSpec = {
    login: { path: '/login', tokenHeader: 'X-Auth', tokenPrefix: '' },
    libraries: { path: '/libs?t={{token|url}}', listPath: 'libraries' },
    items: { path: '/lib/{{libraryId|url}}/items?t={{token|url}}', listPath: 'items' },
    stream: { urlTemplate: '{{base}}/play/{{itemId|url}}?t={{token|url}}&src={{mediaSourceId|url}}' },
    headers: { 'X-App': 'demo' },
  }
  const lib = buildCustomLibrariesRequest(spec, 'http://h/', 'a/b')
  assert.equal(lib.url, 'http://h/libs?t=a%2Fb')
  assert.equal(lib.headers['X-App'], 'demo')
  assert.equal(lib.headers['X-Auth'], 'a/b')
  const items = buildCustomItemsRequest(spec, 'http://h', 'tok', 'lib 1')
  assert.equal(items.url, 'http://h/lib/lib%201/items?t=tok')
  assert.equal(items.headers['X-Auth'], 'tok')
  assert.equal(buildCustomStreamUrl(spec, 'http://h/', 'tok', 'm 1', 'src 1'), 'http://h/play/m%201?t=tok&src=src%201')
  assert.equal(buildCustomStreamUrl(spec, 'http://h', 'tok', 'm 1'), 'http://h/play/m%201?t=tok&src=m%201')
  assert.equal(buildCustomLibrariesRequest({ ...spec, login: undefined }, 'http://h', 't').headers['Authorization'], 'Bearer t')
})

test('解析库列表与条目', () => {
  const spec: CustomAdapterSpec = {
    libraries: { path: '/libs', listPath: 'data.libraries', idPath: 'key', namePath: 'title' },
    items: {
      path: '/items', listPath: 'data.items',
      idPath: 'id', namePath: 'name', titlePath: 'title', yearPath: 'year',
      ratingPath: 'rating', overviewPath: 'desc', posterPath: 'img',
    },
    stream: { urlTemplate: '{{base}}/play/{{itemId}}' },
    image: { urlTemplate: '{{base}}/img/{{itemId|url}}?t={{token|url}}' },
  }
  const libs = parseCustomLibraries(spec, { data: { libraries: [{ key: 'l1', title: '电影' }, { key: '', title: '无 id' }, { id: 'l2' }] } })
  assert.deepEqual(libs, [{ id: 'l1', name: '电影' }, { id: 'l2', name: 'l2' }])

  const items = parseCustomItems(spec, {
    data: {
      items: [
        { id: 'm1', name: '影片一', title: '影片一', year: '2024', rating: '8.5', desc: '简介', img: '/poster/1.jpg' },
        { id: 'm2', name: '影片二' },
        { name: '缺 id' },
      ],
    },
  }, 'http://h/', 'tok')
  assert.equal(items.length, 2)
  assert.equal(items[0].path, 'm1')
  assert.equal(items[0].name, '影片一')
  assert.equal(items[0].year, 2024)
  assert.equal(items[0].rating, 8.5)
  assert.equal(items[0].overview, '简介')
  assert.equal(items[0].poster, 'http://h/poster/1.jpg')
  assert.equal(items[1].poster, 'http://h/img/m2?t=tok') // 条目无海报时回落 image 模板
  assert.equal(items[1].title, '影片二')
})

test('isCustomAdapter 仅对配置了 adapter 的 custom 类型成立', () => {
  assert.equal(isCustomAdapter({ kind: 'custom', adapter: CUSTOM_ADAPTER_TEMPLATE }), true)
  assert.equal(isCustomAdapter({ kind: 'custom', adapter: undefined }), false)
  assert.equal(isCustomAdapter({ kind: 'emby', adapter: CUSTOM_ADAPTER_TEMPLATE }), false)
})

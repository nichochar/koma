import test from 'node:test'
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import worker from './_worker.js'

const app = 'Koma-macOS-arm64.zip'
const skill = 'koma-review.zip'
const files = [app, skill, 'SHA256SUMS']
const sha = data => createHash('sha256').update(Buffer.from(data)).digest('hex')

const sums = [app, skill].map(name => sha(name) + '  ' + name + '\n').join('')

function fixture(t) {
  const objects = new Map()
  const bucket = {
    async put(key, data, options = {}) {
      const old = objects.get(key)
      if (old && options.onlyIf?.etagDoesNotMatch === '*') return null
      if (options.onlyIf?.etagMatches && options.onlyIf.etagMatches !== old?.etag) return null
      const etag = sha(data)
      if (options.sha256 && options.sha256 !== etag) throw new Error('digest mismatch')
      const entry = { etag, size: data.byteLength, httpEtag: '"' + etag + '"',
        customMetadata: options.customMetadata, body: data, json: async () => JSON.parse(data) }
      objects.set(key, entry)
      return entry
    },
    async get(key) { return objects.get(key) },
    async head(key) { return objects.get(key) }
  }
  const state = { tag: 'v1.6.0', requests: 0 }
  t.mock.method(console, 'warn', () => {})
  t.mock.method(globalThis, 'fetch', async url => {
    state.requests++
    if (state.offline) return new Response(null, { status: 503 })
    if (url === 'https://github.com/nichochar/koma/releases/latest/download/SHA256SUMS') {
      return Response.redirect('https://github.com/nichochar/koma/releases/download/' + state.tag + '/SHA256SUMS', 302)
    }
    const file = url.split('/').at(-1)
    if (file === 'SHA256SUMS') return new Response(state.manifest ?? sums)
    return new Response(state.corrupt === file ? 'x'.repeat(file.length) : file)
  })
  const get = (path, method = 'GET') => worker.fetch(
    new Request('https://getkoma.pages.dev/download/' + path, { method }), { RELEASES: bucket })
  return { bucket, state, get }
}

test('latest mirrors a complete release once and serves stable and versioned URLs', async t => {
  const { get, state } = fixture(t)
  const head = await get('latest/' + app, 'HEAD')
  assert.equal(head.body, null)
  assert.equal(head.headers.get('X-Koma-Version'), state.tag)
  assert.equal(head.headers.get('Content-Length'), String(app.length))
  for (const file of files) {
    assert.equal(await (await get('latest/' + file)).text(), file === 'SHA256SUMS' ? sums : file)
    assert.equal(await (await get(state.tag + '/' + file)).text(), file === 'SHA256SUMS' ? sums : file)
  }
  assert.equal(state.requests, 4)
})

test('a failed hash check keeps the previous release and the next attempt resumes', async t => {
  const { get, state, bucket } = fixture(t)
  await bucket.put('published/latest.json', JSON.stringify({ tag: 'v1.5.0', checked: 0 }))
  await bucket.put('v1.5.0/' + app, 'previous')
  state.corrupt = skill
  assert.equal(await (await get('latest/' + app)).text(), 'previous')
  assert.equal((await get(state.tag + '/' + skill)).status, 404)
  state.corrupt = null
  assert.equal(await (await get('latest/' + app)).text(), app)
  assert.equal(await (await get('v1.5.0/' + app)).text(), 'previous')
})

test('cold start during a GitHub lookup failure falls back to the release download', async t => {
  const { get, state } = fixture(t)
  state.offline = true
  const res = await get('latest/' + skill)
  assert.equal(res.status, 302)
  assert.equal(res.headers.get('Location'), 'https://github.com/nichochar/koma/releases/latest/download/' + skill)
})

test('rejects unsupported paths, private objects and write requests', async t => {
  const { get, bucket, state } = fixture(t)
  await bucket.put('v1.8.0/' + app, 'private')
  for (const path of ['published/latest.json', 'latest/appcast.xml', 'latest/' + app + '/extra', 'v1.8.0/' + app])
    assert.equal((await get(path)).status, 404)
  assert.equal((await get('latest/' + app, 'POST')).status, 405)
  assert.equal(state.requests, 0)
})

test('an incomplete checksum list cannot publish a release', async t => {
  const { get, state } = fixture(t)
  state.manifest = sha(app) + '  ' + app + '\n'
  assert.equal((await get('latest/' + app)).status, 302)
  assert.equal((await get(state.tag + '/' + app)).status, 404)
  assert.equal(state.requests, 2)
})

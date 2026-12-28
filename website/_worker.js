// The public download path reads only these files. All other R2 objects stay private.
const legacy = new Set(['v1.3.0', 'v1.4.0', 'v1.4.1', 'v1.5.0'])
const files = ['Koma-macOS-arm64.zip', 'koma-review.zip', 'SHA256SUMS']
const version = /^v\d+\.\d+\.\d+$/
const github = 'https://github.com/nichochar/koma/releases'
const pointer = 'published/latest.json'

// Follow the same stable link as a browser, avoiding the unauthenticated
// GitHub API quota shared by many Workers. Pin all requests to one tag.
async function releaseTag() {
  const res = await fetch(github + '/latest/download/SHA256SUMS', { method: 'HEAD', redirect: 'manual' })
  const url = res.headers.get('Location')
  const tag = url?.split('/').at(-2)
  if (res.status !== 302 || !version.test(tag) || legacy.has(tag)
      || url !== github + '/download/' + tag + '/SHA256SUMS')
    throw new Error('Unexpected release redirect (' + res.status + ')')
  return tag
}

async function download(path, limit) {
  const response = await fetch(github + '/download/' + path, { redirect: 'follow' })
  if (!response.ok || Number(response.headers.get('Content-Length')) > limit)
    throw new Error('Invalid release asset (' + response.status + ')')
  const data = await response.arrayBuffer()
  if (!data.byteLength || data.byteLength > limit) throw new Error('Invalid release size')
  return data
}

async function mirror(bucket, tag) {
  const manifest = await download(tag + '/SHA256SUMS', 4096)
  const digests = new Map()
  for (const line of new TextDecoder().decode(manifest).trim().split('\n')) {
    const match = /^([a-f0-9]{64})  (Koma-macOS-arm64\.zip|koma-review\.zip)$/.exec(line)
    if (!match || digests.has(match[2])) throw new Error('Invalid checksum list')
    digests.set(match[2], match[1])
  }
  if (digests.size !== 2) throw new Error('Incomplete checksum list')
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', manifest))
  digests.set('SHA256SUMS', Array.from(hash, b => b.toString(16).padStart(2, '0')).join(''))

  for (const file of files) {
    const path = tag + '/' + file
    const digest = digests.get(file)
    const matches = obj => obj?.customMetadata?.published === 'true' && obj.customMetadata.digest === digest
    const stored = await bucket.head(path)
    if (stored) {
      if (matches(stored)) continue
      throw new Error('Refusing to replace ' + path)
    }
    const data = file === 'SHA256SUMS' ? manifest : await download(path, 32 * 1024 * 1024)
    // R2 checks the hash before committing the object.
    const result = await bucket.put(path, data, {
      sha256: digest, onlyIf: { etagDoesNotMatch: '*' },
      customMetadata: { digest, published: 'true' }
    })
    if (!result && !matches(await bucket.head(path))) throw new Error('Concurrent release conflict')
  }
}

// Advance the pointer only after both ZIPs and their checksums are present.
async function latest(bucket) {
  const cached = await bucket.get(pointer)
  const prior = cached && await cached.json()
  if (prior && Date.now() - prior.checked < 600000) return prior.tag
  try {
    const tag = await releaseTag()
    if (tag !== prior?.tag) await mirror(bucket, tag)
    const saved = await bucket.put(pointer, JSON.stringify({ tag, checked: Date.now() }), {
      onlyIf: cached ? { etagMatches: cached.etag } : { etagDoesNotMatch: '*' }
    })
    if (!saved) return (await (await bucket.get(pointer)).json()).tag
    return tag
  } catch (error) {
    console.warn('Using the last verified Koma release.', error.message)
    return prior?.tag
  }
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url)
    if (!pathname.startsWith('/download/')) return env.ASSETS.fetch(request)
    const [, , requested, file, ...rest] = pathname.split('/')
    const stable = requested === 'latest'
    if (rest.length || !(stable || version.test(requested)) || !files.includes(file)) {
      return new Response('Release not found', { status: 404 })
    }
    if (!['GET', 'HEAD'].includes(request.method)) {
      return new Response(null, { status: 405, headers: { Allow: 'GET, HEAD' } })
    }
    const tag = stable ? await latest(env.RELEASES) : requested
    if (!tag) return Response.redirect(github + '/latest/download/' + file, 302)
    const key = tag + '/' + file
    const head = request.method === 'HEAD'
    const object = head ? await env.RELEASES.head(key) : await env.RELEASES.get(key)
    if (!object || (!legacy.has(tag) && object.customMetadata?.published !== 'true')) {
      if (stable) return Response.redirect(github + '/latest/download/' + file, 302)
      return new Response('Release not found', { status: 404 })
    }
    return new Response(head ? null : object.body, { headers: {
      'Content-Type': file.endsWith('.zip') ? 'application/zip' : 'text/plain',
      'Content-Disposition': 'attachment; filename="' + file + '"',
      'Content-Length': String(object.size),
      'Cache-Control': stable ? 'no-cache' : 'public, max-age=86400, immutable',
      'X-Koma-Version': tag,
      'ETag': object.httpEtag,
      'X-Content-Type-Options': 'nosniff'
    } })
  }
}

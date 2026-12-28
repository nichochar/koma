// The public download path reads only these files. All other R2 objects stay private.
const legacy = new Set(['v1.3.0', 'v1.4.0', 'v1.4.1', 'v1.5.0'])
const files = ['Koma-macOS-arm64.zip', 'koma-review.zip', 'SHA256SUMS']
const version = /^v\d+\.\d+\.\d+$/
const github = 'https://github.com/nichochar/koma/releases'
const pointer = 'published/latest.json'

// On the first download after a release, mirror the three public assets.
// GitHub supplies their SHA-256 digests. Advance the pointer only after all
// three are present. No Cloudflare credentials go into GitHub Actions.
async function latest(bucket) {
  const cached = await bucket.get(pointer)
  const prior = cached && await cached.json()
  if (prior && Date.now() - prior.checked < 600000) return prior.tag
  try {
    const res = await fetch('https://api.github.com/repos/nichochar/koma/releases/latest', {
      headers: { 'User-Agent': 'Koma-downloads', Accept: 'application/vnd.github+json' }
    })
    if (!res.ok) throw new Error('Release lookup failed')
    const { tag_name: tag, assets, draft, prerelease } = await res.json()
    if (!version.test(tag) || legacy.has(tag) || draft || prerelease) throw new Error('No stable release')
    if (tag !== prior?.tag) {
      for (const file of files) {
        const path = tag + '/' + file
        const asset = assets.find(a => a.name === file)
        if (asset?.state !== 'uploaded' || !/^sha256:[a-f0-9]{64}$/.test(asset.digest)
            || !(asset.size > 0 && asset.size <= 32 * 1024 * 1024)) throw new Error('Invalid asset')
        const stored = await bucket.head(path)
        if (stored) {
          if (stored.customMetadata?.published === 'true' && stored.customMetadata.digest === asset.digest) continue
          throw new Error('Refusing to replace ' + path)
        }
        const download = await fetch(github + '/download/' + path, { redirect: 'follow' })
        if (!download.ok) throw new Error('Download failed')
        const data = await download.arrayBuffer()
        if (data.byteLength !== asset.size) throw new Error('Unexpected size')
        // R2 checks the hash before committing the object.
        const result = await bucket.put(path, data, {
          sha256: asset.digest.slice(7), onlyIf: { etagDoesNotMatch: '*' },
          customMetadata: { digest: asset.digest, published: 'true' },
          httpMetadata: { contentType: asset.content_type || 'application/octet-stream' }
        })
        if (!result && (await bucket.head(path))?.customMetadata?.digest !== asset.digest)
          throw new Error('Concurrent release conflict')
      }
    }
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

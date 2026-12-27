// Keep the bucket private. Only explicitly released versions can be fetched.
const versions = new Set(['v1.3.0', 'v1.4.0', 'v1.4.1', 'v1.5.0'])
const files = new Set(['Koma-macOS-arm64.zip', 'koma-review.zip', 'SHA256SUMS'])

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url)
    if (!pathname.startsWith('/download/')) return env.ASSETS.fetch(request)
    const [, , version, file, ...rest] = pathname.split('/')
    if (rest.length || !versions.has(version) || !files.has(file)) {
      return new Response('Release not found', { status: 404 })
    }
    if (!['GET', 'HEAD'].includes(request.method)) {
      return new Response(null, { status: 405, headers: { Allow: 'GET, HEAD' } })
    }
    const key = version + '/' + file
    const head = request.method === 'HEAD'
    const object = head ? await env.RELEASES.head(key) : await env.RELEASES.get(key)
    if (!object) return new Response('Release not found', { status: 404 })
    return new Response(head ? null : object.body, { headers: {
      'Content-Type': file.endsWith('.zip') ? 'application/zip' : 'text/plain',
      'Content-Disposition': 'attachment; filename="' + file + '"',
      'Content-Length': String(object.size),
      'Cache-Control': 'public, max-age=86400, immutable',
      'ETag': object.httpEtag,
      'X-Content-Type-Options': 'nosniff'
    } })
  }
}

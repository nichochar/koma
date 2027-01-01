# Koma website

[The live site](https://getkoma.pages.dev/) runs on Cloudflare Pages. Only paths under `/download/` invoke the Worker. The R2 bucket stays private.

The [homepage](index.html) takes visitors from a crop example to the [app preview](https://getkoma.pages.dev/#preview) and [agent setup](https://getkoma.pages.dev/#setup). Link directly to individual views such as [Ask AI](https://getkoma.pages.dev/#ask). The build preserves older links to `/preview` and `/setup` and adds the [shared footer](footer.html) to the homepage and 404. Keep [first-open help](../README.md#get-started) in the README. The performance link points to [local editor benchmarks](../editor/Performance.md#koma-150), which exclude model time.

## Preview

Run from the repository root. The site shares the README screenshots. The three interactive examples use original and edited previews rendered by Koma, with crop coordinates from the same proposals. See [photography credits](../docs/photography.md).

```sh
website/build.sh
npx wrangler@4 pages dev .local/site
```

The preview uses local R2 storage. Keep the build output separate from the repository root.

## Downloads

[Release Koma](../.github/workflows/release.yml) publishes the app, review skill, checksums and signed Sparkle feed to GitHub. The app reads the feed directly from GitHub.

Links on the site use `/download/latest/`. The first request after a ten-minute cache expires checks for a new stable GitHub release. The Worker reads `SHA256SUMS` for that tag and copies it and the two ZIPs to versioned keys in R2. R2 checks both ZIPs against the published SHA-256 digests. It switches the latest links only after all three files are available. During a failed sync it serves the previous release or redirects to GitHub on a cold start. Existing versioned links stay valid.

## Deploy site changes

An app release needs no website deploy. To change the site, run from the repository root in a signed-in Wrangler session.

```sh
node --test website/worker.test.mjs
website/build.sh
npx wrangler@4 pages deploy --project-name getkoma --branch main
```

After deployment, check the `X-Koma-Version` header on [the download](https://getkoma.pages.dev/download/latest/Koma-macOS-arm64.zip) and compare both ZIPs with the checksums for that tag on GitHub. When screenshots change, update the image cache keys in the HTML and `site.js`.

Forks should use their own project and bucket names in [wrangler.jsonc](../wrangler.jsonc). See [Pages configuration](https://developers.cloudflare.com/pages/functions/wrangler-configuration/) and the [R2 Workers API](https://developers.cloudflare.com/r2/api/workers/workers-api-reference/).

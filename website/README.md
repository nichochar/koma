# Koma website

[The live site](https://getkoma.pages.dev/) runs on Cloudflare Pages. Only the versioned download paths invoke the Worker. The R2 bucket stays private.

Keep the [homepage](index.html) focused on a single example and the download. The [app preview](preview.html) holds the four editor screenshots. The [setup page](setup.html) holds agent configuration, the review skill and first-open help. The homepage speed figure rounds the [1.5.0 median crop redraw](../editor/Performance.md#koma-150) to milliseconds. It measures offscreen drawing only.

## Preview

Run from the repository root. The site shares the README screenshots. The three interactive examples use original and edited previews rendered by Koma, with crop coordinates from the same proposals. See [photography credits](../docs/photography.md).

```sh
website/build.sh
npx wrangler@4 pages dev .local/site
```

The preview uses local R2 storage. Keep the build output separate from the repository root.

## Release

1. Build from a clean checkout with `editor/package.sh`. Verify each file in `.local/dist` against `SHA256SUMS`.
2. In a signed-in Wrangler session, upload the new version to the private bucket. Choose a new version for each build and preserve existing objects.

   ```sh
   version=v1.5.0
   for file in Koma-macOS-arm64.zip koma-review.zip SHA256SUMS
   do
     npx wrangler@4 r2 object put "koma-releases/$version/$file" --remote --file=".local/dist/$file"
   done
   ```
3. Add the version to [the Worker allowlist](_worker.js), update the links in all three HTML pages, the screenshot URLs in `site.js` and the root README, then run `website/build.sh`. Deploy with `npx wrangler@4 pages deploy --project-name getkoma --branch main`.
4. Fetch the public URLs and verify both downloads against the original hashes before publishing the GitHub release. Attach the checksum file to that release.

Forks should use their own project and bucket names in [wrangler.jsonc](../wrangler.jsonc). See [Pages configuration](https://developers.cloudflare.com/pages/functions/wrangler-configuration/) and the [R2 Workers API](https://developers.cloudflare.com/r2/api/workers/workers-api-reference/).

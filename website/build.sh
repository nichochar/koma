#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.local/site
mkdir -p "$out/assets"
cp website/{style.css,site.js,redirect.js,_headers,_worker.js,_routes.json} "$out/"
for page in index 404; do
  sed '/^<!-- footer -->$/{
    r website/footer.html
    d
  }' "website/$page.html" > "$out/$page.html"
done

# A server redirect can't see the screenshot name in /preview#ask.
for section in preview setup; do
  cat > "$out/$section.html" <<EOF
<!doctype html>
<html lang="en"><meta charset="utf-8">
<title>Koma</title>
<link rel="canonical" href="https://getkoma.pages.dev/#$section">
<noscript><meta http-equiv="refresh" content="0;url=/#$section"></noscript>
<a href="/#$section">Continue to Koma</a>
<script src="/redirect.js"></script></html>
EOF
done
cp website/InterVariable.woff2 editor/Resources/Inter-LICENSE.txt "$out/"
cp docs/assets/koma*.{png,jpg} "$out/assets/"

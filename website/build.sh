#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.local/site
mkdir -p "$out/assets"
cp website/{index.html,preview.html,setup.html,style.css,site.js,_headers,_worker.js,_routes.json,404.html} "$out/"
cp website/InterVariable.woff2 editor/Resources/Inter-LICENSE.txt "$out/"
cp docs/assets/koma*.{png,jpg} "$out/assets/"

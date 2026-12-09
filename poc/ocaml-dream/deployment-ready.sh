#!/usr/bin/env bash
set -euo pipefail
# Vercel ignoreCommand convention: 0 skips deployment; 1 requests a build.
project="$(cd "$(dirname "$0")" && pwd)"
if bash "$project/server-image.sh" verify; then
    echo 'Deploying current content with the compiled server image.'
    exit 1
fi
echo 'Deployment skipped until the compiled-server CI job updates the image pin.'
exit 0

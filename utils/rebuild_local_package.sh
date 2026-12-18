#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

# Pinned, not the latest release: playwriter.patch only applies to the version it was made on.
PLAYWRIGHT_VERSION="${PLAYWRIGHT_VERSION:-v1.66.1}"
PLAYWRIGHT_VERSION="v${PLAYWRIGHT_VERSION#v}"
echo "Using Playwright $PLAYWRIGHT_VERSION"

if [ ! -d playwright/.git ]; then
  git clone --depth 1 https://github.com/microsoft/playwright --branch "$PLAYWRIGHT_VERSION" playwright
else
  git -C playwright reset --hard
  git -C playwright clean -fd
  git -C playwright fetch --tags --depth=1 origin "$PLAYWRIGHT_VERSION"
  git -C playwright checkout "$PLAYWRIGHT_VERSION"
fi

# Reinstall only when the lockfile changed since the last install, npm writes node_modules/.package-lock.json.
install_dependencies() {
  if [ "$1/package-lock.json" -nt "$1/node_modules/.package-lock.json" ]; then
    (cd "$1" && npm ci)
  fi
}
install_dependencies .
install_dependencies playwright

git -C . submodule update --init --recursive patchright-nodejs
npm run patch

# Apply playwriter patches on top of patchright patches
(
  cd playwright
  git add -A && git commit -m 'patchright patches' --allow-empty
  git apply ../playwriter.patch
  git add -A && git commit -m 'playwriter patches' --allow-empty
  node utils/generate_channels.js || true
  npm run build
)

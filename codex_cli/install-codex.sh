#!/bin/sh
# Build-time installer only. Never invoked by the container startup script.
set -eu
version="${CODEX_VERSION:?CODEX_VERSION is required}"
arch="$(node -p 'process.arch')"
case "$arch" in
  x64) platform=linux-x64; target=x86_64-unknown-linux-musl; expected_arch=amd64 ;;
  arm64) platform=linux-arm64; target=aarch64-unknown-linux-musl; expected_arch=aarch64 ;;
  *) echo "Unsupported Node architecture: $arch" >&2; exit 1 ;;
esac
test "$(node -p 'process.platform')" = linux
test "${BUILD_ARCH:?BUILD_ARCH is required}" = "$expected_arch"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Download both actual published packages as mandatory operations.
# No optional-dependency failure can be silently ignored here.
npm pack "@openai/codex@$version" --pack-destination "$work" --ignore-scripts
npm pack "@openai/codex@$version-$platform" --pack-destination "$work" --ignore-scripts
main="$work/openai-codex-$version.tgz"
native="$work/openai-codex-$version-$platform.tgz"
test -s "$main"
test -s "$native"

# Install the JS launcher offline, then place the complete native package at
# the alias expected by the launcher. Never globally install the native tarball.
npm install -g "$main" --offline --omit=optional --ignore-scripts --no-audit --no-fund
root="$(npm root -g)/@openai/codex"
native_root="$root/node_modules/@openai/codex-$platform"
mkdir -p "$native_root"
tar -xzf "$native" -C "$native_root" --strip-components=1

node - "$root" "$version" "$platform" <<'JS'
const fs = require('fs');
const {createRequire} = require('module');
const [root, version, platform] = process.argv.slice(2);
const main = JSON.parse(fs.readFileSync(root + '/package.json', 'utf8'));
const req = createRequire(root + '/bin/codex.js');
const alias = '@openai/codex-' + platform;
const native = req(alias + '/package.json');
if (main.name !== '@openai/codex' || main.version !== version ||
    native.name !== '@openai/codex' || native.version !== version + '-' + platform ||
    main.optionalDependencies[alias] !== 'npm:@openai/codex@' + version + '-' + platform) {
  throw new Error('Codex package version or alias mismatch');
}
JS

test -x "$native_root/vendor/$target/bin/codex"
test "$(codex --version)" = "codex-cli $version"
codex app-server --help >/dev/null

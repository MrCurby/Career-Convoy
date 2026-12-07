#!/usr/bin/env bash
# Builds the package for rolling out: CareerConvoy-<version>.zip
# Contents: Resources/Client/CareerConvoy.zip, Resources/Server/CareerConvoy/ (main.lua and its
#           modules in lua/), README.md, server.sh (server control, lands in the server folder
#           when unpacked)
# (no config/ – settings on the server stay untouched when unpacking).
#
#   tools/package.sh 0.35.0   release package (the Release workflow, see tools/version.sh)
#   tools/package.sh --dev    dev build for a test server: the last release's version plus
#                             -dev.<commit>, e.g. 0.34.0-dev.ab12cd3
# The code says VERSION "dev"; the version is stamped into util.lua and main.lua (shown in the
# game and on the server) only for the build, and the files are restored afterwards.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
	--dev) VERSION="$(tools/version.sh)-dev.$(git rev-parse --short=7 HEAD)" ;;
	[0-9]*.[0-9]*.[0-9]*) VERSION="$1" ;;
	*) echo "Usage: tools/package.sh <version>|--dev" >&2; exit 1 ;;
esac
SERVER=Resources/Server/CareerConvoy/main.lua
CLIENT=client/lua/ge/extensions/careerConvoy/util.lua
tools/test.sh >/dev/null
SAVED="$(mktemp -d)"
cp "$SERVER" "$SAVED/main.lua"
cp "$CLIENT" "$SAVED/util.lua"
trap 'cp "$SAVED/main.lua" "$SERVER"; cp "$SAVED/util.lua" "$CLIENT"; rm -rf "$SAVED"' EXIT
sed -i "s/^local VERSION = \".*\"/local VERSION = \"$VERSION\"/" "$SERVER"
sed -i "s/^util.VERSION = \".*\"/util.VERSION = \"$VERSION\"/" "$CLIENT"
if ! grep -q "^local VERSION = \"$VERSION\"" "$SERVER" || ! grep -q "^util.VERSION = \"$VERSION\"" "$CLIENT"; then
	echo "Could not stamp the version $VERSION into $SERVER and $CLIENT" >&2
	exit 1
fi
tools/build.sh >/dev/null
rm -f CareerConvoy-*.zip
cp tools/server.sh server.sh && chmod +x server.sh
zip -qr "CareerConvoy-$VERSION.zip" server.sh Resources/Client/CareerConvoy.zip "$SERVER" \
	Resources/Server/CareerConvoy/lua README.md
rm -f server.sh
echo "built: CareerConvoy-$VERSION.zip (tests passed)"

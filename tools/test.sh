#!/usr/bin/env bash
# Syntax check, tests, language and naming checks. Needs luajit (client), lua5.3 (server) and
# python3.
set -euo pipefail
cd "$(dirname "$0")/.."
for file in $(find client -name '*.lua'); do luajit -e "assert(loadfile('$file'))"; done
for file in $(find Resources/Server/CareerConvoy -name '*.lua' -not -path '*/config/*'); do lua5.3 -e "assert(loadfile('$file'))"; done
luajit tests/client_test.lua
lua5.3 tests/server_test.lua
lua5.3 tests/config_update_test.lua
# everything in English (comments, strings, docs) – see tests/language_check.py
python3 tests/language_check.py
# full names, no one-letter names or short forms – see tests/naming_check.py
python3 tests/naming_check.py
# the jukebox's song list matches its music files – see tools/casino/list_songs.py
python3 tools/casino/list_songs.py --check

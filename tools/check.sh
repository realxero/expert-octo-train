#!/usr/bin/env bash
# Offline checks: no game and no Windows needed. CI runs this too.
#
#   tools/check.sh <VISE folder> <luau-lsp program>
#
# VISE is a checkout of https://github.com/letilav0/VISE at the tag in .github/workflows/build.yml.
# luau-lsp is the type checker from https://github.com/JohnnyMorganz/luau-lsp/releases.
set -euo pipefail
usage="usage: tools/check.sh <VISE folder> <luau-lsp program>"
root="$(cd "$(dirname "$0")/.." && pwd -P)"
vise="$(cd "${1:?$usage}" && pwd -P)"
lsp="$(realpath "${2:?$usage}")"
cd "$root"
fail=0
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

echo "== Strict types"
python3 -I tools/typecheck.py "$vise" "$lsp" "$tmp/types" || fail=1

echo "== VISE script validator (native names, radians, vise.* names)"
mkdir -p "$tmp/mod/scripts/lib"
cp scripts/*.luau "$tmp/mod/scripts/"
cp -R scripts/lib/lfr "$tmp/mod/scripts/lib/"
cp "$vise"/scripts/lib/*.luau "$tmp/mod/scripts/lib/"
(cd "$tmp/mod" && python3 -I "$vise/scripts/validate-luau-scripts.py" --check \
    --natives "$vise/profiles/natives.1.0.2.1.json" scripts) || fail=1

echo "== Text ids, file sizes, mods.json"
python3 -I tools/check-files.py || fail=1

echo "== Rebuild and measure LFR animation clips"
python3 -I -B tests/owned-clips.py "$vise" || fail=1

echo "== Game content"
python3 -I tools/content.py --check || fail=1
python3 -I tests/callouts-content.py --check || fail=1
python3 -I tests/armed-content.py --check || fail=1
python3 -I tests/evidence-content.py --check || fail=1
python3 -I tests/pursuit-content.py --check || fail=1
python3 -I tests/court-content.py --check || fail=1
python3 -I tests/career-content.py --check || fail=1
python3 -I tests/services-content.py --check || fail=1

echo "== Community callout SDK"
python3 -I tests/callout-pack.py || fail=1

echo "== Department fleet SDK"
python3 -I tools/fleet-pack.py check || fail=1
python3 -I tests/fleet-pack.py || fail=1

echo "== Offline package safeguards"
python3 -I tests/offline-package.py || fail=1
python3 -I -B tests/install-test.py || fail=1

echo "== Private log diagnostics"
python3 -I -B tests/doctor.py || fail=1

echo "== Words dispatch says"
python3 -I tools/voice-words.py --check || fail=1
python3 -I tools/voice-words.py --make --offline "$tmp/words.txt" || fail=1
cmp "$tmp/words.txt" plugins-source/lfr_voice/words.txt || fail=1

if [ "$fail" -ne 0 ]; then echo "Checks FAILED"; exit 1; fi
echo "All checks passed"

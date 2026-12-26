#!/usr/bin/env bash
# Every PR check: format, lint, types, Rojo build, headless tests. CI runs this same script.
# Usage: tools/check.sh   (needs `rokit install` once). Prints output only for checks that fail or warn.
set -uo pipefail
cd "$(dirname "$0")/.."

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
NAMES=()
PIDS=()

# Checks are independent, so they run in parallel; results print in order below.
run() {
	NAMES+=("$1")
	shift
	"$@" >"$TMP/log${#PIDS[@]}" 2>&1 &
	PIDS+=($!)
}

types() {
	local version defs
	version=$(sed -n 's/^luau-lsp = ".*@\(.*\)"/\1/p' rokit.toml)
	defs=".cache/globalTypes-$version.d.luau"
	if [ ! -s "$defs" ]; then
		mkdir -p .cache
		curl -sSfL --retry 3 -o "$TMP/defs" \
			"https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/$version/scripts/globalTypes.d.luau" || return 1
		mv "$TMP/defs" "$defs"
	fi
	rojo sourcemap -o "$TMP/sourcemap.json" || return 1
	# Old solver: matches the flags the codebase was written against.
	luau-lsp analyze --flag:LuauSolverV2=false --definitions="@roblox=$defs" \
		--sourcemap="$TMP/sourcemap.json" --ignore='src/server/Vendor/**' src
}

run "format (stylua)" stylua --check .
run "lint (selene)" selene --display-style quiet --allow-warnings src
run "types (luau-lsp)" types
run "build (rojo)" rojo build -o "$TMP/game.rbxl"
for t in tests/*.luau; do
	[ -e "$t" ] && run "test $t" lune run "$t"
done

failed=0
for i in "${!PIDS[@]}"; do
	if wait "${PIDS[$i]}"; then
		echo "ok    ${NAMES[$i]}"
		grep -E '^(warning|[^ ]+\([0-9]+,[0-9]+\): )' "$TMP/log$i" | sed 's/^/      /'
	else
		echo "FAIL  ${NAMES[$i]}"
		sed 's/^/      /' "$TMP/log$i"
		failed=$((failed + 1))
	fi
done

if [ "$failed" -gt 0 ]; then
	echo "$failed check(s) failed"
	exit 1
fi
echo "All checks passed"

#!/bin/sh
# Every check that runs without a simulator: what CI runs, in its order. `scripts/check.sh js` stops after the JS;
# `scripts/check.sh mobile` checks the NSH app (mobile/), which needs the `nsh` CLI and Rust.
set -eu
cd "$(dirname "$0")/.."

if [ "${1:-}" = mobile ]; then
	(cd js && bun install --frozen-lockfile && bun build.ts --nsh)
	(cd mobile && nsh check && nsh build && nsh test)
	exit 0
fi

(cd js && bun install --frozen-lockfile && bun run build && npx tsc -p . && bun test rules && bun test test/surfaces)
[ "${1:-}" = js ] && exit 0

(cd Packages/PiRuntime && swift test)
(cd Packages/PiUI && swift test)
(cd Packages/PiSSH && swift test)
(cd Packages/PiAppleTools && swift test)

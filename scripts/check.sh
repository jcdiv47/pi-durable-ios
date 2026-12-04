#!/bin/sh
# Every check that runs without a simulator: what CI runs, in its order. `scripts/check.sh js` stops after the JS.
set -eu
cd "$(dirname "$0")/.."

(cd js && bun install --frozen-lockfile && bun run build && npx tsc -p . && bun test rules)
[ "${1:-}" = js ] && exit 0

(cd Packages/PiRuntime && swift test)
(cd Packages/PiUI && swift test)
(cd Packages/PiSSH && swift test)
(cd Packages/PiAppleTools && swift test)

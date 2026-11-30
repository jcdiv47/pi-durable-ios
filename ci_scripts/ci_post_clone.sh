#!/bin/sh
# Xcode Cloud runs this after cloning, before it opens the project.
# The project is generated (git-ignored), and the "Bundle JS" phase needs Bun.
set -euo pipefail

cd "${CI_PRIMARY_REPOSITORY_PATH:-$(dirname "$0")/..}"

# Bun, in ~/.bun/bin, which the "Bundle JS" phase puts on its PATH. Keep in step with the local version.
curl -fsSL https://bun.sh/install | bash -s "bun-v1.4.3"
export PATH="$HOME/.bun/bin:$PATH"
(cd js && bun install --frozen-lockfile)

# The project, from project.yml.
brew install xcodegen
xcodegen generate

# Xcode Cloud never resolves packages itself: it needs the pinned versions, which would live in the
# generated project. After changing a package dependency, run
# `xcodebuild -resolvePackageDependencies -project PiDurable.xcodeproj -scheme PiApp` and copy the
# project's Package.resolved back here.
mkdir -p PiDurable.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp ci_scripts/Package.resolved PiDurable.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

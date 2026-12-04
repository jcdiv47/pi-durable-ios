# pi-durable-ios

A personal, sideloaded iPhone app that runs `@earendil-works/pi-durable` in an embedded JavaScriptCore runtime: Swift
hosts in `App/` and `Packages/`, TypeScript in `js/` that runs inside JSC.

`scripts/check.sh` runs what CI runs (`scripts/check.sh js` for the JS alone). The repo's rules are tests in `js/rules/`;
a failure says what to do.

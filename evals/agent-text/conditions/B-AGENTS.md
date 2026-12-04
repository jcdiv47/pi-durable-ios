# pi-durable-ios

A personal, sideloaded iPhone app that runs `@earendil-works/pi-durable` in an embedded JavaScriptCore runtime: Swift
hosts in `App/` and `Packages/`, TypeScript in `js/` that runs inside JSC.

## Checks

`scripts/check.sh` runs what CI runs (`scripts/check.sh js` for the JS alone). The repo's mechanical rules are tests in
`js/rules/`; a failure says what to do. CI cannot run the simulator: after changing the runtime, storage or the harness
bootstrap, run `scripts/kill-test.sh` and `scripts/stream-kill.sh`.

## Judgment calls no check catches

- A tool is `replay: "safe"` only if running it twice is the same as once: a write either passes an idempotency key
  that the Swift handler uses to find the earlier write, or is idempotent by nature (it sets a state; deleting what is
  already gone succeeds). A tool the user should see first gets `"ask"` in `defaultPolicies`.
- Swift handlers ask for OS permission themselves, on first use. Widgets never ask for permissions.
- Entry points that may run while the app is away call `ChatStore.ready()` and wait for idle before returning.
- Keys never reach JS, the repo or launch arguments: JS sends `pi-host-key:<id>` and Swift substitutes the key on that
  service's hosts (`ProviderKeys`). A new HTTP API is a service, never a generic HTTP tool.
- Only the user, in Settings, adds or changes SSH hosts, MCP servers, instructions and skills. Skill scripts never run.
  Photo search never sends pixels, captions or locations to the model.
- Code Mode's QuickJS runs on the JS queue: keep its interrupt budget.
- A new place that keeps an image file name must be added to what `ChatStore.sweepAttachments` keeps.
- PiUI's catalog lives only in PiUI. The dial changes validation and `list_components`, never the renderer.
- Simulator: no BGTaskScheduler. Drive the UI with `axe` (`--tap-style physical`; type in short chunks).

# Pi nsh: Pi on NSH (iOS and Android)

The Pi app rewritten in [NSH](https://nsh.dev): TSX screens and Rust native modules, one codebase for iOS and Android
(and the desktops). It runs the same pi-durable harness as the Swift app (`js/src`), bundled for NSH's QuickJS.

```text
App.tsx                the entry: opens the store in the app's data directory
src/
├── Root.tsx           the navigation stack and the boot screen
├── app/               context, routes, formatting
├── engine/            the store (signals + actions), the harness host, settings, secrets, skills, files
├── screens/           Conversations, Conversation (transcript, composer, sheets), settings/*
├── surfaces/          cards Pi designs (the TS port of PiUI), drawn with the ui layer
├── ui/                the app's styled controls, icons (Lucide) and motion tokens: screens use only these
└── test/              headless tests (`entry.tsx` opens the app with secrets and files in memory)
engine/
├── api.ts             the harness's API as plain types (checked against the real one by js/src/nsh-api-check.ts)
└── pi-engine.js       built from js/src/runtime-nsh.ts (not committed)
ext/
├── pi-native/         SQLite (rusqlite) for the harness, and Secrets (Keychain on Apple, a private file elsewhere)
└── pi-ssh/            SSH (russh): host-key pinning, logins, commands as detached jobs
DESIGN.md              targets, tokens, and each screen's motion inventory
```

## Build and run

```sh
cd js && bun install && bun build.ts --nsh     # writes mobile/engine/pi-engine.js
cd ../mobile
nsh check && nsh build && nsh test             # or: scripts/check.sh mobile, from the repo root
nsh run --target ios                           # or android, macos
```

Android needs the Android SDK and NDK (`ANDROID_HOME`, `ANDROID_NDK_HOME`).

## What it does and doesn't do yet

Same as the Swift app: conversations on the durable harness (runs survive the app being killed), approvals, models and
API keys (custom OpenAI-compatible endpoints too), web search and fetch, MCP servers (token or OAuth), SSH hosts,
skills, scheduled tasks, instructions, archive, search, usage, and cards in the chat.

Not here yet, by design of this first version:

- Apple-only tools (Calendar, Reminders, Health, Weather, Music, Photos, alarms), Apple Intelligence titles, realtime
  voice, widgets, Live Activities, App Intents and the share extension.
- Code Mode: it runs scripts in a WebAssembly sandbox, and NSH's QuickJS has no WebAssembly.
- RSA SSH keys: russh's RSA can't build beside NSH 0.9's QuickJS (it pins another `rsa` release). Ed25519 and ECDSA
  keys work, and Pi makes Ed25519 keys.
- On Android, secrets are a private file in the app's data directory (mode 0600), not the Android Keystore.
- Brave Search's monthly request cap (the Swift app counts requests) is not enforced.

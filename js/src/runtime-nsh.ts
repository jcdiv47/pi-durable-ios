// The NSH app's engine entry (mobile/), bundled by `bun build.ts --nsh` into an ES module the TSX app imports.
// `host/nsh.ts` must run before anything reads `globalThis.__native`.

import "./host/nsh.ts";
import { settleHostCall } from "./host/hostcall.ts";
import type { HostCallbacks } from "./host/native.ts";

const notHere = () => {
	throw new Error("NSH runs timers and fetch itself");
};
(globalThis as { __piHost?: HostCallbacks }).__piHost = { fireTimer: notHere, fetchEvent: notHere, hostResult: settleHostCall };

export { type NshHost, type SqliteBinding, type SqliteConnection, setHost } from "./host/nsh.ts";
export { PiRuntime, type PiRuntimeApi, type OpenOptions } from "./runtime.ts";

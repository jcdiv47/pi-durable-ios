// Compile-time only: the NSH app types the harness bundle with ../mobile/engine/api.ts; this fails `tsc` when
// `runtime-nsh.ts` stops satisfying it. Never bundled.

import type { NshHost as AppHost, PiRuntimeApi } from "../../mobile/engine/api.ts";
import { type NshHost, PiRuntime } from "./runtime-nsh.ts";

PiRuntime satisfies PiRuntimeApi;
// The app's host must be accepted where the harness wants one.
((host: AppHost): NshHost => host) satisfies (host: AppHost) => NshHost;

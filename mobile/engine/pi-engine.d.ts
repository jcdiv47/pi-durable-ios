// The harness bundle `bun build.ts --nsh` writes next to this file (pi-engine.js, not checked in).
import type { NshHost, PiRuntimeApi } from "./api";

export declare const PiRuntime: PiRuntimeApi;
/** Connects the harness to the app. Call it before `PiRuntime.open`. */
export declare function setHost(host: NshHost): void;

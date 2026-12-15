// Bundles the JS that runs inside JavaScriptCore:
//   src/runtime.ts      → App/Resources/pi-runtime.js      (the app's harness bootstrap)
//   src/conformance.ts  → App/Resources/pi-conformance.js  (conformance suites, run by `-PiMode conformance`)
//   both                → Packages/PiRuntime/Tests/PiRuntimeTests/JS/ (for `swift test`)
//   quickjs.wasm        → next to each bundle: Code Mode's sandbox, read on its first script (src/app/codemode.ts)
//   src/runtime-nsh.ts  → mobile/engine/pi-engine.js         (an ES module the NSH app imports; with --nsh)
// Usage: bun build.ts [--minify=false] [--sourcemap] [--nsh]

import { copyFileSync, mkdirSync, statSync, writeFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import * as esbuild from "esbuild";

const root = join(import.meta.dir, "..");
const minify = !process.argv.includes("--minify=false");
const sourcemap = process.argv.includes("--sourcemap");
const nshOnly = process.argv.includes("--nsh");

const targets = [
	{ entry: "src/runtime-jsc.ts", out: join(root, "App/Resources/pi-runtime.js") },
	{ entry: "src/conformance.ts", out: join(root, "App/Resources/pi-conformance.js") },
	{ entry: "src/conformance.ts", out: join(root, "Packages/PiRuntime/Tests/PiRuntimeTests/JS/pi-conformance.js") },
	{ entry: "src/runtime-jsc.ts", out: join(root, "Packages/PiRuntime/Tests/PiRuntimeTests/JS/pi-runtime.js") },
];

// pi-mcp in JSC. Its index exports the stdio transport, which needs Node's child_process; the app can't start processes,
// so that module is a stub. And its SSE reader counts bytes with Node's `Buffer.byteLength`: a global
// `Buffer` would send the provider SDKs down their Node paths (they test `typeof Buffer` and then call `Buffer.from`), so
// that one module gets its own.
// Its OAuth: the loopback callback server needs Node's http (the app's sign-in page redirects to the app instead), so it
// is a stub too; the flow and provider modules use `Buffer` and `crypto.subtle.digest`, and get them from
// `src/host/pi-mcp-shims.ts`, not as globals. Its tool names and OAuth client settings hash with Node's
// `crypto.createHash`: `node:crypto` from pi-mcp resolves to the same shims.
const piMcpShims = join(import.meta.dir, "src/host/pi-mcp-shims.ts");
const piMcpStubs: Record<string, string> = {
	"pi-mcp-stdio":
		'export class StdioTransport { constructor() { throw new Error("stdio MCP servers need a process; the app has none"); } }',
	"pi-mcp-oauth-callback":
		'export class OAuthCallbackServer { static listen() { throw new Error("the OAuth callback server needs Node; the app signs in with ASWebAuthenticationSession"); } }',
};
const piMcp: esbuild.Plugin = {
	name: "pi-mcp",
	setup(build) {
		build.onResolve({ filter: /^\.\/transports\/stdio\.js$/ }, (args) =>
			/[\\/]@earendil-works[\\/]pi-mcp[\\/]dist[\\/]index\.js$/.test(args.importer) ? { path: "pi-mcp-stdio", namespace: "pi-mcp-stub" } : undefined,
		);
		build.onResolve({ filter: /^\.\/callback\.js$/ }, (args) =>
			/[\\/]@earendil-works[\\/]pi-mcp[\\/]dist[\\/]oauth[\\/][^\\/]+\.js$/.test(args.importer)
				? { path: "pi-mcp-oauth-callback", namespace: "pi-mcp-stub" }
				: undefined,
		);
		build.onResolve({ filter: /^node:crypto$/ }, (args) =>
			/[\\/]@earendil-works[\\/]pi-mcp[\\/]dist[\\/]/.test(args.importer) ? { path: piMcpShims } : undefined,
		);
		build.onLoad({ filter: /.*/, namespace: "pi-mcp-stub" }, (args) => ({ contents: piMcpStubs[args.path], loader: "js" }));
		build.onLoad({ filter: /[\\/]@earendil-works[\\/]pi-mcp[\\/]dist[\\/]oauth[\\/](flow|provider)\.js$/ }, async (args) => {
			const source = await Bun.file(args.path).text();
			if (!/\bBuffer\.from\b/.test(source)) throw new Error(`${args.path} no longer uses Buffer.from; check the pi-mcp OAuth shims`);
			const shim = `import { Buffer, crypto } from ${JSON.stringify(piMcpShims)};\n`;
			return { contents: shim + source, loader: "js", resolveDir: dirname(args.path) };
		});
		build.onLoad({ filter: /[\\/]@earendil-works[\\/]pi-mcp[\\/]dist[\\/]transports[\\/]streamable-http\.js$/ }, async (args) => {
			const source = await Bun.file(args.path).text();
			if (!source.includes("Buffer.byteLength")) throw new Error("pi-mcp no longer uses Buffer.byteLength; drop the pi-mcp-buffer plugin");
			const shim = "const Buffer = { byteLength: (text) => new TextEncoder().encode(text).byteLength };\n";
			return { contents: shim + source, loader: "js", resolveDir: dirname(args.path) };
		});
	},
};

// The NSH app (mobile/) imports the harness as one ES module: its bundler has no plugins, and pi-mcp needs the ones above.
const nshTarget = { entry: "src/runtime-nsh.ts", out: join(root, "mobile/engine/pi-engine.js"), nsh: true };

for (const target of nshOnly ? [nshTarget] : targets) {
	mkdirSync(dirname(target.out), { recursive: true });
	const nsh = "nsh" in target;
	const result = await esbuild.build({
		entryPoints: [join(import.meta.dir, target.entry)],
		outfile: target.out,
		bundle: true,
		format: nsh ? "esm" : "iife",
		// The `browser` condition and field swap the Anthropic SDK's Node internals for its fetch-only ones.
		platform: "browser",
		// JavaScriptCore on iOS 26 supports ES2024 natively; esbuild lowers anything newer. NSH runs QuickJS.
		target: nsh ? "es2023" : "safari26",
		minify,
		keepNames: true,
		sourcemap: sourcemap ? "inline" : false,
		legalComments: "none",
		metafile: true,
		logLevel: "warning",
		define: { "process.env.NODE_ENV": '"production"' },
		plugins: [piMcp],
	});
	mkdirSync(join(import.meta.dir, "dist"), { recursive: true });
	writeFileSync(join(import.meta.dir, "dist", `${target.out.split("/").slice(-2).join("_")}.meta.json`), JSON.stringify(result.metafile));
	const kb = (statSync(target.out).size / 1024).toFixed(0);
	console.log(`${relative(root, target.out)}  ${kb} KB`);
}

if (nshOnly) process.exit(0);

// Code Mode's QuickJS: a resource, not part of the bundle, so a launch that runs no script never parses it.
const wasm = join(import.meta.dir, "node_modules/quickjs-wasi/quickjs.wasm");
for (const dir of new Set(targets.map((target) => dirname(target.out)))) {
	copyFileSync(wasm, join(dir, "quickjs.wasm"));
	console.log(`${relative(root, join(dir, "quickjs.wasm"))}  ${(statSync(wasm).size / 1024).toFixed(0)} KB`);
}

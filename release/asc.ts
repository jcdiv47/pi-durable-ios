#!/usr/bin/env bun
/**
 * App Store Connect, for the TestFlight workflow (`.github/workflows/testflight.yml`)
 * and its one-time setup. Talks to the API with a team key: `ASC_KEY_ID`,
 * `ASC_ISSUER_ID` and the `.p8` at `ASC_KEY_PATH` (default
 * `~/.appstoreconnect/private_keys/AuthKey_<key id>.p8`). Locally the
 * `NSH_APP_STORE_*` names work too.
 *
 *   bun release/asc.ts app-id --bundle-id <id>
 *     The App Store Connect app id (Apple ID) of the app with this bundle id.
 *
 *   bun release/asc.ts next-build --app-id <id>
 *     The build number after the highest one App Store Connect has for the app.
 *
 *   bun release/asc.ts profile --bundle-id <id> --type IOS_APP_STORE
 *       --cert-serial <serial> --out <file>
 *     Writes an active App Store profile for the bundle id that holds the
 *     certificate with this serial, making the profile if there is none.
 *     Profiles never live in secrets, so none goes stale. The bundle id must
 *     exist already, with its capabilities (Xcode's automatic signing made them).
 *
 *   bun release/asc.ts wait --app-id <id> --build <n> [--timeout <minutes>]
 *     Waits until App Store Connect has processed the uploaded build, so a
 *     rejected binary fails the run rather than arriving as an email.
 *
 *   bun release/asc.ts bootstrap [--secret-prefix APPLE_SIGNING]
 *     Once, on a Mac with openssl and gh: makes a private key, has App Store
 *     Connect issue an Apple Distribution certificate for it, puts both in a
 *     .p12 and stores it, with its password, as the repository secrets
 *     APPLE_SIGNING_P12 and APPLE_SIGNING_P12_PASSWORD. Run it again to
 *     replace them (it doesn't revoke the old certificate: Certificates in the
 *     developer account).
 */
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { parseArgs } from "node:util";
import { $ } from "bun";

const API = "https://api.appstoreconnect.apple.com";

const { values: opts, positionals } = parseArgs({
	args: Bun.argv.slice(2),
	allowPositionals: true,
	options: {
		"app-id": { type: "string" },
		build: { type: "string" },
		timeout: { type: "string", default: "40" },
		"bundle-id": { type: "string" },
		type: { type: "string" },
		"cert-serial": { type: "string" },
		out: { type: "string" },
		"secret-prefix": { type: "string", default: "APPLE_SIGNING" },
	},
});

function need(name: string, value: string | undefined): string {
	if (!value) {
		console.error(`missing ${name}`);
		process.exit(2);
	}
	return value;
}

const env = process.env;
const keyId = need("ASC_KEY_ID", env.ASC_KEY_ID ?? env.NSH_APP_STORE_KEY_ID);
const issuerId = need("ASC_ISSUER_ID", env.ASC_ISSUER_ID ?? env.NSH_APP_STORE_ISSUER_ID);
const keyPath =
	env.ASC_KEY_PATH ??
	env.NSH_APP_STORE_PRIVATE_KEY ??
	join(homedir(), ".appstoreconnect/private_keys", `AuthKey_${keyId}.p8`);

const b64url = (data: string | Uint8Array) =>
	Buffer.from(data).toString("base64").replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");

/** A 20-minute token, the most App Store Connect accepts. */
async function token(): Promise<string> {
	const pem = readFileSync(keyPath, "utf8");
	const der = Buffer.from(pem.replace(/-----[^-]+-----|\s/g, ""), "base64");
	const key = await crypto.subtle.importKey(
		"pkcs8",
		der,
		{ name: "ECDSA", namedCurve: "P-256" },
		false,
		["sign"],
	);
	const now = Math.floor(Date.now() / 1000);
	const head = b64url(JSON.stringify({ alg: "ES256", kid: keyId, typ: "JWT" }));
	const body = b64url(
		JSON.stringify({ iss: issuerId, iat: now, exp: now + 1200, aud: "appstoreconnect-v1" }),
	);
	// WebCrypto's ECDSA signature is r‖s, which is what JWS wants.
	const sig = await crypto.subtle.sign(
		{ name: "ECDSA", hash: "SHA-256" },
		key,
		new TextEncoder().encode(`${head}.${body}`),
	);
	return `${head}.${body}.${b64url(new Uint8Array(sig))}`;
}

let jwt = await token();
let minted = Date.now();

type Resource = {
	type: string;
	id: string;
	attributes: Record<string, unknown>;
	relationships?: Record<
		string,
		{ data?: { type: string; id: string }[] | { type: string; id: string } }
	>;
};
type Doc = { data: Resource | Resource[]; included?: Resource[]; links?: { next?: string } };

async function asc(method: string, path: string, body?: unknown): Promise<Doc> {
	// `wait` outlives a token.
	if (Date.now() - minted > 15 * 60_000) {
		jwt = await token();
		minted = Date.now();
	}
	const res = await fetch(path.startsWith("http") ? path : `${API}${path}`, {
		method,
		headers: {
			authorization: `Bearer ${jwt}`,
			...(body ? { "content-type": "application/json" } : {}),
		},
		body: body ? JSON.stringify(body) : undefined,
	});
	const text = await res.text();
	if (!res.ok) throw new Error(`App Store Connect ${method} ${path}: HTTP ${res.status} ${text}`);
	return JSON.parse(text) as Doc;
}

/** Every page of a list. */
async function all(path: string): Promise<{ data: Resource[]; included: Resource[] }> {
	const data: Resource[] = [];
	const included: Resource[] = [];
	let next: string | undefined = path;
	while (next) {
		const doc = await asc("GET", next);
		data.push(...(doc.data as Resource[]));
		included.push(...(doc.included ?? []));
		next = doc.links?.next;
	}
	return { data, included };
}

const q = (params: Record<string, string>) => new URLSearchParams(params).toString();

async function nextBuild(appId: string) {
	const { data } = await all(
		`/v1/builds?${q({ "filter[app]": appId, "fields[builds]": "version", limit: "200" })}`,
	);
	const highest = Math.max(
		0,
		...data.map((b) => Number.parseInt(String(b.attributes.version), 10) || 0),
	);
	console.log(highest + 1);
}

async function appId(bundleId: string) {
	const { data } = await all(`/v1/apps?${q({ "filter[bundleId]": bundleId, "fields[apps]": "bundleId" })}`);
	const app = data.find((a) => a.attributes.bundleId === bundleId);
	if (!app) throw new Error(`no App Store Connect app for ${bundleId}: make one in App Store Connect › Apps`);
	console.log(app.id);
}

async function bundleIdFor(identifier: string): Promise<Resource> {
	// The filter matches by prefix; take the exact one.
	const { data } = await all(
		`/v1/bundleIds?${q({ "filter[identifier]": identifier, limit: "200" })}`,
	);
	const found = data.find((b) => b.attributes.identifier === identifier);
	// Registering one here would leave out its capabilities (App Groups, HealthKit, WeatherKit).
	if (!found) throw new Error(`no bundle id ${identifier}: build the app once in Xcode, which registers it`);
	return found;
}

async function profile() {
	const identifier = need("--bundle-id", opts["bundle-id"]);
	const profileType = need("--type", opts.type);
	const serial = need("--cert-serial", opts["cert-serial"]);
	const out = need("--out", opts.out);

	const bundle = await bundleIdFor(identifier);
	// openssl and App Store Connect differ on leading zeros.
	const bare = (s: string) => s.toUpperCase().replace(/^0+/, "");
	const certs = await all(
		`/v1/certificates?${q({ "fields[certificates]": "serialNumber,name", limit: "200" })}`,
	);
	const cert = certs.data.find((c) => bare(String(c.attributes.serialNumber)) === bare(serial));
	if (!cert) throw new Error(`no certificate with serial ${serial} in App Store Connect`);

	// The bundle id's own profiles list takes no `include`, which the
	// certificates need, so this lists the type's profiles and picks by bundle id.
	const { data } = await all(
		`/v1/profiles?${q({
			"filter[profileType]": profileType,
			include: "bundleId,certificates",
			"fields[profiles]": "name,profileType,profileState,profileContent,bundleId,certificates",
			"limit[certificates]": "50",
			limit: "200",
		})}`,
	);
	const holds = (p: Resource) => {
		const rel = p.relationships?.certificates?.data;
		return Array.isArray(rel) && rel.some((c) => c.id === cert.id);
	};
	const forBundle = (p: Resource) => {
		const rel = p.relationships?.bundleId?.data;
		return !Array.isArray(rel) && rel?.id === bundle.id;
	};
	let chosen = data.find(
		(p) =>
			forBundle(p) &&
			p.attributes.profileType === profileType &&
			p.attributes.profileState === "ACTIVE" &&
			holds(p),
	);
	if (!chosen) {
		const name = `pi-durable CI ${profileType} ${identifier} ${new Date().toISOString().slice(0, 10)}`;
		console.error(`making the profile "${name}"`);
		chosen = (
			await asc("POST", "/v1/profiles", {
				data: {
					type: "profiles",
					attributes: { name, profileType },
					relationships: {
						bundleId: { data: { type: "bundleIds", id: bundle.id } },
						certificates: { data: [{ type: "certificates", id: cert.id }] },
					},
				},
			})
		).data as Resource;
	}
	writeFileSync(out, Buffer.from(String(chosen.attributes.profileContent), "base64"));
	console.error(`✓ ${identifier}: ${chosen.attributes.name} → ${out}`);
}

async function wait() {
	const app = need("--app-id", opts["app-id"]);
	const build = need("--build", opts.build);
	const deadline = Date.now() + Number(opts.timeout) * 60_000;
	for (;;) {
		const { data } = await all(
			`/v1/builds?${q({ "filter[app]": app, "filter[version]": build, "fields[builds]": "version,processingState" })}`,
		);
		const state = data[0]?.attributes.processingState as string | undefined;
		console.error(`build ${build}: ${state ?? "not in App Store Connect yet"}`);
		if (state === "VALID") return;
		if (state === "FAILED" || state === "INVALID") throw new Error(`App Store Connect rejected build ${build} (${state})`);
		if (Date.now() > deadline) throw new Error(`build ${build} not processed after ${opts.timeout} minutes`);
		await Bun.sleep(30_000);
	}
}

async function bootstrap() {
	const prefix = opts["secret-prefix"]!;
	const work = mkdtempSync(join(tmpdir(), "pi-signing-"));
	try {
		const key = join(work, "key.pem");
		const csr = join(work, "req.csr");
		await $`openssl genrsa -out ${key} 2048`.quiet();
		await $`openssl req -new -key ${key} -out ${csr} -subj ${"/CN=pi-durable CI/O=pi-durable"}`.quiet();
		const csrContent = readFileSync(csr, "utf8");

		const pems: string[] = [];
		for (const certificateType of ["DISTRIBUTION"]) {
			const doc = await asc("POST", "/v1/certificates", {
				data: { type: "certificates", attributes: { certificateType, csrContent } },
			});
			const c = doc.data as Resource;
			const der = Buffer.from(String(c.attributes.certificateContent), "base64");
			const path = join(work, `${certificateType}.cer`);
			writeFileSync(path, der);
			const pem = join(work, `${certificateType}.pem`);
			await $`openssl x509 -inform der -in ${path} -out ${pem}`.quiet();
			pems.push(pem);
			console.log(
				`✓ ${certificateType}: ${c.attributes.name} (serial ${c.attributes.serialNumber})`,
			);
		}

		// One .p12 with the key and the certificate. The legacy algorithms are
		// the ones macOS's `security import` reads.
		const chain = join(work, "chain.pem");
		writeFileSync(chain, pems.map((p) => readFileSync(p, "utf8")).join(""));
		const password = Buffer.from(crypto.getRandomValues(new Uint8Array(24))).toString("base64url");
		const p12 = join(work, "signing.p12");
		// OpenSSL 3 and later need `-legacy` for them; macOS's LibreSSL uses them already.
		const libre = (await $`openssl version`.text()).startsWith("LibreSSL");
		const legacy = libre ? [] : ["-legacy"];
		await $`openssl pkcs12 -export ${legacy} -inkey ${key} -in ${chain} -out ${p12} -passout ${`pass:${password}`}`.quiet();

		await $`gh secret set ${`${prefix}_P12`} < ${new Response(readFileSync(p12).toString("base64"))}`;
		await $`gh secret set ${`${prefix}_P12_PASSWORD`} < ${new Response(password)}`;
		console.log(`✓ stored ${prefix}_P12 and ${prefix}_P12_PASSWORD`);
	} finally {
		rmSync(work, { recursive: true, force: true });
	}
}

switch (positionals[0]) {
	case "app-id":
		await appId(need("--bundle-id", opts["bundle-id"]));
		break;
	case "wait":
		await wait();
		break;
	case "next-build":
		await nextBuild(need("--app-id", opts["app-id"]));
		break;
	case "profile":
		await profile();
		break;
	case "bootstrap":
		await bootstrap();
		break;
	default:
		console.error("usage: bun release/asc.ts app-id|next-build|profile|wait|bootstrap …");
		process.exit(2);
}

// What the app gives the harness (`setHost`): its events, SQLite, API keys by placeholder, and the host calls the iOS
// app answers in Swift (ChatStore's `hostCall`), answered here. Apple-only calls (EventKit, MusicKit, HealthKit,
// WeatherKit, AlarmKit, Photos, Apple Intelligence) have no tools on this host: `open` leaves those tools out.

import { Notifications } from "nsh";
import { Database } from "pi-native";
import { type HostConfig, Ssh, type SshJobResult } from "pi-ssh";
import type { NshHost } from "../../engine/api";
import type { SurfaceHost } from "../../../js/src/surfaces/index";
import { secretName, type SecretStore } from "./secrets";
import type { Settings, SshHost } from "./settings";
import type { SkillLibrary } from "./skills";

export type HostDeps = {
  emit(event: Record<string, unknown>): void;
  online(): boolean;
  settings(): Settings;
  secrets: SecretStore;
  skills: SkillLibrary;
  /** Starts every SSH job name, so two installs never share one. */
  installId: string;
  /** An MCP server's sign-in was saved or forgotten (a refresh that failed for good forgets it). */
  mcpSignInChanged(id: string): void;
  /** Cards in the chat (`ui.*` calls): the TS port of the iOS app's SurfaceHost. */
  surfaces?: SurfaceHost;
  /** `set_value` changed the values cards bind to. */
  surfaceValuesChanged?(): void;
  /** Overrides for tests: the SSH module and notifications. */
  ssh?: Pick<typeof Ssh, "exec" | "job">;
  notify?(options: { id: string; title: string; body: string }): Promise<boolean>;
};

/** An error for the model to read, as the iOS app's handlers throw them. */
export class HostCallError extends Error {
  override name = "HostCallError";
}

function hostOf(url: string | undefined): string[] {
  if (url === undefined) return [];
  try {
    return [new URL(url).hostname];
  } catch {
    return [];
  }
}

/** The SSH module's config for a host: its address, pinned key and login from secure storage. */
export function sshConfig(host: SshHost, secrets: SecretStore): HostConfig {
  const config: HostConfig = {
    id: host.id,
    name: host.name,
    address: host.address,
    shell: host.shell,
    trustedHostKey: host.hostKey ?? null,
    password: null,
    privateKey: null,
    passphrase: null,
  };
  if (host.auth === "key") {
    config.privateKey = secrets.get(secretName.sshKey(host.id));
    config.passphrase = secrets.get(secretName.sshPassphrase(host.id));
  } else {
    config.password = secrets.get(secretName.sshPassword(host.id));
  }
  return config;
}

export function hasSshSecret(host: SshHost, secrets: SecretStore): boolean {
  return secrets.get(host.auth === "key" ? secretName.sshKey(host.id) : secretName.sshPassword(host.id)) !== null;
}

type Args = Record<string, unknown>;
const str = (args: Args, key: string) => (typeof args[key] === "string" ? (args[key] as string) : "");
const num = (args: Args, key: string) => (typeof args[key] === "number" ? (args[key] as number) : null);

export function createHost(deps: HostDeps): NshHost {
  const ssh = deps.ssh ?? Ssh;
  const notify = deps.notify ?? ((options) => Notifications.show(options));

  const sshHost = (id: string): HostConfig => {
    const all = deps.settings().sshHosts;
    const host = all.find((h) => h.id === id);
    if (host === undefined) {
      const known = all.filter((h) => h.enabled).map((h) => h.id);
      throw new HostCallError(`No SSH host ${id}. The user's hosts: ${known.length === 0 ? "none" : known.join(", ")}.`);
    }
    if (!host.enabled) throw new HostCallError(`${host.name} is turned off in Settings › SSH Hosts.`);
    if (!hasSshSecret(host, deps.secrets)) {
      throw new HostCallError(`${host.name} has no saved ${host.auth === "password" ? "password" : "key"}. Add it in Settings › SSH Hosts.`);
    }
    return sshConfig(host, deps.secrets);
  };

  const calls: Record<string, (args: Args) => Promise<unknown> | unknown> = {
    "skills.read": (args) => deps.skills.read(str(args, "name")),
    "skills.file": (args) => deps.skills.file(str(args, "name"), str(args, "path")),
    "ssh.exec": (args): Promise<SshJobResult> => {
      const command = str(args, "command");
      if (command.trim() === "") throw new HostCallError("The command is empty.");
      return ssh.exec(sshHost(str(args, "host")), command, num(args, "timeoutSeconds"), `${deps.installId}-${str(args, "idempotencyKey")}`);
    },
    "ssh.job": (args): Promise<SshJobResult> => ssh.job(sshHost(str(args, "host")), str(args, "job"), num(args, "waitSeconds")),
    "mcp.oauthLoad": (args) => {
      const saved = deps.secrets.get(secretName.mcpOAuth(str(args, "id")));
      return saved === null ? null : JSON.parse(saved);
    },
    "mcp.oauthSave": (args) => {
      const id = str(args, "id");
      if (args.state === null || args.state === undefined) deps.secrets.delete(secretName.mcpOAuth(id));
      else deps.secrets.set(secretName.mcpOAuth(id), JSON.stringify(args.state));
      deps.mcpSignInChanged(id);
      return null;
    },
    "notify.post": async (args) => {
      await notify({ id: str(args, "id"), title: str(args, "title"), body: str(args, "body") }).catch(() => false);
      return null;
    },
    // Titles come from the first line here: no on-device model to write one.
    "intelligence.title": () => null,
  };
  calls["notify.schedule"] = calls["notify.post"]!;

  return {
    emit: deps.emit,
    networkOnline: deps.online,
    readResource: () => null,
    async hostCall(name, args) {
      if (deps.surfaces?.handlers.has(name)) {
        const result = await deps.surfaces.handle(name, args);
        if (name === "ui.values") deps.surfaceValuesChanged?.();
        return result;
      }
      const call = calls[name];
      if (call === undefined) throw new HostCallError(`${name} isn't available on this device.`);
      return call((args ?? {}) as Args);
    },
    keys: {
      apiKey: (service) => deps.secrets.get(secretName.apiKey(service)) ?? undefined,
      hosts(service) {
        const settings = deps.settings();
        if (service === "custom") return hostOf(settings.customProvider?.baseUrl);
        if (service.startsWith("mcp-")) return hostOf(settings.mcpServers.find((s) => `mcp-${s.id}` === service)?.url);
        return [];
      },
    },
    openSqlite: (path) => new Database(path) as unknown as ReturnType<NshHost["openSqlite"]>,
  };
}

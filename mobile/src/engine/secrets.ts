// What the user keeps secret: API keys, SSH logins, MCP sign-ins. Stored by pi-native's `Secrets` (the Keychain on
// Apple platforms, a private file elsewhere); the harness never sees them, only placeholders the fetch swaps for the key
// on its own hosts (js/src/host/keys.ts).

import { Secrets } from "pi-native";

/** Secure storage by name. Tests pass a map, so they never touch the Keychain. */
export interface SecretStore {
  get(name: string): string | null;
  set(name: string, value: string): void;
  delete(name: string): void;
}

export const systemSecrets: SecretStore = {
  get: (name) => Secrets.get(name),
  set: (name, value) => Secrets.set(name, value),
  delete: (name) => Secrets.delete(name),
};

export function memorySecrets(initial: Record<string, string> = {}): SecretStore {
  const values = new Map(Object.entries(initial));
  return {
    get: (name) => values.get(name) ?? null,
    set: (name, value) => void (value === "" ? values.delete(name) : values.set(name, value)),
    delete: (name) => void values.delete(name),
  };
}

/** Names in secure storage. MCP and SSH IDs are the app's own (letters, digits, `-`). */
export const secretName = {
  apiKey: (service: string) => `key.${service}`,
  sshPassword: (id: string) => `ssh.${id}.password`,
  sshKey: (id: string) => `ssh.${id}.key`,
  sshPassphrase: (id: string) => `ssh.${id}.passphrase`,
  mcpOAuth: (id: string) => `mcp-oauth.${id}`,
};

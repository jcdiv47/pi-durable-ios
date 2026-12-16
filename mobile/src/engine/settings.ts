// The user's settings, kept as one JSON value in the app's key-value storage. Secrets are not here (secrets.ts).

import { Storage } from "nsh";
import type { CustomProvider, McpServerConfig, ModelRef, SearchProviderId, ThinkingLevel, ToolPolicy } from "../../engine/api";

/** Key-value storage. Tests pass a map. */
export interface KeyValue {
  getItem(key: string): Promise<string | null>;
  setItem(key: string, value: string): Promise<void>;
  removeItem(key: string): Promise<void>;
}

export const systemStorage: KeyValue = Storage;

export function memoryStorage(initial: Record<string, string> = {}): KeyValue {
  const values = new Map(Object.entries(initial));
  return {
    getItem: async (key) => values.get(key) ?? null,
    setItem: async (key, value) => void values.set(key, value),
    removeItem: async (key) => void values.delete(key),
  };
}

export type Shell = "login" | "bash" | "zsh" | "fish" | "sh";

/** One of the user's machines. Its password or key is in secure storage. */
export type SshHost = {
  id: string;
  name: string;
  /** `user@host` or `user@host:port`. */
  address: string;
  shell: Shell;
  enabled: boolean;
  auth: "key" | "password";
  /** The host key the user confirmed (an OpenSSH public key line); none means no connection is made. */
  hostKey?: string;
  /** The public key of the app's own key for this host, for `authorized_keys`. */
  publicKey?: string;
  runWithoutAsking?: boolean;
};

export type Settings = {
  defaultModel: ModelRef;
  defaultThinking: ThinkingLevel;
  searchProvider: SearchProviderId;
  policies: Record<string, ToolPolicy>;
  customProvider: CustomProvider | null;
  mcpServers: McpServerConfig[];
  sshHosts: SshHost[];
  instructions: string;
};

/** Works with no key: the offline model answers until the user adds one. */
export const offlineModel: ModelRef = { provider: "scripted", modelId: "assistant" };

export const defaultSettings: Settings = {
  defaultModel: offlineModel,
  defaultThinking: "medium",
  searchProvider: "off",
  policies: {},
  customProvider: null,
  mcpServers: [],
  sshHosts: [],
  instructions: "",
};

const KEY = "settings.v1";
const INSTALL_KEY = "install-id";

export async function loadSettings(storage: KeyValue): Promise<Settings> {
  const text = await storage.getItem(KEY);
  if (text === null) return { ...defaultSettings };
  try {
    return { ...defaultSettings, ...(JSON.parse(text) as Partial<Settings>) };
  } catch {
    return { ...defaultSettings };
  }
}

export function saveSettings(storage: KeyValue, settings: Settings): Promise<void> {
  return storage.setItem(KEY, JSON.stringify(settings));
}

/** This install's ID: SSH job names start with it, so two phones never share a job. */
export async function installId(storage: KeyValue): Promise<string> {
  const saved = await storage.getItem(INSTALL_KEY);
  if (saved !== null) return saved;
  const id = crypto.randomUUID().replace(/-/g, "").slice(0, 12);
  await storage.setItem(INSTALL_KEY, id);
  return id;
}

/** The model providers the user can add a key for, and the keyed services behind tools. */
export const providers = [
  { id: "anthropic", name: "Anthropic" },
  { id: "openai", name: "OpenAI" },
  { id: "openrouter", name: "OpenRouter" },
  { id: "deepseek", name: "DeepSeek" },
] as const;

export const services = [{ id: "brave", name: "Brave Search" }] as const;

export const searchProviders: { id: SearchProviderId; name: string; needs?: string }[] = [
  { id: "off", name: "Off" },
  { id: "brave", name: "Brave Search", needs: "brave" },
  { id: "deepseek", name: "DeepSeek", needs: "deepseek" },
];

export const thinkingLevels: ThinkingLevel[] = ["off", "minimal", "low", "medium", "high", "xhigh", "max"];

export function modelKey(model: ModelRef): string {
  return `${model.provider}/${model.modelId}`;
}

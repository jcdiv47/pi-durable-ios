// The app's state: what the harness reports (conversations, frames, approvals, models, MCP, schedules) and the user's
// settings, as signals only this file writes, with every action the screens take. The iOS app's ChatStore.swift is the
// model; this one opens the harness on NSH (`pi-engine.js`, built by `js/build.ts --nsh`).

import { type Accessor, batch, computed, effect, lifecycle, network, openUrl, signal, untracked, UrlScheme } from "nsh";
import { Ssh } from "pi-ssh";
import type {
  ApprovalRequest,
  ConversationMeta,
  CustomProvider,
  DisplayFrame,
  DisplayItem,
  DisplayLive,
  DisplayQueued,
  EngineEvent,
  McpServerConfig,
  McpStatus,
  ModelInfo,
  ModelRef,
  PiRuntimeApi,
  ScheduleEntry,
  SearchHit,
  SearchProviderId,
  SpendTotals,
  SshHostConfig,
  ThinkingLevel,
  ToolInfo,
  ToolPolicy,
} from "../../engine/api";
import { PiRuntime, setHost } from "../../engine/pi-engine.js";
import { createSurfaceHost, type SurfaceHost } from "../../../js/src/surfaces/index";
import { type Files, systemFiles } from "./files";
import { createHost, hasSshSecret, type HostDeps } from "./host";
import { secretName, type SecretStore, systemSecrets } from "./secrets";
import {
  defaultSettings,
  installId,
  type KeyValue,
  loadSettings,
  providers,
  saveSettings,
  services,
  type Settings,
  type SshHost,
  systemStorage,
} from "./settings";
import { composeSkill, type Skill, type SkillFields, SkillLibrary } from "./skills";

export type Phase = { kind: "starting" } | { kind: "ready" } | { kind: "failed"; error: string };

const idleLive: DisplayLive = { busy: false, tools: [], compacting: false };

/** A transcript row: a message, or the answer being written. Tool results show inside their call's row. */
export type Row =
  | { key: string; kind: "user"; item: Extract<DisplayItem, { kind: "user" }> }
  | { key: string; kind: "assistant"; item: Extract<DisplayItem, { kind: "assistant" }> }
  | { key: string; kind: "notice"; text: string }
  | { key: string; kind: "live" };

const liveRow: Row = { key: "live", kind: "live" };

function rowOf(item: DisplayItem): Row | null {
  switch (item.kind) {
    case "user":
      return { key: `m${item.id}`, kind: "user", item };
    case "assistant":
      return { key: `m${item.id}`, kind: "assistant", item };
    case "notice":
    case "voice":
      return { key: `m${item.id}`, kind: "notice", text: item.text };
    default:
      // Tool results show inside their call's card.
      return null;
  }
}

/** One conversation as its frames left it. Created on first use, kept for the store's life. */
export class ConversationState {
  readonly #items = signal<DisplayItem[]>([]);
  readonly #live = signal<DisplayLive>(idleLive);
  readonly #queue = signal<DisplayQueued[]>([]);
  readonly #model = signal<ModelRef | undefined>(undefined);
  readonly #thinking = signal<ThinkingLevel>("medium");
  readonly #usage = signal<DisplayFrame["usage"]>({ input: 0, output: 0, cost: 0 });
  readonly #loaded = signal(false);
  readonly #results = signal<ReadonlyMap<string, Extract<DisplayItem, { kind: "toolResult" }>>>(new Map());

  constructor(readonly id: number) {}

  readonly items: Accessor<DisplayItem[]> = () => this.#items();
  readonly live: Accessor<DisplayLive> = () => this.#live();
  readonly queue: Accessor<DisplayQueued[]> = () => this.#queue();
  readonly model: Accessor<ModelRef | undefined> = () => this.#model();
  readonly thinking: Accessor<ThinkingLevel> = () => this.#thinking();
  readonly usage: Accessor<DisplayFrame["usage"]> = () => this.#usage();
  readonly loaded: Accessor<boolean> = () => this.#loaded();
  /** A tool call's result, by call ID. */
  readonly result = (callId: string) => this.#results().get(callId);

  readonly #busy = computed(() => this.#live().busy);
  /** Row objects by item, so a row stays the same object while its item does and cells aren't rebuilt per frame. */
  readonly #rowCache = new WeakMap<DisplayItem, Row | null>();

  /** The transcript's rows, with the live answer last while one is being written. */
  readonly rows: Accessor<Row[]> = computed(() => {
    const rows: Row[] = [];
    for (const item of this.#items()) {
      let row = this.#rowCache.get(item);
      if (row === undefined) {
        row = rowOf(item);
        this.#rowCache.set(item, row);
      }
      if (row !== null) rows.push(row);
    }
    if (this.#busy()) rows.push(liveRow);
    return rows;
  });

  apply(frame: DisplayFrame): void {
    batch(() => {
      const items = frame.reset ? frame.items : [...untracked(this.#items), ...frame.items];
      const results = new Map(frame.reset ? [] : untracked(this.#results));
      for (const item of frame.items) if (item.kind === "toolResult") results.set(item.callId, item);
      if (frame.reset || frame.items.length > 0) {
        this.#items.set(items);
        this.#results.set(results);
      }
      this.#live.set(frame.live);
      this.#queue.set(frame.queue);
      this.#model.set(frame.model);
      this.#thinking.set(frame.thinkingLevel);
      this.#usage.set(frame.usage);
      this.#loaded.set(true);
    });
  }
}

/** A conversation the list shows: one something was sent in. */
export const started = (meta: ConversationMeta) => meta.forkOf !== undefined || meta.updatedAt !== meta.createdAt;

export type StoreOptions = {
  /** Where the database, model lists and skills live: the app's data directory. */
  dataDir: string;
  secrets?: SecretStore;
  storage?: KeyValue;
  files?: Files;
  engine?: { PiRuntime: PiRuntimeApi; setHost: typeof setHost };
  ssh?: HostDeps["ssh"];
  notify?: HostDeps["notify"];
};

const OAUTH_SCHEME = "dev.jcdiv47.pidurable";

export class Store {
  readonly #engine: PiRuntimeApi;
  readonly #setHost: typeof setHost;
  readonly #secrets: SecretStore;
  readonly #storage: KeyValue;
  readonly #files: Files;
  readonly #skillLibrary: SkillLibrary;
  readonly #options: StoreOptions;

  readonly #phase = signal<Phase>({ kind: "starting" });
  readonly #conversations = signal<ConversationMeta[]>([]);
  readonly #archived = signal<ConversationMeta[]>([]);
  readonly #approvals = signal<ApprovalRequest[]>([]);
  readonly #models = signal<ModelInfo[]>([]);
  readonly #tools = signal<ToolInfo[]>([]);
  readonly #mcp = signal<McpStatus[]>([]);
  readonly #mcpSignedIn = signal<ReadonlySet<string>>(new Set());
  readonly #schedules = signal<ScheduleEntry[]>([]);
  readonly #skills = signal<Skill[]>([]);
  readonly #settings = signal<Settings>({ ...defaultSettings });
  readonly #keyed = signal<ReadonlySet<string>>(new Set());
  readonly #sshReady = signal<ReadonlySet<string>>(new Set());
  readonly #networkWaiting = signal(0);
  readonly #reports = signal<{ at: number; error: string }[]>([]);
  readonly #surfaceValues = signal<Record<string, unknown>>({});
  readonly #surfaces: SurfaceHost;
  readonly #states = new Map<number, ConversationState>();
  readonly #watched = new Set<number>();
  #opening: Promise<void> | undefined;
  /** The MCP server whose sign-in page is open, waiting for its redirect. */
  #signingIn: string | undefined;

  constructor(options: StoreOptions) {
    this.#options = options;
    this.#engine = options.engine?.PiRuntime ?? PiRuntime;
    this.#setHost = options.engine?.setHost ?? setHost;
    this.#secrets = options.secrets ?? systemSecrets;
    this.#storage = options.storage ?? systemStorage;
    this.#files = options.files ?? systemFiles;
    this.#skillLibrary = new SkillLibrary(`${options.dataDir}/skills`, this.#files);
    const storage = this.#storage;
    this.#surfaces = createSurfaceHost({
      widgets: false,
      storage: {
        load: (key) => storage.getItem(`ui/${key}`),
        save: (key, value) => storage.setItem(`ui/${key}`, value),
        remove: (key) => storage.removeItem(`ui/${key}`),
      },
    });
  }

  // MARK: What the screens read

  readonly phase: Accessor<Phase> = () => this.#phase();
  /** Every conversation, newest first; `started` ones are listed. */
  readonly conversations: Accessor<ConversationMeta[]> = () => this.#conversations();
  readonly archived: Accessor<ConversationMeta[]> = () => this.#archived();
  readonly approvals: Accessor<ApprovalRequest[]> = () => this.#approvals();
  readonly models: Accessor<ModelInfo[]> = () => this.#models();
  readonly tools: Accessor<ToolInfo[]> = () => this.#tools();
  readonly mcpStatuses: Accessor<McpStatus[]> = () => this.#mcp();
  readonly schedules: Accessor<ScheduleEntry[]> = () => this.#schedules();
  readonly skills: Accessor<Skill[]> = () => this.#skills();
  readonly settings: Accessor<Settings> = () => this.#settings();
  readonly networkWaiting: Accessor<number> = () => this.#networkWaiting();
  readonly reports: Accessor<{ at: number; error: string }[]> = () => this.#reports();
  /** The `$doc` values cards bind to (`set_value`). */
  readonly surfaceValues: Accessor<Record<string, unknown>> = () => this.#surfaceValues();
  /** Whether a key is saved for a provider, service or MCP server (`mcp-<id>`). */
  readonly hasKey = (service: string) => this.#keyed().has(service);
  readonly mcpSignedIn = (id: string) => this.#mcpSignedIn().has(id);
  /** Whether a host has its login saved. */
  readonly sshHasSecret = (id: string) => this.#sshReady().has(id);

  meta(id: number): ConversationMeta | undefined {
    return this.#conversations().find((c) => c.id === id) ?? this.#archived().find((c) => c.id === id);
  }

  conversation(id: number): ConversationState {
    let state = this.#states.get(id);
    if (state === undefined) {
      state = new ConversationState(id);
      this.#states.set(id, state);
    }
    return state;
  }

  // MARK: Opening

  /** Opens the harness once; later callers wait for the same open. */
  open(): Promise<void> {
    this.#opening ??= this.#open();
    return this.#opening;
  }

  async #open(): Promise<void> {
    try {
      const { dataDir } = this.#options;
      await this.#files.mkdir(dataDir);
      const settings = await loadSettings(this.#storage);
      const skills = await this.#skillLibrary.list();
      batch(() => {
        this.#settings.set(settings);
        this.#skills.set(skills);
      });
      this.#refreshSecrets();
      this.#setHost(
        createHost({
          emit: (event) => this.#handle(event as EngineEvent),
          online: () => untracked(network).online,
          settings: () => untracked(this.#settings),
          secrets: this.#secrets,
          skills: this.#skillLibrary,
          installId: await installId(this.#storage),
          mcpSignInChanged: () => this.#refreshSecrets(),
          surfaces: this.#surfaces,
          surfaceValuesChanged: () => void this.#refreshSurfaceValues(),
          ssh: this.#options.ssh,
          notify: this.#options.notify,
        }),
      );
      const catalogs = `${dataDir}/model-catalogs.json`;
      await this.#engine.open({
        dbPath: `${dataDir}/session.sqlite`,
        provider: settings.defaultModel.provider,
        modelId: settings.defaultModel.modelId,
        keyedProviders: [...untracked(this.#keyed)],
        customProvider: settings.customProvider ?? undefined,
        searchProvider: settings.searchProvider,
        policies: settings.policies,
        mcpServers: JSON.stringify(settings.mcpServers),
        sshHosts: this.#sshInfos(),
        instructions: settings.instructions,
        skills: skills.map(({ name, description, modelInvocable, userInvocable, files }) => ({ name, description, modelInvocable, userInvocable, files })),
        modelCatalogs: (await this.#files.exists(catalogs)) ? await this.#files.readText(catalogs) : undefined,
        // No Apple frameworks, no WebAssembly for Code Mode, and cards in the chat but no widgets.
        tools: { apple: false, codeMode: false, surfaces: "cards" },
      });
      const [conversations, archived, approvals] = await Promise.all([
        this.#engine.conversations(),
        this.#engine.archivedConversations(),
        this.#engine.approvals(),
      ]);
      batch(() => {
        this.#conversations.set(conversations);
        this.#archived.set(archived);
        this.#approvals.set(approvals);
      });
      await Promise.all([this.refreshModels(), this.refreshTools(), this.refreshSchedules(), this.#refreshSurfaceValues()]);
      this.#phase.set({ kind: "ready" });
      this.#listen();
    } catch (error) {
      this.#phase.set({ kind: "failed", error: error instanceof Error ? error.message : String(error) });
    }
  }

  /** Runs that slept while the app was away resume when it comes back; OAuth redirects finish a sign-in. */
  #listen(): void {
    let wasActive = untracked(lifecycle) === "active";
    effect(() => {
      const active = lifecycle() === "active";
      if (active && !wasActive) void this.#engine.resume().catch((e) => this.#report("resume", e));
      wasActive = active;
    });
    UrlScheme.on("open", ({ url }) => void this.#finishSignIn(url));
  }

  close(): Promise<void> {
    return this.#engine.close();
  }

  #handle(event: EngineEvent): void {
    switch (event.type) {
      case "frame":
        this.conversation(event.frame.conversationId).apply(event.frame);
        break;
      case "conversations":
        batch(() => {
          this.#conversations.set(event.items);
          this.#archived.set(event.archived);
        });
        break;
      case "approvals":
        this.#approvals.set(event.pending);
        break;
      case "mcp":
        this.#mcpChanged(event.statuses);
        break;
      case "modelCatalogs":
        void this.#files
          .write(`${this.#options.dataDir}/model-catalogs.json`, event.json)
          .catch((e) => this.#report("save model lists", e))
          .then(() => this.refreshModels());
        break;
      case "network":
        this.#networkWaiting.set(event.waiting);
        break;
      case "report":
        this.#report("harness", event.error);
        void this.refreshSchedules();
        break;
      default:
        break;
    }
  }

  async #refreshSurfaceValues(): Promise<void> {
    this.#surfaceValues.set(await this.#surfaces.values());
  }

  #report(what: string, error: unknown): void {
    const text = `${what}: ${error instanceof Error ? error.message : String(error)}`;
    console.warn(text);
    this.#reports.update((list) => [{ at: Date.now(), error: text }, ...list].slice(0, 50));
  }

  // MARK: Conversations

  /** Starts sending a conversation's frames; the first one resets its transcript. */
  watch(id: number): void {
    if (this.#watched.has(id)) return;
    this.#watched.add(id);
    void this.#engine.watchConversation(id).catch((e) => this.#report("watch", e));
  }

  unwatch(id: number): void {
    // A busy conversation stays watched, so its progress keeps coming.
    if (!this.#watched.has(id) || this.conversation(id).live().busy) return;
    this.#watched.delete(id);
    void this.#engine.unwatchConversation(id).catch((e) => this.#report("unwatch", e));
  }

  /** A conversation to write in: the newest one nothing was sent in yet, or a new one with the default model. */
  async newConversation(): Promise<ConversationMeta> {
    const unused = this.#conversations().find((c) => !started(c));
    if (unused !== undefined) return unused;
    const { defaultModel, defaultThinking } = this.#settings();
    return this.#engine.createConversation(defaultModel.provider, defaultModel.modelId, defaultThinking);
  }

  async send(id: number, text: string): Promise<void> {
    this.watch(id);
    await this.#engine.send(id, text, crypto.randomUUID());
  }

  abort(id: number): Promise<void> {
    return this.#engine.abort(id);
  }

  /** Sends a queued message now, between tool calls, instead of after the answer. */
  steer(id: number, submissionId: number): Promise<void> {
    return this.#engine.steer(id, submissionId);
  }

  /** Takes a queued message back to the composer. */
  takeBack(id: number, submissionId: number) {
    return this.#engine.takeBack(id, submissionId);
  }

  setConversationModel(id: number, model: ModelRef, thinking: ThinkingLevel): Promise<void> {
    return this.#engine.setConversationModel(id, model.provider, model.modelId, thinking);
  }

  rename(id: number, title: string): Promise<void> {
    return this.#engine.rename(id, title.trim());
  }

  fork(id: number, entryId: number): Promise<ConversationMeta> {
    return this.#engine.fork(id, entryId);
  }

  archive(id: number): Promise<void> {
    return this.#engine.archiveConversation(id);
  }

  unarchive(id: number): Promise<void> {
    return this.#engine.unarchiveConversation(id);
  }

  delete(id: number): Promise<void> {
    this.#states.delete(id);
    this.#watched.delete(id);
    return this.#engine.deleteConversation(id);
  }

  exportMarkdown(id: number) {
    return this.#engine.exportMarkdown(id);
  }

  search(query: string): Promise<SearchHit[]> {
    return this.#engine.searchConversations(query, { limit: 50, perConversation: 3 });
  }

  spending(from: number, to: number): Promise<SpendTotals> {
    return this.#engine.spending(from, to);
  }

  answerApproval(id: number, decision: "allow" | "deny"): Promise<boolean> {
    return this.#engine.answerApproval(id, decision);
  }

  // MARK: Models and providers

  async refreshModels(): Promise<void> {
    this.#models.set(await this.#engine.models());
  }

  async refreshTools(): Promise<void> {
    this.#tools.set(await this.#engine.tools());
  }

  async refreshSchedules(): Promise<void> {
    this.#schedules.set(await this.#engine.schedules().catch(() => untracked(this.#schedules)));
  }

  /** Fetches every keyed provider's model list; returns the providers that failed, with why. */
  async refreshModelCatalogs(): Promise<Record<string, string>> {
    const failed = await this.#engine.refreshModelCatalogs();
    await this.refreshModels();
    return failed;
  }

  async cancelSchedule(taskId: number): Promise<void> {
    await this.#engine.cancelSchedule(taskId);
    await this.refreshSchedules();
  }

  /** Saves (or with "" removes) the key for a provider, service or MCP server, and tells the harness who has one. */
  async setKey(service: string, value: string): Promise<void> {
    const key = value.trim();
    if (key === "") this.#secrets.delete(secretName.apiKey(service));
    else this.#secrets.set(secretName.apiKey(service), key);
    this.#refreshSecrets();
    await this.#pushProviders();
    if (key !== "" && (providers.some((p) => p.id === service) || service === "custom")) {
      await this.refreshModelCatalogs().catch((e) => this.#report("model lists", e));
    }
  }

  async setCustomProvider(custom: CustomProvider | null): Promise<void> {
    await this.#update((s) => ({ ...s, customProvider: custom }));
    await this.#pushProviders();
  }

  async #pushProviders(): Promise<void> {
    const custom = this.#settings().customProvider ?? undefined;
    await this.#engine.configureProviders([...this.#keyed()], custom);
    await this.refreshModels();
  }

  async setDefaultModel(model: ModelRef, thinking?: ThinkingLevel): Promise<void> {
    await this.#update((s) => ({ ...s, defaultModel: model, defaultThinking: thinking ?? s.defaultThinking }));
  }

  async setSearchProvider(provider: SearchProviderId): Promise<void> {
    await this.#update((s) => ({ ...s, searchProvider: provider }));
    await this.#engine.setSearchProvider(provider);
    await this.refreshTools();
  }

  async setPolicy(tool: string, policy: ToolPolicy): Promise<void> {
    const policies = { ...this.#settings().policies, [tool]: policy };
    await this.#update((s) => ({ ...s, policies }));
    await this.#engine.setPolicies(policies);
    await this.refreshTools();
  }

  async setInstructions(text: string): Promise<void> {
    await this.#update((s) => ({ ...s, instructions: text }));
    await this.#engine.setInstructions(text);
  }

  async #update(change: (settings: Settings) => Settings): Promise<void> {
    const next = change(untracked(this.#settings));
    this.#settings.set(next);
    await saveSettings(this.#storage, next);
  }

  /** Who has a key or a login, from secure storage. */
  #refreshSecrets(): void {
    const settings = untracked(this.#settings);
    const ids = [
      ...providers.map((p) => p.id),
      "custom",
      ...services.map((s) => s.id),
      ...settings.mcpServers.map((s) => `mcp-${s.id}`),
    ];
    batch(() => {
      this.#keyed.set(new Set(ids.filter((id) => this.#secrets.get(secretName.apiKey(id)) !== null)));
      this.#mcpSignedIn.set(new Set(settings.mcpServers.filter((s) => this.#secrets.get(secretName.mcpOAuth(s.id)) !== null).map((s) => s.id)));
      this.#sshReady.set(new Set(settings.sshHosts.filter((h) => hasSshSecret(h, this.#secrets)).map((h) => h.id)));
    });
  }

  // MARK: MCP servers

  /** Adds or replaces a server. `token`: a new token for its auth header; undefined keeps the saved one. */
  async saveMcpServer(server: McpServerConfig, token?: string): Promise<void> {
    const previous = this.#settings().mcpServers.find((s) => s.id === server.id);
    const kept = previous !== undefined && previous.url === server.url ? { tools: previous.tools, instructions: previous.instructions, serverName: previous.serverName } : {};
    const next = { ...kept, ...server };
    await this.#update((s) => ({
      ...s,
      mcpServers: previous === undefined ? [...s.mcpServers, next] : s.mcpServers.map((x) => (x.id === server.id ? next : x)),
    }));
    if (token !== undefined) {
      if (token.trim() === "") this.#secrets.delete(secretName.apiKey(`mcp-${server.id}`));
      else this.#secrets.set(secretName.apiKey(`mcp-${server.id}`), token.trim());
    }
    if (previous !== undefined && previous.url !== server.url) this.#secrets.delete(secretName.mcpOAuth(server.id));
    this.#refreshSecrets();
    await this.#pushMcp();
    await this.#pushProviders();
    await this.refreshMcp([server.id]);
  }

  async removeMcpServer(id: string): Promise<void> {
    this.#secrets.delete(secretName.apiKey(`mcp-${id}`));
    this.#secrets.delete(secretName.mcpOAuth(id));
    await this.#update((s) => ({ ...s, mcpServers: s.mcpServers.filter((x) => x.id !== id) }));
    this.#refreshSecrets();
    await this.#pushMcp();
    await this.#pushProviders();
  }

  async #pushMcp(): Promise<void> {
    await this.#engine.setMcpServers(JSON.stringify(this.#settings().mcpServers));
    await this.refreshTools();
  }

  async refreshMcp(ids?: string[]): Promise<void> {
    if (!this.#settings().mcpServers.some((s) => s.enabled)) return;
    this.#mcpChanged(await this.#engine.refreshMcp(ids));
  }

  /** Keeps each server's last tool list, so its tools are known before it answers again. */
  #mcpChanged(statuses: McpStatus[]): void {
    this.#mcp.update((current) => {
      const byId = new Map(current.map((s) => [s.id, s]));
      for (const status of statuses) byId.set(status.id, status);
      return [...byId.values()];
    });
    const servers = untracked(this.#settings).mcpServers;
    let changed = false;
    const next = servers.map((server) => {
      const status = statuses.find((s) => s.id === server.id);
      if (status?.state !== "ok" || status.tools === undefined) return server;
      changed = true;
      return { ...server, tools: status.tools, instructions: status.instructions, serverName: status.serverName };
    });
    if (changed) void this.#update((s) => ({ ...s, mcpServers: next })).then(() => this.refreshTools());
  }

  /** Opens the server's sign-in page; its redirect comes back through the app's URL scheme. */
  async beginMcpSignIn(id: string): Promise<void> {
    const { url } = await this.#engine.mcpBeginSignIn(id);
    this.#signingIn = id;
    await openUrl(url);
  }

  async #finishSignIn(url: string): Promise<void> {
    const id = this.#signingIn;
    if (id === undefined || !url.startsWith(`${OAUTH_SCHEME}:`)) return;
    this.#signingIn = undefined;
    try {
      const status = await this.#engine.mcpFinishSignIn(id, url);
      if (status !== null) this.#mcpChanged([status]);
    } catch (error) {
      this.#report("MCP sign-in", error);
    }
    this.#refreshSecrets();
  }

  async signOutMcp(id: string): Promise<void> {
    const status = await this.#engine.mcpSignOut(id);
    if (status !== null) this.#mcpChanged([status]);
    this.#refreshSecrets();
  }

  // MARK: SSH hosts

  #sshInfos(): SshHostConfig[] {
    const ready = untracked(this.#sshReady);
    return untracked(this.#settings).sshHosts.map((h) => ({
      id: h.id,
      name: h.name,
      address: h.address,
      shell: h.shell,
      enabled: h.enabled,
      ready: h.hostKey !== undefined && ready.has(h.id),
      runWithoutAsking: h.runWithoutAsking,
    }));
  }

  /**
   * Adds or replaces a host. `secret`: a new password or private key (and passphrase); undefined keeps the saved
   * one. A host whose address changed loses its pinned key: it may be another machine.
   */
  async saveSshHost(host: SshHost, secret?: { password?: string; privateKey?: string; passphrase?: string }): Promise<void> {
    const previous = this.#settings().sshHosts.find((h) => h.id === host.id);
    const next = previous !== undefined && previous.address !== host.address ? { ...host, hostKey: undefined } : host;
    if (secret !== undefined) {
      const write = (name: string, value: string | undefined) => (value ? this.#secrets.set(name, value) : this.#secrets.delete(name));
      write(secretName.sshPassword(host.id), host.auth === "password" ? secret.password : undefined);
      write(secretName.sshKey(host.id), host.auth === "key" ? secret.privateKey : undefined);
      write(secretName.sshPassphrase(host.id), host.auth === "key" ? secret.passphrase : undefined);
    }
    await this.#update((s) => ({
      ...s,
      sshHosts: previous === undefined ? [...s.sshHosts, next] : s.sshHosts.map((h) => (h.id === host.id ? next : h)),
    }));
    Ssh.disconnect(host.id);
    this.#refreshSecrets();
    await this.#engine.setSshHosts(this.#sshInfos());
    await this.refreshTools();
  }

  async removeSshHost(id: string): Promise<void> {
    for (const name of [secretName.sshPassword(id), secretName.sshKey(id), secretName.sshPassphrase(id)]) this.#secrets.delete(name);
    await this.#update((s) => ({ ...s, sshHosts: s.sshHosts.filter((h) => h.id !== id) }));
    Ssh.disconnect(id);
    this.#refreshSecrets();
    await this.#engine.setSshHosts(this.#sshInfos());
    await this.refreshTools();
  }

  /** The saved login for a host, for "Test connection" before saving. */
  sshSecret(id: string): { password?: string; privateKey?: string; passphrase?: string } {
    const get = (name: string) => this.#secrets.get(name) ?? undefined;
    return { password: get(secretName.sshPassword(id)), privateKey: get(secretName.sshKey(id)), passphrase: get(secretName.sshPassphrase(id)) };
  }

  // MARK: Skills

  async #reloadSkills(): Promise<void> {
    const skills = await this.#skillLibrary.list();
    this.#skills.set(skills);
    await this.#engine.setSkills(skills.map(({ name, description, modelInvocable, userInvocable, files }) => ({ name, description, modelInvocable, userInvocable, files })));
    await this.refreshTools();
  }

  skillSource(name: string): Promise<string> {
    return this.#skillLibrary.source(name);
  }

  /** Saves a skill from the editor's fields; `original` is the skill being edited. */
  async saveSkill(fields: SkillFields, original?: string): Promise<Skill> {
    const previous = original === undefined ? undefined : await this.#skillLibrary.source(original);
    const skill = await this.#skillLibrary.save(composeSkill(fields, previous), original);
    await this.#reloadSkills();
    return skill;
  }

  /** Installs a SKILL.md the user picked. */
  async importSkill(source: string): Promise<Skill> {
    const skill = await this.#skillLibrary.save(source);
    await this.#reloadSkills();
    return skill;
  }

  async removeSkill(name: string): Promise<void> {
    await this.#skillLibrary.remove(name);
    await this.#reloadSkills();
  }
}

// What the NSH app sees of the harness bundle (pi-engine.js, built from ../js/src/runtime-nsh.ts): plain JSON-shaped
// types, as the iOS app's ChatModels.swift decodes them. `js/src/nsh-api-check.ts` checks at compile time that the
// real `PiRuntime` and `setHost` satisfy these, so the two cannot drift apart.
//
// No imports: this file type-checks both under NSH's settings (the app) and the harness's (../js).

export type ThinkingLevel = "off" | "minimal" | "low" | "medium" | "high" | "xhigh" | "max";

export type ModelRef = { provider: string; modelId: string };

export type ConversationMeta = {
  id: number;
  title: string;
  createdAt: number;
  updatedAt: number;
  forkOf?: { conversationId: number; entryId: number };
  archivedAt?: number;
};

export type DisplayToolCall = { id: string; name: string; arguments: string };

export type DisplayAttachment =
  | { kind: "image"; name?: string; file?: string }
  | { kind: "text"; name?: string; preview: string; length: number }
  | { kind: "link"; url: string; title?: string };

export type DisplaySurface = { conversationId: number; id: string; version: number; spec: unknown };

export type DisplayItem =
  | {
      id: number;
      kind: "user";
      text: string;
      timestamp?: number;
      origin?: string;
      attachments?: DisplayAttachment[];
      skill?: string;
    }
  | {
      id: number;
      kind: "assistant";
      text: string;
      thinking: string;
      toolCalls: DisplayToolCall[];
      model?: string;
      stopReason?: string;
      error?: string;
      timestamp?: number;
      noReply?: boolean;
    }
  | {
      id: number;
      kind: "toolResult";
      callId: string;
      toolName: string;
      text: string;
      isError: boolean;
      timestamp?: number;
      surface?: DisplaySurface;
      data?: unknown;
    }
  | { id: number; kind: "notice"; text: string }
  | { id: number; kind: "voice"; text: string; timestamp?: number };

export type DisplayLive = {
  busy: boolean;
  generation?: { text: string; thinking: string; toolCalls: DisplayToolCall[]; attempt: number; retry?: { at: number; error: string } };
  tools: { callId: string; name: string; status: string; output?: string }[];
  compacting: boolean;
  compactionError?: string;
};

export type DisplayQueued = { id: number; text: string; mode: "steer" | "followUp" };

export type DisplayFrame = {
  conversationId: number;
  reset: boolean;
  items: DisplayItem[];
  live: DisplayLive;
  queue: DisplayQueued[];
  model?: ModelRef;
  thinkingLevel: ThinkingLevel;
  usage: { input: number; output: number; cost: number; context?: number };
};

export type ToolPolicy = "auto" | "ask" | "deny";

export type ApprovalRequest = {
  readonly id: number;
  readonly conversationId: number;
  readonly callId: string;
  readonly tool: string;
  readonly arguments: { readonly [key: string]: unknown };
  readonly requestedAt: number;
};

export type ModelInfo = {
  provider: string;
  providerName: string;
  id: string;
  name: string;
  reasoning: boolean;
  thinkingLevels: ThinkingLevel[];
  contextWindow: number;
  images: boolean;
};

export type ToolInfo = { name: string; description: string; server?: string; policy: ToolPolicy };

export type CustomProvider = { readonly name: string; readonly baseUrl: string; readonly modelIds: readonly string[]; readonly contextWindow?: number };

export type SearchProviderId = "off" | "deepseek" | "brave" | "scripted";

export type McpToolDefinition = { name: string; title?: string; description?: string; inputSchema?: Record<string, unknown>; annotations?: unknown };

export type McpServerConfig = {
  readonly id: string;
  readonly name: string;
  readonly url: string;
  readonly authHeader?: string;
  readonly oauth?: boolean;
  readonly enabled: boolean;
  readonly needsVpn?: boolean;
  tools?: McpToolDefinition[];
  instructions?: string;
  serverName?: string;
};

export type McpStatus = {
  id: string;
  state: "ok" | "unreachable" | "unauthorized" | "error";
  error?: string;
  checkedAt: number;
  tools?: McpToolDefinition[];
  instructions?: string;
  serverName?: string;
};

export type SshHostConfig = {
  readonly id: string;
  readonly name: string;
  readonly address: string;
  readonly shell: string;
  readonly enabled: boolean;
  readonly ready: boolean;
  readonly needsVpn?: boolean;
  readonly runWithoutAsking?: boolean;
};

export type SkillInfo = { name: string; description: string; modelInvocable: boolean; userInvocable: boolean; files: string[] };

export type InputAttachment =
  | { kind: "image"; data: string; mimeType: string; name?: string; file?: string }
  | { kind: "text"; text: string; name?: string }
  | { kind: "link"; url: string; title?: string };

export type SearchHit = {
  conversationId: number;
  title: string;
  messageId: number;
  role: "user" | "pi";
  timestamp?: number;
  before: string;
  matched: string;
  after: string;
};

export type SpendTotals = {
  input: number;
  output: number;
  cost: number;
  conversations: number;
  models: { model: string; input: number; output: number; cost: number }[];
};

export type ScheduleEntry = {
  taskId: number;
  conversationId: number;
  name: string;
  prompt: string;
  everyMs?: number;
  nextAt?: number;
  runs: number;
  lastRunAt?: number;
  lastAnswer?: string;
  notify: boolean;
};

export type Wake = { active: boolean; at?: number };

export type OpenOptions = {
  readonly dbPath: string;
  readonly provider: string;
  readonly modelId: string;
  readonly keyedProviders?: readonly string[];
  readonly customProvider?: CustomProvider;
  readonly searchProvider?: SearchProviderId;
  readonly policies?: Record<string, ToolPolicy>;
  readonly mcpServers?: string;
  readonly sshHosts?: readonly SshHostConfig[];
  readonly instructions?: string;
  readonly skills?: readonly SkillInfo[];
  readonly modelCatalogs?: string;
  readonly tools?: { readonly apple?: boolean; readonly codeMode?: boolean; readonly surfaces?: boolean | "cards" };
};

/** The events the harness emits (`emit`), by `type`. */
export type EngineEvent =
  | { type: "frame"; frame: DisplayFrame }
  | { type: "conversations"; items: ConversationMeta[]; archived: ConversationMeta[] }
  | { type: "approvals"; pending: ApprovalRequest[] }
  | { type: "mcp"; statuses: McpStatus[] }
  | { type: "modelCatalogs"; json: string }
  | { type: "network"; waiting: number }
  | { type: "wake"; wake: Wake }
  | { type: "report"; info: unknown; error: string }
  | { type: "opened"; storageMs: number; harnessMs: number; rootMs: number };

/** The harness's API, as `PiRuntime` in the bundle. */
export interface PiRuntimeApi {
  open(options: OpenOptions): Promise<{ openMs: number; rootId: number; wake: Wake }>;
  close(): Promise<void>;
  conversations(): Promise<ConversationMeta[]>;
  archivedConversations(): Promise<ConversationMeta[]>;
  createConversation(provider: string, modelId: string, thinkingLevel?: ThinkingLevel): Promise<ConversationMeta>;
  setConversationModel(id: number, provider: string, modelId: string, thinkingLevel: ThinkingLevel): Promise<void>;
  watchConversation(id: number): Promise<void>;
  unwatchConversation(id: number): Promise<void>;
  searchConversations(query: string, options?: { limit?: number; perConversation?: number }): Promise<SearchHit[]>;
  spending(from: number, to: number): Promise<SpendTotals>;
  send(id: number, text: string, requestId: string, attachments?: InputAttachment[], skill?: string): Promise<{ submissionId: number }>;
  abort(id: number): Promise<void>;
  withdraw(id: number, submissionId: number): Promise<boolean>;
  steer(id: number, submissionId: number): Promise<void>;
  takeBack(id: number, submissionId: number): Promise<{ text: string; attachments: unknown[]; skill?: string } | null>;
  fork(id: number, entryId: number): Promise<ConversationMeta>;
  rename(id: number, title: string): Promise<void>;
  archiveConversation(id: number): Promise<void>;
  unarchiveConversation(id: number): Promise<void>;
  deleteConversation(id: number): Promise<void>;
  exportMarkdown(id: number): Promise<{ title: string; fileName: string; markdown: string }>;
  approvals(): Promise<ApprovalRequest[]>;
  answerApproval(id: number, decision: "allow" | "deny"): Promise<boolean>;
  setPolicies(policies: Record<string, ToolPolicy>): Promise<void>;
  tools(): Promise<ToolInfo[]>;
  configureProviders(keyedProviders: string[], custom?: CustomProvider): Promise<void>;
  setSearchProvider(provider: SearchProviderId): Promise<void>;
  models(): Promise<ModelInfo[]>;
  refreshModelCatalogs(): Promise<Record<string, string>>;
  setMcpServers(json: string): Promise<void>;
  refreshMcp(ids?: string[]): Promise<McpStatus[]>;
  mcpStatuses(): Promise<McpStatus[]>;
  mcpBeginSignIn(id: string): Promise<{ url: string; callbackScheme: string }>;
  mcpFinishSignIn(id: string, callbackUrl: string): Promise<McpStatus | null>;
  mcpSignOut(id: string): Promise<McpStatus | null>;
  setSshHosts(hosts: SshHostConfig[]): Promise<void>;
  setInstructions(text: string): Promise<void>;
  setSkills(list: SkillInfo[]): Promise<void>;
  schedules(): Promise<ScheduleEntry[]>;
  cancelSchedule(taskId: number): Promise<void>;
  resume(): Promise<Wake>;
}

/** A synchronous SQLite connection; the bundle adds chord's promise and transaction contract on top. */
export interface SqliteConnection {
  exec(sql: string): void;
  run(sql: string, params: (null | number | string)[]): number;
  all(sql: string, params: (null | number | string)[]): Record<string, unknown>[];
  close(): void;
}

/** What the app gives the harness (`setHost`). */
export interface NshHost {
  emit(event: Record<string, unknown>): void;
  networkOnline(): boolean;
  readResource(name: string): Uint8Array | null;
  hostCall(name: string, args: unknown): Promise<unknown>;
  keys: { apiKey(service: string): string | undefined; hosts(service: string): readonly string[] };
  openSqlite(path: string): SqliteConnection;
}

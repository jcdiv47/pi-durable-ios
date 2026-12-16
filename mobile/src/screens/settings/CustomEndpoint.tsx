// Settings › Custom endpoint: an OpenAI-compatible API (a local server, a gateway) with its model IDs and key.

import { signal } from "nsh";
import { useApp } from "../../app/context";
import { Button, ButtonRow, confirm, Field, Page } from "../../ui";

export function CustomEndpoint() {
  const { store, nav } = useApp();
  const saved = store.settings().customProvider;
  const name = signal(saved?.name ?? "");
  const baseUrl = signal(saved?.baseUrl ?? "");
  const models = signal(saved?.modelIds.join(", ") ?? "");
  const context = signal(saved?.contextWindow === undefined ? "" : String(saved.contextWindow));
  const key = signal("");
  const error = signal<string | null>(null);
  const saving = signal(false);

  const urlError = () => {
    const text = baseUrl().trim();
    if (text === "") return null;
    try {
      const url = new URL(text);
      return url.protocol === "https:" || url.protocol === "http:" ? null : "Start it with https:// or http://.";
    } catch {
      return "This isn't a URL. It looks like https://example.com/v1.";
    }
  };
  const modelIds = () =>
    models()
      .split(/[,\n]/)
      .map((m) => m.trim())
      .filter((m) => m !== "");
  const ready = () => baseUrl().trim() !== "" && urlError() === null && modelIds().length > 0;

  const save = async () => {
    saving.set(true);
    error.set(null);
    try {
      const window = Number.parseInt(context(), 10);
      await store.setCustomProvider({
        name: name().trim() || "Custom",
        baseUrl: baseUrl().trim().replace(/\/+$/, ""),
        modelIds: modelIds(),
        contextWindow: Number.isFinite(window) && window > 0 ? window : undefined,
      });
      if (key().trim() !== "") await store.setKey("custom", key());
      nav.pop();
    } catch (e) {
      error.set(e instanceof Error ? e.message : String(e));
    } finally {
      saving.set(false);
    }
  };

  const remove = async () => {
    if (!(await confirm({ title: "Remove the custom endpoint?", description: "Conversations that use its models stop answering.", action: "Remove", destructive: true }))) return;
    await store.setKey("custom", "");
    await store.setCustomProvider(null);
    nav.pop();
  };

  return (
    <Page title="Custom endpoint" nav={nav} scroll testID="custom-endpoint">
      <Field label="Name" value={name()} onChange={name.set} placeholder="My server" testID="custom-name" />
      <Field
        label="Base URL"
        value={baseUrl()}
        onChange={baseUrl.set}
        kind="url"
        placeholder="https://example.com/v1"
        help="The address before /chat/completions."
        error={urlError()}
        testID="custom-url"
      />
      <Field label="Model IDs" value={models()} onChange={models.set} placeholder="llama-3.3-70b, qwen3" help="Separated by commas." testID="custom-models" />
      <Field label="Context window" value={context()} onChange={context.set} kind="number" placeholder="128000" help="In tokens. Leave it empty if you don't know." testID="custom-context" />
      <Field
        label="API key"
        value={key()}
        onChange={key.set}
        kind="secret"
        placeholder={store.hasKey("custom") ? "Saved. Paste a new one to replace it." : "Leave empty if it needs none"}
        error={error()}
        testID="custom-key"
      />
      <ButtonRow>
        <If when={saved !== null}>
          <Button label="Remove" variant="danger" onPress={() => void remove()} testID="remove-custom" />
        </If>
        <Button label="Save" icon="check" disabled={!ready()} loading={saving()} onPress={() => void save()} testID="save-custom" />
      </ButtonRow>
    </Page>
  );
}

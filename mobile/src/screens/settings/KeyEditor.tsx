// One provider's or service's API key: paste it, save it to secure storage, or remove it. The saved key is never
// shown again; the field starts empty.

import { signal } from "nsh";
import { useApp } from "../../app/context";
import { Button, ButtonRow, confirm, Field, Page, StatusLine } from "../../ui";
import { serviceName } from "./Providers";

const where: Record<string, string> = {
  anthropic: "console.anthropic.com › API keys",
  openai: "platform.openai.com › API keys",
  openrouter: "openrouter.ai › Keys",
  deepseek: "platform.deepseek.com › API keys",
  brave: "api-dashboard.search.brave.com › API keys",
  custom: "your endpoint's settings",
};

export function KeyEditor(props: { service: string }) {
  const { store, nav } = useApp();
  const name = serviceName(props.service);
  const key = signal("");
  const saving = signal(false);
  const error = signal<string | null>(null);

  const save = async () => {
    saving.set(true);
    error.set(null);
    try {
      await store.setKey(props.service, key());
      nav.pop();
    } catch (e) {
      error.set(e instanceof Error ? e.message : String(e));
    } finally {
      saving.set(false);
    }
  };

  const remove = async () => {
    if (!(await confirm({ title: `Remove the ${name} key?`, description: "Pi stops using this provider until you add a key again.", action: "Remove", destructive: true }))) return;
    await store.setKey(props.service, "");
    nav.pop();
  };

  return (
    <Page title={name} nav={nav} scroll testID="key-editor">
      <If when={store.hasKey(props.service)}>
        <StatusLine icon="circle-check" tone="success" text="A key is saved. Paste a new one to replace it." />
      </If>
      <Field
        label="API key"
        value={key()}
        onChange={key.set}
        kind="secret"
        placeholder="Paste the key"
        help={`Find it at ${where[props.service] ?? "the provider's site"}. It stays in this device's secure storage and goes only to the provider's own servers.`}
        error={error()}
        returnKeyType="done"
        onSubmit={() => void save()}
        testID="api-key"
      />
      <ButtonRow>
        <If when={store.hasKey(props.service)}>
          <Button label="Remove key" variant="danger" onPress={() => void remove()} testID="remove-key" />
        </If>
        <Button label="Save key" icon="check" disabled={key().trim() === ""} loading={saving()} onPress={() => void save()} testID="save-key" />
      </ButtonRow>
    </Page>
  );
}

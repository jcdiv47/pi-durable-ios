// Adds or edits an SSH host: its address, the host key the user confirms before any login, and the login (a key
// Pi makes or one the user pastes, or a password). Secrets go to secure storage.

import { Clipboard, signal, Text, View } from "nsh";
import { Ssh } from "pi-ssh";
import { useApp } from "../../app/context";
import { sshConfig } from "../../engine/host";
import { memorySecrets } from "../../engine/secrets";
import { secretName } from "../../engine/secrets";
import type { Shell, SshHost } from "../../engine/settings";
import { Button, ButtonRow, Card, confirm, Field, Page, Section, Select, StatusLine, SwitchRow } from "../../ui";

const shells: { value: Shell; label: string }[] = [
  { value: "login", label: "Login shell" },
  { value: "bash", label: "bash" },
  { value: "zsh", label: "zsh" },
  { value: "fish", label: "fish" },
  { value: "sh", label: "sh" },
];

/** An ID from the name: `Home server` → `home-server`, unique among `taken`. */
export function hostId(name: string, taken: Set<string>): string {
  const stem =
    name
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, "-")
      .replace(/^-+|-+$/g, "")
      .slice(0, 24) || "host";
  let id = stem;
  for (let n = 2; taken.has(id); n++) id = `${stem}-${n}`;
  return id;
}

const message = (e: unknown) => (e instanceof Error ? e.message : String(e));

export function SshHostEditor(props: { id?: string }) {
  const { store, nav } = useApp();
  const saved = props.id === undefined ? undefined : store.settings().sshHosts.find((h) => h.id === props.id);
  const secret = saved === undefined ? {} : store.sshSecret(saved.id);
  const name = signal(saved?.name ?? "");
  const address = signal(saved?.address ?? "");
  const shell = signal<Shell>(saved?.shell ?? "login");
  const auth = signal<"key" | "password">(saved?.auth ?? "key");
  const password = signal(secret.password ?? "");
  const privateKey = signal(secret.privateKey ?? "");
  const passphrase = signal(secret.passphrase ?? "");
  const publicKey = signal(saved?.publicKey ?? "");
  const hostKey = signal(saved?.hostKey);
  const probed = signal<{ hostKey: string; fingerprint: string; algorithm: string } | null>(null);
  const enabled = signal(saved?.enabled ?? true);
  const runWithoutAsking = signal(saved?.runWithoutAsking ?? false);
  const busy = signal<"probe" | "test" | "save" | null>(null);
  const status = signal<{ ok: boolean; text: string } | null>(null);

  const addressError = () => (address().trim() === "" || Ssh.parseAddress(address()) !== null ? null : "Type user@host, or user@host:port.");
  const draft = (): SshHost => ({
    id: saved?.id ?? hostId(name(), new Set(store.settings().sshHosts.map((h) => h.id))),
    name: name().trim(),
    address: address().trim(),
    shell: shell(),
    enabled: enabled(),
    auth: auth(),
    hostKey: hostKey(),
    publicKey: auth() === "key" && publicKey() !== "" ? publicKey() : undefined,
    runWithoutAsking: runWithoutAsking(),
  });
  const login = () =>
    auth() === "key" ? { privateKey: privateKey().trim(), passphrase: passphrase() || undefined } : { password: password() };
  const ready = () =>
    name().trim() !== "" && address().trim() !== "" && addressError() === null && (auth() === "key" ? privateKey().trim() !== "" : password() !== "");

  const probe = async () => {
    busy.set("probe");
    status.set(null);
    try {
      probed.set(await Ssh.probe(address().trim()));
    } catch (e) {
      status.set({ ok: false, text: message(e) });
    } finally {
      busy.set(null);
    }
  };

  const generate = () => {
    const pair = Ssh.generateKey(`pi@${name().trim().replace(/\s+/g, "-") || "phone"}`);
    privateKey.set(pair.privateKey);
    passphrase.set("");
    publicKey.set(pair.publicKey);
  };

  const test = async () => {
    busy.set("test");
    status.set(null);
    try {
      // The draft's login, without saving it: a throwaway store holds it for the config.
      const host = draft();
      const secrets = memorySecrets();
      const l = login();
      if ("password" in l) secrets.set(secretName.sshPassword(host.id), l.password ?? "");
      else {
        secrets.set(secretName.sshKey(host.id), l.privateKey);
        if (l.passphrase) secrets.set(secretName.sshPassphrase(host.id), l.passphrase);
      }
      const about = await Ssh.test(sshConfig(host, secrets));
      status.set({ ok: true, text: `Connected to ${about.hostname ?? host.address}${about.system ? ` (${about.system})` : ""}.` });
    } catch (e) {
      status.set({ ok: false, text: message(e) });
    } finally {
      busy.set(null);
    }
  };

  const save = async () => {
    busy.set("save");
    status.set(null);
    try {
      if (auth() === "key") {
        const line = Ssh.checkKey(privateKey().trim(), passphrase() || null);
        if (publicKey() === "") publicKey.set(line);
      }
      await store.saveSshHost(draft(), login());
      nav.pop();
    } catch (e) {
      status.set({ ok: false, text: message(e) });
    } finally {
      busy.set(null);
    }
  };

  const remove = async () => {
    if (!(await confirm({ title: `Remove ${saved!.name}?`, description: "Its saved login is deleted. Jobs already running on it keep running.", action: "Remove", destructive: true }))) return;
    await store.removeSshHost(saved!.id);
    nav.pop();
  };

  return (
    <Page title={saved?.name ?? "New host"} nav={nav} scroll testID="ssh-editor">
      <Field label="Name" value={name()} onChange={name.set} placeholder="Home server" testID="ssh-name" />
      <Field
        label="Address"
        value={address()}
        onChange={(value) => {
          address.set(value);
          if (value.trim() !== saved?.address) hostKey.set(undefined);
          probed.set(null);
        }}
        kind="url"
        placeholder="me@192.168.1.10"
        error={addressError()}
        testID="ssh-address"
      />
      <Select label="Shell" value={shell()} options={shells} onChange={(value) => shell.set(value as Shell)} testID="ssh-shell" />

      <Section title="Host key" footer="Pi connects only to the machine whose key you confirm here, so no login goes elsewhere.">
        <View class="gap-3 p-4">
          <If
            when={hostKey()}
            else={
              <If
                when={probed()}
                else={
                  <Button
                    label="Get host key"
                    icon="shield-check"
                    variant="secondary"
                    disabled={address().trim() === "" || addressError() !== null}
                    loading={busy() === "probe"}
                    onPress={() => void probe()}
                    testID="ssh-probe"
                  />
                }
              >
                {(key) => (
                  <View class="gap-2">
                    <Text class="text-sm text-muted-foreground">{`${key().algorithm} key fingerprint. Check it matches the machine's (ssh-keygen -lf /etc/ssh/ssh_host_*_key.pub).`}</Text>
                    <Text class="select-text font-mono text-sm text-foreground">
                      {key().fingerprint}
                    </Text>
                    <Button label="Trust this key" icon="check" onPress={() => hostKey.set(key().hostKey)} testID="ssh-trust" />
                  </View>
                )}
              </If>
            }
          >
            {(key) => (
              <View class="gap-2">
                <StatusLine icon="shield-check" tone="success" text="Trusted" />
                <Text class="select-text font-mono text-xs text-muted-foreground">
                  {Ssh.fingerprint(key()) ?? key()}
                </Text>
                <Button label="Forget key" variant="ghost" size="sm" onPress={() => hostKey.set(undefined)} testID="ssh-forget-key" />
              </View>
            )}
          </If>
        </View>
      </Section>

      <Select
        label="Log in with"
        value={auth()}
        options={[
          { value: "key", label: "A key" },
          { value: "password", label: "A password" },
        ]}
        onChange={(value) => auth.set(value as "key" | "password")}
        testID="ssh-auth"
      />
      <If
        when={auth() === "key"}
        else={<Field label="Password" value={password()} onChange={password.set} kind="secret" testID="ssh-password" />}
      >
        <If when={publicKey()}>
          {(line) => (
            <Card>
              <View class="gap-2">
                <Text class="text-sm text-foreground">Add this line to ~/.ssh/authorized_keys on the machine:</Text>
                <Text class="select-text font-mono text-xs text-muted-foreground line-clamp-3">
                  {line()}
                </Text>
                <Button label="Copy public key" icon="copy" variant="secondary" size="sm" onPress={() => void Clipboard.writeText(line())} testID="ssh-copy-public" />
              </View>
            </Card>
          )}
        </If>
        <ButtonRow end={false}>
          <Button label={privateKey() === "" ? "Make a key" : "Make a new key"} icon="key-round" variant="secondary" onPress={generate} testID="ssh-generate" />
        </ButtonRow>
        <Field
          label="Private key"
          value={privateKey()}
          onChange={(value) => {
            privateKey.set(value);
            publicKey.set("");
          }}
          multiline
          rows={4}
          monospace
          kind="secret"
          placeholder="-----BEGIN OPENSSH PRIVATE KEY-----"
          help="Or paste one of yours: Ed25519 or ECDSA, in OpenSSH format."
          testID="ssh-private-key"
        />
        <Field label="Passphrase" value={passphrase()} onChange={passphrase.set} kind="secret" placeholder="If the key has one" testID="ssh-passphrase" />
      </If>

      <Section>
        <SwitchRow title="On" detail="Off keeps it here but Pi can't use it." checked={enabled()} onChange={enabled.set} testID="ssh-enabled" />
        <SwitchRow
          title="Run commands without asking"
          detail="Pi still asks after it reads something from outside, such as a web page."
          checked={runWithoutAsking()}
          onChange={runWithoutAsking.set}
          testID="ssh-auto"
        />
      </Section>

      <If when={status()}>{(s) => <StatusLine icon={s().ok ? "circle-check" : "circle-alert"} tone={s().ok ? "success" : "destructive"} text={s().text} />}</If>
      <ButtonRow>
        <If when={saved}>
          <Button label="Remove" variant="danger" onPress={() => void remove()} testID="remove-ssh" />
        </If>
        <Button
          label="Test connection"
          variant="secondary"
          disabled={!ready() || hostKey() === undefined}
          loading={busy() === "test"}
          onPress={() => void test()}
          testID="ssh-test"
        />
        <Button label={saved ? "Save" : "Add host"} icon="check" disabled={!ready()} loading={busy() === "save"} onPress={() => void save()} testID="save-ssh" />
      </ButtonRow>
    </Page>
  );
}

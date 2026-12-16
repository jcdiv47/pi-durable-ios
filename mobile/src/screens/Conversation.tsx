// One conversation: its transcript, the composer, the approvals it waits on, and its model. Motion: DESIGN.md ›
// Conversation.

import { cleanup, Clipboard, computed, type ListRef, signal, untracked, View } from "nsh";
import { useApp } from "../app/context";
import { Composer } from "./conversation/Composer";
import { ApprovalSheet, ModelSheet } from "./conversation/Sheets";
import { Transcript } from "./conversation/Transcript";
import { confirm, Menu, MenuItem, MenuSeparator, MenuTrigger, Page, prompt } from "../ui";

export function Conversation(props: { id: number }) {
  const { store, nav } = useApp();
  const id = props.id;
  const state = store.conversation(id);
  store.watch(id);
  cleanup(() => store.unwatch(id));

  const opened = Date.now();
  // What was there when the page opened stays put; what comes after rises in.
  const seen = untracked(() => state.items().reduce((max, item) => Math.max(max, item.id), 0));
  const draft = signal("");
  const choosing = signal(false);
  const expanded = signal<ReadonlySet<string>>(new Set());
  const meta = computed(() => store.meta(id));
  const approval = computed(() => store.approvals().find((a) => a.conversationId === id));
  const modelName = () => {
    const ref = state.model();
    if (ref === undefined) return "Default";
    return store.models().find((m) => m.provider === ref.provider && m.id === ref.modelId)?.name ?? ref.modelId;
  };

  let list: ListRef | undefined;
  const send = async () => {
    const text = draft().trim();
    if (text === "") return;
    draft.set("");
    // What the user sends shows at once, wherever they had scrolled.
    list?.scrollToEnd({ animated: true });
    try {
      await store.send(id, text);
    } catch (error) {
      draft.set(text);
      throw error;
    }
  };

  const edit = async (submissionId: number) => {
    const taken = await store.takeBack(id, submissionId);
    if (taken !== null) draft.set(draft() === "" ? taken.text : `${taken.text}\n${draft()}`);
  };

  const rename = async () => {
    const title = await prompt({ title: "Rename conversation", action: "Rename", value: meta()?.title });
    if (title !== null && title.trim() !== "") await store.rename(id, title);
  };

  const remove = async () => {
    const sure = await confirm({
      title: `Delete “${meta()?.title ?? "this conversation"}”?`,
      description: "Its messages are deleted from this device. This can't be undone.",
      action: "Delete",
      destructive: true,
    });
    if (!sure) return;
    nav.pop();
    await store.delete(id);
  };

  const fork = async (entryId: number) => {
    const copy = await store.fork(id, entryId);
    nav.replace({ page: "conversation", id: copy.id });
  };

  const exportText = async () => {
    const { markdown } = await store.exportMarkdown(id);
    await Clipboard.writeText(markdown);
  };

  return (
    <Page
      title={meta()?.title ?? "Conversation"}
      nav={nav}
      testID="conversation"
      actions={
        <Menu label="Conversation actions" trigger={<MenuTrigger label="Conversation actions" />} testID="conversation-actions">
          <MenuItem label="Rename" icon="pencil" onSelect={() => void rename()} />
          <MenuItem label="Copy as Markdown" icon="copy" onSelect={() => void exportText()} />
          <MenuItem label="Archive" icon="archive" onSelect={() => void store.archive(id).then(() => nav.pop())} />
          <MenuSeparator />
          <MenuItem label="Delete" icon="trash-2" destructive onSelect={() => void remove()} />
        </Menu>
      }
    >
      <View class="flex-1">
        <Transcript
          ref={(ref) => (list = ref)}
          state={state}
          surfaceValues={store.surfaceValues}
          seen={seen}
          opened={opened}
          onFork={(entryId) => void fork(entryId)}
          expanded={(callId) => expanded().has(callId)}
          onToggle={(callId) =>
            expanded.update((open) => {
              const next = new Set(open);
              if (!next.delete(callId)) next.add(callId);
              return next;
            })
          }
        />
        <Composer
          draft={draft()}
          onDraft={draft.set}
          busy={state.live().busy}
          queue={state.queue()}
          onSend={() => void send()}
          onStop={() => void store.abort(id)}
          onSteer={(submissionId) => void store.steer(id, submissionId)}
          onEdit={(submissionId) => void edit(submissionId)}
          model={modelName()}
          onModel={() => choosing.set(true)}
        />
      </View>
      <ApprovalSheet request={approval()} onAnswer={(requestId, decision) => void store.answerApproval(requestId, decision)} />
      <ModelSheet
        open={choosing()}
        onOpenChange={choosing.set}
        models={store.models()}
        current={state.model()}
        thinking={state.thinking()}
        onChoose={(model, thinking) => {
          void store.setConversationModel(id, model, thinking);
          void store.setDefaultModel(model, thinking);
        }}
        onAddKey={() => {
          choosing.set(false);
          nav.push({ page: "providers" });
        }}
      />
    </Page>
  );
}

// The first page: the conversations, newest first, a search over their messages, and the way to a new one and to
// Settings. Motion: DESIGN.md › Conversations.

import { computed, List, resource, signal, View } from "nsh";
import { useApp } from "../app/context";
import { ago } from "../app/format";
import { started } from "../engine/store";
import type { ConversationMeta, SearchHit } from "../../engine/api";
import {
  arrive,
  Button,
  confirm,
  Empty,
  IconButton,
  ListItem,
  Menu,
  MenuItem,
  MenuSeparator,
  MenuTrigger,
  Page,
  prompt,
  reveal,
  Spinner,
  StatusLine,
  TextInput,
} from "../ui";

export function Conversations() {
  const { store, nav } = useApp();
  const opened = Date.now();
  const query = signal("");
  const listed = computed(() => store.conversations().filter(started));
  // Searches as the user types, a beat after the last key.
  const hits = resource(
    () => query().trim() || false,
    async (text, info) => {
      await new Promise((resolve) => setTimeout(resolve, 200));
      if (info.signal.aborted) return [] as SearchHit[];
      return store.search(text);
    },
  );

  const newConversation = async () => {
    const meta = await store.newConversation();
    nav.push({ page: "conversation", id: meta.id });
  };

  const rename = async (meta: ConversationMeta) => {
    const title = await prompt({ title: "Rename conversation", action: "Rename", value: meta.title });
    if (title !== null && title.trim() !== "") await store.rename(meta.id, title);
  };

  const remove = async (meta: ConversationMeta) => {
    const sure = await confirm({
      title: `Delete “${meta.title}”?`,
      description: "Its messages are deleted from this device. This can't be undone.",
      action: "Delete",
      destructive: true,
    });
    if (sure) await store.delete(meta.id);
  };

  return (
    <Page
      title="Pi"
      nav={nav}
      testID="conversations"
      actions={
        <>
          <IconButton icon="settings" label="Settings" onPress={() => nav.push({ page: "settings" })} testID="open-settings" />
          <IconButton icon="plus" label="New conversation" onPress={() => void newConversation()} testID="new-conversation" />
        </>
      }
    >
      <View class="px-4 pb-2 pt-2">
        <TextInput value={query()} onChange={query.set} accessibilityLabel="Search conversations" placeholder="Search" kind="search" testID="search" />
      </View>
      <If when={store.networkWaiting() > 0}>
        <View class="px-4 pb-2" style={reveal().style}>
          <StatusLine icon="wifi-off" tone="warning" text="Offline. Answers continue when the network is back." />
        </View>
      </If>
      <If when={query().trim() === ""} else={<SearchResults hits={hits() ?? []} loading={hits.loading()} onOpen={(id) => nav.push({ page: "conversation", id })} />}>
        <List
          each={listed()}
          keyExtractor={(meta) => String(meta.id)}
          class="flex-1"
          testID="conversation-list"
          empty={
            <Empty
              logo
              title="Ask Pi anything"
              detail="Conversations you start show here."
              action={<Button label="New conversation" icon="plus" onPress={() => void newConversation()} />}
            />
          }
        >
          {(meta, index) => {
            const motion = arrive(index(), opened);
            const busy = () => store.conversation(meta().id).live().busy;
            return (
              <View style={motion.style}>
                <ListItem
                  title={meta().title}
                  meta={ago(meta().updatedAt)}
                  onPress={() => nav.push({ page: "conversation", id: meta().id })}
                  testID={`conversation-${meta().id}`}
                  leading={
                    <If when={busy()}>
                      <Spinner size="sm" tone="primary" label="Working" />
                    </If>
                  }
                  trailing={
                    <Menu label={`Actions for ${meta().title}`} trigger={<MenuTrigger label={`Actions for ${meta().title}`} />} testID={`conversation-menu-${meta().id}`}>
                      <MenuItem label="Rename" icon="pencil" onSelect={() => void rename(meta())} />
                      <MenuItem label="Archive" icon="archive" onSelect={() => void store.archive(meta().id)} />
                      <MenuSeparator />
                      <MenuItem label="Delete" icon="trash-2" destructive onSelect={() => void remove(meta())} />
                    </Menu>
                  }
                />
              </View>
            );
          }}
        </List>
      </If>
    </Page>
  );
}

/** Messages that matched, each with its conversation's title and the words around the match. */
function SearchResults(props: { hits: SearchHit[]; loading: boolean; onOpen: (id: number) => void }) {
  return (
    <List
      each={props.hits}
      keyExtractor={(hit) => `${hit.conversationId}-${hit.messageId}`}
      class="flex-1"
      testID="search-results"
      empty={
        <If when={!props.loading} else={<View class="items-center py-12"><Spinner label="Searching" /></View>}>
          <Empty icon="search" title="No matches" detail="Try other words." />
        </If>
      }
    >
      {(hit) => (
        <ListItem
          title={hit().title}
          subtitle={`${hit().role === "user" ? "You" : "Pi"}: ${hit().before}${hit().matched}${hit().after}`}
          meta={hit().timestamp === undefined ? undefined : ago(hit().timestamp!)}
          onPress={() => props.onOpen(hit().conversationId)}
        />
      )}
    </List>
  );
}

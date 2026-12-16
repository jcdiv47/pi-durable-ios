// A conversation's messages: the user's in bubbles, Pi's as Markdown with its thinking and tool calls, and the answer
// being written last. Rows are recycled cells: every row reads its item, and what is open (a tool card) is kept by
// call ID on the page, not in the cell. Motion: DESIGN.md › Conversation.

import { Clipboard, List, type ListRef, Text, View } from "nsh";
import type { DisplayItem, DisplayToolCall } from "../../../engine/api";
import type { ConversationState, Row } from "../../engine/store";
import { arrive, Badge, Card, Icon, IconButton, Markdown, reveal, Spinner } from "../../ui";
import { SurfaceCard } from "../../surfaces/Surface";
import { ToolCard } from "./ToolCard";

type Assistant = Extract<DisplayItem, { kind: "assistant" }>;

export function Transcript(props: {
  state: ConversationState;
  surfaceValues: () => Record<string, unknown>;
  /** Message IDs up to this were there when the page opened: they don't animate in. */
  seen: number;
  opened: number;
  onFork: (entryId: number) => void;
  expanded: (callId: string) => boolean;
  onToggle: (callId: string) => void;
  ref?: (list: ListRef) => void;
}) {
  return (
    <List
      ref={props.ref}
      each={props.state.rows()}
      keyExtractor={(row) => row.key}
      initialScrollAtEnd
      // At the end (or near it) it stays there as answers stream in; scrolled up, it stays where the reader is.
      maintainVisibleContentPosition={{ autoscrollToBottomThreshold: 120, animated: true }}
      class="flex-1"
      contentClass="gap-4 px-4 pt-4 pb-6"
      keyboardDismissMode="interactive"
      testID="transcript"
    >
      {(row) => <RowView row={row} {...props} />}
    </List>
  );
}

function RowView(props: {
  row: () => Row;
  state: ConversationState;
  surfaceValues: () => Record<string, unknown>;
  seen: number;
  opened: number;
  onFork: (entryId: number) => void;
  expanded: (callId: string) => boolean;
  onToggle: (callId: string) => void;
}) {
  const row = props.row;
  // History is in place when the page opens; what arrives after rises in.
  const fresh = () => {
    const r = row();
    return r.kind === "live" || ((r.kind === "user" || r.kind === "assistant") && r.item.id > props.seen);
  };
  const motion = fresh() ? arrive(0, 0, row().kind === "user" ? 16 : 8) : null;
  return (
    <View style={motion?.style}>
      {(() => {
        const r = row();
        switch (r.kind) {
          case "user":
            return <UserMessage text={r.item.text} />;
          case "assistant":
            return <AssistantMessage item={() => (row() as Extract<Row, { kind: "assistant" }>).item} {...props} />;
          case "notice":
            return (
              <Text class="self-center text-xs text-muted-foreground" role="text">
                {r.text}
              </Text>
            );
          case "live":
            return <LiveAnswer {...props} />;
        }
      })()}
    </View>
  );
}

function UserMessage(props: { text: string }) {
  return (
    <View class="max-w-[85%] self-end rounded-(--radius-bubble) bg-bubble px-4 py-2.5">
      <Text class="select-text text-base text-foreground">
        {props.text}
      </Text>
    </View>
  );
}

function Thinking(props: { text: string; live?: boolean }) {
  return (
    <View class="flex-row gap-2 border-l-2 border-border pl-3">
      <Icon name="brain" size="sm" tone="faint" />
      <Text class="flex-1 text-sm italic text-muted-foreground line-clamp-6">{props.text}</Text>
      <If when={props.live}>
        <Spinner size="sm" label="Thinking" />
      </If>
    </View>
  );
}

function ToolCalls(props: {
  calls: DisplayToolCall[];
  state: ConversationState;
  surfaceValues: () => Record<string, unknown>;
  expanded: (callId: string) => boolean;
  onToggle: (callId: string) => void;
}) {
  return (
    <View class="gap-2">
      <Each of={props.calls} key={(call) => call.id}>
        {(call) => (
          <View class="gap-2">
            <ToolCard
              call={call()}
              result={props.state.result(call().id)}
              live={props.state.live().tools.find((t) => t.callId === call().id)}
              open={props.expanded(call().id)}
              onToggle={() => props.onToggle(call().id)}
            />
            <If when={props.state.result(call().id)?.surface}>
              {(surface) => <SurfaceCard spec={surface().spec} values={props.surfaceValues()} testID={`surface-${surface().id}`} />}
            </If>
          </View>
        )}
      </Each>
    </View>
  );
}

function AssistantMessage(props: {
  item: () => Assistant;
  state: ConversationState;
  surfaceValues: () => Record<string, unknown>;
  onFork: (entryId: number) => void;
  expanded: (callId: string) => boolean;
  onToggle: (callId: string) => void;
}) {
  const item = props.item;
  const finished = () => item().stopReason !== "toolUse" && item().text.trim() !== "";
  return (
    <View class="gap-2.5">
      <If when={item().thinking.trim() !== ""}>
        <Thinking text={item().thinking} />
      </If>
      <If when={item().text.trim() !== "" && !item().noReply}>
        <Markdown text={item().text} testID={`answer-${item().id}`} />
      </If>
      <If when={item().toolCalls.length > 0}>
        <ToolCalls calls={item().toolCalls} state={props.state} surfaceValues={props.surfaceValues} expanded={props.expanded} onToggle={props.onToggle} />
      </If>
      <If when={item().error}>
        {(error) => (
          <View style={reveal().style}>
            <Card tone="danger">
              <View class="flex-row gap-2">
                <Icon name="circle-alert" tone="destructive" />
                <Text class="select-text flex-1 text-sm text-foreground">
                  {error()}
                </Text>
              </View>
            </Card>
          </View>
        )}
      </If>
      <If when={finished()}>
        <View class="-ml-2 flex-row items-center gap-1" style={reveal().style}>
          <IconButton icon="copy" label="Copy answer" size="sm" variant="ghost" onPress={() => void Clipboard.writeText(item().text)} />
          <IconButton icon="git-branch" label="Fork from here" size="sm" variant="ghost" onPress={() => props.onFork(item().id)} />
          <If when={item().model}>{(model) => <Badge label={model()} tone="neutral" />}</If>
        </View>
      </If>
    </View>
  );
}

/** The answer being written: its thinking, text with a caret, tool calls and their progress, a retry's wait. */
function LiveAnswer(props: { state: ConversationState; surfaceValues: () => Record<string, unknown>; expanded: (callId: string) => boolean; onToggle: (callId: string) => void }) {
  const live = props.state.live;
  const generation = () => live().generation;
  const empty = () => {
    const g = generation();
    return g === undefined || (g.text === "" && g.thinking === "" && g.toolCalls.length === 0);
  };
  return (
    <View class="gap-2.5" testID="live-answer">
      <If when={empty() && live().tools.length === 0}>
        <View class="flex-row items-center gap-2">
          <Spinner size="sm" label="Pi is working" />
          <Text class="text-sm text-muted-foreground">{live().compacting ? "Summarizing earlier messages…" : "Working…"}</Text>
        </View>
      </If>
      <If when={generation()}>
        {(g) => (
          <View class="gap-2.5">
            <If when={g().thinking !== "" && g().text === ""}>
              <Thinking text={g().thinking} live />
            </If>
            <If when={g().text !== ""}>
              <Markdown text={g().text} streaming />
            </If>
            <If when={g().toolCalls.length > 0}>
              <ToolCalls calls={g().toolCalls} state={props.state} surfaceValues={props.surfaceValues} expanded={props.expanded} onToggle={props.onToggle} />
            </If>
            <If when={g().retry}>
              {(retry) => (
                <Card tone="warning">
                  <Text class="text-sm text-foreground">
                    {`Trying again (attempt ${g().attempt + 1}): ${retry().error}`}
                  </Text>
                </Card>
              )}
            </If>
          </View>
        )}
      </If>
      <If when={live().compactionError}>
        {(error) => <Text class="text-sm text-destructive">{`Couldn't summarize: ${error()}`}</Text>}
      </If>
    </View>
  );
}

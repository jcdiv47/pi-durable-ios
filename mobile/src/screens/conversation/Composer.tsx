// What the user writes: a growing field and Send, which becomes Stop while Pi answers. Messages sent while Pi works
// wait above it, each with "Send now" (between tool calls) and "Edit" (back into the field).

import { type InputRef, keyboardFrame, platform, Text, View } from "nsh";
import type { DisplayQueued } from "../../../engine/api";
import { Button, IconButton, reveal, SendButton, TextInput } from "../../ui";

export function Composer(props: {
  draft: string;
  onDraft: (text: string) => void;
  busy: boolean;
  queue: DisplayQueued[];
  onSend: () => void;
  onStop: () => void;
  onSteer: (id: number) => void;
  onEdit: (id: number) => void;
  /** What Pi answers with, shown on the trigger of the model picker. */
  model: string;
  onModel: () => void;
}) {
  let input: InputRef | undefined;
  // iOS keeps the last word as pending autocorrect text: commit it first, or it comes back after the field clears.
  const send = () => {
    input?.commitComposition();
    props.onSend();
  };
  return (
    <View
      class="gap-2 border-t border-border bg-background px-3 pt-2 pb-[calc(env(safe-area-inset-bottom)+8px)]"
      // The keyboard covers the safe area: above it, the composer keeps only its own gap.
      style={keyboardFrame().height > 0 ? { paddingBottom: keyboardFrame().height + 8 } : undefined}
    >
      <Each of={props.queue} key={(q) => q.id}>
        {(queued) => (
          <View class="flex-row items-center gap-2 rounded-(--radius) bg-sunken px-3 py-1.5" style={reveal().style} testID={`queued-${queued().id}`}>
            <Text class="flex-1 truncate text-sm text-muted-foreground">{queued().text}</Text>
            <Button label="Send now" size="sm" variant="ghost" onPress={() => props.onSteer(queued().id)} />
            <IconButton icon="pencil" label="Edit" size="sm" variant="ghost" onPress={() => props.onEdit(queued().id)} />
          </View>
        )}
      </Each>
      <View class="flex-row items-end gap-2 rounded-(--radius-bubble) border border-border bg-card py-1.5 pl-1.5 pr-1.5">
        <IconButton icon="cpu" label={`Model: ${props.model}`} size="sm" variant="ghost" round onPress={props.onModel} testID="model-button" />
        <View class="flex-1">
          <TextInput
            value={props.draft}
            onChange={props.onDraft}
            accessibilityLabel="Message"
            placeholder="Ask Pi"
            multiline
            rows={6}
            bare
            returnKeyType={platform.desktop ? "send" : undefined}
            onSubmit={platform.desktop ? send : undefined}
            ref={(ref) => (input = ref)}
            testID="composer"
          />
        </View>
        {/* While Pi works, a typed message is queued (Send); with nothing typed, the button stops the answer. */}
        <SendButton busy={props.busy && props.draft.trim() === ""} disabled={props.draft.trim() === ""} onSend={send} onStop={props.onStop} testID="send" />
      </View>
    </View>
  );
}

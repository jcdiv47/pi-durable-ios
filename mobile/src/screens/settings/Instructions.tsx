// Settings › Instructions: what Pi should always know about the user and how to answer, sent with every
// conversation.

import { signal } from "nsh";
import { useApp } from "../../app/context";
import { Button, ButtonRow, Field, Page } from "../../ui";

export function Instructions() {
  const { store, nav } = useApp();
  const text = signal(store.settings().instructions);
  const saving = signal(false);
  const save = async () => {
    saving.set(true);
    try {
      await store.setInstructions(text().trim());
      nav.pop();
    } finally {
      saving.set(false);
    }
  };
  return (
    <Page title="Instructions" nav={nav} scroll testID="instructions-page">
      <Field
        label="Instructions for Pi"
        value={text()}
        onChange={text.set}
        multiline
        rows={10}
        placeholder="I'm a backend developer in Berlin. Answer briefly; use metric units."
        help="Pi reads these in every conversation."
        testID="instructions-text"
      />
      <ButtonRow>
        <Button label="Save" icon="check" loading={saving()} disabled={text().trim() === store.settings().instructions} onPress={() => void save()} testID="save-instructions" />
      </ButtonRow>
    </Page>
  );
}

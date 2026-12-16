// The system's alerts (UIAlertController, Android's AlertDialog) for a yes-or-no question and a one-line answer:
// what a destructive confirmation or a rename should be on a phone.

import { AlertDialog } from "nsh/base";

/** Asks before something that can't be undone; true when the user chose `action`. */
export async function confirm(options: { title: string; description?: string; action: string; destructive?: boolean }): Promise<boolean> {
  const result = await AlertDialog.show({
    title: options.title,
    description: options.description ?? null,
    actions: [
      { id: "cancel", label: "Cancel", role: "cancel" },
      { id: "ok", label: options.action, role: options.destructive ? "destructive" : "default" },
    ],
  });
  return result.action === "ok";
}

/** Asks for one line of text; null when cancelled. */
export async function prompt(options: { title: string; description?: string; action: string; value?: string; placeholder?: string }): Promise<string | null> {
  const result = await AlertDialog.show({
    title: options.title,
    description: options.description ?? null,
    input: { defaultValue: options.value ?? "", placeholder: options.placeholder ?? null, selectTextOnFocus: true, required: true },
    actions: [
      { id: "cancel", label: "Cancel", role: "cancel" },
      { id: "ok", label: options.action },
    ],
  });
  return result.action === "ok" ? (result.value ?? "") : null;
}

import { type InputRef, platform, signal, Text, View, type ViewRef } from "nsh";
import { Input as BaseInput } from "nsh/base";

const touch = !platform.desktop;

/** Inputs share the buttons' heights and the lists' horizontal padding, per size. */
const box = touch ? "min-h-11 px-3 py-2.5 text-base rounded-(--radius)" : "min-h-8 px-2.5 py-1.5 text-sm rounded-(--radius-sm)";

export type InputKind = "text" | "url" | "email" | "secret" | "number" | "search";

/**
 * A labeled text field: the label above, the control, then its help or its error. The label is also the control's
 * accessibility name; the placeholder is an example, never the only label.
 */
export function Field(props: {
  label: string;
  value: string;
  onChange: (value: string) => void;
  placeholder?: string;
  help?: string;
  /** Shown once the app checked the value; names the fix. */
  error?: string | null;
  kind?: InputKind;
  multiline?: boolean;
  /** Lines a multiline field shows before it scrolls. */
  rows?: number;
  monospace?: boolean;
  disabled?: boolean;
  returnKeyType?: "next" | "done" | "go" | "search" | "send";
  onSubmit?: () => void;
  ref?: (input: InputRef) => void;
  testID?: string;
}) {
  const line = signal<ViewRef>();
  const message = () => props.error ?? props.help;
  return (
    <View class="gap-1.5">
      <Text class="text-sm font-medium text-foreground">{props.label}</Text>
      <TextInput
        value={props.value}
        onChange={props.onChange}
        placeholder={props.placeholder}
        accessibilityLabel={props.label}
        invalid={!!props.error}
        describedBy={message() ? (line() ?? null) : null}
        kind={props.kind}
        multiline={props.multiline}
        rows={props.rows}
        monospace={props.monospace}
        disabled={props.disabled}
        returnKeyType={props.returnKeyType}
        onSubmit={props.onSubmit}
        ref={props.ref}
        testID={props.testID}
      />
      <If when={message()}>
        <Text ref={line} class={`text-sm ${props.error ? "text-destructive" : "text-muted-foreground"}`}>
          {message()}
        </Text>
      </If>
    </View>
  );
}

/** The bare control, for a field whose label is elsewhere (a search bar names itself). */
export function TextInput(props: {
  value: string;
  onChange: (value: string) => void;
  accessibilityLabel: string;
  placeholder?: string;
  invalid?: boolean;
  describedBy?: ViewRef | null;
  kind?: InputKind;
  multiline?: boolean;
  rows?: number;
  monospace?: boolean;
  disabled?: boolean;
  returnKeyType?: "next" | "done" | "go" | "search" | "send";
  onSubmit?: () => void;
  ref?: (input: InputRef) => void;
  /** No box of its own: it sits in one (the composer's). */
  bare?: boolean;
  testID?: string;
}) {
  const keyboard = () =>
    props.kind === "url" ? "url" : props.kind === "email" ? "email-address" : props.kind === "number" ? "decimal-pad" : "default";
  return (
    <BaseInput
      ref={props.ref}
      value={props.value}
      onChange={({ value }) => props.onChange(value)}
      onSubmit={() => props.onSubmit?.()}
      placeholder={props.placeholder}
      accessibilityLabel={props.accessibilityLabel}
      accessibilityState={{ invalid: !!props.invalid, disabled: !!props.disabled }}
      accessibilityDescribedBy={props.describedBy ?? null}
      readonly={!!props.disabled}
      multiline={props.multiline}
      masked={props.kind === "secret"}
      autoCapitalize={props.kind === undefined || props.kind === "text" ? undefined : "none"}
      autoCorrect={props.kind === undefined || props.kind === "text"}
      keyboardType={keyboard()}
      returnKeyType={props.returnKeyType ?? (props.kind === "search" ? "search" : undefined)}
      testID={props.testID}
      class={
        props.bare
          ? `${touch ? "min-h-9 px-2 py-2 text-base" : "min-h-8 px-2 py-1.5 text-sm"} bg-transparent text-foreground placeholder:text-faint`
          : `${box} border bg-background text-foreground placeholder:text-faint transition-colors duration-120 ${props.monospace ? "font-mono" : ""} ${
              props.invalid ? "border-destructive" : "border-input focus:border-ring"
            } ${props.disabled ? "opacity-50" : ""}`
      }
      style={
        !props.multiline
          ? undefined
          : props.bare
            ? { maxHeight: (props.rows ?? 6) * (touch ? 22 : 20) + 16 }
            : { minHeight: (props.rows ?? 4) * (touch ? 22 : 20) + 20, textAlignVertical: "top" }
      }
    />
  );
}

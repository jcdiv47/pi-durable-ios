import { platform, Text, View } from "nsh";
import { Select as BaseSelect, type SelectItem } from "nsh/base";
import { Icon } from "./Icon";
import { popup, transition } from "./motion";

const touch = !platform.desktop;

export type SelectOption = { value: string; label: string; group?: string; disabled?: boolean };

/**
 * A choice from a list, wrapping `Select`: a popup as wide as its trigger on the desktops, a sheet on phones, with
 * typeahead and search for long lists. `label` names it for screen readers and shows above it unless `inline`.
 */
export function Select(props: {
  label: string;
  value: string | null;
  options: SelectOption[];
  onChange: (value: string) => void;
  placeholder?: string;
  searchable?: boolean;
  disabled?: boolean;
  /** No label above: the trigger sits in a row that names it. */
  inline?: boolean;
  testID?: string;
}) {
  const items = (): SelectItem[] =>
    props.options.map((option) => ({ value: option.value, title: option.label, group: option.group ?? null, disabled: option.disabled }));
  const current = () => props.options.find((option) => option.value === props.value);
  return (
    <View class="gap-1.5">
      <If when={!props.inline}>
        <Text class="text-sm font-medium text-foreground">{props.label}</Text>
      </If>
      <BaseSelect
        items={items()}
        value={props.value}
        onChange={({ value }) => value !== null && props.onChange(value)}
        placeholder={props.placeholder ?? "Choose"}
        searchable={props.searchable}
        searchPlaceholder="Search"
        disabled={props.disabled}
        accessibilityLabel={props.label}
        testID={props.testID}
        class={`flex-row items-center gap-2 border border-input bg-background ${
          touch ? "min-h-11 px-3 rounded-(--radius)" : "min-h-8 px-2.5 rounded-(--radius-sm)"
        } hover:bg-hover active:bg-pressed disabled:opacity-50 ${transition.colors} focus-visible:border-ring`}
        trigger={
          <>
            <Text class={`flex-1 truncate ${touch ? "text-base" : "text-sm"} ${current() ? "text-foreground" : "text-faint"}`}>
              {current()?.label ?? props.placeholder ?? "Choose"}
            </Text>
            <Icon name="chevron-down" size="sm" tone="muted" />
          </>
        }
        popupClass={`max-h-96 rounded-(--radius) border border-border bg-popover p-1 shadow-lg ${popup.class}`}
        popupStartingClass={popup.starting}
        popupEndingClass={popup.ending}
        backdropClass={touch ? "bg-scrim" : "bg-transparent"}
        itemClass={`${touch ? "min-h-11 px-3 text-base" : "min-h-8 px-2.5 text-sm"} rounded-(--radius-sm) text-popover-foreground hover:bg-hover active:bg-pressed selected:bg-primary-tint selected:text-primary`}
        groupClass="px-2.5 pt-2 pb-1"
        searchClass={`${touch ? "min-h-11 text-base" : "min-h-8 text-sm"} mb-1 rounded-(--radius-sm) border border-input px-2.5 text-foreground`}
      />
    </View>
  );
}

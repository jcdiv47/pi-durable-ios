import { type JSX, platform, Text, View } from "nsh";
import { Button as BaseButton, Switch as BaseSwitch } from "nsh/base";
import { Icon, type IconName, type IconTone } from "./Icon";
import { transition } from "./motion";

const touch = !platform.desktop;
/** Rows: 44–56pt on phones, compact on the desktops. */
const rowHeight = touch ? "min-h-12" : "min-h-9";
const rowPadding = touch ? "px-4 py-2.5" : "px-3 py-1.5";
const rowText = touch ? "text-base" : "text-sm";

/**
 * A group of rows on a grouped surface, as Settings lists them: an optional title above, a footer note below.
 * Rows inside share one rounded surface and are divided by hairlines.
 */
export function Section(props: { title?: string; footer?: string; children: JSX.Element; testID?: string }) {
  return (
    <View class="gap-1.5" testID={props.testID}>
      <If when={props.title}>
        <Text role="header" class="px-4 text-sm font-medium text-muted-foreground">
          {props.title}
        </Text>
      </If>
      <View class="overflow-hidden rounded-(--radius-lg) border border-border bg-surface">{props.children}</View>
      <If when={props.footer}>
        <Text class="px-4 text-sm text-muted-foreground">{props.footer}</Text>
      </If>
    </View>
  );
}

/** The parts every row shares: an icon lane, the title and its detail, a trailing lane. */
function RowBody(props: {
  title: string;
  detail?: string;
  icon?: IconName;
  iconTone?: IconTone;
  destructive?: boolean;
  trailing?: JSX.Element;
}) {
  return (
    <>
      <If when={props.icon}>
        {(name) => (
          <View class="size-7 items-center justify-center rounded-(--radius-sm) bg-sunken">
            <Icon name={name()} size="md" tone={props.destructive ? "destructive" : (props.iconTone ?? "foreground")} />
          </View>
        )}
      </If>
      <View class="flex-1 gap-0.5">
        <Text class={`${rowText} ${props.destructive ? "text-destructive" : "text-foreground"}`}>{props.title}</Text>
        <If when={props.detail}>
          <Text class="text-sm text-muted-foreground line-clamp-2">{props.detail}</Text>
        </If>
      </View>
      {props.trailing}
    </>
  );
}

/**
 * A row of a list. With `onPress` it is a button (a wash on hover, a deeper one pressed, a chevron when it opens a
 * page); without, it only shows. Hairlines between rows are drawn by each row's top edge, except the first's.
 */
export function Row(props: {
  title: string;
  detail?: string;
  /** Trailing value, as Settings shows a choice: "Medium", "Off". */
  value?: string;
  icon?: IconName;
  iconTone?: IconTone;
  onPress?: () => void;
  /** Opens a page: shows a chevron. */
  navigates?: boolean;
  destructive?: boolean;
  selected?: boolean;
  disabled?: boolean;
  trailing?: JSX.Element;
  testID?: string;
}) {
  const trailing = () => (
    <View class="flex-row items-center gap-2">
      <If when={props.value}>
        <Text class={`${rowText} text-muted-foreground truncate`}>{props.value}</Text>
      </If>
      {props.trailing}
      <If when={props.selected}>
        <Icon name="check" tone="primary" />
      </If>
      <If when={props.navigates}>
        <Icon name="chevron-right" size="sm" tone="faint" />
      </If>
    </View>
  );
  const box = `flex-row items-center gap-3 ${rowHeight} ${rowPadding} border-t border-border first:border-t-0`;
  return (
    <If
      when={props.onPress}
      else={
        <View class={box} testID={props.testID}>
          <RowBody title={props.title} detail={props.detail} icon={props.icon} iconTone={props.iconTone} destructive={props.destructive} trailing={trailing()} />
        </View>
      }
    >
      <BaseButton
        onPress={props.onPress}
        disabled={props.disabled}
        selected={props.selected}
        accessibilityLabel={props.value ? `${props.title}, ${props.value}` : props.title}
        accessibilityHint={props.detail ?? null}
        testID={props.testID}
        class={`${box} hover:bg-hover active:bg-pressed disabled:opacity-50 ${transition.colors} focus-visible:bg-hover`}
      >
        <RowBody title={props.title} detail={props.detail} icon={props.icon} iconTone={props.iconTone} destructive={props.destructive} trailing={trailing()} />
      </BaseButton>
    </If>
  );
}

/** A row with a switch: a setting that takes effect at once. The whole row toggles it. */
export function SwitchRow(props: {
  title: string;
  detail?: string;
  icon?: IconName;
  checked: boolean;
  onChange: (checked: boolean) => void;
  disabled?: boolean;
  testID?: string;
}) {
  return (
    <BaseSwitch
      checked={props.checked}
      onChange={({ checked }) => props.onChange(checked)}
      disabled={props.disabled}
      accessibilityLabel={props.title}
      accessibilityHint={props.detail ?? null}
      testID={props.testID}
      class={`flex-row-reverse items-center gap-3 ${rowHeight} ${rowPadding} border-t border-border first:border-t-0 disabled:opacity-50`}
      trackClass={`${touch ? "w-[51px] h-[31px]" : "w-9 h-5"} rounded-full bg-sunken border border-border p-0.5 transition-colors duration-180 checked:bg-success checked:border-success`}
      thumbClass={`${touch ? "size-[25px] checked:translate-x-5" : "size-3.5 checked:translate-x-4"} rounded-full bg-raised shadow-sm transition-transform duration-180 ease-out`}
    >
      <View class="flex-1 flex-row items-center gap-3">
        <RowBody title={props.title} detail={props.detail} icon={props.icon} />
      </View>
    </BaseSwitch>
  );
}

/**
 * A row of a long, full-width list (the conversations): a title, a line under it, a trailing lane, and a hairline
 * below, inset to the text. Pressing it opens what it shows; its own actions go in `trailing`.
 */
export function ListItem(props: {
  title: string;
  subtitle?: string;
  /** A short value beside the title: a time, a count. */
  meta?: string;
  leading?: JSX.Element;
  trailing?: JSX.Element;
  onPress: () => void;
  testID?: string;
}) {
  return (
    <View class="flex-row items-center bg-background">
      <BaseButton
        onPress={props.onPress}
        accessibilityLabel={props.title}
        accessibilityHint={props.subtitle ?? null}
        testID={props.testID}
        class={`flex-1 flex-row items-center gap-3 ${touch ? "min-h-16 pl-4 py-2.5" : "min-h-12 pl-3 py-2"} hover:bg-hover active:bg-pressed focus-visible:bg-hover ${transition.colors}`}
      >
        {props.leading}
        <View class="flex-1 gap-0.5 border-b border-border pb-2.5 pr-2 -mb-2.5">
          <View class="flex-row items-baseline gap-2">
            <Text class={`flex-1 ${rowText} font-medium text-foreground truncate`}>{props.title}</Text>
            <If when={props.meta}>
              <Text class="text-xs text-muted-foreground tabular-nums">{props.meta}</Text>
            </If>
          </View>
          <If when={props.subtitle}>
            <Text class="text-sm text-muted-foreground line-clamp-2">{props.subtitle}</Text>
          </If>
        </View>
      </BaseButton>
      <If when={props.trailing}>
        <View class="pr-2">{props.trailing}</View>
      </If>
    </View>
  );
}

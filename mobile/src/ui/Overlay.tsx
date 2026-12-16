import { type JSX, platform, Scroll, Text, View } from "nsh";
import { Dialog as BaseDialog, Menu as BaseMenu, MenuItem as BaseMenuItem, MenuSeparator as BaseMenuSeparator, Sheet as BaseSheet } from "nsh/base";
import { IconButton } from "./Button";
import { Icon, type IconName } from "./Icon";
import { popup, transition } from "./motion";

const touch = !platform.desktop;

/**
 * A short form in a dialog: a title, what it is for, its fields, then Cancel and the commit. A confirmation of
 * something destructive is the system's `AlertDialog`, not this.
 */
export function Dialog(props: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  title: string;
  description?: string;
  children: JSX.Element;
  footer: JSX.Element;
  testID?: string;
}) {
  return (
    <BaseDialog
      open={props.open}
      onOpenChange={(event) => props.onOpenChange(event.open)}
      accessibilityLabel={props.title}
      accessibilityDescription={props.description}
      animation="fade"
      testID={props.testID}
      // The desktops do not dim behind a dialog: its edge and shadow set it apart. Phones dim.
      backdropClass={platform.desktop ? "bg-transparent" : "bg-scrim"}
      class="m-auto w-[420px] max-w-[92%] gap-4 rounded-(--radius-lg) border border-border bg-popover p-5 shadow-xl"
    >
      <View class="gap-1.5">
        <Text role="header" class="text-lg font-semibold text-popover-foreground">
          {props.title}
        </Text>
        <If when={props.description}>
          <Text class="text-sm text-muted-foreground">{props.description}</Text>
        </If>
      </View>
      {props.children}
      <View class="flex-row justify-end gap-2">{props.footer}</View>
    </BaseDialog>
  );
}

/**
 * A sheet from the bottom on phones (with a grabber and a swipe to close), from the side on the desktops: longer
 * work over the page, such as an approval or a picker with details. Its header names it and closes it.
 */
export function Sheet(props: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  title: string;
  children: JSX.Element;
  footer?: JSX.Element;
  /** Phones: start at half height (the user can pull it up). */
  medium?: boolean;
  /** The user must decide: no swipe or backdrop dismissal. */
  modal?: boolean;
  testID?: string;
}) {
  return (
    <BaseSheet
      open={props.open}
      onOpenChange={(event) => props.onOpenChange(event.open)}
      accessibilityLabel={props.title}
      side={touch ? "bottom" : "right"}
      detents={touch ? (props.medium ? ["medium", "large"] : ["large"]) : undefined}
      grabber={touch}
      closeOnSwipe={!props.modal}
      closeOnBackdropPress={!props.modal}
      closeOnEscape={!props.modal}
      testID={props.testID}
      backdropClass="bg-scrim"
      grabberClass="h-1 w-9 rounded-full bg-border-strong"
      popupClass={
        touch
          ? "rounded-t-(--radius-lg) bg-popover pb-[env(safe-area-inset-bottom)]"
          : "w-[420px] h-full border-l border-border bg-popover shadow-xl"
      }
      footer={props.footer}
      footerClass="border-t border-border px-4 py-3"
    >
      <View class="flex-row items-center gap-3 px-4 pt-3 pb-2">
        <Text role="header" class="flex-1 text-lg font-semibold text-popover-foreground">
          {props.title}
        </Text>
        <If when={!props.modal}>
          <IconButton icon="x" label="Close" size="sm" variant="ghost" onPress={() => props.onOpenChange(false)} />
        </If>
      </View>
      <Scroll class="flex-1" contentClass="gap-4 px-4 pb-4">
        {props.children}
      </Scroll>
    </BaseSheet>
  );
}

/** A drop-down of commands from a trigger: a popup on the desktops, a sheet on phones. */
export function Menu(props: { trigger: JSX.Element; children: JSX.Element; label: string; testID?: string }) {
  return (
    <BaseMenu
      trigger={props.trigger}
      accessibilityLabel={props.label}
      testID={props.testID}
      placement="bottom"
      align="end"
      popupClass={`min-w-56 rounded-(--radius) border border-border bg-popover p-1 shadow-lg ${popup.class}`}
      popupStartingClass={popup.starting}
      popupEndingClass={popup.ending}
      backdropClass={touch ? "bg-scrim" : "bg-transparent"}
    >
      {props.children}
    </BaseMenu>
  );
}

/** One command of a `Menu`: an icon lane, the label. */
export function MenuItem(props: { label: string; icon?: IconName; onSelect: () => void; destructive?: boolean; disabled?: boolean; testID?: string }) {
  return (
    <BaseMenuItem
      onSelect={props.onSelect}
      destructive={props.destructive}
      disabled={props.disabled}
      accessibilityLabel={props.label}
      testID={props.testID}
      class={`flex-row items-center gap-3 rounded-(--radius-sm) ${touch ? "min-h-11 px-3" : "min-h-8 px-2.5"} hover:bg-hover active:bg-pressed focus-visible:bg-hover disabled:opacity-50`}
    >
      <View class="w-4 items-center">
        <If when={props.icon}>{(name) => <Icon name={name()} size="md" tone={props.destructive ? "destructive" : "foreground"} />}</If>
      </View>
      <Text class={`flex-1 ${touch ? "text-base" : "text-sm"} ${props.destructive ? "text-destructive" : "text-popover-foreground"}`}>{props.label}</Text>
    </BaseMenuItem>
  );
}

/** A line between groups of a menu's commands. */
export function MenuSeparator() {
  return <BaseMenuSeparator class="my-1 h-px bg-border" />;
}

/** What a `Menu` of a row's commands shows as its trigger: an icon in an icon button's box (the menu is the button). */
export function MenuTrigger(props: { icon?: IconName; label: string }) {
  return (
    <View
      accessibilityLabel={props.label}
      role="button"
      class={`${touch ? "size-11" : "size-8"} items-center justify-center rounded-full hover:bg-hover active:bg-pressed ${transition.pressIcon}`}
    >
      <Icon name={props.icon ?? "ellipsis"} size="md" tone="muted" />
    </View>
  );
}

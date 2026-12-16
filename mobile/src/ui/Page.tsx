import { type JSX, platform, Scroll, Text, View } from "nsh";
import { NavPage, type NavStackState } from "nsh/base";
import { IconButton } from "./Button";

/**
 * A page of the navigation stack. Phones show the system header from `title` (with its back button and swipe), and
 * `actions` as its trailing items; the desktops draw `PageHeader` with the same title, back and actions.
 */
export function Page<R>(props: {
  title: string;
  nav: NavStackState<R>;
  actions?: JSX.Element;
  /** Scrolls its content, inset like a grouped list. Off for pages that own their scrolling (a transcript). */
  scroll?: boolean;
  children: JSX.Element;
  testID?: string;
}) {
  return (
    <NavPage
      title={props.title}
      testID={props.testID}
      headerRight={systemHeader && props.actions ? <View class="flex-row items-center gap-1">{props.actions}</View> : undefined}
      header={systemHeader ? undefined : <PageHeader title={props.title} nav={props.nav} actions={props.actions} />}
      class="flex-1 bg-background"
    >
      <If when={props.scroll} else={props.children}>
        <Scroll class="flex-1" contentClass="gap-6 px-4 pt-4 pb-[calc(env(safe-area-inset-bottom)+24px)]" keyboardDismissMode="interactive">
          <View class="w-full max-w-[720px] self-center gap-6">{props.children}</View>
        </Scroll>
      </If>
    </NavPage>
  );
}

/** The desktops' header: back when there is somewhere to go back to, the title, the page's actions. */
function PageHeader<R>(props: { title: string; nav: NavStackState<R>; actions?: JSX.Element }) {
  return (
    <View class="h-12 flex-row items-center gap-2 border-b border-border bg-background px-3">
      <If when={props.nav.routes().length > 1}>
        <IconButton icon="chevron-left" label="Back" onPress={() => props.nav.pop()} />
      </If>
      <Text role="header" class="flex-1 truncate text-base font-semibold text-foreground">
        {props.title}
      </Text>
      {props.actions}
    </View>
  );
}

/** True on phones and tablets, which take the system's header. */
export const systemHeader = !platform.desktop;

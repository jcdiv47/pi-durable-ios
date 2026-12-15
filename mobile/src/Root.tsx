// The app's root: opens the store, then shows the navigation stack of its pages.

import { Clipboard, View } from "nsh";
import { createNavStack, NavStack } from "nsh/base";
import { App } from "./app/context";
import type { Route } from "./app/routes";
import type { Store } from "./engine/store";
import { Conversation } from "./screens/Conversation";
import { Conversations } from "./screens/Conversations";
import { Archived } from "./screens/settings/Archived";
import { CustomEndpoint } from "./screens/settings/CustomEndpoint";
import { Instructions } from "./screens/settings/Instructions";
import { KeyEditor } from "./screens/settings/KeyEditor";
import { McpServerEditor } from "./screens/settings/McpServerEditor";
import { McpServers } from "./screens/settings/McpServers";
import { Permissions } from "./screens/settings/Permissions";
import { Providers } from "./screens/settings/Providers";
import { Schedules } from "./screens/settings/Schedules";
import { Settings } from "./screens/settings/Settings";
import { SkillEditor } from "./screens/settings/SkillEditor";
import { Skills } from "./screens/settings/Skills";
import { SshHostEditor } from "./screens/settings/SshHostEditor";
import { SshHosts } from "./screens/settings/SshHosts";
import { Usage } from "./screens/settings/Usage";
import { Button, Empty, Spinner } from "./ui";

function page(route: Route) {
  switch (route.page) {
    case "conversations":
      return <Conversations />;
    case "conversation":
      return <Conversation id={route.id} />;
    case "settings":
      return <Settings />;
    case "providers":
      return <Providers />;
    case "key":
      return <KeyEditor service={route.service} />;
    case "custom":
      return <CustomEndpoint />;
    case "permissions":
      return <Permissions />;
    case "mcp":
      return <McpServers />;
    case "mcpServer":
      return <McpServerEditor id={route.id} />;
    case "ssh":
      return <SshHosts />;
    case "sshHost":
      return <SshHostEditor id={route.id} />;
    case "instructions":
      return <Instructions />;
    case "skills":
      return <Skills />;
    case "skill":
      return <SkillEditor name={route.name} />;
    case "schedules":
      return <Schedules />;
    case "archived":
      return <Archived />;
    case "usage":
      return <Usage />;
  }
}

export function Root(props: { store: Store }) {
  const nav = createNavStack<Route>([{ page: "conversations" }]);
  void props.store.open();
  const phase = props.store.phase;
  return (
    <View class="flex-1 bg-background">
      <If when={phase().kind === "ready"} else={<Boot store={props.store} />}>
        <App.Provider value={{ store: props.store, nav }}>
          <NavStack state={nav} testID="nav" class="flex-1">
            {(route) => page(route)}
          </NavStack>
        </App.Provider>
      </If>
    </View>
  );
}

/** While the harness opens, and what went wrong when it could not. */
function Boot(props: { store: Store }) {
  const failed = () => {
    const phase = props.store.phase();
    return phase.kind === "failed" ? phase.error : null;
  };
  return (
    <View class="flex-1 items-center justify-center px-8 pt-[env(safe-area-inset-top)] pb-[env(safe-area-inset-bottom)]">
      <If when={failed()} else={<Spinner size="lg" label="Opening Pi" />}>
        {(error) => (
          <Empty
            icon="circle-alert"
            title="Pi couldn't open"
            detail={error()}
            action={<Button label="Copy error" icon="copy" variant="secondary" onPress={() => void Clipboard.writeText(error())} />}
          />
        )}
      </If>
    </View>
  );
}

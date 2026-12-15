// The pages of the navigation stack. Each push makes a page of its own; a route's fields are what the page shows.

export type Route =
  | { page: "conversations" }
  | { page: "conversation"; id: number }
  | { page: "settings" }
  | { page: "providers" }
  | { page: "key"; service: string }
  | { page: "custom" }
  | { page: "permissions" }
  | { page: "mcp" }
  | { page: "mcpServer"; id?: string }
  | { page: "ssh" }
  | { page: "sshHost"; id?: string }
  | { page: "instructions" }
  | { page: "skills" }
  | { page: "skill"; name?: string }
  | { page: "schedules" }
  | { page: "archived" }
  | { page: "usage" };

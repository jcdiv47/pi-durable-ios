// The app as tests open it (`open("./entry.tsx")`): a fresh data directory, secrets in memory (never the Keychain),
// and the offline model.

import { mount } from "nsh";
import { Window } from "nsh/desktop";
import { memoryFiles, systemFiles } from "../engine/files";
import { memorySecrets } from "../engine/secrets";
import { Store } from "../engine/store";
import { Root } from "../Root";

const store = new Store({
  // On a device (`nsh test --target`) the app's data directory; headless there is none, so the database goes to /tmp
  // (SQLite is Rust's, outside the sandbox) and the other files stay in memory.
  dataDir: `${process.dataDir ?? "/tmp"}/pi-test-${crypto.randomUUID()}`,
  files: process.dataDir === null ? memoryFiles() : systemFiles,
  secrets: memorySecrets(),
  notify: async () => true,
});

mount(() => (
  <Window id="main">
    {() => <Root store={store} />}
  </Window>
));

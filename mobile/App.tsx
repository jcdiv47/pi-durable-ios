// Pi: the entry. The store keeps its database, model lists and skills in the app's data directory, and its secrets in
// the system's secure storage.

import { mount } from "nsh";
import { Window } from "nsh/desktop";
import { Store } from "./src/engine/store";
import { Root } from "./src/Root";

const dataDir = process.dataDir;
const store = new Store({ dataDir: dataDir === null ? "" : `${dataDir}/pi` });

mount(() => (
  <Window id="main" defaultSize={{ width: 440, height: 820 }}>
    {() => <Root store={store} />}
  </Window>
));

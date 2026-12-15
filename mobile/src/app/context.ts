// What every screen reads: the store, and the navigation stack it pushes routes on.

import { context } from "nsh";
import type { NavStackState } from "nsh/base";
import type { Store } from "../engine/store";
import type { Route } from "./routes";

export type AppContext = { store: Store; nav: NavStackState<Route> };

export const App = context<AppContext | null>(null);

/** The app's store and navigation; screens are only rendered inside `App.Provider`. */
export function useApp(): AppContext {
  const app = App();
  if (app === null) throw new Error("useApp outside App.Provider");
  return app;
}

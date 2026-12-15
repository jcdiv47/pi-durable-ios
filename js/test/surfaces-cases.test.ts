// `bun test test/surfaces`: each case of surfaces-cases.ts as a bun test. (`bun:test` is imported by name so `tsc`,
// which has no Bun types here, leaves it alone.)

import { createSurfaceCases, loadFixtures } from "./surfaces-cases.ts";

const runner = "bun:test";
const { test } = (await import(runner)) as { test(name: string, run: () => Promise<void> | void): void };

for (const c of createSurfaceCases(await loadFixtures())) test(c.name, () => c.run());

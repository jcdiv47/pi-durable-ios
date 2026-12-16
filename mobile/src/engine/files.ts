// The files the app keeps beside its database (skills, model lists), through `fs/promises` under the data directory
// (nsh.json grants `${dataDir}`). Headless tests have no data directory: they pass `memoryFiles()`.

import { exists, lstat, mkdir, readdir, readFile, rename, rmdir, unlink, writeFile } from "fs/promises";

export type FileInfo = { isFile: boolean; isDirectory: boolean; isSymbolicLink: boolean; size: number };

export interface Files {
  exists(path: string): Promise<boolean>;
  /** What is at `path`, not following a link; null when nothing is. */
  lstat(path: string): Promise<FileInfo | null>;
  mkdir(path: string): Promise<void>;
  /** The names in a directory. */
  readdir(path: string): Promise<string[]>;
  read(path: string): Promise<Uint8Array>;
  readText(path: string): Promise<string>;
  write(path: string, data: string | Uint8Array): Promise<void>;
  rename(from: string, to: string): Promise<void>;
  rmdir(path: string): Promise<void>;
  unlink(path: string): Promise<void>;
}

export const systemFiles: Files = {
  exists,
  async lstat(path) {
    const info = await lstat(path).catch(() => null);
    return info === null ? null : { isFile: info.isFile(), isDirectory: info.isDirectory(), isSymbolicLink: info.isSymbolicLink(), size: info.size };
  },
  mkdir: (path) => mkdir(path, { recursive: true }),
  readdir: (path) => readdir(path),
  read: (path) => readFile(path),
  readText: (path) => readFile(path, "utf8"),
  write: writeFile,
  rename,
  rmdir,
  unlink,
};

/** Files in memory, for tests: a map of paths to bytes, and the directories made. */
export function memoryFiles(): Files {
  const files = new Map<string, Uint8Array>();
  const dirs = new Set<string>(["/"]);
  const encoder = new TextEncoder();
  const parent = (path: string) => path.slice(0, path.lastIndexOf("/")) || "/";
  const missing = (path: string) => Object.assign(new Error(`ENOENT: ${path}`), { code: "ENOENT" });
  const children = (path: string) => {
    const prefix = path.endsWith("/") ? path : `${path}/`;
    const names = new Set<string>();
    for (const p of [...files.keys(), ...dirs]) {
      if (p.startsWith(prefix) && p.length > prefix.length) names.add(p.slice(prefix.length).split("/")[0]!);
    }
    return [...names];
  };
  return {
    exists: async (path) => files.has(path) || dirs.has(path),
    async lstat(path) {
      const data = files.get(path);
      if (data !== undefined) return { isFile: true, isDirectory: false, isSymbolicLink: false, size: data.length };
      return dirs.has(path) ? { isFile: false, isDirectory: true, isSymbolicLink: false, size: 0 } : null;
    },
    async mkdir(path) {
      for (let p = path; p !== "/" && !dirs.has(p); p = parent(p)) dirs.add(p);
    },
    async readdir(path) {
      if (!dirs.has(path)) throw missing(path);
      return children(path);
    },
    async read(path) {
      const data = files.get(path);
      if (data === undefined) throw missing(path);
      return data;
    },
    async readText(path) {
      return new TextDecoder().decode(await this.read(path));
    },
    async write(path, data) {
      if (!dirs.has(parent(path))) throw missing(parent(path));
      files.set(path, typeof data === "string" ? encoder.encode(data) : data);
    },
    async rename(from, to) {
      if (files.has(from)) {
        files.set(to, files.get(from)!);
        files.delete(from);
        return;
      }
      if (!dirs.has(from)) throw missing(from);
      for (const p of [...files.keys()]) if (p.startsWith(`${from}/`)) {
        files.set(to + p.slice(from.length), files.get(p)!);
        files.delete(p);
      }
      for (const d of [...dirs]) if (d === from || d.startsWith(`${from}/`)) {
        dirs.delete(d);
        dirs.add(to + d.slice(from.length));
      }
    },
    async rmdir(path) {
      if (children(path).length > 0) throw new Error(`ENOTEMPTY: ${path}`);
      dirs.delete(path);
    },
    async unlink(path) {
      if (!files.delete(path)) throw missing(path);
    },
  };
}

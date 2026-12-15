// Agent skills (the SKILL.md folder format), one folder each under `<data>/skills/`: a port of the iOS app's
// SkillLibrary.swift. The app owns the files; the harness gets the parsed list (`setSkills`) and reads a skill's text
// through host calls (`skills.read`, `skills.file`), and every path stays inside the skill's folder. Scripts are kept
// but never run.

import type { SkillInfo } from "../../engine/api";
import { type Files, systemFiles } from "./files";

export type Skill = SkillInfo & { license?: string; compatibility?: string; warnings: string[] };

export type SkillDocument = { fields: Record<string, string>; body: string };

export class SkillError extends Error {
  override name = "SkillError";
}

export const MAX_NAME = 64;
export const MAX_DESCRIPTION = 1024;
const MAX_TOTAL_BYTES = 5 * 1024 * 1024;
const MAX_FILES = 200;
const SUGGESTED_LINES = 500;
const MAX_READ_BYTES = 1024 * 1024;

// MARK: Parsing

function split(text: string): { front: string[]; rest: string[] } | null {
  const lines = text.replace(/\r\n/g, "\n").split("\n");
  if (lines[0]?.startsWith("\uFEFF")) lines[0] = lines[0].slice(1);
  if (lines[0]?.trim() !== "---") return null;
  const end = lines.findIndex((line, index) => index > 0 && line.trim() === "---");
  if (end < 0) return null;
  return { front: lines.slice(1, end), rest: lines.slice(end + 1) };
}

/** SKILL.md's frontmatter fields (top-level scalars) and its body; null without a `---` block at the top. */
export function parseSkill(text: string): SkillDocument | null {
  const parts = split(text);
  if (parts === null) return null;
  return { fields: frontmatter(parts.front), body: parts.rest.join("\n").trim() };
}

const indent = (line: string) => line.length - line.replace(/^[ \t]+/, "").length;

/** `key: value` with plain or quoted scalars, `|` and `>` blocks, continued plain scalars; nested maps map to "". */
export function frontmatter(lines: string[]): Record<string, string> {
  const fields: Record<string, string> = {};
  let index = 0;
  while (index < lines.length) {
    const line = lines[index]!;
    index += 1;
    const trimmed = line.trim();
    const colon = line.indexOf(":");
    if (indent(line) !== 0 || trimmed === "" || trimmed.startsWith("#") || colon < 0) continue;
    const key = line.slice(0, colon).trim();
    let value = line.slice(colon + 1).trim();
    const continuation: string[] = [];
    while (index < lines.length && (lines[index]!.trim() === "" || indent(lines[index]!) > 0)) {
      continuation.push(lines[index]!);
      index += 1;
    }
    while (continuation.length > 0 && continuation[continuation.length - 1]!.trim() === "") continuation.pop();
    if (value.startsWith("|") || value.startsWith(">")) {
      const block = continuation.map((l) => l.trim());
      value = value.startsWith("|") ? block.join("\n") : folded(block);
    } else if (value !== "") {
      if (continuation.length > 0) {
        const quoted = value.startsWith('"') || value.startsWith("'");
        const parts = [value, ...continuation.map((l) => l.trim())];
        value = (quoted ? parts : parts.filter((p) => p !== "")).join(" ");
      }
      value = unquoted(value);
    }
    fields[key] = value;
  }
  return fields;
}

function folded(lines: string[]): string {
  const paragraphs: string[][] = [[]];
  for (const line of lines) {
    if (line === "") paragraphs.push([]);
    else paragraphs[paragraphs.length - 1]!.push(line);
  }
  return paragraphs
    .map((p) => p.join(" "))
    .filter((p) => p !== "")
    .join("\n");
}

function unquoted(value: string): string {
  if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
    return value.slice(1, -1).replace(/\\"/g, '"').replace(/\\n/g, "\n").replace(/\\\\/g, "\\");
  }
  if (value.length >= 2 && value.startsWith("'") && value.endsWith("'")) return value.slice(1, -1).replace(/''/g, "'");
  const hash = value.indexOf(" #");
  return hash >= 0 ? value.slice(0, hash).trim() : value;
}

/** A frontmatter value that reads back as written: plain when safe, a `|` block over lines, else single-quoted. */
export function scalar(value: string): string {
  if (value.includes("\n")) {
    return `|\n${value
      .split("\n")
      .map((line) => (line.trim() === "" ? "" : `  ${line.trim()}`))
      .join("\n")}`;
  }
  const special = "'\"|>[]{}&*!%@`#-?:,";
  const plain =
    value !== "" &&
    !special.includes(value[0]!) &&
    !value.includes(": ") &&
    !value.includes(" #") &&
    !value.endsWith(":") &&
    value === value.trim() &&
    !["true", "false", "yes", "no", "on", "off", "null", "~"].includes(value.toLowerCase());
  return plain ? value : `'${value.replace(/'/g, "''")}'`;
}

const editedFields = new Set(["name", "description", "disable-model-invocation", "user-invocable"]);

export type SkillFields = { name: string; description: string; modelInvocable: boolean; userInvocable: boolean; body: string };

/** A SKILL.md from the editor's fields, keeping `original`'s other frontmatter lines after the edited ones. */
export function composeSkill(fields: SkillFields, original?: string): string {
  const lines = ["---", `name: ${fields.name}`, `description: ${scalar(fields.description.trim())}`];
  if (!fields.modelInvocable) lines.push("disable-model-invocation: true");
  if (!fields.userInvocable) lines.push("user-invocable: false");
  const parts = original === undefined ? null : split(original);
  if (parts !== null) {
    let dropping = false;
    for (const line of parts.front) {
      const trimmed = line.trim();
      const indented = line.startsWith(" ") || line.startsWith("\t");
      const colon = line.indexOf(":");
      if (!indented && trimmed !== "" && !trimmed.startsWith("#") && colon >= 0) dropping = editedFields.has(line.slice(0, colon).trim());
      else if (!indented && trimmed !== "") dropping = false;
      if (!dropping) lines.push(line);
    }
    while (lines.length > 0 && lines[lines.length - 1]!.trim() === "") lines.pop();
  }
  lines.push("---");
  const body = fields.body.trim();
  return `${lines.join("\n")}\n${body === "" ? "" : `\n${body}\n`}`;
}

/** Lowercase letters, digits and single hyphens, not at either end; at most 64 characters. */
export function validSkillName(name: string): boolean {
  return name.length >= 1 && name.length <= MAX_NAME && /^[a-z0-9]+(-[a-z0-9]+)*$/.test(name);
}

function flag(value: string | undefined): boolean | undefined {
  switch (value?.toLowerCase()) {
    case "true":
    case "yes":
    case "on":
      return true;
    case "false":
    case "no":
    case "off":
      return false;
    default:
      return undefined;
  }
}

/** Checks a SKILL.md's text and describes it. */
export function describeSkill(text: string, files: string[], folderName?: string): Skill {
  const document = parseSkill(text);
  if (document === null) throw new SkillError("SKILL.md has no frontmatter: it must start with a --- block holding name and description.");
  const name = document.fields.name?.trim() ?? "";
  if (name === "") throw new SkillError("SKILL.md's frontmatter has no name.");
  if (!validSkillName(name)) {
    throw new SkillError(`The name “${name}” must be lowercase letters, digits and single hyphens, not at the start or end, at most ${MAX_NAME} characters.`);
  }
  const description = document.fields.description?.trim() ?? "";
  if (description === "") throw new SkillError("SKILL.md's frontmatter has no description.");
  const length = [...description].length;
  if (length > MAX_DESCRIPTION) throw new SkillError(`The description has ${length} characters; at most ${MAX_DESCRIPTION} fit.`);
  const warnings: string[] = [];
  if (folderName !== undefined && folderName !== name) warnings.push(`The folder is named “${folderName}”, not “${name}”; it is kept as “${name}”.`);
  const lines = document.body.split("\n").length;
  if (lines > SUGGESTED_LINES) warnings.push(`SKILL.md has ${lines} lines (the spec suggests under ${SUGGESTED_LINES}); long skills are cut when read.`);
  if (files.some((f) => f.startsWith("scripts/")) || document.fields["allowed-tools"] !== undefined) {
    warnings.push("Its scripts and allowed-tools are kept but won't run on a phone; the model can read scripts as text.");
  }
  return {
    name,
    description,
    modelInvocable: flag(document.fields["disable-model-invocation"]) !== true,
    userInvocable: flag(document.fields["user-invocable"]) !== false,
    files: files.filter((f) => f !== "SKILL.md"),
    license: document.fields.license || undefined,
    compatibility: document.fields.compatibility || undefined,
    warnings,
  };
}

// MARK: The library

const strictUtf8 = new TextDecoder("utf-8", { fatal: true });

async function removeTree(files: Files, path: string): Promise<void> {
  const info = await files.lstat(path);
  if (info === null) return;
  if (info.isDirectory && !info.isSymbolicLink) {
    for (const entry of await files.readdir(path)) await removeTree(files, `${path}/${entry}`);
    await files.rmdir(path);
  } else {
    await files.unlink(path);
  }
}

async function copyTree(files: Files, from: string, to: string): Promise<void> {
  await files.mkdir(to);
  for (const name of await files.readdir(from)) {
    const info = await files.lstat(`${from}/${name}`);
    if (info?.isDirectory) await copyTree(files, `${from}/${name}`, `${to}/${name}`);
    else if (info?.isFile) await files.write(`${to}/${name}`, await files.read(`${from}/${name}`));
  }
}

export class SkillLibrary {
  constructor(
    readonly root: string,
    private readonly files: Files = systemFiles,
  ) {}

  /** Every regular file under `folder`, relative and sorted, hidden ones left out; throws on a link or past the caps. */
  async contents(folder: string): Promise<string[]> {
    const files: string[] = [];
    let total = 0;
    const walk = async (dir: string, prefix: string): Promise<void> => {
      for (const name of await this.files.readdir(dir)) {
        if (name.startsWith(".")) continue;
        const path = `${dir}/${name}`;
        const info = await this.files.lstat(path);
        if (info === null) continue;
        if (info.isSymbolicLink) throw new SkillError(`“${name}” is a symbolic link; skills can't have links.`);
        if (info.isDirectory) {
          await walk(path, `${prefix}${name}/`);
          continue;
        }
        if (!info.isFile) continue;
        files.push(`${prefix}${name}`);
        total += info.size;
        if (files.length > MAX_FILES) throw new SkillError(`The skill has more than ${MAX_FILES} files.`);
        if (total > MAX_TOTAL_BYTES) throw new SkillError(`The skill is over ${MAX_TOTAL_BYTES / 1024 / 1024} MB.`);
      }
    };
    await walk(folder, "");
    return files.sort();
  }

  async #inspect(folder: string): Promise<Skill> {
    if (!(await this.files.exists(`${folder}/SKILL.md`))) throw new SkillError("There is no SKILL.md in the skill's folder.");
    const files = await this.contents(folder);
    let text: string;
    try {
      text = strictUtf8.decode(await this.files.read(`${folder}/SKILL.md`));
    } catch {
      throw new SkillError("SKILL.md is not UTF-8 text.");
    }
    return describeSkill(text, files);
  }

  /** The installed skills, by name. A folder that fails the checks, or isn't named for its skill, is left out. */
  async list(): Promise<Skill[]> {
    if (!(await this.files.exists(this.root))) return [];
    const skills: Skill[] = [];
    for (const name of await this.files.readdir(this.root)) {
      if (name.startsWith(".") || !(await this.files.lstat(`${this.root}/${name}`))?.isDirectory) continue;
      const skill = await this.#inspect(`${this.root}/${name}`).catch(() => null);
      if (skill !== null && skill.name === name) skills.push(skill);
    }
    return skills.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  }

  #folder(name: string): string {
    if (!validSkillName(name)) throw new SkillError(`No skill named “${name}”.`);
    return `${this.root}/${name}`;
  }

  async #existing(name: string): Promise<string> {
    const folder = this.#folder(name);
    if (!(await this.files.exists(`${folder}/SKILL.md`))) throw new SkillError(`No skill named “${name}”.`);
    return folder;
  }

  /** The SKILL.md source, for the editor. */
  async source(name: string): Promise<string> {
    return this.files.readText(`${await this.#existing(name)}/SKILL.md`);
  }

  /**
   * Writes a SKILL.md the user wrote, edited or imported. With `original`, that skill's folder is the start: its other
   * files are kept, and a new name renames it. A name another installed skill has is an error.
   */
  async save(source: string, original?: string): Promise<Skill> {
    const files = this.files;
    await files.mkdir(this.root);
    const staging = `${this.root}/.edit-${crypto.randomUUID()}`;
    try {
      if (original !== undefined) await copyTree(files, await this.#existing(original), staging);
      else await files.mkdir(staging);
      await files.write(`${staging}/SKILL.md`, source);
      const skill = await this.#inspect(staging);
      const target = this.#folder(skill.name);
      if (skill.name !== original && (await files.exists(target))) throw new SkillError(`A skill named “${skill.name}” is already installed.`);
      if (await files.exists(target)) await removeTree(files, target);
      await files.rename(staging, target);
      if (original !== undefined && original !== skill.name) await removeTree(files, this.#folder(original));
      return await this.#inspect(target);
    } finally {
      await removeTree(files, staging);
    }
  }

  async remove(name: string): Promise<void> {
    await removeTree(this.files, this.#folder(name));
  }

  /** `skills.read`: the body after the frontmatter, and the other files. */
  async read(name: string): Promise<{ name: string; body: string; files: string[] }> {
    const folder = await this.#existing(name);
    const document = parseSkill(await this.files.readText(`${folder}/SKILL.md`));
    if (document === null) throw new SkillError(`The skill “${name}” has no frontmatter.`);
    return { name, body: document.body, files: (await this.contents(folder)).filter((f) => f !== "SKILL.md") };
  }

  /** `skills.file`: a text file inside the skill's folder, by its relative path. */
  async file(name: string, path: string): Promise<{ text: string }> {
    const folder = await this.#existing(name);
    const relative = path.replace(/^[/ ]+|[/ ]+$/g, "");
    const parts = relative.split("/");
    if (relative === "" || parts.some((part) => part === ".." || part === "" || part.startsWith("."))) {
      throw new SkillError(`“${path}” is not a file of the skill “${name}”.`);
    }
    // Every step must be a real folder or file of the skill's own: no links out of it.
    let current = folder;
    let info = null;
    for (const part of parts) {
      current = `${current}/${part}`;
      info = await this.files.lstat(current);
      if (info === null || info.isSymbolicLink) break;
    }
    if (info === null || info.isSymbolicLink || !info.isFile) {
      const files = await this.contents(folder).catch(() => [] as string[]);
      throw new SkillError(`The skill “${name}” has no file “${path}”. Its files: ${files.filter((f) => f !== "SKILL.md").join(", ")}.`);
    }
    const bytes = await this.files.read(current);
    const cut = bytes.length > MAX_READ_BYTES;
    let text: string;
    try {
      // A cut can split a character: drop what's left of it.
      text = cut ? new TextDecoder().decode(bytes.subarray(0, MAX_READ_BYTES)).replace(/\uFFFD{1,3}$/, "") : strictUtf8.decode(bytes);
    } catch {
      throw new SkillError(`“${path}” is not a text file.`);
    }
    return { text: cut ? `${text}\n… (the file is longer; the rest is not shown)` : text };
  }
}

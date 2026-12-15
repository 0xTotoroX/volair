// [INPUT] 本次合并的原始 Markdown、逐块选择。
// [OUTPUT] 完整冲突快照与确认后的笔记文本。
// [POS] 冲突处理界面和同步引擎共用，不依赖宿主。
// [PROTOCOL] 保留未冲突区域，未选择的块在预览中保留原标记。
import type { Report } from "./engine";

export type ConflictBlock = {
  id: string;
  before: string;
  local: string;
  remote: string;
  base?: string;
  original: string;
};
export type ConflictFile = { path: string; original: string; blocks: ConflictBlock[]; tail: string };
export type ConflictSnapshot = { id: string; files: ConflictFile[] };
export type ConflictChoice =
  | { id: string; kind: "local" | "remote" | "both" | "base" }
  | { id: string; kind: "manual"; text: string };
export type ConflictResult = Report & {
  snapshot?: ConflictSnapshot;
  issue?: "unsupported" | "stale" | "invalid" | "untrusted";
  committed?: boolean;
};

export function renderConflict(file: ConflictFile, choices: readonly ConflictChoice[]): string {
  const table = new Map(choices.map(choice => [choice.id, choice]));
  return file.blocks.map(block => {
    const choice = table.get(block.id);
    let text = block.original;
    switch (choice?.kind) {
      case "manual": text = choice.text; break;
      case "both": {
        const gap = block.local && block.remote && !block.local.endsWith("\n") ? "\n" : "";
        text = block.local + gap + block.remote;
        break;
      }
      case "local": text = block.local; break;
      case "remote": text = block.remote; break;
      case "base": text = block.base ?? block.original; break;
    }
    return block.before + text;
  }).join("") + file.tail;
}

export class ConflictError extends Error {
  constructor(readonly issue: NonNullable<ConflictResult["issue"]>) { super(issue); }
}

const marker = /^(<{7}|\|{7}|={7}|>{7})(?:[^\r\n]*)\r?(?:\n|$)/gm;

export function parseConflict(path: string, original: string, hasBase: boolean, remote: string): ConflictFile {
  const markers = [...original.matchAll(marker)];
  const blocks: ConflictBlock[] = [];
  if (!markers.length || markers.length % 4 || markers.length > 4000) throw new ConflictError("unsupported");
  let offset = 0;
  for (let i = 0; i < markers.length; i += 4) {
    const [start, ancestor, split, end] = markers.slice(i, i + 4);
    if (start[0].trimEnd() !== "<<<<<<< HEAD" || !ancestor[0].startsWith("||||||| ") ||
        split[0].trimEnd() !== "=======" || end[0].trimEnd() !== ">>>>>>> " + remote) {
      throw new ConflictError("unsupported");
    }
    const base = original.slice(ancestor.index! + ancestor[0].length, split.index);
    if (!hasBase && base) throw new ConflictError("unsupported");
    const next = end.index! + end[0].length;
    blocks.push({
      id: path + ":" + blocks.length,
      before: original.slice(offset, start.index),
      local: original.slice(start.index! + start[0].length, ancestor.index),
      base: hasBase ? base : undefined,
      remote: original.slice(split.index! + split[0].length, end.index),
      original: original.slice(start.index, next),
    });
    offset = next;
  }
  return { path, original, blocks, tail: original.slice(offset) };
}

export function resolveText(snapshot: ConflictSnapshot, choices: readonly ConflictChoice[]): string[] {
  const blocks = new Map(snapshot.files.flatMap(file => file.blocks.map(block => [block.id, block] as const)));
  for (const choice of choices) {
    const block = blocks.get(choice.id);
    if (!block || !["local", "remote", "base", "both", "manual"].includes(choice.kind) ||
        (choice.kind === "base" && block.base === undefined) ||
        (choice.kind === "manual" && typeof choice.text !== "string")) throw new ConflictError("invalid");
    blocks.delete(choice.id);
  }
  if (blocks.size) throw new ConflictError("invalid");
  return snapshot.files.map(file => {
    const text = renderConflict(file, choices);
    if (text.includes("\0") || text.match(marker) || Buffer.byteLength(text) > 4 * 1024 * 1024 ||
        Buffer.from(text).toString("utf8") !== text) throw new ConflictError("invalid");
    return text;
  });
}

// [INPUT] 当前编辑器文本。只整理 YAML 空行、段落、连续空行、列表、链接文字及行尾空格。
// [OUTPUT] 可供预览和单步撤销的空白修改，不改写任何非空白字符。
// [POS] 纯文本排版，写入由笔记工具在用户确认后执行。
// [PROTOCOL] 对照 Linter 当前六条排版规则与受保护内容测试。
import { blocks, mapInline } from "./markdown-blocks";

function linkLabel(token: string): string {
  if (/^!?\[\[/.test(token) && token.includes("|")) {
    const start = token.indexOf("|") + 1;
    return token.slice(0, start) + token.slice(start, -2).trim() + "]]";
  }
  if (!token.startsWith("[") || !token.includes("](")) return token;
  const end = token.indexOf("](");
  return "[" + token.slice(1, end).trim() + token.slice(end);
}

function listKind(line: string) {
  if (/^\s*(?:[-+*]|\d+[.)])\s*$/.test(line) && !/^\s*[-+*]$/.test(line)) return "empty";
  const m = /^\s*([-+*]|\d+[.)])\s+(\S.*)/.exec(line);
  if (!m) return "";
  if (m[1] === "-" && /^\[.\]\s/.test(m[2])) return /^\[.\]\s+\S/.test(m[2]) ? "task" : "empty-task";
  return m[1].replace(/^\d+/, "1");
}

const heading = /^ {0,3}(?:#{1,6}(?:\s|$)|(?:[-*_]\s*){3,}$|=+\s*$|\[[^\]]+\]:|<\/?(?:div|section|table|details|summary|p|h[1-6])\b)/i;
const hardBreak = /(?: {2}|<br\s*\/?>|(?<!\\)\\)$/i;
const yamlScalar = /(?:^|:\s+|-\s+)[|>][-+1-9]*\s*(?:#.*)?$/;

function compactYaml(lines: string[], end: number): string[] {
  // 块标量中的空行本身就是数据。对多行字符串保守处理。
  const result = [lines[0]];
  let blanks: string[] = [];
  let scalarIndent = -1;
  for (let i = 1; i <= end; i++) {
    const line = lines[i];
    if (!line.trim()) { blanks.push(line); continue; }
    if (scalarIndent >= 0 || /^\s/.test(line)) result.push(...blanks);
    else if (result.length > 1 && i !== end && blanks.length === 1) result.push(...blanks);
    blanks = [];
    const indent = line.length - line.trimStart().length;
    if (indent <= scalarIndent) scalarIndent = -1;
    if (yamlScalar.test(line)) scalarIndent = indent;
    result.push(line);
  }
  return result;
}

export function formatNote(source: string): string {
  if (!source || /(?:%%|<!--)\s*linter-disable|^disabled rules:/im.test(source)) return source;
  const lines = source.split("\n");
  const kinds = blocks(lines);
  const output: string[] = [];
  let i = 0;
  if (kinds[0] === "yaml") {
    while (kinds[i] === "yaml") i++;
    output.push(...compactYaml(lines, i - 1));
  }

  const titles = new Set<number>();
  for (let n = i + 1; n < lines.length; n++) {
    if (kinds[n] !== "text" || !/^ {0,3}(?:=+|-+)\s*$/.test(lines[n]) || listKind(lines[n])) continue;
    for (let j = n - 1; j >= i && kinds[j] === "text" && lines[j].trim() &&
      !heading.test(lines[j]) && !listKind(lines[j]) && !/^\s*>/.test(lines[j]); j--) titles.add(j);
  }
  let blanks = 0, lastList = "", paragraph = false, inListOrQuote = false;
  for (; i < lines.length; i++) {
    const raw = lines[i], literal = kinds[i] === "protected";
    if (!literal && !raw.trim()) {
      blanks++;
      inListOrQuote = false;
      continue;
    }
    const list = literal ? "" : listKind(raw);
    const special = literal || heading.test(raw) || titles.has(i);
    if (special) inListOrQuote = false;
    if (!literal && (list || /^\s*>|^ {0,3}<\/?(?:div|section|table|details|summary)\b/i.test(raw))) inListOrQuote = true;
    const prose = !special && !inListOrQuote;
    const isUnderline = paragraph && !blanks && /^ {0,3}(?:=+|-+)\s*$/.test(raw);
    const needsGap = blanks || (paragraph && (special || !hardBreak.test(lines[i - 1]))) || (prose && !paragraph);
    const merge = list && !list.startsWith("empty") && lastList === list;
    if (!isUnderline && !merge && needsGap && (output.length || !prose)) output.push("");
    let line = raw;
    if (!literal) {
      line = mapInline(raw, s => s, linkLabel);
      if (!/^(?:\s*(?:>\s*)*(?:[-+*]|\d+[.)])(?: \[.\])? )$/.test(line)) {
        line = line.replace(/[ \t]+$/, spaces => spaces === "  " ? spaces : "");
      }
    }
    output.push(line);
    lastList = list;
    paragraph = prose;
    blanks = 0;
  }
  if (blanks && output.length) {
    if (!paragraph && blanks > 1) output.push("");
    if (source.endsWith("\n")) output.push("");
  }
  return output.join("\n");
}

export type NoteEdit = { from: number; to: number; insert: string; line: number; before: string; after: string };

// 对齐非空行，避免比较整篇文本的二次开销。实际写入只触碰变化的部分。
export function planEdits(source: string, formatted = formatNote(source)): NoteEdit[] {
  if (source === formatted) return [];
  const rows = (s: string) => [...s.matchAll(/[^\n]+/g)].filter(m => m[0].trim());
  const old = rows(source), next = rows(formatted);
  if (old.length !== next.length) throw Error("正文行数变化");
  let left = 0, right = 0, line = 1;
  const changes: NoteEdit[] = [];
  for (let i = 0; i <= old.length; i++) {
    const end = i === old.length ? source.length : old[i].index + old[i][0].length;
    const target = i === next.length ? formatted.length : next[i].index + next[i][0].length;
    const before = source.slice(left, end), after = formatted.slice(right, target);
    if (before !== after) {
      if (before.replace(/\s/g, "") !== after.replace(/\s/g, "")) throw Error("正文内容变化");
      let prefix = 0, suffix = 0;
      const limit = Math.min(before.length, after.length);
      while (prefix < limit && before[prefix] === after[prefix]) prefix++;
      while (suffix < limit - prefix && before.at(-suffix - 1) === after.at(-suffix - 1)) suffix++;
      changes.push({ from: left + prefix, to: end - suffix, insert: after.slice(prefix, after.length - suffix),
        line, before, after });
    }
    line += before.split("\n").length - 1;
    left = end;
    right = target;
  }
  return changes;
}

const header = /^\uFEFF?---[ \t]*\n([\s\S]*?)(?<=\n)(?:---|\.\.\.)[ \t]*(?=\n|$)/;

// 引号内的空行也可能影响 YAML 值。无法用宿主解析或值有差异时，拒绝提交。
export function sameProperties(source: string, formatted: string, parse: (s: string) => unknown) {
  const before = header.exec(source)?.[1], after = header.exec(formatted)?.[1];
  if (before === after) return true;
  if (before === undefined || after === undefined) return false;
  try { return JSON.stringify(parse(before)) === JSON.stringify(parse(after)); }
  catch { return false; }
}

// 实时阅览把属性区显示成一个组件。只替换其内部几行会被编辑器拒绝。
// 预览仍逐处展示差异，提交时合并为一个完整的属性区变更。
export function transactionEdits(source: string, formatted: string, edits: NoteEdit[]) {
  const old = header.exec(source)?.[0], next = header.exec(formatted)?.[0];
  const changes = edits.map(({ from, to, insert }) => ({ from, to, insert }));
  if (!old || !next || old === next) return changes;
  return [{ from: 0, to: old.length, insert: next }, ...changes.filter(c => c.from >= old.length)];
}

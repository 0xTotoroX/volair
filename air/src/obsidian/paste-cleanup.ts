// [INPUT] 纯文本、粘贴处所在行及被选中的文字。
// [OUTPUT] 去除断词、脚注残余、重复空行和标记，整理首尾、省略号和引用缩进。
// [POS] 只生成本次粘贴文本，目标位置及附件由事件处理器检查。
// [PROTOCOL] 不处理网址、代码、公式、表格和属性。
import { blocks, mapInline } from "./markdown-blocks";

export function isUrl(text: string): boolean {
  return /^(?:[a-z][a-z\d+.-]*:\/\/|mailto:|www\.)\S+$/i.test(text.trim());
}

function cleanRun(lines: string[]) {
  // 先接回换行断词，再处理单行标点。URL、代码和链接整体保留。
  const joined: string[] = [];
  for (const line of lines) {
    const last = joined.at(-1);
    if (last && /[^\s-][-‐][ \t]*$/.test(last) && /^\s*\w/.test(line) && !/(?:https?:\/\/|www\.)\S+$/.test(last)) {
      joined[joined.length - 1] = last.replace(/[-‐][ \t]*$/, "") + line.trimStart();
    } else joined.push(line);
  }
  return joined.map(line => mapInline(line, s => s
    .replace(/([^\s-])[-‐][ \t]+(?=\w)/g, "$1")
    .replace(/([^\d])[.,]\d+/g, "$1")
    .replace(/\.[ ]?\.[ ]?\./g, "…")))
    .join("\n").replace(/\n(?:[ \t]*\n){2,}/g, "\n\n");
}

export function cleanPaste(text: string, line: string, selected = ""): string {
  if (isUrl(text)) return text;
  if (!text.trim()) return "";
  const lines = text.split(/\r\n?|\n/);
  const types = blocks(lines);
  const parts: string[] = [];
  for (let i = 0; i < lines.length;) {
    if (types[i] !== "text") { parts.push(lines[i++]); continue; }
    const start = i;
    while (types[i] === "text") i++;
    parts.push(cleanRun(lines.slice(start, i)));
  }
  let result = parts.join("\n");
  if (types[0] === "text") result = result.trimStart();
  if (types.at(-1) === "text") result = result.trimEnd();
  const item = /^\s*(?:>\s*)*[-*+] /;
  const task = /^\s*(?:>\s*)*- \[.\] /;
  if (task.test(line) && !task.test(selected) && /^\s*- \[.\] /.test(result)) {
    result = result.replace(/^\s*- \[.\] /, "");
  } else if (item.test(line) && !item.test(selected)) {
    result = result.replace(/^\s*[-+*] /, "");
  }
  const prefix = line.match(/^(\s*(?:> ?)*> )/)?.[1];
  return prefix ? result.replaceAll("\n", "\n" + prefix) : result;
}

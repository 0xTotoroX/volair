// [INPUT] 按行拆分的 Markdown 和当前光标位置。
// [OUTPUT] 排版和粘贴共用的保护范围。保留结构化文本、内联代码及链接目的地。
// [POS] 只处理字符串，不解析或执行笔记中的 HTML。
// [PROTOCOL] 增加规则时同步核对嵌套引用、列表、未闭合块和行内语法。
export type Block = "text" | "yaml" | "protected";
const quotePrefix = /^(?:[ \t]*>[ \t]?)+/;
const delimiter = /^\s*\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)+\|?\s*$/;
const literal = /^ {0,3}(?:[-*+] |\d+[.)] )?(\x60{3,}|~{3,}|\$\$|\\\[|<!--|%%|<(?:pre|script|style|code|textarea)\b)/i;
const closing: Record<string, string> = { "$$": "$$", "\\[": "\\]", "<!--": "-->", "%%": "%%" };

export function blocks(lines: string[]): Block[] {
  const kinds = lines.map<Block>(() => "text");
  let i = 0;
  if (/^\uFEFF?---\s*$/.test(lines[0])) {
    const end = lines.findIndex((line, index) => index > 0 && /^(?:---|\.\.\.)\s*$/.test(line));
    if (end < 0) return kinds.fill("protected");
    i = end + 1;
    kinds.fill("yaml", 0, i);
  }
  for (; i < lines.length; i++) {
    const line = lines[i].replace(quotePrefix, "");
    const token = literal.exec(line)?.[1];
    if (token) {
      const start = i;
      if (/^[~\x60]/.test(token)) {
        const end = new RegExp("^\\s*" + token[0] + "{" + token.length + ",}\\s*$");
        while (++i < lines.length && !end.test(lines[i].replace(quotePrefix, ""))) { /* 保留完整围栏 */ }
      } else {
        const close = closing[token] ?? "</" + token.slice(1).toLowerCase() + ">";
        if (!line.slice(line.indexOf(token) + token.length).toLowerCase().includes(close)) {
          while (++i < lines.length && !lines[i].toLowerCase().includes(close)) { /* 未闭合则保护到末尾 */ }
        }
      }
      kinds.fill("protected", start, i + 1);
    } else if (line.includes("|") && i + 1 < lines.length &&
      (delimiter.test(lines[i + 1].replace(quotePrefix, "")) || /^\s*\|\s*:?-+:?\s*\|\s*$/.test(lines[i + 1]))) {
      const start = i++;
      while (i + 1 < lines.length && lines[i + 1].includes("|")) i++;
      kinds.fill("protected", start, i + 1);
    } else if (/^(?: {4}|\t)\s*\S/.test(line) && !/^\s*(?:[-+*]|\d+[.)])\s/.test(line)
      && (line.startsWith("\t") || i === 0 || !lines[i - 1].trim() || kinds[i - 1] !== "text")) {
      const start = i;
      // 缩进代码中的空行也要保持原样。普通段落中的缩进续行不算代码块。
      while (i + 1 < lines.length && (/^(?: {4}|\t)/.test(lines[i + 1]) || !lines[i + 1].trim())) i++;
      while (i > start && !lines[i].trim()) i--;
      kinds.fill("protected", start, i + 1);
    }
  }
  return kinds;
}

// 保留转义符、代码、数学、链接和 URL。链接文字只由手动的链接间距规则处理。
const inline = /\\.|(\x60+)[^\n]*?\1|\$\$[^\n]*?\$\$|\$[^$\n]+\$|!?\[\[[^\]\n]*\]\]|!?\[[^\]\n]*\]\((?:[^()\n]|\([^()\n]*\))*\)|(?:https?:\/\/|www\.)[^\s]+|<[^<>\n]+>/gi;

export function mapInline(line: string, text: (s: string) => string, token = (s: string) => s) {
  let result = "", start = 0;
  for (const m of line.matchAll(inline)) {
    result += text(line.slice(start, m.index)) + token(m[0]);
    start = m.index + m[0].length;
  }
  return result + text(line.slice(start));
}

export function protectedAt(lines: string[], kinds: Block[], row: number, column: number): boolean {
  if (kinds[row] !== "text") return true;
  for (const match of lines[row].matchAll(inline)) {
    if (column > match.index && column < match.index + match[0].length) return true;
  }
  return false;
}

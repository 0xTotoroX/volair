// [INPUT] 本库的文件扩展名、行号偏好和只读文本。
// [OUTPUT] 去重的扩展名、Prism 语言及与原文对应的着色范围。
// [POS] 纯数据规则，不访问磁盘或编辑器。
// [PROTOCOL] 更改默认值时核对已有配置和代码预览测试。
export const defaultExtensions = "txt,csv,tsv,html,srt,log,py,sh,js,mjs,patch,json3,ids,lock,path,sha256,json,jsonl,ndjson";
export type ReaderOptions = { extensions: string; showLineNumbers: boolean };

export function parseExtensions(input: string): string[] {
  const values = input.toLowerCase().split(/[\s,，]+/).filter(Boolean).map(s => s.replace(/^\./, ""));
  if (values.some(s => !/^[a-z0-9][a-z0-9_+-]*$/.test(s) ||
    ["md", "markdown", "canvas", "base"].includes(s) || Object.hasOwn(Object.prototype, s))) return [];
  return [...new Set(values)];
}

export function readerOptions(value: unknown): ReaderOptions {
  const saved = value as Partial<ReaderOptions> | null;
  return {
    extensions: typeof saved?.extensions === "string" ? saved.extensions : defaultExtensions,
    showLineNumbers: saved?.showLineNumbers !== false,
  };
}

const aliases = new Map(Object.entries({
  py: "python", sh: "bash", zsh: "bash", js: "javascript", mjs: "javascript", cjs: "javascript",
  ts: "typescript", patch: "diff", json3: "json", jsonl: "json", ndjson: "json", yml: "yaml",
}));

export function language(extension: string): string {
  const name = extension.toLowerCase();
  return aliases.get(name) ?? name;
}

type Token = string | Token[] | { type: string; content: Token };

// 只标色，不重新拼装原文。CodeMirror 的偏移量使用 UTF-16，换行统一按一个字符计算。
export function tokenRanges(tokens: Token, mark: (type: string, from: number, to: number) => void): number {
  let offset = 0;
  function walk(token: Token) {
    if (typeof token === "string") offset += token.length;
    else if (Array.isArray(token)) token.forEach(walk);
    else {
      const start = offset;
      walk(token.content);
      if (offset > start) mark(token.type, start, offset);
    }
  }
  walk(tokens);
  return offset;
}

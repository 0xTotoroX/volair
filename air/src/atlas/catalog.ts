// [INPUT] 本库当前目录、可打开的文件与名称、标题索引、排除规则。
// [OUTPUT] 以文件对象为身份的目录节点、直属可见计数与搜索匹配。
// [POS] 按需加载子树，仅搜索时枚举全库。不读取正文或写入索引。
// [PROTOCOL] 重命名后保留对象，点击时再核对路径。隐私路径不进跨目录搜索。
export interface Entry {
  path: string;
  name: string;
  children?: Entry[];
  parent: Entry | null;
}
export interface Source {
  root: Entry;
  roots(): Entry[];
  entries(): Entry[];
  exists(entry: Entry): boolean;
  exclude(entry: Entry): boolean;
  private(path: string): boolean;
  title(entry: Entry): string;
  heading(entry: Entry): string;
}
export type Branch = {
  entry: Entry;
  id: number;
  parent: Branch | null;
  title: string;
  depth: number;
  k: number;
  file: boolean;
  kids?: Branch[];
  count?: number;
};

const order = new Intl.Collator("zh-CN", { numeric: true });
export function catalog(source: Source) {
  const seen = new Map<Entry, Branch>();
  let id = 0;
  const visible = (entry: Entry) => !source.exclude(entry) && source.exists(entry);
  const accepts = (entry: Entry) => {
    for (let n: Entry | null = entry; n && n !== source.root; n = n.parent) if (!visible(n)) return false;
    return true;
  };
  const branch = (entry: Entry, k: number, parent: Branch | null): Branch => {
    const existing = seen.get(entry);
    if (existing) return existing;
    const node: Branch = {
      entry,
      id: id++,
      title: source.title(entry),
      k,
      parent,
      depth: parent ? parent.depth + 1 : 0,
      file: !entry.children,
    };
    seen.set(entry, node);
    if (entry.children) {
      let children: Branch[] | undefined;
      Object.defineProperties(node, {
        count: { get: () => children?.length ?? entry.children!.filter(visible).length },
        kids: {
          get: () =>
            (children ??= entry
              .children!.filter(visible)
              .sort((a, b) => Number(!!b.children) - Number(!!a.children) || order.compare(a.name, b.name))
              .map((e) => branch(e, k, node))),
        },
      });
    }
    return node;
  };
  const vault = branch(source.root, 0, null);
  const groups = source
    .roots()
    .filter(visible)
    .map((f, i) => branch(f, i % 4, vault));
  function locate(entry: Entry | undefined): Branch | undefined {
    if (!entry || !accepts(entry)) return;
    const cached = seen.get(entry);
    if (cached) return cached;
    const parent = locate(entry.parent ?? undefined);
    return parent?.kids?.find((n) => n.entry === entry);
  }
  const fold = (s: string) => s.normalize("NFKC").toLocaleLowerCase().trim();
  function search(term: string, scope?: Entry) {
    const query = fold(term);
    if (!query) return [];
    const candidates: { entry: Entry; score: number }[] = [];
    for (const entry of source.entries()) {
      if (entry === source.root || !accepts(entry)) continue;
      if (
        source.private(entry.path) &&
        (!scope || !source.private(scope.path) || !entry.path.startsWith(scope.path + "/"))
      )
        continue;
      const name = fold(entry.name),
        stem = name.replace(/\.md$/i, "");
      let score =
        stem === query || name === query ? 0 : stem.startsWith(query) ? 1 : name.includes(query) ? 2 : 3;
      if (score === 3 && !fold(source.heading(entry)).includes(query) && !fold(entry.path).includes(query))
        continue;
      candidates.push({ entry, score });
    }
    return candidates
      .sort(
        (a, b) =>
          a.score - b.score ||
          a.entry.path.length - b.entry.path.length ||
          order.compare(a.entry.path, b.entry.path),
      )
      .slice(0, 12)
      .map((c) => locate(c.entry))
      .filter((n): n is Branch => !!n);
  }
  return { vault, groups, locate, search, accepts };
}

export function segment<T>(entries: T[], focus: T | undefined, saved = 0) {
  if (entries.length <= 10) return { entries, page: 0, total: 1 };
  const size = 8,
    position = focus === undefined ? -1 : entries.indexOf(focus);
  const total = Math.ceil(entries.length / size);
  const page = position < 0 ? Math.max(0, Math.min(saved, total - 1)) : Math.floor(position / size);
  return { entries: entries.slice(page * size, (page + 1) * size), page, total };
}

// [INPUT] 本机目录例外、已索引的 Markdown 文件、链接和最近打开记录。
// [OUTPUT] 过滤后的三轨列表及有界的真实邻接子图，不保存笔记内容。
// [POS] 纯数据层，画面只接收过滤后的路径。
// [PROTOCOL] 禁止补造关系、引入未解析项或在过滤前按引用排序。
export type Note = { path: string; mtime: number };
export type Links = Record<string, Record<string, number>>;
export type OrbitPoint = { path: string; x: number; y: number; degree: number; hub: boolean };
export type OrbitData = {
  origin?: string;
  lanes: string[][];
  points: OrbitPoint[];
  edges: [number, number][];
};

export function isWithin(path: string, prefix: string): boolean {
  return path === prefix || path.startsWith(prefix + "/");
}

// 本机排除项按完整目录段比较。即使卷区分大小写，隐藏时也保守处理同名路径。
export function hiddenPath(path: string, hidden: readonly string[]): boolean {
  const value = path.normalize("NFC").toLowerCase();
  return hidden.some(p => isWithin(value, p.normalize("NFC").toLowerCase()));
}

export function normalizePaths(text: string): string[] {
  return [...new Set(text.split(/\r?\n/).map(s => s.trim().replace(/^\/+|\/+$/g, "").normalize("NFC")).filter(Boolean))];
}

export function personalRoot(name: string): boolean {
  return /^(?:[A-Z] )?个人空间$/i.test(name);
}

// 例外只解除第一段目录名带来的限制。下级的独立保护、隐藏和排除仍然优先。
export function privatePath(path: string, hidden: readonly string[], ordinaryRoots: readonly string[] = []): boolean {
  const value = path.normalize("NFC");
  const root = value.split("/", 1)[0];
  return (personalRoot(root) && !ordinaryRoots.includes(root)) ||
    /(?:^|\/)(?:账号|家庭健康|随笔与日记|财务保险)(?:\/|$)/.test(value) ||
    hiddenPath(value, hidden);
}

const byName = (a: string, b: string) => a < b ? -1 : a > b ? 1 : 0;
const anchors = [[-48, -56], [39, 53], [44, -55], [-43, 63], [1, -20], [80, 0], [-76, 9]];

// 在球面上均匀采样，每个邻居选离自己簇中心最近的空位。只改变位置，不增删边。
function spread(points: OrbitPoint[], hubs: number) {
  const count = points.length - hubs;
  const places = Array.from({ length: count }, (_, i) => {
    const z = (i + .5) / count;
    const angle = i * 2.399963, radius = 112 * Math.sqrt(1 - z * z);
    return { x: radius * Math.cos(angle), y: radius * Math.sin(angle) };
  });
  for (let i = hubs; i < points.length; i++) {
    const p = points[i];
    let best = 0, cost = Infinity;
    for (let j = 0; j < places.length; j++) {
      const goal = places[j];
      const distance = (goal.x - p.x) ** 2 + (goal.y - p.y) ** 2;
      if (distance < cost) { best = j; cost = distance; }
    }
    const slot = places[best];
    places[best] = places[places.length - 1];
    places.pop();
    p.x = slot.x;
    p.y = slot.y;
  }
}

// 先按真实邻接度选中心，优先让不同目录都有代表，再绕各自中心排布邻居。
// 中央留出进入完整图谱的热区。屏幕坐标不参与链接判断。
function constellation(adj: Map<string, Set<string>>, ranked: string[]) {
  const hubs: string[] = [], groups = new Set<string>();
  for (const key of ranked) {
    const group = key.split("/", 1)[0];
    if (groups.has(group) || adj.get(key)!.size < 2) continue;
    groups.add(group);
    hubs.push(key);
    if (hubs.length === anchors.length) break;
  }
  for (const key of ranked) {
    if (hubs.length === anchors.length) break;
    if (!hubs.includes(key)) hubs.push(key);
  }
  const points: OrbitPoint[] = [], index = new Map<string, number>();
  function add(path: string, x: number, y: number, hub: boolean) {
    index.set(path, points.length);
    points.push({ path, x, y, degree: adj.get(path)!.size, hub });
  }
  hubs.forEach((key, i) => add(key, anchors[i][0], anchors[i][1], true));
  const visited = new Set(hubs);
  const fronts = hubs.map(hub => [hub]);
  // 一轮一层。所有点均能追溯到至少一条实际链接。
  for (let pass = 0; pass < 2; pass++) {
    fronts.forEach((front, i) => {
      const start = points.length;
      const next: string[] = [];
      for (const item of front) {
        for (const path of [...adj.get(item)!].sort(byName)) {
          if (visited.has(path)) continue;
          const j = points.length - start;
          const a = (j + i * 3 + pass * 9) * 2.399963;
          const r = pass ? 29 + Math.sqrt(j + 1) * 5 : 8 + Math.sqrt(j + 1) * 5.8;
          const x = anchors[i][0] + r * Math.cos(a), y = anchors[i][1] + r * Math.sin(a);
          const factor = Math.min(1, 113 / Math.hypot(x, y));
          add(path, x * factor, y * factor, false);
          next.push(path);
          visited.add(path);
          if (next.length === (pass ? 12 : 26)) break;
        }
        if (next.length === (pass ? 12 : 26)) break;
      }
      fronts[i] = next;
    });
  }
  spread(points, hubs.length);
  const edges: [number, number][] = [];
  points.forEach((p, i) => {
    for (const neighbor of adj.get(p.path)!) {
      const j = index.get(neighbor);
      if (j !== undefined && j > i) edges.push([i, j]);
    }
  });
  edges.sort(([a, b], [c, d]) => a - c || b - d);
  return { points, edges };
}

export function buildOrbit(files: Note[], links: Links, history: string[], allow: (path: string) => boolean): OrbitData {
  const allowed = files.filter(f => f.path.endsWith(".md") && allow(f.path));
  const adj = new Map(allowed.map(f => [f.path, new Set<string>()]));
  for (const [path, neighbors] of adj) {
    for (const to of Object.keys(links[path] ?? {})) {
      if (to === path || !adj.has(to)) continue;
      neighbors.add(to);
      adj.get(to)!.add(path);
    }
  }
  const order = (a: string, b: string) => adj.get(b)!.size - adj.get(a)!.size || byName(a, b);
  const ranked = [...adj.keys()].filter(k => adj.get(k)!.size).sort(order);
  const recent = [...new Set(history.filter(path => adj.has(path)))].slice(0, 10);
  const modified = allowed.sort((a, b) => b.mtime - a.mtime || byName(a.path, b.path)).slice(0, 10).map(f => f.path);
  const origin = recent[0];
  const related = origin ? [...adj.get(origin)!].sort(order).slice(0, 10) : [];
  return { origin, lanes: [recent, modified, related], ...constellation(adj, ranked) };
}

export const tracks = [
  { angle: -.58, a: 210, b: 75 },
  { angle: .33, a: 196, b: 95 },
  { angle: -1.08, a: 181, b: 116 },
];

export function positions(lane: number) {
  const { angle, a, b } = tracks[lane];
  const offsets = lane === 2 ? [-.08, Math.PI - .08, -.68, Math.PI - .68] : [.18, Math.PI + .18, -.61, Math.PI - .61];
  return offsets.map(t => ({
    x: a * Math.cos(t) * Math.cos(angle) - b * Math.sin(t) * Math.sin(angle),
    y: a * Math.cos(t) * Math.sin(angle) + b * Math.sin(t) * Math.cos(angle),
  }));
}

// [INPUT] 合成目录、双链、隐私边界和三轨位置。
// [OUTPUT] 验证可见范围、关系真实性、空态、密度与稳定性。
// [POS] bun test air/orbit.test.ts
// [PROTOCOL] 不将真实的笔记路径或访问历史加入测试。
import { expect, test } from "bun:test";
import { buildOrbit, isWithin, normalizePaths, positions, privatePath, type Links } from "./src/obsidian/orbit-data";

const notes = (...names: string[]) => names.map((path, mtime) => ({ path, mtime }));
const allow = (path: string) => !privatePath(path, ["隐藏"]);
const a = "甲.md", b = "乙.md", c = "丙.md", secret = "隐藏/密.md";

test("先过滤三轨、枢纽及关系，再排名；未解析、非笔记及自环不参与", () => {
  const data = buildOrbit(notes(a, b, c, "附件.pdf", secret), {
    [a]: { [b]: 4, [a]: 5, [secret]: 50, "不存在.md": 1 },
    [b]: { [a]: 2 }, [secret]: { [b]: 1, [c]: 1 },
  }, [secret, "不存在.md", "附件.pdf", a, b, a], allow);
  expect(data.lanes).toEqual([[a, b], [c, b, a], [b]]);
  expect(data.points).toHaveLength(2);
  expect(data.edges).toHaveLength(1);
  expect(data.points.map(p => p.degree)).toEqual([1, 1]);
  expect(JSON.stringify(data)).not.toContain(secret);
});

test("上一条有效笔记同时考虑出链和入链，孤立笔记不虚构关联", () => {
  const data = buildOrbit(notes(a, b, c), { [a]: { [b]: 1 }, [c]: { [a]: 1 } }, [a], allow);
  expect(data.origin).toBe(a);
  expect(new Set(data.lanes[2])).toEqual(new Set([b, c]));
  expect(buildOrbit(notes(a), {}, [a], allow).lanes[2]).toEqual([]);
  expect(buildOrbit([], {}, [], allow)).toEqual({ origin: undefined, lanes: [[], [], []], points: [], edges: [] });
});

test("同名文件保持各自路径，忽略路径区分目录边界和组合字符", () => {
  const hidden = normalizePaths(" /秘密/ \n\n秘密\ncafe\u0301");
  expect(hidden).toEqual(["秘密", "café"]);
  expect(privatePath("秘密/a.md", hidden)).toBeTrue();
  expect(privatePath("cafe\u0301/a.md", hidden)).toBeTrue();
  expect(privatePath("秘密花园/a.md", hidden)).toBeFalse();
  expect(privatePath("C 个人空间/临时.md", [])).toBeTrue();
  expect(privatePath("其他/账号/示例.md", [])).toBeTrue();
  expect(isWithin("test.md/name","test")).toBeFalse();
  const x = "甲/文章.md", y = "乙/文章.md";
  expect(buildOrbit(notes(x, y), {}, [x, y], allow).lanes[0]).toEqual([x, y]);
});

test("大型图谱限制绘制节点，所有连线都可从原链接验证，输入顺序不影响布局", () => {
  const paths = Array.from({length: 2500}, (_, i) => (i % 4) + "/" + i + ".md");
  const links: Links = {};
  paths.forEach((path, i) => { links[path] = { [paths[i % 7]]: 1, [paths[(i + 1) % paths.length]]: 2 }; });
  const files = notes(...paths);
  const data = buildOrbit(files, links, paths, allow);
  expect(data.lanes.every(l => l.length <= 10)).toBeTrue();
  expect(data.points.length).toBeLessThanOrEqual(273);
  expect(data.points.length).toBeGreaterThan(100);
  expect(data.points.every(p => Math.hypot(p.x, p.y) <= 113.01)).toBeTrue();
  expect(data.edges.every(([i,j]) => {
    const x = data.points[i].path, y = data.points[j].path;
    return i < j && (links[x][y] || links[y][x]);
  })).toBeTrue();
  expect(buildOrbit([...files].reverse(), links, paths, allow)).toEqual(data);
});

test("轨道热区分开，留出中央球体", () => {
  const all = [0,1,2].flatMap(positions);
  for (const p of all) {
    expect(Math.hypot(p.x,p.y)).toBeGreaterThan(140);
    expect(all.filter(x => x !== p).every(x=> Math.hypot(x.x-p.x,x.y-p.y)>45)).toBeTrue();
  }
});

test("按完整根路径取消个人空间默认保护，不影响其他目录和独立保护",()=>{
  const ordinary=["C 个人空间"];
  for (const path of ["C 个人空间","C 个人空间/资料/参考.md"]) {
    expect(privatePath(path,[])).toBeTrue();
    expect(privatePath(path,[],ordinary)).toBeFalse();
  }
  for (const path of ["个人空间/样本.md","B 个人空间/样本.md","C 个人空间/账号",
    "C 个人空间/家庭健康/样本.md","C 个人空间/随笔与日记","C 个人空间/资料/财务保险/记录.md"]) {
    expect(privatePath(path,[],ordinary)).toBeTrue();
  }
  expect(privatePath("C 个人空间/资料/参考.md",["C 个人空间/资料"],ordinary)).toBeTrue();
  expect(privatePath("C 个人空间/资料/参考.md",[],["C"])).toBeTrue();
});

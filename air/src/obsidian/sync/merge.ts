// [INPUT] Air 刚触发的普通合并、Git 的 AUTO_MERGE 树和本机许可指纹。
// [OUTPUT] 可信冲突现场的只读快照及限定文件范围的合并提交。
// [POS] 只在同步引擎持有 VaultGuard 和执行权时使用。
// [PROTOCOL] 本机凭据只写摘要，预览不写库。按索引和原文重新验证全部文件后才能整体提交。
import { createHash, randomUUID } from "node:crypto";
import {
  chmodSync, constants, copyFileSync, existsSync, linkSync, lstatSync, mkdtempSync, readFileSync,
  renameSync, rmSync, unlinkSync, writeFileSync,
} from "node:fs";
import { join } from "node:path";
import { ConflictError, parseConflict, resolveText, type ConflictChoice, type ConflictFile, type ConflictSnapshot } from "./conflicts";
import { git } from "./git";
import { Repository, Stop } from "./repository";

function digest(value: string | Buffer) { return createHash("sha256").update(value).digest("hex"); }
function stale(): never { throw new ConflictError("stale"); }
function unsupported(): never { throw new ConflictError("unsupported"); }
function record(path: string) {
  const stat = lstatSync(path, { bigint: true });
  if (!stat.isFile() || stat.nlink !== 1n) unsupported();
  return [stat.dev, stat.ino, stat.birthtimeNs, stat.mtimeNs].join(":");
}

function metadata(repo: Repository) {
  const file = join(repo.dir, "MERGE_HEAD");
  if (!existsSync(file)) throw new ConflictError("untrusted");
  const token = record(file);
  const remote = readFileSync(file, "utf8").trim();
  if (!/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(remote)) unsupported();
  const auto = join(repo.dir, "AUTO_MERGE");
  if (!existsSync(auto)) unsupported();
  record(auto);
  const tree = readFileSync(auto, "utf8").trim();
  if (tree.length !== remote.length || !/^[a-f0-9]+$/.test(tree)) unsupported();
  return { token, remote, tree };
}

async function stamp(repo: Repository, key: string) {
  repo.checkLocks(true);
  const meta = metadata(repo);
  const head = await repo.head();
  const entries = await repo.git("ls-files", "--stage", "-z");
  const id = digest(JSON.stringify([key, meta, head, digest(entries)]));
  return { ...meta, id, entries, head };
}

function receipt(store: string, key: string) { return join(store, "merge-" + key); }

export async function rememberMerge(repo: Repository, store: string, key: string, head: string,
  remote: string, validate: () => Promise<void>) {
  if (!existsSync(join(repo.dir, "MERGE_HEAD")) || !existsSync(join(repo.dir, "AUTO_MERGE"))) return;
  const merge = await stamp(repo, key);
  if (merge.head !== head || merge.remote !== remote || !/ [123]\t/.test(merge.entries)) return;
  await validate();
  if (metadata(repo).token !== merge.token) return;
  const file = receipt(store, key), temp = file + "." + randomUUID();
  writeFileSync(temp, merge.id, { flag: "wx", mode: 0o600, flush: true });
  try { renameSync(temp, file); }
  finally { if (existsSync(temp)) unlinkSync(temp); }
  // 同一路径的多个索引阶段只计一次。只返回数量，不在提醒中显示路径或读取正文。
  const files = new Set<string>();
  for (const entry of merge.entries.split("\0")) {
    const at = entry.indexOf("\t");
    if (at >= 0 && / [123]$/.test(entry.slice(0, at))) files.add(entry.slice(at + 1));
  }
  if (files.size && [...files].every(path => /\.md$/i.test(path))) return files.size;
}

// 对照 ort 留下的完整树。正常的自动合并项必须原样在索引中，不能带入后来新增的暂存。
function paths(entries: string, tree: string) {
  const blobs = new Map<string, string>();
  for (const line of tree.split("\0").filter(Boolean)) {
    const at = line.indexOf("\t");
    blobs.set(line.slice(at + 1), line.slice(0, at).replace(" blob ", " "));
  }
  const unmerged = new Map<string, Map<string, string>>();
  for (const line of entries.split("\0").filter(Boolean)) {
    const at = line.indexOf("\t"), path = line.slice(at + 1);
    const [mode, oid, stage] = line.slice(0, at).split(" ");
    if (path.includes("\ufffd")) unsupported();
    if (stage === "0") {
      if (blobs.get(path) !== mode + " " + oid) stale();
      blobs.delete(path);
    } else {
      if (mode !== "100644" || !/\.md$/i.test(path)) unsupported();
      const stages = unmerged.get(path) ?? new Map<string, string>();
      stages.set(stage, oid);
      unmerged.set(path, stages);
    }
  }
  if (!unmerged.size || unmerged.size > 100 || unmerged.size !== blobs.size) unsupported();
  return [...unmerged].map(([path, stages]) => {
    const blob = blobs.get(path);
    if (!blob?.startsWith("100644 ") || !["123", "23"].includes([...stages.keys()].join(""))) unsupported();
    return { path, oid: blob.slice(7), stages };
  });
}

function readNote(root: string, path: string) {
  const parts = path.split("/");
  if (parts.some(p => !p || p === "." || p === ".." || /^\.git$/i.test(p) || /[\\\x00-\x1f]/.test(p))) unsupported();
  let parent = root;
  for (const part of parts.slice(0, -1)) {
    parent = join(parent, part);
    if (!lstatSync(parent).isDirectory()) unsupported();
  }
  const file = join(root, path), identity = record(file);
  const stat = lstatSync(file);
  if (stat.size > 4 * 1024 * 1024 || (stat.mode & 0o111) !== 0) unsupported();
  const data = readFileSync(file);
  if (data.includes(0) || !Buffer.from(data.toString("utf8")).equals(data)) unsupported();
  return { file, data, identity, mode: stat.mode & 0o777 };
}

// Git 为了让下一个标记独占一行会临时补换行。文件末尾按实际阶段对象校正。
async function endings(repo: Repository, file: ConflictFile, stages: Map<string, string>) {
  if (file.tail) return;
  const last = file.blocks[file.blocks.length - 1];
  for (const [name, stage] of [["base", "1"], ["local", "2"], ["remote", "3"]] as const) {
    const text = last[name], oid = stages.get(stage);
    if (!oid || !text?.endsWith("\n")) continue;
    const raw = await repo.git("cat-file", "blob", oid);
    if (raw.includes("\0")) unsupported();
    const trimmed = text.slice(0, -1);
    if (!raw.endsWith("\n") && raw.endsWith(trimmed)) last[name] = trimmed;
  }
}

export async function readMerge(repo: Repository, store: string, key: string) {
  const file = receipt(store, key);
  if (!existsSync(file)) throw new ConflictError("untrusted");
  const merge = await stamp(repo, key);
  if (readFileSync(file, "utf8") !== merge.id) stale();
  const entries = paths(merge.entries, await repo.git("ls-tree", "-r", "-z", merge.tree));
  const changes = await repo.status();
  if (changes.some(line => line[1] !== " " && !["UU", "AA"].includes(line.slice(0, 2)))) stale();
  let size = 0;
  const identities: string[] = [];
  const files = entries.map(({ path, oid, stages }) => {
    const note = readNote(repo.root, path);
    size += note.data.length;
    if (size > 12 * 1024 * 1024) unsupported();
    const hash = createHash(oid.length === 40 ? "sha1" : "sha256");
    if (hash.update("blob " + note.data.length + "\0").update(note.data).digest("hex") !== oid) stale();
    identities.push(note.identity);
    return parseConflict(path, note.data.toString("utf8"), stages.has("1"), merge.remote);
  });
  for (const [i, entry] of entries.entries()) await endings(repo, files[i], entry.stages);
  const snapshot: ConflictSnapshot = { id: digest(JSON.stringify([merge.id, identities])), files };
  return { snapshot, identities, head: merge.head, remote: merge.remote, token: merge.token, tree: merge.tree };
}

type Check = () => Promise<void>;
type Preview = Awaited<ReturnType<typeof readMerge>>;

// 只在私有索引把冲突路径的 1/2/3 阶换成用户确认的 0 阶，其他条目一律继承。
async function prepare(repo: Repository, dir: string, index: string, preview: Preview, text: string[], check: Check) {
  const next = text.map((value, i) => {
    const path = join(dir, "new-" + i);
    writeFileSync(path, value, { flag: "wx", mode: 0o600, flush: true });
    return path;
  });
  await check();
  const hashes = (await repo.git("hash-object", "-w", "--no-filters", "--", ...next)).trim().split("\n");
  const zero = "0".repeat(preview.head.length);
  const input = preview.snapshot.files.map(({ path }, i) => {
    if (hashes[i]?.length !== zero.length) stale();
    return "0 " + zero + "\t" + path + "\0" + "100644 " + hashes[i] + "\t" + path + "\0";
  }).join("");
  await check();
  await git(repo.root, ["update-index", "-z", "--index-info"], index, input);
  await check();
  const tree = (await git(repo.root, ["write-tree"], index)).trim();
  return { next, tree };
}

function installNotes(repo: Repository, dir: string, preview: Preview, next: string[], text: string[]) {
  const notes = preview.snapshot.files.map(({ path, original }, i) => {
    const note = readNote(repo.root, path);
    if (note.identity !== preview.identities[i] || !note.data.equals(Buffer.from(original))) stale();
    chmodSync(next[i], note.mode);
    return { ...note, path, backup: join(dir, "old-" + i), replacement: record(next[i]) };
  });
  const restore = () => {
    for (const [i, note] of notes.entries()) {
      if (!existsSync(note.backup)) continue;
      try {
        const current = readNote(repo.root, note.path);
        if (current.identity === note.replacement && current.data.equals(Buffer.from(text[i]))) {
          renameSync(note.backup, note.file);
        }
      } catch { /* 用户另有写入时保留现场，原版本仍由 Git 的合并树持有。 */ }
    }
  };
  try {
    for (const [i, note] of notes.entries()) {
      if (record(note.file) !== note.identity) stale();
      linkSync(note.file, note.backup);
      renameSync(next[i], note.file);
    }
  } catch (error) { restore(); throw error; }
  return restore;
}

export async function commitMerge(repo: Repository, store: string, key: string,
  requested: ConflictSnapshot, choices: readonly ConflictChoice[], check: Check, committed: () => void) {
  const preview = await readMerge(repo, store, key);
  if (requested.id !== preview.snapshot.id || JSON.stringify(requested.files) !== JSON.stringify(preview.snapshot.files)) stale();
  const text = resolveText(preview.snapshot, choices);
  await check();
  const real = join(repo.dir, "index");
  const dir = mkdtempSync(join(repo.dir, "air-merge-")), index = join(dir, "index");
  try {
    copyFileSync(real, index, constants.COPYFILE_EXCL);
    const initial = digest(readFileSync(index));
    const { next, tree } = await prepare(repo, dir, index, preview, text, check);
    const current = await readMerge(repo, store, key);
    if (current.snapshot.id !== preview.snapshot.id) stale();
    await check();
    await repo.withIndexLock(index, async assertHeld => {
      if (await repo.head() !== preview.head) stale();
      await check();
      const meta = metadata(repo);
      if (digest(readFileSync(real)) !== initial || meta.token !== preview.token ||
          meta.remote !== preview.remote || meta.tree !== preview.tree) stale();
      assertHeld();
      const restore = installNotes(repo, dir, preview, next, text);
      try {
        await git(repo.root, ["commit", "-m", "解决 " + preview.snapshot.files.length + " 篇笔记的合并冲突"], index);
      } catch (error) {
        if (await repo.head() === preview.head && existsSync(join(repo.dir, "MERGE_HEAD"))) restore();
        throw error;
      }
      committed();
      assertHeld();
      renameSync(index, real);
    });
    const [head, actualTree, ...parents] = (await repo.git("log", "-1", "--format=%H %T %P")).trim().split(" ");
    if (actualTree !== tree || parents.join(" ") !== preview.head + " " + preview.remote) throw new Stop("changed");
    unlinkSync(receipt(store, key));
    return head;
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

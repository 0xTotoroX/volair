// [INPUT] 只读合并快照和用户逐段选择。
// [OUTPUT] 仅驻留内存的合并草稿、当前文件进度和最终预览。
// [POS] 选择不启动 Git，也不向笔记写入冲突内容。
// [PROTOCOL] 不默认选择任何版本，修改手写草稿后须重新采用。
import { renderConflict, type ConflictBlock, type ConflictChoice, type ConflictSnapshot } from "./conflicts";

export type Side = Exclude<ConflictChoice["kind"], "manual">;
export class MergeDraft {
  private choices = new Map<string, ConflictChoice>();
  readonly edits = new Map<string, string>();
  readonly total: number;
  fileIndex = 0;
  blockIndex = 0;
  constructor(readonly snapshot: ConflictSnapshot) {
    this.total = snapshot.files.reduce((sum, file) => sum + file.blocks.length, 0);
  }
  get file() { return this.snapshot.files[this.fileIndex]; }
  get block() { return this.file.blocks[this.blockIndex]; }
  get pending() { return this.total - this.choices.size; }
  get selected() { return this.choices.get(this.block.id); }
  get decisions() { return [...this.choices.values()]; }
  get preview() { return renderConflict(this.file, this.decisions); }
  remaining(fileIndex: number) {
    return this.snapshot.files[fileIndex].blocks.filter(b => !this.choices.has(b.id)).length;
  }
  openFile(index: number) {
    this.fileIndex = index;
    this.blockIndex = Math.max(0, this.file.blocks.findIndex(b => !this.choices.has(b.id)));
  }
  nextPending() {
    if (!this.pending) return;
    for (let offset = 0; offset < this.snapshot.files.length; ++offset) {
      const index = (offset + this.fileIndex) % this.snapshot.files.length;
      if (this.remaining(index)) { this.openFile(index); return; }
    }
  }
  choose(side: Side) {
    if (side === "base" && this.block.base === undefined) return;
    this.choices.set(this.block.id, {id:this.block.id, kind:side});
  }
  reset() { this.choices.delete(this.block.id); }
  edit(text: string) {
    this.reset();
    this.edits.set(this.block.id, text);
  }
  manual(text: string) {
    const b = this.block;
    const newline = b.original.includes("\r\n") ? "\r\n" : "\n";
    const value = text.replace(/\r?\n/g, newline);
    const atEnd = this.blockIndex === this.file.blocks.length - 1 && !this.file.tail;
    this.edits.set(b.id, text);
    this.choices.set(b.id, {id:b.id, kind:"manual", text:value && !atEnd && !value.endsWith("\n") ? value+newline : value});
  }
  get result(): string | undefined {
    const choice = this.selected;
    if (!choice) return;
    return chosenText(this.block, choice);
  }
}

// 预览与最终写入使用同一渲染函数，覆盖双方原文末尾都没有换行的情况。
export function chosenText(b: ConflictBlock, choice: ConflictChoice) {
  return renderConflict({ path: "", original: b.original, blocks: [{ ...b, before: "" }], tail: "" }, [choice]);
}

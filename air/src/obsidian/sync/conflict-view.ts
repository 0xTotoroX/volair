// [INPUT] 用户主动打开的 Git 状态页、授权会话与本次冲突快照。
// [OUTPUT] 文件列表、逐块对照、手写、整篇预览与一次提交入口。
// [POS] 仅处理本机 Markdown，不渲染外部内容、不把任一版本交给 AI。
// [PROTOCOL] 关闭前不自动落盘，提交须重新核对授权、文件、索引和编辑器。
import { Notice } from "obsidian";
import { MergeDraft, chosenText, type Side } from "./choices";
import type { ConflictResult, ConflictSnapshot } from "./conflicts";
import type { Session } from "./session";

type Feedback = (result: ConflictResult) => string;
const labels = { local:"保留本机", remote:"保留远端", both:"保留两者", base:"保留共同版本", manual:"手动合并" };

function button(el: HTMLElement, text: string, click: () => void, cls = "") {
  const b = el.createEl("button", { text, cls, type:"button" });
  b.onclick = click;
  return b;
}
// 只突出首尾相同部分之间的差异。按码点切分，原文按纯文本展示。
function contrast(el: HTMLElement, text: string, other: string) {
  if (!text || text === other || text.length + other.length > 65536) {
    segment(el, text);
    return;
  }
  const line = el.createEl("pre", { cls: "air-merge-text" });
  const a = Array.from(text), b = Array.from(other);
  let first = 0, last = 0;
  while (first < a.length && a[first] === b[first]) first++;
  while (last < Math.min(a.length, b.length) - first &&
    a[a.length-last-1] === b[b.length-last-1]) last++;
  line.append(a.slice(0, first).join(""));
  line.createEl("mark", { text: a.slice(first,a.length-last).join("") });
  line.append(a.slice(a.length-last).join(""));
}
function segment(el: HTMLElement, text: string) {
  el.createEl("pre", { text: text || "（空段，选择后将删除这部分）", cls:"air-merge-text" });
}

export function conflictNotice(result: ConflictResult, fallback: Feedback) {
  if (result.committed && result.state !== "synced") return "已在本机合并，远端尚未核实。请检查 Git 状态后再同步。";
  switch(result.issue) {
    case "stale": return "冲突内容或暂存区已经变化。请退出后重新检查。";
    case "untrusted": return "无法确认这次合并由本机 Air 发起。请在 Git 中处理。";
    case "unsupported": return "含非文本、删除或无法安全解析的冲突。请在 Git 中处理整次合并。";
    case "invalid": return "请检查选择和手写内容，移除残留的冲突标记。";
    default: return fallback(result);
  }
}

export class ConflictView {
  private draft: MergeDraft;
  private previewing = false;
  private manual = false;
  private saving = false;
  private disposed = false;
  private submit?: HTMLButtonElement;
  private counter?: HTMLElement;

  private message = "";

  constructor(private root: HTMLElement, private session: Session, snapshot: ConflictSnapshot,
    private allowed: () => boolean, private finish: () => void, private feedback: Feedback) {
    this.draft = new MergeDraft(snapshot);
  }

  dispose() {
    this.disposed = true;
    this.root.empty();
  }

  render() {
    if (this.disposed) return;
    if (!this.allowed()) { this.finish(); return; }
    const d = this.draft, root = this.root;
    root.empty();
    const layout = root.createDiv("air-merge");
    const files = layout.createEl("nav", {attr:{"aria-label":"冲突文件"}});
    files.createEl("strong", {text:"冲突文件 · " + d.snapshot.files.length});
    d.snapshot.files.forEach((f,i)=>{
      const b = button(files,"",()=>{ d.openFile(i); this.jump(); },"air-merge-file");
      b.title = f.path;
      b.setAttribute("aria-current", String(i===d.fileIndex));
      b.createSpan({text:f.path});
      const n=d.remaining(i);
      b.createSpan({text:n ? String(n) : "✓", attr:{"aria-label":n ? "待处理 "+n+" 处" : "已选择"}});
    });
    const main = layout.createDiv("air-merge-main");
    const bar = main.createDiv("air-merge-bar");
    bar.createEl("strong",{text:d.file.path});
    button(bar,this.previewing ? "返回对照" : "整篇预览",()=>{
      this.previewing=!this.previewing;
      this.render();
    });
    if (this.previewing) {
      if (d.remaining(d.fileIndex)) main.createEl("p",{text:"未选择的段落仍显示冲突标记。"});
      segment(main,d.preview);
    } else this.compare(main);
    root.createDiv({cls:"air-merge-error",text:this.message,attr:{role:"alert"}});
    const footer=root.createDiv("air-merge-footer");
    this.counter=footer.createSpan({attr:{role:"status"}});
    button(footer,"取消",()=>this.finish()).disabled=this.saving;
    this.submit=button(footer,"确认并继续同步",()=>void this.save(),"mod-cta");
    this.updateProgress();
    if (this.saving) root.querySelectorAll("button,textarea").forEach(item=>item.setAttribute("disabled",""));
  }

  private jump() {
    this.previewing=false;
    this.manual=false;
    this.message="";
    this.render();
  }

  private updateProgress() {
    const d=this.draft;
    if (this.counter) this.counter.textContent=this.saving ? "正在合并并核对远端…"
      : d.pending ? "还有 "+d.pending+" 处未选择" : "已选完 "+d.total+" 处。确认后将提交合并并推送。";
    if (this.submit) this.submit.disabled=!!d.pending || this.saving;
  }

  private compare(main: HTMLElement) {
    const d=this.draft,b=d.block;
    const bar=main.createDiv("air-merge-pager");
    button(bar,"上一处",()=>{d.blockIndex--;this.jump();}).disabled=!d.blockIndex;
    bar.createSpan({text:(d.blockIndex+1)+" / "+d.file.blocks.length});
    button(bar,"下一处",()=>{d.blockIndex++;this.jump();}).disabled=d.blockIndex+1===d.file.blocks.length;
    if (d.pending && d.selected) button(bar,"跳到未处理",()=>{d.nextPending();this.jump();});
    const before=b.before.trimEnd().split("\n").slice(-2).join("\n").trim();
    if (before) main.createDiv({text:before,cls:"air-merge-context"});
    const pair=main.createDiv("air-merge-pair");
    const choose=(el:HTMLElement, side:Side)=>{
      const control=button(el,labels[side],()=>{d.choose(side);this.jump();});
      control.setAttribute("aria-pressed",String(d.selected?.kind===side));
    };
    for(const side of ["local","remote"] as const){
      const box=pair.createDiv("air-merge-side");
      box.createEl("strong",{text:side==="local"?"本机":"远端"});
      contrast(box,b[side],side==="local" ? b.remote : b.local);choose(box,side);
    }
    if(b.base!==undefined) {
      const detail=main.createEl("details");
      detail.createEl("summary",{text:"查看共同版本"});
      segment(detail,b.base);choose(detail,"base");
    }
    const row=main.createDiv("air-merge-options");
    choose(row,"both");
    button(row,labels.manual,()=>{this.manual=true; this.render(); this.root.querySelector("textarea")?.focus();});
    if(d.selected)button(row,"撤销选择",()=>{d.reset();this.jump();});
    if (this.manual) {
      const input=main.createEl("textarea",{attr:{rows:"5","aria-label":"手动合并正文",spellcheck:"false"}});
      input.value=d.edits.get(b.id) ?? d.result ?? chosenText(b,{id:b.id,kind:"both"});
      const apply=button(main,"采用手写内容",()=>{d.manual(input.value);this.jump();});
      const sync=()=>{
        d.edit(input.value);
        apply.textContent=input.value ? "采用手写内容":"确认删除本段";
        this.updateProgress();
        const badge=this.root.querySelector(".air-merge-file[aria-current=true] span:last-child");
        const count=d.remaining(d.fileIndex);
        if(badge){ badge.textContent=String(count); badge.setAttribute("aria-label","待处理 "+count+" 处"); }
      };
      sync();
      input.oninput=sync;
    } else if (d.selected) {
      const sample=main.createDiv("air-merge-result");
      sample.createEl("strong",{text:"已选 · "+labels[d.selected.kind]});
      segment(sample,d.result ?? "");
    }
    const after=(d.file.blocks[d.blockIndex+1]?.before ?? d.file.tail).trimStart().split("\n").slice(0,2).join("\n").trimEnd();
    if(after)main.createDiv({text:after,cls:"air-merge-context"});
  }

  private async save() {
    if(this.saving || this.disposed || this.draft.pending)return;
    if(!this.allowed()) { this.finish();return; }
    this.saving=true;
    this.message="";
    this.render();
    let result:ConflictResult;
    try {result=await this.session.resolveConflicts(this.draft.snapshot,this.draft.decisions);}
    catch {result={state:"failed"};}
    this.saving=false;
    if(this.disposed)return;
    if(result.state==="synced" || result.committed){
      new Notice(result.state==="synced" ? "合并完成，已核对远端。" : conflictNotice(result,this.feedback));
      this.finish();return;
    }
    this.message=conflictNotice(result,this.feedback);
    this.render();
  }
}

// [INPUT] 本库上下文、文件菜单、主动命令和本机确认的应用。
// [OUTPUT] 图片预览、粘贴入口、逐项授权和可信 Volair 程序确认。
// [POS] 仅注册在 Air 内，上传与归档由 Volair 负责。
// [PROTOCOL] 关闭或停用立即取消等待，旧预览和异步结果不得继续写入。
import { Modal, Notice, Setting, TFile, type FileSystemAdapter } from "obsidian";
import { provideActions } from "../file-actions";
import type { Feature, FeatureScope } from "../features";
import type { Library } from "../library";
import { VaultBusy } from "../vault-guard";
import { connect, ImageError, localKey, verify, type Trust } from "./client";
import { editSVG } from "./svg-editor";
import { installPaste, pasteKey } from "./paste";
import { execute, interruptionMessage, preview, type Mode, type Plan, type Item } from "./workflow";

const root = (ctx:Library) => (ctx.app.vault.adapter as FileSystemAdapter).getBasePath();
const message = (e:unknown) => e instanceof ImageError || e instanceof VaultBusy ? e.message : "处理失败，请核对文件和本机图床。";
function configure(ctx:Library) {
  const modal = new Modal(ctx.app), control = new AbortController();
  modal.onClose = () => control.abort();
  modal.setTitle("本机图床");
  const el = modal.contentEl;
  el.addClass("air-modal");
  el.createEl("p",{text:"确认可信的 Volair.app 路径。同一位置、同一 Apple 签名团队的更新可继续使用。临时签名版本更新后需重新确认。"});
  const input = el.createEl("input",{cls:"air-images-path",attr:{type:"text","aria-label":"应用路径"}});
  input.value = (ctx.app.loadLocalStorage(localKey) as Trust)?.bundle || "/Applications/Volair.app";
  const setup = el.createEl("details",{cls:"air-image-setup"});
  setup.createEl("summary",{text:"首次配置 R2"});
  setup.createEl("p",{text:"在终端运行以下命令。密钥由 Volair 保存。"});
  const command = setup.createEl("code",{cls:"air-images-path"});
  const show = () => command.setText("'" + input.value.replaceAll("'","'\\''") + "/Contents/MacOS/Vorsmate' image-host configure");
  input.oninput = show;
  show();
  new Setting(el).setName("粘贴图片交给 Volair").setDesc("不生成库内附件。公开方式在 Volair 的「工具 → 图床」设置。私密和隐藏笔记禁止公开。")
    .addToggle(t=>t.setValue(ctx.app.loadLocalStorage(pasteKey)===true).onChange(enabled=>ctx.app.saveLocalStorage(pasteKey,enabled)));
  new Setting(el).addButton(b => b.setButtonText("取消").onClick(()=>modal.close()))
    .addButton(b => b.setButtonText("确认并检查连接").setCta().onClick(async () => {
      b.setDisabled(true);
      input.disabled = true;
      try {
        const trust = await verify(input.value,root(ctx),control.signal);
        await connect(trust,root(ctx),control.signal);
        if (control.signal.aborted) return;
        ctx.app.saveLocalStorage(localKey,trust);
        new Notice("已连接本机 Volair。");
        modal.close();
      } catch (e) { if (!control.signal.aborted) new Notice(message(e)); }
      finally { b.setDisabled(false); input.disabled = false; }
    }));
  modal.open();
  return modal;
}

function choices(el:HTMLElement,plan:Plan,run:(items:Item[])=>void,cancel:()=>void) {
  el.empty();
  el.createEl("p",{text:plan.path});
  el.createEl("strong",{text:plan.target ? "公开到 https://" + plan.target.domain + " · 位图去除隐私元数据，SVG 原样公开源码" : "保存到笔记所在目录"});
  const list = el.createDiv({cls:"air-images-list"});
  const selected = new Set<Item>();
  const footer = new Setting(el).addButton(b=>b.setButtonText("取消").onClick(cancel));
  const button = footer.controlEl.createEl("button",{cls:"mod-cta"});
  const update = () => {
    button.disabled = !selected.size;
    button.setText((plan.target ? "确认公开" : "下载") + " " + selected.size + " 张");
  };
  for (const local of [true,false]) {
    const group = plan.items.filter(item => !!item.local === local);
    if (!group.length) continue;
    list.createEl("h4",{text:local ? "本地图片" : plan.target ? "网络图片转存" : "网络图片"});
    for (const item of group) {
      const row = list.createEl("label");
      const box = row.createEl("input",{type:"checkbox"});
      box.checked = false;
      const url = item.local ? undefined : new URL(item.ref.source);
      const source = item.local?.path ?? url!.origin + url!.pathname + (url!.search ? "?…" : "");
      row.createSpan({text:"第 " + item.ref.row + " 行 · " + source});
      box.onchange = () => { if (box.checked) selected.add(item); else selected.delete(item); update(); };
    }
  }
  update();
  button.onclick = () => { if (selected.size) { button.disabled = true; run([...selected]); } };
}

export function images(ctx:Library):Feature {
  let settings:Modal | undefined;
  ctx.host.register(()=>settings?.close());
  const openSettings = () => { settings?.close(); settings = configure(ctx); };
  return {
    id:"images",group:"笔记库",label:"图片上传与下载",icon:"image-up",
    description:"可选粘贴直传，手动转存或下载。",
    configure: openSettings,
    start(scope:FeatureScope) {
      installPaste(ctx,scope);
      const check = new AbortController();
      let warning: Notice | undefined;
      scope.register(() => { check.abort(); warning?.hide(); });
      const saved = ctx.app.loadLocalStorage(localKey) as Trust | null;
      if (saved) void verify(saved.bundle,root(ctx),check.signal,saved).catch(() => {
        if (!scope.active || check.signal.aborted || settings) return;
        const fragment = document.createDocumentFragment();
        fragment.createSpan({text:"图床程序已变更或不可用，图片上传前需重新确认。 "});
        const button = fragment.createEl("button",{text:"检查连接"});
        button.onclick = () => { if (scope.active) openSettings(); };
        warning = new Notice(fragment, 12000);
      });
      let modal:Modal | undefined;
      scope.register(()=>{ modal?.close(); settings?.close(); });
      async function begin(mode:Mode,file:TFile|null) {
        if (!scope.active || modal) return;
        if (file?.extension !== "md") { new Notice("请先选择一篇笔记。"); return; }
        const path = file.path;
        const dialog = modal = new Modal(ctx.app);
        const control = new AbortController();
        const lifetime = {get active() { return scope.active && !control.signal.aborted; }};
        dialog.onClose = () => { control.abort(); modal = undefined; };
        dialog.setTitle(mode === "svg" ? "编辑当前笔记的 SVG" : mode === "upload" ? "上传或转存图片" : "下载图片");
        const el = dialog.contentEl;
        el.addClass("air-images");
        el.setText("正在检查图片…");
        dialog.open();
        function fail(e:unknown) {
          if (!lifetime.active) return;
          el.setText(message(e));
        }
        try {
          if (ctx.privacy(file.path) !== "normal") throw new ImageError("这篇笔记不允许处理图片。");
          const host = await connect(ctx.app.loadLocalStorage(localKey) as Trust,root(ctx),control.signal);
          if (!lifetime.active) return;
          if (file.path !== path || ctx.app.vault.getAbstractFileByPath(path) !== file) throw new ImageError("笔记已移动，请重新选择。");
          const plan = await preview(ctx,lifetime,file,mode,host);
          if (!lifetime.active) return;
          if (mode === "svg") {
            editSVG(ctx,dialog,plan,host,control.signal,message);
            return;
          }
          if (!plan.items.length) { el.setText("没有可处理的图片。"); return; }
          choices(el,plan,async items => {
            if (!lifetime.active) return;
            el.setText("正在处理图片…");
            el.createEl("button",{text:"停止"}).onclick = () => dialog.close();
            try {
              const report = await execute(ctx,lifetime,plan,items,host);
              if (!lifetime.active) return;
              el.empty();
              el.createEl("p",{text:report.stopped ?? "已改写 " + report.written + " 处引用。"});
              for (const item of report.failures) el.createDiv({text:item});
              if (report.failures.length || report.stopped) el.createEl("p",{text:"重新运行可重试，已确认的相同内容可复用。"});
              el.createEl("button",{text:"完成"}).onclick = () => dialog.close();
            } catch (e) {
              // 关闭窗口会取消本次操作，已落盘的附件仍需在窗口外提醒核对。
              const warning = interruptionMessage(ctx,scope);
              if (warning) new Notice(warning,10000);
              fail(e);
            }
          },()=>dialog.close());
        } catch (e) { fail(e); }
      }
      scope.addCommand({id:"image-edit-svg",name:"编辑当前笔记的 SVG",
        callback:()=>void begin("svg",ctx.app.workspace.getActiveFile())});
      for (const [mode,name,icon] of [["upload","上传或转存图片","image-up"],["download","下载图片","image-down"]] as const) {
        scope.addCommand({id:"image-" + mode,name,callback:()=>void begin(mode,ctx.app.workspace.getActiveFile())});
        const actions = (file: TFile) => file.extension === "md" && ctx.privacy(file.path) === "normal"
          ? [{id:"air-library:image-"+mode, name, icon, run:()=>void begin(mode,file)}] : [];
        provideActions(scope, actions);
        scope.registerEvent(ctx.app.workspace.on("file-menu",(menu,file) => {
          if (!(file instanceof TFile)) return;
          for (const action of actions(file)) menu.addItem(item=>item.setTitle(name).setIcon(icon).onClick(action.run));
        }));
      }
    },
  };
}

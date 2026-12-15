// [INPUT] 当前库、配置和本机隐藏偏好。
// [OUTPUT] 三个模块共享的上下文、隐私判定与恢复命令。
// [POS] 只在桌面插件入口创建一次，不依赖首页是否开启。
// [PROTOCOL] 隐藏路径不得进入搜索或预览，私密路径不得公开上传。
import { MarkdownView, Modal, Notice, Setting, type FileSystemAdapter, type Plugin } from "obsidian";
import type { AirConfig } from "./config";
import { hiddenPath, privatePath } from "./orbit-data";
import { exclusions, ordinaryRoots } from "./orbit-index";
import { VaultGuard } from "./vault-guard";

export type Library = ReturnType<typeof library>;
export function library(host: Plugin, config: AirConfig) {
  const { app } = host;
  const guard = new VaultGuard(() => (app.vault.adapter as FileSystemAdapter).getBasePath());
  // 同一轮目录枚举共享解析结果，跨异步边界重新读取，防止沿用旧授权。
  let hidden: string[] | undefined;
  let ordinary: string[] = [];
  const invalidate = () => { hidden = undefined; };
  if (typeof window !== "undefined") host.registerDomEvent(window, "air-library-privacy-change" as keyof WindowEventMap, invalidate);
  function privacy(path: string, folder = false): "ignored" | "private" | "normal" {
    if (!hidden) {
      hidden = exclusions(app);
      ordinary = ordinaryRoots(app);
      queueMicrotask(invalidate);
    }
    const cache = app.metadataCache as typeof app.metadataCache & { isUserIgnored?(path: string): boolean };
    const clean = path.normalize("NFC");
    if (hiddenPath(clean, hidden)) return "ignored";
    const parts = clean.split("/");
    for (let i = 1; i <= parts.length; i++) {
      const key = parts.slice(0,i).join("/");
      if (cache.isUserIgnored?.(key) || ((folder || i < parts.length) && cache.isUserIgnored?.(key+"/"))) return "ignored";
    }
    return privatePath(clean, [], ordinary) ? "private" : "normal";
  }
  async function editorsClean(paths?: ReadonlySet<string>) {
    for (const leaf of app.workspace.getLeavesOfType("markdown")) {
      const v = leaf.view;
      if (!(v instanceof MarkdownView) || !v.file || v.getMode() !== "source") continue;
      const file = v.file, path = file.path;
      if (paths && !paths.has(path)) continue;
      try {
        const disk = await app.vault.read(file);
        if (file !== v.file || file.path !== path || app.vault.getFileByPath(path) !== file ||
            disk.replace(/\r\n/g, "\n") !== v.editor.getValue()) return false;
      } catch {
        // 合并后文件可能正被宿主替换，留给后续复查，不把后台任务永久停掉。
        return false;
      }
    }
    return true;
  }
  host.addCommand({
    id:"review-interrupted-write", name:"核对中断的文件操作",
    callback() {
      if (guard.state() !== "interrupted") { new Notice("没有需要核对的中断记录。"); return; }
      const modal = new Modal(app);
      modal.setTitle("上次操作中断");
      modal.contentEl.createEl("p",{text:"请先核对笔记、附件和 Git 状态。解除保护后，已开启的同步可以继续。此操作不会自动还原文件。"});
      new Setting(modal.contentEl).addButton(b=>b.setButtonText("取消").onClick(()=>modal.close()))
        .addButton(b=>b.setButtonText("已核对，解除保护").setWarning().onClick(()=>{
          try { guard.acknowledge(); modal.close(); new Notice("已解除保护。"); }
          catch { new Notice("仍有操作或标记异常，已保留保护。"); }
        }));
      modal.open();
    },
  });
  return {host, app, config, guard, privacy, editorsClean};
}

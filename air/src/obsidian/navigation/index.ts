// [INPUT] Air 共享 Library 与功能作用域。
// [OUTPUT] 默认关闭的单栏导航、打开及定位命令。
// [POS] 视图类型随主插件注册，事件和活动实例随功能启停。
// [PROTOCOL] 重载保留宿主标签，停用导航才移除。关闭后使排队的打开请求失效。
import { Notice, type EventRef } from "obsidian";
import type { Feature, FeatureScope } from "../features";
import type { Library } from "../library";
import { NavigationView, TYPE, NAV_ICON } from "./view";

export function navigation(ctx: Library): Feature {
  const { workspace, vault } = ctx.app;
  let owner: FeatureScope | undefined;
  const views = () => workspace.getLeavesOfType(TYPE).map(l => l.view)
    .filter((v): v is NavigationView => v instanceof NavigationView);
  ctx.host.registerView(TYPE, leaf => new NavigationView(leaf, ctx, () => owner));
  const feature: Feature = {
    id: "navigation", group: "笔记库", label: "单栏导航", icon: NAV_ICON, defaultOn: false,
    description: "在侧栏浏览目录、查找和整理文件。",
    start(scope) {
      owner = scope;
      let queued: Promise<void> = Promise.resolve();
      const show = (locate: boolean) => {
        const file = locate ? workspace.getActiveFile() : null;
        queued = queued.then(async () => {
          if (!scope.active) return;
          let leaf = workspace.getLeavesOfType(TYPE)[0];
          if (!leaf) {
            const left = workspace.getLeftLeaf(false);
            if (!left) throw Error("无法打开侧栏");
            leaf = left;
            await leaf.setViewState({ type: TYPE, active: true });
          }
          if (!scope.active) {
            if (!owner && !ctx.config.enabled(feature) && leaf.getViewState().type === TYPE) leaf.detach();
            return;
          }
          await workspace.revealLeaf(leaf);
          if (!scope.active || !(leaf.view instanceof NavigationView)) return;
          if (locate && (!file || !leaf.view.locate(file))) new Notice("当前文件不可定位。");
          leaf.view.focusList();
        }).catch(() => { if (scope.active) new Notice("无法打开单栏导航。"); });
        return queued;
      };
      scope.action("open-navigation", "打开单栏导航", () => show(false), NAV_ICON);
      scope.action("locate-navigation", "在单栏导航中定位当前文件", () => show(true));
      let frame = 0;
      const redraw = () => {
        if (!frame) frame = requestAnimationFrame(() => {
          frame = 0;
          if (scope.active) views().forEach(v => v.refresh(true));
        });
      };
      scope.register(() => {
        owner = undefined;
        cancelAnimationFrame(frame);
        views().forEach(v => v.stop());
        // 关闭功能时开关已保存。插件重载则让 Obsidian 原位接回视图和选中状态。
        if (!ctx.config.enabled(feature)) workspace.detachLeavesOfType(TYPE);
      });
      scope.registerEvent(vault.on("create", redraw));
      scope.registerEvent(vault.on("delete", redraw));
      scope.registerEvent(vault.on("rename", redraw));
      scope.registerEvent(vault.on("modify", item => {
        if (!scope.active) return;
        for (const view of views()) if (view.active && view.modified(item)) redraw();
      }));
      const settings = vault as typeof vault & { on(name: "config-changed", fn: (key: string) => void): EventRef };
      scope.registerEvent(settings.on("config-changed", key => {
        if (key === "userIgnoreFilters") redraw();
      }));
      scope.registerDomEvent(window, "focus", redraw);
      const privacyChanged = (event: Event) => {
        const paths = (event as CustomEvent<unknown>).detail;
        if (Array.isArray(paths) && paths.length) {
          for (const view of views()) if (view.active) view.reclassify(paths);
        }
        redraw();
      };
      window.addEventListener("air-library-privacy-change", privacyChanged);
      scope.register(() => window.removeEventListener("air-library-privacy-change", privacyChanged));
      scope.registerEvent(workspace.on("file-open", file => {
        if (scope.active && file) views().forEach(v => v.follow(file));
      }));
      views().forEach(v => v.start());
    },
  };
  return feature;
}

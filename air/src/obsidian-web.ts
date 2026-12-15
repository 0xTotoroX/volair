// [INPUT] 本库启用的站点标识和宿主已有的浏览器会话。
// [OUTPUT] 侧栏按钮、命令和每个站点一个可复用的中心标签。
// [POS] Air 桌面网页视图。仅在打开站点时加载网页。
// [PROTOCOL] 站点、入口或登录分区变化时同步检查迁移说明。
import { ItemView, type Plugin } from "obsidian";
import { iconButton } from "./obsidian/design";
import type { Feature } from "./obsidian/features";
import type { WebviewTag } from "electron";

// 这些标识同时对应原有的持久会话分区，不能随标题改名。
// 只接收站点选择，不从笔记库读取任意 URL、脚本或分区名。
const sites = [
  { id: "mubu", name: "幕布", icon: "share-2", url: "https://mubu.com/app" },
  { id: "cubox", name: "Cubox", icon: "box", url: "https://cubox.pro/web/all" },
] as const;
type Site = (typeof sites)[number];

abstract class WebView extends ItemView {
  abstract get site(): Site;

  getViewType(): string { return "air-web-" + this.site.id; }
  getDisplayText(): string { return this.site.name; }
  getIcon(): string { return this.site.icon; }

  async onOpen(): Promise<void> {
    const root = this.contentEl;
    root.addClass("air-web-view");
    const frame = root.ownerDocument.createElement("webview") as WebviewTag;
    frame.setAttribute("partition", "persist:" + this.site.id);
    frame.setAttribute("aria-label", this.site.name);
    // 独立于全局页面标题栏，隐藏笔记标题栏也能操作网页。
    const bar = root.createEl("nav", { cls: "air-web-nav", attr: { "aria-label": "网页导航" } });
    const action = (icon: string, name: string, run: () => void) => {
      const button = iconButton(bar, icon, name, run);
      button.disabled = true;
      return button;
    };
    const back = action("arrow-left", "后退", () => frame.goBack());
    const forward = action("arrow-right", "前进", () => frame.goForward());
    const reload = action("refresh-cw", "刷新网页", () => frame.reload());
    const domain = bar.createSpan();
    const home = action("house", "返回网站首页", () => {
      void frame.loadURL(this.site.url).catch(() => { retry.hidden = false; });
    });
    const retry = root.createEl("button", { cls: "air-web-retry", text: "网页加载失败，点击重试" });
    retry.hidden = true;
    retry.onclick = () => frame.reload();
    const navigation = () => {
      back.disabled = !frame.canGoBack();
      forward.disabled = !frame.canGoForward();
      const address = new URL(frame.getURL() || "about:blank");
      domain.textContent = address.protocol === "https:" ? address.host : address.origin;
    };
    frame.addEventListener("did-attach", () => { reload.disabled = home.disabled = false; });
    frame.addEventListener("did-start-loading", () => {
      retry.hidden = true;
      reload.addClass("air-web-loading");
    });
    frame.addEventListener("did-stop-loading", () => {
      reload.removeClass("air-web-loading");
      navigation();
    });
    frame.addEventListener("did-navigate", navigation);
    frame.addEventListener("did-navigate-in-page", navigation);
    frame.addEventListener("did-fail-load", event => {
      if (event.isMainFrame && event.errorCode !== -3) retry.hidden = false;
    });
    frame.setAttribute("src", this.site.url);
    root.appendChild(frame);
  }

  async onClose(): Promise<void> {
    this.contentEl.empty();
  }
}

export function webFeatures(host: Plugin): Feature[] {
  const workspace = host.app.workspace;
  return sites.map(site => {
    const type = "air-web-" + site.id;
    // 视图生命周期与入口开关分离，关闭按钮时保留正在使用的网页。
    // ItemView 在构造期间读取类型，不能依赖尚未初始化的实例字段。
    class SiteView extends WebView {
      get site(): Site { return site; }
    }
    host.registerView(type, leaf => new SiteView(leaf));
    const title = site.id === "cubox" ? "打开 Cubox 网页" : "打开幕布网页";
    return {
      id: site.id, web: true, group: "网页入口", icon: site.icon, label: site.name,
      start(scope) {
        let opening = false;
        scope.action("open-" + site.id, title, async () => {
          if (opening) return;
          opening = true;
          try {
            const existing = workspace.getLeavesOfType(type)[0];
            const leaf = existing ?? workspace.getLeaf("tab");
            if (!existing) await leaf.setViewState({ type, active: true });
            if (!scope.active) return;
            await workspace.revealLeaf(leaf);
            workspace.setActiveLeaf(leaf, { focus: true });
          } finally {
            opening = false;
          }
        }, site.icon);
      },
    };
  });
}

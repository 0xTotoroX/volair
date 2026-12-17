// [INPUT] 当前大纲所绑定的笔记、标题缓存及 title 属性。
// [OUTPUT] 可独立启停的「大纲隐藏文章标题」开关。
// [POS] 在原生大纲构建层级前略去篇名，保留章节对象和定位。
// [PROTOCOL] 仅适配已加载的视图实例。宿主接口变化时沿用原大纲。
import type { HeadingCache, TFile, View } from "obsidian";
import type { Feature } from "./features";

// Obsidian 1.15 的原生大纲未公开过滤接口。
type Outline = View & {
  file?: TFile | null;
  getHeadings(): HeadingCache[];
  update(): void;
  requestUpdate(): void;
};

function isOutline(view: View): view is Outline {
  const candidate = view as Partial<Outline>;
  return typeof candidate.getHeadings === "function" && typeof candidate.update === "function" &&
    typeof candidate.requestUpdate === "function";
}

function attach(view: Outline): () => void {
  const original = view.getHeadings;
  const own = Object.hasOwn(view, "getHeadings");
  let active = true;
  function filtered(this: Outline) {
    const rows = original.call(this);
    const file = this.file;
    if (!active || !file || file.extension !== "md" || !Array.isArray(rows) ||
        rows.length < 2 || rows[0].level !== 1) return rows;
    const title = rows[0].heading.trim();
    const property = this.app.metadataCache.getFileCache(file)?.frontmatter?.title;
    if (!title || (title !== file.basename.trim() &&
        !(typeof property === "string" && title === property.trim()))) return rows;
    return rows.some((row, i) => i > 0 && row.level === 1) ? rows : rows.slice(1);
  }
  view.getHeadings = filtered;
  return () => {
    active = false;
    // 其他插件可能在 Air 之后包装同一方法，不能覆盖它的修改。
    if (view.getHeadings !== filtered) return;
    if (own) view.getHeadings = original;
    else Reflect.deleteProperty(view, "getHeadings");
  };
}

export function outlineTitle(): Feature {
  return {
    id: "hideOutlineTitle", group: "笔记工具", label: "大纲隐藏文章标题", icon: "list-tree",
    description: "当唯一的一级标题与文件名或 title 属性相同，且下方有章节时，大纲从第一节开始。",
    start(scope) {
      const { workspace, vault } = scope.app;
      const attached = new Map<Outline, () => void>();
      function sync() {
        if (!scope.active) return;
        const views = new Set(workspace.getLeavesOfType("outline").map(leaf => leaf.view).filter(isOutline));
        for (const [view, detach] of attached) {
          if (!views.has(view)) {
            detach();
            attached.delete(view);
          }
        }
        for (const view of views) {
          if (attached.has(view)) continue;
          attached.set(view, attach(view));
          view.update();
        }
      }
      scope.register(() => {
        for (const [view, detach] of attached) {
          detach();
          view.update();
        }
        attached.clear();
      });
      scope.registerEvent(workspace.on("layout-change", sync));
      scope.registerEvent(vault.on("rename", file => {
        // 改名事件中索引可能仍指向旧路径，跟随原生大纲延迟刷新。
        for (const view of attached.keys()) if (view.file === file) view.requestUpdate();
      }));
      workspace.onLayoutReady(sync);
    },
  };
}

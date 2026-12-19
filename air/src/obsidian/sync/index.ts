// [INPUT] 当前桌面库、功能生命周期、宿主本机偏好、系统唤醒、可见性与旧插件状态。
// [OUTPUT] Git 同步设置、状态栏、冲突处理和命令。
// [POS] 只由 Air 的功能开关装配，默认关闭。
// [PROTOCOL] 开关不能授予执行权，许可不进 data.json，停用或页面退出时结束会话。
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { Modal, Notice, Setting, type App, type FileSystemAdapter } from "obsidian";
import type { Feature } from "../features";
import type { Library } from "../library";
import { SyncEngine } from "./engine";
import type { State } from "./repository";
import { GIT_ICON, gitIcon, registerGitIcon } from "./icon";
import { SyncNotices } from "./notices";
import { Session } from "./session";
import { ConflictView, conflictNotice } from "./conflict-view";

const storageKey = "air-library:git-permission-v1";
const messages: Record<State, string> = {
  ready: "可以同步", synced: "已同步", busy: "笔记库正忙", interrupted: "请先运行「核对中断的文件操作」",
  legacy: "请先确认 Obsidian Git 已停用", other: "等待另一实例释放同步权限",
  repository: "需要在库根目录使用普通 Git 仓库和 origin/main",
  approval: "本机许可与当前仓库不匹配，请撤销许可后重新核对", staged: "有暂存内容，请先自行处理",
  volume: "暂时无法核对仓库所在磁盘", storage: "暂时无法读取本机许可",
  locked: "等待 Git 释放仓库锁", temporary: "本机 Git 暂时不可用",
  abnormal: "仓库状态异常或操作未完成，请检查 Git 状态",
  changed: "同步期间文件有变动，请稍后再试", editing: "等待编辑器保存",
  conflict: "合并冲突待处理", offline: "远端暂不可用",
  push: "推送失败，本地提交已保留", unverified: "未能确认远端版本，请重试",
  auth: "请在终端核对 Git 登录和 SSH 授权", stopped: "已停用", failed: "同步未完成，请检查本机 Git 和仓库状态",
};

function legacyEnabled(app: App, root: string) {
  const manager = (app as App & { plugins?: {
    enabledPlugins?: Set<string>; plugins?: Record<string, unknown>;
  }}).plugins;
  if (!manager?.enabledPlugins || manager.enabledPlugins.has("obsidian-git") || manager.plugins?.["obsidian-git"]) return true;
  try {
    const values = JSON.parse(readFileSync(join(root, app.vault.configDir, "community-plugins.json"), "utf8"));
    return !Array.isArray(values) || values.includes("obsidian-git");
  } catch (error: any) { return error.code !== "ENOENT"; }
}

function status(session: Session) {
  if (session.busy) return session.busy === "running" ? "正在同步…" : "正在检查…";
  if (session.needsClean) return "还有未提交的改动，请核对后手动同步或等工作区干净";
  const pending = session.pendingText;
  if (pending) return pending;
  const report = session.report;
  if (report?.state === "ready" && session.activity.issue) return messages[session.activity.issue];
  if (report?.state === "ready") return report.count ? report.count + " 个文件有改动" : "本地没有改动";
  if (report) return messages[report.state];
  return session.permit ? "等待同步" : "本机未授权";
}

function time(value: number) {
  return new Date(value).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" });
}

class SyncPanel extends Modal {
  private review?: ConflictView;
  private closed = false;
  private checking = false;
  private hint = "";

  constructor(private ctx: Library, private session: Session, private dismiss: () => void) { super(ctx.app); }

  private heading(title: string) {
    this.setTitle(title);
    this.titleEl.addClass("air-git-title");
    this.titleEl.prepend(gitIcon(this.titleEl));
  }

  async showConflicts() {
    if (this.checking || this.review || this.closed || this.session.busy) return;
    this.hint = "";
    this.checking = true;
    const result = await this.session.inspectConflicts().catch(() => ({ state: "failed" as const, snapshot: undefined }));
    this.checking = false;
    if (this.closed) return;
    const snapshot = result.snapshot;
    if (!snapshot?.files.length) {
      this.hint = conflictNotice(result, r => messages[r.state]);
      this.render();
      return;
    }
    const allowed = () => !this.closed && !!this.session.permit &&
      snapshot.files.every(file => this.ctx.privacy(file.path) === "normal");
    const finish = () => {
      this.review?.dispose();
      this.review = undefined;
      this.modalEl.removeClass("air-merge-modal");
      this.heading("Git 同步");
      if (!allowed()) this.hint = "有隐藏或私密文件，或本机许可已变化。请在 Git 中核对。";
      this.render();
    };
    if (!allowed()) { finish(); return; }
    this.modalEl.addClass("air-merge-modal");
    this.heading("处理笔记冲突");
    this.review = new ConflictView(this.contentEl,this.session,snapshot,allowed,finish,r => messages[r.state]);
    this.review.render();
  }

  onOpen() {
    this.heading("Git 同步");
    this.contentEl.addClass("air-sync");
    this.render();
    if (!this.session.report || this.session.report.state === "ready") void this.session.inspect();
  }

  onClose() {
    this.closed = true;
    this.review?.dispose();
    this.review = undefined;
    this.dismiss();
    this.contentEl.empty();
  }

  recheckPrivacy() {
    if (this.review) this.review.render();
  }

  render() {
    if (this.closed || this.review) return;
    const root = this.contentEl, s = this.session, permit = s.permit;
    const expanded = root.querySelector<HTMLDetailsElement>(".air-sync-history")?.open;
    root.empty();
    const summary = new Setting(root).setName(status(s));
    const detail = [];
    if (s.last) detail.push("上次核对 " + time(s.last));
    if (s.next) detail.push((s.trigger === "idle" ? "下次检查远端 " : s.trigger === "retry" ? "下次重试 " : "下次同步 ") + time(s.next));
    if (s.reviewAt) detail.push("下次只读复查 " + time(s.reviewAt));
    else if (s.suspended && !s.busy) detail.push("自动同步已停止，处理后请手动同步");
    if (this.hint && s.report?.state === "conflict") detail.push(this.hint);
    if (s.activity.overdue) detail.push("已有改动超过 30 分钟未确认同步");
    if (detail.length) summary.setDesc(detail.join(" · "));
    summary.addButton(b => b.setButtonText("刷新").setDisabled(!!s.busy).onClick(() => s.inspect()));
    if (permit) {
      if (s.report?.state === "conflict") {
        summary.addButton(b => b.setButtonText("处理冲突").setCta().setDisabled(!!s.busy)
          .onClick(() => this.showConflicts()));
      } else {
        summary.addButton(b => b.setButtonText("立即同步").setCta().setDisabled(!!s.busy).onClick(() => s.run()));
      }
      const auto = permit.mode === "auto";
      new Setting(root).setName(permit.mode === "paused" ? "自动同步已暂停" : "本机自动同步")
        .setDesc("打开时同步，停笔 1 分钟或连续编辑 15 分钟后同步。空闲时每 10 分钟检查远端。")
        .addButton(b => b.setButtonText(auto ? "暂停" : permit.mode === "paused" ? "恢复" : "开启")
          .setDisabled(!!s.busy).onClick(() => s.set(auto ? "paused" : "auto")));
    }
    if (permit && s.activity.recent.length) {
      const history = root.createEl("details", { cls: "air-sync-history" });
      history.open = !!expanded;
      history.createEl("summary", { text: "最近同步" });
      for (const entry of s.activity.recent) {
        history.createDiv({ text: time(entry.at) + "　" + messages[entry.state] });
      }
    }
    const target = s.target;
    if (permit || target?.key) {
      const row = new Setting(root).setName(target?.destination ? target.destination + " · main" : "本机许可");
      if (!permit) {
        row.setDesc("同步会提交所有未忽略的改动，合并远端并推送。请先停用其他同步任务。")
          .addButton(b => b.setButtonText("允许本机手动同步").setCta().setDisabled(!!s.busy).onClick(() => s.set("manual")));
      } else {
        row.addButton(b => b.setButtonText("撤销许可").setDisabled(!!s.busy).onClick(() => s.set()));
      }
    }
  }
}

export function sync(ctx: Library): Feature {
  registerGitIcon(ctx.host);
  let current: Session | undefined, panel: SyncPanel | undefined;
  let notices: SyncNotices | undefined;
  function show() {
    if (!current) { new Notice("请先开启 Git 同步。"); return; }
    notices?.dismiss();
    if (panel) return;
    panel = new SyncPanel(ctx, current, () => { panel = undefined; });
    panel.open();
  }
  function act() {
    show();
    if (current?.report?.state === "conflict") void panel?.showConflicts();
  }
  return {
    id: "sync", group: "笔记库", label: "Git 同步", icon: GIT_ICON, configure: show,
    start(scope) {
      const { app, guard, editorsClean } = ctx;
      const root = (app.vault.adapter as FileSystemAdapter).getBasePath();
      const engine = new SyncEngine({ root, guard, scope, editorsClean, legacyEnabled: () => legacyEnabled(app, root) });
      const item = scope.addStatusBarItem();
      item.addClass("air-git-status", "mod-clickable");
      item.setAttribute("role", "button");
      item.tabIndex = 0;
      gitIcon(item);
      const label = item.createSpan({ cls: "air-git-label" });
      notices = new SyncNotices(act);
      const session = current = new Session(engine, {
        read: () => app.loadLocalStorage(storageKey), write: value => app.saveLocalStorage(storageKey, value),
      }, refresh);
      function refresh() {
        if (!scope.active || current !== session) return;
        const mode = session.permit?.mode;
        let text = status(session);
        if (!session.busy) {
          if (session.report?.state === "conflict") text = "处理冲突";
          else if (session.suspended) text = session.reviewAt && !session.needsClean ? "等待复查" : "需要处理";
          else if (mode === "paused") text = "已暂停";
          else if (!mode && session.report?.state === "ready") text = "本机未授权";
        }
        const { issue, overdue } = session.activity;
        const blocked = session.suspended || session.report?.state === "conflict";
        item.toggleClass("air-git-blocked", blocked);
        item.toggleClass("air-git-warning", !blocked && (!!issue || overdue));
        if (overdue && !blocked && !session.busy) text = "超过 30 分钟未同步";
        notices?.refresh(session, issue ? messages[issue] : text, !!panel);
        item.toggleClass("air-git-running", session.busy === "running");
        if (label.textContent !== text) {
          label.setText(text);
          item.setAttribute("aria-label", "Git · " + text);
        }
        panel?.render();
      }
      // 恢复后窗口可能仍在后台。宿主不提供系统事件时仍有原计时器和页面恢复事件。
      const resume = () => { if (current === session && scope.active) void session.wake(); };
      let detach: (() => void) | undefined;
      try {
        const monitor = require("@electron/remote").powerMonitor;
        monitor.on("resume", resume);
        detach = () => monitor.removeListener("resume", resume);
      } catch { /* 系统事件在此宿主不可用。 */ }
      const end = () => {
        if (current !== session) return;
        current = undefined;
        try { detach?.(); } catch { /* 页面退出期间主进程可能已断开。 */ }
        session.close();
        notices?.clear();
        notices = undefined;
        panel?.close();
      };
      // 重载笔记库可复用渲染进程，旧页面不一定收到插件卸载通知。仅在页面真正离开时交还执行权。
      scope.registerDomEvent(window, "pagehide", event => { if (!event.persisted) end(); });
      scope.register(end);
      const wake = () => { if (document.visibilityState === "visible") resume(); };
      scope.registerDomEvent(window, "focus", wake);
      scope.registerDomEvent(window, "pageshow", wake);
      scope.registerDomEvent(document, "visibilitychange", wake);
      scope.registerDomEvent(window, "air-library-privacy-change" as keyof WindowEventMap, () => panel?.recheckPrivacy());
      scope.registerDomEvent(item, "click", act);
      scope.registerDomEvent(item, "keydown", event => {
        if (event.key !== "Enter" && event.key !== " ") return;
        event.preventDefault();
        event.stopPropagation();
        if (!event.repeat) act();
      });
      scope.action("git-status", "查看 Git 同步", show);
      scope.action("git-sync", "立即同步 Git", () => session.permit ? session.run() : show());
      scope.registerDomEvent(window, "online", () => session.online());
      scope.registerEvent(app.workspace.on("editor-change", (_editor, info) => {
        if (info.file) session.edited();
      }));
      const edited = () => session.edited(true);
      scope.registerEvent(app.vault.on("modify", edited));
      scope.registerEvent(app.vault.on("rename", edited));
      scope.registerEvent(app.vault.on("create", edited));
      scope.registerEvent(app.vault.on("delete", edited));
      app.workspace.onLayoutReady(() => { if (scope.active) void session.run(true); });
      refresh();
    },
  };
}

// [INPUT] 本机同步状态、错误提示和打开同步面板的操作。
// [OUTPUT] Obsidian 右上角提醒，持续未同步时尝试已获许可的系统通知。
// [POS] 每个 Git 功能实例一份，不触发同步、自动确认或系统授权。
// [PROTOCOL] 同一问题只提醒一次，恢复、暂停和停用清理所有通知与点击入口。
import { Notice } from "obsidian";
import { gitIcon } from "./icon";
import { networkFailure } from "./activity";
import type { Session } from "./session";

const late = "已有改动超过 30 分钟未确认同步，请查看 Git 状态。";

export class SyncNotices {
  private notice?: Notice;
  private desktop?: Notification;
  private shown?: string;
  private sent = false;

  constructor(private open: () => void) {}

  dismiss() {
    this.notice?.hide();
    this.notice = undefined;
  }

  clear() {
    this.dismiss();
    this.shown = undefined;
    this.sent = false;
    if (this.desktop) {
      this.desktop.onclick = null;
      this.desktop.close();
      this.desktop = undefined;
    }
  }

  refresh(session: Session, message: string, panelOpen: boolean) {
    const { warn, overdue } = session.activity;
    if (session.permit?.mode !== "auto" || (!warn && !overdue)) { this.clear(); return; }
    if (overdue && !this.sent) {
      this.sent = true;
      try {
        if (typeof Notification !== "undefined" && Notification.permission === "granted") {
          this.desktop = new Notification("Git 同步需要检查", { body: late, silent: true });
          this.desktop.onclick = () => { window.focus(); this.open(); };
        }
      } catch { /* 系统不允许时仍保留库内提示。 */ }
    }
    const key = warn && networkFailure(warn) ? "network" : warn ?? "late";
    if (this.shown === key) return;
    this.dismiss();
    this.shown = key;
    if (panelOpen) return;
    const conflict = warn === "conflict", count = session.report?.conflictNotes;
    const title = key === "network" ? "Git 连续多次同步失败" : session.reviewAt ? "Git 等待复查"
      : session.trigger === "retry" ? "Git 将自动重试" : warn ? "Git 同步已暂停" : "Git 同步需要检查";
    let body = message;
    if (conflict) body = count ? count + " 篇笔记有冲突，双方内容都已保留。" : "有合并冲突，请核对双方内容。";
    else if (key === "network") body = "尚未确认远端版本，连接恢复后会自动重试。";
    else if (!warn) body = late;

    const fragment = document.createDocumentFragment();
    const root = fragment.createDiv({ cls: "air-git-alert", attr: { role: "status" } });
    const heading = root.createDiv("air-git-heading");
    gitIcon(heading);
    heading.createEl("strong", { text: title });
    root.createDiv({ cls: "air-git-body", text: body });
    const actions = root.createDiv("air-git-actions");
    const action = (text: string, primary: boolean) => {
      const button = actions.createEl("button", { text, cls: primary ? "air-git-primary" : "" });
      button.onclick = event => {
        event.stopPropagation();
        if (this.notice !== notice) return;
        this.dismiss();
        if (primary) this.open();
      };
    };
    action("稍后处理", false);
    action(conflict ? "处理冲突" : "查看状态", true);
    const notice = this.notice = new Notice(fragment, 0);
    (notice.containerEl ?? notice.noticeEl).addClass("air-git-message");
  }
}

// [INPUT] 功能声明和本库设置。
// [OUTPUT] 独立启停的命令、侧栏按钮和事件，失败时清理已注册的资源。
// [POS] 仅 Air 入口在 Obsidian 中安装，内部功能复用宿主的组件生命周期。
// [PROTOCOL] 功能只用自己的 scope 注册资源，视图由主插件持有。
import { Notice, Plugin } from "obsidian";
import type { AirConfig, Switch } from "./config";

export type Feature = Switch & {
  group: string;
  label: string;
  icon: string;
  description?: string;
  configure?(): void;
  start(scope: FeatureScope, startup: boolean): void | Promise<void>;
};

// 每个 scope 使用同一份 manifest，沿用原有命令 ID，不注册第二个插件。
export class FeatureScope extends Plugin {
  active = true;

  constructor(host: Plugin) {
    super(host.app, host.manifest);
    this.register(() => { this.active = false; });
  }

  action(id: string, name: string, run: () => void | Promise<void>, icon?: string): void {
    const invoke = async () => {
      if (!this.active) return;
      try { await run(); }
      catch (error) {
        console.warn("Air 操作失败", id, error);
        new Notice(name + "失败，请重试。");
      }
    };
    this.addCommand({ id, name, callback: invoke });
    if (icon) this.addRibbonIcon(icon, name, invoke);
  }
}

export class Features {
  private readonly running = new Map<string, FeatureScope>();
  private readonly pending = new Set<string>();
  private stopped = false;

  constructor(private readonly host: Plugin, private readonly config: AirConfig,
    readonly items: readonly Feature[]) {
    if (new Set(items.map(item => item.id)).size !== items.length) throw new Error("Air 功能 ID 重复");
    host.register(() => {
      this.stopped = true;
      this.running.clear();
    });
  }

  enabled(item: Feature): boolean { return this.running.has(item.id); }

  async start(startup: boolean): Promise<void> {
    await Promise.all(this.items.filter(item => this.config.enabled(item)).map(async item => {
      try { await this.enable(item, startup); }
      catch (error) {
        console.warn("Air 功能启动失败", item.id, error);
        new Notice("无法启用「" + item.label + "」，可在 Air 设置中重试。");
      }
    }));
  }

  private async enable(item: Feature, startup = false): Promise<void> {
    if (this.stopped || this.enabled(item)) return;
    const scope = this.host.addChild(new FeatureScope(this.host));
    this.running.set(item.id, scope);
    try { await item.start(scope, startup); }
    catch (error) {
      this.disable(item);
      throw error;
    }
  }

  private disable(item: Feature): void {
    const scope = this.running.get(item.id);
    if (!scope) return;
    this.running.delete(item.id);
    this.host.removeChild(scope);
  }

  async set(item: Feature, on: boolean): Promise<void> {
    if (this.stopped || this.pending.has(item.id) || this.enabled(item) === on) return;
    this.pending.add(item.id);
    try {
      if (on) await this.enable(item);
      if (this.stopped) return;
      await this.config.saveSwitch(item, on);
      if (!on) this.disable(item);
    } catch (error) {
      if (on) this.disable(item);
      throw error;
    } finally {
      this.pending.delete(item.id);
    }
  }
}

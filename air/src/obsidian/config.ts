// [INPUT] Air 现有的 data.json 和局部编辑。
// [OUTPUT] 按库读写开关、网页入口和房间顺序，保留其他字段。
// [POS] 所有配置写入共用一个队列。
// [PROTOCOL] 修改字段时同时核对升级说明、旧版设置和测试。
import type { Plugin } from "obsidian";

export type Options = Record<string, unknown>;
export type Switch = { id: string; defaultOn?: boolean; web?: boolean };

export function enabled(data: Options, feature: Switch): boolean {
  if (feature.web) return Array.isArray(data.webShortcuts) && data.webShortcuts.includes(feature.id);
  const value = data[feature.id];
  return typeof value === "boolean" ? value : feature.defaultOn === true;
}

function setEnabled(data: Options, feature: Switch, on: boolean): void {
  if (feature.web) {
    const ids = Array.isArray(data.webShortcuts) ? data.webShortcuts : [];
    data.webShortcuts = on ? [...ids, feature.id] : ids.filter(id => id !== feature.id);
  } else if (on === !!feature.defaultOn) {
    delete data[feature.id];
  } else {
    data[feature.id] = on;
  }
}

export class AirConfig {
  private queue = Promise.resolve();
  private data: Options = {};

  constructor(private readonly host: Pick<Plugin, "loadData" | "saveData">) {}

  private async read(): Promise<Options> {
    const data = await this.host.loadData() ?? {};
    if (typeof data !== "object" || Array.isArray(data)) throw new Error("Air 配置格式异常");
    return data;
  }

  async load(): Promise<void> { this.data = await this.read(); }
  enabled(feature: Switch): boolean { return enabled(this.data, feature); }

  option(key: string): unknown { return this.data[key]; }

  saveOption(key: string, value: unknown): Promise<void> {
    return this.edit(data => {
      data[key] = value;
      return true;
    });
  }

  get order(): string[] {
    return strings(this.data.roomOrder);
  }

  saveSwitch(feature: Switch, on: boolean): Promise<void> {
    return this.edit(data => {
      if (enabled(data, feature) === on) return false;
      setEnabled(data, feature, on);
      return true;
    });
  }

  saveOrder(change: (saved: string[]) => string[] | null): Promise<void> {
    return this.edit(data => {
      const next = change(strings(data.roomOrder));
      if (!next) return false;
      if (next.length) data.roomOrder = next;
      else delete data.roomOrder;
      return true;
    });
  }

  private edit(apply: (draft: Options) => boolean): Promise<void> {
    const write = this.queue.then(async () => {
      const draft = await this.read();
      if (apply(draft)) await this.host.saveData(draft);
      this.data = draft;
    });
    this.queue = write.catch(() => {}); // 失败交给调用方，后续写入仍能执行。
    return write;
  }
}

function strings(value: unknown): string[] {
  return Array.isArray(value) ? value.filter(v => typeof v === "string") : [];
}

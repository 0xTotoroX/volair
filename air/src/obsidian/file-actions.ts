// [INPUT] 当前功能作用域提供的笔记操作。
// [OUTPUT] 单栏导航和普通文件菜单共用的命令，离开作用域即撤回。
// [POS] 只收集 Air 自己的操作，不转发第三方菜单里的改名、移动或永久删除。
// [PROTOCOL] 回调必须再次核对原文件、作用域及权限。不能通过标题猜测命令。
import type { App, Menu, TFile } from "obsidian";
import type { FeatureScope } from "./features";

type Action = { id: string; name: string; icon: string; run: () => void };
type Provider = (file: TFile) => Action[];
const menus = new WeakMap<App, Set<Provider>>();

export function provideActions(scope: FeatureScope, provide: Provider) {
  const set = menus.get(scope.app) ?? new Set<Provider>();
  menus.set(scope.app, set);
  const guarded: Provider = file => provide(file).map(action => ({
    ...action, run: () => { if (scope.active) action.run(); },
  }));
  set.add(guarded);
  scope.register(() => set.delete(guarded));
}

export function addFileActions(app: App, target: Menu, file: TFile, valid: () => boolean) {
  const seen = new Set<string>();
  for (const provide of menus.get(app) ?? []) {
    for (const action of provide(file)) {
      if (seen.has(action.id)) continue;
      if (!seen.size) target.addSeparator();
      seen.add(action.id);
      target.addItem(item => item.setTitle(action.name).setIcon(action.icon).onClick(() => {
        if (valid()) action.run();
      }));
    }
  }
}

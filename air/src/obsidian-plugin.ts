// [INPUT] Obsidian 宿主与当前笔记库的 Air 配置。
// [OUTPUT] 统一的功能注册表和设置页。
// [POS] 唯一安装入口，各功能持有各自的资源。
// [PROTOCOL] 功能变化时核对 air/AGENTS.md、README.md 和定向测试。
import { Plugin } from "obsidian";
import { AirConfig } from "./obsidian/config";
import { Features } from "./obsidian/features";
import { Home } from "./obsidian/home";
import { AirSettings } from "./obsidian/settings";
import { webFeatures } from "./obsidian-web";
import { dragFeatures } from "./obsidian-native-drag";
import { shortcuts } from "./obsidian/shortcuts";
import { imageZoom } from "./obsidian/image-zoom";
import { selectionToolbar } from "./obsidian/selection-toolbar";
import { codeReader } from "./obsidian/code-reader";
import { noteFormat, pasteCleanup } from "./obsidian/note-tools";
import { outlineTitle } from "./obsidian/outline-title";
import { library } from "./obsidian/library";
import { navigation } from "./obsidian/navigation";
import { images } from "./obsidian/images";
import { sync } from "./obsidian/sync";

export default class AirPlugin extends Plugin {
  async onload(): Promise<void> {
    const startup = !this.app.workspace.layoutReady;
    const config = new AirConfig(this);
    await config.load();
    const home = new Home(this, config);
    const actions = shortcuts(this, config);
    const context = library(this, config);
    const features = new Features(this, config, [
      ...home.features(),
      ...webFeatures(this),
      ...dragFeatures(this),
      actions,
      outlineTitle(),
      imageZoom(this.app, config, context.guard),
      selectionToolbar(),
      codeReader(this, config),
      pasteCleanup(),
      noteFormat(actions.refreshHeaders),
      navigation(context),
      images(context),
      sync(context),
    ]);
    await features.start(startup);
    this.addSettingTab(new AirSettings(this, features));
  }
}

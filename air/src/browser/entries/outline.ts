// [INPUT] 原网页或已切换的阅读区域。
// [OUTPUT] 当前文档的大纲开关。
// [POS] 按需加载，与阅读入口分开打包。
// [PROTOCOL] 由页内宿主管理挂载与清理。
import { registerView } from "../core/page";
import { openOutline } from "../features/outline";
registerView("outline", (_, signal, close) => openOutline(signal, close));

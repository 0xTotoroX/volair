// [INPUT] 原网页或已切换的阅读区域。
// [OUTPUT] 原网页独立大纲或本次阅读附带的临时大纲。
// [POS] 按需加载，与阅读入口分开打包。
// [PROTOCOL] 由页内宿主管理挂载与清理。
import { registerView } from "../core/page";
import { openOutline } from "../features/outline";
registerView("outline", (_, signal, close, attached) => openOutline(signal, close, attached));

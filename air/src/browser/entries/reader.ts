// [INPUT] 阅读入口和模块配置。
// [OUTPUT] 在当前文档独立启停阅读。
// [POS] 仅主动打开时加载。
// [PROTOCOL] 由页内宿主管理挂载与清理。
import { registerView } from "../core/page";
import { openReader } from "../features/reader";
registerView("reader", openReader);

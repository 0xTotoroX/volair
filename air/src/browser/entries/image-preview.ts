// [INPUT] 当前页面的手动命令和图片预览设置。
// [OUTPUT] 本页预览开关。
// [POS] 弹窗按需注入入口。
// [PROTOCOL] 注册与自动入口共享，重复进入不重复绑定监听。
import { registerView } from "../core/page";
import { openImages } from "../features/image-preview";
registerView("image-preview", openImages);

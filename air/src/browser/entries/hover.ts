// [INPUT] 已授权的网站、图片预览配置。
// [OUTPUT] 为指定网页开启悬停预览。
// [POS] 动态注册入口。
// [PROTOCOL] 仅在启用并得到网站授权时使用。
import { registerView, runOnLoad } from "../core/page";
import { openImages } from "../features/image-preview";
runOnLoad("image-preview", registerView("image-preview", openImages));

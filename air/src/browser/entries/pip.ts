// [INPUT] 用户发起的画中画切换。
// [OUTPUT] 只跟踪由本扩展启动的画中画。
// [POS] 与调速分离的按需入口。
// [PROTOCOL] 受限页面交回真实错误。
import { isTrialPage, markPicture, page } from "../core/page";
import { togglePiP } from "../features/pip";
import { read } from "../core/settings";
import { findVideo } from "../shared/video";

page.commands.pip = async () => {
  const video = findVideo();
  if (!video) throw Error("未找到可用的视频");
  if (!await togglePiP(video)) return;
  markPicture(video);
  const owner = page.active.pip;
  // 打开系统小窗期间，其他窗口可能已经停用模块。
  if (!isTrialPage() && !(await read("pip")).enabled) owner?.abort();
};

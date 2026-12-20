// [INPUT] 针对选定文档的一次调速命令。
// [OUTPUT] 调节目标视频并记住实际接受的速度。
// [POS] 手动调速入口，不挂载网页按键。
// [PROTOCOL] 后台转发的键位须额外确认本帧允许快捷键。
import { page } from "../core/page";
import { chooseSpeed } from "../features/speed/memory";
import { findVideo } from "../shared/video";

page.commands.speed = async action => {
  const video = findVideo();
  if (!video || action === "toggle") throw Error("未找到可调速的视频");
  return chooseSpeed(video, action, page.selectRate);
};

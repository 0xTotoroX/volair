// [INPUT] 针对选定文档的一次调速命令。
// [OUTPUT] 仅修改目标视频的播放速度。
// [POS] 手动调速入口，不挂载网页按键。
// [PROTOCOL] 后台转发的键位须额外确认本帧允许快捷键。
import { page } from "../core/page";
import { changeSpeed } from "../features/speed";
import { findVideo } from "../shared/video";

page.commands.speed = async action => {
  const video = findVideo();
  if (!video || action === "toggle") throw Error("未找到可调速的视频");
  return changeSpeed(video, action);
};

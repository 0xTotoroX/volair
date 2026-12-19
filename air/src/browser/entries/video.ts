// [INPUT] 当前帧可访问的视频元素。
// [OUTPUT] 目标评分、当前速度和画中画状态，无媒体地址。
// [POS] 工具栏与按键入口共用，同一播放器采用相同评分。
// [PROTOCOL] 仅追踪已授权的播放器，检测本身不修改速度。
import { page } from "../core/page";
import { findVideo, videoScore } from "../shared/video";

page.video = () => {
  const target = findVideo();
  if (target) page.trackVideo?.(target);
  return target && {score:videoScore(target), rate:target.playbackRate, pip:(target.getRootNode() as Document | ShadowRoot).pictureInPictureElement === target};
};

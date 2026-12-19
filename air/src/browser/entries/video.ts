// [INPUT] 当前帧可访问的视频元素。
// [OUTPUT] 目标评分、当前速度和画中画状态，无媒体地址。
// [POS] 仅当用户查看或操作视频时检测。
// [PROTOCOL] 检查时不修改播放器或安装观察器。
import { page } from "../core/page";
import { findVideo, videoScore } from "../shared/video";

page.video = () => {
  const target = findVideo();
  return target && {score:videoScore(target), rate:target.playbackRate, pip:(target.getRootNode() as Document | ShadowRoot).pictureInPictureElement === target};
};

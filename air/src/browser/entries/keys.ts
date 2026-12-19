// [INPUT] 获准页面的物理按键、已保存的独立调速键位。
// [OUTPUT] 本帧执行一次调速，无本帧目标时请后台查授权的嵌入视频。
// [POS] 不依赖弹窗或 Volair，未启用自动快捷键时不加载。
// [PROTOCOL] 保留原有长按判定，不增加连发和网页状态浮层。
import { automaticKeys, hostAvailable, runOnLoad } from "../core/page";
import { speedCommand } from "../core/shortcuts";
import { changeSpeed } from "../features/speed";
import { findVideo } from "../shared/video";

runOnLoad("keys", () => automaticKeys(({keys}, signal, stop) => {
  window.addEventListener("keydown", event => {
    if (!hostAvailable()) return stop();
    if (!event.isTrusted || document.hidden) return;
    const command = speedCommand(keys, event);
    if (!command) return;
    const target = findVideo();
    if (!target) {
      if (!event.repeat && (window !== window.top || window.frames.length)) {
        void chrome.runtime.sendMessage({type: "air.frameSpeed", command}).catch(() => {});
      }
      return;
    }
    event.preventDefault();
    event.stopImmediatePropagation();
    if (!event.repeat) {
      try { changeSpeed(target, command); } catch { /* 播放器拒绝时不持续改写。 */ }
    }
  }, {capture:true, signal});
}));

// [INPUT] 获准页面的物理按键、已保存的独立调速键位。
// [OUTPUT] 本帧执行一次调速，无目标时交给授权子帧，播放器变化时通知工具栏。
// [POS] 不依赖弹窗或 Volair，未启用自动快捷键时不加载。
// [PROTOCOL] 保留原有长按判定，不增加连发和网页状态浮层。
import { automaticKeys, hostAvailable, page, runOnLoad } from "../core/page";
import { speedCommand } from "../core/shortcuts";
import { changeSpeed } from "../features/speed";
import { findVideo, videoScore } from "../shared/video";

// 只在视频状态变化后合并通知，不跟随 timeupdate 轮询，也不向后台发送网页内容。
function watchRate(signal:AbortSignal) {
  let timer:number | undefined;
  const notify = () => {
    if (hostAvailable()) void chrome.runtime.sendMessage({type:"air.videoChanged"}).catch(() => {});
  };
  const changed = () => {
    if (timer !== undefined || document.hidden || signal.aborted) return;
    timer = window.setTimeout(() => { timer = undefined; notify(); }, 60);
  };
  // 工具栏只比较已发现的视频。普通页面不用遍历 DOM 或创建观察器。
  let visible:IntersectionObserver | undefined;
  const videos = new Set<HTMLVideoElement>();
  const events = ["loadedmetadata","loadeddata","play","pause","ratechange","emptied","enterpictureinpicture","leavepictureinpicture"];
  const track = (video:HTMLVideoElement) => {
    if (videos.has(video)) return;
    videos.add(video);
    visible ??= new IntersectionObserver(entries => {
      for (const entry of entries) if (!entry.target.isConnected) {
        videos.delete(entry.target as HTMLVideoElement);
        visible?.unobserve(entry.target);
      }
      changed();
    });
    visible.observe(video);
    // 影子树内的媒体事件不会穿过宿主。
    if (video.getRootNode() !== document) {
      for (const type of events) video.addEventListener(type,changed,{signal});
    }
  };
  page.trackVideo = track;
  page.badgeVideo = () => {
    let best;
    for (const video of videos) {
      if (!video.isConnected) {
        videos.delete(video);
        visible?.unobserve(video);
        continue;
      }
      const score = videoScore(video);
      if (score > (best?.score ?? 1)) {
        best = {score, rate:video.playbackRate, pip:(video.getRootNode() as Document | ShadowRoot).pictureInPictureElement === video};
      }
    }
    return best ?? null;
  };
  for (const type of events) document.addEventListener(type, event => {
    if (!(event.target instanceof HTMLVideoElement)) return;
    track(event.target);
    changed();
  }, {capture:true,signal});
  for (const video of document.querySelectorAll("video")) track(video);
  document.addEventListener("visibilitychange", () => {
    if (visible) changed();
  }, {signal});
  signal.addEventListener("abort", () => {
    clearTimeout(timer);
    visible?.disconnect();
    delete page.badgeVideo;
    delete page.trackVideo;
    if (visible) notify();
    videos.clear();
  }, {once:true});
}

runOnLoad("keys", () => automaticKeys(({keys}, signal, stop) => {
  watchRate(signal);
  window.addEventListener("keydown", event => {
    if (!hostAvailable()) return stop();
    if (!event.isTrusted || document.hidden || page.active.panel) return;
    const command = speedCommand(keys, event);
    if (!command) return;
    const target = findVideo();
    if (!target) {
      if (!event.repeat && (window !== window.top || window.frames.length)) {
        void chrome.runtime.sendMessage({type: "air.frameSpeed", command}).catch(() => {});
      }
      return;
    }
    page.trackVideo?.(target);
    event.preventDefault();
    event.stopImmediatePropagation();
    if (!event.repeat) {
      try { changeSpeed(target, command); } catch { /* 播放器拒绝时不持续改写。 */ }
    }
  }, {capture:true, signal});
}));

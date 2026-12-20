// [INPUT] 获准页面的物理按键、已保存的独立调速键位。
// [OUTPUT] 跨视频沿用主动选定的速度。按键调速一次，无目标时交给授权子帧。
// [POS] 不依赖弹窗或 Volair，未启用自动快捷键时不加载。
// [PROTOCOL] 保留原有长按判定，不增加连发和网页状态浮层。
import { automaticKeys, hostAvailable, page, runOnLoad } from "../core/page";
import { speedCommand } from "../core/shortcuts";
import { chooseSpeed, followSpeed } from "../features/speed/memory";
import { findVideo, videoScore } from "../shared/video";

// 只在视频状态变化后合并通知，不跟随 timeupdate 轮询，也不向后台发送网页内容。
function watchRate(signal:AbortSignal) {
  let externalChange = false;
  const memory = followSpeed(signal, () => { externalChange = true; });
  page.selectRate = memory.select;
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
  const events = ["loadedmetadata","loadeddata","play","playing","pause","ratechange","emptied","enterpictureinpicture","leavepictureinpicture"];
  // 复用播放器换源与换节点都会走这里。只在加载或开始时恢复，网站正常调整速度仍可生效。
  const onMedia = (event:Event) => {
    if (!(event.target instanceof HTMLVideoElement)) return;
    track(event.target);
    memory.media(event.target,event.type);
    changed();
  };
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
      for (const type of events) video.addEventListener(type,onMedia,{signal});
      memory.restore(video);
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
  if (window !== window.top) {
    const probe = (msg:{type?:string;ticket?:string}, sender:chrome.runtime.MessageSender) => {
      if (sender.id !== chrome.runtime.id || sender.tab || msg?.type !== "air.probeVideo" || signal.aborted) return;
      const video = page.badgeVideo?.();
      if (video) void chrome.runtime.sendMessage({type:"air.frameVideo",ticket:msg.ticket,video}).catch(() => {});
    };
    chrome.runtime.onMessage.addListener(probe);
    signal.addEventListener("abort", () => {
      if (hostAvailable()) chrome.runtime.onMessage.removeListener(probe);
    }, {once:true});
  }
  for (const type of events) document.addEventListener(type, onMedia, {capture:true,signal});
  for (const video of document.querySelectorAll("video")) {
    track(video);
    memory.restore(video);
  }
  const resume = () => {
    if (!document.hidden && visible) {
      externalChange = false;
      for (const video of videos) memory.restore(video);
      changed();
    }
  };
  document.addEventListener("visibilitychange",resume,{signal});
  // 两个浏览器窗口都可见时不会发生 visibilitychange。等用户切回再更新，避免改动后台播放。
  window.addEventListener("focus", () => { if (externalChange) resume(); }, {signal});
  signal.addEventListener("abort", () => {
    clearTimeout(timer);
    visible?.disconnect();
    delete page.badgeVideo;
    delete page.trackVideo;
    delete page.selectRate;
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
      try { chooseSpeed(target, command, page.selectRate); } catch { /* 播放器拒绝时不持续改写。 */ }
    }
  }, {capture:true, signal});
}));

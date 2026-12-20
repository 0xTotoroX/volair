// [INPUT] 当前文档中的 HTML 视频、可见布局、播放状态、全屏和画中画。
// [OUTPUT] 本帧当前主视频，及供宿主跨帧比较的 1 至 100 分。
// [POS] 浏览器 Air 的调速与画中画共用目标识别。
// [PROTOCOL] 调用时读取现状。1 分表示不参与选择。不注册监听、不保存状态、不读取子帧。

const unavailable = 1;
const pictureInPicture = 100;

type PresentationMode = "fullscreenElement" | "pictureInPictureElement";

function presentationElement(doc: Document, mode: PresentationMode): Element | null {
  let element = doc[mode];
  while (element?.shadowRoot?.[mode]) element = element.shadowRoot[mode];
  return element;
}

function composedParent(element: Element): Element | null {
  if (element.assignedSlot) return element.assignedSlot;
  if (element.parentElement) return element.parentElement;
  const root = element.getRootNode();
  return "host" in root ? (root as ShadowRoot).host : null;
}

function composedContains(ancestor: Element, element: Element | null): boolean {
  for (let current = element; current; current = composedParent(current)) {
    if (current === ancestor) return true;
  }
  return false;
}

function isVideo(element: Element | null): element is HTMLVideoElement {
  return element?.localName === "video" && element.namespaceURI === "http://www.w3.org/1999/xhtml";
}

function hasVideoTrack(video: HTMLVideoElement): boolean {
  return video.isConnected && !video.error && video.readyState >= video.HAVE_METADATA
    && video.videoWidth > 0 && video.videoHeight > 0;
}

function visibleBounds(video: HTMLVideoElement, view: Window, width: number, height: number) {
  const rect = video.getBoundingClientRect();
  let left = Math.max(0, rect.left);
  let right = Math.min(width, rect.right);
  let top = Math.max(0, rect.top);
  let bottom = Math.min(height, rect.bottom);
  if (right <= left || bottom <= top) return null;

  const style = view.getComputedStyle(video);
  if (style.visibility !== "visible" || style.opacity === "0" || style.contentVisibility === "hidden") return null;
  if (video.checkVisibility?.({ opacityProperty: true, contentVisibilityAuto: true }) === false) return null;

  // 绝对或固定定位的视频可以逃离某些祖先的滚动裁剪，交给命中检测处理。
  let clipByOverflow = !["absolute", "fixed"].includes(style.position);
  for (let parent = composedParent(video); parent; parent = composedParent(parent)) {
    const parentStyle = view.getComputedStyle(parent);
    if (parentStyle.opacity === "0" || parentStyle.contentVisibility === "hidden") return null;
    if (["absolute", "fixed"].includes(parentStyle.position)) clipByOverflow = false;
    if (!clipByOverflow || parentStyle.display === "inline" || parentStyle.display === "contents"
      || parent === video.ownerDocument.body || parent === video.ownerDocument.documentElement) continue;
    const clipX = parentStyle.overflowX !== "visible";
    const clipY = parentStyle.overflowY !== "visible";
    if (!clipX && !clipY) continue;
    const clip = parent.getBoundingClientRect();
    if (clipX) {
      left = Math.max(left, clip.left);
      right = Math.min(right, clip.right);
    }
    if (clipY) {
      top = Math.max(top, clip.top);
      bottom = Math.min(bottom, clip.bottom);
    }
    if (right <= left || bottom <= top) return null;
  }
  return { left, top, width: right - left, height: bottom - top };
}

function hitAt(doc: Document, x: number, y: number) {
  let hit = doc.elementFromPoint(x, y);
  while (hit?.shadowRoot) {
    const inner = hit.shadowRoot.elementFromPoint(x, y);
    if (!inner || inner === hit || !composedContains(hit, inner)) break;
    hit = inner;
  }
  return hit;
}

const samples = [[0.5, 0.5], [0.2, 0.2], [0.8, 0.2], [0.2, 0.8], [0.8, 0.8]] as const;

function rankVideo(video: HTMLVideoElement, pip: Element | null, fullscreen: Element | null): number {
  if (!hasVideoTrack(video)) return unavailable;
  if (video === pip) return pictureInPicture;
  if (fullscreen && !composedContains(fullscreen, video)) return unavailable;

  const doc = video.ownerDocument;
  const view = doc.defaultView;
  if (!view) return unavailable;
  const width = doc.documentElement.clientWidth || view.innerWidth;
  const height = doc.documentElement.clientHeight || view.innerHeight;
  const bounds = visibleBounds(video, view, width, height);
  if (!bounds) return unavailable;
  if (video === fullscreen) return 99;

  const hits = samples.filter(([x, y]) => composedContains(video, hitAt(
    doc, bounds.left + x * bounds.width, bounds.top + y * bounds.height,
  ))).length;
  const playing = !video.paused && !video.ended;
  const started = video.currentTime > 0 || video.ended;

  // 命中为零时保留低优先级，给罩住整个视频的播放器控件留出操作机会。
  let score = 2 + Number(started) + Number(playing);
  if (hits) {
    const area = bounds.width * bounds.height * hits / samples.length;
    const size = Math.min(1, Math.sqrt(area / (640 * 360)));
    const coverage = Math.sqrt(area / (width * height));
    score = 8 + Math.round(size * 40 + coverage * 14) + (playing ? 14 : 0) + (started ? 4 : 0);
  }
  // 普通视频最高 80 分，全屏内的视频使用 90 至 98 分。
  return fullscreen ? 90 + Math.round(score / 10) : score;
}

export function videoScore(video: HTMLVideoElement): number {
  const doc = video.ownerDocument;
  return rankVideo(video, presentationElement(doc, "pictureInPictureElement"), presentationElement(doc, "fullscreenElement"));
}

export function pictureVideo(): HTMLVideoElement | null {
  const target = presentationElement(document, "pictureInPictureElement");
  return isVideo(target) && hasVideoTrack(target) ? target : null;
}

export function inspectVideo(track?:(video:HTMLVideoElement)=>void) {
  const target = findVideo();
  if (!target) return null;
  track?.(target);
  return {score:videoScore(target), rate:target.playbackRate,
    pip:(target.getRootNode() as Document | ShadowRoot).pictureInPictureElement === target};
}

export function findVideo(): HTMLVideoElement | null {
  const doc = document;
  const pip = pictureVideo();
  if (pip) return pip;

  const fullscreen = presentationElement(doc, "fullscreenElement");
  if (isVideo(fullscreen) && rankVideo(fullscreen, pip, fullscreen) > unavailable) return fullscreen;

  let bestVideo: HTMLVideoElement | null = null;
  let bestScore = unavailable;
  const roots: (Document | ShadowRoot)[] = [doc];
  // 仅在宿主请求时遍历当前文档及开放影子根。树迭代器不建立全页元素快照。
  for (const root of roots) {
    const elements = doc.createTreeWalker(root, NodeFilter.SHOW_ELEMENT);
    for (let element = elements.nextNode() as Element | null; element; element = elements.nextNode() as Element | null) {
      if (element.shadowRoot) roots.push(element.shadowRoot);
      if (!isVideo(element)) continue;
      const score = rankVideo(element, pip, fullscreen);
      if (score > bestScore) {
        bestVideo = element;
        bestScore = score;
      }
    }
  }
  return bestVideo;
}

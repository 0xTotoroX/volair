// [INPUT] 用户手势中选中的 HTML 视频及其文档的原生画中画状态。
// [OUTPUT] 该视频实际在画中画中时为 true，退出为 false，失败抛出中文错误。
// [POS] 浏览器 Air 的独立原生画中画模块。
// [PROTOCOL] 同步发起原生调用，完成后回读。尊重视频属性和浏览器权限。

function isInPiP(video: HTMLVideoElement): boolean {
  // 逐级 retarget 后的文档属性可能是影子宿主，实际视频由所属根报告。
  const root = video.getRootNode() as Document | ShadowRoot;
  return root.pictureInPictureElement === video;
}

function requestFailure(error: unknown): Error {
  const name = typeof error === "object" && error !== null && "name" in error ? error.name : "";
  switch (name) {
    case "NotAllowedError": return new Error("请在视频所在页面直接操作以进入画中画。");
    case "NotSupportedError": return new Error("当前浏览器或设备不支持画中画。");
    case "SecurityError": return new Error("当前页面的权限策略禁止画中画。");
    case "InvalidStateError": return new Error("当前视频状态不允许进入画中画。");
    default: return new Error("浏览器未能开启画中画。");
  }
}

export async function togglePiP(video: HTMLVideoElement): Promise<boolean> {
  const doc = video.ownerDocument;
  if (isInPiP(video)) {
    if (typeof doc.exitPictureInPicture !== "function") throw new Error("当前浏览器不支持退出画中画。");
    try {
      await doc.exitPictureInPicture();
    } catch {
      throw new Error("浏览器未能退出画中画。");
    }
    if (isInPiP(video)) throw new Error("该视频仍处于画中画中。");
    return false;
  }

  if (typeof video.requestPictureInPicture !== "function") throw new Error("当前浏览器不支持画中画。");
  if (video.disablePictureInPicture) throw new Error("此视频已禁用画中画。");
  if (!doc.pictureInPictureEnabled) throw new Error("当前页面或浏览器设置禁止画中画。");
  if (!video.isConnected || video.error || video.readyState < video.HAVE_METADATA
    || !video.videoWidth || !video.videoHeight) throw new Error("当前视频尚未就绪，无法进入画中画。");

  try {
    await video.requestPictureInPicture();
  } catch (error) {
    throw requestFailure(error);
  }
  if (!isInPiP(video)) throw new Error("浏览器未确认该视频已进入画中画。");
  return true;
}

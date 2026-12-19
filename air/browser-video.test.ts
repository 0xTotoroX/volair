// [INPUT] 虚构视频对象、遥控键位对应的动作与浏览器画中画回执。
// [OUTPUT] 调速边界、实际回读和画中画失败分支的单元证据。
// [POS] 可直接运行的离线单元测试，不启动浏览器。
// [PROTOCOL] 按键映射由宿主管理，测试只将对应动作传给独立模块。

import { expect, test } from "bun:test";
import { changeSpeed, type SpeedAction } from "./src/browser/features/speed";
import { togglePiP } from "./src/browser/features/pip";

test("遥控 Numpad8 / Numpad2 / Numpad5 对应的动作只改变暂停视频的当前速度", () => {
  const video = { playbackRate: 1.25, defaultPlaybackRate: 1, currentTime: 8, paused: true } as HTMLVideoElement;
  const actions: [string, SpeedAction, number][] = [
    ["Numpad8", "increase", 1.75],
    ["Numpad2", "decrease", 1.25],
    ["Numpad5", "reset", 1],
  ];
  for (const [key, action, rate] of actions) expect(changeSpeed(video, action), key).toBe(rate);
  expect(video).toEqual({ playbackRate: 1, defaultPlaybackRate: 1, currentTime: 8, paused: true });
});

test("调速触及边界时钳位，从外部越界速度向区间内调整才写入", () => {
  const video = { playbackRate: 3.8 } as HTMLVideoElement;
  expect(changeSpeed(video, "increase")).toBe(4);
  expect(changeSpeed(video, "increase")).toBe(4);
  video.playbackRate = 0.5;
  expect(changeSpeed(video, "decrease")).toBe(0.25);
  expect(changeSpeed(video, "decrease")).toBe(0.25);
  video.playbackRate = 8;
  expect(changeSpeed(video, "increase")).toBe(8);
  expect(changeSpeed(video, "decrease")).toBe(4);
  video.playbackRate = 8;
  expect(changeSpeed(video, "reset")).toBe(1);
  video.playbackRate = 0.1;
  expect(changeSpeed(video, "decrease")).toBe(0.1);
  expect(changeSpeed(video, "increase")).toBeCloseTo(0.6);
});

test("直接选档从任意倍速一步到位，仍以播放器实际接受的值为准", () => {
  const video = {playbackRate:0.75, currentTime:45, paused:true} as HTMLVideoElement;
  for (const rate of [2,1.25,1.5,1.75,3,1]) expect(changeSpeed(video,rate)).toBe(rate);
  expect(changeSpeed(video,99)).toBe(4);
  expect(changeSpeed(video,0)).toBe(0.25);
  expect(() => changeSpeed(video,NaN)).toThrow();
  expect(video.currentTime).toBe(45);
  expect(video.paused).toBe(true);
  const fixed = {get playbackRate(){return 1.5;},set playbackRate(_:number){}} as HTMLVideoElement;
  expect(changeSpeed(fixed,3)).toBe(1.5);
});

test("调速返回读回值，包含媒体实现拒绝覆盖时保留的速度", () => {
  const video = {
    get playbackRate() { return 2; },
    set playbackRate(_: number) {},
  } as HTMLVideoElement;
  expect(changeSpeed(video, "increase")).toBe(2);
});

function nativePiP() {
  let requests = 0;
  const doc = {
    pictureInPictureEnabled: true,
    pictureInPictureElement: null as HTMLVideoElement | null,
    async exitPictureInPicture() { doc.pictureInPictureElement = null; },
  };
  const video = {
    ownerDocument: doc, isConnected: true, HAVE_METADATA: 1, readyState: 2,
    videoWidth: 640, videoHeight: 360, disablePictureInPicture: false,
    getRootNode() { return doc; },
    async requestPictureInPicture() { requests++; doc.pictureInPictureElement = video; },
  } as unknown as HTMLVideoElement;
  return { doc, video, requests: () => requests };
}

test("画中画请求在调用时同步发起，进入和退出皆回读", async () => {
  const { doc, video, requests } = nativePiP();
  const entering = togglePiP(video);
  expect(requests()).toBe(1);
  expect(await entering).toBe(true);
  expect(doc.pictureInPictureElement).toBe(video);
  expect(await togglePiP(video)).toBe(false);
  expect(doc.pictureInPictureElement).toBeNull();
});

test("禁用、权限、无视频轨道和不支持时不会调用原生请求", async () => {
  const { doc, video, requests } = nativePiP();
  video.disablePictureInPicture = true;
  await expect(togglePiP(video)).rejects.toThrow("此视频已禁用画中画");
  video.disablePictureInPicture = false;
  doc.pictureInPictureEnabled = false;
  await expect(togglePiP(video)).rejects.toThrow("禁止画中画");
  doc.pictureInPictureEnabled = true;
  Object.defineProperty(video, "videoWidth", { value: 0 });
  await expect(togglePiP(video)).rejects.toThrow("当前视频尚未就绪");
  Object.defineProperty(video, "requestPictureInPicture", { value: undefined });
  await expect(togglePiP(video)).rejects.toThrow("当前浏览器不支持画中画");
  expect(requests()).toBe(0);
});

test("画中画原生请求返回后无目标变更时报告失败", async () => {
  const { doc, video } = nativePiP();
  Object.defineProperty(video, "requestPictureInPicture", { value: async () => ({}) });
  await expect(togglePiP(video)).rejects.toThrow("未确认该视频已进入画中画");

  doc.pictureInPictureElement = video;
  doc.exitPictureInPicture = async () => {};
  await expect(togglePiP(video)).rejects.toThrow("该视频仍处于画中画中");
});

test("浏览器拒绝手势时返回中文原因", async () => {
  const { video } = nativePiP();
  Object.defineProperty(video, "requestPictureInPicture", {
    value: async () => { throw new DOMException("Activation required", "NotAllowedError"); },
  });
  await expect(togglePiP(video)).rejects.toThrow("请在视频所在页面直接操作");
});

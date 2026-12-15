// [INPUT] 固定帧率、房间投影和指针路径。
// [OUTPUT] 验证接缝、边界和时间一致的回位。
// [POS] bun test air/room-model.test.ts
// [PROTOCOL] 与首页实机的明暗、窄栏及拖放验证配合。
import { test, expect } from "bun:test";
import { aim, projectRoom, rest, RoomMotion } from "./src/obsidian-room-model";

test("四角与中央投影不裂开、不超出画幅，图标顺序稳定", () => {
  for (const x of [-1, 0, 1]) for (const y of [-1, 0, 1]) {
    const { faces, spots } = projectRoom(aim(x, y));
    expect(faces.left[3]).toEqual(faces.back[0]);
    expect(faces.floor[1]).toEqual(faces.back[3]);
    expect(faces.baseRight[0]).toEqual(faces.baseLeft[1]);
    const corners = Object.values(faces).flat();
    expect(corners.every(p => p.x >= 0 && p.x <= 360 && p.y >= 0 && p.y <= 208)).toBeTrue();
    expect(spots[1].x - spots[0].x).toBeGreaterThan(64);
    expect(spots[2].x - spots[1].x).toBeGreaterThan(64);
  }
});

test("60 Hz 与 120 Hz 的模型在相同时间到达同一角度", () => {
  const a = new RoomMotion(), b = new RoomMotion();
  const target = aim(4, -.5);
  for (let i = 0; i < 12; i++) a.step(target, 1000 / 60);
  for (let i = 0; i < 24; i++) b.step(target, 1000 / 120);
  expect(a.pose.x).toBeCloseTo(b.pose.x, 7);
  expect(a.pose.y).toBeCloseTo(b.pose.y, 7);
  expect(a.pose.lift).toBeGreaterThan(.94);
  expect(a.pose.lift).toBeLessThan(1);
});

test("快速换向，切出窗口再返回，最终回正并停止刷新", () => {
  const motion = new RoomMotion();
  motion.step(aim(1, 1), 50);
  motion.step(aim(-1, -1), 16);
  expect(motion.pose.x).toBeGreaterThan(0);
  motion.step(rest, 2000);
  let i = 0;
  while (motion.step(rest, 16) && i < 60) i++;
  expect(i).toBeLessThan(60);
  expect(motion.pose).toEqual(rest);
  expect(motion.step(rest, 16)).toBeFalse();
});

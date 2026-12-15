// [INPUT] 鼠标在房间内的归一化位置、悬停进度和实际帧间隔。
// [OUTPUT] 同一组空间坐标投影出的墙面、地板、门牌和文件落点。
// [POS] 只计算几何，所有位置都以 360 × 208 为基准。
// [PROTOCOL] 改角度或尺寸时检查接缝、文字遮挡、画幅边界和回位。
export type Pose = { x: number; y: number; lift: number };
export const rest: Pose = { x: 0, y: 0, lift: 0 };
export type Point = { x: number; y: number };

export function aim(x: number, y: number): Pose {
  const clamp = (n: number) => Math.max(-1, Math.min(1, n));
  return { x: clamp(x), y: clamp(y), lift: 1 };
}

// 临界阻尼，按真实时间推进。快速换向保留速度，不反复启动 CSS 过渡。
export class RoomMotion {
  readonly pose = { ...rest };
  private velocity = { ...rest };

  step(goal: Pose, ms: number): boolean {
    const dt = Math.min(80, Math.max(0, ms)) / 1000;
    const rate = goal.lift ? 25 : 19;
    const decay = Math.exp(-rate * dt);
    let moving = false;
    for (const key of ["x", "y", "lift"] as const) {
      const delta = this.pose[key] - goal[key];
      const impulse = (this.velocity[key] + rate * delta) * dt;
      const remaining = (delta + impulse) * decay;
      const speed = (this.velocity[key] - rate * impulse) * decay;
      if (Math.abs(remaining) < .0008 && Math.abs(speed) < .015) {
        this.pose[key] = goal[key];
        this.velocity[key] = 0;
      } else {
        this.pose[key] = goal[key] + remaining;
        this.velocity[key] = speed;
        moving = true;
      }
    }
    return moving;
  }
}

export function projectRoom({ x, y, lift }: Pose) {
  const yaw = .478 + x * .07;
  const pitch = .42 + y * .038 + lift * .011;
  const cos = Math.cos(yaw), sin = Math.sin(yaw);
  const depth = Math.sin(pitch), height = Math.cos(pitch);
  const project = (u: number, v: number, h = 0): Point => ({
    x: 180 + u * cos - v * sin,
    y: 127 - lift * 3 + (u * sin + v * cos) * depth - h * height,
  });
  // 共用拐角与边缘顶点，薄墙和地板在转动过程中保持闭合。
  const w = 132, d = 95, h = 57, t = 5;
  const corner = project(-w, -d), left = project(-w, d), right = project(w, -d), front = project(w, d);
  const high = project(-w, -d, h), leftTop = project(-w, d, h), rightTop = project(w, -d, h);
  const outer = project(-w-t, -d-t, h), outerLeft = project(-w-t, d, h), outerRight = project(w, -d-t, h);
  const endLeft = project(-w-t, d), endRight = project(w, -d-t);
  const bottom = project(w, d, -t);
  const faces = {
    baseLeft: [endLeft, front, bottom, project(-w-t, d, -t)],
    baseRight: [front, endRight, project(w, -d-t, -t), bottom],
    floor: [corner, right, front, left],
    left: [left, leftTop, high, corner],
    back: [corner, high, rightTop, right],
    edgeLeft: [endLeft, outerLeft, leftTop, left],
    edgeRight: [right, rightTop, outerRight, endRight],
    cap: [leftTop, outerLeft, outer, outerRight, rightTop, high],
  };
  const sign = project(-w + 13, -d, 30);
  const slope = Math.tan(yaw) * depth;
  // 靠近侧墙的图标向内收，右端的长文件名在转动时也留在地板内。
  const spots = [project(-78, 15), project(-7, 5), project(65, -4)];
  return { faces, sign, slope, spots };
}

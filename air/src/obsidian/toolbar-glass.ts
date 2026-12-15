// [INPUT] 选区工具栏位置、当前编辑区内可见的文字和本机主题。
// [OUTPUT] 单层 WebGL2 玻璃，图标与点击区域始终由 DOM 负责。
// [POS] 复用 Liquid Glass UI 的原版着色器，不引入 React 或页面级监听。
// [PROTOCOL] 画面只留在本窗口，收起时清空纹理。无 GPU 或降低透明度时走原生样式。
import { VERTEX, FRAGMENT } from "../vendor/liquid-glass";

const pad = 18;
type Color = [number, number, number];

// 只描画镜片正下方的文字，不请求图片、读取文件或复制整页。换行处按可见片段拆分。
function paintText(ctx: CanvasRenderingContext2D, root: HTMLElement, box: DOMRect) {
  const doc = root.ownerDocument;
  const range = doc.createRange();
  const overlaps = (r: DOMRect) => r.bottom > box.top && r.top < box.bottom &&
    r.right > box.left && r.left < box.right;
  const paint = (node: Text, from: number, to: number) => {
    range.setStart(node, from);
    range.setEnd(node, to);
    const rects = range.getClientRects();
    if (!rects.length || !overlaps(range.getBoundingClientRect())) return;
    if (rects.length > 1 && to - from > 1) {
      const middle = (from + to) >> 1;
      paint(node, from, middle);
      paint(node, middle, to);
      return;
    }
    const r = rects[0];
    if (r.width <= 0 || r.height <= 0) return;
    const css = root.ownerDocument.defaultView!.getComputedStyle(node.parentElement!);
    if (css.visibility !== "visible" || css.opacity === "0") return;
    const x = r.left - box.left, y = r.top - box.top;
    ctx.fillStyle = css.backgroundColor;
    ctx.fillRect(x, y, r.width, r.height);
    ctx.font = [css.fontStyle, css.fontWeight, css.fontSize, css.fontFamily].join(" ");
    ctx.fillStyle = css.color;
    ctx.textBaseline = "middle";
    ctx.fillText(node.data.slice(from, to), x, y + r.height / 2, r.width);
  };
  for (const line of root.children) {
    if (!line.classList.contains("cm-line") || !overlaps(line.getBoundingClientRect())) continue;
    const walker = doc.createTreeWalker(line, NodeFilter.SHOW_TEXT);
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      if (!n.parentElement?.closest('[contenteditable="false"]') && (n as Text).length) {
        paint(n as Text, 0, (n as Text).length);
      }
    }
  }
}

async function createRenderer(doc: Document, signal: AbortSignal) {
  const win = doc.defaultView!;
  // 首帧先交给 CSS。编译很慢的设备也能立即使用原生按钮。
  await new Promise<void>(resolve => win.requestAnimationFrame(() => resolve()));
  if (signal.aborted) return null;
  const canvas = doc.createElement("canvas");
  canvas.className = "air-glass";
  canvas.setAttribute("aria-hidden", "true");
  const gl = canvas.getContext("webgl2", { alpha: true, antialias: false, depth: false });
  if (!gl) return null;
  const program = gl.createProgram();
  const release = () => gl.getExtension("WEBGL_lose_context")?.loseContext();
  const parallel = gl.getExtension("KHR_parallel_shader_compile");
  if (!program || !parallel) { release(); return null; }
  signal.addEventListener("abort", release, { once: true });
  for (const [type, source] of [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, FRAGMENT]] as const) {
    const shader = gl.createShader(type);
    if (!shader) { release(); return null; }
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    gl.attachShader(program, shader);
    gl.deleteShader(shader);
  }
  gl.linkProgram(program);
  while (!gl.getProgramParameter(program, parallel.COMPLETION_STATUS_KHR)) {
    if (signal.aborted || gl.isContextLost()) return null;
    await new Promise<void>(resolve => win.requestAnimationFrame(() => resolve()));
  }
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) { release(); return null; }
  gl.useProgram(program);
  const pos = gl.getAttribLocation(program, "a");
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1,-1, 3,-1, -1,3]), gl.STATIC_DRAW);
  gl.enableVertexAttribArray(pos);
  gl.vertexAttribPointer(pos, 2, gl.FLOAT, false, 0, 0);
  const uniforms = new Map<string, WebGLUniformLocation | null>();
  const set = (key: string, ...v: number[]) => {
    if (!uniforms.has(key)) uniforms.set(key, gl.getUniformLocation(program, key));
    const at = uniforms.get(key)!;
    if (v.length === 1) gl.uniform1f(at, v[0]);
    else if (v.length === 2) gl.uniform2fv(at, v);
    else if (v.length === 3) gl.uniform3fv(at, v);
    else gl.uniform4fv(at, v);
  };

  // 前景由原生图标绘制，着色器前景采样保持透明。
  gl.activeTexture(gl.TEXTURE1);
  gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
  gl.uniform1i(gl.getUniformLocation(program, "uFront"), 1);
  gl.activeTexture(gl.TEXTURE0);
  gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
  gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
  const backing = doc.createElement("canvas");
  const ctx = backing.getContext("2d");
  if (!ctx) { release(); return null; }
  let unit = 1;
  let frame = 0;
  const reduce = win.matchMedia("(prefers-reduced-motion: reduce)");
  const cancel = () => { win.cancelAnimationFrame(frame); frame = 0; };
  const draw = (x = 0, y = 0, hover = false) => {
    const angle = hover ? Math.atan2(y, x) : -Math.PI / 2;
    set("uLightDir", Math.cos(angle), Math.sin(angle));
    set("uLightMix", hover ? 1 : 0);
    set("uLight", x / unit, y / unit, 116, hover ? 0.16 : 0);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
  const hide = () => {
    cancel();
    const host = canvas.parentElement;
    if (host) {
      host.removeAttribute("data-air-glass");
      host.onpointermove = host.onpointerleave = null;
      canvas.remove();
    }
    backing.width = 1;
    canvas.width = 1;
    if (!gl.isContextLost()) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
  };
  canvas.addEventListener("webglcontextlost", hide);
  return {
    canvas, hide,
    show(bar: HTMLElement, root: HTMLElement) {
      if (gl.isContextLost()) return;
      cancel();
      const dark = doc.body.classList.contains("theme-dark");
      const w = bar.offsetWidth, h = bar.offsetHeight;
      const x = bar.offsetLeft - pad, y = bar.offsetTop - pad;
      const area = new DOMRect(x, y, w + pad * 2, h + pad * 2);
      const ratio = Math.min(win.devicePixelRatio, 2);
      const width = Math.round(area.width * ratio), height = Math.round(area.height * ratio);
      unit = Math.min(h, 44) / 120;
      if (canvas.width !== width) canvas.width = backing.width = width;
      if (canvas.height !== height) canvas.height = backing.height = height;
      canvas.style.cssText = "inset:" + (-pad - bar.clientTop) + "px auto auto " + (-pad - bar.clientLeft)
        + "px;width:" + area.width + "px;height:" + area.height + "px";
      ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
      ctx.fillStyle = dark ? "#202124" : "#fafafa";
      ctx.fillStyle = win.getComputedStyle(bar).getPropertyValue("--background-primary").trim();
      ctx.fillRect(0, 0, area.width, area.height);
      paintText(ctx, root, area);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, backing);
      gl.generateMipmap(gl.TEXTURE_2D);
      gl.viewport(0, 0, width, height);
      const radius = Math.min(20.5, h / 2 - .5) / unit;
      const tint: Color = dark ? [0.16,0.17,0.19] : [1,1,1];
      set("uSize", width, height);
      set("uUnit", unit * ratio);
      set("uDevicePx", 1 / (unit * ratio));
      set("uCssPx", 1 / unit);
      set("uCenter", area.width / 2 / unit, area.height / 2 / unit);
      set("uHalf", w / 2 / unit, h / 2 / unit);
      set("uRadius", radius);
      set("uFieldRadius", radius);
      set("uCorners", radius, radius, radius, radius);
      set("uFieldCorners", radius, radius, radius, radius);
      set("uBevel", 45);
      set("uRim", .49);
      set("uRimWidth", .88);
      set("uInner", dark ? .08 : .059);
      set("uTopRefl", .21);
      set("uTopBase", .012);
      set("uFresnel", .021);
      set("uCaustic", .06);
      set("uShadow", dark ? .19 : .085);
      set("uShadowSoft", 30);
      set("uShadowOffset", 13);
      set("uSurface", ...tint);
      set("uColor", ...tint);
      set("uBorder", ...(dark ? [1,1,1] : [.18,.22,.28]));
      set("uBorderWidth", .75 / unit);
      set("uBorderAlpha", dark ? .14 : .1);
      set("uTextured", 1);
      set("uRefract", 38);
      set("uDisp", .10);
      set("uFrost", dark ? .66 : .65);
      set("uBlurCenter", Math.log2(10 * ratio));
      set("uBlurEdge", Math.log2(3.4 * ratio));
      set("uBendCurve", 1.6);
      set("uEdgeBand", .35);
      set("uSaturation", 1.18);
      set("uUnder", 0, 1);
      set("uAroundBox", 0, 0, 1, 1);
      draw();
      if (gl.isContextLost()) return;
      if (canvas.parentElement !== bar) bar.prepend(canvas);
      bar.setAttribute("data-air-glass", "");
      bar.onpointermove = e => {
        if (reduce.matches) return;
        cancel();
        frame = win.requestAnimationFrame(() => draw(e.clientX - x - area.width / 2, e.clientY - y - area.height / 2, true));
      };
      bar.onpointerleave = () => { cancel(); draw(); };
    },
  };
}

type Surface = {
  lifetime: AbortController;
  renderer?: Awaited<ReturnType<typeof createRenderer>>;
  pending?: { bar: HTMLElement; root: HTMLElement };
};

// 同一窗口的编辑器共享一个按需创建的渲染器。异步编译完成时只绘制仍然有效的选区。
export class ToolbarGlass {
  private surfaces = new Map<Document, Surface>();

  private async prepare(doc: Document, surface: Surface) {
    try {
      surface.renderer = await createRenderer(doc, surface.lifetime.signal);
    } catch {
      surface.lifetime.abort();
      surface.renderer = null;
    }
    const target = surface.pending;
    surface.pending = undefined;
    if (surface.renderer && target?.bar.isConnected && target.root.isConnected &&
        this.surfaces.get(doc) === surface) this.show(target.bar, target.root);
  }

  show(bar: HTMLElement, root: HTMLElement) {
    const doc = bar.ownerDocument;
    const win = doc.defaultView!;
    if (win.matchMedia("(prefers-reduced-transparency: reduce), (forced-colors: active)").matches) {
      this.hide(bar);
      return;
    }
    let surface = this.surfaces.get(doc);
    if (!surface) {
      surface = { lifetime: new AbortController() };
      this.surfaces.set(doc, surface);
      void this.prepare(doc, surface);
    }
    if (surface.renderer === undefined) {
      surface.pending = { bar, root };
      return;
    }
    try {
      surface.renderer?.show(bar, root);
    } catch {
      surface.renderer?.hide();
      surface.lifetime.abort();
      surface.renderer = null;
      bar.removeAttribute("data-air-glass");
    }
  }

  hide(bar: HTMLElement) {
    const surface = this.surfaces.get(bar.ownerDocument);
    if (surface?.pending?.bar === bar) surface.pending = undefined;
    const r = surface?.renderer;
    if (r?.canvas.parentElement === bar) r.hide();
    bar.removeAttribute("data-air-glass");
  }

  close(doc: Document) {
    const surface = this.surfaces.get(doc);
    if (!surface) return;
    surface.pending = undefined;
    surface.renderer?.hide();
    surface.lifetime.abort();
    this.surfaces.delete(doc);
  }

  destroy() { for (const doc of this.surfaces.keys()) this.close(doc); }
}

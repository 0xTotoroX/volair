// [INPUT] Obsidian 视图容器、目录提供器与导航回调。
// [OUTPUT] 星轨首页、流光选路、目录分页和搜索入口。
// [POS] 每个工作区标签独立，所有外部监听与资源归视图所有。
// [PROTOCOL] 动效只影响绘制，不改变目录、笔记或筛选范围。
import { createRenderer } from "./renderer";
import { segment } from "./catalog";
import { mountSiteField } from "../site-field";
import sheet from "./style.css" with { type: "text" };
import { setIcon } from "obsidian";
export function mountMap(root, host) {
  const document = root.ownerDocument,
    window = document.defaultView;
  const controller = new window.AbortController(),
    signal = controller.signal;
  const requestAnimationFrame = window.requestAnimationFrame.bind(window),
    cancelAnimationFrame = window.cancelAnimationFrame.bind(window);
  const performance = window.performance;
  const quiet = window.matchMedia("(prefers-reduced-motion: reduce)");
  const canMove = () => host.motion() && !quiet.matches;
  let dark = document.body.classList.contains("theme-dark");
  root.className = "air-live-map";
  root.dataset.enter = "wait";
  const el = (tag, cls, parent, text) => {
    const e = document.createElement(tag);
    e.className = cls;
    if (text !== undefined) e.textContent = text;
    parent.append(e);
    return e;
  };
  const button = (parent, cls, txt) => {
    const e = el("button", "cursor-interaction " + cls, parent, txt);
    e.type = "button";
    return e;
  };

  function icon(parent, key) {
    const target = el("span", "ar-icon", parent);
    target.setAttribute("aria-hidden", "true");
    setIcon(target, key);
  }
  function nameForReader(target, value) {
    const label = el("span", "", root, value);
    label.hidden = true;
    label.id = "air-" + window.crypto.randomUUID();
    target.setAttribute("aria-labelledby", label.id);
    return label;
  }
  el("style", "", root, sheet);
  const paper = root.parentElement;
  const layer = el("div", "ar-ink", paper);
  layer.setAttribute("aria-hidden", "true");
  const refreshField = mountSiteField(paper, {
    layer, signal, enabled: canMove, item: ".ar-node", icon: ".ar-glyph",
  });
  const header = el("header", "ar-header", root);
  button(header, "ar-brand", "Air");
  el("nav", "ar-trail", header);
  const search = el("label", "ar-search", header);
  icon(search, "search");
  const field = el("input", "", search);
  Object.assign(field, { type: "search", placeholder: "搜索目录与笔记", autocomplete: "off", spellcheck: false });
  nameForReader(field, "搜索目录与笔记");
  el("kbd", "", search, "/");
  el("div", "ar-results", root).hidden = true;
  const stage = el("div", "ar-plane", root);
  stage.setAttribute("role", "group");
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("class", "ar-lines");
  svg.setAttribute("aria-hidden", "true");
  stage.append(svg);
  const orb = button(stage, "ar-core");
  for (const cls of ["ar-sky", "ar-sphere", "ar-front"])
    el("canvas", cls, orb).setAttribute("aria-hidden", "true");
  el("span", "ar-lights", orb).setAttribute("aria-hidden", "true");
  el("div", "ar-labels", stage);
  const coreName = nameForReader(orb, "");
  el("div", "ar-dock", root).setAttribute("aria-live", "polite");
  const sel = (s) => root.querySelector(s);
  const plane = sel(".ar-plane"),
    board = sel(".ar-labels"),
    core = sel(".ar-core"),
    canvas = core.querySelector("canvas"),
    wire = sel(".ar-lines");
  const trail = sel(".ar-trail"),
    dock = sel(".ar-dock"),
    input = sel("input"),
    results = sel(".ar-results");
  const bend = 16,
    stroke = 1.25;

  const tints = ["--blue", "--gold", "--green", "--rose"];
  let tree = host.data(),
    vault = tree.vault,
    groups = tree.groups.slice(0, 4);
  const path = (n) => n.entry.path;
  const ancestors = (n) => {
    const list = [];
    for (let p = n; p; p = p.parent) list.unshift(p);
    return list;
  };
  const tint = (n) => "var(" + tints[n.k] + ")";
  let ctx = canvas.getContext("2d");
  const pi = Math.PI,
    tau = 2 * pi,
    C = Math.cos,
    S = Math.sin;
  let frame = 0,
    active = -1,
    compact = false;
  const themeTones = () =>
    dark ? ["#9cbfff", "#efae81", "#74cdbd", "#d8a8d1"] : ["#466db5", "#b56939", "#238b79", "#995f91"];
  function trackPoint(a, r, s, t) {
    return [C(t) * r * C(a) - S(t) * s * S(a), C(t) * r * S(a) + S(t) * s * C(a)];
  }
  const smooth = (a, b, t) => {
    const u = Math.max(0, Math.min(1, (t - a) / (b - a)));
    return u * u * (3 - 2 * u);
  };
  const out = (t) => 1 - (1 - Math.max(0, Math.min(1, t))) ** 3;

  let boot = null,
    loaded = false;
  const front = sel(".ar-front"),
    face = front.getContext("2d"),
    backdrop = ctx;

  const renderer = createRenderer(sel(".ar-sphere"), queue, signal);
  let spinTick = 0,
    rotation = 0,
    spinStamp = 0,
    elapsed = 0,
    lastSurface = -Infinity;
  const turnTime = () => (dark ? 188000 : 150000);
  function spinBearing(p) {
    return normalize(
      (dark ? 0 : zoneMinutes / 4) + dragOffset + rotation - (dark ? 11 : 74) * (1 - out(p / 0.615)),
    );
  }

  function drawSurface(p) {
    renderer.draw(dark, spinBearing(p), out(p / (dark ? 0.51 : 0.5)), globeRadius(p));
  }
  function stopSpin() {
    clearTimeout(spinTick);
    spinTick = spinStamp = 0;
  }
  function spin() {
    spinTick = 0;
    if (signal.aborted || !loaded || !inSight || document.hidden || !canMove() || boot || goHome || dragState) {
      spinStamp = 0;
      return;
    }
    const now = performance.now();
    if (spinStamp !== 0) {
      const step = Math.min(150, now - spinStamp);
      elapsed += step;
      rotation = normalize(rotation - (360 * step) / turnTime());
      // 同一时钟驱动轨道和球面。低速球面每三帧更新一次，缩略图进一步降频。
      if (elapsed - lastSurface >= (renderer.accelerated && !compact ? 110 : 158)) {
        drawSurface(1);
        lastSurface = elapsed;
      }
    }
    spinStamp = now;
    sweepLights();
    spinTick = setTimeout(spin, compact ? 55 : 41);
  }
  function resumeSpin() {
    if (!spinTick && inSight && loaded && canMove() && !document.hidden && !boot && !dragState && !goHome) spin();
  }
  function globeRadius(p) {
    return dark
      ? (compact ? 84 : 86) * (0.69 + 0.31 * out(p / 0.46))
      : (compact ? 81 : 84) * (0.62 + 0.38 * out(p / 0.48));
  }
  function atmosphere(p) {
    const r = globeRadius(p),
      rise = Math.sin(pi * smooth(0.04, 0.47, p)) ** 2;
    const haze = ctx.createRadialGradient(0, 0, r * 0.94, 0, 0, r * 1.3);
    haze.addColorStop(0, dark ? "#edefef26" : "#3980d952");
    haze.addColorStop(0.27, dark ? "#cdd5eb0e" : "#448ee82e");
    haze.addColorStop(1, "#569dff00");
    disk(0, 0, r * 1.31, haze);
    if (rise > 0.001) {
      const u = -0.86 * r,
        v = -0.49 * r;
      const tip = ctx.createRadialGradient(u, v, 0, u, v, 24);
      tip.addColorStop(0, "#fff");
      tip.addColorStop(0.2, "#fff1d1e7");
      tip.addColorStop(0.5, "#bcdbff91");
      tip.addColorStop(1, "#96c5ff00");
      ctx.globalAlpha = rise;
      disk(u, v, 24, tip);
    }
  }
  function disk(u, v, r, fill) {
    ctx.fillStyle = fill;
    ctx.beginPath();
    ctx.arc(u, v, r, 0, tau);
    ctx.fill();
  }

  // 四条轨道分别绑定一个目录，颜色、连线和固定锚点共用同一编号。
  const rings = [
    { axis: [0.38, 163, 61], pin: -2.84, period: 16 },
    { axis: [-1.19, 146, 101], pin: -2.32, period: 21 },
    { axis: [-0.49, 164, 75], pin: -0.06, period: 18 },
    { axis: [1.12, 151, 98], pin: -0.73, period: 24 },
  ];
  // 按设备 UTC 偏移给地球一个初始朝向。不读取定位，拖动只影响展示。
  const systemOffset = () => -new Date().getTimezoneOffset();
  let zoneMinutes = systemOffset(),
    dragOffset = 0,
    dragState = null,
    moved = false,
    goHome = null;
  const normalize = (a) => ((((a + 180) % 360) + 360) % 360) - 180;
  const useEarth = () => !dark;
  function refreshZone() {
    const current = systemOffset();
    if (zoneMinutes === current) return;
    zoneMinutes = current;
    rotation = dragOffset = 0;
    goHome = null;
    queue();
  }
  function turn(angle) {
    dragOffset = normalize(angle);
    queue();
  }
  function resetMeridian() {
    stopSpin();
    dragOffset = normalize(dragOffset + rotation);
    rotation = 0;
    zoneMinutes = systemOffset();
    if (!canMove() || Math.abs(dragOffset) < 0.01) {
      goHome = null;
      turn(0);
      resumeSpin();
      return;
    }
    goHome = { from: normalize(dragOffset), start: performance.now() };
    queue();
  }
  let clickTimer = 0,
    ignoreDouble = false;
  function cancelClick() {
    window.clearTimeout(clickTimer);
    clickTimer = 0;
  }
  core.addEventListener("pointerdown", (e) => {
    cancelClick();
    if (e.button === 0 && e.isPrimary) moved = false;
    if (!useEarth() || e.button !== 0 || !e.isPrimary) return;
    stopSpin();
    dragOffset = normalize(dragOffset + rotation);
    rotation = 0;
    goHome = null;
    moved = false;
    dragState = {
      id: e.pointerId,
      x: e.clientX,
      angle: dragOffset,
      diameter: core.getBoundingClientRect().width * 0.47,
    };
    core.setPointerCapture(e.pointerId);
  });
  core.addEventListener("pointermove", (e) => {
    if (dragState?.id !== e.pointerId) return;
    const dx = e.clientX - dragState.x;
    if (!moved && Math.abs(dx) < 4) return;
    moved = true;
    core.classList.add("ar-dragging");
    turn(dragState.angle - (dx * 123) / dragState.diameter);
    e.stopPropagation();
  });
  function release(e) {
    if (dragState && e && e.pointerId !== dragState.id) return;
    dragState = null;
    core.classList.remove("ar-dragging");
    resumeSpin();
  }
  core.addEventListener("pointerup", release);
  core.addEventListener("lostpointercapture", release);
  core.addEventListener("pointercancel", (e) => {
    release(e);
    moved = false;
  });
  core.addEventListener("keydown", (e) => {
    if (!useEarth()) return;
    if (e.key === "Home") {
      e.preventDefault();
      resetMeridian();
    }
    if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
      e.preventDefault();
      goHome = null;
      resumeSpin();
      turn(dragOffset + (e.key === "ArrowLeft" ? -1 : 1) * (e.shiftKey ? 45 : 15));
    }
  });
  let inSight = false;
  const lights = sel(".ar-lights"),
    tails = [];
  function syncLight() {
    if (inSight && !document.hidden && canMove() && !boot) resumeSpin();
    else stopSpin();
    const show = loaded && inSight && !document.hidden && canMove() && (!boot || boot.expand);
    lights.hidden = !show;
    if (show) sweepLights();
  }
  function sweepLights() {
    for (const { spark, a, b, period, offset } of tails) {
      // 屏幕角度递减为逆时针，保留各轨道原来的起点和周期。
      const angle = tau * (offset - (elapsed / period) % 1);
      const z = S(angle);
      const cutoff = z < 0 ? smooth(87, 107, Math.hypot(C(angle) * a, z * b)) : 1;
      // 沿光点和球心的连线翻转拖尾，让亮端始终在前。
      spark.style.transform = "rotate(" + angle + "rad) scaleY(-1)";
      spark.style.opacity = String(cutoff * (dark ? 0.97 : 0.86));
    }
  }
  function resetLight() {
    tails.length = 0;
    lights.replaceChildren();
    const colors = themeTones();
    rings.slice(0, groups.length).forEach((ring, i) => {
      const [angle, a, b] = ring.axis;
      const band = el("span", "ar-band", lights);
      band.dataset.root = groups[i].title;
      band.style.transform = "rotate(" + angle + "rad) scaleY(" + b / a + ")";
      const spark = el("canvas", "ar-streak", band);
      spark.setAttribute("aria-hidden", "true");
      const W = 50,
        H = 105;
      spark.width = W * 3;
      spark.height = H * 3;
      spark.style.width = W / 3.6 + "%";
      spark.style.height = H / 3.6 + "%";
      spark.style.left = 50 + (a - 30) / 3.6 + "%";
      spark.style.top = 50 - 88 / 3.6 + "%";
      spark.style.transformOrigin = ((30 - a) / W) * 100 + "% " + (88 / H) * 100 + "%";
      const c = spark.getContext("2d"),
        tone = colors[i];
      c.setTransform(3, 0, 0, 3, 90 - a * 3, 264);
      c.lineCap = "round";
      for (let j = 0; j < 36; j++) {
        const f = j / 36,
          begin = (f - 1) * 0.53;
        c.globalAlpha = f * f * 0.88;
        c.lineWidth = 1.15 + f * 1.65;
        c.strokeStyle = tone;
        c.beginPath();
        c.arc(0, 0, a, begin, begin + 0.017);
        c.stroke();
      }
      c.save();
      c.translate(a, 0);
      c.scale(1, Math.min(2, a / b));
      c.globalAlpha = 1;
      const ray = c.createRadialGradient(0, 0, 0, 0, 0, 9);
      ray.addColorStop(0, tone);
      ray.addColorStop(0.32, tone + "9a");
      ray.addColorStop(1, tone + "00");
      c.fillStyle = ray;
      c.fillRect(-9, -9, 18, 18);
      c.fillStyle = dark ? "#fffef8" : tone;
      c.beginPath();
      c.arc(0, 0, 2.1, 0, tau);
      c.fill();
      c.restore();
      tails.push({ spark, band, a, b, period: ring.period * 1000, offset: [0.09, 0.63, 0.52, 0.28][i] });
    });
    syncLight();
  }
  function paint() {
    const d = canvas.width / 360;
    ctx = backdrop;
    ctx.setTransform(d, 0, 0, d, 180 * d, 180 * d);
    ctx.clearRect(-180, -180, 360, 360);
    const p = boot && !boot.expand ? boot.progress : !loaded && canMove() ? 0 : 1;
    const tones = themeTones();
    ctx.save();
    function tracks(front) {
      for (let i = 0; i < groups.length; i++) {
        const {
          axis: [a, rx, ry],
        } = rings[i];
        const u = smooth(0.02 + i * 0.042, 0.32 + i * 0.042, p);
        if (!u) continue;
        const hot = active === i || (selected !== vault && selected.k === i);
        const start = front ? 0 : pi,
          end = start + pi;
        const az = a + (0.27 - i * 0.16) * (1 - u),
          radius = 0.62 + 0.38 * u;
        const from = end - pi * u;
        const alpha = hot ? 0.94 : active !== -1 ? 0.26 : front ? 0.68 : 0.46;
        ctx.globalAlpha = alpha * smooth(0, 0.12, u);
        ctx.strokeStyle = tones[i];
        ctx.lineWidth = (compact ? 1.9 : 1.07) + (hot ? 0.78 : 0);
        ctx.beginPath();
        ctx.ellipse(0, 0, rx * radius, ry * radius, az, from, end);
        ctx.stroke();
        if (u < 1 && u > 0.03 && !compact) {
          const [hx, hy] = trackPoint(az, rx * radius, ry * radius, from);
          ctx.globalAlpha = 0.9 * Math.sin(pi * u);
          disk(hx, hy, 2.3, tones[i]);
        }
      }
    }
    tracks(false);
    ctx.globalAlpha = 1;
    atmosphere(p);
    ctx.restore();
    drawSurface(p);
    ctx = face;
    ctx.setTransform(d, 0, 0, d, 180 * d, 180 * d);
    ctx.clearRect(-180, -180, 360, 360);
    ctx.save();
    tracks(true);
    for (let k = 0; k < groups.length; k++) {
      const { pin, axis } = rings[k],
        [u, v] = trackPoint(...axis, pin);
      const hot = active === k,
        amp = smooth(0.28 + k * 0.042, 0.345 + k * 0.042, p);
      ctx.globalAlpha = amp;
      const radius = (compact ? 5.45 : 3.9) + (hot ? 1.65 : 0);
      disk(u, v, radius + 1.4, dark ? "#1f1f20" : "#fffeff");
      disk(u, v, radius, tones[k]);
      if (hot) {
        ctx.globalAlpha = 0.7 * amp;
        ctx.beginPath();
        ctx.arc(u, v, 10, 0, tau);
        ctx.strokeStyle = tones[k];
        ctx.lineWidth = 1.1;
        ctx.stroke();
      }
    }
    ctx.restore();
  }
  function endOpening() {
    if (!boot) return;
    boot = null;
    for (const { b } of nodes) {
      b.style.removeProperty("opacity");
      b.style.removeProperty("translate");
      b.style.removeProperty("pointer-events");
    }
    for (const s of shapes) {
      s.p.style.removeProperty("stroke-dasharray");
      s.p.style.removeProperty("stroke-dashoffset");
      s.p.style.opacity = s.overlay ? 0 : s.opacity;
    }
    for (const el of [trail, dock]) el.style.removeProperty("opacity");
    root.removeAttribute("data-enter");
    syncLight();
  }
  function roll(p) {
    const { labels, lines } = boot;
    for (const part of lines) {
      const f = Math.max(0, Math.min(1, (p - part.begin) / (part.stop - part.begin)));
      part.p.style.opacity = f === 0 ? 0 : part.alpha;
      part.p.style.strokeDashoffset = String((1 - f) * part.len);
    }
    for (const { b, when, dir } of labels) {
      const amount = smooth(when, when + boot.fade, p);
      b.style.opacity = amount;
      b.style.translate = dir * (amount - 1) * 4 + "px 0";
      b.style.pointerEvents = amount > 0.15 ? "auto" : "none";
    }
    trail.style.opacity = smooth(0.16, 0.32, p);
    dock.style.opacity = smooth(0.85, 0.99, p);
  }
  function startOpening(expand = false, progress = 0) {
    if (!canMove() || !star.length || document.hidden) {
      root.removeAttribute("data-enter");
      queue();
      return;
    }
    endOpening();
    active = -1;
    wire.querySelectorAll(".ar-wave").forEach((el) => el.remove());
    for (const el of [core, ...nodes.map((r) => r.b), ...shapes.map((s) => s.p)])
      for (const a of el.getAnimations()) a.cancel();
    if (!expand && useEarth()) {
      zoneMinutes = systemOffset();
      dragOffset = 0;
      goHome = null;
    }
    const home = selected === vault && !listing,
      lines = [],
      labels = [],
      byPath = new Map();
    const fade = expand ? 0.125 : 0.084;
    const depths = nodes.map((r) => r.n.depth),
      base = Math.min(...depths),
      levels = Math.max(...depths) - base;
    for (const s of shapes) {
      if (s.group) {
        s.p.style.opacity = 0;
        continue;
      }
      const len = s.p.getTotalLength();
      if (!len) continue;
      const a = { p: s.p, n: s.n, len, alpha: s.opacity, begin: 0, stop: 0 };
      lines.push(a);
      byPath.set(s.n, a);
      s.p.style.strokeDasharray = len + " " + len;
    }
    const earliest = new Map(),
      maxima = new Map();
    for (const l of lines) {
      const parent = l.n.parent;
      maxima.set(parent, Math.max(maxima.get(parent) || 0, l.len));
    }
    for (const r of [...nodes].sort((a, b) => a.n.depth - b.n.depth)) {
      const a = byPath.get(r.n);
      let when;
      if (home && r.role.major && a) {
        a.begin = (expand ? 0.04 : 0.34) + r.n.k * (expand ? 0.034 : 0.042);
        a.stop = a.begin + (expand ? 0.25 : 0.155);
        when = a.stop;
      } else if (!a) {
        when = expand ? 0.04 : 0.32;
      } else {
        const parentTime = earliest.get(r.n.parent) ?? (expand ? 0.04 : 0.3);
        const step = home ? (expand ? 0.43 : 0.34) : (expand ? 0.82 : 0.575) / Math.max(1, levels);
        const ratio = a.len / Math.max(1, maxima.get(r.n.parent));
        a.begin = parentTime + step * 0.245;
        a.stop = a.begin + step * (0.24 + 0.485 * ratio);
        when = a.stop;
      }
      earliest.set(r.n, when);
      labels.push({ b: r.b, when, dir: r.dir });
    }
    root.setAttribute("data-enter", "drawing");
    boot = { last: performance.now(), duration: expand ? 535 : 1850, progress, lines, labels, expand, fade };
    roll(progress);
    syncLight();
    paint();
    queue();
  }
  function clock(time) {
    frame = 0;
    if (document.hidden) return;

    if (goHome) {
      const t = Math.max(0, Math.min(1, (time - goHome.start) / 530));
      dragOffset = goHome.from * (1 - smooth(0, 1, t));
      if (t >= 1) goHome = null;
    }
    if (boot) {
      const step = Math.min(64, Math.max(0, time - boot.last));
      boot.last = time;
      boot.progress = Math.min(1, boot.progress + step / boot.duration);
      roll(boot.progress);
      if (boot.progress === 1) {
        endOpening();
        if (afterEnter) {
          const target = afterEnter;
          afterEnter = null;
          pulseTo(target);
        }
      }
    }
    paint();
    if (boot || goHome) frame = requestAnimationFrame(clock);
    else resumeSpin();
  }
  function queue() {
    if (signal.aborted || frame || document.hidden) return;
    if (!canMove()) {
      paint();
      return;
    }
    frame = requestAnimationFrame(clock);
  }
  let listing = false,
    selected = vault,
    folded = false,
    oldW = 0,
    choice = 0,
    matches = [],
    lastScene = null;
  let shapes = [],
    nodes = [],
    star = [];
  const pulseSvg = document.createElementNS(wire.namespaceURI, "svg");
  pulseSvg.setAttribute("class", "ar-beam");
  pulseSvg.setAttribute("aria-hidden", "true");
  plane.append(pulseSvg);
  let pending = null,
    frameBeam = 0,
    afterEnter = null;
  function dropBeam() {
    if (frameBeam) cancelAnimationFrame(frameBeam);
    frameBeam = 0;
    pulseSvg.replaceChildren();
    if (pending) {
      pending.target?.classList.remove("ar-landing");
      for (const t of tails) t.band.style.opacity = "1";
    }
    pending = null;
  }
  function finishBeam() {
    const next = pending?.done;
    dropBeam();
    if (next) next();
  }
  function pulseTo(n, done) {
    dropBeam();
    const route = ancestors(n);
    const paths = route.map((p) => shapes.find((s) => s.n === p && !s.group)).filter(Boolean);
    const target = nodes.find((row) => row.n === n)?.b;
    if (!target || !paths.length || !canMove() || document.hidden || !inSight) {
      done?.();
      return;
    }
    const color = tint(n);
    const segments = [];
    // 总览从对应轨道的末段出发。进到深层后沿当前视野中的父子关系穿行。
    if (selected === vault && !listing) {
      const { axis, pin } = rings[n.k],
        d = star[2] / 360;
      const trail = [];
      for (let i = 0; i <= 25; i++) {
        const pt = trackPoint(...axis, pin + 0.58 * (1 - i / 25));
        trail.push(star[0] + pt[0] * d + " " + (star[1] + pt[1] * d));
      }
      segments.push("M" + trail.join(" L"));
    }
    segments.push(...paths.map((k) => k.d));
    const parts = [];
    function mark(tag, attributes) {
      const e = document.createElementNS(wire.namespaceURI, tag);
      for (const [k, v] of Object.entries(attributes)) e.setAttribute(k, String(v));
      pulseSvg.append(e);
      return e;
    }
    let distance = 0;
    for (const d of segments) {
      const path = mark("path", { d, class: "ar-spot", stroke: color, "stroke-width": 3.1, opacity: 0 });
      const length = path.getTotalLength();
      const aura = mark("path", { d, class: "ar-spot", stroke: color, "stroke-width": 7, opacity: 0 });
      parts.push({ path, aura, offset: distance, length });
      distance += length;
    }
    const halo = mark("circle", { fill: color, r: 9, opacity: 0.23 });
    const head = mark("circle", { fill: color, r: 4, stroke: "var(--paper)", "stroke-width": 1.2 });
    const dot = mark("circle", { fill: "var(--paper)", r: 1.6 });
    pending = { target, done };
    for (let i = 0; i < tails.length; i++) tails[i].band.style.opacity = i === n.k ? ".25" : ".15";
    const begun = performance.now(),
      ms = Math.max(275, Math.min(505, 195 + distance * 0.62)),
      tail = Math.min(61, distance * 0.39);
    function step(time) {
      if (!target.isConnected || document.hidden || !inSight) {
        dropBeam();
        return;
      }
      const t = Math.max(0, (time - begun) / ms);
      const walk = (distance + tail * 0.82) * Math.min(1, t);
      const headDist = Math.min(distance, walk);
      let pos;
      for (const segment of parts) {
        const { path, aura, offset, length } = segment;
        const start = Math.max(0, walk - offset - tail),
          end = Math.min(length, walk - offset);
        const on = end > start;
        for (const item of [aura, path]) {
          item.style.opacity = on ? (item === aura ? 0.14 : 0.92) : 0;
          if (on) item.style.strokeDasharray = "0 " + start + " " + (end - start) + " " + (length + 5);
        }
        if (headDist >= offset) pos = path.getPointAtLength(Math.min(length, headDist - offset));
      }
      if (pos)
        for (const item of [head, halo, dot]) {
          item.setAttribute("cx", pos.x);
          item.setAttribute("cy", pos.y);
          item.style.opacity = (item === halo ? 0.22 : 1) * (1 - smooth(0.9, 1, t));
        }
      if (headDist >= distance - 6) target.classList.add("ar-landing");
      if (t < 1) frameBeam = requestAnimationFrame(step);
      else finishBeam();
    }
    step(begun);
  }
  function travel(n, newTab) {
    const follow = () => {
      if (!tree.accepts(n.entry)) {
        refresh();
        return;
      }
      if (n.file) {
        host.open(n.entry, newTab);
        return;
      }
      choose(n);
    };
    if (selected !== n && nodes.some((row) => row.n === n)) pulseTo(n, follow);
    else follow();
  }
  function clearFind() {
    input.value = "";
    results.hidden = true;
    results.replaceChildren();
    matches = [];
    choice = 0;
  }
  function choose(n, highlight = false, showRoot = false) {
    if (!tree.accepts(n.entry)) {
      refresh();
      return;
    }
    dropBeam();
    afterEnter = null;
    clearFind();
    listing = showRoot;
    selected = n;
    folded = false;
    root.parentElement.scrollTop = 0;
    layout(true);
    if (highlight && canMove() && boot) afterEnter = n;
    const target = nodes.find((r) => r.n === n);
    (target?.b || core).focus({ preventScroll: true });
  }
  function back() {
    if (pending) {
      dropBeam();
      return;
    }
    if (!ancestorsMenu.hidden) {
      closeTrail();
      trail.querySelector(".ar-dots")?.focus();
      return;
    }
    if (input.value || !results.hidden) {
      clearFind();
      input.focus();
      return;
    }
    if (selected === vault) {
      if (folded || listing) choose(vault);
      return;
    }
    choose(selected.parent || vault);
  }
  function overview() {
    if (!loaded || (boot && !boot.expand)) return;
    choose(vault);
  }
  function prepare() {
    interruptOpening();
    clearFind();
    dropBeam();
    endOpening();
    stopSpin();
    selected = vault;
    listing = folded = loaded = false;
    rotation = dragOffset = elapsed = 0;
    lastSurface = -Infinity;
    root.dataset.enter = "wait";
    root.parentElement.scrollTop = 0;
    oldW = 0;
    star = [];
  }
  function replay() {
    prepare();
    layout();
    syncLight();
    runIfVisible();
  }
  const ancestorsMenu = el("div", "ar-ancestors", root);
  ancestorsMenu.hidden = true;
  function closeTrail() {
    ancestorsMenu.hidden = true;
    ancestorsMenu.replaceChildren();
    trail.querySelector(".ar-dots")?.setAttribute("aria-expanded", "false");
  }
  function showTrail(chain, trigger) {
    if (!ancestorsMenu.hidden) {
      closeTrail();
      return;
    }
    clearFind();
    ancestorsMenu.hidden = false;
    trigger.setAttribute("aria-expanded", "true");
    chain.forEach((n, i) => {
      const item = button(ancestorsMenu, "");
      el("span", "", item, String(i + 1).padStart(2, "0"));
      el("span", "", item, n.title);
      item.onclick = () => choose(n);
    });
    ancestorsMenu.querySelector("button")?.focus({ preventScroll: true });
  }
  function breadcrumbs() {
    closeTrail();
    trail.replaceChildren();
    const pathNodes = ancestors(selected.file ? selected.parent : selected);
    const slot = trail.clientWidth;
    function fit(keep) {
      trail.replaceChildren();
      const list = keep === pathNodes.length ? pathNodes : [vault, null, ...pathNodes.slice(-keep)];
      let length = 0;
      for (const n of list) {
        if (n !== vault) {
          const sep = el("span", "ar-separator", trail, "/");
          length += sep.offsetWidth + 2;
        }
        if (!n) {
          const dots = button(trail, "ar-dots", "…");
          dots.setAttribute("aria-description", "查看整条路径");
          dots.setAttribute("aria-expanded", "false");
          dots.onclick = () => showTrail(pathNodes, dots);
          length += dots.scrollWidth + 2;
        } else {
          const b = button(trail, "", n.title);
          b.onclick = () => choose(n, true, n === vault);
          length += b.scrollWidth + 2;
        }
      }
      return length <= slot;
    }
    if (!fit(pathNodes.length) && pathNodes.length > 2) {
      for (let k = pathNodes.length - 2; k >= 1; k--) if (fit(k)) break;
    }
    dock.replaceChildren();
    if (selected.file) {
      const file = selected;
      const open = button(dock, "ar-open", "打开文件");
      open.onclick = (e) => travel(file, e.metaKey || e.ctrlKey);
    } else if (selected !== vault || listing) {
      const p = button(dock, "ar-back");
      icon(p, "corner-up-left");
      el("span", "", p, "返回上一级");
      p.onclick = back;
      const q = button(dock, "");
      icon(q, "orbit");
      el("span", "", q, "全部目录");
      q.onclick = overview;
    }
  }
  function glyph(b, n) {
    const container = el("span", "ar-glyph " + (n.file ? "is-file" : "is-folder"), b);
    container.setAttribute("aria-hidden", "true");
    if (n.file) {
      icon(container, "file-text");
      return;
    }
    // 宿主的 folder 图标可能指向打开的文件夹，使用留白的轮廓避免挡住数字。
    const outline = document.createElementNS(wire.namespaceURI, "svg");
    outline.setAttribute("viewBox", "0 0 26 24");
    outline.setAttribute("fill", "none");
    const shape = document.createElementNS(wire.namespaceURI, "path");
    shape.setAttribute("stroke", "currentColor");
    shape.setAttribute("stroke-linejoin", "round");
    shape.setAttribute(
      "d",
      "M2 5.5Q2 3 4.5 3H9Q10 3 11 4L12 5Q13 6 14 6H21.5Q24 6 24 8.5V18.5Q24 21 21.5 21H4.5Q2 21 2 18.5Z",
    );
    outline.append(shape);
    container.append(outline);
    const total = n.count;
    el("span", "ar-count", container, String(total));
    b.setAttribute("aria-description", "直属子项 " + total + " 个");
    if (total >= 100) {
      container.style.width = 16 + String(total).length * 6 + "px";
      container.querySelector("svg")?.setAttribute("preserveAspectRatio", "none");
    }
  }

  const pages = new Map();
  function chunk(parent, focus) {
    const range = segment(parent.kids, focus, pages.get(parent.entry));
    pages.set(parent.entry, range.page);
    return { ...range, parent: range.total > 1 ? parent : null };
  }
  let dragged;
  function bindEntry(b, n, major) {
    b.dataset.path = path(n);
    b.dataset.kind = n.file ? "file" : "folder";
    b.draggable = true;
    if (!major) {
      b.classList.add("air-orbit-item");
      return;
    }
    b.ondragstart = (e) => {
      dragged = path(n);
      e.dataTransfer.effectAllowed = "move";
      e.dataTransfer.setData("application/x-air-room", dragged);
    };
    b.ondragover = (e) => {
      if (dragged && dragged !== path(n)) {
        e.preventDefault();
        b.classList.add("is-over");
      }
    };
    b.ondragleave = () => b.classList.remove("is-over");
    b.ondragend = () => {
      dragged = null;
      board.querySelectorAll(".is-over").forEach((el) => el.classList.remove("is-over"));
    };
    b.ondrop = (e) => {
      if (!dragged) return;
      e.preventDefault();
      e.stopPropagation();
      const from = dragged;
      dragged = null;
      b.classList.remove("is-over");
      if (from !== path(n)) host.swap(from, path(n));
    };
  }
  function paginate(segment, left, y, width) {
    if (!segment.parent) return;
    const { page, total, parent } = segment;
    const row = el("div", "ar-pager", board);
    row.setAttribute("aria-description", parent.title + " 分页");
    const prev = button(row, "", "上页");
    prev.disabled = page === 0;
    el("span", "", row, page + 1 + " / " + total);
    const next = button(row, "", "下页");
    next.disabled = page === total - 1;
    const jump = (offset) => {
      pages.set(parent.entry, page + offset);
      choose(parent, false, parent === vault);
      const keys = board.querySelectorAll(".ar-pager");
      keys[keys.length - 1]?.querySelector("button:enabled")?.focus({ preventScroll: true });
    };
    prev.onclick = () => jump(-1);
    next.onclick = () => jump(1);
    row.style.left = Math.min(left, Math.max(0, width - row.offsetWidth - 2)) + "px";
    row.style.top = y + "px";
  }
  function tag(n, role = {}, dir = 1, max = 150) {
    const { major = false, base = false, lit = false } = role;
    const b = button(
      board,
      "ar-node" +
        (major ? " ar-major" : "") +
        (base ? " ar-root-label" : "") +
        (lit ? " ar-focus" : "") +
        (n === selected && n.file ? " ar-picked" : ""),
    );
    b.dataset.id = n.id;
    if (n !== vault) bindEntry(b, n, major);
    b.style.maxWidth = Math.floor(max) + "px";
    b.style.width = "max-content";
    b.style.setProperty("--tint", tint(n));
    const open = lit || (major && selected === vault && !folded && plane.clientWidth >= 770);
    glyph(b, n);
    el("span", "ar-text", b, n.title);
    if (!n.file && !base) b.setAttribute("aria-expanded", String(open));
    b.onclick = (e) => {
      if (base || (n === selected && !n.file)) choose(n.parent || vault);
      else travel(n, e.metaKey || e.ctrlKey);
    };
    const start = () => shine(n),
      end = () => shine(null);
    b.addEventListener("pointerenter", start);
    b.addEventListener("pointerleave", end);
    b.addEventListener("focus", start);
    b.addEventListener("blur", end);
    const r = { b, n, dir, role };
    nodes.push(r);
    return r;
  }
  function size(r) {
    r.w = Math.ceil(r.b.getBoundingClientRect().width);
    r.h = Math.ceil(r.b.getBoundingClientRect().height);
    return r;
  }
  function at(r, x, y) {
    r.x = x;
    r.y = y;
    r.b.style.left = x - r.w / 2 + "px";
    r.b.style.top = y - r.h / 2 + "px";
  }
  function setCore(x, y, d) {
    compact = d < 155;
    core.style.width = d + "px";
    core.style.left = x + "px";
    core.style.top = y + "px";
    const side = Math.ceil(d * Math.min(2.5, Math.max(2, window.devicePixelRatio)));
    if (canvas.width !== side) canvas.width = canvas.height = front.width = front.height = side;
    const sphereSide = Math.min(414, Math.max(100, Math.round((side * 188) / 360)));
    const surface = renderer.surface;
    if (surface.width !== sphereSide) surface.width = surface.height = sphereSide;
    star = [x, y, d];
    paint();
  }
  function line(d, n, type, lit = false) {
    const p = document.createElementNS(wire.namespaceURI, "path");
    p.setAttribute("d", d);
    p.setAttribute("class", "ar-wire");
    p.style.stroke = type === "main" ? tint(n) : "color-mix(in srgb," + tint(n) + " 29%,var(--link))";
    const opacity = lit ? 0.99 : type === "main" ? 0.78 : 0.76;
    p.style.opacity = opacity;
    p.setAttribute("stroke-width", String(stroke + (type === "main" ? 0.2 : 0)));
    if (lit) p.style.stroke = tint(n);
    wire.append(p);
    shapes.push({ p, n, d, opacity, lit });
  }
  function shine(n) {
    if (boot || pending) return;
    for (let i = 0; i < tails.length; i++) tails[i].band.style.opacity = n && n.k !== i ? ".23" : "1";
    active = n ? n.k : -1;
    queue();
    wire.querySelectorAll(".ar-wave").forEach((e) => e.remove());
    const route = ancestors(n);
    for (const part of shapes) {
      const hot = route.includes(part.n);
      if (part.overlay && !n) {
        part.p.style.opacity = 0;
        continue;
      }
      part.p.style.opacity = part.overlay ? 0 : n ? (part.n.k === n.k ? 0.7 : 0.36) : part.opacity;
      if (!hot || part.group) continue;
      const p = part.p.cloneNode(false);
      p.setAttribute("class", "ar-wave");
      p.style.stroke = tint(n);
      p.style.opacity = 1;
      p.setAttribute("stroke-width", String(stroke + 0.45));
      wire.append(p);
    }
  }
  function sweep(origin, branch, dir, small) {
    const left = origin[0],
      right = branch.x - dir * (branch.w / 2 + 4),
      a = origin[1],
      b = branch.y;
    if (small) {
      const end = branch.y + Math.sign(a - b) * (branch.h / 2 + 4);
      const mid = (end + a) * 0.5;
      line(
        "M" + left + " " + a + " C" + left + " " + mid + " " + branch.x + " " + mid + " " + branch.x + " " + end,
        branch.n,
        "main",
      );
      return;
    }
    const l = Math.max(Math.abs(right - left) * 0.46, Math.min(Math.abs(b - a) * 0.32, 33)) * dir;
    line(
      "M" + left + " " + a + " C" + (left + l) + " " + a + " " + (right - l) + " " + b + " " + right + " " + b,
      branch.n,
      "main",
      branch.role.lit,
    );
  }
  function fork(parent, kids, dir) {
    if (!kids.length) return;
    const from = parent.x + dir * (parent.w / 2 + 5),
      mid = parent.y;
    const end = kids[0].x - dir * (kids[0].w / 2 + 4);
    const slack = Math.abs(end - from),
      spine = from + dir * slack * 0.5;
    // 从父节点水平连到竖干。只在子项侧拐弯，交点两侧留一段直线。
    const parts = kids.map((r) => {
      const distance = Math.abs(r.y - mid),
        sy = Math.sign(r.y - mid);
      const radius = Math.max(0, Math.min(bend, slack * 0.5 - 2, distance - 5));
      let path = "M" + from + " " + mid + " H" + spine;
      if (distance > 0.01) {
        path += " V" + (r.y - sy * radius);
        if (radius > 0)
          path +=
            " A" +
            radius +
            " " +
            radius +
            " 0 0 " +
            (dir * sy < 0 ? 1 : 0) +
            " " +
            (spine + dir * radius) +
            " " +
            r.y;
      }
      return { d: path + " H" + end, n: r.n, lit: !!r.role.lit };
    });
    line(parts.map((t) => t.d).join(" "), parts[0].n, "child");
    shapes.at(-1).group = true;
    for (const part of parts) {
      line(part.d, part.n, "child", part.lit);
      if (!part.lit) {
        shapes.at(-1).overlay = true;
        shapes.at(-1).p.style.opacity = 0;
      }
    }
  }
  function band(rows, spacing) {
    let sum = 0;
    for (const r of rows) {
      const span = Math.max(spacing, r.h + 6);
      r.offset = sum + span / 2;
      sum += span;
    }
    return sum;
  }
  function atlas(w) {
    const small = w < 770 || folded;
    const rows = groups.map((n, i) => {
      const dir = i < 2 ? -1 : 1;
      const leader = tag(n, { major: true }, dir, Math.max(small ? 150 : 128, w * 0.17));
      const children =
        !small && n.kids
          ? n.kids.slice(0, 10).map((m) => tag(m, {}, dir, Math.max(125, Math.min(154, w * 0.18))))
          : [];
      return { dir, leader, children };
    });
    nodes.forEach(size);
    const spacing = Math.min(40, Math.max(34, w * 0.039));
    for (const row of rows) row.height = band(row.children, spacing);
    const sum = (i) => (rows[i]?.height || 0) + (rows[i + 1]?.height || 0);
    const pairH = Math.max(sum(0), sum(2));
    const h = small ? Math.max(334, Math.min(479, w * 0.8)) : Math.max(458, pairH + 83);
    const middle = h / 2;
    const d = small ? Math.min(278, w * 0.58, h * 0.64) : Math.min(358, w * 0.328);
    setCore(w / 2, middle, d);
    coreName.textContent = (w < 770 ? "搜索" : small ? "展开" : "收起") + "，双击打开关系图谱";
    const mainW = Math.max(0, ...rows.map((o) => o.leader.w));
    const far = Math.max(...rows.flatMap((o) => o.children.map((c) => c.w)), 0);
    const join = Math.max(far + 10, w * 0.158);
    const slot = small ? Math.max(mainW / 2 + 6, w * 0.172) : Math.max(w * 0.25, join + mainW / 2 + 31);
    for (let i = 0; i < rows.length; i++) {
      const { dir, leader, children, height } = rows[i];
      const low = i % 2 === 1;
      const right = dir > 0;
      const pad = right ? 21 : Math.max(27, (h - sum(0)) * 0.24);
      const level = small ? h * (low ? 0.83 : 0.17) : low ? h - pad - height / 2 : pad + height / 2;
      const ax = right ? w - slot : slot;
      at(leader, ax, level);
      const position = trackPoint(...rings[i].axis, rings[i].pin);
      const startX = w / 2 + (position[0] * d) / 360;
      const startY = middle + (position[1] * d) / 360;
      sweep([startX, startY], leader, dir, small);
      const span = far;
      for (const child of children) {
        child.b.classList.add("ar-side");
        child.b.style.width = span + "px";
        child.w = span;
        at(child, (right ? w - join : join) + (dir * span) / 2, level - height / 2 + child.offset);
      }
      fork(leader, children, dir);
    }
    return h;
  }
  function inspect(w) {
    const anchor = selected.file ? selected.parent : selected;
    const pathNodes = anchor === vault ? [vault] : ancestors(anchor).slice(1);
    const depth = w >= 875 ? 3 : w >= 594 ? 2 : 1;
    const route = pathNodes.slice(-depth),
      starter = route[0];
    const seed = tag(starter, { base: true }, 1, Math.max(115, Math.min(160, w * 0.32)));
    const segments = route.map((n, i) => chunk(n, route[i + 1] ?? (selected === anchor ? null : selected)));
    const cols = route.map((n, i) =>
      segments[i].entries.map((child) =>
        tag(child, { lit: child === route[i + 1] || child === selected }, 1, Math.min(290, w * 0.61)),
      ),
    );
    nodes.forEach(size);
    const heights = cols.map((col) => band(col, w > 800 ? 44 : 41));
    const h = Math.max(w > 620 ? 426 : 332, Math.max(...heights) + 53);
    const d = Math.min(w > 800 ? 165 : 138, w * 0.25);
    const widths = [
      Math.max(d, seed.w),
      ...cols.map((col, i) => Math.max(segments[i].parent ? 128 : 0, ...col.map((n) => n.w))),
    ];
    let gap = Math.min(116, Math.max(40, (w - widths.reduce((x, y) => x + y, 0) - 28) / cols.length));
    const available = w - 20 - cols.length * gap;
    let overflow = widths.reduce((x, y) => x + y, 0) - available;
    for (let i = widths.length - 1; i > 0 && overflow > 0; i--) {
      const delta = Math.min(
        overflow,
        Math.max(0, widths[i] - (segments[i - 1].parent ? 125 : i === widths.length - 1 ? 107 : 88)),
      );
      overflow -= delta;
      widths[i] -= delta;
      for (const r of cols[i - 1]) {
        r.b.style.maxWidth = widths[i] + "px";
        size(r);
      }
      heights[i - 1] = band(cols[i - 1], w > 800 ? 43 : 40);
    }
    if (overflow > 0) gap -= overflow / cols.length;
    const full = widths.reduce((x, y) => x + y, 0) + cols.length * gap;
    const pagerHeight = segments.some((s) => s.parent) ? 45 : 0;
    const H = Math.max(h, Math.max(...heights) + 48) + pagerHeight,
      start = Math.max(4, (w - full) / 2);
    setCore(start + widths[0] / 2, (H - pagerHeight) / 2 - 16, d);
    at(seed, star[0], star[1] + d * 0.465 + 15);
    coreName.textContent = "返回首页，双击打开关系图谱";
    let cursor = start + widths[0] + gap,
      baseY = (H - pagerHeight) / 2,
      source = { x: star[0], y: star[1], w: d * 0.76 };
    for (let i = 0; i < cols.length; i++) {
      const col = cols[i],
        height = heights[i];
      let top = Math.max(15, Math.min(baseY - height / 2, H - pagerHeight - 15 - height));
      const centerItem = col.find((r) => Math.abs(top + r.offset - baseY) < 9);
      if (
        centerItem &&
        baseY - centerItem.offset >= 12 &&
        baseY - centerItem.offset + height <= H - pagerHeight - 12
      )
        top = baseY - centerItem.offset;
      for (const r of col) at(r, cursor + r.w / 2, top + r.offset);
      fork(source, col, 1);
      paginate(segments[i], cursor, top + height + 4, w);
      if (i < cols.length - 1) {
        const next = col.find((r) => r.n === route[i + 1]);
        source = next;
        baseY = next.y;
      }
      cursor += widths[i + 1] + gap;
    }
    return H;
  }
  function layout(animate = false) {
    const progress = !animate && boot && !boot.expand && canMove() ? boot.progress : null;
    cancelClick();
    dropBeam();
    afterEnter = null;
    endOpening();
    release();
    goHome = null;
    const w = plane.clientWidth;
    if (!w) return;
    oldW = w;
    input.placeholder = w < 410 ? "搜索笔记" : "搜索目录与笔记";
    const last = lastScene;
    board.replaceChildren();
    wire.replaceChildren();
    nodes = [];
    shapes = [];
    active = -1;
    if (frame) cancelAnimationFrame(frame);
    frame = 0;
    breadcrumbs();
    const height = selected === vault && !listing ? atlas(w) : inspect(w);
    if (!selected.file && !selected.count) el("span", "", dock, "此目录暂无可见项目");
    plane.style.height = height + "px";
    wire.setAttribute("viewBox", "0 0 " + w + " " + height);
    pulseSvg.setAttribute("viewBox", "0 0 " + w + " " + height);
    lastScene = { star, pts: new Map(nodes.map((r) => [r.n.id, [r.x, r.y]])) };
    for (const t of tails) t.band.style.opacity = "1";
    if (progress !== null) {
      startOpening(false, progress);
    } else if (animate && last && canMove()) {
      startOpening(true);
      core.animate(
        [
          {
            transform:
              "translate(" +
              (last.star[0] - star[0]) +
              "px," +
              (last.star[1] - star[1]) +
              "px) scale(" +
              last.star[2] / star[2] +
              ")",
          },
          { transform: "none" },
        ],
        { duration: 245, easing: "cubic-bezier(.18,.7,.19,1)" },
      );
    } else if (loaded) syncLight();
  }
  function find() {
    dropBeam();
    closeTrail();
    const q = input.value.trim().toLowerCase();
    results.replaceChildren();
    choice = 0;
    matches = [];
    results.hidden = !q;
    if (!q) return;

    matches = tree.search(q, selected.file ? selected.parent.entry : selected.entry);
    if (!matches.length) el("p", "", results, "没有匹配的目录或笔记");
    for (const n of matches) {
      const b = button(results, "ar-result");
      b.dataset.path = path(n);
      glyph(b, n);
      const label = el("span", "", b);
      el("span", "", label, n.title);
      el("small", "", label, path(n));
      b.onclick = () => choose(n, true);
    }
    results.firstElementChild?.classList.add("ar-hit");
  }
  function recolor() {
    zoneMinutes = systemOffset();
    rotation = dragOffset = 0;
    goHome = null;
    root.style.colorScheme = dark ? "dark" : "light";
    root.dataset.body = dark ? "moon" : "earth";
    core.classList.toggle("ar-turnable", useEarth());
    layout();
    resetLight();
  }
  sel(".ar-brand").onclick = overview;
  function singleClick() {
    if (selected !== vault || listing) return overview();
    if (plane.clientWidth < 770) {
      input.focus();
      return;
    }
    folded = !folded;
    layout(true);
  }
  core.onclick = (event) => {
    cancelClick();
    if (event.detail === 0) {
      singleClick();
      return;
    }
    if (event.detail === 1) ignoreDouble = moved;
    if (moved || event.detail > 1) return;
    clickTimer = window.setTimeout(singleClick, 360);
  };
  core.ondblclick = (event) => {
    event.preventDefault();
    event.stopPropagation();
    cancelClick();
    if (!moved && !ignoreDouble) void host.graph();
    ignoreDouble = false;
  };
  input.addEventListener("input", find);
  input.addEventListener("keydown", (e) => {
    if (e.isComposing || !matches.length) return;
    if (e.key === "Enter") {
      e.preventDefault();
      choose(matches[choice], true);
    }
    if (e.key === "ArrowUp" || e.key === "ArrowDown") {
      e.preventDefault();
      choice = (matches.length + choice + (e.key === "ArrowDown" ? 1 : -1)) % matches.length;
      Array.from(results.children).forEach((b, i) => b.classList.toggle("ar-hit", choice === i));
      results.children[choice]?.scrollIntoView({ block: "nearest" });
    }
  });
  root.addEventListener("keydown", (e) => {
    if (e.isComposing) return;
    if (e.key === "Escape") {
      e.preventDefault();
      back();
    }
    if (e.key === "/" && e.target !== input && !e.metaKey && !e.ctrlKey) {
      e.preventDefault();
      input.focus();
    }
  });
  root.addEventListener("pointerdown", (e) => {
    if (!ancestorsMenu.contains(e.target) && !trail.contains(e.target)) closeTrail();
    if (!results.hidden && !results.contains(e.target) && !sel(".ar-search").contains(e.target)) clearFind();
  });
  let introFrame = 0;
  function runIfVisible() {
    if (introFrame || loaded || !inSight || document.hidden || !star.length || signal.aborted) return;
    const requested = performance.now();
    function begin(now) {
      introFrame = 0;
      if (loaded || !inSight || document.hidden || signal.aborted || !plane.clientWidth || !star.length) return;
      // 等标签可见、布局稳定，避免首帧在宿主启动遮罩下播放。
      const bounds = core.getBoundingClientRect();
      const hit = document.elementFromPoint(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
      if (
        canMove() &&
        (now - requested < 35 ||
          (!renderer.surface.dataset.ready && now - requested < 600) ||
          (!root.contains(hit) && now - requested < 2000))
      ) {
        introFrame = requestAnimationFrame(begin);
        return;
      }
      loaded = true;
      if (canMove()) startOpening();
      else {
        root.removeAttribute("data-enter");
        queue();
        syncLight();
      }
    }
    introFrame = requestAnimationFrame(begin);
  }
  function interruptOpening() {
    if (introFrame) cancelAnimationFrame(introFrame);
    introFrame = 0;
    if (!boot) return;
    const full = !boot.expand;
    endOpening();
    if (full) {
      loaded = false;
      root.dataset.enter = "wait";
    }
  }
  function skipOpening() {
    loaded = true;
    if (boot) {
      endOpening();
      paint();
    }
    root.removeAttribute("data-enter");
    afterEnter = null;
    syncLight();
  }
  root.addEventListener("pointerdown", skipOpening, { capture: true });
  root.addEventListener("keydown", skipOpening, { capture: true });

  input.addEventListener("input", skipOpening);
  const theme = new window.MutationObserver(() => {
    const next = document.body.classList.contains("theme-dark");
    if (next !== dark) {
      dark = next;
      recolor();
    }
  });
  theme.observe(document.body, { attributes: true, attributeFilter: ["class"] });
  quiet.addEventListener(
    "change",
    () => {
      skipOpening();
      layout();
      syncLight();
    },
    { signal },
  );
  let resizeFrame = 0;
  const resize = new window.ResizeObserver(() => {
    if (resizeFrame || !plane.clientWidth || plane.clientWidth === oldW) return;
    resizeFrame = requestAnimationFrame(() => {
      resizeFrame = 0;
      if (!signal.aborted && plane.clientWidth && plane.clientWidth !== oldW) {
        layout();
        runIfVisible();
      }
    });
  });
  resize.observe(plane);
  const observer = new window.IntersectionObserver((entries) => {
    inSight = entries.at(-1)?.isIntersecting || false;
    if (inSight) runIfVisible();
    else {
      cancelClick();
      dropBeam();
      interruptOpening();
    }
    syncLight();
  });
  document.addEventListener(
    "visibilitychange",
    () => {
      if (document.hidden) {
        cancelClick();
        dropBeam();
        interruptOpening();
        if (frame) cancelAnimationFrame(frame);
        frame = 0;
        active = -1;
      } else {
        refreshZone();
        if (!loaded) runIfVisible();
        else queue();
      }
      syncLight();
    },
    { signal },
  );
  recolor();
  window.addEventListener("focus", refreshZone, { signal });
  observer.observe(core);
  if (!canMove()) queue();

  function refresh() {
    if (signal.aborted) return;
    refreshField();
    const route = ancestors(selected).reverse();
    tree = host.data();
    vault = tree.vault;
    groups = tree.groups.slice(0, 4);
    selected = route.map((n) => tree.locate(n.entry)).find(Boolean) || vault;
    for (const entry of pages.keys()) if (!tree.accepts(entry)) pages.delete(entry);
    layout();
    resetLight();
    runIfVisible();
    if (input.value) find();
  }
  return {
    refresh,
    overview,
    prepare,
    replay,
    destroy() {
      cancelClick();
      if (introFrame) cancelAnimationFrame(introFrame);
      if (resizeFrame) cancelAnimationFrame(resizeFrame);
      controller.abort();
      layer.remove();
      resize.disconnect();
      theme.disconnect();
      observer.disconnect();
      dropBeam();
      stopSpin();
      if (frame) cancelAnimationFrame(frame);
      tails.length = 0;
      renderer.destroy();
      root.replaceChildren();
    },
  };
}

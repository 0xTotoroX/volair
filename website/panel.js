import { lang, t } from "./locale.js";
import { createTimeComparison } from "./clock.js";

(() => {
  const get = id => document.getElementById(id);
  const nativePanel = get("native-panel");
  const clock = createTimeComparison();
  const groups = {
    info: { title: ["信息", "Information"], modules: ["time"], scene: "time" },
    tools: { title: ["工具", "Tools"], modules: ["capture"], scene: "capture" },
    system: { title: ["系统", "System"], modules: ["input", "mic", "output"], scene: "mic" }
  };
  const titles = {
    time: ["时间对照", "Time comparison"], capture: ["截图", "Screenshot"],
    input: ["输入法", "Input source"], mic: ["麦克风", "Microphone"], output: ["播放设备", "Playback devices"]
  };
  const modeLabels = { off: ["关闭", "Off"], auto: ["自动", "Auto"], locked: ["锁定", "Lock"] };
  const lockedStatus = ["已锁定", "Locked"];
  const sceneGroup = { mic: "system", time: "info", capture: "tools" };
  const modules = Object.keys(titles);
  const categories = nativePanel.querySelector(".categories");
  const tabs = [...categories.querySelectorAll("[role=tab]")];
  const choices = [...document.querySelectorAll(".scene-choices [data-scene]")];
  const moduleSwitches = new Map();
  const panelLabels = [];
  let category = "system";
  let page = "overview";
  let usbOnline = true;
  let translated = false;
  let lastAnnouncement = ["", ""];

  function appendLabel(parent, words) {
    const text = document.createTextNode(t(...words));
    parent.append(text);
    panelLabels.push([text, words]);
  }

  function button(className = "") {
    const result = document.createElement("button");
    result.type = "button";
    result.className = className;
    return result;
  }

  function announce(zh, en) {
    lastAnnouncement = [zh, en];
    get("announcement").textContent = t(zh, en);
  }

  // 设备选择与实际使用项分别保存。外麦掉线只改变可用项，锁定目标保留。
  function deviceChannel(id, devices) {
    const names = Object.keys(devices);
    const root = get(id);
    const detail = document.createElement("div");
    detail.className = "device-detail";
    const modes = document.createElement("div");
    modes.className = "segments";
    modes.setAttribute("role", "group");
    const hint = document.createElement("p");
    hint.className = "device-hint";
    const waiting = document.createElement("p");
    waiting.className = "waiting";
    waiting.id = id + "-waiting";
    const modeButtons = new Map();
    const deviceButtons = [];
    let mode = "off";
    let current = names[0];
    let locked = null;

    function online(name) {
      return id !== "mic" || name !== "usb" || usbOnline;
    }

    function update(speak = false) {
      if (mode === "locked" && online(locked)) current = locked;
      else if (mode !== "off" || !online(current)) current = names.find(online);
      const awaiting = mode === "locked" && locked !== current;
      const status = mode === "locked" ? (awaiting ? ["等待接入", "Waiting to reconnect"] : lockedStatus) : modeLabels[mode];
      const [zhTitle, enTitle] = titles[id];
      const [zhCurrent, enCurrent] = devices[current];
      modes.setAttribute("aria-label", t(zhTitle + "管理模式", enTitle + " management mode"));
      root.querySelector(".row-name small").textContent = t(...status);
      root.querySelector(".row-value").textContent = t(zhCurrent, enCurrent);
      for (const [key, control] of modeButtons) control.setAttribute("aria-pressed", String(key === mode));
      names.forEach((name, i) => {
        const row = deviceButtons[i];
        const selected = mode === "locked" && locked === name;
        row.disabled = !online(name);
        row.setAttribute("aria-pressed", String(selected));
        const states = [selected && t(...lockedStatus), !online(name) && t("离线", "Offline")].filter(Boolean);
        row.querySelector("small").textContent = states.join(" · ");
        if (name === current) states.push(t("当前使用", "Currently in use"));
        row.setAttribute("aria-label", [t(...devices[name]), ...states].join(lang === "en" ? ", " : "，"));
        row.querySelector(".icon").style.visibility = name === current ? "visible" : "hidden";
      });
      hint.hidden = mode === "locked";
      hint.textContent = mode === "auto" ? t("按列表顺序选择可用项目", "Use the first available item in the list")
        : t("由系统管理，点击项目将切换并锁定", "Managed by the system. Select an item to switch to it and lock it.");
      waiting.hidden = !awaiting;
      waiting.textContent = awaiting ? t("等待 " + devices[locked][0] + " 接入",
        "Waiting for " + devices[locked][1] + " to reconnect") : "";
      if (speak) {
        const zh = zhTitle + "，" + status[0] + "，当前使用" + zhCurrent;
        const en = enTitle + ", " + status[1] + ". Now using " + enCurrent + ".";
        announce(awaiting ? zh + "。仍锁定" + devices[locked][0] : zh,
          awaiting ? en + " Still locked to " + devices[locked][1] + "." : en);
      }
    }

    for (const [key, label] of Object.entries(modeLabels)) {
      const control = button();
      appendLabel(control, label);
      control.addEventListener("click", () => {
        if (mode === key) return;
        mode = key;
        if (key === "locked") locked = current;
        if (key === "auto") locked = null;
        update(true);
      });
      modes.append(control);
      modeButtons.set(key, control);
    }
    detail.append(modes);
    for (const name of names) {
      const row = button("device-choice");
      row.innerHTML = '<span></span><small></small><svg class="icon" aria-hidden="true"><use href="#i-check"/></svg>';
      appendLabel(row.firstElementChild, devices[name]);
      row.addEventListener("click", () => {
        mode = "locked";
        locked = name;
        update(true);
      });
      deviceButtons.push(row);
      detail.append(row);
    }
    detail.append(hint);
    root.append(detail);
    root.after(waiting);
    update();
    return { update };
  }

  const input = deviceChannel("input", { pinyin: ["简体拼音", "Pinyin – Simplified"], abc: ["ABC", "ABC"] });
  const mic = deviceChannel("mic", { builtin: ["内置麦克风", "Built-in mic"], usb: ["USB 麦克风", "USB mic"] });
  const output = deviceChannel("output", { speakers: ["内置扬声器", "Built-in speakers"], headphones: ["蓝牙耳机", "Bluetooth headphones"] });

  function closeMenu() {
    get("more-menu").hidden = true;
    get("more").setAttribute("aria-expanded", "false");
  }

  function renderNavigation() {
    const visible = Object.keys(groups).filter(key => groups[key].modules.some(id => !get(id).hidden));
    if (!visible.includes(category)) category = visible[0] ?? "system";
    for (const tab of tabs) {
      const key = tab.id.slice(4);
      tab.hidden = !visible.includes(key);
      tab.tabIndex = key === category ? 0 : -1;
      tab.setAttribute("aria-selected", String(key === category));
      get("group-" + key).hidden = tab.hidden || key !== category;
    }
    categories.hidden = visible.length < 2;
    get("empty").hidden = visible.length > 0;
    for (const id of ["overview", "manager", "sample"]) get(id).hidden = page !== id;
    nativePanel.classList.toggle("glass-popover", page !== "sample");
    nativePanel.classList.toggle("capture-overlay", page === "sample");
    const activeScene = groups[category].scene;
    for (const choice of choices) {
      const active = choice.dataset.scene === activeScene;
      if (active) choice.setAttribute("aria-current", "true");
      else choice.removeAttribute("aria-current");
      get("tip-" + choice.dataset.scene).hidden = !active;
    }
    get("demo").setAttribute("aria-describedby", "tip-" + activeScene);
    get("cable").hidden = nativePanel.hidden || page !== "overview" || category !== "system" || get("mic").hidden;
    get("status-wing").setAttribute("aria-expanded", String(!nativePanel.hidden && page !== "sample"));
  }

  function openOnly(id) {
    for (const module of modules) get(module).open = module === id;
  }
  for (const id of modules) {
    const item = get(id);
    item.addEventListener("toggle", () => {
      if (item.open && !item.hidden) openOnly(id);
    });
  }

  function selectCategory(key) {
    category = key;
    page = "overview";
    closeMenu();
    const featured = groups[key].scene;
    openOnly(get(featured).hidden ? null : featured);
    renderNavigation();
  }
  for (const tab of tabs) tab.addEventListener("click", () => selectCategory(tab.id.slice(4)));
  categories.addEventListener("keydown", event => {
    if (!["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key)) return;
    const visible = tabs.filter(tab => !tab.hidden);
    const index = visible.indexOf(event.target);
    if (index < 0) return;
    event.preventDefault();
    let next = event.key === "Home" ? 0 : visible.length - 1;
    if (event.key.startsWith("Arrow")) {
      next = (index + (event.key === "ArrowRight" ? 1 : -1) + visible.length) % visible.length;
    }
    selectCategory(visible[next].id.slice(4));
    visible[next].focus();
  });

  function togglePanel() {
    if (page === "sample") {
      get("sample-back").click();
      return;
    }
    nativePanel.hidden = !nativePanel.hidden;
    closeMenu();
    if (nativePanel.hidden) {
      page = "overview";
      openOnly(null);
      clock.reset();
    }
    renderNavigation();
    get("status-wing").focus({ preventScroll: true });
  }
  get("status-wing").addEventListener("click", togglePanel);
  get("more").addEventListener("click", () => {
    const menu = get("more-menu");
    menu.hidden = !menu.hidden;
    get("more").setAttribute("aria-expanded", String(!menu.hidden));
    if (!menu.hidden) get("manage").focus();
  });
  document.addEventListener("click", event => {
    if (!event.target.closest(".native-head, .languages [data-language]")) closeMenu();
  });

  function showManager() {
    closeMenu();
    page = "manager";
    renderNavigation();
    get("manager-back").focus();
  }
  get("manage").addEventListener("click", showManager);
  get("empty-manage").addEventListener("click", showManager);
  get("manager-back").addEventListener("click", () => {
    page = "overview";
    renderNavigation();
    get("more").focus();
  });
  for (const group of Object.values(groups)) {
    const fieldset = document.createElement("fieldset");
    const legend = document.createElement("legend");
    appendLabel(legend, group.title);
    fieldset.append(legend);
    for (const id of group.modules) {
      const label = document.createElement("label");
      const checkbox = document.createElement("input");
      checkbox.type = "checkbox";
      checkbox.className = "vi-switch";
      checkbox.checked = true;
      appendLabel(label, titles[id]);
      label.append(checkbox);
      fieldset.append(label);
      moduleSwitches.set(id, checkbox);
      checkbox.addEventListener("change", () => {
        get(id).hidden = !checkbox.checked;
        if (!checkbox.checked) get(id).open = false;
        renderNavigation();
      });
    }
    get("module-switches").append(fieldset);
  }

  function renderCable() {
    get("cable").querySelector("span").textContent = usbOnline
      ? t("模拟断开外麦", "Unplug USB mic") : t("模拟重连外麦", "Reconnect USB mic");
  }
  get("cable").addEventListener("click", () => {
    usbOnline = !usbOnline;
    renderCable();
    mic.update(true);
  });

  function setPostcardText(card, inChinese) {
    card.lang = inChinese ? "zh-CN" : "en";
    card.querySelector(".print-title").textContent = inChinese ? "海岸漫步" : "Coastal Walk";
    card.querySelector(".print-note").textContent = inChinese
      ? "日落前在灯塔集合。" : "Meet at the lighthouse\nbefore sunset.";
  }
  const printControls = document.querySelector(".proof-controls");
  const printOptions = printControls.querySelectorAll("button");
  printControls.hidden = false;
  for (const control of printOptions) {
    control.addEventListener("click", () => {
      setPostcardText(get("feature-postcard"), control.dataset.print === "translation");
      for (const option of printOptions) option.setAttribute("aria-pressed", String(control === option));
    });
  }
  function showTranslation(value) {
    translated = value;
    setPostcardText(document.querySelector(".postcard"), value);
    get("original").setAttribute("aria-pressed", String(!value));
    get("translated").setAttribute("aria-pressed", String(value));
  }
  function showSample(focusControls = true) {
    page = "sample";
    closeMenu();
    showTranslation(false);
    get("ocr").setAttribute("aria-expanded", "false");
    get("ocr-result").hidden = true;
    renderNavigation();
    if (focusControls) get("ocr").focus({ preventScroll: true });
  }
  get("start-capture").addEventListener("click", () => showSample());
  get("sample-back").addEventListener("click", () => {
    page = "overview";
    renderNavigation();
    get("start-capture").focus();
  });
  get("ocr").addEventListener("click", () => {
    const result = get("ocr-result");
    result.hidden = !result.hidden;
    get("ocr").setAttribute("aria-expanded", String(!result.hidden));
    if (!result.hidden) {
      const text = result.querySelector("p").innerText;
      announce("已识别网页样例文字。" + text, "Recognized text in the sample. " + text);
    }
  });
  get("original").addEventListener("click", () => {
    if (translated) { showTranslation(false); announce("已显示样例原文", "Showing the original text."); }
  });
  get("translated").addEventListener("click", () => {
    if (!translated) {
      showTranslation(true);
      announce("海岸漫步。日落前在灯塔集合。", "Showing the Chinese translation of Coastal Walk. Meet at the lighthouse before sunset.");
    }
  });

  function launchScene(id, focusControls = true) {
    nativePanel.hidden = false;
    get(id).hidden = false;
    moduleSwitches.get(id).checked = true;
    selectCategory(sceneGroup[id]);
    if (id === "capture") {
      showSample(focusControls);
    } else if (focusControls) {
      const target = id === "time" ? get("clock-range") : get("mic").querySelectorAll(".device-choice")[usbOnline ? 1 : 0];
      target.focus({ preventScroll: true });
    }
    const box = nativePanel.getBoundingClientRect();
    if (box.top < 0 || box.bottom > window.innerHeight) get("demo").scrollIntoView({ block: "start" });
  }
  for (const choice of choices) {
    choice.addEventListener("click", event => {
      if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button !== 0) return;
      event.preventDefault();
      if (location.hash !== choice.hash) {
        history.pushState(null, "", choice.hash);
        window.dispatchEvent(new Event("vorsmate-route"));
      }
      launchScene(choice.dataset.scene);
    });
  }
  nativePanel.addEventListener("keydown", event => {
    if (event.key !== "Escape" || event.defaultPrevented) return;
    event.preventDefault();
    if (!get("more-menu").hidden) { closeMenu(); get("more").focus(); }
    else if (page === "manager") get("manager-back").click();
    else if (page === "sample") get("sample-back").click();
    else togglePanel();
  });
  function followSceneLink(event) {
    const id = location.hash.slice(1);
    if (Object.hasOwn(sceneGroup, id)) launchScene(id, false);
    else if (!id && event?.oldURL && Object.hasOwn(sceneGroup, new URL(event.oldURL).hash.slice(1))) {
      selectCategory("system");
    }
  }
  window.addEventListener("vorsmate-language", () => {
    for (const [text, words] of panelLabels) text.data = t(...words);
    for (const channel of [input, mic, output]) channel.update();
    renderCable();
    clock.render();
    showTranslation(translated);
    get("announcement").textContent = t(...lastAnnouncement);
  });
  if (matchMedia("(max-width: 740px), (max-height: 640px)").matches) openOnly(null);
  renderCable();
  renderNavigation();
  window.addEventListener("hashchange", followSceneLink);
  window.addEventListener("vorsmate-home-shown", followSceneLink);
  followSceneLink();
})();

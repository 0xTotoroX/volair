(() => {
  const get = id => document.getElementById(id);
  const nativePanel = get("native-panel");
  const clock = createTimeComparison();
  const groups = {
    info: { title: "信息", modules: ["time"], scene: "time" },
    tools: { title: "工具", modules: ["capture"], scene: "capture" },
    system: { title: "系统", modules: ["input", "mic", "output"], scene: "mic" }
  };
  const titles = { time: "时间对照", capture: "截图", input: "输入法", mic: "麦克风", output: "播放设备" };
  const sceneGroup = { mic: "system", time: "info", capture: "tools" };
  const modules = Object.keys(titles);
  const tabs = [...document.querySelectorAll(".categories [role=tab]")];
  const choices = [...document.querySelectorAll("[data-scene]")];
  const moduleSwitches = new Map();
  let category = "system";
  let page = "overview";
  let usbOnline = true;
  let translated = false;

  function button(text, className = "") {
    const result = document.createElement("button");
    result.type = "button";
    result.className = className;
    result.textContent = text;
    return result;
  }

  function announce(message) {
    get("announcement").textContent = message;
  }

  // 设备选择与实际使用项分别保存。外麦掉线只改变可用项，锁定目标保留。
  function deviceChannel(id, names) {
    const root = get(id);
    const detail = document.createElement("div");
    detail.className = "device-detail";
    const modes = document.createElement("div");
    modes.className = "segments";
    modes.setAttribute("role", "group");
    modes.setAttribute("aria-label", titles[id] + "管理模式");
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
      return id !== "mic" || name !== "USB 麦克风" || usbOnline;
    }

    function update(speak = false) {
      if (mode === "locked" && online(locked)) current = locked;
      else if (mode !== "off" || !online(current)) current = names.find(online);
      const awaiting = mode === "locked" && locked !== current;
      const status = { off: "关闭", auto: "自动", locked: awaiting ? "等待接入" : "已锁定" }[mode];
      root.querySelector(".row-name small").textContent = status;
      root.querySelector(".row-value").textContent = current;
      for (const [key, control] of modeButtons) control.setAttribute("aria-pressed", String(key === mode));
      names.forEach((name, i) => {
        const row = deviceButtons[i];
        const selected = mode === "locked" && locked === name;
        row.disabled = !online(name);
        row.setAttribute("aria-pressed", String(selected));
        const states = [selected && "已锁定", !online(name) && "离线"].filter(Boolean);
        row.querySelector("small").textContent = states.join(" · ");
        if (name === current) states.push("当前使用");
        row.setAttribute("aria-label", [name, ...states].join("，"));
        row.querySelector(".icon").style.visibility = name === current ? "visible" : "hidden";
      });
      hint.hidden = mode === "locked";
      hint.textContent = mode === "auto" ? "按列表顺序选择可用项目" : "由系统管理，点击项目将切换并锁定";
      waiting.hidden = !awaiting;
      waiting.textContent = awaiting ? "等待 " + locked + " 接入" : "";
      if (speak) {
        const result = titles[id] + "，" + status + "，当前使用" + current;
        announce(awaiting ? result + "。仍锁定" + locked : result);
      }
    }

    for (const [key, label] of Object.entries({ off: "关闭", auto: "自动", locked: "锁定" })) {
      const control = button(label);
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
      const row = button("", "device-choice");
      row.innerHTML = '<span></span><small></small><svg class="icon" aria-hidden="true"><use href="#i-check"/></svg>';
      row.firstElementChild.textContent = name;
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

  deviceChannel("input", ["简体拼音", "ABC"]);
  const mic = deviceChannel("mic", ["内置麦克风", "USB 麦克风"]);
  deviceChannel("output", ["内置扬声器", "蓝牙耳机"]);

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
    document.querySelector(".categories").hidden = visible.length < 2;
    get("empty").hidden = visible.length > 0;
    for (const id of ["overview", "manager", "sample"]) get(id).hidden = page !== id;
    const activeScene = groups[category].scene;
    for (const choice of choices) {
      const active = choice.dataset.scene === activeScene;
      choice.setAttribute("aria-pressed", String(active));
      get("tip-" + choice.dataset.scene).hidden = !active;
    }
    get("demo").setAttribute("aria-describedby", "tip-" + activeScene);
    get("cable").hidden = nativePanel.hidden || page !== "overview" || category !== "system" || get("mic").hidden;
    get("status-wing").setAttribute("aria-expanded", String(!nativePanel.hidden));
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
  document.querySelector(".categories").addEventListener("keydown", event => {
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
    if (!event.target.closest(".native-head")) closeMenu();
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
    legend.textContent = group.title;
    fieldset.append(legend);
    for (const id of group.modules) {
      const label = document.createElement("label");
      const checkbox = document.createElement("input");
      checkbox.type = "checkbox";
      checkbox.checked = true;
      label.append(titles[id], checkbox);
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

  get("cable").addEventListener("click", () => {
    usbOnline = !usbOnline;
    get("cable").querySelector("span").textContent = usbOnline ? "模拟断开外麦" : "模拟重连外麦";
    mic.update(true);
  });

  function showTranslation(value) {
    translated = value;
    const card = document.querySelector(".postcard");
    card.lang = value ? "zh-CN" : "en";
    card.querySelector("h3").textContent = value ? "海岸漫步" : "Coastal Walk";
    card.querySelector("p").innerHTML = value ? "日落前在灯塔集合。" : "Meet at the lighthouse<br>before sunset.";
    get("original").setAttribute("aria-pressed", String(!value));
    get("translated").setAttribute("aria-pressed", String(value));
  }
  function showSample() {
    page = "sample";
    closeMenu();
    showTranslation(false);
    get("ocr").setAttribute("aria-expanded", "false");
    get("ocr-result").hidden = true;
    renderNavigation();
    get("ocr").focus({ preventScroll: true });
  }
  get("start-capture").addEventListener("click", showSample);
  get("sample-back").addEventListener("click", () => {
    page = "overview";
    renderNavigation();
    get("start-capture").focus();
  });
  get("ocr").addEventListener("click", () => {
    const result = get("ocr-result");
    result.hidden = !result.hidden;
    get("ocr").setAttribute("aria-expanded", String(!result.hidden));
    if (!result.hidden) announce("已识别网页样例文字。" + result.querySelector("p").innerText);
  });
  get("original").addEventListener("click", () => {
    if (translated) { showTranslation(false); announce("已显示样例原文"); }
  });
  get("translated").addEventListener("click", () => {
    if (!translated) { showTranslation(true); announce("海岸漫步。日落前在灯塔集合。"); }
  });

  function launchScene(id) {
    nativePanel.hidden = false;
    get(id).hidden = false;
    moduleSwitches.get(id).checked = true;
    selectCategory(sceneGroup[id]);
    if (id === "capture") showSample();
    else if (id === "time") get("clock-range").focus({ preventScroll: true });
    else get("mic").querySelectorAll(".device-choice")[usbOnline ? 1 : 0].focus({ preventScroll: true });
    const box = nativePanel.getBoundingClientRect();
    if (box.top < 0 || box.bottom > window.innerHeight) get("demo").scrollIntoView({ block: "start" });
  }
  for (const choice of choices) choice.addEventListener("click", () => launchScene(choice.dataset.scene));
  for (const link of document.querySelectorAll("[data-try]")) {
    link.addEventListener("click", event => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      if (location.hash !== link.hash) history.pushState(null, "", link.hash);
      launchScene(link.dataset.try);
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
  function followSceneLink() {
    const id = location.hash.slice(1);
    if (Object.hasOwn(sceneGroup, id)) launchScene(id);
  }
  renderNavigation();
  window.addEventListener("hashchange", followSceneLink);
  followSceneLink();
})();

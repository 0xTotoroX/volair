// 网页样例和原生时间对照一样，以绝对时刻为准，两地各自解释日期。
function createTimeComparison() {
  const pacificZone = "America/Los_Angeles";
  const minute = 60_000;
  const dayLength = 86_400_000;
  const formatters = new Map();
  const pacificName = new Intl.DateTimeFormat("en-US", {
    timeZone: pacificZone, timeZoneName: "short"
  });
  const get = id => document.getElementById(id);
  const localClock = get("clock-local");
  const pacificClock = get("clock-pacific");
  const range = get("clock-range");
  const date = get("clock-date");
  let localZone = Intl.DateTimeFormat().resolvedOptions().timeZone;
  let editingPacific = false;
  let selected = null;
  let timeline;
  let timer;

  function reading(instant, zone) {
    if (!formatters.has(zone)) {
      formatters.set(zone, new Intl.DateTimeFormat("en-GB", {
        timeZone: zone, year: "numeric", month: "2-digit", day: "2-digit",
        hour: "2-digit", minute: "2-digit", hourCycle: "h23", calendar: "gregory"
      }));
    }
    const parts = {};
    for (const part of formatters.get(zone).formatToParts(instant)) parts[part.type] = part.value;
    return {
      iso: [parts.year.padStart(4, "0"), parts.month, parts.day].join("-"),
      time: parts.hour + ":" + parts.minute,
      date: Number(parts.month) + "月" + Number(parts.day) + "日",
      minuteOfDay: Number(parts.hour) * 60 + Number(parts.minute)
    };
  }

  function firstMinuteOfDay(iso, zone) {
    // 搜索在该时区首次进入目标日期的绝对分钟，兼容跳过午夜的日期。
    const epochMinute = Date.parse(iso + "T00:00:00Z") / minute;
    let low = epochMinute - 36 * 60;
    let high = epochMinute + 36 * 60;
    while (low < high) {
      const mid = Math.floor((low + high) / 2);
      if (reading(mid * minute, zone).iso < iso) low = mid + 1;
      else high = mid;
    }
    return low * minute;
  }

  function bounds(iso, zone) {
    if (timeline?.iso === iso && timeline.zone === zone) return timeline;
    const tomorrow = new Date(Date.parse(iso + "T00:00:00Z") + dayLength).toISOString().slice(0, 10);
    timeline = { iso, zone, start: firstMinuteOfDay(iso, zone), end: firstMinuteOfDay(tomorrow, zone) };
    return timeline;
  }

  function setClock(button, value, active) {
    button.setAttribute("aria-pressed", String(active));
    button.querySelector("b").textContent = value.time;
    button.querySelector("small").textContent = value.date;
  }

  function render() {
    const instant = selected ?? Date.now();
    const local = reading(instant, localZone);
    const pacific = reading(instant, pacificZone);
    const abbreviation = pacificName.formatToParts(instant).find(part => part.type === "timeZoneName").value;
    const editor = editingPacific ? pacific : local;
    const zone = editingPacific ? pacificZone : localZone;
    const region = editingPacific ? "洛杉矶" : "当地";
    const day = bounds(editor.iso, zone);
    const calendarDays = (Date.parse(pacific.iso) - Date.parse(local.iso)) / dayLength;
    const dayLabel = ({ "-1": "美西前一天", "0": "同一天", "1": "美西后一天" })[calendarDays] ?? ("美西 " + pacific.iso);
    const difference = local.minuteOfDay - pacific.minuteOfDay - calendarDays * 24 * 60;
    const hours = Math.floor(Math.abs(difference) / 60);
    const minutes = Math.abs(difference) % 60;
    const duration = [hours && hours + " 小时", minutes && minutes + " 分钟"].filter(Boolean).join(" ");
    const offset = difference ? "当地" + (difference > 0 ? "快 " : "慢 ") + duration : "与美西时间相同";

    setClock(localClock, local, !editingPacific);
    setClock(pacificClock, pacific, editingPacific);
    localClock.title = "调整当地时间 · " + localZone;
    pacificClock.querySelector("span").textContent = "美西 · " + abbreviation;
    pacificClock.title = "调整洛杉矶时间";
    get("menu-clock").textContent = reading(Date.now(), localZone).time;
    get("clock-summary").textContent = local.time + " / " + pacific.time;
    get("time-status").textContent = selected === null ? "当地 / 美西" : "当地 / 美西 · 换算";
    get("day-relation").textContent = offset + " · " + dayLabel;
    get("date-label").textContent = region + "日期";
    date.value = editor.iso;
    range.max = String((day.end - day.start) / minute - 1);
    range.value = String(Math.floor((instant - day.start) / minute));
    range.setAttribute("aria-label", "调整" + region + "当天时间");
    range.setAttribute("aria-valuetext", "当地 " + local.time + "，洛杉矶 " + pacific.time + "，" + dayLabel);
    get("range-start").textContent = reading(day.start, zone).time;
    get("range-end").textContent = reading(day.end - minute, zone).time;
  }

  function reset() {
    selected = null;
    editingPacific = false;
    render();
  }

  function followClock() {
    clearTimeout(timer);
    if (document.hidden) return;
    localZone = Intl.DateTimeFormat().resolvedOptions().timeZone;
    render();
    timer = setTimeout(followClock, minute - Date.now() % minute + 20);
  }

  localClock.addEventListener("click", () => { editingPacific = false; render(); });
  pacificClock.addEventListener("click", () => { editingPacific = true; render(); });
  range.addEventListener("input", () => {
    selected = timeline.start + Number(range.value) * minute;
    render();
  });
  date.addEventListener("change", () => {
    if (!date.value || !date.validity.valid) { render(); return; }
    const zone = editingPacific ? pacificZone : localZone;
    const wallMinute = reading(selected ?? Date.now(), zone).minuteOfDay;
    const day = bounds(date.value, zone);
    const fromMidnight = wallMinute - reading(day.start, zone).minuteOfDay;
    const estimate = Math.max(day.start, Math.min(day.end - minute, day.start + fromMidnight * minute));
    const corrected = estimate + (wallMinute - reading(estimate, zone).minuteOfDay) * minute;
    // 日期编辑保留钟面时刻。遇到春季跳过的小时，顺延到可用时刻。
    selected = corrected >= day.start && corrected < day.end && reading(corrected, zone).minuteOfDay === wallMinute
      ? corrected : estimate;
    render();
  });
  function finish() {
    get("time").open = false;
    get("time").querySelector("summary").focus();
  }
  get("clock-done").addEventListener("click", finish);
  get("clock-now").addEventListener("click", () => { reset(); finish(); });
  document.addEventListener("visibilitychange", followClock);
  followClock();
  return { reset };
}

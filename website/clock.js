import { t } from "./locale.js";

// 网页样例和原生时间对照一样，以绝对时刻为准，两地各自解释日期。
export function createTimeComparison() {
  const pacificZone = "America/Los_Angeles";
  const minute = 60_000;
  const dayLength = 86_400_000;
  const formatters = new Map();
  const pacificName = new Intl.DateTimeFormat("en-US", {
    timeZone: pacificZone, timeZoneName: "short"
  });
  // value.iso 已经是对应时区的日历日期，显示月日时不再换时区。
  const englishDate = new Intl.DateTimeFormat("en-US", { month: "short", day: "numeric", timeZone: "UTC" });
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
    button.querySelector("small").textContent = t(value.date, englishDate.format(Date.parse(value.iso)));
  }

  function render() {
    const instant = selected ?? Date.now();
    const local = reading(instant, localZone);
    const pacific = reading(instant, pacificZone);
    const abbreviation = pacificName.formatToParts(instant).find(part => part.type === "timeZoneName").value;
    const editor = editingPacific ? pacific : local;
    const zone = editingPacific ? pacificZone : localZone;
    const region = editingPacific ? t("洛杉矶", "Los Angeles") : t("当地", "Local");
    const day = bounds(editor.iso, zone);
    const calendarDays = (Date.parse(pacific.iso) - Date.parse(local.iso)) / dayLength;
    const dayLabel = ({
      "-1": t("美西前一天", "Previous day in LA"),
      "0": t("同一天", "Same day"),
      "1": t("美西后一天", "Next day in LA")
    })[calendarDays] ?? t("美西 " + pacific.iso, "Pacific date " + pacific.iso);
    const difference = local.minuteOfDay - pacific.minuteOfDay - calendarDays * 24 * 60;
    const hours = Math.floor(Math.abs(difference) / 60);
    const minutes = Math.abs(difference) % 60;
    const duration = [
      hours && t(hours + " 小时", hours + " hr"),
      minutes && t(minutes + " 分钟", minutes + " min")
    ].filter(Boolean).join(" ");
    let offset = t("与美西时间相同", "Same as Pacific time");
    if (difference > 0) offset = t("当地快 " + duration, "Local time is " + duration + " ahead");
    if (difference < 0) offset = t("当地慢 " + duration, "Local time is " + duration + " behind");

    setClock(localClock, local, !editingPacific);
    setClock(pacificClock, pacific, editingPacific);
    localClock.title = t("调整当地时间", "Adjust local time") + " · " + localZone;
    pacificClock.querySelector("span").textContent = t("美西", "Pacific") + " · " + abbreviation;
    pacificClock.title = t("调整洛杉矶时间", "Adjust Los Angeles time");
    get("menu-clock").textContent = reading(Date.now(), localZone).time;
    get("clock-summary").textContent = local.time + " / " + pacific.time;
    get("time-status").textContent = selected === null
      ? t("当地 / 美西", "Local / Pacific") : t("当地 / 美西 · 换算", "Local / Pacific · Converted");
    get("day-relation").textContent = offset + " · " + dayLabel;
    get("date-label").textContent = t(region + "日期", region + " date");
    date.value = editor.iso;
    range.max = String((day.end - day.start) / minute - 1);
    range.value = String(Math.floor((instant - day.start) / minute));
    range.setAttribute("aria-label", t("调整" + region + "当天时间",
      editingPacific ? "Adjust Los Angeles time for this date" : "Adjust local time for this date"));
    range.setAttribute("aria-valuetext", t("当地 " + local.time + "，洛杉矶 " + pacific.time + "，" + dayLabel,
      "Local " + local.time + ", Los Angeles " + pacific.time + ", " + dayLabel));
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
    get("panel-time").open = false;
    get("panel-time").querySelector("summary").focus();
  }
  get("clock-done").addEventListener("click", finish);
  get("clock-now").addEventListener("click", () => { reset(); finish(); });
  document.addEventListener("visibilitychange", followClock);
  followClock();
  return { reset, render };
}

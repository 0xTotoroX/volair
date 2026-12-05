// [INPUT] 原扩展自己的本机收藏、配对或离线缓存。
// [OUTPUT] 手动下载仅含收藏及分组顺序的 Air 迁移文件。
// [POS] 在仍能打开的旧扩展新标签页手动执行。Air 安装包不包含此脚本。
// [PROTOCOL] 变更时检查 air/AGENTS.md。
(async () => {
  async function read(response) {
    if (!response.ok) throw new Error("暂时无法读取当前收藏");
    const value = await response.json();
    if (!Array.isArray(value?.lists)) throw new Error("收藏格式无效");
    return value;
  }

  let collection;
  if (document.documentElement.hasAttribute("data-local-bookmarks")) {
    collection = await read(await fetch("./bookmarks.json", { cache: "no-store" }));
  } else {
    const keys = ["totoro_hub_token", "totoro_hub_url"];
    const paired = await chrome.storage?.local?.get(keys);
    const [token, address] = keys.map(key => paired?.[key] ?? localStorage.getItem(key));
    if (token) {
      const base = new URL(address || "http://127.0.0.1:41937");
      if (base.protocol !== "http:" || !["127.0.0.1", "localhost", "[::1]"].includes(base.hostname)
        || base.username || base.password) throw new Error("配对地址不是本机 Hub");
      try {
        collection = await read(await fetch(new URL("/api/bookmarks", base), {
          headers: { Authorization: "Bearer " + token }, credentials: "omit", redirect: "error",
          signal: AbortSignal.timeout(12000),
        }));
      } catch (error) {
        if (!confirm(`${error.message}。是否导出浏览器中上次保存的收藏？`)) return;
      }
    }
    if (!collection) collection = JSON.parse(localStorage.getItem("chibi.site-directory.v1") ?? "null");
    if (!Array.isArray(collection?.lists)) throw new Error("没有可迁移的收藏。请保留旧扩展后重新检查数据来源");
  }

  const groupOrder = JSON.parse(localStorage.getItem("chibi.group-order.v1") ?? "[]");
  const payload = new Blob([JSON.stringify({ lists: collection.lists, groupOrder }, null, 2)], { type: "application/json" });
  const url = URL.createObjectURL(payload);
  const link = document.createElement("a");
  link.href = url;
  link.download = "Air-bookmarks.json";
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 30000);
})().catch(error => alert(error.message));

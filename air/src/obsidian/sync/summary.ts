// [INPUT] 临时索引相对已核对 HEAD 的 --name-status -z 差异。
// [OUTPUT] 按笔记、其他文件和 Obsidian 配置汇总的中文标题。
// [POS] 只用于提交说明，不读取正文，不参与暂存和删除保护。
// [PROTOCOL] 不在标题中写入文件名、目录名、时间、账号或插件来源。
export function changeSummary(raw: string): string {
  const fields = raw.split("\0");
  const totals = new Map<string, number>();
  let plugin = false, preferences = false, settings = false;
  const add = (key: string) => totals.set(key, (totals.get(key) ?? 0) + 1);
  for (let i = 0; i < fields.length && fields[i];) {
    const status = fields[i++];
    const first = fields[i++];
    const move = status.startsWith("R");
    const path = move ? fields[i++] : first;
    if (!path || !first) return "更新笔记库";
    if (path.startsWith(".obsidian/") && first.startsWith(".obsidian/")) {
      if (!path.startsWith(".obsidian/plugins/")) settings = true;
      else if (path.endsWith("/data.json")) preferences = true;
      else plugin = true;
      continue;
    }
    const action = move ? "移动" : status === "A" ? "新增" : status === "D" ? "删除" : "更新";
    add(action + (/\.md$/i.test(path) ? "篇笔记" : "个文件"));
  }
  const parts: string[] = [];
  for (const action of ["新增", "移动", "更新", "删除"]) {
    for (const unit of ["篇笔记", "个文件"]) {
      const n = totals.get(action + unit);
      if (n) parts.push(action + " " + n + " " + unit);
    }
  }
  if (plugin || preferences || settings) {
    const types = [plugin ? "插件" : "", preferences ? "插件配置" : "", settings ? "设置" : ""].filter(Boolean);
    parts.push("更新 Obsidian " + types.join("、"));
  }
  return parts.join("，") || "更新笔记库";
}

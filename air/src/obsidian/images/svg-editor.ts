// [INPUT] 当前文章的已发布 SVG、可信图床、弹窗生命周期。
// [OUTPUT] 在内存编辑源码、校验预览，确认后仅更新当前文章中的同图引用。
// [POS] 只从 Air 的图片命令进入；下载、发布和正文改写由 workflow 处理。
// [PROTOCOL] 不将 SVG 插入宿主 DOM，关闭时释放临时图片，迟到的响应不得恢复旧稿。
import type { Modal } from "obsidian";
import type { Library } from "../library";
import { ImageError, type Client } from "./client";
import { openSVG, type Plan, type Item } from "./workflow";

export function editSVG(ctx:Library, dialog:Modal, plan:Plan, host:Client, signal:AbortSignal,
  message:(error:unknown)=>string) {
  const el = dialog.contentEl;
  const active = () => !signal.aborted;
  const scope = { get active() { return active(); } };
  const unique = new Map<string,Item>();
  for (const item of plan.items) if (!unique.has(item.ref.source)) unique.set(item.ref.source,item);
  el.empty();
  el.createEl("p",{text:plan.path});
  if (!unique.size) {
    el.createEl("p",{text:"当前笔记没有已发布到此图床的 SVG。本地图片请先用「上传或转存图片」。"});
    return;
  }
  const picker = el.createDiv({cls:"air-images-list"});
  const status = el.createDiv({attr:{role:"status"}});
  async function load(item:Item) {
    picker.hidden = true;
    status.setText("正在读取 SVG…");
    try {
      const draft = await openSVG(ctx,plan,item,host);
      if (!active()) return;
      picker.remove();
      status.setText("发布到 " + plan.target!.domain + "，仅替换本篇 " + draft.count + " 处引用。旧链接保留。");
      const image = el.createEl("img",{cls:"air-svg-preview",attr:{alt:"SVG 预览"}});
      const input = el.createEl("textarea",{cls:"air-svg-source",attr:{"aria-label":"SVG 源码",spellcheck:"false",wrap:"soft"}});
      input.value = draft.text;
      const initial = input.value;
      const feedback = el.createDiv({attr:{role:"status"}});
      const actions = el.createDiv({cls:"air-svg-actions"});
      const cancel = actions.createEl("button",{text:"取消"});
      const check = actions.createEl("button",{text:"校验并预览"});
      const submit = actions.createEl("button",{cls:"mod-cta",text:"发布新版并替换"});
      let url = "", verified = initial;
      const release = () => { if (url) URL.revokeObjectURL(url); url = ""; };
      signal.addEventListener("abort",release,{once:true});
      const show = (text:string) => {
        release();
        url = URL.createObjectURL(new Blob([text],{type:"image/svg+xml"}));
        image.src = url;
        image.style.visibility = "visible";
      };
      // 旧图由原生 fetch 校验，新稿通过同一个静态 SVG 校验器后才交给 img。
      show(draft.text);
      const update = () => {
        check.disabled = !input.value || input.value === verified;
        submit.disabled = input.value === initial || input.value !== verified;
      };
      update();
      cancel.onclick = () => dialog.close();
      input.oninput = () => {
        update();
        const stale = input.value !== verified;
        image.style.visibility = stale ? "hidden" : "visible";
        feedback.setText(stale ? "请先校验修改后的源码。" : verified === initial ? "" : "将原样公开这份 SVG 源码。");
      };
      check.onclick = async () => {
        const text = input.value;
        check.disabled = true;
        feedback.setText("正在校验…");
        try {
          await host.validateSVG(Buffer.from(text,"utf8"));
          if (!active() || input.value !== text) return;
          verified = text;
          show(text);
          feedback.setText("将原样公开这份 SVG 源码。");
        } catch (error) {
          if (active() && input.value === text) feedback.setText(message(error));
        } finally { if (active()) update(); }
      };
      submit.onclick = async () => {
        if (submit.disabled || input.value !== verified || verified === initial) return;
        submit.disabled = check.disabled = input.readOnly = true;
        feedback.setText("正在发布并核对新链接…");
        try {
          const result = await draft.publish(scope,verified);
          if (!active()) return;
          if (result.stopped || !result.written) throw new ImageError(result.stopped || "未改写笔记。");
          release();
          el.empty();
          el.createEl("p",{text:"已更新当前笔记的 " + result.written + " 处引用，其他笔记保持原样。"});
          el.createEl("button",{text:"完成",cls:"mod-cta"}).onclick = () => dialog.close();
        } catch (error) {
          if (active()) {
            feedback.setText(message(error));
            input.readOnly = false;
            update();
          }
        }
      };
    } catch (error) {
      if (active()) { status.setText(message(error)); picker.hidden = false; }
    }
  }
  for (const item of unique.values()) {
    const label = item.ref.before.slice(2,item.ref.before.lastIndexOf("]("));
    const row = picker.createEl("button",{cls:"air-svg-choice",
      text:"第 " + item.ref.row + " 行 · " + (label || item.ref.source.split("/").pop())});
    row.onclick = () => void load(item);
  }
  if (unique.size === 1) void load(plan.items[0]);
}

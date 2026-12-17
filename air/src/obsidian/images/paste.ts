// [INPUT] Obsidian 图片粘贴、编辑器事务与本机 Volair 服务回执。
// [OUTPUT] 仅在内存显示缩略图，成功才插入远端网址。跨重载以本机任务号显式恢复。
// [POS] Air 的编辑器边界，不访问原生索引、图库、图床凭据或原图目录。
// [PROTOCOL] 不向文件写占位符。目标、隐私、编辑器或锚点失效时保留待确认任务。
import { MarkdownView, Modal, Notice, Setting, type Editor, type FileSystemAdapter, type TFile } from "obsidian";
import { StateEffect, StateField } from "@codemirror/state";
import { Decoration, EditorView, WidgetType } from "@codemirror/view";
import { randomUUID } from "node:crypto";
import { writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import type { FeatureScope } from "../features";
import type { Library } from "../library";
import {connect,digest,ImageError,localKey,maxBytes,objectKey,request,type Trust} from "./client";
import {pictures,touches,mode,tickets,ticketsKey,type Ticket} from "./paste-rules";

export const pasteKey="air-library:direct-paste";
type Action=[string,()=>void];
type Mark={token:string;pos:number;preview?:string;label:string;buttons:Action[]};
const noteID=(path:string)=>digest(Buffer.from(path));
const message=(e:unknown)=>e instanceof ImageError?e.message:"暂未完成";
const cmOf=(editor:Editor)=>(editor as Editor&{cm?:EditorView}).cm;

export function installPaste(ctx:Library,scope:FeatureScope) {
  const {app}=ctx;
  const root=(app.vault.adapter as FileSystemAdapter).getBasePath();
  const trust=()=>app.loadLocalStorage(localKey) as Trust;
  const pending=()=>tickets(app.loadLocalStorage(ticketsKey));
  const remember=(v:Ticket)=>app.saveLocalStorage(ticketsKey,[...pending().filter(t=>t.token!==v.token),v]);
  const forget=(token:string)=>app.saveLocalStorage(ticketsKey,pending().filter(t=>t.token!==token));
  const change=StateEffect.define<{token:string;mark?:Mark}>();
  const live=new Map<string,()=>void>();
  class Thumbnail extends WidgetType {
    constructor(readonly mark:Mark){super();}
    toDOM(view:EditorView) {
      const doc=view.dom.ownerDocument;
      const el=doc.createElement("span");
      el.className="air-image-progress";
      if(this.mark.preview){
        const img=doc.createElement("img");img.src=this.mark.preview;img.alt="粘贴图片";el.append(img);
      }
      const label=doc.createElement("span");label.textContent=this.mark.label;el.append(label);
      for(const [name,action] of this.mark.buttons){
        const button=doc.createElement("button");button.type="button";button.textContent=name;
        button.onmousedown=e=>e.preventDefault();
        button.onclick=e=>{e.preventDefault();e.stopPropagation();action();};el.append(button);
      }
      return el;
    }
  }
  const marks=StateField.define<Mark[]>({
    create:()=>[],
    update(value,tr){
      if(tr.docChanged && value.length) {
        value=value.flatMap(mark=>{
          let lost=false;
          tr.changes.iterChangedRanges((a,b)=>{if(touches(mark.pos,a,b))lost=true;});
          if(lost){queueMicrotask(()=>live.get(mark.token)?.());return [];}
          return [{...mark,pos:tr.changes.mapPos(mark.pos,-1)}];
        });
      }
      for(const e of tr.effects)if(e.is(change)){
        value=value.filter(m=>m.token!==e.value.token);
        if(e.value.mark)value.push(e.value.mark);
      }
      return value;
    },
    provide:f=>EditorView.decorations.from(f,list=>Decoration.set(list.map(m=>
      Decoration.widget({widget:new Thumbnail(m),side:-1}).range(m.pos)),true))
  });
  scope.registerEditorExtension(marks);
  let dialog:Modal|undefined;
  scope.register(()=>{dialog?.close();for(const release of [...live.values()])release();});
  function start(view:MarkdownView,file:TFile,cm:EditorView,blob?:File,recovery?:Ticket,trusted=false) {
    const path=file.path,token=recovery?.token??randomUUID();
    if(live.has(token)){new Notice("请在原位置处理这张图片。");return;}
    const controller=new AbortController(),signal=controller.signal;
    const preview=blob && blob.size<=maxBytes && /^image\/(png|jpeg|gif|webp)$/.test(blob.type)?URL.createObjectURL(blob):undefined;
    let job=recovery,busy=false,closed=false;
    const current=()=>!closed && scope.active && view.file===file && file.path===path &&
      app.vault.getAbstractFileByPath(path)===file && view.getMode()==="source" && cmOf(view.editor)===cm &&
      !cm.state.readOnly && !!cm.state.field(marks,false);
    const anchor=()=>current()?cm.state.field(marks).find(m=>m.token===token):undefined;
    const allowed=()=>!!anchor() && ctx.privacy(path)==="normal" && app.loadLocalStorage(pasteKey)===true;
    const show=(label:string,buttons:Action[]=[])=>{
      const mark=anchor();
      if(mark)cm.dispatch({effects:change.of({token,mark:{...mark,label,buttons}})});
    };
    function close(){
      if(closed)return;
      const was=anchor();
      closed=true;controller.abort();live.delete(token);
      if(preview)URL.revokeObjectURL(preview);
      if(was)cm.dispatch({effects:change.of({token})});
    }
    function cancel(){
      close();
      if(job){
        const {id,target}=job;
        forget(token);
        if(!pending().some(t=>t.id===id)){
          void request(trust(),root,new AbortController().signal,"cancel",{id,target})
            .catch(()=>new Notice("已取消插入。已发出的请求可能完成，可在 Volair 核对。"));
        }
      }
    }
    const warning=()=>{close();new Notice(job?"位置已变化。请在原笔记用「恢复图片粘贴」选择插入位置。":"粘贴位置已变化，请重新粘贴。");};
    const save=async()=>{
      try{
        const saved=blob?{data:Buffer.from(await blob.arrayBuffer()),ext:blob.type==="image/jpeg"?"jpg":blob.type==="image/svg+xml"?"svg":blob.type.split("/")[1]}:
          await request(trust(),root,signal,"original",{target:job?.target,id:job?.id});
        if(!/^(png|jpg|gif|webp|svg|heic|tiff)$/.test(saved.ext))throw Error();
        const data=Buffer.isBuffer(saved.data)?saved.data:Buffer.from(saved.data,"base64");
        if(saved.ext==="svg")await request(trust(),root,signal,"validate-svg",{data:data.toString("base64")});
        await writeFile(join(homedir(),"Downloads","Volair-"+token+"."+saved.ext),data,{flag:"wx",mode:0o600});
        new Notice("图片已另存到下载文件夹。");cancel();
      }catch{new Notice("无法另存，请检查下载文件夹或 Volair 原件。");}
    };
    const manual:Action[]=[["另存",()=>void save()],["取消",cancel]];
    async function insert(url:string) {
      await ctx.guard.run("images",scope,async()=>{
        if(!allowed())return warning();
        const paths=new Set([path]);
        for(let i=0;i<15 && allowed() && !await ctx.editorsClean(paths);i++)await new Promise(r=>setTimeout(r,100));
        if(!allowed() || !await ctx.editorsClean(paths))return warning();
        const mark=anchor();
        if(!allowed()||!mark)return warning();
        const pos=mark.pos;
        if(cm.state.doc.toString().slice(pos,pos+url.length+5)==="![]("+url+")"){forget(token);close();return;}
        cm.dispatch({changes:{from:pos,insert:"![]("+url+")"},effects:change.of({token}),userEvent:"input.paste"});
        await view.save();
        if(view.file!==file || !(await app.vault.read(file)).includes(url)) throw Error("save");
        forget(token);close();
      });
    }
    async function run(explicit=false){
      if(busy||closed)return;
      if(ctx.privacy(path)!=="normal"){show("此处禁止公开",manual);return;}
      busy=true;
      try{
        const client=await connect(trust(),root,signal);
        const target=await client.status();
        if(!allowed())return warning();
        if(job && job.target!==target.target)throw new ImageError("图床已更换，请核对原目标。");
        if(job){
          const receipt=await request(trust(),root,signal,"inspect",{target:job.target,id:job.id});
          if(receipt.url && !receipt.failure){
            objectKey(receipt.url,target.domain);
            await insert(receipt.url);return;
          }
        }
        const choice=mode(ctx.privacy(path),trusted,target.paste);
        if(choice==="local"){show("仅本地",manual);return;}
        if(target.paused)throw new ImageError("图床已暂停");
        if(!explicit && (job || choice!=="auto")){
          show("公开到 "+target.domain+"？",[["上传",()=>void run(true)],...manual]);return;
        }
        if(!job){
          if(!blob || !blob.size || blob.size>maxBytes)throw new ImageError("图片超过限制或为空");
          show("保护原图…",[["取消",cancel]]);
          const bytes=Buffer.from(await blob.arrayBuffer());
          const {id}=await request(trust(),root,signal,"stage",{target:target.target,data:bytes.toString("base64")},allowed);
          if(!/^[a-f0-9]{64}$/.test(id))throw Error();
          job={token,note:noteID(path),id,target:target.target};
          remember(job);
        }
        if(!allowed())return warning();
        show("正在上传…",[["停止",cancel]]);
        const {url}=await request(trust(),root,signal,"publish",{target:target.target,id:job.id,automatic:!explicit},allowed);
        objectKey(url,target.domain);
        await insert(url);
      }catch(e){
        if(!closed){
          if(!anchor())return warning();
          show(message(e),[["重试",()=>void run(true)],...manual]);
        }
      }finally{busy=false;}
    }
    if(!current() || cm.state.selection.ranges.length!==1 || !cm.state.selection.main.empty){
      close();new Notice("请把光标放在一个空的插入位置再粘贴。");return;
    }
    const mark:Mark={token,pos:cm.state.selection.main.head,preview,label:"正在准备…",buttons:[]};
    cm.dispatch({effects:change.of({token,mark})});
    live.set(token,close);
    void run();
  }

  scope.registerEvent(app.workspace.on("editor-paste",(event,editor,info)=>{
    if(!scope.active||event.defaultPrevented||!event.cancelable||app.loadLocalStorage(pasteKey)!==true)return;
    const files=pictures(event.clipboardData);
    if(!files.length)return;
    const view=app.workspace.getActiveViewOfType(MarkdownView),file=info.file,cm=cmOf(editor);
    if(!view||view.editor!==editor||!file||view.file!==file||file.extension!=="md"||!cm)return;
    event.preventDefault();
    if(files.length!==1){new Notice("请逐张粘贴图片。");return;}
    start(view,file,cm,files[0],undefined,event.isTrusted);
  }));
  scope.action("image-resume","恢复图片粘贴",()=>{
    const view=app.workspace.getActiveViewOfType(MarkdownView),file=view?.file;
    if(!view||!file||ctx.privacy(file.path)!=="normal"){new Notice("请先打开原来的普通笔记。");return;}
    const cm=cmOf(view.editor);
    const rows=pending().filter(t=>t.note===noteID(file.path));
    if(!cm||!rows.length){new Notice("当前笔记没有待恢复的粘贴。");return;}
    dialog?.close();
    dialog=new Modal(app);dialog.setTitle("恢复图片粘贴");
    for(const row of rows){
      new Setting(dialog.contentEl).setName("图片 "+row.id.slice(0,8))
        .addButton(b=>b.setButtonText("在光标处恢复").onClick(()=>{dialog?.close();live.get(row.token)?.();start(view,file,cm,undefined,row);}))
        .addButton(b=>b.setButtonText("放弃插入").onClick(()=>{forget(row.token);live.get(row.token)?.();dialog?.close();}));
    }
    dialog.open();
  });
}

// [INPUT] 多笔记、多冲突及不同换行方式的合成片段。
// [OUTPUT] 选择、撤销、手写和最终文本保持一致。
// [POS] 冲突预览数据层，无文件系统依赖。
// [PROTOCOL] 任何未选、未采用的草稿都应阻止继续。
import { expect, test } from "bun:test";
import { MergeDraft } from "./src/obsidian/sync/choices";
import { resolveText, type ConflictSnapshot } from "./src/obsidian/sync/conflicts";

function example():ConflictSnapshot {
  const block={id:"0",before:"开始\n",local:"本机\n",remote:"远端\n",base:"共同\n",original:"未选择\n"};
  return {id:"one",files:[
    {path:"清单.md",blocks:[block,{...block,id:"1",before:"中间\n",base:undefined}],tail:"结束\n",original:"原文"},
    {path:"计划.md",blocks:[{...block,id:"2",before:"",local:"one",remote:"two"}],tail:"",original:"原文"}
  ]};
}
test("按每个文件追踪剩余项，撤销与重新打开都不能默认采用",()=>{
  const d=new MergeDraft(example());
  expect(d.pending).toBe(3);
  d.choose("base");d.nextPending();
  expect(d.block.id).toBe("1");
  d.choose("base"); expect(d.pending).toBe(2);
  d.choose("both");expect(d.remaining(0)).toBe(0);
  expect(d.preview).toBe("开始\n共同\n中间\n本机\n远端\n结束\n");
  d.nextPending();expect(d.block.id).toBe("2");
  d.choose("both");expect(d.result).toBe("one\ntwo");
  expect(d.preview).toBe(resolveText(d.snapshot,d.decisions)[1]);
  d.reset(); expect(d.pending).toBe(1);
  d.choose("remote");expect(d.pending).toBe(0);
  expect(new MergeDraft(d.snapshot).pending).toBe(3);
});
test("编辑后需重新采用，保留 CRLF、空段和尾部换行选择",()=>{
  const data=example();
  data.files[0].blocks[0].original="test\r\n";
  const d=new MergeDraft(data);
  d.choose("local");d.edit("第一\n第二");
  expect(d.pending).toBe(3);expect(d.result).toBeUndefined();
  d.manual("第一\n第二");expect(d.result).toBe("第一\r\n第二\r\n");
  d.nextPending();d.manual("");expect(d.result).toBe("");
  d.nextPending();d.manual("末行");expect(d.preview).toBe("末行");
  expect(resolveText(data,d.decisions)).toEqual(["开始\n第一\r\n第二\r\n中间\n结束\n","末行"]);
});

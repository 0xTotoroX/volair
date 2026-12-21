// [INPUT] 合成的标签页、权限、会话任务和计时边界。
// [OUTPUT] 分类、重复、设置回退及休眠安全性回归。
// [POS] 纯规则与模拟浏览器接口。真实页面检查见 tests/browser/tabs.chromium.mjs。
// [PROTOCOL] 禁止在日常浏览器中执行测试。
import { expect, test } from "bun:test";
import { browserManifest } from "./browser-package.mjs";
import { candidates } from "./src/browser/tabs/site-groups";
import { healthKey, savedGroups, verifierEnabled } from "./src/browser/tabs/saved-groups";
import { duplicateSets, samePage, sections, type Page } from "./src/browser/tabs/model";
import { eligible, limit, sleepIdle } from "./src/browser/tabs/idle";
import { access, clearTasks, preferences, setPreference, tabKey, taskPrefix } from "./src/browser/tabs/preferences";

const page = (id:number,patch:Partial<Page>={}):Page=>({
  id,index:id-1,windowId:1,groupId:-1,url:"https://guide.test/"+id,title:"海岸 "+id,
  lastAccessed:2_000_000,discarded:false,pinned:false,...patch,
});
const tab = (id:number,patch:Partial<chrome.tabs.Tab>={})=>({
  ...page(id),active:false,incognito:false,audible:false,autoDiscardable:true,status:"complete",...patch,
} as chrome.tabs.Tab);

test("标签页管理使用可选权限，不增加浏览历史、书签或管理其他扩展的权限",()=>{
  expect(browserManifest.optional_permissions).toEqual(access.permissions);
  expect(browserManifest.permissions).toEqual(["favicon","activeTab","scripting","storage"]);
  expect(browserManifest.optional_permissions).toEqual(["tabs","tabGroups","alarms"]);
});

test("仅同域、同时、同一来源或相同网址都不足以归成一个任务",()=>{
  const a=page(1,{title:"Air Reading Plan"});
  for (const b of [
    page(2,{title:"Air Reading Tools"}),
    page(2,{title:"Summer Season",openerTabId:1}),
    page(2,{title:"Air Winter",url:"https://other.test"}),
    page(2,{title:a.title,url:a.url,openerTabId:1}),
    page(2,{title:a.title,url:"https://other.test",lastAccessed:a.lastAccessed-600_000}),
    page(2,{title:a.title,url:"https://other.test",lastAccessed:0}),
  ]) expect(sections([a,b]).map(g=>g.title)).toEqual([""]);
});

test("来源加标题或近期跨站的两个关键词产生临时任务，单个弱关联不连带整组",()=>{
  const base=page(1,{title:"Air Reading Plan"});
  const related=page(2,{title:"Air Orbit",openerTabId:1});
  const other=page(3,{title:"Air Reading Manual",url:"https://example.test/"});
  const weak=page(4,{title:"Orbit Test",openerTabId:2});
  const input=[base,related,other,weak];
  const copy=structuredClone(input);
  expect(sections(input).map(g=>[g.title,g.pages.map(p=>p.id)])).toEqual([["Air",[1,2,3]],["其他标签",[4]]]);
  expect(input).toEqual(copy);
  const zh=sections([page(1,{title:"海岸 漫行"}),page(2,{title:"海岸 灯塔",openerTabId:1})]);
  expect(zh[0].title).toBe("海岸");
});

test("保留明确归属和窗口边界，同名原生分组也不互相改写",()=>{
  const list=[
    page(1,{groupId:90,native:"海岸",task:"旧任务"}),page(2,{groupId:91,native:"海岸"}),
    page(3,{task:"海岸"}),page(4,{task:"海岸"}),page(5,{task:"海岸",windowId:2}),
    page(6,{pinned:true}),page(7,{openerTabId:6}),
  ];
  expect(sections(list).map(g=>g.pages.map(p=>p.id))).toEqual([[1],[2],[3,4],[6,7],[5]]);
});

test("重复项仅比较同窗口同归属的完整网址，不合并参数、锚点或不同主题入口",()=>{
  const url="https://news.test/post?a=1#p";
  const list=[page(1,{url}),page(2,{url}),page(3,{url,windowId:3}),page(4,{url,groupId:0}),
    page(5,{url,task:"历史"}),page(6,{url,task:"阅读"}),page(7,{url,task:"历史"}),
    page(8,{url:url+"2"}),page(9,{url:url.replace("=1","=2")})];
  expect(duplicateSets(list).map(g=>g.map(p=>p.id))).toEqual([[1,2],[5,7]]);
});

test("跳转或归类前核对页面身份，拒绝转移、导航、隐私窗口和过时结果",()=>{
  expect(samePage(page(1),tab(1))).toBeTrue();
  for(const patch of [{id:2},{pendingUrl:"https://new.test/"},{windowId:2},{url:"https://new.test/"},{groupId:0},{incognito:true}])
    expect(samePage(page(1),tab(1,patch))).toBeFalse();
});

test("30 分钟是下限，无法确认状态时跳过",()=>{
  const now=tab(1).lastAccessed+30*60_000;
  expect(limit).toBe(1_800_000);
  expect(eligible(tab(1),now)).toBeTrue();
  expect(eligible(tab(1),now-1)).toBeFalse();
  for(const patch of [{id:undefined},{lastAccessed:0},{lastAccessed:NaN},{status:"loading" as const},
    {active:true},{pendingUrl:"https://new.test/"},{groupId:0},{pinned:true},{audible:true},{audible:undefined},
    {incognito:true},{discarded:true},{autoDiscardable:false},{url:"chrome://newtab/"},{url:"file:///foo"}])
    expect(eligible(tab(1,patch),now)).toBeFalse();
});

async function simulate(run:(state:ReturnType<typeof fake>)=>Promise<void>) {
  const original=Object.getOwnPropertyDescriptor(globalThis,"chrome");
  const locks=Object.getOwnPropertyDescriptor(navigator,"locks");
  const state=fake();
  try {
    Object.defineProperty(globalThis,"chrome",{configurable:true,value:state.api});
    Object.defineProperty(navigator,"locks",{configurable:true,value:{request:(_key:string,fn:()=>unknown)=>fn()}});
    await run(state);
  } finally {
    if (original) Object.defineProperty(globalThis,"chrome",original);
    else Reflect.deleteProperty(globalThis,"chrome");
    if (locks) Object.defineProperty(navigator,"locks",locks);
    else Reflect.deleteProperty(navigator,"locks");
  }
}
function fake() {
  const area=(data:Record<string,unknown>)=>({
    data, getKeys:async()=>Object.keys(data),
    get:async(keys:string|string[])=>Object.fromEntries([keys].flat().map(k=>[k,data[k]])),
    set:async(values:Record<string,unknown>)=>Object.assign(data,values),
    remove:async(keys:string|string[])=>[keys].flat().forEach(k=>delete data[k]),
  });
  const local=area({}), session=area({unrelated:"keep"});
  const inspected:number[]=[], discarded:number[]=[];
  const gates={access:true,sites:true,sync:true,allowPage:(id:number)=>id>0,read:(id:number)=>tab(id)};
  const tabs=Array.from({length:10},(_,i)=>tab(i+1));
  const api={
    storage:{local,session},runtime:{sendMessage:async()=>gates.sync},
    permissions:{
      request:async()=>gates.access,
      contains:async(p:{origins?:string[]})=>p.origins?gates.sites:gates.access,
      getAll:async()=>({origins:gates.sites?["https://guide.test/*"]:[]}),
    },
    tabs:{query:async()=>tabs,get:async(id:number)=>gates.read(id),discard:async(id:number)=>discarded.push(id)},
    scripting:{executeScript:async({target}:{target:{tabId:number}})=>{
      inspected.push(target.tabId);
      return [{frameId:0,result:gates.allowPage(target.tabId)}];
    }},
  };
  return {api,gates,tabs,local:local.data,session:session.data,inspected,discarded};
}

test("通用构建不申请原生通信，未知或自相矛盾的回应不会被当作组已删除",()=>simulate(async ({api,local})=>{
  for (const reply of [undefined,{v:2,matches:[false]},{v:1,matches:[]},{v:1,matches:[0]},
      {v:1,matches:[false],unavailable:true}]) {
    Object.assign(api.runtime,{getManifest:()=>browserManifest,sendNativeMessage:async()=>reply});
    expect(verifierEnabled()).toBeFalse();
    expect(await savedGroups([["a".repeat(64)]],[false])).toBeNull();
    expect(local[healthKey]).toBe("unavailable");
  }
}));

test("批次超过单次核对上限时保持顺序和配置身份，不持久化查询内容",()=>simulate(async ({api,local})=>{
  const calls:number[]=[];
  const profiles=new Set<string>();
  const keys=Array.from({length:129},(_,i)=>[i.toString(16).padStart(64,"0")]);
  Object.assign(api.runtime,{sendNativeMessage:async(_host:string,{checks,profile}:{checks:string[][];profile:string})=>{
    calls.push(checks.length);
    profiles.add(profile);
    return {v:1,matches:checks.map(([digest])=>digest===keys[128][0])};
  }});
  const result=await savedGroups(keys,keys.map(()=>false));
  expect(calls).toEqual([128,1]);
  expect(profiles.size).toBe(1);
  expect(result).toEqual(keys.map((_,i)=>i===128));
  expect(local[healthKey]).toBe("ready");
  expect(JSON.stringify(local)).not.toContain(keys[128][0]);
}));

test("组在两次核对之间才落盘或消失时，两次任一存在都阻止重建",()=>simulate(async ({api})=>{
  const replies=[[false,true,false],[true,false,false]];
  Object.assign(api.runtime,{sendNativeMessage:async()=>({v:1,matches:replies.shift()})});
  const result=await savedGroups(["a","b","c"].map(c=>[c.repeat(64)]),[true,true,true]);
  expect(replies).toHaveLength(0);
  expect(result).toEqual([true,true,false]);
}));

test("默认关闭，拒绝权限、没有网站和后台同步失败时保持原状态",()=>simulate(async ({gates,local})=>{
  expect(await preferences()).toEqual({enabled:false,group:false,idle:false});
  gates.access=false;
  await expect(setPreference("enabled",true)).rejects.toThrow("未获得");
  expect(local[tabKey]).toBeUndefined();
  gates.access=true;
  await setPreference("enabled",true);
  gates.sites=false;
  await expect(setPreference("idle",true)).rejects.toThrow("网站权限");
  gates.sites=true;
  gates.sync=false;
  await expect(setPreference("idle",true)).rejects.toThrow("未能生效");
  expect(local[tabKey]).toEqual({enabled:true,group:false,idle:false});
  gates.sync=true;
  await setPreference("idle",true);
  gates.access=false;
  expect(await preferences()).toEqual({enabled:false,group:false,idle:false});
}));

test("轮流检查，每批最多八页，跳过任务且不保存网址，停用清理只限本模块",()=>simulate(async state=>{
  state.local[tabKey]={enabled:true,idle:true};
  state.session[taskPrefix+1]="海岸";
  state.gates.allowPage=id=>id===10;
  await sleepIdle();
  expect(state.inspected).toEqual([2,3,4,5,6,7,8,9]);
  expect(state.discarded).toEqual([]);
  await sleepIdle();
  expect(state.discarded).toEqual([10]);
  expect(JSON.stringify(state.session)).not.toContain("https:");
  await clearTasks();
  expect(state.session).toEqual({unrelated:"keep"});
  await setPreference("enabled",false);
  expect(state.local[tabKey]).toEqual({enabled:false,group:false,idle:false});
}));

test("页面检查后切换、跳转、加入任务、关闭或撤权，均不丢弃原页",()=>simulate(async state=>{
  state.local[tabKey]={enabled:true,idle:true};
  state.tabs.splice(6);
  state.gates.allowPage=id=>{
    if (id===4) state.session[taskPrefix+id]="草稿";
    if (id===6) state.gates.access=false;
    return true;
  };
  state.gates.read=id=>{
    if(id===5)throw Error("已关闭");
    return tab(id,id===1?{active:true}:id===2?{url:"https://new.test/"}:id===3?{lastAccessed:10}:{});
  };
  await sleepIdle();
  expect(state.inspected).toHaveLength(6);
  expect(state.discarded).toEqual([]);
}));

test("同站分组与休眠独立，升级和关闭总开关时不自动开启分组",()=>simulate(async state=>{
  state.local[tabKey]={enabled:true,idle:true};
  expect((await preferences()).group).toBeFalse();
  await setPreference("group",true);
  expect(await preferences()).toEqual({enabled:true,group:true,idle:true});
  await setPreference("idle",false);
  expect(await preferences()).toEqual({enabled:true,group:true,idle:false});
  await setPreference("enabled",false);
  await setPreference("enabled",true);
  expect(await preferences()).toEqual({enabled:true,group:false,idle:false});
}));

test("三个同站页才建原生组，去掉 www，按多数文章尾缀识别中文站名",()=>{
  const items=[tab(1,{title:"示例新闻"}),tab(2,{title:"科技 - 示例新闻"}),
    tab(3,{title:"电影 - 示例新闻",url:"https://www.guide.test/3"})];
  const plans=(list:chrome.tabs.Tab[],excluded=new Set<number>())=>candidates(list,[],excluded);
  expect(plans(items)[0].title).toBe("示例新闻");
  expect(plans(items.slice(0,2))).toHaveLength(0);
  expect(plans(items,new Set([3]))).toHaveLength(0);
  for (const change of [{url:"https://docs.guide.test/a"},{url:"https://guide.test:8443/"},
    {url:"about:blank"},{pinned:true},{discarded:true},{incognito:true},{splitViewId:0},
    {windowId:2},{pendingUrl:"https://guide.test/b"},{status:"loading" as const}]) {
    expect(plans([items[0],items[1],tab(3,change)])).toHaveLength(0);
  }
});

test("不接管其他窗口、共享、同名冲突、已改名和混合主题的组",()=>{
  const g:chrome.tabGroups.TabGroup={id:9,color:"blue",shared:false,windowId:1,title:"guide.test",collapsed:false};
  const list=[tab(1),tab(2),tab(3),tab(4,{groupId:9})];
  const plan=(groups:chrome.tabGroups.TabGroup[])=>candidates(list,groups,new Set());
  expect(plan([g])[0].target).toBe(9);
  for (const patch of [{windowId:2},{shared:true},{title:"手动任务"}]) {
    expect(plan([{...g,...patch}])).toHaveLength(0);
  }
  expect(plan([g,{...g,id:10,title:" GUIDE.test "}])).toHaveLength(0);
  list.push(tab(5,{groupId:9,url:"https://other.test"}));
  expect(plan([g])).toHaveLength(0);
});

test("已登记的组夹有外站页时只接收仍占多数的原站页面",()=>{
  const g:chrome.tabGroups.TabGroup={id:9,color:"purple",shared:false,windowId:1,title:"示例新闻",collapsed:false};
  const list=[tab(1,{groupId:9}),tab(2,{groupId:9}),tab(3,{groupId:9,url:"https://other.test/3"}),
    tab(4),tab(5,{url:"https://other.test/5"})];
  const known=new Map([[9,"guide.test"]]);
  const plans=candidates(list,[g],new Set(),known);
  expect(plans.map(p=>[p.target,p.tabs.map(t=>t.id)])).toEqual([[9,[4]]]);
  expect(candidates(list,[g],new Set())).toHaveLength(0);
  expect(candidates(list.slice(1),[g],new Set(),known)).toHaveLength(0);
  expect(candidates(list,[{...g,shared:true}],new Set(),known)).toHaveLength(0);
  expect(candidates(list,[{...g,windowId:2}],new Set(),known)).toHaveLength(0);
  expect(candidates(list,[g,{...g,id:10}],new Set(),known)).toHaveLength(0);
});

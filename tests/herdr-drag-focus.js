import { mock } from "bun:test";
import assert from "node:assert/strict";

const nodes = [], commands = [], overlays = [], executions = [], state = new Map();
function element() {
  const data = { handlers: {} };
  const node = new Proxy(data, { get(target, key) {
    if (key in target) return target[key];
    return (...args) => {
      if (key === "id") target.id = args[0];
      if (key === "when" && args[0]) args[1](node);
      if (key === "on_mouse_down") target.handlers[`down-${args[0]}`] = args[1];
      if (key === "on_click") target.handlers.click = args[0];
      if (key === "on_mouse_move") target.handlers.move = args[0];
      if (key === "on_mouse_up") target.handlers[`up-${args[0]}`] = args[1];
      return node;
    };
  }});
  nodes.push(node);
  return node;
}
const space = {id:"s",name:"~",machine:null,active:true,tabs:[
  {id:"a",name:"Active",active:true},{id:"b",name:"Background",active:false},
]};
const allSpaces = [space];
const paneList = space.tabs.map(tab=>({pane:`p-${tab.id}`,tab:tab.id,terminal:`t-${tab.id}`,focused:tab.active}));
mock.module("gpui-kit",()=>({View:class {},div:element,svg:element,image:element}));
mock.module("gpui-base",()=>({h_flex:element,v_flex:element}));
mock.module("herdr",()=>({spaces:()=>allSpaces,panes:()=>paneList,agents:()=>[],machines:()=>[],
  run:(name,args)=>commands.push([name,args]),theme:()=>({}),window:()=>({}),
  shared:key=>state.get(key),setShared:(key,value)=>state.set(key,value),
  openOverlay:spec=>overlays.push(spec),exec:async (...args)=>{executions.push(args);return {code:0};},nextCommand(){},hc(){},notify(){},home:()=>"/fixture",props:()=>({nativeHelper:"/installed/helper"}),setAgentOrder(){},
}));
const {default:Bar}=await import("../dotfiles/herdr-app/compact-terminals-bar/main.js");
const {default:Sidebar}=await import("../dotfiles/herdr-app/session-sidebar/main.js");
const event={position:{x:100,y:100},bounds:{x:0,y:0,width:100,height:30},modifiers:{shift:false}};
const cx={stop_propagation(){},notify(){}};
for (const [Type,id,select] of [[Bar,"tm-b","tab.select"],[Sidebar,"terminal-t-b","pane.focus"]]) {
  nodes.length=0;commands.length=0;state.clear();
  const view=new Type();view.widths={};view.render();
  const row=nodes.find(n=>n.id===id);
  assert.ok(row,"background tab renders");
  row.handlers["down-left"](event,cx);
  assert.ok(view.drag,"press prepares a drag");
  assert.equal(commands.length,0,"pressing a background tab does not switch sessions");
  view.drag.lifted=true;view.drag.valid=true;
  nodes.find(n=>n.handlers["up-left"]).handlers["up-left"](event,cx);
  row.handlers.click(event,cx);
  assert.ok(!commands.some(([name])=>name===select),"drag release does not select its source");
  commands.length=0;
  row.handlers["down-left"](event,cx);
  row.handlers.click(event,cx);
  assert.equal(commands.at(-1)[0],select,"a regular click still selects its tab");
}
console.log("Drag preserves focus in both bars; regular clicks still select");

const sidebar = new Sidebar();
sidebar.render();
const heading = nodes.find(n => n.id === "space-s");
assert.ok(heading, "unnamed home space has a visible heading");
heading.handlers["down-right"](event, cx);
assert.equal(overlays.at(-1).props.tab, "space");
assert.equal(overlays.at(-1).props.target.id, "s");
nodes.find(n => n.id === "terminal-t-b").handlers["down-right"](event, cx);
assert.equal(overlays.at(-1).mod, "menu");
assert.equal(overlays.at(-1).props.target.id, "b");

allSpaces.push(
  {id:"same-host",machine:null,tabs:[{id:"target"}]},
  {id:"other-host",machine:"remote",tabs:[]}
);
paneList.push({pane:"target-pane",tab:"target",terminal:"target-terminal"});
const worker = {...cx, spawn:fn=>fn()};
nodes.length = 0;
sidebar.render();
const source = nodes.find(n => n.id === "terminal-t-b");
source.handlers["down-left"](event, worker);
sidebar.drag.lifted = true;
sidebar.hoverDrop({id:"other-host",machine:"remote"}, null, worker);
assert.equal(executions.length, 0, "different machines reject a drop");
// Adjacent spaces can both be inside the original reorder hit area.
sidebar.drag.valid = true;
nodes.find(n => n.id === "space-same-host").handlers.move(event, worker);
nodes.length = 0;
sidebar.render();
assert.deepEqual(
  nodes.map(node => node.id).filter(id => typeof id === "string" && id.startsWith("sidebar-insertion-slot-")),
  [],
  "hovering a space heading appends without showing a gap"
);

const drop = nodes.find(n => n.id === "agent-sidebar").handlers["up-left"];
drop(event, worker);
assert.deepEqual(executions.pop(), ["/installed/helper",
  ["move-tab","--tabs","b","--space","same-host","--source-space","s"]]);

nodes.find(n => n.id === "terminal-t-b").handlers["down-left"](event, worker);
sidebar.drag.lifted = true;
const targetRow = nodes.find(n => n.id === "terminal-target-terminal");
targetRow.handlers.move({...event, position:{x:100,y:25}}, worker);
assert.deepEqual(
  sidebar.dragRows({...allSpaces[1],rows:[{tab:"target"}]}),
  [{tab:"target"},{gap:true}],
  "hovering the bottom half of the last session still shows a gap"
);
nodes.find(n => n.id === "space-same-host").handlers.move(event, worker);
assert.deepEqual(
  sidebar.dragRows({...allSpaces[1],rows:[{tab:"target"}]}),
  [{tab:"target"}],
  "moving from the last session to the heading hides the gap even though both append"
);
nodes.find(n => n.id === "terminal-target-terminal").handlers.move(
  {...event, position:{x:100,y:10}}, worker
);
assert.deepEqual(
  sidebar.dragRows({...allSpaces[1],rows:[{tab:"target"}]}),
  [{gap:true},{tab:"target"}],
  "the hovered slot opens before the target"
);
nodes.find(n => n.id === "agent-sidebar").handlers["up-left"](event, worker);
assert.deepEqual(executions, [["/installed/helper",
  ["move-tab","--tabs","b","--space","same-host","--source-space","s","--before","target"]]]);
assert.equal(sidebar.drag, null);

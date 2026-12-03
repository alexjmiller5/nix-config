import { mock } from "bun:test";
import assert from "node:assert/strict";
import layoutFixture from "../dotfiles/herdr-app/terminals-agents.json";
import keys from "../dotfiles/herdr-app/keys.json";

const activeLayout = structuredClone(layoutFixture);
let windowState = {};
const layoutNode = (id, node = activeLayout) => node.id === id ? node
  : node.children?.map(child => layoutNode(id, child)).find(Boolean);

const nodes = [], commands = [], overlays = [], executions = [], notifications = [], state = new Map();
let finishMove;
function element() {
  const data = { handlers: {} };
  const node = new Proxy(data, { get(target, key) {
    if (key in target) return target[key];
    return (...args) => {
      if (key === "id") target.id = args[0];
      if (key === "pt") target.paddingTop = args[0];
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
  run:(name,args)=>commands.push([name,args]),theme:()=>({}),window:()=>windowState,layout:()=>activeLayout,settings:()=>({zoom:1}),checking:()=>false,
  shared:key=>state.get(key),setShared:(key,value)=>state.set(key,value),
  openOverlay:spec=>overlays.push(spec),exec:(...args)=>{executions.push(args);return new Promise(resolve=>{finishMove=resolve;});},nextCommand(){},hc(){},notify:spec=>notifications.push(spec),home:()=>"/fixture",props:()=>({nativeHelper:"/installed/helper"}),setAgentOrder(){},
}));
const {default:Bar}=await import("../dotfiles/herdr-app/compact-terminals-bar/main.js");
const {default:Sidebar}=await import("../dotfiles/herdr-app/session-sidebar/main.js");
const event={position:{x:100,y:100},bounds:{x:0,y:0,width:100,height:30},modifiers:{shift:false}};
const cx={stop_propagation(){},notify(){},spawn:fn=>fn(cx),timer:{after(){}}};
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

finishMove?.({code:0});
await Promise.resolve();
executions.length = 0;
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
const worker = cx;
nodes.length = 0;
sidebar.render();
const source = nodes.find(n => n.id === "terminal-t-b");
source.handlers["down-left"](event, worker);
sidebar.drag.lifted = true;
nodes.find(n => n.id === "space-other-host").handlers.move(event, worker);
nodes.find(n => n.id === "agent-sidebar").handlers["up-left"](event, worker);
assert.equal(executions.length, 0, "different machines reject a drop");
assert.match(notifications.at(-1)?.body ?? "", /different Macs/);
source.handlers["down-left"](event, worker);
sidebar.drag.lifted = true;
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
finishMove({code:1,stderr:"conflict"});
await Promise.resolve();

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
finishMove({code:1,stderr:"conflict"});
await Promise.resolve();

const extraTabs = [{id:"c", name:"Third"}, {id:"d", name:"Fourth"}];
space.tabs.push(...extraTabs);
paneList.push(...extraTabs.map(tab => ({pane:`p-${tab.id}`, tab:tab.id, terminal:`t-${tab.id}`})));
paneList.push({pane:"p-b-split", tab:"b", terminal:"t-b-split"});
const row = id => nodes.find(node => node.id === id).handlers;
const render = () => {
  nodes.length = 0;
  sidebar.render();
};
const click = (id, shift = false) => {
  const pressed = {...event, modifiers:{shift}};
  const handlers = row(id);
  handlers["down-left"](pressed, worker);
  row("agent-sidebar")["up-left"](pressed, worker);
  handlers.click(pressed, worker);
  render();
};
const move = (id, y, height = 30) => {
  const moved = {...event, position:{x:100,y}, local_position:{x:100,y},
    bounds:{x:0,y:0,width:100,height}};
  row(id).move?.(moved, worker);
  nodes[0].handlers.move(moved, worker);
};

render();
click("terminal-t-b-split");
click("terminal-t-c", true);
assert.deepEqual(state.get("compact.tabs.selection"), {space:"s", ids:["b","c"], anchor:"b"});
row("terminal-t-b")["down-left"](event, worker);
assert.deepEqual(sidebar.drag.ids, ["b","c"], "a split tab is dragged once");
sidebar.drag.lifted = true;
sidebar.drag.index = 2;
sidebar.drag.valid = true;
row("agent-sidebar")["up-left"](event, worker);
assert.deepEqual(executions.at(-1), ["/installed/helper",
  ["move-tab","--tabs","b","c","--space","s","--source-space","s"]]);

render();
const visibleTerminals = () => nodes.map(node => node.id).filter(id => typeof id === "string" && id.startsWith("terminal-"));
assert.deepEqual(visibleTerminals(), ["terminal-t-a","terminal-t-d","terminal-t-b","terminal-t-b-split","terminal-t-c","terminal-target-terminal"],
  "same-space drop redraws before the save returns");
finishMove({code:1,stderr:"conflict"});
await Promise.resolve();
render();
assert.deepEqual(visibleTerminals(), ["terminal-t-a","terminal-t-b","terminal-t-b-split","terminal-t-c","terminal-t-d","terminal-target-terminal"],
  "failed persistence rolls back the preview");
click("terminal-t-c");
click("terminal-t-a", true);
row("terminal-t-b-split")["down-left"](event, worker);
sidebar.drag.lifted = true;
row("space-same-host").move(event, worker);
row("agent-sidebar")["up-left"](event, worker);
assert.deepEqual(executions.at(-1), ["/installed/helper",
  ["move-tab","--tabs","a","b","c","--space","same-host","--source-space","s"]]);

render();
assert.deepEqual(visibleTerminals(), ["terminal-t-d","terminal-target-terminal","terminal-t-a","terminal-t-b","terminal-t-b-split","terminal-t-c"],
  "cross-space drop redraws before the save returns");
const movedTabs = space.tabs.splice(0, 3);
allSpaces[1].tabs.push(...movedTabs);
render();
assert.deepEqual(visibleTerminals(), ["terminal-t-d","terminal-target-terminal","terminal-t-a","terminal-t-b","terminal-t-b-split","terminal-t-c"],
  "the server update keeps the same order without duplicating anything");
finishMove?.({code:0});
await Promise.resolve();
assert.equal(sidebar.pendingMove, null);

function dragSpace(source, target, y) {
  commands.length = 0;
  render();
  const heading = row(`space-${source}`);
  heading["down-left"](event, worker);
  move(`space-${source}`, 7);
  move(`space-${target}`, y);
  row("agent-sidebar")["up-left"](event, worker);
  heading.click(event, worker);
  return commands;
}
assert.deepEqual(dragSpace("s", "same-host", 25), [["space.move", {id:"s", index:2}]]);
assert.deepEqual(dragSpace("same-host", "s", 5), [["space.move", {id:"same-host", index:1}]]);
assert.deepEqual(dragSpace("s", "other-host", 25), []);
assert.deepEqual(dragSpace("s", "same-host", 5), [], "dropping in the same position is a no-op");
render();
click("space-s");
assert.deepEqual(commands.at(-1), ["space.select", {id:"s"}]);

assert.equal(keys.global["cmd-shift-b"], "compact-terminals-bar.toggle");
windowState = {platform:"macos", titlebar:"none", fullscreen:false};
const bar = new Bar();
bar.widths = {};
const expectTabs = (visible) => {
  nodes.length = 0;
  bar.render();
  assert.equal(nodes.some(node => node.id === "compact-tabs"), visible);
};
const setTabsHeight = height => {layoutNode("tabs").size.px = height;};
const gutter = layoutNode("window-gutter");
setTabsHeight(35);
bar.toggle();
assert.deepEqual(commands.at(-1), ["layout.resize",{id:"tabs",px:1}]);
setTabsHeight(1);
expectTabs(false);
assert.equal(gutter.hidden, true);
assert.ok(!commands.some(([name,args]) => name === "layout.show" && args?.id === "window-gutter"));
render();
assert.ok(nodes[0].paddingTop > 0, "the sidebar clears the traffic lights when the tab bar is hidden");
layoutNode("sidebar").hidden = true;
expectTabs(false);
assert.deepEqual(commands.at(-1), ["layout.show",{id:"window-gutter"}]);
gutter.hidden = false;
bar.toggle();
assert.deepEqual(commands.at(-1), ["layout.resize",{id:"tabs",px:35}]);
setTabsHeight(35);
expectTabs(true);
assert.deepEqual(commands.at(-1), ["layout.hide",{id:"window-gutter"}]);

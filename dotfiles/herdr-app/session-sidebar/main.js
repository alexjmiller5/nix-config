import { View, div, svg, image } from "gpui-kit";
import { v_flex } from "gpui-base";
import { agents, spaces, panes, machines, hc, run, exec, notify, openOverlay, shared, setShared, theme, home, props, setAgentOrder, layout, settings, checking, window as win } from "herdr";

export function previewPosition(pointer, bounds) {
  const marginY=Math.min(8,Math.max(0,(bounds.height-34)/2));
  return {
    x:Math.max(8,Math.min(pointer.x-80,bounds.width-168)),
    y:Math.max(marginY,Math.min(pointer.y-17,bounds.height-34-marginY)),
  };
}

export function insertionSlot(sizes, gap, spacing, current, pointer) {
  const reach=Math.min(12,gap/3);
  let at=0, next=current;
  sizes.forEach((size,i)=>{
    if (i===current) at+=gap+spacing;
    const center=at+size/2;
    if (i<current && pointer<center+reach && next===current) next=i;
    if (i>=current && pointer>center-reach) next=i+1;
    at+=size+spacing;
  });
  return next;
}

function previewTabMove(allSpaces, {ids, space, destination, before}) {
  const source = allSpaces.find(item => item.id === space);
  const target = allSpaces.find(item => item.id === destination);
  if (!source || !target) return allSpaces;
  const selected = source.tabs.filter(tab => ids.includes(tab.id));
  if (selected.length !== ids.length) return allSpaces;

  const remaining = source.tabs.filter(tab => !ids.includes(tab.id));
  const tabs = source === target ? remaining : [...target.tabs];
  const index = before ? tabs.findIndex(tab => tab.id === before) : tabs.length;
  if (index < 0) return allSpaces;
  tabs.splice(index, 0, ...selected);
  if (source === target && tabs.every((tab, i) => tab.id === source.tabs[i].id)) return allSpaces;

  return allSpaces.map(item => {
    if (item === target) return {...item, tabs};
    if (item === source) return {...item, tabs:remaining};
    return item;
  });
}

export function groupSidebar(allSpaces, allPanes, sessions, allMachines = [], localLabel = "Local") {
  const labels = allSpaces.map(space => space.name === "~" ? "Home" : space.name || "Space");
  const counts = new Map();
  for (const label of labels) {
    const key = label.toLowerCase();
    counts.set(key, (counts.get(key) ?? 0) + 1);
  }
  const taken = new Set(counts.keys());
  const agentsByTerminal = new Map(sessions.map(agent => [agent.address, agent]));
  const groups = new Map([["local", []]]);
  for (const machine of allMachines) {
    if (machine.name && !machine.temporary) groups.set(machine.name, []);
  }
  for (const [index, space] of allSpaces.entries()) {
    let label = labels[index];
    if (counts.get(label.toLowerCase()) > 1) {
      const base = `${label} (${space.machine ?? localLabel})`;
      label = base;
      for (let suffix = 2; taken.has(label.toLowerCase()); suffix++) label = `${base} (${suffix})`;
      taken.add(label.toLowerCase());
    }
    const machine = space.machine ?? "local";
    if (!groups.has(machine)) groups.set(machine, []);
    const rows = space.tabs.flatMap(tab => allPanes
      .filter(pane => pane.tab === tab.id && pane.terminal)
      .map(pane => ({
        ...pane,
        name: agentsByTerminal.get(pane.terminal)?.tab_name || tab.name || pane.title || "Terminal",
      })));
    groups.get(machine).push({ ...space, label, rows });
  }
  return [...groups].map(([machine, spaces]) => ({ machine, spaces }));
}

export function selectMachine(machine, allSpaces) {
  const space = allSpaces.find(space => (space.machine ?? "local") === machine);
  if (space) run("space.select", { id: space.id });
  else if (machine === "local") run("space.new", { folder: home() });
  else run("space.new", { machine, folder: "" });
}

export default class AgentSidebar extends View {
  init(_props, cx) {
    if (checking()) return;
    this.connections = [];
    this.refreshMachines(cx);
    cx.timer.every(15000, cx => this.refreshMachines(cx));
  }

  refreshMachines(cx) {
    if (this.refreshing) return;
    this.refreshing = true;
    cx.spawn(async cx => {
      try {
        const result = await hc(["machine", "ls", "--json"]);
        if (result.code === 0) this.connections = JSON.parse(result.stdout).machines ?? [];
      } finally {
        this.refreshing = false;
        cx.notify();
      }
    });
  }

  selectPane(space, pane, shift) {
    const selection = shared("compact.tabs.selection");
    const ids = space.tabs.map(tab => tab.id);
    const previous = selection?.space === space.id ? selection.anchor : space.tabs.find(tab => tab.active)?.id;
    const anchor = shift && ids.includes(previous) ? previous : pane.tab;
    const first = ids.indexOf(anchor), last = ids.indexOf(pane.tab);
    const selected = shift ? ids.slice(Math.min(first, last), Math.max(first, last) + 1) : [];
    setShared("compact.tabs.selection", {space:space.id, ids:selected, anchor});
    run("pane.focus", {pane:pane.pane});
  }

  dragRows(space) {
    if (this.drag?.kind !== "tab") return space.rows;
    if (this.drag?.destination?.id === space.id && this.drag.showGap) {
      const rows = [...space.rows];
      const index = rows.findIndex(row => row.tab === this.drag.before);
      rows.splice(index < 0 ? rows.length : index, 0, {gap:true});
      return rows;
    }
    if (!this.drag?.lifted || this.drag.destination || this.drag.valid === false || this.drag.space !== space.id) return space.rows;
    const tabs=space.tabs.filter(t=>!this.drag.ids.includes(t.id));
    tabs.splice(this.drag.index,0,{gap:true});
    return tabs.flatMap(tab=>tab.gap ? [{gap:true}] : space.rows.filter(row=>row.tab===tab.id));
  }

  overOtherSpace(space) {
    return this.drag?.kind === "tab" && this.drag.lifted && this.drag.space !== space.id;
  }

  hoverDrop(space, before, cx, showGap = true) {
    if (!this.overOtherSpace(space)) return;
    showGap &&= this.drag.machine === space.machine;
    if (this.drag.destination?.id === space.id && this.drag.before === before && this.drag.showGap === showGap) return;
    this.drag.destination = space;
    this.drag.before = before;
    this.drag.showGap = showGap;
    cx.notify();
  }

  hoverSpace(space, group, event, cx) {
    const drag = this.drag;
    if (drag?.kind !== "space") return;
    drag.lifted ||= Math.hypot(event.position.x-drag.start.x,event.position.y-drag.start.y)>4;
    const after = event.position.y > event.bounds.y + event.bounds.height / 2;
    const spaces = group.spaces.map(space => space.id);
    const source = spaces.indexOf(drag.source);
    const neighbors = spaces.filter(id => id !== drag.source);
    const index = neighbors.indexOf(space.id) + Number(after);
    const target = drag.lifted && source >= 0 && space.id !== drag.source && index !== source
      ? {id:space.id, after, index:index+1} : null;
    if (drag.target?.id === target?.id && drag.target?.after === target?.after) return;
    drag.target = target;
    cx.notify();
  }

  dropTabs({ids, space:source}, destination, before, cx) {
    const move = {ids, space:source, destination, before};
    const allSpaces = spaces();
    if (previewTabMove(allSpaces, move) === allSpaces) return;
    this.pendingMove = move;
    const selection = JSON.stringify(shared("compact.tabs.selection"));
    const helper = props()?.nativeHelper;
    cx.spawn(async cx => {
      try {
        if (!helper?.startsWith("/")) throw new Error("The installed move helper is unavailable");
        const args = ["move-tab", "--tabs", ...ids, "--space", destination, "--source-space", source];
        if (before) args.push("--before", before);
        const result = await exec(helper, args);
        if (result.code !== 0) throw new Error(result.stderr.trim() || "Could not move tabs");
        const current = shared("compact.tabs.selection");
        if (source !== destination && current?.space === source && JSON.stringify(current) === selection) {
          setShared("compact.tabs.selection", null);
        }
        // Give the app's document subscription time to observe the saved order.
        if (this.pendingMove === move) cx.timer.after(5000, cx => this.finishPreview(move, cx));
      } catch (error) {
        this.finishPreview(move, cx);
        notify({title: "Tab move failed", body: String(error)});
      }
    });
  }

  finishPreview(move, cx) {
    if (this.pendingMove !== move) return;
    this.pendingMove = null;
    cx.notify();
  }

  render() {
    const t = theme();
    const liveSpaces = spaces();
    const allSpaces = this.pendingMove ? previewTabMove(liveSpaces, this.pendingMove) : liveSpaces;
    if (allSpaces === liveSpaces) this.pendingMove = null;
    const sessions = agents();
    const connections = this.connections ?? [];
    const known = [...machines(), ...connections];
    const groups = groupSidebar(allSpaces, panes(), sessions, known, props()?.localLabel);
    const selection = shared("compact.tabs.selection");
    const root = layout();
    const window = win();
    const tabsCollapsed = root?.children?.find(node => node.id === "tabs")?.size?.px === 1;
    const clearLights = tabsCollapsed && window?.platform === "macos" && !window.fullscreen;
    setAgentOrder(sessions.map(agent => agent.address));
    return v_flex().relative().size_full().min_h(0)
      .when(clearLights, el => el.pt((root.traffic_lights[1] + 10) / settings().zoom))
      .on_mouse_move((event,cx)=>{
        if (!this.drag) return;
        this.drag.pointer=event.local_position;
        this.drag.bounds=event.bounds;
        this.drag.lifted ||= Math.hypot(event.position.x-this.drag.start.x,event.position.y-this.drag.start.y)>4;
        if (this.drag.kind === "tab") {
          this.drag.valid=event.position.y>=this.drag.origin-16 && event.position.y<=this.drag.origin+this.drag.total+16;
          if(this.drag.lifted && this.drag.valid) this.drag.index=insertionSlot(this.drag.sizes,this.drag.gap,1,this.drag.index,event.position.y-this.drag.origin);
        }
        cx.notify();
      })
      .on_hover((hovered,cx)=>{if (!hovered && this.drag) {this.drag=null;cx.notify();}})
      .child(v_flex().id("agent-sidebar").size_full().min_h(0)
      .on_mouse_up("left",(_event,cx)=>{
        const drag = this.drag;
        this.drag = null;
        cx.notify();
        if (!drag?.lifted) return;
        this.suppressClick = true;
        cx.stop_propagation();
        if (drag.kind === "space") {
          if (drag.target) run("space.move", {id:drag.source, index:drag.target.index});
        } else if (drag.destination) {
          if (drag.machine === drag.destination.machine) {
            this.dropTabs(drag, drag.destination.id, drag.before, cx);
          } else {
            notify({title: "Tab stays on its Mac", body: "These spaces are on different Macs. Drag tabs between spaces on the same Mac."});
          }
        } else if (drag.valid) {
          const source = allSpaces.find(space => space.id === drag.space);
          if (!source) return;
          const remaining = source.tabs.filter(tab => !drag.ids.includes(tab.id));
          this.dropTabs(drag, drag.space, remaining[drag.index]?.id, cx);
        }
      })
      .on_mouse_down_out(()=>{this.drag=null;})
      .on_scroll_wheel((_event,cx)=>{if(this.drag){this.drag=null;this.suppressClick=true;cx.notify();}})
      .overflow_y_scrollbar().px(4).py(6).gap(12)
      .children(groups.map(group =>
        v_flex().gap(2)
          .child(div().px(8).pb(3).text_size(11).text_color(t.dim)
            .cursor_pointer().hover(heading => heading.text_color(t.foreground))
            .on_click(() => selectMachine(group.machine, allSpaces)).child(group.machine === "local" ? (props()?.localLabel ?? "Local") : `${group.machine} · ${(connections.find(m => m.name === group.machine)?.state ?? "loading").replace(/_/g, " ")}`))
          .children(group.spaces.map(space =>
            v_flex().id(`space-drop-${space.id}`).relative().gap(1)
              .when(this.drag?.kind === "space" && this.drag.target?.id === space.id, section =>
                section.child(div().id("sidebar-space-insertion").absolute().left(0).right(0)
                  .when(this.drag.target.after, line => line.bottom(0))
                  .when(!this.drag.target.after, line => line.top(0))
                  .h(2).rounded_full().bg(t.ansi4)))
              .on_hover((hovered, cx) => {
                if (!hovered && this.drag?.kind === "space" && this.drag.target?.id === space.id) {
                  this.drag.target = null;
                  cx.notify();
                }
                if (!hovered && this.drag?.destination?.id === space.id) {
                  this.drag.destination = null;
                  cx.notify();
                }
              })
              .child(div().id(`space-${space.id}`).px(8).py(3)
                .text_size(11).text_color(space.active ? t.foreground : t.dim)
                .cursor_pointer().hover(row => row.text_color(t.foreground))
                .on_click(() => {
                  if (this.suppressClick) {this.suppressClick=false;return;}
                  run("space.select", {id:space.id});
                })
                .on_mouse_down("left", (event, cx) => {
                  this.suppressClick = false;
                  this.drag = {kind:"space", source:space.id, name:space.label, start:event.position};
                  cx.stop_propagation();
                })
                .on_mouse_move((event, cx) => {
                  this.hoverSpace(space, group, event, cx);
                  this.hoverDrop(space, null, cx, false);
                })
                .on_mouse_down("right", (_event, cx) => {
                  cx.stop_propagation();
                  openOverlay({mod:"menu",kind:"popup",width:200,props:{tab:"space",target:{id:space.id}}});
                })
                .child(div().truncate().child(space.label)))
              .children(this.dragRows(space).map(pane =>
                pane.gap ? div().id(`sidebar-insertion-slot-${space.id}`).h(this.drag.gap).w_full().flex_none()
                  .rounded(5).border_1().border_color(t.ansi4).bg(t.hover)
                : div().id(`terminal-${pane.terminal}`).pl(16).pr(8).py(5).rounded(5).flex().items_center().gap(7)
                  .text_size(12).text_color(pane.focused ? t.foreground : t.muted)
                  .when(pane.focused, row => row.bg(t.hover))
                  .cursor_pointer().hover(row => row.bg(t.hover).text_color(t.foreground))
                  .when(selection?.space === space.id && selection.ids.includes(pane.tab),
                    row => row.bg(t.selection).hover(selected => selected.bg(t.selection)).text_color(t.foreground))
                  .on_mouse_down("left", (event,cx)=>{
                    this.suppressClick=false;
                    if (this.pendingMove) return;
                    const selected=shared("compact.tabs.selection");
                    const chosen=selected?.space===space.id && selected.ids.includes(pane.tab);
                    const ids=space.tabs.map(t=>t.id), moving=chosen ? ids.filter(id=>selected.ids.includes(id)) : [pane.tab];
                    const rowHeight=event.bounds.height;
                    const height=id=>{const count=space.rows.filter(row=>row.tab===id).length;return Math.max(0,count*(rowHeight+1)-1);};
                    const origin=event.bounds.y-space.rows.findIndex(row=>row.pane===pane.pane)*(rowHeight+1);
                    this.drag={kind:"tab",space:space.id,machine:space.machine,ids:moving,name:pane.name,start:event.position,origin,
                      sizes:ids.filter(id=>!moving.includes(id)).map(height),
                      total:ids.reduce((n,id)=>n+height(id),0)+ids.length-1,
                      gap:moving.reduce((n,id)=>n+height(id),0)+moving.length-1,
                      index:ids.slice(0,ids.findIndex(id=>moving.includes(id))).filter(id=>!moving.includes(id)).length};
                    cx.stop_propagation();
                  })
                  .on_mouse_down("right", (_event,cx)=>{
                    cx.stop_propagation();
                    this.drag=null;
                    openOverlay({mod:"menu",kind:"popup",width:200,props:{tab:"tab",target:{id:pane.tab,space:space.id}}});
                  })
                  .on_mouse_move((event, cx) => {
                    if (!this.overOtherSpace(space)) return;
                    const index = space.tabs.findIndex(tab => tab.id === pane.tab);
                    const after = event.position.y > event.bounds.y + event.bounds.height / 2;
                    this.hoverDrop(space, space.tabs[index + Number(after)]?.id ?? null, cx);
                  })
                  .on_click((event, cx)=>{
                    if (this.suppressClick) {this.suppressClick=false;return;}
                    this.selectPane(space, pane, event.modifiers.shift);
                    cx.notify();
                  })
                  .when(Boolean(pane.program?.agent && pane.program?.icon), row =>
                    row.child(pane.program.tint
                      ? svg(pane.program.icon).size(14).flex_none().text_color(pane.program.color ?? t.muted)
                      : image(pane.program.icon).w(14).h(14).flex_none()))
                  .when(Boolean(pane.status), row => {
                    const color = pane.status === "working" ? t.ansi3 : pane.status === "blocked" ? t.ansi1 : t.ansi2;
                    return row.child(div().size(7).flex_none().rounded_full().border_1().border_color(color)
                      .when(pane.status !== "idle", dot => dot.bg(color)));
                  })
                  .child(div().min_w(0).truncate().child(pane.name))
              ))
          ))
      )))
      .when(this.drag?.lifted && this.drag.pointer, el=>el.child(
        div().id("sidebar-drag-preview").absolute().left(previewPosition(this.drag.pointer,this.drag.bounds).x).top(previewPosition(this.drag.pointer,this.drag.bounds).y)
          
          .w(160).h(34).px(10).flex().items_center().rounded(9).border_1().border_color((this.drag.destination ? this.drag.machine !== this.drag.destination.machine : this.drag.valid === false) ? t.ansi1 : t.ansi4)
          .bg(t.hover).shadow_lg().opacity(0.95).text_size(12).text_color(t.foreground)
          .child(div().truncate().child(this.drag.ids?.length>1 ? `${this.drag.name} + ${this.drag.ids.length-1}` : this.drag.name))
      ));
  }
}

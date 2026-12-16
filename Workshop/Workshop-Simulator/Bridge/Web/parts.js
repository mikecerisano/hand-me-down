const Parts=(()=>{
 const back=document.getElementById("back");
 const selection=document.getElementById("selection");
 const active=()=>panel==="Parts"&&!proof;
 const parts=()=>model.parts||Layout.standard(model.body);
 const upgrade=()=>{if(!model.parts)model={...model,format:"handmedown-workshop-4",parts:parts(),by:""}};
 function latest(){
  upgrade();
  if(!model.format.endsWith("-5"))model={...model,format:"handmedown-workshop-5",flare:"Blue",streak:0,span:55}
 }
 let index=1,gesture=null,group='All',paint=0;
 const pointers=new Map();
 function credit(){
  const label=item("label",desk,"Made by (optional)","label");label.htmlFor="by";
  const name=item("input",desk);name.type="text";name.id="by";name.value=model.by||"";name.maxLength=64;
  name.placeholder="Name or alias";name.autocomplete="off";
  let editing=false;
  name.oninput=()=>{
   if(!editing){snapshot();editing=true}
   upgrade();model.by=name.value;
   say(Array.from(model.by).length>32?"Use up to 32 characters for your credit.":"")
  };
  name.onblur=()=>{editing=false}
 }
 function mode(){
  $("camera").textContent=active()?"Try camera":"Camera";
  pressed($("camera"),!proof&&!active());
  selection.hidden=!active();back.classList.toggle("editing",active());
  if(active()){
   $("trigger").hidden=true;back.tabIndex=0;
   $("hint").textContent="Drag a part to move it. Pinch or pull its corner to resize.";
   back.setAttribute("aria-label","Camera layout. Use arrow keys to move your selected part and plus or minus to resize.")
  }else{
   back.removeAttribute("tabindex");back.setAttribute("aria-label","Camera body with the selected look");
   pointers.clear();gesture=null
  }
 }
 function outline(){
  if(!active())return;
  index=Math.min(index,parts().length-1);
  const p=parts()[index],{w,h}=Layout.bounds(p);
  if(!pointers.size)Phone.center(p);
  Object.assign(selection.style,{left:(p.x-w)/12+"%",top:(p.y-h)/7.9+"%",width:w/6+"%",height:h/3.95+"%"});
  if($("partSize")){
   const slider=$("partSize");
   [slider.min,slider.max]=Layout.specs[p.kind].slice(2);
   slider.value=p.size;$("scaleRead").textContent=p.size+"%";
   $("partName").value=index;
   $("shapes").hidden=p.kind!=="Finder";
   const finder=parts().find(v=>v.kind==="Finder");
   const frame=({Square:"1:1",Wide:"2.39:1"})[finder.shape]||"4:3";
   $("match").hidden=frame===model.frame;
   $("match").textContent="Match print to finder · "+frame;
   $("match").onclick=()=>{snapshot();model.frame=frame;proof=false;refresh()};
   for(const b of $("shapes").children)pressed(b,b.dataset.shape===(p.shape||"Classic"));
   $("removePart").disabled=["Finder","Shutter"].includes(p.kind)
  }
 }
 function redraw(){
  Surface(back,{...model,parts:parts()},$("photo"));outline()
 }
 function apply(next){
  if(JSON.stringify(parts())===JSON.stringify(next))return;
  if(!gesture?.saved){
   snapshot();if(gesture)gesture.saved=true
  }
  upgrade();model.parts=next;
  if(!gesture){redraw();return}
  if(!paint)paint=requestAnimationFrame(()=>{paint=0;if(active())redraw()})
 }
 function select(i){
   index=i;outline();
   const p=parts()[index];say(p.kind+" · "+p.size+"%")
 }
 function inspector(){
  const list=parts();
  index=Math.min(list.length-1,index);
  const head=item("div",desk,undefined,"partHead");
  const chooser=item("select",head);chooser.id="partName";chooser.setAttribute("aria-label","Selected part");
  list.forEach(({kind},i)=>{item("option",chooser,Layout.repeated(kind)?kind+" "+(i+1):kind).value=i});
  chooser.onchange=()=>select(Number(chooser.value));
  const remove=button(head,"Remove",()=>{
   if(["Finder","Shutter"].includes(parts()[index].kind))return;
   snapshot();upgrade();model.parts=parts().filter((_,i)=>i!==index);
   index=Math.max(0,index-1);controls();refresh()
  });remove.id="removePart";
  const row=item("label",desk,undefined,"row");item("span",row,"Part size");
  const slider=item("input",row);slider.type="range";slider.id="partSize";item("output",row).id="scaleRead";
  slider.oninput=()=>{
   gesture??={list:parts(),saved:false};
   const p=gesture.list[index];apply(Layout.move(gesture.list,index,p.x,p.y,Number(slider.value)));outline()
  };
  slider.onblur=slider.onchange=()=>{if(!pointers.size)gesture=null};
  const groupBox=item("details",desk,undefined,"nudgeBox");
  item("summary",groupBox,"Fine position");
  const rowButtons=item("div",groupBox,undefined,"nudge");
  for(const [title,glyph,dx,dy] of [["left","←",-1,0],["up","↑",0,-1],["down","↓",0,1],["right","→",1,0]]){
    const move=button(rowButtons,glyph,()=>{
     const p=parts()[index],x=p.x,y=p.y;
     apply(Layout.move(parts(),index,x+8*dx,y+8*dy,p.size));outline();
     const next=parts()[index];
     say(next.x===x&&next.y===y?"No more room":next.kind+" at "+next.x+", "+next.y)
    });
    move.setAttribute("aria-label","Move selected part "+title)
  }
  const shapes=item("div",desk,undefined,"grid");shapes.id="shapes";
  for(const shape of ["Classic","Square","Wide"]){
   const b=button(shapes,shape+" finder",()=>{
    const next=Layout.reshape(parts(),index,shape);
    if(next)apply(next);
    else say("Make room for this finder first.")
   });b.dataset.shape=shape
  }
  button(desk,"Match print to finder",()=>{}).id="match";
  const library=item("div",desk,undefined,"librarySwitch");
  const add=button(library,"Spare parts",()=>show(true)),templates=button(library,"Layouts",()=>show(false));
  const presets=item("div",desk,undefined,"grid presets");
  for(const key of Object.keys(Layout.presets)){
   const arr=Layout.preset(key);
   const b=button(presets,key,()=>{
    snapshot();latest();model.parts=arr;index=1;proof=false;controls();refresh()
   });
   const c=document.createElement("canvas");c.width=300;c.height=198;c.className="mini";b.prepend(c);
   swatchCanvas.push({canvas:c,key:"parts",v:arr})
  }
  const explain=item("p",desk,"Layouts replace the parts. Your colours and film stay put.","note");

  const filters=item("div",desk,undefined,"filters");
  filters.setAttribute("role","group");filters.setAttribute("aria-label","Filter spare parts");
  const groups={Controls:"Zoom Flash Flashbulb Timer Flip Play Grid Record Focus",Film:"Rewind Wheel Meter Lever Counter Cassette ISO Date Tally Slot",Body:""};
  function filter(value){
    group=value;
    for(const b of filters.children)pressed(b,b.textContent===group);
    for(const b of drawer.children)b.hidden=group!=="All"&&b.dataset.group!==group
  }
  for(const name of ["All",...Object.keys(groups)])button(filters,name,()=>filter(name));
  const drawer=item("div",desk,undefined,"grid drawer");
  for(const kind of Object.keys(Layout.specs)){
   if(!Layout.available(list,kind))continue;
   const b=button(drawer,"+ "+kind,()=>{
    const next=Layout.add(parts(),kind);
    if(!next){say(parts().length===24?"Remove a part first. A camera can have up to 24 pieces.":"Make space by shrinking or removing a part first.");$("room").textContent=$("msg").textContent;return}
    snapshot();latest();model.parts=next;index=next.length-1;proof=false;controls();refresh()
   });
   b.dataset.group=Object.keys(groups).find(g=>groups[g].split(" ").includes(kind))||"Body";
   const c=document.createElement("canvas");c.width=210;c.height=114;c.previewPart=kind;b.prepend(c);
   Surface(c,model,$("photo"))
  }
  for(const b of filters.children)if(b.textContent!=="All")b.disabled=![...drawer.children].some(c=>c.dataset.group===b.textContent);
  filter([...filters.children].some(b=>b.textContent===group&&!b.disabled)?group:"All");
  function show(spares){
    pressed(add,spares);pressed(templates,!spares);
    presets.hidden=explain.hidden=spares;drawer.hidden=filters.hidden=!spares;
    if(!spares&&image)for(const {canvas,v} of swatchCanvas)Surface(canvas,{...model,parts:v},$("photo"))
  }
  show(true);
  item("p",desk,"","note").id="room";
  item("p",desk,"Tap Try to test your controls. Use Camera for live shots. W zooms out and T zooms in. Choose one flash switch or bulb. The mode dial and REC are decorative.","note");
  outline()
 }
 function position(e){
  const rect=back.getBoundingClientRect();
  return {x:1200*(e.clientX-rect.left)/rect.width,y:790*(e.clientY-rect.top)/rect.height}
 }
 const distance=(a,b)=>Math.hypot(a.x-b.x,a.y-b.y);
 function begin(handle,saved=false){
  const [a,b]=pointers.values(),p=parts()[index];
  gesture={list:parts(),a,saved,handle,distance:b?distance(a,b):distance(a,p)}
 }
 back.addEventListener("pointerdown",e=>{
  if(!active()||e.button!==0||pointers.size>=2)return;
  const pt=position(e);
  let handle=false;
  if(!pointers.size){
   const p=parts()[index],box=Layout.bounds(p);
   const reach=1200*22/back.getBoundingClientRect().width;
   const corner=distance(pt,{x:p.x+box.w,y:p.y+box.h});
   // Keep a small part movable from its centre even with an enlarged handle.
   handle=corner<reach&&corner<distance(pt,p);
   if(!handle){
    const hit=parts().findIndex(v=>{
     const b=Layout.bounds(v);
     return Math.abs(pt.x-v.x)<=b.w+6&&Math.abs(pt.y-v.y)<=b.h+6
    });
    if(hit<0)return;
    select(hit)
   }
  }
  e.preventDefault();back.focus({preventScroll:true});
  back.setPointerCapture(e.pointerId);pointers.set(e.pointerId,pt);
  begin(handle,!!gesture?.saved)
 });
 back.addEventListener("pointermove",e=>{
  if(!gesture||!pointers.has(e.pointerId)||!active())return;
  pointers.set(e.pointerId,position(e));
  const [a,b]=pointers.values(),{list,handle,distance:d,a:start}=gesture;
  const p=list[index];
  const resize=b||handle;
  const ratio=resize?distance(a,b||p)/Math.max(1,d):1;
  const x=resize?p.x:p.x+a.x-start.x,y=resize?p.y:p.y+a.y-start.y;
  apply(Layout.move(list,index,x,y,p.size*ratio))
 });
 function end(e){
  if(!pointers.delete(e.pointerId))return;
  if(pointers.size===1)begin(false,gesture.saved);
  else {gesture=null;Phone.center(parts()[index])}
 }
 for(const type of ["pointerup","pointercancel","lostpointercapture"])back.addEventListener(type,end);
 // WebKit trackpad magnification events. Touch screens already have pointer capture.
 let magnify;
 back.addEventListener("gesturestart",e=>{
  if(!active()||pointers.size)return;
  e.preventDefault();magnify=gesture={list:parts(),saved:false}
 },{passive:false});
 back.addEventListener("gesturechange",e=>{
  if(!active()||!magnify||gesture!==magnify||pointers.size||!Number.isFinite(e.scale))return;
  e.preventDefault();const p=gesture.list[index];
  apply(Layout.move(gesture.list,index,p.x,p.y,p.size*e.scale))
 },{passive:false});
 back.addEventListener("gestureend",()=>{if(gesture===magnify)gesture=null;magnify=null});
 back.addEventListener("keydown",e=>{
  if(!active()||e.metaKey||e.ctrlKey||gesture)return;
  const d=e.shiftKey?20:5,p=parts()[index];
  const change={ArrowLeft:[-d,0,0],ArrowRight:[d,0,0],ArrowUp:[0,-d,0],ArrowDown:[0,d,0],
    "+":[0,0,5],"=":[0,0,5],"-":[0,0,-5]}[e.key];
  if(!change)return;e.preventDefault();
  apply(Layout.move(parts(),index,p.x+change[0],p.y+change[1],p.size+change[2]))
 });
 // Compare a crop of the full-size print, with matching grain, exposure and bloom.
 let cache=null;
 function comparison(){
  item("h2",desk,"Halation close-up");
  const pair=item("div",desk,undefined,"halves");
  for(const [key,title] of [["without","Off"],["with","Your setting"]]){
   const cell=item("div",pair);item("canvas",cell).id=key;item("span",cell,title)
  }
  const tip=item("p",desk,"","note");tip.id="lensTip";
  $("photo").onclick=e=>{
   if(panel!=="Lens"||!source)return;
   const r=$("photo").getBoundingClientRect();
   // The print sits at a small angle. Undo its rotation around the photo centre.
   const x=e.clientX-r.left-r.width/2,y=e.clientY-r.top-r.height/2,t=getComputedStyle($("print")).transform==="none"?0:Math.PI/60;
   source.focus=[.5+(x*Math.cos(t)-y*Math.sin(t))/$("photo").clientWidth,.5+(x*Math.sin(t)+y*Math.cos(t))/$("photo").clientHeight];
   loupe()
  }
 }
 function loupe(){
  if(!$("without")||!source)return;
  let x,y;
  if(source.focus)[x,y]=source.focus;
  else if($("cat").hidden)[x,y]=model.frame==="1:1"?[.68,.425]:[.635,.5-.075*750/source.h];
  else{
   // Find a strong edge, rather than assuming a particular photo composition.
   if(!source.auto){
    let peak=-1,at=0;
    const map=source.maps?.tight;
    if(map)for(let i=0;i<map.length;i+=3)if(map[i]>peak){peak=map[i];at=i}
    source.auto=map?[(at%source.w)/source.w,Math.floor(at/source.w)/source.h]:[.5,.5]
   }
   [x,y]=source.auto
  }
  const rect={x:Math.round(Math.min(source.w-156,Math.max(0,x*source.w-78))),
    y:Math.round(Math.min(source.h-120,Math.max(0,y*source.h-60))),w:156,h:120};
  // WebKit may defer drawImage until after both panels have been queued.
  // Keep their source canvases separate so "Off" cannot sample the next pass.
  cache??={};
  for(const id of ["without","with"]){
   if(!cache[id]){
    const patch=document.createElement("canvas");patch.width=156;patch.height=120;
    cache[id]={patch,im:patch.getContext("2d").createImageData(156,120)}
   }
   const {patch,im}=cache[id];
   const settings=id==="without"?{...model,halation:0}:model;
   const c=$(id);
   if(c.width!==390||c.height!==300){c.width=390;c.height=300}
   if(model.format.endsWith("-2")){
    const legacy=cache[id].legacy??=document.createElement("canvas");
    develop(legacy,source,settings,false);
    c.getContext("2d").drawImage(legacy,rect.x,rect.y,156,120,0,0,390,300)
   }else{
    PrintEngine.render(source,settings,im.data,rect);
    patch.getContext("2d").putImageData(im,0,0);
    c.getContext("2d").drawImage(patch,0,0,390,300)
   }
  }
  $("lensTip").textContent="Same spot, same settings. Only halation changes.";
 }
 return {upgrade,latest,mode,outline,inspector,credit,comparison,loupe,clear(){cache=null;gesture=null;pointers.clear()}}
})();

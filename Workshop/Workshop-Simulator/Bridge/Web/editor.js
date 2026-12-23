const $=id=>document.getElementById(id);
const sample="assets/pier.png";
const starter=()=>Recipe.withLayout(Recipe.examples[0]);
let model=starter(),panel="Body",undo=[],image,source,smaller,ticket=0,proof=false,original=false,queued=0,swatchCanvas=[];
let draft="",dirty=false;
let clearNotice;
function say(s){
 clearTimeout(clearNotice);$("msg").textContent=s;
 if(s)clearNotice=setTimeout(()=>{$("msg").textContent=""},5500)
}
function item(tag,into,text,cls){
  const el=document.createElement(tag);
  if(text!==undefined)el.textContent=text;
  if(cls)el.className=cls;
  into.append(el);
  return el
}
function button(into,text,click){const b=item("button",into,text);b.onclick=click;return b}
function pressed(b,on){b.setAttribute("aria-pressed",String(on))}
function showPrint(value){proof=value;refresh()}
function snapshot(){
  if(JSON.stringify(undo.at(-1))!==JSON.stringify(model)) undo.push({...model});
  if(undo.length>35) undo.shift();
  window.benchStep?.(undo.at(-1));
  $("undo").disabled=false;$("stepBack").disabled=false;
  say("");
}
function set(newModel,remember=true){
  printZoom.reset();
  $("feedback").hidden=true;Phone.top();if(remember)snapshot();model={...newModel};original=false;dirty=false;controls();refresh()
}
// Only the main print is provisional during continuous input. Proofs always use source.
let pendingDraft=false,settleTimer;
function finishDrag(){
  clearTimeout(settleTimer);
  pendingDraft=false;
  if(source?.draftShown)refresh()
}
function requestRender(draft=false){
  pendingDraft=draft;
  if(draft){
    clearTimeout(settleTimer);
    settleTimer=setTimeout(finishDrag,160)
  }
  original=false;
  if(!queued)queued=requestAnimationFrame(()=>{queued=0;refresh(pendingDraft)})
}
function refresh(drag=false,opening=false){
  if(queued){cancelAnimationFrame(queued);queued=0}
  if(!drag){pendingDraft=false;clearTimeout(settleTimer)}
  $("undo").disabled=!undo.length;
  $("proofs").textContent=model.format.endsWith("-2")?"Versions · v2":"Versions";
  $("compare").textContent=original?"My look":"Original";
  pressed($("compare"),original);pressed($("camera"),!proof);pressed($("paper"),proof);
  $("back").hidden=$("trigger").hidden=proof;
  $("print").hidden=!proof;
  $("caption").textContent=original?"Starting photo":model.name;
  $("hint").textContent=proof?"Switch to Camera to see the finder.":"Press the shutter to see your print.";
  Parts.mode();
  Phone.sync();
  if(!image)return;
  if(!source||source.frame!==model.frame){
    printZoom.reset();
    source=developSource(image,model.frame);source.frame=model.frame;
    smaller=null
  }
  $("print").style.setProperty("--print-ratio",source.w/source.h);
  $("stage").style.setProperty("--print-ratio",source.w/source.h);
  const signature=JSON.stringify([original,model.format.endsWith("-2"),model.palette,
    ...Object.keys(Recipe.knobs).map(k=>model[k]),model.flare,model.streak,model.span,model.grainStyle,model.grainSize,model.roughness,
    ...Object.keys(Recipe.darkDefaults).map(k=>model[k])]);
  if(drag&&!original){
    const draft=source.draft??=developSource(image,model.frame,400);
    // Meter the real lights once. A small highlight must not vanish during a drag.
    if(model.streak&&!draft.lights){
      const lights=source.lights??=Glass.lights(source);
      draft.lights=lights.map(l=>({...l,x:(l.x+.5)*draft.w/source.w-.5,y:(l.y+.5)*draft.h/source.h-.5}))
    }
    develop($("photo"),draft,model,false);
    source.draftShown=true;
    if(panel==="Film"&&typeof grainDetail==="function")grainDetail();
    if(!proof)Surface($("back"),model,$("photo"));
    if(panel==="Lens"&&$("halation")===document.activeElement)Parts.loupe();
    return
  }
  // The first view is a tiny finder. Defer the expensive full-size
  // development until we actually need a print. Never cache it as a proof.
  if(opening&&!proof){
    const finder=source.draft??=developSource(image,model.frame,400);
    develop($("photo"),finder,model,false);
    source.draftShown=true
  }else if(source.preview!==signature||source.draftShown){
    develop($("photo"),source,model,original);
    source.draftShown=false;source.preview=signature
  }
  $("print").style.width=({"4:3":"70%","1:1":"55%","2.39:1":"90%"})[model.frame];
  if(proof)$("hint").textContent=panel==="Lens"?"Tap the print to inspect a detail.":model.name;
  if(!proof){
    const [x,y,w,h]=Surface($("back"),model,$("photo"));
    Parts.outline();
    Object.assign($("trigger").style,{left:x/12+"%",top:y/7.9+"%",width:w/6+"%",height:2*h/7.9+"%"})
  }
  if(panel==="Lens"&&activeTools.get(panel)==="Glow")Parts.loupe();
  if(panel==="Film"&&typeof grainDetail==="function")grainDetail();
  paintSwatches()
}
// Share the visible-card queue with the example cameras. Replacing a job
// for the same canvas always paints the latest values once input settles.
function paintSwatches(){
  for(const swatch of swatchCanvas){
    const {canvas,key,ex}=swatch;
    if(ex){
      if(canvas.source!==image){
        thumbnails.add(canvas,ex,320);canvas.source=image
      }
    }else if(key==="part"){
      if(!canvas.painted)thumbnails.swatch(swatch)
    }else if(key==="parts"&&canvas.parentElement.parentElement.hidden){
      thumbnails.cancel(canvas)
    }else thumbnails.swatch(swatch)
  }
}
function drawSwatch({canvas,key,v}){
  if(key==="part"){
    Surface(canvas,model,$("photo"));canvas.painted=true;return
  }
  const variant={...model,[key]:v};
  if(key==="body"||key==="parts"){
    if(key==="body"&&!model.format.endsWith("-2")&&
      (!model.parts||JSON.stringify(model.parts)===JSON.stringify(Layout.standard(model.body))))variant.parts=Layout.standard(v);
    Surface(canvas,variant,$("photo"))
  }else develop(canvas,smaller??=developSource(image,model.frame,180),variant,false)
}
async function bundledImage(url){
  return await window.webkit.messageHandlers.workshop.postMessage({action:"sample",name:url})
}
async function chooseImage(url,opening=false){
  const next=new Image(),stamp=++ticket;
  function done(){if(url!==sample)URL.revokeObjectURL(url)}
  const ready=new Promise((resolve,reject)=>{
    next.onload=resolve;
    next.onerror=reject
  });
  try{
    next.src=url===sample?await bundledImage(url):url;
    await ready;
    if(opening)await document.fonts.ready;
    done();if(stamp!==ticket)return;
    if(next.naturalWidth*next.naturalHeight>50000000){say("Choose a photo up to 50 megapixels.");return}
    // All available print crops are centred between square and 2.39:1.
    // Keep only the union of their pixels after decoding a personal photo.
    let input=next;
    if(url!==sample){
      const w=next.naturalWidth,h=next.naturalHeight;
      const cw=Math.min(w,h*2.39),ch=Math.min(h,w),k=Math.min(1,1200/ch);
      if(k<1||cw<w||ch<h){
        const c=document.createElement("canvas");
        c.width=Math.round(cw*k);c.height=Math.round(ch*k);
        const ctx=c.getContext("2d");
        if(!ctx)return say("Couldn’t prepare this photo. Try a smaller copy.");
        ctx.imageSmoothingQuality="high";
        ctx.drawImage(next,(w-cw)/2,(h-ch)/2,cw,ch,0,0,c.width,c.height);
        input=c
      }
    }
    image=input;source=null;original=false;
    dispatchEvent(new Event("workshopimage"));
    $("cat").hidden=url===sample;$("privacy").textContent=url===sample?"Pier sample · AI-generated. Your photos stay on this device.":"Your photo stays on this device. Recipes only contain settings.";
    refresh(false,opening)
  }catch(error){
    done();
    if(opening)throw error;
    if(stamp===ticket)say("Couldn’t read the image. Try a JPEG or PNG.")
  }
}
const desk=$("panel");
function choices(parent,key,title,preview=false){
  if(key==="body"&&$("reviews")){
    const heading=item("div",parent,undefined,"galleryShortcut");
    item("h2",heading,title);
    button(heading,"Community cameras",()=>window.openGallery())
  }else item("h2",parent,title);
  const row=item("div",parent,undefined,"grid");
  row.setAttribute("role","group");row.setAttribute("aria-label",title);
  const options=key==="body"&&!model.format.endsWith("-2")?Layout.bodies:key==="flare"?Recipe.flares:Recipe.fields[key].enum;
  if(key==="body")row.classList.add("bodies");
  if(key==="flare"){
    row.id="flareTypes";
    button(row,"Off",()=>{
      if(!model.streak)return;
      snapshot();model.streak=0;$("streak").value=0;$("streak").sync();syncFlare();requestRender()
    })
  }
  for(const v of options){
    const b=button(row,v,()=>{
      if(v===model[key]&&(key!=="flare"||model.streak))return;
      snapshot();
      if(key==="body"&&!Recipe.fields.body.enum.includes(v)||key==="flare")Parts.latest();
      if(key==="body"&&model.parts&&JSON.stringify(model.parts)===JSON.stringify(Layout.standard(model.body)))model.parts=Layout.standard(v);
      model[key]=v;original=false;
      if(panel==="Body")proof=false;
      for(const q of row.children)pressed(q,q===b);
      if(key==="palette")syncColour();
      if(key==="flare"&&!model.streak){model.streak=65;$("streak").value=65;$("streak").sync()}
      if(key==="flare")syncFlare();
      refresh()
    });
    pressed(b,(model[key]??(key==="flare"?"Blue":null))===v);
    if(preview){
      const canvas=document.createElement("canvas");b.prepend(canvas);canvas.setAttribute("aria-hidden","true");
      if(key==="body"){canvas.className="mini";canvas.width=300;canvas.height=198}
      swatchCanvas.push({canvas,key,v})
    }
  }
}
function paints(parent,key,title){
  const head=item("h2",parent,title,"row"),code=item("output",head,model[key].toUpperCase());
  const row=item("div",parent,undefined,"swatches");
  const palette=["#58b4a7","#efadba","#efb531","#f45334","#b4bac3","#f2e9ce","#345586","#25272b"];
  const names=["Sea glass","Bubblegum","Taxi","Tomato","Silver","Vanilla","Cobalt","Graphite"];
  const titleFor=v=>[names[palette.indexOf(v.toLowerCase())],v.toUpperCase()].filter(Boolean).join(" · ");
  code.textContent=titleFor(model[key]);
  function apply(v){
    model[key]=v;code.textContent=titleFor(v);picker.value=v;
    for(const [i,b] of [...row.querySelectorAll("button")].entries())pressed(b,palette[i]===v.toLowerCase());
    proof=false;requestRender()
  }
  palette.forEach((v,i)=>{
    const b=button(row,"",()=>{snapshot();apply(v)});
    b.setAttribute("aria-label",title+" "+names[i]);b.title=names[i];b.style.setProperty("--tone",v);
    pressed(b,model[key].toLowerCase()===v)
  });
  const picker=item("input",row);picker.type="color";picker.value=model[key];
  picker.setAttribute("aria-label","Custom "+title.toLowerCase());picker.title="Custom colour";
  let changing=false;
  picker.oninput=()=>{if(!changing){snapshot();changing=true}apply(picker.value)};
  picker.onchange=picker.onblur=()=>{changing=false};
}
function syncColour(){
  $("darkroom")?.sync();
  for(const key of ["warmth","tint","saturation"]){
    const el=$(key);if(el)(el.closest(".adjustment")||el.parentElement).hidden=model.palette!=="Colour"
  }
}
function syncFlare(){
  const buttons=$("flareTypes")?.children;
  if(buttons)for(const b of buttons)pressed(b,b.textContent===(model.streak?model.flare:"Off"))
}
function knob(key,title,parent=desk){
  const label=item("label",parent,undefined,"row");
  item("span",label,title||key[0].toUpperCase()+key.slice(1));
  const slider=item("input",label);slider.id=key;slider.type="range";
  [slider.min,slider.max]=Recipe.knobs[key]||Recipe.grainKnobs?.[key]||Recipe.darkKnobs[key]||(key==="streak"?[0,100]:[10,100]);if(key==="halation"&&!model.format.endsWith("-2"))slider.max=200;
  slider.value=model[key]??(key==="span"?55:0);
  const display=item("output",label);
  const syncSteps=typeof fineControl==="function"&&fineControl(label,slider,display,label.firstChild.textContent);
  function update(){
    const v=Number(slider.value);display.textContent=(v>0?"+":"")+(key==="exposure"?(v/10).toFixed(1):v);
    slider.setAttribute("aria-valuetext",display.textContent+(key==="exposure"?" stops":""));
    if(syncSteps)syncSteps()
  }
  slider.sync=update;update();
  let moving=false;
  slider.oninput=()=>{
    if(!moving){snapshot();moving=true}
    if(key==="streak"||key==="span")Parts.latest();
    if(key==="halation"&&slider.valueAsNumber>100)Parts.upgrade();
    if(Recipe.darkKnobs[key]&&model.format!==Recipe.darkFormat){
      model=Recipe.withDarkroom(model);$("darkroom").sync()
    }
    model[key]=Number(slider.value);update();if(key==="streak")syncFlare();requestRender(true)
  };
  slider.onchange=slider.onblur=slider.onpointercancel=()=>{moving=false;finishDrag()};
}
function json(){return JSON.stringify(Recipe.check(model))}
// These previews are independent of the active camera. Only develop visible cards,
// one per animation frame, and forget detached canvases on page or tab changes.
const thumbnails=(()=>{
 const waiting=new Map(),visible=new Set();
 let frame=0;
 const observer=typeof IntersectionObserver==="function"&&new IntersectionObserver(entries=>{
   for(const entry of entries){
     if(!waiting.has(entry.target))continue;
     if(entry.isIntersecting)visible.add(entry.target);
     else visible.delete(entry.target)
   }
   schedule()
 },{rootMargin:"64px"});
 function schedule(){if(!frame&&visible.size)frame=requestAnimationFrame(paint)}
 function cancel(c){
   if(observer)observer.unobserve(c);
   waiting.delete(c);visible.delete(c)
 }
 function paint(){
   frame=0;
   if(!visible.size)return;
   if(pendingDraft||queued){schedule();return}
   const c=visible.values().next().value,job=waiting.get(c);
   cancel(c);
   if(job&&c.isConnected&&image){
     if(job.swatch){
       try{if(source)drawSwatch(job.swatch)}finally{schedule()}
       return
     }
     const {recipe:p,limit}=job,print=document.createElement("canvas");
     try{
       develop(print,developSource(image,p.frame,limit),p,false);
       if(c.dataset.print){
         c.width=print.width;c.height=print.height;
         c.getContext("2d").drawImage(print,0,0)
       }else Surface(c,p,print);
       c.dataset.ready="true";
       c.freezeCover?.(c)
     }catch{
       c.replaceWith(document.createTextNode("Preview unavailable"))
     }finally{print.width=print.height=1;schedule()}
   }else schedule()
 }
 function enqueue(c,job){
   waiting.set(c,job);
   // A shelf is paged to nine covers. Paint even the clipped rows, one per frame.
   if(observer&&!c.freezeCover)observer.observe(c);
   else{visible.add(c);schedule()}
 }
 return {add:(c,recipe,limit)=>enqueue(c,{recipe,limit}),swatch:s=>enqueue(s.canvas,{swatch:s}),cancel}
})();
function releaseCanvases(root){
  for(const c of root.querySelectorAll("canvas")){thumbnails.cancel(c);c.width=c.height=1}
}
// Each tab remembers its tool while the editor is open. Changing tools
// never rewrites a recipe or rebuilds inputs under a finger.
const toolsForPanel=$("toolsForPanel"), activeTools=new Map();
function toolGroup(title){
  const section=item("div",desk,undefined,"toolGroup");
  section.id="group"+toolsForPanel.children.length;
  const tab=button(toolsForPanel,title,()=>{if(!blocked())showTool(title)});
  tab.setAttribute("aria-controls",section.id);
  return section
}
function showTool(title,scroll=true){
  const tabs=[...toolsForPanel.children];
  if(!tabs.length)return;
  const selected=tabs.find(b=>b.textContent===title)||tabs[0];
  activeTools.set(panel,selected.textContent);
  for(const b of tabs){
    pressed(b,b===selected);
    $(b.getAttribute("aria-controls")).hidden=b!==selected
  }
  if(scroll){
    Phone.top();
    if(panel==="Lens"&&title==="Glow")Parts.loupe()
  }
}
function controls(){
  if(panel==="Parts"&&model.format.endsWith("-2"))panel="Body";
  if(panel==="Parts")proof=false;
  Parts.clear();releaseCanvases(desk);desk.replaceChildren();swatchCanvas=[];
  toolsForPanel.replaceChildren();toolsForPanel.setAttribute("aria-label",panel+" tools");
  for(const b of $("tabs").children)pressed(b,b.textContent===panel);
  if(panel==="Body"){
    const style=toolGroup("Style");
    const identity=item("div",style,undefined,"identity");
    const label=item("label",identity,"Camera name","label");label.htmlFor="name";
    const name=item("input",identity);name.type="text";name.value=model.name;name.maxLength=44;name.id="name";
    let editing=false;
    name.oninput=()=>{
      if(!editing){snapshot();editing=true}
      model.name=name.value;requestRender();
      say(!name.value.trim()||Array.from(name.value).length>22?"Give your camera a name up to 22 characters.":"")
    };
    name.onblur=()=>{editing=false};
    if(!model.format.endsWith("-2"))Parts.credit(identity);
    choices(style,"body","Body style",true);
    const paint=toolGroup("Paint");
    paints(paint,"shell","Shell");paints(paint,"accent","Shutter");
    const details=toolGroup("Details");
    choices(details,"finish","Finish");choices(details,"shutter","Shutter shape");choices(details,"detail","Markings");
    const starters=toolGroup("Starters");
    item("h2",starters,"Start from a camera");
    item("p",starters,"These replace the body and film. Undo brings yours back.","note");
    const row=item("div",starters,undefined,"grid");
    for(const ex of Recipe.examples){
      const b=button(row,ex.name,()=>switchDesign(ex,true));
      const canvas=item("canvas",b,undefined,"mini");b.prepend(canvas);
      canvas.width=300;canvas.height=198;canvas.setAttribute("aria-hidden","true");
      swatchCanvas.push({canvas,ex})
    }
    button(starters,"Community cameras",()=>window.openGallery())
  }else if(panel==="Parts"){
    Parts.inspector()
  }else if(panel==="Film"){
    const light=toolGroup("Light");
    ["exposure","contrast","shadows","highlights","fade"].forEach(key=>knob(key,null,light));
    item("p",light,"Pinch the print to zoom, then drag to look around. Tap a number to fine-tune it or reset it.","note");
    const colour=toolGroup("Colour");
    choices(colour,"palette","Film",true);
    ["warmth","tint","saturation"].forEach(key=>knob(key,null,colour));
    const grain=toolGroup("Grain");
    if(!model.format.endsWith("-2")){
      grainControls(grain);
      darkroomControls(toolGroup("Darkroom"),colour,grain)
    }else knob("grain",null,grain);
    syncColour()
  }else if(panel==="Lens"){
    if(!model.format.endsWith("-2")){
      const flare=toolGroup("Flare");
      choices(flare,"flare","Anamorphic flare");
      knob("streak","Strength",flare);knob("span","Length",flare);syncFlare();
      item("p",flare,"Bright points cast horizontal streaks. Set strength to zero to turn them off.","note")
    }
    const optics=toolGroup("Glow");
    knob("bloom",null,optics);knob("halation",null,optics);
    item("p",optics,model.format.endsWith("-2")?"Use Versions to unlock the extended halation range.":"Bloom softens light. Halation warms bright edges. Tap the print to inspect a detail.","note");
    Parts.comparison(optics);
    const frame=toolGroup("Frame");
    choices(frame,"frame","Framing");knob("vignette",null,frame)
  }else{
    const overview=toolGroup("Overview");
    const heading=item("h2",overview,model.name,"recipeName");
    if(model.by)item("span",heading,"by "+model.by);
    const specs=item("dl",overview,undefined,"recipeInfo");
    function line(title,...values){
      item("dt",specs,title);item("dd",specs,values.filter(Boolean).join(" · "))
    }
    line("Body",model.body,model.finish,model.frame);
    line("Film",model.palette,model.stock,model.paper);
    line("Grain",model.grain?model.grainStyle||"Classic":"Off",model.grain?model.grain+"%":"");
    line("Flare",model.streak?model.flare+" · "+model.streak+"%":"Off");
    line("Format","Workshop "+model.format.split("-").pop());
    const share=item("div",overview,undefined,"recipeActions");
    button(share,"Share recipe",()=>shareCamera());
    button(share,"Transfer",()=>$("transfer").click());
    item("p",overview,"Sharing sends a picture of your camera and a link with its design and credit. Your photos stay on this device.","note");
    const code=toolGroup("Edit JSON");
    item("p",code,"Edit or paste a recipe, then apply it to preview the camera.","note");
    const area=item("textarea",code);area.value=dirty?draft:JSON.stringify(model,null,2);
    area.spellcheck=false;area.setAttribute("aria-label","Recipe JSON");
    area.oninput=()=>{dirty=true;draft=area.value;say("Apply your edits before saving or switching tabs.")};
    const actions=item("div",code,undefined,"recipeActions");
    button(actions,"Apply recipe",()=>read(area.value)).id="apply";
    button(actions,"Discard edits",()=>{dirty=false;controls();say("")});
    button(code,"Compare versions",()=>$("proofs").click())
  }
  showTool(activeTools.get(panel),false)
}
async function read(str){
  try{
    if(new Blob([str]).size>8192)throw Error("Recipes must fit in 8 KB.");
    const parsed=JSON.parse(str);
    if(parsed?.format==="handmedown-return-1"){
      if(Object.keys(parsed).length!==3||typeof parsed.reason!=="string"||!parsed.reason.trim()||parsed.reason.length>420)
        throw Error("Check the feedback file.");
      const recipe=Recipe.check(parsed.recipe);
      panel="Body";proof=false;if(!await switchDesign(recipe))return;
      $("feedback").hidden=false;$("returned").textContent="Changes requested for "+recipe.name;
      $("reason").textContent=parsed.reason;
      $("dismiss").onclick=()=>{$("feedback").hidden=true};
      say("The review note stays out of your next export.");return
    }
    if(parsed?.format==="handmedown-workshop-preview-1"){
      const {light,colour,texture,name}=parsed;
      if(Object.keys(parsed).length!==5||![light,colour,texture].every(v=>[0,1,2].includes(v)))throw Error("Invalid first workshop recipe.");
      if(!await switchDesign(Recipe.check({...Recipe.examples[0],name,exposure:[0,0,-5][light],warmth:[0,36,-38][light],
        palette:colour===2?"Silver":"Colour",saturation:[-30,22,0][colour],fade:colour===0?36:0,
        grain:texture===2?50:0,bloom:texture===1?72:0,halation:0})))return;
      say("First workshop recipe adapted. The new renderer approximates the old look.");return
    }
    if(!await switchDesign(Recipe.check(parsed)))return;
    say(parsed.format.endsWith("-2")?"Opened a Workshop 3 copy. Compare the old look in Versions.":"Recipe loaded.")
  }catch(e){say(e instanceof SyntaxError?"Check the JSON syntax. Your current camera is unchanged.":e.message)}
}
function blocked(){
  if(dirty){say("Apply or discard your recipe edits first.");return true}
  return false
}
for(const title of ["Body","Parts","Film","Lens","Recipe"]){
  button($("tabs"),title,()=>{
    if(blocked())return;
    if(panel==="Body"){
      const printable=new RegExp(Recipe.fields.name.pattern,"u");
      for(const [id,limit,label] of [["name",22,"camera name"],["by",32,"creator credit"]]){
        const field=$(id);
        if(!field||(id==="by"&&field.value===""))continue;
        if(!printable.test(field.value)||Array.from(field.value).length>limit){
          say("Use up to "+limit+" printable characters for the "+label+".");
          showTool("Style");field.focus();return
        }
      }
    }
    if(title==="Parts"&&model.format.endsWith("-2")){$("proofs").click();return}
    panel=title;proof=title!=="Body"&&title!=="Parts";
    controls();refresh();Phone.top();say("")
  })
}
$("open").onclick=()=>{if(!blocked())$("recipeFile").click()};
let recipeTicket=0;
$("recipeFile").onchange=async function(){
  const f=this.files[0];this.value="";if(!f)return;
  const stamp=++recipeTicket,previous=model,before=JSON.stringify(model);
  if(f.size>8192)return say("Recipes must fit in 8 KB.");
  let str;
  try{str=await f.text()}catch{
    if(stamp===recipeTicket)say("Couldn’t read this file.");
    return
  }
  if(stamp!==recipeTicket||blocked())return;
  if(previous!==model||before!==JSON.stringify(model)){
    say("Camera changed while the file was opening. Open the recipe again to use it.");
    return
  }
  await read(str);
  // File reads can finish after the input event's autosave has already run.
  if(model!==previous&&typeof keepDesign==="function")await keepDesign(true)
};
$("save").onclick=()=>{
  if(blocked())return;
  try{
    const a=document.createElement("a");
    a.href=URL.createObjectURL(new Blob([json()],{type:"application/json"}));
    a.download=(model.name.toLowerCase().replace(/[^a-z0-9]+/g,"-").replace(/^-|-$/g,"")||"my-camera")+".json";
    a.click();setTimeout(()=>URL.revokeObjectURL(a.href),5000);
    say("Open the downloaded recipe here to use this camera again.")
  }catch(e){say(e.message)}
};
$("undo").onclick=()=>{
  if(blocked()||!undo.length)return;
  if(boundaries.has(undo.at(-1)))return switchDesign(undo.at(-1),true,true);
  model=undo.pop();window.benchOpened?.(model,window.benchOriginOf?.(model));
  original=false;controls();refresh();say("")
};
$("reset").onclick=()=>{
  if(blocked())return;
  $("decisionTitle").textContent="Reset this camera?";
  $("decisionCopy").textContent="Start again with Rink Rat 98. Saved cameras and prints stay in your bag and drawer.";
  $("okChoice").disabled=false;
  $("okChoice").textContent="Reset camera";
  $("okChoice").onclick=()=>{$("decision").close();switchDesign(starter(),true)};
  $("decision").showModal();$("cancelChoice").focus()
};
$("pick").onclick=()=>$("imageFile").click();
$("cat").onclick=()=>chooseImage(sample);
$("imageFile").onchange=function(){
  const file=this.files[0];this.value="";if(!file)return;
  if(!["image/jpeg","image/png","image/webp"].includes(file.type)||file.size>25*1024*1024)return say("Choose a JPEG, PNG or WebP up to 25 MB.");
  chooseImage(URL.createObjectURL(file))
};
$("trigger").onclick=()=>{showPrint(true);$("paper").focus({preventScroll:true})};
$("paper").onclick=()=>showPrint(true);
$("camera").onclick=()=>{
 if(panel==="Parts"&&!proof){panel="Body";controls()}
 showPrint(false)
};
$("compare").onclick=()=>{original=!original;refresh()};
// The app supplies the selected camera before we process the sample.

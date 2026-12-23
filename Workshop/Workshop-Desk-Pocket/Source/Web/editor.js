const $=id=>document.getElementById(id);
const sample="assets/pier.png";
const starter=()=>({...Recipe.examples[0],format:"handmedown-workshop-4",parts:Layout.standard("Compact"),by:""});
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
function set(newModel){
  $("feedback").hidden=true;Phone.top();snapshot();model={...newModel};original=false;dirty=false;controls();refresh()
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
function refresh(drag=false){
  if(queued){cancelAnimationFrame(queued);queued=0}
  if(!drag){pendingDraft=false;clearTimeout(settleTimer)}
  $("undo").disabled=!undo.length;
  $("proofs").textContent=model.format.endsWith("-2")?"Versions · v2":"Versions";
  $("compare").textContent=original?"Show my look":"Show original";
  pressed($("compare"),original);pressed($("camera"),!proof);pressed($("paper"),proof);
  $("back").hidden=$("trigger").hidden=proof;
  $("print").hidden=!proof;
  $("caption").textContent=original?"Starting photo":model.name;
  $("hint").textContent=proof?"Switch to Camera to see the finder.":"Press the shutter to see your print.";
  Parts.mode();
  Phone.sync();
  if(!image)return;
  if(!source||source.frame!==model.frame){
    source=developSource(image,model.frame);source.frame=model.frame;
    smaller=null
  }
  $("print").style.setProperty("--print-ratio",source.w/source.h);
  const signature=JSON.stringify([original,model.format.endsWith("-2"),model.palette,
    ...Object.keys(Recipe.knobs).map(k=>model[k]),model.flare,model.streak,model.span,model.grainStyle,model.grainSize,model.roughness,
    ...Object.keys(Recipe.darkDefaults??{}).map(k=>model[k])]);
  if(drag&&!original&&!model.format.endsWith("-2")){
    const draft=source.draft??=developSource(image,model.frame,400);
    // Meter the real lights once. A small highlight must not vanish during a drag.
    if(model.streak&&!draft.lights){
      const lights=source.lights??=Glass.lights(source);
      draft.lights=lights.map(l=>({...l,x:(l.x+.5)*draft.w/source.w-.5,y:(l.y+.5)*draft.h/source.h-.5}))
    }
    develop($("photo"),draft,model,false);
    source.draftShown=true;
    if(!proof)Surface($("back"),model,$("photo"));
    if(panel==="Film"&&typeof grainDetail==="function")grainDetail();
    if(panel==="Lens"&&$("halation")===document.activeElement)Parts.loupe();
    return
  }
  if(source.preview!==signature||source.draftShown){
    develop($("photo"),source,model,original);
    source.draftShown=false;source.preview=signature
  }
  $("print").style.width=({"4:3":"70%","1:1":"55%","2.39:1":"90%"})[model.frame];
  if(panel==="Lens"&&proof)$("hint").textContent="Tap the print to choose a close-up.";
  if(!proof){
    const [x,y,w,h]=Surface($("back"),panel==="Parts"&&!model.parts?{...model,parts:Layout.standard(model.body)}:model,$("photo"));
    Parts.outline();
    Object.assign($("trigger").style,{left:x/12+"%",top:y/7.9+"%",width:w/6+"%",height:2*h/7.9+"%"})
  }
  if(panel==="Lens")Parts.loupe();
  if(panel==="Film"&&typeof grainDetail==="function")grainDetail();
  for(const {canvas,key,v,ex} of swatchCanvas){
    if(ex){
      if(canvas.source!==image){
        thumbnails.add(canvas,ex,320);canvas.source=image
      }
      continue
    }
    const variant={...model,[key]:v};
    if(key==="parts"&&canvas.parentElement.parentElement.hidden)continue;
    if(key==="body"&&!model.parts&&model.format.endsWith("-2")){Surface(canvas,variant,$("photo"));continue}
    if(key==="body"||key==="parts"){
      if(key==="body"&&(!model.parts||JSON.stringify(model.parts)===JSON.stringify(Layout.standard(model.body))))variant.parts=Layout.standard(v);
      Surface(canvas,variant,$("photo"));
    }
    else develop(canvas,smaller??=developSource(image,model.frame,180),variant,false)
  }
}
function chooseImage(url){
  const next=new Image(),stamp=++ticket;
  function done(){if(url!==sample)URL.revokeObjectURL(url)}
  next.onload=()=>{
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
    $("cat").hidden=url===sample;$("privacy").textContent=url===sample?"Pier sample · AI-generated. Your photos stay on this device.":"Your photo stays in this browser. The recipe only stores settings.";
    refresh()
  };
  next.onerror=()=>{done();if(stamp===ticket)say("Couldn’t read the image. Try a JPEG or PNG.")};
  next.src=url
}
const desk=$("panel");
function choices(key,title,preview=false){
  if((key==="body"||key==="palette")&&$("reviews")){
    const heading=item("div",desk,undefined,"galleryShortcut");
    item("h2",heading,title);
    button(heading,"Browse gallery",()=>window.openGallery())
  }else item("h2",desk,title);
  const row=item("div",desk,undefined,"grid");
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
function paints(key,title){
  const head=item("h2",desk,title,"row"),code=item("output",head,model[key].toUpperCase());
  const row=item("div",desk,undefined,"swatches");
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
    const el=$(key);if(el)el.parentElement.hidden=model.palette!=="Colour"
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
  [slider.min,slider.max]=Recipe.knobs[key]||Recipe.grainKnobs?.[key]||Recipe.darkKnobs?.[key]||(key==="streak"?[0,100]:[10,100]);if(key==="halation"&&!model.format.endsWith("-2"))slider.max=200;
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
    if(Recipe.darkKnobs?.[key]&&model.format!==Recipe.darkFormat){
      model=Recipe.withDarkroom(model);$("darkroom").sync()
    }
    model[key]=Number(slider.value);update();if(key==="streak")syncFlare();requestRender(true)
  };
  slider.onchange=slider.onblur=slider.onpointercancel=()=>{moving=false;finishDrag()};
}
function json(){return JSON.stringify(Recipe.check(model),null,2)}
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
   if(pendingDraft){schedule();return}
   const c=visible.values().next().value,job=waiting.get(c);
   cancel(c);
   if(job&&c.isConnected&&image){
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
 function add(c,recipe,limit){
   waiting.set(c,{recipe,limit});
   // A shelf is paged to nine covers. Paint even the clipped rows, one per frame.
   if(observer&&!c.freezeCover)observer.observe(c);
   else{visible.add(c);schedule()}
 }
 return {add,cancel}
})();
function releaseCanvases(root){
  for(const c of root.querySelectorAll("canvas")){thumbnails.cancel(c);c.width=c.height=1}
}
function controls(){
  if(panel==="Parts"&&model.format.endsWith("-2"))panel="Body";
  if(panel==="Parts")proof=false;
  Parts.clear();releaseCanvases(desk);desk.replaceChildren();swatchCanvas=[];
  for(const b of $("tabs").children)pressed(b,b.textContent===panel);
  if(panel==="Body"){
    const label=item("label",desk,"Camera name","label");label.htmlFor="name";
    const name=item("input",desk);name.type="text";name.value=model.name;name.maxLength=44;name.id="name";
    let editing=false;
    name.oninput=()=>{
      if(!editing){snapshot();editing=true}
      model.name=name.value;requestRender();
      say(!name.value.trim()||Array.from(name.value).length>22?"Give your camera a name up to 22 characters.":"")
    };
    name.onblur=()=>{editing=false};
    if(!model.format.endsWith("-2"))Parts.credit();
    choices("body","Body style",true);paints("shell","Shell");paints("accent","Shutter");
    choices("finish","Finish");choices("shutter","Shutter shape");choices("detail","Markings");
  }else if(panel==="Parts"){
    Parts.inspector()
  }else if(panel==="Film"){
    choices("palette","Film",true);
    if(typeof darkroomControls==="function"&&!model.format.endsWith("-2"))darkroomControls();
    item("h2",desk,"Light");
    ["exposure","contrast","shadows","highlights","fade"].forEach(key=>knob(key));
    ["warmth","tint","saturation"].forEach(key=>knob(key));syncColour();
    item("p",desk,"Exposure runs from −2 to +2 stops. Try lifting shadows on a backlit portrait.","note");
    if(typeof grainControls==="function"&&!model.format.endsWith("-2"))grainControls();
    else knob("grain")
  }else if(panel==="Lens"){
    if(!model.format.endsWith("-2")){
      choices("flare","Anamorphic flare");knob("streak","Strength");knob("span","Length");syncFlare();
      item("p",desk,"Bright points cast horizontal streaks. Set strength to zero to turn them off.","note")
    }
    choices("frame","Framing");["bloom","halation","vignette"].forEach(key=>knob(key));
    item("p",desk,model.format.endsWith("-2")?"Use Versions to unlock the extended halation range.":"Bloom softens light. Halation warms bright edges on colour film. Push past 100 for a wider glow.","note");
    Parts.comparison();
    item("h2",desk,"Try a complete camera");
    const row=item("div",desk,undefined,"grid");
    for(const ex of Recipe.examples){
      const b=button(row,ex.name,()=>openDesign(ex));
      const canvas=document.createElement("canvas");
      canvas.className="mini";canvas.width=300;canvas.height=198;
      canvas.setAttribute("aria-hidden","true");b.prepend(canvas);
      swatchCanvas.push({canvas,ex})
    }
    item("p",desk,"Each example replaces the body and look. Undo brings yours back.","note")
  }else{
    item("h2",desk,"Camera recipe");
    button(desk,"Compare versions",()=>$("proofs").click()).className="phone";
    item("p",desk,"Edit the settings here or paste a recipe from a contributor or coding assistant. Apply to preview it. Only the fields in the workshop format are accepted.","note");
    const area=item("textarea",desk);area.value=dirty?draft:JSON.stringify(model,null,2);
    area.spellcheck=false;area.setAttribute("aria-label","Recipe JSON");
    area.oninput=()=>{dirty=true;draft=area.value;say("Apply your edits before saving or switching tabs.")};
    button(desk,"Apply recipe",()=>read(area.value)).id="apply";
    button(desk,"Discard edits",()=>{dirty=false;controls();say("")});
    item("p",desk,"The file contains the name, credit, layout and settings. It never includes the preview photo. This prototype has no public submission service.","note")
  }
}
// A different camera on the bench. The bag has to know which one is being changed.
function openDesign(p){set(p);window.benchOpened?.(p)}
function read(str){
  try{
    if(new Blob([str]).size>8192)throw Error("Recipes must fit in 8 KB.");
    const parsed=JSON.parse(str);
    if(parsed?.format==="handmedown-return-1"){
      if(Object.keys(parsed).length!==3||typeof parsed.reason!=="string"||!parsed.reason.trim()||parsed.reason.length>420)
        throw Error("Check the feedback file.");
      const recipe=Recipe.check(parsed.recipe);
      panel="Body";proof=false;openDesign(recipe);
      $("feedback").hidden=false;$("returned").textContent="Changes requested for "+recipe.name;
      $("reason").textContent=parsed.reason;
      $("dismiss").onclick=()=>{$("feedback").hidden=true};
      say("The review note stays out of your next export.");return
    }
    if(parsed?.format==="handmedown-workshop-preview-1"){
      const {light,colour,texture,name}=parsed;
      if(Object.keys(parsed).length!==5||![light,colour,texture].every(v=>[0,1,2].includes(v)))throw Error("Invalid first workshop recipe.");
      openDesign(Recipe.check({...Recipe.examples[0],name,exposure:[0,0,-5][light],warmth:[0,36,-38][light],
        palette:colour===2?"Silver":"Colour",saturation:[-30,22,0][colour],fade:colour===0?36:0,
        grain:texture===2?50:0,bloom:texture===1?72:0,halation:0}));
      say("First workshop recipe adapted. The new renderer approximates the old look.");return
    }
    openDesign(Recipe.check(parsed));say("Recipe loaded.")
  }catch(e){say(e instanceof SyntaxError?"Check the JSON syntax. Your current camera is unchanged.":e.message)}
}
function blocked(){
  if(dirty){say("Apply or discard your recipe edits first.");return true}
  return false
}
for(const title of ["Body","Parts","Film","Lens","Recipe"]){
  button($("tabs"),title,()=>{
    if(blocked())return;
    if(title==="Parts"&&model.format.endsWith("-2")){$("proofs").click();return}
    panel=title;if(title==="Lens"||title==="Film")proof=true;if(title==="Body"||title==="Parts")proof=false;
    controls();refresh();Phone.top();say("")
  })
}
$("open").onclick=()=>{if(!blocked())$("recipeFile").click()};
$("recipeFile").onchange=async function(){
  const f=this.files[0];this.value="";if(!f)return;
  if(f.size>8192)return say("Recipes must fit in 8 KB.");
  try{const str=await f.text();if(!blocked())read(str)}catch{say("Couldn’t read this file.")}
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
  model=undo.pop();window.benchOpened?.(model,window.benchOriginOf?.(model));
  original=false;controls();refresh();say("")
};
$("reset").onclick=()=>{if(!blocked())openDesign(starter())};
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
controls();chooseImage(sample);document.fonts.ready.then(refresh);

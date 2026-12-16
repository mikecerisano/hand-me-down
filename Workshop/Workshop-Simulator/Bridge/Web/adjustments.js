// Tap a slider's value for precise one-step changes and a neutral setting.
// Use the slider's existing events for rendering, format upgrades and Undo.
function fineControl(row,slider,display,title){
  const group=document.createElement("div");
  group.className="adjustment";
  row.before(group);
  group.append(row);
  const value=button(group,"",()=>expand(tray.hidden));
  value.className="amount";
  value.title="Fine tune "+title.toLowerCase();
  value.setAttribute("aria-controls","fine-"+slider.id);
  const tray=item("div",group,undefined,"fineSteps");
  tray.id="fine-"+slider.id;
  value.append(display);
  function expand(on){
    if(on){
      for(const other of document.querySelectorAll('.amount[aria-expanded="true"]')){
        other.setAttribute("aria-expanded","false");
        document.getElementById(other.getAttribute("aria-controls")).hidden=true
      }
    }
    tray.hidden=!on;
    value.setAttribute("aria-expanded",String(on));
    if(on)tray.scrollIntoView({block:"nearest"})
  }
  function change(next){
    const previous=slider.value;
    slider.value=next;
    if(previous===slider.value)return;
    slider.dispatchEvent(new Event("input",{bubbles:true}));
    slider.dispatchEvent(new Event("change",{bubbles:true}))
  }
  const normal=slider.id==="span"?55:0;
  const minus=button(tray,"−",()=>change(slider.valueAsNumber-1));
  minus.setAttribute("aria-label","Decrease "+title);
  const center=button(tray,"Reset to "+normal,()=>change(normal));
  const plus=button(tray,"+",()=>change(slider.valueAsNumber+1));
  plus.setAttribute("aria-label","Increase "+title);
  const close=()=>{expand(false);value.focus({preventScroll:true})};
  button(tray,"Done",close);
  group.onkeydown=e=>{if(e.key==="Escape"&&!tray.hidden){e.stopPropagation();close()}};
  expand(false);
  return ()=>{
    value.setAttribute("aria-label","Fine tune "+title+", "+slider.getAttribute("aria-valuetext"));
    minus.disabled=slider.value===slider.min;
    center.disabled=slider.valueAsNumber===normal;
    plus.disabled=slider.value===slider.max
  }
}

// Expose the real grain at print scale. The eight little step wedges are
// crops from the renderer, shared across redraws and independent of user photos.
const grainSamples=new Map();
function grainSample(style){
  if(!grainSamples.has(style)){
    const w=1000,h=26,data=new Uint8ClampedArray(w*h*4);
    for(let i=0;i<w*h;i++){
      const grey=58+Math.min(144,(i%w)*2);
      data.fill(grey,4*i,4*i+3);data[4*i+3]=255
    }
    const p=Recipe.withGrain({...Recipe.examples[0],grain:94,contrast:0,fade:0,vignette:0,
      saturation:0,shadows:0,highlights:0,bloom:0,halation:0},style);
    const tile=new ImageData(72,h);
    PrintEngine.render({w,h,pixels:{data}},p,tile.data,{x:0,y:0,w:72,h});
    grainSamples.set(style,tile)
  }
  return grainSamples.get(style)
}
function grainControls(){
  const classic="Classic";
  item("h2",desk,"Grain");
  const row=item("div",desk,undefined,"grid grainTypes");
  row.setAttribute("role","group");row.setAttribute("aria-label","Grain style");
  for(const style of [null,...Recipe.grains]){
    const label=style||classic;
    const b=button(row,label==="Medium format"?"Medium":label,()=>{
      if(style===(model.grainStyle??null))return;
      snapshot();
      model=Recipe.withGrain(model,style);
      if(!model.grain&&style)model.grain=35;
      sync();requestRender()
    });
    b.dataset.style=label;
    b.setAttribute("aria-label",label);
    const c=document.createElement("canvas");
    const tile=grainSample(style);
    c.width=tile.width;c.height=tile.height;
    c.setAttribute("aria-hidden","true");
    c.getContext("2d").putImageData(tile,0,0);
    b.prepend(c)
  }
  const preview=item("canvas",desk,undefined,"grainDetail");
  preview.id="grainDetail";preview.width=184;preview.height=40;
  preview.setAttribute("aria-label","Enlarged detail of your print");
  $("photo").onclick=e=>{
    if(panel!=="Film"||!source)return;
    // Local coordinates account for the tilt of the paper.
    source.focus=[e.offsetX/e.currentTarget.clientWidth,e.offsetY/e.currentTarget.clientHeight];
    grainDetail()
  };
  knob("grain","Amount");
  knob("grainSize","Size");knob("roughness","Roughness");
  const note=item("p",desk,"","note");
  const tips={
    "Medium format":"Medium format keeps skies and skin smooth.",
    "35mm":"Fine, even grain for everyday prints.",
    "16mm":"Soft clusters with a little bite.",
    "Super 8":"Big, loose clusters like a home movie.",
    Pushed:"Rougher shadows with a lighter touch on highlights.",
    Silver:"Crisp flecks that keep the colours of your film.",
    Digital:"Colour noise in the shadows on colour film."
  };
  function sync(){
    for(const b of row.children)pressed(b,b.dataset.style===(model.grainStyle||classic));
    for(const key of ["grain","grainSize","roughness"]){
      const slider=$(key);
      slider.closest(".adjustment").hidden=key!=="grain"&&!model.grainStyle;
      slider.value=model[key]??0;slider.sync()
    }
    note.textContent=model.grainStyle?tips[model.grainStyle]+" Tap the print for a close-up. Choose Classic to share with older builds.":"Classic keeps the original Workshop texture. Pick a different style to adjust size and roughness."
  }
  sync()
}
function grainDetail(){
  const out=$("grainDetail"),photo=$("photo");
  if(!out||!source)return;
  const [x,y]=source.focus||[.5,.5];
  const scale=photo.width/source.w,w=out.width*scale,h=out.height*scale;
  out.getContext("2d").drawImage(photo,Math.min(photo.width-w,Math.max(0,x*photo.width-w/2)),
    Math.min(photo.height-h,Math.max(0,y*photo.height-h/2)),w,h,0,0,out.width,out.height)
}

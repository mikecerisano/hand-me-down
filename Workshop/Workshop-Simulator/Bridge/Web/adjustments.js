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
function grainControls(parent=desk){
  const classic="Classic";
  item("h2",parent,"Grain");
  const row=item("div",parent,undefined,"grid grainTypes");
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
  const preview=item("canvas",parent,undefined,"grainDetail");
  preview.id="grainDetail";preview.width=184;preview.height=40;
  preview.setAttribute("aria-label","Enlarged detail of your print");
  $("photo").onclick=e=>{
    if(panel!=="Film"||!source)return;
    // The site tilts its paper. The app pans and scales the canvas.
    const r=e.currentTarget.getBoundingClientRect();
    source.focus=parent===desk?[e.offsetX/e.currentTarget.clientWidth,e.offsetY/e.currentTarget.clientHeight]:
      [(e.clientX-r.left)/r.width,(e.clientY-r.top)/r.height];
    grainDetail()
  };
  knob("grain","Amount",parent);
  knob("grainSize","Size",parent);knob("roughness","Roughness",parent);
  const note=item("p",parent,"","note");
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
    note.textContent=model.grainStyle?tips[model.grainStyle]+" Tap the print for a close-up. Choose Classic for the original grain.":"Classic keeps the original Workshop texture. Pick a different style to adjust size and roughness."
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

// A disclosure is free to explore. Only a real adjustment upgrades the recipe.
function darkroomControls(parent=desk,colour,grain){
  const card=item(parent===desk?"details":"div",parent,undefined,"darkroom");
  card.id="darkroom";
  const heading=item(parent===desk?"summary":"div",card,"Darkroom");
  if(parent!==desk)heading.hidden=true;
  const tag=item("span",heading);
  const reset=button(card,colour?"Reset all advanced settings":"Reset Darkroom",()=>{
    snapshot();model=Recipe.withoutDarkroom(model);
    for(const key of Object.keys(Recipe.darkKnobs)){const slider=$(key);slider.value=0;slider.sync()}
    card.sync();requestRender()
  });
  const groups={};
  const descriptions={
    stock:{Neutral:"Start with the colours in the scene.",Portrait:"Gentle contrast, brighter reds and deeper foliage.",
      Tungsten:"Cool shadows with warm pools of light.",Chrome:"Rich colour, stronger contrast and darker skies."},
    paper:{Neutral:"Keep the negative’s full tonal range.",Matte:"Open shadows and softer whites.",
      Gloss:"Deep blacks with crisp separation.",Newsprint:"Faded inks on soft grey paper."},
    filter:{Clear:"Natural monochrome brightness.",Yellow:"A little more separation between clouds and sky.",
      Red:"Dark skies and luminous reds.",Green:"Light foliage and darker reds."}
  };
  function choicesFor(key,title,into=card){
    const group=item("div",into);
    item("h2",group,title);
    const row=item("div",group,undefined,"grid");
    row.setAttribute("role","group");row.setAttribute("aria-label",title);
    for(const value of Recipe.darkChoices[key]){
      button(row,value,()=>{
        if((model[key]??Recipe.darkDefaults[key])===value)return;
        snapshot();model=Recipe.withDarkroom(model);model[key]=value;
        card.sync();requestRender()
      })
    }
    groups[key]={group,row,note:item("p",group,"","note")}
  }
  choicesFor("stock","Stock");
  choicesFor("paper","Print paper");
  const tones=colour?item("div",colour,undefined,"darkroom"):card;
  choicesFor("filter","Monochrome filter",tones);
  function section(title,into=card){
    const group=item(parent===desk?"div":"details",into);
    item(parent===desk?"h2":"summary",group,title);
    return group
  }
  const split=section("Split toning",tones);
  item("p",split,"Left cools the print. Right warms it.","note");
  knob("lowTone","Shadows",split);knob("highTone","Lights",split);
  const brightness=section("Colour brightness",tones);
  item("p",brightness,"Darken or lift one colour family. Try the trees and sky in daylight.","note");
  knob("reds","Reds",brightness);knob("foliage","Greens",brightness);knob("sky","Blues",brightness);
  const process=section("Development");
  item("p",process,"Pull for softness or push for contrast. Toe shapes the blacks. Roll-off softens bright light.","note");
  knob("development","Pull / push",process);knob("toe","Toe",process);knob("rolloff","Roll-off",process);
  item("p",grain||process,"With grain on, move left for more in the lights or right for more in the shadows.","note");
  knob("grainBias","Grain bias",grain||process);
  const version=item("p",card,colour?
    "To share with versions before Workshop 7, reset stock, paper, development, monochrome filter, split toning, colour brightness and grain bias.":
    "Darkroom changes need Workshop 7. Reset here to share with earlier versions.","note");
  card.append(reset);
  card.sync=()=>{
    reset.hidden=model.format!==Recipe.darkFormat;
    version.hidden=reset.hidden;
    tag.textContent=reset.hidden?"Stock & paper":model.stock+" · "+model.paper;
    split.hidden=model.palette!=="Colour";
    groups.filter.group.hidden=!split.hidden;
    for(const [key,{row,note}] of Object.entries(groups)){
      const value=model[key]??Recipe.darkDefaults[key];
      for(const b of row.children)pressed(b,b.textContent===value);
      note.textContent=key==="stock"&&value==="Tungsten"&&split.hidden?
        "Brighter blues and deeper reds under a monochrome print.":descriptions[key][value]
    }
  };
  card.sync()
}

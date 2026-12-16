const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const check=(ok,msg)=>{if(!ok)throw Error(msg)};
async function until(fn,msg){
 for(let i=0;i<55;i++){if(fn())return;await wait(55)}
 throw Error("Timed out on "+msg+" / "+$('rollStatus').textContent+" / "+$('msg').textContent);
}
function tap(name){
 const b=[...document.querySelectorAll('button')].find(b=>b.textContent===name);
 check(b,"Missing "+name);b.click()
}
function change(id,v){
 const el=$(id);el.value=v;el.dispatchEvent(new Event('input'));el.dispatchEvent(new Event('change'))
}
function hash(id){
 const c=$(id),data=c.getContext("2d").getImageData(0,0,c.width,c.height).data;
 let h=53;for(let i=0;i<data.length;i+=47)h=(Math.imul(h,73)+data[i])>>>0;
 return h
}
async function exact(){
 await until(()=>$('rollStatus').textContent.includes('match exactly'),"Swift comparison");
 check(document.querySelector('#engines [aria-pressed=true]').textContent==="Swift","Swift is not selected");
 const current=hash('large');tap("Workshop");check(hash("large")===current,"browser differs");
 tap("Original");check(hash("large")!==current,"original not distinct");
 tap("Swift");
 return current
}
if(test==="start"){
 await document.fonts.ready;
 await until(()=>typeof source!=="undefined"&&source?.w>0,"First photo");
 check(!!window.webkit.messageHandlers.workshop,"bridge");
 check(approvedSamples.length===8,"expected samples");
 return "WebKit loaded the original photo and camera"
}
if(test==="custom"){
 tap("Body");$('reset').click();change('name','Blue Hour 35');change('by','Bluebird');tap("Rangefinder");tap("Aluminium");tap("Tape");
 tap("Film");change("shadows",37);change("highlights",-41);change("grain",51);change("warmth",-22);
 tap("Lens");change("halation",66);tap("2.39:1");await wait(100);
 window.golden=json();window.webhash=hash('photo');
 $('save').click();await until(()=>$('msg').textContent.includes('saved'),"recipe save");
 return "Saved custom recipe"
}
if(test==="bag"){
 $("addBag").click();await until(()=>$("bagOpen").textContent.includes("(1)"),"private save");
 $("bagOpen").click();
 await wait(120);
 $("catalog").click();
 for(let i=0;i<2;i++){
   $("shelf").children[i].querySelectorAll("button")[2].click();
   await until(()=>$("bagOpen").textContent.includes("("+String(i+2)+")"),"sample save");
 }
 tap("My cameras");check($("shelf").children.length===3,"private bag count");
 return "Added two samples and a custom camera"
}
if(test==="library"){
 const mycard=()=>[...$("shelf").children].find(c=>c.querySelector("h3").textContent==="Blue Hour 35");
 const native=window.webkit.messageHandlers.workshop;
 const reload=async()=>JSON.parse(await native.postMessage({action:"list"})).rows;
 const rows=await reload();check(rows.length===3,"saved count");
 const reviewed=rows.find(r=>r.recipe.name==="Blue Hour 35");
 check(JSON.stringify(Recipe.check(reviewed.recipe),null,2)===window.golden,"changed payload");
 mycard().querySelector("button").click();check(window.webhash===hash("photo"),"bag render");
 $("addBag").click();await wait(180);check((await reload()).length===3,"duplicate add");
 $("bagOpen").click();await wait(180);
 mycard().querySelectorAll('button')[2].click();
 check($("decision").open&&$("decisionCopy").textContent.includes("Nothing will be posted"),"submission notice");
 $("cancelChoice").click();
 mycard().querySelectorAll('button')[3].click();$("cancelChoice").click();
 check((await reload()).length===3,"cancel removal");
 $("catalog").click();return "Verified recipe, saved render, duplicate add and both cancel actions"
}
if(test==="roll"){
 $("bagDone").click();
 $('rollOpen').click();await exact();
 check(hash('large')===window.webhash,"preview changed");
 check($('large').height===418,"scope ratio");
 for(let i=1;i<4;i++){$('strip').children[i].click();await exact()}
 $('saveProof').click();await until(()=>$('saveNote').textContent.includes('saved'),"PNG export");
 return "Four widescreen comparisons and PNG export"
}
if(test==="check"){
 $('rollDone').click();await wait(50);
 $('reset').click();check(json()!==window.golden,"reset");
 read(window.golden);check(json()===window.golden&&hash('photo')===window.webhash,"recipe restoration");
 $('rollOpen').click();$('rollDone').click();tap('Lens');tap('Sunroom');
 $('rollOpen').click();await exact();check($('large').height===1000,"stale proof");
 for(let i=1;i<4;i++){$('strip').children[i].click();await exact()}
 $('strip').children[1].click();return "Restore, immediate close and square print"
}
if(test==="reopen"){
 $('rollDone').click();await wait(60);$('reset').click();
 const c=document.createElement("canvas");c.width=310;c.height=230;
 const g=c.getContext("2d");g.fillStyle="#cd7345";g.fillRect(0,0,c.width,c.height);g.fillStyle="#fff";g.fillRect(75,60,140,38);
 const blob=await new Promise(r=>c.toBlob(r)),files=new DataTransfer();
 files.items.add(new File([blob],"still.png",{type:"image/png"}));
 $('imageFile').files=files.files;$('imageFile').onchange();
 await until(()=>!$("cat").hidden,"custom image");
 $('rollOpen').click();await exact();
 check($("strip").children.length===5&&$("large").height===750,"custom frame");
 for(let i=1;i<5;i++){$("strip").children[i].click();await exact()}
 $("strip").children[1].click();return "Own photo, studio, inside and night"
}
if(test==="complete"){
 $("rollDone").click();await wait(60);$("cat").click();await until(()=>$("cat").hidden,"restore sample");
 tap("Recipe");const area=document.querySelector("textarea");
 area.value="{";area.dispatchEvent(new Event("input"));$("rollOpen").click();check(!$("roll").open,"dirty draft opened");
 tap("Discard edits");
 const {parts,by,flare,span,streak,...base}=JSON.parse(window.golden);read(JSON.stringify({...base,format:'handmedown-workshop-2'}));$("rollOpen").click();check($("pair").open&&!$("roll").open,"legacy");
 $("convert").click();check(model.format.endsWith('-3')&&hash('photo')===window.webhash,'conversion');read(window.golden);
 const native=window.webkit.messageHandlers.workshop;
 let blocked=0;
 for (const payload of [{action:"render",recipe:window.golden,bytes:"xx"},{action:"render",recipe:"{}"},{action:"recipe",recipe:window.golden}]){
   try{await native.postMessage(payload)}catch{blocked++}
 }
 check(blocked===3,"bad input or duplicate save accepted");
 return "Dirty draft, version 2, invalid data and overwrite rejection"
}
if(test==="layout"){
 tap("Parts");tap("Scope");tap("+ Play");
 check(model.parts.some(v=>v.kind==="Play"),"add button");
 $("removePart").click();check(!model.parts.some(v=>v.kind==="Play"),"remove play");
 $("partName").value=1;$("partName").onchange();
 change("partSize",109);check(model.parts[1].size===109,"resize");
 const before=json();$("back").dispatchEvent(new KeyboardEvent('keydown',{key:"ArrowLeft"}));
 check(json()!==before,"move");$("undo").click();check(json()===before,"undo");
 return "Layout, part tray, keyboard and scale"
}
if(test==="lens"){
 tap("Lens");tap("4:3");change("halation",0);refresh();
 check(hash("without")===hash("with"),"zero mismatch");change("halation",200);refresh();
 check(hash("without")!==hash("with"),"no difference");
 const pixels=id=>$(id).getContext("2d").getImageData(0,0,390,300).data;
 let a=pixels("without"),b=pixels("with"),delta=0,peak=0;
 for(let j=0;j<a.length;j+=4){delta+=Number(b[j]-a[j]>=10);peak=Math.max(peak,b[j]-a[j])}
 check(peak>60&&delta>15000,"halo too weak");
 $("rollOpen").click();await exact();$("rollDone").click();
 return "Red +10/255 or more at "+delta+" of 117000 crop pixels. Peak +"+peak
}
if(test==="finder"){
 tap("Parts");tap("Scope");
 $("partName").value=0;$("partName").onchange();tap("Square finder");
 check(model.parts[0].shape==="Square","finder shape");
 tap("Wide finder");$("match").click();check(model.frame==="2.39:1","match scope to finder");check(model.parts[0].shape==="Wide","scope shape");
 const native=window.webkit.messageHandlers.workshop;
 let rejected=0;
 for(const bad of [{shape:"Super"},{x:0},{kind:"Shutter"},{size:400},{size:92.5},{size:true},{file:"not supported"}]){
  const camera=JSON.parse(json());Object.assign(camera.parts[0],bad);
  try{await native.postMessage({action:"add",recipe:JSON.stringify(camera)})}catch{rejected++}
 }
 check(rejected===7,"native accepted invalid geometry");
 const data=json();
 await native.postMessage({action:"add",recipe:data});
 const copy=JSON.parse(await native.postMessage({action:"list"})).rows[0].recipe;
 check(JSON.stringify(Recipe.check(copy),null,2)===data,"finder failed to persist");
 await native.postMessage({action:"remove",recipe:data});
 return "3 finder formats, native persistence and 7 rejected imports"
}
if(test==="bodies"){
 tap("Body");$("reset").click();
 const native=window.webkit.messageHandlers.workshop;
 for(const name of Layout.bodies.slice(3)){
   tap(name);check(model.body===name,"body "+name);
   const camera=json();
   await native.postMessage({action:"add",recipe:camera});
   await native.postMessage({action:"remove",recipe:camera})
 }
 tap("Cinema");
 for(const {recipe} of approvedSamples){
   const data=JSON.stringify(Recipe.check(recipe));
   await native.postMessage({action:"add",recipe:data});
   await native.postMessage({action:"remove",recipe:data})
 }
 return "All body styles and eight samples in both validators"
}
if(test==="flare"){
 tap("Lens");tap("2.39:1");change("halation",38);refresh();
 const base=hash("photo");
 for(const tone of ["Amber","White","Blue"]){
  tap(tone);change("streak",89);change("span",78);refresh();
  check(hash("photo")!==base,"missing flare");
  $("rollOpen").click();await exact();$("rollDone").click();await wait(30)
 }
 const text=json();change("streak",0);refresh();
 check(hash("photo")===base,"strength zero changed output");
 read(text);check(json()===text,"flare recipe roundtrip");return "Flare tints, zero and reload"
}

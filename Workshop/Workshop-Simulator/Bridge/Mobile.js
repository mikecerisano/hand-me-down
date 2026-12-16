const mobile=window.webkit.messageHandlers.workshop;
const post=(action,data={})=>mobile.postMessage({action,...data});
$("cancelLoad").onclick=()=>post("leave");
const backToBag=button(document.querySelector("header"),"‹ Bag",()=>exitWorkshop("leave"));
backToBag.id="returnBag";document.querySelector("header").prepend(backToBag);
const test=button(document.querySelector("header .actions"),"Try",()=>shootCamera());
test.id="testCamera";$("addBag").before(test);
const booth=item("section",document.body);booth.id="booth";booth.hidden=true;
booth.innerHTML='<div class="rail"><button id="exitCamera">‹ Edit</button><strong id="cameraTitle"></strong><button id="liveCamera">Camera</button><button id="reviewCamera">Submit</button></div><div id="mount"><figure id="proofCard" hidden tabindex="-1" aria-label="Your finished print"><canvas id="shot"></canvas><figcaption></figcaption></figure></div><div class="rail"><button id="scene">Scene</button><span id="shotMsg" role="status"></span><button id="drawerExit">Drawer ›</button></div>';
const cameraStage=document.querySelector(".stage"),home=cameraStage.parentNode;
let locked=false,chosenScene=0;
const statusLine=t=>$("shotMsg").textContent=t;
function waitBusy(on){
 locked=on;
 for(const el of booth.querySelectorAll("button"))el.disabled=on
}
function shootCamera(){
 if(blocked()||!source)return;
 if(model.format.endsWith("-2"))return $("proofs").click();
 try{Recipe.check(model)}catch(e){say(e.message);return}
 Phone.top();clearTimeout(settleTimer);pendingDraft=false;
 document.body.classList.add("shooting");
 panel="Body";proof=false;original=false;
 refresh();
 $("mount").append(cameraStage);
 sampleButtons();
 $("cameraTitle").textContent=model.name;
 $("trigger").setAttribute("aria-label","Take sample photo with "+model.name);
 $("proofCard").hidden=true;cameraStage.hidden=false;
 post("dark");booth.hidden=false;
 $("scene").textContent="Scene";statusLine("Sample · Nothing saved");
 $("trigger").focus({preventScroll:true})
}
function backToEditor(){
 $("back").flashOn=false;
 for(const part of cameraStage.querySelectorAll(".samplePart"))part.remove();
 home.insertBefore(cameraStage,$("hint"));cameraStage.hidden=false;
 post("light");booth.hidden=true;document.body.classList.remove("shooting");
 $("trigger").setAttribute("aria-label","Press shutter to see print");
 $("shot").width=$("shot").height=1;
 controls();refresh();test.focus({preventScroll:true})
}
$("exitCamera").onclick=backToEditor;
$("reviewCamera").onclick=()=>requestReview(model);
$("drawerExit").onclick=()=>exitWorkshop("drawer");
const scenes=[sample,"assets/neon.jpg","assets/pub.jpg","assets/dogs.jpg"];
$("scene").onclick=async()=>{
 if(locked)return;
 if(!$("proofCard").hidden){
   cameraStage.hidden=false;$("proofCard").hidden=true;$("scene").textContent="Scene";statusLine("Sample · Nothing saved");$("trigger").focus();return
 }
 waitBusy(true);statusLine("Loading…");
 try{
   const idx=(chosenScene+1)%scenes.length;
   const next=new Image();next.src=await bundledImage(scenes[idx]);await next.decode();
   chosenScene=idx;ticket++;image=next;source=null;original=false;
   $("cat").hidden=idx===0;$("privacy").textContent="Workshop sample · Photos stay on this device.";
   dispatchEvent(new Event("workshopimage"));refresh();drawSample();statusLine(["Pier","Night","Pub","Studio"][idx]+" · Tap the shutter")
 }catch{statusLine("Couldn’t load scene.")}
 finally{waitBusy(false)}
};
// These are temporary controls over the sample. Never send photo pixels to the drawer.
let demo;
function drawSample(){
 const photo=$("photo"),shot=$("shot");
 shot.width=photo.width;shot.height=photo.height;
 const ctx=shot.getContext("2d"),w=shot.width,h=shot.height;
 ctx.save();
 if(demo.Flip){ctx.translate(w,0);ctx.scale(-1,1)}
 const z=demo.zoom;
 ctx.drawImage(photo,w*(1-1/z)/2,h*(1-1/z)/2,w/z,h/z,0,0,w,h);
 ctx.restore();
 if(demo.Flash){ctx.fillStyle="#ffe3ab44";ctx.fillRect(0,0,w,h)}
 $("back").flashOn=!!demo.Flash;
 if(!demo.Grid){Surface($("back"),model,shot);return}
 // Keep guide lines off the proof.
 const guide=document.createElement("canvas");
 guide.width=w;guide.height=h;
 const g=guide.getContext("2d");
 g.drawImage(shot,0,0);g.fillStyle="#ffffffa6";
 for(const n of [1,2]){g.fillRect(n*w/3,0,3,h);g.fillRect(0,n*h/3,w,3)}
 Surface($("back"),model,guide);
 guide.width=guide.height=1
}
function sampleButtons(){
 demo={zoom:1};
 const {parts=[]}=Recipe.withLayout(model);
 for(const part of parts){
   const {kind,x,y,size}=part;
   if(kind==="Flashbulb"&&parts.some(p=>p.kind==="Flash"))continue;
   if(!["Flash","Flashbulb","Grid","Timer","Play","Zoom","Flip","Record","Focus"].includes(kind))continue;
   const [w,h]=Layout.specs[kind].map(v=>v*size/100);
   for(const id of kind==="Zoom"?["Wide","Tele"]:[kind==="Flashbulb"?"Flash":kind]){
     const b=button(cameraStage,"",()=>{
       if(locked)return;
       if(id==="Play")return $("trigger").click();
       if(id==="Record")return statusLine("Still photos only · Tap the shutter");
       if(id==="Focus")return statusLine("Use Camera for focus lock");
       if(id==="Wide"||id==="Tele"){
         demo.zoom=Math.max(1,Math.min(4,demo.zoom+(id==="Wide"?-.5:.5)));
         statusLine(demo.zoom+"× zoom")
       }else{
         demo[id]=!demo[id];pressed(b,demo[id]);
         const label=({Flip:"Mirror sample",Timer:"3 second timer",Flash:"Sample flash"})[id]||id;
         statusLine(label+(demo[id]?" on":" off"))
       }
       drawSample()
     });
     b.className="samplePart"+(id==="Flash"?" flashSwitch":"");
     b.setAttribute("aria-label","Sample "+id);
     Object.assign(b.style,{left:(x+(id==="Wide"?-w/2:id==="Tele"?w/2:0))/12+"%",
       top:y/7.9+"%",width:w/(kind==="Zoom"?12:6)+"%",height:h/3.95+"%"})
   }
 }
}
const oldTrigger=$("trigger").onclick;
$("trigger").onclick=async()=>{
 if(booth.hidden)return oldTrigger();
 if(locked||!$("proofCard").hidden)return;
 waitBusy(true);
 try{
   if(demo.Timer)for(let i=3;i>0;i--){
     statusLine("Sample in "+i);
     await new Promise(r=>setTimeout(r,1000))
   }
   drawSample();
   $("proofCard").querySelector("figcaption").textContent=model.name;
   cameraStage.hidden=true;$("proofCard").hidden=false;
   $("scene").textContent="Again";statusLine("Preview only · Not saved")
 }catch{statusLine("Couldn’t preview. Try again.")}
 finally{waitBusy(false);($("proofCard").hidden?$("trigger"):$("proofCard")).focus({preventScroll:true})}
};
function tileFor(p){
 // Always use the sample as the tiny finder. Never cache someone's personal photo.
 const tile=document.createElement("canvas"),finder=document.createElement("canvas");
 tile.width=360;tile.height=237;finder.width=180;finder.height=120;
 const ctx=finder.getContext("2d");
 ctx.fillStyle="#172824";ctx.fillRect(0,0,180,120);
 if($("cat").hidden&&image)develop(finder,developSource(image,p.frame,180),p,false);
 Surface(tile,p,finder);
 return tile.toDataURL("image/png").split(",")[1]
}
async function bootMobile(recipe,mode,resume=false){
 const wait=ms=>new Promise(r=>setTimeout(r,ms));
 const opening=$("opening");
 const main=document.querySelector("main"),head=document.querySelector("header");
 main.inert=head.inert=true;
 try{
   if(recipe){
     model=Recipe.check(JSON.parse(recipe));
     if(resume)controls();else document.body.classList.add("shooting")
   }else controls();
   chooseImage(sample);
   await document.fonts.ready;
   for(let i=0;i<240&&!source;i++)await wait(50);
   if(!source)throw Error("Missing sample");
   if(recipe&&!resume)shootCamera();
   if(!mode)armDesign();
   opening.hidden=true;
   main.inert=head.inert=false
 }catch(e){
   opening.querySelector("span").textContent="Couldn’t open this camera. Your saved designs are safe.";
   throw e
 }
 if(recipe)return;
 if(!mode)return;
 const example=approvedSamples[mode==="wide"?0:mode==="layout"?1:2].recipe;
 set(Recipe.check(example));
 if(mode==="layout"||mode==="expand"){
   $("tabs").children[1].click();if(mode==="expand")$("expand").click();return
 }
 if(mode==="lens"){set(approvedSamples[0].recipe)}
 if(mode==="lens"){$("tabs").children[3].click();return}
 if(mode==="remove"){
   await post("remove",{recipe:json()});await post("drawer");return
 }
 if(mode==="live"){shootCamera();await $("liveCamera").onclick();return}
 if(["print","shoot","wide","twice"].includes(mode)){
   await $("addBag").onclick();
   for(let i=0;i<100&&booth.hidden;i++)await wait(50);
   if(mode==="shoot"||booth.hidden)return;
   if(mode==="wide")await $("scene").onclick();
   if(mode==="twice"){const save=$("trigger").onclick();$("trigger").click();await save}
   else await $("trigger").onclick();
 }
}

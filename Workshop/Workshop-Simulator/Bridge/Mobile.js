const mobile=window.webkit.messageHandlers.workshop;
const post=(action,data={})=>mobile.postMessage({action,...data});
$("cancelLoad").onclick=()=>post("leave");
const backToBag=button(document.querySelector("header"),"‹ Bag",()=>exitWorkshop("leave"));
backToBag.id="returnBag";document.querySelector("header").prepend(backToBag);
const test=button(document.querySelector("header .actions"),"Try",()=>shootCamera());
test.id="testCamera";$("addBag").before(test);
const booth=item("section",document.body);booth.id="booth";booth.hidden=true;
booth.innerHTML='<div class="rail"><button id="exitCamera">‹ Bag</button><strong id="cameraTitle"></strong><button id="liveCamera">Camera</button><button id="adjust">Edit</button></div><div id="mount"><figure id="proofCard" hidden tabindex="-1" aria-label="Your finished print"><canvas id="shot"></canvas><figcaption></figcaption></figure></div><div class="rail"><button id="scene">Scene</button><span id="shotMsg" role="status"></span><button id="drawerExit">Drawer ›</button></div>';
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
 $("cameraTitle").textContent=model.name;
 $("trigger").setAttribute("aria-label","Take sample photo with "+model.name);
 $("proofCard").hidden=true;cameraStage.hidden=false;
 post("dark");booth.hidden=false;
 $("scene").textContent="Scene";statusLine("Sample scene · Tap the shutter");
 $("trigger").focus({preventScroll:true})
}
function backToEditor(){
 home.insertBefore(cameraStage,$("hint"));cameraStage.hidden=false;
 post("light");booth.hidden=true;document.body.classList.remove("shooting");
 $("trigger").setAttribute("aria-label","Press shutter to see print");
 $("shot").width=$("shot").height=1;
 controls();refresh();test.focus({preventScroll:true})
}
$("adjust").onclick=backToEditor;
$("exitCamera").onclick=()=>exitWorkshop("leave");
$("drawerExit").onclick=()=>exitWorkshop("drawer");
const scenes=[sample,"assets/neon.jpg","assets/pub.jpg","assets/dogs.jpg"];
$("scene").onclick=async()=>{
 if(locked)return;
 if(!$("proofCard").hidden){
   cameraStage.hidden=false;$("proofCard").hidden=true;$("scene").textContent="Scene";statusLine("Sample scene · Tap the shutter");$("trigger").focus();return
 }
 waitBusy(true);statusLine("Loading…");
 try{
   const idx=(chosenScene+1)%scenes.length;
   const next=new Image();next.src=await bundledImage(scenes[idx]);await next.decode();
   chosenScene=idx;ticket++;image=next;source=null;original=false;
   $("cat").hidden=idx===0;$("privacy").textContent="Workshop sample · Photos stay on this device.";
   dispatchEvent(new Event("workshopimage"));refresh();statusLine(["Pier","Night","Pub","Studio"][idx]+" · Tap the shutter")
 }catch{statusLine("Couldn’t load scene.")}
 finally{waitBusy(false)}
};
const oldTrigger=$("trigger").onclick;
$("trigger").onclick=async()=>{
 if(booth.hidden)return oldTrigger();
 if(locked||!$("proofCard").hidden)return;
 waitBusy(true);statusLine("Developing…");
 try{
   if(!await keepDesign()){statusLine("Save your design before taking a sample.");return}
   const recipe=json(),base=source,shot=$("shot");
   shot.width=base.w;shot.height=base.h;
   shot.getContext("2d").drawImage($("photo"),0,0);
   $("proofCard").querySelector("figcaption").textContent=model.name;
   cameraStage.hidden=true;$("proofCard").hidden=false;
   await new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
   const bytes=base.pixels.data,slices=[];
   for(let i=0;i<bytes.length;i+=16384)slices.push(String.fromCharCode(...bytes.subarray(i,i+16384)));
   await post("capture",{bytes:btoa(slices.join("")),recipe});
   $("scene").textContent="Again";statusLine("In your drawer")
 }catch{
   cameraStage.hidden=false;$("proofCard").hidden=true;statusLine("Couldn’t save. Try again.")
 }finally{waitBusy(false);($("proofCard").hidden?$("trigger"):$("proofCard")).focus({preventScroll:true})}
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

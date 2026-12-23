const mobile=window.webkit.messageHandlers.workshop;
const post=(action,data={})=>mobile.postMessage({action,...data});
$("cancelLoad").onclick=()=>post("leave");
const backToBag=button(document.querySelector("header"),"‹ Bag",()=>exitWorkshop("leave"));
backToBag.id="returnBag";document.querySelector("header").prepend(backToBag);
const test=button(document.querySelector("header .actions"),"Try",()=>shootCamera());
test.id="testCamera";$("addBag").before(test);
$("submitDesign").onclick=()=>{if(!blocked())requestReview(model)};
let locked=false;
// A picture and a link. A bare recipe file opens nothing on the phone it is sent to.
let handing=false;
async function shareCamera(){
 if(handing||blocked())return;
 if(model.format.endsWith("-2"))return $("proofs").click();
 let recipe,communityID;
 try{const p=Recipe.check(model);recipe=JSON.stringify(p);({communityID}=window.benchSource?.(p)||{})}
 catch(e){say(e.message);return}
 handing=true;say("Getting your camera ready…");
 try{await post("share",{recipe,...(communityID&&{communityID})});say("")}
 catch{say("Couldn’t share this camera. Try Save recipe instead.")}
 finally{handing=false}
}
function finishLive(added,saveFailed=false){
 test.focus({preventScroll:true});
 if(added)window.bagChanged?.(model);
 if(saveFailed)say("Your last photo didn’t save. Tap Try to take it again.")
}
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
async function bootMobile(recipe,mode,resume=false,gallery=false,origin=""){
 let timer;
 const opening=$("opening");
 const main=document.querySelector("main"),head=document.querySelector("header");
 main.inert=head.inert=true;
 try{
   if(recipe){
     model=Recipe.check(JSON.parse(recipe));
     if(resume)window.benchResumed?.(model,origin);
     else window.benchOpened?.(model);
     if(!resume){
       opening.querySelector("span").textContent="Opening camera…";
       await shootCamera()
     }
   }
   const scene=chooseImage(sample,true);
   controls();
   const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("Sample timeout")),12000)});
   await Promise.race([Promise.all([scene,document.fonts.ready]),timeout]);
   if(!source)throw Error("Missing sample");
   if(!mode||gallery)armDesign();
   if(gallery)await window.openGallery(true);
   opening.hidden=true;
   main.inert=head.inert=false
 }catch(e){
   opening.querySelector("span").textContent="Couldn’t open this camera. Your saved designs are safe.";
   throw e
 }finally{clearTimeout(timer)}
 if(recipe||gallery)return;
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
 if(mode==="shoot")await $("addBag").onclick();
 if(mode==="shoot"||mode==="live")await shootCamera()
}

// Draw the same control symbols at every scale. The visible names stay
// in the DOM for keyboard navigation and VoiceOver.
function toolIcon(button,path){
  const ns="http://www.w3.org/2000/svg";
  const icon=document.createElementNS(ns,"svg"),line=document.createElementNS(ns,"path");
  icon.setAttribute("viewBox","0 0 24 24");icon.setAttribute("aria-hidden","true");
  for(const [key,value] of Object.entries({d:path,stroke:"currentColor","stroke-width":1.8,
    fill:"none","stroke-linecap":"round","stroke-linejoin":"round"}))line.setAttribute(key,value);
  icon.append(line);button.prepend(icon)
}
toolIcon($("files"),"M3 6Q3 4 5 4H10L13 7H20Q21 7 21 9V18Q21 20 19 20H5Q3 20 3 18Z M3 10H21");
toolIcon($("bagOpen"),"M3 8H21V21H3Z M6 5H18 M9 2H15 M15.5 14.5A3.5 3.5 0 1 0 8.5 14.5A3.5 3.5 0 1 0 15.5 14.5");
const toolPaths=[
 "M2 7H7L9 4H15L17 7H22V20H2Z M16 13A4 4 0 1 1 8 13A4 4 0 1 1 16 13",
 "M3 3H10V10H3Z M14 3H21V10H14Z M3 14H10V21H3Z M14 17.5H21 M17.5 14V21",
 "M3 3H21V21H3Z M3 8H21 M3 16H21 M8 3V8 M16 3V8 M8 16V21 M16 16V21",
 "M22 12A10 10 0 1 1 2 12A10 10 0 1 1 22 12 M17 12A5 5 0 1 1 7 12A5 5 0 1 1 17 12",
 "M5 2H15L20 7V22H5Z M15 2V8H20 M9 12H16 M9 16H14"
];
[...$("tabs").children].forEach((b,i)=>toolIcon(b,toolPaths[i]));
toolIcon($("stepBack"),"M9 5L3 11L9 17 M3 11H15A6 6 0 0 1 21 17V19");

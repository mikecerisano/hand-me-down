const mobile=window.webkit.messageHandlers.workshop;
const post=(action,data={})=>mobile.postMessage({action,...data});
$("cancelLoad").onclick=()=>post("leave");
const backToBag=button(document.querySelector("header"),"‹ Bag",()=>exitWorkshop("leave"));
backToBag.id="returnBag";document.querySelector("header").prepend(backToBag);
const test=button(document.querySelector("header .actions"),"Try",()=>shootCamera());
test.id="testCamera";$("addBag").before(test);
$("submitDesign").onclick=()=>{if(!blocked())requestReview(model)};
let locked=false;
function finishLive(review,saveFailed=false){
 test.focus({preventScroll:true});
 if(saveFailed)say("Your last photo didn’t save. Tap Try to take it again.");
 if(review)requestReview(model)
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
async function bootMobile(recipe,mode,resume=false,gallery=false){
 const wait=ms=>new Promise(r=>setTimeout(r,ms));
 const opening=$("opening");
 const main=document.querySelector("main"),head=document.querySelector("header");
 main.inert=head.inert=true;
 try{
   if(recipe){
     model=Recipe.check(JSON.parse(recipe));
     if(!resume){
       opening.querySelector("span").textContent="Opening camera…";
       await shootCamera()
     }
   }
   controls();
   chooseImage(sample);
   await document.fonts.ready;
   for(let i=0;i<240&&!source;i++)await wait(50);
   if(!source)throw Error("Missing sample");
   if(!mode||gallery)armDesign();
   if(gallery)await window.openGallery(true);
   opening.hidden=true;
   main.inert=head.inert=false
 }catch(e){
   opening.querySelector("span").textContent="Couldn’t open this camera. Your saved designs are safe.";
   throw e
 }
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

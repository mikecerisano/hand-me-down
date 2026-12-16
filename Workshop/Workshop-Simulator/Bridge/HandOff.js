// Only a static body crosses into native capture. Never snapshot the user's test image.
function nativeShell(p){
 const body=document.createElement("canvas"),black=document.createElement("canvas");
 body.width=1200;body.height=790;black.width=black.height=1;
 black.getContext("2d").fillRect(0,0,1,1);
 const [x,y,w,h]=Surface(body,p,black);
 if(!body.finderBox)throw Error("Missing finder");
 const data={recipe:JSON.stringify(p),body:body.toDataURL("image/png").split(",")[1],
  finder:JSON.stringify(body.finderBox),shutter:JSON.stringify([x-w,y-h,2*w,2*h])};
 const flash=p.parts?.find(v=>v.kind==="Flash")||p.parts?.find(v=>v.kind==="Flashbulb");
 if(flash){
   const [w,h]=Layout.specs[flash.kind];
   const sprite=document.createElement("canvas");
   sprite.width=2*w;sprite.height=2*h;sprite.flashSprite=flash.kind;sprite.flashOn=true;
   Surface(sprite,p,black);
   data.flashArt=sprite.toDataURL("image/png").split(",")[1]
 }
 body.width=body.height=1;
 return data
}
$("liveCamera").onclick=async()=>{
 if(locked)return;
 waitBusy(true);
 try{
   if(!await keepDesign()){statusLine("Save your design before opening the camera.");return}
   await post("live",nativeShell(Recipe.check(model)))
 }
 catch{statusLine("Couldn’t open the camera.")}
 finally{waitBusy(false)}
};
let lastDesign="",watchDesign=false,pendingDesign=null,nextDesign=null;
function armDesign(){
 try{lastDesign=json()}catch{}
 watchDesign=true
}
function changedDesign(){
 // Capture listeners run before the editor's own mutations. Read after this event.
 if(watchDesign)setTimeout(()=>{if(watchDesign)keepDesign(true)},0)
}
function keepDesign(quiet=false){
 if(!watchDesign)return pendingDesign||Promise.resolve(true);
 let recipe;
 try{recipe=json()}catch{
   if(!quiet)say("Check the camera name and credit to save your changes.");
   return Promise.resolve(false)
 }
 nextDesign=recipe;
 if(!pendingDesign&&recipe!==lastDesign){
   pendingDesign=(async()=>{
     while(nextDesign!==lastDesign){
       const writing=nextDesign;
       try{await post("draft",{recipe:writing});lastDesign=writing}
       catch{
         if(writing!==nextDesign)continue;
         say("Couldn’t save a draft. Use Save recipe to keep your changes.");
         return false
       }
     }
     return true
   })().finally(()=>{pendingDesign=null})
 }
 return pendingDesign||Promise.resolve(true)
}
async function exitWorkshop(action){
 if(locked||blocked())return;
 if(!await keepDesign()){
   if(!booth.hidden)backToEditor();
   const dialog=$("decision");
   $("decisionTitle").textContent="Leave without saving?";
   $("decisionCopy").textContent="Your latest changes couldn't be saved. You can keep editing or leave them behind.";
   $("okChoice").textContent="Leave without saving";
   $("okChoice").onclick=()=>{dialog.close();post(action)};
   dialog.showModal();$("cancelChoice").focus();
   return
 }
 await post(action)
}
window.addEventListener("pagehide",()=>keepDesign(true));
document.addEventListener("visibilitychange",()=>{if(document.hidden)keepDesign()});
document.addEventListener("input",changedDesign,true);
document.addEventListener("click",changedDesign,true);
document.addEventListener("pointerup",changedDesign,true);
document.addEventListener("keydown",changedDesign,true);

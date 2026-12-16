// Only a static body crosses into native capture. Never snapshot the user's test image.
function nativeShell(p){
 const body=document.createElement("canvas"),black=document.createElement("canvas");
 body.width=1200;body.height=790;black.width=black.height=1;
 black.getContext("2d").fillRect(0,0,1,1);
 const layout=Recipe.withLayout(p);
 const [x,y,w,h]=Surface(body,layout,black);
 if(!body.finderBox)throw Error("Missing finder");
 const data={recipe:JSON.stringify(p),body:body.toDataURL("image/png").split(",")[1],
  finder:JSON.stringify(body.finderBox),shutter:JSON.stringify([x-w,y-h,2*w,2*h])};
 if(layout!==p)data.defaultParts=JSON.stringify(layout.parts);
 const flash=layout.parts?.find(v=>v.kind==="Flash")||layout.parts?.find(v=>v.kind==="Flashbulb");
 if(flash){
   const [w,h]=Layout.specs[flash.kind];
   const sprite=document.createElement("canvas");
   sprite.width=2*w;sprite.height=2*h;sprite.flashSprite=flash.kind;sprite.flashOn=true;
   Surface(sprite,layout,black);
   data.flashArt=sprite.toDataURL("image/png").split(",")[1]
 }
 body.width=body.height=1;
 return data
}
// Try goes straight to the native finder. Keep the editor mounted so
// returning from the camera preserves the active panel, undo and photo.
async function shootCamera(){
 if(locked||exiting||blocked())return;
 if(model.format.endsWith("-2"))return $("proofs").click();
 let p;
 try{p=Recipe.check(model)}catch(e){say(e.message);return}
 locked=true;
 recipeTicket++;
 const main=document.querySelector("main"),header=document.querySelector("header");
 const wasInert=main.inert;
 main.inert=header.inert=true;
 try{
   if(!await keepDesign()){say("Save your design before opening the camera.");return}
   await post("live",nativeShell(p))
 }catch{say("Couldn’t open the camera. Tap Try to try again.")}
 finally{locked=false;main.inert=header.inert=wasInert}
}
let lastDesign="",watchDesign=false,pendingDesign=null,nextDesign=null;
function armDesign(){
 try{lastDesign=json()}catch{}
 watchDesign=true
}
// Replacing a whole camera forks the draft. Keep the old slot recoverable
// after Undo is gone, including when the previous slider write is still in flight.
const boundaries=new WeakSet();
let switching=false;
async function switchDesign(value,preview=false,undoing=false){
 // V2 had the same controls, but only the web renderer can play it back.
 // Import a V3 copy so native drafts, Try, and the bag all read it.
 const input=Recipe.check(value);
 const replacement=input.format.endsWith("-2")?{...input,format:"handmedown-workshop-3"}:input;
 if(!watchDesign){set(replacement);return true}
 if(switching||exiting||locked)return false;
 switching=true;
 const roots=Array.from(document.querySelectorAll?.("header,main,dialog[open]")||[]);
 const restore=roots.map(node=>node.inert);
 roots.forEach(node=>node.inert=true);
 try{
   const recipe=JSON.stringify(replacement);
   if(!model.format.endsWith("-2")&&!await keepDesign())return false;
   clearTimeout(designTimer);
   // Imported designs must be durable before we leave the old workbench.
   // A gallery preview or return via Undo only needs a fresh identity.
   const store=!preview;
   await post("branch",{recipe,store:store?"yes":"no"});
   lastDesign=nextDesign=recipe;
   if(undoing){
     undo.pop();
     set(replacement,false)
   }else{
     set(replacement);
     boundaries.add(undo.at(-1))
   }
   return true
 }catch{
   say("Couldn’t switch cameras. Your saved drafts are safe.");
   return false
 }finally{
   roots.forEach((node,i)=>node.inert=restore[i]);switching=false
 }
}
let designTimer;
function changedDesign(event){
 // Capture listeners run before the editor's own mutations. Read after this event.
 if(!watchDesign||switching)return;
 // Range/colour events often outpace WebKit's bridge and atomic disk writes.
 // Release, cancellation, backgrounding and explicit exits flush the last edit.
 const sliding=event?.type==="input"&&["range","color"].includes(event.target?.type);
 clearTimeout(designTimer);
 designTimer=setTimeout(()=>keepDesign(true),sliding?150:0)
}
// A bridge that throws synchronously must also let the writer register
// its promise before handling a failure.
async function writeDraft(recipe){await post("draft",{recipe})}
function keepDesign(quiet=false){
 clearTimeout(designTimer);
 if(!watchDesign)return pendingDesign||Promise.resolve(true);
 let recipe;
 try{recipe=json()}catch{
   if(!quiet)say("Check the camera name and credit to save your changes.");
   return Promise.resolve(false)
 }
 nextDesign=recipe;
 if(!pendingDesign&&recipe!==lastDesign){
   pendingDesign=(async()=>{
     try{
       while(nextDesign!==lastDesign){
         const writing=nextDesign;
         try{await writeDraft(writing);lastDesign=writing}
         catch{
           if(writing!==nextDesign)continue;
           say("Couldn’t save a draft. Use Save recipe to keep your changes.");
           return false
         }
       }
       return true
     }finally{
       // Clear ownership in the same turn as the last comparison. A later
       // microtask may already be trying to flush another edit.
       pendingDesign=null
     }
   })()
 }
 return pendingDesign||Promise.resolve(true)
}
let exiting=false;
async function exitWorkshop(action){
 if(exiting||switching||locked||blocked())return;
 exiting=true;
 try{
   // A file read or final gesture can finish while the native write is in flight.
   while(await keepDesign()){
     if(locked||blocked())return;
     if(watchDesign){
       try{if(json()!==lastDesign)continue}catch{break}
     }
     try{await post(action)}catch{say("Couldn’t leave Workshop. Try again.")}
     return
   }
   const dialog=$("decision");
   $("decisionTitle").textContent="Leave without saving?";
   $("decisionCopy").textContent="Your latest changes couldn't be saved. You can keep editing or leave them behind.";
   $("okChoice").disabled=false;
   $("okChoice").textContent="Leave without saving";
   $("okChoice").onclick=async()=>{
     if(exiting)return;
     exiting=true;
     const watching=watchDesign;
     watchDesign=false;
     clearTimeout(designTimer);
     dialog.close();
     try{await post(action)}
     catch{watchDesign=watching;exiting=false;say("Couldn’t leave Workshop. Try again.")}
   };
   dialog.showModal();$("cancelChoice").focus();
 }finally{exiting=false}
}
window.addEventListener("pagehide",()=>keepDesign(true));
document.addEventListener("visibilitychange",()=>{if(document.hidden)keepDesign()});
document.addEventListener("input",changedDesign,true);
document.addEventListener("click",changedDesign,true);
for(const event of ["change","pointerup","pointercancel","lostpointercapture","gestureend"])
 document.addEventListener(event,changedDesign,true);
document.addEventListener("keydown",changedDesign,true);

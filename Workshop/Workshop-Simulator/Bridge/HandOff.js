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
   // A canvas does not wait for a font. A taped name is written in one nothing else may have used yet.
   await Promise.all(["Grotesque","Hand"].map(f=>document.fonts.load("18px "+f))).catch(()=>{});
   await post("live",{...nativeShell(p),...window.benchSource?.(p)})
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
 if(!watchDesign){set(replacement);window.benchOpened?.(replacement);return true}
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
   const store=!preview,from=undoing?window.benchOriginOf?.(undo.at(-1)):"";
   await post("branch",{recipe,store:store?"yes":"no",...(from&&{origin:from})});
   lastDesign=nextDesign=recipe;
   if(undoing){
     undo.pop();
     set(replacement,false)
   }else{
     set(replacement);
     boundaries.add(undo.at(-1))
   }
   window.benchOpened?.(replacement,from);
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
async function writeDraft(recipe){
 // Kept beside the draft, so a camera finished another day still knows which one it came from.
 const origin=window.benchOrigin?.();
 await post("draft",{recipe,...(origin&&{origin})})
}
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
async function exitWorkshop(action,details={}){
 if(exiting||switching||locked||blocked())return;
 exiting=true;
 try{
   // A file read or final gesture can finish while the native write is in flight.
   while(await keepDesign()){
     if(locked||blocked())return;
     if(watchDesign){
       try{if(json()!==lastDesign)continue}catch{break}
     }
     try{return await post(action,details)}catch{say("Couldn’t leave Workshop. Try again.")}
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
     try{
       if(await post(action,details)==="stale"){
         watchDesign=watching;exiting=false;
         say("Workshop stayed open. Your changes are still here.")
       }
     }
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

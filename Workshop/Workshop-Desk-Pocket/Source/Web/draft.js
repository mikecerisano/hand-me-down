// The camera on the bench stays in this browser, so a reload or a dropped tab loses nothing.
// The app keeps drafts of its own and never uses this one.
(()=>{
 if(window.webkit?.messageHandlers?.workshop)return;
 const key="hmd.workshop.draft.v1";
 let good,written,timer;
 function valid(p){try{return Recipe.check(p)}catch{return null}}
 // A name halfway through being typed must not cost the rest of the design.
 function current(){
   const words={name:good.name};
   if("by" in model)words.by=good.by??"";
   return valid(model)||valid({...model,...words})
 }
 function keep(){
   clearTimeout(timer);
   const recipe=current();
   if(!recipe)return;
   good=recipe;
   const text=JSON.stringify(recipe);
   // An idle tab never writes over newer work from another one.
   if(text===written)return;
   // Undo comes back too, so a camera opened from a link never buries the last one.
   for(const steps of [undo.map(valid).filter(Boolean),[]])try{
     localStorage.setItem(key,JSON.stringify({recipe,undo:steps,origin:window.benchOrigin?.()}));
     written=text;return
   }catch{}
 }
 try{
   const draft=JSON.parse(localStorage.getItem(key)),recipe=valid(draft?.recipe);
   if(recipe){
     const fresh=JSON.stringify(recipe)===json();
     model=recipe;
     undo=Array.isArray(draft.undo)?draft.undo.map(valid).filter(Boolean):[];
     window.benchResumed?.(recipe,draft.origin);
     controls();refresh();
     if(!fresh)say("Your camera is just how you left it.")
   }
 }catch{}
 good=valid(model);written=JSON.stringify(good);
 // Capture listeners run before the editor's own changes. Read the design once things settle.
 function changed(){clearTimeout(timer);timer=setTimeout(keep,400)}
 for(const event of ["input","change","click","keydown","pointerup","pointercancel"])
   document.addEventListener(event,changed,true);
 addEventListener("pagehide",keep);
 document.addEventListener("visibilitychange",()=>{if(document.hidden)keep()})
})();

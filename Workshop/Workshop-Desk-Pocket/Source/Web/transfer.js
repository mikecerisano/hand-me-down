// A camera travels as data. Never fetch an incoming address or auto-apply a design.
(()=>{
 const modal=$("handoff"),web=/^https?:$/.test(location.protocol);
 const note=text=>$("transferNote").textContent=text;
 let candidate=null,serial=0,file,toApp;
 function clear(){
   serial++;candidate=null;file=null;
   $("parcel").hidden=$("loadTransfer").hidden=$("manualCopy").hidden=true;
   $("manualCopy").value="";note("");
   toApp?.remove();toApp=null
 }
 // On a phone, hand the camera straight to the app. The design stays inside the link.
 function offerApp(code){
   if(!/iPhone|iPad/.test(navigator.userAgent)&&!(/Mac/.test(navigator.userAgent)&&navigator.maxTouchPoints>1))return;
   toApp=document.createElement("a");
   toApp.id="openInApp";toApp.href="handmedown://workshop#camera="+code;
   toApp.textContent="Open in HandMeDown";
   $("loadTransfer").before(toApp)
 }
 function stage(p){
   const c=$("parcelCamera"),photo=document.createElement("canvas");
   if(image)develop(photo,developSource(image,p.frame,300),p,false);
   Surface(c,p,photo);
   $("parcelName").textContent=p.name;
   $("parcelInfo").textContent=[p.by?"By "+p.by:"",p.body,p.frame,p.palette,p.stock?"Workshop 7 · "+p.stock+" · "+p.paper:p.grainStyle&&"Workshop 6",p.grainStyle&&p.grainStyle+" grain"].filter(Boolean).join(" · ");
   $("parcel").hidden=false
 }
 // A shared camera is all in its link, after the #. The address itself is never opened.
 function unpack(code){
   if(!/^[a-zA-Z0-9_-]{1,10923}$/.test(code))throw Error();
   const bytes=Uint8Array.from(atob(code.replaceAll("-","+").replaceAll("_","/")),c=>c.charCodeAt(0));
   return new TextDecoder("utf-8",{fatal:true}).decode(bytes)
 }
 function receive(raw){
   clear();
   if(!raw.trim()){note("Choose a file, or paste a link or recipe.");return}
   // People paste the whole message, not only its link.
   const sent=!raw.trim().startsWith("{")&&raw.match(/#camera=([a-zA-Z0-9_-]*)/);
   if(sent){
     try{raw=unpack(sent[1]);JSON.parse(raw)}
     catch{note("This link is incomplete. Ask for the camera again.");return}
   }
   try{
     if(new Blob([raw]).size>8192)throw Error("Choose a recipe up to 8 KB.");
     const p=Recipe.check(JSON.parse(raw));
     stage(p);candidate=p;$("loadTransfer").hidden=false;
     note("Your camera stays put until you choose this one. Undo brings it back.")
   }catch(e){note(e instanceof SyntaxError?"Paste the whole link or recipe, or select a JSON file.":e.message)}
 }
 function mode(send){
   modal.classList.remove("fromLink");
   $("handoffTitle").textContent="Transfer camera";
   clear();
   $("incoming").value="";$("transferFile").value="";
   pressed($("outbound"),send);pressed($("inbound"),!send);
   $("receiveTools").hidden=send;$("sendTools").hidden=!send;
   if(!send)return;
   try{
     const p=Recipe.check(model);
     stage(p);
     $("copyLink").hidden=!web;
     $("shareFile").hidden=true;
     if(navigator.share&&navigator.canShare){
       file=new File([json()],"handmedown-camera.json",{type:"application/json"});
       try{$("shareFile").hidden=!navigator.canShare({files:[file]})}catch{}
     }
   }catch(e){$("sendTools").hidden=true;note(e.message)}
 }
 function start(send){
   if(blocked())return false;
   mode(send);
   if(!modal.open)modal.showModal();
   modal.scrollTop=0;
   return true
 }
 $("transfer").onclick=()=>start(true);
 $("outbound").onclick=()=>mode(true);
 $("inbound").onclick=()=>mode(false);
 $("closeTransfer").onclick=()=>modal.close();
 modal.onclose=()=>{if(!modal.open){clear();$("incoming").value="";$("transferFile").value=""}};
 $("downloadFile").onclick=()=>{modal.close();$("save").click()};
 $("shareFile").onclick=async()=>{
   const token=serial;
   try{await navigator.share({files:[file]})}
   catch(e){if(token===serial&&e.name!=="AbortError")note("Try Save file or Copy recipe instead.")}
 };
 async function copy(value,msg){
   const token=serial;
   $("manualCopy").hidden=true;
   try{await navigator.clipboard.writeText(value);if(token===serial)note(msg)}
   catch{
     if(token!==serial)return;
     const area=$("manualCopy");area.hidden=false;area.value=value;
     area.focus();area.select();area.setSelectionRange(0,value.length);
     note("Copy the selected text.")
   }
 }
 $("copyText").onclick=()=>copy(json(),"Paste this in Workshop under Transfer → Receive.");
 $("copyLink").onclick=()=>{
   const link=new URL(location.href);
   link.search="";link.hash="camera="+btoa(String.fromCharCode(...new TextEncoder().encode(JSON.stringify(Recipe.check(model)))))
     .replaceAll("+","-").replaceAll("/","_").replace(/=+$/,"");
   copy(link.href,"Anyone with this link can open your camera and read its credit.")
 };
 $("incoming").oninput=e=>receive(e.target.value);
 $("browseRecipe").onclick=()=>$("transferFile").click();
 $("transferFile").onchange=async e=>{
   const f=e.target.files[0];e.target.value="";
   if(!f)return;
   clear();$("incoming").value="";
   if(f.size>8192)return note("Choose a recipe up to 8 KB.");
   const token=serial;
   try{const raw=await f.text();if(token===serial)receive(raw)}
   catch{if(token===serial)note("Couldn’t open that file.")}
 };
 $("loadTransfer").onclick=()=>{
   if(!candidate||blocked())return;
   panel="Body";proof=false;openDesign(candidate);modal.close();say("Camera loaded. Undo restores your previous design.")
 };
 function link(){
   if(!web||!location.hash.startsWith("#camera=")||!start(false))return;
   const code=location.hash.slice(8);
   history.replaceState(null,"",location.pathname+location.search);
   try{
     receive(unpack(code));
     if(candidate){
       modal.classList.add("fromLink");
       $("handoffTitle").textContent="A camera for you";
       offerApp(code);
       note(toApp?"Didn’t open? Get or update HandMeDown, then tap again. Or use this camera here. Undo brings back your design.":"Try it here. Undo brings back your design.")
     }
   }catch{note("Incomplete link. Ask for the recipe file.")}
 }
 addEventListener("hashchange",link);
 addEventListener("load",link);
 addEventListener("workshopimage",()=>{if(modal.open&&candidate)stage(candidate)});
})();
// A local sample can be the starting point on first visit. Never load arbitrary URLs.
if(location.hash.startsWith("#try=")){
 const initial=approvedSamples.find(v=>v.id==="workshop."+location.hash.slice(5));
 if(initial){panel="Parts";openDesign(Recipe.check(initial.recipe))}
 if(/^https?:$/.test(location.protocol))history.replaceState(null,"",location.pathname)
}

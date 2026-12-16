const Phone=(()=>{
 const small=matchMedia("(max-width:820px), (max-width:960px) and (max-height:540px)");
 const page=document.body,desk=document.querySelector(".desk");
 const get=id=>document.getElementById(id);
 function top(){desk.scrollTop=0}
 function files(on){
  page.classList.toggle("filesOpen",on);
  get("files").setAttribute("aria-expanded",String(on))
 }
 const stage=document.querySelector(".stage");
 let point;
 function center(p){
  point=p;
  const anchor=n=>100*Math.max(0,Math.min(1,n*2-.5));
  stage.style.transformOrigin=anchor(p.x/1200)+"% "+anchor(p.y/790)+"%"
 }
 function magnify(on){
  page.classList.toggle("detail",on);
  get("zoomPart").textContent=on?"Fit camera":"2× detail";
  get("zoomPart").setAttribute("aria-pressed",String(on));
  if(point)center(point)
 }
 get("zoomPart").onclick=()=>magnify(!page.classList.contains("detail"));
 function toggle(large){
  magnify(false);
  page.classList.toggle("full",large&&small.matches);
  sync();files(false)
 }
 function sync(){
  const expanded=page.classList.contains("full");
  if(panel!=="Parts"||proof)magnify(false);
  page.dataset.panel=panel;
  page.classList.toggle("photoMode",proof);
  get("expand").textContent=expanded?"Done":panel==="Body"&&!model.format.endsWith("-2")?"Edit parts":proof?"Enlarge":"Expand";
  get("expand").setAttribute("aria-expanded",String(expanded));
  get("stepBack").disabled=!undo.length;
  get("stepBack").hidden=panel==="Recipe";
  get("expand").hidden=panel==="Recipe";
  if(panel==="Recipe")page.classList.remove("full")
 }
 get("expand").onclick=()=>{
  const on=!page.classList.contains("full");
  if(on&&panel==="Body"&&!model.format.endsWith("-2"))get("tabs").children[1].click();
  toggle(on)
 };
 document.addEventListener("keydown",e=>{
  if(e.key==="Escape"&&page.classList.contains("filesOpen")){files(false);get("files").focus()}
 });
 get("files").onclick=()=>files(!page.classList.contains("filesOpen"));
 document.addEventListener("click",e=>{if(e.target!==get("files"))files(false)});
 get("stepBack").onclick=()=>get("undo").click();
 document.addEventListener("keydown",e=>{
  if(e.key==="Escape"&&!document.querySelector("dialog[open]"))toggle(false)
 });
 get("back").addEventListener("click",()=>{
  if(!document.body.classList.contains("shooting")&&small.matches&&panel==="Body"&&!model.format.endsWith("-2")){
   get("tabs").children[1].click();toggle(true)
  }
 });
 get("tabs").addEventListener("click",()=>toggle(false));
 small.addEventListener("change",()=>toggle(false));
 return {sync,top,center}
})();

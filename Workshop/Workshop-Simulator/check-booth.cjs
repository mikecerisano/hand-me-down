// Fast control-flow checks with stubbed views and transport. No photo processing.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const Recipe = require("./Bridge/Web/recipe.js");
const recovered = fs.readFileSync("../../SnapshotDrawerTests/Fixtures/gumdrop.json","utf8");
const widgets=new Map();
function $(id){
  if(!widgets.has(id))widgets.set(id,{
    parentNode:{insertBefore(){}},append(){},prepend(){},before(){},focus(){},setAttribute(){},
    getContext(){return { drawImage(){},save(){},restore(){} }},querySelector:$,querySelectorAll:()=>[]
  });
  return widgets.get(id);
}
const states = new Set(), calls = [], buttons=new Map();
let draws=0;
const env = {
  $,Recipe,console,pressed(){},armDesign(){},keepDesign(){return true},clearTimeout,setTimeout,requestAnimationFrame:queueMicrotask,btoa,
  model:null,Surface(){},Layout:require("./Bridge/Web/layout.js"),item:()=>$("booth"),
  button:(_,label,tap)=>({focus(){},setAttribute(k,v){if(k==="aria-label")buttons.set(v,tap)},style:{}}),
  window:{webkit:{messageHandlers:{workshop:{async postMessage(data){
    if(data.action!=="capture")return;
    calls.push(data);

  }}}}},
  document:{querySelector:$,body:{classList:{add:v=>states.add(v),remove:v=>states.delete(v)}},fonts:{ready:Promise.resolve()}},
  Phone:{top(){}},blocked:()=>false,settleTimer:undefined,controls:()=>{draws++},refresh(){},
  sample:"pier",source:null,chooseImage(){env.source={w:1,h:1,pixels:{data:Uint8Array.of(9,5,0,255)}}},
  json:()=>JSON.stringify(env.model)
};
vm.createContext(env);
vm.runInContext(fs.readFileSync("Bridge/Mobile.js","utf8"),env);
(async()=>{
 await env.bootMobile(recovered,"");
 assert.equal(draws,0);
 assert.equal($("cameraTitle").textContent,"Gumdrop");
 assert.equal($("opening").hidden,true);
 assert(states.has("shooting"));
 await Promise.all([$("trigger").onclick(),$("trigger").onclick()]);
 assert.equal(calls.length,0);
 assert(!$("proofCard").hidden);
 assert.match($("shotMsg").textContent,/Not saved/);
 await $("trigger").onclick();
 assert.equal(calls.length,0);
 await $("scene").onclick();
 assert($("proofCard").hidden);
 $("exitCamera").onclick();
 assert.equal(draws,1);
 assert(!states.has("shooting"));
 $("shot").getContext=()=>({drawImage(){},save(){},restore(){},fillRect(){}});
 for(const example of Recipe.examples){
   buttons.clear();
   env.model=example;
   env.shootCamera();
   buttons.get("Sample Flash")();
   assert.equal($("back").flashOn,true);
   buttons.get("Sample Flash")();
   assert.equal($("back").flashOn,false);
   if(example.body==="Compact"){
     buttons.get("Sample Tele")();
     assert.equal($("shotMsg").textContent,"1.5× zoom");
     buttons.get("Sample Wide")();
     assert.equal($("shotMsg").textContent,"1× zoom")
   }else{
     assert(buttons.has("Sample Timer"));
     assert(buttons.has("Sample Flip"))
   }
   $("exitCamera").onclick()
 }
 console.log("Booth passed: saved camera, preview only, repeated taps, return to editor, classic controls");
})().catch(e=>{console.error(e);process.exitCode=1});

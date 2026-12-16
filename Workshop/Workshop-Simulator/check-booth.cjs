// Fast control-flow checks with stubbed views and transport. No photo processing.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const Recipe = require("./Bridge/Web/recipe.js");
const recovered = fs.readFileSync("Checks/Recovered/HandMeDown-Camera-540b0e5c.json","utf8");
const widgets=new Map();
function $(id){
  if(!widgets.has(id))widgets.set(id,{
    parentNode:{insertBefore(){}},append(){},prepend(){},before(){},focus(){},setAttribute(){},
    getContext(){return { drawImage(){} }},querySelector:$,querySelectorAll:()=>[]
  });
  return widgets.get(id);
}
const states = new Set(), calls = [];
let fail=true, draws=0;
const env = {
  $,Recipe,console,armDesign(){},keepDesign(){return true},clearTimeout,setTimeout,requestAnimationFrame:queueMicrotask,btoa,
  model:null,item:()=>$("booth"),button:() => ({focus(){}}),
  window:{webkit:{messageHandlers:{workshop:{async postMessage(data){
    if(data.action!=="capture")return;
    calls.push(data);
    if(fail)throw Error("Simulated save error");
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
 assert.equal($("cameraTitle").textContent,"Pier 88");
 assert.equal($("opening").hidden,true);
 assert(states.has("shooting"));
 env.keepDesign=async()=>false;
 await $("trigger").onclick();
 assert.equal(calls.length,0);
 env.keepDesign=async()=>true;
 await Promise.all([$("trigger").onclick(),$("trigger").onclick()]);
 assert.equal(calls.length,1);
 assert($("proofCard").hidden);
 assert.match($("shotMsg").textContent,/Try again/);
 fail=false;
 await $("trigger").onclick();
 assert.equal(calls.length,2);
 assert.equal($("shotMsg").textContent,"In your drawer");
 assert.deepEqual(JSON.parse(calls[1].recipe),JSON.parse(recovered));
 assert.equal(calls[1].bytes,'CQUA/w==');
 await $("trigger").onclick();
 assert.equal(calls.length,2);
 await $("scene").onclick();
 assert($("proofCard").hidden);
 $("adjust").onclick();
 assert.equal(draws,1);
 assert(!states.has("shooting"));
 console.log("Booth passed: direct saved design, failed write, retry, repeated taps, original bytes, return to editor");
})().catch(e=>{console.error(e);process.exitCode=1});

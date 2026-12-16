const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm");
const events=[],buttons={};
let design="start",reject=false;
const env=vm.createContext({
  $:id=>buttons[id]??={showModal(){events.push("confirm")},focus(){},close(){}},
  say(){},clearTimeout,setTimeout,locked:false,blocked:()=>false,booth:{hidden:true},
  window:{addEventListener(){}},queueMicrotask,document:{addEventListener(){}},
  json(){return design},
  async post(action,data){await new Promise(done=>setTimeout(done,3));events.push(action+":"+(data?.recipe||""));if(reject)throw Error("storage")}
});
vm.runInContext(fs.readFileSync("Bridge/HandOff.js","utf8"),env);
(async()=>{
 env.armDesign();
 await env.keepDesign();
 assert.deepEqual(events,[]);
 design="first";env.keepDesign();
 design="obsolete";env.keepDesign();
 design="second";env.keepDesign();
 await env.exitWorkshop("drawer");
 assert.deepEqual(events,["draft:first","draft:second","drawer:"]);
 reject=true;design="third";
 await env.exitWorkshop("leave");
 assert.equal(events.at(-1),"confirm");
 assert(!events.includes("leave:"));
 reject=false;await env.exitWorkshop("leave");
 assert.deepEqual(events.slice(-2),["draft:third","leave:"]);
 console.log("Draft checks passed: unchanged, ordered writes, exit waits, failure prompts, retry succeeds")
})().catch(e=>{console.error(e);process.exitCode=1});

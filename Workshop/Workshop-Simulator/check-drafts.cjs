const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm");
const events=[],buttons={},listeners={};
let design="start",reject=false;
const env=vm.createContext({
  $:id=>buttons[id]??={showModal(){events.push("confirm")},focus(){},close(){}},
  say(){},clearTimeout,setTimeout,locked:false,blocked:()=>false,
  window:{addEventListener(){}},queueMicrotask,document:{addEventListener(k,fn){listeners[k]=fn}},
  json(){return design},
  async post(action,data){await new Promise(done=>setTimeout(done,3));events.push(action+":"+(data?.recipe||""));if(reject)throw Error("storage")}
});
vm.runInContext(fs.readFileSync("Bridge/HandOff.js","utf8"),env);
async function imports(){
 const nodes={},writes=[];
 const document={
   getElementById:id=>nodes[id]??={append(){},setAttribute(){},style:{setProperty(){}}},
   addEventListener(){},createElement:()=>({}),body:{classList:{contains:()=>false}}
 };
 const context=vm.createContext({
   document,window:{addEventListener(){}},Blob,Phone:{top(){}},
   Recipe:require("./Bridge/Web/recipe.js"),Layout:require("./Bridge/Web/layout.js"),
   post:async(action,{recipe})=>{assert.equal(action,"draft");writes.push(JSON.parse(recipe).name)},
   setTimeout,clearTimeout
 });
 for(const file of ["Web/editor","HandOff"])vm.runInContext(fs.readFileSync("Bridge/"+file+".js","utf8"),context);
 vm.runInContext("const actualRefresh=refresh;controls=refresh=say=()=>{};armDesign()",context);
 const original=JSON.parse(context.json());
 function open(){
   let resolve;
   const file={size:600,text:()=>new Promise(done=>resolve=done)};
   const result=nodes.recipeFile.onchange.call({files:[file]});
   return async raw=>{resolve(JSON.stringify(raw));await result}
 }
 const first=open(),second=open();
 await second({...original,name:"Newest"});
 await first({...original,name:"Delayed"});
 assert.equal(JSON.parse(context.json()).name,"Newest");
 assert.deepEqual(writes,["Newest"]);
 const stale=open();
 vm.runInContext('model.name="New edit"',context);
 await stale(original);
 assert.equal(JSON.parse(context.json()).name,"New edit");
 await open()({format:"invalid"});
 assert.deepEqual(writes,["Newest"]);
 await open()({format:"handmedown-return-1",recipe:original,reason:"Please adjust the credit."});
 assert.deepEqual(writes,["Newest",original.name]);
 assert.equal(nodes.feedback.hidden,false);
 // Editing a lens with the body visible should only redraw the small
 // finder while dragging. Restore detail and variants on release.
 const sizes=[];
 Object.assign(context,{
   Parts:{mode(){},outline(){}},Phone:{sync(){}},
   developSource:(_,frame,w=1000)=>({frame,w,h:w*.75}),
   develop:(_,s)=>sizes.push(s.w),
   Surface:()=>[0,0,1,1],Glass:{lights:()=>[]}
 });
 vm.runInContext("refresh=actualRefresh;image={};swatchCanvas=[{canvas:{},key:'grain',v:0}];refresh(true);refresh(true)",context);
 assert.deepEqual(sizes,[400,400]);
 context.finishDrag();
 assert.deepEqual(sizes,[400,400,1000,180]);
}
(async()=>{
 await imports();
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
 events.length=0;
 design="before";
 const leaving=env.exitWorkshop("drawer");
 design="final edit";
 await Promise.all([leaving,env.exitWorkshop("leave")]);
 assert.deepEqual(events,["draft:before","draft:final edit","drawer:"]);
 design="interrupted drag";
 listeners.pointercancel();
 await new Promise(done=>setTimeout(done,0));
 await vm.runInContext("pendingDesign",env);
 assert.equal(events.at(-1),"draft:interrupted drag");
 console.log("Draft checks passed: delayed imports, recovery, ordered writes, exit waits, failure prompts, retry succeeds")
})().catch(e=>{console.error(e);process.exitCode=1});

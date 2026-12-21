const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm");
const events=[],buttons={},listeners={};
let design="start",reject=false;
const env=vm.createContext({
  $:id=>buttons[id]??={showModal(){events.push("confirm")},focus(){},close(){}},
  say(){},clearTimeout,setTimeout,locked:false,blocked:()=>false,
  window:{addEventListener(k,fn){listeners[k]=fn}},queueMicrotask,document:{addEventListener(k,fn){listeners[k]=fn}},
  json(){return design},
  async post(action,data){
    await new Promise(done=>setTimeout(done,3));
    events.push(action+":"+(data?.recipe||data?.generation||""));
    if(reject)throw Error("storage");
    if(action==="fold"&&data.generation==="3")return "stale"
  }
});
vm.runInContext(fs.readFileSync("Bridge/HandOff.js","utf8"),env);
async function finalEditDuringCompletion(){
 // Use the same promise realm for both the bridge and editor, as in WebKit.
 const context=vm.createContext({clearTimeout,queueMicrotask,window:{addEventListener(){}},document:{addEventListener(){}}});
 vm.runInContext(fs.readFileSync("Bridge/HandOff.js","utf8"),context);
 const results=await vm.runInContext(`(async()=>{
   const writes=[];
   let value="start",finish;
   globalThis.json=()=>value;
   globalThis.post=(_,data)=>{
     writes.push(data.recipe);
     if(data.recipe.startsWith("first"))return new Promise(done=>finish=done)
   };
   armDesign();
   for(let i=0;i<4;i++){
     value="first"+i;
     const first=keepDesign();
     finish();
     for(let n=0;n<i;n++)await Promise.resolve();
     value="last"+i;
     await Promise.all([first,keepDesign()])
   }
   return writes
 })()`,context);
 assert.deepEqual(Array.from(results),[0,1,2,3].flatMap(i=>["first"+i,"last"+i]))
}
async function imports(){
 const nodes={},writes=[],branches=[];
 let failImport=false;
 const document={
   getElementById:id=>nodes[id]??={append(){},setAttribute(){},style:{setProperty(){}}},
   addEventListener(){},createElement:()=>({}),body:{classList:{contains:()=>false}}
 };
 const context=vm.createContext({
   document,locked:false,window:{addEventListener(){}},Blob,Phone:{top(){}},printZoom:{reset(){}},
   Recipe:require("./Bridge/Web/recipe.js"),Layout:require("./Bridge/Web/layout.js"),
   post:async(action,{recipe,store})=>{
     if(action==="branch"){
       if(failImport)throw Error("storage");
       branches.push(JSON.parse(recipe).name);
       if(store!=="yes")return
     }else assert.equal(action,"draft");
     writes.push(JSON.parse(recipe).name)
   },
   setTimeout,clearTimeout
 });
 for(const file of ["Web/editor","Shell","HandOff"])vm.runInContext(fs.readFileSync("Bridge/"+file+".js","utf8"),context);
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
 assert.deepEqual(writes,["Newest","New edit",original.name]);
 assert.equal(nodes.feedback.hidden,false);
 await context.switchDesign({...original,name:"Gallery preview"},true);
 await context.keepDesign();
 assert.deepEqual(writes,["Newest","New edit",original.name],"trying a camera should not create or overwrite a draft");
 vm.runInContext('model.name="My variation"',context);
 await context.keepDesign();
 assert.equal(writes.at(-1),"My variation");
 await nodes.undo.onclick();
 await context.keepDesign();
 assert.equal(branches.at(-1),original.name);
 assert.equal(writes.at(-1),"My variation","Undo across cameras must not overwrite a draft");
 const old={...context.Recipe.examples[0],name:"Earlier look",format:"handmedown-workshop-2"};
 await open()(old);
 assert.deepEqual(JSON.parse(context.json()),{...old,format:"handmedown-workshop-3"});
 assert.equal(writes.at(-1),"Earlier look");
 failImport=true;
 await open()({...original,name:"Disk full"});
 assert.equal(JSON.parse(context.json()).name,"Earlier look");
 assert.equal(writes.at(-1),"Earlier look");
 // Editing a lens with the body visible should only redraw the small
 // finder while dragging. Restore detail and variants on release.
 const sizes=[], frames=new Map();
 let frameID=0;
 function tick(){
   const batch=[...frames.values()];frames.clear();
   for(const fn of batch)fn()
 }
 Object.assign(context,{
   requestAnimationFrame(fn){frames.set(++frameID,fn);return frameID},
   cancelAnimationFrame(id){frames.delete(id)},
   Parts:{mode(){},outline(){}},Phone:{sync(){}},
   developSource:(_,frame,w=1000)=>({frame,w,h:w*.75}),
   develop:(_,s)=>sizes.push(s.w),
   Surface:()=>[0,0,1,1],Glass:{lights:()=>[]}
 });
 vm.runInContext("refresh=actualRefresh;image={};swatchCanvas=[0,20,40].map(v=>({canvas:{isConnected:true},key:'grain',v}));refresh(true);refresh(true)",context);
 assert.deepEqual(sizes,[400,400]);
 context.finishDrag();
 assert.deepEqual(sizes,[400,400,1000]);
 tick();
 assert.deepEqual(sizes,[400,400,1000,180]);
 // Only one secondary preview per frame. Leaving the panel while there
 // are jobs pending must release the canvases without drawing into them.
 vm.runInContext("releaseCanvases({querySelectorAll:()=>swatchCanvas.map(s=>s.canvas)});swatchCanvas=[]",context);
 tick();
 assert.deepEqual(sizes,[400,400,1000,180]);
 context.requestRender(true);
 tick();
 context.requestRender(true);
 context.finishDrag();
 tick();
 assert.deepEqual(sizes.slice(4),[400,1000]);
}
(async()=>{
 await finalEditDuringCompletion();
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
 events.length=0;
 const slide=()=>listeners.input({type:"input",target:{type:"range"}});
 for(let n=0;n<100;n++){design="slider "+n;slide()}
 await new Promise(done=>setTimeout(done,15));
 assert.deepEqual(events,[]);
 listeners.change();
 await new Promise(done=>setTimeout(done,0));
 await vm.runInContext("pendingDesign",env);
 assert.deepEqual(events,["draft:slider 99"]);
 design="in flight";env.keepDesign();
 design="last slider value";slide();listeners.pagehide();
 await vm.runInContext("pendingDesign",env);
 assert.deepEqual(events.slice(-2),["draft:in flight","draft:last slider value"]);
 design="colour";listeners.input({type:"input",target:{type:"color"}});
 await env.exitWorkshop("leave");
 assert.deepEqual(events.slice(-2),["draft:colour","leave:"]);
 design="folding";
 assert.equal(await env.exitWorkshop("fold",{generation:"3"}),"stale");
 assert.deepEqual(events.slice(-2),["draft:folding","fold:3"]);
 design="reopened";await env.keepDesign();
 assert.equal(events.at(-1),"draft:reopened");
 reject=true;design="discard";
 await env.exitWorkshop("leave");
 assert.equal(events.at(-1),"confirm");
 reject=false;
 listeners.click();
 await buttons.okChoice.onclick();
 listeners.pagehide();
 await new Promise(done=>setTimeout(done,10));
 assert.deepEqual(events.slice(-2),["confirm","leave:"]);
 console.log("Draft checks passed: delayed imports, recovery, ordered writes, exit waits, failure prompts, retry succeeds")
})().catch(e=>{console.error(e);process.exitCode=1});

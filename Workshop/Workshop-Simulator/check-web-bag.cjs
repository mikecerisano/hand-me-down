// The browser's bag has to be there after a reload. No browser, app or network.
const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm");
const root=__dirname+"/Bridge/Web/";
const Recipe=require(root+"recipe.js"),Layout=require(root+"layout.js");
const design=name=>Recipe.check({...Recipe.examples[0],name,format:"handmedown-workshop-4",by:"",parts:Layout.standard("Compact")});
const key="hmd.workshop.bag.v1";
function shelf(){
 const data=new Map();
 return {data,getItem:k=>data.has(k)?data.get(k):null,setItem(k,v){data.set(k,String(v))}}
}
async function visit(localStorage){
 const nodes={},$=id=>nodes[id]??={open:false};
 const context=vm.createContext({$,window:{},Recipe,approvedSamples:[],say:()=>{},localStorage,blocked:()=>false});
 const source=fs.readFileSync(root+"bag.js","utf8").replace("const initialList=",
   "window.probe={replace:(p,old)=>change('replace',p,{recipe:old}),saved:()=>saved.map(row=>row.recipe.name),remove:p=>change('remove',p),help:()=>{updateHelp();return $('bagHelp').textContent}};const initialList=");
 vm.runInContext(source,context);
 await new Promise(setImmediate);
 return {...context.window.probe,label:()=>nodes.bagOpen.textContent,
   add:p=>{context.model=p;return nodes.addBag.onclick()}}
}
// The website's own editor with this bag and its saved draft. Only painting is left out.
const site=__dirname+"/../Workshop-Desk-Pocket/Source/Web/";
async function workbench(localStorage){
 const element=()=>({open:false,style:{setProperty(){}},append(){},before(){},remove(){},setAttribute(){},focus(){},
   addEventListener(){},showModal(){this.open=true},close(){this.open=false}});
 const nodes={},document={createElement:element,addEventListener(){},getElementById:id=>nodes[id]??=Object.assign(element(),{parentNode:element()})};
 const context=vm.createContext({document,window:{},addEventListener(){},matchMedia:()=>({matches:true}),localStorage,setTimeout,clearTimeout,Blob,
   Phone:{top(){}},Recipe,Layout,approvedSamples:[]});
 const run=code=>vm.runInContext(code,context);
 run(fs.readFileSync(site+"editor.js","utf8").replace(/^controls\(\);chooseImage\(sample\).*$/m,"")+"\ncontrols=()=>{};refresh=()=>{}");
 run(fs.readFileSync(root+"bag.js","utf8").replace("const initialList=","window.open=use;const initialList="));
 run(fs.readFileSync(site+"draft.js","utf8").replace(/addEventListener\("pagehide",keep\);/,"window.leave=keep;"));
 await new Promise(setImmediate);
 const settle=()=>new Promise(setImmediate);
 return {run,asking:()=>nodes.decision?.open===true,copy:()=>nodes.decisionCopy.textContent,
   open:async name=>{context.pick=name;await run("window.open(pick)")},
   tweak:grain=>run("snapshot();model.grain="+grain),undo:()=>run('$("undo").onclick()'),
   add:async()=>{nodes.addBag.onclick();await settle()},
   replace:async()=>{assert(nodes.decision.open,"nothing was asked");nodes.okChoice.onclick();await settle()},
   leave:()=>context.window.leave()}
}
async function sameName(){
 const older={...design("Gumdrop"),grain:10},newer={...design("Gumdrop"),grain:20};
 const disk=shelf(),grains=()=>JSON.parse(disk.data.get(key)).map(p=>p.grain);
 const start=async()=>{disk.data.clear();disk.setItem(key,JSON.stringify([newer,older]));return workbench(disk)};
 // The camera that was opened is the one replaced, and the newer one is left alone.
 let page=await start();
 await page.open(older);page.tweak(30);await page.add();
 assert.match(page.copy(),/replaces the one you opened/);
 await page.replace();
 assert.deepEqual(grains(),[20,30]);
 page.tweak(35);await page.add();await page.replace();
 assert.deepEqual(grains(),[20,35],"the camera just saved is the one being changed");
 // The draft remembers it through a reload.
 page=await start();
 await page.open(older);page.tweak(30);page.leave();
 page=await workbench(disk);
 assert.equal(page.run("model.grain"),30);
 await page.add();await page.replace();
 assert.deepEqual(grains(),[20,30]);
 // Undo goes back to the first camera, and to what is known about it.
 page=await start();
 await page.open(older);page.tweak(30);await page.open(newer);page.undo();
 assert.equal(page.run("model.grain"),30);
 await page.add();await page.replace();
 assert.deepEqual(grains(),[20,30]);
 // A camera from a file could be either of them. It goes in beside them and nothing is lost.
 page=await start();
 await page.open(older);page.run("read("+JSON.stringify(JSON.stringify({...older,grain:40}))+")");
 await page.add();
 assert.equal(page.asking(),false);
 assert.deepEqual(grains(),[40,20,10]);
 // With only one of that name there is no doubt, wherever this one came from.
 disk.setItem(key,JSON.stringify([older]));
 page=await workbench(disk);
 page.run("read("+JSON.stringify(JSON.stringify({...older,grain:50}))+")");
 await page.add();
 assert.doesNotMatch(page.copy(),/More than one/);
 await page.replace();
 assert.deepEqual(grains(),[50])
}
// The app's side of the bag, with replies that can be held back or refused.
async function app(){
 const nodes={},$=id=>nodes[id]??={open:false,focus(){}};
 const state={bag:true,hide:true,hidden:[],added:[]};
 const native={async postMessage(data){
  if(data.action==="list"){if(!state.bag)throw Error("busy");return JSON.stringify({rows:state.rows||[],skipped:0})}
  if(data.action==="add"){state.added.push(data.recipe);return JSON.stringify({rows:[],skipped:0})}
  if(data.action==="report"){
   await state.sending;
   if(state.offline)throw Error("Please try again.");
   return JSON.stringify({reported:true});
  }
  if(data.action==="hide"){
   if(!state.hide)throw Error("Please try again.");
   const reply=JSON.stringify(state.hidden=[...state.hidden,data.id]);
   await state.hold;return reply
  }
  if(data.action==="unhide")return JSON.stringify(state.hidden=[]);
  throw Error(data.action)
 }};
 const context=vm.createContext({$,window:{webkit:{messageHandlers:{workshop:native}}},Recipe,approvedSamples:[],
   say:s=>{context.said=s},blocked:()=>false,keepDesign:async()=>true,tileFor:()=>""});
 const start=async first=>{
  Object.assign(state,first);
  vm.runInContext(fs.readFileSync(root+"bag.js","utf8").replace("const initialList=",
    "draw=()=>{};window.probe={report,unhide:()=>hiding('unhide'),hidden:()=>[...hidden],asking:()=>$('decision').open};const initialList="),context);
  await new Promise(setImmediate)
 };
 return {state,start,context,nodes,probe:()=>context.window.probe}
}
async function hiding(){
 const id="c-"+"a".repeat(20);
 let page=await app();await page.start({});
 await page.probe().report(id);
 assert.match(page.context.said,/hidden on this device/);
 // Refused: it is only gone for this visit, and the message must not promise more.
 page=await app();await page.start({hide:false});
 await page.probe().report(id);
 assert.match(page.context.said,/^Thanks/);
 assert.match(page.context.said,/may be back/);
 assert.deepEqual(Array.from(page.probe().hidden()),[id]);
 // Brought back while the hide is still on its way.
 page=await app();
 let release;
 await page.start({hold:new Promise(done=>release=done)});
 const reporting=page.probe().report(id);
 await page.probe().unhide();
 release();await reporting;
 assert.deepEqual(Array.from(page.probe().hidden()),[]);
 assert.doesNotMatch(page.context.said,/hidden/);
 // The report fails: say it is hidden only while it still is.
 page=await app();await page.start({offline:true});
 await page.probe().report(id);
 assert.match(page.context.said,/hidden here, but the report didn’t send/);
 page=await app();
 let fail;
 await page.start({offline:true,sending:new Promise(done=>fail=done)});
 const failing=page.probe().report(id);
 await page.probe().unhide();
 fail();await failing;
 assert.deepEqual(Array.from(page.probe().hidden()),[]);
 assert.match(page.context.said,/didn’t send/);
 assert.doesNotMatch(page.context.said,/hidden/i)
}
// A bag that could not be read may hold the very camera this one came from.
async function unread(){
 const page=await app(),old={...design("Gumdrop"),grain:10};
 await page.start({bag:false});
 page.nodes.decision={open:false,showModal(){this.open=true},close(){this.open=false},addEventListener(){}};
 page.nodes.cancelChoice={focus(){},parentNode:{}};page.nodes.okChoice={before(){}};
 page.context.button=()=>({remove(){}});
 page.context.model={...old,grain:20};
 await page.nodes.addBag.onclick();
 assert.deepEqual(page.state.added,[]);
 assert.match(page.context.said,/Couldn’t/);
 Object.assign(page.state,{bag:true,rows:[{id:"old",recipe:old}]});
 await page.nodes.addBag.onclick();
 assert(page.probe().asking(),"it was added beside the old one without asking");
 assert.deepEqual(page.state.added,[])
}
(async()=>{
 const disk=shelf();
 let page=await visit(disk);
 await page.add(design("First"));await page.add(design("Second"));await page.add(design("Second"));
 page=await visit(disk);
 assert.deepEqual(Array.from(page.saved()),["Second","First"],"the bag was empty after a reload");
 assert.equal(page.label(),"Saved (2)");
 assert.doesNotMatch(page.help(),/until you reload/);
 await page.remove(design("Second"));
 page=await visit(disk);
 assert.deepEqual(Array.from(page.saved()),["First"]);

 // A replacement keeps the old camera's place, and still saves if another tab removed that one.
 await page.add(design("Newest"));
 await page.replace({...design("First"),grain:77},design("First"));
 page=await visit(disk);
 assert.deepEqual(Array.from(page.saved()),["Newest","First"]);
 await page.replace(design("Late"),design("Gone"));
 assert.deepEqual(Array.from(page.saved()),["Late","Newest","First"]);
 for(const p of [design("Late"),design("Newest"),{...design("First"),grain:77}])await page.remove(p);
 await page.add(design("First"));

 // Two tabs share one bag.
 const other=await visit(disk);
 await other.add(design("Elsewhere"));await page.add(design("Here"));
 assert.deepEqual(Array.from((await visit(disk)).saved()),["Here","Elsewhere","First"]);

 // A camera from a newer Workshop is counted and kept, never dropped.
 disk.data.set(key,JSON.stringify([{format:"future"},design("First")]));
 page=await visit(disk);
 assert.deepEqual(Array.from(page.saved()),["First"]);
 assert.match(page.help(),/1 unreadable/);
 await page.add(design("Next"));
 assert(JSON.parse(disk.data.get(key)).some(p=>p.format==="future"));

 disk.data.set(key,"{not json");
 page=await visit(disk);
 assert.deepEqual(Array.from(page.saved()),[]);
 await page.add(design("Again"));
 assert.deepEqual(Array.from((await visit(disk)).saved()),["Again"]);

 // Storage switched off or full: the bag still works, and says it won't last.
 const full={getItem:()=>null,setItem(){throw Error("full")}};
 page=await visit(full);
 await page.add(design("One"));await page.add(design("Two"));
 assert.deepEqual(Array.from(page.saved()),["Two","One"]);
 assert.match(page.help(),/until you reload/);
 await sameName();
 await hiding();
 await unread();
 console.log("Web bag checks passed: reload, same names, hidden cameras, an unread bag, removal, two tabs, newer designs, damaged and full storage")
})().catch(e=>{console.error(e);process.exitCode=1});

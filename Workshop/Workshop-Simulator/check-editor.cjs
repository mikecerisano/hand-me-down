// The assembled app editor in headless Chrome, talking to a stand-in for the app. No simulator, no network.
// Assemble first: python3 Bridge/assemble.py --app and python3 ../Workshop-Desk-Pocket/Source/Web/bundle.py
// SHOTS=/some/folder also keeps a picture of each state.
const {spawn}=require("node:child_process"),fs=require("node:fs"),os=require("node:os"),path=require("node:path");
const {pathToFileURL}=require("node:url"),assert=require("node:assert/strict");
const app=path.resolve(__dirname,"../../SnapshotDrawer/Workshop");
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),"Workshop-editor-"));
const Recipe=require("./Bridge/Web/recipe.js"),Layout=require("./Bridge/Web/layout.js");
const design=(name,more={})=>Recipe.check({...Recipe.examples[0],name,format:"handmedown-workshop-4",by:"",parts:Layout.standard("Compact"),...more});
const community=["a","b"].map((c,i)=>({id:"c-"+c.repeat(20),adds:i,downloads:0,recipe:design("Shared "+c.toUpperCase(),{by:"Someone"})}));
// Runs before the page. Behaves like WorkshopBridge for everything these checks touch.
function standIn(community,pier){
 const calls=window.calls=[],state=window.nativeState={rows:[],hidden:[],reportFails:false,bagFails:false};
 const id=text=>{let n=0;for(const c of text)n=(n*31+c.charCodeAt(0))>>>0;return n.toString(16).padStart(64,"0")};
 const list=()=>JSON.stringify({rows:state.rows.map(r=>({id:id(r),recipe:JSON.parse(r)})),skipped:0});
 window.webkit={messageHandlers:{workshop:{async postMessage(data){
  if(Object.values(data).some(v=>typeof v!=="string"))throw Error("The app only takes text");
  calls.push(data);
  switch(data.action){
   case "sample":return pier;
   case "list":return list();
   case "add":if(!state.rows.includes(data.recipe))state.rows.unshift(data.recipe);return list();
   case "remove":state.rows=state.rows.filter(r=>r!==data.recipe);return list();
   case "replace":if(state.bagFails)throw Error("full");state.rows=state.rows.map(r=>id(r)===data.replacing?data.recipe:r);return list();
   case "community":return JSON.stringify({items:community});
   case "report":if(state.reportFails)throw Error("offline");return JSON.stringify({reported:true});
   case "hidden":return JSON.stringify(state.hidden);
   case "hide":state.hidden.push(data.id);return JSON.stringify(state.hidden);
   case "unhide":state.hidden=[];return JSON.stringify(state.hidden);
   default:return "ok"
  }
 }}}}
}
const chrome=spawn("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
 ["--headless","--disable-gpu","--no-first-run","--disable-background-networking","--disable-sync","--disable-extensions",
  "--user-data-dir="+tmp,"--remote-debugging-pipe","about:blank"],{stdio:["ignore","ignore","ignore","pipe","pipe"]});
const waiting=new Map();
let serial=0,buffer="",sessionId;
chrome.stdio[4].setEncoding("utf8");
chrome.stdio[4].on("data",chunk=>{
 buffer+=chunk;
 for(let end;(end=buffer.indexOf("\0"))>=0;){
  const event=JSON.parse(buffer.slice(0,end));buffer=buffer.slice(end+1);
  const task=waiting.get(event.id);if(!task)continue;
  waiting.delete(event.id);
  if(event.error)task.no(Error(JSON.stringify(event.error)));else task.yes(event.result)
 }
});
const send=(method,params={})=>new Promise((yes,no)=>{
 waiting.set(++serial,{yes,no});
 chrome.stdio[3].write(JSON.stringify({id:serial,method,params,sessionId})+"\0")
});
async function run(expression){
 const r=await send("Runtime.evaluate",{expression,returnByValue:true,awaitPromise:true});
 if(r.exceptionDetails)throw Error(r.exceptionDetails.exception?.description||expression);
 return r.result.value
}
async function until(expression,what){
 for(let n=0;n<100;n++){if(await run(expression))return;await new Promise(done=>setTimeout(done,60))}
 throw Error("Timed out: "+(what||expression)+" · "+await run("$('msg').textContent+' / '+$('bagStatus').textContent"))
}
const click=(text,root="document")=>run(`(()=>{const b=[...${root}.querySelectorAll("button")].find(b=>b.textContent===${JSON.stringify(text)}&&b.offsetParent);
 if(!b)throw Error("No button: "+${JSON.stringify(text)});b.focus();b.click()})()`);
const key=async name=>{
 const code={Enter:13,ArrowLeft:37,Tab:9}[name];
 for(const type of ["keyDown","keyUp"])await send("Input.dispatchKeyEvent",{type,key:name,code:name,windowsVirtualKeyCode:code,...(name==="Enter"&&type==="keyDown"?{text:"\r"}:{})})
};
async function shot(name){
 if(!process.env.SHOTS)return;
 const {data}=await send("Page.captureScreenshot",{format:"png"});
 fs.writeFileSync(path.join(process.env.SHOTS,name+".png"),Buffer.from(data,"base64"))
}
const mouse=(type,x,y)=>send("Input.dispatchMouseEvent",{type,x,y,button:"left",buttons:type==="mouseReleased"?0:1,clickCount:1});
async function open(width,height,recipe="",gallery=false,origin=""){
 await send("Emulation.setDeviceMetricsOverride",{width,height,deviceScaleFactor:1,mobile:width<900});
 await send("Page.navigate",{url:"about:blank"});
 await send("Page.navigate",{url:pathToFileURL(path.join(app,"Mobile.html")).href});
 await until("document.readyState==='complete'&&typeof bootMobile==='function'","loading");
 await run(`bootMobile(${JSON.stringify(recipe)},"",true,${gallery},${JSON.stringify(origin)})`)
}
const checks={
 async "a reported camera leaves the gallery on this device"(){
  await open(390,844,"",true);
  await until("$('shelf').querySelectorAll('article').length===2","two gallery cameras");
  await run("nativeState.reportFails=true");
  await click("Report","$('shelf').querySelector('article')");
  assert.match(await run("$('decisionCopy').textContent"),/disappears from your gallery on this device/);
  await click("Report","$('decision')");
  await until("/didn’t send/.test($('bagStatus').textContent)","the failed report");
  assert.equal(await run("$('shelf').querySelectorAll('article').length"),1);
  assert.equal(await run("nativeState.hidden.length"),1);
  assert.equal(await run("document.activeElement.id"),"catalog");
  await shot("hidden-camera");
  // It stays away on the next visit, whatever the gallery sends back.
  await click("My Cameras","$('bag')");await click("Gallery","$('bag')");
  await until("$('shelf').querySelectorAll('article').length===1","still hidden");
  await click("Show 1 hidden camera");
  await until("$('shelf').querySelectorAll('article').length===2","shown again");
  assert.deepEqual(await run("nativeState.hidden"),[]);
  await run("nativeState.reportFails=false");
  for(const left of [1,0]){
   await click("Report","$('shelf').querySelector('article')");await click("Report","$('decision')");
   await until("/^Thanks/.test($('bagStatus').textContent)","the report");
   assert.equal(await run("$('shelf').querySelectorAll('article').length"),left)
  }
  assert(await run("[...$('shelf').querySelectorAll('button')].some(b=>b.textContent==='Show 2 hidden cameras')"));
  await shot("all-hidden")
 },
 async "a tweak can replace the camera in the bag or sit beside it"(){
  const names=()=>run("nativeState.rows.map(r=>JSON.parse(r).grain)");
  const first=design("Gumdrop",{grain:10}),second=design("Gumdrop",{grain:20});
  await open(390,844,JSON.stringify(first));
  await run(`nativeState.rows=${JSON.stringify([JSON.stringify(second),JSON.stringify(first)])}`);
  await click("Add to bag");
  // Already there, so there is nothing to ask.
  await until("/is in your bag/.test($('msg').textContent)");
  assert.equal(await run("$('decision').open"),false);
  await run("snapshot();model.grain=30;refresh()");
  await click("Add to bag");
  assert.equal(await run("$('decision').open"),true);
  await shot("replace");
  await click("Cancel","$('decision')");
  assert.deepEqual(await names(),[20,10]);
  await until("!$('otherChoice')","the extra answer to go");
  // Two share the name. The one that was opened is the one to replace.
  await click("Add to bag");await click("Replace","$('decision')");
  await until("/updated in your bag/.test($('msg').textContent)");
  assert.deepEqual(await names(),[20,30]);
  // Try learns which camera this one came from, and the editor learns when Try adds it.
  await run("model.grain=35;refresh();shootCamera()");
  await until("calls.at(-1).action==='live'");
  assert.equal(JSON.parse(await run("calls.at(-1).origin")).grain,30);
  await run("nativeState.rows=nativeState.rows.map(r=>JSON.parse(r).grain===30?calls.at(-1).recipe:r);finishLive(true)");
  await until("calls.at(-1).action==='list'");
  await click("Add to bag");
  assert.equal(await run("$('decision').open"),false);
  await until("/is in your bag/.test($('msg').textContent)");
  assert.deepEqual(await names(),[20,35]);
  await run("model.grain=40;refresh()");
  await click("Add to bag");await click("Keep both","$('decision')");
  await until("nativeState.rows.length===3");
  assert.deepEqual(await names(),[40,20,35]);
  // A new name is a new camera.
  await run("model.name='Bubblegum';refresh()");
  await click("Add to bag");
  assert.equal(await run("$('decision').open"),false);
  await until("nativeState.rows.length===4");
  await click("Submit to gallery");
  await until("!$('otherChoice')","the extra answer to go")
 },
 async "Replace never guesses between two cameras with one name"(){
  const grains=()=>run("nativeState.rows.map(r=>JSON.parse(r).grain)");
  const older=design("Gumdrop",{grain:10}),newer=design("Gumdrop",{grain:20}),tweak=design("Gumdrop",{grain:30});
  const start=async(bench,origin)=>{
   await open(390,844,JSON.stringify(bench),false,origin&&JSON.stringify(origin));
   await run(`nativeState.rows=${JSON.stringify([newer,older].map(p=>JSON.stringify(p)))};window.bagChanged(model)`);
   if(origin)await run(`window.benchResumed(model,${JSON.stringify(JSON.stringify(origin))})`)
  };
  // A resumed draft that says where it came from.
  await start(tweak,older);
  await run("nativeState.bagFails=true");
  await click("Add to bag");
  assert.match(await run("$('decisionCopy').textContent"),/replaces the one you opened/);
  await click("Replace","$('decision')");
  await until("/Couldn’t update/.test($('msg').textContent)");
  // The failed try has not forgotten it.
  await run("nativeState.bagFails=false");
  await click("Add to bag");await click("Replace","$('decision')");
  await until("/updated in your bag/.test($('msg').textContent)");
  assert.deepEqual(await grains(),[20,30]);
  // An older draft that doesn't.
  await start(tweak);
  await click("Add to bag");
  assert.equal(await run("$('decision').open"),false);
  await until("nativeState.rows.length===3");
  assert.deepEqual(await grains(),[30,20,10]);
  // Undo across a switch goes back to the first camera and its original, and the draft carries it.
  await start(older);
  await run("snapshot();model.grain=30;refresh()");
  await run(`switchDesign(${JSON.stringify(newer)},true)`);
  await run("$('undo').click()");
  await until("model.grain===30&&!switching","the first camera again");
  assert.equal(JSON.parse(await run("calls.filter(c=>c.action==='branch').at(-1).origin")).grain,10);
  await run("snapshot();model.grain=33;refresh();keepDesign()");
  assert.equal(JSON.parse(await run("calls.filter(c=>c.action==='draft').at(-1).origin")).grain,10);
  await click("Add to bag");await click("Replace","$('decision')");
  await until("/updated in your bag/.test($('msg').textContent)");
  assert.deepEqual(await grains(),[20,33])
 },
 async "moving a part can be felt"(){
  // Round numbers: a finder to the left, a shutter, and a timer to move between them.
  const parts=[{kind:"Finder",x:388,y:462,size:98},{kind:"Shutter",x:1060,y:100,size:85},{kind:"Timer",x:900,y:300,size:100}];
  await open(951,669,JSON.stringify(design("Feel",{parts})));
  await run("[...$('tabs').children].find(b=>b.textContent==='Parts').click()");
  const box=await run("$('back').getBoundingClientRect().toJSON()");
  const at=(x,y)=>[box.left+x*box.width/1200,box.top+y*box.height/790];
  const felt=()=>run("calls.filter(c=>c.action==='feel').map(c=>c.kind)");
  await mouse("mousePressed",...at(900,300));
  assert.deepEqual(await felt(),["lift"]);
  for(const x of [940,980,1020,1056,1058,1060,1062])await mouse("mouseMoved",...at(x,260));
  assert.deepEqual(await felt(),["lift","snap"],"one tap for one guide, however long it holds");
  // Off the edge of the body: it stops once, not at every step.
  for(const x of [1120,1160,1190,1198])await mouse("mouseMoved",...at(x,330));
  assert.deepEqual((await felt()).slice(2).filter(k=>k==="blocked"),["blocked"]);
  await mouse("mouseReleased",...at(1198,330));
  assert.equal((await felt()).at(-1),"placed");
  // Picking a part without moving it puts nothing down.
  const before=(await felt()).length;
  await mouse("mousePressed",...at(388,462));await mouse("mouseReleased",...at(388,462));
  assert.deepEqual((await felt()).slice(before),["lift"])
 },
 async "the keyboard keeps its place in the parts panel"(){
  for(const page of [undefined,path.resolve(__dirname,"../Workshop-Desk-Pocket/Source/Web/Workshop.html")]){
   if(page){
    await send("Emulation.setDeviceMetricsOverride",{width:1240,height:800,deviceScaleFactor:1,mobile:false});
    await send("Page.navigate",{url:"about:blank"});await send("Page.navigate",{url:pathToFileURL(page).href});
    await until("document.readyState==='complete'&&typeof source!=='undefined'&&!!source","the web editor")
   }else await open(1240,800);
   await run("[...$('tabs').children].find(b=>b.textContent==='Parts').click()");
   const focus=text=>run(`(()=>{const b=[...document.querySelectorAll('#toolsForPanel button,#panel button')].find(b=>b.textContent===${JSON.stringify(text)});
    if(!b)throw Error("No "+${JSON.stringify(text)});b.focus();return b===document.activeElement})()`);
   if(!page){await focus("Add parts");await key("Enter")}
   const count=await run("(model.parts||Layout.standard(model.body)).length");
   assert(await focus("+ Timer"));await key("Enter");
   assert.equal(await run("model.parts.length"),count+1);
   assert.equal(await run("document.activeElement.id"),"back",page||"app");
   assert.match(await run("$('msg').textContent"),/Timer added. Use the arrow keys/);
   const x=await run("model.parts.at(-1).x");
   await key("ArrowLeft");
   assert.notEqual(await run("model.parts.at(-1).x"),x,"the arrows move the part that was added");
   assert(await focus("Remove"));await key("Enter");
   assert.equal(await run("model.parts.length"),count);
   assert.equal(await run("document.activeElement.id"),"partName",page||"app");
   assert.equal(await run("$('msg').textContent"),"Timer removed");
   await focus("Layouts");await key("Enter");
   assert(await focus("Dive"));await key("Enter");
   assert.equal(await run("document.activeElement.textContent"),"Dive",page||"app");
   assert.equal(await run("document.activeElement.offsetParent!==null"),true);
   if(!page)await shot("layout-focus")
  }
 },
 async "sharing hands the app the camera, and its link opens on the web"(){
  const {host,sent}={host:"127.0.0.1",sent:design("Été",{by:"Zoë"})};
  await open(390,844,JSON.stringify(sent));
  await run("[...$('tabs').children].find(b=>b.textContent==='Recipe').click()");
  await click("Share recipe");
  await until("calls.at(-1).action==='share'");
  assert.deepEqual(JSON.parse(await run("calls.at(-1).recipe")),sent);
  await run("$('transfer').click()");
  await shot("transfer-in-app");
  await click("Share camera","$('handoff')");
  await until("calls.filter(c=>c.action==='share').length===2");
  assert.equal(await run("$('handoff').open"),false);
  // The website keeps nothing: the design is all in the part of the link a browser never sends.
  const asked=[],folder=path.resolve(__dirname,"../Workshop-Desk-Pocket/Source/Web");
  const server=require("node:http").createServer((q,r)=>{
   asked.push(q.url);const file=path.join(folder,path.basename(q.url)||"");
   fs.readFile(file,(e,data)=>{r.writeHead(e?404:200,{"Content-Type":"text/html; charset=utf-8"});r.end(e?"":data)})
  });
  await new Promise(done=>server.listen(0,host,done));
  try{
   // Sorted keys and no padding, as CameraLink writes it.
   const sorted=v=>Array.isArray(v)?v.map(sorted):v&&typeof v==="object"?Object.fromEntries(Object.keys(v).sort().map(k=>[k,sorted(v[k])])):v;
   const code=Buffer.from(JSON.stringify(sorted(sent))).toString("base64url");
   const link=`http://${host}:${server.address().port}/Workshop.html#camera=${code}`;
   for(const [agent,phone] of [["Mozilla/5.0 (iPhone; CPU iPhone OS 27_0 like Mac OS X) Safari",true],["Mozilla/5.0 (X11; Linux) Chrome",false]]){
    await send("Emulation.setUserAgentOverride",{userAgent:agent});
    await send("Page.navigate",{url:"about:blank"});await send("Page.navigate",{url:link});
    await until("typeof $==='function'&&$('handoff')?.open","the camera from the link");
    assert.equal(await run("$('parcelName').textContent"),"Été");
    assert.equal(await run("$('openInApp')?.getAttribute('href')??null"),phone?"handmedown://workshop#camera="+code:null);
    if(phone)await shot("link-on-iphone")
   }
   await click("Use this camera","$('handoff')");
   assert.equal(await run("model.name+model.by"),"ÉtéZoë");
   assert(!asked.some(url=>url.includes("camera")))
  }finally{server.close()}
 },
};
(async()=>{
 const {targetId}=await send("Target.createTarget",{url:"about:blank"});
 ({sessionId}=await send("Target.attachToTarget",{targetId,flatten:true}));
 await send("Page.enable");
 const pier="data:image/png;base64,"+fs.readFileSync(path.join(app,"workshop-pier.png.bin")).toString("base64");
 await send("Page.addScriptToEvaluateOnNewDocument",{source:`(${standIn})(${JSON.stringify(community)},${JSON.stringify(pier)})`});
 for(const [name,check] of Object.entries(checks)){await check();console.log("Passed:",name)}
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>{
 chrome.once("exit",()=>fs.rmSync(tmp,{recursive:true,force:true,maxRetries:5}));chrome.kill()
});

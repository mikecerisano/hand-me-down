// Fresh headless profile and anonymous local pipe. No existing browser or phone session.
const {spawn}=require("node:child_process"),fs=require("node:fs"),os=require("node:os"),path=require("node:path");
const {pathToFileURL}=require("node:url");
const assert=require("node:assert/strict");
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),"Workshop-touch-"));
const proc=spawn("/usr/bin/arch",["-arm64","/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
 "--headless","--disable-gpu","--no-first-run","--disable-background-networking","--disable-sync","--disable-extensions",
 "--user-data-dir="+tmp,"--remote-debugging-pipe","about:blank"],{stdio:["ignore","ignore","ignore","pipe","pipe"]});
const tasks=new Map();
let id=0,buffer="",sessionId;
proc.stdio[4].setEncoding("utf8");
proc.stdio[4].on("data",chunk=>{
 buffer+=chunk;
 while(buffer.includes("\0")){
  const i=buffer.indexOf("\0"),event=JSON.parse(buffer.slice(0,i));
  buffer=buffer.slice(i+1);if(!tasks.has(event.id))continue;
  const {res,rej}=tasks.get(event.id);tasks.delete(event.id);
  if(event.error)rej(Error(JSON.stringify(event.error)));else res(event.result)
 }
});
const send=(method,params={})=>new Promise((res,rej)=>{
 tasks.set(++id,{res,rej});
 proc.stdio[3].write(JSON.stringify({id,method,params,sessionId})+"\0")
});
const run=async expression=>{
 const result=await send("Runtime.evaluate",{expression,returnByValue:true,awaitPromise:true});
 if(result.exceptionDetails)throw Error(result.exceptionDetails.exception?.description||"Evaluation failed");
 return result.result.value
};
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const shot=async name=>{
 const {data}=await send("Page.captureScreenshot");
 fs.writeFileSync(path.join(__dirname,"../../Checks",name+".png"),Buffer.from(data,"base64"))
};
const timer=setTimeout(()=>{proc.kill();process.exitCode=1},52000);
proc.on("exit",()=>{clearTimeout(timer);fs.rmSync(tmp,{recursive:true,force:true})});
(async()=>{
 const {targetId}=await send("Target.createTarget",{url:"about:blank"});
 sessionId=(await send("Target.attachToTarget",{targetId,flatten:true})).sessionId;
 await send("Emulation.setDeviceMetricsOverride",{width:390,height:844,mobile:true,deviceScaleFactor:2});
 await send("Emulation.setTouchEmulationEnabled",{enabled:true,maxTouchPoints:3});
 await send("Page.navigate",{url:pathToFileURL(path.resolve(__dirname,"../Web/Workshop.html")).href});
 for(let i=0;i<60&&!await run('typeof source!=="undefined"&&!!source');i++)await sleep(100);
 await run('document.fonts.ready.then(()=>true)');
 await shot("body");
 const compact=await run('$("back").getBoundingClientRect().width');
 await run('$("expand").click()');
 assert(await run('panel==="Parts"&&document.body.classList.contains("full")'));
 assert((await run('$("back").getBoundingClientRect().width'))>compact);
 await shot("expanded");
 await run('$("zoomPart").click()');
 await shot("detail");
 assert(await run('document.body.classList.contains("detail")'));
 await run('$("zoomPart").click()');
 const rect=await run('$("back").getBoundingClientRect().toJSON()');
 const pos=(x,y,id=0)=>({x:rect.left+x*rect.width/1200,y:rect.top+y*rect.height/790,id});
 const touch=(type,...touchPoints)=>send("Input.dispatchTouchEvent",{type,touchPoints});
 const start=await run("json()");
 await touch("touchStart",pos(1060,100));await touch("touchMove",pos(1000,140));await touch("touchEnd");
 const moved=await run('Recipe.check(model).parts');
 assert(moved[4].y>315,"dial should shift");
 await run('$("undo").click()');assert.equal(await run("json()"),start);
 await touch("touchStart",pos(1030,100));await touch("touchStart",pos(1030,100),pos(1090,100,1));
 await touch("touchMove",pos(1006,100),pos(1114,100,1));await touch("touchEnd");
 const pinch=await run("Recipe.check(model).parts[1].size");
 assert(pinch>90,"pinch failed");
 await shot("phone-parts");
 await run('$("undo").click()');assert.equal(await run("json()"),start);
 await touch("touchStart",pos(1060,100));await touch("touchMove",pos(380,430));await touch("touchEnd");
 assert.equal(await run("Recipe.check(model).parts[0].x"),388);
 await run('$("expand").click();$("tabs").children[0].click()');
 const r=await run('$("trigger").getBoundingClientRect().toJSON()');
 await touch("touchStart",{x:r.x+r.width/2,y:r.y+r.height/2,id:0});await touch("touchEnd");await sleep(220);
 assert(await run("proof"),"moved shutter");
 await run('$("tabs").children[3].click();$("halation").value=190;$("halation").dispatchEvent(new Event("input"));refresh()');
 await run('$("streak").value=86;$("streak").dispatchEvent(new Event("input"));refresh()');
 await sleep(140);await shot("phone-lens");
 await run('$("expand").click()');await shot("full-print");
 for(const [width,height] of [[320,568],[430,932],[844,390],[390,844]]){
  await send("Emulation.setDeviceMetricsOverride",{width,height,mobile:true,deviceScaleFactor:2});
  await sleep(150);
  for(const i of [0,1,2,3,4]){
   await run('$("tabs").children['+i+'].click()');
   const sizes=await run('(()=>{const d=document.querySelector(".desk"),a=$("back").getBoundingClientRect(),b=$("photo").getBoundingClientRect();return [d.scrollWidth-d.clientWidth,document.documentElement.scrollWidth-innerWidth,d.clientHeight,a.width,b.width,b.height]})()');
   assert(sizes[0]<2&&sizes[1]<2&&sizes[2]>110&&((i===4)||(i<2?sizes[3]>100:sizes[4]>100&&sizes[5]>45)),JSON.stringify({width,i,sizes}));
   if(i===3&&width===844)await shot("landscape");
  }
 }
 await run('$("tabs").children[0].click();document.querySelectorAll(".bodies button")[3].click();$("expand").click();$("match").click()');
 await shot("phone-cinema");
 await run('$("expand").click();$("bagOpen").click();$("catalog").click()');
 await sleep(160);
 assert(await run('$("shelf").children.length===8'));
 await shot("bag");
 await run('$("shelf").children[0].querySelector(".cover").click()');
 assert(await run('model.name==="Pier 88"&&model.streak>0'));
 await shot("pier");
 await run('$("expand").click()');
 await run('$("expand").click()');
 console.log("PASS · 5 tabs at 320, 390, 430 and landscape 844");
 assert(await run("document.documentElement.scrollWidth<=390"));
 console.log("PASS · drag, neighbour shift, undo, two touches at "+pinch+"%, finder protection, relocated shutter and Lens at 390");
 const sampleRecipe=JSON.parse(await run("json()"));
 sampleRecipe.by="Bluebird";sampleRecipe.name="Pier 88";
 const data=JSON.stringify(sampleRecipe);
 const digest=require("node:crypto").createHash("sha256").update(data).digest("hex");
 const go=async name=>{
  await send("Page.navigate",{url:pathToFileURL(path.resolve(__dirname,"../Web/"+name+".html")).href});
  await sleep(150);
  for(let i=0;i<60&&!await run('document.readyState==="complete" && !!document.getElementById("'+(name==="Review"?"candidate":"back")+'")');i++)await sleep(100);
 };
 await go("Review");
 await run('window.openCandidate=async text=>{const f=new DataTransfer();f.items.add(new File([text],"recipe.json"));$("candidate").files=f.files;await $("candidate").onchange()};URL.createObjectURL=b=>{window.exported=b;return "blob:example"};HTMLAnchorElement.prototype.click=function(){}');
 await run("openCandidate("+JSON.stringify(data)+")");
 assert.equal(await run('$("maker").textContent'),"By Bluebird");
 assert(await run('$("sendBack").disabled'));
 await run('$("reason").value="Try a shorter credit. The camera itself is ready.";$("reason").oninput();$("sendBack").click()');
 const response=JSON.parse(await run("window.exported.text()"));
 assert.deepEqual(response.recipe,sampleRecipe);
 await shot("phone-review");
 await run('$("approve").click()');
 assert.deepEqual(JSON.parse(await run("window.exported.text()")),{sha256:digest,id:"workshop.pier-88",revision:1});
 await run('openCandidate("{}")');
 assert(await run('$("reviewGrid").hidden&&active===null'));
 await go("Workshop");
 await run("read("+JSON.stringify(JSON.stringify(response))+")");
 assert.equal(await run('$("reason").textContent'),response.reason);
 assert.deepEqual(JSON.parse(await run("json()")),sampleRecipe);
 console.log("PASS · review, blank reason blocked, exact hash, invalid replacement, return for changes with no feedback leak");
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>{sessionId=undefined;send("Browser.close")});

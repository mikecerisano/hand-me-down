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
const timer=setTimeout(()=>{proc.kill();process.exitCode=1},105000);
proc.on("exit",()=>{clearTimeout(timer);fs.rmSync(tmp,{recursive:true,force:true})});
(async()=>{
 const {targetId}=await send("Target.createTarget",{url:"about:blank"});
 sessionId=(await send("Target.attachToTarget",{targetId,flatten:true})).sessionId;
 await send("Emulation.setDeviceMetricsOverride",{width:390,height:844,mobile:true,deviceScaleFactor:2});
 await send("Emulation.setTouchEmulationEnabled",{enabled:true,maxTouchPoints:3});
 await send("Page.navigate",{url:pathToFileURL(process.argv[2]?path.resolve(process.argv[2]):path.resolve(__dirname,"../Web/Workshop.html")).href});
 for(let i=0;i<60&&!await run('document.readyState==="complete"&&typeof source!=="undefined"&&!!source');i++)await sleep(100);
 const base=process.env.WORKSHOP_BASE;
 const navigate=async(url,ready)=>{
   await send("Page.navigate",{url});await sleep(180);
   for(let i=0;i<80;i++){if(await run('document.readyState==="complete"&&('+ready+')'))return;await sleep(100)}
   throw Error("Missing "+ready+" at "+await run("location.pathname"))
 };
 const size=async(width,height)=>{
   await send("Emulation.setDeviceMetricsOverride",{width,height,mobile:true,deviceScaleFactor:1});
   await sleep(100)
 };
 for(const [w,h] of [[1280,850],[390,844],[320,568]]){
   await size(w,h);
   await navigate(base,'!!document.querySelector(".make")');
   await run('document.fonts.ready.then(()=>document.querySelector("#workshop").scrollIntoView({block:"center",behavior:"instant"}))');
   await sleep(240);
   assert(await run('document.documentElement.scrollWidth<=innerWidth&&[...document.querySelectorAll(".parts-display img")].every(i=>i.naturalWidth>0)'));
   assert(await run('document.querySelector(".beta").href==="https://testflight.apple.com/join/16udURQ9"'));
   await shot("website-"+w)
 }
 await size(1280,850);
 await run('document.querySelector(".make").click()');
 await sleep(400);
 for(let i=0;i<70&&!await run('typeof source!=="undefined"&&!!source&&document.readyState==="complete"');i++)await sleep(100);
 assert(await run('model.name==="Gumdrop"&&panel==="Parts"&&!!source'));
 assert(!await run('performance.getEntriesByType("resource").some(e=>/dogs.jpg|pub.jpg|neon.jpg|offline.html/.test(e.name))'));
 await shot("site-editor");
 await run('window.copied="";Object.defineProperty(navigator,"clipboard",{value:{writeText:async s=>{window.copied=s}}});model.by="Café 🎞";$("transfer").click();$("copyLink").click()');
 const url=await run('window.copied'),expected=await run('json()');
 assert(url.startsWith(base+"workshop/index.html#camera="));
 await size(390,844);
 await navigate(base,'!!document.querySelector(".make")');
 await navigate(url,'!!document.getElementById("handoff")?.open&&!!source');
 assert(await run('location.hash===""&&$("parcelName").textContent==="Gumdrop"&&model.name!=="Gumdrop"'));
 await shot("phone-link");
 await run('$("loadTransfer").click()');assert.equal(await run("json()"),expected);
 await run('location.hash="camera=!*"');await sleep(150);
 assert(await run('$("handoff").open&&$("loadTransfer").hidden&&$("transferNote").textContent.includes("Incomplete")'));
 await run('$("closeTransfer").click()');
 assert.equal(await run("json()"),expected);
 console.log("PASS site 1280,390,320, camera CTA, TestFlight link, lazy photo requests, mock copy, phone link round trip and invalid link");
 const file=pathToFileURL(path.resolve(__dirname,"../../Site/hand-me-down/index.html")).href;
 await navigate(file,'!!document.querySelector(".make")');
 await run('document.querySelector(".make").click()');await sleep(240);
 for(let i=0;i<70&&!await run('typeof source!=="undefined"&&!!source&&document.readyState==="complete"');i++)await sleep(100);
 assert(await run('model.name==="Gumdrop"&&!!source&&panel==="Parts"&&location.pathname.endsWith("offline.html")'));
 console.log("PASS Finder file preview");
 await run('Object.defineProperties(navigator,{canShare:{value:o=>!!o.files.length},share:{value:async o=>{window.sent=await o.files[0].text()}},clipboard:{value:{writeText:async()=>{throw Error("unavailable")}}}});$("transfer").click()');
 assert(await run('!$("shareFile").hidden&&$("copyLink").hidden'));
 await run('$("shareFile").onclick()');
 assert.equal(await run('window.sent'),await run('json()'));
 await run('$("copyText").onclick()');
 assert(await run('!$("manualCopy").hidden&&$("manualCopy").value===json()'));
 console.log("PASS mocked system share file contents and clipboard fallback");
 await size(1440,960);
 const preview=pathToFileURL(path.resolve(__dirname,"../../Preview.html")).href;
 await navigate(preview,'!!document.querySelector("iframe")');
 const start=(await send("Page.getFrameTree")).frameTree.childFrames[0].frame;
 for(const [index,w,h] of [[1,951,669],[0,390,844],[3,844,390],[2,1024,768],[3,768,1024]]){
   await run('(document.querySelectorAll("button")['+index+']).click()');await sleep(160);
   const rect=await run('(()=>{const f=document.querySelector("iframe"),r=f.getBoundingClientRect();return [f.clientWidth,f.clientHeight,r.bottom,r.top]})()');
   assert(rect[0]===w&&rect[1]===h&&rect[2]<960&&rect[3]>0,JSON.stringify(rect));
   const current=(await send("Page.getFrameTree")).frameTree.childFrames[0].frame;
   assert.equal(current.loaderId,start.loaderId);
   if(w===951)await shot("preview");
 }
 console.log("PASS preview phone, Duo, tablet and rotation without reloading the editor");
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>{sessionId=undefined;send("Browser.close")});

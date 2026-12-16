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
 await run('document.fonts.ready.then(()=>true)');
 const resize=async(width,height)=>{
  await send("Emulation.setDeviceMetricsOverride",{width,height,mobile:true,deviceScaleFactor:1});
  await sleep(100)
 };
 for(const [i,name] of [[0,"pier88"],[1,"breakwater"],[2,"gumdrop"],["Dial","dial"],["Play","play"],["Screw","screw"],["Meter","meter"]]){
  const data=await run(typeof i==="number"?'set(approvedSamples['+i+'].recipe);$("back").toDataURL("image/webp",.9)':
  '(()=>{const c=document.createElement("canvas");c.width=420;c.height=228;c.previewPart="'+i+'";Surface(c,model,$("photo"));return c.toDataURL("image/webp",.92)})()');
  fs.writeFileSync(path.join(__dirname,"../../Checks",name+".webp"),Buffer.from(data.split(",")[1],"base64"))
 }
 for(const [width,height,name] of [[951,669,"duo"],[669,951,"duo-portrait"],[768,1024,"pad-portrait"],[1024,768,"pad"],[1366,1024,"pro"],[820,1180,"air"],[390,844,"pocket"],[844,390,"sideways"],[320,568,"mini"]]){
  await resize(width,height);
  await run('set(approvedSamples[1].recipe);$("tabs").children[0].click()');
  for(let i=0;i<5;i++){
   await run('$("tabs").children['+i+'].click()');
   await sleep(60);
   const dims=await run('(()=>{const desk=document.querySelector(".desk"),r=el=>el.getBoundingClientRect(),pic=r(proof?$("photo"):$("back"));return [desk.scrollWidth-desk.clientWidth,document.documentElement.scrollWidth-innerWidth,desk.clientHeight,pic.width,pic.height,pic.bottom,pic.left,r($("tabs")).right]})()');
   assert(dims[0]<2&&dims[1]<2&&dims[2]>105&&dims[7]<=width+1&&(i===4||dims[3]>100&&dims[4]>60&&dims[5]<=height+1&&dims[6]>=-1),JSON.stringify({name,i,dims}));
   if(i===1){
    await run('document.querySelector(".filters").children[2].click()');
    assert(await run('[...document.querySelectorAll(".drawer button:not([hidden])")].every(b=>b.dataset.group==="Film")'));
    await run('document.querySelector(".filters").children[0].click()')
   }
   if(i===1||i===3||i===0)await shot(name+["-body","-parts","","-lens"][i])
  }
  console.log("PASS",name,width,height);
 }
 await resize(390,844);
 await run('$("tabs").children[0].click();$("files").click();$("transfer").click()');
 assert(await run('$("handoff").open&&!$("parcel").hidden'));
 await shot("send");
 const previous=await run("json()");
 const raw=await run('JSON.stringify({...approvedSamples[0].recipe,by:"Sépia 🎞"})');
 await run('$("inbound").click();window.paste=s=>{$("incoming").value=s;$("incoming").dispatchEvent(new Event("input"))};paste('+JSON.stringify(raw)+')');
 assert(await run('!$("loadTransfer").hidden'));
 assert.equal(await run("json()"),previous);
 await shot("receive");
 await run('paste("{}")');assert(await run('$("loadTransfer").hidden&&$("parcel").hidden'));
 await run('paste("x".repeat(8193))');assert(await run('$("transferNote").textContent.includes("8 KB")'));
 await run('$("closeTransfer").click()');assert.equal(await run("json()"),previous);
 await run('$("transfer").click();$("inbound").click();window.pickFile=async raw=>{const dt=new DataTransfer();dt.items.add(new File([raw],"cam.json"));$("transferFile").files=dt.files;await $("transferFile").onchange({target:$("transferFile")})};pickFile('+JSON.stringify(raw)+')');
 await run('$("loadTransfer").click()');assert.deepEqual(JSON.parse(await run('json()')),JSON.parse(raw));
 await run('$("undo").click()');assert.equal(await run("json()"),previous);
 console.log("PASS staged transfer, malformed, oversize, cancel, file, unicode, apply and undo");
 await run('for(let i=0;i<11;i++){model.name="Sample "+i;$("addBag").click()};$("bagOpen").click()');
 assert.equal(await run('document.querySelectorAll("#shelf article").length'),9);
 await run('document.querySelector(".pages button:last-child").click()');
 assert.equal(await run('document.querySelectorAll("#shelf article").length'),2);
 await run('$("bagDone").click()');await sleep(100);assert(await run('!$("shelf").children.length'));
 console.log("PASS bounded camera shelf and canvas release");
 await resize(1366,1024);
 await run('set(approvedSamples[1].recipe);$("tabs").children[2].click()');
 for(const frame of ["4:3","1:1","2.39:1"]){
   const dims=await run(`(async()=>{
     model.frame="${frame}";refresh();const w=()=>$("photo").getBoundingClientRect().width;
     const before=w(),slider=$("exposure");slider.value=7;slider.dispatchEvent(new Event("input"));
     await new Promise(r=>requestAnimationFrame(r));const drag=w(),width=$("photo").width;
     slider.dispatchEvent(new Event("change"));
     return [before,drag,w(),width,$("photo").width]
   })()`);
   assert(dims[3]===400&&dims[4]===1000&&Math.abs(dims[0]-dims[1])<2&&dims[0]===dims[2],JSON.stringify({frame,dims}))
 }
 await run(`(async()=>{
    const c=document.createElement("canvas");c.width=3000;c.height=2000;
    const g=c.getContext("2d");g.fillStyle="#fafa2a";g.fillRect(0,0,c.width,c.height);
    const f=await new Promise(r=>c.toBlob(r));
    await new Promise(r=>{addEventListener("workshopimage",()=>r(),{once:true});chooseImage(URL.createObjectURL(f))})
 })()`);
 assert(await run('image.width===1800&&image.height===1200&&source.w===1000&&source.h===418'));
 console.log("PASS stable tablet slider geometry in three crops, personal image working size and scope print");
 await resize(390,844);
 await run('$("bagOpen").click();$("catalog").click()');
 const ready='[...document.querySelectorAll("#shelf article canvas")].map(c=>!!c.dataset.ready)';
 for(let i=0;i<60&&!(await run(ready))[0];i++)await sleep(50);
 let loaded=await run(ready);
 assert(loaded[0]&&!loaded.at(-1),JSON.stringify(loaded));
 await run('$("bag").scrollTop=$("bag").scrollHeight');
 for(let i=0;i<60&&!(await run(ready)).at(-1);i++)await sleep(50);
 assert((await run(ready)).at(-1));
 await run('$("bagDone").click();$("tabs").children[3].click();document.querySelector(".desk").scrollTop=10000');
 for(let i=0;i<60&&!await run('document.querySelector("#panel canvas.mini").dataset.ready');i++)await sleep(50);
 assert(await run('!!document.querySelector("#panel canvas.mini").dataset.ready'));
 console.log("PASS on-demand shelf and Lens previews after scrolling");
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>{sessionId=undefined;send("Browser.close")});

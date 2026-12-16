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
 if(process.env.SLOW)await send("Emulation.setCPUThrottlingRate",{rate:4});
 const result=await run(`(async()=>{
 await document.fonts.ready;
 const metrics={},work=[],baseRefresh=refresh;refresh=(...args)=>{const t=performance.now();baseRefresh(...args);work.push(performance.now()-t)};
 const measure=(key,fn)=>{const t=performance.now();fn();metrics[key]=performance.now()-t};
 const waitFrame=()=>new Promise(r=>requestAnimationFrame(r));
 const bytes=()=>Array.from(document.querySelectorAll("canvas")).reduce((s,c)=>s+c.width*c.height*4,0);
 const fingerprint=()=>{const c=$("photo"),d=c.getContext("2d").getImageData(0,0,c.width,c.height).data;let s=17;for(let j=0;j<d.length;j++)s=(Math.imul(s,31)+d[j])>>>0;return s};
 set({...approvedSamples.find(p=>p.recipe.name==="Pier 88").recipe, frame:"4:3"});
 for(const [tab,id] of [[2,"exposure"],[3,"span"],[3,"halation"]]){
  measure("open"+id,()=>$("tabs").children[tab].click());
  const slider=$(id),samples=[],size=[],costs=[];slider.focus({preventScroll:true});
  for(let i=0;i<17;i++){
   const t=performance.now();
   slider.value=id==="exposure"?i-7:17+i*4;
   slider.dispatchEvent(new Event("input"));
   await waitFrame();
   if(i>=3){samples.push(performance.now()-t);costs.push(work.at(-1))}
   size.push($("photo").width)
  }
  const end=performance.now();
  slider.dispatchEvent(new Event("change"));await waitFrame();await waitFrame();
  samples.sort((a,b)=>a-b);
  metrics[id]={work:costs.sort((a,b)=>a-b)[7],median:samples[7],worst:samples.at(-1),settle:performance.now()-end,hash:fingerprint(),width:$("photo").width,draft:Math.min(...size)};
 }
 $("bagOpen").click();measure("openCatalog",()=>$("catalog").click());$("bagDone").click();await waitFrame();await waitFrame();
 metrics.afterBagClose=bytes();
 $("rollOpen").click();
 for(let i=0;i<100&&!$("strip").lastChild.querySelector("canvas").height;i++)await waitFrame();
 await new Promise(r=>setTimeout(r,1300));
 metrics.stripBytes=[...$("strip").querySelectorAll("canvas")].reduce((s,c)=>s+c.width*c.height*4,0);
 $("rollDone").click();return metrics
})()`);
 console.log(JSON.stringify(result,null,2))
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>{sessionId=undefined;send("Browser.close")});

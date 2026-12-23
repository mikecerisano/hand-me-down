// Proof roll in the app and on the website shows pictures and plain words, whatever the two renderers think of each other.
const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm");
const labelsIn=folder=>[...fs.readFileSync(folder+"/index.html","utf8").match(/<div id="engines"[^>]*>(.*?)<\/div>/)[1].matchAll(/<button>(.*?)<\/button>/g)].map(m=>m[1]);
const app="Bridge/Web",site="../Workshop-Desk-Pocket/Source/Web",labels=labelsIn(app);
const jargon=/swift|browser|channel|renderer|workshop/i;
const settle=()=>new Promise(done=>setTimeout(done,160));
function element(){
 const seen=[];
 let text="";
 return {seen,classList:{toggle(){}},style:{},attributes:{},children:[],
   get textContent(){return text},set textContent(v){text=v;seen.push(v)},
   setAttribute(k,v){this.attributes[k]=v},prepend(c){this.children.unshift(c)},append(c){this.children.push(c)},
   replaceChildren(){this.children=[]},querySelector(){return this.children[0]},contains:()=>false,
   addEventListener(){},getContext:()=>({drawImage(){},putImageData(image){shown=image.data[0]}}),
   showModal(){this.open=true},close(){this.open=false;this.onclose?.()}}
}
let shown;
async function open(reply,folder=app){
 const nodes={},saves=[],$=id=>nodes[id]??=element();
 const modes=labelsIn(folder).map(label=>Object.assign(element(),{textContent:label}));
 $("engines").querySelectorAll=()=>modes;$("cat").hidden=true;
 // Only the app and the Mac copy have a bridge. The website passes no reply.
 const native=reply&&{async postMessage(data){
   if(data.action==="render")return reply();
   if(data.action==="print"){saves.push(atob(data.bytes).charCodeAt(0));if(saves.length>1)throw Error("full");return "saved"}
 }};
 const base=()=>({w:2,h:1,frame:"4:3",pixels:{data:new Uint8ClampedArray(8).fill(10)}});
 const recipe={name:"Night bus",frame:"4:3",format:"handmedown-workshop-5"};
 const context=vm.createContext({$,window:native?{webkit:{messageHandlers:{workshop:native}}}:{},sample:"pier",source:base(),model:recipe,
   document:{createElement:element,activeElement:null},atob,btoa,setTimeout,
   ImageData:class{constructor(data){this.data=data}},Image:class{async decode(){}},
   Recipe:{check:p=>p},PrintEngine:{render:(_,__,out)=>out.fill(20)},developSource:base,bundledImage:async url=>url,
   blocked:()=>false,finishDrag(){},refresh(){},say(){},json:()=>"{}",releaseCanvases(){},proofZoom:{reset(){}},
   pressed:(b,on)=>b.setAttribute("aria-pressed",String(on)),
   button(into,label,click){const b=element();b.textContent=label;b.onclick=click;into.append(b);return b}});
 vm.runInContext(fs.readFileSync(folder+"/roll.js","utf8"),context);
 $("rollOpen").onclick();
 await settle();
 return {$,modes,saves,status:()=>$("rollStatus").textContent}
}
(async()=>{
 const visible=labels.join(" ");
 assert.doesNotMatch(visible,jargon,"print buttons: "+visible);
 assert.equal(labels.length,2);
 // One value out, and still nothing to report. The finished print replaces the preview by itself.
 let roll=await open(()=>btoa(String.fromCharCode(...Array(8).fill(21))));
 assert.equal(roll.status(),"");
 assert.equal(shown,21);
 for(const id of ["rollStatus","saveProof","saveNote"])
   assert.doesNotMatch(roll.$(id).seen.join(" "),jargon,id);
 roll.modes[0].onclick();
 assert.equal(shown,10);
 assert(roll.$("saveProof").disabled);
 roll.modes[1].onclick();
 assert.equal(shown,21);
 assert.equal(roll.$("saveProof").textContent,"Save print");
 await roll.$("saveProof").onclick();
 assert.equal(roll.saves[0],21);
 assert.match(roll.$("saveNote").textContent,/saved/);
 await roll.$("saveProof").onclick();
 assert.match(roll.$("saveNote").textContent,/Try again/);
 // The final print can fail. The preview stays, and says what it is.
 roll=await open(()=>{throw Error("busy")});
 assert.equal(shown,20);
 assert.match(roll.status(),/quick preview/i);
 assert.doesNotMatch(roll.status(),jargon);
 // The website has one print to show, and nothing to compare it with.
 roll=await open(null,site);
 assert.equal(shown,20);
 assert.deepEqual(roll.modes.filter(b=>!b.hidden).map(b=>b.textContent),["Original","My look"]);
 assert.equal(roll.status(),"");
 for(const id of ["rollStatus","saveProof","saveNote"])
   assert.doesNotMatch(roll.$(id).seen.join(" "),jargon,id);
 // The Mac copy still compares the two.
 roll=await open(()=>btoa(String.fromCharCode(...Array(8).fill(20))),site);
 assert.deepEqual(roll.modes.map(b=>b.textContent),["Original","Workshop","Swift"]);
 assert.equal(roll.status(),"Swift and Workshop match exactly.");
 const parts=fs.readFileSync("Bridge/Web/parts.js","utf8");
 assert.doesNotMatch(parts,/REC are decorative/);
 assert.match(parts,/REC films/);
 console.log("Proof roll and part notes speak plainly")
})().catch(e=>{console.error(e);process.exitCode=1});

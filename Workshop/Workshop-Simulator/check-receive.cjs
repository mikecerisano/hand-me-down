// A pasted link holds the whole camera, and a submission that never left can be sent again. No browser, app or network.
const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm");
const root=__dirname+"/Bridge/Web/",desk=__dirname+"/../Workshop-Desk-Pocket/Source/Web/";
const Recipe=require(root+"recipe.js"),Layout=require(root+"layout.js");
const design=Recipe.check({...Recipe.examples[0],name:"Sépia",format:"handmedown-workshop-4",by:"",parts:Layout.standard("Compact")});
const element=()=>({open:false,disabled:false,hidden:false,textContent:"",value:"",children:[],classList:{add(){},remove(){}},
 append(){},before(){},remove(){this.gone=true},replaceChildren(){this.children=[]},focus(){},addEventListener(){},
 getContext:()=>({}),showModal(){this.open=true},close(){this.open=false}});
function page(){
 const nodes={},$=id=>nodes[id]??=element();
 return {nodes,$}
}
function paste(folder){
 const {nodes,$}=page();
 vm.runInNewContext(fs.readFileSync(folder+"transfer.js","utf8"),{$,window:{},location:{protocol:"about:",hash:""},document:{createElement:element},
   navigator:{userAgent:""},addEventListener(){},Recipe,Surface(){},image:null,pressed(){},Blob,TextDecoder,TextEncoder,atob,btoa,Uint8Array,URL});
 return text=>{$("incoming").oninput({target:{value:text}});return {found:!nodes.loadTransfer.hidden,name:$("parcelName").textContent,note:$("transferNote").textContent}}
}
const code=Buffer.from(JSON.stringify(design)).toString("base64url"),link="https://handmedown.camera/workshop/#camera="+code;
for(const folder of [root,desk]){
 const receive=paste(folder);
 for(const text of [link,"  "+link+"\n","Look what I made! "+link+" Try it","handmedown://workshop#camera="+code,JSON.stringify(design)]){
   const got=receive(text);
   assert(got.found,folder+text.slice(0,40)+got.note);
   assert.equal(got.name,"Sépia")
 }
 for(const text of [link.slice(0,-40),"https://handmedown.camera/workshop/#camera="]){
   const got=receive(text);
   assert(!got.found);assert.match(got.note,/link is incomplete/)
 }
 assert(!receive("https://example.com/").found);
 assert.match(receive("x".repeat(8193)).note,/8 KB/);
 // The longest link the app will open has to fit in the box.
 const room=Number(fs.readFileSync(folder+"index.html","utf8").match(/id="incoming"[^>]*maxlength="(\d+)"/)[1]);
 assert(room>="https://handmedown.camera/workshop/#camera=".length+Math.ceil(8192*4/3))
}
(async()=>{
 const {nodes,$}=page(),buttons=[],notes=[];
 let known=false;
 const row={token:"1".repeat(64),name:design.name,recipe:JSON.stringify(design),uncertain:"yes"};
 const native={postMessage:async({action})=>action==="list"?JSON.stringify({rows:[],skipped:0}):action==="receipts"?JSON.stringify([row]):
   action==="status"?JSON.stringify(known?{state:"pending"}:{error:"No submission found for this receipt.",missing:true}):action==="hidden"?"[]":"ok"};
 const context={$,window:{webkit:{messageHandlers:{workshop:native}}},Recipe,approvedSamples:[],blocked:()=>false,say(){},pressed(){},releaseCanvases(){},
   item:(tag,into,text)=>{const made=Object.assign(element(),{textContent:text||""});if(tag==="p")notes.push(made);return made},
   button:(into,text,onclick)=>{const made=Object.assign(element(),{textContent:text,onclick});buttons.push(made);return made}};
 vm.runInNewContext(fs.readFileSync(root+"bag.js","utf8"),context);
 await new Promise(setImmediate);
 const press=async name=>{await buttons.findLast(b=>b.textContent===name&&!b.gone).onclick();await new Promise(setImmediate)};
 await $("reviews").onclick();await new Promise(setImmediate);
 await press("Check status");await press("Check status");
 assert.equal(notes.at(-1).textContent,"This one was never sent.");
 assert.equal(buttons.filter(b=>b.textContent==="Submit again").length,1);
 await press("Submit again");
 assert(nodes.decision.open);assert.match(nodes.decisionTitle.textContent,/Submit Sépia/);
 known=true;await press("Check status");
 assert.match(notes.at(-1).textContent,/Submitted for review/);
 assert(buttons.find(b=>b.textContent==="Submit again").gone);
 console.log("Passed pasted links, incomplete links, long links and submitting again")
})().catch(error=>{console.error(error);process.exitCode=1});

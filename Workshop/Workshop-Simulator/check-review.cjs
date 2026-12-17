// Exercise consent and the maintainer's allowlist without talking to the live service.
const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm");
const Recipe=require("./Bridge/Web/recipe.js"), Layout=require("./Bridge/Web/layout.js");
const {catalog}=require("../Workshop-Desk-Pocket/Source/review.cjs");
const source=catalog("../Workshop-Desk-Pocket/Source/examples");
const embedded=vm.runInNewContext(fs.readFileSync("Bridge/Web/catalog.js","utf8")+"\napprovedSamples");
assert.equal(JSON.stringify(embedded),JSON.stringify(source),"Rebuild the app catalogue from the reviewed files");
const nodes=new Map(),calls=[];
const $=id=>{
 if(!nodes.has(id))nodes.set(id,{
   open:false,showModal(){this.open=true},close(){this.open=false},focus(){}
 });
 return nodes.get(id)
};
let message="",stored=true;
const native={postMessage:async data=>{
 calls.push(data);
 if(data.action==="list")return JSON.stringify({rows:[],skipped:0});
 if(data.action==="add")return JSON.stringify({rows:[{id:"local",recipe:JSON.parse(data.recipe)}],skipped:0});
 if(data.action==="confirmReceipt")return "ok";
 if(data.action==="remember")return "1".repeat(64);
 assert.equal(data.action,"submit");
 assert.equal(data.token,"1".repeat(64));
 return JSON.stringify({state:"pending"})
}};
const context={$,approvedSamples:source,window:{webkit:{messageHandlers:{workshop:native}}},Recipe,
 blocked:()=>false,tileFor:()=>"local-only",say:s=>message=s,keepDesign:async()=>stored};
vm.runInNewContext(fs.readFileSync("Bridge/Web/bag.js","utf8"),context);
const review=context.window.requestReview;
(async()=>{
 const recipe=Recipe.check({...Recipe.examples[0],format:"handmedown-workshop-4",
  by:"Sample + maker",parts:Layout.standard("Compact")});
 review(source[0].recipe);
 assert($("okChoice").disabled);
 $("cancelChoice").onclick();
 review(recipe);
 assert(!$("okChoice").disabled);
 assert($("decision").open);
 assert.match($("decisionCopy").textContent,/My Cameras → Reviews/);
 assert.match($("decisionCopy").textContent,/Sample \+ maker/);
 $("cancelChoice").onclick();
 assert(!$("decision").open);
 stored=false;review(recipe);$("okChoice").onclick();await new Promise(setImmediate);
 assert.match(message,/Save/);
 assert.equal(calls.length,1);
 stored=true;review({...recipe,latitude:1});
 assert(!$("decision").open);
 review(recipe);$("okChoice").onclick();await new Promise(setImmediate);
 assert.equal(calls.length,4);
 assert.deepEqual(Object.keys(calls[1]).sort(),["action","recipe"]);
 assert.deepEqual(JSON.parse(calls[1].recipe),recipe);
 assert.equal(calls[1].action,"remember");
 assert.equal(calls[2].action,"submit");
 assert.deepEqual(Object.keys(calls[2]).sort(),["action","recipe","token"]);
 assert.equal(calls[1].recipe,calls[2].recipe);
 assert.match(message,/Submitted for review/);
 const legacy={...Recipe.examples[0],name:"Legacy variation"};
 review(legacy);
 assert.equal(calls.length,4);
 $("okChoice").onclick();await new Promise(setImmediate);
 assert.deepEqual(JSON.parse(calls[5].recipe),Recipe.check(Recipe.withLayout(legacy)));
 assert.equal(legacy.parts,undefined);
 review({...legacy,by:"Unexpected"});
 assert(!$("decision").open);
 context.model=recipe;
 context.window.gallerySource={id:"c-"+"a".repeat(20),recipe};
 await $("addBag").onclick();
 assert.equal(calls.at(-1).communityID,context.window.gallerySource.id);
 await $("addBag").onclick();
 assert.equal(calls.at(-1).communityID,undefined,"re-adding a saved design is not a new install");
 context.model={...recipe,name:"My variation"};
 await $("addBag").onclick();
 assert.equal(calls.at(-1).communityID,undefined,"an edited camera is a new design");
 console.log("Passed consent, failed saves, recipe-only handoff, catalogue and attribution checks");
})().catch(error=>{console.error(error);process.exitCode=1});

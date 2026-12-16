// Exercise consent and the maintainer's allowlist without talking to GitHub.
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
 assert.equal(data.action,"review");
 return "opened"
}};
const context={$,window:{webkit:{messageHandlers:{workshop:native}}},Recipe,
 statusLine:s=>message=s,keepDesign:async()=>stored};
vm.runInNewContext(fs.readFileSync("Bridge/Web/bag.js","utf8"),context);
const review=context.window.requestReview;
(async()=>{
 const recipe=Recipe.check({...Recipe.examples[0],format:"handmedown-workshop-4",
  by:"Sample + maker",parts:Layout.standard("Compact")});
 review(recipe);
 assert($("decision").open);
 assert.match($("decisionCopy").textContent,/Sample \+ maker/);
 $("cancelChoice").onclick();
 assert(!$("decision").open);
 stored=false;review(recipe);$("okChoice").onclick();await new Promise(setImmediate);
 assert.match(message,/Save/);
 assert.equal(calls.length,1);
 stored=true;review({...recipe,latitude:1});
 assert(!$("decision").open);
 review(recipe);$("okChoice").onclick();await new Promise(setImmediate);
 assert.equal(calls.length,2);
 assert.deepEqual(Object.keys(calls[1]).sort(),["action","recipe"]);
 assert.deepEqual(JSON.parse(calls[1].recipe),recipe);
 const legacy=Recipe.examples[0];
 review(legacy);
 assert.equal(calls.length,2);
 $("okChoice").onclick();await new Promise(setImmediate);
 assert.deepEqual(JSON.parse(calls[2].recipe),Recipe.check(Recipe.withLayout(legacy)));
 assert.equal(legacy.parts,undefined);
 review({...legacy,by:"Unexpected"});
 assert(!$("decision").open);
 console.log("Review checks passed: consent, failed saves, recipe-only handoff and approved catalogue");
})().catch(error=>{console.error(error);process.exitCode=1});

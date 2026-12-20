// Simulate a bridge losing connectivity between gallery visits. No network or disk writes.
const vm=require("node:vm"),fs=require("node:fs"),assert=require("node:assert/strict")
const root=__dirname+"/Bridge/Web/";
const Recipe=require(root+'recipe.js'),Layout=require(root+'layout.js');
const p=Recipe.check({...Recipe.examples[0],name:"Synthetic sample",format:"handmedown-workshop-4",by:"Sample",parts:Layout.standard("Compact")})
const item={id:"c-"+"b".repeat(20),adds:12,downloads:5,recipe:p}
const source=fs.readFileSync(root+"bag.js","utf8")
async function run(code) {
  const nodes={},$=key=>nodes[key]??={open:false}
  let mode="online"
  const native={postMessage:async event=>{
    if(event.action==="list")return JSON.stringify({rows:[],skipped:0})
    assert.equal(event.action,"community")
    if(mode==="offline")throw Error("simulated connection failure")
    return JSON.stringify({items:mode==="empty"?[]:[item]})
  }}
  const window={webkit:{messageHandlers:{workshop:native}}}
  const ctx=vm.createContext({$,window,Recipe,approvedSamples:[],say:()=>{}})
  vm.runInContext(fs.readFileSync(root+"gallery.js","utf8"),ctx)
  // Substitute the drawing code with a probe, leaving browse, service, validation and published intact.
  vm.runInContext(code.replace('function draw(){','function draw(){return;').replace("const initialList=", "window.probe=()=>({count:community.length,published:published(window.recipe),offline});const initialList="),ctx)
  await new Promise(setImmediate)
  $("bag").open=true
  window.recipe=p
  const visit=async m=>{
    mode=m;await $("catalog").onclick()
    return window.probe()
  }
  assert.equal((await visit("offline")).count,0)
  assert((await visit("online")).published)
  const after=await visit("offline")
  assert(after.offline)
  assert(after.published)
  assert.equal(after.count,1)
  assert((await visit("online")).published)
  const removed=await visit("empty")
  assert.equal(removed.count,0)
  assert(!removed.published)
}
run(source).then(()=>console.log("Gallery refresh and removal passed")).catch(e=>{console.error(e);process.exitCode=1})

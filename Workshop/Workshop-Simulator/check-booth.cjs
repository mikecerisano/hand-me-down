// Exercise the real editor-to-camera handoff without hardware or personal photos.
const assert = require("node:assert/strict");
const fs = require("node:fs"), vm = require("node:vm");
const Recipe = require("./Bridge/Web/recipe.js");
const recovered = fs.readFileSync("../../SnapshotDrawerTests/Fixtures/gumdrop.json","utf8");

function editor(){
  const widgets=new Map(), calls=[];
  function $(id){
    if(!widgets.has(id))widgets.set(id,{children:[],prepend(){},before(){},querySelector:$});
    return widgets.get(id)
  }
  const env=vm.createContext({
    $,Recipe,calls,setTimeout,clearTimeout,model:null,recipeTicket:0,blocked:()=>false,
    document:{createElementNS:()=>({setAttribute(){},append(){}}),addEventListener(){},querySelector:$,fonts:{ready:Promise.resolve(),load:async()=>[]}},
    window:{addEventListener(){},openGallery:async direct=>calls.push("gallery "+direct),webkit:{messageHandlers:{workshop:{
      async postMessage(data){
        calls.push(data.action);
        if(data.action==="draft"&&env.reject)throw Error("write failed");
        assert.deepEqual(JSON.parse(data.recipe),env.model)
      }
    }}}},
    button:(_,label,onclick)=>({onclick,focus(){calls.push("focus "+label)}}),
    requestReview(){calls.push("consent")},say(message){env.notice=message},controls(){},
    sample:"pier",source:null,chooseImage(){calls.push("editor sample");env.source={}},
    json:()=>JSON.stringify(env.model)
  });
  for(const file of ["Shell","HandOff","Mobile"])vm.runInContext(fs.readFileSync("Bridge/"+file+".js","utf8"),env);
  env.nativeShell=p=>({recipe:JSON.stringify(p)});
  return env
}

(async()=>{
  const community=editor();
  community.model=JSON.parse(recovered);
  await community.bootMobile("","",false,true);
  assert.deepEqual(community.calls,["editor sample","gallery true"]);
  const editing=editor();
  await editing.bootMobile(recovered,"",true);
  editing.blocked=()=>true;
  editing.$("submitDesign").onclick();
  assert.deepEqual(editing.calls,["editor sample"]);
  editing.blocked=()=>false;
  editing.$("submitDesign").onclick();
  assert.deepEqual(editing.calls,["editor sample","consent"]);
  const saved=editor();
  await saved.bootMobile(recovered,"");
  assert.deepEqual(saved.calls,["live","editor sample"]);
  saved.finishLive(false);
  assert.equal(saved.calls.at(-1),"focus Try");
  assert.equal(saved.notice,undefined);
  saved.finishLive(false,true);
  assert.match(saved.notice,/last photo didn’t save/);
  assert.equal(saved.calls.filter(v=>v==="live").length,1);
  const draft=editor();
  await draft.bootMobile(recovered,"",true);
  assert.deepEqual(draft.calls,["editor sample"]);
  draft.model={...draft.model,name:"Second try"};
  await Promise.all([draft.shootCamera(),draft.shootCamera()]);
  assert.deepEqual(draft.calls,["editor sample","draft","live"]);
  // A camera added to the bag in Try is news to the editor.
  draft.window.bagChanged=p=>draft.calls.push("bag "+p.name);
  draft.finishLive(true);
  assert.deepEqual(draft.calls.slice(-2),["focus Try","bag Second try"]);
  draft.reject=true;
  draft.model={...draft.model,name:"Unsaved"};
  await draft.shootCamera();
  assert.equal(draft.calls.at(-1),"draft");
  assert.equal(draft.$("main").inert,false);
  draft.reject=false;
  await draft.shootCamera();
  assert.deepEqual(draft.calls.slice(-2),["draft","live"]);
  assert(!draft.calls.includes("capture"));
  console.log("Live Try checks passed for saved designs, drafts, double taps, the bag and retry")
})().catch(e=>{console.error(e);process.exitCode=1});

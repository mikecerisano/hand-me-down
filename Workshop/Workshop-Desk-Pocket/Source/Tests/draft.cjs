// The web editor must survive a reload, a dropped tab and a link opened over the top of it.
// Runs the editor's own code against a stand-in page. No browser.
const assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const web=path.join(__dirname,"../Web/"),read=file=>fs.readFileSync(web+file,"utf8");
const wait=ms=>new Promise(done=>setTimeout(done,ms));
function shelf(){
 const data=new Map();
 return {data,getItem:k=>data.has(k)?data.get(k):null,setItem(k,v){data.set(k,String(v))},removeItem(k){data.delete(k)}}
}
/// One visit to the page. A second visit with the same storage is a reload.
function visit(localStorage,{native=false}={}){
 const nodes={},listeners={};
 const on=(type,fn)=>(listeners[type]??=[]).push(fn);
 const document={
   hidden:false,addEventListener:on,createElement:()=>({}),
   getElementById:id=>nodes[id]??={append(){},setAttribute(){},style:{setProperty(){}}}
 };
 const window={addEventListener:on,...(native?{webkit:{messageHandlers:{workshop:{}}}}:{})};
 const context=vm.createContext({document,window,addEventListener:on,Blob,setTimeout,clearTimeout,localStorage,
   Phone:{top(){}},Recipe:require(web+"recipe.js"),Layout:require(web+"layout.js")});
 // Leave out the first paint. Everything else is the real editor.
 vm.runInContext(read("editor.js").replace(/^controls\(\);chooseImage\(sample\).*$/m,""),context);
 vm.runInContext("controls=()=>{};refresh=()=>{}",context);
 for(const [,file] of read("index.html").matchAll(/<script src="(\w+\.js)">/g))
   if(file==="draft.js")vm.runInContext(read(file),context);
 const fire=type=>(listeners[type]||[]).forEach(fn=>fn({type,target:{}}));
 return {run:code=>vm.runInContext(code,context),fire,document,json:()=>JSON.parse(vm.runInContext("json()",context))}
}
(async()=>{
 const disk=shelf();
 let page=visit(disk);
 const starter=page.json();
 page.run('snapshot();model.name="Night bus"');page.fire("input");
 await wait(700);
 page=visit(disk);
 assert.equal(page.json().name,"Night bus","reload lost the camera");
 assert.equal(page.run("undo.length"),1);
 page.run('$("undo").onclick()');
 assert.deepEqual(page.json(),starter,"undo should survive a reload");

 // Leaving straight after the last edit is the usual way to lose it.
 page=visit(disk);
 page.run("snapshot();model.exposure=7");page.fire("input");page.fire("pagehide");
 page=visit(disk);
 assert.equal(page.json().exposure,7);
 page.run("snapshot();model.exposure=9");page.document.hidden=true;page.fire("visibilitychange");
 page=visit(disk);
 assert.equal(page.json().exposure,9);

 // A camera opened from a link lands on top. Even after a reload the old one is one Undo away.
 page.run('set({...Recipe.examples[1]})');page.fire("pagehide");
 page=visit(disk);
 assert.equal(page.json().name,"Sunroom");
 page.run('$("undo").onclick()');
 assert.equal(page.json().name,"Night bus");
 page.fire("pagehide");

 // Clearing the name to retype it must not throw away the rest of the work.
 page.run('snapshot();model.name="";model.grain=61');page.fire("pagehide");
 page=visit(disk);
 assert.equal(page.json().grain,61);
 assert.equal(page.json().name,"Night bus");

 // A second tab left alone in the background keeps its hands off newer work.
 const idle=visit(disk);
 page.run("snapshot();model.grain=62");page.fire("pagehide");
 idle.fire("pagehide");
 assert.equal(visit(disk).json().grain,62);

 for(const key of [...disk.data.keys()]){
   const whole=disk.data.get(key);
   for(const damaged of ["",whole.slice(0,40),"null","[]",'{"recipe":{"format":"future"}}']){
     disk.data.set(key,damaged);
     assert.deepEqual(visit(disk).json(),starter,"damaged draft: "+damaged.slice(0,20))
   }
 }
 const denied=()=>{throw Error("storage is off")};
 page=visit({getItem:denied,setItem:denied});
 page.run("model.grain=5");page.fire("pagehide");
 assert.equal(page.json().grain,5);

 // Undo steps are the first thing to go when the browser is nearly full.
 const small=shelf(),put=small.setItem;
 small.setItem=(k,v)=>{if(v.length>1600)throw Error("full");put(k,v)};
 page=visit(small);
 page.run("for(let i=0;i<5;i++){snapshot();model.fade=i+20}");page.fire("pagehide");
 assert.equal(visit(small).json().fade,24);

 // The app has drafts of its own.
 const app=shelf();
 page=visit(app,{native:true});page.run("model.grain=5");page.fire("pagehide");
 assert.equal(app.data.size,0);
 console.log("Web draft checks passed: reload, dropped tab, links, half-typed names, second tab, damaged and blocked storage")
})().catch(e=>{console.error(e);process.exitCode=1});

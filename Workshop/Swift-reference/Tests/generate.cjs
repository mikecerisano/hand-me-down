const fs = require("node:fs"), path=require("node:path");
const {examples,check,knobs}=require("../Web/recipe.js");
const {render}=require("../Web/look.js");
const root=process.argv[2], fixtures=[], rejected=[];
function save(file,data){fs.writeFileSync(path.join(root,file),data)}
const refs=require("./rgb-patches.json");
function make(input,w,h,key,profiles,expected){
  save(key+".rgba",input);
  let base={pixels:{data:input},w,h};
  profiles.forEach((recipe,i)=>{
    const out=render(base,check(recipe),new Uint8ClampedArray(input.length));
    if(expected) require("node:assert/strict").deepEqual(Array.from(out),expected[i].flatMap(pixel=>[...pixel,255]));
    const file=key+"-"+i;
    save(file+".rgba",out);
    save(file+".json",JSON.stringify(recipe));
    fixtures.push({key,w,h,file});
  })
}
make(Uint8ClampedArray.from(refs.inputs.flatMap(p=>[...p,255])),refs.inputs.length,1,"points",refs.tests.map(t=>t.recipe),refs.tests.map(t=>t.expected));
let state=1463;
function random(n){state=(Math.imul(state,1664525)+1013904223)>>>0;return Math.floor(state/4294967296*n)}
function target(w,h){
  const pixels=new Uint8ClampedArray(w*h*4);
  for(let i=0;i<w*h;i++){
    const x=i%w,y=(i/w)|0;
    let rgb=[random(256),random(256),random(256)];
    if (y<h*.3)rgb=[x*255/w,255-x*255/w,y*255/h];
    if (y>h*.6)rgb=[10,12,8];
    if ((x-w*.75)**2+(y-h*.75)**2<(w*.02)**2 || (x===0 && y===h-1)) rgb=[255,255,255];
    pixels.set([...rgb,255],4*i);
  }
  return pixels
}
const stress=Array.from({length:24},(_,i)=>{
 const p={...examples[i%3],palette:['Colour','Silver','Sepia'][i%3]};
 for (const [k,[lo,hi]] of Object.entries(knobs))p[k]=i<3?hi:i<6?lo:lo+random(hi-lo+1);
 return p
});
for(const [w,h] of [[1,1],[1,43],[37,1],[157,93]])make(target(w,h),w,h,"stress"+w+"x"+h,stress);
for (const [i,h] of [750,1000,418].entries()){
  const name=['dogs','pub','neon'][i];
  const input=fs.readFileSync(path.join(root,name+'.rgba'));
  make(new Uint8ClampedArray(input),1000,h,name,[examples[i],stress[i],stress[i+10]]);
}
function invalid(p){
  try{check(p);throw Error("Case passed")}catch(e){if(e.message==="Case passed")throw e}
  rejected.push(p)
}
for (const [key,[min,max]] of Object.entries(knobs)){
 for (const value of [false,true,"1",1.5,min-1,max+1,null])invalid({...examples[0],[key]:value})
}
for (const key of Object.keys(examples[0])){
 let p={...examples[0]};delete p[key];invalid(p);
}
for (const extra of [{zzz:5},{format:"handmedown-workshop-4"},{frame:"9:16"},{palette:"Blue"},{name:" "},{name:"A".repeat(23)},{name:"\u202eabc"},{shell:"#fff"},{accent:"#1267xy"}])invalid({...examples[0],...extra})
save("cases.json",JSON.stringify(fixtures));save("rejected.json",JSON.stringify(rejected));

// Test body-to-native geometry using the real Surface draw calls, with a non-raster canvas.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const Layout=require('./Bridge/Web/layout.js'), Recipe=require('./Bridge/Web/recipe.js');
function canvas() {
 let m={a:1,d:1,e:0,f:0},stack=[];
 const gradient=()=>({addColorStop(){}});
 const ctx=new Proxy({
   save(){stack.push({...m})},restore(){m=stack.pop()},
   translate(x,y){m.e+=x*m.a;m.f+=y*m.d},scale(x,y){m.a*=x;m.d*=y},
   getTransform:()=>({...m}),createImageData:(w,h)=>({data:new Uint8ClampedArray(w*h*4)}),
   createLinearGradient:gradient,createRadialGradient:gradient,createConicGradient:gradient,
   measureText:()=>({width:18})
 },{get:(o,k)=>o[k]??(()=>{})});
 return {getContext:()=>ctx,toDataURL:()=>"data:image/png;base64,AA=="}
}
const ctx=vm.createContext({Layout,Recipe,window:{addEventListener(){}},document:{createElement:canvas,addEventListener(){}},$:()=>({})});
for(const file of ['Web/body','Web/catalog','Shell','HandOff'])vm.runInContext(fs.readFileSync("Bridge/"+file+".js","utf8"),ctx);
const cases=[...Recipe.examples,...vm.runInContext('approvedSamples.map(e=>e.recipe)',ctx)];
for(const body of Layout.bodies)for(const shutter of ['Pill','Square','Round']){
 const parts=Layout.standard(body);
 const base={...Recipe.examples[0],body,shutter,format:"handmedown-workshop-5",by:"",parts,flare:"Blue",streak:80,span:50};
 cases.push(base);
 for(const target of ['Shutter','Finder']){
  const i=parts.findIndex(p=>p.kind===target);
  for(const [x,y,size] of [[90,690,78],[880,100,145]])cases.push({...base,parts:Layout.move(parts,i,x,y,size)});
 }
}
for(const candidate of cases){
 const p=Recipe.check(candidate),s=ctx.nativeShell(p);
 const sh=JSON.parse(s.shutter),f=JSON.parse(s.finder);
 for(const [x,y,w,h] of [sh,f]){
   assert(x>=0&&y>=0&&w>0&&h>0&&x+w<=1200&&y+h<=790,JSON.stringify([p.name,x,y,w,h]));
 }
 assert(sh[0]>=f[0]+f[2]||sh[1]>=f[1]+f[3]||f[0]>=sh[0]+sh[2]||f[1]>=sh[1]+sh[3]);
 const layout=Recipe.check(Recipe.withLayout(p));
 if(p.parts){
   assert.equal(s.defaultParts,undefined);
   assert.deepEqual(layout,p)
 }else{
   assert.deepEqual(JSON.parse(s.defaultParts),Layout.standard(p.body));
   assert(s.flashArt);
   assert.equal(p.format,"handmedown-workshop-3")
 }
 for(const [kind,[x,y,w,h]] of [['Shutter',sh],['Finder',f]]){
   const part=layout.parts.find(q=>q.kind===kind);
   assert(Math.abs(x+w/2-part.x)<0.001&&Math.abs(y+h/2-part.y)<0.001);
   // WorkshopShell.places puts the live picture here before the body is painted. Change both together.
   const half={Wide:[325,135],Square:[227,227]}[part.shape]??[312,227];
   if(kind==='Finder')assert(Math.abs(w-half[0]*part.size/50)<0.001&&Math.abs(h-half[1]*part.size/50)<0.001);
 }
 assert.deepEqual(JSON.parse(s.recipe),p);
}
const old={...Recipe.examples[0],format:"handmedown-workshop-2"};
assert.equal(Recipe.withLayout(old),old);
console.log(cases.length,"shell and finder cases passed across",Layout.bodies.length,"body families")

for (const [body,second] of [["Compact","Flashbulb"],["Toy","Flash"]]){
 const parts=Layout.standard(body);
 assert.equal(Layout.available(parts,second),false);
 assert.equal(Layout.add(parts,second),null);
 const without=parts.filter(p=>!["Flash","Flashbulb"].includes(p.kind));
 assert(Layout.available(without,second));
 assert(Layout.add(without,second));
}

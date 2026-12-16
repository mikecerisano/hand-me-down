const L=require("../Web/layout.js"),R=require("../Web/recipe.js"),assert=require("node:assert/strict");
let seed=81;
function pick(n){seed=(Math.imul(seed,1664525)+1013904223)>>>0;return Math.floor(seed/4294967296*n)}
let count=0;
for(const k of Object.keys(L.presets)){
 let list=L.validate(L.preset(k));
 for(let i=0;i<500;i++){
  const old=JSON.stringify(list);
  const index=pick(list.length);
  const next=L.move(list,index,pick(2200)-500,pick(1790)-500,pick(300));
  assert.equal(old,JSON.stringify(list));
  list=L.validate(next);
  if(i%20===0){
   const spare=Object.keys(L.specs);
   list=L.validate(L.add(list,spare[pick(spare.length)])||list)
  }
  count++
 }
}
const v4={...R.examples[0],format:"handmedown-workshop-4",by:"Bluebird",parts:L.preset("Classic"),halation:200};
assert.deepEqual(R.check(v4),v4);
const [a,b]=v4.parts;
for(const p of [{by:"\u202eok"},{by:" "},{by:"A".repeat(33)},{parts:[b]},{parts:[a,a,b]},{parts:[a,{...b,x:a.x,y:a.y}]},
 {parts:[a,{...b,x:20}]},{parts:[a,{...b,size:1}]},{parts:[a,{...b,x:99.9}]},{parts:[a,{...b,remote:true}]},{parts:[a,b,{kind:"toString"}]},{halation:201}])
 assert.throws(()=>R.check({...v4,...p}));
const slide=L.move(v4.parts,1,1000,140,85);
assert.notDeepEqual(slide[4],v4.parts[4]);
assert.deepEqual(L.move(v4.parts,1,a.x,a.y,90)[0],a);
console.log("PASS",count,"moves and resizes, neighbour displacement, anchored finder and invalid imports");
for(const key in L.presets){
 const list=L.preset(key);
 for(const shape of ["Wide","Square","Classic"]){
  const changed=L.reshape(list,0,shape);
  L.validate(changed);
  assert.equal(changed[0].shape||"Classic",shape);
 }
}
assert.throws(()=>L.validate([{...a,shape:"bad"},b]));
assert.throws(()=>L.validate([a,{...b,shape:"Square"}]));
console.log("PASS · finder swaps in all layouts");

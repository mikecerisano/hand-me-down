// Deterministic grey-card checks. No camera, library or network required.
const assert=require('node:assert/strict');
const R=require('./Bridge/Web/recipe.js'), E=require('./Bridge/Web/look.js');
const camera={...R.examples[0],grain:70,warmth:0,tint:0,contrast:0,fade:0,vignette:0,saturation:0,
  shadows:0,highlights:0,bloom:0,halation:0};
function card(w){
  const h=w/5;
  return {w,h,pixels:{data:new Uint8ClampedArray(w*h*4).fill(127)}};
}
const large=card(1000),finder=card(300);
function render(base,p){
  const data=new Uint8ClampedArray(base.w*base.h*4);
  E.render(base,p,data);
  return data
}
// Measure contrast at a shared display scale. A 3x3 reduction approximates
// the 300px viewfinder without depending on a particular GPU or image codec.
function contrast(data,w,step){
  let sum=0,total=0,count=0;
  for(let y=0;y<=data.length/(w*4)-step;y+=step)for(let x=0;x<=w-step;x+=step){
    let pixel=0;
    for(let i=0;i<step;i++)for(let j=0;j<step;j++)pixel+=data[((y+i)*w+x+j)*4+1];
    pixel/=step*step;
    total+=pixel*pixel;sum+=pixel;count++
  }
  return Math.sqrt(total/count-(sum/count)**2)
}
const blank=render(finder,{...camera,grain:0});
const original=render(finder,camera);
const energy={};
for(const name of R.grains){
  const p=R.check(R.withGrain(camera,name));
  assert.deepEqual(R.check(JSON.parse(JSON.stringify(p))),p);
  assert.deepEqual(render(finder,{...p,grain:0}),blank);
  const sample=render(finder,p);
  assert.deepEqual(sample,render(card(300),p));
  const output=render(large,p);
  const full=contrast(output,1000,3),live=contrast(sample,300,1);
  assert(live>full*.75&&live<full*1.25,name+' finder strength drifted');
  energy[name]=full;
  assert.notDeepEqual(render(large,{...p,roughness:90}),output);
  assert.notDeepEqual(render(large,{...p,grainSize:65}),output);
  assert.deepEqual(render(finder,R.withGrain(p,null)),original);
  assert.equal(output.some((v,i)=>i%4===0&&v!==output[i+1]),name==='Digital');
  const mono=render(finder,{...p,palette:'Silver'});
  assert(!mono.some((v,i)=>i%4===0&&(v!==mono[i+1]||v!==mono[i+2])));
  for(const bad of [{grainStyle:'unknown'},{grainSize:true},{roughness:101},{roughness:0.5},
    {grainSize:undefined},{format:'handmedown-workshop-5'}])assert.throws(()=>R.check({...p,...bad}));
}
assert(energy['Medium format']<energy['35mm']&&energy['35mm']<energy['16mm']&&energy['16mm']<energy['Super 8']);
console.log('Passed Workshop grain validation, cache, amount, colour and finder checks.');

// Deterministic colour patches. No browser, accounts or camera required.
const assert=require('node:assert/strict');
const R=require('./Bridge/Web/recipe.js'), E=require('./Bridge/Web/look.js');
const base=R.withLayout({...R.examples[0],...Object.fromEntries(Object.keys(R.knobs).map(k=>[k,0]))});
const clean=R.check(R.withDarkroom(base));
const patch=(r,g,b)=>[r,g,b,255];
const ramp=Array.from({length:256},(_,i)=>patch(i,i,i));
function develop(p,patches){
  const data=new Uint8ClampedArray(patches.flat());
  return E.render({pixels:{data},w:patches.length,h:1},p,new Uint8ClampedArray(data.length))
}
assert.deepEqual(develop(base,ramp),develop(clean,ramp));
for(const key of Object.keys(R.darkDefaults)){
  const broken={...clean};delete broken[key];assert.throws(()=>R.check(broken));
  assert.throws(()=>R.check({...clean,[key]:true}));
  assert.throws(()=>R.check({...clean,[key]:101}));
  assert.throws(()=>R.check({...base,[key]:clean[key]}))
}
assert.throws(()=>R.check({...clean,raw:true}));
assert.throws(()=>R.check({...clean,grainSize:20}));
assert.throws(()=>R.check({...clean,rolloff:-1}));
assert.throws(()=>R.check({...clean,reds:.5}));
assert.equal(R.withoutDarkroom(clean).format,'handmedown-workshop-5');
const custom=R.check(R.withGrain({...clean,sky:-46},'Digital',5,32));
assert.equal(R.withoutDarkroom(custom).format,'handmedown-workshop-6');
assert.deepEqual(R.check(R.withGrain(custom,null)),{...clean,sky:-46});
assert.equal(R.check(custom).grainSize,5);
const colours=[patch(211,123,87),patch(56,160,72),patch(45,115,202),patch(128,128,128)];
const original=develop(clean,colours);
for(const [index,key] of ['reds','foliage','sky'].entries()){
  const dark=develop({...clean,[key]:-80},colours);
  for(let j=0;j<4;j++){
    if(j===index)assert(dark[4*j+index]<original[4*j+index]);
    else assert.deepEqual(dark.slice(4*j,4*j+4),original.slice(4*j,4*j+4))
  }
}
const split=develop({...clean,lowTone:-90,highTone:90},ramp);
assert(split[4*55+2]>split[4*55]&&split[4*195+2]<split[4*195]);
const red=develop({...clean,palette:'Silver',filter:'Red'},colours);
const green=develop({...clean,palette:'Silver',filter:'Green'},colours);
assert(red[0]>green[0]&&green[4]>red[4]);
assert.deepEqual(develop({...clean,filter:'Red'},colours),original);
for(const stock of R.darkChoices.stock)for(const paper of R.darkChoices.paper){
  for(const sign of [-1,1]){
    const curve=E.tone({...clean,stock,paper,development:sign*100,rolloff:100,toe:-sign*100,
        contrast:sign*100,shadows:sign*100,highlights:-sign*100});
    for(let i=1;i<curve.length;i++)assert(curve[i]>=curve[i-1]&&curve[i]<=1,stock+' '+paper+' tone reversal')
  }
}
console.log('Passed Darkroom validation, legacy neutrality, grain transitions, selective brightness, split toning, monochrome and tone ramps.');

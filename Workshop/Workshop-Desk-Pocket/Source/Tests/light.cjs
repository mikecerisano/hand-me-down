const G=require("../Web/flare.js"),R=require("../Web/recipe.js"),P=require("../Web/look.js"),L=require("../Web/layout.js"),assert=require("node:assert/strict");
const base=(n=0)=>{let data=new Uint8ClampedArray(400*300*4);data.fill(n);for(let j=3;j<data.length;j+=4)data[j]=255;return {w:400,h:300,pixels:{data}}};
function rect(b,x,y,w,h){
 for(let i=x;i<x+w;i++)for(let j=y;j<y+h;j++)b.pixels.data.fill(255,(j*400+i)*4,(j*400+i+1)*4)
}
const cam=R.check({...R.examples[0],format:"handmedown-workshop-5",by:"",body:"Cinema",parts:L.preset("Cinema"),streak:95,span:70,flare:"Blue"});
const render=(frame,knobs)=>P.render(frame,{...cam,...knobs},new Uint8ClampedArray(frame.pixels.data.length));
for(const f of [base(255),base(4),base(222),base(156)]){
 assert.equal(G.lights(f).length,0);
 assert.deepEqual(render(f,{}),render(f,{streak:0}))
}
const f=base(15);rect(f,185,100,9,9);rect(f,308,155,72,78);
assert.deepEqual(G.lights(f).map(p=>[p.x,p.y]),[[189,104]]);
const b=render(f,{}),a=render(f,{flare:"Amber"}),off=render(f,{streak:0}),short=render(f,{span:15});
const i=(104*400+240)*4;
assert(b[i+2]>b[i]&&a[i]>a[i+2]&&short[i+2]===off[i+2]);
assert.deepEqual(b.slice(0,400*4*65),off.slice(0,400*4*65));
for(const obj of [{span:9},{streak:true},{flare:"bad"},{format:"handmedown-workshop-4"}])assert.throws(()=>R.check({...cam,...obj}));
console.log("PASS · dark and bright flats, oversized source, centroid, direction, length, tint and schema");

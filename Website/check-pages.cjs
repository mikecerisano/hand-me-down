// The way from a shared camera to the app, and what the card function keeps.
// Needs only Node: no browser, staging folder, installs or network.
const test=require('node:test');
const assert=require('node:assert/strict');
const Module=require('node:module');
const {readFileSync}=require('node:fs');
const {resolve}=require('node:path');
const invitation=require('./invitation.cjs');
const watch=require('./open.js');

// Reads a version 3 QR code back from the drawing, the way a camera would.
function scan(svg){
  const size=29, quiet=4, dark=Array.from({length:size},()=>Array(size).fill(false));
  const drawing=svg.match(/fill="#0b1f1b" d="([^"]+)"/)[1];
  for(const [,x,y,run] of drawing.matchAll(/M(\d+) (\d+)h(\d+)v1h-\d+z/g))
    for(let i=0;i<+run;i++)dark[y-quiet][+x-quiet+i]=true;
  const format=[0,1,2,3,4].map(x=>dark[8][x]?1:0).map((bit,i)=>bit^[1,0,1,0,1][i]);
  assert.deepEqual(format.slice(0,2),[0,0],'medium error correction, so one block');
  const mask=[(y,x)=>(x+y)%2,y=>y%2,(y,x)=>x%3,(y,x)=>(x+y)%3,(y,x)=>((y>>1)+Math.floor(x/3))%2,
    (y,x)=>x*y%2+x*y%3,(y,x)=>(x*y%2+x*y%3)%2,(y,x)=>((x+y)%2+x*y%3)%2][parseInt(format.slice(2).join(''),2)];
  const fixed=(y,x)=>(y<9&&(x<9||x>=size-8))||(y>=size-8&&x<9)||y===6||x===6||(y>=20&&y<=24&&x>=20&&x<=24);
  const bits=[];
  let up=true;
  for(let right=size-1;right>0;right-=2,up=!up){
    if(right===6)right--;
    for(let i=0;i<size;i++){
      const y=up?size-1-i:i;
      for(const x of [right,right-1])if(!fixed(y,x))bits.push(dark[y][x]!==(mask(y,x)===0)?1:0);
    }
  }
  const number=(at,n)=>parseInt(bits.slice(at,at+n).join(''),2);
  assert.equal(number(0,4),4,'plain bytes');
  return String.fromCharCode(...Array.from({length:number(4,8)},(_,i)=>number(12+i*8,8)));
}
test('the QR code opens the same invitation as the buttons',()=>{
  assert.equal(scan(readFileSync(resolve(__dirname,'testflight-qr.svg'),'utf8')),invitation);
});
test('every invitation in the site goes to one address',()=>{
  for(const file of ['home.html','support.html','visits.js']){
    const links=readFileSync(resolve(__dirname,file),'utf8').match(/https:\/\/testflight\.apple\.com\/[\w/]+/g);
    assert(links.length&&links.every(link=>link===invitation),file);
  }
});

function phone(){
  const on={},line={textContent:''},timers=new Map();
  const doc={visibilityState:'visible',getElementById:id=>id==='didntOpen'?line:null,
    addEventListener:(name,fn)=>{on[name]=fn}};
  let next=0;
  watch(doc,{setTimeout:fn=>{timers.set(++next,fn);return next},clearTimeout:id=>timers.delete(id)});
  return {
    line,
    tap:app=>on.click({target:{closest:()=>app?{}:null}}),
    show:state=>{doc.visibilityState=state;on.visibilitychange()},
    wait:()=>{for(const [id,fn] of [...timers]){timers.delete(id);fn()}}
  };
}
test('a tap that opens nothing says what to do',()=>{
  const p=phone();
  p.tap(true);
  assert.equal(p.line.textContent,'');
  p.wait();
  assert.match(p.line.textContent,/^Didn’t open\?/);
});
test('a tap that opens the app says nothing, even after coming back',()=>{
  const p=phone();
  p.tap(true);p.show('hidden');p.show('visible');p.wait();
  assert.equal(p.line.textContent,'');
});
test('the note goes once the app does open, and other links never bring it',()=>{
  const p=phone();
  p.tap(false);p.wait();
  assert.equal(p.line.textContent,'');
  p.tap(true);p.wait();p.show('hidden');
  assert.equal(p.line.textContent,'');
});

test('an iPad with a trackpad keeps the app link, and a computer does not',()=>{
  const marked=navigator=>{
    const names=[];
    watch({addEventListener(){},documentElement:{classList:{add:name=>names.push(name)}}},{navigator});
    return names.join();
  };
  assert.equal(marked({platform:'MacIntel',maxTouchPoints:5}),'iPad');
  assert.equal(marked({platform:'MacIntel',maxTouchPoints:0}),'');
  assert.equal(marked({platform:'Win32',maxTouchPoints:10}),'');
  // The computer's wording depends on the mouse alone, never on the window's width.
  const css=readFileSync(resolve(__dirname,'extras.css'),'utf8');
  const blocks=[...css.matchAll(/@media ?([^{]+)\{((?:[^{}]*\{[^{}]*\})*)/g)].filter(([,,body])=>/\.onDesk|\.onPhone/.test(body));
  assert.deepEqual(blocks.map(([,query])=>query.trim()),['(hover:hover) and (pointer:fine)']);
});

// The card function, with a gallery of one camera and a counter for a pen.
const id='c-'+'a'.repeat(20), approved=new Map([[id,{name:'Test',by:'',body:'Box',palette:'Red',frame:'Square'}]]);
let drawings=0,broken=false;
const pen=new Proxy({},{get:(_,name)=>name==='measureText'?()=>({width:1}):()=>{},set:()=>true});
const staged={
  './community.js':{approvedRecipe:async id=>approved.get(id)},
  '../card-template.json':'<title>Community camera · HandMeDown Workshop</title>',
  '../starters.json':[{id:'rink-rat-98',recipe:approved.get(id)}],
  '../public/workshop/recipe.js':{withLayout:p=>p},
  '../surface.cjs':()=>{drawings++;if(broken)throw Error('No ink')},
  '@napi-rs/canvas':{loadImage:async()=>({}),GlobalFonts:{registerFromPath(){}},
    createCanvas:()=>({getContext:()=>pen,encode:async()=>Buffer.from('png')})}
};
const load=Module._load;
Module._load=function(name,...rest){return staged[name]??load.call(this,name,...rest)};
const card=require('./api/card.js');
async function get(id,image){
  const headers={},reply={statusCode:200,setHeader:(k,v)=>{headers[k]=v},end(body){this.body=body}};
  await card({method:'GET',query:{id,...(image&&{image:'1'})}},reply);
  return {code:reply.statusCode,body:String(reply.body),kept:headers['Vercel-CDN-Cache-Control'],browser:headers['Cache-Control']};
}
test('a shared card is drawn once and kept for a minute',async()=>{
  const first=await get(id,true);
  assert.deepEqual([first.code,first.body,first.kept],[200,'png','public, s-maxage=60']);
  await get(id,true);
  assert.equal(drawings,1);
  assert.equal((await get('rink-rat-98',true)).kept,'public, s-maxage=86400');
  const page=await get(id);
  assert.match(page.body,/<title>Test ·/);
  assert.equal(page.kept,'public, s-maxage=60');
});
test('a camera taken down loses its page and its kept picture',async()=>{
  await get(id,true);
  const recipe=approved.get(id);
  approved.delete(id);
  for(const image of [true,false]){
    const gone=await get(id,image);
    assert.deepEqual([gone.code,gone.kept,gone.browser],[404,undefined,'private, no-store']);
  }
  approved.set(id,recipe);
});
test('a failed drawing is never kept',async t=>{
  t.mock.method(console,'error',()=>{});
  const other='c-'+'b'.repeat(20);
  approved.set(other,approved.get(id));
  broken=true;
  const failed=await get(other,true);
  assert.deepEqual([failed.code,failed.kept],[503,undefined]);
  broken=false;
  assert.equal((await get(other,true)).code,200);
});

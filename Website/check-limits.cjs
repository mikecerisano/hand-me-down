// The gallery stays open under abuse. In-memory store, fake addresses and a
// fake clock. No browser, staging folder, installs or network.
const test=require('node:test');
const assert=require('node:assert/strict');
const Module=require('node:module');
const {resolve}=require('node:path');
const {createHash}=require('node:crypto');
const workshop=resolve(__dirname,'../Workshop');
const {catalog}=require(workshop+'/Workshop-Desk-Pocket/Source/review.cjs');
const Recipe=require(workshop+'/Workshop-Simulator/Bridge/Web/recipe.js');
const starters=catalog(workshop+'/Workshop-Desk-Pocket/Source/examples');
const store=new Map();
let revision=0;
class BlobPreconditionFailedError extends Error {}
// The same files build.cjs places beside the API, plus a disposable store.
const staged={
  '../starters.json':starters,
  '../public/workshop/recipe.js':Recipe,
  '@vercel/blob':{
    BlobPreconditionFailedError,
    get:async key=>{
      const record=store.get(key);
      return record?{stream:new Response(record.data).body,blob:{etag:'"'+record.revision+'"'},statusCode:200}:null;
    },
    put:async(key,data,options)=>{
      const prior=store.get(key);
      if(prior?options.ifMatch!==String(prior.revision):options.allowOverwrite!==false)
        throw new BlobPreconditionFailedError();
      store.set(key,{data,revision:++revision});
    }
  }
};
const load=Module._load;
Module._load=function(name,...rest){return staged[name]??load.call(this,name,...rest)};
process.env.WORKSHOP_ADMIN_HASH=createHash('sha256').update('local-review').digest('hex');
const api=require('./api/community.js');
Module._load=load;

let now=Date.UTC(2026,0,1),serial=0;
Date.now=()=>now;
const minute=60000,day=86400000;
const catalogue='workshop/catalogue-v1.json';
const saved=()=>JSON.parse(store.get(catalogue)?.data||'{"items":[],"rates":[]}');
const seed=data=>store.set(catalogue,{data:JSON.stringify(data),revision:++revision});
async function post(ip,body,secret){
  const reply={setHeader(){},status(code){this.code=code;return this},json(value){this.body=value;return this}};
  await api({method:'POST',url:'/api/community/',socket:{},body,headers:{
    'content-type':'application/json','x-vercel-forwarded-for':ip,
    ...(secret?{authorization:'Bearer '+secret}:{})
  }},reply);
  return reply;
}
const design=()=>({...starters[0].recipe,name:'Test '+(++serial)});
const submit=ip=>post(ip,{action:'submit',consent:true,token:String(serial+1).padStart(64,'0'),recipe:design()});
const item=(state,extra)=>({id:'c-'+String(++serial).padStart(20,'0'),recipe:{...starters[0].recipe,name:'Test '+serial},
  owner:'o'+serial,digest:'d'+serial,state,created:now,...extra});
const report=(ip,row)=>post(ip,{action:'report',id:row.id});
const fresh=()=>{store.clear();now+=2*day};

test('changing address inside one home IPv6 network does not reset the limit',async()=>{
  fresh();
  for(let i=1;i<=6;i++)assert.equal((await submit('2001:db8:1:2::'+i)).code,200);
  assert.equal((await submit('2001:0DB8:0001:0002:aaaa:bbbb:cccc:dddd')).code,429);
});

test('a connection with many IPv6 networks cannot use the whole hour',async()=>{
  fresh();
  const codes=[];
  for(let i=0;i<30;i++)codes.push((await submit('2001:db8:1:'+i.toString(16)+'::1')).code);
  assert.equal(codes.filter(c=>c===200).length,20);
  assert.equal((await submit('2001:db8:2::1')).code,200);
});

test('a report gets through while submissions are flooded',async()=>{
  fresh();
  const row=item('approved');
  seed({items:[row],rates:[]});
  for(let i=1;i<=80;i++)assert.equal((await submit('192.0.2.'+i)).code,200);
  assert.equal((await submit('198.51.100.1')).code,429);
  assert.equal((await report('198.51.100.1',row)).code,200);
  assert.equal(saved().items.find(i=>i.id===row.id).reported,true);
});

test('sending six cameras does not stop someone reporting one',async()=>{
  fresh();
  const row=item('approved');
  seed({items:[row],rates:[]});
  for(let i=0;i<6;i++)assert.equal((await submit('192.0.2.1')).code,200);
  assert.equal((await report('192.0.2.1',row)).code,200);
});

test('changing IPv6 address does not buy more desk password guesses',async()=>{
  fresh();
  const guess=i=>post('2001:db8:1:2::'+i,{action:'deskPassword'},'guess');
  for(let i=1;i<=8;i++)assert.equal((await guess(i)).code,401);
  assert.equal((await guess(9)).code,429);
});

test('one home IPv6 network counts once a day for each camera and action',async()=>{
  fresh();
  const row=item('approved');
  seed({items:[row],rates:[]});
  for(const kind of ['adds','downloads']){
    const count=async ip=>(await post(ip,{action:'activity',kind,id:row.id})).body.counted;
    assert.equal(await count('2001:db8:1:2::1'),true);
    assert.equal(await count('2001:db8:1:2:aaaa:bbbb:cccc:dddd'),false);
    assert.equal(await count('2001:db8:1:3::1'),true);
    now+=day;
    assert.equal(await count('2001:db8:1:2::2'),true);
  }
});

test('one network can send six an hour, then more the next hour',async()=>{
  fresh();
  for(let i=0;i<6;i++)assert.equal((await submit('192.0.2.1')).code,200);
  const refused=await submit('192.0.2.1');
  assert.equal(refused.code,429);
  assert(refused.body.rejected); // The editor drops the unused receipt.
  // The same address written as IPv6 is still the same network.
  assert.equal((await submit('::ffff:192.0.2.1')).code,429);
  assert.equal((await submit('::ffff:192.0.2.2')).code,200);
  now+=59*minute;
  assert.equal((await submit('192.0.2.1')).code,429);
  now+=minute;
  assert.equal((await submit('192.0.2.1')).code,200);
});

test('reports have their own limit, and repeats are free',async()=>{
  fresh();
  const rows=Array.from({length:7},()=>item('approved'));
  seed({items:rows,rates:[]});
  for(const row of rows.slice(0,6))assert.equal((await report('192.0.2.1',row)).code,200);
  assert.equal((await report('192.0.2.1',rows[0])).code,200);
  const refused=await report('192.0.2.1',rows[6]);
  assert.equal(refused.code,429);
  assert.match(refused.body.error,/reports/);
  assert.equal((await submit('192.0.2.1')).code,200);
  assert.equal((await report('192.0.2.2',rows[6])).code,200);
});

test('limits saved before this change still count as submissions',async()=>{
  fresh();
  const row=item('approved');
  seed({items:[row],rates:Array.from({length:80},()=>({at:now,bucket:'older'}))});
  assert.equal((await submit('192.0.2.1')).code,429);
  assert.equal((await report('192.0.2.1',row)).code,200);
});

test('stored limits never hold an address',async()=>{
  fresh();
  await submit('2001:db8:1:2::1');
  await submit('192.0.2.1');
  const {rates}=saved();
  assert.equal(rates.length,2);
  for(const row of rates)for(const key of ['bucket','site'])if(row[key])assert.match(row[key],/^[0-9a-f]{24}$/);
  assert.doesNotMatch(JSON.stringify(rates),/2001|192\.0/);
});

test('150 designs waiting for review close the queue until one is decided',async()=>{
  fresh();
  const rows=Array.from({length:150},()=>item('pending'));
  seed({items:rows,rates:[]});
  assert.equal((await submit('192.0.2.1')).code,429);
  const decided=await post('192.0.2.9',{action:'return',id:rows[0].id,state:'pending',reason:'Spam'},'local-review');
  assert.equal(decided.code,200);
  assert.equal((await submit('192.0.2.1')).code,200);
});

test('500 kept designs close the queue, and closed ones clear after 90 days',async()=>{
  fresh();
  const old=item('returned',{closed:now-90*day+minute});
  const rows=[old,item('removed',{closed:now-day}),...Array.from({length:498},()=>item('approved'))];
  seed({items:rows,rates:[]});
  assert.equal((await submit('192.0.2.1')).code,429);
  now+=minute;
  assert.equal((await submit('192.0.2.1')).code,200);
  const {items}=saved();
  assert.equal(items.length,500);
  assert(!items.some(i=>i.id===old.id));
  assert(items.some(i=>i.state==='removed'));
});

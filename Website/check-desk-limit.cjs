// Password guesses on the review desk are limited. In-memory store, no network.
const assert=require('node:assert/strict');
const {createHash}=require('node:crypto');
const sha=s=>createHash('sha256').update(s).digest('hex');
process.env.WORKSHOP_ADMIN_HASH=sha('local-review');
const store=new Map();
const read=async key=>({data:structuredClone(store.get(key)||{items:[],rates:[]})});
let queue=Promise.resolve();
const change=(mutate,key)=>queue=queue.catch(()=>{}).then(async()=>{
  const {data}=await read(key),result=mutate(data);
  if(!result.unchanged)store.set(key,data);
  return result.value;
});
const error=(code,message)=>{throw Object.assign(Error(message),{publicCode:code})};
const desk=require('./desk-auth.cjs')({read,change,sha,error,address:r=>r.ip});
const req=(secret,ip='1')=>({ip,headers:{authorization:'Bearer '+secret}});
const code=p=>p.then(()=>200,e=>e.publicCode||Promise.reject(e));
const login=(secret,ip)=>code(desk.handle(req(secret,ip),{action:'deskPassword'}));
(async()=>{
  // A few typos are fine, and a success clears them.
  for(let i=0;i<7;i++)assert.equal(await login('typo'),401);
  assert.equal(await login('local-review'),200);
  // A parallel burst can't slip past, and even the right password then waits.
  const burst=await Promise.all(Array.from({length:30},(_,i)=>login('guess'+i)));
  assert.equal(burst.filter(c=>c===401).length,8);
  assert.equal(burst.filter(c=>c===429).length,22);
  assert.equal(await login('local-review'),429);
  // The older password-only route shares the limit.
  assert.equal(await code(desk.authorize(req('guess'))),429);
  // Someone else's guesses don't lock out another network.
  const {access}=await desk.handle(req('local-review','2'),{action:'deskPassword'});
  assert.equal(await code(desk.authorize(req('local-review','2'))),200);
  // A signed-in session is unaffected, even from the limited network.
  assert.equal(await code(desk.authorize(req(access,'1'))),200);
  assert.equal(await code(desk.authorize(req('desk.nope','3'))),401);
  // Many networks together still meet the overall limit.
  for(let i=0;i<60;i++)await login('guess','n'+i);
  assert.equal(await login('guess','fresh'),429);
  console.log('Passed typo, burst, shared-route, separate-network, session and overall limits.');
})().catch(e=>{console.error(e);process.exitCode=1});

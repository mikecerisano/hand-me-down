// One small private catalogue for this beta. Every edit is conditional on the
// exact version read. The browser and app only ever receive projections.
const {get, put, BlobPreconditionFailedError} = require('@vercel/blob');
const {randomBytes, createHash, createHmac, timingSafeEqual} = require('node:crypto');
const Recipe = require('../public/workshop/recipe.js');
const catalogue = 'workshop/catalogue-v1.json';
// Keep the original bucket in the sum. New events spread across eight
// independent conditional writes, even for a single popular camera.
const activity = Array.from({length:8},(_,i)=>i?'workshop/activity-v2-'+i+'.json':'workshop/activity-v1.json');
const starters = new Set(require('../starters.json').map(({recipe})=>JSON.stringify(Recipe.check(Recipe.withLayout(recipe)))));
const sha = s => createHash('sha256').update(s).digest('hex');
const error = (code,message) => { throw Object.assign(new Error(message), {publicCode:code}); };
const invalid = () => error(400,'Check your recipe and try again.');
const limit = () => error(429,'The submission queue is busy. Please try again later.');
const privateAccess = {access:'private',useCache:false};
async function read(key=catalogue){
  const result=await get(key,privateAccess);
  if(!result) return {data:{items:[],rates:[]}};
  if(result.statusCode!==200 || !result.blob.etag) throw Error('Storage unavailable');
  const data=await new Response(result.stream).json();
  if(!Array.isArray(data.items)||!Array.isArray(data.rates)) throw Error('Unexpected stored format');
  // A compressed private read can return W/"digest" for the same stored
  // object. The conditional write expects the underlying storage digest.
  return {data,etag:result.blob.etag.replace(/^(?:W\/)?"(.+)"$/, '$1')};
}
async function change(mutate,key=catalogue) {
  for(let attempt=0;attempt<7;attempt++){
    if(attempt)await new Promise(done=>setTimeout(done,Math.random()*Math.min(250,12*2**attempt)));
    const {data,etag}=await read(key);
    const result=mutate(data);
    if(result.unchanged)return result.value;
    const bytes=JSON.stringify(data);
    if(Buffer.byteLength(bytes)>3000000)limit();
    try{
      await put(key,bytes,{access:'private',contentType:'application/json',addRandomSuffix:false,
        ...(etag?{ifMatch:etag,allowOverwrite:true}:{allowOverwrite:false})});
      return result.value;
    }catch(e){
      if(!(e instanceof BlobPreconditionFailedError) && etag)throw e;
    }
  }
  error(503,'The queue changed. Refresh and try again.');
}
function recipeOf(input) {
  let p;
  try { p=Recipe.withLayout(Recipe.check(input)); }catch{invalid();}
  if(!p.parts || p.parts.filter(v=>['Flash','Flashbulb'].includes(v.kind)).length>1 ||
     Buffer.byteLength(JSON.stringify(p))>8192 || !p.name.isWellFormed() || !p.by.isWellFormed())invalid();
  return p;
}
// Activity is best effort. A busy counter must never prevent a review or install.
// Count at most one of each action per camera and network per UTC day. The
// daily tag is specific to one action and design, never a reusable visitor ID.
const address=req=>String(req.headers['x-vercel-forwarded-for']||req.headers['x-real-ip']||req.socket.remoteAddress);
async function count(req,b){
  if(!['adds','downloads'].includes(b.kind)||typeof b.id!=='string'||!/^c-[a-f0-9]{20}$/.test(b.id))invalid();
  const {data}=await read();
  if(!data.items.some(i=>i.id===b.id&&i.state==='approved'))error(404,'Camera unavailable.');
  const day=Math.floor(Date.now()/86400000);
  const tag=createHmac('sha256',process.env.WORKSHOP_ADMIN_HASH)
    .update([day,b.kind,b.id,address(req)].join('|')).digest('hex').slice(0,24);
  const lane=parseInt(tag[0],16)%activity.length;
  if(lane){
    // A pre-upgrade event today could still be in the original bucket.
    const original=(await read(activity[0])).data;
    if(original.day===day&&original.rates.includes(tag))return {counted:false};
  }
  return change(stats=>{
    if(stats.day>day)return {unchanged:true,value:{counted:false}};
    if(stats.day!==day){stats.day=day;stats.rates=[]}
    if(stats.rates.includes(tag))return {unchanged:true,value:{counted:false}};
    let row=stats.items.find(i=>i.id===b.id);
    if(!row){
      const live=new Set(data.items.filter(i=>i.state==='approved').map(i=>i.id));
      stats.items=stats.items.filter(i=>live.has(i.id));
      stats.items.push(row={id:b.id,adds:0,downloads:0});
    }
    row[b.kind]++;
    stats.rates.push(tag);
    return {value:{counted:true}};
  },activity[lane]);
}
// Build 1265 rejects the entire feed on an unfamiliar recipe. Only capable
// clients opt in to v6, using a separate CDN cache key.
async function gallery(textured,strict=false){
  const {data}=await read();
  const rows=data.items.filter(i=>i.state==='approved'&&(textured||i.recipe.format!=='handmedown-workshop-6'))
    .sort((a,b)=>(b.approvedAt??b.created)-(a.approvedAt??a.created));
  const totals=new Map();
  if(rows.length){
    await Promise.all(activity.map(async key=>{
      try{
        for(const row of (await read(key)).data.items){
          const sum=totals.get(row.id)||{adds:0,downloads:0};
          sum.adds+=row.adds;
          sum.downloads+=row.downloads;
          totals.set(row.id,sum);
        }
      }catch(e){
        if(strict)throw e;
        console.warn('Activity totals temporarily unavailable')
      }
    }));
  }
  return {items:rows.map(({id,recipe})=>{
    const {adds=0,downloads=0}=totals.get(id)||{};
    return {id,recipe,adds,downloads};
  })};
}
// Independent, bounded daily counters. No request metadata, receipt, camera
// identifier, timestamp or visitor key belongs in a website count.
const traffic=Array.from({length:4},(_,n)=>'website/daily-v1-'+n+'.json');
const pages=['home','workshop','gallery','starter','community','support','privacy'];
const today=()=>Math.floor(Date.now()/86400000);
function recordPage(req,b){
  const origin=req.headers.origin;
  const local=origin==='http://127.0.0.1:18746'&&req.headers.host==='127.0.0.1:18746';
  if(!local&&origin!=='https://handmedown.camera')error(403,'Use the public website.');
  if(req.headers['sec-fetch-site']==='cross-site')error(403,'Use the public website.');
  if(Object.keys(b).sort().join()!=='action,event,page'||!pages.includes(b.page)||
     !['visit','view','testflight'].includes(b.event)||
     (b.event==='testflight'&&!['home','support'].includes(b.page)))error(400,'Unknown website count.');
  const day=today();
  return change(data=>{
    data.items=data.items.filter(row=>row.day>day-30);
    let row=data.items.find(r=>r.day===day&&r.page===b.page);
    if(!row)data.items.push(row={day,page:b.page,visits:0,views:0,clicks:0});
    if(b.event==='testflight')row.clicks++;
    else {
      row.views++;
      if(b.event==='visit')row.visits++;
    }
    return {value:{counted:true}};
  },traffic[randomBytes(1)[0]%traffic.length]);
}
async function websiteTotals(){
  const day=today(), totals=new Map();
  const buckets=await Promise.all(traffic.map(key=>read(key)));
  for(const {data} of buckets)for(const row of data.items){
    if(row.day<=day-30||row.day>day||!pages.includes(row.page))continue;
    const key=row.day+'-'+row.page;
    const sum=totals.get(key)||{day:row.day,page:row.page,visits:0,views:0,clicks:0};
    for(const field of ['visits','views','clicks'])sum[field]+=row[field];
    totals.set(key,sum);
  }
  return {day,rows:[...totals.values()]};
}
async function stats(){
  // Never present a storage outage as a day with no visitors or bag adds.
  const [site,cameras]=await Promise.allSettled([websiteTotals(),gallery(true,true)]);
  return {
    site:site.status==='fulfilled'?site.value:null,
    cameras:cameras.status==='fulfilled'?cameras.value.items.map(({id,adds,downloads})=>({id,adds,downloads})):null
  };
}
const receipt = r=>({id:r.id,state:r.state,reason:r.reason || '',name:r.recipe.name});
function moderate(b,req) {
  const auth=req.headers.authorization||'';
  const expected=process.env.WORKSHOP_ADMIN_HASH;
  if(!/^[0-9a-f]{64}$/.test(expected||'') || !auth.startsWith('Bearer ') ||
     !timingSafeEqual(Buffer.from(expected),Buffer.from(sha(auth.slice(7))))) error(401,'Sign in to review cameras.');
  if(b.action==='stats')return stats();
  if(b.action==='queue')return read().then(({data})=>({items:data.items.map(({id,recipe,state,created,reason,reported})=>({id,recipe,state,created,reason,reported}))}));
  return change(data=>{
    const item=data.items.find(i=>i.id===b.id);
    if(!item || item.state!==b.state)error(409,'This item changed. Reload the queue.');
    if(b.action==='approve'&&item.state==='pending'){
      recipeOf(item.recipe);
      item.state='approved';
      item.approvedAt=Date.now();
    } else if(b.action==='dismiss' && item.reported && item.state==='approved'){
      delete item.reported;
    } else if((b.action==='return'&&item.state==='pending')||(b.action==='remove'&&item.state==='approved')){
      if(typeof b.reason!=='string' || !b.reason.trim() || b.reason.length>420)error(400,'Give the maker a reason (1–420 characters).');
      item.state=b.action==='remove'?'removed':'returned';
      item.reason=b.reason.trim();
      item.closed=Date.now();
      delete item.reported;
    } else invalid();
    return {value:receipt(item)};
  });
}
function throttle(req,data,now){
  const ip=address(req);
  const bucket=createHmac('sha256', process.env.WORKSHOP_ADMIN_HASH).update(String(ip)).digest('hex').slice(0,24);
  data.rates=data.rates.filter(r=>r.at>now-3600000);
  if(data.rates.length>=80||data.rates.filter(r=>r.bucket===bucket).length>=6)limit();
  data.rates.push({at:now,bucket});
}
async function handle(req){
  if(req.method==='GET')return gallery(new URL(req.url,'https://handmedown.camera').searchParams.get('format')==='6');
  if(req.method!=='POST')error(405,'Use GET or POST.');
  if(req.headers['content-type']?.split(';')[0]!=='application/json')invalid();
  const b=req.body;
  if(!b||typeof b!=='object'||Buffer.byteLength(JSON.stringify(b))>10000)invalid();
  if(!process.env.WORKSHOP_ADMIN_HASH)error(503,'Workshop is not accepting cameras.');
  if(b.action==='website')return recordPage(req,b);
  if(b.action==='activity')return count(req,b);
  if(b.action==='report')return change(data=>{
    const r=data.items.find(i=>i.state==='approved'&&i.id===b.id);
    if(!r)error(404,'Camera unavailable.');
    if(r.reported)return {unchanged:true,value:{reported:true}};
    throttle(req,data,Date.now());
    r.reported=true;
    return {value:{reported:true}};
  });
  if(!['submit','status'].includes(b.action))return moderate(b,req);
  if(typeof b.token!=='string'||!/^[0-9a-f]{64}$/.test(b.token))invalid();
  const owner=sha(b.token);
  if(b.action==='status'){
    const {data}=await read();
    const r=data.items.find(i=>i.owner===owner);
    if(!r)error(404,'No submission found for this receipt.');
    return {...receipt(r),recipe:r.recipe};
  }
  if(b.consent!==true||Object.keys(b).sort().join()!=='action,consent,recipe,token')invalid();
  const recipe=recipeOf(b.recipe), digest=sha(JSON.stringify(recipe));
  return change(data=>{
    const existing=data.items.find(i=>i.owner===owner);
    if(existing){
      if(existing.digest!==digest)error(409,'Receipt already in use.');
      return {unchanged:true,value:receipt(existing)};
    }
    if(starters.has(JSON.stringify(recipe)))error(409,'Make a variation of this starter before submitting.');
    const now=Date.now();
    data.items=data.items.filter(i=>!i.closed||i.closed>now-90*86400000);
    if(data.items.some(i=>i.digest===digest&&!i.closed))error(409,'That camera is already in review or in the gallery.');
    if(data.items.length>=500||data.items.filter(i=>i.state==='pending').length>=150)limit();
    throttle(req,data,now);
    const row={id:'c-'+randomBytes(10).toString('hex'),recipe,owner,digest,state:'pending',created:now};
    data.items.unshift(row);
    return {value:receipt(row)};
  });
}
module.exports=async(req,res)=>{
  res.setHeader('Cache-Control','private, no-store');
  try {
    const result=await handle(req);
    if(req.method==='GET')res.setHeader('Vercel-CDN-Cache-Control','public, s-maxage=20');
    return res.status(200).json(result);
  }catch(e){
    if(!e.publicCode)console.error('Workshop storage failure',e.name);
    const result={error:e.publicCode?e.message:'Workshop is temporarily unavailable. Please retry.'};
    if(req.body?.action==='submit'&&[400,409,429].includes(e.publicCode))result.rejected=true;
    if(req.body?.action==='status'&&e.publicCode===404)result.missing=true;
    return res.status(e.publicCode||503).json(result);
  }
};

// Detail pages must never draw from the moderation projection.
module.exports.approvedRecipe=async id=>{
  const {data}=await read();
  return data.items.find(i=>i.id===id&&i.state==='approved')?.recipe;
};

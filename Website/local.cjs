// Serve the staged site on loopback with an ephemeral, isolated review queue.
// No Vercel credentials, remote writes or real submissions.
const {createServer}=require('node:http');
const {resolve,sep,extname}=require('node:path');
const {readFile}=require('node:fs/promises');
const {createHash}=require('node:crypto');
const stage=resolve(process.argv[2]), root=resolve(stage,'public');
const blob=require.resolve('@vercel/blob',{paths:[stage]});
const store=new Map();
let revision=0;
class BlobPreconditionFailedError extends Error {}
require.cache[blob]={loaded:true,exports:{
  BlobPreconditionFailedError,
  get:async key=>{
    const record=store.get(key);
    return record?{stream:new Response(record.data).body,blob:{etag:'W/"'+record.revision+'"'},statusCode:200}:null;
  },
  put:async(key,data,options)=>{
    const prior=store.get(key);
    if(options.access!=='private'||(prior?options.ifMatch!==String(prior.revision):options.allowOverwrite!==false))
      throw new BlobPreconditionFailedError();
    store.set(key,{data,revision:++revision});
  }
}};
process.env.WORKSHOP_ADMIN_HASH=createHash('sha256').update('local-review').digest('hex');
delete process.env.BLOB_READ_WRITE_TOKEN;
process.env.HMD_LOCAL_DESK='1';
const api=require(resolve(stage,'api/community.js'));
const types={'.css':'text/css','.js':'text/javascript','.html':'text/html','.json':'application/json','.png':'image/png','.webp':'image/webp','.svg':'image/svg+xml','.jpg':'image/jpeg','.woff2':'font/woff2'};
const headers=require(resolve(stage,'vercel.json')).headers[0].headers;
createServer(async(req,res)=>{
  try{
    for(const h of headers)res.setHeader(h.key,h.value);
    let url=new URL(req.url,'http://127.0.0.1').pathname;
    if(url==='/api/community/'){
      let data='';
      for await(const chunk of req)data+=chunk;
      if(data)req.body=JSON.parse(data);
      res.status=code=>{res.statusCode=code;return res};
      res.json=value=>{res.setHeader('Content-Type','application/json');res.end(JSON.stringify(value))};
      return await api(req,res);
    }
    const card=url.match(/^\/cameras\/(c-[0-9a-f]{20})\/$/)||url.match(/^\/cards\/([a-z][a-z0-9-]{1,55})\.png$/);
    if(card){
      req.query={id:card[1],image:url.endsWith('.png')?'1':'0'};
      return await require(resolve(stage,'api/card.js'))(req,res);
    }
    if(url.endsWith('/'))url+='index.html';
    const file=resolve(root,'.'+url);
    if(!file.startsWith(root+sep))throw Error();
    const data=await readFile(file);
    res.setHeader('Content-Type',types[extname(file)]||'application/octet-stream');
    res.end(data);
  }catch{res.statusCode=404;res.end()}
}).listen(18746,'127.0.0.1',()=>console.log('Local Workshop on 127.0.0.1:18746'));

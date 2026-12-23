// Use the public recipe only. No receipt, original photo or private feedback
// belongs in a share preview, even when the requester is the creator.
const {approvedRecipe}=require('./community.js');
const template=require('../card-template.json');
const starters=require('../starters.json');
const Recipe=require('../public/workshop/recipe.js');
const base='https://handmedown.camera';
const escape=value=>value.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
function page(id,p){
  const url=base+'/cameras/'+id+'/';
  const title=escape(p.name)+' · HandMeDown Workshop';
  const summary=escape([p.by?'By '+p.by:null,p.body,p.palette,p.frame,'Try this camera in HandMeDown.'].filter(Boolean).join(' · '));
  return template
    .replaceAll(base+'/shared/',url)
    .replaceAll(base+'/social.jpg',base+'/cards/'+id+'.png')
    .replaceAll('Try a community camera or take a copy with you.',()=>summary)
    .replaceAll('Community camera · HandMeDown Workshop',()=>title)
    .replace('<title>', '<link rel="canonical" href="'+url+'"><title>');
}
// The recipe behind an ID never changes, so neither does its picture. Approval is
// still checked on every request, before a kept picture is handed out.
const drawn=new Map();
async function picture(id,p){
  let png=drawn.get(id);
  if(!png){
    if(drawn.size>=12)drawn.delete(drawn.keys().next().value);
    png=artwork(p);
    drawn.set(id,png);
    png.catch(()=>drawn.delete(id));
  }
  return png;
}
let scene;
async function artwork(p){
  const {createCanvas,loadImage,GlobalFonts}=require('@napi-rs/canvas');
  const Surface=require('../surface.cjs');
  if(!scene){
    GlobalFonts.registerFromPath(__dirname+'/../public/fonts/bricolage-grotesque-latin-wght-normal.woff2','Grotesque');
    GlobalFonts.registerFromPath(__dirname+'/../public/fonts/gochi-hand-latin-400-normal.woff2','Hand');
    scene=loadImage(__dirname+'/../public/workshop/assets/pier.png').catch(e=>{scene=null;throw e});
  }
  const canvas=createCanvas(1200,630),ctx=canvas.getContext('2d');
  const body=createCanvas(696,458);
  Surface(body,p,await scene);
  ctx.fillStyle='#f7eedc';ctx.fillRect(0,0,1200,630);
  ctx.fillStyle='#103f37';ctx.fillRect(0,0,1200,12);
  ctx.fillStyle='#ad321d';ctx.font='bold 31px Grotesque';ctx.fillText('HandMeDown',55,98);
  ctx.fillStyle='#103f37';ctx.font='bold 52px Grotesque';
  const words=p.name.split(' ');
  let line=words.shift();
  while(words.length&&ctx.measureText(line+' '+words[0]).width<385)line+=' '+words.shift();
  ctx.fillText(line,55,words.length?270:304,392);
  if(words.length)ctx.fillText(words.join(' '),55,328,392);
  ctx.font='30px Grotesque';
  ctx.fillText(p.by?'By '+p.by:p.body+' · '+p.palette,55,392,392);
  ctx.font='26px Grotesque';ctx.fillText('handmedown.camera',55,550);
  ctx.translate(813,315);ctx.rotate(-0.048);
  ctx.shadowColor='#30150050';ctx.shadowBlur=26;ctx.shadowOffsetY=17;
  ctx.drawImage(body,-348,-229);
  return canvas.encode('png');
}
module.exports=async(req,res)=>{
  res.setHeader('Cache-Control','private, no-store');
  if(!['GET','HEAD'].includes(req.method)){res.statusCode=405;return res.end()}
  const {id,image}=req.query;
  try{
    const starter=image==='1'&&starters.find(row=>row.id===id);
    const p=starter?Recipe.withLayout(starter.recipe):
      typeof id==='string'&&/^c-[0-9a-f]{20}$/.test(id)&&await approvedRecipe(id);
    if(!p){
      res.statusCode=404;
      res.setHeader('Content-Type','text/html; charset=utf-8');
      return res.end('<p>Camera unavailable. <a href="/community/">Back to the camera gallery</a></p>');
    }
    const png=image==='1';
    const body=png?await picture(id,p):page(id,p);
    res.setHeader('Content-Type',png?'image/png':'text/html; charset=utf-8');
    // A busy chat asks for the same card many times. A camera taken down still
    // leaves its page and card within a minute.
    res.setHeader('Vercel-CDN-Cache-Control','public, s-maxage='+(starter?86400:60));
    res.end(body);
  }catch(e){
    console.error('Workshop card unavailable',e.name);
    res.statusCode=503;
    res.end('Try again later.');
  }
};

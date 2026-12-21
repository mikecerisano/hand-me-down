// Geometry is shared with the file validator. All dimensions are in 1200 x 790 body units.
// Half widths, half heights and min/max percentage of the master artwork.
const Layout=(()=>{
 const specs={
  Finder:[350,265,55,135], Shutter:[88,88,75,165], Badge:[192,49,65,145],
  Dial:[114,114,65,140], Zoom:[110,43,80,140], Flash:[92,45,80,145],
  Timer:[58,58,80,150], Flip:[58,58,80,150], Play:[58,58,80,150],
  Speaker:[36,63,70,170], Counter:[82,47,75,155], Grip:[61,221,65,140],
  Eyepiece:[94,46,70,135], Screw:[12,12,85,145], Slot:[226,16,65,165],
  Grid:[58,58,80,150], Wheel:[100,45,75,150], Lamp:[26,26,85,165],
  Meter:[122,73,68,150], Rewind:[80,80,70,142], Lever:[111,46,70,160],
  Shoe:[99,71,70,135], Latch:[44,96,70,155], Strap:[55,66,70,145],
  Level:[108,35,72,150], Grille:[90,63,70,140], Flashbulb:[116,55,70,160],
  Tally:[85,27,70,180], Record:[62,62,78,145], Focus:[77,43,75,155],
  Cassette:[150,68,70,155], Date:[111,38,75,156], ISO:[70,70,76,150],
  Rivet:[22,22,65,160]
 };
 const presets={
  Cinema:[["Finder",422,497,106],["Shutter",1001,172,143],["Badge",304,116,115],["Tally",689,66],
   ["Counter",686,173],["Grille",1000,417],["Focus",1000,561],["Flash",1000,695],["Level",417,233]],
  Dive:[["Finder",428,391,92],["Shutter",976,194,133],["Badge",428,703],["Flash",974,417],
   ["Timer",884,574],["Play",1052,574],["Lamp",749,82],["Level",419,74],["Rivet",68,69],["Rivet",1121,708]],
  Toy:[["Finder",757,387,91],["Shutter",225,286,145],["Badge",757,700],["Speaker",1104,364],
   ["Flashbulb",225,79],["Play",135,555],["Flip",302,555],["Lamp",230,689],["Slot",753,68]],
  Studio:[["Finder",717,432,104],["Shutter",188,654,103],["Badge",720,90],["Meter",190,332],
   ["ISO",172,135],["Lever",182,479],["Rivet",1117,74],["Rivet",1117,714],["Lamp",317,135]],
  VHS:[["Finder",411,337,91],["Shutter",1040,596,125],["Badge",395,683],["Cassette",946,129],
   ["Record",869,338],["Play",1050,338],["Date",797,708],["Grille",827,541,78],["Lamp",67,683]],
  Classic:[["Finder",388,462,98],["Shutter",1060,100,85],["Badge",466,98],["Eyepiece",145,96],
   ["Dial",925,315],["Zoom",927,526],["Speaker",1114,430],["Flash",917,670],["Lamp",1088,664]],
  Booth:[["Finder",439,362,90],["Shutter",957,212,148],["Badge",439,686],["Slot",439,62],
   ["Flash",956,447],["Timer",868,626],["Flip",1050,626],["Speaker",71,451]],
  Press:[["Finder",610,466,102],["Shutter",1073,96,85],["Badge",282,92],["Dial",823,101,70],
   ["Flash",125,425],["Timer",1081,360],["Flip",1081,563],["Counter",585,95],["Screw",72,702],["Screw",1113,702]],
  Sidecar:[["Finder",704,387,92],["Shutter",180,161,121],["Badge",694,703],["Grip",1110,408],
   ["Flash",177,386],["Timer",106,551],["Play",254,551],["Counter",179,697],["Slot",700,66]],
  Scope:[["Finder",427,502,94],["Shutter",974,171,143],["Badge",334,109,125],["Counter",688,112],
   ["Flash",980,686],["Timer",1070,514],["Flip",891,514],["Wheel",975,370],["Lamp",46,108]],
  Pocket:[["Finder",338,347,76],["Shutter",792,141],["Badge",341,641],["Grip",1096,392,120],
   ["Dial",811,387,90],["Flash",811,591],["Zoom",810,706],["Speaker",86,680,80],["Screw",633,724]]
 };
 function preset(key){
  const list=presets[key].map(([kind,x,y,size=100])=>({kind,x,y,size}));
  if(["Booth","Pocket","Toy","Studio"].includes(key))list[0].shape="Square";
  if(key==="Scope")Object.assign(list[0],{shape:"Wide",size:106,y:521});
  if(key==="Cinema")list[0].shape="Wide";
  return list
 }
 const bodies=["Compact","Instant","Rangefinder","Cinema","Dive","Toy","Studio","VHS"];
 const standard=body=>preset(({Instant:"Booth",Rangefinder:"Press",Compact:"Classic"})[body]||body);
 const repeated=k=>["Screw","Rivet"].includes(k);
 const bounds=p=>{
  const [w,h]=p.shape==="Wide"?[350,160]:p.shape==="Square"?[265,265]:specs[p.kind];return {w:Math.ceil(w*p.size/100),h:Math.ceil(h*p.size/100)}
 };
 const clamp=(v,a,b)=>Math.max(a,Math.min(b,v));
 function clip(p){
  const {w,h}=bounds(p);
  return {...p,x:clamp(Math.round(p.x),20+w,1180-w),y:clamp(Math.round(p.y),20+h,770-h)}
 }
 function hit(p,q){
  const a=bounds(p),b=bounds(q);
  return Math.abs(p.x-q.x)<a.w+b.w+12&&Math.abs(p.y-q.y)<a.h+b.h+12
 }
 function validate(parts){
  if(!Array.isArray(parts)||parts.length<2||parts.length>24)throw Error("Keep 2 to 24 parts.");
  const found=new Set();
  const result=[];
  for(const v of parts){
   const shaped=v?.kind==="Finder"&&["Wide","Square"].includes(v.shape);
   if(!v||Object.keys(v).sort().join(",")!==(shaped?"kind,shape,size,x,y":"kind,size,x,y")||typeof v.kind!=="string"||
      !Object.hasOwn(specs,v.kind)||![v.x,v.y,v.size].every(Number.isSafeInteger))throw Error("Check the camera parts.");
   const {kind,x,y,size}=v, [,,min,max]=specs[kind];
   if(size<min||size>max||clip(v).x!==x||clip(v).y!==y)throw Error("Check the "+kind+" bounds.");
   if(found.has(kind)&&!repeated(kind))throw Error("Duplicate "+kind);
   if(result.some(q=>hit(v,q)))throw Error(kind+" overlaps another part.");
   result.push(shaped?{kind,x,y,size,shape:v.shape}:{kind,x,y,size});found.add(kind)
  }
  if(!found.has("Finder")||!found.has("Shutter"))throw Error("Keep a finder and a shutter.");
  return result
 }
 // Positions at obstacle edges include the nearest free space without a pixel search.
 function nearest(part,others){
  const p=clip(part),a=bounds(p);
  if(!others.some(q=>hit(p,q)))return p;
  const xs=[p.x],ys=[p.y];
  for(const q of others){
   const b=bounds(q),dx=a.w+b.w+12,dy=a.h+b.h+12;
   xs.push(q.x-dx,q.x+dx);ys.push(q.y-dy,q.y+dy)
  }
  let best=null,cost=Infinity;
  for(const x of xs)for(const y of ys){
   if(x<a.w+20||x>1180-a.w||y<a.h+20||y>770-a.h)continue;
   const d=(x-p.x)**2+(y-p.y)**2;
   if(d>=cost)continue;
   const next={...p,x,y};
   if(!others.some(q=>hit(next,q))){best=next;cost=d}
  }
  return best
 }
 function arrange(parts,index,proposed){
  const p=clip(proposed),out=parts.slice();
  out[index]=p;
  // Keep the finder anchored when dragging controls. Move only neighbours in the way.
  const moving=[],fixed=[p];
  parts.forEach((q,i)=>{
   if(i===index)return;
   if(hit(p,q))moving.push(i);else fixed.push(q)
  });
  for(const i of moving.sort((a,b)=>specs[parts[b].kind][0]-specs[parts[a].kind][0])){
   const q=parts[i],pos=q.kind!=="Finder"&&nearest(q,fixed);
   if(!pos||Math.hypot(q.x-pos.x,q.y-pos.y)>240){
    const fallback=nearest(p,parts.filter((_,j)=>j!==index));
    return fallback?parts.map((v,j)=>j===index?fallback:v):null
   }
   fixed.push(pos);out[i]=pos
  }
  return out
 }
 // The drag origin stays fixed. A guide can only attract the moving part
 // into free space, never push a neighbour or pull a part across the finder.
 function align(list,i,x,y,tolerance,previous={}){
  const part=list[i],others=list.filter((_,j)=>j!==i);
  const raw=clip({...part,x,y});
  function target(key){
   if(!tolerance)return;
   const value=raw[key],held=previous[key];
   if(held!=null&&Math.abs(held-value)<=tolerance*1.5)return held;
   let best,delta=tolerance;
   for(const point of [...others,{x:600,y:395}]){
    const d=Math.abs(point[key]-value);
    if(d<=delta){best=point[key];delta=d}
   }
   return best
  }
  const sx=target("x"),sy=target("y");
  const axes=[];
  if(sx!=null)axes.push({x:sx});
  if(sy!=null)axes.push({y:sy});
  if(axes.length===2){
   if(Math.abs(raw.x-sx)>Math.abs(raw.y-sy))axes.reverse();
   axes.unshift({x:sx,y:sy})
  }
  for(const guides of axes){
   const candidate=clip({...raw,...guides});
   if(Object.keys(guides).some(k=>candidate[k]!==guides[k])||others.some(q=>hit(candidate,q)))continue;
   const next=list.slice();next[i]=candidate;return {next,guides}
  }
  return {next:move(list,i,x,y,part.size),guides:{}}
 }
 function move(parts,i,x,y,size){
  const old=parts[i], [,,min,max]=specs[old.kind];
  size=clamp(Math.round(size),min,max);
  for(;size>old.size;size--){
   const result=arrange(parts,i,{...old,x,y,size});
   if(result)return result
  }
  return arrange(parts,i,{...old,x,y,size:clamp(size,min,max)})||parts
 }
 // Older recipes may contain both pieces. Keep them readable, but only
 // offer one flash mechanism when building or editing a camera.
 const flashPart=k=>k==="Flash"||k==="Flashbulb";
 const available=(parts,kind)=>repeated(kind)||!parts.some(p=>p.kind===kind||flashPart(kind)&&flashPart(p.kind));
 function add(parts,kind){
  if(parts.length>=24||!available(parts,kind))return null;
  const min=specs[kind][2];
  for(let size=100;size>=min;size=Math.max(min,size-5)){
   const part=nearest({kind,x:1000,y:530,size},parts);
   if(part)return [...parts,part];
   if(size===min)break
  }
  return null
 }
 function reshape(list,i,shape){
  const p={...list[i]};
  if(p.kind!=="Finder")return null;
  if(shape==="Classic")delete p.shape;
  else p.shape=shape;
  for(;p.size>=specs.Finder[2];p.size--){
   const next=arrange(list,i,p);
   if(next)return next
  }
  return null
 }
 return {bodies,repeated,available,specs,presets,preset,standard,bounds,validate,move,align,add,reshape}
})();
if(typeof module!=="undefined")module.exports=Layout;

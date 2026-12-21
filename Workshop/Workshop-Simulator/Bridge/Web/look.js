// Workshop 3. Input is an SDR browser image. Linearisation does not undo a phone's tone mapping.
function developSource(img,frame,limit=1000){
  const ratio={"4:3":4/3,"1:1":1,"2.39:1":2.39}[frame];
  const iw=img.naturalWidth||img.width,ih=img.naturalHeight||img.height;
  const sw=Math.min(iw,ih*ratio),sh=sw/ratio;
  const c=document.createElement("canvas"),ctx=c.getContext("2d",{colorSpace:"srgb",willReadFrequently:true});
  const w=c.width=limit,h=c.height=Math.round(w/ratio);
  ctx.fillStyle="#fff";ctx.fillRect(0,0,w,h);
  ctx.drawImage(img,(iw-sw)/2,(ih-sh)/2,sw,sh,0,0,w,h);
  return {w,h,pixels:ctx.getImageData(0,0,w,h)};
}

const PrintEngine=(()=>{
  const clamp=x=>Math.max(0,Math.min(x,1));
  const decode=x=>x<=.04045?x/12.92:((x+.055)/1.055)**2.4;
  const encode=x=>x<=.0031308?12.92*x:1.055*x**(1/2.4)-.055;
  const linear=Float64Array.from({length:256},(_,i)=>decode(i/255));
  const N=65536;
  const srgb=Float32Array.from({length:N+1},(_,i)=>encode(i/N));
  // Three normalised sliding box passes per axis approximate a smooth point spread.
  function scatter(m,w,h,r){
    let from=m.slice(),to=new Float32Array(m.length);
    function axis(rows,width,step,stride){
      for(let y=0;y<rows;y++){
        const row=y*stride;
        let total=0;
        for(let x=-r;x<=r;x++)total+=from[row+Math.min(width-1,Math.max(x,0))*step];
        for(let x=0;x<width;x++){
          to[row+x*step]=total/(2*r+1);
          total+=from[row+Math.min(x+r+1,width-1)*step]-from[row+Math.max(0,x-r)*step];
        }
      }
      [from,to]=[to,from];
    }
    for(let k=0;k<3;k++){axis(h,w,1,w);axis(w,h,w,1)}
    return from
  }
  function prepare({pixels,w,h}){
    const d=pixels.data,len=w*h,mask=new Float32Array(len),edge=new Float32Array(len);
    const grain=new Float32Array(len),random=new Float32Array(len);
    let seed=20261215;
    function noise(){seed=(Math.imul(1664525,seed)+1013904223)>>>0;return seed/4294967296-.5}
    for(let i=0,j=0;i<len;i++,j+=4){
      const y=.2126*linear[d[j]]+.7152*linear[d[j+1]]+.0722*linear[d[j+2]];
      const t=clamp((y-.32)/.68);
      mask[i]=t*t*(3-2*t);
      const dx=(i%w+.5)/w-.5,dy=(Math.floor(i/w)+.5)/h-.5;
      edge[i]=3.1*(dx*dx+dy*dy)**2;
      random[i]=noise()+noise()+noise()
    }
    // Local correlation keeps texture from reading as isolated digital specks.
    const reduced=Math.min(1,w/1000);
    for(let y=0,i=0;y<h;y++)for(let x=0;x<w;x++,i++){
      const a=x?i-1:i,b=x+1<w?i+1:i,c=y?i-w:i,e=y+1<h?i+w:i;
      grain[i]=reduced*(random[i]*.69+(random[a]+random[b]+random[c]+random[e])*.18);
    }
    const tight=scatter(mask,w,h,Math.max(1,Math.round(.005*w)));
    const wide=scatter(mask,w,h,Math.max(1,Math.round(.021*w)));
    for(let i=0;i<len;i++){
      const near=Math.max(0,tight[i]-mask[i]),tail=Math.max(0,wide[i]-mask[i]);
      tight[i]=.86*near+.14*tail;
      wide[i]=.26*near+.74*tail
    }
    return {tight,wide,grain,edge}
  }

  // Luminance curve through display space with a linear-light exposure and a
  // continuous shoulder. Bounds keep the curve increasing across all sliders.
  // One curve per active tone setting. Hardware, colour and optics share this table.
  let lastCurve,curveKey;
  function tone(p){
    const key=[p.exposure,p.shadows,p.highlights,p.contrast,p.fade,p.paper,p.stock,p.development,p.toe,p.rolloff].join(",");
    if(key===curveKey)return lastCurve;
    const gain=2**(p.exposure/10),k=.62;
    const shoulder=gain>1?(gain-1)/(gain-k):0;
    const shadow=p.shadows*(p.shadows<0?.008:.015);
    const high=p.highlights*(p.highlights>0?.008:.015);
    const strength=(p.development??0)*.0045
      +(p.paper==="Gloss"?.30:p.paper==="Newsprint"?.29:p.paper==="Matte"?-.19:0)
      +(p.stock==="Chrome"?.21:p.stock==="Portrait"?-.14:0);
    const toe=(p.toe??0)*.008,roll=(p.rolloff??0)*.008+(p.stock==="Portrait"?.12:0);
    const table=new Float32Array(N+1);
    for(let i=0;i<=N;i++){
      let light=i/N*gain;
      if(light>k && shoulder){
        const z=(light-k)/(1-k);
        light=k+(1-k)*z/(1+shoulder*z)
      }
      let x=srgb[Math.round(clamp(light)*N)];
      x+=x*(1-x)*(shadow*(1-x)**2+high*x*x);
      x+=p.contrast*.009*x*(1-x)*(2*x-1);
      x=x*(1-p.fade*.00165)+p.fade*.0014;
      if(p.stock){
        x+=strength*x*(1-x)*(2*x-1);
        x+=toe*x*(1-x)*(1-x)*(1-x);
        const t=Math.max(0,x-.58);
        x-=roll*t*t/.84;
        if(p.paper==="Matte")x=.042+.92*x;
        if(p.paper==="Newsprint")x=.09+.77*x
      }
      table[i]=decode(clamp(x))
    }
    curveKey=key;lastCurve=table;return table
  }

  // Apparent clump spacing at a 1000px print, fine fraction, density, tail weight.
  // Style studies, not measurements of a particular emulsion.
  const profiles={
    "Medium format":[1.02,.77,.65,.05],"35mm":[1.55,.54,.94,.16],
    "16mm":[2.35,.43,1.01,.22],"Super 8":[3.65,.43,1.08,.29],
    Pushed:[2.15,.44,1.15,.69],Silver:[1.34,.29,1.05,.75],Digital:[1.12,.85,.88,.19]
  };
  // Interpolate two rows of independent noise. Normalise the weights so a
  // smooth sky doesn't acquire a checkerboard of high/low variance.
  function field(w,h,spacing,seed){
    const step=Math.max(1,spacing),cols=Math.ceil(w/step)+1;
    const out=new Float32Array(w*h),offset=new Int32Array(w),weights=new Float64Array(w);
    function noise(){seed=(Math.imul(1664525,seed)+1013904223)>>>0;return seed/4294967296-.5}
    function fill(row){for(let j=0;j<cols;j++)row[j]=noise()+noise()+noise()}
    for(let x=0;x<w;x++){
      offset[x]=Math.floor(x/step);
      weights[x]=x/step-offset[x]
    }
    let a=new Float32Array(cols),b=new Float32Array(cols),line=0;
    fill(a);fill(b);
    for(let y=0,i=0;y<h;y++){
      if(Math.floor(y/step)>line){const t=a;a=b;b=t;fill(b);line++}
      const v=y/step-line,vy=1/Math.sqrt(v*v+(1-v)*(1-v));
      for(let x=0;x<w;x++,i++){
        const j=offset[x],u=weights[x];
        const top=a[j]*(1-u)+a[j+1]*u,bottom=b[j]*(1-u)+b[j+1]*u;
        out[i]=(top*(1-v)+bottom*v)*vy/Math.sqrt(u*u+(1-u)*(1-u))
      }
    }
    return out
  }
  function texture(w,h,p,scale=Math.max(w,h)/1000){
    const [size,fine,strength,tail]=profiles[p.grainStyle];
    const pitch=size*2**(p.grainSize/100),step=pitch*scale;
    const coarse=field(w,h,step,47811),micro=field(w,h,step*.43,34837);
    const rough=tail+p.roughness*.005;
    // Estimate box-filter attenuation relative to the print. Shape the
    // distribution before attenuation so small finders retain the same tails.
    const aperture=step*(1+.4*(1-scale));
    const a=(1-fine)*Math.min(1,aperture),b=fine*Math.min(1,aperture*.5);
    const gain=.82*strength/Math.sqrt((1-fine)**2+fine**2);
    const printRMS=Math.hypot((1-fine)*Math.min(1,pitch),fine*Math.min(1,pitch*.5));
    const shape=1.85*printRMS/Math.hypot(a,b);
    for(let i=0;i<coarse.length;i++){
      const n=(coarse[i]*a+micro[i]*b)*gain;
      coarse[i]=n*(1+rough*(Math.min(1.6,Math.abs(n)*shape)-.68))
    }
    const tint=p.grainStyle==="Digital"&&p.palette==="Colour";
    return {grain:coarse,red:tint?field(w,h,step*2.8,28171):null,blue:tint?field(w,h,step*3.4,90313):null}
  }

  function render(base,p,a,rect){
    const {tight,wide,edge}=base.maps??=prepare(base);
    // Only one custom texture per source, independent of the amount slider.
    const style=p.grainStyle, digital=style==="Digital", pushed=style==="Pushed";
    let maps=base.maps;
    if(style&&p.grain>0){
      const key=[style,p.grainSize,p.roughness,p.palette].join("/");
      if(maps.stock?.key!==key)maps.stock={key,...texture(base.w,base.h,p)};
      maps=maps.stock
    }
    const {grain,red,blue}=maps;
    const colourNoise=Math.min(1,Math.max(base.w,base.h)*.003)*p.grain*.0011;
    const d=base.pixels.data,curve=tone(p),mono=p.palette!=="Colour",sepia=p.palette==="Sepia";
    const temp=mono?0:p.warmth*.006,magenta=mono?0:p.tint*.005;
    const rw=2**(temp+magenta*.4),gw=2**(-magenta),bw=2**(-temp+magenta*.4);
    const portrait=p.stock==="Portrait", chrome=p.stock==="Chrome", tungsten=p.stock==="Tungsten";
    const dye=p.paper==="Newsprint"?.53:portrait?.90:chrome?1.18:1;
    const sat=mono?0:(1+p.saturation*.01)*dye;
    const reds=(p.reds??0)*.006+(portrait?.085:0);
    const leaves=(p.foliage??0)*.007-(portrait?.18:chrome?.08:0);
    const sky=(p.sky??0)*.006-(chrome?.22:0);
    const lows=(p.lowTone??0)*.006-(tungsten?.29:0),highs=(p.highTone??0)*.006+(tungsten?.14:0);
    const grainBias=(p.grainBias??0)*.009;
    // Keep 0–100 bit-identical. Above it add a wider, redder shoulder at bright edges.
    const rays=p.streak>0?(typeof module!=="undefined"?require("./flare.js"):Glass).map(base,p.span):null;
    const [fr,fg,fb]=mono?[.7,.7,.7]:p.flare==="Blue"?[.13,.53,1]:p.flare==="Amber"?[1,.54,.16]:[1,1,1];
    const boost=Math.max(0,p.halation-100)/100;
    const spill=boost*boost;
    const {x,y:top,w,h}=rect||{x:0,y:0,w:base.w,h:base.h};
    let out=0;
    for(let row=top;row<top+h;row++)for(let i=row*base.w+x,j=i*4,end=i+w;i<end;i++,j+=4){
      const bloom=wide[i]*p.bloom*.0022;
      const halo=tight[i]*p.halation*.0032;
      const redSpill=spill*(tight[i]*.42+wide[i]*.48);
      const r=(linear[d[j]]+bloom+halo+redSpill)*rw;
      const g=(linear[d[j+1]]+bloom+.16*halo+.075*redSpill)*gw;
      const b=(linear[d[j+2]]+bloom+.035*halo)*bw;
      const luma=.2126*r+.7152*g+.0722*b;
      let y=luma;
      if(p.stock){
        if(mono){
          if(p.filter==="Yellow")y=.42*r+.56*g+.02*b;
          if(p.filter==="Red")y=.78*r+.19*g+.03*b;
          if(p.filter==="Green")y=.09*r+.88*g+.03*b
        }
        if(tungsten&&mono)y=.86*y+.14*b;
        const change=reds*Math.max(0,r-Math.max(g,b))+leaves*Math.max(0,g-Math.max(r,b))+sky*Math.max(0,b-Math.max(r,g));
        y*=1+change/Math.max(.02,r,g,b)
      }
      let mid=curve[Math.round(Math.min(1,y)*N)]*(1-edge[i]*p.vignette*.01);
      const scale=luma>0?sat*mid/luma:0;
      let u=(r-luma)*scale,v=(g-luma)*scale,z=(b-luma)*scale;
      if(!mono&&(lows||highs)){
        const value=srgb[Math.round(clamp(mid)*N)];
        const split=mid*(1-mid)*(lows*(1-value)*(1-value)+highs*value*value);
        u+=split;v-=.19630872483221475*split;z-=split
      }
      if(sepia){u=.225*mid;v=-.027*mid;z=-.395*mid}
      // Keep a single chroma direction when one channel reaches the output boundary.
      const hi=Math.max(u,v,z),lo=Math.min(u,v,z);
      // First fit negative channels, then trade a little highlight brightness for
      // retained colour on vivid objects. Give near-neutral whites the full shoulder.
      let amount=mid+lo<0 ? -mid/lo : 1;
      const peak=mid+hi*amount;
      if(peak>1 && hi>0){
        const spread=(hi-lo)*amount/peak;
        const keep=.72*spread*spread;
        mid*=1-keep*(1-1/peak);
        amount=Math.min(amount,(1-mid)/hi)
      }
      const grey=srgb[Math.round(mid*N)];
      const shadow=pushed?1.55-1.1*grey:digital?1.8-1.6*grey:1;
      const delta=grain[i]*p.grain*.00128*4*grey*(1-grey)*shadow*(1+grainBias*(1-2*grey));
      // Limit the whole grain sample, preserving channel differences at bright edges.
      const R=srgb[Math.round(clamp(mid+amount*u)*N)];
      const G=srgb[Math.round(clamp(mid+amount*v)*N)];
      const B=srgb[Math.round(clamp(mid+amount*z)*N)];
      const power=rays?rays[i]*p.streak*.011:0;
      const flare=power/(1+power);
      const room=Math.min(R,G,B,1-R,1-G,1-B);
      const n=Math.max(-room,Math.min(delta,room));
      if(red){
        const s=colourNoise*(1-grey)*Math.min(1,grey*8);
        const r=red[i]*s,b=blue[i]*s;
        const rr=clamp(R+n+r),gg=clamp(G+n-.30*r-.10*b),bb=clamp(B+n+b);
        a[out++]=255*(rr+(1-rr)*flare*fr);a[out++]=255*(gg+(1-gg)*flare*fg);
        a[out++]=255*(bb+(1-bb)*flare*fb);a[out++]=255;
        continue
      }
      a[out++]=255*(R+n+(1-R-n)*flare*fr);a[out++]=255*(G+n+(1-G-n)*flare*fg);
      a[out++]=255*(B+n+(1-B-n)*flare*fb);a[out++]=255
    }
    return a
  }
  return {decode,encode,render,tone,texture}
})();

function develop(out,base,p,before){
  if(out.width!==base.w||out.height!==base.h){out.width=base.w;out.height=base.h}
  const ctx=out.getContext("2d");
  if(before){ctx.putImageData(base.pixels,0,0);return}
  if(p.format==="handmedown-workshop-2"){
    legacyDevelop(out,base.legacy??=legacySource(base),p,false);return
  }
  const im=base.output??=ctx.createImageData(base.w,base.h);
  PrintEngine.render(base,p,im.data);
  ctx.putImageData(im,0,0)
}
if(typeof module!=="undefined") module.exports=PrintEngine;

// A small, deterministic browser renderer. Keep source pixels and highlight maps between edits.
function legacySource({pixels,w,h}){
  const src=pixels.data;
  const bright=new Float32Array(w*h),grain=new Float32Array(w*h),corners=new Float32Array(w*h);
  let seed=851;
  function rand(){seed=(Math.imul(seed,1664525)+1013904223)>>>0;return seed/4294967296}
  for(let i=0,j=0;i<w*h;i++,j+=4){
    const l=(.299*src[j]+.587*src[j+1]+.114*src[j+2])/255;
    bright[i]=Math.max(0,(l-.58)/.42);
    grain[i]=(rand()+rand()-1)*(25+92*l*(1-l));
    const d=((i%w)/w-.5)**2+(Math.floor(i/w)/h-.5)**2;
    corners[i]=d*d*3.1;
  }
  function blur(data,radius){
    let front=data.slice(),back=new Float32Array(w*h);
    function pass(lines,n,step,lineStep){
      for(let i=0;i<lines;i++){
        const start=i*lineStep;
        let sum=0;
        for(let k=-radius;k<=radius;k++)sum+=front[start+Math.max(0,k)*step];
        for(let k=0;k<n;k++){
          back[start+k*step]=sum/(radius*2+1);
          sum+=front[start+Math.min(n-1,k+radius+1)*step]-front[start+Math.max(0,k-radius)*step];
        }
      }
      [front,back]=[back,front];
    }
    for(let i=0;i<2;i++){pass(h,w,1,w);pass(w,h,w,1)}
    return front
  }
  return {w,h,pixels,grain,corners,bright,wide:blur(bright,Math.round(w*.024)),near:blur(bright,Math.round(w*.009))}
}

function legacyDevelop(out,base,p,before){
  const {w,h,pixels,wide,near,bright,corners,grain}=base;
  if(out.width!==w||out.height!==h){out.width=w;out.height=h}
  const ctx=out.getContext("2d");
  if(before){ctx.putImageData(pixels,0,0);return}
  const im=ctx.createImageData(w,h),a=im.data,d=pixels.data;
  const gain=2**(p.exposure/20),sat=1+p.saturation*.01,contrast=1+p.contrast*.007;
  const fade=p.fade*.006,shadows=p.shadows*.9,highlights=p.highlights*.9;
  const red=p.warmth*.43,green=p.tint*.36,sepia=p.palette==="Sepia",mono=p.palette!=="Colour";
  for(let i=0,j=0;i<w*h;i++,j+=4){
    const lum=.299*d[j]+.587*d[j+1]+.114*d[j+2],v=lum/255;
    const shift=shadows*(1-v)**2+highlights*v*v;
    const mid=(((lum+shift)*gain-125)*contrast+125)*(1-fade*.58)+fade*104;
    const chroma=sat*gain*contrast;
    let r=mid+(mono?0:(d[j]-lum)*chroma+red+green*.28);
    let g=mid+(mono?0:(d[j+1]-lum)*chroma-green);
    let b=mid+(mono?0:(d[j+2]-lum)*chroma-red+green*.28);
    if(sepia){r=mid*1.07+10;g=mid*.95+3;b=mid*.74+7}
    const halo=Math.max(0,near[i]-bright[i])*p.halation*3.4;
    const light=wide[i]*p.bloom*.012;
    const n=grain[i]*p.grain*.01,fall=1-corners[i]*p.vignette*.01;
    a[j]=(r+(255-r)*light+halo)*fall+n;
    a[j+1]=(g+(255-g)*light+halo*(mono?1:.21))*fall+n;
    a[j+2]=(b+(255-b)*light+halo*(mono?1:.04))*fall+n;
    a[j+3]=255
  }
  ctx.putImageData(im,0,0)
}
if(typeof module!=="undefined") module.exports={legacySource,legacyDevelop};

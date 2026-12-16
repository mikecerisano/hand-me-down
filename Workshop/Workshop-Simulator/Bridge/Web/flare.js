// Isolate small, bright emitters in the ungraded frame. Broad white areas do not flare.
// Collapse each emitter to its energy centroid so a large bulb still makes a narrow line.
const Glass=(()=>{
 function lights({pixels,w,h}){
  const data=pixels.data,a=new Uint8Array(w*h),queue=new Int32Array(w*h);
  const out=[];
  for(let i=0;i<a.length;i++){
   const j=i*4,light=(data[j]*54+data[j+1]*183+data[j+2]*19)>>8;
   a[i]=Math.max(0,light-217)
  }
  for(let i=0;i<a.length;i++){
   if(!a[i])continue;
   let end=1,total=0,sx=0,sy=0,peak=0,x0=w,x1=0,y0=h,y1=0;
   queue[0]=i;
   // Use a high bit for queued pixels. No recursion, even on a fully clipped frame.
   a[i]|=128;
   for(let k=0;k<end;k++){
    const j=queue[k],v=a[j]&127,x=j%w,y=Math.floor(j/w);
    a[j]=0;peak=Math.max(peak,v);total+=v;sx+=x*v;sy+=y*v;
    x0=Math.min(x0,x);x1=Math.max(x1,x);y0=Math.min(y0,y);y1=Math.max(y1,y);
    for(const n of [x?j-1:j,x+1<w?j+1:j,j-w,j+w]){
     if(a[n]&&a[n]<128){queue[end++]=n;a[n]|=128}
    }
   }
   const width=x1-x0+1,height=y1-y0+1;
   if(peak<18||Math.max(width,height)>Math.max(3,w*.10)||end<Math.max(2,w*w/280000)||end*5<width*height)continue;
   const score=(peak-17)/21*total/(total+.00075*w*w);
   out.push({x:sx/total,y:sy/total,score})
  }
  return out.sort((a,b)=>b.score-a.score).slice(0,18)
 }
 function map(base,span){
  if(base.streaks?.span===span)return base.streaks.data;
  const {w,h}=base,data=base.streaks?.data??new Float32Array(w*h);
  if(base.streaks)data.fill(0);
  const len=w*span*.004,thickness=Math.max(.8,w*.0016);
  for(const light of base.lights??=lights(base)){
   const {x,y,score}=light;
   for(let j=Math.max(0,Math.floor(y-10*thickness));j<=Math.min(h-1,y+10*thickness);j++){
    const v=(j-y)/thickness,broad=1/(1+v*v*.09),line=1/(1+v*v*1.7);
    for(let i=Math.max(0,Math.floor(x-len));i<=Math.min(w-1,x+len);i++){
     const u=Math.abs(i-x)/len,t=Math.max(0,1-u);
     data[j*w+i]+=score*t*(line*.97+broad*.42/(1+u*u*90))
    }
   }
  }
  base.streaks={data,span};return data
 }
 return {lights,map}
})();
if(typeof module!=="undefined")module.exports=Glass;

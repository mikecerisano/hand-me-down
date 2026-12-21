// Magnification is view state. Keep the original canvas pixels for comparison,
// printing, the finder and exports. The two viewers have independent positions.
function inspectPrint(view,canvas){
  const toggle=button(view,"",()=>zoom(scale>1?1:2));
  toggle.className="inspectZoom";
  toggle.id=canvas.id+"Zoom";
  const points=new Map();
  let scale=1,x=0,y=0,box,gesture,tap,skipClick=false;
  const clamp=(n,limit)=>Math.max(-limit,Math.min(n,limit));
  function measure(){
    const bounds=view.getBoundingClientRect();
    const rect=canvas.getBoundingClientRect();
    return {left:bounds.left+bounds.width/2,top:bounds.top+bounds.height/2,
      width:bounds.width,height:bounds.height,w:rect.width/scale,h:rect.height/scale}
  }
  function paint(){
    // Never expose space past the image edge. A short axis stays centred.
    x=scale===1?0:clamp(x,Math.max(0,(box.w*scale-box.width)/2));
    y=scale===1?0:clamp(y,Math.max(0,(box.h*scale-box.height)/2));
    canvas.style.transform=scale>1?"translate3d("+x+"px,"+y+"px,0) scale("+scale+")":"";
    view.classList.toggle("magnified",scale>1);
    const label=scale>1?"Fit · "+Number(scale.toFixed(1))+"×":"+";
    if(toggle.textContent!==label){
      toggle.textContent=label;
      toggle.setAttribute("aria-label",scale>1?"Fit whole print":"Zoom in on print");
      toggle.title=scale>1?"Fit whole print":"Pinch or double-tap to zoom"
    }
  }
  function size(){
    const next=measure();
    if(!next.w||!next.h)return;
    if(box){
      x*=next.w/box.w;
      y*=next.h/box.h
    }
    box=next;paint()
  }
  function reset(){
    points.clear();gesture=tap=null;scale=1;x=y=0;
    box=null;paint()
  }
  // Translate so the point under the original midpoint follows the fingers.
  function move(from,to,factor){
    scale=Math.max(1,Math.min(8,from.scale*factor));
    x=to.x-(from.x-from.panX)*scale/from.scale;
    y=to.y-(from.y-from.panY)*scale/from.scale;
    paint()
  }
  function zoom(value,anchor={x:0,y:0}){
    if(value<=1)return reset();
    size();
    if(box)move({...anchor,scale,panX:x,panY:y},anchor,value/scale)
  }
  function point(e){return {x:e.clientX-box.left,y:e.clientY-box.top}}
  function center(){
    const [a,b]=points.values();
    return b?{x:(a.x+b.x)/2,y:(a.y+b.y)/2,span:Math.max(1,Math.hypot(a.x-b.x,a.y-b.y))}:{...a,span:1}
  }
  function begin(){gesture={...center(),panX:x,panY:y,scale}}
  view.addEventListener("pointerdown",e=>{
    if(e.target===toggle||e.button!==0||points.size>=2)return;
    if(!points.size){size();skipClick=false}
    if(!box)return;
    if(points.size){skipClick=true;tap=null}
    e.target.setPointerCapture(e.pointerId);
    points.set(e.pointerId,point(e));begin()
  });
  view.addEventListener("pointermove",e=>{
    if(!points.has(e.pointerId))return;
    points.set(e.pointerId,point(e));
    const p=center();
    if(!skipClick&&Math.hypot(p.x-gesture.x,p.y-gesture.y)<5)return;
    skipClick=true;tap=null;
    move(gesture,p,p.span/gesture.span)
  });
  function end(e){
    if(!points.delete(e.pointerId))return;
    if(e.type!=="pointerup"){tap=null;skipClick=true}
    if(points.size){begin();return}
    gesture=null;
    if(skipClick)return;
    const p=point(e);
    if(tap&&e.timeStamp-tap.time<320&&Math.hypot(p.x-tap.x,p.y-tap.y)<32){
      tap=null;skipClick=true;zoom(scale>1?1:2.5,p)
    }else tap={...p,time:e.timeStamp}
  }
  for(const type of ["pointerup","pointercancel","lostpointercapture"])view.addEventListener(type,end);
  // A drag can synthesize a click. Keep a deliberate single tap for the loupes.
  canvas.addEventListener("click",e=>{if(skipClick)e.stopImmediatePropagation()},true);
  toggle.addEventListener("keydown",e=>{
    if(e.metaKey||e.altKey||e.ctrlKey)return;
    const arrows={ArrowUp:[0,36],ArrowDown:[0,-36],ArrowLeft:[36,0],ArrowRight:[-36,0]};
    if(e.key==="+"||e.key==="=")zoom(scale*1.5);
    else if(scale===1)return;
    else if(e.key==="-")zoom(scale/1.5);
    else if(e.key==="0"||e.key==="Escape")reset();
    else if(arrows[e.key]){const [dx,dy]=arrows[e.key];x+=dx;y+=dy;paint()}
    else return;
    e.preventDefault();e.stopPropagation()
  });
  const observer=new ResizeObserver(()=>{if(!points.size&&scale>1)size()});
  observer.observe(view);
  observer.observe(canvas);
  window.addEventListener("blur",()=>{points.clear();gesture=tap=null});
  reset();
  return {reset}
}
const printZoom=inspectPrint($("print"),$("photo"));
const proofZoom=inspectPrint($("proofViewport"),$("large"));

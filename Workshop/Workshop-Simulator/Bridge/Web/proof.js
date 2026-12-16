// Synthetic input in sRGB. Never replaces or serialises the user's photo.
function makeChart(w,h){
  const c=document.createElement("canvas");
  c.width=w;c.height=h;
  const g=c.getContext("2d",{colorSpace:"srgb",willReadFrequently:true});
  function fill(col,x,y,width,height){
    g.fillStyle=col;g.fillRect(x,y,Math.ceil(width),Math.ceil(height))
  }
  fill("#121212",0,0,w,h);
  const bar=Math.floor(h*.16);
  for(let i=0;i<16;i++){
    const v=i*17;
    fill("rgb("+v+","+v+","+v+")",Math.floor(w*i/16),0,w/16,bar)
  }
  const ramp=g.createLinearGradient(0,bar,w,bar);
  ramp.addColorStop(0,"black");ramp.addColorStop(1,"white");
  fill(ramp,0,bar,w,bar);
  const swatches=["#674a3c","#c58a71","#eac3aa","#8c9d54","#304763","#199b9f","#493688","#bf184e","#e6472a","#f7bf16"];
  swatches.forEach((col,i)=>fill(col,i*w/10,bar*2,w/10,bar*1.5));
  for(const [i,r] of [.006,.014,.029,.056,.087].entries()){
    g.beginPath();g.arc(w*(i+.5)/5,h*.78,h*r,0,2*Math.PI);
    g.fillStyle="white";g.fill()
  }
  return {w,h,pixels:g.getImageData(0,0,w,h)}
}
let chartMode=false,chart;
function proofs(){
  const current=model.format.endsWith("-2")?2:3;
  if(chartMode&&!chart)chart=makeChart(1000,625);
  const base=chartMode?chart:source;
  develop($("oldPrint"),base,{...model,halation:Math.min(100,model.halation),format:"handmedown-workshop-2"},false);
  develop($("newPrint"),base,{...model,format:model.parts?model.format:"handmedown-workshop-3"},false);
  $("newPrint").previousElementSibling.textContent=model.parts?"Workshop "+model.format.slice(-1):"Workshop 3";
  $("pairNote").textContent=model.name+(model.streak?" · Anamorphic flare on the right.":model.halation>100?" · Extended halation on the right.":" · Recipe version "+model.format.slice(-1)+".");
  $("pairHelp").textContent=chartMode?
    "Look for separate grey steps, smooth transitions and light around the white dots. These are synthetic patches, not a calibrated colour target.":
    "Compare the brightest details and the darkest shadows. Both prints use the same crop and slider settings.";
  $("target").textContent=chartMode?"Show my photo":"Show test chart";
  $("convert").hidden=current!==2
}
$("proofs").onclick=()=>{
  if(blocked()||!source)return;
  chartMode=false;proofs();$("pair").showModal()
};
$("target").onclick=()=>{chartMode=!chartMode;proofs()};
$("done").onclick=()=>$("pair").close();
$("convert").onclick=()=>{
  $("pair").close();set({...model,format:"handmedown-workshop-3"});
  say("Switched to Workshop 3. Save a new file to keep both versions.")
};

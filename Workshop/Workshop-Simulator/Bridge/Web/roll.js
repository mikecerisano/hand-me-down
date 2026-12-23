// Local proofs. Every result is tied to a specific photo and immutable recipe.
const Roll=(()=>{
  const native=window.webkit?.messageHandlers?.workshop;
  const dialog=$("roll"), canvas=$("large"), ctx=canvas.getContext("2d",{colorSpace:"srgb"});
  const samples=[
    {name:"Pier",url:sample,tip:"Generated test scene. Check the bulbs and skin tones."},
    {name:"Studio",url:"assets/dogs.jpg",tip:"Check the face and the darker fur."},
    {name:"Inside",url:"assets/pub.jpg",tip:"Check the window light and the dark wood."},
    {name:"Night",url:"assets/neon.jpg",tip:"Check the edges of the signs against the sky."}
  ];
  const modes=[...$("engines").querySelectorAll("button")];
  const b64=data=>{
    let parts=[];
    for(let i=0;i<data.length;i+=16384)parts.push(String.fromCharCode(...data.subarray(i,i+16384)));
    return btoa(parts.join(""))
  };
  function unpack(str,size){
    const decoded=atob(str);
    if(decoded.length!==size)throw Error("Unexpected frame size");
    const pixels=new Uint8ClampedArray(size);
    for(let i=0;i<size;i++)pixels[i]=decoded.charCodeAt(i);
    return pixels
  }
  let active=null;
  function current(run){return active===run&&dialog.open}
  // The app develops the final print. Until it arrives, show the editor's own.
  const finished=entry=>entry.print??entry.web;
  function present(run){
    if(!current(run))return;
    const entry=run.entries[run.index];
    run.entries.forEach((e,i)=>pressed(e.button,i===run.index));
    $("rollLabel").textContent=entry.name;
    $("rollHint").textContent=entry.tip;
    $("rollStatus").textContent=entry.status;
    $("rollStatus").classList.toggle("warn",!!entry.warn);
    modes.forEach((mode,i)=>{
      pressed(mode,run.mode===i);
      mode.disabled=!entry.web
    });
    $("saveProof").disabled=run.saving||!entry.web||run.mode===0;
    $("saveProof").textContent=run.saving?"Saving…":"Save print";
    $("paperProof").hidden=!entry.web;
    $("emptyProof").hidden=!!entry.web;
    $("emptyProof").textContent=entry.error?"Couldn’t load this photo.":"Developing…";
    if(!entry.web)return;
    const {base}=entry;
    const pixels=run.mode===0?base.pixels.data:finished(entry);
    if(canvas.width!==base.w||canvas.height!==base.h){canvas.width=base.w;canvas.height=base.h}
    ctx.putImageData(new ImageData(pixels,base.w,base.h),0,0)
  }
  function select(run,index){
    const next=(index+run.entries.length)%run.entries.length;
    if(next!==run.index)proofZoom.reset();
    run.index=next;
    $("saveNote").textContent="";
    present(run)
  }
  async function load(run,entry){
    try{
      if(!entry.base){
        const img=new Image();
        img.src=await bundledImage(entry.url);
        await img.decode();
        if(!current(run))return;
        entry.base=developSource(img,run.recipe.frame)
      }
      const {base}=entry;
      entry.web=PrintEngine.render(base,run.recipe,new Uint8ClampedArray(base.w*base.h*4));
      // Keep the cropped bytes for comparison but release the per-scene blur maps.
      if(base!==source){delete base.maps;delete base.streaks}
      const thumb=entry.button.querySelector("canvas");
      thumb.width=176;thumb.height=Math.round(176*base.h/base.w);
      const temp=document.createElement("canvas");temp.width=base.w;temp.height=base.h;
      temp.getContext("2d").putImageData(new ImageData(entry.web,base.w,base.h),0,0);
      thumb.getContext("2d").drawImage(temp,0,0,thumb.width,thumb.height);
      temp.width=temp.height=1;
      entry.status=native?"Developing…":"";
    }catch{
      entry.error=true;entry.base=null;entry.warn=true;
      entry.status="Try another scene or reopen the roll."
    }
    if(run.entries[run.index]===entry)present(run)
  }
  async function render(run){
    for(const entry of run.entries){
      if(!current(run))return;
      await load(run,entry);
      if(current(run))await new Promise(resolve=>setTimeout(resolve,16));

    }
    if(!native)return;
    for(const entry of run.entries){
      if(!current(run))return;
      if(!entry.base)continue;
      try{
        const data=entry.base.pixels.data;
        const reply=await native.postMessage({action:"render",recipe:run.json,bytes:b64(data)});
        if(!current(run))return;
        entry.print=unpack(reply,data.length);
        entry.status=""
      }catch{
        entry.status="This is a quick preview. The real print may look a touch different."
      }
      if(run.entries[run.index]===entry)present(run)
    }
  }
  function open(){
    if(blocked()||!source)return;
    if(model.format.endsWith("-2")){$("proofs").click();return}
    let recipe;
    try{recipe=Recipe.check(model)}catch{say("Check the camera name before making prints.");return}
    finishDrag();
    // Refresh the crop even if this click beats the slider's animation frame.
    if(source.frame!==recipe.frame)refresh();
    const entries=samples.map(e=>({...e}));
    if($("cat").hidden)entries[0].base=source;
    else entries.unshift({name:"Your photo",base:source,tip:"Only your settings are included in a saved recipe."});
    const run={recipe,json:JSON.stringify(recipe),entries,index:0,mode:1,saving:false};
    active=run;
    $("rollHeading").textContent=recipe.name;
    $("rollSignature").textContent=recipe.name;
    $("saveNote").textContent="";
    $("strip").replaceChildren();
    for(const [i,entry] of entries.entries()){
      entry.status="";
      entry.button=button($("strip"),entry.name,()=>select(run,i));
      const thumb=document.createElement("canvas");
      thumb.setAttribute("aria-hidden","true");
      entry.button.prepend(thumb)
    }
    dialog.showModal();present(run);render(run)
  }
  const slug=s=>s.toLowerCase().replace(/[^a-z0-9]+/g,"-").replace(/^-|-$/g,"")||"camera";
  $("saveProof").onclick=async()=>{
    const run=active;
    if(!run||run.saving||run.mode===0)return;
    const e=run.entries[run.index];
    if(!e.web)return;
    const pixels=finished(e);
    const title=slug(run.recipe.name)+"-"+slug(e.name);
    run.saving=true;present(run);
    try{
      if(native){
        const result=await native.postMessage({action:"print",recipe:run.json,bytes:b64(pixels),scene:slug(e.name)});
        if(current(run))$("saveNote").textContent=result==="saved"?e.name+" saved.":""
      }else{
        const a=document.createElement("a");
        a.download=title+".png";a.href=canvas.toDataURL("image/png");a.click()
      }
    }catch{if(current(run))$("saveNote").textContent="Couldn’t save that print. Try again."}
    finally{run.saving=false;present(run)}
  };
  modes.forEach((b,i)=>b.onclick=()=>{
    if(!active)return;
    active.mode=i;present(active)
  });
  $("rollOpen").onclick=open;
  $("rollDone").onclick=()=>dialog.close();
  dialog.addEventListener("keydown",e=>{
    if(!active||e.metaKey||e.altKey||e.ctrlKey)return;
    if(e.key==="ArrowLeft"||e.key==="ArrowRight"){
      e.preventDefault();select(active,active.index+(e.key==="ArrowLeft"?-1:1));
      if($("strip").contains(document.activeElement))active.entries[active.index].button.focus()
    }
  });
  dialog.onclose=()=>{
    if(dialog.open)return;
    proofZoom.reset();
    active=null;
    releaseCanvases($("strip"));$("strip").replaceChildren();canvas.width=1;canvas.height=1
  };
  if(native){
    $("save").textContent="Save recipe";
    $("save").onclick=async()=>{
      if(blocked())return;
      let text;
      try{text=json()}catch{say("Check the camera name before saving.");return}
      // Always preserve version 2 as version 2, even in the Mac app.
      try{
        $("save").disabled=true;
        const result=await native.postMessage({action:"recipe",recipe:text});
        say(result==="saved"?"Recipe saved. Open it again anytime.":"")
      }catch{say("Couldn’t save that recipe. Try another filename.")}
      finally{$("save").disabled=false}
    }
  }
  return {open}
})();

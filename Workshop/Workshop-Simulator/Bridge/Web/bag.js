(()=>{
  const native=window.webkit?.messageHandlers?.workshop;
  const dialog=$("bag"), shelf=$("shelf"), notice=$("bagStatus");
  let saved=[], community=[], browsing=false, busy=false, skipped=0,page=0;
  let order="new", picker;
  const canonical=p=>JSON.stringify(Recipe.check(p));
  const contains=p=>saved.some(row=>canonical(row.recipe)===canonical(p));
  const message=s=>{if(dialog.open)notice.textContent=s;else say(s)};
  async function change(action,p){
    if(busy)return;
    busy=true;
    try{
      if(native){
        if(action==="add"&&!dialog.open)await keepDesign();
        const recipe=p?canonical(p):"";
        const payload={action,recipe,tile:action==="add"?tileFor(p):""};
        if(action==="add"&&!contains(p)){
          const entry=community.find(r=>canonical(r.recipe)===recipe);
          if(entry)payload.communityID=entry.id;
          else if(window.gallerySource&&canonical(window.gallerySource.recipe)===recipe)payload.communityID=window.gallerySource.id
        }
        const text=await native.postMessage(payload);
        const result=JSON.parse(text);
        saved=result.rows.map(row=>({id:row.id,recipe:Recipe.check(row.recipe)}));
        skipped=result.skipped
      }else{
        if(action==="add"&&!contains(p))saved.unshift({recipe:Recipe.check(p)});
        if(action==="remove")saved=saved.filter(row=>canonical(row.recipe)!==canonical(p))
      }
      $("bagOpen").textContent=saved.length?"Saved ("+saved.length+")":"Saved";
      if(dialog.open)draw();
      if(action==="add"){
        // The person may be editing another camera by the time the write returns.
        message(p.name+" is in your bag.")
      }
      if(action==="remove")message("Removed from your bag.")
    }catch{message("Couldn’t update the bag. You can still save your recipe as a file.")}
    finally{busy=false}
  }
  function decide(title,text,label,next){
    $("decisionTitle").textContent=title;
    $("decisionCopy").textContent=text;
    $("okChoice").textContent=label;
    $("okChoice").onclick=()=>{$("decision").close();next()};
    $("decision").showModal();$("cancelChoice").focus()
  }
  $("cancelChoice").onclick=()=>$("decision").close();
  // A receipt is a private capability. Never include it in a shared link or recipe.
  const receiptKey="hmd.workshop.receipts.v1";
  const records=async()=>JSON.parse(native?await native.postMessage({action:"receipts"}):localStorage.getItem(receiptKey)||"[]");
  async function receiptFor(recipe){
    const hex=v=>Array.from(v,b=>b.toString(16).padStart(2,"0")).join("");
    if(native)return await native.postMessage({action:"remember",recipe});
    const digest=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(recipe));
    const hash=hex(new Uint8Array(digest));
    const list=await records();
    const previous=list.find(r=>r.hash===hash);
    if(previous)return previous.token;
    const entry={hash,token:hex(crypto.getRandomValues(new Uint8Array(32))),name:JSON.parse(recipe).name};
    localStorage.setItem(receiptKey,JSON.stringify([entry,...list].slice(0,100)));
    return entry.token
  }
  async function service(action,fields={}){
    let result;
    if(native)result=JSON.parse(await native.postMessage({action,...fields}));
    else{
      const options=action==="community"?{}:{
        method:"POST",headers:{"Content-Type":"application/json"},
        body:JSON.stringify(action==="submit"?{action,recipe:JSON.parse(fields.recipe),consent:true,token:fields.token}:{action,...fields})
      };
      const response=await fetch("/api/community/",{...options,credentials:"omit",signal:AbortSignal.timeout(15000)});
      result=await response.json()
    }
    if(result.error)throw Object.assign(Error(result.error),{notice:result.error});
    return result
  }
  const labels={pending:"Submitted for review",approved:"In the gallery",returned:"Changes requested",removed:"Removed from the gallery"};
  function decision(r){return (labels[r.state]||"Check again later")+(r.reason?" · "+r.reason:"")}
  let submitting=false;
  function requestReview(p){
    if(submitting)return;
    let recipe;
    try{
      p=Recipe.withLayout(Recipe.check(p));
      recipe=canonical(p)
    }catch(e){message(e.message);return}
    if(!p.parts){message("Edit the parts before submitting.");return}
    if(p.parts.filter(v=>["Flash","Flashbulb"].includes(v.kind)).length>1){
      message("Remove the extra flash before submitting.");return
    }
    const credit=p.by?" and credit “"+p.by+"”":"";
    decide("Submit "+p.name+" for review?",
      "Send this camera’s name, body, settings"+credit+" for private review. Photos and location stay here. By submitting, you confirm it’s your work and allow others to use and adapt it if approved. Check Saved → Reviews on this device for feedback.",
      "Submit camera",async()=>{
        if(submitting)return;
        submitting=true;
        try{
          if(native&&!dialog.open&&!await keepDesign()){message("Save your design before submitting.");return}
          message("Sending camera…");
          const token=await receiptFor(recipe);
          const result=await service("submit",{recipe,token});
          message(p.name+" · "+decision(result))
        }catch(e){message(e.notice||"Couldn’t confirm submission. Check Saved → Reviews or retry on this device.")}
        finally{submitting=false}
      })
  }
  window.requestReview=requestReview;
  let tab=0;
  async function reviews(){
    const current=++tab;
    browsing=false;notice.textContent="";
    if(picker)picker.hidden=true;
    pressed($("reviews"),true);pressed($("mine"),false);pressed($("catalog"),false);
    releaseCanvases(shelf);shelf.replaceChildren();
    $("bagHelp").textContent="Private receipts on this device. To make changes, edit your saved camera and submit it again.";
    try{
      const list=await records();
      if(current!==tab)return;
      if(!list.length)item("p",shelf,"No submissions on this device yet.");
      for(const row of list){
        const card=item("article",shelf);
        item("h3",card,row.name);
        const note=item("p",card,"");
        const check=button(card,"Check status",async()=>{
          check.disabled=true;note.textContent="Checking…";
          try{
            const result=await service("status",{token:row.token});
            note.textContent=decision(result);
            if(result.state==="approved"&&/^c-[a-f0-9]{20}$/.test(result.id)){
              const url="https://handmedown.camera/cameras/"+result.id+"/";
              if(native)item("span",note,url,"publishedURL");
              else{
                const link=item("a",note,"View gallery page","publishedURL");
                link.href=url;link.target="_blank";link.rel="noopener"
              }
            }
          }
          catch(e){note.textContent=e.notice||"Couldn’t check. Try again."}
          finally{check.disabled=false}
        })
      }
    }catch{message("Couldn’t read your receipts.")}
  }
  async function browse(){
    const current=++tab;
    page=0;browsing=true;draw();message("Checking for community cameras…");
    try{
      const {items}=await service("community");
      if(tab!==current||!dialog.open)return;
      community=items.map(CameraGallery.row);
      draw();
    }catch{if(tab===current)message("Community unavailable. Starter cameras still work.")}
  }
  function use(p){
    if(blocked())return false;
    dialog.close();panel="Body";proof=false;set(Recipe.check(p));
    if(!matchMedia("(max-width:820px)").matches)say("Loaded "+p.name+". Undo restores your previous camera.");
    return true
  }
  function draw(){
    notice.textContent="";
    pressed($("reviews"),false);pressed($("mine"),!browsing);pressed($("catalog"),browsing);
    $("bagHelp").textContent=(browsing?"Community cameras first, then starters. Popularity combines bag adds and downloads.":native?
      "Private on this device. Changes create a new copy when you add them to your bag.":
      "This bag lasts until you reload the page. Save a recipe file to keep it.")+
      (skipped?" "+skipped+" unreadable file(s) left untouched.":"");
    releaseCanvases(shelf);shelf.replaceChildren();
    if(!picker&&browsing&&community.length>1){
      picker=CameraGallery.picker($("bagHelp").parentNode,key=>{order=key;page=0;draw()});
      $("bagHelp").after(picker)
    }
    if(picker)picker.hidden=!browsing||community.length<2;
    const entries=browsing?[...CameraGallery.sorted(community,order),...approvedSamples]:saved;
    if(!entries.length){
      const empty=item("div",shelf,undefined,"empty");
      item("h3",empty,"Your first camera starts here.");
      item("p",empty,"Add the camera on your workbench or try one from the Workshop.");
      button(empty,"Browse the Workshop",browse);
      return
    }
    const count=9;
    page=Math.min(page,Math.floor((entries.length-1)/count));
    if(entries.length>count){
      const bar=item("div",shelf,undefined,"pages");
      function turn(delta){page+=delta;draw();dialog.scrollTop=0;shelf.querySelector(".pages").focus()}
      bar.tabIndex=-1;
      button(bar,"Previous",()=>turn(-1)).disabled=!page;
      item("span",bar,(page+1)+" / "+Math.ceil(entries.length/count));
      button(bar,"Next",()=>turn(1)).disabled=(page+1)*count>=entries.length
    }
    for(const row of entries.slice(page*count,(page+1)*count)){
      const {recipe:p,id}=row;
      const card=item("article",shelf);
      const cover=button(card,"",()=>use(p));cover.className="cover";cover.setAttribute("aria-label","Use "+p.name);
      const c=item("canvas",cover);c.width=480;c.height=316;
      item("h3",card,p.name);if(p.by)item("p",card,"By "+p.by);
      item("p",card,[p.body,p.frame,p.palette,...(id&&!browsing&&entries.some(e=>e.recipe!==p&&e.recipe.name===p.name)?[id.slice(0,6)]:[])].join(" · "));
      if(browsing&&id.startsWith("c-"))item("p",card,CameraGallery.caption(row));
      const actions=item("div",card);
      button(actions,native?"Try":"Use",()=>{if(use(p)&&native)shootCamera()});
      if(browsing){
        const b=button(actions,contains(p)?"In your bag":"Add to bag",()=>change("add",p));
        b.disabled=contains(p);
        if(id.startsWith("c-"))button(actions,"Report",()=>decide("Report this camera?","Flag it for another review.","Report",async()=>{
          try{await service("report",{id});message("Flagged for review.")}
          catch{message("Couldn’t send the report. Please retry.")}
        }))
      }else{
        button(actions,"Submit for review",()=>requestReview(p));
        button(actions,"Remove",()=>decide("Remove "+p.name+"?","This removes only this copy from your bag. Saved recipes and prints stay on disk.","Remove",()=>change("remove",p)))
      }
      thumbnails.add(c,p,240)
    }
  }
  $("bagOpen").onclick=()=>{
    if(blocked()||!image)return;
    tab++;page=0;browsing=false;draw();dialog.showModal()
  };
  dialog.onclose=()=>{tab++;if(!dialog.open){releaseCanvases(shelf);shelf.replaceChildren()}};
  $("bagDone").onclick=()=>dialog.close();
  $("reviews").onclick=reviews;
  $("mine").onclick=()=>{tab++;page=0;browsing=false;draw()};
  $("catalog").onclick=browse;
  $("addBag").onclick=()=>{
    if(blocked())return;
    if(model.format.endsWith("-2")){$("proofs").click();return}
    try{const p=Recipe.check(model);return change("add",p)}catch(e){say(e.message)}
  };
  $("bagOpen").disabled=true;
  change("list").finally(()=>{$("bagOpen").disabled=false})
})();

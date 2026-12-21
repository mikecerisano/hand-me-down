(()=>{
  const native=window.webkit?.messageHandlers?.workshop;
  const dialog=$("bag"), shelf=$("shelf"), notice=$("bagStatus");
  let saved=[], community=[], browsing=false, busy=false, skipped=0,page=0;
  let picker, reviewing=false, checking=false, offline=false;
  const canonical=p=>JSON.stringify(Recipe.check(p));
  const contains=p=>saved.some(row=>canonical(row.recipe)===canonical(p));
  const message=s=>{if(dialog.open)notice.textContent=s;else say(s)};
  async function change(action,p){
    if(busy){message("Still updating the bag. Please try again in a moment.");return}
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
      // A changing count must not push Submit off the phone toolbar.
      if(!native)$("bagOpen").textContent=saved.length?"Saved ("+saved.length+")":"Saved";
      if(dialog.open&&!reviewing)draw();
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
    $("okChoice").disabled=false;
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
    const list=JSON.parse(localStorage.getItem(receiptKey)||"[]");
    const previous=list.find(r=>r.hash===hash);
    if(previous)return previous.token;
    if(list.length>=200)return "full";
    const entry={hash,recipe,uncertain:"yes",token:hex(crypto.getRandomValues(new Uint8Array(32))),name:JSON.parse(recipe).name};
    localStorage.setItem(receiptKey,JSON.stringify([entry,...list]));
    return entry.token
  }
  async function updateReceipt(action,token,fields={}){
    if(native)return native.postMessage({action,token,...fields});
    const list=JSON.parse(localStorage.getItem(receiptKey)||"[]");
    const row=list.find(r=>r.token===token);
    if(!row)return;
    if(action==="confirmReceipt"){
      delete row.uncertain;
      if(fields.recipe)row.recipe=fields.recipe
    }else if(row.uncertain||fields.explicit)list.splice(list.indexOf(row),1);
    localStorage.setItem(receiptKey,JSON.stringify(list))
  }
  async function service(action,fields={}){
    let result;
    if(native)result=JSON.parse(await native.postMessage({action,...fields}));
    else{
      const options=action==="community"?{cache:"no-store"}:{
        method:"POST",headers:{"Content-Type":"application/json"},
        body:JSON.stringify(action==="submit"?{action,recipe:JSON.parse(fields.recipe),consent:true,token:fields.token}:{action,...fields})
      };
      const response=await fetch(action==="community"?"/api/community/?format=7":"/api/community/",{...options,credentials:"omit",signal:AbortSignal.timeout(15000)});
      result=await response.json();
      if(!response.ok&&!result?.error)throw Error("Gallery request failed")
    }
    if(result.error)throw Object.assign(Error(result.error),{notice:result.error,rejected:result.rejected,missing:result.missing});
    return result
  }
  const reviewsPath=native?"My Cameras → Reviews":"Saved → Reviews";
  const labels={pending:"Submitted for review",approved:"In the gallery",returned:"Changes requested",removed:"Removed from the gallery"};
  function decision(r){return (labels[r.state]||"Check again later")+(r.reason?" · "+r.reason:"")+(r.state==="returned"?" · Edit a copy before submitting again.":"")}
  let exampleKeys;
  function isExample(p){
    exampleKeys??=new Set(approvedSamples.map(row=>Recipe.galleryKey(row.recipe)));
    return exampleKeys.has(Recipe.galleryKey(p))
  }
  function published(p){
    const recipe=Recipe.galleryKey(p);
    return [...community,window.gallerySource].some(row=>
      row&&Recipe.galleryKey(row.recipe)===recipe)
  }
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
    const example=isExample(p);
    if(example||published(p)){
      decide(example?"Workshop example":"Already in the gallery","Make a change to this camera before submitting your own variation.","Submit camera",()=>{});
      $("okChoice").disabled=true;
      return
    }
    const credit=p.by?" and credit “"+p.by+"”":"";
    decide("Submit "+p.name+" for review?",
      "Only your camera recipe goes to review. It includes the name, body and settings"+credit+". Photos and location stay here. If approved, your design and credit appear in the community gallery. By submitting, you confirm it’s your work and let others use and adapt it once published. Check "+reviewsPath+" for feedback.",
      "Submit camera",async()=>{
        if(submitting)return;
        submitting=true;
        try{
          if(native&&!dialog.open&&!await keepDesign()){message("Save your design before submitting.");return}
          message("Sending camera…");
          const token=await receiptFor(recipe);
          if(token==="full"){message(reviewsPath+" is full. Save a copy and remove an old receipt first.");return}
          let result;
          try{result=await service("submit",{recipe,token})}
          catch(e){
            // A timeout can follow a committed write. Keep that token for retries.
            if(e.rejected)await updateReceipt("forget",token);
            throw e
          }
          await updateReceipt("confirmReceipt",token,{recipe});
          message(p.name+" · "+decision(result)+(result.state==="pending"?" · Check "+reviewsPath+" for updates.":""))
        }catch(e){
          message(e.name==="QuotaExceededError"?"Browser storage is full. Back up your designs and free space in "+reviewsPath+".":e.notice||"Couldn’t confirm submission. Check "+reviewsPath+" or retry on this device.")
        }
        finally{submitting=false}
      })
  }
  window.requestReview=requestReview;
  let tab=0;
  async function reviews(){
    const current=++tab;
    $("bagTitle").textContent="Submission reviews";
    reviewing=true;browsing=false;notice.textContent="";
    if(picker)picker.bar.hidden=true;
    pressed($("reviews"),true);pressed($("mine"),false);pressed($("catalog"),false);
    releaseCanvases(shelf);shelf.replaceChildren();
    $("bagHelp").textContent="Private on this device. Edit a copy to make changes and submit it again.";
    try{
      const list=await records();
      if(current!==tab)return;
      if(!list.length)item("p",shelf,"No submissions on this device yet.");
      for(const row of list){
        const card=item("article",shelf);
        item("h3",card,row.name);
        const note=item("p",card,row.uncertain?"Submission unconfirmed. Check status before retrying.":"");
        let copy;
        function offerCopy(recipe){
          if(!recipe||copy)return;
          try{
            const design=Recipe.check(JSON.parse(recipe));
            copy=button(card,"Edit a copy",()=>use(design,false))
          }catch{}
        }
        const check=button(card,"Check status",async()=>{
          check.disabled=true;note.textContent="Checking…";
          try{
            const result=await service("status",{token:row.token});
            note.textContent=decision(result);
            const recipe=result.recipe?canonical(result.recipe):row.recipe;
            offerCopy(recipe);
            await updateReceipt("confirmReceipt",row.token,recipe?{recipe}:{});
            if(result.state==="approved"&&/^c-[a-f0-9]{20}$/.test(result.id)){
              const url="https://handmedown.camera/cameras/"+result.id+"/";
              if(native)item("span",note,url,"publishedURL");
              else{
                const link=item("a",note,"View gallery page","publishedURL");
                link.href=url;link.target="_blank";link.rel="noopener"
              }
            }
          }
          catch(e){
            note.textContent=e.notice||"Couldn’t check. Try again.";
          }
          finally{check.disabled=false}
        });
        offerCopy(row.recipe);
        button(card,"Remove receipt",()=>decide(
          "Remove this receipt?","You’ll lose access to feedback and the local review copy. Save your camera first. This won’t withdraw the submission.","Remove",async()=>{
            try{await updateReceipt("forget",row.token,{explicit:"yes"});if(current===tab)reviews()}
            catch{message("Couldn’t remove this receipt.")}
          }))
      }
    }catch{message("Couldn’t read your receipts.")}
  }
  let loading, galleryEmpty=false;
  function galleryHelp(){
    const hint=dialog.returnValue==="bag"?
      "Tap a camera to edit a copy, try it live or add it to your bag.":
      "Choose “Use look” to keep your body and framing.";
    return galleryEmpty?"No community cameras yet. Be the first to share yours!":hint
  }
  async function browse(){
    const current=++tab;
    page=0;browsing=true;galleryEmpty=false;checking=true;offline=false;draw();
    try{
      loading??=service("community").finally(()=>{loading=null});
      const {items}=await loading;
      if(tab!==current||!dialog.open)return;
      const fresh=CameraGallery.readable(items);
      // An offline, filtered or newer-format catalogue isn't an empty gallery.
      galleryEmpty=items.length===0;
      // A published recipe is immutable. Keep focused buttons and in-flight
      // taps attached when a background refresh returns the same cards.
      if(fresh.length&&fresh.length===community.length&&fresh.every(({id,adds,downloads},i)=>
        id===community[i].id&&adds===community[i].adds&&downloads===community[i].downloads)){
        checking=false;
        if(notice.textContent==="Checking for community cameras…")notice.textContent="";
        return
      }
      community=fresh
    }catch{
      if(tab!==current||!dialog.open)return;
      // A failed refresh doesn't invalidate the last successful gallery in this session.
      offline=true
    }
    checking=false;draw()
  }
  function applyLook(p){
    if(blocked())return;
    try{
      // Borrow only the treatment. Never replace the creator, hardware or crop.
      const next={...Recipe.withLayout(Recipe.withoutDarkroom(model)),palette:p.palette};
      for(const key of Object.keys(Recipe.knobs))next[key]=p[key];
      if(p.streak>0)Object.assign(next,{
        format:"handmedown-workshop-5",flare:p.flare??"Blue",streak:p.streak??0,span:p.span??55
      });
      else if(next.flare)next.streak=0;
      const base=Recipe.withGrain(next,p.grainStyle,p.grainSize,p.roughness);
      const recipe=Recipe.check(p.format===Recipe.darkFormat?Recipe.withDarkroom(base,p):base);
      dialog.close("edit");panel="Film";proof=true;set(recipe);
      say("Applied the look from "+p.name+".")
    }catch(e){message(e.message)}
  }
  async function use(p,preview=true){
    if(blocked())return false;
    dialog.close("edit");panel="Body";proof=false;
    if(native){if(!await switchDesign(p,preview))return false}
    else set(Recipe.check(p));
    if(!matchMedia("(max-width:820px)").matches)say("Loaded "+p.name+". Undo restores your previous camera.");
    return true
  }
  function updateHelp(){
    $("bagHelp").textContent=(browsing?galleryHelp():native?
      "Private on this device. Changes create a new copy when you add them to your bag.":
      "This bag lasts until you reload the page. Save a recipe file to keep it.")+
      (skipped?" "+skipped+" unreadable file(s) left untouched.":"");
  }
  // Scrolling WebKit dialogs can leave a clipped live canvas on screen.
  // Keep the painted fallback until the complete still has decoded.
  function freezeCover(canvas){
    canvas.toBlob(blob=>{
      if(!blob||!canvas.isConnected)return;
      const url=URL.createObjectURL(blob),still=new Image();
      still.alt="";
      still.onload=()=>{
        URL.revokeObjectURL(url);
        if(!canvas.isConnected)return;
        still.dataset.ready="true";
        canvas.replaceWith(still);canvas.width=canvas.height=1
      };
      still.onerror=()=>URL.revokeObjectURL(url);
      still.src=url
    })
  }
  function draw(){
    reviewing=false;notice.textContent="";
    $("bagTitle").textContent=browsing?"Community cameras":"My Cameras";
    pressed($("reviews"),false);pressed($("mine"),!browsing);pressed($("catalog"),browsing);
    updateHelp();
    releaseCanvases(shelf);shelf.replaceChildren();
    if(!picker&&browsing){
      picker=CameraGallery.picker($("bagHelp").parentNode,reason=>{
        if(reason!=="preview")page=0;
        draw()
      });
      $("bagHelp").after(picker.bar)
    }
    if(picker)picker.bar.hidden=!browsing||!community.length;
    let entries=saved;
    if(browsing){
      picker.options("community");
      entries=picker.filter(CameraGallery.sorted(community,picker.order));
      if(checking)notice.textContent="Checking for community cameras…";
      if(offline)message(community.length?
        "Offline. Showing the last cameras loaded. Tap Gallery to retry.":
        "Gallery offline. Check your connection and try again.");
      if(!community.length){
        if(checking||galleryEmpty)return;
        if(!offline)notice.textContent="These cameras need a newer version of HandMeDown.";
        button(shelf,"Try again",browse);
        return
      }
      if(!entries.length){
        const empty=item("div",shelf,undefined,"empty");
        item("h3",empty,"No matching cameras");
        button(empty,"Clear search",picker.clear);
        return
      }
    }
    if(!entries.length){
      const empty=item("div",shelf,undefined,"empty");
      item("h3",empty,"Your first camera starts here.");
      item("p",empty,"Add the camera on your workbench or try one from the Workshop.");
      button(empty,"Browse community cameras",browse);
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
      if(browsing&&picker.prints){
        c.dataset.print="yes";cover.classList.add("printCover")
      }
      item("h3",card,p.name);if(p.by)item("p",card,"By "+p.by);
      item("p",card,[p.body,p.frame,p.palette,...(p.grainStyle&&p.grain?[p.grainStyle+" grain"]:[]),...(id&&!browsing&&entries.some(e=>e.recipe!==p&&e.recipe.name===p.name)?[id.slice(0,6)]:[])].join(" · "));
      if(browsing)item("p",card,CameraGallery.caption(row));
      const actions=item("div",card);
      button(actions,native?"Try":"Use camera",async()=>{if(await use(p)&&native)shootCamera()});
      if(browsing){
        const b=button(actions,contains(p)?"In your bag":"Add to bag",()=>change("add",p));
        b.disabled=contains(p);
        if(!model.format.endsWith("-2"))button(actions,"Use look",()=>applyLook(p));
        button(actions,"Report",()=>decide("Report this camera?","Flag it for another review.","Report",async()=>{
          try{await service("report",{id});message("Flagged for review.")}
          catch{message("Couldn’t send the report. Please retry.")}
        }))
      }else{
        if(isExample(p))item("p",card,"Edit this example before submitting.");
        else if(published(p))item("p",card,"Already in the gallery. Edit to make a variation.");
        else button(actions,"Submit for review",()=>requestReview(p));
        button(actions,"Remove",()=>decide("Remove "+p.name+"?","This removes only this copy from your bag. Saved recipes and prints stay on disk.","Remove",()=>change("remove",p)))
      }
      c.freezeCover=freezeCover;
      thumbnails.add(c,p,c.dataset.print?440:240)
    }
  }
  $("bagOpen").onclick=()=>{
    if(blocked()||!image)return;
    tab++;page=0;browsing=false;draw();dialog.showModal()
  };
  window.openGallery=async(fromBag=false)=>{
    // A cold launch from the native bag can beat the initial list response.
    // Wait for saved IDs before showing whether a camera is already in the bag.
    if(fromBag)await initialList;
    if($("bagOpen").disabled||blocked()||!image)return;
    dialog.returnValue=native&&fromBag?"bag":"";
    browse();dialog.showModal();dialog.scrollTop=0
  };
  dialog.onclose=()=>{
    if(dialog.open)return;
    tab++;releaseCanvases(shelf);shelf.replaceChildren();
    // Only a plain dismissal goes back to the native bag. Choosing a
    // camera or borrowing a look continues in the Workshop.
    if(dialog.returnValue==="bag")exitWorkshop("leave")
  };
  $("bagDone").onclick=()=>dialog.close();
  $("reviews").onclick=reviews;
  $("mine").onclick=()=>{tab++;page=0;browsing=false;draw()};
  $("catalog").onclick=browse;
  $("addBag").onclick=()=>{
    if(blocked())return;
    if(model.format.endsWith("-2")){$("proofs").click();return}
    try{const p=Recipe.check(model);return change("add",p)}catch(e){say(e.message)}
  };
  $("addBag").disabled=$("bagOpen").disabled=true;
  const initialList=change("list").finally(()=>{$("addBag").disabled=$("bagOpen").disabled=false})
})();

(()=>{
  const native=window.webkit?.messageHandlers?.workshop;
  const dialog=$("bag"), shelf=$("shelf"), notice=$("bagStatus");
  // The app's bag has been read. Until then nobody knows what a camera might replace.
  let listed=!native;
  let saved=[], community=[], browsing=false, busy=false, skipped=0,page=0;
  let picker, reviewing=false, checking=false, offline=false;
  // Cameras this person reported. The list stays on this device and never leaves it.
  const hiddenKey="hmd.workshop.hidden.v1";
  let hidden=new Set(), hiddenList, hidingTurn=0;
  async function hiding(action,id){
    const turn=++hidingTurn;
    if(native){
      const list=JSON.parse(await native.postMessage({action,...(id&&{id})}));
      // An answer that comes late must not hide again what was just brought back.
      if(turn===hidingTurn)hidden=new Set(list)
    }else{
      if(action==="hide")hidden.add(id);
      if(action==="unhide")hidden.clear();
      try{
        if(action!=="hidden")localStorage.setItem(hiddenKey,JSON.stringify([...hidden]));
        else{
          const list=JSON.parse(localStorage.getItem(hiddenKey)||"[]");
          if(Array.isArray(list))hidden=new Set(list)
        }
      }catch(e){if(action!=="hidden")throw e} // Without storage it lasts for this visit.
    }
  }
  async function report(id){
    // Take it away first. A busy or missing connection must not keep it on screen.
    hidden.add(id);
    const stored=hiding("hide",id).then(()=>true,()=>false);
    draw();$("catalog").focus();
    message("Sending your report…");
    let sent=true;
    try{await service("report",{id})}catch{sent=false}
    const lasts=await stored;
    // They may have brought it back already.
    const place=!hidden.has(id)?"":lasts?" It’s hidden on this device.":" It’s hidden for now, but may be back next time.";
    message(sent?"Thanks. We’ll check it again."+place:
      hidden.has(id)?"It’s hidden here, but the report didn’t send. Show hidden cameras to try again.":
      "The report didn’t send. Please try again.")
  }
  const canonical=p=>JSON.stringify(Recipe.check(p));
  const contains=p=>saved.some(row=>canonical(row.recipe)===canonical(p));
  const message=s=>{if(dialog.open)notice.textContent=s;else say(s)};
  // On the web the bag lives in this browser. If storage is off or full it lasts for this visit.
  const bagKey="hmd.workshop.bag.v1";
  let kept=!native, unread=[];
  function loadBag(){
    if(!kept)return;
    let text,rows;
    try{text=localStorage.getItem(bagKey)}catch{kept=false;return}
    try{rows=JSON.parse(text)}catch{}
    saved=[];unread=[];
    // Hold on to designs from a newer Workshop until this one can read them.
    for(const row of Array.isArray(rows)?rows:[])
      try{saved.push({recipe:Recipe.check(row)})}catch{unread.push(row)}
    skipped=unread.length
  }
  function storeBag(){
    if(!kept)return;
    try{localStorage.setItem(bagKey,JSON.stringify([...saved.map(row=>row.recipe),...unread]))}
    catch{kept=false}
  }
  // The camera this one was opened from. It settles which to replace when several share a name.
  let origin="";
  // Every undo step remembers its own, so going back past a save or another camera never points at the wrong one.
  const origins=new WeakMap();
  window.benchStep=step=>{origins.set(step,origin)};
  window.benchOriginOf=step=>origins.get(step)||"";
  window.benchOrigin=()=>origin;
  // `from` is the original of a camera that comes back already changed. One that is in the bag is its own.
  window.benchOpened=(p,from="")=>{
    try{origin=from&&!contains(p)?from:canonical(p)}catch{origin=from} // A name can be half typed.
  };
  window.benchResumed=async(p,from)=>{
    try{from=canonical(JSON.parse(from))}catch{from=""}
    window.benchOpened(p,from);
    const resumed=origin;
    await initialList;
    if(origin===resumed)window.benchOpened(p,from)
  };
  // Try can add this camera to the bag itself. Tell it what the editor knows.
  window.benchSource=p=>{const communityID=galleryID(p);return {origin,...(communityID&&{communityID})}};
  window.bagChanged=p=>{window.benchOpened(p);return change("list")};
  function galleryID(p){
    const recipe=canonical(p);
    return [...community,window.gallerySource].find(row=>row&&canonical(row.recipe)===recipe)?.id
  }
  const sharing=p=>{
    const name=v=>v.name.trim().toLowerCase();
    return saved.filter(row=>name(row.recipe)===name(p))
  };
  // A new name means a new camera. The same name is most likely a tweak of the one in the bag.
  // When several have it and none is the one that was opened, never guess: nothing may be lost for a wrong guess.
  function olderVersion(p){
    if(contains(p))return;
    const same=sharing(p);
    return same.find(row=>canonical(row.recipe)===origin)||(same.length===1?same[0]:undefined)
  }
  async function change(action,p,old){
    if(busy){message("Still updating the bag. Please try again in a moment.");return}
    busy=true;
    try{
      if(native){
        if(action!=="list"&&action!=="remove"&&!dialog.open)await keepDesign();
        const recipe=p?canonical(p):"";
        const adding=action==="add"||action==="replace";
        const payload={action,recipe,tile:adding?tileFor(p):""};
        if(old)payload.replacing=old.id;
        if(adding&&!contains(p)){
          const id=galleryID(p);
          if(id)payload.communityID=id
        }
        const text=await native.postMessage(payload);
        const result=JSON.parse(text);
        saved=result.rows.map(row=>({id:row.id,recipe:Recipe.check(row.recipe)}));
        skipped=result.skipped;listed=true;
        if(action==="remove"){
          // Adding it cleared its draft, so the one still on the bench needs a new one before it can be left.
          let onBench=false;
          try{onBench=canonical(p)===canonical(model)}catch{}
          if(onBench){lastDesign="";await keepDesign(true)}
        }
      }else{
        // Another tab may have changed the bag since this one read it.
        loadBag();
        if(action==="add"&&!contains(p))saved.unshift({recipe:Recipe.check(p)});
        if(action==="replace"){
          // The new version takes the old one's place in the row.
          const was=saved.findIndex(row=>canonical(row.recipe)===canonical(old.recipe));
          if(contains(p)){if(was>=0)saved.splice(was,1)}
          else saved.splice(Math.max(0,was),was<0?0:1,{recipe:Recipe.check(p)})
        }
        if(action==="remove")saved=saved.filter(row=>canonical(row.recipe)!==canonical(p));
        if(action!=="list")storeBag()
      }
      // A changing count must not push Submit off the phone toolbar.
      if(!native)$("bagOpen").textContent=saved.length?"Saved ("+saved.length+")":"Saved";
      if(dialog.open&&!reviewing)draw();
      if(action==="add"){
        // The person may be editing another camera by the time the write returns.
        message(p.name+" is in your bag.")
      }
      if(action==="replace")message(p.name+" is updated in your bag.");
      if(action==="remove")message("Removed from your bag.");
      return true
    }catch{message("Couldn’t update the bag. You can still save your recipe as a file.")}
    finally{busy=false}
  }
  function decide(title,text,label,next,other){
    $("decisionTitle").textContent=title;
    $("decisionCopy").textContent=text;
    $("okChoice").disabled=false;
    $("okChoice").textContent=label;
    $("okChoice").onclick=()=>{$("decision").close();next()};
    if(other){
      const extra=button($("cancelChoice").parentNode,other.label,()=>{$("decision").close();other.next()});
      extra.id="otherChoice";$("okChoice").before(extra);
      // Other questions share this dialog.
      $("decision").addEventListener("close",()=>extra.remove(),{once:true})
    }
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
        let copy,again;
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
            again?.remove();again=null;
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
            // The receipt is written before sending, so an offline try leaves one the gallery never saw.
            const unsent=e.missing&&row.uncertain&&row.recipe;
            note.textContent=unsent?"This one was never sent.":e.notice||"Couldn’t check. Try again.";
            if(unsent&&!again)again=button(card,"Submit again",()=>requestReview(JSON.parse(row.recipe)))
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
      // Know what to leave out before the first card is drawn.
      await (hiddenList??=hiding("hidden").catch(()=>{hiddenList=null}));
      if(tab!==current||!dialog.open)return;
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
    else{set(Recipe.check(p));window.benchOpened(p)}
    if(!matchMedia("(max-width:820px)").matches)say("Loaded "+p.name+". Undo restores your previous camera.");
    return true
  }
  function updateHelp(){
    $("bagHelp").textContent=(browsing?galleryHelp():native?
      "Private on this device. Change one and add it again to replace it or keep both.":
      kept?"Kept in this browser. Save a recipe file for a copy that’s yours to keep.":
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
    const shown=community.filter(row=>!hidden.has(row.id)), away=community.length-shown.length;
    if(picker)picker.bar.hidden=!browsing||!shown.length;
    function offerHidden(){
      if(!browsing||!away)return;
      const box=item("div",shelf,undefined,"hiddenCameras");
      button(box,"Show "+away+(away===1?" hidden camera":" hidden cameras"),async()=>{
        hidden.clear();draw();$("catalog").focus();
        try{await hiding("unhide")}catch{message("They may be hidden again next time.")}
      })
    }
    let entries=saved;
    if(browsing){
      picker.options("community");
      entries=picker.filter(CameraGallery.sorted(shown,picker.order));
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
        item("h3",empty,shown.length?"No matching cameras":"No other cameras here yet");
        if(shown.length)button(empty,"Clear search",picker.clear);
        offerHidden();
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
        button(actions,"Report",()=>decide("Report this camera?",
          "We’ll check it again. It disappears from your gallery on this device straight away.","Report",()=>report(id)))
      }else{
        if(isExample(p))item("p",card,"Edit this example before submitting.");
        else if(published(p))item("p",card,"Already in the gallery. Edit to make a variation.");
        else button(actions,"Submit for review",()=>requestReview(p));
        button(actions,"Remove",()=>decide("Remove "+p.name+"?","This removes only this copy from your bag. Saved recipes and prints stay on disk.","Remove",()=>change("remove",p)))
      }
      c.freezeCover=freezeCover;
      thumbnails.add(c,p,c.dataset.print?440:240)
    }
    offerHidden()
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
  $("addBag").onclick=async()=>{
    if(blocked())return;
    if(model.format.endsWith("-2")){$("proofs").click();return}
    if(!listed&&!await change("list"))return;
    try{
      const p=Recipe.check(model),old=olderVersion(p);
      const save=async(action,row)=>{
        const from=origin;
        // A save that failed must still know what to replace on the next try.
        if(await change(action,p,row)&&origin===from)window.benchOpened(p)
      };
      if(!old)return save("add");
      decide("Replace "+old.recipe.name+"?",
        (sharing(p).length>1?"More than one camera in your bag has this name. This replaces the one you opened.":
          "You already have a camera with this name in your bag.")+" Photos you took with it won’t change.",
        "Replace",()=>save("replace",old),{label:"Keep both",next:()=>save("add")})
    }catch(e){say(e.message)}
  };
  $("addBag").disabled=$("bagOpen").disabled=true;
  const initialList=change("list").finally(()=>{$("addBag").disabled=$("bagOpen").disabled=false})
})();

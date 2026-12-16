(()=>{
  const native=window.webkit?.messageHandlers?.workshop;
  const dialog=$("bag"), shelf=$("shelf"), notice=$("bagStatus");
  let saved=[], browsing=false, busy=false, skipped=0,page=0;
  const canonical=p=>JSON.stringify(Recipe.check(p));
  const contains=p=>saved.some(row=>canonical(row.recipe)===canonical(p));
  const message=s=>{if(dialog.open)notice.textContent=s;else say(s)};
  async function change(action,p){
    if(busy)return;
    busy=true;
    try{
      if(native){
        if(action==="add"&&!dialog.open)await keepDesign();
        const text=await native.postMessage({action,recipe:p?canonical(p):"",tile:action==="add"?tileFor(p):""});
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
        if(dialog.open||dirty||canonical(p)!==canonical(model))message(p.name+" is in your bag.");
        else shootCamera()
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
  function requestReview(p){
    const status=text=>dialog.open?message(text):statusLine(text);
    let recipe;
    try{
      p=Recipe.withLayout(Recipe.check(p));
      recipe=canonical(p)
    }catch(e){status(e.message);return}
    if(!p.parts){status("Edit the parts and save this design before submitting.");return}
    if(p.parts.filter(v=>["Flash","Flashbulb"].includes(v.kind)).length>1){
      status("Remove the extra flash or bulb before submitting.");return
    }
    const credit=p.by?" and credit “"+p.by+"”":"";
    decide("Submit "+p.name+" for review?",
      "Open a GitHub draft with this camera’s name, settings"+credit+". Photos and location stay here. Sign in and create the issue to post it publicly under your GitHub account. Mike reviews each camera before it can join the collection.",
      "Open GitHub draft",async()=>{
        try{
          if(!dialog.open&&!await keepDesign()){status("Save your design before submitting.");return}
          await native.postMessage({action:"review",recipe});
          status("Only issues you create on GitHub go to review.")
        }catch{status("Couldn’t open the draft. Save the recipe and try again.")}
      })
  }
  if(native)window.requestReview=requestReview;
  function prepare(p){
    decide("Prepare "+p.name+"?","This saves a recipe file with the camera name, body, look and "+(p.by?"credit “"+p.by+"”.":"no creator credit.")+" It leaves out photos, location and account details. The public Workshop is not connected yet. Nothing will be posted.","Export recipe",async()=>{
      try{
        const recipe=canonical(p);
        if(native){
          const result=await native.postMessage({action:"recipe",recipe});
          if(result==="saved")message("Saved for review. Nothing was posted.")
        }else{
          const a=document.createElement("a");
          a.href=URL.createObjectURL(new Blob([recipe],{type:"application/json"}));
          a.download="workshop-recipe.json";a.click();setTimeout(()=>URL.revokeObjectURL(a.href),5000)
        }
      }catch{message("Couldn’t save. Choose a new file name.")}
    })
  }
  function use(p){
    if(blocked())return;
    dialog.close();panel="Body";proof=false;set(Recipe.check(p));
    if(!matchMedia("(max-width:820px)").matches)say("Loaded "+p.name+". Undo restores your previous camera.")
  }
  function draw(){
    notice.textContent="";
    pressed($("mine"),!browsing);pressed($("catalog"),browsing);
    $("bagHelp").textContent=(browsing?"Sample collection. Try any camera or add it to your own bag.":native?
      "Private on this device. Changes create a new copy when you add them to your bag.":
      "This bag lasts until you reload the page. Save a recipe file to keep it.")+
      (skipped?" "+skipped+" unreadable file(s) left untouched.":"");
    releaseCanvases(shelf);shelf.replaceChildren();
    const entries=browsing?approvedSamples:saved;
    if(!entries.length){
      const empty=item("div",shelf,undefined,"empty");
      item("h3",empty,"Your first camera starts here.");
      item("p",empty,"Add the camera on your workbench or try one from the Workshop.");
      button(empty,"Browse the Workshop",()=>{page=0;browsing=true;draw()});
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
    for(const {recipe:p,id} of entries.slice(page*count,(page+1)*count)){
      const card=item("article",shelf);
      const cover=button(card,"",()=>use(p));cover.className="cover";cover.setAttribute("aria-label","Use "+p.name);
      const c=item("canvas",cover);c.width=480;c.height=316;
      item("h3",card,p.name);if(p.by)item("p",card,"By "+p.by);
      item("p",card,[p.body,p.frame,p.palette,...(id&&!browsing&&entries.some(e=>e.recipe!==p&&e.recipe.name===p.name)?[id.slice(0,6)]:[])].join(" · "));
      const actions=item("div",card);
      button(actions,browsing?"Try":"Use",()=>use(p));
      if(browsing){
        const b=button(actions,contains(p)?"In your bag":"Add to bag",()=>change("add",p));
        b.disabled=contains(p)
      }else{
        if(native)button(actions,"Submit for review",()=>requestReview(p));
        else button(actions,"Prepare submission",()=>prepare(p));
        button(actions,"Remove",()=>decide("Remove "+p.name+"?","This removes only this copy from your bag. Saved recipes and prints stay on disk.","Remove",()=>change("remove",p)))
      }
      thumbnails.add(c,p,240)
    }
  }
  $("bagOpen").onclick=()=>{
    if(blocked()||!image)return;
    page=0;browsing=false;draw();dialog.showModal();change("list")
  };
  dialog.onclose=()=>{if(!dialog.open){releaseCanvases(shelf);shelf.replaceChildren()}};
  $("bagDone").onclick=()=>dialog.close();
  $("mine").onclick=()=>{page=0;browsing=false;draw()};
  $("catalog").onclick=()=>{page=0;browsing=true;draw()};
  $("addBag").onclick=()=>{
    if(blocked())return;
    if(model.format.endsWith("-2")){$("proofs").click();return}
    try{const p=Recipe.check(model);return change("add",p)}catch(e){say(e.message)}
  };
  change("list")
})();

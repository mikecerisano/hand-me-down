// Shared by the public gallery, web editor and bundled Workshop.
const CameraGallery=(()=>{
  const choices=[['new','Newest'],['popular','Most popular'],['adds','Most added'],['downloads','Most download requests'],['name','Name A–Z']];
  const row=({id,recipe,adds,downloads})=>({id,recipe:Recipe.check(recipe),
    adds:Number.isSafeInteger(adds)?adds:0,downloads:Number.isSafeInteger(downloads)?downloads:0});
  // Older editors can still browse when a newer camera format arrives.
  function readable(items){
    return items.flatMap(item=>{
      if(typeof item?.id!=="string"||!/^c-[a-f0-9]{20}$/.test(item.id))return [];
      try{return [row(item)]}catch{return []}
    })
  }
  const caption=r=>r.adds+(r.adds===1?' app bag add':' app bag adds')+' · '+r.downloads+(r.downloads===1?' download request':' download requests');
  function sorted(entries,key){
    const score=r=>key==='popular'?r.adds+r.downloads:r[key];
    if(key==='new')return entries;
    return entries.slice().sort((a,b)=>key==='name'?a.recipe.name.localeCompare(b.recipe.name):score(b)-score(a));
  }
  const fold=text=>text.normalize("NFD").replace(/\p{M}/gu,"").toLowerCase().trim();
  function matches(p,query){
    const fields=[p.name,p.by,p.body,p.palette,p.frame,p.finish,p.detail,
      p.palette==="Silver"?"black and white monochrome b&w &":p.palette==="Colour"?"color":"",
      p.streak?p.flare+" flare":"",p.halation?"halation":"",p.grain?"grain":"",p.grainStyle,p.stock,p.paper];
    const text=fold(fields.join(" "));
    return fold(query).split(/\s+/).every(word=>text.includes(word))
  }

  // Keep the controls mounted during a redraw so typing never drops focus.
  function picker(parent,refresh){
    const bar=document.createElement("div");
    bar.className="galleryOrder";
    const search=document.createElement("input");
    search.type="search";search.placeholder="Camera, maker or style";
    search.setAttribute("aria-label","Search cameras by name, maker or style");
    const select=document.createElement("select");
    select.setAttribute("aria-label","Sort cameras");
    const toggle=document.createElement("div");
    toggle.setAttribute("role","group");toggle.setAttribute("aria-label","Preview");
    const total=document.createElement("span");
    total.className="matchCount";total.setAttribute("role","status");
    bar.append(search,select,toggle,total);
    parent.append(bar);
    let prints=false,kind;
    function show(value){
      prints=value;
      for(const btn of toggle.children)btn.setAttribute("aria-pressed",String(btn===toggle.children[Number(value)]))
    }
    for(const label of ["Cameras","Prints"]){
      const btn=document.createElement("button");
      btn.type="button";btn.textContent=label;
      btn.onclick=()=>{show(label==="Prints");refresh("preview")};
      toggle.append(btn)
    }
    show(false);
    search.oninput=()=>refresh("search");
    select.onchange=()=>refresh("sort");
    function options(mode){
      if(kind===mode)return;
      kind=mode;
      const before=select.value;
      select.replaceChildren();
      for(const [value,title] of choices){
        if(mode!=="community"&&value!=="name"&&value!=="new")continue;
        select.add(new Option(value==="new"&&mode==="starters"?"Starter order":title,value))
      }
      if([...select.options].some(o=>o.value===before))select.value=before
    }
    return {bar,options,get prints(){return prints},get order(){return select.value},
      filter(rows){
        const found=rows.filter(r=>matches(r.recipe,search.value));
        total.textContent=search.value.trim()?found.length+(found.length===1?" match":" matches"):"";
        return found
      },
      clear(){search.value="";refresh("search");search.focus()}
    }
  }
  return {row,readable,caption,sorted,picker};
})();

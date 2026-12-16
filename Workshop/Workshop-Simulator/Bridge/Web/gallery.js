// Shared by the public gallery, web editor and bundled Workshop.
const CameraGallery=(()=>{
  const choices=[['new','Newest'],['popular','Most popular'],['adds','Most added'],['downloads','Most download requests'],['name','Name A–Z']];
  const row=({id,recipe,adds,downloads})=>({id,recipe:Recipe.check(recipe),
    adds:Number.isSafeInteger(adds)?adds:0,downloads:Number.isSafeInteger(downloads)?downloads:0});
  const caption=r=>r.adds+(r.adds===1?' app bag add':' app bag adds')+' · '+r.downloads+(r.downloads===1?' download request':' download requests');
  function sorted(entries,key){
    const score=r=>key==='popular'?r.adds+r.downloads:r[key];
    if(key==='new')return entries;
    return entries.slice().sort((a,b)=>key==='name'?a.recipe.name.localeCompare(b.recipe.name):score(b)-score(a));
  }
  function picker(parent,refresh){
    const label=document.createElement('label');
    label.className='galleryOrder';
    label.textContent='Sort community cameras ';
    const select=document.createElement('select');
    for(const [value,title] of choices)select.add(new Option(title,value));
    label.append(select);parent.append(label);
    select.onchange=()=>refresh(select.value);
    return label;
  }
  return {row,caption,sorted,picker};
})();

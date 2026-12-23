(() => {
  const $ = id => document.getElementById(id);
  const status = text => { $('galleryStatus').textContent = text; };
  function add(parent,tag,text,cls) {
    const el=document.createElement(tag);
    if(text) el.textContent=text;
    if(cls) el.className=cls;
    parent.append(el);
    return el;
  }
  function link(parent,label,href,cls) {
    const a=add(parent,'a',label,cls);
    a.href=href;
    return a;
  }
  function action(parent,label,fn) {
    const b=add(parent,'button',label);
    b.type='button';
    b.onclick=async()=>{
      b.disabled=true;
      try { await fn(b); }
      catch(e){ status(e.message); }
      finally { b.disabled=false; }
    };
    return b;
  }
  let access='';
  async function api(data,token=access) {
    const headers={'Content-Type':'application/json'};
    if(token) headers.Authorization='Bearer '+token;
    const response=await fetch(data?'/api/community/':'/api/community/?format=7',{
      method:data?'POST':'GET',credentials:'omit',cache:'no-store',redirect:'error',
      referrerPolicy:data?.action?.startsWith('desk')?'same-origin':'no-referrer',
      headers,body:data?JSON.stringify(data):undefined,signal:AbortSignal.timeout(18000),
      keepalive:data?.action==='deskLogout'
    });
    const result=await response.json();
    if(response.status===401&&access&&token===access)logout();
    if(!response.ok)throw Error(result.error||'Couldn’t load the gallery.');
    return result;
  }
  const image=new Image();
  let ready;
  function preview(parent,p,large=false) {
    const camera=add(parent,'canvas');
    camera.width=large?960:480; camera.height=large?632:316;
    camera.setAttribute('aria-label',p.name+' camera');
    const print=document.createElement('canvas');
    if(large) print.className='proof';
    else {
      print.hidden=true;
      print.setAttribute('aria-label',p.name+' sample print');
    }
    parent.append(print);
    if(!ready){
      image.src='/workshop/assets/pier.png';
      ready=Promise.all([image.decode(),document.fonts.ready]).catch(()=>{ready=null;return false});
    }
    const sample=ready;
    let disposed=false;
    const observer=new IntersectionObserver(entries=>{
      if(!entries.some(e=>e.isIntersecting))return;
      observer.disconnect();
      sample.then(loaded=>{
        if(disposed||!parent.isConnected)return;
        if(!loaded)throw Error('Sample unavailable');
        develop(print,developSource(image,p.frame,large?720:420),p,false);
        Surface(camera,p,print);
      }).catch(()=>{parent.replaceChildren(document.createTextNode('Preview unavailable'))});
    });
    observer.observe(parent);
    return ()=>{
      disposed=true;observer.disconnect();
      camera.width=print.width=1;
    };
  }
  function editor(p) {
    const encoded=btoa(String.fromCharCode(...new TextEncoder().encode(JSON.stringify(p))));
    return '/workshop/#camera='+encoded.replaceAll('+','-').replaceAll('/','_').replace(/=+$/,'');
  }
  function caption(p){
    return [p.by?'By '+p.by:null,p.body,p.palette,p.frame,p.grainStyle&&p.grain?p.grainStyle+' grain':null].filter(Boolean).join(' · ');
  }
  function detail(row) {
    const {id,recipe:p}=row;
    document.title=p.name+' · HandMeDown Workshop';
    const root=$('communityCamera');
    preview(add(root,'div','','pair'),p,true);
    const text=add(root,'div');
    add(text,'h1',p.name);
    add(text,'p',caption(p));
    add(text,'p',CameraGallery.caption(row),'counts');
    text.append($('takeHome').content.cloneNode(true));
    $('betaLink').hidden=true; // The same button now sits beside the camera.
    text.querySelector('.openCamera').href='handmedown://camera/'+id;
    text.querySelector('.tryWorkshop').href=editor(p);
    const file=text.querySelector('.recipeFile');
    file.href='data:application/json;charset=utf-8,'+encodeURIComponent(JSON.stringify(p));
    file.download=id+'.json';
    file.addEventListener('click',()=>{
      // Never delay or cancel the actual file transfer for a counter.
      fetch('/api/community/',{method:'POST',credentials:'omit',keepalive:true,
        headers:{'Content-Type':'application/json'},
        body:JSON.stringify({action:'activity',id,kind:'downloads'})}).catch(()=>{});
    });
    // An older beta can come to the front and still not know these, so say it in the open.
    const needsLatest=Boolean(p.stock||p.grainStyle);
    text.querySelector('.needsLatest').hidden=!needsLatest;
    text.querySelector('.instructions').textContent=(needsLatest
      ? 'You can also add the recipe by hand once the app is up to date. In'
      : 'On an older beta, camera links won’t open. Download the recipe instead. In')
      +' the app, open the print drawer, then choose Camera Bag (just Bag on a narrow screen) → + Workshop → Files → Transfer → Receive.';
    action(text,'Report this camera',async button=>{
      if(!confirm('Flag this camera for another review?'))return;
      await api({action:'report',id});
      button.textContent='Reported for review';
      button.hidden=true;
      add(text,'p','Thanks. This camera has been flagged for review.');
    });
    status('');
  }
  async function gallery() {
    if($('communityCamera')){
      const {items}=await api();
      const id=location.pathname.split('/')[2];
      const [row]=CameraGallery.readable(items.filter(r=>r?.id===id));
      if(row) detail(row);
      else status('This camera is unavailable. It may have been removed.');
      return;
    }
    if(!$('noMatches'))return; // A cached static gallery still has working links.
    status('Loading community cameras…');
    $('sortTools').hidden=true;
    const makers=[],visible=new Map(),size=16;
    const tools=CameraGallery.picker($('sortTools'),draw);
    $('noMatches').querySelector('button').onclick=tools.clear;
    const pager=add($('fromMakers'),'div','','makerPages');
    let page=0;
    function turn(delta){
      page+=delta;draw();
      $('makers').querySelector('a')?.focus();
    }
    const back=add(pager,'button','Previous');back.onclick=()=>turn(-1);
    const position=add(pager,'span');
    const next=add(pager,'button','Next');next.onclick=()=>turn(1);
    function cardFor(row){
      const {id,recipe:p}=row;
      const li=document.createElement('li');
      const card=link(li,'','/cameras/'+id+'/');
      const dispose=preview(add(card,'div','','galleryShot'),p);
      add(card,'strong',p.name);
      add(card,'span',caption(p));
      add(card,'span',CameraGallery.caption(row),'counts');
      return {card:li,dispose};
    }
    function display(list,card){
      const images=card.querySelectorAll('.galleryShot > *');
      if(images.length===2){
        images[0].hidden=tools.prints;
        images[1].hidden=!tools.prints;
      }
      list.append(card);
    }
    function draw(reason){
      if(reason==='sort'||reason==='search')page=0;
      tools.options('community');
      const found=new Set(tools.filter(makers));
      $('noMatches').hidden=found.size!==0;
      const ordered=CameraGallery.sorted(makers.filter(row=>found.has(row)),tools.order);
      $('fromMakers').hidden=!ordered.length;
      page=Math.max(0,Math.min(page,Math.ceil(ordered.length/size)-1));
      pager.hidden=ordered.length<=size;
      back.disabled=page===0;
      next.disabled=(page+1)*size>=ordered.length;
      position.textContent=(page+1)+' / '+Math.ceil(ordered.length/size);
      // Bound the number of live canvas pairs even with a full catalogue.
      const batch=ordered.slice(page*size,(page+1)*size);
      for(const [row,entry] of visible){
        if(batch.includes(row))continue;
        entry.card.remove();entry.dispose();visible.delete(row);
      }
      for(const row of batch){
        if(!visible.has(row))visible.set(row,cardFor(row));
        display($('makers'),visible.get(row).card);
      }
    }
    const {items}=await api();
    makers.push(...CameraGallery.readable(items));
    if(!makers.length){
      status(items.length?'These cameras need a newer version of the Workshop.':'No community cameras yet. Be the first to share yours!');
      return;
    }
    status('');
    $('sortTools').hidden=false;
    draw();
  }
  const filters=['pending','flagged','approved','returned','removed'];
  let filter='pending',rows=[],generation=0,session=0;
  const feedback=new Map();
  const previews=[];
  function clearQueue(){
    for(const dispose of previews.splice(0))dispose();
    $('queue').replaceChildren();
  }
  function show(){
    const list=$('queue'),nav=$('filters');
    clearQueue();nav.replaceChildren();
    const matches=k=>rows.filter(r=>k==='flagged'?r.reported:r.state===k);
    for(const kind of filters){
      const text=kind[0].toUpperCase()+kind.slice(1)+' ('+matches(kind).length+')';
      action(nav,text,()=>{filter=kind;show()}).setAttribute('aria-pressed',String(kind===filter));
    }
    const items=matches(filter);
    status(items.length?'':'Nothing here right now.');
    for(const row of items){
      let p;
      try{p=Recipe.check(row.recipe)}
      catch{add(list,'p','A camera needs a newer or compatible editor to review.');continue}
      const card=add(list,'article','','reviewRow');
      previews.push(preview(add(card,'div','','pair'),p,true));
      const controls=add(card,'div');
      add(controls,'h2',p.name);
      add(controls,'p',caption(p));
      add(controls,'p',new Date(row.created).toLocaleDateString()+(row.reported?' · Reported':''));
      if(row.reason)add(controls,'p',row.reason);
      const inspect=link(controls,'Inspect in Workshop',editor(p),'download');
      inspect.target='_blank';inspect.rel='noopener';
      if(row.state==='approved'){
        const live=link(controls,'View gallery page','/cameras/'+row.id+'/','download');
        live.target='_blank';live.rel='noopener';
      }
      const details=add(controls,'details');
      add(details,'summary','View settings');
      add(details,'pre',JSON.stringify(p,null,2));
      const pending=row.state==='pending';
      if(!pending&&row.state!=='approved')continue;
      const reason=add(controls,'textarea');
      reason.placeholder='Feedback for the creator';
      reason.maxLength=420;
      reason.value=feedback.get(row.id)||'';
      reason.oninput=()=>feedback.set(row.id,reason.value);
      reason.setAttribute('aria-label',reason.placeholder);
      const buttons=add(controls,'div','','buttons');
      const note=add(controls,'p');
      note.role='status';
      function decide(verb,label,needsReason=false) {
        action(buttons,label,async()=>{
          if(needsReason&&!reason.value.trim()){reason.focus();note.textContent='Please explain the decision.';return}
          if(!confirm(label+' — '+p.name+'?'))return;
          const signedIn=session;
          controls.inert=true;
          try{
            await api({action:verb,state:row.state,id:row.id,reason:needsReason?reason.value.trim():''});
            if(signedIn!==session)return;
            // The decision was committed. Never invite a second decision if
            // refreshing the rest of the queue fails.
            rows=rows.filter(r=>r.id!==row.id);
            show();
            try{await load()}
            catch{status('Decision saved. Refresh to see the latest queue.')}
            if(signedIn===session&&verb!=='dismiss')feedback.delete(row.id);
          }catch(e){note.textContent=e.message}
          finally{controls.inert=false}
        });
      }
      if(pending)decide('approve','Approve and publish');
      else if(row.reported)decide('dismiss','Clear report');
      decide(pending?'return':'remove',pending?'Return for changes':'Remove from gallery',true);
    }
  }
  async function load() {
    const request=++generation;
    let result;
    try{result=await api({action:'queue'})}
    catch(e){if(request!==generation)return;throw e}
    if(!access||request!==generation)return;
    rows=result.items;
    $('desk').hidden=false;show();
  }
  if(!$('signin')){
    gallery().catch(()=>status('Can’t load community cameras right now. Try refreshing.'));
    return;
  }
  let statsRequest=0,disposeStats;
  function switchView(stats){
    statsRequest++;
    if(!$('stats'))return;
    disposeStats?.();disposeStats=undefined;
    $('moderation').hidden=stats;
    $('stats').hidden=!stats;
    $('stats').replaceChildren();
    $('activity').setAttribute('aria-pressed',String(stats));
    $('moderate').setAttribute('aria-pressed',String(!stats));
    status('');
  }
  async function showStats(){
    switchView(true);
    const request=statsRequest;
    status('Loading activity…');
    try{
      const result=await api({action:'stats'});
      if(!access||request!==statsRequest)return;
      status('');
      disposeStats=renderStats($('stats'),result,rows,preview);
    }catch{
      if(request===statsRequest)status('Stats are unavailable. Try Refresh.');
    }
  }
  if($('activity')){
    $('activity').onclick=showStats;
    $('moderate').onclick=()=>{switchView(false);show()};
  }
  function logout(){
    generation++;session++;feedback.clear();
    switchView(false);
    const previous=access;
    access='';rows=[];clearQueue();$('desk').hidden=true;resetLogin();status('');
    if(previous.startsWith('desk.'))api({action:'deskLogout'},previous).catch(()=>{});
  }
  const resetLogin=deskSignIn({api,logout,status,enter:async token=>{access=token;await load()}});
  $('refresh').onclick=()=>{
    if($('stats')&&!$('stats').hidden)return showStats();
    load().catch(e=>status(e.message));
  };
  $('logout').onclick=logout;
  addEventListener('pagehide',logout);
})();

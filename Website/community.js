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
  async function api(data) {
    const headers={'Content-Type':'application/json'};
    if(access) headers.Authorization='Bearer '+access;
    const response=await fetch('/api/community/',{
      method:data?'POST':'GET',credentials:'omit',cache:'no-store',
      headers,body:data?JSON.stringify(data):undefined,signal:AbortSignal.timeout(18000)
    });
    const result=await response.json();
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
    if(large){print.className='proof';parent.append(print)}
    if(!ready){
      image.src='/workshop/assets/pier.png';
      ready=Promise.all([image.decode(),document.fonts.ready]);
    }
    const observer=new IntersectionObserver(entries=>{
      if(!entries.some(e=>e.isIntersecting))return;
      observer.disconnect();
      ready.then(()=>{
        if(!parent.isConnected)return;
        develop(print,developSource(image,p.frame,large?720:280),p,false);
        Surface(camera,p,print);
      }).catch(()=>{camera.hidden=print.hidden=true;});
    });
    observer.observe(camera);
  }
  function editor(p) {
    const encoded=btoa(String.fromCharCode(...new TextEncoder().encode(JSON.stringify(p))));
    return '/workshop/#camera='+encoded.replaceAll('+','-').replaceAll('/','_').replace(/=+$/,'');
  }
  function caption(p){
    return [p.by?'By '+p.by:null,p.body,p.palette,p.frame].filter(Boolean).join(' · ');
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
    link(text,'Try in Workshop',editor(p),'make');
    link(text,'Open in HandMeDown','handmedown://camera/'+id,'download');
    const file=link(text,'Download camera recipe','data:application/json;charset=utf-8,'+encodeURIComponent(JSON.stringify(p)),'download');
    file.download=id+'.json';
    file.addEventListener('click',()=>{
      // Never delay or cancel the actual file transfer for a counter.
      fetch('/api/community/',{method:'POST',credentials:'omit',keepalive:true,
        headers:{'Content-Type':'application/json'},
        body:JSON.stringify({action:'activity',id,kind:'downloads'})}).catch(()=>{});
    });
    add(text,'p','Older betas can’t open camera links. Download the recipe and choose Workshop → Transfer → Receive in the app.','instructions');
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
    const {items}=await api();
    const approved=items.map(CameraGallery.row);
    if($('communityCamera')){
      const id=location.pathname.split('/')[2];
      const row=approved.find(r=>r.id===id);
      if(row) detail(row);
      else status('This camera is unavailable. It may have been removed.');
      return;
    }
    status('');
    if(!approved.length)return;
    $('fromMakers').hidden=false;
    const cards=new Map();
    for(const row of approved){
      const {id,recipe:p}=row;
      const card=link(add($('makers'),'li'),'','/cameras/'+id+'/');
      preview(card,p);
      add(card,'strong',p.name);
      add(card,'span',caption(p));
      add(card,'span',CameraGallery.caption(row),'counts');
      cards.set(id,card.parentNode);
    }
    if(approved.length>1)CameraGallery.picker($('sortTools'),order=>{
      for(const row of CameraGallery.sorted(approved,order))$('makers').append(cards.get(row.id));
    });
  }
  const filters=['pending','flagged','approved','returned','removed'];
  let filter='pending',rows=[],generation=0,session=0;
  const feedback=new Map();
  function show(){
    const list=$('queue'),nav=$('filters');
    list.replaceChildren();nav.replaceChildren();
    const matches=k=>rows.filter(r=>k==='flagged'?r.reported:r.state===k);
    for(const kind of filters){
      const text=kind[0].toUpperCase()+kind.slice(1)+' ('+matches(kind).length+')';
      action(nav,text,()=>{filter=kind;show()}).setAttribute('aria-pressed',String(kind===filter));
    }
    const items=matches(filter);
    status(items.length?'':'Nothing here right now.');
    for(const row of items){
      const p=Recipe.check(row.recipe);
      const card=add(list,'article','','reviewRow');
      preview(add(card,'div','','pair'),p,true);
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
    $('signin').hidden=true;$('desk').hidden=false;show();
  }
  if(!$('signin')){
    gallery().catch(()=>status('Can’t load community cameras right now. Try refreshing.'));
    return;
  }
  function logout(){
    generation++;session++;feedback.clear();
    access='';rows=[];$('queue').replaceChildren();$('desk').hidden=true;$('signin').hidden=false;status('');
  }
  $('signin').onsubmit=async event=>{
    event.preventDefault();
    access=$('secret').value.trim();$('secret').value='';
    try{await load()}catch(e){logout();status(e.message)}
  };
  $('refresh').onclick=()=>load().catch(e=>status(e.message));
  $('logout').onclick=logout;
  addEventListener('pagehide',logout);
})();

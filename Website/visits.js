// Only the public website loads this script. A tab records when it last
// showed a page. No identifier, timestamp or URL is transmitted in the body.
(()=>{
  if(!['https://handmedown.camera','http://127.0.0.1:18746'].includes(location.origin)||
     navigator.globalPrivacyControl||navigator.doNotTrack==='1'||navigator.webdriver||window.top!==window)return;
  const path=location.pathname.replace(/index\.html$/,'');
  const page=({'/':'home','/community/':'gallery','/workshop/':'workshop','/privacy/':'privacy','/support/':'support'})[path]||
    (/^\/collection\/(?:[a-z0-9-]+\/)?$/.test(path)?'collection':
     /^\/cameras\/c-[a-f0-9]{20}\/$/.test(path)?'community':/^\/cameras\/[a-z0-9-]+\/$/.test(path)?'starter':null);
  if(!page)return;
  function count(event){
    fetch('/api/community/',{
      method:'POST',credentials:'omit',referrerPolicy:'no-referrer',keepalive:true,
      headers:{'Content-Type':'application/json'},
      body:JSON.stringify({action:'website',event,page})
    }).catch(()=>{});
  }
  function view(){
    if(document.visibilityState!=='visible')return;
    document.removeEventListener('visibilitychange',view);
    let event='view';
    try{
      const now=Date.now(),key='handmedown.lastView',last=Number(sessionStorage.getItem(key));
      sessionStorage.setItem(key,String(now));
      if(!last||now-last>=1800000)event='visit';
    }catch{} // Storage unavailable. A view is still a view, not necessarily a new visit.
    count(event);
  }
  document.addEventListener('visibilitychange',view);
  view();
  function invite(e){
    if(!e.isTrusted||e.defaultPrevented||e.button!==(e.type==='auxclick'?1:0))return;
    if(e.target.closest?.('a[href="https://testflight.apple.com/join/16udURQ9"]'))count('testflight');
  }
  document.addEventListener('click',invite);
  document.addEventListener('auxclick',invite);
})();

// Loaded only on the review desk. The browser manages passkeys. The page
// keeps a short-lived grant in memory, never the password or a private key.
function deskSignIn({api,enter,logout,status}){
  const $=id=>document.getElementById(id);
  const form=$('signin'),password=$('secret'),entry=$('entry');
  const key=$('useKey'),add=$('addKey'),box=$('keys'),note=$('keyStatus');
  const browser=window.SimpleWebAuthnBrowser;
  const enabled=browser?.browserSupportsWebAuthn()&&['https://handmedown.camera','http://localhost:18746'].includes(location.origin);
  let revision=0,timer,busy=false;
  key.hidden=!enabled;
  function message(e){
    if(e.name==='InvalidStateError')return 'A passkey is already saved here. Try signing in with it.';
    if(['NotAllowedError','AbortError'].includes(e.name))return 'Passkey prompt closed. You can try again.';
    return e.name==='Error'?e.message:'Couldn’t finish. Try again or use the password.';
  }
  function lock(value){
    busy=value;
    form.querySelector('button').disabled=value;
    key.disabled=value;
    add.disabled=value;
    $('keyRows').inert=value;
  }
  function list(keys){
    const rows=$('keyRows');
    rows.replaceChildren();
    $('keyList').hidden=!keys.length;
    add.textContent=keys.length?'Add another passkey':'Set up a passkey';
    $('keyHint').textContent=keys.length?'Passkey sign-in is ready.':'Next time, use Touch ID, Face ID or your device lock.';
    for(const [i,item] of keys.entries()){
      const row=document.createElement('div'),remove=document.createElement('button');
      row.textContent='Passkey '+(i+1)+' · '+new Date(item.created).toLocaleString();
      remove.type='button';remove.textContent='Remove';
      remove.onclick=()=>{
        if(!confirm('Remove this passkey from HandMeDown and sign out other sessions? Your password will still work.'))return;
        manage(async send=>send({action:'deskRemove',id:item.id}),'Passkey removed.');
      };
      row.append(remove);rows.append(row);
    }
  }
  async function manage(change,success){
    if(busy)return;
    const current=revision;
    lock(true);
    note.textContent='';
    try{
      const result=await change(data=>{
        if(current!==revision)throw Error('Signed out.');
        return api(data);
      });
      if(current!==revision)return;
      list(result.keys);
      note.textContent=success;
    }catch(e){if(current===revision)note.textContent=message(e)}
    finally{if(current===revision)lock(false)}
  }
  add.onclick=()=>manage(async send=>{
    const {options}=await send({action:'deskEnrollOptions'});
    if(box.hidden)throw Error('Signed out.');
    const credential=await browser.startRegistration({optionsJSON:options});
    return send({action:'deskEnroll',credential});
  },'Passkey saved. Use it next time you sign in.');
  async function signIn(withKey){
    if(busy)return;
    const current=++revision;
    lock(true);
    status('Signing in…');
    let grant;
    try{
      if(withKey){
        const {options,proof,until}=await api({action:'deskLoginOptions'});
        if(current!==revision)return;
        const credential=await browser.startAuthentication({optionsJSON:options});
        if(current!==revision)return;
        grant=await api({action:'deskLogin',credential,challenge:options.challenge,proof,until});
      }else{
        if($('username').value.trim().toLowerCase()!=='admin')throw Error('Use admin as the username.');
        grant=await api({action:'deskPassword'},password.value.trim());
      }
      if(current!==revision)return;
      await enter(grant.access);
      if(current!==revision)return;
      // Remove the submitted form only after success so password managers
      // can recognize a completed sign-in. Reattach it on sign-out.
      entry.hidden=true;
      form.remove();
      password.value='';
      box.hidden=!(enabled&&grant.method==='password');
      if(!box.hidden)list(grant.keys);
      timer=setTimeout(()=>{logout();status('Session ended. Please sign in again.')},Math.max(0,grant.until-Date.now()));
    }catch(e){
      if(current!==revision)return;
      if(grant)logout();
      status(message(e));
    }finally{if(current===revision)lock(false)}
  }
  form.onsubmit=e=>{e.preventDefault();signIn(false)};
  key.onclick=()=>signIn(true);
  return ()=>{
    revision++;clearTimeout(timer);lock(false);
    browser?.WebAuthnAbortService?.cancelCeremony();
    box.hidden=true;note.textContent='';$('keyRows').replaceChildren();$('keyList').open=false;
    password.value='';entry.hidden=false;
    if(!form.isConnected)entry.append(form);
  };
}

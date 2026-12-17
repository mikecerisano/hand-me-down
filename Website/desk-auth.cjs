// Private, single-account Workshop desk. No cookies, persistent browser
// tokens or client-supplied RP IDs. Keep authentication out of the catalogue.
const {randomBytes,createHmac,timingSafeEqual}=require('node:crypto');
const token=()=>randomBytes(32).toString('base64url');
const timeout=120000;
const local=process.env.HMD_LOCAL_DESK==='1'&&!process.env.VERCEL;
const rpID=local?'localhost':'handmedown.camera';
const origin=local?'http://localhost:18746':'https://handmedown.camera';
const equal=(a,b)=>a.length===b.length&&timingSafeEqual(Buffer.from(a),Buffer.from(b));

module.exports=({read,change,sha,error})=>{
  const denied=()=>error(401,'Sign in again to open the review desk.');
  const failed=()=>error(400,'Couldn’t verify this passkey. Try again or use the password.');
  const hash=()=>{
    const digest=process.env.WORKSHOP_ADMIN_HASH;
    if(!/^[0-9a-f]{64}$/.test(digest||''))denied();
    return digest;
  };
  const sign=s=>createHmac('sha256',hash()).update(s).digest('base64url');
  // Rotating the recovery password retires all grants and credentials.
  const file=()=>'desk/keys-v1-'+sign('desk-store')+'.json';
  const bearer=req=>/^Bearer ([^\s]+)$/.exec(req.headers.authorization||'')?.[1]||'';
  const password=req=>equal(sha(bearer(req)),hash())&&!!bearer(req);
  const active=(data,req)=>data.sessions?.find(s=>s.digest===sha(bearer(req))&&s.until>Date.now());
  const describe=data=>data.items.map(({id,created})=>({id,created}));
  function grant(data,method){
    const access='desk.'+token(),now=Date.now();
    const session={digest:sha(access),until:now+3600000,method};
    data.sessions=[...(data.sessions||[]).filter(s=>s.until>now).slice(-15),session];
    return {value:{access,until:session.until,method,keys:method==='password'?describe(data):[]}};
  }
  async function authorize(req){
    if(password(req))return; // Preserve old password-only clients.
    if(!bearer(req).startsWith('desk.')||!active((await read(file())).data,req))denied();
  }
  function manager(data,req){
    const session=active(data,req);
    if(session?.method!=='password')denied();
    return session;
  }
  function exactSite(req){
    if(req.headers.origin!==origin||req.headers.host!==new URL(origin).host||
       (req.headers['sec-fetch-site']&&req.headers['sec-fetch-site']!=='same-origin'))failed();
  }
  // No anonymous write to issue a login challenge. Only successful assertions
  // consume it, atomically alongside the authenticator counter and new grant.
  function ticket(challenge,until){
    return sign(JSON.stringify(['desk-login',origin,challenge,until]));
  }
  function checkTicket(b){
    if(typeof b.challenge!=='string'||typeof b.proof!=='string'||!Number.isSafeInteger(b.until)||
       b.until<=Date.now()||!/^[\w-]{43}$/.test(b.proof)||!equal(ticket(b.challenge,b.until),b.proof))failed();
  }
  async function handle(req,b){
    if(b.action==='deskPassword'){
      if(!password(req))error(401,'Check your Workshop password and try again.');
      return change(data=>grant(data,'password'),file());
    }
    if(b.action==='deskLogout'){
      return change(data=>{
        const prior=active(data,req);
        if(!prior)return {unchanged:true,value:{ok:true}};
        data.sessions=data.sessions.filter(s=>s!==prior);
        return {value:{ok:true}};
      },file());
    }
    exactSite(req);
    if(b.action==='deskRemove'){
      return change(data=>{
        const owner=manager(data,req);
        const index=data.items.findIndex(item=>item.id===b.id);
        if(index<0)error(409,'The list changed. Sign in again.');
        data.items.splice(index,1);
        data.sessions=[owner];
        delete owner.registration;
        return {value:{keys:describe(data)}};
      },file());
    }
    const webauthn=require('@simplewebauthn/server');
    const policy={expectedOrigin:origin,expectedRPID:rpID,requireUserVerification:true};
    if(b.action==='deskEnrollOptions'){
      const {data}=await read(file());
      manager(data,req);
      if(data.items.length>=8)error(409,'Remove a passkey before adding another.');
      const options=await webauthn.generateRegistrationOptions({
        rpName:'HandMeDown',rpID,userName:'admin',userDisplayName:'Workshop review desk',
        userID:Buffer.from(sign('desk-user'),'base64url'),attestationType:'none',timeout,
        authenticatorSelection:{residentKey:'required',userVerification:'required'},
        excludeCredentials:describe(data).map(({id})=>({id}))
      });
      return change(current=>{
        manager(current,req).registration={challenge:options.challenge,until:Date.now()+timeout};
        return {value:{options}};
      },file());
    }
    if(b.action==='deskEnroll'){
      const session=manager((await read(file())).data,req);
      const pending=session.registration;
      if(!pending||pending.until<=Date.now())failed();
      let result;
      try{
        result=await webauthn.verifyRegistrationResponse({...policy,
          expectedChallenge:pending.challenge,response:b.credential,requireUserPresence:true});
      }catch{failed()}
      if(!result.verified||!result.registrationInfo?.credential)failed();
      const {id,publicKey,counter}=result.registrationInfo.credential;
      return change(data=>{
        const owner=manager(data,req);
        if(owner.registration?.challenge!==pending.challenge||pending.until<=Date.now()||
           data.items.length>=8||data.items.some(k=>k.id===id))failed();
        delete owner.registration;
        data.items.push({id,publicKey:Buffer.from(publicKey).toString('base64url'),counter,created:Date.now()});
        return {value:{keys:describe(data)}};
      },file());
    }
    if(b.action==='deskLoginOptions'){
      const options=await webauthn.generateAuthenticationOptions({rpID,userVerification:'required',timeout});
      const until=Date.now()+timeout;
      return {options,until,proof:ticket(options.challenge,until)};
    }
    if(b.action==='deskLogin'){
      checkTicket(b);
      const {data}=await read(file());
      const key=data.items.find(k=>k.id===b.credential?.id);
      if(!key||b.credential.response?.userHandle!==sign('desk-user'))failed();
      let result;
      try{
        result=await webauthn.verifyAuthenticationResponse({...policy,response:b.credential,
          expectedChallenge:b.challenge,credential:{id:key.id,counter:key.counter,publicKey:Buffer.from(key.publicKey,'base64url')}});
      }catch{failed()}
      if(!result.verified)failed();
      return change(current=>{
        checkTicket(b);
        const saved=current.items.find(k=>k.id===key.id);
        if(!saved||saved.publicKey!==key.publicKey||saved.counter!==key.counter)failed();
        current.rates=current.rates.filter(r=>r.until>Date.now());
        if(current.rates.some(r=>r.proof===b.proof))failed();
        current.rates.push({proof:b.proof,until:b.until});
        saved.counter=result.authenticationInfo.newCounter;
        return grant(current,'passkey');
      },file());
    }
    failed();
  }
  return {handle,authorize};
};

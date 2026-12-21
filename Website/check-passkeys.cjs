// Loopback only. Run against Website/local.cjs with an empty store.
const assert=require('node:assert/strict');
const puppeteer=require('puppeteer-core');
const origin='http://localhost:18746';
async function request(data,token,source=origin){
  const headers={'Content-Type':'application/json',Origin:source};
  if(token)headers.Authorization='Bearer '+token;
  return fetch('http://localhost:18746/api/community/',{
    method:'POST',headers,body:JSON.stringify(data),redirect:'error'
  });
}
async function run(){
  const browser=await puppeteer.launch({executablePath:process.env.CHROME||'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    args:['--host-resolver-rules=MAP localhost 127.0.0.1'],headless:true});
  const page=await browser.newPage();
  page.setDefaultTimeout(6000);
  const errors=[];
  page.on('pageerror',e=>errors.push(e.message));
  let assertion,session,attempts=0;
  page.on('request',req=>{
    if(req.url()!==origin+'/api/community/'||!req.postData())return;
    const body=JSON.parse(req.postData());
    if(body.action==='deskLoginOptions')attempts++;
    if(body.action==='deskLogin')assertion=body;
    if(body.action==='queue')session=req.headers().authorization?.slice(7);
  });
  const click=s=>page.click('#'+s);
  const visible=s=>page.waitForSelector('#'+s,{visible:true});
  const logout=async(passkeys=true)=>{
    const before=attempts;
    const done=page.waitForResponse(r=>r.request().postData()?.includes('deskLogout')&&r.ok());
    await click('logout');
    await done;
    await visible(passkeys?'useKey':'secret');
    if(passkeys)assert.equal(await page.$('#secret'),null);
    else assert.equal(await page.$eval('#secret',i=>i.value),'');
    assert.equal((await request({action:'queue'},session)).status,401);
    assert.equal(attempts,before);
  };
  const password=async()=>{
    await page.type('#secret','local-review');
    await click('signin button');
    await visible('addKey');
    assert.equal(await page.$('#signin'),null);
    assert(session?.startsWith('desk.'));
  };
  try{
    const c=await page.createCDPSession();
    await c.send('WebAuthn.enable');
    await c.send('WebAuthn.addVirtualAuthenticator',{options:{
      protocol:'ctap2',transport:'internal',hasResidentKey:true,hasUserVerification:true,
      isUserVerified:true,automaticPresenceSimulation:true
    }});
    await page.setViewport({width:375,height:740});
    await page.goto(origin+'/admin/');
    await visible('useKey');
    assert.equal(await page.$('input'),null);
    await click('usePassword');
    await visible('secret');
    assert.equal(await page.evaluate(()=>document.activeElement.id),'secret');
    assert.equal(await page.$eval('#username',el=>el.value),'admin');
    assert.equal(await page.$eval('#secret',el=>el.autocomplete),'current-password');
    assert.equal((await request({action:'deskEnrollOptions'})).status,401);
    assert.equal((await request({action:'deskLoginOptions'},null,'https://example.org')).status,400);
    await page.type('#secret','typo');
    await click('signin button');
    await page.waitForFunction(()=>document.querySelector('#galleryStatus').textContent.includes('Check your Workshop password'));
    assert.equal(await page.$eval('#secret',el=>el.value),'typo');
    await page.$eval('#secret',el=>{el.value=''});
    await password();
    await click('addKey');
    await page.waitForFunction(()=>document.querySelector('#keyStatus').textContent.includes('Passkey saved'));
    assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
    await logout();
    const before=attempts;
    await page.reload();
    await visible('logout');
    assert.equal(attempts,before+1);
    assert(assertion&&session?.startsWith('desk.'));
    assert(await page.$eval('#keys',e=>e.hidden));
    assert.equal((await request(assertion)).status,400);
    assert.equal((await request({action:'deskEnrollOptions'},session)).status,401);
    assert.equal((await request({action:'deskRemove',id:assertion.credential.id},session)).status,401);
    await click('activity');
    await visible('stats .statsHead');
    await logout();
    // A canceled sheet leaves one-tap retry, with no password fields or re-prompt.
    const cancel=await page.evaluateOnNewDocument(()=>{
      Object.defineProperty(navigator.credentials,'get',{configurable:true,value:async()=>{
        throw new DOMException('Canceled','NotAllowedError')
      }});
    });
    await page.reload();
    await page.waitForFunction(()=>document.querySelector('#galleryStatus').textContent.includes('prompt closed'));
    assert.equal(await page.$('input'),null);
    await page.removeScriptToEvaluateOnNewDocument(cancel.identifier);
    await page.evaluate(()=>{delete navigator.credentials.get});
    await click('useKey');
    await visible('logout');
    await logout();
    await click('usePassword');
    assert.equal(await page.$eval('#secret',i=>i.value),'');
    await password();
    await click('keyList summary');
    page.once('dialog',d=>d.accept());
    await click('keyRows button');
    await page.waitForFunction(()=>document.querySelector('#keyStatus').textContent==='Passkey removed.');
    await logout();
    await click('useKey');
    await page.waitForFunction(()=>document.querySelector('#galleryStatus').textContent.includes('verify this passkey'));
    assert(await page.$eval('#desk',e=>e.hidden));
    // A missing WebAuthn bundle must not lock out the owner.
    await page.setRequestInterception(true);
    page.on('request',r=>r.url().endsWith('/admin/webauthn.js')?r.abort():r.continue());
    await page.reload();
    assert(await page.$eval('#useKey',e=>e.hidden));
    await page.type('#secret','local-review');
    await click('signin button');
    await visible('logout');
    assert(await page.$eval('#keys',e=>e.hidden));
    await logout(false);
    assert.deepEqual(errors,[]);
    console.log('Passed setup, automatic passkey sign-in, cancel and retry, stats, origin and replay checks, management permissions, sign-out, removal and password recovery.');
  }catch(e){
    console.error('Desk status:',await page.evaluate(()=>['galleryStatus','keyStatus'].map(id=>document.getElementById(id)?.textContent)),errors);
    throw e;
  }finally{await browser.close()}
}
run().catch(e=>{console.error(e);process.exitCode=1});

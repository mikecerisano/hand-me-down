// Build in a clean directory outside the checkout. Only allowlisted assets go to Vercel.
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '..');
const docs = path.join(root, 'docs');
const pocket = path.join(root, 'Workshop/Workshop-Desk-Pocket');
const web = path.join(pocket, 'Source/Web');
const bridge = path.join(root, 'Workshop/Workshop-Simulator/Bridge/Web');
const {catalog} = require(path.join(pocket, 'Source/review.cjs'));
const samples = catalog(path.join(pocket, 'Source/examples'));
const base = 'https://handmedown.camera';
const stage = path.resolve(process.argv[2] || '.');
if (!process.argv[2] || stage.startsWith(root) || !fs.statSync(stage).isDirectory() ||
    fs.readdirSync(stage).some(name => !['.gitignore','.vercel'].includes(name))) {
  throw Error('Pass an empty staging directory outside this checkout.');
}
const out=path.join(stage,'public');
fs.writeFileSync(path.join(stage,'starters.json'),JSON.stringify(samples.map(({id,recipe})=>({id:id.slice('workshop.'.length),recipe}))));
fs.mkdirSync(path.join(stage,'api'));
for(const file of ['package.json','package-lock.json','vercel.json','api/community.js','api/card.js','desk-auth.cjs']){
  fs.copyFileSync(path.join(__dirname,file),path.join(stage,file));
}
const read = (file, dir=__dirname) => fs.readFileSync(path.join(dir, file), 'utf8');
const write = (file, data) => {
  const target = path.join(out, file);
  fs.mkdirSync(path.dirname(target), {recursive:true});
  fs.writeFileSync(target, data);
};
function copy(dir, file, destination=file) {
  const src = path.join(dir,file);
  if (!fs.lstatSync(src).isFile()) throw Error('Expected file '+src);
  write(destination,fs.readFileSync(src));
}
const esc = value => value.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
function replaceOnce(text, from, to) {
  if (text.split(from).length !== 2) throw Error('Check source template for '+from);
  return text.replace(from, () => to);
}
const original = read('index.html',docs);
const gallery = original.slice(original.indexOf('<section id="cameras"'),original.indexOf('</main>'));
if (gallery.match(/<summary>/g)?.length !== 10) throw Error('Check original gallery');
for (const {1:file} of gallery.matchAll(/src="((?:examples|screenshots)\/[\w-]+\.jpg)"/g)) copy(docs,file);
for (const file of ['screenshots/drawer.jpg','social.jpg','icon/handmedown.png','icon/handmedown-dark.png',
  'fonts/bricolage-grotesque-latin-wght-normal.woff2','fonts/gochi-hand-latin-400-normal.woff2',
  'fonts/bricolagegrotesque-OFL.txt','fonts/gochihand-OFL.txt']) copy(docs,file);
for (const part of ['gumdrop','dial','screw','meter','play']) {
  copy(path.join(pocket,'Site/hand-me-down'),'workbench/'+part+'.webp');
}
write('site.css',read('site.css',docs)+'\n'+read('extras.css'));
for (const file of ['testflight-qr.svg','open.js','site.js','fallback.js','community.js','stats.js','visits.js','signin.js']) copy(__dirname,file);
const webauthn=path.resolve(path.dirname(require.resolve('@simplewebauthn/browser',{paths:[stage,__dirname]})),'..');
copy(webauthn,'dist/bundle/index.umd.min.js','admin/webauthn.js');
copy(webauthn,'LICENSE.md','admin/webauthn-license.txt');
const counter='<script defer src="/visits.js"></script>';
const nav = `<header class="mat"><nav class="wrap" aria-label="Main">
<a class="brand" href="/" aria-label="HandMeDown home"><picture>
<source media="(prefers-color-scheme: dark)" srcset="/icon/handmedown-dark.png">
<img src="/icon/handmedown.png" width="52" height="52" alt=""></picture>HandMeDown</a>
<a href="/collection/">Cameras</a><a class="join-bench" href="/workshop/">Workshop</a>
<a href="/community/">Gallery</a><a href="/support/">Support</a></nav>`;
const footer = `<footer id="privacy" class="mat"><div class="wrap"><div>
<h2>HandMeDown</h2><p>For people who miss their old cameras.</p></div>
<div class="links"><a href="/support/">Support</a><a href="/privacy/">Privacy</a>
<a href="https://github.com/mikecerisano/hand-me-down/blob/main/docs/CREDITS.md">Photo and sound credits</a>
<a href="https://github.com/mikecerisano/hand-me-down">GitHub</a></div></div></footer>`;
const invitation=require('./invitation.cjs');
// Shown only beside a mouse. A phone already has the button.
const scan='<span class="scan"><img src="/testflight-qr.svg" width="296" height="296" alt="QR code for the free TestFlight beta"><span>Point your iPhone here</span></span>';
const beta=(kind,label)=>`<div class="getBox"><p class="getIt"><a class="${kind}" href="${invitation}">${label} ↗</a>
<small>For iPhone and iPad with iOS 27 or later</small></p>${scan}</div>`;
const join=beta('make joinBeta','Try free on TestFlight');
const getApp=beta('getApp','Get the free beta on TestFlight');
// What someone sent a camera needs, in order: the app, this camera in it, or a try in the browser.
const takeHome=({open='',workshop='',recipe='',note=''}={})=>`<div class="takeHome">${beta('make joinBeta','Get the free beta on TestFlight')}
    <p class="onPhone">Already have HandMeDown? <a class="openCamera" href="${open}">Open this camera</a></p>
    <p class="onDesk">Already have HandMeDown? Open this page on your iPhone or iPad.</p>
    <p class="needsLatest" hidden>This camera needs the latest HandMeDown. If it won’t open, update the app.</p>
    <p id="didntOpen" role="status"></p>
    <a class="download tryWorkshop" href="${workshop}">Try in Workshop</a>
    <details class="more"><summary>Recipe file and older betas</summary>
    <a class="download recipeFile" download href="${recipe}">Download camera recipe</a>
    <p class="instructions">${note}</p></details></div>`;
const urls=[];
function metadata(route, title, description, image='/social.jpg') {
  if(route!='/admin/' && route!='/shared/') urls.push(base+route);
  return `<title>${esc(title)}</title>
<meta name="description" content="${esc(description)}">
${route==='/admin/'?'<meta name="robots" content="noindex,nofollow">':route==='/shared/'?'':'<link rel="canonical" href="'+base+route+'">'}
<link rel="icon" href="/icon/handmedown.png">
<link rel="apple-touch-icon" href="/icon/handmedown.png">
<meta name="theme-color" content="#103f37">
<meta property="og:type" content="website"><meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(description)}">
<meta property="og:url" content="${base+route}"><meta property="og:image" content="${base+image}">
<meta name="twitter:card" content="summary_large_image">`;
}
function page(route,title,summary,content,image) {
  const home=route==='/';
  const schema=home ? original.match(/<script type="application\/ld\+json">[\s\S]*?<\/script>/)[0]
    .replaceAll('https://mikecerisano.github.io/hand-me-down',base)
    .replace(/"description": "[^"]*"/, () => '"description": '+JSON.stringify(summary)) : '';
  write(route.slice(1)+'index.html',`<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
${metadata(route,title,summary,image)}${schema}
${home?`<meta name="google-site-verification" content="H_kbDGk4EuyYLEWyUp3GtltqTNHU_oN-WA-x8Zqo56o">
<meta name="msvalidate.01" content="2C1922C605A9347565E2BEC315AF7467">`:''}
<link rel="preload" as="font" type="font/woff2" crossorigin href="/fonts/bricolage-grotesque-latin-wght-normal.woff2">
<link rel="stylesheet" href="/site.css">
${route==='/admin/'?'':counter}
${home?'<script src="/fallback.js"></script><script defer src="/site.js"></script>':''}</head>
<body>${nav}${home?'':'</header><main class="wrap inner">'}${content}</main>${footer}</body></html>`);
}
page('/','HandMeDown Cameras | Vintage cameras for iPhone and iPad',
  'Shoot with 20 cameras in the free TestFlight beta. Flip through a drawer of prints or build your own camera in the browser.',
  replaceOnce(read('home.html'),'<!-- scan -->',scan)+replaceOnce(gallery,'</ul>',`</ul>
    <p class="allCameras"><a class="make" href="/collection/">Explore all 20 cameras →</a></p>`));
require('./collection.cjs')({page,copy,join});
page('/support/','Support · HandMeDown Cameras','Get help with the beta, original photos, camera recipes and the print drawer.',read('support.html'));
page('/privacy/','Privacy · HandMeDown Cameras','How HandMeDown handles your pictures, camera designs, location and feedback.',read('privacy.html'));
// Keep old example links working without listing them as community submissions.
for (const {id,recipe:p} of samples) {
  const slug=id.slice('workshop.'.length);
  const name=esc(p.name), url='/cameras/'+slug+'/', shot='/previews/'+slug;
  const description=[p.body,p.palette,p.frame].join(' · ');
  write('recipes/'+slug+'.json',JSON.stringify(p));
  page(url,p.name+' · HandMeDown Workshop','Try '+p.name+' in the Workshop or download its camera recipe for HandMeDown.',
    `<a class="back" href="/community/">← Camera gallery</a>
    <div class="showcase"><div class="pair"><img width="960" height="632" src="${shot}.webp" alt="${name} camera">
    <img class="proof" src="${shot}-print.webp" alt="Workshop pier scene photographed with this look"></div>
    <div><h1>${name}</h1><p>${description}</p><p class="credit">${p.by?'By '+esc(p.by):'HandMeDown starter camera'}</p>
    ${takeHome({open:'handmedown://camera/'+slug,workshop:'/workshop/#try='+slug,recipe:'/recipes/'+slug+'.json',
      note:'On an older beta, camera links won’t open. Download the recipe instead. In the app, open the print drawer and tap Camera Bag (just Bag on a narrow screen), then + Workshop. Tap Files, then Transfer, then Receive. Choose the recipe and tap Use this camera.'})}
    </div></div><script src="/open.js"></script>`, '/cards/'+slug+'.png');
}
const scripts=['layout','recipe','gallery','legacy','flare','look','body'].map(n=>'<script src="/workshop/'+n+'.js"></script>').join('')+'<script src="/community.js"></script>';
const status='<p id="galleryStatus" role="status"></p>';
page('/community/','Camera gallery · HandMeDown Workshop','Browse cameras made by the HandMeDown community and try them in the Workshop.',
  `<h1>Camera gallery</h1><p class="lead">Pick a camera or compare prints of the same scene.</p>${getApp}
  <div id="sortTools"></div>${status}
  <div id="noMatches" hidden><p>No cameras match that search.</p><button type="button">Clear search</button></div>
  <section id="fromMakers" hidden><h2>Community cameras</h2><p>Popularity counts app bag adds and download requests.</p><ul class="collection" id="makers"></ul></section>
  <section class="invite"><h2>Made one you love?</h2><p>In the <a href="/workshop/">Workshop</a>, choose Transfer, then Submit for review. <a href="/support/#review">How it works</a></p></section>${scripts}`);
page('/shared/','Community camera · HandMeDown Workshop','Try a community camera or take a copy with you.',
  `<a class="back" href="/community/">← Camera gallery</a>${status}<div class="showcase" id="communityCamera"></div>
  <template id="takeHome">${takeHome()}</template><div id="betaLink">${getApp}</div><script src="/open.js"></script>${scripts}`);
// The function supplies the metadata before any crawler runs JavaScript.
fs.writeFileSync(path.join(stage,'card-template.json'),JSON.stringify(read('shared/index.html',out)));
fs.unlinkSync(path.join(out,'shared/index.html'));
page('/admin/','Review desk · HandMeDown','Private Workshop review desk.',
  `<h1>Review desk</h1><section id="entry">
  <button id="useKey" type="button" hidden>Sign in with a passkey</button>
  <button id="usePassword" type="button" hidden>Use password instead</button>
  <form id="signin" name="login" method="post" autocomplete="on" hidden></form>
  <template id="passwordFields">
  <label for="username">Username</label>
  <input id="username" type="text" name="username" value="admin" autocomplete="username" autocapitalize="none" spellcheck="false" required>
  <label for="secret">Workshop password</label>
  <input id="secret" type="password" name="password" autocomplete="current-password" required>
  <button type="submit">Sign in with password</button></template></section>
  ${status}<section id="desk" hidden>
  <div class="deskTools"><div><button id="moderate" aria-pressed="true">Review</button><button id="activity" aria-pressed="false">Stats</button></div>
  <div><button id="refresh">Refresh</button><button id="logout">Sign out</button></div></div>
  <section id="keys" hidden>
    <button type="button" id="addKey">Set up a passkey</button>
    <span id="keyHint">Next time, use Touch ID, Face ID or your device lock.</span>
    <details id="keyList" hidden><summary>Manage passkeys</summary><div id="keyRows"></div></details>
    <p id="keyStatus" role="status"></p>
  </section>
  <div id="stats" hidden></div>
  <div id="moderation"><div id="filters"></div><div id="queue"></div></div></section>
  <script src="/admin/webauthn.js"></script><script src="/signin.js"></script><script src="/stats.js"></script>${scripts}`);
let editor=read('index.html',web);
editor=replaceOnce(editor,'<script src="editor.js">','<script src="adjustments.js"></script><script src="editor.js">');
editor=replaceOnce(editor,'<script src="bag.js">','<script src="gallery.js"></script><script src="bag.js">');
editor=replaceOnce(editor,"connect-src 'none'","connect-src 'self'");
editor=editor.replace('HandMeDown by Mike Cerisano. ','');
editor=replaceOnce(editor,'<button id="catalog">Workshop</button>','<button id="catalog">Gallery</button><button id="reviews">Reviews</button>');
editor=replaceOnce(editor,'<title>Camera Workshop · HandMeDown</title>',metadata('/workshop/','Camera Workshop · HandMeDown','Design a camera body, tune its film and send the recipe to your phone.'));
editor=replaceOnce(editor,'<img src="assets/handmedown.png" alt="">','<a href="/" aria-label="HandMeDown home"><img src="assets/handmedown.png" alt=""></a>');
editor=replaceOnce(editor,'</h1>',`</h1><a class="getBeta" target="_blank" rel="noopener noreferrer" href="${invitation}" title="For iPhone and iPad with iOS 27 or later" aria-label="Get HandMeDown free on TestFlight, for iPhone and iPad with iOS 27 or later (opens in a new tab)">TestFlight ↗</a>`);
editor=replaceOnce(editor,'Local prototype &amp; credits','Workshop &amp; credits');
editor=replaceOnce(editor,'There is no public submission or iOS installation in this prototype.',
  'Save a recipe file to keep your own copy. <a href="/support/#review">How to submit your design</a> · <a href="/privacy/">Privacy</a>');
editor=replaceOnce(editor,'See the two OFL licenses in the assets folder.',esc(['bricolagegrotesque','gochihand'].map(font=>read('assets/'+font+'-OFL.txt',web)).join('\n')));
const css=['style','roll','bag','parts','field','pocket'].map(name=>read(name+'.css',['bag','field'].includes(name)?bridge:web)).join('\n');
write('workshop/style.css',css+'\n'+read('editor.css'));
let assets=editor+css;
for(const {1:file} of editor.matchAll(/<script src="(\w+\.js)">/g)) {
  // Use the app's current geometry rules so the web builder also allows only one flash.
  let js=read(file,['adjustments.js','look.js','layout.js','recipe.js','gallery.js','bag.js'].includes(file) ? bridge : web);
  if(file==='parts.js') js=replaceOnce(js,'!Layout.repeated(kind)&&list.some(p=>p.kind===kind)','!Layout.available(list,kind)');
  if(file==='catalog.js') js='const approvedSamples='+JSON.stringify(samples).replaceAll('<','\\u003c')+';\n';
  if(file==='editor.js') {
    js=replaceOnce(js,' This prototype has no public submission service.','');
    js=replaceOnce(js,'function json(){return JSON.stringify(Recipe.check(model),null,2)}','function json(){return JSON.stringify(Recipe.check(model))}');
  }
  if(file==='body.js'){
    // Reuse the same body renderer on the server. Only trusted, bundled code goes here.
    fs.writeFileSync(path.join(stage,'surface.cjs'),
      'const Layout=require("./public/workshop/layout.js");\n'+
      'const document={createElement:()=>require("@napi-rs/canvas").createCanvas(1,1)};\n'+
      read('look.js',bridge).replace('require("./flare.js")','require("./public/workshop/flare.js")')+'\n'+
      js+'\nmodule.exports=(body,p,image)=>{const proof=document.createElement("canvas");'+
      'develop(proof,developSource(image,p.frame,360),p,false);Surface(body,p,proof)};\n');
  }
  write('workshop/'+file,js);
  assets+=js;
}
for (const file of new Set(assets.match(/assets\/[a-z0-9.-]+\.(?:woff2|png|jpg)/g))) copy(web,file,'workshop/'+file);
copy(__dirname,'review.js','workshop/review.js');
write('workshop/index.html',replaceOnce(editor,'</body>', '<script src="review.js"></script>'+counter+'</body>'));
write('robots.txt','User-agent: *\nAllow: /\nSitemap: '+base+'/sitemap.xml\n');
write('sitemap.xml','<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'+urls.map(url=>'<url><loc>'+url+'</loc></url>').join('\n')+'\n</urlset>\n');
console.log(urls.length,'pages,',samples.length,'reviewed recipes. Render the previews before deploying.');

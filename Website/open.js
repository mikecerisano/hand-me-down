// A phone without HandMeDown can't follow handmedown:// links, and Safari doesn't
// say what to do next. If this page is still in front shortly after the tap, say it.
(()=>{
  const help='Didn’t open? Get or update the beta with the button above. Then come back to this page and tap Open this camera again.';
  function watch(doc,win){
    let timer;
    // With a trackpad, an iPad says it is a Mac with a mouse. No Mac has a touch screen.
    const {platform='',maxTouchPoints=0}=win.navigator??{};
    if(maxTouchPoints>1&&/^(Mac|iPad)/.test(platform))doc.documentElement.classList.add('iPad');
    const say=text=>{const line=doc.getElementById('didntOpen');if(line)line.textContent=text};
    doc.addEventListener('click',e=>{
      if(!e.target.closest?.('a[href^="handmedown:"]'))return;
      win.clearTimeout(timer);
      say('');
      timer=win.setTimeout(()=>{if(doc.visibilityState==='visible')say(help)},1500);
    });
    // The app came to the front, so it did open.
    doc.addEventListener('visibilitychange',()=>{
      if(doc.visibilityState!=='hidden')return;
      win.clearTimeout(timer);
      say('');
    });
  }
  if(typeof module==='object')module.exports=watch;
  else watch(document,window);
})();

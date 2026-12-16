from pathlib import Path
import subprocess,tempfile,sys,re
root=Path(__file__).resolve().parent.parent
page=(root/'Web/Workshop.html').read_text()
tests=(root/'Tests/editor.js').read_text()
extra="""
window.addEventListener('load',async()=>{
 const check=(v,name)=>{if(!v)throw Error(name)}
 try{
  await document.fonts.ready
  $('addBag').click();$('bagOpen').click();
  check($('shelf').children.length===1,'private bag')
  $('catalog').click()
  check($('shelf').children.length===8,'catalogue')
  $('shelf').children[1].querySelectorAll('button')[2].click()
  $('mine').click()
  check($('shelf').children.length===2,'sample bag')
  $('shelf').children[0].querySelectorAll('button')[3].click()
  $('okChoice').click()
  check($('shelf').children.length===1,'remove')
  $('bagDone').click();$('rollOpen').click();
  for(let i=0;i<80&&!$('strip').lastChild?.querySelector('canvas')?.width;i++)await new Promise(r=>setTimeout(r,50))
  await new Promise(r=>setTimeout(r,800))
  check($('large').width===1000,'full print')
  check($('engines').lastElementChild.hidden,'no native button')
  check(document.documentElement.scrollWidth<=innerWidth,'overflow')
  check(innerWidth===390,"width"); parent.postMessage("PASS "+innerWidth,"*");
 }catch(e){parent.postMessage('FAIL '+e.message,'*')}
});
"""
with tempfile.TemporaryDirectory() as folder:
 tmp=Path(folder)
 for w,h,script in [(1240,880,tests),(390,844,extra)]:
  file=tmp/'test.html'
  file.write_text(page.replace('</body>','<script>'+script+'</script></body>'))
  if w<800:
   frame=tmp/'narrow.html'
   frame.write_text('<!doctype html><title>Run</title><style>body{margin:0}iframe{border:0;display:block}</style><iframe src="test.html" width="390" height="844"></iframe><script>onmessage=(e)=>document.title=e.data</script>')
   file=frame
  cmd=['/usr/bin/arch','-arm64','/Applications/Google Chrome.app/Contents/MacOS/Google Chrome','--headless','--disable-background-networking','--disable-sync','--no-first-run','--disable-extensions','--disable-gpu','--user-data-dir='+str(tmp/'profile'),'--window-size=%d,%d'%(w,h),'--virtual-time-budget=3500','--dump-dom','--screenshot='+str(root.parent/'Checks'/('browser-%s.png'%w)),file.as_uri()]
  result=subprocess.run(cmd,stdout=subprocess.PIPE,timeout=30,check=True)
  pattern=rb'id="result">([^<]+)<' if w>800 else rb'<title>([^<]+)<'
  status=re.search(pattern,result.stdout)
  print(w,status.group(1) if status else 'Missing result')
  assert status and status.group(1).startswith(b'PASS')

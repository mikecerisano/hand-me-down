from pathlib import Path
f=Path('Tests/touch.cjs').read_text()
head=f[:f.index(" await run('document.fonts.ready")].replace("},52000);","},105000);").replace('path.resolve(__dirname,"../Web/Workshop.html")','process.argv[2]?path.resolve(process.argv[2]):path.resolve(__dirname,"../Web/Workshop.html")')
head=head.replace('typeof source','document.readyState==="complete"&&typeof source')
tail=f[f.index("})().catch"):]
for name in ["perf","tablet","site"]:
 p=Path('Tests/'+name+'.cjs')
 p.write_text(head+Path('Tests/'+name+'.txt').read_text()+tail)

const fs=require('node:fs'), path=require('node:path'),assert=require('node:assert/strict');
const {catalog,sha}=require('../review.cjs');
const root=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'Workshop-check-'));
function put(file,data){fs.writeFileSync(path.join(root,file),JSON.stringify(data))}
const review=rows=>put('approved.json',rows);
const recipe=JSON.parse(fs.readFileSync(process.argv[2],'utf8'));
const entry={id:'workshop.blue-hour-35',revision:1,sha256:sha(JSON.stringify(recipe))};
try{
 put('blue-hour-35.json',recipe);
 review([]);assert.deepEqual(catalog(root),[]);
 review([entry]);assert.deepEqual(catalog(root),[{id:entry.id,revision:1,recipe}]);
 if(process.argv[3])fs.writeFileSync(process.argv[3],JSON.stringify(catalog(root)[0].recipe),{flag:"wx"});
 for(const change of [{id:"pink-compact"},{revision:0},{id:"workshop.unknown"},{sha256:"abcd"}]){
   review([{...entry,...change}]);assert.throws(()=>catalog(root));
 }
 review([entry,entry]);assert.throws(()=>catalog(root));
 put('blue-hour-35.json',{...recipe,grain:90});
 review([entry]);assert.throws(()=>catalog(root));
 const unsupported={...recipe,customCode:"not-supported"};
 put('blue-hour-35.json',unsupported);review([{...entry,sha256:sha(JSON.stringify(unsupported))}]);assert.throws(()=>catalog(root));
 console.log("PASS · private by default, explicitly listed recipe available, reserved IDs, duplicates, altered files and unsupported settings rejected")
}finally{for(const file of ['approved.json','blue-hour-35.json'])fs.unlinkSync(path.join(root,file));fs.rmdirSync(root)}

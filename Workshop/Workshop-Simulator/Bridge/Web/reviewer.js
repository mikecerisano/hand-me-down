const $=id=>document.getElementById(id);
let active,request=0;
function download(name,obj){
 const a=document.createElement("a");
 a.href=URL.createObjectURL(new Blob([JSON.stringify(obj,null,2)],{type:"application/json"}));
 a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(a.href),5000)
}
$("openReview").onclick=()=>$("candidate").click();
$("candidate").onchange=async function(){
 const file=this.files[0];this.value="";if(!file)return;
 const id=++request;
 active=null;$("reviewGrid").hidden=true;$("reason").value="";$("sendBack").disabled=true;
 $("status").textContent="Opening camera…";
 try{
  if(file.size>8192)throw Error("Choose a recipe up to 8 KB.");
  const data=await file.arrayBuffer();
  const p=Recipe.check(JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(data)));
  if(p.format.endsWith("-2"))throw Error("Upgrade this camera in Workshop first.");
  const photo=new Image();photo.src="assets/pier.png";await photo.decode();await document.fonts.ready;
  const digest=await crypto.subtle.digest("SHA-256",data);
  if(id!==request)return;
  const sha256=Array.from(new Uint8Array(digest),x=>x.toString(16).padStart(2,"0")).join("");
  develop($("resultPrint"),developSource(photo,p.frame),p,false);
  Surface($("art"),p,$("resultPrint"));
  $("title").textContent=p.name;
  $("maker").textContent=p.by?"By "+p.by:"No creator credit";
  $("summary").textContent=[p.body,p.finish,p.frame,p.palette,p.parts?p.parts.length+" parts":"Original body"].join(" · ");
  $("facts").textContent=JSON.stringify(p,null,2);
  $("handle").value=p.name.toLowerCase().replace(/[^a-z0-9]+/g,"-").replace(/^-|-$/g,"");
  $("revision").value=1;
  active={p,sha256};
  $("handle").oninput();$("reviewGrid").hidden=false;$("status").textContent=""
 }catch(e){if(id===request)$("status").textContent=e instanceof SyntaxError?"Choose a valid Workshop recipe.":e.message}
};
$("reason").oninput=()=>{$("sendBack").disabled=!active||!$("reason").value.trim()};
$("sendBack").onclick=()=>{
 const reason=$("reason").value.trim();
 if(!active||!reason)return;
 download("workshop-feedback.json",{format:"handmedown-return-1",reason,recipe:active.p})
};
$("handle").oninput=$("revision").oninput=()=>{
 const slug=$("handle").value,revision=$("revision").valueAsNumber;
 $("approve").disabled=!active||!/^[a-z][a-z0-9-]{1,55}$/.test(slug)||!Number.isSafeInteger(revision)||revision<1;
 $("approvalTip").textContent=$("approve").disabled?"Use a short ID beginning with a letter and a positive whole revision.":
   "Keep this exact file as "+slug+".json. Any change to the file requires another review."
};
$("approve").onclick=()=>{
 if(!active||$("approve").disabled)return;
 download($("handle").value+"-approval.json",{id:"workshop."+$("handle").value,revision:$("revision").valueAsNumber,sha256:active.sha256})
};

// Loaded only by the private review desk. The site series and the all-time
// gallery counters deliberately have different time bases.
function renderStats(root,{site,cameras},queue,preview){
  const el=(parent,tag,text='',cls='')=>{
    const node=document.createElement(tag);
    node.textContent=text;
    if(cls)node.className=cls;
    parent.append(node);
    return node;
  };
  const amount=n=>n.toLocaleString('en-US');
  const total=(rows,k)=>rows.reduce((n,r)=>n+r[k],0);
  const date=day=>new Date(day*86400000).toLocaleDateString('en-US',{month:'short',day:'numeric',timeZone:'UTC'});
  function heading(name){
    const header=el(root,'div','','statsHead');
    el(header,'h2',name);
    return header;
  }
  function choices(header,label,options,draw){
    const group=el(header,'div');
    group.setAttribute('role','group');
    group.setAttribute('aria-label',label);
    for(const [key,text] of options){
      const button=el(group,'button',text);
      button.type='button';
      button.onclick=()=>{
        for(const b of group.children)b.setAttribute('aria-pressed',String(b===button));
        draw(key);
      };
    }
    group.firstChild.click();
  }
  function metric(parent,label,value){
    const group=el(parent,'div');
    el(group,'dt',label);
    el(group,'dd',amount(value));
  }
  const web=heading('Website');
  const series=el(root,'section');
  if(!site)el(series,'p','Website counts are unavailable. Try Refresh.');
  else choices(web,'Website date range',[[7,'7 days'],[30,'30 days'],[1,'Today']],days=>{
    const rows=site.rows.filter(r=>r.day>site.day-days);
    series.replaceChildren();
    const summary=el(series,'dl','','statsSummary');
    metric(summary,'Visits',total(rows,'visits'));
    metric(summary,'Page views',total(rows,'views'));
    metric(summary,'TestFlight clicks',total(rows,'clicks'));
    const range=days===1?date(site.day):date(site.day-days+1)+' – '+date(site.day);
    el(series,'p',range+' UTC, including today. A visit starts in a new tab or after 30 minutes between page loads. Clicks open Apple’s invitation. Only Apple can confirm installs.','statNote');
    if(!rows.length){el(series,'p','No website activity recorded in this period.');return}
    if(days>1){
      const daily=Array.from({length:days},(_,i)=>{
        const day=site.day-days+1+i,group=rows.filter(r=>r.day===day);
        return {day,visits:total(group,'visits'),views:total(group,'views'),clicks:total(group,'clicks')};
      });
      const plot=el(series,'div','','trafficPlot');
      const max=Math.max(1,...daily.flatMap(r=>[r.visits,r.clicks]));
      for(const r of daily){
        const column=el(plot,'div');
        column.title=date(r.day)+' · '+r.visits+' visits · '+r.clicks+' TestFlight clicks';
        for(const key of ['visits','clicks'])el(column,'i').style.height=(100*r[key]/max)+'%';
      }
      plot.setAttribute('aria-hidden','true');
      const labels=el(series,'div','','dateLine');
      el(labels,'span',date(daily[0].day));
      const legend=el(labels,'span','','legend');
      el(legend,'span','Visits');
      el(legend,'span','TestFlight clicks');
      el(labels,'span',date(site.day));
      const detail=el(series,'details');
      el(detail,'summary','Daily counts');
      const table=el(detail,'table');
      const header=el(el(table,'thead'),'tr');
      for(const title of ['UTC','Visits','Views','Clicks'])el(header,'th',title).scope='col';
      const body=el(table,'tbody');
      for(const r of daily.reverse()){
        const tr=el(body,'tr');
        el(tr,'th',date(r.day)).scope='row';
        for(const k of ['visits','views','clicks'])el(tr,'td',amount(r[k]));
      }
    }
    const pages={home:'Home',collection:'Camera guide',support:'Support',workshop:'Workshop',gallery:'Gallery',starter:'Starter cameras',community:'Community cameras',privacy:'Privacy'};
    const table=el(series,'table');
    const header=el(el(table,'thead'),'tr');
    for(const title of ['Page','Views','TestFlight clicks'])el(header,'th',title).scope='col';
    const body=el(table,'tbody');
    for(const [id,name] of Object.entries(pages)){
      const group=rows.filter(r=>r.page===id);
      if(!group.length)continue;
      const tr=el(body,'tr');
      el(tr,'th',name).scope='row';
      el(tr,'td',amount(total(group,'views')));
      el(tr,'td',id!=='privacy'?amount(total(group,'clicks')):'—');
    }
  });
  const gallery=heading('Community cameras');
  if(!cameras){el(root,'p','Gallery counts are unavailable. Try Refresh.');return}
  if(!cameras.length){el(root,'p','Your first approved community camera will appear here. The eight starters are excluded.');return}
  const summary=el(root,'dl','','statsSummary');
  metric(summary,'Published',cameras.length);
  metric(summary,'App bag adds',total(cameras,'adds'));
  metric(summary,'Recipe requests',total(cameras,'downloads'));
  el(root,'p','All-time estimates for currently published designs. A bag add saves a camera in the app. A recipe request means someone tapped Download on the website.','statNote');
  const list=el(root,'ol','','cameraRanks'),more=el(root,'button','Show more');
  const recipes=new Map(queue.map(r=>[r.id,r.recipe]));
  let cleanups=[];
  const max=Math.max(1,...cameras.flatMap(r=>[r.adds,r.downloads]));
  function rank(sort){
    for(const dispose of cleanups)dispose();
    cleanups=[];
    list.replaceChildren();
    const ordered=cameras.slice().sort((a,b)=>b[sort]-a[sort]);
    const next=()=>{
      const start=list.children.length;
      for(const row of ordered.slice(start,start+10)){
        const li=el(list,'li');
        el(li,'span',String(list.children.length).padStart(2,'0'));
        const tile=el(li,'div','','statsCamera');
        const label=el(li,'div');
        const p=recipes.get(row.id);
        if(p){
          try{cleanups.push(preview(tile,Recipe.check(p)))}catch{}
        }
        const link=el(label,'a',p?.name||'View camera');
        link.href='/cameras/'+row.id+'/';
        link.target='_blank';link.rel='noopener';
        if(p?.by)el(label,'small','By '+p.by);
        const bars=el(li,'div');
        for(const [value,title] of [[row.adds,'Bag adds'],[row.downloads,'Recipe requests']]){
          const bar=el(bars,'div','','statsBar');
          el(bar,'i').style.width=100*value/max+'%';
          el(bar,'span',amount(value)).setAttribute('aria-label',title+' '+amount(value));
        }
      }
      more.hidden=list.children.length>=cameras.length;
    };
    more.onclick=next;
    next();
  }
  choices(gallery,'Rank cameras by',[['adds','Bag adds'],['downloads','Recipe requests']],rank);
  return ()=>cleanups.forEach(dispose=>dispose());
}

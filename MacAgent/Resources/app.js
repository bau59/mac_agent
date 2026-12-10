'use strict';
const byId = id => document.getElementById(id);
const buttons = [...document.querySelectorAll('nav button[data-page]')];
let workflowActive = false, workflowPolling = false, selectedRunID = '', runSummaries = [], selectedRunActive = false;
let workflowEditor = null, workflowLoadedSource = '';
let busy = false, snapshot = {running:false,windows:[]}, selected = null;
const el = (tag, text, className) => {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (className) node.className = className;
  return node;
};
const button = (text, action) => {
  const node = el('button', text);
  if(/^(Удалить|Закрыть|Отключить|Остановить|Стоп)(?:\s|$)/.test(text))node.classList.add('danger');
  node.addEventListener('click', action);
  return node;
};
function setTone(id,tone='neutral') {
  byId(id).dataset.tone=tone;
}
function status(message, error = false) {
  byId('status').textContent = message;
  byId('status').title = message;
  byId('status').classList.toggle('error', error);
}
async function rpc(action, parameters = {}) {
  const handler = window.webkit?.messageHandlers?.macAgent;
  if (!handler) throw new Error('Нативный API недоступен. Перезапустите MacAgent.');
  return await handler.postMessage({action, ...parameters});
}
function controls() {
  document.querySelectorAll('main button').forEach(b => { b.disabled = busy; });
  if(workflowActive){
    for(const node of document.querySelectorAll('#browser button,#sessions button,#services button,#studio button,#data button,#projects button,#prompts button,#historyResume,#parallelSave'))node.disabled=true;
  }
  for(const id of ['apiEditApply','apiEditRevoke'])byId(id).disabled=busy||byId(id).dataset.available!=='true';
  byId('workflowStop').disabled = !selectedRunActive;
  byId('simpleStop').disabled = !selectedRunActive;
  for(const node of document.querySelectorAll('[data-active-name]')){
    node.disabled=busy||runSummaries.some(r=>r.name===node.dataset.activeName&&['running','cancelling'].includes(r.state));
  }
  if (workflowEditor) {
    workflowEditor.setLocked(busy);
    if (workflowEditor.hasDraft()) {
      for (const id of ['workflowValidate','workflowSave','workflowRun']) byId(id).disabled=true;
    }
    let name='';try{name=JSON.parse(byId('workflowSource').value).name;}catch{}
    if(runSummaries.some(r=>r.name===name&&['running','cancelling'].includes(r.state))){byId('workflowSave').disabled=true;byId('workflowRun').disabled=true;}
    if(runSummaries.some(r=>r.name===byId('workflowSelect').value&&['running','cancelling'].includes(r.state)))byId('workflowDelete').disabled=true;
  }
  byId('execute').disabled = busy || workflowActive || !selected || !/^https?:\/\//i.test(selected.url);
}
async function work(task, message = 'Готово') {
  if (busy) return;
  busy = true;
  controls();
  status('Выполняется…');
  try { await task(); status(message); }
  catch (error) { status(String(error?.message || error), true); }
  finally { busy = false; controls(); }
}
function go(page) {
  for (const item of buttons) {
    const active = item.dataset.page === page;
    item.classList.toggle('active', active);
    if(active)item.setAttribute('aria-current','page');else item.removeAttribute('aria-current');
    byId(item.dataset.page).hidden = !active;
    if (active) byId('title').textContent = item.textContent.trim();
  }
  if (['browser','workflows','services','studio','projects','sessions','prompts','data'].includes(page)) byId('advancedNav').open=true;
  if (page === 'automations') refreshSimple().catch(e=>status(String(e?.message||e),true));
  if (page === 'projects') work(refreshProjects);
  if (page === 'home') {refreshMonitor().catch(e=>status(String(e?.message||e),true));pollWorkflow();}
  if (page === 'browser') work(refresh);
  if (page === 'sessions') work(refreshSessions);
  if (page === 'settings') {refreshParallelLimit().catch(e=>status(String(e?.message||e),true));refreshAPI(true).catch(e=>status(String(e?.message||e),true));refreshTunnel();refreshAutonomy(true).catch(e=>status(String(e?.message||e),true));}
  if (page === 'data') work(refreshData);
  if (page === 'prompts') work(refreshPrompts);
  if (page === 'studio') work(refreshStudio);
  if (page === 'services') work(refreshServices);
  if (page === 'scheduler') refreshScheduler(true).catch(e=>status(String(e?.message||e),true));
  if (page === 'history') refreshHistory().catch(e=>status(String(e?.message||e),true));
  if (page === 'workflows') { refreshWorkflowList().catch(e=>status(String(e),true)); pollWorkflow(); if(!byId('workflowAuthoring').hidden)refreshWorkflowDrafts().catch(e=>status(String(e?.message||e),true)); }
}
for (const item of buttons) item.addEventListener('click', () => go(item.dataset.page));
document.querySelectorAll('[data-go]').forEach(item => item.addEventListener('click', () => go(item.dataset.go)));
function choose(tab, windowID) {
  selected = {windowID, index:tab.index, url:tab.url, title:tab.title};
  renderBrowser();
}
function renderBrowser() {
  byId('browserState').textContent = snapshot.running ? 'Запущен · окон: ' + snapshot.windows.length : 'Не запущен';
  setTone('browserState',snapshot.running?'success':'neutral');
  const previousWindow = byId('targetWindow').value;
  byId('targetWindow').replaceChildren(new Option('Текущее окно', '0'));
  const root = byId('windows'); root.replaceChildren();
  if (selected && !snapshot.windows.some(w => w.id === selected.windowID && w.tabs.some(t => t.index === selected.index && t.url === selected.url))) selected = null;
  for (const w of snapshot.windows) {
    byId('targetWindow').append(new Option('Окно ' + w.id, String(w.id)));
    const block = el('div', undefined, 'window');
    block.append(el('h3', 'Окно ' + w.id + ' · вкладок: ' + w.tabs.length));
    for (const t of w.tabs) {
      const row = el('div', undefined, 'tab-row' + (selected?.windowID === w.id && selected.index === t.index && selected.url === t.url ? ' selected' : ''));
      const info = el('div', undefined, 'tab-info');
      info.append(el('strong', (t.index === w.activeIndex ? '● ' : '') + (t.title || 'Без названия')), el('small', t.url || 'Без адреса'));
      const actions = el('div', undefined, 'row-actions');
      const target = {windowID:w.id,index:t.index,url:t.url};
      actions.append(button('JS', () => choose(t, w.id)),
        button('Показать', () => work(async () => { snapshot = await rpc('tab.select', target); renderBrowser(); })),
        button('Закрыть', () => { if (confirm('Закрыть выбранную вкладку?')) work(async () => { snapshot = await rpc('tab.close', target); selected = null; renderBrowser(); }); }));
      row.append(info, actions); block.append(row);
    }
    root.append(block);
  }
  if (!snapshot.windows.length) root.append(el('p', 'Нет открытых окон.'));
  if ([...byId('targetWindow').options].some(o => o.value === previousWindow)) byId('targetWindow').value = previousWindow;
  byId('selectedTab').textContent = selected ? 'Окно ' + selected.windowID + ', вкладка ' + selected.index + ' · ' + (selected.url || 'Без адреса') : 'Выберите вкладку кнопкой JS.';
  controls();
}
async function refresh() { snapshot = await rpc('browser.list'); renderBrowser(); }
byId('launch').addEventListener('click', () => work(async () => { snapshot = await rpc('browser.launch'); renderBrowser(); }));
byId('refresh').addEventListener('click', () => work(refresh));
byId('openTab').addEventListener('click', () => work(async () => {
  snapshot = await rpc('tab.open', {url:byId('newURL').value.trim(),windowID:Number(byId('targetWindow').value)});
  byId('newURL').value = ''; renderBrowser();
}));
byId('execute').addEventListener('click', () => {
  if (!selected || !confirm('Выполнить введённый JavaScript в выбранной вкладке Safari?')) return;
  work(async () => {
    byId('result').textContent = 'Выполняется…';
    try {
      const reply = await rpc('js.execute', {...selected,source:byId('source').value});
      byId('result').textContent = JSON.stringify(reply.value, null, 2);
    } catch (error) {
      byId('result').textContent = String(error?.message || error); throw error;
    }
  });
});
byId('clearResult').addEventListener('click', () => { byId('result').textContent = 'Нет результата'; });
async function refreshSessions() {
  const values = await rpc('session.list');
  const root = byId('sessionList'); root.replaceChildren();
  if (!values.length) root.append(el('p','Нет сохранённых сессий.'));
  for (const s of values) {
    const row = el('div',undefined,'session-row');
    const info = el('div',undefined,'tab-info');
    const count = s.windows.reduce((sum,w) => sum + w.urls.length,0);
    info.append(el('strong',s.name),el('small','Окон: '+s.windows.length+' · вкладок: '+count));
    const actions = el('div',undefined,'row-actions');
    actions.append(button('Восстановить', () => {
      if (confirm('Открыть '+count+' вкладок в новых окнах Safari? Текущие окна сохранятся.')) work(async () => {
        const reply = await rpc('session.restore',{id:s.id}); byId('status').textContent = 'Открыто вкладок: '+reply.opened;
      },'Сессия восстановлена');
    }),button('Удалить', () => {
      if (confirm('Удалить сохранённую сессию? Вкладки Safari не изменятся.')) work(async () => { await rpc('session.delete',{id:s.id}); await refreshSessions(); });
    }));
    row.append(info,actions); root.append(row);
  }
  controls();
}
byId('refreshSessions').addEventListener('click', () => work(refreshSessions));
byId('saveSession').addEventListener('click', () => {
  if (!confirm('Сохранить URL всех доступных HTTP(S)-вкладок локально?')) return;
  work(async () => { await rpc('session.save',{name:byId('sessionName').value}); byId('sessionName').value=''; await refreshSessions(); },'Сессия сохранена');
});
controls();

const exampleWorkflow = {
  version:1,name:'Пример передачи результата',steps:[
    {type:'tab.open',tab:'a',url:'https://example.com/'},
    {type:'wait.ready',tab:'a',timeout:30},
    {type:'js.execute',tab:'a',source:'return document.title;',saveAs:'title'},
    {type:'tab.open',tab:'b',url:'https://example.org/'},
    {type:'wait.ready',tab:'b',timeout:30},
    {type:'js.execute',tab:'b',inputs:{title:'title'},source:'return {sourceTitle:input.title,destination:location.href};',saveAs:'result'},
    {type:'log',message:'Результат передан во вторую вкладку'}
  ]
};
let savedWorkflows = {};
byId('workflowSource').value = JSON.stringify(exampleWorkflow,null,2);
workflowLoadedSource=byId('workflowSource').value;
workflowEditor=WorkflowEditor.mount({
  source:byId('workflowSource'),
  onChange:()=>{if(workflowEditor)controls();},
  onError:message=>status(message,true),
  pickFiles:()=>rpc('attachment.pick')
});
controls();
function replaceWorkflow(raw) {
  if(busy||!workflowEditor.canReplace())return false;
  if(byId('workflowSource').value!==workflowLoadedSource && !confirm('Несохранённые изменения сценария будут потеряны. Продолжить?'))return false;
  workflowEditor.load(raw);
  workflowLoadedSource=raw;
  return true;
}
async function refreshWorkflowList() {
  savedWorkflows = await rpc('workflow.list');
  const select = byId('workflowSelect'), selectedName = select.value;
  select.replaceChildren(new Option('Выбрать сохранённый',''));
  for (const name of Object.keys(savedWorkflows).sort()) select.append(new Option(name,name));
  const matching=Object.keys(savedWorkflows).find(name=>savedWorkflows[name]===workflowLoadedSource);
  if(matching)select.value=matching;
  else if (Object.hasOwn(savedWorkflows,selectedName)) select.value = selectedName;
  const child=byId('workflowChildSelect'),previous=child.value;
  child.replaceChildren(new Option('Выберите модуль',''));
  for(const name of Object.keys(savedWorkflows).sort())child.append(new Option(name,name));
  if(Object.hasOwn(savedWorkflows,previous))child.value=previous;
}
byId('workflowSelect').addEventListener('change',()=>{
  const select=byId('workflowSelect'), chosen=select.value;
  if (Object.hasOwn(savedWorkflows,chosen)) {
    if(!replaceWorkflow(savedWorkflows[chosen])) {
      const previous=Object.keys(savedWorkflows).find(k=>savedWorkflows[k]===workflowLoadedSource);
      select.value=previous||'';
    }
  }
});
byId('workflowNew').addEventListener('click',()=>{
  if(replaceWorkflow(JSON.stringify(exampleWorkflow,null,2))) byId('workflowSelect').value='';
});
byId('workflowBlank').addEventListener('click',()=>{
  if(replaceWorkflow(JSON.stringify({version:1,name:'Новый сценарий',steps:[]},null,2))) byId('workflowSelect').value='';
});
byId('workflowAuthoringToggle').addEventListener('click',()=>{
  const panel=byId('workflowAuthoring');panel.hidden=!panel.hidden;
  if(!panel.hidden)refreshWorkflowDrafts().catch(e=>status(String(e?.message||e),true));
});
byId('workflowAuthoringCopy').addEventListener('click',()=>work(()=>rpc('workflow.authoring.copy'),'AI-промпт скопирован'));
async function openImportedWorkflow(value){
  if(busy)return false;
  let raw;
  busy=true;controls();
  try{
    raw=WorkflowEditor.normalizeImport(value);
    await rpc('workflow.validate',{source:raw});
  }catch(e){status(String(e?.message||e),true);return false;}
  finally{busy=false;controls();}
  if(!replaceWorkflow(raw)){status('Открытие отменено');return false;}
  workflowLoadedSource=''; // The imported JSON is an unsaved draft, not a saved baseline.
  byId('workflowSelect').value='';
  byId('workflowAuthoring').hidden=true;
  status('Черновик открыт. Проверьте и сохраните сценарий.');
  return true;
}
byId('workflowImport').addEventListener('click',async()=>{
  if(await openImportedWorkflow(byId('workflowImportSource').value))byId('workflowImportSource').value='';
});
async function refreshWorkflowDrafts(){
  const rows=await rpc('api.drafts.list'),root=byId('workflowDraftList');
  root.replaceChildren();
  for(const row of rows){
    const line=el('div',undefined,'toolbar');
    line.append(el('strong',row.name),button('Открыть JSON',async()=>{
      try{const source=await rpc('api.drafts.get',{id:row.id});await openImportedWorkflow(source);}
      catch(e){status(String(e?.message||e),true);}
    }),button('Удалить',()=>{if(confirm('Удалить только входящий черновик?'))work(async()=>{
      await rpc('api.drafts.delete',{id:row.id});await refreshWorkflowDrafts();
    });}));
    root.append(line);
  }
  if(!rows.length)root.append(el('p','Нет входящих черновиков.'));
  controls();
}
byId('workflowDraftRefresh').addEventListener('click',()=>work(refreshWorkflowDrafts));
byId('workflowValidate').addEventListener('click',()=>work(async()=>{
  if(workflowEditor.hasDraft())throw new Error('Примените параметры блока.');
  await rpc('workflow.validate',{source:byId('workflowSource').value});
},'JSON сценария проверен'));
byId('workflowSave').addEventListener('click',()=>work(async()=>{
  const source=byId('workflowSource').value, name=JSON.parse(source).name;
  const current=await rpc('workflow.list');
  if(byId('workflowSelect').value===name && current[name]!==workflowLoadedSource)throw new Error('Сценарий изменён после открытия. Загрузите актуальную версию.');
  if (Object.hasOwn(current,name) && !confirm('Перезаписать сценарий '+name+'?')) return;
  if(workflowEditor.hasDraft())throw new Error('Примените параметры блока.');
  await rpc('workflow.save',{source,expectedSource:Object.hasOwn(current,name)?current[name]:null}); workflowLoadedSource=source; await refreshWorkflowList(); byId('workflowSelect').value=name;
},'Сценарий сохранён'));
byId('workflowDelete').addEventListener('click',()=>work(async()=>{
  const name=byId('workflowSelect').value;
  if (!name || !confirm('Удалить сохранённый сценарий?')) return;
  await rpc('workflow.delete',{name}); await refreshWorkflowList();
}));
function renderWorkflow(run) {
  runSummaries=Array.isArray(run.runs)?run.runs:[];
  selectedRunID=run.id||'';
  selectedRunActive=['running','cancelling'].includes(run.state);
  workflowActive=(run.activeCount??0)>0;
  renderRunChoices(run);
  byId('workflowStatus').textContent = run.state+taskLabel(run)+(run.workspace?.windowID?' · окно Safari #'+run.workspace.windowID:'')+' · блоков: '+run.executed+(run.callStack?.length?' · '+run.callStack.join(' → '):'')+(run.step?' · '+run.step+' '+run.phase:'')+(run.error?' · '+run.error:'')+(run.storageError?' · Ошибка журнала: '+run.storageError:'');
  byId('workflowLog').textContent=run.log.join('\n')||'Нет событий';
  byId('workflowVars').textContent=JSON.stringify(run.variables,null,2);
  renderSimpleEvents(run);
  const result=run.variables?.result;
  const show=!selectedRunActive&&result!==undefined&&(run.variables?.resultKey||Array.isArray(result?.records));
  byId('taskResultPanel').hidden=!show;
  if(show){byId('taskResultMeta').textContent=run.name+(run.taskOutcome==='succeeded'?' · завершено':' · неполный результат')+(run.variables?.resultKey?' · сохранено в хранилище':'');byId('taskResultText').textContent=typeof result==='string'?result:JSON.stringify(result,null,2);}
  byId('workflowSource').readOnly=false;
  byId('workflowSelect').disabled=false;
  controls();
}
function renderRunChoices(run){
  const summary=runSummaries.map(r=>[r.id,r.name,r.state]);
  for(const id of ['activeRunSelect','workflowRunSelect']){
    const select=byId(id),key=JSON.stringify(summary);
    if(select.dataset.signature!==key){
      select.replaceChildren(...(summary.length?summary.map(([id,name,state])=>new Option(name+' · '+state,id)):[new Option('Нет запусков','')]));
      select.dataset.signature=key;
    }
    select.value=selectedRunID;
  }
  byId('activeRunCount').textContent='Активно: '+(run.activeCount??0)+' / '+(run.parallelLimit??4);
  const active=runSummaries.filter(r=>['running','cancelling'].includes(r.state)),root=byId('activeRunList');
  const signature=JSON.stringify(active.map(r=>[r.id,r.name,r.state,r.executed,r.step,r.phase,r.workspace?.windowID]));
  if(root.dataset.signature!==signature){
    root.replaceChildren();root.dataset.signature=signature;
    for(const r of active){
      const row=el('div',undefined,'session-row'),info=el('div',undefined,'tab-info');
      info.append(el('strong',r.name),el('small',(r.state==='cancelling'?'Остановка':'Выполняется')+' · блоков: '+r.executed+(r.step?' · '+r.step:'')+(r.workspace?.windowID?' · окно Safari #'+r.workspace.windowID:'')));
      const actions=el('div',undefined,'row-actions');
      actions.append(button('Журнал',()=>{selectedRunID=r.id;pollWorkflow();}),button('Остановить',async()=>{if(!confirm('Остановить «'+r.name+'»? Остальные задачи продолжат работу.'))return;try{renderWorkflow(await rpc('workflow.stop',{id:r.id}));}catch(e){status(String(e?.message||e),true);}}));
      row.append(info,actions);root.append(row);
    }
    if(!active.length)root.append(el('p','Нет активных запусков.','muted'));
  }
}
for(const id of ['activeRunSelect','workflowRunSelect'])byId(id).addEventListener('change',()=>{
  selectedRunID=byId(id).value;pollWorkflow();
});
async function pollWorkflow() {
  if (workflowPolling) return;
  workflowPolling=true;
  const requested=selectedRunID;
  try { const run=await rpc('workflow.status',requested?{id:requested}:{});if(requested===selectedRunID)renderWorkflow(run); }
  catch(e) { status(String(e?.message||e),true); }
  finally { workflowPolling=false; }
}
byId('workflowRun').addEventListener('click',async()=>{
  if (busy || workflowEditor.hasDraft() || !confirm('Запустить этот сценарий в Safari? Операции могут изменить страницы.')) return;
  busy=true; controls();
  try { renderWorkflow(await rpc('workflow.start',{source:byId('workflowSource').value})); }
  catch(e) { status(String(e?.message||e),true); }
  finally { busy=false; controls(); }
});
byId('workflowStop').addEventListener('click',async()=>{
  try { if(selectedRunID)renderWorkflow(await rpc('workflow.stop',{id:selectedRunID})); }
  catch(e) { status(String(e?.message||e),true); }
});
setInterval(()=>{ if(workflowActive || !byId('workflows').hidden || !byId('home').hidden || !byId('automations').hidden) pollWorkflow(); },750);

let savedServices=[];
let loadedService='';
function serviceTemplate(id,name,startURL) {
  return JSON.stringify({id,name,startURL,
    inspect:"throw new Error('Настройте inspect по фактическому DOM сервиса');",
    send:"throw new Error('Настройте send по фактическому DOM сервиса');"},null,2);
}
function setService(raw) {
  const box=byId('serviceSource');
  if(box.value!==loadedService && !confirm('Отменить несохранённые изменения профиля?'))return false;
  box.value=raw;loadedService=raw;return true;
}
async function refreshServices() {
  savedServices=await rpc('service.list');
  const select=byId('serviceSelect'), prev=select.value;
  select.replaceChildren(new Option('Выбрать профиль',''));
  for(const s of savedServices)select.append(new Option(s.name+' · '+s.id,s.id));
  if(savedServices.some(s=>s.id===prev))select.value=prev;
}
byId('serviceSelect').addEventListener('change',()=>{
  const select=byId('serviceSelect'), value=savedServices.find(s=>s.id===select.value);
  if(value&&!setService(JSON.stringify(value,null,2))) {
    try{select.value=JSON.parse(loadedService).id;}catch{select.value='';}
  }
});
byId('serviceGemini').addEventListener('click',()=>work(async()=>{
  await refreshServices();const value=savedServices.find(s=>s.id==='gemini');
  if(!value)throw Error('Встроенный адаптер Gemini не найден.');
  if(setService(JSON.stringify(value,null,2)))byId('serviceSelect').value='gemini';
},'Профиль Gemini открыт'));
byId('serviceDeepSeek').addEventListener('click',()=>work(async()=>{
  await refreshServices();const value=savedServices.find(s=>s.id==='deepseek');
  if(!value)throw Error('Встроенный адаптер DeepSeek не найден.');
  if(setService(JSON.stringify(value,null,2)))byId('serviceSelect').value='deepseek';
},'Профиль DeepSeek открыт'));
byId('serviceSave').addEventListener('click',()=>work(async()=>{
  const raw=byId('serviceSource').value, parsed=JSON.parse(raw);
  if(savedServices.some(s=>s.id===parsed.id)&&!confirm('Перезаписать профиль '+parsed.id+'?'))return;
  await rpc('service.save',{source:raw});loadedService=raw;await refreshServices();byId('serviceSelect').value=parsed.id;
},'Профиль сохранён (структура проверена, DOM не проверен)'));
byId('serviceDelete').addEventListener('click',()=>work(async()=>{
  const id=byId('serviceSelect').value;
  if(!id||!confirm('Удалить профиль '+id+'?'))return;
  await rpc('service.delete',{id});await refreshServices();
}));

let historySelected='';
const taskLabels={succeeded:'Задача подтверждена',failed:'Задача не выполнена',unverified:'Результат не подтверждён'};
function taskLabel(run){return run.state==='completed'?' · '+(taskLabels[run.taskOutcome]||taskLabels.unverified):'';}
const historyLabels={running:'Выполняется',cancelling:'Останавливается',completed:'Завершён',failed:'Ошибка',cancelled:'Остановлен',interrupted:'Прерван',unreadable:'Не читается'};
function historyDate(value){return typeof value==='number'?new Date(value*1000).toLocaleString('ru-RU'):'—';}
async function refreshHistory(){
  const rows=await rpc('history.list'), root=byId('historyList');
  root.replaceChildren();
  if(!rows.length)root.append(el('p','Запусков пока нет.'));
  for(const record of rows){
    const row=el('div',undefined,'session-row'), info=el('div',undefined,'tab-info');
    info.append(el('strong',record.name||record.id),el('small',(historyLabels[record.state]||record.state)+taskLabel(record)+' · '+historyDate(record.startedAt)+' · блоков: '+(record.executed??0)));
    row.append(info,button('Открыть',()=>showHistory(record.id).catch(e=>status(String(e?.message||e),true))));
    root.append(row);
  }
  if(historySelected && !rows.some(r=>r.id===historySelected)){historySelected='';byId('historyDetail').hidden=true;}
  controls();
}
async function showHistory(id){
  const r=await rpc('history.get',{id});historySelected=id;
  byId('historyDetail').hidden=false;
  byId('historyResume').hidden=!r.canResume;
  byId('historyRecovery').textContent=r.canResume?'Доступно продолжение после подтверждённого шага. Проверьте фактическое состояние внешних сервисов.':(r.state==='interrupted'?r.resumeReason||'Восстановление недоступно.':'');
  byId('historyFrames').textContent=JSON.stringify(r.callFrames||[],null,2);
  byId('historyDiagnostic').textContent=JSON.stringify(r.diagnostic||{},null,2);
  byId('historyRepair').hidden=!r.diagnostic?.repairSuggested;
  byId('historyTitle').textContent=r.name;
  byId('historyMeta').textContent=(historyLabels[r.state]||r.state)+taskLabel(r)+' · '+historyDate(r.startedAt)+' · '+r.id;
  byId('historyPhase').textContent=[r.step,r.stepType,r.phase,r.error,r.storageError].filter(Boolean).join('\n')||'—';
  const list=byId('historyResponses');list.replaceChildren();
  for(const response of r.responses||[]){
    const detail=el('details'), summary=el('summary',response.service+' · '+response.tab+' · '+response.step+' · '+historyDate(response.receivedAt));
    detail.append(summary,el('pre',response.text));list.append(detail);
  }
  if(!list.children.length)list.append(el('p','Нет сохранённых ответов.'));
  byId('historyVariables').textContent=JSON.stringify(r.variables||{},null,2);
  byId('historyLog').textContent=(r.log||[]).join('\n');
  byId('historyPlan').textContent=r.plan||'';
  controls();
}
byId('historyRefresh').addEventListener('click',()=>refreshHistory().catch(e=>status(String(e?.message||e),true)));
byId('historyDelete').addEventListener('click',()=>work(async()=>{
  if(!historySelected||!confirm('Удалить запись запуска и сохранённые отчёты?'))return;
  await rpc('history.delete',{id:historySelected});historySelected='';byId('historyDetail').hidden=true;await refreshHistory();
}));

let schedulerWorkflows={}, schedulerBusy=false;
function schedulerDate(t){return typeof t==='number'?new Date(t*1000).toLocaleString('ru-RU'):'—';}
async function refreshScheduler(loadWorkflows=false){
  if(loadWorkflows){
    schedulerWorkflows=await rpc('workflow.list');
    const select=byId('schedulerWorkflow'),old=select.value;
    select.replaceChildren(new Option('Выберите сценарий',''));
    for(const name of Object.keys(schedulerWorkflows).sort())select.append(new Option(name,name));
    if(Object.hasOwn(schedulerWorkflows,old))select.value=old;
    for(const id of ["eventFrom","eventTarget"]){const list=byId(id),prev=list.value;list.replaceChildren(new Option("Выберите сценарий",""));for(const name of Object.keys(schedulerWorkflows).sort())list.append(new Option(name,name));if(Object.hasOwn(schedulerWorkflows,prev))list.value=prev;}
  }
  const s=await rpc('scheduler.status');
  byId('schedulerState').textContent=s.enabled?'Включён':'Приостановлен';
  setTone('schedulerState',s.fault?'danger':s.enabled?'success':'neutral');
  byId('schedulerNote').textContent=[s.note,s.fault].filter(Boolean).join(' · ');
  const root=byId('schedulerSchedules');root.replaceChildren();
  for(const item of s.schedules){
    const row=el('div',undefined,'session-row'),info=el('div',undefined,'tab-info');
    const rule=item.rule.kind==='interval'?'Каждые '+item.rule.seconds/60+' мин.':'Ежедневно '+String(item.rule.hour).padStart(2,'0')+':'+String(item.rule.minute).padStart(2,'0');
    info.append(el('strong',item.name),el('small',(item.enabled?'Включено':'Выключено')+' · '+rule+' · '+(item.enabled?schedulerDate(item.nextAt):'—')+' · Ошибка: '+(item.continueOnError?'продолжить очередь':'остановить очередь')));
    row.append(info,button(item.enabled?'Выключить':'Включить',()=>{
      if(!item.enabled&&!confirm('Разрешить автоматический запуск сохранённой версии сценария?'))return;
      schedulerAction('scheduler.toggle',{id:item.id,enabled:!item.enabled});
    }),button('Удалить',()=>{if(confirm('Удалить расписание и его ожидающие задания?'))schedulerAction('scheduler.delete',{id:item.id});}));
    root.append(row);
  }
  if(!root.children.length)root.append(el('p','Нет расписаний.'));
  const eventList=byId('eventList');eventList.replaceChildren();
  const labels={completed:'Успех',failed:'Ошибка',cancelled:'Остановка'};
  for(const item of s.events||[]){
    const row=el('div',undefined,'session-row'),info=el('div',undefined,'tab-info');
    info.append(el('strong',item.from+' → '+item.target),el('small',(labels[item.outcome]||item.outcome)+' · '+(item.enabled?'Включено':'Выключено')));
    row.append(info,button(item.enabled?'Выключить':'Включить',()=>{
      if(!item.enabled&&!confirm('Разрешить постановку целевого сценария в очередь по этому событию?'))return;
      schedulerAction('event.toggle',{id:item.id,enabled:!item.enabled});
    }),button('Удалить',()=>{if(confirm('Удалить правило и его ожидающие задания?'))schedulerAction('event.delete',{id:item.id});}));
    eventList.append(row);
  }
  if(!eventList.children.length)eventList.append(el('p','Нет событийных правил.'));
  const queue=byId('schedulerQueue');queue.replaceChildren();
  for(const item of s.queue){
    const row=el('div',undefined,'session-row'),info=el('div',undefined,'tab-info');
    info.append(el('strong',item.name),el('small',(item.origin==='event'?'Событие':item.scheduled?'Расписание':'Ручная очередь')+' · '+schedulerDate(item.queuedAt)+' · Ошибка: '+(item.continueOnError?'продолжить очередь':'остановить очередь')));
    row.append(info,button('Запустить',()=>{
      if(confirm('Запустить «'+item.name+'» сейчас?'))schedulerAction('scheduler.startQueued',{id:item.id});
    }),button('Убрать',()=>schedulerAction('scheduler.remove',{id:item.id})));queue.append(row);
  }
  if(!queue.children.length)queue.append(el('p','Очередь пуста.'));
  const active=s.activeRuns??(s.active?[s.active]:[]);
  byId('schedulerActive').textContent=active.length?'Выполняется ('+active.length+'/'+(s.parallelLimit??4)+'): '+active.map(x=>x.name).join(' · '):'Нет активного задания';
  byId('schedulerLast').textContent=s.last?['Последний запуск: '+s.last.name,s.last.state,s.last.error,schedulerDate(s.last.at)].filter(Boolean).join(' · '):'';
  controls();
}
async function schedulerAction(action,params={}){
  if(schedulerBusy)return;schedulerBusy=true;
  try{await rpc(action,params);await refreshScheduler();status('Готово');}
  catch(e){status(String(e?.message||e),true);}
  finally{schedulerBusy=false;}
}
function schedulerSource(){
  const name=byId('schedulerWorkflow').value;
  if(!Object.hasOwn(schedulerWorkflows,name))throw new Error('Выберите сохранённый сценарий.');
  return schedulerWorkflows[name];
}
byId('schedulerKind').addEventListener('change',()=>{
  const daily=byId('schedulerKind').value==='daily';
  byId('schedulerIntervalLabel').hidden=daily;byId('schedulerTimeLabel').hidden=!daily;
});
byId('schedulerEnable').addEventListener('click',()=>{if(confirm('Включить автоматический запуск разрешённых расписаний и ручной очереди?'))schedulerAction('scheduler.enabled',{enabled:true});});
byId('schedulerPause').addEventListener('click',()=>schedulerAction('scheduler.enabled',{enabled:false}));
byId('schedulerRefresh').addEventListener('click',()=>refreshScheduler(true).catch(e=>status(String(e?.message||e),true)));
byId('schedulerAdd').addEventListener('click',()=>{
  try{
    const source=schedulerSource(),kind=byId('schedulerKind').value,continueOnError=byId('schedulerContinueOnError').checked;
    if(kind==='interval'){
      const minutes=Number(byId('schedulerMinutes').value);
      if(!Number.isInteger(minutes)||minutes<1||minutes>43200)throw new Error('Интервал: 1–43200 минут.');
      schedulerAction('scheduler.add',{source,kind,seconds:minutes*60,continueOnError});
    }else{
      const [hour,minute]=byId('schedulerTime').value.split(':').map(Number);
      if(!Number.isInteger(hour)||!Number.isInteger(minute))throw new Error('Укажите время.');
      schedulerAction('scheduler.add',{source,kind,hour,minute,continueOnError});
    }
  }catch(e){status(String(e?.message||e),true);}
});
byId('schedulerEnqueue').addEventListener('click',()=>{
  try{const source=schedulerSource(),continueOnError=byId('schedulerContinueOnError').checked;if(confirm('Добавить сохранённую версию сценария в очередь?'))schedulerAction('scheduler.enqueue',{source,continueOnError});}
  catch(e){status(String(e?.message||e),true);}
});
setInterval(()=>{
  if(!byId('scheduler').hidden&&!schedulerBusy)refreshScheduler().catch(e=>status(String(e?.message||e),true));
  // Scheduled runs can start even when the editor is not selected.
  if(byId('workflows').hidden&&!workflowActive)pollWorkflow();
},2500);

byId('eventAdd').addEventListener('click',()=>{
  try{
    const from=byId('eventFrom').value,target=byId('eventTarget').value,outcome=byId('eventOutcome').value;
    if(!Object.hasOwn(schedulerWorkflows,from)||!Object.hasOwn(schedulerWorkflows,target))throw new Error('Выберите два сохранённых сценария.');
    if(from===target)throw new Error('Сценарии должны различаться.');
    schedulerAction('event.add',{from,outcome,source:schedulerWorkflows[target]});
  }catch(e){status(String(e?.message||e),true);}
});

let apiEnabled=false;
async function refreshParallelLimit(){
  const s=await rpc('scheduler.status');byId('parallelLimit').value=String(s.parallelLimit??4);
}
byId('parallelSave').addEventListener('click',()=>work(async()=>{
  await rpc('scheduler.parallelLimit',{limit:Number(byId('parallelLimit').value)});await refreshParallelLimit();await pollWorkflow();
},'Число параллельных запусков сохранено'));
async function refreshAPI(reload=false){
  const s=await rpc('api.status');
  apiEnabled=s.enabled;
  const root=byId('apiWorkflowChoices');
  if(reload){
    const workflows=await rpc('workflow.list');
    root.replaceChildren();
    for(const name of Object.keys(workflows).sort()){
      const label=el('label'),input=el('input');input.type='checkbox';input.value=name;
      input.checked=s.workflows.includes(name);label.append(input,document.createTextNode(' '+name));root.append(label);
    }
    if(!root.children.length)root.append(el('p','Нет сохранённых сценариев.'));
    byId('apiReports').checked=s.reports;
  }
  for(const input of root.querySelectorAll('input'))input.disabled=s.enabled;
  byId('apiReports').disabled=s.enabled;
  renderEditChoices(s,reload);
  setTone('apiState',s.enabled?'success':'neutral');
  setTone('apiDraftState',s.draftsEnabled?'success':'neutral');
  byId('apiDraftState').textContent=(s.draftsEnabled?'Приём разрешён':'Приём выключен')+' · входящих черновиков: '+(s.draftCount??0);
  byId('apiState').textContent=s.enabled?'Включён · сценарии: '+(s.workflows.join(', ')||'нет')+' · отчёты: '+(s.reports?'да':'нет'):'Выключен';
}
function renderEditChoices(s,reload){
  const root=byId('apiEditChoices'),names=s.enabled?s.workflows:[],allowed=s.editableWorkflows??[];
  const signature=JSON.stringify([names,allowed]);
  if(reload||root.dataset.signature!==signature){
    root.replaceChildren();root.dataset.signature=signature;
    for(const name of names){const label=el('label'),input=el('input');input.type='checkbox';input.value=name;input.checked=allowed.includes(name);label.append(input,document.createTextNode(' '+name));root.append(label);}
    if(!names.length)root.append(el('p','Сначала подключите API или туннель с разрешёнными сценариями.','muted'));
  }
  setTone('apiEditState',allowed.length?'warning':'neutral');
  byId('apiEditState').textContent=allowed.length?'Разрешено редактировать: '+allowed.join(', '):'Редактирование запрещено';
  byId('apiEditApply').dataset.available=String(names.length>0);
  byId('apiEditRevoke').dataset.available=String(allowed.length>0);
  byId('apiEditApply').disabled=!names.length||busy;
  byId('apiEditRevoke').disabled=!allowed.length||busy;
}
byId('apiEditApply').addEventListener('click',()=>work(async()=>{
  const names=[...byId('apiEditChoices').querySelectorAll('input:checked')].map(n=>n.value);
  const s=await rpc('api.edits.set',{names});renderEditChoices(s,true);await refreshAPI();await refreshTunnel();
  const t=await rpc('tunnel.status');byId('tunnelAuto').checked=Boolean(t.autoConnect);
},'Разрешения редактирования проверены'));
byId('apiEditRevoke').addEventListener('click',()=>work(async()=>{await rpc('api.edits.set',{names:[]});await refreshAPI(true);},'Редактирование запрещено'));
byId('apiRefresh').addEventListener('click',()=>refreshAPI(true).catch(e=>status(String(e?.message||e),true)));
byId('apiDraftEnable').addEventListener('click',()=>work(async()=>{
  await rpc('api.drafts.enable',{enabled:true});await refreshAPI();
}));
byId('apiDraftDisable').addEventListener('click',()=>work(async()=>{
  await rpc('api.drafts.enable',{enabled:false});await refreshAPI();
}));
byId('apiEnable').addEventListener('click',()=>work(async()=>{
  if(apiEnabled)throw new Error('Сначала отключите API.');
  const names=[...byId('apiWorkflowChoices').querySelectorAll('input:checked')].map(n=>n.value),reports=byId('apiReports').checked;
  if(!confirm('Разрешить локальным MCP-клиентам запуск выбранных сценариев'+(reports?' и чтение их отчётов':'')+'?'))return;
  await rpc('api.enable',{names,reports});await refreshAPI(true);
}));
byId('apiDisable').addEventListener('click',async()=>{
  try{await rpc('api.disable');await refreshAPI(true);status('API отключён');}
  catch(e){status(String(e?.message||e),true);}
});

async function refreshTunnel(){
  try{
    const t=await rpc('tunnel.status');
    setTone('tunnelState',t.state==='ready'?'success':t.state==='failed'?'danger':['connecting','retrying','stopping'].includes(t.state)?'warning':'neutral');
    byId('tunnelState').textContent=({off:'Выключен',connecting:'Подключение',ready:'Готов (локальная проверка)',retrying:'Переподключение',failed:'Ошибка',stopping:'Останавливается'}[t.state]||t.state)+(t.id?' · '+t.id:'')+(t.detail?' · '+t.detail:'');
  }catch(e){status(String(e?.message||e),true);}
}
byId('tunnelSetup').addEventListener('click',()=>work(async()=>{
  const names=[...byId('apiWorkflowChoices').querySelectorAll('input:checked')].map(n=>n.value),reports=byId('apiReports').checked;
  await rpc('tunnel.setup',{names,reports,automatic:byId('tunnelAuto').checked});await refreshAPI(true);await refreshTunnel();
}));
byId('tunnelStop').addEventListener('click',async()=>{
  try{await rpc('tunnel.stop');await refreshAPI(true);await refreshTunnel();}
  catch(e){status(String(e?.message||e),true);}
});
byId('tunnelForget').addEventListener('click',()=>work(async()=>{
  if(confirm('Удалить сохранённые реквизиты туннеля из Keychain?'))await rpc('tunnel.forget');
}));
setInterval(()=>{if(!byId('settings').hidden)refreshTunnel();},3000);

let studioReview=null;
async function refreshStudio(){
  const data=await rpc('studio.list'),tasks=byId('studioTasks'),select=byId('studioTaskSelect'),prev=select.value;
  tasks.replaceChildren();select.replaceChildren(new Option('Выберите задачу',''));
  for(const t of data.tasks){
    select.append(new Option(t.serviceID+' · '+t.startURL,t.id));
    const row=el('div',undefined,'window'),heading=el('div',undefined,'session-row'),info=el('div',undefined,'tab-info');
    info.append(el('strong',t.serviceID),el('small',t.startURL),el('small',t.instructions));
    heading.append(info,button(t.remote?'Закрыть MCP':'Разрешить MCP',()=>work(async()=>{
      await rpc('studio.share',{id:t.id,enabled:!t.remote});await refreshStudio();
    })),button('Удалить',()=>{if(confirm('Удалить задачу и её черновики? Активный профиль не изменится.'))work(async()=>{
      await rpc('studio.delete',{id:t.id});studioReview=null;byId('studioReview').hidden=true;await refreshStudio();
    });}));
    row.append(heading);
    if(t.snapshot){const detail=el('details');detail.append(el('summary','Структура DOM · без текста и значений'),el('pre',t.snapshot));row.append(detail);}
    for(const d of t.drafts){
      const version=el('div',undefined,'session-row');
      version.append(el('span',d.origin+' · '+new Date((d.createdAt+978307200)*1000).toLocaleString('ru-RU')),button('Сравнить',()=>work(()=>reviewStudio(d,false))));row.append(version);
    }
    tasks.append(row);
  }
  if(!tasks.children.length)tasks.append(el('p','Нет задач.'));
  if([...select.options].some(o=>o.value===prev))select.value=prev;
  const backups=byId('studioBackups');backups.replaceChildren();
  for(const d of [...data.backups].reverse()){
    const row=el('div',undefined,'session-row');row.append(el('span',d.profile.id+' · '+new Date((d.createdAt+978307200)*1000).toLocaleString('ru-RU')),button('Сравнить / откатить',()=>work(()=>reviewStudio(d,true))));backups.append(row);
  }
  if(!backups.children.length)backups.append(el('p','Нет резервных версий.'));
  controls();
}
async function reviewStudio(d,backup){
  const current=await rpc('studio.current',{serviceID:d.profile.id});
  studioReview={id:d.id,backup};
  byId('studioTestResult').textContent='';
  byId('studioReview').hidden=false;
  byId('studioCurrent').textContent=current?JSON.stringify(current,null,2):'Нет активного профиля';
  byId('studioCandidate').textContent=JSON.stringify(d.profile,null,2);
  byId('studioActivate').textContent=backup?'Восстановить версию':'Активировать после проверки';
}
byId('studioCreate').addEventListener('click',()=>work(async()=>{
  await rpc('studio.create',{serviceID:byId('studioService').value.trim(),url:byId('studioURL').value.trim(),instructions:byId('studioInstructions').value});
  byId('studioInstructions').value='';await refreshStudio();
}));
byId('studioRefresh').addEventListener('click',()=>work(refreshStudio));
byId('studioSubmit').addEventListener('click',()=>work(async()=>{
  await rpc('studio.submit',{id:byId('studioTaskSelect').value,source:byId('studioRaw').value});await refreshStudio();
}));
byId('studioActivate').addEventListener('click',()=>work(async()=>{
  if(!studioReview)throw new Error('Выберите версию.');
  const result=await rpc(studioReview.backup?'studio.rollback':'studio.activate',{id:studioReview.id});
  if(result){studioReview=null;byId('studioReview').hidden=true;await refreshStudio();}
}));

let promptBaseline='';
function promptDraft(){
  return {id:byId('promptID').value.trim(),name:byId('promptName').value.trim(),template:byId('promptTemplate').value};
}
function showPromptParameters(){
  const keys=[...new Set([...byId('promptTemplate').value.matchAll(/\{\{([A-Za-z_][A-Za-z0-9_]{0,63})\}\}/g)].map(m=>m[1]))].sort();
  byId('promptParameters').textContent=keys.length?'Параметры: '+keys.join(', '):'Без параметров';
}
function loadPrompt(d){
  if(JSON.stringify(promptDraft())!==promptBaseline&&!confirm('Отменить несохранённые правки промпта?'))return;
  byId('promptID').value=d.id;byId('promptName').value=d.name;byId('promptTemplate').value=d.template;
  promptBaseline=JSON.stringify(promptDraft());showPromptParameters();
}
promptBaseline=JSON.stringify(promptDraft());
byId('promptTemplate').addEventListener('input',showPromptParameters);
showPromptParameters();
async function refreshPrompts(){
  const rows=await rpc('prompt.list'),root=byId('promptVersions');root.replaceChildren();
  rows.sort((a,b)=>a.definition.id.localeCompare(b.definition.id)||b.version-a.version);
  for(const entry of rows){
    const d=entry.definition,row=el('div',undefined,'session-row'),info=el('div',undefined,'tab-info');
    info.append(el('strong',d.name+' · v'+entry.version),el('small',d.id+' · '+new Date(entry.createdAt*1000).toLocaleString('ru-RU')),el('small',entry.parameters.join(', ')||'Без параметров'));
    row.append(info,button('Открыть',()=>loadPrompt(d)),button('JSON',()=>{
      if(byId('promptTransfer').value&&!confirm('Заменить содержимое поля импорта/экспорта?'))return;
      byId('promptTransfer').value=JSON.stringify(d,null,2);
    }),button('В сценарий',()=>insertPromptVersion(entry)));
    root.append(row);
  }
  if(!root.children.length)root.append(el('p','Нет сохранённых промптов.'));
  controls();
}
function insertPromptVersion(entry){
  if(busy)return;
  // Do not discard any unapplied block edits.
  if(workflowEditor.hasDraft()){status('Сначала примените параметры текущего блока.',true);return;}
  try{
    const plan=WorkflowEditor.parse(byId('workflowSource').value);
    const d=entry.definition;
    if(!confirm('Добавить версию '+d.id+' v'+entry.version+' в конец текущего сценария «'+plan.name+'»?'))return;
    const block={type:'prompt.render',promptID:d.id,promptVersion:entry.version,template:d.template,saveAs:'prompt'};
    if(entry.parameters.length)block.inputs=Object.fromEntries(entry.parameters.map(key=>[key,key]));
    plan.steps.push(block);
    const raw=WorkflowEditor.serialize(plan);
    if(new TextEncoder().encode(raw).length>256000)throw new Error('Сценарий превышает 256 КБ.');
    workflowEditor.load(raw,'visual');go('workflows');
    status('Версия добавлена. Настройте входные переменные блока и сохраните сценарий.');
  }catch(e){status(String(e?.message||e),true);}
}
byId('promptNew').addEventListener('click',()=>loadPrompt({id:'',name:'',template:''}));
byId('promptRefresh').addEventListener('click',()=>work(refreshPrompts));
byId('promptSave').addEventListener('click',()=>work(async()=>{
  const draft=promptDraft();
  const result=await rpc('prompt.create',{source:JSON.stringify(draft)});
  promptBaseline=JSON.stringify(draft);await refreshPrompts();
},'Создана новая версия'));
byId('promptImport').addEventListener('click',()=>work(async()=>{
  const raw=byId('promptTransfer').value;
  if(!confirm('Импортировать JSON как новую версию промпта?'))return;
  await rpc('prompt.create',{source:raw});await refreshPrompts();
},'Версия импортирована'));

let dataBaseline='',dataArchive=false;
function dataDraft(){return {namespace:byId('dataNamespace').value.trim(),key:byId('dataKey').value.trim(),source:byId('dataSource').value};}
dataBaseline=JSON.stringify(dataDraft());
function canReplaceData(){return JSON.stringify(dataDraft())===dataBaseline||confirm('Отменить несохранённые изменения данных?');}
function displayData(namespace,key,row){
  byId('dataNamespace').value=namespace;byId('dataKey').value=key;
  byId('dataSource').value=row?JSON.stringify(row.value,null,2):'null';
  dataArchive=Boolean(row?.archived);
  byId('dataSource').readOnly=dataArchive;
  byId('dataNamespace').readOnly=dataArchive;byId('dataKey').readOnly=dataArchive;
  byId('dataMeta').textContent=row?[(row.archived?'Архив':'Переменная'),new Date(row.updatedAt*1000).toLocaleString('ru-RU'),row.workflow,row.runID].filter(Boolean).join(' · '):'';
  dataBaseline=JSON.stringify(dataDraft());
}
async function refreshData(){
  const rows=await rpc('data.list'),root=byId('dataEntries');root.replaceChildren();
  for(const item of rows){
    const row=el('div',undefined,'session-row'),info=el('div',undefined,'tab-info');
    info.append(el('strong',item.namespace+'.'+item.key),el('small',(item.archived?'Архив':'Переменная')+' · '+new Date(item.updatedAt*1000).toLocaleString('ru-RU')));
    row.append(info,button('Открыть',()=>{
      if(!canReplaceData())return;
      work(async()=>displayData(item.namespace,item.key,await rpc('data.get',{namespace:item.namespace,key:item.key})));
    }));root.append(row);
  }
  if(!root.children.length)root.append(el('p','Нет сохранённых данных.'));
  controls();
}
byId('dataRefresh').addEventListener('click',()=>work(refreshData));
byId('dataNew').addEventListener('click',()=>{if(canReplaceData())displayData('','',null);});
byId('dataSave').addEventListener('click',()=>work(async()=>{
  if(dataArchive)throw new Error('Архивная запись неизменяема.');
  const d=dataDraft();JSON.parse(d.source);
  if(!confirm('Сохранить или заменить '+d.namespace+'.'+d.key+'?'))return;
  await rpc('data.put',d);
  displayData(d.namespace,d.key,await rpc('data.get',{namespace:d.namespace,key:d.key}));
  await refreshData();
}));
byId('dataDelete').addEventListener('click',()=>work(async()=>{
  const {namespace,key}=dataDraft();
  if(!namespace||!key||!confirm('Удалить '+namespace+'.'+key+'?'))return;
  await rpc('data.delete',{namespace,key});displayData('','',null);await refreshData();
}));

byId('workflowChildAdd').addEventListener('click',()=>{
  if(busy)return;
  if(workflowEditor.hasDraft()){status('Сначала примените параметры текущего блока.',true);return;}
  try{
    const childName=byId('workflowChildSelect').value;
    if(!Object.hasOwn(savedWorkflows,childName))throw new Error('Выберите сохранённый дочерний сценарий.');
    const parent=WorkflowEditor.parse(byId('workflowSource').value),child=WorkflowEditor.parse(savedWorkflows[childName]);
    if(!child.steps.length)throw new Error('Дочерний сценарий пуст.');
    if(!confirm('Добавить фиксированную копию сценария «'+child.name+'» в конец «'+parent.name+'»?'))return;
    parent.steps.push({type:'workflow.call',workflowName:child.name,steps:child.steps,saveAs:'result'});
    const raw=WorkflowEditor.serialize(parent);
    if(new TextEncoder().encode(raw).length>256000)throw new Error('Сценарий превышает 256 КБ.');
    workflowEditor.load(raw,'visual');
    status('Модуль добавлен. Настройте входы, выходы и имя результата; сохраните сценарий.');
  }catch(e){status(String(e?.message||e),true);}
});

byId('historyResume').addEventListener('click',async()=>{
  if(busy||workflowActive||!historySelected)return;
  if(!confirm('Продолжить этот запуск после сохранённого шага? Убедитесь, что внешние данные не изменились. Автоматический планировщик останется на паузе.'))return;
  busy=true;controls();
  try{
    renderWorkflow(await rpc('history.resume',{id:historySelected}));
    byId('historyResume').hidden=true;go('workflows');
  }catch(e){status(String(e?.message||e),true);}
  finally{busy=false;controls();}
});

byId('historyRepair').addEventListener('click',()=>work(async()=>{
  if(!historySelected)return;
  await rpc('studio.repair',{id:historySelected});
  status('Локальная задача ремонта создана. Разрешение MCP выдаётся отдельно.');
},'Задача ремонта создана'));
byId('studioCapture').addEventListener('click',()=>work(async()=>{
  if(!selected)throw new Error('Сначала выберите вкладку в Safari.');
  const id=byId('studioTaskSelect').value;
  if(!id)throw new Error('Выберите задачу.');
  if(!confirm('Сохранить ограниченную структуру выбранной вкладки? Доступ MCP к задаче будет закрыт до повторного разрешения.'))return;
  await rpc('studio.capture',{id,...selected});await refreshStudio();
}));
async function refreshProjects(){
  const rows=await rpc('project.list'),root=byId('projectList');root.replaceChildren();
  for(const p of rows){
    const row=el('div',undefined,'session-row'),info=el('div',undefined,'tab-info');
    info.append(el('strong',p.name),el('small',p.id+' · '+p.workflows.length+' сценариев'));
    row.append(info,button('Открыть',()=>{if(confirm('Заменить содержимое редактора проекта?'))byId('projectSource').value=JSON.stringify(p,null,2);}),button('Удалить',()=>{if(confirm('Удалить только группу проекта?'))work(async()=>{await rpc('project.delete',{projectID:p.id});await refreshProjects();});}));
    root.append(row);
  }
  if(!root.children.length)root.append(el('p','Нет проектов.'));
  const imports=await rpc('project.imports'),list=byId('projectImports');list.replaceChildren();
  for(const p of imports){
    const row=el('div',undefined,'session-row');row.append(el('span',p.name+' · '+p.workflows+' сценариев'),button('Просмотреть',()=>work(async()=>{
      if(!confirm('Заменить содержимое поля пакета?'))return;
      const pkg=await rpc('project.imported',{id:p.id});
      byId('projectPackage').value=JSON.stringify(pkg,null,2);renderProjectApply(p.id,pkg);
    })),button('Удалить пакет',()=>{if(confirm('Удалить импортированный пакет?'))work(async()=>{await rpc('project.import.delete',{id:p.id});byId('projectApply').replaceChildren();await refreshProjects();});}));list.append(row);
  }
  controls();
}
byId('projectRefresh').addEventListener('click',()=>work(refreshProjects));
byId('projectResources').addEventListener('click',()=>work(async()=>{
  const workflows=Object.keys(await rpc('workflow.list')),prompts=[...new Set((await rpc('prompt.list')).map(p=>p.definition.id))],services=(await rpc('service.list')).map(s=>s.id),namespaces=[...new Set((await rpc('data.list')).map(r=>r.namespace))];
  byId('projectAvailable').textContent=JSON.stringify({workflows,prompts,services,namespaces},null,2);
}));
byId('projectSave').addEventListener('click',()=>work(async()=>{
  const source=byId('projectSource').value;JSON.parse(source);
  if(!confirm('Сохранить группу ресурсов проекта?'))return;
  await rpc('project.save',{source});await refreshProjects();
}));
byId('projectExport').addEventListener('click',()=>work(async()=>{
  const projectID=JSON.parse(byId('projectSource').value).id;
  if(!confirm('Экспортировать сохранённую конфигурацию? Пакет может содержать конфиденциальный текст и код.'))return;
  byId('projectPackage').value=JSON.stringify(await rpc('project.export',{projectID}),null,2);
}));
byId('projectImport').addEventListener('click',()=>work(async()=>{
  await rpc('project.import',{source:byId('projectPackage').value});await refreshProjects();
},'Пакет сохранён для просмотра'));

let monitorBusy=false;
async function refreshMonitor(){
  if(monitorBusy)return;
  monitorBusy=true;
  try{
    const s=await rpc('monitor.status'),root=byId('monitorLive');root.replaceChildren();
    const rows=[
      ['Активные запуски',String((s.scheduler.activeRuns??[]).length)+' / '+(s.scheduler.parallelLimit??4)],
      ['Очередь',String(s.scheduler.queue.length)+' заданий'],
      ['Планировщик',s.scheduler.enabled?'Включён':'Пауза'],
      ['MCP',s.api.enabled?'Разрешён':'Отключён'],
      ['Туннель',s.tunnel.state],
      ['Бодрствование',s.autonomy.awake?'Удерживается':'Обычный режим']
    ];
    for(const [name,value] of rows){
      const row=el('div',undefined,'session-row');row.append(el('strong',name),el('span',value));root.append(row);
    }
    byId('monitorIssue').textContent=[s.scheduler.fault,s.scheduler.note,s.autonomy.repairDetail,s.tunnel.detail].filter(Boolean).join(' · ');
  }finally{monitorBusy=false;}
}
async function refreshMetrics(){
  const m=await rpc('monitor.summary'),root=byId('monitorMetrics');root.replaceChildren();
  const metrics=[['Запусков',m.total],['Технически завершено',m.counts.completed||0],['Подтверждённых задач',m.taskCounts.completed||0],['Невыполненных задач',m.taskCounts.failed||0],['Непроверенных',m.taskCounts.unverified||0],['Доля успеха среди проверенных',m.successRate==null?'—':m.successRate.toFixed(1)+'%'],['Ошибок',m.counts.failed||0],['Прервано',m.counts.interrupted||0],['Время исполнения',Math.round(m.elapsedSeconds/60)+' мин.']];
  for(const [label,value] of metrics){const row=el('div',undefined,'session-row');row.append(el('strong',label),el('span',String(value)));root.append(row);}
}
async function refreshAutonomy(load=false){
  const a=await rpc('autonomy.status');
  setTone('autonomyLogin',a.login==='enabled'?'success':a.login==='approval'?'warning':'neutral');
  setTone('autonomyNotify',a.notifications?'success':'neutral');
  byId('autonomyLogin').textContent='Автозапуск: '+({enabled:'включён',off:'выключен',approval:'требуется разрешение в системных настройках',notFound:'не найдено',unknown:'неизвестно'}[a.login]||a.login);
  if(load){byId('autonomyAwake').checked=a.keepAwake;byId('autonomyTunnelAwake').checked=a.keepTunnelAwake;byId('autonomyRepair').checked=a.autoRepair;const t=await rpc('tunnel.status');byId('tunnelAuto').checked=t.autoConnect;}
  byId('autonomyState').textContent=(a.awake?'Сон удерживается. ':'')+(a.repairDetail||'');
  byId('autonomyNotify').textContent='Уведомления: '+(a.notifications?'включены':'выключены')+' · '+a.notificationDetail;
}
byId('monitorRefresh').addEventListener('click',()=>refreshMonitor().catch(e=>status(String(e?.message||e),true)));
byId('monitorSummary').addEventListener('click',()=>refreshMetrics().catch(e=>status(String(e?.message||e),true)));
byId('autonomyLoginOn').addEventListener('click',()=>work(async()=>{if(confirm('Запускать MacAgent при входе в macOS?'))await rpc('autonomy.login',{enabled:true});await refreshAutonomy(true);}));
byId('autonomyLoginOff').addEventListener('click',()=>work(async()=>{await rpc('autonomy.login',{enabled:false});await refreshAutonomy(true);}));
byId('autonomySave').addEventListener('click',()=>work(async()=>{
  await rpc('autonomy.preferences',{awake:byId('autonomyAwake').checked,tunnelAwake:byId('autonomyTunnelAwake').checked,repair:byId('autonomyRepair').checked});await refreshAutonomy(true);
}));
byId('autonomyNotifyOn').addEventListener('click',()=>work(async()=>{await rpc('autonomy.notifications',{enabled:true});await refreshAutonomy();}));
byId('autonomyNotifyOff').addEventListener('click',()=>work(async()=>{await rpc('autonomy.notifications',{enabled:false});await refreshAutonomy();}));
byId('autonomyRefresh').addEventListener('click',()=>refreshAutonomy(true).catch(e=>status(String(e?.message||e),true)));
setInterval(()=>{
  if(!byId('home').hidden)refreshMonitor().catch(e=>status(String(e?.message||e),true));
  if(!byId('settings').hidden)refreshAutonomy().catch(()=>{});
},5000);
refreshMonitor().catch(e=>status(String(e?.message||e),true));

function renderProjectApply(id,pkg){
  const root=byId('projectApply');root.replaceChildren(el('h3','Ресурсы пакета: '+pkg.workspace.name));
  const add=(kind,resource,label,version)=>{
    const row=el('div',undefined,'session-row');row.append(el('span',label),button('Применить',()=>work(async()=>{
      const result=await rpc('project.apply',{id,kind,resource,...(version===undefined?{}:{version})});
      if(result)status('Ресурс применён');
      await refreshProjects();
    })));root.append(row);
  };
  add('project',pkg.workspace.id,'Группа: '+pkg.workspace.name);
  for(const name of Object.keys(pkg.workflows))add('workflow',name,'Сценарий: '+name);
  for(const p of pkg.prompts)add('prompt',p.definition.id,'Промпт: '+p.definition.id+' v'+p.version,p.version);
  for(const s of pkg.services)add('service',s.id,'Черновик адаптера: '+s.id);
  controls();
}
async function testStudio(send){
  if(!studioReview||!selected)throw new Error('Выберите версию и тестовую вкладку в Safari.');
  const result=await rpc(send?'studio.test.send':'studio.test.inspect',{...selected,...studioReview,prompt:byId('studioTestPrompt').value});
  byId('studioTestResult').textContent=JSON.stringify(result,null,2);
}
byId('studioTestInspect').addEventListener('click',()=>work(()=>testStudio(false)));
byId('studioTestSend').addEventListener('click',()=>work(()=>testStudio(true)));

let simpleSources={},simpleProfiles=[],simpleOriginal=null,simpleBusy=false,simpleSavedDraft='',simpleAttachments=[],simpleStages=[];
const simpleIDs={name:'autoName',service:'autoService',url:'autoURL',initial:'autoInitial',continuation:'autoContinue',done:'autoDone',all:'autoAll',chats:'autoChats',turns:'autoTurns',timeout:'autoTimeout',minutes:'autoMinutes'};
const simpleNumbers=new Set(['chats','turns','timeout','minutes']);
function simpleDraft(){
  const c=Object.fromEntries(Object.entries(simpleIDs).map(([key,id])=>[key,simpleNumbers.has(key)?Number(byId(id).value):byId(id).value]));
  if(c.service==='chatgpt'){
    c.mode=byId('autoMode').value;c.scope=byId('autoScope').value;c.temporary=byId('autoTemporary').checked;
    if(c.scope==='global')c.url='https://chatgpt.com/'+(c.temporary?'?temporary-chat=true':'');
    if(simpleAttachments.length)c.attachments=simpleAttachments;
  }else if(c.service==='deepseek'){
    c.mode=byId('autoDeepSeekMode').value;c.scope='global';c.temporary=false;c.url='https://chat.deepseek.com/';
    if(simpleAttachments.length)c.attachments=simpleAttachments;
  }else if(c.service==='gemini'){
    c.temporary=byId('autoTemporary').checked;c.mode=c.temporary?'temporary':'auto';c.scope='global';c.url='https://gemini.google.com/app?pli=1';
    if(simpleAttachments.length)c.attachments=simpleAttachments;
  }
  const kind=byId('autoKind').value;
  if(kind==='task'||kind==='relay'||kind==='collect'){
    const draft={...c,kind,final:byId('autoFinal').value};
    if(kind==='task')draft.stages=simpleStages.map(s=>({...s}));
    else if(kind==='relay'||byId('autoSiteSource').value==='agent'){
      const service=byId('autoReviewer').value,choice=byId('autoReviewerMode').value,project=byId('autoReviewerProject').value.trim();
      const temporary=choice==='chat_temporary'||choice==='temporary',mode=choice==='chat_temporary'?'chat':choice;
      const scope=service==='chatgpt'&&project&&!temporary?'project':'global';
      const url=service==='chatgpt'?(scope==='project'?project:'https://chatgpt.com/'+(temporary?'?temporary-chat=true':'')):service==='gemini'?'https://gemini.google.com/app?pli=1':'https://chat.deepseek.com/';
      draft.reviewer={service,mode,scope,temporary,url};
      draft.intermediate=byId('autoIntermediate').value;draft.reviewPrompt=byId('autoReviewPrompt').value;draft.feedbackPrompt=byId('autoFeedbackPrompt').value;
    }
    if(kind==='collect'){
      draft.siteSource=byId('autoSiteSource').value;draft.limit=Number(byId('autoPageLimit').value);
      const lines=id=>byId(id).value.split(/\r?\n/).map(x=>x.trim()).filter(Boolean);
      draft.hosts=lines('autoHosts');draft.sites=lines('autoSites');draft.searchPrompt=byId('autoSearchPrompt').value;
      const fields=lines('autoCollectColumns').map(x=>x.split(':').map(s=>s.trim()));
      // Preserve draft text for dirty checking; validation happens only on save.
      draft.fieldLines=lines('autoCollectColumns');
      draft.fields=Object.fromEntries(fields.map(x=>[x[0],x.length===2?x[1]:'']));
    }
    return draft;
  }
  return {...c,sameTab:byId('autoSameTab').checked,recoverCancelled:!['gemini','deepseek'].includes(c.service)&&byId('autoSameTab').checked&&byId('autoRecoverCancelled').checked,nextInitial:byId('autoNextInitial').value||c.initial};
}
function renderStages(){
  const root=byId('autoStages');root.replaceChildren();
  simpleStages.forEach((stage,i)=>{
    const row=el('div',undefined,'task-stage');
    const bar=el('div',undefined,'toolbar');bar.append(el('strong','Этап '+(i+1)),button('Удалить',()=>{if(busy)return;simpleStages.splice(i,1);renderStages();}));
    const key=el('input');key.value=stage.key;key.placeholder='STAGE_'+(i+1)+'_DONE';key.setAttribute('aria-label','Ключ этапа '+(i+1));key.addEventListener('input',()=>stage.key=key.value);
    const prompt=el('textarea');prompt.rows=3;prompt.value=stage.prompt;prompt.placeholder='Что отправить агенту после ключа';prompt.setAttribute('aria-label','Следующий промпт '+(i+1));prompt.addEventListener('input',()=>stage.prompt=prompt.value);
    row.append(bar,el('label','Ключ предыдущего ответа'),key,el('label','Следующее сообщение'),prompt);root.append(row);
  });controls();
}
function updateReviewerModes(selected){
  const service=byId('autoReviewer').value,modes=service==='chatgpt'?[['chat','Чат'],['work','Работа'],['chat_temporary','Временный чат']]:service==='gemini'?[['auto','Авто'],['temporary','Временный чат']]:[['normal','Обычный'],['deepthink','Глубокое мышление'],['search','Поиск'],['deepthink_search','Мышление + поиск']];
  const select=byId('autoReviewerMode');select.replaceChildren(...modes.map(([k,t])=>new Option(t,k)));if(modes.some(([k])=>k===selected))select.value=selected;
  byId('autoReviewerProjectGroup').hidden=service!=='chatgpt'||select.value==='chat_temporary';
}
function updateTaskKind(){
  const kind=byId('autoKind').value,batch=kind==='batch',relay=kind==='relay',collect=kind==='collect',find=collect&&byId('autoSiteSource').value==='agent';
  byId('autoCollectFields').hidden=!collect;
  byId('autoManualSites').hidden=find;byId('autoSearchSites').hidden=!find;
  byId('autoFinalGroup').hidden=collect;byId('autoRelayKey').hidden=!relay;byId('autoRelayPrompts').hidden=!relay;
  byId('autoContinueGroup').hidden=collect;byId('autoTurnsGroup').hidden=collect;
  byId('autoTaskFields').hidden=batch||kind==='graph'||(collect&&!find);byId('autoBatchFields').hidden=!batch;byId('autoBatchExplain').hidden=!batch;byId('autoBatchKeys').hidden=!batch;byId('autoChatsGroup').hidden=!batch;
  byId('autoStagesGroup').hidden=kind!=='task';byId('autoRelayFields').hidden=!relay&&!find;
  byId('autoTurnsLabel').textContent=batch?'Сообщений на чат':relay?'Итераций основного агента':'Попыток на этап';
  byId('autoKindHelp').textContent=({task:'Один агент. Этапы, ключи переходов и итоговый результат.',relay:'Первый агент отправляет промежуточный ответ второму по ключу, затем получает результат обратно.',collect:'Открывает публичные страницы, агент определяет нужные элементы, MacAgent сохраняет данные.',batch:'Повторяющиеся задачи, новые чаты и два ключа завершения.',graph:'Откроется расширенный конструктор.'})[kind];
}
byId('autoKind').addEventListener('change',()=>{
  if(byId('autoKind').value==='graph'){
    if(!confirm('Перейти к пустому графу? Настройки текущей формы не переносятся.')){byId('autoKind').value='task';updateTaskKind();return;}
    byId('autoEditor').hidden=true;go('workflows');byId('workflowBlank').click();return;
  }updateTaskKind();
});
byId('autoSiteSource').addEventListener('change',updateTaskKind);
byId('autoAddStage').addEventListener('click',()=>{if(simpleStages.length>=10){simpleError('До 10 этапов');return;}let i=1;while(simpleStages.some(s=>s.key==='STAGE_'+i+'_DONE'))i++;simpleStages.push({key:'STAGE_'+i+'_DONE',prompt:''});renderStages();});
byId('autoReviewer').addEventListener('change',()=>{byId('autoReviewerProject').value='';updateReviewerModes();});
byId('autoReviewerMode').addEventListener('change',()=>{byId('autoReviewerProjectGroup').hidden=byId('autoReviewer').value!=='chatgpt'||byId('autoReviewerMode').value==='chat_temporary';});
function renderSimpleFiles(){
  const root=byId('autoFiles');root.replaceChildren();
  if(!simpleAttachments.length)root.append(el('small','Нет вложений','muted'));
  for(const file of simpleAttachments){
    const row=el('div',undefined,'ai-file-row');
    const info=el('span',undefined,'ai-file-info');info.append(el('strong',file.name),el('small',(file.size/1_000_000).toFixed(2)+' МБ'));
    row.append(info,button('×',()=>{if(busy)return;simpleAttachments=simpleAttachments.filter(f=>f.id!==file.id);renderSimpleFiles();}));
    row.lastChild.title='Убрать из сценария';root.append(row);
  }
  controls();
}
function updateChatOptions(){
  const chat=byId('autoService').value==='chatgpt',project=byId('autoScope').value==='project',work=byId('autoMode').value==='work';
  const gemini=byId('autoService').value==='gemini';
  const deepseek=byId('autoService').value==='deepseek';
  byId('autoChatOptions').hidden=!chat&&!gemini&&!deepseek;
  byId('autoChatModeGroup').hidden=gemini||deepseek;
  byId('autoGeminiInfo').hidden=!gemini;
  byId('autoDeepSeekOptions').hidden=!deepseek;
  byId('autoTemporaryGroup').hidden=deepseek;
  byId('autoURLGroup').hidden=gemini||deepseek||(chat&&!project);
  byId('autoRecoverCancelled').disabled=gemini||deepseek;
  if(gemini||deepseek)byId('autoRecoverCancelled').checked=false;
  byId('autoTemporary').disabled=deepseek||(!gemini&&(project||work));
  if(deepseek||(!gemini&&(project||work)))byId('autoTemporary').checked=false;
  byId('autoPrivacyHelp').textContent=gemini?'Временный чат Gemini. История MacAgent сохраняется локально.':project||work?'Временный чат доступен только в обычном режиме вне проекта.':'Не использует память ChatGPT и не появляется в его истории. Журнал MacAgent сохраняется локально.';
}
byId('autoMode').addEventListener('change',updateChatOptions);
byId('autoScope').addEventListener('change',()=>{
  if(byId('autoScope').value==='project'&&!/^https:\/\/chatgpt\.com\/g\//.test(byId('autoURL').value))byId('autoURL').value='';
  updateChatOptions();
});
byId('autoPickFiles').addEventListener('click',()=>work(async()=>{
  const files=await rpc('attachment.pick');
  if(files.length){simpleAttachments=SimpleAutomation.validateFiles([...simpleAttachments,...files]);renderSimpleFiles();}
},'Вложения выбраны'));
function simpleCanReplace(){return byId('autoEditor').hidden||JSON.stringify(simpleDraft())===simpleSavedDraft||confirm('Отменить несохранённые изменения задачи?');}
function simpleError(error){const message=String(error?.message||error);byId('autoError').textContent=message;status(message,true);}
function simpleServiceHelp(){
  const profile=simpleProfiles.find(s=>s.id===byId('autoService').value);
  byId('autoServiceHelp').textContent=profile?(['chatgpt','gemini','deepseek'].includes(profile.id)?profile.name+' · использует ваш вход в Safari.':'Профиль сохранён. Проверьте адаптер на реальном сайте.'):'Сначала подключите AI-сервис в настройках.';
  updateChatOptions();
}
async function refreshSimple(){
  simpleSources=await rpc('workflow.list');simpleProfiles=await rpc('service.list');
  const select=byId('autoService'),prior=select.value;
  select.replaceChildren(new Option('Выберите подключённый сервис',''));
  for(const s of simpleProfiles)select.append(new Option(s.name,s.id));
  if(prior&&!simpleProfiles.some(s=>s.id===prior))select.append(new Option(prior+' (не настроен)',prior));
  select.value=prior;simpleServiceHelp();
  const root=byId('autoList');root.replaceChildren();
  for(const [name,raw] of Object.entries(simpleSources).sort(([a],[b])=>a.localeCompare(b))){
    const config=SimpleAutomation.read(raw),card=el('div',undefined,'card simple-task'),info=el('div');
    info.append(el('h3',name),el('p',config?((simpleProfiles.find(s=>s.id===config.service)?.name||config.service)+' · '+(config.kind==='task'?'Простая задача · '+(config.stages.length+1)+' этапов':config.kind==='relay'?'Два агента · до '+config.turns+' итераций':config.kind==='collect'?'Сбор информации · до '+config.limit+' страниц':'до '+config.chats+' чатов · до '+config.turns+' сообщений на чат')):'Сценарий из расширенного конструктора'));
    const actions=el('div',undefined,'toolbar');
    const run=button('Запустить',()=>startSimple(raw));run.classList.add('primary');
    actions.append(run,button('Настроить',()=>{
      if(config)openSimple(config,raw);
      else if(replaceWorkflow(raw))go('workflows');
    }),button('Граф',()=>{
      if(replaceWorkflow(raw))go('workflows');
    }),button('Расписание',async()=>{
      try{go('scheduler');await refreshScheduler(true);byId('schedulerWorkflow').value=name;}
      catch(e){status(String(e?.message||e),true);}
    }),button('Удалить',()=>work(async()=>{
      if(!confirm('Удалить автоматизацию «'+name+'»? Уже созданные расписания и выданные разрешения сохраняются.'))return;
      await rpc('workflow.delete',{name});await refreshSimple();
    })));
    for(const action of actions.querySelectorAll('button')){if(['Запустить','Настроить','Удалить'].includes(action.textContent))action.dataset.activeName=name;}
    card.append(info,actions);root.append(card);
  }
  if(!root.children.length){
    const empty=el('div',undefined,'card empty-state');empty.append(el('h2','Пока нет автоматизаций'),el('p','Создайте задачу с первым сообщением и сообщением для продолжения.'),button('Создать первую задачу',()=>openSimple(null,null)));root.append(empty);
  }
  controls();
}
function openSimple(config,raw){
  if(busy||!simpleCanReplace())return;
  if(config&&runSummaries.some(r=>r.name===config.name&&['running','cancelling'].includes(r.state))){status('Сценарий выполняется. Дождитесь окончания.',true);return;}
  simpleOriginal=raw;
  const defaults={name:'',service:simpleProfiles.some(s=>s.id==='chatgpt')?'chatgpt':'',url:'https://chatgpt.com/',initial:'',continuation:'Продолжай работу.',done:'COLLECTION_COMPLETED',all:'ALL_COLLECTIONS_COMPLETED',chats:3,turns:20,timeout:20,minutes:240};
  for(const [key,id] of Object.entries(simpleIDs)){
    const value=config?.[key]??defaults[key];
    if(key==='service'&&value&&![...byId(id).options].some(o=>o.value===value))byId(id).append(new Option(value+' (не настроен)',value));
    byId(id).value=value;
  }
  byId('autoKind').value=config?(config.kind||'batch'):'task';
  byId('autoKind').disabled=Boolean(config);
  byId('autoFinal').value=config?.final||'TASK_COMPLETED';
  simpleStages=(config?.stages||[]).map(s=>({...s}));renderStages();
  byId('autoIntermediate').value=config?.intermediate||'REVIEW_REQUIRED';
  byId('autoReviewer').value=config?.reviewer?.service||'gemini';
  byId('autoReviewerProject').value=config?.reviewer?.scope==='project'?config.reviewer.url:'';
  updateReviewerModes(config?.reviewer?.service==='chatgpt'&&config.reviewer.temporary?'chat_temporary':config?.reviewer?.mode);
  byId('autoReviewPrompt').value=config?.reviewPrompt||'Проверь результат первого агента и сформулируй замечания.';
  byId('autoFeedbackPrompt').value=config?.feedbackPrompt||'Учти результат проверки и продолжай задачу.';
  byId('autoSiteSource').value=config?.siteSource||'manual';
  byId('autoSites').value=(config?.sites||[]).join('\n');
  byId('autoHosts').value=(config?.hosts||[]).join('\n');
  byId('autoCollectColumns').value=Object.entries(config?.fields||{title:'text',url:'url'}).map(([k,v])=>k+':'+v).join('\n');
  byId('autoSearchPrompt').value=config?.searchPrompt||'';
  byId('autoPageLimit').value=config?.limit||5;
  updateTaskKind();
  byId('autoMode').value=['chat','work'].includes(config?.mode)?config.mode:'chat';
  byId('autoDeepSeekMode').value=['normal','deepthink','search','deepthink_search'].includes(config?.mode)?config.mode:'normal';
  byId('autoScope').value=config?.scope||(config?.url?.includes('/g/g-p-')?'project':'global');
  byId('autoTemporary').checked=config?.temporary===true||config?.url?.includes('temporary-chat=true')===true;
  simpleAttachments=SimpleAutomation.validateFiles(config?.attachments);renderSimpleFiles();
  updateChatOptions();
  byId('autoSameTab').checked=config?config.version===2:true;
  byId('autoRecoverCancelled').checked=config?.recoverCancelled===true;
  byId('autoNextInitial').value=config?.nextInitial||'';
  byId('autoTitle').textContent=config?'Настройка автоматизации':'Новая автоматизация';
  byId('autoName').readOnly=Boolean(config);
  byId('autoError').textContent='';byId('autoEditor').hidden=false;
  simpleSavedDraft=JSON.stringify(simpleDraft());simpleServiceHelp();byId('autoEditor').scrollIntoView({block:'start'});byId('autoName').focus();
}
byId('autoNew').addEventListener('click',()=>openSimple(null,null));
byId('autoCancel').addEventListener('click',()=>{if(simpleCanReplace())byId('autoEditor').hidden=true;});
byId('autoSetup').addEventListener('click',()=>go('settings'));
byId('autoService').addEventListener('change',()=>{
  const profile=simpleProfiles.find(s=>s.id===byId('autoService').value);
  if(profile&&(!byId('autoURL').value||new URL(profile.startURL).origin!==(()=>{try{return new URL(byId('autoURL').value).origin}catch{return ''}})()))byId('autoURL').value=profile.startURL;
  if(profile?.id==='chatgpt'&&/^https:\/\/chatgpt\.com\/g\//.test(byId('autoURL').value))byId('autoScope').value='project';
  if(!['chatgpt','gemini','deepseek'].includes(profile?.id)&&simpleAttachments.length){simpleError('Вложения доступны только во встроенных адаптерах. Выберите встроенный сервис либо уберите вложения.');}
  simpleServiceHelp();
});
async function saveSimple(run){
  if(busy||simpleBusy)return;
  simpleBusy=true;busy=true;controls();byId('autoError').textContent='';
  try{
    const c=simpleDraft(),profile=simpleProfiles.find(s=>s.id===c.service);
    if(!['chatgpt','gemini','deepseek'].includes(c.service)&&simpleAttachments.length)throw Error('Уберите вложения перед сменой сервиса.');
    if(!profile)throw new Error('Выберите настроенный AI-сервис.');
    if(profile.inspect.includes('Настройте inspect по фактическому DOM')||profile.send.includes('Настройте send по фактическому DOM'))throw new Error('Сначала завершите настройку адаптера. Это пока шаблон.');
    if(c.kind==='collect'&&(Object.keys(c.fields).length!==c.fieldLines.length||c.fieldLines.some(x=>x.split(':').length!==2)))throw Error('Проверьте поля: уникальное имя:тип на каждой строке.');
    const plan=SimpleAutomation.build(c);
    if(new URL(profile.startURL).origin!==new URL(plan.simpleAutomation.url).origin)throw new Error('Адрес проекта должен принадлежать выбранному AI-сервису.');
    if(c.kind==='relay'||(c.kind==='collect'&&c.siteSource==='agent')){
      const reviewer=simpleProfiles.find(s=>s.id===c.reviewer.service);
      if(!reviewer||!reviewer.configure||new URL(reviewer.startURL).origin!==new URL(c.reviewer.url).origin)throw Error('Второй агент не настроен.');
    }
    const source=JSON.stringify(plan,null,2),current=await rpc('workflow.list'),existing=current[plan.name];
    if(simpleOriginal===null&&Object.hasOwn(current,plan.name))throw new Error('Такое название уже существует.');
    if(simpleOriginal!==null&&existing!==simpleOriginal)throw new Error('Сценарий был изменён. Откройте его заново.');
    await rpc('workflow.validate',{source});
    await rpc('workflow.save',{source,expectedSource:existing??null});
    simpleOriginal=source;simpleSavedDraft=JSON.stringify(simpleDraft());byId('autoEditor').hidden=true;
    await refreshSimple();
    if(run&&confirm('Запустить автоматизацию в Safari? Сообщения будут отправляться от вашего имени.'+(c.kind==='relay'?' Ответы будут передаваться между обоими выбранными сервисами.':c.kind==='collect'?' Содержимое разрешённых сайтов будет передано выбранному AI.':''))){
      renderWorkflow(await rpc('workflow.start',{source}));go('home');
    }
    status('Автоматизация сохранена');
  }catch(e){simpleError(e);}
  finally{simpleBusy=false;busy=false;controls();}
}
byId('autoSave').addEventListener('click',()=>saveSimple(false));
byId('autoSaveRun').addEventListener('click',()=>saveSimple(true));
async function startSimple(source){
  if(busy||!confirm('Запустить автоматизацию в Safari? Сообщения будут отправляться от вашего имени.'+(SimpleAutomation.read(source)?.kind==='relay'?' Ответы будут передаваться между обоими выбранными сервисами.':SimpleAutomation.read(source)?.kind==='collect'?' Содержимое разрешённых сайтов будет передано выбранному AI.':'')))return;
  busy=true;controls();
  try{renderWorkflow(await rpc('workflow.start',{source}));go('home');}
  catch(e){status(String(e?.message||e),true);}
  finally{busy=false;controls();}
}
byId('simpleStop').addEventListener('click',async()=>{
  if(!confirm('Остановить выполнение? Уже отправленное сообщение не отменяется.'))return;
  try{if(selectedRunID)renderWorkflow(await rpc('workflow.stop',{id:selectedRunID}));}catch(e){status(String(e?.message||e),true);}
});
function renderSimpleEvents(run){
  const root=byId('simpleRunEvents');root.replaceChildren();
  const events=(run.log||[]).filter(x=>!/^\d+\.\s/.test(x)).slice(-12);
  for(const event of events)root.append(el('div',event));
  if(!events.length)root.append(el('div','Нет событий'));
  if(run.error)root.append(el('div',run.error,'simple-error'));
}
refreshSimple().catch(e=>status(String(e?.message||e),true));

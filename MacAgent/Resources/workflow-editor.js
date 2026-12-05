'use strict';
/* The native version-1 JSON contract is the only persisted representation. */
const WorkflowEditor = (() => {
  const field = (key,label,kind='text',extra={}) => ({key,label,kind,...extra});
  const alias = field('tab','Имя вкладки','alias');
  const url = field('url','URL','url');
  const timeout = field('timeout','Тайм-аут, сек.','number',{min:1,max:120,optional:true,default:30});
  const source = field('source','JavaScript — тело функции','code');
  const inputs = field('inputs','Входные переменные','mapping',{optional:true});
  const saveAs = field('saveAs','Сохранить результат в','variable',{optional:true});
  const specs = {
    'ai.newChat':{title:'AI: новое окно чата',group:'AI',fields:[alias,field('service','ID сервиса','variable'),field('url','Адрес нового чата','url',{optional:true}),field('mode','Режим AI','choice',{optional:true,choices:[['','По профилю'],['chat','ChatGPT: Чат'],['work','ChatGPT: Работа'],['auto','Gemini: Авто'],['temporary','Gemini: временный чат'],['normal','DeepSeek: обычный'],['deepthink','DeepSeek: глубокое мышление'],['search','DeepSeek: поиск'],['deepthink_search','DeepSeek: мышление + поиск']]})],defaults:{tab:'agent',service:'chatgpt'}},
    'ai.ask':{title:'AI: отправить и дождаться ответа',group:'AI',fields:[alias,field('prompt','Промпт (шаблон)','code'),inputs,field('saveAs','Ответ в переменную','variable'),field('timeout','Тайм-аут, сек.','number',{min:5,max:7200,optional:true,default:600}),field('requireEmpty','Требовать пустой чат (JSON boolean)','json',{optional:true}),field('expectedURL','Точный адрес перед отправкой','url',{optional:true}),field('cancelRecovery','Восстановление при отмене (JSON)','json',{optional:true}),field('attachments','Вложения','files',{optional:true})],defaults:{tab:'agent',prompt:'Выполни задачу и дай отчёт.',saveAs:'report',timeout:600}},
    'ai.resetChat':{title:'Новый чат в той же вкладке',group:'AI',fields:[alias,field('url','Адрес нового чата','url')],defaults:{tab:'agent',url:'https://chatgpt.com/'}},
    'ai.close':{title:'AI: закрыть окно чата',group:'AI',fields:[alias],defaults:{tab:'agent'}},
    'data.get':{title:'Данные: прочитать',group:'Хранилище',fields:[field('namespace','Пространство имён','variable'),field('key','Ключ','variable'),field('saveAs','Результат в','variable')],defaults:{namespace:'project',key:'cursor',saveAs:'value'}},
    'data.exists':{title:'Данные: проверить наличие',group:'Хранилище',fields:[field('namespace','Пространство имён','variable'),field('key','Ключ','variable'),field('saveAs','Результат в','variable')],defaults:{namespace:'project',key:'cursor',saveAs:'exists'}},
    'data.put':{title:'Данные: сохранить',group:'Хранилище',fields:[field('namespace','Пространство имён','variable'),field('key','Ключ','variable'),field('variable','Переменная','variable')],defaults:{namespace:'project',key:'cursor',variable:'value'}},
    'data.delete':{title:'Данные: удалить',group:'Хранилище',fields:[field('namespace','Пространство имён','variable'),field('key','Ключ','variable')],defaults:{namespace:'project',key:'cursor'}},
    'data.archive':{title:'Данные: архивировать результат',group:'Хранилище',fields:[field('namespace','Пространство имён','variable'),field('variable','Переменная','variable'),field('saveAs','Ключ архива в','variable')],defaults:{namespace:'project',variable:'report',saveAs:'archiveKey'}},
    'workflow.call':{title:'Вызвать дочерний сценарий',group:'Логика',fields:[field('workflowName','Имя дочернего сценария'),inputs,field('outputs','Выходы: поле результата → переменная дочернего сценария','mapping',{optional:true}),field('saveAs','Объект результата в','variable')],branches:[['steps','Снимок дочернего сценария']],defaults:{workflowName:'Module',saveAs:'result',steps:[{type:'log',message:'Дочерний сценарий'}]}},
    'prompt.render':{title:'Промпт: собрать по версии',group:'Данные',fields:[field('promptID','ID промпта','variable'),field('promptVersion','Версия','number',{min:1,max:1000000}),field('template','Снимок текста','code'),inputs,field('saveAs','Результат в','variable')],defaults:{promptID:'example',promptVersion:1,template:'Выполни задачу.',saveAs:'prompt'}},
    'variable.template':{title:'Собрать текст',group:'Данные',fields:[field('name','Имя переменной','variable'),field('template','Шаблон текста','code'),inputs],defaults:{name:'prompt',template:'Отчёт: {{report}}',inputs:{report:'report'}}},
    'json.parse':{title:'Разобрать JSON',group:'Данные',fields:[field('variable','Переменная с текстом','variable'),field('saveAs','Результат в','variable')],defaults:{variable:'report',saveAs:'parsed'}},
    'variable.get':{title:'Получить поле объекта',group:'Данные',fields:[field('variable','Объект','variable'),field('path','Путь через точку'),field('saveAs','Результат в','variable')],defaults:{variable:'parsed',path:'completed',saveAs:'completed'}},
    'loop.while':{title:'Цикл пока равно',group:'Логика',fields:[field('variable','Переменная','variable'),field('equals','Равно (JSON)','json'),field('maxIterations','Лимит повторов','number',{min:1,max:100})],branches:[['steps','Тело цикла']],defaults:{variable:'completed',equals:false,maxIterations:5,steps:[{type:'log',message:'Итерация'}]}},
    'browser.launch':{title:'Запустить Safari',group:'Браузер',fields:[],defaults:{}},
    'tab.open':{title:'Открыть страницу',group:'Браузер',fields:[alias,url],defaults:{tab:'page',url:'https://example.com/'}},
    'tab.bind':{title:'Привязать открытую вкладку',group:'Браузер',fields:[alias,url],defaults:{tab:'page',url:'https://example.com/'}},
    'tab.close':{title:'Закрыть вкладку',group:'Браузер',fields:[alias],defaults:{tab:'page'}},
    'js.execute':{title:'Выполнить JavaScript',group:'Данные',fields:[alias,source,inputs,saveAs],defaults:{tab:'page',source:'return document.title;',saveAs:'result'}},
    'wait.ready':{title:'Дождаться загрузки',group:'Ожидание',fields:[alias,timeout],defaults:{tab:'page',timeout:30}},
    'wait.element':{title:'Дождаться элемента DOM',group:'Ожидание',fields:[alias,field('selector','CSS-селектор'),timeout],defaults:{tab:'page',selector:'body',timeout:30}},
    'wait.condition':{title:'Дождаться условия JS',group:'Ожидание',fields:[alias,source,inputs,timeout],defaults:{tab:'page',source:'return document.readyState === "complete";',timeout:30}},
    'wait.delay':{title:'Задержка',group:'Ожидание',fields:[field('seconds','Секунды','number',{min:0,max:120})],defaults:{seconds:1}},
    'variable.set':{title:'Записать переменную',group:'Данные',fields:[field('name','Имя переменной','variable'),field('value','Значение (JSON)','json')],defaults:{name:'value',value:null}},
    'condition':{title:'Условие',group:'Логика',fields:[field('variable','Переменная','variable'),field('equals','Равно (JSON)','json')],branches:[['then','Да'],['else','Нет']],defaults:{variable:'value',equals:true,then:[],else:[]}},
    'loop':{title:'Цикл',group:'Логика',fields:[field('count','Количество повторов','number',{min:1,max:100})],branches:[['steps','Тело цикла']],defaults:{count:2,steps:[{type:'log',message:'Итерация'}]}},
    'log':{title:'Запись в журнал',group:'Данные',fields:[field('message','Сообщение','code')],defaults:{message:'Событие'}},
    'web.collect':{title:'AI: сбор данных со страниц',group:'Браузер',fields:[alias,field('urls','Переменная списка URL','variable'),field('query','Задача извлечения','code'),field('fields','Поля text/url','json'),field('hosts','Разрешённые домены (массив JSON)','json'),field('limit','Лимит страниц','number',{min:1,max:10}),field('timeout','Ожидание ответа, сек.','number',{min:5,max:7200}),field('saveAs','Результат в','variable')],defaults:{tab:'agent',urls:'sites',query:'Собери заголовки и ссылки',fields:{title:'text',url:'url'},hosts:['example.com'],limit:5,timeout:600,saveAs:'result'}},
    'text.match':{title:'Проверить ключ этапа',group:'Данные',fields:[field('variable','Текст ответа','variable'),field('marker','Ключ'),field('saveAs','Результат boolean в','variable')],defaults:{variable:'result',marker:'TASK_DONE',saveAs:'completed'}},
    'text.marker':{title:'Проверить маркер завершения',group:'Данные',fields:[field('variable','Текст ответа','variable'),field('done','Маркер задачи'),field('all','Маркер всех задач'),field('saveAs','Результат в','variable')],defaults:{variable:'report',done:'COLLECTION_COMPLETED',all:'ALL_COLLECTIONS_COMPLETED',saveAs:'chatStatus'}},
    'json.validate':{title:'JSON: строгая схема ответа',group:'Данные',fields:[field('variable','Переменная с ответом','variable'),field('schema','Обязательные поля и типы','json'),field('saveAs','Результат в','variable')],defaults:{variable:'review',schema:{completed:'boolean',reason:'string'},saveAs:'verdict'}},
    'control.try':{title:'Обработка известной ошибки',group:'Логика',fields:[field('codes','Допустимые коды ошибок (JSON массив)','json'),field('errorAs','Ошибка в переменную','variable')],branches:[['steps','Попытка'],['onError','При известной ошибке']],defaults:{codes:['response.format'],errorAs:'error',steps:[{type:'log',message:'Попытка'}],onError:[{type:'log',message:'Обработка ошибки'}]}},
    'task.result':{title:'Итог задачи (последний блок)',group:'Логика',fields:[field('variable','Переменная boolean','variable')],defaults:{variable:'completed'}}
  };
  const clone = value => JSON.parse(JSON.stringify(value));
  const own = (obj,key) => Object.prototype.hasOwnProperty.call(obj,key);
  const object = value => value !== null && typeof value === 'object' && !Array.isArray(value);
  const identifier = /^[A-Za-z_][A-Za-z0-9_]{0,63}$/;
  function spec(type) {
    if (!own(specs,type)) throw new Error('Неизвестный блок: '+String(type));
    return specs[type];
  }
  function create(type) { return {type,...clone(spec(type).defaults)}; }
  function inspect(plan) {
    if (!object(plan) || plan.version!==1 || typeof plan.name!=='string' || !Array.isArray(plan.steps)) {
      throw new Error('Нужен JSON версии 1 с name и steps.');
    }
    let count=0;
    const visit=(list,depth,ancestors)=>{
      if (!Array.isArray(list) || depth>8) throw new Error('Неверная вложенность (максимум 8).');
      for (const step of list) {
        if (!object(step) || typeof step.type!=='string') throw new Error('Блок должен быть объектом с type.');
        if (++count>200) throw new Error('Максимум 200 блоков.');
        const definition=spec(step.type);
        let next=ancestors;
        if(step.type==='workflow.call'){
          if(typeof step.workflowName!=='string'||!step.workflowName.trim()||step.workflowName.length>120||ancestors.includes(step.workflowName)||ancestors.length>=5||!Array.isArray(step.steps)||!step.steps.length)throw new Error('Цикл вызовов, неверное имя или глубина дочернего сценария.');
          next=[...ancestors,step.workflowName];
        }
        for (const [key] of definition.branches||[]) {
          if (step[key]===undefined && key==='else') continue;
          visit(step[key],depth+1,next);
        }
      }
    };
    visit(plan.steps,0,[plan.name]);
    return count;
  }
  function parse(raw) { const plan=JSON.parse(raw); inspect(plan); return plan; }
  function normalizeImport(value) {
    if(typeof value!=='string')throw new Error('Вставьте JSON сценария.');
    let raw=value.trim();
    const fenced=raw.match(/^\x60\x60\x60json\s*\r?\n([\s\S]*?)\r?\n\x60\x60\x60$/i);
    if(fenced)raw=fenced[1].trim();
    if(new TextEncoder().encode(raw).length>256000)throw new Error('JSON превышает 256000 байт.');
    const plan=parse(raw);
    if(!plan.steps.length)throw new Error('Сценарий должен содержать блоки.');
    return raw;
  }
  function serialize(plan) { inspect(plan); return JSON.stringify(plan,null,2); }
  // Paths alternate step index / branch key, rooted at plan.steps.
  function listAt(plan,path) {
    if (!Array.isArray(path) || path.length%2!==0) throw new Error('Неверный путь списка.');
    let list=plan.steps;
    for(let i=0;i<path.length;i+=2) {
      const index=path[i], key=path[i+1];
      if (!Number.isInteger(index)||index<0||index>=list.length) throw new Error('Блок не найден.');
      const step=list[index];
      if (!(spec(step.type).branches||[]).some(([k])=>k===key)) throw new Error('Ветка не найдена.');
      if (step[key]===undefined && key==='else') step[key]=[];
      list=step[key];
      if (!Array.isArray(list)) throw new Error('Неверная ветка.');
    }
    return list;
  }
  function stepAt(plan,path) {
    const list=listAt(plan,path.slice(0,-1)), index=path[path.length-1];
    if (!Number.isInteger(index)||index<0||index>=list.length) throw new Error('Блок не найден.');
    return list[index];
  }
  function edit(plan,operation,path,value) {
    const next=clone(plan);
    if (operation==='add'||operation==='insert') {
      const list=listAt(next,operation==='add'?path:path.slice(0,-1));
      const index=operation==='add'?list.length:path[path.length-1];
      if(!Number.isInteger(index)||index<0||index>list.length)throw new Error('Неверная позиция нового блока.');
      list.splice(index,0,create(value));inspect(next);
      return {plan:next,selected:operation==='add'?[...path,index]:path.slice()};
    }
    const parent=path.slice(0,-1), list=listAt(next,parent), index=path[path.length-1];
    stepAt(next,path);
    let selected=path;
    if (operation==='remove') { list.splice(index,1); selected=list.length?[...parent,Math.min(index,list.length-1)]:null; }
    else if (operation==='duplicate') { list.splice(index+1,0,clone(list[index])); selected=[...parent,index+1]; }
    else if (operation==='move') {
      if (value!==-1&&value!==1) throw new Error('Неверное направление.');
      const to=index+value;
      if (to<0||to>=list.length) return {plan:next,selected:path};
      const [step]=list.splice(index,1); list.splice(to,0,step); selected=[...parent,to];
    } else if (operation==='replace') {
      if (!object(value)||value.type!==list[index].type) throw new Error('Тип блока не совпадает.');
      list[index]=clone(value);
    } else throw new Error('Неизвестная операция.');
    inspect(next);
    return {plan:next,selected};
  }
  function collect(plan) {
    const tabs=new Set(), variables=new Set();
    function visit(list) {
      for(const s of list) {
        if (['tab.open','tab.bind','ai.newChat'].includes(s.type)&&typeof s.tab==='string'&&identifier.test(s.tab)) tabs.add(s.tab);
        if (['variable.set','variable.template'].includes(s.type)&&typeof s.name==='string'&&identifier.test(s.name)) variables.add(s.name);
        if (['js.execute','ai.ask','json.parse','variable.get','prompt.render','data.get','data.exists','data.archive','workflow.call','json.validate','text.marker','text.match','web.collect'].includes(s.type)&&typeof s.saveAs==='string'&&identifier.test(s.saveAs)) variables.add(s.saveAs);
        for(const [key] of spec(s.type).branches||[]) if (Array.isArray(s[key])) visit(s[key]);
      }
    }
    visit(plan.steps); return {tabs:[...tabs].sort(),variables:[...variables].sort()};
  }
  function readField(def,raw) {
    if (def.kind==='mapping') {
      if (!Array.isArray(raw)) throw new Error('Ожидается список входных переменных.');
      const out=Object.create(null);
      for(const pair of raw) {
        const key=pair[0].trim(),value=pair[1].trim();
        if (!identifier.test(key)||!identifier.test(value)) throw new Error('Входные имена и переменные: латиница, цифры и _.');
        if (own(out,key)) throw new Error('Повтор входного имени: '+key);
        out[key]=value;
      }
      if (Object.keys(out).length>32) throw new Error('Максимум 32 входа.');
      return Object.keys(out).length?out:undefined;
    }
    if(def.kind==='files'){
      if(!Array.isArray(raw))throw Error('Неверные вложения.');
      if(!raw.length)return undefined;
      if(typeof SimpleAutomation!=='undefined')return SimpleAutomation.validateFiles(raw);
      return clone(raw);
    }
    if (def.optional && raw.trim()==='') return undefined;
    if(def.kind==='choice'){
      if(!def.choices.some(([key])=>key===raw))throw Error('Неверный выбор: '+def.label);
      return raw;
    }
    if (def.kind==='json') return JSON.parse(raw);
    if (def.kind==='number') {
      if (!/^\d+$/.test(raw.trim())) throw new Error(def.label+': нужно целое число.');
      const value=Number(raw);
      if (!Number.isSafeInteger(value)||value<def.min||value>def.max) throw new Error(def.label+': '+def.min+'–'+def.max+'.');
      return value;
    }
    if (def.kind==='alias'||def.kind==='variable') {
      const value=raw.trim();
      if (!identifier.test(value)) throw new Error(def.label+': латиница, цифры и _, первый символ не цифра.');
      return value;
    }
    if (def.kind==='url') {
      const value=raw.trim(), parsed=new URL(value);
      if (!['http:','https:'].includes(parsed.protocol)||!parsed.hostname||parsed.username||parsed.password||value.length>16000) throw new Error('Требуется HTTP(S)-URL без логина и пароля.');
      return value;
    }
    if (!raw.trim()) throw new Error('Заполните: '+def.label);
    return raw;
  }
  function applyFields(step,values) {
    const next=clone(step);
    for(const def of spec(step.type).fields) {
      if (!own(values,def.key)) throw new Error('Нет поля '+def.key);
      const value=readField(def,values[def.key]);
      if (value===undefined) delete next[def.key]; else next[def.key]=value;
    }
    return next;
  }
  function summary(step) {
    switch(step.type) {
      case 'ai.newChat': return step.service+' · '+step.tab;
      case 'ai.ask': return step.tab+' → '+step.saveAs;
      case 'ai.close': return step.tab;
      case 'data.get': case 'data.exists': case 'data.put': case 'data.delete': return step.namespace+'.'+step.key;
      case 'data.archive': return step.namespace+' ← '+step.variable;
      case 'workflow.call': return step.workflowName+' → '+step.saveAs;
      case 'prompt.render': return step.promptID+' v'+step.promptVersion+' → '+step.saveAs;
      case 'variable.template': return step.name;
      case 'task.result': return step.variable;
      case 'control.try': return (step.codes||[]).join(', ');
      case 'text.marker': case 'json.validate': case 'json.parse': case 'variable.get': return step.variable+' → '+step.saveAs;
      case 'loop.while': return step.variable+' == '+JSON.stringify(step.equals)+' · max '+step.maxIterations;
      case 'tab.open': case 'tab.bind': return (step.tab||'—')+' · '+(step.url||'—');
      case 'js.execute': return (step.tab||'—')+(step.saveAs?' → '+step.saveAs:'');
      case 'wait.ready': case 'wait.condition': return (step.tab||'—')+' · '+(step.timeout??30)+' сек.';
      case 'wait.element': return (step.tab||'—')+' · '+(step.selector||'—');
      case 'tab.close': return step.tab||'—';
      case 'wait.delay': return String(step.seconds)+' сек.';
      case 'variable.set': return step.name||'—';
      case 'condition': return (step.variable||'—')+' == '+JSON.stringify(step.equals);
      case 'loop': return String(step.count)+' повторов';
      case 'log': return step.message||'—';
      default:return '';
    }
  }

  // The graph is a read-only projection of the native structured plan.
  function graphLayout(plan) {
    inspect(plan);
    const nodes=[],edges=[];
    const W=176,H=100,G=28,JOIN=40,STEP=142,LANE=94;
    function put(kind,path,x,y,w,h,extra={}) {
      const n={id:'n'+nodes.length,kind,path:path.slice(),x,y,w,h,...extra};
      nodes.push(n);return n;
    }
    function link(from,to,label='',kind='flow',routeY=null){
      edges.push({from:from.id,to:to.id,label,kind,routeY});
    }
    const start=put('start',[],64,82,88,54,{label:'Старт'});
    function sequence(list,path,x,y,depth) {
      function insertion(index,x){
        return put('insert',[...path,index],x,y,G,G,{label:'Добавить блок',
          blocked:depth>8||(index===list.length&&list[list.length-1]?.type==='task.result')});
      }
      let gap=insertion(0,x);
      const entry=gap;
      let bottom=y+G/2;
      list.forEach((s,i)=>{
        const p=[...path,i],def=spec(s.type);
        const block=put('step',p,gap.x+STEP,y,W,H,{type:s.type,group:def.group,label:def.title,summary:summary(s)});
        link(gap,block);bottom=Math.max(bottom,y+H/2);
        let tail=block;
        if(def.branches?.length){
          const branches=[];
          let laneY=y;
          for(const [key,label] of def.branches){
            const branch=sequence(s[key]||[],[...p,key],block.x+W/2+96,laneY,depth+1);
            link(block,branch.entry,label,'branch');
            branches.push(branch);
            bottom=Math.max(bottom,branch.bottom);
            laneY=branch.bottom+LANE;
          }
          const loop=s.type==='loop'||s.type==='loop.while';
          const joinX=Math.max(...branches.map(b=>b.exit.x+b.exit.w/2))+96;
          const join=put('join',p,joinX,y,JOIN,JOIN,{label:loop?'Выход из цикла':'Далее'});
          for(const branch of branches)link(branch.exit,join,'','merge');
          if(loop){
            const routeY=bottom+40;
            link(branches[0].exit,block,'Повтор','repeat',routeY);
            bottom=routeY+18;
          }
          tail=join;bottom=Math.max(bottom,y+JOIN/2+20);
        }
        gap=insertion(i+1,tail.x+(tail.kind==='join'?78:STEP));
        link(tail,gap);
      });
      return {entry,exit:gap,bottom};
    }
    const list=sequence(plan.steps,[],160,82,0);
    const end=put('end',[],list.exit.x+96,82,88,54,{label:'Финиш'});
    link(start,list.entry);link(list.exit,end);
    return {nodes,edges,width:Math.max(640,...nodes.map(n=>n.x+n.w/2+36)),height:Math.max(300,list.bottom+72)};
  }
  function edgePath(edge,nodes) {
    const a=nodes.get(edge.from),b=nodes.get(edge.to);
    if(edge.kind==='repeat'){
      return 'M '+a.x+' '+(a.y+a.h/2)+' V '+edge.routeY+' H '+b.x+' V '+(b.y+b.h/2);
    }
    const x1=a.x+a.w/2,y1=a.y,x2=b.x-b.w/2,y2=b.y;
    if(y1===y2)return 'M '+x1+' '+y1+' H '+x2;
    if(edge.kind==='merge')return 'M '+x1+' '+y1+' H '+(x2-26)+' V '+y2+' H '+x2;
    const dx=Math.max(12,(x2-x1)*.52);
    return 'M '+x1+' '+y1+' C '+(x1+dx)+' '+y1+' '+(x2-dx)+' '+y2+' '+x2+' '+y2;
  }

  function mount({source,onChange,onError,pickFiles}) {
    const byId=id=>document.getElementById(id);
    const node=(tag,text,cls)=>{const n=document.createElement(tag);if(text!==undefined)n.textContent=text;if(cls)n.className=cls;return n;};
    const root=byId('workflowTree'), inspector=byId('workflowInspector'), name=byId('workflowName');
    const visual=byId('workflowVisual'), raw=byId('workflowRaw'), notice=byId('workflowEditorNotice');
    let plan=null, selected=null, insertion=null, mode='visual', dirty=false, locked=false, fields=[];
    let zoom=1,graph=null,stage=null,sizer=null,drag=null;
    const error=message=>{notice.textContent=message||'';notice.classList.toggle('error',Boolean(message));};
    const guard=()=>!locked;
    const notify=()=>{syncLock();onChange();};
    function syncLock() {
      byId('workflowVisualMode').disabled=locked;
      byId('workflowJSONMode').disabled=locked;
      name.disabled=locked||!plan;
      for(const control of visual.querySelectorAll('input,textarea,select,button')) {
        control.disabled=locked||control.dataset.boundary==='1';
      }
      if(!locked && plan) name.disabled=false;
      const apply=byId('workflowApplyBlock'), cancel=byId('workflowCancelBlock');
      if(apply) apply.disabled=locked||!dirty;
      if(cancel) cancel.disabled=locked||!dirty;
      source.readOnly=locked;
    }
    function updateMode() {
      visual.hidden=mode!=='visual';raw.hidden=mode!=='json';
      for(const [id,active] of [['workflowVisualMode',mode==='visual'],['workflowJSONMode',mode==='json']]) {
        byId(id).classList.toggle('primary',active);
        byId(id).setAttribute('aria-pressed',String(active));
      }
    }
    function discardDraft() {
      if(!dirty) return true;
      if(!window.confirm('Отменить неприменённые изменения блока?')) return false;
      dirty=false;error('');drawInspector();notify();return true;
    }
    function commit(next,path) {
      const serialized=serialize(next); // check before mutating visible state
      plan=next;selected=path;insertion=null;source.value=serialized;dirty=false;error('');
      render();notify();
    }
    function mutation(operation,path,value) {
      if(!guard()||!discardDraft())return;
      try {const result=edit(plan,operation,path,value);commit(result.plan,result.selected);}
      catch(e){error(e.message);notify();}
    }
    function btn(label,action,title,boundary=false) {
      const n=node('button',label);n.type='button';
      if(title){n.title=title;n.setAttribute('aria-label',title);}
      if(boundary)n.dataset.boundary='1';
      n.addEventListener('click',()=>{if(guard())action();});return n;
    }

    const same=(a,b)=>a&&b&&JSON.stringify(a)===JSON.stringify(b);
    const groups={
      'AI':['ai','AI'],'Браузер':['browser','↗'],'Данные':['data','{ }'],
      'Логика':['logic','◇'],'Хранилище':['storage','▤'],'Ожидание':['wait','◷']
    };
    function groupInfo(group){return groups[group]||['data','•'];}
    function selectStep(path) {
      if(same(path,selected)&&!insertion)return;
      if(!discardDraft())return;
      selected=path;insertion=null;error('');render();notify();
    }
    function selectInsert(path) {
      if(!discardDraft())return;
      selected=null;insertion=path;error('');render();notify();
      byId('workflowNodeSearch')?.focus();
    }
    function drawPalette(){
      const target=insertion.slice();
      const seq=listAt(clone(plan),target.slice(0,-1)),index=target[target.length-1];
      inspector.append(node('h3','Добавить блок'),node('p','Выберите действие. Оно будет вставлено в указанное место.','muted'));
      const search=node('input');search.id='workflowNodeSearch';search.type='search';search.placeholder='Поиск блоков…';search.setAttribute('aria-label','Поиск блоков');
      const list=node('div',undefined,'wf-palette');
      function drawOptions(){
        const q=search.value.toLocaleLowerCase().trim();
        list.replaceChildren();
        const categories=new Map();
        for(const [type,def] of Object.entries(specs)){
          if(type==='task.result'&&(target.length!==1||index!==seq.length||seq.some(s=>s.type==='task.result')))continue;
          if(target.length>=17&&def.branches)continue;
          if(![def.title,type,def.group].join(' ').toLocaleLowerCase().includes(q))continue;
          if(!categories.has(def.group)){
            const group=node('div',undefined,'wf-palette-group');
            group.append(node('h4',def.group));categories.set(def.group,group);list.append(group);
          }
          const [color,glyph]=groupInfo(def.group);
          const option=btn('',()=>mutation('insert',target,type));
          option.className='wf-palette-option';
          option.append(node('span',glyph,'wf-symbol '+color),node('span',def.title));
          option.title=type;categories.get(def.group).append(option);
        }
        if(!list.children.length)list.append(node('p','Нет подходящих блоков','muted'));
        syncLock();
      }
      search.addEventListener('input',drawOptions);
      inspector.append(search,list,btn('Отмена',()=>{insertion=null;render();notify();}));
      drawOptions();
    }
    function svg(tag,attrs={}){
      const e=document.createElementNS('http://www.w3.org/2000/svg',tag);
      for(const [k,v] of Object.entries(attrs))e.setAttribute(k,String(v));return e;
    }
    function drawGraph(){
      const previousX=root.scrollLeft,previousY=root.scrollTop;
      graph=graphLayout(plan);
      sizer=node('div',undefined,'wf-graph-sizer');
      stage=node('div',undefined,'wf-graph-stage');
      stage.style.width=graph.width+'px';stage.style.height=graph.height+'px';
      const canvas=svg('svg',{width:graph.width,height:graph.height,viewBox:'0 0 '+graph.width+' '+graph.height,'aria-hidden':'true',class:'wf-wires'});
      const defs=svg('defs');
      for(const [id,color] of [['wf-arrow','#9ca3af'],['wf-repeat-arrow','#a78bfa']]){
        const marker=svg('marker',{id,viewBox:'0 0 10 10',refX:9,refY:5,markerWidth:6,markerHeight:6,orient:'auto'});
        marker.append(svg('path',{d:'M 0 0 L 10 5 L 0 10 Z',fill:color}));defs.append(marker);
      }
      canvas.append(defs);
      const positions=new Map(graph.nodes.map(n=>[n.id,n]));
      for(const edge of graph.edges){
        const a=positions.get(edge.from),b=positions.get(edge.to);
        canvas.append(svg('path',{d:edgePath(edge,positions),class:'wf-wire '+edge.kind,'marker-end':edge.kind==='repeat'?'url(#wf-repeat-arrow)':'url(#wf-arrow)'}));
        if(edge.label){
          const label=svg('text',{x:edge.kind==='repeat'?(a.x+b.x)/2:(a.x+a.w/2+b.x-b.w/2)/2,y:edge.kind==='repeat'?edge.routeY-8:(a.y+b.y)/2-12,class:'wf-wire-label','text-anchor':'middle'});
          label.textContent=edge.label;canvas.append(label);
        }
      }
      stage.append(canvas);
      for(const n of graph.nodes){
        let item;
        if(n.kind==='step'){
          const [color,glyph]=groupInfo(n.group);
          item=btn('',()=>selectStep(n.path),n.label);
          item.className='wf-graph-node wf-step '+(same(n.path,selected)?'selected':'');
          item.setAttribute('aria-pressed',String(Boolean(same(n.path,selected))));
          const topline=node('span',undefined,'wf-node-top');
          topline.append(node('span',glyph,'wf-symbol '+color),node('span',n.group,'wf-node-category'));
          item.append(topline,node('strong',n.label,'wf-node-title'),node('small',n.summary||n.type,'wf-node-summary'));
          item.title=n.label+' · '+(n.summary||n.type);
        }else if(n.kind==='insert'){
          item=btn('+',()=>selectInsert(n.path),'Добавить блок',n.blocked);
          item.className='wf-graph-node wf-insert'+(same(n.path,insertion)?' selected':'');
          if(n.blocked)item.title='Вставка в эту позицию недоступна';
        }else{
          item=node('div',n.kind==='join'?'→':n.label,'wf-graph-node wf-terminal '+n.kind);
          item.setAttribute('aria-label',n.label);item.title=n.label;
          if(n.kind==='join')item.append(node('span',n.label,'wf-join-label'));
        }
        item.style.left=(n.x-n.w/2)+'px';item.style.top=(n.y-n.h/2)+'px';
        item.style.width=n.w+'px';item.style.height=n.h+'px';
        stage.append(item);
      }
      sizer.append(stage);root.replaceChildren(sizer);applyZoom();
      root.scrollLeft=previousX;root.scrollTop=previousY;
    }
    function applyZoom(){
      if(!graph||!stage||!sizer)return;
      sizer.style.width=Math.ceil(graph.width*zoom)+'px';sizer.style.height=Math.ceil(graph.height*zoom)+'px';
      stage.style.transform='scale('+zoom+')';
      stage.style.left=Math.max(0,(root.clientWidth-graph.width*zoom)/2)+'px';
      stage.style.top=Math.max(0,(root.clientHeight-graph.height*zoom)/2)+'px';
      byId('workflowZoomValue').textContent=Math.round(zoom*100)+'%';
    }
    function setZoom(value,centerX=root.clientWidth/2,centerY=root.clientHeight/2){
      if(!graph)return;
      const x=(root.scrollLeft+centerX-stage.offsetLeft)/zoom,y=(root.scrollTop+centerY-stage.offsetTop)/zoom;
      const fit=Math.min((root.clientWidth-24)/graph.width,(root.clientHeight-24)/graph.height);
      const minimum=Math.max(.001,Math.min(.15,fit>0?fit:.15));
      zoom=Math.min(1.6,Math.max(minimum,value));applyZoom();
      root.scrollLeft=x*zoom+stage.offsetLeft-centerX;root.scrollTop=y*zoom+stage.offsetTop-centerY;
    }
    byId('workflowZoomIn').addEventListener('click',()=>setZoom(zoom*1.2));
    byId('workflowZoomOut').addEventListener('click',()=>setZoom(zoom/1.2));
    byId('workflowZoomReset').addEventListener('click',()=>setZoom(1));
    byId('workflowFit').addEventListener('click',()=>{
      if(!graph||!root.clientWidth||!root.clientHeight)return;
      setZoom(Math.min(1,(root.clientWidth-24)/graph.width,(root.clientHeight-24)/graph.height),0,0);
      root.scrollLeft=0;root.scrollTop=0;
    });
    if(typeof ResizeObserver==='function')new ResizeObserver(()=>applyZoom()).observe(root);
    root.addEventListener('wheel',e=>{
      if(!e.ctrlKey&&!e.metaKey)return;
      e.preventDefault();const bounds=root.getBoundingClientRect();
      setZoom(zoom*Math.exp(-e.deltaY*.002),e.clientX-bounds.left,e.clientY-bounds.top);
    },{passive:false});
    root.addEventListener('pointerdown',e=>{
      if(e.button!==0||e.target.closest('button'))return;
      drag={id:e.pointerId,x:e.clientX,y:e.clientY,left:root.scrollLeft,top:root.scrollTop};
      root.setPointerCapture(e.pointerId);root.classList.add('panning');e.preventDefault();
    });
    root.addEventListener('pointermove',e=>{
      if(!drag||drag.id!==e.pointerId)return;
      root.scrollLeft=drag.left+drag.x-e.clientX;root.scrollTop=drag.top+drag.y-e.clientY;
    });
    function stopPan(e){if(drag?.id===e.pointerId){drag=null;root.classList.remove('panning');}}
    root.addEventListener('pointerup',stopPan);root.addEventListener('pointercancel',stopPan);root.addEventListener('lostpointercapture',stopPan);
    function markDirty(){if(locked)return;dirty=true;error('');notify();}
    function drawInspector() {
      inspector.replaceChildren();fields=[];
      const opened=Boolean(insertion||selected);
      inspector.hidden=!opened;inspector.parentElement.classList.toggle('has-inspector',opened);
      if(!opened)return;
      const bar=node('div',undefined,'wf-inspector-bar');
      bar.append(node('span',insertion?'Библиотека блоков':'Настройки блока'),btn('×',()=>{
        if(!discardDraft())return;
        selected=null;insertion=null;render();notify();
      },'Закрыть панель параметров'));
      inspector.append(bar);
      if(insertion){drawPalette();return;}
      const step=stepAt(plan,selected), def=spec(step.type), hints=collect(plan);
      inspector.append(node('h3',def.title),node('small',step.type,'muted'));
      const aliases=node('datalist');aliases.id='wfAliases';
      const variables=node('datalist');variables.id='wfVariables';
      for(const [list,values] of [[aliases,hints.tabs],[variables,hints.variables]])for(const value of values){const o=node('option');o.value=value;list.append(o);}
      inspector.append(aliases,variables);
      for(const d of def.fields) {
        const wrap=node('div',undefined,'wf-field'), label=node('label',d.label), id='wf-field-'+d.key;
        label.htmlFor=id;wrap.append(label);
        if(d.kind==='files'){
          let files=Array.isArray(step[d.key])?clone(step[d.key]):[];
          if(step[d.key]!==undefined&&!Array.isArray(step[d.key])){
            wrap.append(node('p','Исправьте неверный список в JSON.','muted'));fields.push([d,()=>{throw Error('Неверные вложения.');}]);inspector.append(wrap);continue;
          }
          const list=node('div',undefined,'ai-file-list');
          const add=btn('+ Выбрать файлы',async()=>{
            if(!pickFiles||locked)return;
            add.disabled=true;
            const before=plan,path=selected.slice();
            try{
              const picked=await pickFiles();
              if(locked||plan!==before||!same(path,selected)||!list.isConnected)return;
              if(picked.length){files=SimpleAutomation.validateFiles([...files,...picked]);draw();markDirty();}
            }catch(e){error(e.message);}
            finally{syncLock();}
          });
          function draw(){
            list.replaceChildren();
            if(!files.length)list.append(node('small','Нет вложений','muted'));
            for(const f of files){
              const r=node('div',undefined,'ai-file-row');
              const info=node('span',undefined,'ai-file-info');info.append(node('strong',f.name),node('small',(f.size/1_000_000).toFixed(2)+' МБ'));
              r.append(info,btn('×',()=>{files=files.filter(x=>x.id!==f.id);draw();markDirty();},'Убрать вложение'));list.append(r);
            }
          }
          draw();wrap.append(list,add,node('small','Файлы копируются локально и отправляются вместе с этим сообщением.','muted'));
          fields.push([d,()=>files]);
        } else if(d.kind==='mapping') {
          const rows=node('div',undefined,'wf-mapping');rows.id=id;
          const values=object(step[d.key])?Object.entries(step[d.key]):[];
          if(step[d.key]!==undefined&&!object(step[d.key])) {
            wrap.append(node('p','Некорректный inputs. Исправьте в JSON.','wf-empty'));fields.push([d,()=>{throw new Error('Исправьте inputs в JSON.');}]);inspector.append(wrap);continue;
          }
          function addPair(key='',value='') {
            const row=node('div',undefined,'wf-pair'), k=node('input'), v=node('input');
            k.value=String(key);k.placeholder='Имя входа';k.setAttribute('aria-label','Имя входа');
            v.value=String(value);v.placeholder='Переменная';v.setAttribute('aria-label','Имя переменной');v.setAttribute('list','wfVariables');
            k.addEventListener('input',markDirty);v.addEventListener('input',markDirty);
            row.append(k,v,btn('×',()=>{row.remove();markDirty();},'Удалить вход'));rows.append(row);
          }
          values.forEach(([k,v])=>addPair(k,v));
          wrap.append(rows,btn('+ Вход',()=>{addPair();markDirty();},'Добавить входную переменную'),
            node('small','В скрипте: input.имя_входа. Подсказки не гарантируют, что переменная уже создана.','muted'));
          fields.push([d,()=>[...rows.children].map(row=>[row.children[0].value,row.children[1].value])]);
        } else {
          const input=node(d.kind==='choice'?'select':['code','json'].includes(d.kind)?'textarea':'input');input.id=id;
          if(input.tagName==='TEXTAREA'){input.rows=d.kind==='code'?5:3;input.spellcheck=false;}
          else if(d.kind==='choice'){for(const [value,title] of d.choices){const option=node('option',title);option.value=value;input.append(option);}}
          else {input.type='text';if(d.kind==='number')input.inputMode='numeric';}
          const value=step[d.key];
          input.value=d.kind==='json'?(value===undefined?'':JSON.stringify(value,null,2)):String(value??d.default??'');
          if(d.kind==='alias')input.setAttribute('list','wfAliases');
          if(d.kind==='variable')input.setAttribute('list','wfVariables');
          if(d.optional)input.placeholder='Необязательно';
          input.addEventListener('input',markDirty);wrap.append(input);fields.push([d,()=>input.value]);
        }
        inspector.append(wrap);
      }
      const actions=node('div',undefined,'toolbar');
      const apply=btn('Применить',()=>{
        try {
          const values=Object.fromEntries(fields.map(([d,get])=>[d.key,get()]));
          const next=applyFields(stepAt(plan,selected),values);
          const result=edit(plan,'replace',selected,next);commit(result.plan,result.selected);
        } catch(e){error(e.message);if(onError)onError(e.message);notify();}
      });
      apply.className='primary';apply.id='workflowApplyBlock';
      const cancel=btn('Отменить правки',()=>{dirty=false;error('');drawInspector();notify();});cancel.id='workflowCancelBlock';
      if(def.fields.length)actions.append(apply,cancel);
      const index=selected[selected.length-1],siblings=listAt(plan,selected.slice(0,-1));
      actions.append(btn('← Раньше',()=>mutation('move',selected,-1),'Переместить раньше',index===0),
        btn('Позже →',()=>mutation('move',selected,1),'Переместить позже',index===siblings.length-1),
        btn('Дублировать',()=>mutation('duplicate',selected)),btn('Удалить',()=>{
        if(window.confirm('Удалить блок вместе с вложенными ветками?'))mutation('remove',selected);
      }));
      inspector.append(actions);
    }
    function render() {
      if(!plan)return;
      name.value=plan.name;byId('workflowMaxSeconds').value=plan.maxSeconds??900;byId('workflowBlockCount').textContent=inspect(plan)+' блоков';
      drawInspector();drawGraph();syncLock();
    }
    function load(rawValue=source.value,preferredMode=mode) {
      source.value=rawValue;dirty=false;selected=null;insertion=null;zoom=1;root.scrollLeft=0;root.scrollTop=0;error('');
      try{plan=parse(rawValue);mode=preferredMode;render();}
      catch(e){plan=null;graph=null;stage=null;sizer=null;mode='json';root.replaceChildren();inspector.replaceChildren();error('Визуальный режим недоступен: '+e.message);}
      updateMode();notify();
    }
    name.addEventListener('input',()=>{
      if(!guard()||!plan)return;
      plan.name=name.value;source.value=serialize(plan);notify();
    });
    byId('workflowMaxSeconds').addEventListener('change',()=>{
      if(!guard()||!plan)return;
      const n=Number(byId('workflowMaxSeconds').value);
      if(!Number.isInteger(n)||n<60||n>14400){error('Время запуска: 60–14400 секунд.');byId('workflowMaxSeconds').value=plan.maxSeconds??900;return;}
      plan.maxSeconds=n;source.value=serialize(plan);notify();
    });
    byId('workflowVisualMode').addEventListener('click',()=>{
      if(!guard()||mode==='visual')return;load(source.value,'visual');
    });
    byId('workflowJSONMode').addEventListener('click',()=>{
      if(!guard()||mode==='json'||!discardDraft())return;
      mode='json';error('');updateMode();notify();
    });
    source.addEventListener('input',()=>{if(mode==='json'){error('');notify();}});
    load(source.value,'visual');
    return {
      load,
      canReplace:()=>guard()&&discardDraft(),
      hasDraft:()=>dirty,
      setLocked(value){locked=Boolean(value);syncLock();},
      mode:()=>mode
    };
  }
  return {specs,create,parse,normalizeImport,serialize,inspect,listAt,stepAt,edit,collect,applyFields,summary,graphLayout,edgePath,mount};
})();
if(typeof module!=='undefined'&&module.exports)module.exports=WorkflowEditor;

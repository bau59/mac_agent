'use strict';
// A single adapter, parameterized by the scenario. Never infer the project from
// sidebar text, never switch to a different project or silently fall back to Chat.
function macAgentChatGPT(input,op){
 const context=input?.chat;
 if(!context||!['chat','work'].includes(context.mode))throw Error('Не указаны настройки ChatGPT.');
 const start=new URL(context.url),actual=new URL(location.href);
 const project=/^\/g\/g-p-([a-f0-9]{32})(?:-[^/]+)?\/project$/.exec(start.pathname);
 const temporary=start.searchParams.get('temporary-chat')==='true';
 const fresh=actual.href===start.href;
 const chatPath=project?new RegExp('^/g/g-p-'+project[1]+'(?:-[^/]+)?/c/[a-f0-9-]+/?$','i'):/^\/c\/[a-f0-9-]+\/?$/i;
 const chat=chatPath.test(actual.pathname)&&temporary===(actual.searchParams.get('temporary-chat')==='true');
 const valid=actual.origin==='https://chatgpt.com'&&(fresh||chat);
 const wait={ready:false,busy:false,count:0,text:''};
 if(!valid){if(op==='inspect')return wait;if(op==='configure')return {configured:false};throw Error('Страница вне выбранной среды ChatGPT.');}
 const visible=e=>e.getClientRects().length>0;
 const norm=s=>String(s||'').replace(/\s+/g,' ').trim();
 const editors=[...document.querySelectorAll('[data-composer-markdown][contenteditable=true][role=textbox]')].filter(visible);
 const editor=editors.length===1?editors[0]:null;
 const label=editor?.getAttribute('aria-label')||'';
 const form=editor?.closest('form[data-thread-find-composer]');
 const modes=[...document.querySelectorAll('button[aria-pressed]')].filter(visible);
 const normal=modes.filter(b=>['Чат','Chat'].includes(norm(b.innerText)));
 const work=modes.filter(b=>['Работа','Work'].includes(norm(b.innerText)));
 const desired=context.mode==='work'?work:normal;
 const temporaryUI=[...document.querySelectorAll('button')].some(b=>visible(b)&&['Выйти из режима временного чата','Exit temporary chat'].includes(b.getAttribute('aria-label')));
 const normalLabel=['Спросить ChatGPT','Ask ChatGPT'].includes(label)||(temporary&&['Временный чат','Temporary chat'].includes(label));
 const workLabel=['Работайте с ChatGPT','Work with ChatGPT'].includes(label);
 const projectLabel=/^(Новый чат в |New chat in )/.test(label);
 const modeOK=fresh?(temporary?temporaryUI&&context.mode==='chat'&&normalLabel:
   desired.length===1&&desired[0].getAttribute('aria-pressed')==='true'&&(project?projectLabel:(context.mode==='work'?workLabel:normalLabel))):
   (context.mode==='work'?workLabel:normalLabel);
 const stop=[...document.querySelectorAll('button')].some(b=>visible(b)&&/^(Остановить|Stop)(?:\s|$)/i.test(b.getAttribute('aria-label')||''));
 const users=fresh?[]:[...document.querySelectorAll('[data-accepted-prompt-id]')];
 const user=users.at(-1),uid=user?.getAttribute('data-accepted-prompt-id')||'';
 const turn=user?.closest('[data-content-search-turn-key]');
 const sameTurn=!!turn&&turn.getAttribute('data-content-search-turn-key')===uid;
 const finals=sameTurn?[...turn.querySelectorAll('[data-chatgpt-assistant-response][data-final-response]')].filter(e=>{
   const key=e.getAttribute('data-chatgpt-search-unit-key')||'';
   return key.startsWith(uid+':')&&key.endsWith(':assistant')&&e.closest('[data-talvt-turn-state]')?.getAttribute('data-talvt-turn-state')==='complete'&&!!e.querySelector('[data-response-body]');
 }):[];
 const report=finals.length===1?finals[0].querySelector('[data-response-body]').innerText.trim():'';
 const complete=!!report&&!stop;
 const states=sameTurn?[...turn.querySelectorAll('[data-talvt-turn-state]')].map(e=>e.getAttribute('data-talvt-turn-state')):[];
 const cancelled=states.length===1&&states[0]==='cancelled'&&!stop&&!complete;
 const stateKey='macagent:chatgpt:turn:v3',draftKey='macagent:chatgpt:draft:v3';
 const read=k=>JSON.parse(sessionStorage.getItem(k)||'null');
 const write=(k,v)=>sessionStorage.setItem(k,JSON.stringify(v));
 const path=actual.pathname+actual.search;
 let state=read(stateKey);
 const pending=state?.pending;
 const count=fresh?0:(state?.path===path?state.count:0);
 const acceptedText=()=>{
   if(!user)return '';
   const units=[...user.querySelectorAll('[data-content-search-unit-key]')].filter(e=>{
     const k=e.getAttribute('data-content-search-unit-key')||'';
     return k.startsWith(uid+':')&&k.endsWith(':user');
   });
   if(units.length!==1)return '';
   return norm(units[0].innerText);
 };
 function matchesPrompt(expected){
   const a=acceptedText(),b=norm(expected);
   if(a===b)return true;
   const buttons=[...user.querySelectorAll('button[data-thread-find-skip=true][data-markdown-copy=exclude][aria-expanded]')];
   if(buttons.length!==1)return false;
   const caption=norm(buttons[0].innerText);
   return ['Показать ещё','Показать меньше','Свернуть','Show more','Show less'].includes(caption)&&(a===b+' … '+caption||a===b+' '+caption);
 }
 const acceptedNew=!!pending&&chat&&!!uid&&!pending.before.includes(uid)&&pending.start===start.href&&
   pending.mode===context.mode&&(pending.path===start.pathname+start.search||pending.path===path)&&matchesPrompt(pending.prompt);
 const known=!!state&&!pending&&state.path===path&&state.lastID===uid&&state.start===start.href&&state.mode===context.mode;
 const idle=valid&&!!editor&&modeOK&&!stop&&!pending&&(fresh||(complete&&known));
 const submit=()=>{
   const buttons=[...(form||document).querySelectorAll('button[type=submit]')].filter(b=>visible(b)&&['Отправить','Send','Send prompt'].includes(b.getAttribute('aria-label'))&&!b.disabled&&b.getAttribute('aria-disabled')!=='true');
   return buttons.length===1?buttons[0]:null;
 };
 const chips=()=>{
   // Only the active composer, not the sidebar or previous turns.
   if(!form)throw Error('Не найдено активное поле вложений.');
   return [...form.querySelectorAll('button[aria-label]')].filter(visible).map(b=>b.getAttribute('aria-label')).filter(s=>/^(Удалить |Remove )/.test(s)).map(s=>s.replace(/^(Удалить |Remove )/,'')).sort();
 };
 const expectedNames=()=>Array.isArray(input.files)?input.files.map(f=>f.name).sort():[];
 const exactFiles=()=>JSON.stringify(chips())===JSON.stringify(expectedNames());
 function confirmDraft(){
   if(pending.path!==start.pathname+start.search)return;
   const owned=read(draftKey);
   if(owned?.pending===pending.prompt&&owned.start===start.href)
     write(draftKey,{confirmed:owned.pending,start:owned.start,path});
 }
 if(op==='inspect'){
   if(!editor||!modeOK)return {...wait,busy:stop||!!pending};
   if(fresh)return {ready:idle,busy:stop||!!pending,count:0,text:''};
   if(cancelled&&(acceptedNew||(!pending&&known&&state.cancelledID===uid))){
     if(pending){confirmDraft();state={path,lastID:uid,start:start.href,mode:context.mode,count:pending.count,cancelledID:uid};write(stateKey,state);}
     return {ready:false,busy:false,count:state.count,text:'',cancelled:true};
   }
   if(!complete)return {ready:false,busy:true,count,text:''};
   if(pending){
     if(!acceptedNew)return {ready:false,busy:true,count,text:''};
     confirmDraft();state={path,lastID:uid,start:start.href,mode:context.mode,count:pending.count+1};write(stateKey,state);
   }else if(!known)throw Error('Не подтверждён последний диалог MacAgent. Не продолжаю чужой чат.');
   return {ready:true,busy:false,count:state.count,text:report};
 }
 if(op==='configure'){
   if(!fresh||!editor||stop||pending)return {configured:false};
   if(modeOK)return {configured:true};
   if(temporary)return {configured:false}; // no fallback from temporary to normal
   if(desired.length!==1)return {configured:false};
   if(desired[0].getAttribute('aria-pressed')!=='true')desired[0].click();
   return {configured:false};
 }
 if(!idle)throw Error('ChatGPT не готов или изменён режим / проект.');
 if(op==='prepare'){
   if(typeof input.prompt!=='string'||!norm(input.prompt))throw Error('Пустой промпт.');
   if(chips().length)throw Error('В поле есть вложения, не добавленные этим запуском.');
   const existing=norm(editor.innerText),wanted=norm(input.prompt);
   if(existing===wanted)return {prepared:true};
   if(existing){
     const owned=read(draftKey);
     if(!fresh||!owned?.confirmed||existing!==norm(owned.confirmed)||!owned.path)throw Error('В поле есть другой черновик. Не отправляю и не удаляю его.');
     editor.focus();const range=document.createRange();range.selectNodeContents(editor);const sel=window.getSelection();sel.removeAllRanges();sel.addRange(range);
     if(!document.execCommand('delete')||norm(editor.innerText))throw Error('Не удалось очистить подтверждённый старый черновик.');
   }
   editor.focus();
   if(!document.execCommand('insertText',false,input.prompt)||norm(editor.innerText)!==wanted)throw Error('Текст не подтверждён после вставки.');
   return {prepared:true};
 }
 if(op==='attachment'){
   if(!form||!input.token||!Array.isArray(input.files)||!input.files.length)throw Error('Неверные параметры вложений.');
   const key='__macAgentAttachmentV1';
   let transfer=window[key];
   if(input.action==='begin'){
     if(chips().length||norm(editor.innerText)!==norm(input.prompt)||!norm(input.prompt))throw Error('Изменился черновик или присутствуют другие вложения.');
     transfer={token:input.token,path,prompt:input.prompt,files:input.files.map(f=>({name:f.name,size:f.size,mime:f.mime,parts:[],bytes:0})),committed:false};
     window[key]=transfer;return {ok:true};
   }
   if(!transfer||transfer.token!==input.token||transfer.path!==path||norm(editor.innerText)!==norm(transfer.prompt))throw Error('Состояние загрузки изменилось.');
   if(input.action==='chunk'){
     const f=transfer.files[input.index];
     if(!f||transfer.committed||f.bytes!==input.offset)throw Error('Неверная позиция данных файла.');
     const raw=atob(input.data),bytes=Uint8Array.from(raw,c=>c.charCodeAt(0));
     if(f.bytes+bytes.length>f.size)throw Error('Размер файла изменился.');
     f.parts.push(bytes);f.bytes+=bytes.length;return {ok:true,bytes:f.bytes};
   }
   if(input.action==='commit'){
     if(transfer.committed||chips().length||transfer.files.some(f=>f.bytes!==f.size))throw Error('Не все файлы подготовлены.');
     const fields=[...form.querySelectorAll('input[type=file]')].filter(e=>['Прикрепить файлы','Attach files'].includes(e.getAttribute('aria-label'))&&e.multiple);
     if(fields.length!==1)throw Error('Не найдено однозначное поле прикрепления файлов.');
     const dt=new DataTransfer();
     for(const f of transfer.files)dt.items.add(new File(f.parts,f.name,{type:f.mime||'application/octet-stream'}));
     transfer.committed=true;for(const f of transfer.files)f.parts=[];
     fields[0].files=dt.files;fields[0].dispatchEvent(new Event('change',{bubbles:true}));return {ok:true};
   }
   if(input.action==='status'){
     const actualNames=chips(),wanted=expectedNames();
     if(actualNames.some(n=>!wanted.includes(n)))throw Error('Появилось незапланированное вложение.');
     return {ok:true,ready:transfer.committed&&exactFiles()&&!!submit()&&!form.querySelector('[aria-busy=true]')};
   }
   throw Error('Неизвестная операция вложений.');
 }
 if(op==='send'){
   if(!norm(input.prompt)||norm(editor.innerText)!==norm(input.prompt)||!exactFiles())throw Error('Изменился текст или список вложений.');
   const b=submit();if(!b)throw Error('Кнопка отправки не готова.');
   if(fresh)write(draftKey,{pending:input.prompt,start:start.href});
   write(stateKey,{path,lastID:uid,count,pending:{path,start:start.href,mode:context.mode,before:users.map(e=>e.getAttribute('data-accepted-prompt-id')),prompt:input.prompt,count}});
   b.click();delete window.__macAgentAttachmentV1;return {sent:true};
 }
 throw Error('Неизвестная операция ChatGPT.');
}
if(typeof module!=='undefined'&&module.exports)module.exports=macAgentChatGPT;

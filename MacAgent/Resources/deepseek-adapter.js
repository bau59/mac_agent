'use strict';
// DeepSeek web adapter. DOM contracts verified in Safari on the logged-in UI.
// Unknown state fails closed; no automatic recovery after cancellation.
function macAgentDeepSeek(input,op){
 const ctx=input?.chat,actual=new URL(location.href);
 const modes={normal:[false,false],deepthink:[true,false],search:[false,true],deepthink_search:[true,true]};
 if(!ctx||ctx.url!=='https://chat.deepseek.com/'||!Object.hasOwn(modes,ctx.mode))throw Error('Неверные настройки DeepSeek.');
 const fresh=actual.pathname==='/',chat=/^\/a\/chat\/s\/[a-f0-9-]{36}$/i.test(actual.pathname);
 const valid=actual.origin==='https://chat.deepseek.com'&&!actual.search&&!actual.hash&&(fresh||chat);
 const wait={ready:false,busy:false,count:0,text:''};
 if(!valid){if(op==='inspect')return wait;if(op==='configure')return {configured:false};throw Error('Страница вне DeepSeek.');}
 const visible=e=>e.getClientRects().length>0;
 const norm=s=>String(s||'').replace(/\s+/g,' ').trim();
 const unique=a=>a.length===1?a[0]:null;
 const editor=unique([...document.querySelectorAll('textarea[name=search]')].filter(visible));
 const composer=editor?.closest('._020ab5b'),outer=editor?.closest('._77cefa5');
 const toggles=composer?[...composer.querySelectorAll('.ds-toggle-button[aria-pressed]')].filter(visible):[];
 const think=unique(toggles.filter(e=>['Глубокое мышление','DeepThink','DeepThink (R1)'].includes(norm(e.innerText))));
 const search=unique(toggles.filter(e=>['Умный поиск','Search','Smart Search'].includes(norm(e.innerText))));
 const desired=modes[ctx.mode],modeOK=!!think&&!!search&&[think,search].every((e,i)=>e.getAttribute('aria-pressed')===String(desired[i]));
 const sendButton=composer?unique([...composer.querySelectorAll('[role=button]._52c986b')].filter(visible)):null;
 // Idle arrow is a positive readiness signal, rather than assuming any button
 // without a stop label is idle. Spinner/stop/unknown icon are not send controls.
 const arrow=!!sendButton&&[...sendButton.querySelectorAll('svg path')].some(e=>(e.getAttribute('d')||'').startsWith('M8.3125 0.980206C8.66767'));
 const rows=[...document.querySelectorAll('[data-virtual-list-item-key]')].filter(e=>/^-?[1-9]\d*$/.test(e.getAttribute('data-virtual-list-item-key')||''));
 const rowKey=e=>Number(e.getAttribute('data-virtual-list-item-key'));
 const users=rows.filter(e=>rowKey(e)<0&&!!e.querySelector('.ds-message .fbb737a4'));
 const user=users.at(-1),id=user?-rowKey(user):0;
 const response=unique(rows.filter(e=>rowKey(e)===id));
 const body=response?.querySelector('.ds-assistant-message-main-content');
 const report=body?.innerText.trim()||'';
 const finished=!!response&&!!report&&arrow&&!!response.querySelector('[aria-label="Читать вслух"],[aria-label="Read aloud"]')&&response.querySelectorAll('[role=button].db183363').length>=2;
 const key='macagent:deepseek:turn:v1';
 let state=JSON.parse(sessionStorage.getItem(key)||'null');
 const write=value=>{sessionStorage.setItem(key,JSON.stringify(value));state=value;};
 const pending=state?.pending,path=actual.pathname;
 const owned=state?.mode===ctx.mode;
 const known=owned&&!pending&&state.path===path&&state.lastID===id;
 const accepted=owned&&!!pending&&chat&&id>pending.lastID&&!pending.before.includes(id)&&
   (pending.path==='/'||pending.path===path)&&norm(user?.querySelector('.ds-message .fbb737a4')?.innerText)===norm(pending.prompt);
 const count=fresh?0:(owned?state.count:0);
 const idle=!!editor&&!!composer&&!!outer&&modeOK&&arrow&&!pending&&((fresh&&!rows.length)||(chat&&finished&&known));
 const submit=()=>arrow&&!sendButton.classList.contains('ds-button--disabled')&&sendButton.getAttribute('aria-disabled')!=='true'?sendButton:null;
 const chips=()=>outer?[...outer.querySelectorAll('._158cea4 .e70accd6')].filter(visible).map(e=>norm(e.innerText)).sort():[];
 const expected=()=>Array.isArray(input.files)?input.files.map(f=>f.name).sort():[];
 const exact=()=>JSON.stringify(chips())===JSON.stringify(expected());
 if(op==='inspect'){
   if(!editor||!composer||!outer||!modeOK)return {...wait,busy:!!pending||(!arrow&&!!sendButton)};
   if(fresh)return {ready:idle,busy:!!pending||!arrow,count:0,text:''};
   if(!finished)return {ready:false,busy:true,count,text:''};
   if(pending){
     if(!accepted)return {ready:false,busy:true,count,text:''};
     write({mode:ctx.mode,path,lastID:id,count:pending.count+1});
   }else if(!known)throw Error('Последний ответ DeepSeek не принадлежит этому запуску.');
   return {ready:true,busy:false,count:state.count,text:report};
 }
 if(op==='configure'){
   if(!fresh||rows.length||!editor||!arrow||pending||!think||!search)return {configured:false};
   if(modeOK)return {configured:true};
   // One toggle per event turn; re-evaluate after React renders.
   for(const [i,e] of [think,search].entries())if(e.getAttribute('aria-pressed')!==String(desired[i])){e.click();break;}
   return {configured:false};
 }
 if(!idle)throw Error('DeepSeek не готов, режим изменён или чат не принадлежит запуску.');
 if(op==='prepare'){
   if(chips().length)throw Error('В поле есть посторонние вложения.');
   const existing=norm(editor.value),wanted=norm(input.prompt);
   if(!wanted)throw Error('Пустой запрос.');
   if(existing===wanted)return {prepared:true};
   editor.focus();
   if(existing){
     editor.select();
     if(!document.execCommand('delete')||norm(editor.value))throw Error('Не удалось очистить старый черновик.');
   }
   if(!document.execCommand('insertText',false,input.prompt)||norm(editor.value)!==wanted)throw Error('Вставка запроса не подтверждена.');
   return {prepared:true};
 }
 if(op==='attachment'){
   if(!input.token||!Array.isArray(input.files)||!input.files.length)throw Error('Неверные параметры файлов.');
   const k='__macAgentDeepSeekFiles';let transfer=window[k];
   if(input.action==='begin'){
     if(chips().length||norm(editor.value)!==norm(input.prompt)||!norm(input.prompt))throw Error('Черновик изменился.');
     window[k]={token:input.token,path,prompt:input.prompt,files:input.files.map(f=>({name:f.name,size:f.size,mime:f.mime,parts:[],bytes:0})),committed:false};
     return {ok:true};
   }
   if(!transfer||transfer.token!==input.token||transfer.path!==path||norm(editor.value)!==norm(transfer.prompt))throw Error('Состояние загрузки изменилось.');
   if(input.action==='chunk'){
     const f=transfer.files[input.index];
     if(!f||transfer.committed||f.bytes!==input.offset)throw Error('Неверное смещение.');
     const raw=atob(input.data),bytes=Uint8Array.from(raw,c=>c.charCodeAt(0));
     if(f.bytes+bytes.length>f.size)throw Error('Размер файла изменился.');
     f.parts.push(bytes);f.bytes+=bytes.length;return {ok:true,bytes:f.bytes};
   }
   if(input.action==='commit'){
     if(transfer.committed||chips().length||transfer.files.some(f=>f.bytes!==f.size))throw Error('Не все файлы подготовлены.');
     const field=unique([...composer.querySelectorAll('input[type=file][multiple]')]);
     if(!field)throw Error('Не найдено однозначное поле вложений DeepSeek.');
     const accept=field.accept.toLowerCase().split(',').map(s=>s.trim());
     const dt=new DataTransfer();
     for(const f of transfer.files){
       const ext='.'+f.name.split('.').at(-1).toLowerCase();
       if(accept[0]&&!accept.includes(ext)&&!accept.includes(f.mime.toLowerCase())&&!accept.includes(f.mime.split('/')[0]+'/*'))throw Error('Неподдерживаемый тип файла: '+f.name);
       dt.items.add(new File(f.parts,f.name,{type:f.mime||'application/octet-stream'}));
     }
     transfer.committed=true;for(const f of transfer.files)f.parts=[];
     field.files=dt.files;field.dispatchEvent(new Event('change',{bubbles:true}));return {ok:true};
   }
   if(input.action==='status'){
     if(chips().some(n=>!expected().includes(n)))throw Error('Появилось постороннее вложение.');
     const cards=[...outer.querySelectorAll('._158cea4')].filter(visible);
     const loaded=cards.length===expected().length&&cards.every(e=>!!e.querySelector('._7103a25._078ccb5')&&!e.querySelector('[aria-busy=true]'));
     return {ok:true,ready:transfer.committed&&exact()&&loaded&&!!submit()};
   }
   throw Error('Неизвестная операция вложений.');
 }
 if(op==='send'){
   if(norm(editor.value)!==norm(input.prompt)||!norm(input.prompt)||!exact())throw Error('Текст или файлы изменились.');
   const b=submit();if(!b)throw Error('Кнопка отправки DeepSeek не готова.');
   write({mode:ctx.mode,path,lastID:id,count,pending:{path,prompt:input.prompt,lastID:id,before:users.map(e=>-rowKey(e)),count}});
   b.click();delete window.__macAgentDeepSeekFiles;return {sent:true};
 }
 throw Error('Неизвестная операция DeepSeek.');
}
if(typeof module!=='undefined'&&module.exports)module.exports=macAgentDeepSeek;

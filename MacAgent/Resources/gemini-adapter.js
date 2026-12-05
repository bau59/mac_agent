'use strict';
// Gemini web UI, observed in Safari. A response belongs to a concrete
// conversation-container ID and exact user query, not just a changing text.
function macAgentGemini(input,op){
 const ctx=input?.chat,actual=new URL(location.href);
 if(!ctx||!['auto','temporary'].includes(ctx.mode))throw Error('Не указан режим Gemini.');
 const temp=ctx.mode==='temporary',start=new URL(ctx.url);
 const valid=actual.origin==='https://gemini.google.com'&&/^\/app(?:\/[a-f0-9]+)?\/?$/.test(actual.pathname)&&
   (actual.search===''||actual.search==='?pli=1');
 const wait={ready:false,busy:false,count:0,text:''};
 if(!valid){if(op==='inspect')return wait;if(op==='configure')return {configured:false};throw Error('Страница вне Gemini.');}
 const visible=e=>e.getClientRects().length>0;
 const norm=s=>String(s||'').replace(/\s+/g,' ').trim();
 const buttons=[...document.querySelectorAll('button')].filter(visible);
 const unique=arr=>arr.length===1?arr[0]:null;
 const byLabel=names=>unique(buttons.filter(b=>names.includes(b.getAttribute('aria-label'))));
 const editor=unique([...document.querySelectorAll('.ql-editor[contenteditable=true][role=textbox]')].filter(visible));
 const mode=unique([...document.querySelectorAll('button[data-test-id=bard-mode-menu-button]')].filter(visible));
 const auto=!!mode&&['Авто','Auto'].includes(norm(mode.innerText));
 const toggleOn=byLabel(['Включить временный чат','Turn on temporary chat']);
 const toggleOff=byLabel(['Отключить временный чат','Turn off temporary chat']);
 const temporaryUI=!!toggleOff||!!document.querySelector('chat-window.is-temporary-chat');
 const turns=[...document.querySelectorAll('.conversation-container[id]')].filter(e=>e.querySelector('user-query'));
 const fresh=actual.pathname==='/app'&&!turns.length;
 const modeOK=!!editor&&auto&&(temporaryUI===temp)&&(fresh?!!(toggleOn||toggleOff):true);
 const stop=buttons.some(b=>/^(Остановить(?: ответ| генерацию)?|Stop(?: response| generating)?)$/i.test(b.getAttribute('aria-label')||''));
 const last=turns.at(-1),id=last?.id||'';
 const query=last?[...last.querySelectorAll('user-query .query-text-line')].map(e=>e.innerText).join('\n'):'';
 const response=last?.querySelector('model-response message-content .markdown-main-panel');
 const report=response?.innerText.trim()||'';
 const complete=!!report&&!stop&&!!last.querySelector('model-response [data-test-id=more-menu-button]')&&!!last.querySelector('model-response [data-test-id=regenerate-button]');
 const key='macagent:gemini:turn:v1';
 let state=JSON.parse(sessionStorage.getItem(key)||'null');
 const write=value=>{sessionStorage.setItem(key,JSON.stringify(value));state=value;};
 const pending=state?.pending;
 const path=actual.pathname,owned=state?.mode===ctx.mode&&state?.start===ctx.url;
 const known=owned&&!pending&&state.lastID===id&&state.path===path;
 const accepted=owned&&!!pending&&!!id&&!pending.before.includes(id)&&norm(query)===norm(pending.prompt)&&
   (pending.path==='/app'||pending.path===path);
 const count=fresh?0:(owned?state.count:0);
 const idle=modeOK&&!stop&&!pending&&(fresh||(complete&&known));
 const submit=()=>{const b=byLabel(['Отправить сообщение','Send message']);return b&&!b.disabled&&b.getAttribute('aria-disabled')!=='true'?b:null;};
 const chips=()=>[...document.querySelectorAll('.file-preview-container[aria-describedby]')].filter(e=>visible(e)&&!e.closest('user-query,model-response')).map(e=>{
   const name=document.getElementById(e.getAttribute('aria-describedby'))?.textContent?.trim();
   if(!name)throw Error('Не удалось подтвердить имя вложения Gemini.');return name;
 }).sort();
 const expected=()=>Array.isArray(input.files)?input.files.map(f=>f.name).sort():[];
 const exact=()=>JSON.stringify(chips())===JSON.stringify(expected());
 if(op==='inspect'){
   if(!modeOK)return {...wait,busy:stop||!!pending};
   if(fresh)return {ready:idle,busy:stop||!!pending,count:0,text:''};
   if(!complete)return {ready:false,busy:true,count,text:''};
   if(pending){
     if(!accepted)return {ready:false,busy:true,count,text:''};
     write({start:ctx.url,mode:ctx.mode,path,lastID:id,count:pending.count+1});
   }else if(!known)throw Error('Последний ответ Gemini не принадлежит этому запуску.');
   return {ready:true,busy:false,count:state.count,text:report};
 }
 if(op==='configure'){
   if(!fresh||!editor||stop||pending)return {configured:false};
   if(modeOK)return {configured:true};
   if(!auto)throw Error('Выберите режим Авто в Gemini. Другие режимы не проверены.');
   const b=temp?toggleOn:toggleOff;
   if(b&&temporaryUI!==temp)b.click();
   return {configured:false};
 }
 if(!idle)throw Error('Gemini не готов или изменён режим.');
 if(op==='prepare'){
   if(chips().length)throw Error('Присутствуют посторонние вложения.');
   const existing=norm(editor.innerText),wanted=norm(input.prompt);
   if(!wanted)throw Error('Пустой запрос.');
   if(existing===wanted)return {prepared:true};
   editor.focus();
   if(existing){
     const range=document.createRange();range.selectNodeContents(editor);const sel=window.getSelection();
     if(!sel)throw Error('Не удалось выделить старый черновик.');
     sel.removeAllRanges();sel.addRange(range);
     if(!document.execCommand('delete')||norm(editor.innerText))throw Error('Не удалось очистить старый черновик.');
   }
   if(!document.execCommand('insertText',false,input.prompt)||norm(editor.innerText)!==wanted)throw Error('Запрос не подтверждён.');
   return {prepared:true};
 }
 if(op==='attachment'){
   if(!input.token||!Array.isArray(input.files)||!input.files.length)throw Error('Нет параметров вложений.');
   const k='__macAgentGeminiFiles';let transfer=window[k];
   if(input.action==='begin'){
     if(chips().length||norm(editor.innerText)!==norm(input.prompt))throw Error('Черновик изменился.');
     window[k]={token:input.token,path,prompt:input.prompt,files:input.files.map(f=>({name:f.name,size:f.size,mime:f.mime,parts:[],bytes:0})),committed:false,selected:[]};
     return {ok:true};
   }
   if(!transfer||transfer.token!==input.token||transfer.path!==path||norm(editor.innerText)!==norm(transfer.prompt))throw Error('Состояние загрузки изменилось.');
   if(input.action==='chunk'){
     const f=transfer.files[input.index];
     if(!f||transfer.committed||f.bytes!==input.offset)throw Error('Неверное смещение.');
     const raw=atob(input.data),bytes=Uint8Array.from(raw,c=>c.charCodeAt(0));
     if(f.bytes+bytes.length>f.size)throw Error('Размер файла изменился.');
     f.parts.push(bytes);f.bytes+=bytes.length;return {ok:true,bytes:f.bytes};
   }
   if(input.action==='commit'){
     if(transfer.committed||chips().length||transfer.files.some(f=>f.bytes!==f.size))throw Error('Не все файлы подготовлены.');
     // Open the observed upload menu. The actual input is rendered asynchronously.
     const menu=byLabel(['Загрузка и инструменты','Upload and tools','Uploads and tools']);
     if(!menu)throw Error('Не найдено меню загрузки Gemini.');
     if(menu.getAttribute('aria-expanded')!=='true')menu.click();
     transfer.committed=true;return {ok:true};
   }
   if(input.action==='status'){
     if(!transfer.committed)return {ok:true,ready:false};
     if(!transfer.selected.length){
       const menuButton=unique([...document.querySelectorAll('[data-test-id=local-images-files-uploader-button]')].filter(visible));
       const fields=menuButton?[...menuButton.closest('images-files-uploader').querySelectorAll('input[type=file][multiple]')]:[];
       if(fields.length!==1)return {ok:true,ready:false};
       const field=fields[0],accept=field.accept.toLowerCase().split(',').map(s=>s.trim());
       // The current verified control accepts document/data/code files.
       // Do not silently drop unsupported extensions (e.g. images).
       for(const f of transfer.files){
         const ext='.'+f.name.split('.').at(-1).toLowerCase();
         if(accept.length&&accept[0]!==''&&!accept.includes(ext)&&!accept.includes(f.mime.toLowerCase())&&!accept.includes(f.mime.split('/')[0]+'/*'))throw Error('Тип файла не поддержан текущим полем Gemini: '+f.name);
       }
       const dt=new DataTransfer();
       for(const f of transfer.files)dt.items.add(new File(f.parts,f.name,{type:f.mime||'application/octet-stream'}));
       transfer.selected=transfer.files.map(f=>f.name);for(const f of transfer.files)f.parts=[];
       field.files=dt.files;field.dispatchEvent(new Event('change',{bubbles:true}));
       return {ok:true,ready:false};
     }
     if(chips().some(n=>!expected().includes(n)))throw Error('Появилось постороннее вложение.');
     return {ok:true,ready:exact()&&!!submit()&&!document.querySelector('.file-preview-container [aria-busy=true],.file-preview-container mat-progress-spinner')};
   }
   throw Error('Неизвестная операция вложений.');
 }
 if(op==='send'){
   if(!norm(input.prompt)||norm(editor.innerText)!==norm(input.prompt)||!exact())throw Error('Изменился запрос или файлы.');
   const button=submit();if(!button)throw Error('Отправка Gemini недоступна.');
   write({start:ctx.url,mode:ctx.mode,path,lastID:id,count,pending:{path,prompt:input.prompt,before:turns.map(e=>e.id),count}});
   button.click();delete window.__macAgentGeminiFiles;return {sent:true};
 }
 throw Error('Неизвестная операция Gemini.');
}
if(typeof module!=='undefined'&&module.exports)module.exports=macAgentGemini;

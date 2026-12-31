/* Wird von der Windows-App vor jeder Seite geladen. Die Oberfläche ist dieselbe wie auf dem Mac und merkt den Unterschied nur an window.WINDOWS. */
(()=>{const wv=window.chrome.webview,offen=new Map();let nr=Date.now()%1e9; /* nach einem Neuladen darf keine alte Antwort auf eine neue Frage passen */window.WINDOWS=true;
  const frage=(b,a)=>new Promise((ja,nein)=>{offen.set(++nr,[ja,nein]);wv.postMessage({id:nr,b,a})});
  wv.addEventListener('message',e=>{const p=offen.get(e.data.id);if(!p)return;offen.delete(e.data.id);e.data.e!=null?p[1](new Error(e.data.e)):p[0](e.data.r)});
  window.webkit={messageHandlers:{app:{postMessage:m=>frage(m.b,m.a||{})},bild:{postMessage:n=>frage('bild',{name:String(n)})}}};
  /* Strg-Klick wählt wie Cmd-Klick */
  Object.defineProperty(MouseEvent.prototype,'metaKey',{get(){return this.ctrlKey}});
  const menue={'n':'neu','o':'oeffnen','s':'sichern','S':'sichernunter','l':'laden','i':'import','e':'export',',':'einstellungen','z':'undo','Z':'redo','y':'redo'};
  addEventListener('keydown',e=>{if(e.key==='F11'){e.preventDefault();return frage('vollbild',{})}if(!e.ctrlKey||e.getModifierState('AltGraph'))return;const k=e.altKey?(e.key.toLowerCase()==='v'?'videofenster':null):menue[e.shiftKey?e.key.toUpperCase():e.key.toLowerCase()];if(k){e.preventDefault();e.stopImmediatePropagation();window.ereignis?.('menue',{id:k})}},true);
  addEventListener('dragover',e=>{if([...e.dataTransfer.types].includes('Files')){e.preventDefault();e.dataTransfer.dropEffect='copy'}},true);
  addEventListener('drop',e=>{if(!e.dataTransfer.files.length)return;e.preventDefault();wv.postMessageWithAdditionalObjects({id:0,b:'abgelegt',a:{}},[...e.dataTransfer.files])},true);
  addEventListener('contextmenu',e=>{if(!/^(INPUT|TEXTAREA)$/.test(e.target.tagName))e.preventDefault()});
})();

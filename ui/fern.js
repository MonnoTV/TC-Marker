'use strict';
/* Fernsteuerung für Companion und andere OSC-Programme. Die App empfängt die Befehle und reicht sie hierher,
   der Stand geht von hier zurück. Gilt für Mac und Windows. Nutzt den Zustand aus app.js. */
const FERN_STD=()=>({an:'aus',netz:'',port:9010,nur:''});
function fernPruefe(f){const d=FERN_STD();if(f&&typeof f==='object'){if(['lokal','netz'].includes(f.an))d.an=f.an;if(typeof f.netz==='string')d.netz=f.netz;if(Number.isInteger(f.port)&&f.port>1023&&f.port<65536)d.port=f.port;if(typeof f.nur==='string')d.nur=f.nur.slice(0,300)}return d}
let fernS=null; // letzter Status aus der App
const fernStelle=async()=>{try{fernS=await app('fern',E.fern)}catch(e){fernS={an:false,fehler:e.message}}fernZeigen();return fernS};
/* ohne Wert umschalten, sonst 1/on an, 0/off aus */
const fernAn=(x,ist)=>x===undefined||x==='toggle'?!ist:x==='on'||Number(x)>0;
/* Sprung von außen: Liegt das Ziel außerhalb vom Loop, geht die Auswahl weg, sonst holt der Loop den Song zurück */
const fernSpringe=z=>{sprungWeg();loopFrei(z);springe(z)};
/* Stopp und Zum Anfang wie die Pos1-Taste: die Loop-Auswahl bleibt */
const fernAnfang=()=>{sprungWeg();springe(0);sicht.a=0};
function fernSong(i){if(!P.songs[i]||i===P.lied)return;halt();P.lied=i;ladeSong();sichereBald()}
/* Ohne LTC-Eingang nur melden, ein Fernbefehl öffnet am Rechner keinen Dialog */
const fernLink=async()=>{if(!E.ltcLink&&!E.ltcEin)return sag(_t('Erst am Rechner einen Eingang für LTC rein wählen','Choose an input for LTC in on the computer first'),1);await ltcLinken()};
async function fernTc(k,x){if(E.live&&!(k==='ltc'&&E.ltcLink))return liveHinweis();if(k==='ltc'&&E.ltcLink){if(!fernAn(x,true))await fernLink();return}const an=fernAn(x,E[k]);if(an===E[k])return;E[k]=an;kopf();if(E.reiter==='tc')baueUhren();await tcSenden();sichereBald()}
/* Der Marker-Abschnitt, in dem man gerade steht, als Loop. Nochmal drücken schaltet ihn wieder aus. */
const fernAbschnitt=s=>{const t=jetzt()+.001,z=s.teile.map(m=>m[0]);let i=z.findLastIndex(x=>x<=t);if(i<0&&z[0]<.5)i=0;/* der erste Marker rastet oft knapp hinter dem Songanfang ein */return{i,a:i<0?0:z[i],b:z[i+1]??dauer()}};
const fernImLoop=(a,b)=>!!(E.loop&&bereich&&Math.abs(bereich.a-a)<.01&&Math.abs(bereich.b-b)<.01);
function fernSchritt(n,ganzerTakt){const s=S(),t=jetzt(),g=gitter(t,s),d=Math.sign(n);if(!g.bpm)return fernSpringe(t+n*(ganzerTakt?5:1));
  /* vor: zur nächsten Linie, zurück: zur letzten. Beim Laufen zählt «gerade vorbei» noch als dort */
  const p=bd(g)*(ganzerTakt?g.takt:1),x=(t-g.start)/p,tol=d<0&&uhr.spielt?Math.min(.4/p,.5):.02;let z=g.start+((d>0?Math.floor(x+.02):Math.ceil(x-tol))+n)*p;
  if(d>0&&z>=g.b-1e-3)z=raste(g.b+1e-3,s,1);else if(d<0&&z<g.a-1e-3)z=raste(g.a-.01,s,1);fernSpringe(z)}

async function fernBefehl(a,v){const s=S(),x=v[0],n=Math.round(Number(x))||0;
  if(E.live&&/^(playpause|play|pause|stop|start|goto|beat|bar|loop.*|marker\/(next|prev|jump)|cue\/.*|song.*)$/.test(a))return liveHinweis();
  switch(a){
    case'live':if(fernAn(x,E.live)!==E.live)await liveSchalte();break;
    case'live/sound':{const an=fernAn(x,E.liveTon);if(an!==E.liveTon)liveTonStelle(an);break}
    case'playpause':s&&(uhr.spielt?halt():start());break;
    case'play':if(s&&!uhr.spielt)start();break;
    case'pause':if(uhr.spielt)halt();break;
    case'stop':if(!s)break;halt();fernAnfang();break;
    case'start':if(s)fernAnfang();break;
    case'goto':{const t=s&&tcLies(String(x??''),s),r=t==null?null:songZeit(t,s);if(r!=null)fernSpringe(r);break}
    case'beat':case'bar':if(s)fernSchritt(n||1,a==='bar');break;
    case'loop':E.loop=fernAn(x,E.loop);kopf();sichereBald();break;
    case'loop/marker':{if(!s)break;const q=fernAbschnitt(s),drin=fernImLoop(q.a,q.b),an=fernAn(x,drin);
      if(an&&!drin&&q.b-q.a>.05){auto=null;bereich={a:q.a,b:q.b};E.loop=true}else if(!an&&drin){auto=bereich=null;E.loop=false}kopf();rechts();sichereBald();break}
    case'loop/clear':auto=bereich=null;E.loop=false;kopf();rechts();sichereBald();break;
    case'marker/set':setzeMarker(Date.now(),true);break;
    case'marker/next':case'marker/prev':{if(!s)break;const d=a==='marker/next'?1:-1,t=jetzt(),l=s.teile.map(m=>m[0]),z=d>0?l.find(q=>q>t+.01):l.filter(q=>q<t-(uhr.spielt?.4:.01)).pop();
      if(z==null)break;x==='app'||x===1?markerSprung(l.indexOf(z)):fernSpringe(z);break}
    case'marker/jump':if(s&&n>0&&s.teile[n-1])markerSprung(n-1);break;
    case'marker/cancel':sprungWeg();break;
    case'cue':if(n>0)setze(n-1);break;
    case'cue/next':case'cue/prev':{if(!s)break;const d=a==='cue/next'?1:-1,t=jetzt(),l=sortiert(),c=d>0?l.find(c=>c.t>t+.01):l.filter(c=>c.t<t-(uhr.spielt?.4:.01)).pop();if(c){sprungWeg();loopFrei(c.t);nachbar(d)}break}
    /* Nicht mitten in eine Eingabe oder einen offenen Dialog hinein */
    case'undo':case'redo':if(ueber.innerHTML||document.activeElement?.matches?.('input,textarea,select'))break;a==='undo'?schritt(zurueck,vor):schritt(vor,zurueck);break;
    case'mode':modus=x==='marker'||x==='cue'?x:modus==='marker'?'cue':'marker';kopf();break;
    case'snap':E.snap=fernAn(x,E.snap);kopf();sichereBald();break;
    case'jumpmode':{const l=SPRUNG.map(q=>q[0]);E.sprung=l.includes(x)?x:l[(l.indexOf(E.sprung)+1)%l.length];sprungWeg();sichereBald();break}
    case'ltc':case'mtc':await fernTc(a,x);break;
    case'ltc/link':if(fernAn(x,E.ltcLink)!==E.ltcLink)await fernLink();break;
    case'ndi':if(fernAn(x,E.ndi)!==E.ndi){E.ndi=!E.ndi;kopf();vStand();await ndiSenden();sichereBald()}break;
    case'videowindow':if(s?.video)await app('videoFenster');break;
    case'song':fernSong(n-1);break;
    case'song/next':fernSong(P.lied+1);break;
    case'song/prev':fernSong(P.lied-1);break;
    case'stem/mute':case'stem/solo':{const y=s?.stems[n-1],k=a==='stem/mute'?'m':'s';if(!y)break;const an=fernAn(v[1],y[k]);if(an===!!y[k])break;tu(()=>y[k]=an);gains();break}
    case'volume':case'volume/step':{const w=Number(x);if(x===undefined||!isFinite(w))break;E.lautstaerke=+kl(a==='volume'?w:E.lautstaerke+w,0,1).toFixed(3);tcSenden();sichereBald();break}
  }}

/* Alles, was auf Tasten stehen kann. Die App schickt nur, was sich geändert hat. */
const fernText=x=>String(x??'').slice(0,40),fernMin=t=>{const a=Math.max(0,Math.floor(t+1e-6));return Math.floor(a/60)+':'+zwei(a%60)};
function fernStand(){wacht();const s=S(),o={playing:+uhr.spielt,loop:+E.loop,live:+E.live,ltc:+(E.ltc&&!E.live||E.ltcLink),ltclink:+E.ltcLink,mtc:+(E.mtc&&!E.live),ndi:+E.ndi,snap:+E.snap,mode:modus,jumpmode:E.sprung,volume:Math.round(E.lautstaerke*100),
    songs:P.songs.length,songnr:s?P.lied+1:0,song:fernText(s?.name),songnames:P.songs.slice(0,64).map(q=>fernText(q.name)),lanes:bahnen().map(T=>fernText(T.n)),lanecolors:bahnen().map(T=>T.c)};
  const t=s?jetzt():0,D=s?dauer():0,g=s?gitter(t,s):null,l=s?.teile||[],name=i=>i<0||!l[i]?'':fernText(mName(s,i));
  const i=l.findLastIndex(m=>m[0]<=t+.001),j=l.findIndex(m=>m[0]>t+.01),q=s?fernAbschnitt(s):null,c=s?sortiert().find(c=>c.t>t+.01):null;
  let takte='',zaehl=0,schlag=0;if(g?.bpm){const b=Math.floor((t-g.start)/bd(g)+1e-6);zaehl=Math.floor(b/g.takt)+1;schlag=(b%g.takt+g.takt)%g.takt+1;if(j>=0)takte=Math.max(0,Math.ceil((l[j][0]-t)/bd(g)/g.takt-.02))}
  Object.assign(o,{tc:s?tc(t):'00:00:00:00',fps:s?.fps||30,elapsed:fernMin(t),remaining:fernMin(D-t),bpm:g?.bpm?+g.bpm.toFixed(2):0,bar:zaehl,beat:schlag,
    marker:name(i),markernr:i+1,markers:l.length,nextmarker:name(j),countdown:j<0?'':fernMin(l[j][0]-t+.999),countbars:takte,markernames:l.slice(0,64).map((m,i)=>name(i)),
    looping:s&&fernImLoop(q.a,q.b)?Math.max(1,q.i+1):0,pending:sprung?l.indexOf(sprung.m)+1:0,
    nextcue:c?fernText(c.n||typ(c.k)?.n+' '+zahl(nummern().get(c.i))):'',nextcuelane:c?bahnen().findIndex(T=>T.id===c.k)+1:0,
    stems:(s?.stems||[]).slice(0,48).map(x=>fernText(x.n)),mutes:(s?.stems||[]).slice(0,48).map(x=>+!!x.m),solos:(s?.stems||[]).slice(0,48).map(x=>+!!x.s)});
  /* In Live zeigen die Tasten dasselbe wie die große Uhr und die Liste unten. livesignal: 0 nichts da, 1 steht, 2 läuft */
  const z=E.live&&liveQ?liveReste().find(x=>x[1]>0):null;
  Object.assign(o,{livesound:+E.liveTon,livesignal:!E.live||!liveQ?0:liveQ.da||liveQ.rollt?2:1,livenext:z?fernText(z[0].n):'',livekind:z?fernText(z[0].u):'',livecount:z?liveZeit(z[1]):'',livesec:z?Math.ceil(z[1]-1e-3):-1});
  if(E.live){o.tc=liveUhrText(liveQ).replace(';',':');o.fps=parseFloat(String(liveQ?.fps||'').replace(',','.'))||o.fps}
  if(E.live&&liveFrei())Object.assign(o,{songnr:0,song:'',elapsed:'',remaining:'',bpm:0,bar:0,beat:0,marker:'',markernr:0,markers:0,markernames:[],nextmarker:'',countdown:'',countbars:'',nextcue:'',nextcuelane:0});
  return JSON.stringify(o)}

/* ---------- Einstellungen: Netzwerk ---------- */
const fernNetzWahl=(netze,w,leer)=>`<option value="">${leer}</option>${netze.map(x=>`<option value="${esc(x.name)}"${x.name===w?' selected':''}>${esc(x.titel)}, ${esc(x.ip)} (${esc(x.name)})</option>`).join('')}${w&&!netze.some(x=>x.name===w)?`<option value="${esc(w)}" selected>${_t('Gerade nicht da','Not available')} (${esc(w)})</option>`:''}`;
function fernText2(){const f=fernS;if(E.fern.an==='aus')return _t('Aus. Niemand kann TC Marker fernsteuern.','Off. Nobody can remote control TC Marker.');if(!f)return'';if(!f.an)return _t('Läuft nicht: ','Not running: ')+(f.fehler||'?');
  const z=f.ips?.length?f.ips.join(_t(' oder ',' or ')):_t('keine Adresse, der Rechner hängt in keinem Netz','no address, this computer is on no network'),h=[...new Set(f.hoerer||[])];
  return _t(`In Companion eintragen: ${z}, Port ${f.port}. `,`Enter in Companion: ${z}, port ${f.port}. `)+(h.length?_t('Verbunden: ','Connected: ')+h.join(', ')+'.':_t('Noch niemand verbunden.','Nobody connected yet.'))}
function fernZeigen(){const e=$('#fernstatus');if(e){e.textContent=fernText2();e.classList.toggle('rot',E.fern.an!=='aus'&&!!fernS&&!fernS.an)}}
async function netzEinst(){E.einstTab='netz';const f=await fernStelle(),netze=f?.netze||[],F=E.fern;
  dialog(`${einstKopf('netz')}<h3>Companion (OSC)</h3><div class="f"><label for="fan">${_t('Fernsteuerung','Remote control')}</label><select id="fan">${[['aus',_t('Aus','Off')],['lokal',_t('Nur dieser Rechner','This computer only')],['netz',_t('Im Netzwerk','On the network')]].map(([v,n])=>`<option value="${v}"${v===F.an?' selected':''}>${n}</option>`).join('')}</select>
  ${F.an==='netz'?`<label for="fnetz">${_t('Netzwerk','Network')}</label><select id="fnetz">${fernNetzWahl(netze,F.netz,_t('Alle Netzwerke','All networks'))}</select><label for="fnur">${_t('Nur von diesen IPs','Only from these IPs')}</label><input id="fnur" class="num" value="${esc(F.nur)}" placeholder="${_t('jeder im Netz','anyone on the network')}">`:''}
  ${F.an==='aus'?'':`<label for="fport">Port (UDP)</label><input id="fport" class="num" value="${F.port}">`}</div><p id="fernstatus" role="status"></p>
  ${F.an==='netz'?`<p class="leise">${_t('OSC hat kein Passwort: Wer im gewählten Netz ist, kann die App bedienen. Am Show-Netz das passende Netzwerk wählen und am besten nur die IP vom Companion-Rechner zulassen.','OSC has no password: anyone on the selected network can control the app. In a show network, pick the right network and ideally allow only the IP of the Companion computer.')} ${WIN?_t('Windows fragt beim ersten Mal nach der Firewall, dort zulassen.','Windows asks about the firewall the first time, allow it there.'):_t('Fragt macOS nach der Firewall oder dem lokalen Netzwerk, zulassen.','If macOS asks about the firewall or the local network, allow it.')}</p>`:''}
  <div class="nebeneinander"><button class="knopf" id="fmodul">${_t('Companion-Modul speichern …','Save Companion module …')}</button></div><p class="leise">${_t('Legt das Modul in deine Downloads. In Companion unter «Modules» mit «Import module package» laden, dann die Verbindung «TC Marker» anlegen.','Puts the module into your Downloads. In Companion, load it under «Modules» with «Import module package», then add the connection «TC Marker».')}</p>
  <div class="nebeneinander"><button class="knopf" id="fseiten">${_t('Fertige Seiten speichern …','Save ready-made pages …')}</button></div><p class="leise">${_t('Drei Seiten für ein Stream Deck mit 15 Tasten: Probe, Programmieren, Show. Ab Companion 5.1, erst das Modul und die Verbindung, dann jede Datei unter «Import / Export» importieren.','Three pages for a 15-key Stream Deck: Rehearsal, Programming, Show. Companion 5.1 or newer. Add the module and the connection first, then import each file under «Import / Export».')}</p>
  <h3>${_t('Cues vom Pult aufnehmen (grandMA3, OSC)','Record cues from the console (grandMA3, OSC)')}</h3><div class="f"><label for="fma">${_t('Aufnahme','Recording')}</label><select id="fma"><option value="">${_t('Aus','Off')}</option><option value="1"${E.maAuf?' selected':''}>${_t('Knopf «Vom Pult» oben zeigen','Show the «From console» button')}</option></select></div>
  ${E.maAuf?`<p>${esc(maHilfe())}</p>${F.an==='aus'?'':'<p id="mastand" role="status"></p>'}<p class="leise">${_t('Mit «Vom Pult» nimmt TC Marker jeden Cue auf, den du am Pult drückst, solange der Song oder Live läuft. Jede Sequence bekommt ihre Spur.','With «From console» TC Marker records every cue you fire on the console while the song or Live is running. Each sequence gets its own lane.')}</p>`:''}
  <h3>NDI</h3><p id="ndistand">${ndiText()}</p><div class="f"><label for="nnetz">${_t('Netzwerk','Network')}</label><select id="nnetz">${fernNetzWahl(netze,E.ndiNetz,_t('Automatisch (Einstellung vom System)','Automatic (system setting)'))}</select><label for="nname">${_t('Name der Quelle','Source name')}</label><input id="nname" value="${esc(E.ndiName)}" placeholder="TC Marker" maxlength="60"><label for="ngr">${_t('Gruppen','Groups')}</label><input id="ngr" value="${esc(E.ndiGruppen)}" placeholder="Public" maxlength="120"></div><p class="leise">${_t('Gruppen mit Komma trennen. Leer heißt «Public», das sehen alle Empfänger. Ändert sich hier etwas, startet die Quelle kurz neu. Bildgröße und Bildrate stehen unter «Ein- und Ausgänge».','Separate groups with commas. Empty means «Public», which every receiver sees. A change here restarts the source briefly. Picture size and frame rate are under «Inputs and outputs».')}</p>
  <div class="fuss"><button class="knopf stark" data-ok>${_t('Fertig','Done')}</button></div>`,d=>{fernZeigen();maZeigen();
    d.onchange=async e=>{const t=e.target,w=t.value.trim();if(t.id==='fma'){E.maAuf=!!w;if(!w&&maRec)maRec=false;sichereBald();kopf();return netzEinst()}if(t.id==='fan'){E.fern.an=w;sichereBald();await fernStelle();return netzEinst()}
      if(t.id==='fnetz'){E.fern.netz=w;sichereBald();await fernStelle()}if(t.id==='fnur'){E.fern.nur=w;sichereBald();await fernStelle()}
      if(t.id==='fport'){const p=Number(w);if(!(Number.isInteger(p)&&p>1023&&p<65536)){t.value=E.fern.port;return sag(_t('Port bitte von 1024 bis 65535','Port from 1024 to 65535, please'),1)}E.fern.port=p;sichereBald();await fernStelle()}
      if(t.id==='nnetz'||t.id==='nname'||t.id==='ngr'){if(t.id==='nnetz')E.ndiNetz=w;if(t.id==='nname')E.ndiName=w||'TC Marker';if(t.id==='ngr')E.ndiGruppen=w;sichereBald();await ndiSenden();ndiZeigen()}};
    $('#fseiten',d).onclick=async()=>{try{await app('seitenSpeichern');sag(_t('Die drei Seiten liegen in den Downloads','The three pages are in your Downloads'))}catch(e){sag(e.message,1)}};$('#fmodul',d).onclick=async()=>{try{await app('modulSpeichern');sag(_t('Modul liegt in den Downloads','Module is in your Downloads'))}catch(e){sag(e.message,1)}};$('[data-ok]',d).onclick=schliesse;einstTabs(d)})}
/* Solange der Reiter offen ist: wer verbunden ist und ob das Netz noch da ist */
setInterval(async()=>{if(!$('#fernstatus'))return;try{fernS=await app('fernInfo')}catch(e){return}fernZeigen();maZeigen();ndiZeigen()},1500);

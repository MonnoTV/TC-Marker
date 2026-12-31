'use strict';
/* Live: Die App folgt dem Timecode, der reinkommt, und zeigt unten Uhr und Countdowns. Gilt für Mac und Windows. Nutzt den Zustand aus app.js.
   Die Anzeige folgt direkt dem Eingang. Der Ton (ab Werk stumm) läuft daneben mit und wird nachgezogen, er führt auch Videofenster und NDI. */
const LIVE_VOR=15,LIVE_REST=.9; // so viele Sekunden vorher fährt der Balken los, so lange bleibt eine Zeile bei 0 stehen
let liveQ=null,liveNr=-1,liveLief=false,liveWart=false,liveKey='',liveTc={},liveM={nr:-1,ms:0,gem:0,vor:0,fehl:0},liveFehler='',liveR=new Map(),liveL=null;
const liveLaeuft=()=>E.live&&liveLief&&liveNr>=0;
const liveFrei=()=>liveNr<0&&!!liveQ; // Zeit da, aber kein Song dazu
const liveHinweis=()=>sag(_t('Live folgt dem Eingang. Zum Selbststeuern Live ausschalten.','Live follows the input. Turn Live off to take control.'));
const playTaste=()=>E.live?liveHinweis():uhr.spielt?halt():start();
/* Welche Spuren unten zählen: gewählt in T.live. Ohne Wahl alles außer Schlagzeug, sonst laufen nur Kicks durch. */
const liveAn=T=>T.live!=null?!!T.live:!(Object.values(EIGEN).some(x=>x.test(T.n))||/^hit\b/i.test(T.n)||(T.auto||[]).some(a=>EIGEN[a]));

/* ---------- Ein und aus ---------- */
async function liveSchalte(an=!E.live){if(an===E.live)return;if(uhr.spielt)halt();sprungWeg();E.live=an;auto=bereich=null;seite=false;if($('.klapp'))schliesse();liveLief=false;liveNr=-1;liveQ=null;liveTc={};liveM.nr=-1;
  await tcSenden();male();masse();sichereBald();if(an){liveDoppelt();await liveDauern()}}
/* Songs, die noch nie offen waren, haben keine Länge. Ohne sie weiß Live nicht, ob die Zeit noch zum Song gehört. Fehlen die Dateien, zählt der letzte Cue. */
async function liveDauern(){for(const s of P.songs)if(!(s.dauer>1)){let d=0;try{d=Math.max(0,...await app('dauern',{pfade:s.stems.map(x=>x.p)}))}catch(e){}if(!(s.dauer>1))s.dauer=d>1?d:Math.max(0,...s.cues.map(c=>c.t),...s.teile.map(m=>m[0]))+30}}

/* ---------- Dem Eingang folgen ---------- */
/* Wer läuft, zählt, der bisherige zuerst. Steht alles, zählt die Quelle, an der sich die Zeit geändert hat (Sprung am Pult). */
function liveQuelle(u){const l=[];if(E.liveQ!=='mtc'&&E.ltcEin&&u.ltc?.gesehen)l.push({...u.ltc,key:'ltc',titel:'LTC'});if(E.liveQ!=='ltc')for(const q of u.mtc?.quellen||[])l.push({...q,key:'mtc '+q.name,titel:'MTC'});
  const selbst=x=>x.key===liveKey,neu=x=>liveTc[x.key]!==undefined&&liveTc[x.key]!==x.tc,q=l.find(x=>x.da&&selbst(x))||l.find(x=>x.da)||l.find(x=>x.rollt&&selbst(x))||l.find(x=>x.rollt)||l.find(neu)||l.find(selbst)||l[0]||null;
  if(q){q.anders=liveTc[q.key]!==q.tc;liveKey=q.key}for(const x of l)liveTc[x.key]=x.tc;return q}
const livePos=(s,t)=>{const p=tag(t-s.versatz);return p>43200?p-86400:p};
/* Passen mehrere, gilt der zuletzt gestartete, damit ein langer Ausklang den nächsten Song nicht verdeckt. Vorlauf zählt nur, wenn sonst nichts passt, bei gleicher Startzeit bleibt der offene. */
function liveSong(t){let i=-1,b=Infinity;P.songs.forEach((s,j)=>{const p=livePos(s,t);if(p<-(s.vorlauf||0)-.02||p>dauer(s))return;const g=p<-.02?1e6-p:p;if(g<b-1e-6||j===P.lied&&g<b+1e-6){b=g;i=j}});return i}
/* Ab 24 Songs wiederholen sich die Startzeiten ab Werk, dann kann Live nicht wissen, welcher gemeint ist */
function liveDoppelt(){const z=new Map();for(const s of P.songs){const k=Math.round(tag(s.versatz)*100);if(z.has(k))return sag(_t(`«${z.get(k)}» und «${s.name}» starten bei der gleichen Zeit. Live kann sie nicht unterscheiden, Startzeiten im Reiter Timecode ändern.`,`«${z.get(k)}» and «${s.name}» start at the same time. Live cannot tell them apart, change the start times in the Timecode tab.`),1);z.set(k,s.name)}}
async function liveTakt(){if(!E.live||liveWart||!startklar)return;liveWart=true;
  try{const u=await app('uhren'),q=liveQuelle(u);if(!E.live)return;uh=u;const laeuft=!!q&&(q.da||q.rollt);liveQ=q;
    const lief=liveLief;liveLief=laeuft;
    /* Quelle ganz weg (Gerät gewechselt, andere Quelle gewählt): anhalten, sonst zählt alles ohne Signal weiter */
    if(!q&&uhr.spielt){uhr={pos:jetzt(),ms:Date.now(),spielt:false};kopfPlay();vStand()}
    if(!q||!laeuft&&!lief&&!q.anders)return liveMotor();
    const t=q.sek+(laeuft?(Date.now()-u.ms)/1000:0),i=liveSong(t);liveNr=i;
    if(i<0){if(uhr.spielt){uhr={pos:Math.max(0,jetzt()),ms:Date.now(),spielt:false};kopfPlay();vStand()}return liveMotor()}
    if(i!==P.lied){if($('.klapp')){if($('.klapp').contains(document.activeElement))document.activeElement.blur();schliesse()}P.lied=i;ladeSong();sichereBald()}
    const p=livePos(S(),t),d=p-jetzt(),glatt=laeuft&&uhr.spielt&&Math.abs(d)<.1,spielte=uhr.spielt;
    uhr={pos:glatt?jetzt()+d*.2:p,ms:Date.now(),spielt:laeuft};if(spielte!==laeuft)kopfPlay();
    if(!glatt){folgt=true;if(!laeuft){zeigeStelle();vStand()}}
    await liveMotor(!glatt&&spielte)}
  catch(e){if(e.message!==liveFehler)sag('Live: '+(liveFehler=e.message),1)}finally{liveWart=false}}
/* Der Ton in der App führt auch Videofenster und NDI, darum läuft er auch stumm und ohne Audiodateien.
   Wie lange er zum Anlaufen braucht, wird gemessen und beim nächsten Start vorgehalten. Klappt es nicht, wartet jeder Versuch länger. */
async function liveMotor(sprung){const r=L(),n=Date.now();
  if(!uhr.spielt||!r||r.laedt||jetzt()>dauer()-.3){if(liveM.nr>=0){liveM.nr=-1;if(!uhr.spielt)await app('stop')}return}
  const los=async()=>{liveM.nr=ladeNr;liveM.ms=liveM.gem=Date.now();await app('start',{pos:jetzt()+liveM.vor})},warte=[700,1500,5000,20000][Math.min(liveM.fehl,3)];
  if(liveM.nr!==ladeNr||sprung){liveM.fehl=0;return los()}if(n-liveM.ms<warte||n-liveM.gem<400)return;liveM.gem=n;
  const u=await app('uhr');if(!E.live||!uhr.spielt)return;if(!u.spielt){liveM.fehl++;return los()}
  /* 23,98 und 29,97 zählen langsamer, als die Zeit läuft: etwas mehr Spiel, dafür seltener nachziehen */
  const ist=u.pos+(Date.now()-u.ms)/1000,d=jetzt()-ist;if(Math.abs(d)<(/^2[39]/.test(liveQ?.fps||'')?.06:.03)){liveM.fehl=0;return}
  /* Kleine Abweichungen zieht der Ton im Lauf nach, mit weichem Übergang */
  if(Math.abs(d)<.3&&n-liveM.ms>warte+800){liveM.gem=n+600+Math.max(0,liveM.vor)*1000;return app('sprung',{bei:ist+.25,nach:ist+.25+d,von:ist})}
  if(n-liveM.ms<warte+800&&Math.abs(d)<4)liveM.vor=kl(liveM.vor+d,-.2,4);liveM.fehl++;await los()}
setInterval(liveTakt,33);

/* ---------- Anzeige ---------- */
const liveZeit=x=>{const a=Math.max(0,Math.ceil(x-1e-3)),h=Math.floor(a/3600);return(h?h+':'+zwei(Math.floor(a/60)%60):Math.floor(a/60))+':'+zwei(a%60)};
function liveBaue(){const e=$('#livef');e.hidden=!E.live;document.body.classList.toggle('live',!!E.live);if(!E.live)return;const s=S(),mk=P.liveMarker!==0;
  if(!$('#liveuhr'))e.innerHTML=`<div class="lk"><div class="lst"><i></i><span id="livesig"></span><select id="liveq" aria-label="${_t('Eingang für Live','Input for Live')}"><option value="auto">${_t('LTC oder MTC','LTC or MTC')}</option><option value="ltc">${_t('Nur LTC','LTC only')}</option><option value="mtc">${_t('Nur MTC','MTC only')}</option></select><button class="schalt" id="liveton"><i></i>${_t('Ton','Sound')}</button></div><strong id="liveuhr">--:--:--:--</strong><div class="lso"><b id="liveso"></b><span id="livere" class="num"></span></div><div class="lma"><span id="livema"></span><span id="livenm"></span></div></div><div class="lr"><div class="lchips"><div id="lchips"></div><div class="lzahl" role="group" aria-label="${_t('Zeilen in der Liste','Rows in the list')}"><button data-lzahl="-1" title="${_t('Weniger Zeilen, größer','Fewer rows, bigger')}">−</button><span id="lzahl"></span><button data-lzahl="1" title="${_t('Mehr Zeilen, kleiner','More rows, smaller')}">+</button></div></div><div id="lroll"><p id="lleer" hidden></p></div></div>`;
  $('#liveq').value=E.liveQ;const t=$('#liveton');t.classList.toggle('an',E.liveTon);t.setAttribute('aria-pressed',E.liveTon);t.title=E.liveTon?_t('Der Song ist zu hören. Klick: stumm','The song is audible. Click: mute'):_t('Stumm. Klick: Song im Takt vom Eingang mitspielen','Muted. Click: play the song in sync with the input');$('#lzahl').textContent=_t(`${E.liveN} Zeilen`,`${E.liveN} rows`);
  setz($('#lchips'),[`<button data-lmarker class="${mk?'an':''}" aria-pressed="${mk}" style="--c:var(--akz)"><i></i>Marker</button>`,...P.typen.map((T,i)=>`<button data-lspur="${i}" class="${liveAn(T)?'an':''}" aria-pressed="${liveAn(T)}" style="--c:${T.c}"><i></i>${esc(T.n)}</button>`)].join(''));liveL=null}
/* Alles, was im Song noch kommt, nach Zeit. Zwischen den Songs stehen hier die Starts der nächsten. */
function liveListe(){const s=S(),k=(liveFrei()?'-':s?.id)+' '+fassung;if(liveL?.k===k)return liveL.l;let l=[];
  if(liveFrei())l=P.songs.map(q=>({id:'s'+q.id,song:q,t:0,n:q.name,u:_t('Song startet','Song starts'),c:'var(--akz)'}));
  else if(s){const nr=nummern(s);for(const c of sortiert(s)){const T=typ(c.k);if(T&&liveAn(T)){const z=`${T.n} ${zahl(nr.get(c.i))}`;l.push({id:c.i,t:c.t,n:c.n||z,u:c.n?z:'Cue',c:T.c})}}
    if(P.liveMarker!==0)s.teile.forEach((m,i)=>l.push({id:'m'+i+' '+m[0],t:m[0],n:mName(s,i),u:'Marker',c:'var(--akz)',m:1}));l.sort((a,b)=>a.t-b.t)}
  liveL={k,l};return l}
/* Dieselben Einträge mit Restzeit. Zwischen den Songs läuft jeder auf seinen eigenen Start zu. */
function liveReste(){const q=liveQ,frei=liveFrei(),t=S()?jetzt():0,tcS=frei?q.sek+(q.da||q.rollt?(Date.now()-(uh?.ms||0))/1000:0):0,z=liveListe().map(x=>[x,x.song?-livePos(x.song,tcS):x.t-t]);return frei?z.filter(x=>x[1]>0).sort((a,b)=>a[1]-b[1]):z}
/* Zwischen zwei Abfragen läuft die Uhr selbst weiter, damit sie nie hakt. Drop Frame zählt die App vor. */
function liveUhrText(q){if(!q?.tc)return'--:--:--:--';if(!(q.da||q.rollt)||q.tc.includes(';'))return q.tc;const f=Math.round(parseFloat(q.fps.replace(',','.')))||30,n=Math.floor(tag(q.sek+kl((Date.now()-uh.ms)/1000,0,1))*f+1e-6);return[n/f/3600,n/f/60%60,n/f%60,n%f].map(x=>zwei(Math.floor(x))).join(':')}
const liveText=(e,t)=>{if(e.textContent!==t)e.textContent=t};
function liveBild(){if(!E.live||!$('#liveuhr'))return;const s=S(),q=liveQ,da=!!q?.da,rollt=!!q?.rollt,frei=liveFrei(),lk=$('.lk');lk.classList.toggle('da',da);lk.classList.toggle('rollt',!da&&rollt);
  liveText($('#liveuhr'),liveUhrText(q));
  /* Ohne Signal steht hier, woran es liegt */
  const lf=E.liveQ!=='mtc'&&E.ltcEin&&uh?.ltc?.fehler,hat=E.liveQ!=='mtc'&&E.ltcEin||E.liveQ!=='ltc'&&(!uh||uh.mtc?.ports?.length),sig=
    !da&&!rollt&&(lf||!hat)?lf||_t('Kein Eingang gewählt, siehe Einstellungen','No input selected, see Settings'):!q?_t('Kein Signal','No signal'):da?`${q.titel}, ${_k(q.fps)} fps`:rollt?`${q.titel}, After Roll`:_t(`${q.titel} steht`,`${q.titel} stopped`);liveText($('#livesig'),sig);$('#livesig').title=sig;
  const t=s?jetzt():0,l=s?.teile||[],i=l.findLastIndex(m=>m[0]<=t+.001),n=l[i+1];
  liveText($('#liveso'),!s?'':frei?_t('Kein Song bei dieser Zeit','No song at this time'):s.name);liveText($('#livere'),s&&!frei?_t('noch ','')+liveZeit(dauer()-t)+_t('',' left'):'');
  liveText($('#livema'),!frei&&i>=0?mName(s,i):'');liveText($('#livenm'),!frei&&n?`→ ${mName(s,i+1)} ${liveZeit(n[0]-t)}`:'');
  /* Lieber weniger Zeilen als unlesbare */
  const r=$('#lroll'),N=kl(E.liveN,1,Math.max(1,Math.floor(r.clientHeight/28))),h=Math.floor(r.clientHeight/N);if(h<1)return;if(r._h!==h){r._h=h;r.style.setProperty('--lh',h+'px')}
  let z=liveReste();const erste=z.findIndex(x=>x[1]>-LIVE_REST);z=erste<0?[]:z.slice(erste);let zeig=z.slice(0,N);
  /* Der nächste Marker bleibt immer im Bild, auch wenn viele Cues davor liegen */
  if(!frei&&N>1&&z.length>N&&!zeig.some(x=>x[0].m&&x[1]>0)){const m=z.find(x=>x[0].m&&x[1]>0);if(m)zeig[N-1]=m}
  const weg=new Set(liveR.keys());zeig.forEach(([x,rest],j)=>{let e=liveR.get(x.id);weg.delete(x.id);
    if(!e){e=document.createElement('div');e.innerHTML='<i></i><span><b></b><small></small></span><strong class="num"></strong>';e.style.transform=`translateY(${j*h}px)`;r.append(e);liveR.set(x.id,e);e._t=[$('b',e),$('small',e),$('strong',e),$('i',e)]}
    const kl2=`lz${x.m?' mk':''}${rest<=0?' jetzt':rest<=5?' gleich':''}`;if(e.className!==kl2)e.className=kl2;if(e._c!==x.c)e.style.setProperty('--c',e._c=x.c);
    const y=`translateY(${j*h}px)`;if(e._y!==y)e.style.transform=e._y=y;liveText(e._t[0],x.n);liveText(e._t[1],x.u);liveText(e._t[2],liveZeit(rest));
    const b=`scaleX(${kl(1-rest/LIVE_VOR,0,1).toFixed(4)})`;if(e._b!==b)e._t[3].style.transform=e._b=b});
  for(const k of weg){liveR.get(k).remove();liveR.delete(k)}
  const p=$('#lleer');p.hidden=!!zeig.length;if(!zeig.length)liveText(p,!s?_t('Noch kein Song geladen','No song loaded yet'):frei?_t('Danach kommt kein Song mehr','No more songs after this'):P.typen.some(liveAn)||P.liveMarker!==0?_t('In diesem Song kommt nichts mehr','Nothing more to come in this song'):_t('Oben Spuren wählen','Choose lanes above'))}

/* ---------- Bedienung ---------- */
function liveTonStelle(an){E.liveTon=an;tcSenden();liveBaue();sichereBald()}
function liveKlick(z){let x;if(z('#liveton'))return liveTonStelle(!E.liveTon);
  if(x=z('[data-lzahl]'))E.liveN=kl(E.liveN+ +x.dataset.lzahl,3,14);
  else if(z('[data-lmarker]'))tu(()=>P.liveMarker=P.liveMarker===0?1:0);else if(x=z('[data-lspur]')){const T=P.typen[+x.dataset.lspur];tu(()=>T.live=liveAn(T)?0:1)}else return;liveBaue();sichereBald()}
document.addEventListener('change',e=>{if(e.target.id!=='liveq')return;E.liveQ=e.target.value;liveKey='';liveTc={};e.target.blur();sichereBald()});
/* Tasten, die in Live nichts steuern dürfen oder deren Liste gerade nicht da ist. true heißt erledigt */
function liveTaste(e){const k=e.key.toLowerCase();if(e.code==='Space'){e.preventDefault();if(!e.repeat)liveHinweis();return true}if((k==='<'||k==='>')&&liveLaeuft()){liveHinweis();return true}return['r','i','o','l','f'].includes(k)}

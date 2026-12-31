/* ---------- Updates von GitHub ---------- */
/* Die App selbst prüft, lädt und installiert. Hier steht nur, was man davon sieht. */
let UPD={stand:''},GH={angemeldet:false,name:'',moeglich:false},updProzent=null,ghWartet=false;

async function updatePruefen(vonHand){
  try{UPD=await app('updatePruefe');GH=await app('githubStand')}catch(e){UPD={stand:'fehler',text:e.message}}
  updKnopf();updInfo();
  if(UPD.stand==='neu'){if(!updStoert())updDialog();else sag(_t(`TC Marker ${UPD.version} ist da. Oben auf «Update», wenn es passt.`,`TC Marker ${UPD.version} is available. Click «Update» at the top when it suits you.`))}
  /* Einmal fragen, danach steht es unter Einstellungen, Info */
  else if(UPD.stand==='anmelden'&&GH.moeglich&&!vonHand&&!E.updGefragt&&!updStoert())updAnmeldeFrage();
  return UPD}
/* Während einer Show oder mitten in einem Dialog platzt nichts auf */
const updStoert=()=>uhr.spielt||E.live||E.ltc||E.ltcLink||!!$('.schleier');
function updKnopf(){const b=$('#upd'),neu=UPD.stand==='neu';b.hidden=!neu;if(neu){b.textContent=`Update ${UPD.version}`;b.title=_t('Neue Version laden und installieren','Download and install the new version')}passeKopf()}

function updDialog(){
  if(UPD.stand!=='neu')return;
  dialog(`<h1>${_t(`TC Marker ${esc(UPD.version)} ist da`,`TC Marker ${esc(UPD.version)} is available`)}</h1><p>${_t(`Du hast ${esc(UPD.eigene)}. Die App lädt das Update, ersetzt sich selbst und startet neu. Dein Projekt bleibt, Widerrufen beginnt von vorn.`,`You have ${esc(UPD.eigene)}. The app downloads the update, replaces itself and restarts. Your project stays, the undo history starts over.`)}</p>${UPD.neu?.length?`<ul class="neues">${UPD.neu.map(x=>`<li>${esc(x)}</li>`).join('')}</ul>`:''}<div class="fuss"><button class="knopf" data-spaeter>${_t('Später','Later')}</button><button class="knopf stark" data-jetzt>${_t('Jetzt aktualisieren','Update now')}</button></div>`,d=>{$('[data-spaeter]',d).onclick=schliesse;$('[data-jetzt]',d).onclick=updInstallieren})}

async function updInstallieren(){
  updProzent=0;
  const d=dialog(`<h1>${_t('Update wird geladen','Downloading update')}</h1><progress id="updbalken" max="100" value="0"></progress><p id="updtext">0 %</p><div class="fuss"><button class="knopf" data-ab>${_t('Abbrechen','Cancel')}</button></div>`,d=>$('[data-ab]',d).onclick=schliesse);
  try{
    await app('updateLade');
    /* Wer den Dialog zugemacht hat oder inzwischen spielt, wird nicht vom Neustart überrascht */
    if(!d.isConnected||uhr.spielt||E.live||E.ltc||E.ltcLink){updProzent=null;return sag(uhr.spielt||E.live||E.ltc||E.ltcLink?_t('Das Update ist geladen. Zum Neustarten erst Wiedergabe, Live und LTC aus, dann oben auf «Update».','The update is downloaded. To restart, turn off playback, Live and LTC first, then click «Update» at the top.'):_t('Das Update ist geladen. Oben auf «Update», um neu zu starten.','The update is downloaded. Click «Update» at the top to restart.'))}
    $('#updtext',d).textContent=_t('Wird installiert, die App startet gleich neu …','Installing, the app will restart in a moment …');$('#updbalken',d).value=100;$('[data-ab]',d).remove();
    clearTimeout(sT);await app('autosave',{text:stand()});await app('updateEinspielen')
  }catch(e){updProzent=null;dialog(`<h1>${_t('Update hat nicht geklappt','Update failed')}</h1><p>${esc(e.message)}</p><div class="fuss"><button class="knopf" data-zu>${_t('Schließen','Close')}</button><button class="knopf stark" data-nochmal>${_t('Nochmal','Try again')}</button></div>`,d=>{$('[data-zu]',d).onclick=schliesse;$('[data-nochmal]',d).onclick=()=>updatePruefen(true)})}}
function updFortschritt(p){if(updProzent===null)return;updProzent=p;const b=$('#updbalken');if(b){b.value=p;$('#updtext').textContent=p+' %'}}

/* ---------- Anmelden bei GitHub ---------- */
function updAnmeldeFrage(){E.updGefragt=true;sichereBald();
  dialog(`<h1>${_t('Updates einschalten','Turn on updates')}</h1><p>${_t('TC Marker kann sich selbst auf den neuesten Stand bringen. Solange das Projekt privat ist, braucht es dafür einmal dein GitHub-Konto. Die Anmeldung darf nur TC Marker lesen.','TC Marker can keep itself up to date. While the project is private, it needs your GitHub account once for that. The sign-in can only read TC Marker.')}</p><div class="fuss"><button class="knopf" data-spaeter>${_t('Später','Later')}</button><button class="knopf stark" data-go>${_t('Mit GitHub anmelden','Sign in with GitHub')}</button></div>`,d=>{$('[data-spaeter]',d).onclick=schliesse;$('[data-go]',d).onclick=ghAnmelden})}
async function ghAnmelden(){
  let r;try{r=await app('githubAnmelden')}catch(e){return sag(e.message,1)}
  ghWartet=true;
  dialog(`<h1>${_t('Mit GitHub anmelden','Sign in with GitHub')}</h1><p>${_t('Der Knopf kopiert den Code und öffnet GitHub im Browser. Dort einfügen und bestätigen, dann geht es hier von selbst weiter.','The button copies the code and opens GitHub in your browser. Paste it there and confirm, then this continues by itself.')}</p><div class="ghcode num">${esc(r.code)}</div><p class="ghwarte">${_t('Wartet auf GitHub …','Waiting for GitHub …')}</p><div class="fuss"><button class="knopf" data-ab>${_t('Abbrechen','Cancel')}</button><button class="knopf stark" data-go>${_t('Code kopieren und GitHub öffnen','Copy code and open GitHub')}</button></div>`,d=>{
    $('[data-ab]',d).onclick=()=>{ghWartet=false;app('githubAbbrechen');schliesse()};
    $('[data-go]',d).onclick=async()=>{await app('kopiere',{text:r.code});await app('githubOeffnen')}})}
async function ghFertig(d){
  const offen=ghWartet&&!!$('.ghcode');ghWartet=false;if(offen)schliesse();
  if(!d.ok)return sag(d.text,1);
  GH=await app('githubStand');sag(d.name?_t(`Angemeldet als ${d.name}`,`Signed in as ${d.name}`):_t('Angemeldet','Signed in'));
  const r=await updatePruefen(true);
  if(r.stand==='aktuell')sag(_t('Angemeldet, du hast die neueste Version','Signed in, you have the latest version'));
  if(r.stand==='keinZugriff')sag(updText(),1)}

/* ---------- Abschnitt unter Einstellungen, Info ---------- */
const updText=()=>({neu:_t(`Version ${UPD.version} ist da`,`Version ${UPD.version} is available`),aktuell:_t('Du hast die neueste Version','You have the latest version'),anmelden:GH.moeglich?_t('Dafür bei GitHub anmelden','Sign in with GitHub for this'):_t('Auf GitHub ist keine Version zu finden','No version found on GitHub'),keinZugriff:_t('Dein GitHub-Konto hat keinen Zugriff auf TC Marker','Your GitHub account has no access to TC Marker'),offline:_t('GitHub ist gerade nicht erreichbar','GitHub cannot be reached right now'),fehler:UPD.text||_t('Suche fehlgeschlagen','Search failed'),sucht:_t('Sucht …','Searching …')})[UPD.stand]||_t('Noch nicht gesucht','Not checked yet');
function updInfo(){const e=$('#updinfo');if(!e)return;
  const konto=GH.angemeldet?`<dt>GitHub</dt><dd>${esc(GH.name||_t('angemeldet','signed in'))}<button class="knopf" data-gh="ab">${_t('Abmelden','Sign out')}</button></dd>`:GH.moeglich?`<dt>GitHub</dt><dd>${_t('nicht angemeldet','not signed in')}<button class="knopf" data-gh="an">${_t('Mit GitHub anmelden','Sign in with GitHub')}</button></dd>`:'';
  e.innerHTML=`<dt>Status</dt><dd>${esc(updText())}<button class="knopf${UPD.stand==='neu'?' stark':''}" data-such>${UPD.stand==='neu'?_t('Jetzt aktualisieren','Update now'):_t('Jetzt suchen','Check now')}</button></dd>${konto}`;
  $('[data-such]',e).onclick=async()=>{if(UPD.stand==='neu')return updDialog();UPD={stand:'sucht'};updInfo();await updatePruefen(true)};
  const g=$('[data-gh]',e);if(g)g.onclick=async()=>{if(g.dataset.gh==='an')return ghAnmelden();await app('githubAbmelden');GH=await app('githubStand');UPD={stand:''};updKnopf();updInfo()}}

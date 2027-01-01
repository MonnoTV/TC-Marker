'use strict';
/* Deutsch und Englisch. Jeder Text steht dort, wo er gebraucht wird, als _t('Deutsch','English').
   Die Sprache setzt die App in window.SPRACHE, bevor die Seite lädt. Umschalten lädt die Seite neu.
   Eigene Namen (Spuren, Cues, Marker, Tags) werden nie übersetzt. */
const SPRACHE=globalThis.SPRACHE==='en'?'en':'de',_t=(de,en)=>SPRACHE==='en'?en:de;
/* Kommazahl in der Schreibweise der Sprache */
const _k=s=>SPRACHE==='en'?String(s).replace(',','.'):String(s).replace('.',',');

/* Die festen Texte aus index.html. Dort steht Deutsch. */
if(SPRACHE==='en'&&typeof document!=='undefined'){
  const e=s=>document.querySelector(s),titel=(s,x)=>e(s).title=x,text=(s,x)=>e(s).textContent=x;
  document.documentElement.lang='en';
  titel('#play','Play/Pause (Space)');titel('#tc','Set the timecode of this song');titel('#bpm','Tempo and beat grid');
  titel('#snap','Cues snap to eighth notes (N)');titel('#loop','Repeat the selection (R)');
  titel('#ltc','Send LTC as audio');titel('#mtc','Send MTC over MIDI');titel('#ndi','Send the video as an NDI source, e.g. for Capture');titel('#live','Follow the incoming timecode');titel('#rec','Record cues fired on the console');e('#rec').lastChild.textContent='From console';
  text('#einst','Settings');titel('#mehr','More buttons');titel('#autob','Set cues automatically in the selected range');text('#autob','Auto Cues');
  titel('#griff','Drag to change height');titel('#griff2','Drag to change width, double-click to enlarge');
  text('[data-reiter="liste"]','Cue List');text('[data-reiter="pult"]','Console');titel('#videor','Video and automatic cues');
  e('#sortw').setAttribute('aria-label','Sort cue list');text('[data-sort="zeit"]','By time');text('[data-sort="tags"]','By tags');
  [...document.querySelectorAll('.thead span')].forEach((s,i)=>s.textContent=['','Cue','Time','Type','Name','Fade'][i]);
  titel('#last','Load of the whole computer');
}

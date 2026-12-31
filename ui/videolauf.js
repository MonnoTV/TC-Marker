/* Die Tonspur im Video muss aus sein, stumm reicht nicht: Mit Ton kostet jede Tempoänderung und jeder Start rund 0,3 s. */
function videoTonAus(v){const l=v.audioTracks;if(l)for(let i=0;i<l.length;i++)if(l[i].enabled)l[i].enabled=false}
/* Video an der Songzeit halten. Selten eingreifen: Jede Tempoänderung und jeder Sprung kostet das Video einen Moment. */
function videoFuehre(v,z,laeuft){videoTonAus(v);const n=performance.now(),x=v._f||(v._f={rate:0,sprung:0,vorlauf:.08});
  if(!laeuft){if(!v.paused)v.pause();if(v.playbackRate!==1)v.playbackRate=1;const q=Math.max(0,Math.min(v.duration||0,z));if(!v.seeking&&Math.abs(v.currentTime-q)>.02)v.currentTime=q;x.start=0;return}
  /* Song gesprungen: neu ansetzen, statt den Sprung für Trägheit zu halten */
  if(x.start&&Math.abs(z-x.z-(n-x.n)/1000)>.3)x.start=0;x.z=z;x.n=n;
  if(!x.start){x.start=n;x.sprung=0;x.vorlauf=.08;if(Math.abs(v.currentTime-z)>.05)v.currentTime=z+(v.paused?0:.05)}
  if(v.paused)v.play().catch(()=>{});if(v.seeking||n-x.start<250)return;const d=v.currentTime-z;
  if(Math.abs(d)>.35){if(n-x.sprung>1200){if(x.sprung&&n-x.sprung<4000&&Math.abs(d)<1.5)x.vorlauf=Math.max(0,Math.min(1,x.vorlauf-d));x.sprung=n;v.currentTime=z+x.vorlauf}return}
  if(n-x.rate<400)return;const r=Math.abs(d)<.02?1:Math.max(.9,Math.min(1.1,Math.round((1-d*.8)*50)/50));if(Math.abs(r-v.playbackRate)>.005){v.playbackRate=r;x.rate=n}}

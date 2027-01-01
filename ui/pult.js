'use strict';
/* Export und Import für grandMA3 (geprüft gegen onPC 2.5.1) und grandMA2 (noch nicht am Pult geprüft). */
const Pult=(()=>{
/* Ohne sprache.js, also in einem Test außerhalb der App, bleibt es bei Deutsch */
const en=typeof SPRACHE!=='undefined'&&SPRACHE==='en',ue=(de,eng)=>en?eng:de;
const lua=s=>'"'+String(s??'').replace(/[\r\n\t]+/g,' ').replace(/\\/g,'\\\\').replace(/"/g,'\\"')+'"',z=x=>{const s=String(+(+x).toFixed(6));return/[.e]/.test(s)?s:s+'.0'};
const xml=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&apos;'}[c]));
const datei=s=>s.normalize('NFKD').replace(/[^\w -]/g,'').trim().replace(/\s+/g,'_').slice(0,40)||'Export';

const MA3_LUA=String.raw`
-- Meldungen in der Sprache, die beim Export im TC Marker eingestellt war
local function W(de, en) if D.en then return en end return de end
local function zahl(x) return tonumber(x) or 0 end
local function text(s) return (tostring(s):gsub('"', "'"):gsub("\\", "/")) end
local function nr(x) local s = string.format("%.3f", x):gsub("0+$", ""):gsub("%.$", "") return s end

local function aufzaehlen(l)
  table.sort(l)
  local t, i = {}, 1
  while i <= #l do
    local j = i
    while l[j + 1] == l[j] + 1 do j = j + 1 end
    t[#t + 1] = j > i + 1 and (l[i] .. W(" bis ", " to ") .. l[j]) or (j > i and (l[i] .. ", " .. l[j]) or tostring(l[i]))
    i = j + 1
  end
  return table.concat(t, ", ")
end

-- Zeit aus der MA3 in Sekunden: 1h00m00.50 oder mit Frames 1h00m00:15
local function sekunden(x, fps)
  x = tostring(x)
  local n = function(z) return tonumber(x:match("(%d+)" .. z)) or 0 end
  local rest = x:gsub("^.*[dhm]", "")
  local s, f = rest:match("^(%d+):(%d+)$")
  return n("d") * 86400 + n("h") * 3600 + n("m") * 60 + (s and s + f / fps or tonumber(rest) or 0)
end

-- Die Marker-Spur legt die MA3 in jeder Gruppe selbst an, greifbar ist sie erst einen Moment später
local function markerSpur(gruppe)
  for _ = 1, 40 do
    for _, c in ipairs(gruppe:Children()) do
      local ok, k = pcall(function() return c:GetClass() end)
      if ok and k == "MarkerTrack" then return c end
    end
    if not coroutine.isyieldable() then break end
    coroutine.yield(0.05)
  end
  return gruppe:Append("MarkerTrack")
end

local function main(display)
  local dp = DataPool()
  local anzahl = 0
  for _, s in ipairs(D.songs) do anzahl = anzahl + #s.seqs end
  -- Sequences mit fester Nummer aus dem TC Marker. Was davon schon da ist, bleibt wie es ist.
  local fest, alt = {}, {}
  for _, n in ipairs(D.fest) do fest[n] = true end -- auch die von Songs und Spuren, die in diesem Export nicht dabei sind
  for _, s in ipairs(D.songs) do for _, q in ipairs(s.seqs) do if q.nr then
    anzahl = anzahl - 1; fest[q.nr] = true
    if dp.Sequences[q.nr] then alt[q.nr] = 0 end
  end end end
  local function nummern(pool, ab, n)
    local t = {}
    while #t < n do if pool ~= dp.Sequences or not fest[ab] then t[#t + 1] = ab end ab = ab + 1 end
    return t
  end
  local function belegt(pool, ab, n)
    local t = {}
    for _, i in ipairs(nummern(pool, ab, n)) do local o = pool[i] if o then t[#t + 1] = i .. " " .. tostring(o.name) end end
    return t
  end
  local function frei(pool, ab, n)
    while ab + n < 9999 do if #belegt(pool, ab, n) == 0 then return ab end ab = ab + 1 end
  end
  local seqAb, tcAb, neu = D.seq, D.tc, true
  -- D.nur: nur Timecode-Events. Sequences und Executoren bleiben dann, wie sie sind.
  local bs, bt = D.nur and {} or belegt(dp.Sequences, seqAb, anzahl), belegt(dp.Timecodes, tcAb, #D.songs)
  if #bs + #bt > 0 then
    local fs, ft = D.nur and seqAb or frei(dp.Sequences, seqAb, anzahl), frei(dp.Timecodes, tcAb, #D.songs)
    local l = {}
    for i, v in ipairs(bs) do if i <= 8 then l[#l + 1] = "Sequence " .. v end end
    if #bs > 8 then l[#l + 1] = W("und ", "and ") .. (#bs - 8) .. W(" weitere Sequences", " more sequences") end
    for i, v in ipairs(bt) do if i <= 4 then l[#l + 1] = "Timecode " .. v end end
    local r = MessageBox({ title = "TC Marker", message = W("Schon belegt:\n", "Already in use:\n") .. table.concat(l, "\n") ..
      (D.nur and W("\n\nAktualisieren: Die Gruppe «TC Marker» wird ersetzt, eigene Spuren bleiben.\nNeu anlegen: ab Timecode ", "\n\nUpdate: the group «TC Marker» is replaced, your own tracks stay.\nCreate new: from timecode ") .. tostring(ft) .. "." or
      W("\n\nAktualisieren: Cues mit gleicher Nummer behalten ihre Werte, Name und Fade werden neu gesetzt, fehlende Cues kommen dazu. Gelöscht wird in Sequences nichts.", "\n\nUpdate: cues with the same number keep their values, name and fade are set again, missing cues are added. Nothing is deleted in sequences.") ..
      W("\nNeu anlegen: ab Sequence ", "\nCreate new: from sequence ") .. tostring(fs) .. W(" und Timecode ", " and timecode ") .. tostring(ft) .. "."),
      commands = { { value = 1, name = W("Neu anlegen", "Create new") }, { value = 2, name = W("Aktualisieren", "Update") }, { value = 0, name = W("Abbrechen", "Cancel") } } })
    if not r or not r.success or r.result == 0 then return end
    if r.result == 1 then seqAb, tcAb = fs, ft else neu = false end
  end

  -- Nur Timecode: Auf welche Sequence zeigt welche Spur? Weicht das vom letzten Export ab, entscheidet der Mensch.
  local ziel = {}
  if D.nur then
    local l, anders = nummern(dp.Sequences, seqAb, anzahl), {}
    for si, song in ipairs(D.songs) do
      local alte, zaehl = {}, {}
      local tc = not neu and dp.Timecodes[tcAb + si - 1]
      if tc then for _, g in ipairs(tc:Children()) do if (tostring(g.name) == "TC Marker" or tostring(g.name) == "Cue Marker") then
        for _, c in ipairs(g:Children()) do pcall(function()
          local n = tostring(c.name)
          if c.Target then alte[n] = c.Target; zaehl[n] = (zaehl[n] or 0) + 1 end
        end) end
      end end end
      local hier = {}
      for _, seq in ipairs(song.seqs) do hier[seq.spur] = (hier[seq.spur] or 0) + 1 end
      ziel[si] = {}
      for qi, seq in ipairs(song.seqs) do
        local z = { nr = seq.nr or table.remove(l, 1) }
        local a = alte[seq.spur]
        if a and not seq.nr and zaehl[seq.spur] == 1 and hier[seq.spur] == 1 then
          z.alt = zahl(a.no)
          if z.alt ~= z.nr then anders[#anders + 1] = seq.spur .. W(": bisher ", ": so far ") .. z.alt .. " " .. tostring(a.name) .. W(", eingestellt ", ", set to ") .. z.nr end
        end
        ziel[si][qi] = z
      end
    end
    local behalten = false
    if #anders > 0 then
      local t = table.concat(anders, "\n", 1, math.min(#anders, 10)) .. (#anders > 10 and (W("\nund ", "\nand ") .. (#anders - 10) .. W(" weitere Spuren", " more tracks")) or "")
      local r = MessageBox({ title = "TC Marker", message = W("Diese Spuren zeigen im Pult auf andere Sequences als im TC Marker eingestellt:\n", "On the console these tracks point to other sequences than set in TC Marker:\n") .. t,
        commands = { { value = 1, name = W("Bisherige behalten", "Keep current") }, { value = 2, name = W("Eingestellte nehmen", "Use TC Marker's") }, { value = 0, name = W("Abbrechen", "Cancel") } } })
      if not r or not r.success or r.result == 0 then return end
      behalten = r.result == 1
    end
    if behalten then for _, zs in ipairs(ziel) do
      local von = {}
      for _, z in ipairs(zs) do if z.alt then von[z.alt] = true end end
      -- Eine neue Spur darf nicht auf der Sequence einer anderen landen
      for _, z in ipairs(zs) do if z.alt then z.nr = z.alt elseif von[z.nr] then z.besetzt = true end end
    end end
  end

  local undo = CreateUndo("TC Marker")
  local balken = StartProgress("TC Marker")
  local freie, schritt, liste, gemeldet = nummern(dp.Sequences, seqAb, anzahl), 0, {}, {}
  local gesamt = 0
  for _, s in ipairs(D.songs) do gesamt = gesamt + #s.seqs end
  SetProgressRange(balken, 0, gesamt)
  local cues, events, marker, voll, gruppen, versatz, verrutscht = 0, 0, 0, {}, {}, {}, {}
  local ziele, ohne, raus, plaetze, blieb = {}, {}, {}, {}, {}
  -- Freier Platz auf einer Page: erst X1 bis X8 (291 bis 298), dann X9 bis X16 (191 bis 198), danach die übrigen
  local reihe = {}
  for _, r in ipairs({ { 291, 298 }, { 191, 198 }, { 201, 215 }, { 301, 315 }, { 401, 415 }, { 101, 115 } }) do for e = r[1], r[2] do reihe[#reihe + 1] = e end end
  local function platz(seite, q)
    local da = {}
    for _, x in ipairs(dp.Pages[seite]:Children()) do if x and x.Object then
      if x.Object == q then return nil, zahl(x.no) end
      da[zahl(x.no)] = true
    end end
    for _, e in ipairs(reihe) do if not da[e] and not D.exfest[seite .. "." .. e] then return e end end
  end
  -- Create geht nur bis etwas hinter die höchste belegte Nummer. Weiter oben: auf einem freien Platz anlegen und hinschieben.
  local function anlegen(pool, art, n)
    local x = pool:Create(n)
    if x then return x end
    local f = 1
    while pool[f] do f = f + 1 end
    if not pool:Create(f) then return nil end
    Cmd("Move " .. art .. " " .. f .. " At " .. art .. " " .. n .. " /NoConfirmation")
    return pool[n]
  end
  local ok, fehler = pcall(function()
    for si, song in ipairs(D.songs) do
      local tn = tcAb + si - 1
      local tc = dp.Timecodes[tn] or anlegen(dp.Timecodes, "Timecode", tn)
      if not tc then error("Timecode " .. tn .. W(" lässt sich nicht anlegen", " cannot be created")) end
      tc.Name = song.name
      tc.FrameReadout = song.fps .. " fps"
      tc.TCSlot = 0 -- 0 ist Selected: immer der gewählte Timecode-Slot
      tc.AutoStart = "Yes"
      tc.AutoStop = "Yes"
      for i = #tc:Children(), 1, -1 do
        local gn = tostring(tc:Children()[i].name)
        if gn == "TC Marker" or gn == "Cue Marker" then
          Cmd("Delete Timecode " .. tn .. "." .. i .. " /NoConfirmation")
        end
      end
      -- Die Zeiten stehen so in der Show, wie der Timecode ankommt, also Offset 0.
      -- Liegen eigene Spuren in der Show, bleibt deren Offset, sonst würden sie verrutschen.
      local ab = 0
      if #tc:Children() > 0 then
        ab = sekunden(tc.OffsetTCSlot, song.fps)
        local erste = song.ende
        for _, s in ipairs(song.seqs) do for _, c in ipairs(s.cues) do erste = math.min(erste, c[3]) end end
        for _, m in ipairs(song.marker) do erste = math.min(erste, m[1]) end
        if ab > erste then ab = 0; verrutscht[#verrutscht + 1] = tn end
      end
      if ab == 0 then tc.OffsetTCSlot = 0.0 end
      tc.Duration = song.ende - ab
      versatz[si] = ab
      local gruppe = tc:Append("TrackGroup")
      gruppe.Name = "TC Marker"
      for qi, seq in ipairs(song.seqs) do
        SetProgress(balken, schritt)
        schritt = schritt + 1
        local s = seq.nr or table.remove(freie, 1)
        local q, da = nil, {}
        if D.nur then
          local z = ziel[si][qi]
          s = z.nr
          q = not z.besetzt and dp.Sequences[s] or nil
          if q then
            for _, c in ipairs(q:Children()) do if c.no then da[zahl(c.no)] = c end end
            ziele[#ziele + 1] = seq.spur .. ": Sequence " .. s .. " " .. tostring(q.name)
          else ohne[#ohne + 1] = seq.spur .. " (Sequence " .. s .. (z.besetzt and W(" gehört schon zu einer anderen Spur)", " already belongs to another track)") or ")") end
        else
        local lassen = seq.nr ~= nil and (alt[s] ~= nil or gemeldet[s] ~= nil)
        if not gemeldet[s] then gemeldet[s] = true; liste[#liste + 1] = s end
        q = dp.Sequences[s] or anlegen(dp.Sequences, "Sequence", s)
        if not q then error("Sequence " .. s .. W(" lässt sich nicht anlegen", " cannot be created")) end
        if not lassen then q.Name = seq.name end
        local fertig = {}
        for _, c in ipairs(q:Children()) do if c.no then da[zahl(c.no)] = c end end
        -- In aufsteigender Reihenfolge anlegen, auch wenn der Song die Cues durcheinander ruft
        local reihum = {}
        for i, c in ipairs(seq.cues) do reihum[i] = c end
        table.sort(reihum, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end return a[3] < b[3] end)
        for _, c in ipairs(reihum) do
          local k = math.floor(c[1] * 1000 + 0.5)
          if not fertig[k] then -- ein Cue kann mehrere Schläge haben
          fertig[k] = true
          cues = cues + 1
          local gab = da[k] ~= nil
          if not gab then local n = q:Append("Cue") n.No = c[1] if lassen and alt[s] then alt[s] = alt[s] + 1 end end
          if not (lassen and gab) then
          local ziel = "Sequence " .. s .. " Cue " .. nr(c[1])
          if c[2] ~= "" then Cmd("Label " .. ziel .. ' "' .. text(c[2]) .. '"') end
          Cmd("Set " .. ziel .. ' Property "CueInFade" ' .. string.format("%.3f", c[4]))
          if c[5] then Cmd("Set " .. ziel .. ' Property "CueOutFade" ' .. string.format("%.3f", c[5])) end
          end
          end
        end
        da = {}
        for _, c in ipairs(q:Children()) do if c.no then da[zahl(c.no)] = c end end
        end
        -- Die automatisch angelegte Spur und Time Range nehmen keine Events an, darum eigene
        local spur = gruppe:Append("Track")
        if q then spur.Target = q end
        spur.Name = seq.spur
        local bereich = spur:Append("TimeRange")
        local unter = bereich:Append("CmdSubTrack")
        local fehlt = {}
        for _, c in ipairs(seq.cues) do
          local ziel = da[math.floor(c[1] * 1000 + 0.5)]
          if q and not ziel then fehlt[nr(c[1])] = c[1] else
          local e = unter:Append("CmdEvent")
          e.Time = c[3] - ab
          -- Ohne Sequence gibt es keinen Cue zum Anspringen, dann zählt Go+ weiter, sobald ein Ziel gesetzt ist
          e.Token = q and "Goto" or "Go+"
          if ziel then e.CueDestination = ziel end
          events = events + 1
          end
        end
        local f = {}
        for _, n in pairs(fehlt) do f[#f + 1] = math.tointeger(n) or n end
        if #f > 0 then raus[#raus + 1] = "Sequence " .. s .. " Cue " .. aufzaehlen(f) end
        if seq.exec then
          local seite, ex = seq.seite, seq.exec
          if not dp.Pages[seite] then Cmd("Store Page " .. seite .. ' "' .. text(song.name) .. '"') end
          if ex == 0 then
            local e, schonDa = platz(seite, q)
            if e then
              Cmd("Assign Sequence " .. s .. " At Page " .. seite .. "." .. e)
              plaetze[seite] = plaetze[seite] or {}
              table.insert(plaetze[seite], e)
            elseif schonDa then
              if not (schonDa >= 291 and schonDa <= 298 or schonDa >= 191 and schonDa <= 198) then blieb[#blieb + 1] = seite .. "." .. schonDa end
            else voll[#voll + 1] = "Page " .. seite .. W(" (kein Platz für ", " (no room for ") .. seq.spur .. ")" end
          else
          local besetzt = false
          for _, x in ipairs(dp.Pages[seite]:Children()) do if x and zahl(x.no) == ex and x.Object and x.Object ~= q then besetzt = true end end
          if besetzt then voll[#voll + 1] = seite .. "." .. ex .. W(" (für ", " (for ") .. seq.spur .. ")" else
            Cmd("Assign Sequence " .. s .. " At Page " .. seite .. "." .. ex)
            plaetze[seite] = plaetze[seite] or {}
            table.insert(plaetze[seite], ex)
          end
          end
        end
      end
      Cmd("Delete " .. tostring(gruppe) .. ".1 /NoConfirmation")
      gruppen[si] = gruppe
    end
    for si, song in ipairs(D.songs) do
      if #song.marker > 0 then
        local spur = markerSpur(gruppen[si])
        for _, m in ipairs(song.marker) do
          local x = spur:Append("Marker")
          x.Name = m[2]
          x.Start = m[1] - versatz[si]
          marker = marker + 1
        end
      end
    end
  end)
  StopProgress(balken)
  CloseUndo(undo)
  local marken = marker .. W(" Marker", marker == 1 and " marker" or " markers")
  local m = ok and (#liste == 0 and (marken .. ". Timecode " .. tcAb .. ".") or cues .. W(" Cues", cues == 1 and " cue" or " cues") .. (events > cues and (W(" für ", " for ") .. events .. W(" Schläge", " hits")) or "") .. " in " .. (#liste == 1 and "Sequence " or #liste .. " Sequences: ") .. aufzaehlen(liste) .. (marker > 0 and (", " .. marken) or "") .. ". Timecode" .. (#D.songs > 1 and W(" ab ", " from ") or " ") .. tcAb .. ".") or (W("Abgebrochen: ", "Aborted: ") .. tostring(fehler) .. W("\nMit Oops lässt sich alles zurücknehmen.", "\nOops takes everything back."))
  if ok and D.nur then
    m = events .. W(" Events", events == 1 and " event" or " events") .. (marker > 0 and (W(" und ", " and ") .. marken) or "") .. ". Timecode" .. (#D.songs > 1 and W(" ab ", " from ") or " ") .. tcAb .. W(". Sequences und Executoren sind unverändert.", ". Sequences and executors are unchanged.")
    for i, z in ipairs(ziele) do if i <= 12 then m = m .. "\n" .. z end end
    if #ziele > 12 then m = m .. W("\nund ", "\nand ") .. (#ziele - 12) .. W(" weitere Spuren", " more tracks") end
    if #ohne > 0 then m = m .. W("\nOhne Sequence, die Spur hat noch kein Ziel: ", "\nNo sequence, the track has no target yet: ") .. table.concat(ohne, ", ") end
    if #raus > 0 then m = m .. W("\nCue fehlt, Event ausgelassen: ", "\nCue missing, event skipped: ") .. table.concat(raus, ", ") end
  end
  local seiten = {}
  for p in pairs(plaetze) do seiten[#seiten + 1] = p end
  table.sort(seiten)
  for i, p in ipairs(seiten) do if ok and i <= 6 then
    local x, r = {}, {}
    for _, e in ipairs(plaetze[p]) do if e >= 291 and e <= 298 then x[#x + 1] = e - 290 elseif e >= 191 and e <= 198 then x[#x + 1] = e - 182 else r[#r + 1] = e end end
    m = m .. "\nPage " .. p .. ": " .. (aufzaehlen(x):gsub("%d+", "X%0")) .. (#x > 0 and #r > 0 and ", " or "") .. (#r > 0 and ("Executor " .. aufzaehlen(r)) or "")
  end end
  if #seiten > 6 then m = m .. W("\nund ", "\nand ") .. (#seiten - 6) .. W(" weitere Pages", " more pages") end
  if ok and #blieb > 0 then m = m .. W("\nLagen schon auf der Page und sind dort geblieben: Executor ", "\nWere already on the page and stayed there: executor ") .. table.concat(blieb, ", ") end
  local da = {}
  if not D.nur then for n, neu in pairs(alt) do da[#da + 1] = n .. (neu > 0 and (" (" .. neu .. (neu == 1 and W(" Cue", " cue") or W(" Cues", " cues")) .. W(" ergänzt)", " added)")) or "") end end
  table.sort(da)
  if ok and #da > 0 then m = m .. W("\nGab es schon, Werte, Namen und Fades sind geblieben: Sequence ", "\nAlready existed, values, names and fades were kept: sequence ") .. table.concat(da, ", ") end
  if #voll > 0 then m = m .. W("\nSchon belegt und nicht angefasst: Executor ", "\nAlready in use and left untouched: executor ") .. table.concat(voll, ", ") end
  if #verrutscht > 0 then m = m .. W("\nDer Song hat eine neue Startzeit. Deine eigenen Spuren musst du selbst verschieben: Timecode ", "\nThe song has a new start time. You have to move your own tracks yourself: timecode ") .. table.concat(verrutscht, ", ") end
  if TCMARKER_TEST then TCMARKER_TEST(m) else MessageBox({ title = "TC Marker", message = m, commands = { { value = 1, name = "OK" } } }) end
end
return main
`;
/* Zeiten im Pult sind die echten Timecode-Zeiten: Start vom Song plus Stelle im Song, über Mitternacht wieder ab 0 */
const im=(s,t)=>(s.versatz+t)%86400,ende=s=>Math.min(86400,s.versatz+s.dauer),uhrzeit=s=>[3600,60,1].map(n=>String(Math.floor(s.versatz/n)%(n===3600?24:60)).padStart(2,'0')).join(':');
const nr=x=>String(+(+x).toFixed(3)),liste=(l,f)=>`<div class="lang">${l.map(f).join('<br>')}</div>`;
/* 1,2,3,5 wird «Cue 1 bis 3, 5» */
const cueText=n=>{const a=[];for(const x of n){const l=a.at(-1);if(l&&x===l[1]+1)l[1]=x;else a.push([x,x])}return'Cue '+a.map(([x,y])=>x===y?nr(x):y===x+1?`${nr(x)}, ${nr(y)}`:`${nr(x)} ${ue('bis','to')} ${nr(y)}`).join(', ')};
/* Welche Sequence mit welchen Cues zu welcher Spur gehört, gezählt wie im Plugin */
function planen(songs,o,fest,mehr){const m=new Map(),zu=new Set([...fest,...songs.flatMap(q=>q.gruppen.map(g=>g.seq).filter(Boolean))]);let ab=o.seq;for(const q of songs)for(const g of q.gruppen){let s=g.seq;if(!s){while(zu.has(ab))ab++;s=ab++}const x=m.get(s)||{s,name:o.art==='song'?q.name:mehr?q.name+' '+g.name:g.name,n:new Set()};g.cues.forEach(c=>x.n.add(c.nr));m.set(s,x)}return[...m.values()].map(x=>({...x,n:[...x.n].sort((a,b)=>a-b)}))}
function ma3({songs,opt:o,fest=[],exFest=[]}){const nur=o.mit===false,n='TCMarker_'+datei(songs.length===1?songs[0].name:ue('Alle_Songs','All_Songs')),mehr=songs.length>1;
  const D=`local D = {\n  en = ${en},\n  seq = ${o.seq}, tc = ${o.tc},\n  fest = { ${fest.join(', ')} }, nur = ${nur}, exfest = { ${exFest.map(e=>`["${e}"] = true`).join(', ')} },\n  songs = {\n`+songs.map(s=>`    { name = ${lua(s.name)}, fps = ${s.fps}, ende = ${z(ende(s))}, marker = {${(s.marker||[]).map(m=>` { ${z(im(s,m[0]))}, ${lua(m[1])} }`).join(',')} }, seqs = {\n`+s.gruppen.map(g=>`      { name = ${lua(o.art==='song'?s.name:mehr?s.name+' '+g.name:g.name)}, spur = ${lua(g.name)},${g.seq?` nr = ${g.seq},`:''}${g.exec&&!nur?` seite = ${g.seite}, exec = ${g.exec==='x'?0:g.exec},`:''} cues = {\n`+g.cues.map(c=>`        { ${z(c.nr)}, ${lua(c.name)}, ${z(im(s,c.t))}, ${z(c.f)}${c.fo==null?'':', '+z(c.fo)} },\n`).join('')+'      } },\n').join('')+'    } },\n').join('')+'  },\n}\n';
  return{dateien:[{name:n+'.xml',text:`<?xml version="1.0" encoding="UTF-8"?>\n<GMA3 DataVersion="2.5.1.0">\n    <UserPlugin Name="${xml(n.replace(/_/g,' '))}" Author="TC Marker" Version="1.0.0.0">\n        <ComponentLua Name="TCMarker" FileName="${n}.lua" Installed="Yes"/>\n    </UserPlugin>\n</GMA3>\n`},{name:n+'.lua',text:ue('-- Von TC Marker erzeugt\n','-- Created by TC Marker\n')+D+MA3_LUA}],
    usb:'grandMA3/gma3_library/datapools/plugins',wohin:ue('USB-Stick wählen, dann landet es im richtigen Ordner. Oder einen beliebigen Ordner.','Pick a USB stick and it lands in the right folder. Or pick any folder.'),
    schritte:[ue('In der MA3 ein leeres Feld im Plugin-Pool bearbeiten und <b>Import</b> wählen.','On the MA3, edit an empty field in the plugin pool and choose <b>Import</b>.'),ue(`<code>${xml(n)}</code> laden. Liegt es von früher schon im Pool, neu importieren.`,`Load <code>${xml(n)}</code>. If it is already in the pool from before, import it again.`),...(!songs.some(s=>s.gruppen.length)?[ue('Plugin antippen. Es legt eine Timecode-Show mit den Markern an.','Tap the plugin. It creates a timecode show with the markers.')]:nur?[ue('Diese Sequences müssen im Pult schon da sein:','These sequences must already exist on the console:')+liste(planen(songs,o,fest,mehr),p=>`Sequence ${p.s} «${xml(p.name)}», ${cueText(p.n)}`),ue('Plugin antippen. Es legt nur die Timecode-Show an, Sequences und Executoren bleiben unverändert.','Tap the plugin. It only creates the timecode show, sequences and executors stay unchanged.')]:[ue('Plugin antippen. Es legt Sequences und Timecode an und fragt nach, wenn Nummern belegt sind.','Tap the plugin. It creates sequences and timecode and asks if numbers are already in use.'),(mehr?ue(`Jeder Song bekommt seine Page, ab Page ${o.seite||1}.`,`Each song gets its own page, from page ${o.seite||1}.`):ue(`Der Song kommt auf Page ${o.seite||1}.`,`The song goes on page ${o.seite||1}.`))+' '+(o.art==='song'?ue('Dort liegt die Sequence auf Fader 6 (206).','There the sequence is on fader 6 (206).'):ue('Dort liegt die Song-Sequence auf Fader 6 (206), die anderen zuerst auf X1 bis X8 (291 bis 298), dann auf X9 bis X16 (191 bis 198).','There the song sequence is on fader 6 (206), the others first on X1 to X8 (291 to 298), then on X9 to X16 (191 to 198).'))+' '+ue('Belegte Plätze und feste Executoren bleiben.','Occupied places and fixed executors stay.')]),ue('Die Show hört auf den gewählten Timecode-Slot (Selected) und startet von selbst.','The show listens to the selected timecode slot and starts by itself.')+' '+(songs.length===1?ue(`Der Song beginnt bei ${uhrzeit(songs[0])}.`,`The song starts at ${uhrzeit(songs[0])}.`):ue('Jeder Song liegt auf seiner eigenen Startzeit.','Each song has its own start time.'))]}}

/* grandMA2: nur die Timecode-Show als XML, eine Datei je Song. Ziel einer Spur ist dort immer ein Executor, die Sequences legt man am Pult selbst an. */
function ma2({songs:alleSongs,opt:o,fest:alle=[],seqNr={}}){const songs=alleSongs.filter(q=>q.gruppen.length),mehr=songs.length>1,dateien=[],plan=[],fest=new Set([...alle,...songs.flatMap(q=>q.gruppen.map(g=>g.seq).filter(Boolean))]),t2=x=>String(x??'').replace(/["\r\n]+/g,"'").replace(/[^\x20-\x7e]/g,c=>({ä:'ae',ö:'oe',ü:'ue',Ä:'Ae',Ö:'Oe',Ü:'Ue',ß:'ss'}[c]||'_'));let sAb=o.seq,s;
  const kopf='<?xml version="1.0" encoding="utf-8"?>\n<MA xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns="http://schemas.malighting.de/grandma2/xml/MA" xsi:schemaLocation="http://schemas.malighting.de/grandma2/xml/MA http://schemas.malighting.de/grandma2/xml/3.9.60/MA.xsd" major_vers="3" minor_vers="9" stream_vers="60">\n\t<Info datetime="2026-01-01T00:00:00" showfile="TC Marker" />\n';
  /* Teilen sich Songs eine feste Sequence, zählt die Position über alle Songs */
  const alleNr=new Map();songs.forEach(q=>q.gruppen.forEach(g=>{if(g.seq)alleNr.set(g.seq,[...(alleNr.get(g.seq)||seqNr[g.seq]||[]),...g.cues.map(c=>c.nr)])}));
  songs.forEach((q,si)=>{let tr='';q.gruppen.forEach((g,gi)=>{if(g.seq)s=g.seq;else{while(fest.has(sAb))sAb++;s=sAb++}const name=t2(o.art==='song'?q.name:mehr?q.name+' '+g.name:g.name),stelle=new Map([...new Set(g.seq?alleNr.get(g.seq):g.cues.map(c=>c.nr))].sort((a,b)=>a-b).map((n,i)=>[n,i+1]));
      plan.push({ex:`${g.seite}.${g.exec}`,s,name,n:[...stelle.keys()]});
      tr+=`\t\t<Track index="${gi}" active="true" expanded="true">\n\t\t\t<Object name="${xml(name)}">\n\t\t\t\t<No>30</No>\n\t\t\t\t<No>1</No>\n\t\t\t\t<No>${g.seite}</No>\n\t\t\t\t<No>${g.exec}</No>\n\t\t\t</Object>\n\t\t\t<SubTrack index="0">\n`+g.cues.map(c=>[Math.round(im(q,c.t)*q.fps),c]).sort((a,b)=>a[0]-b[0]).map(([t,c],i)=>`\t\t\t\t<Event index="${i}" time="${t}" command="Goto" pressed="true" step="${stelle.get(c.nr)}">\n\t\t\t\t\t<Cue name="${xml(t2(c.name)||'Cue '+nr(c.nr))}">\n\t\t\t\t\t\t<No>1</No>\n\t\t\t\t\t\t<No>${s}</No>\n\t\t\t\t\t\t<No>${stelle.get(c.nr)}</No>\n\t\t\t\t\t</Cue>\n\t\t\t\t</Event>\n`).join('')+'\t\t\t</SubTrack>\n\t\t</Track>\n'});
    dateien.push({name:`TCMarker_${o.tc+si}_${datei(q.name)}.xml`,text:kopf+`\t<Timecode index="${o.tc+si-1}" name="${xml(t2(q.name))}" lenght="${Math.round(ende(q)*q.fps)}" offset="0" slot="Link Selected" frame_format="${q.fps} FPS">\n${tr}\t</Timecode>\n</MA>\n`})});
  const eins=[...new Map(plan.map(p=>[p.ex+'|'+p.s,p])).values()];
  return{dateien,usb:'gma2/importexport',wohin:ue('USB-Stick wählen, dann landet es in gma2/importexport. Oder einen beliebigen Ordner.','Pick a USB stick and it lands in gma2/importexport. Or pick any folder.'),
    schritte:[ue('<b>Noch nicht am Pult getestet.</b> Erst in einer leeren Testshow ausprobieren.','<b>Not tested on a console yet.</b> Try it in an empty test show first.'),ue('Diese Sequences am Pult anlegen und auf die Executoren legen:','Create these sequences on the console and assign them to the executors:')+liste(eins,p=>`Executor ${p.ex}: Sequence ${p.s} «${xml(p.name)}», ${cueText(p.n)}`),ue('Mit SelectDrive den Stick wählen, dann:','Select the stick with SelectDrive, then:')+liste(dateien,(d,i)=>`<code>Import "${xml(d.name.slice(0,-4))}" At Timecode ${o.tc+i}</code>`),ue('Die Show hört auf den gewählten Timecode-Slot (Link Selected).','The show listens to the selected timecode slot (Link Selected).')]}}

/* Zeitangaben aus MA3: 75.5 · 1:15.5 · 1m15.5 · 1h00m15.5, mit :ff am Ende als Frames */
function zeit(x,fps=30){x=String(x??'').trim();if(!x)return 0;let m;if(/^-?[\d.]+$/.test(x))return+x;if((m=x.match(/^(?:(\d+)d)?(?:(\d+)h)?(?:(\d+)m)?(?:([\d.]+))?(?:[:](\d+))?s?$/)))return(+m[1]||0)*86400+(+m[2]||0)*3600+(+m[3]||0)*60+(+m[4]||0)+(+m[5]||0)/fps;const t=x.split(':').map(Number);return t.some(isNaN)?NaN:t.reduce((a,b)=>a*60+b,0)}
function lies(text){const d=new DOMParser().parseFromString(text.replace(/^\uFEFF/,''),'application/xml');if(d.querySelector('parsererror'))throw Error(ue('Die Datei ist kein lesbares XML','The file is not readable XML'));const alle=(e,n)=>[...e.getElementsByTagName(n)],w=d.documentElement.tagName;
  if(w==='GMA3'){const t=alle(d,'Timecode')[0];if(!t)throw Error(ue('Darin steckt keine Timecode-Show. In der MA3: Export Timecode 1','There is no timecode show in there. On the MA3: Export Timecode 1'));const fps=parseInt(t.getAttribute('FrameReadout'))||30,spuren=new Map();let weg=alle(t,'FaderEvent').length;
    for(const tr of alle(t,'Track')){const ziel=(tr.getAttribute('Target')||'').match(/Sequences\.(.+)$/)?.[1]?.replace(/^"|"$/g,''),name=tr.getAttribute('Name')||(ziel?/^\d+$/.test(ziel)?'Sequence '+ziel:ziel:'Import'),cues=spuren.get(name)||[];
      for(const r of alle(tr,'TimeRange')){const s0=zeit(r.getAttribute('Start'),fps);for(const e of alle(r,'CmdEvent')){const k=alle(e,'RealtimeCmd')[0],tok=k?.getAttribute('ExecToken')||e.getAttribute('Token')||e.getAttribute('Name')||'';if(k?.getAttribute('Status')==='Off'||/^off$/i.test(tok)){weg++;continue}const v=(k?.getAttribute('ValCueDestination')||'').split('.').pop(),nr=/^\d+$/.test(v)&&+v>0?+v/1000:null,x=zeit(e.getAttribute('Time'),fps)+s0,nm=e.getAttribute('CueDestination')||'';if(!isNaN(x))cues.push({t:x,name:/^Cue [\d.]+$/.test(nm)?'':nm,nr})}}if(cues.length)spuren.set(name,cues)}
    const marker=alle(t,'Marker').map(e=>[zeit(e.getAttribute('Start'),fps),e.getAttribute('Name')||'']).filter(m=>!isNaN(m[0]));return{name:t.getAttribute('Name')||'',fps,weg,spuren:fertig(spuren),marker,versatz:zeit(t.getAttribute('OffsetTCSlot'),fps)||0}}
  if(w==='MA'){const t=alle(d,'Timecode')[0];if(!t)throw Error(ue('Darin steckt keine Timecode-Show. In der MA2: Export Timecode 1 "Name"','There is no timecode show in there. On the MA2: Export Timecode 1 "Name"'));const fps=parseInt(t.getAttribute('frame_format'))||30,spuren=new Map();for(const tr of alle(t,'Track')){const name=alle(tr,'Object')[0]?.getAttribute('name')||'Import',cues=spuren.get(name)||[];for(const e of alle(tr,'Event')){if(e.getAttribute('pressed')==='false'||/off/i.test(e.getAttribute('command')||''))continue;cues.push({t:(+e.getAttribute('time')||0)/fps,name:alle(e,'Cue')[0]?.getAttribute('name')||'',nr:+alle(alle(e,'Cue')[0]||e,'No').at(-1)?.textContent||null})}if(cues.length)spuren.set(name,cues)}return{name:t.getAttribute('name')||'',fps,versatz:(+t.getAttribute('offset')||0)/fps,spuren:fertig(spuren).map(z=>({...z,frei:false,nrWeg:false,cues:z.cues.map(c=>({...c,nr:null}))}))}}
  throw Error(ue('Das ist kein Export aus grandMA3 oder grandMA2','This is not an export from grandMA3 or grandMA2'))}
/* Nummern übernehmen, wenn jeder Cue eine hat. frei: Sie steigen nicht an, weil Cues mehrfach vorkommen oder springen. */
function zyklus(l){const h=Math.max(...l),z=h&&l.length>h&&l.every((x,i)=>x===i%h+1)?h:0,h2=(h+1)/2;return z||(h>1&&h%2===1&&l.length>h2&&l.every((x,i)=>x===(i%h2)*2+1)?100+h2:0)}
function fertig(m){return[...m].map(([name,c])=>{c.sort((a,b)=>a.t-b.t);let v=0;const ok=c.every(x=>{const r=x.nr>v;v=x.nr;return r}),alle=c.every(x=>x.nr>0);return{name,frei:!ok&&alle,nrWeg:!ok&&!alle&&c.some(x=>x.nr>0),zyklus:zyklus(c.map(x=>x.nr||0)),roh:c.map(x=>x.nr),cues:ok||alle?c:c.map(x=>({...x,nr:null}))}})}
return{ma3,ma2,lies,zeit,zyklus}})();
if(typeof module!=='undefined')module.exports=Pult;

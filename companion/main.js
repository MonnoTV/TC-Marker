import dgram from 'node:dgram'
import { InstanceBase, InstanceStatus, combineRgb } from '@companion-module/base'

/* TC Marker spricht OSC: Befehle an /tcmarker/…, nach /tcmarker/subscribe kommt der Stand zurück. */

export const UpgradeScripts = []

const WEISS = combineRgb(255, 255, 255), SCHWARZ = combineRgb(0, 0, 0), GRAU = combineRgb(30, 34, 40)
const GRUEN = combineRgb(0, 130, 65), GELB = combineRgb(242, 184, 75), ROT = combineRgb(170, 40, 40), BLAU = combineRgb(40, 90, 160)
const ANZ = { marker: 32, lane: 16, song: 24, stem: 16 }
/* Ändern sich laufend und brauchen keine neue Prüfung der Farben */
const LAUFEND = new Set(['tc', 'tc_h', 'tc_m', 'tc_s', 'tc_f', 'elapsed', 'remaining', 'beat', 'bar', 'countdown', 'countbars', 'livecount'])

function textOsc(t) {
	const n = Buffer.byteLength(t) + 1
	const b = Buffer.alloc(Math.ceil(n / 4) * 4)
	b.write(t)
	return b
}
export function packe(adresse, args = []) {
	let art = ','
	const daten = []
	for (const a of args) {
		if (typeof a === 'string') {
			art += 's'
			daten.push(textOsc(a))
		} else {
			const b = Buffer.alloc(4)
			if (Number.isInteger(a)) {
				art += 'i'
				b.writeInt32BE(a)
			} else {
				art += 'f'
				b.writeFloatBE(a)
			}
			daten.push(b)
		}
	}
	return Buffer.concat([textOsc(adresse), textOsc(art), ...daten])
}
export function entpacke(b) {
	let i = 0
	const text = () => {
		const e = b.indexOf(0, i)
		if (e < 0) return null
		const t = b.toString('utf8', i, e)
		i = (e + 4) & ~3
		return t
	}
	const adresse = text(), art = text()
	if (adresse === null || !art?.startsWith(',')) return null
	const werte = []
	for (const c of art.slice(1)) {
		if (c === 's') werte.push(text() ?? '')
		else if ((c === 'i' || c === 'f') && i + 4 <= b.length) {
			werte.push(c === 'i' ? b.readInt32BE(i) : Math.round(b.readFloatBE(i) * 100) / 100)
			i += 4
		} else break
	}
	return { adresse, werte }
}

export default class TCMarker extends InstanceBase {
	async init(config) {
		this.stand = {}
		this.werte = {}
		await this.configUpdated(config)
	}
	async destroy() {
		this.beende()
	}
	beende() {
		clearInterval(this.puls)
		clearTimeout(this.sammeln)
		this.sammeln = null
		if (this.socket) {
			try {
				this.socket.send(packe('/tcmarker/unsubscribe'), this.port, this.host, () => this.schliesse())
			} catch {
				this.schliesse()
			}
		}
	}
	schliesse() {
		try {
			this.socket?.close()
		} catch {
			/* schon zu */
		}
		this.socket = null
	}

	getConfigFields() {
		return [
			{ type: 'textinput', id: 'host', label: 'IP / Host (TC Marker)', width: 8, default: '127.0.0.1' },
			{ type: 'number', id: 'port', label: 'Port (UDP)', width: 4, default: 9010, min: 1024, max: 65535 },
			{ type: 'dropdown', id: 'sprache', label: 'Sprache / Language', width: 6, default: 'de', choices: [{ id: 'de', label: 'Deutsch' }, { id: 'en', label: 'English' }] },
		]
	}

	async configUpdated(config) {
		clearInterval(this.puls)
		this.schliesse()
		this.config = config
		this.host = String(config.host || '127.0.0.1').trim()
		this.port = Number(config.port) || 9010
		this.stand = {}
		this.werte = {}
		this.zuletzt = 0
		this.ok = false
		this.definiere()
		this.zeigeAlles()
		this.verbinde()
	}

	verbinde() {
		this.updateStatus(InstanceStatus.Connecting)
		const s = dgram.createSocket('udp4')
		this.socket = s
		s.on('message', (b) => this.empfange(b))
		s.on('error', (e) => this.fehler(e.message))
		const melde = () => {
			s.send(packe('/tcmarker/subscribe'), this.port, this.host, (e) => {
				if (e) this.fehler(e.message)
			})
			if (Date.now() - this.zuletzt > 6000) this.verloren()
		}
		s.bind(0, () => {
			if (this.socket !== s) return
			this.zuletzt = Date.now()
			melde()
			this.puls = setInterval(melde, 2000)
		})
	}
	fehler(text) {
		this.ok = false
		this.updateStatus(InstanceStatus.ConnectionFailure, text)
	}
	verloren() {
		this.fehler(this.t('TC Marker antwortet nicht. Ist die Fernsteuerung an?', 'TC Marker does not answer. Is remote control on?'))
		if (Object.keys(this.stand).length) {
			this.stand = {}
			this.zeigeAlles()
			this.checkAllFeedbacks()
		}
	}

	t(de, en) {
		return this.config?.sprache === 'en' ? en : de
	}

	empfange(b) {
		const m = entpacke(b)
		if (!m?.adresse.startsWith('/tcmarker/')) return
		if (!this.ok) {
			this.ok = true
			this.updateStatus(InstanceStatus.Ok)
		}
		this.zuletzt = Date.now()
		const k = m.adresse.slice(10)
		const liste = /names$|^lanes$|^lanecolors$|^stems$|^mutes$|^solos$/.test(k)
		const w = liste ? m.werte : m.werte[0]
		if (JSON.stringify(this.stand[k]) === JSON.stringify(w)) return
		this.stand[k] = w
		if (!LAUFEND.has(k)) this.neuPruefen = true
		if (!this.sammeln)
			this.sammeln = setTimeout(() => {
				this.sammeln = null
				this.zeigeAlles()
				if (this.neuPruefen) this.checkAllFeedbacks()
				this.neuPruefen = false
			}, 40)
	}

	zeigeAlles() {
		const s = this.stand, v = {}
		v.tc = s.tc ?? '--:--:--:--'
		;[v.tc_h, v.tc_m, v.tc_s, v.tc_f] = v.tc.split(':')
		v.tc_hms = `${v.tc_h}:${v.tc_m}:${v.tc_s}`
		for (const k of ['song', 'marker', 'nextmarker', 'nextcue', 'countdown', 'elapsed', 'remaining', 'mode', 'livenext', 'livekind', 'livecount']) v[k] = s[k] ?? ''
		v.jumpmode = { takt: this.t('Takt', 'Bar'), marker: 'Marker', sofort: this.t('Sofort', 'Now') }[s.jumpmode] ?? ''
		for (const k of ['songnr', 'songs', 'markernr', 'markers', 'countbars', 'bpm', 'bar', 'beat', 'fps', 'volume', 'playing', 'loop', 'ltc', 'mtc', 'ndi', 'snap', 'looping', 'pending', 'nextcuelane', 'live', 'livesignal', 'livesound']) v[k] = s[k] ?? 0
		const listen = { marker: s.markernames, lane: s.lanes, song: s.songnames, stem: s.stems }
		for (const [art, n] of Object.entries(ANZ)) for (let i = 0; i < n; i++) v[`${art}_${i + 1}`] = listen[art]?.[i] ?? ''
		const neu = {}
		for (const [k, w] of Object.entries(v)) if (this.werte[k] !== w) neu[k] = this.werte[k] = w
		if (Object.keys(neu).length) this.setVariableValues(neu)
	}

	befehl(name, ...args) {
		this.socket?.send(packe('/tcmarker/' + name, args), this.port, this.host)
	}

	definiere() {
		const t = (de, en) => this.t(de, en)

		/* ---------- Variablen ---------- */
		const namen = {
			tc: 'Timecode', tc_hms: t('Timecode ohne Frames', 'Timecode without frames'), tc_h: t('Timecode Stunden', 'Timecode hours'), tc_m: t('Timecode Minuten', 'Timecode minutes'), tc_s: t('Timecode Sekunden', 'Timecode seconds'), tc_f: 'Timecode Frames', song: t('Song', 'Song'), songnr: t('Song-Nummer', 'Song number'), songs: t('Anzahl Songs', 'Number of songs'),
			elapsed: t('Gelaufen', 'Elapsed'), remaining: t('Restzeit', 'Remaining'), bpm: 'BPM', bar: t('Takt', 'Bar'), beat: 'Beat', fps: 'Framerate',
			marker: t('Aktueller Marker', 'Current marker'), markernr: t('Marker-Nummer', 'Marker number'), markers: t('Anzahl Marker', 'Number of markers'),
			nextmarker: t('Nächster Marker', 'Next marker'), countdown: t('Zeit bis zum nächsten Marker', 'Time to next marker'), countbars: t('Takte bis zum nächsten Marker', 'Bars to next marker'),
			nextcue: t('Nächster Cue', 'Next cue'), nextcuelane: t('Spur vom nächsten Cue', 'Lane of next cue'),
			playing: 'Play', loop: 'Loop', looping: t('Loop auf Marker', 'Looping marker'), pending: t('Wartender Sprung', 'Pending jump'),
			ltc: 'LTC', mtc: 'MTC', ndi: 'NDI', snap: 'Beat-Snap', mode: t('Modus', 'Mode'), jumpmode: t('Sprungart', 'Jump mode'), volume: t('Lautstärke %', 'Volume %'),
			live: 'Live', livesignal: t('Live: Eingang (0 nichts, 1 steht, 2 läuft)', 'Live: input (0 none, 1 stopped, 2 running)'), livesound: t('Live: Ton an', 'Live: sound on'),
			livenext: t('Live: was als Nächstes kommt', 'Live: what comes next'), livekind: t('Live: Spur oder Marker davon', 'Live: its lane or marker'), livecount: t('Live: Countdown dazu', 'Live: its countdown'),
		}
		const vars = {}
		for (const [k, name] of Object.entries(namen)) vars[k] = { name }
		const gruppe = { marker: 'Marker', lane: t('Spur', 'Lane'), song: 'Song', stem: 'Stem' }
		for (const [art, n] of Object.entries(ANZ)) for (let i = 1; i <= n; i++) vars[`${art}_${i}`] = { name: `${gruppe[art]} ${i} ${t('Name', 'name')}` }
		this.setVariableDefinitions(vars)

		/* ---------- Aktionen ---------- */
		const schaltung = { type: 'dropdown', id: 'w', label: t('Was', 'What'), default: 'toggle', choices: [{ id: 'toggle', label: t('Umschalten', 'Toggle') }, { id: 'on', label: t('An', 'On') }, { id: 'off', label: t('Aus', 'Off') }] }
		const nummer = (label, max) => ({ type: 'number', id: 'n', label, default: 1, min: 1, max })
		const actions = {}
		const einfach = (id, name, osc = id) => (actions[id] = { name, options: [], callback: () => this.befehl(osc) })
		const schalter = (id, name, osc = id) => (actions[id] = { name, options: [schaltung], callback: (a) => (a.options.w === 'toggle' ? this.befehl(osc) : this.befehl(osc, a.options.w)) })
		const mitNummer = (id, name, label, max, osc = id) => (actions[id] = { name, options: [nummer(label, max)], callback: (a) => this.befehl(osc, Number(a.options.n)) })

		einfach('playpause', 'Play / Pause')
		einfach('play', 'Play')
		einfach('pause', 'Pause')
		einfach('stop', t('Stopp (Pause und zum Anfang)', 'Stop (pause and go to start)'))
		einfach('start', t('Zum Anfang', 'Go to start'))
		actions.goto = { name: t('Zu Timecode springen', 'Go to timecode'), options: [{ type: 'textinput', id: 'tc', label: 'Timecode', default: '01:00:00:00' }], callback: (a) => this.befehl('goto', String(a.options.tc)) }
		for (const [id, name] of [['beat', t('Beats vor oder zurück', 'Skip beats')], ['bar', t('Takte vor oder zurück', 'Skip bars')]])
			actions[id] = { name, options: [{ type: 'number', id: 'n', label: t('Anzahl (minus = zurück)', 'Amount (negative = back)'), default: 1, min: -64, max: 64 }], callback: (a) => this.befehl(id, Number(a.options.n)) }
		schalter('loop', 'Loop')
		schalter('loop_marker', t('Loop auf aktuellen Marker-Abschnitt', 'Loop current marker section'), 'loop/marker')
		einfach('loop_clear', t('Loop und Auswahl löschen', 'Clear loop and selection'), 'loop/clear')
		schalter('ltc', t('LTC raus', 'LTC out'))
		schalter('mtc', t('MTC raus', 'MTC out'))
		schalter('ltc_link', 'LTC Link', 'ltc/link')
		schalter('live', t('Live (dem Eingang folgen)', 'Live (follow the input)'))
		schalter('live_sound', t('Live: Ton mitspielen', 'Live: play sound'), 'live/sound')
		einfach('marker_set', t('Marker setzen', 'Set marker'), 'marker/set')
		for (const [id, osc, name] of [['marker_prev', 'marker/prev', t('Zum letzten Marker', 'Previous marker')], ['marker_next', 'marker/next', t('Zum nächsten Marker', 'Next marker')]])
			actions[id] = {
				name,
				options: [{ type: 'dropdown', id: 'art', label: t('Sprung', 'Jump'), default: 'sofort', choices: [{ id: 'sofort', label: t('Sofort', 'Immediately') }, { id: 'app', label: t('Wie in der App eingestellt', 'As set in the app') }] }],
				callback: (a) => (a.options.art === 'app' ? this.befehl(osc, 'app') : this.befehl(osc)),
			}
		mitNummer('marker_jump', t('Zu Marker Nummer … (Sprungart der App)', 'Jump to marker number … (app jump mode)'), 'Marker', 999, 'marker/jump')
		einfach('marker_cancel', t('Wartenden Sprung abbrechen', 'Cancel pending jump'), 'marker/cancel')
		mitNummer('cue', t('Cue setzen in Spur …', 'Set cue in lane …'), t('Spur', 'Lane'), 16)
		einfach('cue_prev', t('Zum letzten Cue', 'Previous cue'), 'cue/prev')
		einfach('cue_next', t('Zum nächsten Cue', 'Next cue'), 'cue/next')
		einfach('undo', t('Widerrufen', 'Undo'))
		einfach('redo', t('Wiederholen', 'Redo'))
		mitNummer('song', t('Song wählen', 'Select song'), 'Song', 99)
		einfach('song_prev', t('Voriger Song', 'Previous song'), 'song/prev')
		einfach('song_next', t('Nächster Song', 'Next song'), 'song/next')
		schalter('snap', 'Beat-Snap')
		einfach('mode', t('Marker Mode / Cue Mode wechseln', 'Toggle Marker Mode / Cue Mode'))
		actions.jumpmode = {
			name: t('Sprungart im Marker Mode', 'Jump mode'),
			options: [{ type: 'dropdown', id: 'w', label: t('Sprungart', 'Jump mode'), default: 'next', choices: [{ id: 'next', label: t('Nächste Art', 'Cycle') }, { id: 'takt', label: t('Am Taktende', 'At end of bar') }, { id: 'marker', label: t('Am nächsten Marker', 'At next marker') }, { id: 'sofort', label: t('Sofort', 'Immediately') }] }],
			callback: (a) => this.befehl('jumpmode', String(a.options.w)),
		}
		schalter('ndi', t('NDI an / aus', 'NDI on / off'))
		einfach('videowindow', t('Videofenster auf / zu', 'Open / close video window'))
		for (const [id, osc, name] of [['stem_mute', 'stem/mute', t('Stem stumm', 'Mute stem')], ['stem_solo', 'stem/solo', 'Stem Solo']])
			actions[id] = { name, options: [nummer('Stem', 48), schaltung], callback: (a) => this.befehl(osc, Number(a.options.n), ...(a.options.w === 'toggle' ? [] : [a.options.w])) }
		actions.volume = { name: t('Lautstärke Musik setzen (%)', 'Set music volume (%)'), options: [{ type: 'number', id: 'n', label: '%', default: 80, min: 0, max: 100 }], callback: (a) => this.befehl('volume', Number(a.options.n) / 100) }
		actions.volume_step = { name: t('Lautstärke Musik lauter oder leiser (%)', 'Change music volume (%)'), options: [{ type: 'number', id: 'n', label: '%', default: 5, min: -100, max: 100 }], callback: (a) => this.befehl('volume/step', Number(a.options.n) / 100) }
		this.setActionDefinitions(actions)

		/* ---------- Feedbacks ---------- */
		const feedbacks = {}
		const an = (id, name, pruefe, bgcolor, color = WEISS, options = []) => (feedbacks[id] = { type: 'boolean', name, options, defaultStyle: { bgcolor, color }, callback: (f) => !!pruefe(f.options) })
		an('playing', 'Play', () => this.stand.playing, GRUEN)
		an('loop', 'Loop', () => this.stand.loop, BLAU)
		an('ltc', t('LTC an', 'LTC on'), () => this.stand.ltc, GRUEN)
		an('ltc_link', t('LTC Link an', 'LTC link on'), () => this.stand.ltclink, BLAU)
		an('mtc', t('MTC an', 'MTC on'), () => this.stand.mtc, GRUEN)
		an('live', t('Live an', 'Live on'), () => this.stand.live, ROT)
		an('live_waiting', t('Live an, aber es läuft kein Timecode', 'Live on, but no timecode running'), () => this.stand.live && this.stand.livesignal < 2, GELB, SCHWARZ)
		an('live_sound', t('Live: Ton an', 'Live: sound on'), () => this.stand.livesound, BLAU)
		an('live_soon', t('Live: Nächstes kommt gleich', 'Live: next one is close'), (o) => this.stand.live && this.stand.livesignal === 2 && this.stand.livesec > 0 && this.stand.livesec <= Number(o.n), ROT, WEISS, [{ ...nummer(t('Sekunden vorher', 'Seconds before'), 60), default: 5 }])
		an('ndi', t('NDI an', 'NDI on'), () => this.stand.ndi, GRUEN)
		an('snap', t('Beat-Snap an', 'Beat snap on'), () => this.stand.snap, BLAU)
		an('cue_mode', 'Cue Mode', () => this.stand.mode === 'cue', BLAU)
		const n = (label, max) => [nummer(label, max)]
		an('marker_current', t('Marker ist der aktuelle', 'Marker is current'), (o) => this.stand.markernr === Number(o.n), GRUEN, WEISS, n('Marker', 999))
		an('marker_pending', t('Sprung zum Marker wartet', 'Jump to marker pending'), (o) => this.stand.pending === Number(o.n), GELB, SCHWARZ, n('Marker', 999))
		an('pending', t('Irgendein Sprung wartet', 'Any jump pending'), () => this.stand.pending > 0, GELB, SCHWARZ)
		an('looping', t('Loop liegt auf einem Marker-Abschnitt', 'A marker section is looping'), () => this.stand.looping > 0, BLAU)
		an('song_current', t('Song ist gewählt', 'Song is selected'), (o) => this.stand.songnr === Number(o.n), GRUEN, WEISS, n('Song', 99))
		an('stem_muted', t('Stem ist stumm', 'Stem is muted'), (o) => this.stand.mutes?.[o.n - 1], ROT, WEISS, n('Stem', 48))
		an('stem_solo', t('Stem ist auf Solo', 'Stem is soloed'), (o) => this.stand.solos?.[o.n - 1], GELB, SCHWARZ, n('Stem', 48))
		this.setFeedbackDefinitions(feedbacks)

		/* ---------- Fertige Tasten ---------- */
		const presets = {}, abschnitte = []
		const v = (name) => `$(${this.label}:${name})`
		const taste = (id, name, text, aktion, { optionen = {}, fb = [], size = '14', bgcolor = GRAU, drehen } = {}) => {
			const step = { down: aktion ? [{ actionId: aktion, options: optionen }] : [], up: [] }
			if (drehen) Object.assign(step, drehen)
			presets[id] = { type: 'simple', name, style: { text, size, color: WEISS, bgcolor, show_topbar: false }, steps: [step], feedbacks: fb, ...(drehen ? { options: { rotaryActions: true } } : {}) }
			return id
		}
		const f = (feedbackId, bgcolor, options = {}, color = WEISS) => ({ feedbackId, options, style: { bgcolor, color } })
		const abschnitt = (id, name, ids) => abschnitte.push({ id, name, definitions: ids })
		const reihe = (anzahl, mache) => Array.from({ length: anzahl }, (_, i) => mache(i + 1))
		const um = { w: 'toggle' }

		abschnitt('anzeige', t('Anzeigen', 'Displays'), [
			taste('tc', t('Timecode (Drücken: Play/Pause)', 'Timecode (press: play/pause)'), `${v('tc_hms')}\\n${v('tc_f')}`, 'playpause', { size: '14', bgcolor: SCHWARZ, fb: [f('playing', GRUEN)] }),
			// Groß über vier Tasten nebeneinander
			...[['tc_h', 'STD', 'HRS'], ['tc_m', 'MIN', 'MIN'], ['tc_s', 'SEK', 'SEC'], ['tc_f', 'FR', 'FR']].map(([k, de, en], i) =>
				taste(`gross_${k}`, t(`Timecode groß, Teil ${i + 1} von 4`, `Big timecode, part ${i + 1} of 4`), `${v(k)}\\n${t(de, en)}`, 'playpause', { size: '30', bgcolor: SCHWARZ, fb: [f('playing', GRUEN)] })),
			taste('songzeit', t('Song und Restzeit', 'Song and time left'), `${v('song')}\\n-${v('remaining')}`, null, { bgcolor: SCHWARZ }),
			taste('takt', t('BPM, Takt und Beat', 'BPM, bar and beat'), `${v('bpm')} BPM\\n${v('bar')}.${v('beat')}`, null, { bgcolor: SCHWARZ }),
			taste('naechster', t('Nächster Marker mit Countdown', 'Next marker with countdown'), `${v('nextmarker')}\\n${v('countdown')}`, null, { bgcolor: SCHWARZ }),
			taste('cuevor', t('Nächster Cue', 'Next cue'), `Cue\\n${v('nextcue')}`, null, { bgcolor: SCHWARZ }),
		])
		abschnitt('transport', 'Transport', [
			taste('playpause', 'Play / Pause', 'PLAY\\nPAUSE', 'playpause', { fb: [f('playing', GRUEN)], size: '18' }),
			taste('stop', t('Stopp', 'Stop'), 'STOP', 'stop', { size: '18' }),
			taste('start', t('Zum Anfang', 'Go to start'), t('ZUM\\nANFANG', 'TO\\nSTART'), 'start'),
			taste('bar_zurueck', t('Takt zurück', 'Bar back'), t('TAKT\\n«', 'BAR\\n«'), 'bar', { optionen: { n: -1 } }),
			taste('bar_vor', t('Takt vor', 'Bar forward'), t('TAKT\\n»', 'BAR\\n»'), 'bar', { optionen: { n: 1 } }),
			taste('loop', 'Loop', 'LOOP', 'loop', { optionen: um, fb: [f('loop', BLAU)], size: '18' }),
			taste('loop_marker', t('Loop auf Marker-Abschnitt', 'Loop marker section'), 'LOOP\\nMARKER', 'loop_marker', { optionen: um, fb: [f('looping', BLAU)] }),
			taste('loop_clear', t('Loop löschen', 'Clear loop'), t('LOOP\\nWEG', 'LOOP\\nCLEAR'), 'loop_clear'),
			taste('drehrad', t('Drehrad: Takte, Drücken Play/Pause', 'Dial: bars, press play/pause'), `${v('tc_hms')}\\n${v('tc_f')}`, 'playpause', {
				bgcolor: SCHWARZ, fb: [f('playing', GRUEN)],
				drehen: { rotate_left: [{ actionId: 'bar', options: { n: -1 } }], rotate_right: [{ actionId: 'bar', options: { n: 1 } }] },
			}),
		])
		abschnitt('timecode', 'Timecode', [
			taste('ltc', 'LTC', 'LTC', 'ltc', { optionen: um, fb: [f('ltc', GRUEN)], size: '24' }),
			taste('mtc', 'MTC', 'MTC', 'mtc', { optionen: um, fb: [f('mtc', GRUEN)], size: '24' }),
			taste('ltc_link', 'LTC Link', 'LTC\\nLINK', 'ltc_link', { optionen: um, fb: [f('ltc_link', BLAU)] }),
		])
		abschnitt('live', 'Live', [
			taste('live', t('Live (gelb: kein Timecode läuft)', 'Live (yellow: no timecode running)'), 'LIVE', 'live', { optionen: um, fb: [f('live', ROT), f('live_waiting', GELB, {}, SCHWARZ)], size: '24' }),
			taste('live_next', t('Nächster Cue oder Marker mit Countdown', 'Next cue or marker with countdown'), `${v('livenext')}\\n${v('livecount')}`, null, { bgcolor: SCHWARZ, fb: [f('live_soon', ROT, { n: 5 })], size: '18' }),
			taste('live_count', t('Nur der Countdown, groß', 'Countdown only, big'), v('livecount'), null, { bgcolor: SCHWARZ, fb: [f('live_soon', ROT, { n: 5 })], size: '30' }),
			taste('live_sound', t('Live: Ton', 'Live: sound'), t('LIVE\\nTON', 'LIVE\\nSOUND'), 'live_sound', { optionen: um, fb: [f('live_sound', BLAU)] }),
		])
		abschnitt('marker', 'Marker', [
			taste('marker_set', t('Marker setzen', 'Set marker'), '+ MARKER', 'marker_set'),
			taste('marker_prev', t('Letzter Marker', 'Previous marker'), '|«\\nMARKER', 'marker_prev', { optionen: { art: 'sofort' } }),
			taste('marker_next', t('Nächster Marker', 'Next marker'), '»|\\nMARKER', 'marker_next', { optionen: { art: 'sofort' } }),
			taste('marker_cancel', t('Sprung abbrechen', 'Cancel jump'), t('SPRUNG\\nAB', 'CANCEL\\nJUMP'), 'marker_cancel', { fb: [f('pending', GELB, {}, SCHWARZ)] }),
			...reihe(16, (i) => taste(`marker_${i}`, `Marker ${i}`, `M${i}\\n${v('marker_' + i)}`, 'marker_jump', { optionen: { n: i }, fb: [f('marker_current', GRUEN, { n: i }), f('marker_pending', GELB, { n: i }, SCHWARZ)] })),
		])
		abschnitt('cues', 'Cues', [
			...reihe(10, (i) => taste(`cue_${i}`, `${t('Cue in Spur', 'Cue in lane')} ${i}`, `CUE ${i}\\n${v('lane_' + i)}`, 'cue', { optionen: { n: i } })),
			taste('cue_prev', t('Letzter Cue', 'Previous cue'), '|«\\nCUE', 'cue_prev'),
			taste('cue_next', t('Nächster Cue', 'Next cue'), '»|\\nCUE', 'cue_next'),
			taste('undo', t('Widerrufen', 'Undo'), 'UNDO', 'undo'),
			taste('redo', t('Wiederholen', 'Redo'), 'REDO', 'redo'),
		])
		abschnitt('songs', 'Songs', [
			taste('song_prev', t('Voriger Song', 'Previous song'), '« SONG', 'song_prev'),
			taste('song_next', t('Nächster Song', 'Next song'), 'SONG »', 'song_next'),
			...reihe(12, (i) => taste(`song_${i}`, `Song ${i}`, `${i}\\n${v('song_' + i)}`, 'song', { optionen: { n: i }, fb: [f('song_current', GRUEN, { n: i })] })),
		])
		abschnitt('stems', 'Stems', [
			...reihe(8, (i) => taste(`mute_${i}`, `Stem ${i} ${t('stumm', 'mute')}`, `MUTE\\n${v('stem_' + i)}`, 'stem_mute', { optionen: { n: i, w: 'toggle' }, fb: [f('stem_muted', ROT, { n: i })] })),
			...reihe(8, (i) => taste(`solo_${i}`, `Stem ${i} Solo`, `SOLO\\n${v('stem_' + i)}`, 'stem_solo', { optionen: { n: i, w: 'toggle' }, fb: [f('stem_solo', GELB, { n: i }, SCHWARZ)] })),
			taste('lauter', t('Musik lauter', 'Music louder'), t('LAUTER\\n', 'LOUDER\\n') + v('volume') + ' %', 'volume_step', { optionen: { n: 5 } }),
			taste('leiser', t('Musik leiser', 'Music quieter'), t('LEISER\\n', 'QUIETER\\n') + v('volume') + ' %', 'volume_step', { optionen: { n: -5 } }),
		])
		abschnitt('mehr', t('Modus und Video', 'Mode and video'), [
			taste('mode', 'Marker / Cue Mode', 'MODE\\n' + v('mode'), 'mode', { fb: [f('cue_mode', BLAU)] }),
			taste('snap', 'Beat-Snap', 'SNAP', 'snap', { optionen: um, fb: [f('snap', BLAU)], size: '18' }),
			taste('jumpmode', t('Sprungart', 'Jump mode'), t('SPRUNG\\n', 'JUMP\\n') + v('jumpmode'), 'jumpmode', { optionen: { w: 'next' } }),
			taste('ndi', 'NDI', 'NDI', 'ndi', { optionen: um, fb: [f('ndi', GRUEN)], size: '24' }),
			taste('videofenster', t('Videofenster', 'Video window'), 'VIDEO', 'videowindow'),
		])
		this.setPresetDefinitions(abschnitte, presets)
	}
}

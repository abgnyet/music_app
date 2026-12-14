// Runs inside the web page before app.js. Sends playback to the native player.
(function () {
  if (window.__nativeAudio) return;
  window.__nativeAudio = true;
  const post = (m) => window.webkit.messageHandlers.native.postMessage(m);
  const st = new WeakMap();
  const S = (el) => { let s = st.get(el); if (!s) { s = { src: "", t: 0, d: NaN, paused: true, ended: false, vol: 1, muted: false, rate: 1, ready: 0, err: null }; st.set(el, s); } return s; };
  const P = HTMLMediaElement.prototype;
  const def = (n, g, s) => Object.defineProperty(P, n, { configurable: true, get: g, set: s });
  const fire = (el, n) => el.dispatchEvent(new Event(n));
  def("src", function () { return S(this).src; }, function (v) {
    const s = S(this); s.src = String(v || ""); s.t = 0; s.d = NaN; s.ended = false; s.ready = 0; s.err = null; s.paused = true;
    window.__el = this;
    post({ cmd: "load", url: s.src ? new URL(s.src, location.href).href : "" });
    fire(this, "loadstart");
  });
  def("currentSrc", function () { return S(this).src; });
  def("currentTime", function () { return S(this).t; }, function (v) { const s = S(this); s.t = +v || 0; post({ cmd: "seek", t: s.t }); fire(this, "seeking"); });
  def("duration", function () { return S(this).d; });
  def("paused", function () { return S(this).paused; });
  def("ended", function () { return S(this).ended; });
  def("readyState", function () { return S(this).ready; });
  def("error", function () { return S(this).err; });
  def("volume", function () { return S(this).vol; }, function (v) { S(this).vol = +v; post({ cmd: "volume", v: +v }); });
  def("muted", function () { return S(this).muted; }, function (v) { S(this).muted = !!v; post({ cmd: "volume", v: v ? 0 : S(this).vol }); });
  def("playbackRate", function () { return S(this).rate; }, function (v) { S(this).rate = +v; post({ cmd: "rate", v: +v }); });
  Object.defineProperty(P, "seekable", { configurable: true, get() { const d = S(this).d; return { length: d > 0 ? 1 : 0, start: () => 0, end: () => d }; } });
  Object.defineProperty(P, "buffered", { configurable: true, get() { const d = S(this).d; return { length: d > 0 ? 1 : 0, start: () => 0, end: () => d }; } });
  P.play = function () { const s = S(this); if (!s.src) return Promise.reject(new DOMException("no source", "NotSupportedError")); if (s.ended) { s.t = 0; s.ended = false; post({ cmd: "seek", t: 0 }); } s.paused = false; post({ cmd: "play" }); fire(this, "play"); return Promise.resolve(); };
  P.pause = function () { const s = S(this); if (s.paused) return; s.paused = true; post({ cmd: "pause" }); fire(this, "pause"); };
  P.load = function () { const s = S(this); if (!s.src) { post({ cmd: "stop" }); } };
  const rm = P.removeAttribute; P.removeAttribute = function (n) { if (n === "src" && this instanceof HTMLMediaElement) { const s = S(this); s.src = ""; s.paused = true; post({ cmd: "stop" }); return; } return rm.apply(this, arguments); };

  // Native -> page events
  window.__nat = {
    meta(d) { const el = window.__el; if (!el) return; const s = S(el); s.d = d; s.ready = 4; fire(el, "loadedmetadata"); fire(el, "durationchange"); fire(el, "canplay"); },
    playing() { const el = window.__el; if (!el) return; S(el).paused = false; fire(el, "playing"); },
    waiting() { const el = window.__el; if (el) fire(el, "waiting"); },
    tick(t, d, playing) { const el = window.__el; if (!el) return; const s = S(el); s.t = t; if (d > 0 && s.d !== d) { s.d = d; fire(el, "durationchange"); } if (playing !== !s.paused && !s.ended) { s.paused = !playing; fire(el, playing ? "play" : "pause"); } fire(el, "timeupdate"); },
    ended() { const el = window.__el; if (!el) return; const s = S(el); s.ended = true; s.paused = true; fire(el, "ended"); },
    error() { const el = window.__el; if (!el) return; S(el).err = { code: 4, message: "native playback failed" }; fire(el, "error"); },
    action(a, t) { const h = window.__actions && window.__actions[a]; if (h) h(t != null ? { seekTime: t } : {}); },
  };

  // Media session -> lock-screen info and buttons.
  // The page's media session is kept away from WebKit completely, so only the app
  // (AVPlayer + MPNowPlayingInfoCenter) owns Now Playing. If WebKit also claims it,
  // tapping the lock-screen or Dynamic Island player does not open the app.
  window.__actions = {};
  const sendMeta = (d) => { try { post({ cmd: "meta", title: (d && d.title) || "", artist: (d && d.artist) || "", album: (d && d.album) || "", art: (d && d.artwork && d.artwork[0] && d.artwork[0].src) || "" }); } catch (e) {} };
  window.MediaMetadata = function (d) { d = d || {}; this.title = d.title || ""; this.artist = d.artist || ""; this.album = d.album || ""; this.artwork = d.artwork || []; };
  let md = null, pstate = "none";
  const fakeMS = {
    get metadata() { return md; },
    set metadata(v) { md = v || null; sendMeta(md); },
    get playbackState() { return pstate; },
    set playbackState(v) { pstate = String(v); },
    setActionHandler(a, f) { window.__actions[a] = f; },
    setPositionState() {},
    setMicrophoneActive() {},
    setCameraActive() {},
  };
  try { Object.defineProperty(Navigator.prototype, "mediaSession", { configurable: true, get() { return fakeMS; } }); }
  catch (e) { try { Object.defineProperty(navigator, "mediaSession", { configurable: true, get() { return fakeMS; } }); } catch (e2) {} }
})();

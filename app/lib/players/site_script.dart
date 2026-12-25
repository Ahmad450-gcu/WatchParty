import 'dart:convert';

/// Finds the video on any website and connects it to the room.
///
/// Many sites keep their player in a frame from another address, so this runs
/// in every frame. Each one reports its best video to the page, which picks one
/// and talks to the app. It never touches forms, protected media or adverts.
///
/// [expectedMs] is the length of the video the room is watching. Without it the
/// script only looks, and leaves the page alone.
String siteScript({bool watch = false, double? expectedMs}) =>
    '(${_script.trim()})(${jsonEncode(watch)},'
    '${jsonEncode(expectedMs == null ? 0 : expectedMs / 1000)});';

const _script = r'''
function(watch, expected) {
  if (window.partySite) return;
  window.partySite = true;
  var top = window.top === window;

  // ---- In every frame: the best video here ----

  var current = null, holdUntil = 0, sheds = [], ticks = 0, nudged = 0;

  /** Some players live in shadow roots, which are slow to look for. */
  function roots() {
    if (ticks++ % 8 === 0) {
      sheds = [];
      (function look(root) {
        root.querySelectorAll('*').forEach(function (el) {
          if (el.shadowRoot) { sheds.push(el.shadowRoot); look(el.shadowRoot); }
        });
      })(document);
    }
    return [document].concat(sheds);
  }
  function all(selector) {
    var found = [];
    roots().forEach(function (r) { r.querySelectorAll(selector).forEach(function (el) { found.push(el); }); });
    return found;
  }

  var playButtons = '.jw-display-icon-display,.vjs-big-play-button,.plyr__control--overlaid,' +
    '.ytp-large-play-button,.mejs__overlay-play,.fp-play';

  function areaOf(v) {
    var box = v.getBoundingClientRect();
    return box.width >= 180 && box.height >= 100 ? box.width * box.height : 0;
  }
  // Silent loops are decoration.
  function decoration(v) { return v.loop && v.muted; }
  function usable(v) { return isFinite(v.duration) && v.duration >= 5; }

  function find() {
    var best = null, bestArea = 0, waiting = null, live = false;
    all('video').forEach(function (v) {
      var area = areaOf(v);
      if (!area || decoration(v)) return;
      if (v.duration === Infinity) { live = true; return; }
      if (!usable(v)) { if (v.currentSrc || v.src || v.querySelector('source')) waiting = v; return; }
      // Stay with the same video unless another is clearly the main one.
      if (v === current) area *= 1.5;
      if (area > bestArea) { best = v; bestArea = area; }
    });
    current = best;
    return {video: best, area: bestArea, waiting: waiting, live: live};
  }

  /** A short advert before the film. It runs by itself, then the film starts. */
  function intro(v) { return watch && expected > 0 && v.duration < expected * 0.5 && v.duration <= 180; }

  function start(v) { var p = v.play(); if (p && p.catch) p.catch(function () {}); }

  var act = {
    play: function () { holdUntil = 0; if (current) start(current); },
    pause: function () { if (current && !intro(current)) current.pause(); },
    seek: function (seconds) {
      if (!current || intro(current)) return;
      // Some players start again by themselves after being moved.
      if (current.paused) holdUntil = Date.now() + 3000;
      current.currentTime = seconds;
    },
    rate: function (r) { if (current && !intro(current)) current.playbackRate = r; },
    volume: function (level) {
      if (!current) return;
      current.muted = level <= 0;
      current.volume = Math.min(1, Math.max(0, level));
    },
    fill: function (on) { on && current ? fill(playerAround(current), current) : restore(); }
  };

  // ---- Giving the video the whole window, and putting the page back ----

  var saved = new Map(), filled = null, sheet = null;

  function up(el) { return el.parentElement || (el.getRootNode && el.getRootNode().host) || null; }

  /** The site's player around the video, so that its subtitles come along. */
  function playerAround(v) {
    var box = v.getBoundingClientRect(), el = v;
    for (var p = up(el); p && p !== document.body && p !== document.documentElement; p = up(p)) {
      var b = p.getBoundingClientRect();
      if (Math.abs(b.width - box.width) > box.width * 0.04 + 2) break;
      if (b.height > box.height * 1.25 + 2 || b.height < box.height * 0.96 - 2) break;
      el = p;
    }
    return el;
  }

  function style(el, rules) {
    if (!saved.has(el)) saved.set(el, el.getAttribute('style'));
    Object.keys(rules).forEach(function (k) { el.style.setProperty(k, rules[k], 'important'); });
  }

  var whole = {position: 'fixed', inset: '0', width: '100vw', height: '100vh', 'min-width': '0', 'min-height': '0',
    'max-width': 'none', 'max-height': 'none', margin: '0', padding: '0', border: '0', 'border-radius': '0',
    transform: 'none', 'z-index': '2147483647', background: '#000', opacity: '1', visibility: 'visible'};
  var inside = {width: '100%', height: '100%', 'max-width': 'none', 'max-height': 'none', margin: '0', padding: '0'};
  var around = {transform: 'none', filter: 'none', 'backdrop-filter': 'none', perspective: 'none', contain: 'none',
    'container-type': 'normal', 'will-change': 'auto', 'clip-path': 'none', isolation: 'auto', opacity: '1',
    overflow: 'visible', 'z-index': 'auto'};
  // The players most sites are built with, so that only the room's controls show.
  var controls = ['.vjs-control-bar', '.vjs-big-play-button', '.jw-controls', '.plyr__controls',
    '.plyr__control--overlaid', '.shaka-controls-container', '.fp-controls', '.fp-ui', '.mejs__controls',
    '.mejs__overlay-play', '.ytp-chrome-top', '.ytp-chrome-bottom', '.bmpui-ui-controlbar', '.theo-primary-color'];

  function fill(box, video) {
    if (filled && filled !== box) restore();
    if (filled === box && box.style.position === 'fixed') return;
    filled = box;
    if (video) {
      for (var el = video; el && el !== box; el = up(el)) style(el, inside);
      style(video, {'object-fit': 'contain'});
      if (video.controls) { video.controls = false; video.partyControls = true; }
    }
    style(box, whole);
    for (var p = up(box); p; p = up(p)) style(p, around);
    style(document.documentElement, {overflow: 'hidden', background: '#000'});
    if (!sheet && document.head) {
      sheet = document.createElement('style');
      sheet.textContent = controls.join(',') + '{visibility:hidden!important}';
      document.head.appendChild(sheet);
    }
    if (!top) window.parent.postMessage({partyFill: true}, '*');
  }

  function restore() {
    if (!filled) return;
    filled = null;
    saved.forEach(function (before, el) {
      before === null ? el.removeAttribute('style') : el.setAttribute('style', before);
      if (el.partyControls) { el.controls = true; el.partyControls = false; }
    });
    saved.clear();
    if (sheet) { sheet.remove(); sheet = null; }
    if (!top) window.parent.postMessage({partyFill: false}, '*');
  }

  // ---- Messages between frames ----

  var frames = new Map(), chosen = null, filling = false;

  window.addEventListener('message', function (e) {
    var m = e.data;
    if (!m || typeof m !== 'object') return;
    if (m.partyDo && e.source === window.top && act[m.partyDo]) act[m.partyDo](m.value);
    if (typeof m.partyFill === 'boolean' && e.source !== window) {
      if (!m.partyFill) return restore();
      var frame = all('iframe').find(function (f) { return f.contentWindow === e.source; });
      if (frame && watch) fill(frame, null);
    }
    if (top && m.partyVideo && e.source && e.source !== window) take(e.source, m.partyVideo);
  });

  function take(source, report) { frames.set(source, {report: report, at: Date.now()}); }

  function report() {
    var found = find(), v = found.video;
    // A player that is no longer paused is loading: pressing again would stop it.
    if (watch && !v && found.waiting && found.waiting.paused && Date.now() - nudged > 2500) {
      // Nothing is loaded until somebody presses play.
      nudged = Date.now();
      // Some players only listen to their own large play button.
      var button = all(playButtons).find(function (b) { return b.getBoundingClientRect().width > 0; });
      button ? button.click() : start(found.waiting);
    }
    if (!v) return found.live || found.waiting ? {area: 0, live: found.live, waiting: !!found.waiting} : null;
    if (intro(v)) { if (v.paused && !v.ended) start(v); }
    else if (watch && !v.paused && Date.now() < holdUntil) v.pause();
    if (filled && filled.style.position !== 'fixed') act.fill(true);
    return {
      area: found.area, intro: intro(v), source: v.currentSrc,
      position: v.currentTime, duration: v.duration,
      playing: !v.paused && !v.ended, ended: v.ended,
      buffering: v.seeking || v.readyState < 3
    };
  }

  // ---- In the page itself: choosing a video and talking to the app ----

  function tell(event, data) {
    var bridge = window.flutter_inappwebview;
    if (bridge && bridge.callHandler) bridge.callHandler('player', Object.assign({event: event}, data));
  }
  function ask(what, value) {
    if (!chosen) return;
    if (chosen === window) act[what](value);
    else chosen.postMessage({partyDo: what, value: value}, '*');
  }

  function title() {
    try {
      var playing = navigator.mediaSession && navigator.mediaSession.metadata;
      var card = document.querySelector('meta[property="og:title"]');
      return playing && playing.title || card && card.content || document.title || '';
    } catch (e) { return ''; }
  }

  var ended = null;
  function choose() {
    var best = null, bestArea = 0, live = false, waiting = false;
    frames.forEach(function (f, source) {
      if (Date.now() - f.at > 1500) { frames.delete(source); return; }
      live = live || f.report.live; waiting = waiting || f.report.waiting;
      var area = f.report.area * (source === chosen ? 1.5 : 1);
      if (area > bestArea) { best = source; bestArea = area; }
    });
    var about = {address: location.href, name: title()};
    if (chosen && chosen !== best && filling) ask('fill', false);
    chosen = best;
    if (!best) { tell('none', Object.assign(about, {live: live, waiting: waiting})); return; }
    if (filling) ask('fill', true);
    var r = frames.get(best).report;
    if (r.intro) { tell('intro', about); return; }
    if (!r.ended) ended = null;
    else if (ended !== r.source) { ended = r.source; tell('ended', about); }
    tell('position', Object.assign(about, r));
  }

  if (top) {
    window.party = {
      controls: function (shown) { filling = watch && !shown; ask('fill', filling); }
    };
    ['play', 'pause', 'seek', 'rate', 'volume'].forEach(function (what) {
      window.party[what] = function (value) { ask(what, value); };
    });
  }

  setInterval(function () {
    var mine = report();
    if (!top) { if (mine) window.top.postMessage({partyVideo: mine}, '*'); return; }
    if (mine) take(window, mine); else frames.delete(window);
    choose();
  }, 250);
}
''';

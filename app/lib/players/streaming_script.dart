import 'dart:convert';

import '../room/models.dart';

/// Connects a streaming site's own player to the room.
///
/// It reads the position of the video on the page and presses play, pause and
/// seek. It never touches sign-in forms, protected media or adverts.
String streamingScript(StreamingService service) =>
    '(${_script.trim()})(${jsonEncode(service.name)},${jsonEncode(service.hosts)},'
    'function(){return $streamingName;});';

/// Asks a service's page what is playing. Netflix only shows the name along with
/// its controls, so this is often empty and has to be asked again.
const streamingName = r'''
(function () {
  try {
    var box = document.querySelector('[data-uia="video-title"]');
    if (box) {
      var show = box.querySelector('h4'), part = box.querySelector('span');
      var name = (show || box).textContent.trim();
      return show && part && part.textContent.trim() ? name + ' · ' + part.textContent.trim() : name;
    }
    var playing = window.navigator.mediaSession.metadata;
    return playing && playing.title || '';
  } catch (e) { return ''; }
})()''';

const _script = r'''
function(service, hosts, name) {
  if (window.top !== window || window.party) return;
  var host = location.hostname;
  if (!hosts.some(function (h) { return host === h || host.endsWith('.' + h); })) return;

  function send(event, data) {
    var bridge = window.flutter_inappwebview;
    if (bridge && bridge.callHandler) bridge.callHandler('player', Object.assign({event: event}, data || {}));
  }

  // Home pages autoplay short previews, which must not be mistaken for the film.
  function watching(video) {
    if (service === 'netflix') return location.pathname.indexOf('/watch/') === 0;
    return video.duration > 240;
  }

  function find() {
    var best = null, bestArea = 0;
    document.querySelectorAll('video').forEach(function (v) {
      if (!v.duration || !isFinite(v.duration) || !watching(v)) return;
      var box = v.getBoundingClientRect(), area = box.width * box.height;
      if (area > bestArea) { best = v; bestArea = area; }
    });
    return best;
  }

  // Netflix's page breaks if the video element is moved directly, so ask the
  // page's own player to do it.
  function netflixPlayer() {
    try {
      var players = window.netflix.appContext.state.playerApp.getAPI().videoPlayer;
      var ids = players.getAllPlayerSessionIds();
      var id = ids.find(function (i) { return i.indexOf('watch') === 0; }) || ids[0];
      return players.getVideoPlayerBySessionId(id);
    } catch (e) { return null; }
  }

  // On a poor connection the video itself may give a wrong length for a while.
  function lengthOf(v) {
    var n = service === 'netflix' && netflixPlayer(), ms = 0;
    try { ms = n ? n.getDuration() : 0; } catch (e) {}
    return ms > 0 && isFinite(ms) ? ms / 1000 : v.duration;
  }

  // The code on Netflix's own error page, such as F7111-1957-205064 or E100.
  function refusal() {
    var text = document.body && document.body.innerText || '';
    var code = /Error Code:?\s+([A-Z]\d{3,4}(?:-\d+)*)/i.exec(text);
    return code ? code[1] : '';
  }

  var ended = null, watched = null, movedOn = false, holdUntil = 0;

  // Services start the next episode by themselves, often during the credits.
  // Each person's page would do so at its own moment, so stop it here and let
  // the room move on together.
  function leftTheTitle(v) {
    var path = location.pathname;
    if (watched && watched.path !== path && watched.at > watched.length * 0.8) {
      movedOn = true;
      send('next', {address: location.origin + path});
      return true;
    }
    watched = {path: path, at: v.currentTime, length: lengthOf(v)};
    return false;
  }
  window.party = {
    play: function () {
      holdUntil = 0;
      if (movedOn) return;
      var n = service === 'netflix' && netflixPlayer();
      if (n && n.play) { n.play(); return; }
      var v = find();
      if (v) { var p = v.play(); if (p && p.catch) p.catch(function () {}); }
    },
    pause: function () {
      var n = service === 'netflix' && netflixPlayer();
      if (n && n.pause) { n.pause(); return; }
      var v = find();
      if (v) v.pause();
    },
    seek: function (seconds) {
      var v = find();
      // Some players start again by themselves after being moved.
      if (v && v.paused) holdUntil = Date.now() + 3000;
      if (service === 'netflix') { var n = netflixPlayer(); if (n) n.seek(Math.round(seconds * 1000)); return; }
      if (v) v.currentTime = seconds;
    },
    // While the room's controls are in use, the service's own stay hidden.
    // They would otherwise appear for a moment after every press.
    controls: function (shown) {
      var id = 'party-controls', style = document.getElementById(id);
      if (shown) { if (style) style.remove(); return; }
      if (style || service !== 'netflix') return;
      style = document.createElement('style');
      style.id = id;
      style.textContent = '.watch-video--controls-container{visibility:hidden!important}' +
        '.watch-video--controls-container *{visibility:hidden!important}';
      document.head.appendChild(style);
    },
    rate: function (r) { var v = find(); if (v) v.playbackRate = r; },
    volume: function (level) { var v = find(); if (v) { v.muted = level <= 0; v.volume = Math.min(1, Math.max(0, level)); } }
  };

  setInterval(function () {
    var v = find();
    if (movedOn) { if (v && !v.paused) window.party.pause(); return; }
    if (!v) {
      var onTitle = service === 'netflix' && location.pathname.indexOf('/watch/') === 0;
      // The title's own page is up, so nobody has to sign in or pick a profile.
      send('browsing', {
        onTitle: onTitle,
        opening: onTitle && !!document.querySelector('.watch-video'),
        refused: onTitle ? refusal() : ''
      });
      return;
    }
    if (leftTheTitle(v)) { window.party.pause(); return; }
    if (!v.paused && Date.now() < holdUntil) window.party.pause();
    if (v.ended && ended !== v.currentSrc) { ended = v.currentSrc; send('ended'); }
    send('position', {
      address: location.origin + location.pathname,
      name: name ? name() : '',
      position: v.currentTime,
      duration: lengthOf(v),
      playing: !v.paused && !v.ended,
      buffering: v.seeking || v.readyState < 3
    });
  }, 250);
}
''';

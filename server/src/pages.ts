import { DISPLAY_FONT, STILL } from "./invite-art";

const escape = (text: string) => text.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

function page(html: string, status: number, headers: Record<string, string>): Response {
  return new Response(html, {
    status,
    headers: {
      "content-type": "text/html; charset=utf-8",
      "x-content-type-options": "nosniff",
      "x-robots-tag": "noindex, nofollow",
      ...headers,
    },
  });
}

const STYLE = `
@font-face{font-family:Display;src:url(${DISPLAY_FONT}) format("woff");font-weight:800}
:root{color-scheme:dark;--still:url(${STILL})}*{box-sizing:border-box}
body{margin:0;min-height:100vh;display:flex;flex-direction:column;color:#fff5ea;
background:linear-gradient(90deg,#020b0cf2,#020b0cb3 36%,#020b0c00 66%),var(--still) 22% 50%/cover #020b0c;
font:17px/1.5 system-ui,"Segoe UI",Roboto,sans-serif;-webkit-font-smoothing:antialiased}
header{display:flex;align-items:center;gap:10px;padding:22px 28px}
header,h1,.ticket strong{font-family:Display,system-ui,sans-serif;font-weight:800;letter-spacing:-.02em}
header{font-size:20px}
main{width:100%;max-width:600px;margin:auto 0;padding:24px 28px 56px 6vw}
h1{font-size:clamp(36px,5vw,58px);line-height:1.04;letter-spacing:-.035em;margin:0 0 14px;overflow-wrap:anywhere;text-wrap:balance}
p{color:#d5dedc;margin:0 0 28px}
a{display:inline-block;padding:14px 30px;border-radius:99px;text-align:center;text-decoration:none;font-weight:600;
background:#fff;color:#33070f;transition:background .11s}
a:hover{background:#ffe08a}
a:focus-visible{outline:3px solid #ffd25a;outline-offset:3px}
.ticket{position:relative;margin:0 0 26px;padding:18px 22px;color:#33070f;font-size:15px;border-radius:14px;
background:radial-gradient(circle 9px at calc(100% - 84px) 0,#0000 98%,#ffd25a) top/100% 51% no-repeat,
radial-gradient(circle 9px at calc(100% - 84px) 100%,#0000 98%,#ffd25a) bottom/100% 51% no-repeat}
.ticket:after{content:"";position:absolute;right:83px;top:16px;bottom:16px;border-left:2px dashed #33070f73}
.ticket svg{position:absolute;right:24px;top:50%;margin-top:-18px}
.ticket strong{display:block;font-size:clamp(23px,6.6vw,34px);line-height:1.2;letter-spacing:.03em;white-space:nowrap}
main .get{margin:22px 0 0;font-size:15px}.get a{display:inline;padding:0;background:none;color:#ffd25a;text-decoration:underline;text-underline-offset:3px}.get a:hover{background:none;color:#ffe08a}
footer{padding:0 28px 16px;font-size:12px;color:#ffffffa6}
@media(max-width:700px){body{background:linear-gradient(#020b0c66,#020b0c00 16%,#020b0c 48vh),var(--still) 47% 0/auto 48vh no-repeat #020b0c}
main{margin:auto 0 0;padding:44vh 22px 24px}header{position:absolute;padding:18px 22px}a{display:block}footer{padding:0 22px 14px}}`;

const mark = (size: number, color: string) =>
  `<svg width="${size}" height="${size}" viewBox="-3 -10 32 33" aria-hidden="true" fill="${color}"><path fill-rule="evenodd" d="M7.6 1.6h8.8a6.4 6.4 0 0 1 6.4 6.4v4.4a6.4 6.4 0 0 1-6.4 6.4h-4.7L5 23l.2-4.6a6.4 6.4 0 0 1-4-6V8a6.4 6.4 0 0 1 6.4-6.4ZM9.6 6.3v7.8l6.8-3.9Z"/><path d="M15.6 .6L20.2 -7.2 22.8 2.6Z" stroke="${color}" stroke-width="1" stroke-linejoin="round"/><circle cx="20.3" cy="-8" r="1.5"/></svg>`;

const LOGO =
  '<svg width="32" height="36" aria-hidden="true" viewBox="8 4 82 92"><g transform="translate(12 27) scale(2.9166666666666665)"><clipPath id="u11"><path d="M7.6 1.6h8.8a6.4 6.4 0 0 1 6.4 6.4v4.4a6.4 6.4 0 0 1-6.4 6.4h-4.7L5 23l.2-4.6a6.4 6.4 0 0 1-4-6V8a6.4 6.4 0 0 1 6.4-6.4Z"/></clipPath><g clip-path="url(#u11)"><path fill="#ff4f6d" stroke="#ff4f6d" stroke-width=".1" d="M12.0 10.2L12.2 8.2L12.8 6.3L13.7 4.4L15.0 2.8L16.6 1.3L18.5 0.1L20.7 -0.8L23.1 -1.4L25.6 -1.6L28.3 -1.4L31.2 15.7L29.7 13.5L27.9 11.6L26.0 10.1L23.9 9.0L21.8 8.2L19.7 7.9L17.6 7.9L15.5 8.3L13.7 9.1L12.0 10.2Z"/><path fill="#ff8a3c" stroke="#ff8a3c" stroke-width=".1" d="M12.0 10.2L13.7 9.1L15.5 8.3L17.6 7.9L19.7 7.9L21.8 8.2L23.9 9.0L26.0 10.1L27.9 11.6L29.7 13.5L31.2 15.7L19.7 28.7L20.4 26.1L20.8 23.6L20.8 21.1L20.4 18.8L19.6 16.7L18.6 14.8L17.2 13.1L15.7 11.8L13.9 10.8L12.0 10.2Z"/><path fill="#ffc93c" stroke="#ffc93c" stroke-width=".1" d="M12.0 10.2L13.9 10.8L15.7 11.8L17.2 13.1L18.6 14.8L19.6 16.7L20.4 18.8L20.8 21.1L20.8 23.6L20.4 26.1L19.7 28.7L2.3 27.7L4.8 26.7L7.1 25.4L9.0 23.9L10.5 22.1L11.7 20.2L12.5 18.2L13.0 16.1L13.0 14.1L12.7 12.1L12.0 10.2Z"/><path fill="#2fd08c" stroke="#2fd08c" stroke-width=".1" d="M12.0 10.2L12.7 12.1L13.0 14.1L13.0 16.1L12.5 18.2L11.7 20.2L10.5 22.1L9.0 23.9L7.1 25.4L4.8 26.7L2.3 27.7L-7.7 13.6L-5.4 14.9L-3.0 15.8L-0.6 16.3L1.8 16.5L4.0 16.2L6.1 15.6L8.0 14.7L9.6 13.4L11.0 11.9L12.0 10.2Z"/><path fill="#2fb4ff" stroke="#2fb4ff" stroke-width=".1" d="M12.0 10.2L11.0 11.9L9.6 13.4L8.0 14.7L6.1 15.6L4.0 16.2L1.8 16.5L-0.6 16.3L-3.0 15.8L-5.4 14.9L-7.7 13.6L-2.9 -3.1L-2.5 -0.5L-1.7 2.0L-0.6 4.2L0.7 6.1L2.3 7.7L4.1 8.9L6.0 9.8L8.0 10.3L10.0 10.5L12.0 10.2Z"/><path fill="#7a5cff" stroke="#7a5cff" stroke-width=".1" d="M12.0 10.2L10.0 10.5L8.0 10.3L6.0 9.8L4.1 8.9L2.3 7.7L0.7 6.1L-0.6 4.2L-1.7 2.0L-2.5 -0.5L-2.9 -3.1L13.1 -9.8L11.3 -7.8L9.8 -5.7L8.8 -3.4L8.2 -1.2L7.9 1.1L8.1 3.2L8.6 5.3L9.4 7.2L10.6 8.8L12.0 10.2Z"/><path fill="#ff6fc0" stroke="#ff6fc0" stroke-width=".1" d="M12.0 10.2L10.6 8.8L9.4 7.2L8.6 5.3L8.1 3.2L7.9 1.1L8.2 -1.2L8.8 -3.4L9.8 -5.7L11.3 -7.8L13.1 -9.8L28.3 -1.4L25.6 -1.6L23.1 -1.4L20.7 -0.8L18.5 0.1L16.6 1.3L15.0 2.8L13.7 4.4L12.8 6.3L12.2 8.2L12.0 10.2Z"/></g><circle cx="12" cy="10.2" r="5.5" fill="#fff"/><path fill="#3a0a2a" stroke="#3a0a2a" stroke-width="1.1" stroke-linejoin="round" d="M10.45 7.85v4.7l4.1-2.35Z"/></g><g transform="translate(69 33.5) rotate(22) scale(0.92)"><clipPath id="h12"><path d="M-11.500 0L-1.500 -24Q0 -27 1.500 -24L11.500 0Q0 4 -11.500 0Z"/></clipPath><g clip-path="url(#h12)"><rect x="-14" y="-30" width="28" height="36" fill="#7a4dff"/><path d="M-14 -5L14 -13V-7.500L-14 .5ZM-14 -16L14 -24V-18.500L-14 -10.500Z" fill="#ffd23f"/></g><path d="M-11.500 0Q0 4 11.500 0" stroke="#2fd0c0" stroke-width="4" fill="none" stroke-linecap="round"/><circle cx="0" cy="-26" r="4.6" fill="#ff4f8b"/></g></svg>';

const MARK = `<header>${LOGO}WatchParty</header>`;
const CREDIT = "<footer>Sprite Fright: (CC BY) Blender Foundation, studio.blender.org</footer>";

function invite(body: string, status: number): Response {
  return page(
    `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Watch party invitation</title>
<style>${STYLE}</style></head><body>${MARK}<main>${body}</main>${CREDIT}</body></html>`,
    status,
    {
      "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; base-uri 'none'; form-action 'none'",
      "referrer-policy": "no-referrer",
      "cache-control": "no-store",
    },
  );
}

export function invitePage(token: string, room: { name: string; members: number; code: string }, downloadUrl?: string): Response {
  const watching =
    room.members === 0 ? "Nobody is here yet." : room.members === 1 ? "1 person is here now." : `${room.members} people are here now.`;
  return invite(
    `<h1>${escape(room.name)}</h1><p>You're invited to watch together. ${watching}</p>
<div class="ticket">Room code<strong>${escape(room.code.replace(/(.{4})/, "$1 "))}</strong>${mark(36, "#33070f")}</div>
<a href="watchparty://join/${escape(token)}">Open the room</a>${
      downloadUrl
        ? `<p class="get">New here? <a href="${escape(downloadUrl)}">Get the app</a> for Windows or Android, then come back to this page.</p>`
        : ""
    }`,
    200,
  );
}

export const missingInvitePage = () =>
  invite("<h1>This invitation no longer works</h1><p>Ask your friend for a new link.</p>", 404);

/**
 * Hosts YouTube's official player on a real https origin, which YouTube needs in
 * order to identify the app. Nothing is drawn over it.
 * The app calls window.party.*, and the page reports back through "player".
 */
export const youtubePlayerPage = () =>
  page(YOUTUBE_PAGE, 200, {
    "referrer-policy": "strict-origin-when-cross-origin",
    "cache-control": "public, max-age=300",
  });

const YOUTUBE_PAGE = `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Player</title>
<style>html,body,#player{margin:0;width:100%;height:100%;background:#000;overflow:hidden}</style></head>
<body><div id="player"></div><script>
(function(){
  var player=null,ready=false,pending=null,timer=null,warming=null,loaded=false,volume=100,own=false,speed=1,video=null;
  function send(event,data){
    var bridge=window.flutter_inappwebview;
    if(bridge&&bridge.callHandler)bridge.callHandler('player',Object.assign({event:event},data||{}));
  }
  function applyVolume(){
    if(warming||volume<=0)player.mute();else{player.unMute();player.setVolume(volume);}
  }
  function report(){
    if(!ready)return;
    var now=player.getCurrentTime()||0,state=player.getPlayerState();
    // Warm up silently before saying we are loaded: this fills the buffer and
    // lets any opening advert finish while the room is still waiting.
    if(warming&&state===1&&now>warming.start+0.05){
      var start=warming.start;warming=null;
      player.pauseVideo();player.seekTo(start,true);applyVolume();player.setPlaybackRate(speed);loaded=true;now=start;state=2;
    }
    // A film left at its end is over before it can warm up. It is as ready as
    // it can be: without this it would stay "Loading" and never play again.
    else if(warming&&state===0&&warming.start>0&&warming.start>=(player.getDuration()||0)-5&&now>=warming.start-5){
      warming=null;applyVolume();player.setPlaybackRate(speed);loaded=true;
    }
    send('position',{position:now,duration:player.getDuration()||0,state:state,loaded:loaded});
  }
  function load(id,start){
    video=id;
    if(!ready){pending=[id,start];return;}
    loaded=false;warming={start:start||0};applyVolume();
    player.loadVideoById({videoId:id,startSeconds:start||0});
  }
  window.party={
    load:load,
    play:function(){if(loaded)player.playVideo();},
    pause:function(){if(loaded)player.pauseVideo();},
    seek:function(s){if(loaded)player.seekTo(s,true);},
    rate:function(r){speed=r;if(loaded)player.setPlaybackRate(r);},
    // YouTube's own controls, for the things only they can change, such as
    // quality. The player has to be made again to show or hide them.
    controls:function(on){
      if(own===on)return;
      own=on;
      if(!player||!ready)return;
      var at=player.getCurrentTime()||0;
      ready=loaded=false;warming=null;pending=video?[video,at]:null;
      player.destroy();again=true;create();
    },
    volume:function(v){volume=v;if(ready)applyVolume();}
  };
  var again=false;
  function create(){
    player=new YT.Player('player',{width:'100%',height:'100%',
      playerVars:{playsinline:1,controls:own?1:0,disablekb:1,fs:0,rel:0,origin:location.origin},
      events:{
        onReady:function(){ready=true;if(!again)send('ready');if(pending){load(pending[0],pending[1]);pending=null;}timer=timer||setInterval(report,200);},
        onStateChange:function(e){if(e.data===0&&loaded)send('ended');report();},
        onError:function(e){send('error',{code:e.data});}
      }});
  }
  window.onYouTubeIframeAPIReady=create;
  function start(){
    var script=document.createElement('script');
    script.src='https://www.youtube.com/iframe_api';
    script.onerror=function(){send('error',{code:'offline'});};
    document.head.appendChild(script);
  }
  if(window.flutter_inappwebview&&window.flutter_inappwebview.callHandler)start();
  else window.addEventListener('flutterInAppWebViewPlatformReady',start,{once:true});
})();
</script></body></html>`;

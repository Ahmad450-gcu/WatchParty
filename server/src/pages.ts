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

const mark = (size: number, fill: string) =>
  `<svg width="${size}" height="${size}" viewBox="0 0 24 24" aria-hidden="true"><path fill="${fill}" fill-rule="evenodd" ` +
  'd="M5 3h14a3 3 0 0 1 3 3v9a3 3 0 0 1-3 3h-8l-4 4v-4H5a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3Zm5 4v7l6-3.5Z"/></svg>';

const MARK = `<header>${mark(24, "#ffd25a")}WatchParty</header>`;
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
  var player=null,ready=false,pending=null,timer=null,warming=null,loaded=false,volume=100;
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
      player.pauseVideo();player.seekTo(start,true);applyVolume();loaded=true;now=start;state=2;
    }
    send('position',{position:now,duration:player.getDuration()||0,state:state,loaded:loaded});
  }
  function load(id,start){
    if(!ready){pending=[id,start];return;}
    loaded=false;warming={start:start||0};applyVolume();
    player.loadVideoById({videoId:id,startSeconds:start||0});
  }
  window.party={
    load:load,
    play:function(){if(loaded)player.playVideo();},
    pause:function(){if(loaded)player.pauseVideo();},
    seek:function(s){if(loaded)player.seekTo(s,true);},
    rate:function(r){if(loaded)player.setPlaybackRate(r);},
    volume:function(v){volume=v;if(ready)applyVolume();}
  };
  window.onYouTubeIframeAPIReady=function(){
    player=new YT.Player('player',{width:'100%',height:'100%',
      playerVars:{playsinline:1,controls:0,disablekb:1,fs:0,rel:0,origin:location.origin},
      events:{
        onReady:function(){ready=true;send('ready');if(pending){load(pending[0],pending[1]);pending=null;}timer=timer||setInterval(report,200);},
        onStateChange:function(e){if(e.data===0&&loaded)send('ended');report();},
        onError:function(e){send('error',{code:e.data});}
      }});
  };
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

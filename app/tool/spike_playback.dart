// Phase 0 experiment, not product code.
// Checks whether the embedded browser can drive YouTube's official player and
// whether it exposes the protected playback that Netflix requires.
// Writes one JSON line per finding to the file named by SPIKE_OUT, then exits.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

const _page = '''
<!doctype html><meta name="referrer" content="strict-origin-when-cross-origin">
<body style="margin:0;background:#000"><div id="p"></div><script>
const send=(k,v)=>window.flutter_inappwebview.callHandler('log',k,v);
window.addEventListener('flutterInAppWebViewPlatformReady',async()=>{
  send('userAgent',navigator.userAgent);
  const caps=[{contentType:'video/mp4;codecs="avc1.42E01E"'}];
  for(const ks of ['com.widevine.alpha','com.microsoft.playready.recommendation']){
    try{
      const a=await navigator.requestMediaKeySystemAccess(ks,[{initDataTypes:['cenc'],videoCapabilities:caps}]);
      const keys=await a.createMediaKeys();
      send('eme',{ks,ok:!!keys});
    }catch(e){send('eme',{ks,ok:false,error:String(e)});}
  }
  const s=document.createElement('script');s.src='https://www.youtube.com/iframe_api';
  s.onerror=()=>send('yt','api failed to load');document.body.appendChild(s);
});
function onYouTubeIframeAPIReady(){
  const p=new YT.Player('p',{width:640,height:360,videoId:'M7lc1UVf-VE',
    playerVars:{playsinline:1,origin:location.origin},
    events:{
      onReady:()=>{send('yt','ready');p.mute();p.playVideo();
        setTimeout(()=>{send('ytTimeAfterPlay',p.getCurrentTime());p.seekTo(60,true);},6000);
        setTimeout(()=>{send('ytTimeAfterSeek',p.getCurrentTime());p.pauseVideo();},10000);
        setTimeout(()=>send('ytStateAfterPause',p.getPlayerState()),11500);},
      onStateChange:e=>send('ytState',e.data),
      onError:e=>send('ytError',e.data)}});
}
</script></body>''';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final out = File(Platform.environment['SPIKE_OUT'] ?? 'spike.jsonl')
      .openWrite();
  void log(String key, Object? value) =>
      out.writeln(jsonEncode({'key': key, 'value': value}));

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) {
    request.response
      ..headers.contentType = ContentType.html
      ..write(_page)
      ..close();
  });

  Future<void> finish() async {
    await out.flush();
    await out.close();
    exit(0);
  }

  Timer(const Duration(seconds: 50), finish);
  runApp(_Spike('http://localhost:${server.port}/', log, finish));
}

class _Spike extends StatelessWidget {
  const _Spike(this.url, this.log, this.finish);

  final String url;
  final void Function(String, Object?) log;
  final Future<void> Function() finish;

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: InAppWebView(
          initialUrlRequest: URLRequest(url: WebUri(url)),
          initialSettings: InAppWebViewSettings(
            mediaPlaybackRequiresUserGesture: false,
          ),
          onWebViewCreated: (controller) {
            controller.addJavaScriptHandler(
              handlerName: 'log',
              callback: (args) {
                log('${args[0]}', args[1]);
                if (args[0] == 'ytStateAfterPause') {
                  controller.loadUrl(
                    urlRequest:
                        URLRequest(url: WebUri('https://www.netflix.com/login')),
                  );
                }
              },
            );
          },
          onPermissionRequest: (_, request) async => PermissionResponse(
            resources: request.resources,
            action: PermissionResponseAction.GRANT,
          ),
          onLoadStop: (controller, uri) async {
            if (uri?.host.endsWith('netflix.com') ?? false) {
              log('netflix', {
                'url': '$uri',
                'title': await controller.getTitle(),
                'hasLoginField': await controller.evaluateJavascript(
                  source: "!!document.querySelector('input')",
                ),
              });
              await finish();
            }
          },
          onReceivedError: (_, request, error) =>
              log('loadError', '${request.url}: ${error.description}'),
        ),
      );
}

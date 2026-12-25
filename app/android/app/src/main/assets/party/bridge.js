// Carries text between the app and party.js, which runs inside the page itself.
(function () {
  var port = browser.runtime.connectNative('party');
  port.onMessage.addListener(function (message) {
    document.dispatchEvent(new CustomEvent('party-in', {detail: JSON.stringify(message)}));
  });
  document.addEventListener('party-out', function (event) {
    if (typeof event.detail === 'string') port.postMessage(event.detail);
  });
})();

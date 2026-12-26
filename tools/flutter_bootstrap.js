{{flutter_js}}
{{flutter_build_config}}

(() => {
  const status = document.getElementById('tam-start-status');
  const retry = document.getElementById('tam-start-retry');
  const splash = document.getElementById('tam-startup');
  let ready = false;
  const setStatus = (message, canRetry = false) => {
    if (ready || !status) return;
    status.textContent = message;
    if (retry) retry.hidden = !canRetry;
  };
  window.addEventListener('flutter-first-frame', () => {
    ready = true;
    splash?.remove();
  }, {once: true});
  const fail = () => setStatus(
    'تعذّر تحميل التطبيق. تحقق من الاتصال بالإنترنت ثم أعد المحاولة.', true);
  window.addEventListener('unhandledrejection', fail);
  window.setTimeout(() => setStatus(
    'يستغرق التحميل وقتًا أطول من المعتاد. يرجى الانتظار، أو إعادة المحاولة.', true), 25000);
  const config = {canvasKitBaseUrl: new URL('canvaskit/', document.baseURI).href};
  _flutter.loader.load({
    config,
    serviceWorkerSettings: {serviceWorkerVersion: {{flutter_service_worker_version}}},
    onEntrypointLoaded: async (engineInitializer) => {
      try {
        const runner = await engineInitializer.initializeEngine(config);
        await runner.runApp();
      } catch (_) {
        fail();
      }
    },
  }).catch(fail);
})();

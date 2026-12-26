{{flutter_js}}
{{flutter_build_config}}

(() => {
  const status = document.getElementById('tam-start-status');
  const retry = document.getElementById('tam-start-retry');
  const help = document.getElementById('tam-start-help');
  const splash = document.getElementById('tam-startup');
  let ready = false;
  let delayed = false;
  let stage = '1/3 — تنزيل ملفات التطبيق';
  const update = () => {
    if (ready || !status) return;
    status.textContent = stage + (delayed ? ' — يستغرق وقتًا أطول من المعتاد.' : '…');
    if (retry) retry.hidden = !delayed;
    if (help) help.hidden = !delayed;
  };
  const advance = value => { stage = value; update(); };
  const fail = () => {
    if (ready) return;
    delayed = true;
    if (status) status.textContent = stage + ' — تعذّر إكمال هذه المرحلة.';
    if (retry) retry.hidden = false;
    if (help) help.hidden = false;
  };
  window.addEventListener('flutter-first-frame', () => {
    ready = true;
    splash?.remove();
  }, {once: true});
  window.addEventListener('unhandledrejection', fail);
  window.setTimeout(() => { delayed = true; update(); }, 25000);
  const compatible = new URLSearchParams(location.search).get('compat') === '1';
  const config = {canvasKitBaseUrl: new URL('canvaskit/', document.baseURI).href};
  if (compatible) config.canvasKitVariant = 'full';
  advance(stage);
  _flutter.loader.load({
    config,
    serviceWorkerSettings: {serviceWorkerVersion: {{flutter_service_worker_version}}},
    onEntrypointLoaded: async (engineInitializer) => {
      try {
        advance('2/3 — تجهيز محرّك عرض الواجهة');
        const runner = await engineInitializer.initializeEngine(config);
        advance('3/3 — بدء تشغيل تام');
        await runner.runApp();
      } catch (_) {
        fail();
      }
    },
  }).catch(fail);
})();

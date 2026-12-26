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
    if (status) status.textContent = stage + (slow ? ' — تعذّر إكمال التحميل الآن. الأجزاء المكتملة محفوظة؛ اضغط إعادة المحاولة للاستئناف.' : ' — تعذّر إكمال هذه المرحلة.');
    if (retry) retry.hidden = false;
    if (help) help.hidden = false;
  };
  window.addEventListener('flutter-first-frame', () => {
    ready = true;
    splash?.remove();
  }, {once: true});
  window.addEventListener('unhandledrejection', fail);
  window.setTimeout(() => { delayed = true; update(); }, 25000);
  const params = new URLSearchParams(location.search);
  const slow = params.get('slow') === '1';
  const compatible = params.get('compat') === '1';
  const config = {canvasKitBaseUrl: new URL('canvaskit/', document.baseURI).href};
  if (compatible) config.canvasKitVariant = 'full';
  const start = async () => {
    if (slow) {
      const revision = new URL(document.currentScript.src).searchParams.get('v');
      advance('وضع الاتصال الضعيف — جارٍ إعداد التنزيل المجزأ');
      const module = await import(new URL('tam-slow.js?v=' + revision, document.baseURI).href);
      const local = await module.prepareSlow(advance);
      config.canvasKitBaseUrl = local.canvasKitBaseUrl;
      config.canvasKitVariant = 'full';
      for (const build of _flutter.buildConfig.builds) {
        if (build.compileTarget === 'dart2js') build.mainJsPath = local.mainJsPath;
      }
    }
    advance('1/3 — تنزيل ملفات التطبيق');
    const options = {config,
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
    };
    // The generated Flutter worker is obsolete. Never replace our optional
    // static-only transport worker, nor modify existing user databases.
    await _flutter.loader.load(options);
  };
  start().catch(fail);
})();

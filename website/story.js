// The hero story and the "Say what you'd click" vignettes. Each is a list of
// timed steps played once; a button pauses or replays it. With reduced
// motion every step runs at once, so you see the end state.
(function () {
  var reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  // A timeline: steps are [delayBeforeMs, fn]. Pausable, restartable.
  function Timeline(root, build, onEnd) {
    var snapshot = root.innerHTML, steps, i, timer, left, startedAt, paused = false, done = false;
    this.root = root;
    this.start = function () {
      clearTimeout(timer);
      root.innerHTML = snapshot;
      steps = build(root); i = 0; paused = false; done = false;
      if (reduce) { steps.forEach(function (s) { s[1](); }); finish(); return; }
      next();
    };
    function next() {
      if (i >= steps.length) { finish(); return; }
      left = steps[i][0]; startedAt = Date.now();
      timer = setTimeout(fire, left);
    }
    function fire() { steps[i][1](); i++; next(); }
    function finish() { done = true; if (onEnd) onEnd(); }
    this.pause = function () { if (done || paused) return; paused = true; clearTimeout(timer); left -= Date.now() - startedAt; };
    this.resume = function () { if (!paused) return; paused = false; startedAt = Date.now(); timer = setTimeout(fire, left); };
    this.isDone = function () { return done; };
    this.isPaused = function () { return paused; };
  }

  // Types `text` into el over `ms`, as steps.
  function typing(el, text, ms) {
    var out = [], per = ms / text.length;
    for (var k = 1; k <= text.length; k++) (function (k) { out.push([per, function () { el.textContent = text.slice(0, k); }]); })(k);
    return out;
  }

  /* ---------------- hero ---------------- */
  var story = document.getElementById('story');
  if (story) {
    var dictated = 'Sam says the new build is out. What changed?';
    var heroTl = new Timeline(story.querySelector('.screen'), function (s) {
      var q = function (sel) { return s.querySelector(sel); };
      var voice = story.querySelector('.voice');
      var ro = q('.readout'), word = q('.word'), where = q('.where'), said = q('.said'), did = q('.did'), tag = q('.tag');
      function front(name) {
        s.querySelectorAll('.win').forEach(function (w) { w.classList.toggle('front', w.dataset.win === name); });
        q('.mb-app').textContent = name.charAt(0).toUpperCase() + name.slice(1);
      }
      function read(state, w, app, you, zsq, t) {
        ro.dataset.state = state; word.textContent = w; where.textContent = app;
        said.textContent = you; did.textContent = zsq; tag.textContent = t || 'YOU';
        ro.classList.remove('pop'); void ro.offsetWidth; ro.classList.add('pop');
      }
      function talk(on) { voice.classList.toggle('talking', on); }
      function show(key) { q('[data-reveal="' + key + '"]').classList.add('shown'); }
      function press(key) { var b = q('[data-press="' + key + '"]'); b.classList.add('pressed'); setTimeout(function () { b.classList.remove('pressed'); }, 260); }
      var field = q('[data-type="her-field"]');
      talk(false);
      return [
        [900, function () { show('sig-new'); }],
        [1300, function () { talk(true); read('listening', 'LISTENING', 'Signal', '…', 'command key held'); }],
        [1100, function () { talk(false); read('done', 'DONE', 'Signal', 'Hermes.', 'switched to Hermes'); front('hermes'); }],
        [1400, function () { talk(true); read('listening', 'LISTENING', 'Hermes', '…', 'dictation key held', 'DICT'); }]
      ].concat(typing(field, dictated, 2600)).concat([
        [300, function () { talk(false); read('done', 'DONE', 'Hermes', dictated, 'typed ' + dictated.length + ' characters', 'DICT'); }],
        [1300, function () { talk(true); read('listening', 'LISTENING', 'Hermes', '…', 'command key held'); }],
        [900, function () { talk(false); press('her-send'); read('done', 'DONE', 'Hermes', 'Click send.', 'pressed “Send”'); field.textContent = ''; show('her-sent'); }],
        [1300, function () { show('her-reply'); }],
        [1500, function () { talk(true); read('listening', 'LISTENING', 'Hermes', '…', 'command key held'); }],
        [900, function () { talk(false); read('done', 'DONE', 'Hermes', 'Open Obsidian.', 'switched to Obsidian'); front('obsidian'); }],
        [1500, function () { talk(true); read('listening', 'LISTENING', 'Obsidian', '…', 'command key held'); }],
        [900, function () {
          talk(false); press('obs-link');
          read('done', 'DONE', 'Obsidian', 'Click release notes.', 'pressed “Release notes”');
          q('.rn').classList.add('on'); q('[data-page="ideas"]').hidden = true; q('[data-page="release"]').hidden = false;
        }]
      ]);
    }, function () { heroBtn.textContent = 'Replay'; });
    var heroBtn = story.querySelector('[data-ctl="story"]');
    heroBtn.addEventListener('click', function () {
      if (heroTl.isDone()) { heroBtn.textContent = 'Pause'; story.classList.remove('paused'); heroTl.start(); }
      else if (heroTl.isPaused()) { heroBtn.textContent = 'Pause'; story.classList.remove('paused'); heroTl.resume(); }
      else { heroBtn.textContent = 'Resume'; heroTl.pause(); story.classList.add('paused'); }
    });
    if (reduce) heroBtn.hidden = true;
    heroTl.start();
  }

  /* ---------------- vignettes ---------------- */
  function says(v, n) { v.querySelectorAll('.says q').forEach(function (e, k) { e.classList.toggle('now', k === n); e.classList.toggle('said', k < n); }); }
  var VIG = {
    focus: function (v) {
      var b = v.querySelectorAll('.ui span'), at = 0;
      function go(n) { b[at].classList.remove('focus'); at = n; b[at].classList.add('focus'); }
      b[0].classList.add('focus');
      return [[700, function () { says(v, 0); go(1); }], [1100, function () { says(v, 1); go(0); }],
              [1100, function () { says(v, 2); go(1); }], [180, function () { go(2); }], [180, function () { go(3); }],
              [900, function () { says(v, 3); }]];
    },
    click: function (v) {
      var btn = v.querySelector('[data-press]'), f = v.querySelector('.field');
      return [[700, function () { says(v, 0); btn.classList.add('pressed'); }],
              [300, function () { btn.classList.remove('pressed'); f.textContent = ''; f.classList.add('sent'); }],
              [700, function () { says(v, 1); }]];
    },
    numbers: function (v) {
      var t = v.querySelector('.ui');
      return [[700, function () { says(v, 0); t.classList.add('numbered'); }],
              [1200, function () { says(v, 1); t.children[3].classList.add('pressed'); }],
              [350, function () { t.classList.remove('numbered'); t.children[3].classList.remove('pressed'); t.children[3].classList.add('on'); }],
              [700, function () { says(v, 2); }]];
    },
    select: function (v) {
      var li = v.querySelectorAll('.ui span');
      li[0].classList.add('on');
      return [[700, function () { says(v, 0); li[1].classList.add('focus'); }],
              [1200, function () { says(v, 1); li[1].classList.add('pressed'); }],
              [300, function () { li[1].classList.remove('pressed', 'focus'); li[0].classList.remove('on'); li[1].classList.add('on'); }],
              [700, function () { says(v, 2); }]];
    },
    fields: function (v) {
      var f = v.querySelectorAll('.input');
      f[0].classList.add('caret');
      return [[700, function () { says(v, 0); f[0].classList.remove('caret'); f[1].classList.add('caret'); }],
              [1200, function () { says(v, 1); f[1].classList.remove('caret'); }],
              [700, function () { says(v, 2); }]];
    },
    dictate: function (v) {
      var t = v.querySelector('.typed'), q = v.querySelectorAll('.says q');
      t.classList.add('caret');
      return [[600, function () { says(v, 0); }]].concat(typing(t, 'on my way', 500))
        .concat([[900, function () { says(v, 1); t.textContent += '\n'; }]])
        .concat(typing({ set textContent(s) { t.textContent = 'on my way\n' + s; } }, q[1].textContent, 1500))
        .concat([[700, function () { says(v, 2); t.classList.remove('caret'); }]]);
    },
    windows: function (v) {
      var w = function (n) { return v.querySelector('[data-w="' + n + '"]'); };
      return [[700, function () { says(v, 0); w('inbox').classList.add('closed'); }],
              [1200, function () { says(v, 1); w('inbox').classList.remove('top'); w('notes').classList.add('top'); }],
              [800, function () { says(v, 2); }]];
    },
    history: function (v) {
      var u = v.querySelector('.ui');
      return [[700, function () { says(v, 0); u.classList.add('open'); }],
              [1200, function () { says(v, 1); u.classList.add('copied'); }],
              [800, function () { says(v, 2); }]];
    }
  };
  var vigs = [];
  document.querySelectorAll('.vig').forEach(function (v) {
    var tl = new Timeline(v.querySelector('.ui'), function () { says(v, -1); return VIG[v.dataset.vig](v); });
    // Timeline snapshots .ui only; the phrase chips live outside it.
    var btn = v.querySelector('.ctl');
    btn.addEventListener('click', function () { tl.start(); });
    if (reduce) btn.hidden = true;
    vigs.push([v, tl]);
  });
  // Each vignette plays once when it scrolls into view.
  if (reduce || !('IntersectionObserver' in window)) { vigs.forEach(function (p) { p[1].start(); }); }
  else {
    var io = new IntersectionObserver(function (es) {
      es.forEach(function (e) {
        if (!e.isIntersecting) return;
        vigs.forEach(function (p) { if (p[0] === e.target) p[1].start(); });
        io.unobserve(e.target);
      });
    }, { threshold: 0.6 });
    vigs.forEach(function (p) { io.observe(p[0]); });
  }

  /* ---------------- the course mark draws itself ---------------- */
  var mark = document.querySelector('.close .course');
  if (mark && !reduce && 'IntersectionObserver' in window) {
    mark.classList.add('armed');
    var mo = new IntersectionObserver(function (es) {
      if (es[0].isIntersecting) { mark.classList.add('run'); mo.disconnect(); }
    }, { threshold: 0.5 });
    mo.observe(mark);
  }
})();

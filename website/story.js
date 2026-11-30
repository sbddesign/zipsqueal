// The hero story (loops, with a small pause control) and the "Say what
// you'd click" examples (each plays while you point at it; on touch
// screens, the one nearest the middle of the screen plays). With reduced
// motion every step runs at once, so you see the end state.
(function () {
  var reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  // Steps are [delayBeforeMs, fn]. start() restores the original markup
  // and runs build() (which sets the start state and returns the steps).
  function Timeline(root, build, opts) {
    opts = opts || {};
    var snapshot = root.innerHTML, rootClass = root.className, steps, i, timer, left, startedAt;
    var state = 'idle'; // idle | running | paused | done
    var self = this;
    function load() { clearTimeout(timer); root.className = rootClass; root.innerHTML = snapshot; steps = build(root); i = 0; }
    this.reset = function () { load(); state = 'idle'; };
    this.start = function () {
      load(); state = 'running';
      if (reduce) { steps.forEach(function (s) { s[1](); }); state = 'done'; return; }
      next();
    };
    function next() {
      if (i >= steps.length) {
        state = 'done';
        if (opts.loopAfter != null) { left = opts.loopAfter; startedAt = Date.now(); timer = setTimeout(function () { self.start(); }, left); state = 'running'; i = Infinity; }
        return;
      }
      left = steps[i][0]; startedAt = Date.now();
      timer = setTimeout(fire, left);
    }
    function fire() { if (i === Infinity) return; steps[i][1](); i++; next(); }
    this.pause = function () { if (state !== 'running') return; state = 'paused'; clearTimeout(timer); left -= Date.now() - startedAt; };
    this.resume = function () {
      if (state !== 'paused') return; state = 'running'; startedAt = Date.now();
      timer = setTimeout(i === Infinity ? function () { self.start(); } : fire, Math.max(0, left));
    };
    this.state = function () { return state; };
  }

  function typing(set, text, ms) {
    var out = [], per = ms / text.length;
    for (var k = 1; k <= text.length; k++) (function (k) { out.push([per, function () { set(text.slice(0, k)); }]); })(k);
    return out;
  }

  /* ---------------- hero ---------------- */
  var story = document.getElementById('story');
  if (story) {
    var screen = story.querySelector('.screen');
    // Fit the 1280-wide desktop to the screen.
    function fit() { screen.style.setProperty('--s', (screen.clientWidth / 1280).toFixed(4)); }
    fit();
    if ('ResizeObserver' in window) new ResizeObserver(fit).observe(screen);

    var sub = story.querySelector('.subtitle');
    var dictated = 'Sam says the new build is out. What changed?';
    var hero = new Timeline(story.querySelector('.desk'), function (d) {
      var q = function (sel) { return d.querySelector(sel); };
      var voice = story.querySelector('.voice');
      var ro = q('.readout'), word = q('.word'), said = q('.said'), did = q('.did'), lineYou = q('.line.you'), lineZsq = q('.line.zsq');
      var field = q('[data-type="her-field"]');
      function front(name) {
        d.querySelectorAll('.win').forEach(function (w) { w.classList.toggle('front', w.dataset.win === name); });
        q('.mb-app').textContent = name.charAt(0).toUpperCase() + name.slice(1);
      }
      // The readout as the app shows it: listening has one untagged line;
      // a result has YOU (what was heard) and ZSQ (what happened).
      function listen(what) {
        ro.hidden = false; ro.dataset.state = 'listening'; word.textContent = 'LISTENING';
        lineYou.classList.add('untagged'); said.textContent = what + ': listening…'; lineZsq.hidden = true;
        pop(); sub.textContent = '';
      }
      function result(you, zsq) {
        ro.hidden = false; ro.dataset.state = 'done'; word.textContent = 'DONE';
        lineYou.classList.remove('untagged'); said.textContent = you; lineZsq.hidden = false; did.textContent = zsq;
        pop(); sub.textContent = '“' + you + '”';
      }
      function hide() { if (!reduce) ro.hidden = true; }
      function pop() { ro.classList.remove('pop'); void ro.offsetWidth; ro.classList.add('pop'); }
      function talk(on) { voice.classList.toggle('talking', on); }
      function show(key) { q('[data-reveal="' + key + '"]').classList.add('shown'); }
      function press(key) { var b = q('[data-press="' + key + '"]'); b.classList.add('pressed'); setTimeout(function () { b.classList.remove('pressed'); }, 260); }
      talk(false); sub.textContent = '';
      return [
        [1000, function () { show('sig-new'); q('[data-preview]').textContent = 'New zipsqueal build is up…'; }],
        [1600, function () { talk(true); listen('Command'); }],
        [1000, function () { talk(false); result('Hermes.', 'switch-to → Hermes: ok  (190 ms)'); front('hermes'); }],
        [1700, function () { talk(true); listen('Dictation'); field.classList.add('typing'); }]
      ].concat(typing(function (s) { field.textContent = s; }, dictated, 2800)).concat([
        [350, function () { talk(false); result(dictated, 'dictation: typed ' + dictated.length + ' characters  (940 ms)'); }],
        [1700, function () { talk(true); listen('Command'); }],
        [900, function () {
          talk(false); press('her-send'); field.textContent = ''; field.classList.remove('typing');
          result('Click send.', 'click → AXButton Send: ok  (170 ms)'); show('her-sent');
        }],
        [1500, function () { show('her-reply'); }],
        [1500, hide],
        [700, function () { talk(true); listen('Command'); }],
        [900, function () { talk(false); result('Obsidian.', 'switch-to → Obsidian: ok  (210 ms)'); front('obsidian'); }],
        [1700, function () { talk(true); listen('Command'); }],
        [1000, function () {
          talk(false); press('obs-link');
          result('Click release notes.', 'click → AXGroup Release notes: ok  (230 ms)');
          q('[data-file="ideas"]').classList.remove('on'); q('.rn').classList.add('on');
          q('[data-tab]').textContent = 'Release notes';
          q('[data-page="ideas"]').hidden = true; q('[data-page="release"]').hidden = false;
        }],
        [2600, hide]
      ]);
    }, { loopAfter: 2400 });

    var btn = story.querySelector('[data-ctl="story"]');
    btn.addEventListener('click', function () {
      if (hero.state() === 'paused') { hero.resume(); story.classList.remove('paused'); btn.setAttribute('aria-label', 'Pause animation'); btn.classList.remove('play'); }
      else { hero.pause(); story.classList.add('paused'); btn.setAttribute('aria-label', 'Play animation'); btn.classList.add('play'); }
    });
    if (reduce) btn.hidden = true;
    hero.start();
  }

  /* ---------------- examples ---------------- */
  function says(v, n) { v.querySelectorAll('.says q').forEach(function (e, k) { e.classList.toggle('now', k === n); e.classList.toggle('said', k < n); }); }
  var VIG = {
    focus: function (v) {
      var b = v.querySelectorAll('.ui span'), at = 0;
      function go(n) { b[at].classList.remove('focus'); at = n; b[at].classList.add('focus'); }
      b[0].classList.add('focus');
      return [[500, function () { says(v, 0); go(1); }], [1100, function () { says(v, 1); go(0); }],
              [1100, function () { says(v, 2); go(1); }], [180, function () { go(2); }], [180, function () { go(3); }],
              [900, function () { says(v, 3); }]];
    },
    click: function (v) {
      var btn = v.querySelector('[data-press]'), f = v.querySelector('.field');
      return [[500, function () { says(v, 0); btn.classList.add('pressed'); }],
              [300, function () { btn.classList.remove('pressed'); f.textContent = ''; f.classList.add('sent'); }],
              [700, function () { says(v, 1); }]];
    },
    numbers: function (v) {
      var t = v.querySelector('.ui');
      return [[500, function () { says(v, 0); t.classList.add('numbered'); }],
              [1200, function () { says(v, 1); t.children[3].classList.add('pressed'); }],
              [350, function () { t.classList.remove('numbered'); t.children[3].classList.remove('pressed'); t.children[3].classList.add('on'); }],
              [700, function () { says(v, 2); }]];
    },
    select: function (v) {
      var li = v.querySelectorAll('.ui span');
      li[0].classList.add('on');
      return [[500, function () { says(v, 0); li[1].classList.add('focus'); }],
              [1200, function () { says(v, 1); li[1].classList.add('pressed'); }],
              [300, function () { li[1].classList.remove('pressed', 'focus'); li[0].classList.remove('on'); li[1].classList.add('on'); }],
              [700, function () { says(v, 2); }]];
    },
    fields: function (v) {
      var f = v.querySelectorAll('.input');
      f[0].classList.add('caret');
      return [[500, function () { says(v, 0); f[0].classList.remove('caret'); f[1].classList.add('caret'); }],
              [1200, function () { says(v, 1); f[1].classList.remove('caret'); }],
              [700, function () { says(v, 2); }]];
    },
    dictate: function (v) {
      var t = v.querySelector('.typed'), q = v.querySelectorAll('.says q');
      t.classList.add('caret');
      return [[500, function () { says(v, 0); }]].concat(typing(function (s) { t.textContent = s; }, 'on my way', 500))
        .concat([[900, function () { says(v, 1); }]])
        .concat(typing(function (s) { t.textContent = 'on my way\n' + s; }, q[1].textContent, 1500))
        .concat([[700, function () { says(v, 2); t.classList.remove('caret'); }]]);
    },
    windows: function (v) {
      var w = function (n) { return v.querySelector('[data-w="' + n + '"]'); };
      return [[500, function () { says(v, 0); w('inbox').classList.add('closed'); }],
              [1200, function () { says(v, 1); w('inbox').classList.remove('top'); w('notes').classList.add('top'); }],
              [800, function () { says(v, 2); }]];
    },
    history: function (v) {
      var u = v.querySelector('.ui');
      return [[500, function () { says(v, 0); u.classList.add('open'); }],
              [1200, function () { says(v, 1); u.classList.add('copied'); }],
              [800, function () { says(v, 2); }]];
    }
  };

  var cards = [];
  document.querySelectorAll('.vig').forEach(function (v) {
    var tl = new Timeline(v.querySelector('.ui'), function () { says(v, -1); return VIG[v.dataset.vig](v); }, { loopAfter: 1400 });
    cards.push({ el: v, tl: tl });
  });
  if (reduce) { cards.forEach(function (c) { c.tl.start(); }); return; }
  cards.forEach(function (c) { c.tl.reset(); });

  var active = null;
  function activate(c) {
    if (active === c) return;
    if (active) { active.el.classList.remove('live'); active.tl.reset(); }
    active = c;
    if (c) { c.el.classList.add('live'); c.tl.start(); }
  }
  // Same query as the CSS that puts touch screens in one column.
  var canHover = !window.matchMedia('(hover: none), (pointer: coarse)').matches;
  cards.forEach(function (c) {
    c.el.addEventListener('mouseenter', function () { if (canHover) activate(c); });
    c.el.addEventListener('mouseleave', function () { if (canHover && active === c && document.activeElement !== c.el) activate(null); });
    c.el.addEventListener('focus', function () { activate(c); });
    c.el.addEventListener('blur', function () { if (active === c) activate(null); });
  });

  // Touch screens: the example nearest the middle of the screen plays.
  if (!canHover) {
    var ticking = false;
    function pick() {
      ticking = false;
      var mid = window.innerHeight / 2, best = null, bestD = Infinity;
      cards.forEach(function (c) {
        var r = c.el.getBoundingClientRect();
        if (r.bottom < 0 || r.top > window.innerHeight) return;
        var dd = Math.abs((r.top + r.bottom) / 2 - mid);
        if (dd < bestD) { bestD = dd; best = c; }
      });
      activate(best && bestD < window.innerHeight * 0.4 ? best : null);
    }
    window.addEventListener('scroll', function () { if (!ticking) { ticking = true; requestAnimationFrame(pick); } }, { passive: true });
    pick();
  }
})();

/* the course mark draws itself, once */
(function () {
  var mark = document.querySelector('.close .course');
  if (!mark || window.matchMedia('(prefers-reduced-motion: reduce)').matches || !('IntersectionObserver' in window)) return;
  mark.classList.add('armed');
  var mo = new IntersectionObserver(function (es) {
    if (es[0].isIntersecting) { mark.classList.add('run'); mo.disconnect(); }
  }, { threshold: 0.5 });
  mo.observe(mark);
})();

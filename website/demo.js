// Plays the hero's example session once, one readout at a time, the way the
// app shows them, then leaves all four cards up. Without JS, or with reduced
// motion, all four cards just show.
(function () {
  var list = document.querySelector('.demo');
  if (!list || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  var cards = Array.prototype.slice.call(list.children);
  var i = 0;
  list.classList.add('playing');
  function step() {
    cards.forEach(function (c, n) { c.classList.toggle('shown', n <= i); c.classList.toggle('latest', n === i); });
    if (++i < cards.length) setTimeout(step, 1300);
  }
  step();
})();

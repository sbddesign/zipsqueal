// Plays the hero's example session one readout at a time, the way the app
// shows them. Without JS, or with reduced motion, all four cards just show.
(function () {
  var list = document.querySelector('.demo');
  if (!list || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  var cards = Array.prototype.slice.call(list.children);
  var i = 0;
  list.classList.add('playing');
  function step() {
    cards.forEach(function (c, n) { c.classList.toggle('shown', n <= i); c.classList.toggle('latest', n === i); });
    i = (i + 1) % (cards.length + 1);
    setTimeout(step, i === 0 ? 2600 : 1500);
  }
  step();
})();

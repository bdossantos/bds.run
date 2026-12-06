(function () {
  'use strict';

  var filterBar = document.querySelector('.archive-filters');
  if (!filterBar) return;

  filterBar.hidden = false;

  var buttons = Array.prototype.slice.call(filterBar.querySelectorAll('[data-filter]'));
  var yearSections = Array.prototype.slice.call(document.querySelectorAll('.archive-year'));
  var yearLinks = Array.prototype.slice.call(document.querySelectorAll('[data-year-link]'));

  function applyFilter(filter) {
    buttons.forEach(function (btn) {
      var active = btn.getAttribute('data-filter') === filter;
      btn.setAttribute('aria-pressed', active ? 'true' : 'false');
      if (active) {
        btn.classList.remove('outline');
      } else {
        btn.classList.add('outline');
      }
    });

    var visibleYears = {};
    yearSections.forEach(function (section) {
      var items = Array.prototype.slice.call(section.querySelectorAll('li[data-category]'));
      var visibleCount = 0;

      items.forEach(function (item) {
        var matches = filter === 'all' || item.getAttribute('data-category') === filter;
        item.hidden = !matches;
        if (matches) visibleCount += 1;
      });

      section.hidden = visibleCount === 0;
      if (visibleCount > 0) {
        visibleYears[section.getAttribute('data-year')] = true;
      }
    });

    yearLinks.forEach(function (link) {
      var year = link.getAttribute('data-year-link');
      link.hidden = !visibleYears[year];
    });
  }

  buttons.forEach(function (btn) {
    btn.addEventListener('click', function () {
      applyFilter(btn.getAttribute('data-filter'));
    });
  });
})();

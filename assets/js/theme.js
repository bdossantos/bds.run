(function () {
  'use strict';

  var STORAGE_KEY = 'theme';
  var root = document.documentElement;
  var button = document.getElementById('theme-toggle');
  var icon = document.getElementById('theme-toggle-icon');
  var mediaQuery = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;

  function getSavedTheme() {
    try {
      var saved = localStorage.getItem(STORAGE_KEY);
      return saved === 'light' || saved === 'dark' ? saved : null;
    } catch (e) {
      return null;
    }
  }

  function getEffectiveTheme() {
    var explicit = root.getAttribute('data-theme');
    if (explicit === 'light' || explicit === 'dark') {
      return explicit;
    }
    return mediaQuery && mediaQuery.matches ? 'dark' : 'light';
  }

  function updateButton() {
    if (!button || !icon) return;
    var current = getEffectiveTheme();
    var nextLabel = current === 'dark' ? 'Passer en thème clair' : 'Passer en thème sombre';
    button.setAttribute('aria-label', nextLabel);
    button.setAttribute('title', nextLabel);
    icon.textContent = current === 'dark' ? '☀' : '☾';
  }

  function notifyThemeChange() {
    window.dispatchEvent(new CustomEvent('themechange', {
      detail: { theme: getEffectiveTheme() }
    }));
  }

  if (button) {
    button.addEventListener('click', function () {
      var next = getEffectiveTheme() === 'dark' ? 'light' : 'dark';
      root.setAttribute('data-theme', next);
      try {
        localStorage.setItem(STORAGE_KEY, next);
      } catch (e) {}
      updateButton();
      notifyThemeChange();
    });
  }

  if (mediaQuery && mediaQuery.addEventListener) {
    mediaQuery.addEventListener('change', function () {
      if (!getSavedTheme()) {
        updateButton();
        notifyThemeChange();
      }
    });
  }

  updateButton();
})();

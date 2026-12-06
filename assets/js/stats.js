(function () {
  'use strict';

  var payloadEl = document.getElementById('stats-payload');
  if (!payloadEl) return;

  var data;
  try {
    data = JSON.parse(payloadEl.textContent);
  } catch (e) {
    return;
  }

  var chartInstances = [];

  function getThemeColors() {
    var styles = getComputedStyle(document.documentElement);
    return {
      text: styles.getPropertyValue('--pico-color').trim() || '#333',
      grid: styles.getPropertyValue('--pico-muted-border-color').trim() || '#e0e0e0'
    };
  }

  function applyChartThemeDefaults() {
    if (!window.Chart) return;
    var colors = getThemeColors();
    Chart.defaults.color = colors.text;
    Chart.defaults.borderColor = colors.grid;
  }

  function refreshChartThemes() {
    if (!window.Chart) return;
    var colors = getThemeColors();
    Chart.defaults.color = colors.text;
    Chart.defaults.borderColor = colors.grid;

    chartInstances.forEach(function (chart) {
      if (chart.options && chart.options.plugins && chart.options.plugins.legend && chart.options.plugins.legend.labels) {
        chart.options.plugins.legend.labels.color = colors.text;
      }
      if (chart.options && chart.options.scales) {
        Object.keys(chart.options.scales).forEach(function (axisKey) {
          var axis = chart.options.scales[axisKey];
          if (axis.ticks) axis.ticks.color = colors.text;
          if (axis.title) axis.title.color = colors.text;
          if (axis.grid) axis.grid.color = colors.grid;
        });
      }
      chart.update('none');
    });
  }

  applyChartThemeDefaults();
  window.addEventListener('themechange', refreshChartThemes);

  function parseLocalDate(isoDate) {
    if (!isoDate || typeof isoDate !== 'string') return null;
    var parts = isoDate.split('-');
    if (parts.length !== 3) return null;
    var date = new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]));
    return isNaN(date.getTime()) ? null : date;
  }

  function localDateKey(date) {
    var year = date.getFullYear();
    var month = String(date.getMonth() + 1).padStart(2, '0');
    var day = String(date.getDate()).padStart(2, '0');
    return year + '-' + month + '-' + day;
  }

  function formatFrenchDate(date) {
    var day = String(date.getDate()).padStart(2, '0');
    var month = String(date.getMonth() + 1).padStart(2, '0');
    return day + '/' + month + '/' + date.getFullYear();
  }

  function renderRelativeLastActivity() {
    var el = document.getElementById('last-activity-relative');
    if (!el) return;
    var latest = parseLocalDate(el.getAttribute('data-latest-date') || data.latestDate);
    if (!latest) return;

    var today = new Date();
    today.setHours(0, 0, 0, 0);
    var diffDays = Math.floor((today - latest) / 86400000);
    var formatted = formatFrenchDate(latest);

    if (diffDays <= 0) {
      el.textContent = "Dernière activité aujourd'hui (" + formatted + ')';
    } else if (diffDays === 1) {
      el.textContent = 'Dernière activité hier (' + formatted + ')';
    } else {
      el.textContent = 'Dernière activité il y a ' + diffDays + ' jours (' + formatted + ')';
    }
  }

  function whenVisible(el, callback) {
    if (!el) return;
    if (!('IntersectionObserver' in window)) {
      callback();
      return;
    }
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) {
          observer.unobserve(entry.target);
          callback();
        }
      });
    }, { rootMargin: '200px' });
    observer.observe(el);
  }

  function renderYearlyChart() {
    var el = document.getElementById('yearlyChart');
    if (!el || !window.Chart) return;
    applyChartThemeDefaults();
    var years = (data.yearlyStats || []).slice().reverse();
    var yearlyLabels = years.map(function (y) { return String(y.year); });
    var yearlyDistance = years.map(function (y) { return Math.round(y.distance / 1000); });
    var yearlyCount = years.map(function (y) { return y.count; });

    chartInstances.push(new Chart(el, {
      type: 'bar',
      data: {
        labels: yearlyLabels,
        datasets: [
          {
            label: 'Distance (km)',
            data: yearlyDistance,
            backgroundColor: 'rgba(16, 149, 193, 0.7)',
            borderColor: 'rgba(16, 149, 193, 1)',
            borderWidth: 1,
            yAxisID: 'y',
            order: 2
          },
          {
            label: 'Activités',
            data: yearlyCount,
            type: 'line',
            borderColor: 'rgba(255, 107, 53, 1)',
            backgroundColor: 'rgba(255, 107, 53, 0.1)',
            borderWidth: 2,
            pointRadius: 3,
            fill: false,
            yAxisID: 'y1',
            order: 1
          }
        ]
      },
      options: {
        responsive: true,
        interaction: { mode: 'index', intersect: false },
        plugins: { legend: { position: 'top' } },
        scales: {
          y: { type: 'linear', position: 'left', title: { display: true, text: 'Distance (km)' }, beginAtZero: true },
          y1: { type: 'linear', position: 'right', title: { display: true, text: 'Activités' }, beginAtZero: true, grid: { drawOnChartArea: false } }
        }
      }
    }));
  }

  function renderPieChart() {
    var el = document.getElementById('activityPieChart');
    if (!el || !window.Chart) return;
    applyChartThemeDefaults();
    var types = Object.keys(data.activityTypeDetails || {}).filter(function (key) {
      return data.activityTypeDetails[key].count > 10;
    });
    var pieLabels = types;
    var pieData = types.map(function (key) { return data.activityTypeDetails[key].count; });
    var pieColors = [
      'rgba(16, 149, 193, 0.8)',
      'rgba(255, 107, 53, 0.8)',
      'rgba(76, 175, 80, 0.8)',
      'rgba(156, 39, 176, 0.8)',
      'rgba(255, 193, 7, 0.8)',
      'rgba(0, 188, 212, 0.8)',
      'rgba(244, 67, 54, 0.8)',
      'rgba(63, 81, 181, 0.8)',
      'rgba(139, 195, 74, 0.8)',
      'rgba(255, 152, 0, 0.8)',
      'rgba(121, 85, 72, 0.8)',
      'rgba(233, 30, 99, 0.8)',
      'rgba(96, 125, 139, 0.8)',
      'rgba(205, 220, 57, 0.8)',
      'rgba(158, 158, 158, 0.8)'
    ];

    chartInstances.push(new Chart(el, {
      type: 'doughnut',
      data: {
        labels: pieLabels,
        datasets: [{
          data: pieData,
          backgroundColor: pieColors.slice(0, pieLabels.length),
          borderWidth: 1
        }]
      },
      options: {
        responsive: true,
        plugins: {
          legend: { position: 'bottom', labels: { boxWidth: 12, padding: 8, font: { size: 11 } } }
        }
      }
    }));
  }

  function renderMonthlyChart() {
    var el = document.getElementById('monthlyChart');
    if (!el || !window.Chart) return;
    applyChartThemeDefaults();
    var monthlyTrends = data.monthlyTrends || {};
    var months = Object.keys(monthlyTrends).map(function (key) {
      return [key, monthlyTrends[key]];
    }).reverse();
    var monthlyLabels = months.map(function (m) { return m[0]; });
    var monthlyDistance = months.map(function (m) { return Math.round((m[1].total_distance / 1000) * 10) / 10; });
    var monthlyElevation = months.map(function (m) { return Math.round(m[1].total_elevation_gain); });

    chartInstances.push(new Chart(el, {
      type: 'line',
      data: {
        labels: monthlyLabels,
        datasets: [
          {
            label: 'Distance (km)',
            data: monthlyDistance,
            borderColor: 'rgba(16, 149, 193, 1)',
            backgroundColor: 'rgba(16, 149, 193, 0.1)',
            borderWidth: 2,
            fill: true,
            tension: 0.3,
            yAxisID: 'y'
          },
          {
            label: 'Dénivelé (m)',
            data: monthlyElevation,
            borderColor: 'rgba(76, 175, 80, 1)',
            backgroundColor: 'rgba(76, 175, 80, 0.1)',
            borderWidth: 2,
            fill: false,
            tension: 0.3,
            yAxisID: 'y1'
          }
        ]
      },
      options: {
        responsive: true,
        interaction: { mode: 'index', intersect: false },
        plugins: { legend: { position: 'top' } },
        scales: {
          y: { type: 'linear', position: 'left', title: { display: true, text: 'Distance (km)' }, beginAtZero: true },
          y1: { type: 'linear', position: 'right', title: { display: true, text: 'Dénivelé (m)' }, beginAtZero: true, grid: { drawOnChartArea: false } }
        }
      }
    }));
  }

  function renderHeatmap() {
    var heatmapEl = document.getElementById('heatmap');
    if (!heatmapEl) return;
    var dailyCounts = data.dailyCounts || {};

    // Anchor the 365-day window on the latest recorded activity date so there
    // are no misleading blank columns between monthly CSV exports.
    var endDate = parseLocalDate(data.latestDate) || new Date();
    endDate.setHours(0, 0, 0, 0);

    var startDate = new Date(endDate);
    startDate.setDate(startDate.getDate() - 364);
    var dayOfWeek = startDate.getDay();
    var mondayOffset = dayOfWeek === 0 ? -6 : 1 - dayOfWeek;
    startDate.setDate(startDate.getDate() + mondayOffset);

    var scrollContainer = document.createElement('div');
    scrollContainer.className = 'heatmap-scroll';

    var monthsRow = document.createElement('div');
    monthsRow.className = 'heatmap-months';

    var wrapper = document.createElement('div');
    wrapper.className = 'heatmap-wrapper';

    var weekDays = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
    var monthNames = ['Jan', 'Fév', 'Mar', 'Avr', 'Mai', 'Juin', 'Juil', 'Aoû', 'Sep', 'Oct', 'Nov', 'Déc'];

    var dayLabels = document.createElement('div');
    dayLabels.className = 'heatmap-day-labels';
    for (var wd = 0; wd < 7; wd++) {
      var dayLabel = document.createElement('div');
      dayLabel.className = 'heatmap-day-label';
      dayLabel.textContent = wd % 2 === 0 ? weekDays[wd] : '';
      dayLabels.appendChild(dayLabel);
    }
    wrapper.appendChild(dayLabels);

    var current = new Date(startDate);
    var lastLabeledMonth = -1;
    var weekIndex = 0;

    while (current <= endDate) {
      var weekStart = new Date(current);
      var weekMonth = weekStart.getMonth();
      var monthSlot = document.createElement('div');
      monthSlot.className = 'heatmap-month-slot';
      if (weekMonth !== lastLabeledMonth && (weekIndex > 0 || weekStart.getDate() <= 7)) {
        monthSlot.textContent = monthNames[weekMonth];
        lastLabeledMonth = weekMonth;
      }
      monthsRow.appendChild(monthSlot);

      var week = document.createElement('div');
      week.className = 'heatmap-week';
      for (var d = 0; d < 7; d++) {
        var cell = document.createElement('div');
        cell.className = 'heatmap-cell';
        if (current > endDate) {
          cell.classList.add('heatmap-cell-empty');
        } else {
          var key = localDateKey(current);
          var count = dailyCounts[key] || 0;
          var level;
          if (count === 0) level = 0;
          else if (count === 1) level = 1;
          else if (count === 2) level = 2;
          else if (count <= 4) level = 3;
          else level = 4;
          cell.classList.add('heatmap-level-' + level);
          cell.title = formatFrenchDate(current) + ' : ' + count + (count > 1 ? ' activités' : ' activité');
        }
        week.appendChild(cell);
        current.setDate(current.getDate() + 1);
      }
      wrapper.appendChild(week);
      weekIndex += 1;
    }

    scrollContainer.appendChild(monthsRow);
    scrollContainer.appendChild(wrapper);

    var legend = document.createElement('div');
    legend.className = 'heatmap-legend';
    var less = document.createElement('small');
    less.textContent = 'Moins';
    legend.appendChild(less);
    for (var lvl = 0; lvl <= 4; lvl++) {
      var swatch = document.createElement('span');
      swatch.className = 'heatmap-cell heatmap-level-' + lvl;
      legend.appendChild(swatch);
    }
    var more = document.createElement('small');
    more.textContent = 'Plus';
    legend.appendChild(more);

    heatmapEl.replaceChildren(scrollContainer, legend);
  }

  // Above (or near) the fold: render immediately.
  renderRelativeLastActivity();
  renderHeatmap();

  // Below the fold: defer until each chart is about to enter the viewport.
  whenVisible(document.getElementById('yearlyChart'), renderYearlyChart);
  whenVisible(document.getElementById('activityPieChart'), renderPieChart);
  whenVisible(document.getElementById('monthlyChart'), renderMonthlyChart);
})();

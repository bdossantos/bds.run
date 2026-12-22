(function () {
  'use strict';

  var OSM_TILES = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  var TILE_ATTR = '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>';

  function getPrimaryColor() {
    return getComputedStyle(document.documentElement).getPropertyValue('--pico-primary').trim() || '#1095c1';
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

  function buildPopupContent(props) {
    var container = document.createElement('div');

    var title = document.createElement('strong');
    if (props['URL']) {
      var link = document.createElement('a');
      link.href = props['URL'];
      link.textContent = props['Race name'] || '';
      title.appendChild(link);
    } else {
      title.textContent = props['Race name'] || '';
    }
    container.appendChild(title);

    if (props['Date']) {
      container.appendChild(document.createElement('br'));
      var dateText = document.createTextNode(String(props['Date']).split(' ')[0]);
      container.appendChild(dateText);
    }

    var metrics = [];
    if (props['Distance (km)']) {
      metrics.push(props['Distance (km)'] + ' km');
    }
    if (props['Total elevation gain (m)']) {
      metrics.push('D+ ' + props['Total elevation gain (m)'] + ' m');
    }
    if (metrics.length > 0) {
      container.appendChild(document.createElement('br'));
      container.appendChild(document.createTextNode(metrics.join(' · ')));
    }

    return container;
  }

  function initMap(mapEl) {
    if (!window.L) return;

    var payloadId = mapEl.getAttribute('data-race-map');
    var payloadEl = payloadId ? document.getElementById(payloadId) : null;
    if (!payloadEl) return;

    var parsed;
    try {
      parsed = JSON.parse(payloadEl.textContent);
    } catch (e) {
      return;
    }

    var racesData = parsed && parsed.type === 'FeatureCollection' ? parsed : parsed && parsed.races;
    if (!racesData || !racesData.features) return;

    var map = L.map(mapEl).setView([46.5, 2.5], 4);
    L.tileLayer(OSM_TILES, {
      attribution: TILE_ATTR,
      maxZoom: 19
    }).addTo(map);

    var bounds = [];
    var markers = [];
    var distances = racesData.features
      .map(function (f) { return (f.properties && f.properties['Distance (km)']) || 0; })
      .filter(function (d) { return d > 0; });
    var maxDist = distances.length > 0 ? Math.max.apply(null, distances) : 100;
    var fillColor = getPrimaryColor();

    racesData.features.forEach(function (feature) {
      var coords = feature.geometry && feature.geometry.coordinates;
      if (!coords || coords[0] === null || coords[1] === null) return;

      var lat = coords[1];
      var lng = coords[0];
      var props = feature.properties || {};
      var dist = props['Distance (km)'] || 0;
      var radius = 5 + (dist / maxDist) * 15;

      var marker = L.circleMarker([lat, lng], {
        radius: radius,
        fillColor: fillColor,
        color: '#fff',
        weight: 2,
        opacity: 1,
        fillOpacity: 0.85
      }).addTo(map)
        .bindPopup(buildPopupContent(props))
        .bindTooltip(props['Race name'] || '', { direction: 'top', offset: [0, -radius] });

      markers.push(marker);
      bounds.push([lat, lng]);
    });

    if (bounds.length > 0) {
      map.fitBounds(bounds, { padding: [30, 30] });
    }

    window.addEventListener('themechange', function () {
      var updatedColor = getPrimaryColor();
      markers.forEach(function (marker) {
        marker.setStyle({ fillColor: updatedColor });
      });
    });
  }

  var mapElements = Array.prototype.slice.call(document.querySelectorAll('[data-race-map]'));
  mapElements.forEach(function (el) {
    whenVisible(el, function () {
      initMap(el);
    });
  });
})();

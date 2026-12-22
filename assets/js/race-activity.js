(function () {
  'use strict';

  var OSM_TILES = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  var OSM_ATTR = '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>';
  var TOPO_TILES = 'https://{s}.tile.opentopomap.org/{z}/{x}/{y}.png';
  var TOPO_ATTR = '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>, <a href="https://opentopomap.org">OpenTopoMap</a>';
  var CYCLOSM_TILES = 'https://{s}.tile-cyclosm.openstreetmap.fr/cyclosm/{z}/{x}/{y}.png';
  var CYCLOSM_ATTR = '<a href="https://www.cyclosm.org">CyclOSM</a> | &copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>';

  function isDarkTheme() {
    var explicit = document.documentElement.getAttribute('data-theme');
    if (explicit === 'dark') return true;
    if (explicit === 'light') return false;
    return !!(window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
  }

  function getPrimaryColor() {
    return getComputedStyle(document.documentElement).getPropertyValue('--pico-primary').trim() || '#1095c1';
  }

  function formatPace(seconds) {
    if (!seconds || seconds <= 0) return null;
    var total = Math.round(seconds);
    var m = Math.floor(total / 60);
    var s = total % 60;
    return m + "'" + (s < 10 ? '0' : '') + s + '/km';
  }

  function formatFrenchNumber(num, decimals) {
    if (num === null || num === undefined || isNaN(num)) return '';
    return Number(num).toFixed(decimals || 0).replace('.', ',');
  }

  function escapeXml(str) {
    return String(str || '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&apos;');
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
    }, { rootMargin: '250px' });
    observer.observe(el);
  }

  function buildGpxXml(data) {
    var lines = [
      '<?xml version="1.0" encoding="UTF-8"?>',
      '<gpx version="1.1" creator="bds.run" xmlns="http://www.topografix.com/GPX/1/1">',
      '  <metadata>',
      '    <name>' + escapeXml(data.title || data.slug) + '</name>'
    ];
    if (data.date) {
      lines.push('    <time>' + escapeXml(data.date) + 'T00:00:00Z</time>');
    }
    lines.push('  </metadata>');
    lines.push('  <trk>');
    lines.push('    <name>' + escapeXml(data.title || data.slug) + '</name>');

    (data.segments || []).forEach(function (segment) {
      if (!segment || segment.length === 0) return;
      lines.push('    <trkseg>');
      segment.forEach(function (pt) {
        var lat = pt[0];
        var lon = pt[1];
        var ele = pt[2];
        if (ele !== null && ele !== undefined) {
          lines.push('      <trkpt lat="' + lat + '" lon="' + lon + '"><ele>' + ele + '</ele></trkpt>');
        } else {
          lines.push('      <trkpt lat="' + lat + '" lon="' + lon + '" />');
        }
      });
      lines.push('    </trkseg>');
    });

    lines.push('  </trk>');
    lines.push('</gpx>');
    return lines.join('\n') + '\n';
  }

  function triggerGpxDownload(data) {
    var xml = buildGpxXml(data);
    var blob = new Blob([xml], { type: 'application/gpx+xml;charset=utf-8' });
    var url = URL.createObjectURL(blob);
    var a = document.createElement('a');
    a.href = url;
    a.download = (data.slug || 'race') + '.gpx';
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
    setTimeout(function () {
      URL.revokeObjectURL(url);
    }, 1000);
  }

  function createSvgEl(tag, attrs) {
    var el = document.createElementNS('http://www.w3.org/2000/svg', tag);
    if (attrs) {
      Object.keys(attrs).forEach(function (key) {
        el.setAttribute(key, String(attrs[key]));
      });
    }
    return el;
  }

  function findClosestProfileIndex(profile, lat, lng) {
    var bestIdx = 0;
    var bestDist = Infinity;
    for (var i = 0; i < profile.length; i++) {
      var dLat = profile[i][4] - lat;
      var dLng = profile[i][5] - lng;
      var d = (dLat * dLat) + (dLng * dLng);
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  function computeSlopePct(profile, idx) {
    var lo = Math.max(0, idx - 1);
    var hi = Math.min(profile.length - 1, idx + 1);
    if (lo === hi) return null;
    var e0 = profile[lo][1];
    var e1 = profile[hi][1];
    if (e0 === null || e0 === undefined || e1 === null || e1 === undefined) return null;
    var dMeters = (profile[hi][0] - profile[lo][0]) * 1000;
    if (dMeters < 5) return null;
    return ((e1 - e0) / dMeters) * 100;
  }

  function buildElevationChart(container, readoutEl, hrToggleBtn, data, onSelectPoint) {
    var profile = data.profile || [];
    var elePoints = profile.filter(function (p) { return p[1] !== null && p[1] !== undefined; });
    if (!container || elePoints.length < 2) return null;

    var W = 800;
    var H = 190;
    var padL = 48;
    var padR = 16;
    var padT = 14;
    var padB = 28;
    var plotW = W - padL - padR;
    var plotH = H - padT - padB;

    var maxDist = profile[profile.length - 1][0] || 1;
    var eles = elePoints.map(function (p) { return p[1]; });
    var rawMinEle = Math.min.apply(null, eles);
    var rawMaxEle = Math.max.apply(null, eles);
    var eleSpan = Math.max(rawMaxEle - rawMinEle, 20);
    var minEle = Math.floor((rawMinEle - eleSpan * 0.08) / 10) * 10;
    var maxEle = Math.ceil((rawMaxEle + eleSpan * 0.08) / 10) * 10;
    if (maxEle <= minEle) maxEle = minEle + 20;

    var hrs = profile.map(function (p) { return p[2]; }).filter(function (v) { return v !== null && v !== undefined; });
    var hasHr = hrs.length >= 2;
    var minHr = hasHr ? Math.min.apply(null, hrs) - 5 : 0;
    var maxHr = hasHr ? Math.max.apply(null, hrs) + 5 : 200;
    if (maxHr <= minHr) maxHr = minHr + 20;

    function xFor(dist) {
      return padL + (dist / maxDist) * plotW;
    }

    function yForEle(ele) {
      return padT + plotH - ((ele - minEle) / (maxEle - minEle)) * plotH;
    }

    function yForHr(hr) {
      return padT + plotH - ((hr - minHr) / (maxHr - minHr)) * plotH;
    }

    var gradId = 'race-ele-grad-' + (data.slug || Math.random().toString(36).slice(2));
    var svg = createSvgEl('svg', {
      class: 'race-elevation-svg',
      viewBox: '0 0 ' + W + ' ' + H,
      preserveAspectRatio: 'xMidYMid meet'
    });

    var defs = createSvgEl('defs');
    var grad = createSvgEl('linearGradient', { id: gradId, x1: '0', y1: '0', x2: '0', y2: '1' });
    grad.appendChild(createSvgEl('stop', { offset: '0%', class: 'race-ele-grad-top' }));
    grad.appendChild(createSvgEl('stop', { offset: '100%', class: 'race-ele-grad-bottom' }));
    defs.appendChild(grad);
    svg.appendChild(defs);

    // Horizontal elevation gridlines
    var yTicks = 4;
    for (var yt = 0; yt <= yTicks; yt++) {
      var val = minEle + ((maxEle - minEle) * yt) / yTicks;
      var yPos = yForEle(val);
      svg.appendChild(createSvgEl('line', {
        x1: padL, y1: yPos.toFixed(1), x2: W - padR, y2: yPos.toFixed(1),
        class: 'race-ele-grid'
      }));
      var yLabel = createSvgEl('text', {
        x: padL - 6, y: (yPos + 4).toFixed(1),
        'text-anchor': 'end',
        class: 'race-ele-axis-label'
      });
      yLabel.textContent = Math.round(val) + ' m';
      svg.appendChild(yLabel);
    }

    // Distance X-axis ticks
    var xTickCount = maxDist <= 5 ? 5 : 6;
    for (var xt = 0; xt <= xTickCount; xt++) {
      var dVal = (maxDist * xt) / xTickCount;
      var xPos = xFor(dVal);
      var xLabel = createSvgEl('text', {
        x: xPos.toFixed(1), y: H - 6,
        'text-anchor': xt === 0 ? 'start' : (xt === xTickCount ? 'end' : 'middle'),
        class: 'race-ele-axis-label'
      });
      xLabel.textContent = (maxDist < 10 ? formatFrenchNumber(dVal, 1) : Math.round(dVal)) + ' km';
      svg.appendChild(xLabel);
    }

    // Elevation area & stroke paths
    var lineCmds = [];
    var firstX = null;
    var lastX = null;
    profile.forEach(function (pt) {
      if (pt[1] === null || pt[1] === undefined) return;
      var px = xFor(pt[0]);
      var py = yForEle(pt[1]);
      if (firstX === null) firstX = px;
      lastX = px;
      lineCmds.push((lineCmds.length === 0 ? 'M' : 'L') + px.toFixed(1) + ',' + py.toFixed(1));
    });

    if (lineCmds.length >= 2) {
      var bottomY = (padT + plotH).toFixed(1);
      var areaPath = lineCmds.join(' ') + ' L' + lastX.toFixed(1) + ',' + bottomY + ' L' + firstX.toFixed(1) + ',' + bottomY + ' Z';
      svg.appendChild(createSvgEl('path', { d: areaPath, fill: 'url(#' + gradId + ')' }));
      svg.appendChild(createSvgEl('path', { d: lineCmds.join(' '), class: 'race-ele-line', fill: 'none' }));
    }

    // Optional HR overlay path (hidden by default until toggled)
    var hrPathEl = null;
    if (hasHr) {
      var hrCmds = [];
      profile.forEach(function (pt) {
        if (pt[2] === null || pt[2] === undefined) return;
        var px = xFor(pt[0]);
        var py = yForHr(pt[2]);
        hrCmds.push((hrCmds.length === 0 ? 'M' : 'L') + px.toFixed(1) + ',' + py.toFixed(1));
      });
      if (hrCmds.length >= 2) {
        hrPathEl = createSvgEl('path', {
          d: hrCmds.join(' '),
          class: 'race-hr-line',
          fill: 'none',
          style: 'display:none'
        });
        svg.appendChild(hrPathEl);
      }
    }

    // Hover crosshair & dots
    var crosshair = createSvgEl('line', {
      x1: padL, y1: padT, x2: padL, y2: padT + plotH,
      class: 'race-ele-crosshair',
      style: 'display:none'
    });
    var eleDot = createSvgEl('circle', {
      cx: padL, cy: padT, r: 4.5,
      class: 'race-ele-dot',
      style: 'display:none'
    });
    var hrDot = createSvgEl('circle', {
      cx: padL, cy: padT, r: 3.5,
      class: 'race-hr-dot',
      style: 'display:none'
    });
    svg.appendChild(crosshair);
    svg.appendChild(eleDot);
    svg.appendChild(hrDot);

    var hrVisible = false;
    if (hrToggleBtn && hrPathEl) {
      hrToggleBtn.addEventListener('click', function () {
        hrVisible = !hrVisible;
        hrToggleBtn.setAttribute('aria-pressed', hrVisible ? 'true' : 'false');
        hrPathEl.style.display = hrVisible ? '' : 'none';
        if (!hrVisible) hrDot.style.display = 'none';
      });
    } else if (hrToggleBtn) {
      hrToggleBtn.style.display = 'none';
    }

    var defaultReadout = "Survolez le profil ou le tracé pour inspecter l'altitude et l'allure";

    function highlightIndex(idx, notifyMap) {
      if (idx === null || idx === undefined || idx < 0 || idx >= profile.length) {
        crosshair.style.display = 'none';
        eleDot.style.display = 'none';
        hrDot.style.display = 'none';
        if (readoutEl) {
          readoutEl.textContent = '';
          var hint = document.createElement('small');
          hint.className = 'secondary';
          hint.textContent = defaultReadout;
          readoutEl.appendChild(hint);
        }
        if (notifyMap && onSelectPoint) onSelectPoint(null);
        return;
      }

      var pt = profile[idx];
      var px = xFor(pt[0]);
      crosshair.setAttribute('x1', px.toFixed(1));
      crosshair.setAttribute('x2', px.toFixed(1));
      crosshair.style.display = '';

      if (pt[1] !== null && pt[1] !== undefined) {
        eleDot.setAttribute('cx', px.toFixed(1));
        eleDot.setAttribute('cy', yForEle(pt[1]).toFixed(1));
        eleDot.style.display = '';
      } else {
        eleDot.style.display = 'none';
      }

      if (hrVisible && pt[2] !== null && pt[2] !== undefined) {
        hrDot.setAttribute('cx', px.toFixed(1));
        hrDot.setAttribute('cy', yForHr(pt[2]).toFixed(1));
        hrDot.style.display = '';
      } else {
        hrDot.style.display = 'none';
      }

      if (readoutEl) {
        var parts = [formatFrenchNumber(pt[0], 1) + ' km'];
        if (pt[1] !== null && pt[1] !== undefined) {
          parts.push(Math.round(pt[1]) + ' m');
        }
        var slope = computeSlopePct(profile, idx);
        if (slope !== null) {
          parts.push((slope >= 0 ? '+' : '') + formatFrenchNumber(slope, 1) + ' %');
        }
        var paceStr = formatPace(pt[3]);
        if (paceStr) parts.push(paceStr);
        if (pt[2] !== null && pt[2] !== undefined) {
          parts.push(pt[2] + ' bpm');
        }

        readoutEl.textContent = '';
        var strong = document.createElement('small');
        strong.className = 'race-readout-values';
        strong.textContent = parts.join(' · ');
        readoutEl.appendChild(strong);
      }

      if (notifyMap && onSelectPoint) {
        onSelectPoint(pt);
      }
    }

    function indexFromClientX(clientX) {
      var rect = svg.getBoundingClientRect();
      if (!rect.width) return 0;
      var svgX = ((clientX - rect.left) / rect.width) * W;
      var ratio = Math.max(0, Math.min(1, (svgX - padL) / plotW));
      var targetDist = ratio * maxDist;

      var lo = 0;
      var hi = profile.length - 1;
      while (lo < hi) {
        var mid = (lo + hi) >> 1;
        if (profile[mid][0] < targetDist) lo = mid + 1;
        else hi = mid;
      }
      if (lo > 0 && Math.abs(profile[lo - 1][0] - targetDist) < Math.abs(profile[lo][0] - targetDist)) {
        return lo - 1;
      }
      return lo;
    }

    var hitRect = createSvgEl('rect', {
      x: padL, y: padT, width: plotW, height: plotH,
      fill: 'transparent',
      class: 'race-ele-hitarea'
    });

    hitRect.addEventListener('pointermove', function (ev) {
      highlightIndex(indexFromClientX(ev.clientX), true);
    });
    hitRect.addEventListener('pointerleave', function () {
      highlightIndex(null, true);
    });
    hitRect.addEventListener('touchmove', function (ev) {
      if (ev.touches && ev.touches.length > 0) {
        highlightIndex(indexFromClientX(ev.touches[0].clientX), true);
      }
    }, { passive: true });
    hitRect.addEventListener('touchend', function () {
      highlightIndex(null, true);
    });

    svg.appendChild(hitRect);
    container.replaceChildren(svg);

    return {
      highlightIndex: highlightIndex
    };
  }

  function initRaceActivity(section) {
    if (!window.L) return;

    var trackUrl = section.getAttribute('data-track-url');
    if (!trackUrl) return;

    var mapEl = section.querySelector('.race-track-map');
    var eleEl = section.querySelector('.race-elevation');
    var readoutEl = section.querySelector('.race-elevation-readout');
    var hrToggleBtn = section.querySelector('[data-hr-toggle]');
    var gpxBtn = section.querySelector('[data-gpx-download]');

    fetch(trackUrl)
      .then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status);
        return res.json();
      })
      .then(function (data) {
        if (!data || !data.segments || data.segments.length === 0) return;

        if (gpxBtn) {
          gpxBtn.disabled = false;
          gpxBtn.addEventListener('click', function () {
            triggerGpxDownload(data);
          });
        }

        if (!mapEl) return;

        var defaultLayerName = section.getAttribute('data-default-layer') === 'plan' ? 'Plan' : 'Relief';
        var map = L.map(mapEl, { scrollWheelZoom: false });
        var standardLayer = L.tileLayer(OSM_TILES, {
          attribution: OSM_ATTR,
          maxZoom: 19
        });

        var topoLayer = L.tileLayer(TOPO_TILES, {
          attribution: TOPO_ATTR,
          maxZoom: 17
        });

        var outdoorLayer = L.tileLayer(CYCLOSM_TILES, {
          attribution: CYCLOSM_ATTR,
          maxZoom: 20
        });

        if (defaultLayerName === 'Plan') {
          standardLayer.addTo(map);
        } else {
          topoLayer.addTo(map);
          mapEl.classList.add('race-map-natural-tiles');
        }

        L.control.layers(
          { 'Relief': topoLayer, 'Plan': standardLayer, 'Outdoor': outdoorLayer },
          null,
          { position: 'topright', collapsed: true }
        ).addTo(map);

        map.on('baselayerchange', function (ev) {
          mapEl.classList.toggle('race-map-natural-tiles', ev.name !== 'Plan');
        });

        var primaryColor = getPrimaryColor();
        var routeLines = [];
        var haloLines = [];
        var gapLines = [];
        var prevSegLast = null;

        data.segments.forEach(function (segment) {
          if (!segment || segment.length < 2) return;
          var latlngs = segment.map(function (pt) { return [pt[0], pt[1]]; });

          if (prevSegLast) {
            var gap = L.polyline([prevSegLast, latlngs[0]], {
              color: primaryColor,
              weight: 2.5,
              opacity: 0.65,
              dashArray: '6, 8'
            }).addTo(map).bindTooltip('Interruption montre', { sticky: true });
            gapLines.push(gap);
          }

          var halo = L.polyline(latlngs, {
            color: isDarkTheme() ? '#13171f' : '#ffffff',
            weight: 6,
            opacity: 0.75,
            interactive: false
          }).addTo(map);
          haloLines.push(halo);

          var line = L.polyline(latlngs, {
            color: primaryColor,
            weight: 3.5,
            opacity: 0.95
          }).addTo(map);
          routeLines.push(line);

          prevSegLast = latlngs[latlngs.length - 1];
        });

        if (data.start && data.start.length === 2) {
          L.circleMarker(data.start, {
            radius: 6,
            fillColor: '#2e7d32',
            color: '#ffffff',
            weight: 2,
            fillOpacity: 1
          }).addTo(map).bindTooltip('Départ', { direction: 'top', offset: [0, -6] });
        }

        if (data.end && data.end.length === 2) {
          L.circleMarker(data.end, {
            radius: 6,
            fillColor: '#c62828',
            color: '#ffffff',
            weight: 2,
            fillOpacity: 1
          }).addTo(map).bindTooltip('Arrivée', { direction: 'top', offset: [0, -6] });
        }

        if (data.bounds && data.bounds.length === 2) {
          map.fitBounds(data.bounds, { padding: [24, 24] });
        }

        var hoverMarker = L.circleMarker(data.start || [0, 0], {
          radius: 6.5,
          fillColor: '#ff6b35',
          color: '#ffffff',
          weight: 2.5,
          fillOpacity: 1,
          interactive: false
        });
        var hoverAttached = false;

        function setHoverPoint(profilePt) {
          if (!profilePt || profilePt[4] === null || profilePt[5] === null) {
            if (hoverAttached) {
              map.removeLayer(hoverMarker);
              hoverAttached = false;
            }
            return;
          }
          hoverMarker.setLatLng([profilePt[4], profilePt[5]]);
          if (!hoverAttached) {
            hoverMarker.addTo(map);
            hoverAttached = true;
          }
        }

        var chart = buildElevationChart(eleEl, readoutEl, hrToggleBtn, data, setHoverPoint);

        // Reverse hover sync: hovering route polyline highlights elevation chart
        if (chart && data.profile && data.profile.length >= 2) {
          routeLines.forEach(function (line) {
            line.on('mousemove', function (ev) {
              var idx = findClosestProfileIndex(data.profile, ev.latlng.lat, ev.latlng.lng);
              chart.highlightIndex(idx, false);
              setHoverPoint(data.profile[idx]);
            });
            line.on('mouseout', function () {
              chart.highlightIndex(null, false);
              setHoverPoint(null);
            });
          });
        }

        window.addEventListener('themechange', function () {
          var dark = isDarkTheme();
          var updatedColor = getPrimaryColor();
          routeLines.forEach(function (l) { l.setStyle({ color: updatedColor }); });
          gapLines.forEach(function (l) { l.setStyle({ color: updatedColor }); });
          haloLines.forEach(function (l) { l.setStyle({ color: dark ? '#13171f' : '#ffffff' }); });
        });
      })
      .catch(function () {
        if (mapEl) mapEl.style.display = 'none';
      });
  }

  var sections = Array.prototype.slice.call(document.querySelectorAll('[data-race-activity][data-track-url]'));
  sections.forEach(function (section) {
    whenVisible(section, function () {
      initRaceActivity(section);
    });
  });
})();

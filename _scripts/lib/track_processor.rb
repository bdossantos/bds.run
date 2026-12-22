# frozen_string_literal: true

module RaceTracks
  # Processes parsed GPS segments into compact map geometry, smoothed elevation/HR
  # profiles, km/5km splits, and reconciled race metrics.
  module TrackProcessor
    EARTH_RADIUS_M = 6_371_000.0
    DEG_TO_RAD = Math::PI / 180.0
    METERS_PER_DEG_LAT = 111_320.0
    ELEVATION_DEADBAND_M = 2.5
    ELEVATION_SMOOTH_RADIUS = 2 # 5-point centered window
    PROFILE_TARGET_POINTS = 200
    MAX_SIMPLIFIED_POINTS = 700
    MAX_VALID_SPEED_MPS = 25.0 # 90 km/h spike guard for running/trail tracks
    MIN_PACE_S_PER_KM = 150    # 2'30/km
    MAX_PACE_S_PER_KM = 1800   # 30'00/km

    EnrichedPoint = Struct.new(
      :lat, :lon, :ele, :smoothed_ele, :time, :hr,
      :cum_dist_m, :cum_time_s, :seg_idx,
      keyword_init: true
    )

    module_function

    def haversine_m(lat1, lon1, lat2, lon2)
      dlat = (lat2 - lat1) * DEG_TO_RAD
      dlon = (lon2 - lon1) * DEG_TO_RAD
      a = Math.sin(dlat / 2.0)**2 +
          Math.cos(lat1 * DEG_TO_RAD) * Math.cos(lat2 * DEG_TO_RAD) *
          Math.sin(dlon / 2.0)**2
      2.0 * EARTH_RADIUS_M * Math.atan2(Math.sqrt(a), Math.sqrt([1.0 - a, 0.0].max))
    end

    # Processes one or more parsed segments (e.g. watch-crash stitched races) into
    # { summary_entry:, track_json:, geojson_metrics: }.
    def process(manifest_entry, raw_segments, csv_rows: [], fallback_race: nil, source: nil)
      cleaned_segments = raw_segments.map { |seg| filter_spikes(seg) }.reject { |seg| seg.length < 2 }
      enriched_segments = enrich_segments(cleaned_segments)
      all_points = enriched_segments.flatten

      has_track = all_points.length >= 2
      track_stats = has_track ? compute_track_stats(all_points) : {}
      csv_stats = aggregate_csv_rows(csv_rows)
      metrics = reconcile_metrics(track_stats, csv_stats, fallback_race)

      split_distance_km = manifest_entry['split_distance_km'] ||
                          (metrics['distance_km'] && metrics['distance_km'] <= 25.0 ? 1 : 5)

      splits = has_track ? compute_splits(all_points, split_distance_km) : []
      simplified_segments = has_track ? simplify_all_segments(enriched_segments) : []
      profile = has_track ? build_profile(all_points, PROFILE_TARGET_POINTS) : []

      has_elevation = has_track && profile.any? { |p| !p[1].nil? }
      has_hr = (metrics['avg_hr'] && metrics['avg_hr'] > 0) ||
               (has_track && profile.any? { |p| !p[2].nil? })

      slug = manifest_entry['slug']
      track_url = has_track ? "/assets/data/races/#{slug}.json" : nil
      race_type = infer_race_type(manifest_entry, csv_stats[:sport], metrics)
      default_layer = race_type == 'road' ? 'plan' : 'relief'

      summary_entry = {
        'title' => manifest_entry['title'],
        'date' => manifest_entry['race_date'] || csv_stats[:date],
        'sport' => csv_stats[:sport] || 'Trail Running',
        'race_type' => race_type,
        'default_layer' => default_layer,
        'source' => source || (csv_rows.empty? ? 'manual' : 'csv'),
        'track_url' => track_url,
        'has_track' => has_track,
        'has_elevation' => has_elevation,
        'has_hr' => has_hr,
        'note' => manifest_entry['note'],
        'metrics' => metrics,
        'split_distance_km' => split_distance_km,
        'splits' => splits
      }.compact

      track_json = if has_track
                     lats = all_points.map(&:lat)
                     lons = all_points.map(&:lon)
                     {
                       'slug' => slug,
                       'title' => manifest_entry['title'],
                       'date' => manifest_entry['race_date'] || csv_stats[:date],
                       'bounds' => [
                         [lats.min.round(5), lons.min.round(5)],
                         [lats.max.round(5), lons.max.round(5)]
                       ],
                       'start' => [all_points.first.lat.round(5), all_points.first.lon.round(5)],
                       'end' => [all_points.last.lat.round(5), all_points.last.lon.round(5)],
                       'segments' => simplified_segments,
                       'profile' => profile
                     }
                   end

      geojson_point = build_geojson_feature(manifest_entry, metrics, all_points, csv_stats, fallback_race)

      {
        summary_entry: summary_entry,
        track_json: track_json,
        geojson_feature: geojson_point
      }
    end

    def filter_spikes(segment)
      return [] if segment.nil? || segment.empty?

      filtered = [segment.first]
      segment[1..-1].each do |pt|
        prev = filtered.last
        d_m = haversine_m(prev.lat, prev.lon, pt.lat, pt.lon)
        if prev.time && pt.time
          dt = pt.time - prev.time
          next if dt.positive? && d_m > 250.0 && (d_m / dt) > MAX_VALID_SPEED_MPS
        end
        filtered << pt
      end
      filtered
    end

    def enrich_segments(segments)
      cum_dist = 0.0
      cum_time = 0.0

      segments.each_with_index.map do |seg, seg_idx|
        raw_eles = seg.map(&:ele)
        smoothed = smooth_elevations(raw_eles, ELEVATION_SMOOTH_RADIUS)
        prev_pt = nil

        seg.each_with_index.map do |pt, idx|
          if prev_pt
            step_m = haversine_m(prev_pt.lat, prev_pt.lon, pt.lat, pt.lon)
            cum_dist += step_m
            if prev_pt.time && pt.time
              dt = pt.time - prev_pt.time
              cum_time += dt if dt > 0 && dt <= 600 # Ignore multi-minute watch pauses/glitches inside a segment
            end
          end

          prev_pt = pt
          EnrichedPoint.new(
            lat: pt.lat,
            lon: pt.lon,
            ele: pt.ele,
            smoothed_ele: smoothed[idx],
            time: pt.time,
            hr: pt.hr,
            cum_dist_m: cum_dist,
            cum_time_s: cum_time,
            seg_idx: seg_idx
          )
        end
      end
    end

    def smooth_elevations(eles, radius)
      n = eles.length
      eles.each_with_index.map do |val, i|
        next nil if val.nil?

        lo = [0, i - radius].max
        hi = [n - 1, i + radius].min
        window = eles[lo..hi].compact
        window.empty? ? nil : (window.sum / window.length.to_f)
      end
    end

    def compute_elevation_gain_loss(points)
      gain = 0.0
      loss = 0.0
      ref = nil
      prev_seg = nil

      points.each do |pt|
        ele = pt.smoothed_ele
        next if ele.nil?

        if prev_seg != pt.seg_idx || ref.nil?
          ref = ele
          prev_seg = pt.seg_idx
          next
        end

        diff = ele - ref
        if diff >= ELEVATION_DEADBAND_M
          gain += diff
          ref = ele
        elsif diff <= -ELEVATION_DEADBAND_M
          loss += -diff
          ref = ele
        end
      end

      [gain.round, loss.round]
    end

    def compute_track_stats(all_points)
      total_dist_m = all_points.last.cum_dist_m
      total_time_s = all_points.last.cum_time_s
      if total_time_s <= 0
        times = all_points.map(&:time).compact
        total_time_s = times.length >= 2 ? (times.last - times.first) : 0.0
      end

      eles = all_points.map(&:smoothed_ele).compact
      gain_m, loss_m = compute_elevation_gain_loss(all_points)
      hrs = all_points.map(&:hr).compact

      {
        distance_km: (total_dist_m / 1000.0).round(2),
        duration_s: total_time_s.round,
        elevation_gain_m: gain_m,
        elevation_loss_m: loss_m,
        min_elevation_m: eles.empty? ? nil : eles.min.round,
        max_elevation_m: eles.empty? ? nil : eles.max.round,
        avg_hr: hrs.empty? ? nil : (hrs.sum / hrs.length.to_f).round,
        max_hr: hrs.empty? ? nil : hrs.max
      }
    end

    def aggregate_csv_rows(rows)
      return {} if rows.nil? || rows.empty?

      total_dist_m = rows.sum { |r| r['distance(m)'].to_f }
      total_dur_s = rows.sum { |r| r['duration(s)'].to_f }
      total_elapsed_s = rows.sum { |r| r['elapsed time(s)'].to_f }
      total_gain = rows.sum { |r| r['elevationgain(m)'].to_f }
      total_loss = rows.sum { |r| r['elevationloss(m)'].to_f }
      total_cal = rows.sum { |r| r['calories(kcal)'].to_f }

      min_eles = rows.map { |r| r['min elevation(m)'].to_f }.select { |v| v != 0.0 }
      max_eles = rows.map { |r| r['max elevation(m)'].to_f }.select { |v| v != 0.0 }

      hr_rows = rows.select { |r| r['avg heartrate'].to_f > 0 }
      weighted_hr = if hr_rows.empty?
                      nil
                    else
                      w_sum = hr_rows.sum { |r| r['avg heartrate'].to_f * [r['duration(s)'].to_f, 1.0].max }
                      w_dur = hr_rows.sum { |r| [r['duration(s)'].to_f, 1.0].max }
                      (w_sum / w_dur).round
                    end

      max_hrs = rows.map { |r| r['max heartrate'].to_f }.select(&:positive?)
      max_speeds = rows.map { |r| r['max speed(m/s)'].to_f }.select(&:positive?)

      first_row = rows.min_by { |r| r['utc time'].to_s }

      {
        date: first_row['local time'].to_s[0, 10],
        utc_time: first_row['utc time'].to_s,
        sport: first_row['activity'].to_s.empty? ? 'Trail Running' : first_row['activity'].to_s,
        distance_km: total_dist_m.positive? ? (total_dist_m / 1000.0).round(2) : nil,
        duration_s: total_dur_s.positive? ? total_dur_s.round : nil,
        elapsed_s: total_elapsed_s.positive? ? total_elapsed_s.round : nil,
        elevation_gain_m: total_gain.positive? ? total_gain.round : nil,
        elevation_loss_m: total_loss.positive? ? total_loss.round : nil,
        min_elevation_m: min_eles.empty? ? nil : min_eles.min.round,
        max_elevation_m: max_eles.empty? ? nil : max_eles.max.round,
        avg_hr: weighted_hr,
        max_hr: max_hrs.empty? ? nil : max_hrs.max.round,
        max_speed_kmh: max_speeds.empty? ? nil : (max_speeds.max * 3.6).round(2),
        calories: total_cal.positive? ? total_cal.round : nil
      }
    end

    def reconcile_metrics(track_stats, csv_stats, fallback_race)
      fb = fallback_race ? (fallback_race['properties'] || {}) : {}

      distance_km = csv_stats[:distance_km] || track_stats[:distance_km] || fb['Distance (km)']
      duration_s = csv_stats[:duration_s] || track_stats[:duration_s]
      elevation_gain_m = first_positive(csv_stats[:elevation_gain_m], track_stats[:elevation_gain_m], fb['Total elevation gain (m)'])
      elevation_loss_m = first_positive(csv_stats[:elevation_loss_m], track_stats[:elevation_loss_m])
      min_elevation_m = csv_stats[:min_elevation_m] || track_stats[:min_elevation_m] || fb['Elevation low (m)']
      max_elevation_m = csv_stats[:max_elevation_m] || track_stats[:max_elevation_m] || fb['Elevation high (m)']
      avg_hr = first_positive(csv_stats[:avg_hr], track_stats[:avg_hr])
      max_hr = first_positive(csv_stats[:max_hr], track_stats[:max_hr])

      avg_pace_s = if distance_km && distance_km.positive? && duration_s && duration_s.positive?
                     (duration_s / distance_km).round
                   end
      avg_speed_kmh = if distance_km && distance_km.positive? && duration_s && duration_s.positive?
                        (distance_km / (duration_s / 3600.0)).round(2)
                      else
                        fb['Average speed (km/h)']
                      end

      {
        'distance_km' => distance_km&.round(2),
        'duration_s' => duration_s,
        'duration_formatted' => format_duration(duration_s),
        'elevation_gain_m' => elevation_gain_m&.round,
        'elevation_loss_m' => elevation_loss_m&.round,
        'min_elevation_m' => min_elevation_m&.round,
        'max_elevation_m' => max_elevation_m&.round,
        'avg_pace_s_per_km' => avg_pace_s,
        'avg_pace_formatted' => format_pace(avg_pace_s),
        'avg_speed_kmh' => avg_speed_kmh,
        'avg_hr' => avg_hr,
        'max_hr' => max_hr,
        'calories' => csv_stats[:calories]
      }.compact
    end

    def infer_race_type(manifest_entry, sport, metrics)
      explicit = manifest_entry['race_type']&.to_s&.downcase
      return explicit if %w[trail road].include?(explicit)
      return 'trail' if sport.to_s.downcase.include?('trail')

      dist = metrics['distance_km'].to_f
      gain = metrics['elevation_gain_m'].to_f
      return 'road' if dist > 0 && (gain / dist) < 10.0

      'trail'
    end

    def first_positive(*vals)
      vals.find { |v| !v.nil? && v.to_f > 0 }
    end

    def format_duration(seconds)
      return nil if seconds.nil? || seconds <= 0

      total = seconds.round
      h = total / 3600
      m = (total % 3600) / 60
      s = total % 60
      if h > 0
        format('%dh%02d:%02d', h, m, s)
      else
        format('%d:%02d', m, s)
      end
    end

    def format_pace(pace_s)
      return nil if pace_s.nil? || pace_s <= 0

      total = pace_s.round
      format("%d'%02d/km", total / 60, total % 60)
    end

    def simplify_all_segments(enriched_segments)
      tolerances = [6.0, 9.0, 13.0, 18.0, 25.0]
      simplified = nil

      tolerances.each do |tol|
        simplified = enriched_segments.map { |seg| douglas_peucker(seg, tol) }
        break if simplified.sum(&:length) <= MAX_SIMPLIFIED_POINTS
      end

      simplified.map do |seg|
        seg.map do |pt|
          ele = pt.smoothed_ele ? pt.smoothed_ele.round : (pt.ele ? pt.ele.round : nil)
          [pt.lat.round(5), pt.lon.round(5), ele]
        end
      end
    end

    def douglas_peucker(points, tolerance_m)
      return points if points.length <= 2

      mean_lat = points.sum(&:lat) / points.length.to_f
      cos_lat = Math.cos(mean_lat * DEG_TO_RAD)

      # Iterative stack-based Douglas-Peucker (avoids stack overflow on 50k-point ultras)
      keep = Array.new(points.length, false)
      keep[0] = true
      keep[-1] = true
      stack = [[0, points.length - 1]]

      until stack.empty?
        first, last = stack.pop
        next if last <= first + 1

        max_dist = -1.0
        max_idx = first

        p1 = points[first]
        p2 = points[last]
        x1 = p1.lon * cos_lat * METERS_PER_DEG_LAT
        y1 = p1.lat * METERS_PER_DEG_LAT
        x2 = p2.lon * cos_lat * METERS_PER_DEG_LAT
        y2 = p2.lat * METERS_PER_DEG_LAT
        dx = x2 - x1
        dy = y2 - y1
        seg_len_sq = (dx * dx) + (dy * dy)

        ((first + 1)...last).each do |i|
          pi = points[i]
          xi = pi.lon * cos_lat * METERS_PER_DEG_LAT
          yi = pi.lat * METERS_PER_DEG_LAT

          dist = if seg_len_sq.zero?
                   Math.hypot(xi - x1, yi - y1)
                 else
                   t = (((xi - x1) * dx) + ((yi - y1) * dy)) / seg_len_sq
                   t = [[t, 0.0].max, 1.0].min
                   Math.hypot(xi - (x1 + (t * dx)), yi - (y1 + (t * dy)))
                 end

          if dist > max_dist
            max_dist = dist
            max_idx = i
          end
        end

        if max_dist > tolerance_m
          keep[max_idx] = true
          stack.push([first, max_idx], [max_idx, last])
        end
      end

      result = []
      points.each_with_index { |pt, i| result << pt if keep[i] }
      result
    end

    def build_profile(all_points, target_count)
      total_dist = all_points.last.cum_dist_m
      return [] if total_dist <= 0

      count = [target_count, all_points.length].min
      count = 2 if count < 2
      pace_window_m = [[total_dist * 0.03, 150.0].max, 500.0].min

      samples = []
      cursor = 0

      count.times do |i|
        target_d = (i.to_f / (count - 1)) * total_dist
        cursor += 1 while cursor < all_points.length - 1 && all_points[cursor + 1].cum_dist_m < target_d

        p0 = all_points[cursor]
        p1 = all_points[[cursor + 1, all_points.length - 1].min]
        span = p1.cum_dist_m - p0.cum_dist_m
        ratio = span > 0 ? [[(target_d - p0.cum_dist_m) / span, 0.0].max, 1.0].min : 0.0

        lat = p0.lat + ((p1.lat - p0.lat) * ratio)
        lon = p0.lon + ((p1.lon - p0.lon) * ratio)
        ele = interpolate_optional(p0.smoothed_ele, p1.smoothed_ele, ratio)
        hr = interpolate_optional(p0.hr, p1.hr, ratio)
        pace = local_pace(all_points, cursor, pace_window_m)

        samples << [
          (target_d / 1000.0).round(2),
          ele ? ele.round(1) : nil,
          hr ? hr.round : nil,
          pace,
          lat.round(5),
          lon.round(5)
        ]
      end

      samples
    end

    def interpolate_optional(v0, v1, ratio)
      return v1 if v0.nil?
      return v0 if v1.nil?

      v0 + ((v1 - v0) * ratio)
    end

    def local_pace(points, idx, window_m)
      half = window_m / 2.0
      center_d = points[idx].cum_dist_m
      lo = idx
      lo -= 1 while lo > 0 && (center_d - points[lo].cum_dist_m) < half && points[lo].seg_idx == points[idx].seg_idx
      hi = idx
      hi += 1 while hi < points.length - 1 && (points[hi].cum_dist_m - center_d) < half && points[hi].seg_idx == points[idx].seg_idx

      dd = points[hi].cum_dist_m - points[lo].cum_dist_m
      dt = points[hi].cum_time_s - points[lo].cum_time_s
      return nil if dd < 25.0 || dt <= 0

      pace = (dt / (dd / 1000.0)).round
      pace.between?(MIN_PACE_S_PER_KM, MAX_PACE_S_PER_KM) ? pace : nil
    end

    def compute_splits(all_points, split_km)
      total_dist_m = all_points.last.cum_dist_m
      return [] if total_dist_m < 250.0

      step_m = split_km * 1000.0
      splits = []
      bucket_start_m = 0.0
      bucket_points = [all_points.first]
      bucket_start_time = all_points.first.cum_time_s
      bucket_start_dist = 0.0

      all_points[1..-1].each do |pt|
        bucket_points << pt
        next unless pt.cum_dist_m - bucket_start_m >= step_m

        splits << finalize_split(
          bucket_start_m, pt.cum_dist_m,
          pt.cum_time_s - bucket_start_time,
          bucket_points
        )

        bucket_start_m = pt.cum_dist_m
        bucket_start_dist = pt.cum_dist_m
        bucket_start_time = pt.cum_time_s
        bucket_points = [pt]
      end

      remaining_m = total_dist_m - bucket_start_dist
      if remaining_m >= 250.0 && bucket_points.length >= 2
        splits << finalize_split(
          bucket_start_m, total_dist_m,
          all_points.last.cum_time_s - bucket_start_time,
          bucket_points
        )
      end

      splits
    end

    def finalize_split(start_m, end_m, dt_s, points)
      dist_km = (end_m - start_m) / 1000.0
      start_label = format_split_km(start_m / 1000.0)
      end_label = format_split_km(end_m / 1000.0)
      gain_m, loss_m = compute_elevation_gain_loss(points)
      hrs = points.map(&:hr).compact
      avg_hr = hrs.empty? ? nil : (hrs.sum / hrs.length.to_f).round
      pace_s = (dt_s > 0 && dist_km > 0.05) ? (dt_s / dist_km).round : nil

      {
        'label' => "#{start_label}–#{end_label} km",
        'distance_km' => dist_km.round(2),
        'duration_s' => dt_s.positive? ? dt_s.round : nil,
        'duration_formatted' => format_duration(dt_s),
        'pace_s_per_km' => pace_s,
        'pace_formatted' => format_pace(pace_s),
        'elevation_gain_m' => gain_m,
        'elevation_loss_m' => loss_m,
        'avg_hr' => avg_hr
      }.compact
    end

    def format_split_km(km)
      rounded = km.round(1)
      (rounded - rounded.round).abs < 0.05 ? rounded.round.to_s : format('%.1f', rounded)
    end

    def build_geojson_feature(manifest_entry, metrics, all_points, csv_stats, fallback_race)
      coords = if !all_points.empty?
                 [all_points.last.lon.round(6), all_points.last.lat.round(6)]
               elsif fallback_race && fallback_race.dig('geometry', 'coordinates')
                 fallback_race.dig('geometry', 'coordinates')
               else
                 [nil, nil]
               end

      fb = fallback_race ? (fallback_race['properties'] || {}) : {}
      date_str = if csv_stats[:utc_time] && !csv_stats[:utc_time].empty?
                   "#{csv_stats[:utc_time]} UTC"
                 elsif fb['Date']
                   fb['Date']
                 else
                   "#{manifest_entry['race_date']} 00:00:00 UTC"
                 end

      latlng = coords[0] && coords[1] ? [coords[1], coords[0]] : []

      {
        'type' => 'Feature',
        'geometry' => {
          'type' => 'Point',
          'coordinates' => coords
        },
        'properties' => {
          'Race name' => manifest_entry['title'],
          'Date' => date_str,
          'URL' => manifest_entry['url'],
          'Distance (km)' => metrics['distance_km'],
          'Average speed (km/h)' => metrics['avg_speed_kmh'],
          'Max speed (km/h)' => csv_stats[:max_speed_kmh] || fb['Max speed (km/h)'],
          'Elevation high (m)' => metrics['max_elevation_m'],
          'Elevation low (m)' => metrics['min_elevation_m'],
          'Total elevation gain (m)' => metrics['elevation_gain_m'],
          'Coordonnées (lat,lng)' => latlng,
          'marker-symbol' => 'pitch',
          'marker-size' => 'medium'
        }.compact
      }
    end
  end
end

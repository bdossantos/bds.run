# Activity Summary Generator

This Ruby script generates a comprehensive YAML summary from activities CSV data, providing meaningful insights and statistics for fitness tracking.

## Features

- **Activity Type Analysis**: Counts, totals, and averages by activity type (Running, Cycling, Walking, etc.)
- **Temporal Trends**: Monthly and yearly activity patterns
- **Comprehensive Totals**: Duration, distance, calories, elevation gain
- **Recent Activity**: Last 30 days summary
- **Performance Averages**: Speed, heart rate, and other metrics

## Usage

### Basic Usage
```bash
ruby _scripts/generate_activity_summary.rb
```

### Custom Paths
```bash
ruby _scripts/generate_activity_summary.rb data/activities.csv output/summary.yml
```

### Help
```bash
ruby _scripts/generate_activity_summary.rb --help
```

## Integration with Build Process

The script can be integrated with the Jekyll build process using the provided Rake task:

```bash
rake generate_activity_summary
```

## Output Format

The generated YAML file (`_data/activity_summary.yml`) contains:

```yaml
activity_type_details:
  Cycling:
    count: 3199
    total_duration: 7508537.25
    total_distance: 41809254.35
    total_calories: 921128.0
    total_elevation_gain: 169878.0
    avg_duration: 2347.15
    avg_distance: 13094.04
    avg_calories: 308.69
    avg_elevation_gain: 57.61
  # ... more activity types
date_range:
  earliest: "2009-02-07"
  latest: "2026-12-02"
  span_days: 6507
  active_days: 3867
streaks:
  current_days: 389
  current_start: "2025-11-09"
  current_end: "2026-12-02"
  longest_days: 389
  longest_start: "2025-11-09"
  longest_end: "2026-12-02"
totals:
  duration_hours: 5425.38
  distance_kilometers: 69107.33
  calories: 2627447.0
  elevation_gain_meters: 459994.0
monthly_trends:
  "2026-12": { count: 4, total_duration: 8458.33, ... }
  # ... last 12 months
recent_summary:
  last_30_days:
    count: 76
    avg_per_day: 2.53
    # ... 30-day window anchored to latest activity date
total_activities: 8148
```

## Input CSV Format

The script expects a CSV file with the following columns:
- `local time`: Activity timestamp
- `activity`: Activity type (Running, Cycling, etc.)
- `duration(s)`: Duration in seconds
- `distance(m)`: Distance in meters
- `calories(kcal)`: Calories burned
- `avg heartrate`: Average heart rate
- `avg speed(m/s)`: Average speed
- `elevationgain(m)`: Elevation gain in meters

## Requirements

- Ruby 3.0+
- Standard library modules: CSV, YAML, Date, FileUtils

No additional gems required.

## Error Handling

- Gracefully handles missing or invalid data
- Validates CSV file existence
- Provides helpful error messages
- Continues processing despite individual row errors

## Testing

Run the test suite:
```bash
bundle exec rake test
```

---

# Race Tracks Fetch & Consolidation Pipeline

Replaces third-party Strava embeds with self-hosted, offline-consolidated GPS traces, interactive SVG elevation profiles, collapsible splits tables, and client-side GPX downloads.

## Files

- `_data/race_manifest.yml` — Canonical mapping of race posts (`slug`, `url`, `suunto_ids`, `strava_id`, optional `note`).
- `_scripts/fetch_race_tracks.rb` — One-shot Suunto / Sports Tracker downloader caching raw `.gpx`/`.fit` files in `tmp/race_tracks_raw/` (gitignored).
- `_scripts/consolidate_race_tracks.rb` — Parses GPX, TCX, and binary FIT files (plus `.gz` and Strava Account Export `.zip` archives), stitches multi-segment watch-crash tracks, simplifies geometry via Douglas-Peucker, computes smoothed elevation & splits, and writes:
  - `_data/race_tracks.yml` (compact SSR metrics + splits)
  - `assets/data/races/<slug>.json` (simplified map geometry + 200-point elevation/HR profile)
  - `_data/races.json` (refreshed overview map GeoJSON with blog post links)

## One-Shot Extraction (Suunto / Sports Tracker)

1. Log in to [sports-tracker.com](https://www.sports-tracker.com) with your Suunto App account.
2. Copy the `sessionkey` cookie from DevTools → Application → Cookies (or run `document.cookie.match(/sessionkey=([^;]+)/)[1]` in the console).
3. Fetch and consolidate:

```bash
SUUNTO_SESSION_KEY="your_sessionkey" bundle exec rake fetch_race_tracks
bundle exec rake consolidate_race_tracks
```

## Alternative: Local GPX / FIT / Strava Archive Import

Pass any directory of `.gpx`/`.fit`/`.tcx` files (e.g., from RunGap or Suunto App) or a Strava Account Export `.zip`:

```bash
bundle exec rake consolidate_race_tracks[/path/to/export_or_zip]
```

## Adding a Future Race

1. Add a new entry to `_data/race_manifest.yml`.
2. Add `{% include race_activity.html id='<slug>' %}` to the race post.
3. Run `bundle exec rake consolidate_race_tracks[/path/to/race.gpx]` (or fetch via `SUUNTO_SESSION_KEY`).
4. Verify with `bundle exec rake test` and commit the updated files.

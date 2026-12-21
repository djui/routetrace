# RouteTrace screenshots

Raw simulator captures (`xcrun simctl io … screenshot`, no device frames) of the current app, for the landing page.
iPhone shots: iPhone 18 Pro simulator (iOS 27.2), dark appearance, status bar overridden to 9:41, launched with `-RouteTraceDemoData`.
Watch shots: Apple Watch Ultra 4 (49 mm) simulator (watchOS 27.0), paired to that iPhone; the Watch clock can't be overridden.

## iPhone (1206 × 2622)

| File | Shows |
| --- | --- |
| `iphone-library.png` | Route library: map thumbnails, distance/ascent, elevation sparkline, activity chips, offline and watch badges |
| `iphone-route-detail.png` | Route detail (Lac Blanc Trail): map with start/finish, stats, Start on iPhone / Apple Watch |
| `iphone-route-elevation.png` | Route detail scrolled: elevation chart, Apple Watch delivery, offline map ready, linked activity |
| `iphone-draw-route.png` | Draw Route: tapped points snapped to roads and paths, closed into a loop |
| `iphone-navigation.png` | Recording/navigation on iPhone: route line, recorded track, distance to finish, expanded metrics |
| `iphone-live-activity.png` | Lock Screen Live Activity while recording (the elapsed timer renders as `2:--` in the simulator snapshot) |
| `iphone-activities.png` | Activities list grouped by month with track thumbnails, pace and elevation sparklines |
| `iphone-activity-result.png` | Activity result: full-bleed map with the track coloured by heart rate, summary metrics |
| `iphone-activity-charts.png` | Activity result scrolled: heart-rate zones, elevation and heart-rate charts |
| `iphone-settings.png` | Settings: Apple Watch battery mode, default activity, offline maps, units, storage |

## Apple Watch (422 × 514)

| File | Shows |
| --- | --- |
| `watch-routes.png` | Route list with map/shape thumbnails, distance, ascent and elevation profile |
| `watch-route-preview.png` | Route preview (Lac Blanc Trail) drawn on its downloaded offline map, Start button |
| `watch-live-map.png` | Live map during a run: route ahead, recorded track coloured by speed, distance done / to finish (no map tiles: the Watch simulator had no network) |
| `watch-directions.png` | Directions page: next cue (here the finish, since the loop has no turns), remaining distance, workout time |
| `watch-altitude.png` | Altitude page: route profile with current position, to climb / climbed |
| `watch-metrics.png` | Metrics page: workout time, distance, pace, heart rate (blank, Health access not granted in the simulator), moving time |
| `watch-controls.png` | Controls page: Finish, Pause, Mark, Water Lock |
| `watch-summary.png` | Summary after finishing, with Save |
| `watch-activities.png` | Route list scrolled to Recent Activities with a track thumbnail |
| `watch-activity-detail.png` | Activity detail: track, name, date, workout time and distance |
| `watch-smart-stack.png` | Smart Stack during the run: watchOS's workout Live Activity for RouteTrace (elapsed time, pause) |

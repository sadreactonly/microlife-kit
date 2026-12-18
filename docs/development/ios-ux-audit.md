# iPhone experience audit

17 December 2026 · [iOS roadmap](ios-plan.md) · [User guide](../guides/ios.md)

## Implementation follow-up

The [updated iPhone interface](../guides/ios.md#explore-sample-readings) consolidates the five original tabs into three. The latest measurement leads Overview, followed by interactive charts, comparisons and AFIB details. History now supports date and status filtering. Settings separates setup from an existing connection.

Repeated the dark Accessibility Extra Extra Large simulator check on the redesigned Overview. The sample pressure pair and unit stayed intact, the legend stacked and the banner no longer collided with navigation. The remaining audit below describes the original design. VoiceOver on hardware, landscape and compact device coverage remain follow-up checks.

## What should change first

The default screen should answer three questions in order. What was my last reading? What is typical for this period? Which measurements explain the chart? Keep the weekly default, shared D / W / M / 6M / Y picker, system navigation, separate pressure and pulse scales, and visible gaps on unmeasured days. Keep device management in Settings.

### Highest priority — keep values readable

In dark appearance at Accessibility Extra Extra Large, the sample week splits 120/78 across lines, separates the final letter of mmHg, hyphenates Average and overlaps weekday and pulse tick labels. The sample banner collides with Overview. These failures obscure the measurements themselves.

- Switch to a stacked metric layout when the horizontal content no longer fits. Keep the pressure pair intact or give systolic and diastolic separate labeled rows. Keep units whole.
- Scale chart height, reduce tick density as type grows, stack the legend and offer a text summary by date. Keep distinct point shapes in both appearances.
- Give D, W, M, 6M and Y full spoken names. Chart accessibility currently reuses compact tick labels. Announce the full date or interval, metric, value and unit.
- Verify the sample banner clears navigation and back controls at every size.

### 1. Give the numbers context

- **Overview.** On the sample week, 120/78 is the rounded average and also the latest reading. The tiny trailing “Average” is the only distinction above the fold. Put a compact, dated latest reading first. Label each chart summary “Average” immediately above its number and show “4 readings across 3 days” once above the charts. If the latest reading falls outside the period, keep its full date visible. For an empty week offer “Show last measured week” when older readings exist.
- **Scale.** The sample heart rate moves from 70 to 72 to 70 BPM and spans almost the entire plot. Half-BPM ticks give a small change too much visual weight. Add sensible minimum display spans, integer ticks and padding around extrema. Test flat data, one point and outliers. Never clip data or invent values for empty days.
- **Interaction.** Let a tap or drag highlight the same time bucket across both charts. Show its full date, count and averages, with a path to the contributing readings. Support previous periods and return to Today. Give VoiceOver the same inspection path. Make clear that the period average weights readings equally even when days have different counts.

Implementation references include [HealthOverview](../../Apps/iOS/Microlife/HealthOverview.swift) and [OverviewSeries](../../Apps/iOS/Microlife/Persistence/OverviewSeries.swift).

### 2. Make navigation match the content

| Surface | Evidence | Recommended change |
| --- | --- | --- |
| History | Repeated machine-formatted dates dominate rows. The sample shows five rows while the weekly chart includes four. | Group by localized day, show local-format monitor time without time zone conversion, retain the exclusion label and explain the count difference. |
| Reading | The sample banner overlaps the back button. Values sit in secondary text and the timestamp occupies the first section. | Keep the banner outside the navigation bar. Lead with pressure, pulse and date. Put mode, screening and inclusion below. Explain MAM on demand. |
| Trends | The tab contains a count per day with no changes in blood pressure or pulse. | Move measurement frequency into History. Use metric details for period comparisons, with sample counts and missing days visible. |
| Rhythm | Four all-time counts have no dates or route to the underlying readings. | Offer an AFIB indicators section on Overview opening filtered History. Keep “Not screened” distinct from “No alert” and preserve unknown results. |
| First launch | The only button opens sample data. Setting up real data requires finding Settings. | Offer “Set up measurements” as the primary action in the empty state, with samples secondary. Open setup in Settings. Keep the populated Overview free of setup controls. |

I recommend three tabs after these paths are available — Overview, History and Settings. Verify all previous tasks remain reachable before removing any tab. See [PhoneTabs](../../Apps/iOS/Microlife/PhoneTabs.swift).

### 3. Clarify sync without putting it on Overview

The unpaired screen shows “Mac not paired”, “Ready to pair”, a zero count and “Pair with Mac”. The QR action is below information about sync that has never happened. Lead with the scan action and short instructions. Remove the future Apple Health announcement from Settings.

When paired, rename the destination “Mac connection”. Keep one Sync Now action, preserve the last result through refresh and distinguish the last successful check from the last change. Explicitly separate waiting for profile approval, offline with saved data, up to date and transfer failed. Show destructive actions separately with a clear description of which copy is affected.

See [PairingView](../../Apps/iOS/Microlife/PairingView.swift) and [PairingController](../../Sources/MicrolifePairing/PairingController.swift). Paired-state findings come from code inspection.

## Verification scope and follow-up

Two temporary XCUITest runs on an iPhone 18 Pro simulator with iOS 27.2 used an in-memory archive. Inspected the empty state, unpaired Settings, pairing, weekly Overview, History, reading detail, Trends and Rhythm at default size. Rechecked Overview while scrolling with dark appearance and Accessibility Extra Extra Large. These were visual inspections. Passing the capture runs only confirms navigation and capture.

Before accepting a redesign, repeat on a compact iPhone and a Max, in both appearances and landscape. Test VoiceOver, increased contrast, a single point, repeated times, sparse and dense months, an empty current week and excluded readings. Verify reconnect, no-change sync and interrupted transfer on paired hardware. These follow-up checks were outside this audit.

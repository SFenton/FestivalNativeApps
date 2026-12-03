# Retained third-coast spatial observations

The 3rd release-to-rest coasts all use the 3917 pt before-geometry old edge. Every reported hitch below is a target lifetime joined to a displayed swap, labelled GPU Rendering by Instruments; none overlaps the measured append before-to-after interval. There were no VSync-labelled hitch lifetimes in these captures. These are sampled-offset associations, not proof of a visual cause.

The two stock runs and callback-b2 show similar observed brackets near **−550 pt**, **1320 pt**, and **1850 pt** at presentation. Callback-b1 shows neither the pre-edge nor 1320 pt event and instead has events near 1680 and 2031 pt. Thus repetition is suggestive in three captures, not universal; the 1500–2000 pt span is only partially traversed in those three and is ineligible for a full-span comparison. Different offset-time histories, unconfirmed frames and sampling gaps prevent a matched-workload or cadence conclusion.

Times are milliseconds after release; `start → present` gives the lifetime endpoints, followed by Instruments hitch duration. Offset pairs are the preceding and following sampled offsets relative to the old edge at those timestamps, in points. They do not bound unobserved excursions.

| Capture | Start → present ms | Hitch ms | Start samples pt | Presentation samples pt |
|---|---:|---:|---:|---:|
| stock-b1 | 225.385 → 261.100 | 6.54 | −775.3, −709.0 | −581.7, −520.0 |
| stock-b1 | 599.561 → 636.163 | 7.43 | 638.7, 669.7 | 730.0, 759.0 |
| stock-b1 | 953.114 → 986.226 | 8.11 | 1280.3, 1290.7 | 1320.7, 1330.3 |
| stock-b1 | 2153.288 → 2194.759 | 8.13 | 1846.0, 1848.0 | 1849.7, 1851.3 |
| stock-b2 | 225.970 → 261.117 | 5.98 | −754.3, −687.7 | −558.7, −496.7 |
| stock-b2 | 587.142 → 623.678 | 7.37 | 641.7, 674.0 | 736.3, 766.3 |
| stock-b2 | 919.754 → 952.905 | 8.15 | 1279.3, 1290.3 | 1322.7, 1333.0 |
| stock-b2 | 996.161 → 1027.913 | 6.75 | 1373.0, 1382.7 | 1410.3, 1419.3 |
| stock-b2 | 1853.535 → 1890.558 | 7.85 | 1847.3, 1850.0 | 1855.0, 1857.3 |
| callback-b1 | 1209.033 → 1240.572 | 6.53 | 1654.3, 1660.7 | 1679.3, 1685.3 |
| callback-b1 | 2989.981 → 3032.540 | 9.22 | 2029.7, 2030.0 | 2030.7, 2031.0 |
| callback-b2 | 225.563 → 261.075 | 6.34 | −778.3, −712.0 | −584.7, −523.3 |
| callback-b2 | 952.803 → 986.197 | 8.39 | 1277.0, 1287.3 | 1317.0, 1326.7 |
| callback-b2 | 2173.992 → 2215.571 | 8.24 | 1844.7, 1846.3 | 1848.0, 1849.7 |

| Capture | Samples: pre / 0–500 / 500–1000 / 1000–1500 / 1500–2000 / outside | Full sampled spans | Confirmed / unconfirmed coast presentations | Confirmed frame edge gaps ms |
|---|---|---|---|---|
| stock-b1 | 32 / 12 / 18 / 45 / 163 / 0 | first three | 273 / 3 | 6.89 / 24.53 |
| stock-b2 | 32 / 11 / 17 / 40 / 166 / 0 | first three | 263 / 4 | 15.24 / 37.46 |
| callback-b1 | 31 / 11 / 16 / 32 / 124 / 51 | all four | 267 / 3 | 7.03 / 8.13 |
| callback-b2 | 32 / 12 / 18 / 45 / 156 / 0 | first three | 264 / 0 | 6.87 / 16.50 |

Maximum gaps between offset samples were 33.41, 41.72, 33.37 and 41.69 ms respectively. The JSON retains all frame classifications, exact sample timestamps, unconfirmed lifetimes, and input digests. Offset sampling cannot recover what happened between receipts.

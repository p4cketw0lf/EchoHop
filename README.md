# EchoHop

A native macOS network diagnostics app built with Swift and SwiftUI for continuous multi-target ping monitoring and visual traceroute analysis.

## Features

- **Native Unprivileged ICMP Engine:** Runs ICMPv4 (`SOCK_DGRAM` + `IPPROTO_ICMP`) and ICMPv6 (`IPPROTO_ICMPV6`) ping and traceroute probes without requiring root privileges.
- **Continuous Ping Monitor:**
  - Track multiple hosts simultaneously with live sidebar sparklines and status indicators.
  - Interactive `Swift Charts` latency graphs with selectable time windows (`1m`, `5m`, `15m`, `1h`, `6h`, `24h`), automatic downsampling, hover glass HUD, threshold guides, and packet-loss markers.
  - Persistent history via SwiftData plus CSV and JSON export.
- **Visual Traceroute:**
  - On-demand hop-by-hop route discovery with TTL, IP, reverse DNS, latency, and GeoIP/ASN enrichment (`ipwho.is`).
  - Connected vertical route timeline paired with an interactive `MapKit` route map, auto-fit camera framing, floating hop HUD, and saved trace history.
- **Native macOS Experience:**
  - Modern Telemetry Cockpit UI with System, Light, and Dark appearance switching.

## Requirements

- macOS 14.0 (Sonoma) or later
- Xcode 15+ (Swift 5.9+)

## Building

Open `EchoHop.xcodeproj` in Xcode and build/run the `EchoHop` scheme:

```bash
open EchoHop.xcodeproj
```

Or build from the command line with `xcodebuild`:

```bash
xcodebuild -project EchoHop.xcodeproj -scheme EchoHop -configuration Release build
```

## License

MIT — see [LICENSE](LICENSE) for details.

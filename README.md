# Route Scout — Visual Traceroute & Multi-Hop Network Topology Mapper

<p align="center">
  <img src="assets/app_icon.png" width="128" height="128" alt="Route Scout Icon" />
</p>

Troubleshooting an unfamiliar LAN or routed show network usually means running dozens of CLI `traceroute` / `tracert` commands by hand and mentally piecing together which gateways, firewalls, or core switches your traffic actually crosses. **Route Scout** replaces that manual guesswork with an interactive **visual traceroute for Windows, Linux, and macOS** that lets you **map multi-hop network paths** across entire subnets and immediately **identify shared gateway hops**, Layer 2 switch uplinks, STP ring splits, and VLAN mismatches in one unified graph.

<p align="center">
  <a href="USER_MANUAL.pdf"><strong>📖 Read the User Manual (USER_MANUAL.pdf)</strong></a>
  &nbsp;&bull;&nbsp;
  <a href="https://github.com/Tom-McGuire/Route-Scout/releases"><strong>⬇️ Download Route Scout Releases</strong></a>
  &nbsp;&bull;&nbsp;
  <a href="https://github.com/Tom-McGuire/Net-App-Launcher"><strong>🚀 Get Scout Launcher</strong></a>
</p>

<p align="center">
  <img src="docs/images/route-scout-path-highlight.gif" width="900" alt="Route Scout zooming the multi-hop DAG topology canvas and highlighting a switch path in magenta" />
</p>

---

## Download & Scout Launcher

The easiest way to install, update, and run Route Scout alongside the rest of the Network Suite (with shared device naming, synchronized Dark/Light mode, and one-click adapter handoff) is via [**Scout Launcher**](https://github.com/Tom-McGuire/Net-App-Launcher):

- **Install All Suite Tools:** Download [**Scout Launcher Releases**](https://github.com/Tom-McGuire/Net-App-Launcher/releases)
- **Standalone Download:** Grab Windows (`.zip`), Linux (`.tar.gz`), or macOS (`.zip`) builds directly from [**Route-Scout Releases**](https://github.com/Tom-McGuire/Route-Scout/releases)
- **Full Documentation:** See [`USER_MANUAL.pdf`](USER_MANUAL.pdf) for a complete walkthrough of the 5-tier workspace, Layer 2 diagnostics, baseline diffing, and CLI flags (also accessible in-app via the `?` button in the Top Control Bar).

---

## Map Multi-Hop Network Paths & Identify Shared Gateway Hops

<p align="center">
  <img src="docs/images/route-scout-topology.png" width="900" alt="Route Scout multi-hop DAG topology with friendly device names, magenta path highlight, and Detail Inspector" />
</p>

- **Concurrent Multi-Range Sweeps (`TargetRangeParser`):** Sweep single IPs, CIDR blocks, hyphenated ranges, or multi-range slices (e.g., `10.101.1.0/25 & 10.101.50.0/24 & 10.101.100/23`, up to 2,048 unique hosts) using the built-in **Multi-Range Target Builder**.
- **Shared Hop Deduplication & Magenta Path Highlight:** Automatically merges common intermediate routers and firewalls into a Directed Acyclic Graph (DAG). Click any node to highlight its full path back to your local host and inspect hop-by-hop RTT latency.
- **Layer 2 Switch Diagnostics (SNMPv1/v2c & Passive L2):** Poll managed switches to visualize LLDP/CDP links, **STP Root Bridge & blocking ring splits**, **IGMP Multicast Queriers**, **VLAN trunk mismatches**, **PoE budget bars**, and **degraded link speeds / CRC errors**.
- **Baseline Snapshots & Live Drift Diffing:** Save a signed-off topology snapshot and compare live sweeps to flag `MISSING`, `+ NEW`, and `DRIFT` nodes or links before showtime.
- **Interactive Demo Spotlight Walkthrough:** Click **Demo** in the Top Control Bar to explore a full multi-hop enterprise topology in-memory with a 5-step guided tour that clears cleanly on exit.
- **Network Suite Integration & Headless CLI (`route_scout_cli`):**
  - Shares friendly device names, categories, and Dark/Light theme mode via `network_suite_shared` (`~/.local/share/NetworkSuite/shared_devices.db`).
  - Warm handoff with **ARP Scout** over unified `SuiteControlServer` on loopback port `44101`.
  - Ships with a pure-Dart `route_scout_cli` worker (`trace`, `ping`, `baseline save`, `baseline diff`, `adapters`, `clear`, `gui status|results|shutdown`) for automation, `scout` CLI orchestration, and headless CI/E2E runs.

---

## Dependencies & Platform Notes

### Native OS Traceroute & Capture Tools
Route Scout uses your operating system's native routing tools for zero-install discovery, plus optional tools for passive Layer 2 inspection:

| Platform | Built-In Traceroute / Ping | Optional Passive L2 Capture (STP / IGMP) |
| :--- | :--- | :--- |
| **Windows** | `tracert.exe` & `ping.exe` (built into Windows) | [Npcap](https://npcap.com/) + `tshark` (Wireshark) |
| **Linux** | `traceroute` or `tracepath`, plus `ping` *(on minimal Debian/Ubuntu distros, install via `sudo apt install traceroute`)* | `tcpdump` or `tshark` (grant non-root capture via `sudo setcap cap_net_raw,cap_net_admin=eip $(which tcpdump)`) |
| **macOS** | `traceroute` & `ping` (built into macOS) | `tcpdump` or `tshark` |

### Unsigned Binary Notes (Windows SmartScreen & macOS Gatekeeper)
Route Scout is an independent open-source project and is not yet signed with a commercial Apple Developer or Authenticode certificate:

- **Windows:** If Microsoft Defender SmartScreen prompts *"Windows protected your PC"*, click **More info** → **Run anyway**.
- **macOS:** Right-click `route_scout.app` in Finder, select **Open**, and confirm the dialog (or run `xattr -cr /path/to/route_scout.app` in Terminal).

---

## Headless CLI (`route_scout_cli`) Quick Start

```bash
# Check version and machine-readable capabilities
route_scout_cli version --json
route_scout_cli capabilities --json

# Run a headless multi-hop trace with optional SNMPv2c switch discovery
route_scout_cli trace --target 10.101.1.0/25 --snmp-community public --snmp-port 161 --json

# Save a baseline snapshot and diff live STP/VLAN drift
route_scout_cli baseline save --name "Pre-Show" --file baseline.json --target 10.101.1.0/25 --snmp-community public
route_scout_cli baseline diff --baseline baseline.json --target 10.101.1.0/25 --snmp-community public --json

# Query a live Route Scout GUI instance on SuiteControlServer (port 44101)
route_scout_cli gui status --json
```

---

## Building from Source

### Prerequisites
- [Flutter SDK](https://docs.flutter.dev/get-started/install) (`>= 3.47.0`, Dart SDK `^3.13.0`)
- Desktop build toolchain for your OS (Visual Studio C++ on Windows, Clang/CMake/GTK3/libsqlite3 on Linux, Xcode on macOS)

### Run & Test
```bash
git clone https://github.com/Tom-McGuire/Route-Scout.git
cd Route-Scout
flutter pub get

# Static analysis & full test suite
flutter analyze
flutter test

# Run the desktop GUI
flutter run -d linux   # or -d windows / -d macos

# Build the pure-Dart CLI worker bundle
dart build cli --target=bin/route_scout_cli.dart -o build/cli
```

---

## License

This project is part of the **Network Suite** ecosystem. See repository license and documentation for details.
